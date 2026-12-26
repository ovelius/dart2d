import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:clock/clock.dart';
import 'package:dart2d/net/connection.dart';
import 'package:dart2d/res/sounds.dart';
import 'package:dart2d/worlds/powerup_manager.dart';
import 'package:dart2d/util/death_clip_uploader.dart';
import 'package:dart2d/util/firebase_interop.dart';
import 'package:dart2d/util/player_stats_store.dart';
import 'package:dart2d/util/util.dart';
import 'package:dart2d/worlds/world.dart';
import 'package:dart2d/worlds/world_listener.dart';
import 'package:injectable/injectable.dart';
import 'package:logging/logging.dart' show Logger;
import 'package:dart2d/res/imageindex.dart';
import 'package:dart2d/bindings/annotations.dart';
import 'package:dart2d/sprites/sprites.dart';
import 'package:dart2d/phys/spatial_grid.dart';
import 'package:dart2d/phys/phys.dart';
import 'package:dart2d/phys/vec2.dart';
import 'package:dart2d/net/chunk_helper.dart';
import 'package:dart2d/net/death_clip_transfer.dart';
import 'package:dart2d/net/network.dart';
import 'package:dart2d/net/helpers.dart';
import 'package:web/web.dart';
import '../net/state_updates.pb.dart';
import 'byteworld.dart';
import 'loader.dart';
import 'world_generator.dart';
import 'world_themes.dart';
import 'world_util.dart';
import 'dart:math';
import 'lobby_navigator.dart';

@Singleton(scope: 'world')
class WormWorld extends World {
  // If the player gives no input for this amount of time we reload the page.
  // We don't want idle players! And players idle att the title screen will
  // actually serve as resource hosts :D
  static final Duration RELOAD_TIMEOUT = new Duration(minutes: 8);
  final Logger log = new Logger('WormWorld');
  late Loader loader;
  late SpriteIndex spriteIndex;
  late ImageIndex _imageIndex;
  late Function _reloadFunction;
  late MobileControls _mobileControls;
  MobileControls get mobileControls => _mobileControls;
  late FpsCounter _drawFps;
  late Network _network;
  late ConfigParams _configParams;
  late LocalStorage _localStorage;
  late GaReporter _gaReporter;
  late PowerupManager _powerupManager;
  late DeathScoreReporter _deathScoreReporter;
  late KeyState localKeyState;
  late HudMessages hudMessages;
  late PacketListenerBindings _packetListenerBindings;
  PacketListenerBindings get packetListenerBindings => _packetListenerBindings;
  late CanvasRenderingContext2D _canvas;
  late Sounds _sounds;
  late ChunkHelper _chunkHelper;
  Vec2 viewPoint = new Vec2();
  Vec2 halfWorld = new Vec2();
  ByteWorld byteWorld;
  Vec2 gravity = new Vec2(0.0, 300.0);
  late SpatialGrid _spatialGrid;

  late int _width, _height;
  double _skyTime = 0.0;
  int _frameDebrisEffectCount = 0;

  // Death camera state: smoothly zooms out to reveal the full battlefield,
  // then zooms back in on the new spawn location until the player spawns.
  double _cameraZoom = 1.0;
  double _deathCameraElapsed = 0.0;
  bool _inDeathCamera = false;
  Vec2 _cameraCenter = new Vec2();

  double get cameraZoom => _cameraZoom;

  WormWorld(
      this._network,
      this.loader,
      @Named(RELOAD_FUNCTION) Function reloadFunction,
      KeyState localKeyState,
      WorldCanvas canvasElement,
      LocalStorage storage,
      FpsCounter serverFrameCounter,
      SpriteIndex spriteIndex,
      this._imageIndex,
      this._configParams,
      this._powerupManager,
      this._deathScoreReporter,
      this._gaReporter,
      this._sounds,
      ChunkHelper chunkHelper,
      this.byteWorld,
      HudMessages hudMessages,
      WorldListener worldListener,
      this._mobileControls,
      PacketListenerBindings packetListenerBindings) {
    this._reloadFunction = reloadFunction;
    this._localStorage = storage;
    this._drawFps = serverFrameCounter;
    this._width = canvasElement.width;
    this._height = canvasElement.height;
    this._canvas = canvasElement.context2D;
    halfWorld = new Vec2(this.width() / 2, this.height() / 2 );
    this.spriteIndex = spriteIndex;
    this._packetListenerBindings = packetListenerBindings;
    this.localKeyState = localKeyState;
    localKeyState.world = this;
    localKeyState.registerGenericListener((e) {
      if (playerSprite?.isMappedKey(e) == false) {
        invalidKeysPressed++;
        if (invalidKeysPressed > 2) {
          controlHelperTime = 4.0;
        }
      } else {
        invalidKeysPressed = 0;
      }
    });
    this.hudMessages = hudMessages;
    this.mobileControls.onSendEmoji = sendReactionEmoji;
    this.mobileControls.onSendChat = sendChatMessage;
    this.mobileControls.onLeaveGame = showLeaveGameModal;
    this.mobileControls.onAddPlayers = showAddPlayersModal;
    this.mobileControls.isWeaponSelectorOpen = () =>
        (playerSprite?.weaponState?.changeTime ?? 0.0) > 0.0 &&
        (playerSprite?.drawWeaponHelpers() ?? false);
    this.mobileControls.listenForTouch((int x, int y) {
      if (_winScreenActive && !deathClipRecorder.isOverlayOpen) {
        final Point<double> pt = Point<double>(x.toDouble(), y.toDouble());
        for (final MapEntry<String, Rectangle<double>> entry
            in winDeathPlayButtonRects.entries) {
          if (entry.value.containsPoint(pt)) {
            playDeathClipForPlayer(entry.key);
            return;
          }
        }
        final bool showRematch =
            _network.getGameState().playerInfoList().length >= 2;
        if (winContinueButtonRect(_width, _height, showRematch: showRematch)
            .containsPoint(pt)) {
          continueFromWinScreen();
        } else if (showRematch &&
            winRematchButtonRect(_width, _height).containsPoint(pt)) {
          requestRematchFromWinScreen();
        }
      }
    });
    this.hudMessages.userMessageFilter =
        (StateUpdate update) => _network.matchesActiveGameUuid(update);
    this._packetListenerBindings.bindHandler(StateUpdate_Update.userMessage,
        (ConnectionWrapper connection, StateUpdate stateUpdate) {
      if (!_network.matchesActiveGameUuid(stateUpdate)) {
        return;
      }
      _handleRemoteUserMessage(connection.id, stateUpdate.userMessage);
    });
    this._packetListenerBindings.bindHandler(
        StateUpdate_Update.playerUiAction,
        (ConnectionWrapper connection, StateUpdate stateUpdate) {
      _handleRemoteUiAction(connection.id, stateUpdate.playerUiAction);
    });
    this._network.world = this;
    this._chunkHelper = chunkHelper;
    this.deathClipTransfer = DeathClipTransferManager(
      this._network,
      this.deathClipRecorder,
      this._packetListenerBindings,
    );
    if (this._configParams.getBool(ConfigParam.SANDBOX)) {
      this._network.gameState.gameStateProto.sandboxMode = true;
    }
    syncSandboxModeFromGameState();
    worldListener.setWorld(this);
    this._spatialGrid = new SpatialGrid(128.0);
    this.loader.lobbyNavigator.registerRollbackHandler(
        (String winnerId, String winnerMapName) {
      this.rollbackToRemoteMapSelection(winnerId, winnerMapName);
    });
  }

  final Map<String, DateTime> _lastEmojiBubbleFromPeer = <String, DateTime>{};
  final Map<String, DateTime> _lastChatBubbleFromPeer = <String, DateTime>{};

  void sendReactionEmoji(String emoji) {
    final LocalPlayerSprite? self = playerSprite;
    if (self == null || !self.inGame() || !REACTION_EMOJIS.contains(emoji)) {
      return;
    }
    final String msg = formatEmojiUserMessage(self.info.name, emoji);
    hudMessages.displayEmoji(
      self.info.connectionId,
      self.info.name,
      emoji,
      playerImage: imageIndex().getImageById(self.imageId),
      playerFrames: self.frames,
    );
    self.showEmoji(emoji);
    _deathScoreReporter.recordEmojiTaunt(
      playerId: self.info.connectionId,
      emoji: emoji,
    );
    _network.sendMessage(msg);
  }

  void sendChatMessage(String text) {
    final LocalPlayerSprite? self = playerSprite;
    final String trimmed = text.trim();
    if (self == null || !self.inGame() || trimmed.isEmpty) {
      return;
    }
    final String capped = trimmed.length > MAX_CHAT_TEXT_LENGTH
        ? trimmed.substring(0, MAX_CHAT_TEXT_LENGTH)
        : trimmed;
    final String msg = formatChatUserMessage(self.info.name, capped);
    hudMessages.display(msg);
    self.showChatMessage(capped);
    _network.sendMessage(msg);
  }

  LocalPlayerSprite? _findPlayerSpriteForMessage(
      String connectionId, String senderName,
      {bool allowConnectionFallback = true}) {
    for (final PlayerInfoProto info in _network.gameState.playerInfoList()) {
      if (senderName.isNotEmpty && info.name == senderName) {
        final Sprite? s = spriteIndex[info.spriteId];
        if (s is LocalPlayerSprite) {
          return s;
        }
      }
    }
    if (!allowConnectionFallback) {
      return null;
    }
    final PlayerInfoProto? direct =
        _network.gameState.playerInfoByConnectionId(connectionId);
    if (direct != null) {
      final Sprite? s = spriteIndex[direct.spriteId];
      if (s is LocalPlayerSprite) {
        return s;
      }
    }
    return null;
  }

  void _handleRemoteUiAction(
      String connectionId, PlayerUiAction uiAction) {
    switch (uiAction.action) {
      case PlayerUiAction_UiAction.WORLD_SELECT:
        return;
      case PlayerUiAction_UiAction.REMATCH_VOTE:
        final String voterId = uiAction.connectionId.isNotEmpty
            ? uiAction.connectionId
            : connectionId;
        if (voterId.isNotEmpty && _rematchVoterIds.add(voterId)) {
          checkAllRematchVotes();
        }
        return;
      case PlayerUiAction_UiAction.REMATCH_START:
        if (_winScreenActive) {
          hudMessages.display(REMATCH_START_MESSAGE);
          restartSameLevelForRematch();
        }
        return;
      case PlayerUiAction_UiAction.DEATH_CLIP_READY:
        if (_network.isCommander()) {
          final String clipOwnerId = uiAction.connectionId.isNotEmpty
              ? uiAction.connectionId
              : connectionId;
          final PlayerInfoProto? info =
              _network.gameState.playerInfoByConnectionId(clipOwnerId);
          if (info != null && !info.hasDeathClip) {
            info.hasDeathClip = true;
            _network.gameState.markAsUrgent();
          }
        }
        return;
    }
  }

  void _handleRemoteUserMessage(String connectionId, String message) {
    final DateTime now = clock.now();
    final String? emoji = extractReactionEmoji(message);
    if (emoji != null) {
      final DateTime? prev = _lastEmojiBubbleFromPeer[connectionId];
      if (prev != null && now.difference(prev) < EMOJI_RECEIVE_COOLDOWN) {
        return;
      }
      _lastEmojiBubbleFromPeer[connectionId] = now;
      final int sep = message.lastIndexOf(': ');
      final String senderName = sep > 0 ? message.substring(0, sep) : '';
      final LocalPlayerSprite? target =
          _findPlayerSpriteForMessage(connectionId, senderName);
      target?.showEmoji(emoji);
      _deathScoreReporter.recordEmojiTaunt(
        playerId: target?.info.connectionId ?? connectionId,
        emoji: emoji,
      );
      return;
    }

    final chat = extractChatMessage(message);
    if (chat == null) {
      return;
    }
    final DateTime? prevChat = _lastChatBubbleFromPeer[connectionId];
    if (prevChat != null && now.difference(prevChat) < CHAT_RECEIVE_COOLDOWN) {
      return;
    }
    // Require exact senderName match so system notices never trigger chat bubbles.
    final LocalPlayerSprite? target = _findPlayerSpriteForMessage(
      connectionId,
      chat.senderName,
      allowConnectionFallback: false,
    );
    if (target != null) {
      _lastChatBubbleFromPeer[connectionId] = now;
      target.showChatMessage(chat.text);
    }
  }
  
