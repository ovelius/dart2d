import 'dart:convert';
import 'dart:math';

import 'package:dart2d/net/state_updates.pb.dart';
import 'package:dart2d/phys/vec2.dart';
import 'package:dart2d/res/imageindex.dart';
import 'package:dart2d/net/net.dart';
import 'package:dart2d/net/negotiator.dart';
import 'package:dart2d/util/fps_counter.dart';
import 'package:dart2d/util/hud_messages.dart';
import 'package:dart2d/worlds/worlds.dart';
import 'package:web/web.dart';
import 'package:dart2d/bindings/annotations.dart';
import 'package:injectable/injectable.dart';
import 'package:logging/logging.dart' show Logger;
import 'loader_animation.dart';

/// Loading stages gating entry into gameplay in [WormWorld].
///
/// Note: Sound effects are intentionally NOT part of [LoaderState]; they are
/// loaded lazily in the background by `WormWorld._tickBackgroundSounds` only
/// after [Loader.completed] is true, so audio never blocks entering a match.
enum LoaderState {
  /// Fatal initialization or signaling error; waiting for user retry/reload.
  ERROR,

  /// Waiting for the local Peer/WebRTC client to open a connection to the
  /// signaling server.
  WEB_RTC_INIT,

  /// Connected to the signaling server; waiting for the initial list of
  /// online peer IDs.
  WAITING_FOR_PEER_DATA,

  /// Attempting to establish a WebRTC data channel (direct ICE or TURN relay)
  /// with at least one online peer before falling back to server asset loads.
  CONNECTING_TO_PEER,

  /// Downloading remaining game/sprite PNG assets from the HTTP server.
  LOADING_SERVER,

  /// Downloading remaining game/sprite PNG assets P2P from connected peers
  /// (falls back to [LOADING_SERVER] if transfer speed is too slow).
  LOADING_OTHER_CLIENT,

  /// Probing connected peers (`GameState` / pings) to discover whether an
  /// active match and acting commander already exist to join.
  FINDING_SERVER,

  /// Waiting for the acting commander to accept our `connectToGame` handshake
  /// (or reject if the match is full/already ended).
  CONNECTING_TO_GAME,

  /// Waiting for the player to enter a display name (`localStorage['playerName']`).
  WAITING_FOR_NAME,

  /// Waiting for the player to pick their fighter (`localStorage['playerSprite']`)
  /// while WebRTC/peer/image loading continues in the background banner below.
  PLAYER_SELECT,

  /// No active match found; waiting for the host player to pick a map.
  WORLD_SELECT,

  /// Waiting for the host's selected map image or procedural seed to load.
  WORLD_LOADING,

  /// Downloading the active world map/gamestate snapshot from the commander.
  LOADING_GAMESTATE,

  /// Waiting for the commander to confirm our `sendClientEnter` so
  /// `PlayerInfoProto.inGame` becomes true.
  LOADING_ENTERING_GAME,

  /// Stepping [ByteWorld] terrain/bedrock collision grid computation across
  /// frames until `byteWorldReady()` is true.
  COMPUTING_BYTE_WORLD,

  /// Joiner has loaded the world and been marked `inGame`; ready to start loop.
  LOADING_AS_CLIENT_COMPLETED,

  /// Host has loaded and computed the selected world; ready to start server loop.
  LOADED_AS_SERVER,
}

// What is a reasonable transfer speed when loading from other clients?
const ACCEPTABLE_TRANSFER_SPEED_BYTES_SECOND = 1024*70;
// How many of slow samples we accept before loading from server instead.
const SAMPLES_BEFORE_FALLBACK = 3;
// How often the FPS is computed.
const FRAME_SAMPLE_TIME = 0.5;
// Retry client connect after this time.
const CLIENT_CONNECT_RETRY_TIMER = 0.5;

@Singleton(scope: 'world')
class Loader {
  static const double CONNECTING_TO_GAME_TIMEOUT_SECONDS = 8.0;

  final Logger log = new Logger('Loader');
  final List<int> GAME_STATE_RESOURCES =
      new List.filled(1, ImageIndex.WORLD_IMAGE_INDEX);
  late Network _network;
  late PeerWrapper _peerWrapper;
  late ImageIndex _imageIndex;
  late LocalStorage _localStorage;
  late ChunkHelper _chunkHelper;
  late ByteWorld _byteWorld;
  late LobbyNavigator _lobbyNavigator;
  late CanvasRenderingContext2D _context;
  late int _width;
  late int _height;
  // Capture framerate every 0.5 seconds.
  FpsCounter _loaderFrameCounter = FpsCounter.withPeriod(FRAME_SAMPLE_TIME);

