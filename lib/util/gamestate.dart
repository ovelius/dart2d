library gamestate;


import 'package:dart2d/net/state_updates.pb.dart';
import 'package:dart2d/worlds/worm_world.dart';
import 'package:dart2d/sprites/sprites.dart';
import 'package:dart2d/util/keystate.dart';
import 'package:fixnum/src/int64.dart';
import 'package:injectable/injectable.dart';
import 'package:logging/logging.dart' show Logger, Level, LogRecord;
import 'package:dart2d/net/helpers.dart';
import 'package:uuid/uuid.dart';

import '../net/connection.dart';
import '../net/state_updates.dart';

@Singleton(scope: 'world')
class GameState {
  // Major changes to the game mechanics or protocol must 
  // bump this number.
  static const int PROTOCOL_VERSION = 10;
  static const int DEFAULT_MAX_PLAYERS = 6;
  static int maxPlayers = DEFAULT_MAX_PLAYERS;
  final Logger log = new Logger('GameState');
  static final int ID_OFFSET_FOR_NEW_CLIENT = 1000;

  // Injected members.
  PacketListenerBindings _packetListenerBindings;
  SpriteIndex _spriteIndex;

  GameStateProto _gameStateProto = GameStateProto()
    ..protocolVersion = PROTOCOL_VERSION;
  GameStateProto get gameStateProto => _gameStateProto;
  Map<String, PlayerInfoProto> _playerInfoById = {};
  Map<String, PlayerInfoProto> _removedPlayers = {};
  Map<String, KeyState> _playerKeyStateById = {};

  // True if we have urgent data for the network.
  bool _urgentData = false;

  void updateWithLocalKeyState(String connectionId, KeyState localState) {
    assert(!localState.remoteState);
    _playerKeyStateById[connectionId] = localState;
  }

  KeyState? getKeyStateFor(String connectionId) {
    return _playerKeyStateById[connectionId];
  }

  GameState(this._packetListenerBindings, this._spriteIndex) {
    _packetListenerBindings.bindHandler(StateUpdate_Update.keyState,
            (ConnectionWrapper connection, StateUpdate update) {
          KeyState? state = _playerKeyStateById[connection.id];
          state?.setEnabledKeys(update.keyState);
        });
    _gameStateProto.startedAtEpochMillis = Int64(new DateTime.now().millisecondsSinceEpoch);
  }

  bool retrieveAndResetUrgentData() {
    bool tUrgentData = _urgentData;
    _urgentData = false;
    return tUrgentData;
  }

  void markAsUrgent() {
    this._urgentData = true;
  }

  bool isConnected(String a, String b) =>  _playerInfoById.containsKey(a) ? _playerInfoById[a]!.isConnectedTo(b) : false;

  Set<ConnectionInfoProto> playerConnections(String a) => _playerInfoById.containsKey(a) ?
       Set.from(_playerInfoById[a]!.connectionInfo) : Set.identity();

  void reset() {
    _gameStateProto = GameStateProto();
    _playerInfoById = {};
    markAsUrgent();
  }

  bool isInGame(String id) {
    return _playerInfoById.containsKey(id);
  }

  bool hasWinner() {
    return gameStateProto.winnerPlayerId != "";
  }

  bool hasCommander() {
    return gameStateProto.actingCommanderId != "";
  }

  bool isAtMaxPlayers() {
    return gameStateProto.playerInfo.length >= maxPlayers;
  }

  List<PlayerInfoProto> playerInfoList() => new List.from(_gameStateProto.playerInfo);

  void addPlayerInfo(PlayerInfoProto info) {
    if (_playerInfoById.containsKey(info.connectionId)) {
      log.severe("Attempt to add playerInfo already in GameState! Not adding ${info}");
      return;
    }
    info.addedToGameEpochMillis = Int64(new DateTime.now().millisecondsSinceEpoch);
    _gameStateProto.playerInfo.add(info);
    _playerInfoById[info.connectionId] = info;
    KeyState? existingKeyState = _playerKeyStateById[info.connectionId];
    if (existingKeyState == null) {
      _playerKeyStateById[info.connectionId] = KeyState.remote();
    }
    _urgentData = true;
  }


  static bool updateContainsPlayerWithId(GameStateProto gameState, String id) {
    for (PlayerInfoProto info in gameState.playerInfo) {
      if (info.connectionId == id) {
        return true;
      }
    }
    return false;
  }

  updateFromMap(GameStateProto gameState) {
    Map<String, PlayerInfoProto> byId = {};
    for (PlayerInfoProto info in gameState.playerInfo) {
      byId[info.connectionId] = info;
      if (_playerKeyStateById[info.connectionId] == null) {
        _playerKeyStateById[info.connectionId] = KeyState.remote();
      }
    }
    // If something is removed, store it away.
    for (String existingPlayer in _playerInfoById.keys) {
      if (!byId.containsKey(existingPlayer)) {
        _removedPlayers[existingPlayer] = _playerInfoById[existingPlayer]!;
      }
    }
    _playerInfoById = byId;
    _gameStateProto = gameState;
  }