  // Skip projectile fast-forward below 5ms one-way delay (localhost/LAN or no
  // RTT sample yet): at <5ms a projectile moves ~1-2px, well under a 60fps frame.
  static const int MIN_PROJECTILE_FAST_FORWARD_MILLIS = 5;
  // Cap fast-forward at 100ms one-way delay (200ms RTT) so normal internet play
  // is compensated without letting laggy links teleport projectiles on spawn.
  static const int MAX_PROJECTILE_FAST_FORWARD_MILLIS = 100;
  // Sub-step fast-forward in <= 60fps (~16.67ms) slices with per-step collision
  // checks so fast projectiles (~500 px/s) don't tunnel through worms or thin walls.
  static const double MAX_FAST_FORWARD_STEP_SECONDS = 1.0 / 60.0;

  double fastForwardSecondsForPlayer(LocalPlayerSprite owner) {
    final String ownerId = owner.info.connectionId;
    if (ownerId.isEmpty || ownerId == _network.peer.id) {
      return 0.0;
    }
    final ConnectionWrapper? conn = _network.peer.connections[ownerId];
    if (conn == null) {
      return 0.0;
    }
    final int oneWayMillis = conn.oneWayDelay().inMilliseconds;
    if (oneWayMillis < MIN_PROJECTILE_FAST_FORWARD_MILLIS) {
      return 0.0;
    }
    return min(oneWayMillis, MAX_PROJECTILE_FAST_FORWARD_MILLIS) / 1000.0;
  }

  /// Fast-forwards newly fired sprites queued since [startIndex] by up to
  /// [totalSeconds] in sub-steps of [MAX_FAST_FORWARD_STEP_SECONDS], checking
  /// collisions at the spawn point first and after each sub-step.
  void fastForwardPendingSprites(int startIndex, double totalSeconds) {
    if (totalSeconds <= 0.0) {
      return;
    }
    final List<Sprite> spawned = spriteIndex.waitingSpritesFrom(startIndex);
    if (spawned.isEmpty) {
      return;
    }
    // Check collision at the spawn point before advancing.
    for (final Sprite s in spawned) {
      if (s is MovingSprite && !s.remove) {
        checkSpriteCollisions(s, 0.0, dedupeById: false);
      }
    }
    double remaining = totalSeconds;
    while (remaining > 0.0) {
      final double step = min(remaining, MAX_FAST_FORWARD_STEP_SECONDS);
      remaining -= step;
      bool anyAlive = false;
      for (final Sprite s in spawned) {
        if (s is! MovingSprite || s.remove) {
          continue;
        }
        anyAlive = true;
        s.frame(step, 1, gravity);
        checkSpriteCollisions(s, step, dedupeById: false);
      }
      if (!anyAlive) {
        break;
      }
    }
    for (final Sprite s in spawned) {
      if (s is MovingSprite && s.remove) {
        spriteIndex.removeWaitingSprite(s);
      }
    }
  }

  void collisionCheck(int networkId, duration) {
    Sprite? sprite = spriteIndex[networkId];
    if (sprite is MovingSprite) {
      checkSpriteCollisions(sprite, duration.toDouble(), dedupeById: true);
    }
  }

  void checkSpriteCollisions(MovingSprite sprite, double duration,
      {bool dedupeById = true}) {
    if (sprite.collision) {
      if (_network.isCommander() || sprite.networkType == NetworkType.LOCAL) {
        for (var otherSprite in _spatialGrid.query(sprite)) {
          if (otherSprite is MovingSprite && !identical(otherSprite, sprite)) {
            // Allow a local Rope to attach to any active MovingSprite (players, powerups, projectiles, etc.),
            // even when otherSprite.collision is false (e.g. non-commander clients disable collision on
            // remote players because they lack collision authority for them).
            if (!otherSprite.collision &&
                !(sprite is Rope &&
                    (otherSprite is! LocalPlayerSprite ||
                        otherSprite.inGame()))) {
              continue;
            }
            // Avoid duplicate checks, but only if server.
            if (dedupeById &&
                _network.isCommander() &&
                (sprite.networkId ?? 0) >= (otherSprite.networkId ?? 0)) {
              continue;
            }
            if (collision(sprite, otherSprite, duration)) {
              sprite.collide(otherSprite, null, null);
              otherSprite.collide(sprite, null, null);
            }
          }
        }
      }

        int worldCollisionAngles = _worldCollisionAngles(sprite);
        if (worldCollisionAngles != 0) {
          sprite.collide(null, byteWorld, worldCollisionAngles);
        }
        
        // Out of bounds check.
        bool outOfBounds = false;
        if (sprite.position.x + sprite.size.x > byteWorld.width) {
          sprite.collide(null, byteWorld, MovingSprite.DIR_RIGHT);
          sprite.position.x = byteWorld.width - sprite.size.x;
          outOfBounds = true;
        }
        if (sprite.position.x < 0) {
          sprite.collide(null, byteWorld, MovingSprite.DIR_LEFT);
          sprite.position.x = 0.0;
          outOfBounds = true;
        }
        if (sprite.position.y + sprite.size.y > byteWorld.height) {
          sprite.collide(null, byteWorld, MovingSprite.DIR_BELOW);
          sprite.position.y = byteWorld.height - sprite.size.y;
          outOfBounds = true;
        }
        if (sprite.position.y < 0) {
          sprite.collide(null, byteWorld, MovingSprite.DIR_ABOVE);
          outOfBounds = true;
        }

        if (sprite.removeOutOfBounds && outOfBounds) {
          sprite.remove = true;
        }
      }
  }

  int _worldCollisionAngles(Sprite sprite) {
    int xStart = sprite.position.x.toInt();
    int xWidth = sprite.size.x.toInt();
    int yStart = sprite.position.y.toInt();
    int yHeight = sprite.size.y.toInt();

    int collisionAngles = 0;
    for (int x = 0; x < xWidth; x++) {
      if (byteWorld.isSolid(xStart + x, yStart)) {
        collisionAngles |= MovingSprite.DIR_ABOVE;
      }
      if (byteWorld.isSolid(xStart + x, yStart + yHeight - 1)) {
        collisionAngles |= MovingSprite.DIR_BELOW;
      }
    }
    for (int y = 0; y < yHeight; y++) {
      if (byteWorld.isSolid(xStart, yStart + y)) {
        collisionAngles |= MovingSprite.DIR_LEFT;
      }
      if (byteWorld.isSolid(xStart + xWidth - 1, yStart + y)) {
        collisionAngles |= MovingSprite.DIR_RIGHT;
      }
    }
    return collisionAngles;
  }

  void connectTo(var id, [String? name = null, bool startGame = true]) {
    _network.peer.connectTo(id);
    _network.gameState.gameStateProto.actingCommanderId = "";
    if (startGame) {
      _network.findActiveGameConnection();
      ConnectionWrapper? serverConnection = _network.getServerConnection();
      if (serverConnection == null) {
        throw new StateError("No server connection, can't connect to game :S Got ${_network.safeActiveConnections()}");
      }

      int playerSpriteId = _imageIndex.getImageIdByName(_localStorage['playerSprite']);
      serverConnection.connectToGame(
            name == null ? _localStorage['playerName'] : name, playerSpriteId);
    }
  }

  /**
   * Display a message in the world and send it to the network for remote display.
   */
  void displayHudMessageAndSendToNetwork(String message, [double? period]) {
    if (period == null) {
      hudMessages.display(message);
    } else {
      hudMessages.display(message, period);
    }
    _network.sendMessage(message);
  }

  bool loaderCompleted() => loader.completed();

  static const double AUTOBOT_WIN_CONTINUE_DELAY_SECONDS = 1.5;
  static const String REMATCH_VOTE_SUFFIX = " wants a rematch!";
  static const String REMATCH_START_MESSAGE = "Rematch starting!";
  static const double REMATCH_SYNC_INTERVAL_SECONDS = 0.5;
  bool _winScreenActive = false;
  double _autobotWinElapsedSeconds = 0.0;
  double _rematchSyncCooldown = 0.0;
  final Set<String> _rematchVoterIds = <String>{};

  bool get winScreenActive => _winScreenActive;
  Set<String> get rematchVoterIds => Set.unmodifiable(_rematchVoterIds);
  bool get localPlayerVotedRematch {
    final String id = _localPlayerConnectionId();
    return id.isNotEmpty && _rematchVoterIds.contains(id);
  }

  String _localPlayerConnectionId() {
    final String? peerId = _network.peer.id;
    if (peerId != null && peerId.isNotEmpty) {
      return peerId;
    }
    return playerSprite?.info.connectionId ?? "";
  }

  int _deathClipReadySentForScore = 0;

  void _syncLocalDeathClipAvailability() {
    if (!deathClipRecorder.hasLocalClip) {
      return;
    }
    final int score = deathClipRecorder.bestCapturedScore;
    if (score <= 0 || score <= _deathClipReadySentForScore) {
      return;
    }
    final String myId = _localPlayerConnectionId();
    if (myId.isEmpty) {
      return;
    }
    if (_network.isCommander()) {
      final PlayerInfoProto? myInfo =
          _network.gameState.playerInfoByConnectionId(myId);
      if (myInfo != null) {
        myInfo.hasDeathClip = true;
        _network.gameState.markAsUrgent();
        _deathClipReadySentForScore = score;
      }
      return;
    }
    final ConnectionWrapper? serverConn = _network.getServerConnection();
    if (serverConn != null && serverConn.isValidGameConnection()) {
      serverConn.sendSingleUpdate(
        StateUpdate()
          ..playerUiAction = (PlayerUiAction()
            ..action = PlayerUiAction_UiAction.DEATH_CLIP_READY
            ..connectionId = myId),
      );
      _deathClipReadySentForScore = score;
    }
  }

  /// Opens the fullscreen death replay modal for [playerId] (local or remote).
  void playDeathClipForPlayer(String playerId) {
    final PlayerInfoProto? info =
        _network.getGameState().playerInfoByConnectionId(playerId);
    final String playerName = info?.name ?? playerId;
    deathClipTransfer.requestClipForPlayer(playerId, playerName);
  }

  bool _statsSavedForMatch = false;
  late final PlayerStatsStore _playerStatsStore =
      PlayerStatsStore(_localStorage);

  void _resetMatchAndGuardianState() {
    removeLocalBot();
    _statsSavedForMatch = false;
    _winScreenActive = false;
    _autobotWinElapsedSeconds = 0.0;
    _rematchSyncCooldown = 0.0;
    _rematchVoterIds.clear();
    _deathClipReadySentForScore = 0;
    for (final PlayerInfoProto info in _network.getGameState().playerInfoList()) {
      info.hasDeathClip = false;
    }
    _powerupManager.reset();
    _deathScoreReporter.reset();
    deathClipTransfer.reset();
    deathClipRecorder.resetForNewMatch();
    deathClipUploader.resetForNewMatch();
    _desertMummySpawned = false;
    _desertTombBounds = null;
    _spookySkeletonSpawned = false;
    _spookyPumpkinBounds = null;
    _toylandTeddySpawned = false;
    _toylandTrainBounds = null;
    _volcanoTRexSpawned = false;
    _volcanoTRexBounds = null;
    _candyCakeSpawned = false;
    _candyDentistSignBounds = null;
    _lunarAlienSpawned = false;
    _lunarRocketBounds = null;
    _jungleTreeSpawned = false;
    _jungleTreeBounds = null;
  }