  // Buffered byteworld mutations (ByteWorldDraw / ByteWorldDestruction) in arrival order.
  final List<Object> bufferedByteWorldOps = [];
  List<dynamic>? _pendingSeedLogOps;
  bool _loadedViaSeedLog = false;
  bool _createGameShown = false;
  bool _startedServerImageLoad = false;
  double _missingGameNoticeRemaining = 0.0;

  // How many samples we have that indicates a slow data transfer.
  int _slowDownloadRateSamples = 0;

  LoaderState _currentState = LoaderState.WEB_RTC_INIT;
  LoaderState? _backgroundLoadState;
  bool _completed = false;
  double _nextClientConnectSendTime = 0.0;
  double _connectingToGameElapsed = 0.0;
  String? _activeJoinCommanderId = null;
  String? _lastClientEnterCommanderId = null;
  double _nextClientEnterSendTime = 0.0;

  LobbyNavigator get lobbyNavigator => _lobbyNavigator;

  int _byteWorldComputeSteps = 15;
  // How long until we can adjust _byteWorldComputeSteps again.
  double _nextAllowedAdjustSteps = FRAME_SAMPLE_TIME;

  String _currentMessage = "";
  final LoaderAnimation _animation = LoaderAnimation();
  double _selectorCenterpieceFade = 0.0;

  Loader(
         this._localStorage,
         WorldCanvas canvasElement,
         this._lobbyNavigator,
         this._imageIndex,
         this._network,
         this._chunkHelper,
         this._byteWorld) {
    this._peerWrapper = _network.getPeer();
    _context = canvasElement.context2D;
    _width = canvasElement.width;
    _height = canvasElement.height;
    _chunkHelper.worldMapNameProvider =
        () => _network.getGameState().gameStateProto.mapName;
    _chunkHelper.onSeedLogWorldReceived = _handleSeedLogWorldReceived;
    _network.addPeerDisconnectListener(_chunkHelper.evictByteWorldCacheForPeer);
  }

  void _handleSeedLogWorldReceived(String payload) {
    final Map<String, dynamic> decoded =
        jsonDecode(payload.substring(ByteWorld.SEED_LOG_PREFIX.length))
            as Map<String, dynamic>;
    final String mapName = decoded['mapName'] as String;
    final List<dynamic> ops = (decoded['ops'] as List<dynamic>?) ?? <dynamic>[];
    final GeneratedWorldResult? generated =
        WorldGenerator.generateFromMapKey(mapName);
    if (generated == null) {
      log.warning(
          "Received seedlog for non-generated map '$mapName'; falling back to PNG.");
      _chunkHelper.resetTransferForIndex(ImageIndex.WORLD_IMAGE_INDEX);
      return;
    }
    log.info(
        "Reconstructing world '$mapName' from seed + ${ops.length} modifications.");
    _network.getGameState().gameStateProto.mapName = mapName;
    _pendingSeedLogOps = ops;
    _loadedViaSeedLog = true;
    _imageIndex.addFromImageData(
        ImageIndex.WORLD_IMAGE_INDEX, generated.toDataUrl(), false);
  }

  Map<LoaderState, dynamic> _STATE_PRECONDITIONS = {
    LoaderState.LOADED_AS_SERVER: (LocalStorage storage){
      if (!storage.containsKey('playerSprite')) {
        throw "Missing playerSprite!";
      }
      if (!storage.containsKey('playerName')) {
        throw "Missing playerName!";
      }
    }
  };


  void loaderTick([double duration = 0.01]) {
    _loaderFrameCounter.timeSingleFrame(duration);
    DateTime now = DateTime.now();
    _loaderTickInternal(duration);
    if (!completed()) {
      HudMessages.drawNetworkStatusPill(
        _context,
        _network,
        _width.toDouble(),
        timeSeconds: DateTime.now().millisecondsSinceEpoch / 1000.0,
      );
    }
    int millis = DateTime.now().millisecondsSinceEpoch - now.millisecondsSinceEpoch;
    if (millis > 100) {
      log.warning("!!Loader tick took ${millis}");
    }
  }