  PlayerInfoProto? removeByConnectionId(WormWorld world, String id) {
    for (int i = _gameStateProto.playerInfo.length - 1; i >= 0; i--) {
      PlayerInfoProto info = _gameStateProto.playerInfo[i];
      if (info.connectionId == id) {
        _gameStateProto.playerInfo.removeAt(i);
        _playerInfoById.remove(info.connectionId);
        world.hudMessages.display("${info.name} disconnected");
        world.network().sendMessage("${info.name} disconnected", id);
        // This code runs under the assumption that we are acting server.
        // That means we have to do something about the dead servers sprite.
        // Never mutate or remove our own local playerSprite if an ID collided.
        if (info.spriteId != world.playerSprite?.networkId) {
          Sprite? sprite = _spriteIndex[info.spriteId];
          // The game engine will not remove things if the REMOTE NetworkType.
          // So make the old servers sprite REMOTE_FORWARD.
          sprite?.networkType = NetworkType.REMOTE_FORWARD;
          world.removeSprite(info.spriteId);
          removeOwnedProjectilesForPlayer(world, info);
        }
        return info;
      }
    }
    log.info("Connection $id not in GameState, nothing to remove.");
    return null;
  }

  /// Removes all projectiles, sub-projectiles, and ropes owned by [info] from [world].
  void removeOwnedProjectilesForPlayer(WormWorld world, PlayerInfoProto info) {
    void removeIfOwned(Sprite? sprite) {
      if (sprite == null || sprite is LocalPlayerSprite || sprite is Powerup) {
        return;
      }
      if (sprite is MovingSprite &&
          (sprite.owner?.networkId == info.spriteId ||
              (sprite is Rope && sprite.ownerId == info.connectionId))) {
        sprite.collision = false;
        sprite.remove = true;
        if (sprite.networkId != null) {
          world.removeSprite(sprite.networkId!);
        }
      }
    }

    for (int id in List.from(_spriteIndex.spriteIds())) {
      removeIfOwned(_spriteIndex[id]);
    }
    for (Sprite pending
        in List.from(_spriteIndex.pendingSprites() ?? const <Sprite>[])) {
      removeIfOwned(pending);
    }
  }

  /**
   * Converts the world sprite state for us to become server.
   */
  void ensureGameUuid() {
    if (!_gameStateProto.hasGameUuid() || _gameStateProto.gameUuid.isEmpty) {
      _gameStateProto.gameUuid = const Uuid().v4();
    }
  }

  convertToServer(WormWorld world, var selfConnectionId) {
    ensureGameUuid();
    _gameStateProto.actingCommanderId = selfConnectionId;
    for (int i = _gameStateProto.playerInfo.length - 1; i >= 0; i--) {
      PlayerInfoProto info = _gameStateProto.playerInfo[i];
      // Convert self info to server.
      if (info.connectionId != selfConnectionId) {
        // Convert other players.
        ConnectionWrapper? connection =
            world.network().peer.connections[info.connectionId];
        if (connection == null || !connection.isActiveConnection()) {
          // Connection isn't there or never opened :( Remove unreachable player.
          removeByConnectionId(world, info.connectionId);
        }
      }
    }
  }

  PlayerInfoProto? playerInfoByConnectionId(String id) {
    return _playerInfoById[id];
  }

  PlayerInfoProto? getRemovedPlayerInfo(String id) {
    return _removedPlayers[id];
  }

  PlayerInfoProto? maybePlayerInfoBySpriteId(int id) {
    for (PlayerInfoProto info in _gameStateProto.playerInfo) {
      if (info.spriteId == id) {
        return info;
      }
    }
    return null;
  }

  PlayerInfoProto playerInfoBySpriteId(int id) {
    PlayerInfoProto? info = maybePlayerInfoBySpriteId(id);
    if (info != null) {
      return info;
    }
    throw "Can't find player for sprite $id";
  }

  int getNextUsablePlayerSpriteId(WormWorld world) {
    int id = ID_OFFSET_FOR_NEW_CLIENT +
        world.spriteNetworkId +
        _gameStateProto.playerInfo.length * ID_OFFSET_FOR_NEW_CLIENT;
    // Make sure we don't pick an ID already used in SpriteIndex, pending sprites,
    // our own playerSprite, or another player in GameState.
    while (world.spriteIndex.hasSprite(id) ||
        world.spriteIndex.getPendingSprite(id) != null ||
        world.playerSprite?.networkId == id ||
        maybePlayerInfoBySpriteId(id) != null) {
      id = id + ID_OFFSET_FOR_NEW_CLIENT;
    }
    return id;
  }

  /// Returns `true` when [connectionId] holds the sole top score in this
  /// game and leads the second-highest player by at least [margin] points
  /// (requires at least 2 players in `GameState`).
  bool isLeadingByAtLeast(String connectionId, [int margin = 2]) {
    final List<PlayerInfoProto> players = playerInfoList();
    if (players.length < 2) {
      return false;
    }
    PlayerInfoProto? target;
    int secondBest = -0x7fffffff;
    for (final PlayerInfoProto p in players) {
      if (p.connectionId == connectionId) {
        target = p;
      } else if (p.score > secondBest) {
        secondBest = p.score;
      }
    }
    if (target == null) {
      return false;
    }
    return target.score - secondBest >= margin;
  }

  String toString() {
    return "GameState: ${_gameStateProto.toDebugString()}";
  }
}