  void _sendRematchUiAction(
    PlayerUiAction_UiAction action, {
    required String voterId,
    String voterName = "",
  }) {
    final PlayerUiAction payload = PlayerUiAction()
      ..action = action
      ..connectionId = voterId;
    if (voterName.isNotEmpty) {
      payload.name = voterName;
    }
    final StateUpdate update = StateUpdate()
      ..dataReceipt = ("${action.name}_$voterId").hashCode
      ..playerUiAction = payload;
    _network.peer.sendDataWithKeyFramesToAll(
      GameStateUpdates()..stateUpdate.add(update),
    );
  }

  /// Records the local player's rematch vote on the win screen and notifies peers.
  void requestRematchFromWinScreen() {
    if (!_winScreenActive ||
        _network.getGameState().playerInfoList().length < 2) {
      return;
    }
    final String myId = _localPlayerConnectionId();
    if (myId.isEmpty || _rematchVoterIds.contains(myId)) {
      return;
    }
    _rematchVoterIds.add(myId);
    final String myName = playerSprite?.info.name ??
        _network.getGameState().playerInfoByConnectionId(myId)?.name ??
        "Player";
    final String msg = "$myName$REMATCH_VOTE_SUFFIX";
    hudMessages.display(msg);
    _network.sendMessage(msg);
    _sendRematchUiAction(
      PlayerUiAction_UiAction.REMATCH_VOTE,
      voterId: myId,
      voterName: myName,
    );
    _rematchSyncCooldown = REMATCH_SYNC_INTERVAL_SECONDS;
    checkAllRematchVotes();
  }

  /// Starts a rematch on the same level once every remaining player has voted.
  void checkAllRematchVotes() {
    if (!_winScreenActive || !_network.isCommander()) {
      return;
    }
    final List<PlayerInfoProto> players =
        _network.getGameState().playerInfoList();
    if (players.length >= 2 &&
        players.every((p) => _rematchVoterIds.contains(p.connectionId))) {
      _sendRematchUiAction(
        PlayerUiAction_UiAction.REMATCH_START,
        voterId: _localPlayerConnectionId(),
      );
      hudMessages.display(REMATCH_START_MESSAGE);
      restartSameLevelForRematch();
    }
  }

  /// Resets terrain, scores, sprites, and winner state to replay the same map.
  void restartSameLevelForRematch() {
    _resetMatchAndGuardianState();
    final GameState gs = _network.getGameState();
    final String mapName = gs.gameStateProto.mapName;
    final GeneratedWorldResult? generated =
        WorldGenerator.generateFromMapKey(mapName);
    final HTMLImageElement? worldImage =
        mapName.isNotEmpty && _imageIndex.imageNameIsLoaded(mapName)
            ? _imageIndex.getImageByName(mapName)
            : (_imageIndex.imageIsLoaded(ImageIndex.WORLD_IMAGE_INDEX)
                ? _imageIndex.getImageById(ImageIndex.WORLD_IMAGE_INDEX)
                : null);
    if (worldImage != null) {
      byteWorld.setWorldImage(
        worldImage,
        bedrockCanvas: generated?.bedrockCanvas,
        fromPngSnapshot: false,
      );
    }

    for (final int id in spriteIndex.spriteIds()) {
      final Sprite? s = spriteIndex[id];
      if (s == null) {
        continue;
      }
      if (s is LocalPlayerSprite) {
        s.info.deaths = 0;
        s.info.score = 0;
        s.clearKiller();
        s.spawnIn = 0.0;
        s.velocity = Vec2.ZERO;
        s.health = LocalPlayerSprite.MAX_HEALTH;
        s.collision = true;
        s.info.inGame = true;
        s.joinScoreScreenRemaining = 0.0;
        if (identical(s, playerSprite)) {
          s.position = findPlayerSpawnPoint(this, s.size, s.info);
        }
      } else {
        s.remove = true;
      }
    }

    gs.gameStateProto.winnerPlayerId = "";
    for (final PlayerInfoProto pInfo in gs.gameStateProto.playerInfo) {
      pInfo.deaths = 0;
      pInfo.score = 0;
    }
    if (_network.isCommander()) {
      gs.markAsUrgent();
    }
  }
  bool get _isAutobot =>
      _configParams.getString(ConfigParam.BOT_ENABLED).isNotEmpty &&
      _configParams.getBool(ConfigParam.AUTOBOT);

  HTMLDivElement? _leaveModalOverlay;
  bool _leaveModalBound = false;

  void _ensureLeaveGameModalBound() {
    if (_leaveModalBound) {
      return;
    }
    _leaveModalBound = true;
    final Element? overlay = document.querySelector('#leave-game-modal');
    final Element? cancelBtn = document.querySelector('#leave-game-cancel');
    final Element? confirmBtn = document.querySelector('#leave-game-confirm');
    if (overlay is! HTMLDivElement ||
        cancelBtn is! HTMLButtonElement ||
        confirmBtn is! HTMLButtonElement) {
      return;
    }
    _leaveModalOverlay = overlay;
    cancelBtn.onClick.listen((_) => _closeLeaveGameModal());
    confirmBtn.onClick.listen((_) {
      _closeLeaveGameModal();
      leaveGameToPlayerSelect();
    });
    overlay.onClick.listen((MouseEvent ev) {
      if (ev.target == overlay) {
        _closeLeaveGameModal();
      }
    });
    window.addEventListener(
      'keydown',
      ((KeyboardEvent ev) {
        if (ev.key == 'Escape' && _leaveModalOverlay?.style.display == 'flex') {
          _closeLeaveGameModal();
        }
      }).toJS,
    );
  }

  void _closeLeaveGameModal() {
    _leaveModalOverlay?.style.display = 'none';
  }

  /// Shows the "Leave game?" confirmation modal defined in index.html.
  void showLeaveGameModal() {
    _ensureLeaveGameModalBound();
    _leaveModalOverlay?.style.display = 'flex';
  }

  HTMLDivElement? _addPlayersModalOverlay;
  HTMLInputElement? _addPlayersUrlInput;
  HTMLButtonElement? _addPlayersShareButton;
  HTMLDivElement? _addPlayersBotSection;
  HTMLButtonElement? _addPlayersBotButton;
  bool _addPlayersModalBound = false;

  void _saveMatchStatsIfNeeded() {
    if (_statsSavedForMatch || playerSprite == null) {
      return;
    }
    final String? selfId = _network.peer.id;
    if (selfId == null) {
      return;
    }
    final PlayerInfoProto? selfInfo =
        _network.getGameState().playerInfoByConnectionId(selfId);
    if (selfInfo == null) {
      return;
    }
    _statsSavedForMatch = true;
    final String winnerId = _network.getGameState().gameStateProto.winnerPlayerId;
    _playerStatsStore.recordMatch(selfInfo, won: winnerId == selfId);
  }

  // Optional in-process local AI bot hosted by the commander.
  Bot? _localBot;
  LocalPlayerSprite? _localBotSprite;
  PlayerInfoProto? _localBotInfo;
  int _nextLocalBotId = 1;

  bool get hasLocalBot => _localBotSprite != null && _localBotInfo != null;
  String get localBotName => _localBotInfo?.name ?? 'Bot';

  /// Spawns an in-process AI bot controlled inside this commander world.
  /// Returns `true` if a bot was spawned.
  bool spawnLocalBot({String? name}) {
    if (!_network.isCommander() || hasLocalBot) {
      return false;
    }
    final GameState gs = _network.getGameState();
    final String botConnectionId =
        '${Bot.LOCAL_BOT_ID_PREFIX}${_nextLocalBotId++}';
    final String botName = name ?? 'Bot';
    final int spriteId = gs.getNextUsablePlayerSpriteId(this);
    final PlayerInfoProto info = PlayerInfoProto()
      ..name = botName
      ..connectionId = botConnectionId
      ..spriteId = spriteId;
    final KeyState botKeyState = KeyState()..world = this;
    gs.updateWithLocalKeyState(botConnectionId, botKeyState);
    gs.addPlayerInfo(info);

    final Vec2 spawnPos =
        findPlayerSpawnPoint(this, LocalPlayerSprite.DEFAULT_PLAYER_SIZE, info);
    final int imageId = _pickLocalBotImageId();
    final LocalPlayerSprite botSprite = LocalPlayerSprite(
        this, _imageIndex, null, info, spawnPos, imageId);
    botSprite.networkId = spriteId;
    botSprite.networkType = NetworkType.LOCAL;
    botSprite.spawnIn = 0.5;
    adjustPlayerSprite(botSprite, imageId);
    addSprite(botSprite);

    _localBotInfo = info;
    _localBotSprite = botSprite;
    _localBot = Bot(
      _network,
      spriteIndex,
      FixedSelfPlayerInfoProvider(_network, info),
      botKeyState,
    );
    gs.markAsUrgent();
    displayHudMessageAndSendToNetwork('$botName joined.');
    return true;
  }

  int _pickLocalBotImageId() {
    final String? selfImage = _localStorage['playerSprite'];
    if (selfImage != null && _imageIndex.imageByName.containsKey(selfImage)) {
      return _imageIndex.getImageIdByName(selfImage);
    }
    return 0;
  }

  /// Removes the active in-process local bot (if any).
  void removeLocalBot({String? reason}) {
    final PlayerInfoProto? info = _localBotInfo;
    final LocalPlayerSprite? sprite = _localBotSprite;
    _localBot = null;
    _localBotInfo = null;
    _localBotSprite = null;
    if (info == null && sprite == null) {
      return;
    }
    if (info != null) {
      _network.getGameState().removeByConnectionId(this, info.connectionId);
    }
    if (sprite?.networkId != null && spriteIndex[sprite!.networkId!] != null) {
      removeSprite(sprite.networkId!);
    }
    _network.getGameState().markAsUrgent();
    if (reason != null && reason.isNotEmpty) {
      displayHudMessageAndSendToNetwork(reason);
    }
  }

  /// Builds a shareable URL targeting the current match's `gameUuid` (if set).
  String buildGameInviteUrl() {
    final Uri base = Uri.parse(window.location.href);
    final String gameUuid = _network.gameState.gameStateProto.gameUuid;
    final Map<String, String> params =
        Map<String, String>.from(base.queryParameters);
    if (gameUuid.isNotEmpty) {
      params['game'] = gameUuid;
    }
    return base
        .replace(queryParameters: params.isEmpty ? null : params)
        .toString();
  }

  void _ensureAddPlayersModalBound() {
    if (_addPlayersModalBound) {
      return;
    }
    _addPlayersModalBound = true;
    final Element? overlay = document.querySelector('#add-players-modal');
    final Element? urlInput = document.querySelector('#add-players-url');
    final Element? closeBtn = document.querySelector('#add-players-close');
    final Element? shareBtn = document.querySelector('#add-players-share');
    final Element? botSection = document.querySelector('#add-players-bot-section');
    final Element? botBtn = document.querySelector('#add-players-bot-btn');
    if (overlay is! HTMLDivElement ||
        urlInput is! HTMLInputElement ||
        closeBtn is! HTMLButtonElement ||
        shareBtn is! HTMLButtonElement) {
      return;
    }
    _addPlayersModalOverlay = overlay;
    _addPlayersUrlInput = urlInput;
    _addPlayersShareButton = shareBtn;
    if (botSection is HTMLDivElement) {
      _addPlayersBotSection = botSection;
    }
    if (botBtn is HTMLButtonElement) {
      _addPlayersBotButton = botBtn;
      botBtn.onClick.listen((_) {
        if (hasLocalBot) {
          removeLocalBot(reason: '$localBotName left.');
        } else {
          spawnLocalBot();
        }
        _closeAddPlayersModal();
      });
    }
    closeBtn.onClick.listen((_) => _closeAddPlayersModal());
    urlInput.onClick.listen((_) => urlInput.select());
    shareBtn.onClick.listen((_) => _shareGameInviteUrl());
    overlay.onClick.listen((MouseEvent ev) {
      if (ev.target == overlay) {
        _closeAddPlayersModal();
      }
    });
    window.addEventListener(
      'keydown',
      ((KeyboardEvent ev) {
        if (ev.key == 'Escape' &&
            _addPlayersModalOverlay?.style.display == 'flex') {
          _closeAddPlayersModal();
        }
      }).toJS,
    );
  }