  void _loaderTickInternal([double duration = 0.01]) {
    if (!_localStorage.containsKey('playerName')) {
      setState(LoaderState.WAITING_FOR_NAME);
      _animation.tick(duration, sharkAvailable: false);
      _animation.drawBackdrop(_context, _width, _height, showProwlingFin: true);
      // Start loading images while waiting for a name.
      _tickImagesLoad(duration);
      return;
    }
    if (!_imageIndex.playerResourcesLoaded() &&
        !_imageIndex.imagesIndexed() &&
        !_localStorage.containsKey('playerSprite')) {
      _imageIndex.loadCachedImages();
    }
    if (_imageIndex.playerResourcesLoaded() && !_localStorage.containsKey('playerSprite')) {
      final bool entering = _currentState != LoaderState.PLAYER_SELECT;
      if (entering) {
        _selectorCenterpieceFade = 1.0;
        _lobbyNavigator.startFadeIn();
        _backgroundLoadState = _currentState;
      }
      String? bgMessage;
      double? bgProgress;
      bool bgError = false;
      if (!_imageIndex.finishedLoadingImages()) {
        // Continue advancing connection & image loading while user picks a fighter.
        if (_backgroundLoadState != null) {
          _currentState = _backgroundLoadState!;
        }
        _advanceConnectionStage(duration);
        _backgroundLoadState = _currentState;
        bgMessage = _currentMessage;
        bgProgress = _computeLoadingProgress();
        bgError = _currentState == LoaderState.ERROR;
        _lobbyNavigator.stillFindingGame = !bgError;
      } else {
        _backgroundLoadState = null;
        // Tick connections in PLAYER_SELECT too so half-open peers time out and get pruned.
        _network.peer.tickConnections(duration, []);
        final bool foundGame = _network.findActiveGameConnection();
        if (_peerWrapper.getLastError() != null) {
          bgMessage = "ERROR: ${_peerWrapper.getLastError()}";
          bgError = true;
          _lobbyNavigator.stillFindingGame = false;
        } else if (!foundGame && !_createGameShown) {
          // Keep showing the bottom loader banner while probing peers for a game
          // instead of briefly flashing "CREATE NEW GAME".
          _lobbyNavigator.stillFindingGame = true;
          if (!_peerWrapper.connectedToServer()) {
            bgMessage = "Connecting to signaling server...";
          } else if (!_peerWrapper.hasReceivedActiveIds()) {
            bgMessage = "Connected! Checking who is online...";
          } else {
            bgMessage = _missingGameNoticeRemaining > 0.0
                ? "Game not found â€” checking ongoing games..."
                : _findingGameStatus();
          }
        } else if (foundGame && _network.fallbackFromMissingTargetGame()) {
          _missingGameNoticeRemaining = 1.5;
          _lobbyNavigator.stillFindingGame = true;
          bgMessage = "Game not found â€” checking ongoing games...";
        } else {
          _lobbyNavigator.stillFindingGame = false;
          // Once "Create New Game" has appeared, never lock the player back in "Finding game...".
          if (_network.getServerConnection() == null) {
            _createGameShown = true;
          }
          if (_missingGameNoticeRemaining > 0.0) {
            _missingGameNoticeRemaining =
                max(0.0, _missingGameNoticeRemaining - duration);
            bgMessage = "Game not found";
          }
        }
      }
      if (entering) {
        setState(LoaderState.PLAYER_SELECT);
      } else {
        _currentState = LoaderState.PLAYER_SELECT;
        _currentMessage = _STATE_DESCRIPTIONS[LoaderState.PLAYER_SELECT]!;
      }
      _drawSelectorWithBackdrop(duration);
      if (bgMessage != null && bgMessage.isNotEmpty) {
        _animation.drawStatusBanner(
          _context,
          _width.toDouble(),
          _height.toDouble(),
          bgMessage,
          progress: bgProgress,
          isError: bgError,
          bannerY: _height - max(48.0, _height * 0.10),
        );
      }
      return;
    }
    _backgroundLoadState = null;
    if (!_imageIndex.finishedLoadingImages()) {
      _selectorCenterpieceFade = 0.0;
      _advanceConnectionStage(duration);
    } else {
      _loaderGameStateTick(duration);
    }
    if (_currentMessage != "" && !completed()) {
      _moveSpinner(duration);
      drawCenteredText(_currentMessage);
    }
  }

  void _drawSelectorWithBackdrop(double duration) {
    final HTMLImageElement? shark = _loadedSharkImage();
    _animation.tick(duration, sharkAvailable: shark != null);
    _selectorCenterpieceFade =
        max(0.0, _selectorCenterpieceFade - duration.clamp(0.0, 0.1) * 2.4);
    _animation.drawBackdrop(
      _context,
      _width,
      _height,
      sharkImage: shark,
      centerpieceAlpha: _selectorCenterpieceFade,
      showProwlingFin: shark == null,
    );
    _lobbyNavigator.clearBackground = false;
    _lobbyNavigator.frame(duration);
  }

  /// Clears any pending map selection or partial world download from a full
  /// commander and returns the peer to [LoaderState.WORLD_SELECT] so it can
  /// stay in the lobby and start or join another game.
  void resetToWorldSelectOnFullGame() {
    _lobbyNavigator.clearSelectedWorldForRejection();
    if (!completed()) {
      bufferedByteWorldOps.clear();
      _pendingSeedLogOps = null;
      _loadedViaSeedLog = false;
      _nextClientConnectSendTime = 0.0;
      _connectingToGameElapsed = 0.0;
      _activeJoinCommanderId = null;
      _lastClientEnterCommanderId = null;
      _nextClientEnterSendTime = 0.0;
      _chunkHelper.resetTransferForIndex(ImageIndex.WORLD_IMAGE_INDEX);
      _imageIndex.clearImageLoader(ImageIndex.WORLD_IMAGE_INDEX);
      _byteWorld.reset();
      setState(LoaderState.WORLD_SELECT);
    }
  }

