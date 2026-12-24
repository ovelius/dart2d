import 'package:dart2d/net/state_updates.pb.dart';
import 'package:injectable/injectable.dart';
import 'package:logging/logging.dart' show Logger;
import 'package:dart2d/util/hud_messages.dart';
import 'package:dart2d/util/mobile_controls.dart';
import 'package:dart2d/phys/vec2.dart';
import 'package:dart2d/util/gamestate.dart';
import 'package:dart2d/sprites/sprites.dart';
import 'package:dart2d/worlds/worm_world.dart';
import 'package:dart2d/worlds/world_util.dart';
import 'package:dart2d/net/net.dart';
import 'package:dart2d/worlds/byteworld.dart';

@Injectable()
class WorldListener {
  final Logger log = new Logger('WorldListener');
  late WormWorld _world;
  ByteWorld _byteWorld;
  GameState _gameState;
  PacketListenerBindings _packetListenerBindings;
  Network _network;
  MobileControls _mobileControls;
  HudMessages hudMessages;

  WorldListener(this._packetListenerBindings, this._byteWorld, this._gameState, this._network, this.hudMessages, this._mobileControls) {
    _packetListenerBindings.bindHandler(StateUpdate_Update.commanderGameReply, _handleServerReply);
    _packetListenerBindings.bindHandler(StateUpdate_Update.clientPlayerSpec, _handleClientConnect);
    _packetListenerBindings.bindHandler(StateUpdate_Update.spriteRemoval, (ConnectionWrapper c, StateUpdate update) {
      if (c.isValidGameConnection()) {
        _world.spriteIndex.markNetworkRemoved(update.spriteRemoval);
        _world.removeSprite(update.spriteRemoval);
      }
    });
    _packetListenerBindings.bindHandler(StateUpdate_Update.byteWorldDestruction, (ConnectionWrapper c, StateUpdate update) {
      if (c.isValidGameConnection()) {
        if (_world.byteWorld.byteWorldReady()) {
          _world.clearFromNetworkUpdate(update.byteWorldDestruction);
        } else {
          log.info("Buffering byteworld destruction");
          _world.loader.bufferedByteWorldOps.add(update.byteWorldDestruction);
        }
      }
    });
    _packetListenerBindings.bindHandler(StateUpdate_Update.byteWorldDraw, (ConnectionWrapper c, StateUpdate data) {
      if (c.isValidGameConnection()) {
        if (_world.byteWorld.byteWorldReady()) {
          _byteWorld.drawFromNetworkUpdate(data.byteWorldDraw);
        } else {
          _world.loader.bufferedByteWorldOps.add(data.byteWorldDraw);
          log.info("Buffering byteworld draw");
        }
      }
    });
    _packetListenerBindings.bindHandler(StateUpdate_Update.particleEffects, (ConnectionWrapper c, StateUpdate data) {
      if (c.isValidGameConnection()) {
        _world.addParticlesFromNetworkData(data);
      }
    });
    _packetListenerBindings.bindHandler(StateUpdate_Update.clientEnter, (ConnectionWrapper c, StateUpdate data) {
      if (!_network.isCommander()) {
        log.info(
            "Not commander; ignoring clientEnter from ${c.id} and forwarding current GameState (commander=${_gameState.gameStateProto.actingCommanderId}).");
        _forwardActualCommanderState(c);
        return;
      }
      GameState game = _gameState;
      PlayerInfoProto? info = game.playerInfoByConnectionId(c.id);
      if (info == null) {
        log.info("Ignoring clientEnter from ${c.id} not yet in GameState.");
        return;
      }
      info.inGame = true;
      final Sprite? playerSprite = _world.spriteIndex[info.spriteId] ??
          _world.spriteIndex.getPendingSprite(info.spriteId);
      // `playerSprite` is `Sprite?` (may be null if not yet spawned or another
      // sprite type), so narrow to `LocalPlayerSprite` before resetting health,
      // shield, and collision when the client enters the game.
      if (playerSprite is LocalPlayerSprite) {
        playerSprite.health = LocalPlayerSprite.MAX_HEALTH;
        playerSprite.shieldPoints = 0;
        playerSprite.collision = true;
        playerSprite.velocity = Vec2.ZERO;
        playerSprite.acceleration = Vec2.ZERO;
      }
      game.markAsUrgent();
    });

  }