  void _shareGameInviteUrl() {
    final String url = _addPlayersUrlInput?.value ?? buildGameInviteUrl();
    final JSObject nav = window.navigator as JSObject;
    if (nav.hasProperty('share'.toJS).toDart) {
      window.navigator
          .share(ShareData(title: 'Join my dart2d game!', url: url));
      return;
    }
    window.navigator.clipboard.writeText(url);
    final HTMLButtonElement? shareBtn = _addPlayersShareButton;
    if (shareBtn != null) {
      shareBtn.textContent = 'Copied!';
      Timer(const Duration(milliseconds: 1500), () {
        if (_addPlayersShareButton?.textContent == 'Copied!') {
          _addPlayersShareButton?.textContent = 'Share';
        }
      });
    }
  }

  void _closeAddPlayersModal() {
    _addPlayersModalOverlay?.style.display = 'none';
  }

  /// Shows the "Add players" modal defined in index.html with the game invite URL.
  void showAddPlayersModal() {
    _ensureAddPlayersModalBound();
    _addPlayersUrlInput?.value = buildGameInviteUrl();
    _addPlayersShareButton?.textContent = 'Share';
    final bool canControlBot = _network.isCommander();
    _addPlayersBotSection?.style.display = canControlBot ? 'flex' : 'none';
    final HTMLButtonElement? botBtn = _addPlayersBotButton;
    if (botBtn != null) {
      if (hasLocalBot) {
        botBtn.textContent = 'Remove bot';
        botBtn.classList.add('bot-active');
      } else {
        botBtn.textContent = '🤖 Add local bot';
        botBtn.classList.remove('bot-active');
      }
    }
    _addPlayersModalOverlay?.style.display = 'flex';
  }

  /// Tears down match state and returns to player select when the user taps
  /// the Continue button on the win screen.
  void continueFromWinScreen() {
    if (!_winScreenActive) {
      return;
    }
    leaveGameToPlayerSelect();
  }

  /// Leaves the current match while keeping WebRTC peer connections open,
  /// notifies peers so this player is removed from [GameState] (and hands off
  /// commander role if needed), and returns to the player select screen.
  void leaveGameToPlayerSelect() {
    _closeLeaveGameModal();
    _resetMatchAndGuardianState();
    for (ConnectionWrapper connection
        in network().safeActiveConnections().values) {
      connection.sendSingleUpdate(StateUpdate()..leaveEndedMatch = true);
    }
    network().peer.clearClosedConnections();
    spriteIndex.clear();
    playerSprite = null;
    byteWorld.reset();
    network().getGameState().reset();
    network().resetGameConnections();
    _imageIndex.clearImageLoader(ImageIndex.WORLD_IMAGE_INDEX);
    loader.resetToPlayerSelect();
  }

  /// Renders the win/scorescreen when a winner exists for an active or joining
  /// flow, staying on screen until [continueFromWinScreen] is triggered.
  bool _drawWinScreenIfNeeded(double duration) {
    final bool inActiveOrJoiningFlow = playerSprite != null ||
        loader.completed() ||
        (!loader.lobbyNavigator.forceCreateNewGame &&
            (loader.lobbyNavigator.playerSelected() ||
                loader.currentState() == LoaderState.CONNECTING_TO_GAME ||
                loader.currentState() == LoaderState.LOADING_GAMESTATE ||
                loader.currentState() == LoaderState.COMPUTING_BYTE_WORLD ||
                loader.currentState() == LoaderState.LOADING_ENTERING_GAME));

    // Only hijack the screen if a winner exists and we are actively playing or joining
    // (avoid pulling idle lobby peers in WAITING_FOR_NAME/PLAYER_SELECT into a win screen).
    if (!network().getGameState().hasWinner() || !inActiveOrJoiningFlow) {
      if (_winScreenActive &&
          !_network.isCommander() &&
          inActiveOrJoiningFlow &&
          !network().getGameState().hasWinner()) {
        restartSameLevelForRematch();
      }
      _winScreenActive = false;
      _autobotWinElapsedSeconds = 0.0;
      return false;
    }

    _winScreenActive = true;
    if (localPlayerVotedRematch) {
      _rematchSyncCooldown -= duration;
      if (_rematchSyncCooldown <= 0.0) {
        _rematchSyncCooldown = REMATCH_SYNC_INTERVAL_SECONDS;
        _sendRematchUiAction(
          PlayerUiAction_UiAction.REMATCH_VOTE,
          voterId: _localPlayerConnectionId(),
        );
      }
    }
    drawWinView(
        _canvas,
        this,
        _width,
        _height,
        playerSprite,
        spriteIndex,
        _imageIndex);
    if (_isAutobot) {
      _autobotWinElapsedSeconds += duration;
      if (_autobotWinElapsedSeconds >= AUTOBOT_WIN_CONTINUE_DELAY_SECONDS) {
        continueFromWinScreen();
        return false;
      }
    }
    return true;
  }

  void frameDraw([double duration = 0.01, bool slowDown = false]) {
    loader.lobbyNavigator.tickTieBreakTimer(duration);

    if (!loader.completed()) {
      if (loader.loadedAsServer()) {
        startAsServer();
        loader.markCompleted();
        _gaReporter.reportEvent("new game", "StartType");
      } else if (loader.hasGameState()) {
        loader.markCompleted();
        _gaReporter.reportEvent("join game", "StartType");
      } else if (_drawWinScreenIfNeeded(duration)) {
        // A joiner that received REJECT_ENDED stays in the win screen until reset to player select.
        _drawFps.timeWithFrames(duration, 1);
        drawFpsCounters();
        return;
      } else {
        // Tick the loader and decay pre-game HUD messages so they don't flood on join.
        hudMessages.tick(duration);
        loader.loaderTick(duration);
        _drawFps.timeWithFrames(duration, 1);
        drawFpsCounters();
      }
      // Don't run the generic game loop.
      return;
    }

    if (restart) {
      clearScreen();
      restart = false;
    }

    _tickBackgroundSounds(duration);
    _deathScoreReporter.tick(duration);

    assert(byteWorld.byteWorldReady());

    // Capture gameplay FPS starting on the very first frame after loading
    // completes so loading/computing stalls never skew the governor.
    _drawFps.timeWithFrames(duration, 1);
    // Count the draw FPS before adjusting the duration.
    performanceGovernor.update(duration, _drawFps.fps(),
        isCommander: isCommander);
    if (duration >= 0.041 && slowDown) {
      // Slow down the game instead of skipping frames.
      duration = 0.041;
    }
    int frames = advanceFrames(duration);

    _spatialGrid.clear();
    _frameDebrisEffectCount = 0;
    for (int networkId in spriteIndex.spriteIds()) {
      final Sprite s = spriteIndex[networkId]!;
      _spatialGrid.insert(s);
      if (s is TerrainDebrisEffect) {
        _frameDebrisEffectCount++;
      }
    }

    List<StateUpdate> particles = [];

    for (Sprite sprite in spriteIndex.putPendingSpritesInWorld()) {
      if (sprite is Powerup) {
        _powerupManager.trackPowerup(sprite);
      }
      if (sprite is Particles && sprite.sendToNetwork) {
        particles.add(StateUpdate()..particleEffects = sprite.toNetworkUpdate());
      }
    }
    if (particles.isNotEmpty) {
      // TODO: Make part of main network loop instead.
      _network.peer.sendDataWithKeyFramesToAll(GameStateUpdates()
        ..stateUpdate.addAll(particles));
    }

    _skyTime += duration;
    final ParsedGeneratedMap? activeMap =
        parseGeneratedMapName(_network.getGameState().gameStateProto.mapName) ??
            parseGeneratedMapName(loader.selectedWorldName());
    gravity.y = activeMap?.theme.gravity ?? DEFAULT_WORLD_GRAVITY;

    _canvas.clearRect(0, 0, _width, _height);
    if (activeMap != null) {
      WorldGenerator.drawGameplaySky(
        _canvas,
        _width,
        _height,
        activeMap.theme,
        _skyTime,
        seed: activeMap.seed,
        detailScale: effectiveDetailScale,
      );
    } else {
      _canvas.fillStyle = "rgb(135,206,250)".toJS;
      _canvas.fillRect(0, 0, _width, _height);
    }
    _canvas.save();


    _updateCamera(duration);

    if (_cameraZoom < 0.999 && byteWorld.canvas != null) {
      _canvas.translate(_width / 2.0, _height / 2.0);
      _canvas.scale(_cameraZoom, _cameraZoom);
      _canvas.translate(-_cameraCenter.x, -_cameraCenter.y);
      _canvas.drawImage(byteWorld.canvas!, 0, 0);
      _canvas.restore();

      _canvas.save();
      _canvas.translate(_width / 2.0, _height / 2.0);
      _canvas.scale(_cameraZoom, _cameraZoom);
      _canvas.translate(-_cameraCenter.x, -_cameraCenter.y);
    } else {
      byteWorld.drawAt(_canvas, viewPoint.x, viewPoint.y);
      _canvas.restore();

      _canvas.save();
      _canvas.translate(-viewPoint.x, -viewPoint.y);
    }
    // Pass 1: step physics/collisions for all sprites and draw DrawLayer.WORLD
    // sprites in ID order. Non-WORLD sprites (e.g. Rope on DrawLayer.OVERLAY)
    // are deferred so a target with a higher networkId cannot paint over them.
    final List<MovingSprite> overlaySprites = <MovingSprite>[];
    for (int networkId in spriteIndex.spriteIds()) {
      MovingSprite sprite = spriteIndex[networkId] as MovingSprite;
      if (!freeze && !_network.hasNetworkProblem()) {
        sprite.tickFullFrameTimer(duration);
        sprite.frame(duration, frames, gravity);
      }
      if (shouldDraw(sprite)) {
        if (sprite.drawLayer != DrawLayer.WORLD) {
          overlaySprites.add(sprite);
        } else {
          sprite.drawWithInterpolation(_canvas, localKeyState.debug);
        }
      }
      collisionCheck(networkId, duration);
      if (sprite.remove) {
        removeSprite(sprite.networkId!);
      }
    }
    // Pass 2: draw deferred overlay sprites (sorted by DrawLayer) after all
    // WORLD sprites so attached elements like Rope always appear on top of both
    // their owner and any latched target regardless of networkId order.
    if (overlaySprites.isNotEmpty) {
      overlaySprites.sort((MovingSprite a, MovingSprite b) =>
          a.drawLayer.index.compareTo(b.drawLayer.index));
      for (final MovingSprite sprite in overlaySprites) {
        sprite.drawWithInterpolation(_canvas, localKeyState.debug);
      }
    }
    _drawSpawnTargetBeacon(_canvas);
    if (byteWorld.byteWorldReady()) {
      if (activeMap?.theme.id == WorldThemeId.ocean) {
        WorldGenerator.drawOceanWater(
          _canvas,
          byteWorld.width.toDouble(),
          byteWorld.height.toDouble(),
          _skyTime,
          detailScale: effectiveDetailScale,
        );
      } else if (activeMap?.theme.id == WorldThemeId.volcano) {
        WorldGenerator.drawVolcanoLava(
          _canvas,
          byteWorld.width.toDouble(),
          byteWorld.height.toDouble(),
          _skyTime,
          detailScale: effectiveDetailScale,
        );
      }
    }
    _canvas.restore();

    // Show desktop keyboard control hints only when mobile touch controls are not active.
    if (!_mobileControls.isTouchSupported &&
        playerSprite != null &&
        controlHelperTime > 0) {
      drawControlHelper(
          _canvas, controlHelperTime, playerSprite!, _width, _height);
      controlHelperTime -= duration;
    }

    // Prioritize the win/scorescreen even if the local player died; otherwise show killed view.
    if (_drawWinScreenIfNeeded(duration)) {
    } else if (playerSprite != null) {
      drawKilledView(
          _canvas,
          this,
          _width,
          _height,
          playerSprite!,
          spriteIndex,
          _imageIndex);
    }

    spriteIndex.removePending();

    // Only send to network if server frames has passed.
    _network.frame(duration, spriteIndex.getAndClearNetworkRemovals());
    if (_network.isCommander() && !freeze && !_network.hasNetworkProblem()) {
      _localBot?.tick(duration);
    }
    _checkDormantPlayer();
    if (_network.isCommander() && _network.pendingCommandTransfer() == null) {
      _powerupManager.frame(
        duration,
        playerCount: _network.gameState.gameStateProto.playerInfo.length,
      );
      _ensureThemeEntities(activeMap);
    } else {
      _powerupManager.pruneRemoved();
    }

    // 1 since we count how many times this method is called.
    drawFpsCounters();
    HudMessages.drawNetworkStatusPill(
      _canvas,
      _network,
      width().toDouble(),
      timeSeconds: clock.now().millisecondsSinceEpoch / 1000.0,
    );

    _mobileControls.draw(duration);
    playerSprite?.weaponState?.drawWeaponHelper(_canvas,
        _mobileControls.buttonLocation(MobileControls.WEAPON_SELECT_BUTTON), true);
    hudMessages.render(this, _canvas, duration);

    if (_network.getGameState().hasWinner()) {
      _saveMatchStatsIfNeeded();
      deathClipRecorder.finalizePendingOnMatchEnd();
      _syncLocalDeathClipAvailability();
      deathClipUploader.onMatchEnded(
        hasLocalClip: deathClipRecorder.hasLocalClip,
        localClipScore: deathClipRecorder.bestCapturedScore,
        getLocalMp4: () => deathClipRecorder.getLocalBestClipMp4(),
      );
      deathClipTransfer.tick(duration);
    } else {
      deathClipRecorder.maybeCaptureFrame(duration, _canvas.canvas, qualityTier);
      _syncLocalDeathClipAvailability();
    }

  }