  void resetToPlayerSelect() {
    _currentState = LoaderState.PLAYER_SELECT;
    _lobbyNavigator.reset();
    _network.gameState.reset();
    _network.clearDiscoveredGames();
    _completed = false;
    bufferedByteWorldOps.clear();
    _pendingSeedLogOps = null;
    _loadedViaSeedLog = false;
    _nextClientConnectSendTime = 0.0;
    _activeJoinCommanderId = null;
    _lastClientEnterCommanderId = null;
    _nextClientEnterSendTime = 0.0;
    _chunkHelper.resetTransferForIndex(ImageIndex.WORLD_IMAGE_INDEX);
    if (_peerWrapper.id != null && !_peerWrapper.connectedToServer()) {
      _peerWrapper.reconnect();
    }
  }

  void rollbackForMapTieBreak() {
    _completed = false;
    bufferedByteWorldOps.clear();
    _pendingSeedLogOps = null;
    _loadedViaSeedLog = false;
    _nextClientConnectSendTime = 0.0;
    _activeJoinCommanderId = null;
    _lastClientEnterCommanderId = null;
    _nextClientEnterSendTime = 0.0;
    _chunkHelper.resetTransferForIndex(ImageIndex.WORLD_IMAGE_INDEX);
    _imageIndex.clearImageLoader(ImageIndex.WORLD_IMAGE_INDEX);
    _byteWorld.reset();
    setState(LoaderState.WORLD_LOADING);
  }

  void resetPartialJoinForNewCommander() {
    bufferedByteWorldOps.clear();
    _pendingSeedLogOps = null;
    _loadedViaSeedLog = false;
    _nextClientConnectSendTime = 0.0;
    _activeJoinCommanderId = null;
    _lastClientEnterCommanderId = null;
    _nextClientEnterSendTime = 0.0;
    _chunkHelper.resetTransferForIndex(ImageIndex.WORLD_IMAGE_INDEX);
    _imageIndex.clearImageLoader(ImageIndex.WORLD_IMAGE_INDEX);
    _byteWorld.reset();
    if (_currentState == LoaderState.LOADING_GAMESTATE ||
        _currentState == LoaderState.COMPUTING_BYTE_WORLD ||
        _currentState == LoaderState.LOADING_ENTERING_GAME) {
      setState(LoaderState.CONNECTING_TO_GAME);
    }
  }


  void _stepByteWorld(double duration) {
    if (!_byteWorld.worldImageSet()) {
      _initByteWorld(_lobbyNavigator.selectedWorldName == null ?
          "" : _lobbyNavigator.selectedWorldName!);
    }
    for (int i = 0; i < _byteWorldComputeSteps && !_byteWorld.bedrockComputed(); i++) {
      _byteWorld.bedrockStep();
    }
    int percentComplete = (_byteWorld.percentComplete() * 100).toInt();
    setState(LoaderState.COMPUTING_BYTE_WORLD, "Creating world ${percentComplete} %");
    _nextAllowedAdjustSteps -= duration;
    if (_nextAllowedAdjustSteps < 0) {
      _nextAllowedAdjustSteps += FRAME_SAMPLE_TIME;
      // This counter is ever 0.5s so we need to double it to get per second.
      double fps = _loaderFrameCounter.fps() * 2.0;
      if (fps > GAME_TARGET_FPS * 0.7) {
        // Increase at least by one..
        _byteWorldComputeSteps = _byteWorldComputeSteps + max(1, (_byteWorldComputeSteps * 0.5).toInt());
      } else if (fps < GAME_TARGET_FPS / 2 ) {
        _byteWorldComputeSteps = _byteWorldComputeSteps - (_byteWorldComputeSteps * 0.5).toInt();
      }
    }
  }

  void _initByteWorld([String map = ""]) {
    if (map.isNotEmpty) {
      _network.getGameState().gameStateProto.mapName = map;
    }
    final String effectiveMapName =
        map.isNotEmpty ? map : _network.getGameState().gameStateProto.mapName;
    HTMLImageElement worldImage = map.isNotEmpty
        ? _imageIndex.getImageByName(map)
        : _imageIndex.getImageById(ImageIndex.WORLD_IMAGE_INDEX);
    final GeneratedWorldResult? generated =
        WorldGenerator.generateFromMapKey(effectiveMapName);
    _byteWorld.setWorldImage(worldImage,
        bedrockCanvas: generated?.bedrockCanvas,
        fromPngSnapshot: map.isEmpty && !_loadedViaSeedLog);
  }