  setWorld(WormWorld world) {
    _world = world;
  }

  _handleServerReply(ConnectionWrapper connection, StateUpdate data) {
    if (!connection.isValidGameConnection()) {
      CommanderGameReply reply = data.commanderGameReply;
      switch (reply.challengeReply) {
        case CommanderGameReply_ChallengeReply.REJECT_ENDED:
          // Apply the commander's final GameState so the joiner can display the win screen.
          if (reply.hasGameState()) {
            _gameState.updateFromMap(reply.gameState);
      _world.syncSandboxModeFromGameState();
          }
          hudMessages.display("Game has ended");
          connection.close("Rejected by commander ${reply.challengeReply}");
          return;
        case CommanderGameReply_ChallengeReply.REJECT_FULL:
          _world.loader.lobbyNavigator
              .clearRemoteSelectedWorldIfOwnedBy(connection.id);
          connection.close("Rejected by commander ${reply.challengeReply}");
          return;
        default:
      }
      if (_network.isCommander() && _world.loader.completed()) {
        log.info("Ignoring stale server reply from ${connection.id} while commander.");
        return;
      }
      hudMessages.display("Got server challenge from ${connection.id}");
      _gameState.updateFromMap(reply.gameState);
      _world.syncSandboxModeFromGameState();
      Vec2 position = Vec2.fromProto(reply.startingPosition);
      _world.createLocalClient(reply.spriteIndexStart, position);
      connection.setHandshakeReceived();
      _world.connectToAllPeersInGameState();
    } else {
      log.warning("Duplicate handshake received from ${connection}!");
    }
  }

  /// Replies to a stale clientEnter / clientConnect with our current GameState
  /// so the joining peer learns the actual actingCommanderId instead of looping.
  void _forwardActualCommanderState(ConnectionWrapper connection) {
    if (_network.pendingCommandTransfer() == null && _gameState.hasCommander()) {
      connection.sendSingleUpdate(StateUpdate()
        ..gameState = _gameState.gameStateProto
        ..attachUniqueDataReceipt(connection));
    }
  }