  bool _desertMummySpawned = false;
  ({
    double left,
    double top,
    double right,
    double bottom,
    double centerX,
    double bottomY,
  })? _desertTombBounds;

  bool _spookySkeletonSpawned = false;
  ({
    double left,
    double top,
    double right,
    double bottom,
    double centerX,
    double bottomY,
  })? _spookyPumpkinBounds;

  bool _toylandTeddySpawned = false;
  ({
    double left,
    double top,
    double right,
    double bottom,
    double centerX,
    double bottomY,
  })? _toylandTrainBounds;

  bool _volcanoTRexSpawned = false;
  ({
    double left,
    double top,
    double right,
    double bottom,
    double centerX,
    double bottomY,
  })? _volcanoTRexBounds;

  bool _candyCakeSpawned = false;
  ({
    double left,
    double top,
    double right,
    double bottom,
    double centerX,
    double bottomY,
  })? _candyDentistSignBounds;

  bool _lunarAlienSpawned = false;
  ({
    double left,
    double top,
    double right,
    double bottom,
    double centerX,
    double bottomY,
  })? _lunarRocketBounds;

  bool _jungleTreeSpawned = false;
  ({
    double left,
    double top,
    double right,
    double bottom,
    double centerX,
    double bottomY,
  })? _jungleTreeBounds;

  static final Map<WorldThemeId,
          List<PixelMaskedMovingSprite Function(WormWorld)>>
      _themeEntityFactories = {
    WorldThemeId.ocean: [
      (WormWorld w) {
        final double maxStartX =
            max(24.0, w.byteWorld.width - WhaleSprite.MASK_WIDTH - 24.0);
        final double startX = (w.byteWorld.width * 0.15).clamp(24.0, maxStartX);
        final double maxStartY = max(24.0, w.byteWorld.height * 0.4);
        final double startY = (w.byteWorld.height * 0.18).clamp(24.0, maxStartY);
        return WhaleSprite(w, startX, startY);
      },
    ],
    WorldThemeId.lunar: [
      (WormWorld w) {
        final double maxStartX =
            max(24.0, w.byteWorld.width - SpaceRockSprite.ROCK_SIZE - 24.0);
        final double startX = (w.byteWorld.width * 0.24).clamp(24.0, maxStartX);
        final double startY = (w.byteWorld.height * 0.22).clamp(24.0, 260.0);
        return SpaceRockSprite(w, startX, startY, variant: 0);
      },
      (WormWorld w) {
        final double maxStartX =
            max(24.0, w.byteWorld.width - SpaceRockSprite.ROCK_SIZE - 24.0);
        final double startX = (w.byteWorld.width * 0.67).clamp(24.0, maxStartX);
        final double startY = (w.byteWorld.height * 0.22).clamp(24.0, 260.0);
        return SpaceRockSprite(w, startX, startY, variant: 1);
      },
    ],
    WorldThemeId.city: [
      (WormWorld w) {
        // Patrol along the Sewer Level 2 floor (hf * 0.725).
        final double startX = w.byteWorld.width * 0.45;
        final double floorY = w.byteWorld.height * 0.725;
        return SewerCrocSprite(
          w,
          startX,
          floorY - SewerCrocSprite.CROC_HEIGHT + 2.0,
        );
      },
    ],
  };

  void _ensureThemeEntities(ParsedGeneratedMap? activeMap) {
    if (activeMap == null || !byteWorld.byteWorldReady()) {
      return;
    }
    final List<PixelMaskedMovingSprite Function(WormWorld)>? factories =
        _themeEntityFactories[activeMap.theme.id];
    if (factories == null || factories.isEmpty) {
      return;
    }
    final List<PixelMaskedMovingSprite> existing = [];
    for (final int id in spriteIndex.spriteIds()) {
      final Sprite? s = spriteIndex[id];
      if (s is PixelMaskedMovingSprite && !s.remove) {
        existing.add(s);
      }
    }
    for (final PixelMaskedMovingSprite entity in existing) {
      if (entity.remoteControlled()) {
        entity.networkType = NetworkType.LOCAL;
      }
    }
    for (int i = existing.length; i < factories.length; i++) {
      addSprite(factories[i](this));
    }
  }

  bool _isRegionMostlyDestroyed(
    ({
      double left,
      double top,
      double right,
      double bottom,
      double centerX,
      double bottomY,
    }) bounds,
    Vec2 location,
    double radius, {
    double maxSolidRatio = 0.12,
  }) {
    if (location.x + radius < bounds.left ||
        location.x - radius > bounds.right ||
        location.y + radius < bounds.top ||
        location.y - radius > bounds.bottom) {
      return false;
    }
    const int cols = 10;
    const int rows = 8;
    int solid = 0;
    final int total = cols * rows;
    final double dx = (bounds.right - bounds.left) / (cols - 1);
    final double dy = (bounds.bottom - bounds.top) / (rows - 1);
    for (int r = 0; r < rows; r++) {
      final int py = (bounds.top + r * dy).round();
      for (int c = 0; c < cols; c++) {
        final int px = (bounds.left + c * dx).round();
        if (byteWorld.isCanvasCollide(px, py)) {
          solid++;
        }
      }
    }
    return solid / total <= maxSolidRatio;
  }

  void _maybeSpawnThemeGuardian(Vec2 location, double radius) {
    if (!_network.isCommander() || !byteWorld.byteWorldReady()) {
      return;
    }
    final ParsedGeneratedMap? activeMap =
        parseGeneratedMapName(_network.getGameState().gameStateProto.mapName) ??
            parseGeneratedMapName(loader.selectedWorldName());
    if (activeMap == null) {
      return;
    }
    if (activeMap.theme.id == WorldThemeId.desert && !_desertMummySpawned) {
      final bounds =
          _desertTombBounds ??= WorldGenerator.computeDesertPharaohTombBounds(
        byteWorld.width,
        byteWorld.height,
        activeMap.seed,
      );
      if (_isRegionMostlyDestroyed(bounds, location, radius)) {
        _desertMummySpawned = true;
        MummyPartSprite.spawnMummy(this, bounds.centerX, bounds.bottomY);
        hudMessages.display("The Pharaoh's Mummy has awakened!");
      }
    } else if (activeMap.theme.id == WorldThemeId.spooky &&
        !_spookySkeletonSpawned) {
      final bounds = _spookyPumpkinBounds ??=
          WorldGenerator.computeSpookyGiantPumpkinBounds(
        byteWorld.width,
        byteWorld.height,
        activeMap.seed,
      );
      if (_isRegionMostlyDestroyed(bounds, location, radius)) {
        _spookySkeletonSpawned = true;
        MummyPartSprite.spawnSkeleton(this, bounds.centerX, bounds.bottomY);
        hudMessages.display("The Pumpkin Skeleton has risen!");
      }
    } else if (activeMap.theme.id == WorldThemeId.toyland &&
        !_toylandTeddySpawned) {
      final bounds = _toylandTrainBounds ??=
          WorldGenerator.computeToylandTrainBounds(
        byteWorld.width,
        byteWorld.height,
        activeMap.seed,
      );
      if (_isRegionMostlyDestroyed(bounds, location, radius,
          maxSolidRatio: 0.35)) {
        _toylandTeddySpawned = true;
        MummyPartSprite.spawnTeddyBear(this, bounds.centerX, bounds.bottomY);
        hudMessages.display("A Giant Teddy Bear has woken up!");
      }
    } else if (activeMap.theme.id == WorldThemeId.volcano &&
        !_volcanoTRexSpawned) {
      final bounds = _volcanoTRexBounds ??=
          WorldGenerator.computeVolcanoTRexBounds(
        byteWorld.width,
        byteWorld.height,
        activeMap.seed,
      );
      if (_isRegionMostlyDestroyed(bounds, location, radius,
          maxSolidRatio: 0.06)) {
        _volcanoTRexSpawned = true;
        MummyPartSprite.spawnDragon(this, bounds.centerX, bounds.bottomY);
        hudMessages.display("The Volcano Dragon has awoken!");
      }
    } else if (activeMap.theme.id == WorldThemeId.candy &&
        !_candyCakeSpawned) {
      final bounds = _candyDentistSignBounds ??=
          WorldGenerator.computeCandyDentistSignBounds(
        byteWorld.width,
        byteWorld.height,
        activeMap.seed,
      );
      if (_isRegionMostlyDestroyed(bounds, location, radius,
          maxSolidRatio: 0.20)) {
        _candyCakeSpawned = true;
        MummyPartSprite.spawnCake(this, bounds.centerX, bounds.bottomY);
        hudMessages.display("The Killer Cake is out for dessert!");
      }
    } else if (activeMap.theme.id == WorldThemeId.lunar &&
        !_lunarAlienSpawned) {
      final bounds = _lunarRocketBounds ??=
          WorldGenerator.computeLunarRocketBounds(
        byteWorld.width,
        byteWorld.height,
        activeMap.seed,
      );
      if (_isRegionMostlyDestroyed(bounds, location, radius,
          maxSolidRatio: 0.25)) {
        _lunarAlienSpawned = true;
        MummyPartSprite.spawnAlien(this, bounds.centerX, bounds.bottomY);
        hudMessages.display("An Alien Guardian emerges from the wreckage!");
      }
    } else if (activeMap.theme.id == WorldThemeId.jungle &&
        !_jungleTreeSpawned) {
      final bounds = _jungleTreeBounds ??=
          WorldGenerator.computeJungleTreeBounds(
        byteWorld.width,
        byteWorld.height,
        activeMap.seed,
      );
      if (_isRegionMostlyDestroyed(bounds, location, radius,
          maxSolidRatio: 0.08)) {
        _jungleTreeSpawned = true;
        MummyPartSprite.spawnTree(this, bounds.centerX, bounds.bottomY);
        hudMessages.display("The Ancient Jungle Tree has awakened!");
      }
    }
  }

  void checkWinner(PlayerInfoProto info) {
    int max = _configParams.getInt(ConfigParam.MAX_FRAGS);
    if (info.score >= max) {
      _network.getGameState().gameStateProto.winnerPlayerId = info.connectionId;
      for (PlayerInfoProto pInfo in _network.getGameState().playerInfoList()) {
        pInfo.inGame = false;
        final Sprite? s = spriteIndex[pInfo.spriteId];
        if (s is LocalPlayerSprite) {
          s.collision = false;
          s.weaponState?.cancelMysteryRoulette();
        }
      }
      _network.getGameState().markAsUrgent();
      _gaReporter.reportEvent("game_over");
    }
  }