  void _advanceConnectionStage(double duration) {
    if (!_peerWrapper.connectedToServer()) {
      if (_peerWrapper.getLastError() != null) {
        if (!_imageIndex.finishedLoadingImages()) {
          _loadImagesStage(duration);
        }
        this._currentState =  LoaderState.ERROR;
        this._currentMessage = "ERROR: ${_peerWrapper.getLastError()}";
        return;
      }
      setState(LoaderState.WEB_RTC_INIT, "Connecting to signaling server...");
      return;
    }
    if (!_peerWrapper.hasReceivedActiveIds()) {
      setState(LoaderState.WAITING_FOR_PEER_DATA, "Connected! Checking who is online...");
      return;
    }
    final (int onlineCount, String peerLabel) = _onlinePeerSummary();
    if (!_network.hasOpenConnection() && !_peerWrapper.connectionsExhausted()) {
      setState(LoaderState.CONNECTING_TO_PEER,
          buildConnectingStatusMessage(onlineCount, peerLabel));
      return;
    }
    if (!_imageIndex.finishedLoadingImages()) {
      _loadImagesStage(duration);
    }
  }

  (int, String) _onlinePeerSummary() {
    final int onlineCount = max(0, (_peerWrapper.activeIds?.length ?? 1) - 1);
    final String peerLabel = onlineCount <= 0
        ? "No other peers online yet"
        : "$onlineCount ${onlineCount == 1 ? 'peer' : 'peers'} online";
    return (onlineCount, peerLabel);
  }

  String buildConnectingStatusMessage(int onlineCount, String peerLabel) {
    final int tryingCount = _peerWrapper.connections.length;
    if (tryingCount == 0) {
      return "$peerLabel Â· Scouting peers & spinning up WebRTC...";
    }
    final ConnectionWrapper conn = _peerWrapper.connections.values.firstWhere(
      (ConnectionWrapper c) => !c.closed,
      orElse: () => _peerWrapper.connections.values.first,
    );
    final String countTag =
        onlineCount > 0 ? "$tryingCount/$onlineCount" : "$tryingCount";
    final String effectiveLabel = (onlineCount <= 0 && tryingCount > 0)
        ? "$tryingCount ${tryingCount == 1 ? 'peer' : 'peers'}"
        : peerLabel;
    final String ice = conn.iceConnectionState;
    final IceState negState = conn.negotiator.iceState;
    if (conn.usesTurn && conn.negotiator.turnCandidateGathered) {
      return "$effectiveLabel ($countTag) Â· TURN relay locked in! [ICE:$ice]";
    }
    if (conn.usesTurn) {
      return "$effectiveLabel ($countTag) Â· Direct path blocked â€” summoning TURN relay [ICE:$ice]...";
    }
    if (ice == 'checking') {
      return "$effectiveLabel ($countTag) Â· ICE checking P2P tunnels [ICE:$ice]...";
    }
    if (negState == IceState.GATHER_COMPLETED) {
      return "$effectiveLabel ($countTag) Â· SDP & ICE candidates swapped [ICE:$ice]...";
    }
    if (conn.isOfferer) {
      return "$effectiveLabel ($countTag) Â· Sending WebRTC OFFER (ICE:$ice)...";
    }
    return "$effectiveLabel ($countTag) Â· Answering WebRTC OFFER (ICE:$ice)...";
  }

  /**
   * Try fetching resources from other clients.
   */
  void _tickImagesLoad(double duration) {
    if (_imageIndex.finishedLoadingImages()) {
      return;
    }
    Map<String, ConnectionWrapper> connections = _network.safeActiveConnections();
    if (connections.isEmpty) {
      return;
    }
    if (!_imageIndex.imagesIndexed()) {
      _imageIndex.loadImagesFromNetwork();
    }
    _chunkHelper.requestNetworkData(connections, duration);
  }

  void _loadImagesStage(double duration) {
    if (_currentState != LoaderState.LOADING_SERVER && _network.hasOpenConnection()) {
      _tickImagesLoad(duration);
      if (_currentState != LoaderState.LOADING_OTHER_CLIENT) {
        _chunkHelper.bytesPerSecondSamples().listen((int sample) {
          if (sample < ACCEPTABLE_TRANSFER_SPEED_BYTES_SECOND) {
            _slowDownloadRateSamples++;
          } else {
            _slowDownloadRateSamples = 0;
          }
        });
      }
      // load from client.
      setState(LoaderState.LOADING_OTHER_CLIENT,
          "Loading images from other client(s) ${_imageIndex.imagesLoadedString()} ${_chunkHelper.getTransferSpeed()}");
      if (_slowDownloadRateSamples < SAMPLES_BEFORE_FALLBACK) {
        // Continue loading from other clients.
        return;
      } else {
        // Fall through to load from Server.
        log.info("Slow download rate from clients, switching to server.");
      }
    }

    // Either we
    // 1) Didn't find a client to load data from OR
    // 2) We're currently in the state of loading form other client.
    // But somehow the connection closed on us :(
    if (!_imageIndex.imagesIndexed() ||
        _currentState == LoaderState.LOADING_OTHER_CLIENT ||
        (!_startedServerImageLoad && !_imageIndex.finishedLoadingImages())) {
      // Load everythng from the server.
      _startedServerImageLoad = true;
      _imageIndex.loadImagesFromServer();
    }
    setState(LoaderState.LOADING_SERVER,
        "Loading images from server ${_imageIndex.imagesLoadedString()}");
  }