  _handleClientConnect(ConnectionWrapper connection, StateUpdate data) {
    ClientPlayerSpec spec = data.clientPlayerSpec;
    CommanderGameReply reply = CommanderGameReply();
    StateUpdate updateReply = StateUpdate()
      ..commanderGameReply = reply
      ..attachUniqueDataReceipt(connection);
    if (!_world.loader.completed()) {
      log.info("Got client enter before loading completed, dropping");
      return;
    }
    if (!_network.isCommander() || _network.pendingCommandTransfer() != null) {
      log.info(
          "Not active commander; ignoring client connect from ${connection.id} and forwarding current GameState (commander=${_gameState.gameStateProto.actingCommanderId}).");
      _forwardActualCommanderState(connection);
      return;
    }
    final PlayerInfoProto? existingInfo =
        _gameState.playerInfoByConnectionId(connection.id);
    if (existingInfo != null) {
      if (existingInfo.inGame && connection.isValidGameConnection()) {
        log.warning(
            "Duplicate handshake received from ${connection}; resending reply.");
      }
      // Joining/reconnecting client is already in GameState (e.g. after command
      // transfer or an asymmetric rematch reset), so resend CommanderGameReply.
      final int spriteId = existingInfo.spriteId;
      final int spriteIndex = spec.playerImageId;
      existingInfo.name = spec.name;
      Sprite? existingSprite = _world.spriteIndex[spriteId] ??
          _world.spriteIndex.getPendingSprite(spriteId);
      Vec2 position;
      if (existingSprite is LocalPlayerSprite) {
        position = existingSprite.position;
        existingSprite.networkType = NetworkType.REMOTE_FORWARD;
        existingSprite.ownerId = connection.id;
      } else {
        position = findPlayerSpawnPoint(
            _world, LocalPlayerSprite.DEFAULT_PLAYER_SIZE, existingInfo);
        LocalPlayerSprite sprite = new LocalPlayerSprite(
            _world, _world.imageIndex(), _mobileControls, existingInfo, position, spriteIndex);
        _world.adjustPlayerSprite(sprite, spriteIndex);
        sprite.networkType = NetworkType.REMOTE_FORWARD;
        sprite.networkId = spriteId;
        sprite.ownerId = connection.id;
        _world.addSprite(sprite);
      }
      reply.spriteIndexStart = spriteId;
      reply.startingPosition = position.toProto();
      reply.gameState = _gameState.gameStateProto;
      connection.sendSingleUpdate(updateReply);
      connection.setHandshakeReceived();
      return;
    }
    if (connection.isValidGameConnection()) {
      log.warning(
          "Duplicate handshake received from ${connection} with missing playerInfo; resetting stale handshake.");
      connection.resetHandshakeReceived();
    }
    if (_gameState.isAtMaxPlayers()) {
      reply.challengeReply = CommanderGameReply_ChallengeReply.REJECT_FULL;
      connection.sendSingleUpdate(updateReply);
      // Mark as closed.
      connection.close("Game full");
      return;
    }
    if (_gameState.hasWinner()) {
      reply.challengeReply = CommanderGameReply_ChallengeReply.REJECT_ENDED;
      reply.gameState = _gameState.gameStateProto;
      connection.sendSingleUpdate(updateReply);
      // Mark as closed; both sides return to PLAYER_SELECT after the win screen.
      connection.close("Game over");
      return;
    }
    // If an in-process local bot is active, remove it immediately so the
    // joining human player gets its slot and no bot lingers in multiplayer.
    if (_world.hasLocalBot) {
      _world.removeLocalBot(
          reason: "${_world.localBotName} left to make room for ${spec.name}.");
    }
    // Consider the client CLIENT_PLAYER_SPEC as the client having seen
    // the latest keyframe.
    // It will anyway get the keyframe from our response.
    int spriteId = _network.gameState.getNextUsablePlayerSpriteId(_world);
    int spriteIndex = spec.playerImageId;
    PlayerInfoProto info = new PlayerInfoProto()
      ..name = spec.name
      ..connectionId = connection.id
      ..spriteId = spriteId;
    _network.gameState.addPlayerInfo(info);

    Vec2 position = findPlayerSpawnPoint(
        _world, LocalPlayerSprite.DEFAULT_PLAYER_SIZE, info);

    LocalPlayerSprite sprite = new LocalPlayerSprite(_world, _world.imageIndex(), _mobileControls, info, position, spriteIndex);
    _world.adjustPlayerSprite(sprite, spriteIndex);

    sprite.networkType = NetworkType.REMOTE_FORWARD;
    sprite.networkId = spriteId;
    sprite.ownerId = connection.id;
    _world.addSprite(sprite);

    _world.displayHudMessageAndSendToNetwork("${spec.name} connected.");
    // Send updates gamestate here.
    reply.spriteIndexStart = spriteId;
    reply.startingPosition = position.toProto();
    reply.gameState = _gameState.gameStateProto;

    connection.sendSingleUpdate(updateReply);

    connection.setHandshakeReceived();
    // We don't expect any more players, disconnect the peer.
    if (_network.peer.connectedToServer() && _gameState.isAtMaxPlayers()) {
      _network.peer.disconnect();
    }
  }
}