  void _checkDormantPlayer() {
    if (untilNextFrame < 0.01) {
      Duration lastMobileInput = _mobileControls.lastUserInput();
      Duration lastInput = localKeyState.lastUserInput();
      if (lastMobileInput > RELOAD_TIMEOUT && lastInput > RELOAD_TIMEOUT) {
        _gaReporter.reportEvent("dormant_player_reload");
        _reloadFunction();
      }
    }
  }

  double _smoothStep(double t) {
    double c = t.clamp(0.0, 1.0);
    return c * c * (3.0 - 2.0 * c);
  }

  void _updateCamera(double duration) {
    if (playerSprite == null) {
      _cameraZoom = 1.0;
      _inDeathCamera = false;
      _deathCameraElapsed = 0.0;
      _cameraCenter = Vec2(viewPoint.x + halfWorld.x, viewPoint.y + halfWorld.y);
      return;
    }

    LocalPlayerSprite player = playerSprite!;
    bool deadAndRespawning = !player.inGame() &&
        player.info.deaths > 0 &&
        !network().getGameState().hasWinner() &&
        (player.spawnIn <= LocalPlayerSprite.RESPAWN_TIME || _inDeathCamera);

    if (deadAndRespawning) {
      double authElapsed =
          (LocalPlayerSprite.RESPAWN_TIME - player.spawnIn)
              .clamp(0.0, LocalPlayerSprite.RESPAWN_TIME);
      if (!_inDeathCamera || authElapsed < _deathCameraElapsed - 0.5) {
        _inDeathCamera = true;
        _deathCameraElapsed = authElapsed;
      } else {
        _deathCameraElapsed =
            (_deathCameraElapsed + duration).clamp(0.0, LocalPlayerSprite.RESPAWN_TIME);
        if (player.spawnIn <= LocalPlayerSprite.RESPAWN_TIME &&
            (authElapsed - _deathCameraElapsed).abs() > 0.25) {
          _deathCameraElapsed +=
              (authElapsed - _deathCameraElapsed) * min(1.0, duration * 6.0);
        }
      }

      // Compute zoom needed to reveal the entire battlefield.
      double minZoom = 1.0;
      if (byteWorld.worldImageSet() && byteWorld.width > 0 && byteWorld.height > 0) {
        minZoom = min(
          1.0,
          min(_width / byteWorld.width, _height / byteWorld.height),
        );
      }

      // Timeline across the 5.0s respawn:
      // Normally:
      //   0.00 - 0.65s: Stay zoomed in on the KO pop.
      //   0.65 - 1.95s: Smoothly zoom out to reveal the whole battlefield.
      //   1.95 - 2.65s: Hold full battlefield overview (new spawn picked at 2.5s).
      //   2.65 - 4.95s: Smoothly zoom back in onto the spawn location until spawn.
      // When eaten by Pencil twist, stay zoomed in through the full swallow +
      // at least 0.5s of the "YUMMI!" bubble before zooming out.
      final double zoomOutStart = player.killedByMod == Mod.PENCIL_YETI
          ? PencilYetiProjectile.SWALLOW_DURATION + 0.5
          : 0.65;
      final double zoomOutEnd =
          player.killedByMod == Mod.PENCIL_YETI ? 3.45 : 1.95;
      final double holdEnd =
          player.killedByMod == Mod.PENCIL_YETI ? 3.70 : 2.65;
      double zoomProgress;
      if (_deathCameraElapsed < zoomOutStart) {
        zoomProgress = 1.0;
      } else if (_deathCameraElapsed < zoomOutEnd) {
        zoomProgress = 1.0 -
            _smoothStep(
                (_deathCameraElapsed - zoomOutStart) / (zoomOutEnd - zoomOutStart));
      } else if (_deathCameraElapsed < holdEnd) {
        zoomProgress = 0.0;
      } else {
        zoomProgress =
            _smoothStep((_deathCameraElapsed - holdEnd) / (4.95 - holdEnd));
      }

      // Exponential zoom interpolation gives constant perceived zoom speed.
      _cameraZoom = minZoom * pow(1.0 / minZoom, zoomProgress).toDouble();
    } else {
      _cameraZoom = 1.0;
      _inDeathCamera = false;
      _deathCameraElapsed = 0.0;
    }

    Vec2 focus = player.centerPoint();
    if (_cameraZoom < 0.999) {
      double visW = _width / _cameraZoom;
      double visH = _height / _cameraZoom;
      double camX;
      if (visW >= byteWorld.width) {
        camX = byteWorld.width / 2.0;
      } else {
        camX = focus.x.clamp(visW / 2.0, byteWorld.width - visW / 2.0);
      }
      double camY;
      if (visH >= byteWorld.height) {
        camY = byteWorld.height / 2.0;
      } else {
        camY = focus.y.clamp(visH / 2.0, byteWorld.height - visH / 2.0);
      }
      _cameraCenter = Vec2(camX, camY);
      viewPoint.x = camX - visW / 2.0;
      viewPoint.y = camY - visH / 2.0;
    } else {
      viewPoint.x = focus.x - halfWorld.x;
      viewPoint.y = focus.y - halfWorld.y;
      if (viewPoint.y > byteWorld.height - _height) {
        viewPoint.y = byteWorld.height * 1.0 - _height;
      }
      if (viewPoint.x > byteWorld.width - _width) {
        viewPoint.x = byteWorld.width * 1.0 - _width;
      }
      if (viewPoint.x < 0) {
        viewPoint.x = 0.0;
      }
      if (viewPoint.y < 0) {
        viewPoint.y = 0.0;
      }
      _cameraCenter = Vec2(viewPoint.x + halfWorld.x, viewPoint.y + halfWorld.y);
    }
  }

  void _drawSpawnTargetBeacon(CanvasRenderingContext2D context) {
    if (!_inDeathCamera || playerSprite == null || playerSprite!.inGame()) {
      return;
    }
    // Show landing beacon once the new spawn location has been chosen (after 2.5s).
    if (playerSprite!.spawnIn >= LocalPlayerSprite.RESPAWN_TIME / 2.0) {
      return;
    }
    Vec2 target = playerSprite!.centerPoint();
    double t = _deathCameraElapsed;
    double pulse = (sin(t * 9.0) + 1.0) * 0.5;
    double outerR = 24.0 + 10.0 * pulse;
    double innerR = 12.0 + 3.0 * (1.0 - pulse);
    double invScale = (1.0 / _cameraZoom).clamp(1.0, 2.5);

    context.save();
    context.translate(target.x, target.y);

    context.strokeStyle = "rgba(255, 235, 110, ${(0.55 + 0.35 * pulse).toStringAsFixed(2)})".toJS;
    context.lineWidth = 2.4 * invScale;
    context.beginPath();
    context.arc(0, 0, outerR, 0, pi * 2.0);
    context.stroke();

    context.strokeStyle = "rgba(255, 255, 255, 0.9)".toJS;
    context.lineWidth = 1.6 * invScale;
    context.beginPath();
    context.arc(0, 0, innerR, 0, pi * 2.0);
    context.stroke();

    // Subtle crosshair ticks.
    double tickInner = outerR + 3.0;
    double tickOuter = outerR + 10.0;
    context.beginPath();
    context.moveTo(-tickOuter, 0);
    context.lineTo(-tickInner, 0);
    context.moveTo(tickInner, 0);
    context.lineTo(tickOuter, 0);
    context.moveTo(0, -tickOuter);
    context.lineTo(0, -tickInner);
    context.moveTo(0, tickInner);
    context.lineTo(0, tickOuter);
    context.stroke();

    context.restore();
  }

  bool shouldDraw(Sprite sprite){
    double visW = _width / _cameraZoom;
    double visH = _height / _cameraZoom;
    double xMin = viewPoint.x;                        //leftest x-value
    double xMax = viewPoint.x + visW;                 //rightest x-value
    double yMin = viewPoint.y;                        //highest y-value
    double yMax = viewPoint.y + visH;                 //lowest y-value

    if(sprite.invisibleOutsideCanvas) {
      double spriteX, spriteY, spriteWidth, spriteHeight;
      
      spriteX = sprite.position.x;   //sprite most left x-value
      spriteY = sprite.position.y;   //sprite most top x-value
      spriteWidth = sprite.size.x;   //sprite width
      spriteHeight = sprite.size.y;  //sprite height

      if(spriteX > xMax)
        return false;
      if(spriteX + spriteWidth < xMin)
        return false;
      if(spriteY > yMax)
        return false;
      if(spriteY + spriteHeight < yMin)
        return false;
    } else if (sprite is ExplosionEffect ||
        sprite is HyperExplosion ||
        sprite is TerrainDebrisEffect ||
        sprite is JellybeanPopEffect ||
        sprite is DartImpactEffect ||
        sprite is Particles) {
      // Cull off-screen local visual effects with a generous radius margin so
      // distant blasts/trails on the 2080x900 arena don't burn Canvas2D draw calls.
      double margin = 220.0 * effectiveDetailScale.clamp(0.4, 1.0);
      Vec2 anchor = sprite.position;
      if (sprite is HyperExplosion) {
        margin = sprite.maxRadius * 1.35 + 40.0;
      } else if (sprite is ExplosionEffect) {
        margin = sprite.blastRadius * 1.5 + 50.0;
      } else if (sprite is Particles && sprite.follow != null) {
        anchor = sprite.follow!.position;
        margin = max(margin, 240.0);
      }
      if (anchor.x < xMin - margin ||
          anchor.x > xMax + margin ||
          anchor.y < yMin - margin ||
          anchor.y > yMax + margin) {
        return false;
      }
    }
    return true;
  }

  static const double SOUND_FULL_VOLUME_RADIUS = 150.0;
  static const double SOUND_MAX_HEARING_RADIUS = 1400.0;

  void playSound(Sound sound,{double volume = 1.0, bool multiPlay = false, String? playId = null}) {
    _sounds.playSound(sound, volume:volume, multiPlay:multiPlay, playId:playId);
  }

  /// Returns the sound play ID associated with a networked sprite.
  static String spriteSoundPlayId(int networkId) => 'sprite:$networkId';

  void playSoundAtSprite(Sprite sprite, Sound sound, {multiPlay = false, playSpriteId = false}) {
    final String? playId = playSpriteId
        ? (sprite.networkId != null
            ? spriteSoundPlayId(sprite.networkId!)
            : 'identity:${identityHashCode(sprite)}')
        : null;
    playSoundAtPosition(
        sprite.centerPoint(),
        sound,
        multiPlay: multiPlay || playSpriteId,
        playId: playId);
  }

  ({double volume, double pan}) positionalAudioParams(Vec2 location) {
    final Vec2? listener = playerSprite != null
        ? playerSprite!.centerPoint()
        : (byteWorld.byteWorldReady() || _cameraCenter.x != 0.0 || _cameraCenter.y != 0.0
            ? _cameraCenter
            : null);
    if (listener == null) {
      return (volume: 0.0, pan: 0.0);
    }
    final double distance = (location.subtract(listener)).sum();
    double volume;
    if (distance <= SOUND_FULL_VOLUME_RADIUS) {
      volume = 1.0;
    } else if (distance >= SOUND_MAX_HEARING_RADIUS) {
      volume = 0.0;
    } else {
      final double t = ((distance - SOUND_FULL_VOLUME_RADIUS) /
              (SOUND_MAX_HEARING_RADIUS - SOUND_FULL_VOLUME_RADIUS))
          .clamp(0.0, 1.0);
      volume = (1.0 - t) * (1.0 - t * 0.45);
    }
    final double halfW = max(1.0, (_width > 0 ? _width : 800) * 0.5 / _cameraZoom);
    final double pan = ((location.x - listener.x) / halfW).clamp(-0.85, 0.85);
    return (volume: volume, pan: pan);
  }