  LoaderState currentState() => _currentState;
  String currentMessage() => _currentMessage;

  /// Re-enters the client join handshake after being demoted from a
  /// split-commander conflict before [winnerCommanderId] had us in its GameState.
  void rejoinAsClientAfterSplitCommanderDemotion(String winnerCommanderId) {
    if (!completed()) {
      return;
    }
    _completed = false;
    _activeJoinCommanderId = winnerCommanderId;
    _nextClientConnectSendTime = 0.0;
    _connectingToGameElapsed = 0.0;
    _lastClientEnterCommanderId = null;
    _nextClientEnterSendTime = 0.0;
    setState(LoaderState.CONNECTING_TO_GAME);
  }

  bool hasGameState() => _currentState == LoaderState.LOADING_AS_CLIENT_COMPLETED;
  bool loadedAsServer() => _currentState == LoaderState.LOADED_AS_SERVER;

  String _findingGameStatus() {
    int activeCount = 0;
    int pendingCount = 0;
    int connectionPongCount = 0;
    for (ConnectionWrapper connection in _network.peer.connections.values) {
      if (connection.isClosedConnection()) {
        continue;
      }
      if (connection.isActiveConnection()) {
        activeCount++;
        if (connection.initialPongReceived()) {
          connectionPongCount++;
        }
      } else {
        pendingCount++;
      }
    }
    if (activeCount == 0) {
      if (pendingCount > 0) {
        final (int onlineCount, String peerLabel) = _onlinePeerSummary();
        return buildConnectingStatusMessage(onlineCount, peerLabel);
      }
      return "Waiting for peers to connect...";
    }
    return "Finding game to join... $connectionPongCount/$activeCount";
  }

  void _loaderGameStateTick([double duration = 0.01]) {
    if (_lobbyNavigator.browsingActiveGames) {
      _network.peer.tickConnections(duration, []);
      _tickWorldSelect(duration);
      return;
    }
    if (_lobbyNavigator.forceCreateNewGame) {
      _activeJoinCommanderId = null;
      _lastClientEnterCommanderId = null;
      _tickWorldSelect(duration);
      return;
    }
    // Tick connections so half-open peers time out and get pruned in FINDING_SERVER.
    _network.peer.tickConnections(duration, []);
    if (!_network.findActiveGameConnection()) {
      if (_createGameShown) {
        _tickWorldSelect(duration);
        return;
      }
      setState(LoaderState.FINDING_SERVER, _findingGameStatus());
      return;
    }
    ConnectionWrapper? serverConnection = _network.getServerConnection();
    if (serverConnection == null) {
      _activeJoinCommanderId = null;
      _lastClientEnterCommanderId = null;
      _tickWorldSelect(duration);
      return;
    }

    if (_activeJoinCommanderId != null &&
        _activeJoinCommanderId != serverConnection.id) {
      log.info(
          "Commander changed from $_activeJoinCommanderId to ${serverConnection.id} while in $_currentState");
      _nextClientConnectSendTime = 0.0;
      _connectingToGameElapsed = 0.0;
      _lastClientEnterCommanderId = null;
      _nextClientEnterSendTime = 0.0;
      if (!_imageIndex.imageIsLoaded(ImageIndex.WORLD_IMAGE_INDEX) &&
          !_lobbyNavigator.worldSelectedAndLoaded()) {
        // Restart world image download from the new commander, whose ByteWorld
        // already includes prior mutations.
        _chunkHelper.resetTransferForIndex(ImageIndex.WORLD_IMAGE_INDEX);
        bufferedByteWorldOps.clear();
      }
    }
    _activeJoinCommanderId = serverConnection.id;

    // Maybe trigger resend of reliable data.
    serverConnection.tick(duration, []);


    String? selectedWorldName = _lobbyNavigator.selectedWorldName;
    // A world image has been selected and is currently loading.
    if (selectedWorldName != null
      && !_imageIndex.imageNameIsLoaded(selectedWorldName)) {
      setState(LoaderState.WORLD_LOADING);
      return;
    }
    if (_lobbyNavigator.worldSelectedAndLoaded()) {
      if (!_byteWorld.byteWorldReady()) {
        _stepByteWorld(duration);
        return;
      } else  if (!serverConnection.isValidGameConnection()) {
        print("Not valid gamestate: ${_network.getGameState().gameStateProto.toDebugString()}");
        _connectToGameAndLoadGameState(duration, serverConnection);
        return;
      }
    }

    if (_byteWorld.byteWorldReady()) {
      // Actually enter game.
      _enterGame(serverConnection, duration);
    } else if (_imageIndex.imageIsLoaded(ImageIndex.WORLD_IMAGE_INDEX)) {
      // World loaded compute bedrock data.
      _stepByteWorld(duration);
    } else {
      _connectToGameAndLoadGameState(duration, serverConnection);
    }
  }

  void _tickWorldSelect(double duration) {
    if (_lobbyNavigator.worldSelectedAndLoaded()) {
      if (_byteWorld.byteWorldReady()) {
        setState(LoaderState.LOADED_AS_SERVER);
      } else {
        // World loaded compute bedrock data.
        _stepByteWorld(duration);
      }
    } else if (_lobbyNavigator.selectedWorldName != null) {
      setState(LoaderState.WORLD_LOADING);
    } else {
      final bool entering = _currentState != LoaderState.WORLD_SELECT;
      if (entering) {
        _selectorCenterpieceFade =
            _currentState == LoaderState.PLAYER_SELECT ? 0.0 : 1.0;
        _lobbyNavigator.startFadeIn();
      }
      _drawSelectorWithBackdrop(duration);
      setState(LoaderState.WORLD_SELECT);
    }
  }

  void _enterGame(ConnectionWrapper serverConnection,
      [double duration = 0.01]) {
    PlayerInfoProto? ourPlayerInfo = _network
        .getGameState()
        .playerInfoByConnectionId(_network.getPeer().getId());
    if (ourPlayerInfo == null || !ourPlayerInfo.inGame) {
      _nextClientEnterSendTime -= duration;
      if (_currentState != LoaderState.LOADING_ENTERING_GAME ||
          _lastClientEnterCommanderId != serverConnection.id ||
          _nextClientEnterSendTime < 0) {
        if (ourPlayerInfo == null) {
          final String? playerSpriteName = _localStorage['playerSprite'];
          final String? playerName = _localStorage['playerName'];
          if (playerSpriteName == null || playerName == null) {
            setState(playerName == null
                ? LoaderState.WAITING_FOR_NAME
                : LoaderState.PLAYER_SELECT);
            return;
          }
          final int playerSpriteId =
              _imageIndex.getImageIdByName(playerSpriteName);
          serverConnection.connectToGame(playerName, playerSpriteId);
        } else {
          serverConnection.sendClientEnter();
        }
        _lastClientEnterCommanderId = serverConnection.id;
        _nextClientEnterSendTime = CLIENT_CONNECT_RETRY_TIMER;
      }
      setState(LoaderState.LOADING_ENTERING_GAME);
    } else {
      setState(LoaderState.LOADING_AS_CLIENT_COMPLETED);
    }
  }

  void _connectToGameAndLoadGameState(double duration, ConnectionWrapper serverConnection) {
    if (!serverConnection.isValidGameConnection()) {
      if (_currentState != LoaderState.CONNECTING_TO_GAME) {
        _connectingToGameElapsed = 0.0;
      }
      _connectingToGameElapsed += duration;
      if (_connectingToGameElapsed >= CONNECTING_TO_GAME_TIMEOUT_SECONDS) {
        log.warning(
            "Timed out connecting to game on ${serverConnection.id} after "
            "${_connectingToGameElapsed.toStringAsFixed(1)}s; closing connection.");
        _connectingToGameElapsed = 0.0;
        _nextClientConnectSendTime = 0.0;
        _activeJoinCommanderId = null;
        bufferedByteWorldOps.clear();
        serverConnection.close("Connecting to game timed out");
        setState(LoaderState.FINDING_SERVER, _findingGameStatus());
        return;
      }
      _nextClientConnectSendTime -= duration;
      if (_currentState != LoaderState.CONNECTING_TO_GAME
         || _nextClientConnectSendTime < 0) {
        final String? playerSpriteName = _localStorage['playerSprite'];
        final String? playerName = _localStorage['playerName'];
        if (playerSpriteName == null || playerName == null) {
          setState(
              playerName == null
                  ? LoaderState.WAITING_FOR_NAME
                  : LoaderState.PLAYER_SELECT);
          return;
        }
        int playerSpriteId = _imageIndex.getImageIdByName(playerSpriteName);
        serverConnection.connectToGame(playerName, playerSpriteId);
        _nextClientConnectSendTime = CLIENT_CONNECT_RETRY_TIMER;
      }
      setState(LoaderState.CONNECTING_TO_GAME);
      // Keep buffers empty, we're not loading world yet.
      bufferedByteWorldOps.clear();
    } else if (!_byteWorld.byteWorldReady()) {
      _connectingToGameElapsed = 0.0;
      _chunkHelper.requestSpecificNetworkData(
          {serverConnection.id : serverConnection}, duration,
          GAME_STATE_RESOURCES);
      // TODO figure out percentage of multiple items?
      int percentComplete = (_chunkHelper.getCompleteRatio(GAME_STATE_RESOURCES[0]) * 100).toInt();
      setState(LoaderState.LOADING_GAMESTATE, "Loading gamestate... ${percentComplete}% ${_chunkHelper.getTransferSpeed()}");
    }
  }