  void playSoundAtPosition(Vec2 location, Sound sound, {bool multiPlay = false, String? playId = null}) {
    final ({double volume, double pan}) params = positionalAudioParams(location);
    if (params.volume > 0.01) {
      _sounds.playSound(sound,
          volume: params.volume, multiPlay: multiPlay, playId: playId, pan: params.pan);
    }
  }

  void createLocalClient(int spriteId,  Vec2 position) {
    // Keep client-generated non-player sprites strictly inside (spriteId, spriteId + 1000)
    // so they never collide with our own playerSprite or another player's ID block.
    spriteIndex.setLocalIdRange(spriteId + 1, spriteId + GameState.ID_OFFSET_FOR_NEW_CLIENT);
    PlayerInfoProto? info = _network.getGameState().playerInfoByConnectionId(network().peer.id!);
    if (info == null) {
      throw "Self gamestate data is missing id: ${_network.peer.id}!";
    }
    network().gameState.updateWithLocalKeyState(network().peer.id!, localKeyState);
    playerSprite = new LocalPlayerSprite(
        this, _imageIndex, _mobileControls, info,
        position,
        0);
    playerSprite!.networkId = spriteId;
    playerSprite!.joinScoreScreenRemaining =
        LocalPlayerSprite.JOIN_SCORE_SCREEN_SECONDS;
    _adjustPlayerSprite();
    addSprite(playerSprite!);
  }
  
  addLocalPlayerSprite(String name) {
    if (!_localStorage.containsKey('playerSprite')) {
      throw StateError("PlayerSprite not selected!");
    }
    int id = _network.gameState.getNextUsablePlayerSpriteId(this);
    PlayerInfoProto info = new PlayerInfoProto()
      ..name = name
      ..connectionId = _network.peer.id!
      ..spriteId = id;
    network().gameState.updateWithLocalKeyState(info.connectionId, localKeyState);
    playerSprite = new LocalPlayerSprite(
        this, _imageIndex, _mobileControls, info,
        findPlayerSpawnPoint(this, LocalPlayerSprite.DEFAULT_PLAYER_SIZE),
        0);
    playerSprite!.networkId = id;
    playerSprite!.spawnIn = 1.0;
    _adjustPlayerSprite();
    _network.gameState.addPlayerInfo(info);
    addSprite(playerSprite!);
  }

  void _adjustPlayerSprite() {
    adjustPlayerSprite(this.playerSprite!, _imageIndex.getImageIdByName(_localStorage['playerSprite']));
  }

  void adjustPlayerSprite(LocalPlayerSprite playerSprite, int playerSpriteId) {
    HTMLImageElement img = _imageIndex.getImageById(playerSpriteId);
    int height = img.height;
    int width = LobbyNavigator.playerSpriteWidth(_imageIndex.imageNameFromIndex(playerSpriteId));
    double ratio = height / width;
    final int frameCount = width > 0 ? max(1, img.width ~/ width) : 4;
    playerSprite.size = new Vec2.copy(LocalPlayerSprite.DEFAULT_PLAYER_SIZE);
    playerSprite.setImage(playerSpriteId, frameCount);
    playerSprite.size.y *= ratio;
  }
  
  void addParticlesFromNetworkData(StateUpdate data) {
    addSprite(new Particles.fromNetworkUpdate(data.particleEffects, this));
  }
  
  void _spawnExplosionVisuals(Vec2 location, Vec2 velocity, double radius,
      {Mod mod = Mod.UNKNOWN}) {
    if (radius <= 3) {
      return;
    }
    final Sound boomSound = (mod == Mod.BANANA && radius >= 35.0)
        ? Sound.LARGE_EXPLOSION
        : (WorldDamageProjectile.random.nextBool()
            ? Sound.EXPLOSION
            : Sound.EXPLOSION_2);
    playSoundAtPosition(location, boomSound, multiPlay: true);
    addSprite(ExplosionEffect(location, velocity, radius,
        detailScale: effectiveDetailScale));
  }

  void explosionAt({
        required Vec2 location,
        Vec2? velocity,
        bool addParticles = false,
        required int damage,
        required double radius,
        LocalPlayerSprite? damagerDoer,
        bool fromNetwork = false,
        Mod mod = Mod.UNKNOWN}) {
    bool fullExplosion = addParticles || mod == Mod.HYPER || radius >= 35.0;
    clearWorldArea(location, radius, velocity, fullExplosion);
    if (addParticles) {
      checkNotNull(velocity);
      _spawnExplosionVisuals(
          location, velocity == null ? Vec2.ZERO : velocity, radius,
          mod: mod);
    }
    if (damage > 0) {
      addVelocityFromExplosion(location, damage, radius, !fromNetwork, damagerDoer, mod);
    }
    if (!fromNetwork) {
      _network.peer.sendSingleStateUpdate(StateUpdate()
        ..byteWorldDestruction = destructionAsNetworkUpdate(
            location, velocity == null ? Vec2.ZERO : velocity, radius, damage, addParticles));
    }
  }

  /// Returns a [0.0, 1.0] scale factor for terrain debris based on current draw FPS.
  /// Defaults to 1.0 before the first second of FPS samples has been collected.
  double _debrisBudgetScaleFromFps() {
    double fps = _drawFps.fps();
    final bool commander = isCommander;
    double instant = 1.0;
    if (fps > 0.0) {
      if (commander) {
        if (fps < 28.0) {
          instant = 0.0;
        } else if (fps < 40.0) {
          instant = 0.25;
        } else if (fps < 53.0) {
          instant = 0.55;
        }
      } else {
        if (fps < 25.0) {
          instant = 0.0;
        } else if (fps < 35.0) {
          instant = 0.35;
        } else if (fps < 48.0) {
          instant = 0.65;
        }
      }
    }
    final double governed = performanceGovernor.tier == QualityTier.low
        ? 0.0
        : performanceGovernor.detailScaleForRole(isCommander: commander);
    return min(instant, governed);
  }

  int _activeDebrisEffectCount() => _frameDebrisEffectCount;

  void fillRectAt(Vec2 pos, Vec2 size, String colorString,  [bool fromNetwork = false]) {
    byteWorld.fillRectAt(pos, size, colorString);
    if (!fromNetwork) {
      _network.peer.sendSingleStateUpdate(StateUpdate()..byteWorldDraw = drawAsNetworkUpdate(pos, size, colorString));
    }
  }

  int advanceFrames(double duration) {
    int frames = 0;

    untilNextFrame -= duration;
    while (untilNextFrame <= 0.0) {
      untilNextFrame += FRAME_SPEED;
      frames++;
    }
    return frames;
  }

  void explosionAtSprite({
        required Sprite sprite,
        required Vec2 velocity,
        bool addParticles = false,
        required int damage,
        required double radius,
        LocalPlayerSprite? damageDoer,
        bool fromNetwork = false,
        Mod mod = Mod.UNKNOWN}) {
    Vec2 center = sprite.centerPoint();
    bool fullExplosion = addParticles || mod == Mod.HYPER || radius >= 35.0;
    clearWorldArea(center, radius, velocity, fullExplosion);
    if (radius > 3 && addParticles) {
      _spawnExplosionVisuals(center, velocity, radius);
    }
    if (damage > 0) {
      addVelocityFromExplosion(
          center, damage, radius, !fromNetwork, damageDoer, mod);
    }
    if (!fromNetwork) {
      // TODO: Buffer here instead ?
      _network.peer.sendSingleStateUpdate(StateUpdate()..
          byteWorldDestruction = destructionAsNetworkUpdate(
              center, velocity, radius, damage, addParticles));
    }
  }

  void clearWorldArea(Vec2 location, double radius,
      [Vec2? velocity, bool fullExplosion = true]) {
    double fpsScale = _debrisBudgetScaleFromFps();
    int maxActive = ((fullExplosion ? 18 : 7) * fpsScale).round();
    bool canSpawnDebris =
        radius >= 6.0 && fpsScale > 0.0 && _activeDebrisEffectCount() < maxActive;
    int maxSamples = canSpawnDebris ? (fullExplosion ? 18 : 4) : 0;
    bool drawScorch = effectiveDetailScale > 0.35;

    dynamic sampled = byteWorld.clearAt(
      location,
      radius,
      maxColorSamples: maxSamples,
      drawScorch: drawScorch,
    );
    for (final int id in spriteIndex.spriteIds()) {
      final Sprite? s = spriteIndex[id];
      if (s is PixelMaskedMovingSprite && s.isDestructible && !s.remove) {
        s.clearAtWorld(location, radius, drawScorch: drawScorch);
      }
    }
    _maybeSpawnThemeGuardian(location, radius);
    if (canSpawnDebris && sampled is List<String> && sampled.isNotEmpty) {
      TerrainDebrisEffect debris = TerrainDebrisEffect(
        this,
        location,
        velocity ?? Vec2.ZERO,
        radius,
        sampled,
        fullExplosion: fullExplosion,
        budgetScale: fpsScale,
      );
      if (!debris.remove) {
        _frameDebrisEffectCount++;
        addSprite(debris);
      }
    }
  }

  /**
   * Ensures that we have a connection to all clients in the game.
   * This is to be able to elect a new server in case the current server dies.
   *
   * We also ensure the sprites in the world have consistent owners.
   */
  static const int _MAX_PEER_AUTO_HEAL_ATTEMPTS = 2;
  final Map<String, int> _peerAutoHealAttempts = <String, int>{};

  void connectToAllPeersInGameState() {
    final bool committedToJoin = loader.completed() ||
        (loader.lobbyNavigator.playerSelected() &&
            !loader.lobbyNavigator.forceCreateNewGame);
    if (!committedToJoin) {
      return;
    }
    final String? selfId = _network.peer.id;
    final String commanderId =
        _network.gameState.gameStateProto.actingCommanderId;
    if (!_network.isCommander() &&
        !_network.gameState.hasWinner() &&
        selfId != null &&
        commanderId.isNotEmpty &&
        commanderId != selfId &&
        !_network.peer.hasConnectionTo(commanderId)) {
      if (_network.peer.hasHadConnectionTo(commanderId)) {
        // Reset and retry commander when it is our former commander and either
        // we have no other peers (2-player drop) or a bridge peer still reaches it.
        final bool isFormerCommander =
            commanderId == _network.formerCommanderId;
        final activeConns = _network.safeActiveConnections().values;
        final bool bridgeReachesCommander = activeConns.any((c) =>
            c.isValidGameConnection() &&
            _network.gameState.isConnected(c.id, commanderId));
        if (!isFormerCommander ||
            (activeConns.isNotEmpty && !bridgeReachesCommander)) {
          return;
        }
        _network.peer.resetClosedConnection(commanderId);
      }
      _network.peer.connectTo(commanderId);
    }
    final bool selfJoinedGame =
        selfId != null && _network.gameState.isInGame(selfId);

    for (PlayerInfoProto info in _network.gameState.playerInfoList()) {
      Sprite? sprite = spriteIndex[info.spriteId];
      if (sprite is LocalPlayerSprite) {
        // Make sure the ownerId is consistent with the connectionId.
        sprite.ownerId = info.connectionId;
        sprite.info = info;
      }
      if (Bot.isLocalBotConnectionId(info.connectionId)) {
        continue;
      }
      if (_network.peer.hasConnectionTo(info.connectionId) &&
          _network.peer.connections[info.connectionId]?.isActiveConnection() ==
              true) {
        _peerAutoHealAttempts.remove(info.connectionId);
      } else if (!_network.peer.hasConnectionTo(info.connectionId) &&
          _network.peer.hasHadConnectionTo(info.connectionId) &&
          info.connectionId != commanderId &&
          selfId != null &&
          info.connectionId != selfId &&
          selfId.compareTo(info.connectionId) < 0 &&
          (_network.isCommander() ||
              _network.gameState.isConnected(commanderId, info.connectionId) ||
              _network.gameState.isConnected(info.connectionId, commanderId))) {
        final int attempts = _peerAutoHealAttempts[info.connectionId] ?? 0;
        if (attempts < _MAX_PEER_AUTO_HEAL_ATTEMPTS) {
          _peerAutoHealAttempts[info.connectionId] = attempts + 1;
          _network.peer.resetClosedConnection(info.connectionId);
        }
      }
      if (!_network.peer.hasConnectionTo(info.connectionId) && !_network.peer.hasHadConnectionTo(info.connectionId)) {
        // Decide if I'm responsible for the connection.
        // Joining clients (!loader.completed()) proactively connect to all
        // in-game peers so a direct connection already exists if the commander
        // changes mid-join before existing peers know about the joiner.
        if (selfId != null &&
            info.connectionId != selfId &&
            (selfId.compareTo(info.connectionId) < 0 || !loader.completed())) {
          ConnectionWrapper conn = _network.peer.connectTo(info.connectionId);
          if (selfJoinedGame && info.connectionId != commanderId) {
            conn.markAsClientToClientConnection();
          }
        }
      } else if (!_network.isCommander() &&
          selfJoinedGame &&
          info.connectionId != selfId &&
          info.connectionId != commanderId) {
        // Connection may have been opened early via autoConnectToPeers() before
        // this peer appeared in GameState; promote it to a valid client-to-client
        // game connection so frames and sprites flow immediately.
        ConnectionWrapper? existing = _network.peer.connections[info.connectionId];
        if (existing != null && !existing.isValidGameConnection() && !existing.isClosedConnection()) {
          existing.markAsClientToClientConnection();
        }
      }
    }
  }

  clearFromNetworkUpdate(ByteWorldDestruction data) {
    Vec2 pos =  Vec2.fromProto(data.position);
    double radius = data.radius;
    int damage = data.damage;
    Vec2 velocity = Vec2.fromProto(data.velocity);
    explosionAt(
        location:pos, velocity:velocity,
        addParticles:data.addParticles, damage:damage,
        radius:radius, fromNetwork:true);
  }

  ByteWorldDestruction destructionAsNetworkUpdate(Vec2 pos, Vec2 velocity, double radius, int damage,
      bool addParticles) {
    return ByteWorldDestruction()
      ..position = pos.toProto()
      ..velocity = velocity.toProto()
      ..radius = radius
      ..addParticles = addParticles
      ..damage = damage;
  }

  ByteWorldDraw drawAsNetworkUpdate(Vec2 pos, Vec2 size, String colorString) {
    return
      ByteWorldDraw()
      ..position = pos.toProto()
      ..size = size.toProto()
      ..color = colorString;
  }
  
  void addVelocityFromExplosion(Vec2 location, int damage, double radius, bool doDamage, LocalPlayerSprite? damageDoer, Mod mod) {
    for (Sprite sprite in _spatialGrid.queryArea(location.x, location.y, radius)) {
      if (sprite is MovingSprite && sprite.collision) {
        int damageTaken = velocityForSingleSprite(sprite, location, radius, damage);
        if (doDamage && damageTaken > 0 && sprite.takesDamage(mod)) {
          if (damageDoer == null) {
            if (sprite is LocalPlayerSprite) {
              sprite.takeDamage(damageTaken.toInt(), sprite, mod);
            } else {
              log.info("Skipping damage $damageTaken - not inflicted by player.");
            }
          } else {
            sprite.takeDamage(damageTaken.toInt(), damageDoer, mod);
          }
        }
      }
    }
  }

  void syncSandboxModeFromGameState() {
    _powerupManager.mysteryPowerupEnabled =
        !_network.gameState.gameStateProto.sandboxMode;
  }

  startAsServer([String? name]) {
    assert(network().peer.connectedToServer());
    assert(network().peer.id != null);
    assert(loader.selectedWorldName() != null);
    addLocalPlayerSprite(name == null ? _localStorage['playerName'] : name);
    if (_configParams.getBool(ConfigParam.SANDBOX)) {
      _network.gameState.gameStateProto.sandboxMode = true;
    }
    syncSandboxModeFromGameState();
    _network.setAsActingCommander();
    final String? selected = loader.selectedWorldName();
    if (selected != null && selected.isNotEmpty) {
      _network.gameState.gameStateProto.mapName = selected;
    }
  }


  void addSprite(Sprite sprite) {
    sprite.attachImageIndex(_imageIndex);
    if (sprite.spawn_sound != null) {
      playSoundAtSprite(sprite, sprite.spawn_sound!, multiPlay: true);
    }
    spriteIndex.addSprite(sprite);
  }

  void removeSprite(int networkId) {
    if (networkId == playerSprite?.networkId) {
      log.severe("Removal of playerSprite is not allowed!");
      return;
    }
    // Remove any associated sound.
    _sounds.stopPlayId(spriteSoundPlayId(networkId));
    spriteIndex.removeSprite(networkId);
  }

  void replaceSprite(int id, Sprite sprite) {
    spriteIndex.replaceSprite(id, sprite);
  }

  void clearScreen() {
    spriteIndex.clear();
  }

  // Cached Firebase anonymous auth UID; populated once sign-in completes so
  // drawFpsCounters avoids per-frame JS interop lookups.
  String? _cachedFirebaseUid;

  /// Returns the signed-in Firebase UID, or `null` if unavailable or not yet
  /// signed in. Only caches non-null values so late sign-ins are still picked up.
  String? _currentFirebaseUid() {
    if (_cachedFirebaseUid != null) {
      return _cachedFirebaseUid;
    }
    return _cachedFirebaseUid = FirebaseInterop.currentUid();
  }

  void drawFpsCounters() {
    // Draw a discrete FPS readout just to the right of the top-left leave
    // button when in-game (or at the top-left corner during loading).
    double fpsX = 8.0;
    double fpsY = 6.0;
    final PlayerInfoProto? selfInfo = playerSprite?.info;
    if (selfInfo != null && selfInfo.inGame) {
      _mobileControls.updateCanvasSize(_width, _height);
      if (_mobileControls.hasButton(MobileControls.LEAVE_BUTTON)) {
        final Point<int> leaveBtn =
            _mobileControls.buttonLocation(MobileControls.LEAVE_BUTTON);
        final int leaveR =
            _mobileControls.buttonRadiusFor(MobileControls.LEAVE_BUTTON);
        fpsX = (leaveBtn.x + leaveR + 10).toDouble();
        fpsY = max(6.0, (leaveBtn.y - 6).toDouble());
      }
    }
    _canvas.save();
    _canvas.font = '600 11px monospace';
    _canvas.textAlign = 'left';
    _canvas.textBaseline = 'top';
    _canvas.strokeStyle = 'rgba(0, 0, 0, 0.45)'.toJS;
    _canvas.lineWidth = 2.0;
    _canvas.fillStyle = 'rgba(255, 255, 255, 0.58)'.toJS;
    final String? uid = _currentFirebaseUid();
    final String discreteFps = uid != null && uid.isNotEmpty
        ? '${_width}x${_height} ${_drawFps.fps().round()}fps uid: $uid'
        : '${_width}x${_height} ${_drawFps.fps().round()}fps';
    _canvas.strokeText(discreteFps, fpsX, fpsY);
    _canvas.fillText(discreteFps, fpsX, fpsY);
    _canvas.restore();

    if (localKeyState.debug) {
      final font = _canvas.font;
      final List<String> lines = [
        "DrawFps: $_drawFps",
        "Quality: ${qualityTier.name.toUpperCase()} (${(effectiveDetailScale * 100).round()}%) NetFPS: ${performanceGovernor.targetNetworkFrameRate()} SlowFrames: ${performanceGovernor.slowFrames}",
        "Sprites: ${spriteIndex.count()}  WorldMods: ${byteWorld.worldModificationCount}${byteWorld.hasExceededSeedLogCap ? ' (PNG)' : '/${ByteWorld.SEED_LOG_MAX_OPS}'}",
        "Command: ${_network.gameState.gameStateProto.actingCommanderId}",
        "Self: ${_network.peer.id}",
        ..._network.keyFrameDebugData(),
      ];
      _canvas.font = 'bold 14pt Calibri';
      _canvas.strokeStyle = "#000000".toJS;
      _canvas.lineWidth = 3;
      _canvas.fillStyle = "#ffeb3b".toJS;
      const double lineHeight = 20.0;
      final double startY = _height - 10.0 - (lines.length - 1) * lineHeight;
      for (int i = 0; i < lines.length; i++) {
        final double y = startY + i * lineHeight;
        _canvas.strokeText(lines[i], 8, y);
        _canvas.fillText(lines[i], 8, y);
      }
      _canvas.font = font;
    }
  }

  /// Loads sounds in the background after entering the game, preferring P2P
  /// peers when connected and falling back to server preloading when solo.
  void _tickBackgroundSounds(double duration) {
    if (_sounds.finishedLoadingSounds()) {
      return;
    }
    final Map<String, ConnectionWrapper> connections =
        _network.safeActiveConnections();
    if (connections.isNotEmpty) {
      _sounds.ensureIndexedForNetwork();
      _chunkHelper.requestSoundNetworkData(connections, duration);
    } else {
      _sounds.preloadSounds();
    }
  }

  num width() => _width;
  num height() => _height;
  Network network() => _network;
  ImageIndex imageIndex() => _imageIndex;
  PowerupManager? powerupManager() => _powerupManager;
  DeathScoreReporter? deathScoreReporter() => _deathScoreReporter;
  FpsCounter drawFps() => _drawFps;
  ConfigParams config() => _configParams;
  gaReporter() => _gaReporter;
  bool get isCommander => _network.isCommander();
  LocalStorage get localStorage => _localStorage;

  toString() => "World[${_network.peer.id}] commander ${_network.isCommander()}";

  final PerformanceGovernor performanceGovernor = PerformanceGovernor();
  /// Shared match seed used to generate deterministic death clip event IDs
  /// across all peers in the same match.
  String deathClipMatchSeed() {
    final GameStateProto proto = _network.gameState.gameStateProto;
    if (proto.hasGameUuid() && proto.gameUuid.isNotEmpty) {
      return proto.gameUuid;
    }
    if (proto.hasStartedAtEpochMillis()) {
      return 'm_${proto.startedAtEpochMillis}';
    }
    return 'm_${proto.actingCommanderId}';
  }

  /// Reports a death score observed by this client so both the victim and
  /// peers submit confirmations for potential Top-5 death clips.
  void notifyDeathScoreObserved(
    LocalPlayerSprite victim,
    int score,
    String label,
  ) {
    if (score <= 0) {
      return;
    }
    final bool isLocalVictim = victim.info.connectionId == _localPlayerConnectionId();
    deathClipUploader.refreshTop5();
    deathClipUploader.onDeathScoreObserved(
      matchSeed: deathClipMatchSeed(),
      victimConnectionId: victim.info.connectionId,
      victimName: victim.info.name,
      deathCount: victim.info.deaths,
      score: score,
      label: label,
      isLocalVictim: isLocalVictim,
      nowMs: clock.now().millisecondsSinceEpoch,
    );
  }

  final DeathClipRecorder deathClipRecorder = DeathClipRecorder();
  final DeathClipUploader deathClipUploader = DeathClipUploader();
  late final DeathClipTransferManager deathClipTransfer;

  QualityTier get qualityTier => performanceGovernor.tier;

  double get effectiveDetailScale {
    return performanceGovernor.effectiveDetailScale(drawFps().fps(),
        isCommander: isCommander);
  }

  void rollbackToRemoteMapSelection(String winnerId, String winnerMapName) {
    clearScreen();
    playerSprite = null;
    _inDeathCamera = false;
    _cameraZoom = 1.0;
    _network.gameState.reset();
    _network.gameState.gameStateProto.actingCommanderId = winnerId;
    if (winnerMapName.isNotEmpty) {
      _network.gameState.gameStateProto.mapName = winnerMapName;
    }
    _network.resetGameConnections();
    loader.rollbackForMapTieBreak();
    if (!_network.peer.connectedToServer() && _network.peer.id != null) {
      _network.peer.reconnect();
    }
  }

  void resetPartialJoinForNewCommander(ConnectionWrapper? newCommanderConn) {
    clearScreen();
    playerSprite = null;
    newCommanderConn?.resetHandshakeReceived();
    loader.resetPartialJoinForNewCommander();
  }
}