  HTMLImageElement? _loadedSharkImage() {
    if (_imageIndex.imagesIndexed() && _imageIndex.imageNameIsLoaded(LOADER_SPRITE)) {
      return _imageIndex.getImageByName(LOADER_SPRITE);
    }
    return null;
  }

  double? _computeLoadingProgress() {
    switch (_currentState) {
      case LoaderState.LOADING_SERVER:
      case LoaderState.LOADING_OTHER_CLIENT:
        if (IMAGE_SOURCES.isEmpty) return null;
        return (_imageIndex.loadedImages.length / IMAGE_SOURCES.length)
            .clamp(0.0, 1.0);
      case LoaderState.LOADING_GAMESTATE:
        return _chunkHelper
            .getCompleteRatio(GAME_STATE_RESOURCES[0])
            .clamp(0.0, 1.0);
      case LoaderState.COMPUTING_BYTE_WORLD:
        return _byteWorld.percentComplete().clamp(0.0, 1.0);
      default:
        return null;
    }
  }

  void drawCenteredText(String text, [int? y, int size = 20]) {
    _animation.draw(
      _context,
      _width,
      _height,
      message: text,
      sharkImage: _loadedSharkImage(),
      progress: _computeLoadingProgress(),
      isError: _currentState == LoaderState.ERROR,
    );
  }

  void _moveSpinner(double duration) {
    _animation.tick(duration, sharkAvailable: _loadedSharkImage() != null);
  }

  void markCompleted() {
    _completed = true;
  }

  bool completed() => _completed;

  _applyBufferedByteWorldOperations() {
    // It became ready.
    if (_byteWorld.byteWorldReady()) {
      if (_pendingSeedLogOps != null) {
        _byteWorld.replaySeedLogOps(_pendingSeedLogOps!);
        _pendingSeedLogOps = null;
      }
      for (final Object op in bufferedByteWorldOps) {
        if (op is ByteWorldDraw) {
          _byteWorld.drawFromNetworkUpdate(op);
        } else if (op is ByteWorldDestruction) {
          _byteWorld.clearAt(Vec2.fromProto(op.position), op.radius);
        }
      }
      bufferedByteWorldOps.clear();
    }
  }

  setState(LoaderState state, [String? message = null]) {
    if (_STATE_PRECONDITIONS.containsKey(state)) {
      _STATE_PRECONDITIONS[state](_localStorage);
    }
    if (_currentState != state) {
      log.info("Loader state changes from $_currentState to $state");
      if (_currentState == LoaderState.COMPUTING_BYTE_WORLD &&
         state == LoaderState.LOADING_ENTERING_GAME) {
          _applyBufferedByteWorldOperations();
      }
    }
    this._currentState = state;
    if (message == null) {
      this._currentMessage = _STATE_DESCRIPTIONS[state]!;
    } else {
      this._currentMessage = message;
    }
  }

  String? selectedWorldName() => _lobbyNavigator.selectedWorldName;
}

Map<LoaderState, String> _STATE_DESCRIPTIONS = {
  LoaderState.WEB_RTC_INIT : "Waiting for WebRTC init",
  LoaderState.WAITING_FOR_PEER_DATA : "Fetching list of active peers...",
  LoaderState.CONNECTING_TO_PEER : "Attempting to connect to a peer...",
  LoaderState.LOADING_SERVER: "Loading resources from server...",
  LoaderState.LOADING_OTHER_CLIENT: "Loading resources from client...",

  LoaderState.CONNECTING_TO_GAME: "Connecting to game...",

  LoaderState.WAITING_FOR_NAME: "Waiting to receive a player name...",
  LoaderState.PLAYER_SELECT: "Waiting for player select...",
  LoaderState.WORLD_SELECT: "",
  LoaderState.WORLD_LOADING: "Loading selected world...",

  LoaderState.FINDING_SERVER: "Finding game to join...",
  LoaderState.LOADING_AS_CLIENT_COMPLETED: "Loading completed.",
  LoaderState.LOADED_AS_SERVER: "Joining as first player...",
  LoaderState.LOADING_ENTERING_GAME: "Entering game...",
  LoaderState.COMPUTING_BYTE_WORLD: "Creating world...",
};
