import 'package:clock/clock.dart';
import 'package:dart2d/net/peer.dart';
import 'package:dart2d/net/state_updates.dart';
import 'package:dart2d/net/state_updates.pb.dart';
import 'package:injectable/injectable.dart';

import 'connection.dart';
import 'package:dart2d/sprites/sprites.dart';
import 'package:dart2d/bindings/annotations.dart';
import 'package:dart2d/worlds/worlds.dart';
import 'package:dart2d/util/util.dart';
import 'package:logging/logging.dart' show Logger;
import 'package:web/web.dart' as web;

import 'helpers.dart';
import 'game_discovery.dart';
import 'game_state_update_handler.dart';
import 'network_fps_governor.dart';

export 'game_discovery.dart' show DiscoveredGame;

// Network has 2 keyframes per second.
const KEY_FRAME_DEFAULT = 1.0 / 2;

@Singleton(scope: 'world')
class Network {
  final Logger log = new Logger('Network');
  WormWorld? _world;
  WormWorld get world => _world!;
  set world(WormWorld value) => _world = value;
  GameState gameState;
  late HudMessages _hudMessages;
  late SpriteIndex _spriteIndex;
  GaReporter _gaReporter;
  ConnectionFactory _connectionFactory;
  ConnectionFactory get connectionFactory => _connectionFactory;
  late KeyState _localKeyState;
  late PeerWrapper peer;
  PacketListenerBindings _packetListenerBindings;
  late FpsCounter _drawFps;
  double getCurrentFps() => _drawFps.fps();
  // Threshold (half server rate) and hold duration for backgrounded-timer commander handoff.
  static const double LOW_TIMER_FPS_THRESHOLD =
      NetworkFpsGovernor.LOW_TIMER_FPS_THRESHOLD;
  static const double LOW_TIMER_TRANSFER_DURATION_SECONDS =
      NetworkFpsGovernor.LOW_TIMER_TRANSFER_DURATION_SECONDS;
  static const double STABLE_COMMANDER_SERVER_DISCONNECT_SECONDS = 10.0;
  String? _stableCommanderId;
  double _stableCommanderDurationSeconds = 0.0;
  double _signalingReconnectWaitSeconds = 0.0;
  static const double SIGNALING_RECONNECT_TIMEOUT_SECONDS = 5.0;
  String _lastObservedCommanderId = "";
  Set<String> _lastProblematicConnectionIds = <String>{};
  // If we are client, this indicates that the commander
  // is unable to ack our data.
  static const Duration COMMAND_TRANSFER_TIMEOUT = Duration(seconds: 5);
  int commanderFramesBehind = 0;
  String? _pendingCommandTransfer = null;
  DateTime? _pendingCommandTransferStartedAt;
  String? formerCommanderId;
  // Disables automatic command role transfer when the commander's FPS is low.
  // Used in tests that step frames manually with large durations (e.g. KEY_FRAME_DEFAULT),
  // which would otherwise look like a low framerate and trigger unexpected commander handoffs.
  bool disableCommandTransferHeuristicForTest = false;
  bool skipWorldSpriteBundleOnKeyUpdateForTest = false;

  Network(
      this._gaReporter,
      this._connectionFactory,
      HudMessages hudMessages,
      this.gameState,
      this._packetListenerBindings,
      FpsCounter clientFrameCounter,
      ServerChannel serverChannel,
      ConfigParams configParams,
      SpriteIndex spriteIndex,
      KeyState localKeyState,
      SessionStorage sessionStorage) {
    this._hudMessages = hudMessages;
    this._spriteIndex = spriteIndex;
    this._drawFps = clientFrameCounter;
    this._localKeyState = localKeyState;
    peer = new PeerWrapper(_connectionFactory, this, hudMessages, configParams,
        serverChannel, _packetListenerBindings, _gaReporter, sessionStorage);
    targetGameUuid = configParams.getString(ConfigParam.GAME);
    final String preferredPeer = configParams.getString(ConfigParam.PEER);
    if (preferredPeer.isNotEmpty) {
      peer.preferredPeerId = preferredPeer;
    }

    _packetListenerBindings.bindHandler(
        StateUpdate_Update.gameState, _gameStateUpdateHandler.handle);
    _packetListenerBindings.bindHandler(StateUpdate_Update.clientStatusData,
        (ConnectionWrapper connection, StateUpdate stateUpdate) {
        _handleClientStatusData(connection.id, stateUpdate.clientStatusData);
    });
    _packetListenerBindings.bindHandler(StateUpdate_Update.userMessage,
        (ConnectionWrapper connection, StateUpdate stateUpdate) {
      if (!matchesActiveGameUuid(stateUpdate)) {
        return;
      }
      _forwardUpdateToDisconnectedPeers(connection, stateUpdate);
    });
    _packetListenerBindings.bindHandler(StateUpdate_Update.particleEffects,
        (ConnectionWrapper connection, StateUpdate stateUpdate) {
      _forwardUpdateToDisconnectedPeers(connection, stateUpdate);
    });
    _packetListenerBindings.bindHandler(
        StateUpdate_Update.playerUiAction,
        (ConnectionWrapper connection, StateUpdate stateUpdate) {
      _forwardUpdateToDisconnectedPeers(connection, stateUpdate);
    });
    _packetListenerBindings.bindHandler(StateUpdate_Update.leaveEndedMatch,
        (ConnectionWrapper connection, _) {
      connection.resetHandshakeReceived();
      departedEndedMatchPeerIds.add(connection.id);
      final PlayerInfoProto? removed =
          gameState.removeByConnectionId(world, connection.id);
      if (removed != null) {
        gameState.removeOwnedProjectilesForPlayer(world, removed);
      }
      if (connection.id == gameState.gameStateProto.actingCommanderId) {
        final Map<String, ConnectionWrapper> remaining =
            Map.of(safeActiveConnections())..remove(connection.id);
        for (final PlayerInfoProto p in gameState.playerInfoList()) {
          if (p.connectionId != peer.id &&
              !remaining.containsKey(p.connectionId)) {
            gameState.removeByConnectionId(world, p.connectionId);
          }
        }
        gameState.gameStateProto.actingCommanderId = "";
        final String? newCommander = findNewCommander(remaining);
        if (newCommander == peer.id) {
          setAsActingCommander();
        } else if (newCommander != null) {
          gameState.gameStateProto.actingCommanderId = newCommander;
        }
      }
      if (isCommander()) {
        gameState.markAsUrgent();
        if (world.winScreenActive) {
          world.checkAllRematchVotes();
        }
      }
      if (configParams.getString(ConfigParam.BOT_ENABLED).isNotEmpty &&
          world.winScreenActive) {
        world.continueFromWinScreen();
      }
    });

    _packetListenerBindings.bindHandler(StateUpdate_Update.commanderGameReply,
        (ConnectionWrapper connection, StateUpdate stateUpdate) {
      CommanderGameReply reply = stateUpdate.commanderGameReply;
      if (reply.challengeReply == CommanderGameReply_ChallengeReply.REJECT_FULL) {
        hudMessages.display("Game is full :/");
        _rejectedFullCommanders.add(connection.id);
        _disconnectFromFullGamePeers(gameState.gameStateProto);
        gameState.reset();
        connection.close("Game full");
        world.loader.resetToWorldSelectOnFullGame();
      }
    });

    _packetListenerBindings.bindHandler(StateUpdate_Update.transferCommand,
        (ConnectionWrapper connection, _) {
      if (!world.loaderCompleted()) {
        log.warning(
            "Can not transfer command to us before loading has completed. Dropping request.");
        return;
      }
      // Commander wants us to take command.
      log.info("Converting self ${peer.id} to commander");
      _acceptedCommandTransferFrom = connection.id;
      this.convertToCommander(this.safeActiveConnections(), null);
      _gaReporter.reportEvent(
          "convert_self_to_commander_on_request", "Commander");
    });

    _packetListenerBindings.bindHandler(StateUpdate_Update.commanderSwitchFromClosedConnection,
            (ConnectionWrapper connection, StateUpdate update) {
      final String ourCommanderId = getGameState().gameStateProto.actingCommanderId;
      final String proposedCommanderId = update.commanderSwitchFromClosedConnection;
      if (ourCommanderId == proposedCommanderId) {
        // We have the same view of the world, nothing to do here.
        return;
      }
      if (proposedCommanderId == peer.id) {
        // Someone elected us a commander.
        log.info("${connection.id} elected us ${peer.id} as commander but we have $ourCommanderId");
        if (hasNetworkProblem()) {
          // This is transient, we'll probably also switch commander soon.
          // Probably it's going to be us.
          // Ignore this.
          return;
        }
        // Suggest to commander we should be the commander, and send our current
        // GameState back so if the current commander keeps command, the sender
        // converges back instead of staying stranded on us as a non-commander.
        if (ourCommanderId.isNotEmpty) {
          peer.sendSingleStateUpdate(StateUpdate()
            ..suggestSelfCommander = _createClientStatusData()
            ..attachSingleTonUniqueDataReceipt(), onlySendTo: ourCommanderId);
          connection.sendSingleUpdate(StateUpdate()
            ..gameState = getGameState().gameStateProto
            ..attachUniqueDataReceipt(connection));
        }
        return;
      }
      // A peer elected a third peer (proposedCommanderId != peer.id) while we
      // still have a different actingCommanderId: resolve deterministically.
      if (!isCommander() &&
          ourCommanderId.isNotEmpty &&
          proposedCommanderId.isNotEmpty) {
        final ConnectionWrapper? proposedConn =
            safeActiveConnections()[proposedCommanderId];
        final ConnectionWrapper? ourCommanderConn =
            safeActiveConnections()[ourCommanderId];
        if (commanderIdOutranks(proposedCommanderId, ourCommanderId) &&
            proposedConn != null &&
            proposedConn.isActiveConnection() &&
            !proposedConn.hasSendFailures()) {
          log.info(
              "${connection.id} elected $proposedCommanderId which outranks $ourCommanderId; adopting $proposedCommanderId.");
          gameState.gameStateProto.actingCommanderId = proposedCommanderId;
        } else if (ourCommanderConn != null &&
            ourCommanderConn.isActiveConnection() &&
            !ourCommanderConn.hasSendFailures()) {
          connection.sendSingleUpdate(StateUpdate()
            ..gameState = getGameState().gameStateProto
            ..attachUniqueDataReceipt(connection));
        }
      }
    });
    _packetListenerBindings.bindHandler(StateUpdate_Update.suggestSelfCommander,
            (ConnectionWrapper connection, StateUpdate update) {
      if (!isCommander()) {
        log.warning("Got suggested command transfer from ${connection.id} without being commander");
        return;
      }
      ClientStatusData clientStatusData = update.suggestSelfCommander;

      int stableConnections = 0;
      for (ConnectionWrapper c in safeActiveConnections().values) {
        if (c.isValidGameConnection() && !c.isProblematicFramesBehind()) {
          stableConnections++;
        }
      }

      log.info("Command transfer request by ${connection.id} with ${clientStatusData.connectionInfo.length} connections we have ${stableConnections}");

      if (stableConnections < clientStatusData.connectionInfo.length) {
        _sendPendingCommandTransfer(connection, "better connections");
      }
    });
  }

  Set<String> _lastReportedConnectionIds = <String>{};

  bool _sameConnectionIdSet(Set<String> a, Set<String> b) =>
      a.length == b.length && a.containsAll(b);

  Set<String> _currentValidConnectionIds() => <String>{
        for (final ConnectionWrapper c in safeActiveConnections().values)
          if (c.isValidGameConnection()) c.id,
      };

  _handleClientStatusData(String connectionId, ClientStatusData data) {
    /// Update the list of connections for this player.
    PlayerInfoProto? info = gameState.playerInfoByConnectionId(connectionId);
    if (info == null) {
      return;
    }
    final Set<String> previousIds = <String>{
      for (final ConnectionInfoProto c in info.connectionInfo) c.id,
    };
    final Set<String> newIds = <String>{
      for (final ConnectionInfoProto c in data.connectionInfo) c.id,
    };
    info.fps = data.fps;
    info.connectionInfo.clear();
    info.connectionInfo.addAll(data.connectionInfo);
    if (isCommander()) {
      if (!_sameConnectionIdSet(previousIds, newIds)) {
        gameState.markAsUrgent();
      }
      pruneUnreachableDisconnectedPlayers();
    } else {
      final String commanderId = gameState.gameStateProto.actingCommanderId;
      if (commanderId.isNotEmpty &&
          connectionId != commanderId &&
          previousIds.contains(commanderId) &&
          !newIds.contains(commanderId) &&
          !(peer.connections[commanderId]?.isActiveConnection() ?? false)) {
        // Bridge peer (e.g. A) lost its connection to commander (B) while we
        // (C) had no direct link to B: give up healing C->B and switch to A.
        peer.connections[commanderId]?.close("Bridge lost commander");
        final String? newCommander = findNewCommander(safeActiveConnections());
        if (newCommander != null && newCommander != peer.id) {
          gameState.gameStateProto.actingCommanderId = newCommander;
          peer.sendSingleStateUpdate(StateUpdate()
            ..commanderSwitchFromClosedConnection = newCommander
            ..attachSingleTonUniqueDataReceipt());
        }
      }
    }
  }

  /// Returns true if at least one active, valid connected peer still reports
  /// an active connection to [playerId] in its [ClientStatusData].
  bool shouldKeepDisconnectedPlayer(String playerId) {
    if (playerId == peer.id || Bot.isLocalBotConnectionId(playerId)) {
      return true;
    }
    for (final ConnectionWrapper conn in safeActiveConnections().values) {
      if (conn.id == playerId || !conn.isValidGameConnection()) {
        continue;
      }
      if (gameState.isConnected(conn.id, playerId)) {
        return true;
      }
    }
    return false;
  }

  void pruneUnreachableDisconnectedPlayers() {
    final List<String> toRemove = [];
    for (final PlayerInfoProto p in gameState.playerInfoList()) {
      if (p.connectionId == peer.id) {
        continue;
      }
      final ConnectionWrapper? direct = peer.connections[p.connectionId];
      final bool hasDirect = direct != null && !direct.isClosedConnection();
      if (!hasDirect && !shouldKeepDisconnectedPlayer(p.connectionId)) {
        toRemove.add(p.connectionId);
      }
    }
    for (final String id in toRemove) {
      log.info("Pruning unreachable player $id from GameState");
      gameState.removeByConnectionId(world, id);
    }
  }

  /**
   * Our goal is to always have a connection to a commander.
   * This is checked when a connection is dropped.
   * Potentially this method will elect a new commander.
   * returns the id of the new commander, or null if no new commander was needed.
   *  peers.
   */
  String? findNewCommander(Map connections, {bool ignoreSelf = false}) {
    if (!isCommander()) {
      if (!gameState.isInGame(peer.id!)) {
        log.info("No active game found for us, no commander role to transfer.");
        return null;
      }
    }
    List<String> validKeys = [];
    for (String key in connections.keys) {
      // Someone not in GameState or never opened is not valid...
      ConnectionWrapper connection = connections[key];
      if (!connection.isActiveConnection()) {
        continue;
      }
      if (connection.id == gameState.gameStateProto.actingCommanderId) {
        log.info("${peer.id} has a commander connection using ${key}");
        return null;
      }
      if (connection.isValidGameConnection()) {
        validKeys.add(key);
      }
    }
    if (!ignoreSelf) {
      return _selectBestCommanderCandidate(
        [peer.id!, ...validKeys],
        excludePeerId: gameState.gameStateProto.actingCommanderId,
        requirePlayerInfo: false,
        preferHigherFps: false,
      );
    } else {
      return _selectBestCommanderCandidate(
        validKeys,
        excludePeerId: peer.id,
        requirePlayerInfo: true,
        preferHigherFps: true,
        logSelection: true,
      );
    }
  }

  /**
   * Counts confirmed mutual direct connections in GameState for [candidateId]
   * to other in-game peers (excluding [excludePeerId], such as a departing or
   * dropped commander).
   */
  int _countConfirmedPeerConnections(
      String candidateId, {String? excludePeerId}) {
    PlayerInfoProto? info = gameState.playerInfoByConnectionId(candidateId);
    if (info == null) {
      return 0;
    }
    Set<String> connectedPeers = {};
    for (ConnectionInfoProto conn in info.connectionInfo) {
      String otherId = conn.id;
      if (otherId == candidateId || otherId == excludePeerId) {
        continue;
      }
      if (!gameState.isInGame(otherId)) {
        continue;
      }
      if (_hasMutualDirectConnection(candidateId, otherId)) {
        connectedPeers.add(otherId);
      }
    }
    return connectedPeers.length;
  }

  bool _isCandidateReadyToCommand(String candidateId) {
    final PlayerInfoProto? info = gameState.playerInfoByConnectionId(candidateId);
    if (candidateId == peer.id) {
      return safeLoaderCompleted() && (info?.inGame ?? false);
    }
    return info?.inGame ?? false;
  }

  /// Selects the best commander candidate from [candidateIds] using a
  /// deterministic, step-by-step ranking order:
  ///
  /// 1. **In-game readiness**: candidates currently in-game
  ///    ([_isCandidateReadyToCommand]) outrank still-loading candidates.
  /// 2. **Mesh connectivity**: among equally ready candidates, prefer the one
  ///    with the most confirmed mutual direct connections to other in-game peers
  ///    (excluding [excludePeerId], e.g. a departing or dropped commander).
  /// 3. **Frame rate (graceful handoff only)**: when [preferHigherFps] is true,
  ///    break connectivity ties by highest reported `PlayerInfoProto.fps`.
  /// 4. **Deterministic peer-ID tie-break**: break any remaining tie using
  ///    [commanderIdOutranks] (lowest lexicographical peer ID wins).
  ///
  /// When [requirePlayerInfo] is true, candidates missing from `GameState` are
  /// skipped (used during graceful handoff so command is never transferred to
  /// a peer not yet in `GameState`). Returns `null` if no valid candidate
  /// exists.
  String? _selectBestCommanderCandidate(
    List<String> candidateIds, {
    required String? excludePeerId,
    required bool requirePlayerInfo,
    required bool preferHigherFps,
    bool logSelection = false,
  }) {
    String? bestKey;
    bool bestReady = false;
    int bestConnections = -1;
    double bestFps = -1;

    for (final String candidateId in candidateIds) {
      final PlayerInfoProto? info = gameState.playerInfoByConnectionId(candidateId);
      if (requirePlayerInfo && info == null) {
        continue;
      }
      final bool ready = _isCandidateReadyToCommand(candidateId);
      final int connCount = _countConfirmedPeerConnections(
        candidateId,
        excludePeerId: excludePeerId,
      );
      final double fps = info?.fps ?? 0.0;

      if (_outranksCommanderCandidate(
        candidateId: candidateId,
        ready: ready,
        connCount: connCount,
        fps: fps,
        bestKey: bestKey,
        bestReady: bestReady,
        bestConnections: bestConnections,
        bestFps: bestFps,
        preferHigherFps: preferHigherFps,
      )) {
        bestKey = candidateId;
        bestReady = ready;
        bestConnections = connCount;
        bestFps = fps;
      }
    }

    if (logSelection) {
      log.info(
          "Identified $bestKey as best suitable commander with $bestConnections peer connections and fps $bestFps");
    }
    return bestKey;
  }

  bool _outranksCommanderCandidate({
    required String candidateId,
    required bool ready,
    required int connCount,
    required double fps,
    required String? bestKey,
    required bool bestReady,
    required int bestConnections,
    required double bestFps,
    required bool preferHigherFps,
  }) {
    if (bestKey == null) {
      return true;
    }
    // Step 1: In-game readiness.
    if (ready != bestReady) {
      return ready;
    }
    // Step 2: Most confirmed mutual peer connections.
    if (connCount != bestConnections) {
      return connCount > bestConnections;
    }
    // Step 3: Higher FPS (graceful handoff only).
    if (preferHigherFps && fps != bestFps) {
      return fps > bestFps;
    }
    // Step 4: Deterministic lexicographical peer-ID tie-breaker.
    return commanderIdOutranks(candidateId, bestKey);
  }

  void resetGameConnections() {
    departedEndedMatchPeerIds.clear();
    clearDiscoveredGames();
    for (ConnectionWrapper connection in safeActiveConnections().values) {
      connection.resetHandshakeReceived();
      connection.resetInitialPingForCommanderSearch();
    }
  }

  /**
   * Set this peer as the commander.
   */
  void convertToCommander(
      Map<String, ConnectionWrapper> connections, PlayerInfoProto? previousCommanderPlayerInfo) {
    _hudMessages.display("Commander role transferred to you :)");
    String oldCommanderId = gameState.gameStateProto.actingCommanderId;
    gameState.convertToServer(world, this.peer.id);
    world.syncSandboxModeFromGameState();
    if (oldCommanderId.isNotEmpty &&
        oldCommanderId != peer.id &&
        connections[oldCommanderId]?.isActiveConnection() != true) {
      final PlayerInfoProto? removedOld =
          gameState.removeByConnectionId(world, oldCommanderId);
      if (removedOld != null) {
        gameState.removeOwnedProjectilesForPlayer(world, removedOld);
      }
    }
    if (!connections.values.any((ConnectionWrapper c) => c.isActiveConnection())) {
      // No active peer connections remain: prune any lingering remote players so
      // ghost player sprites do not keep rendering in a solo game.
      for (final PlayerInfoProto p in List<PlayerInfoProto>.of(gameState.playerInfoList())) {
        if (p.connectionId != peer.id) {
          final PlayerInfoProto? removed =
              gameState.removeByConnectionId(world, p.connectionId);
          if (removed != null) {
            gameState.removeOwnedProjectilesForPlayer(world, removed);
          }
        }
      }
    }
    List<Sprite> allSprites = [
      for (int id in new List.from(_spriteIndex.spriteIds()))
        if (_spriteIndex.isPendingRemoval(id) != true) _spriteIndex[id]!,
      for (Sprite pending in (_spriteIndex.pendingSprites() ?? const <Sprite>[]))
        if (pending.networkId == null ||
            _spriteIndex.isPendingRemoval(pending.networkId!) != true)
          pending,
    ];
    for (Sprite sprite in allSprites) {
      // Transfer ownership of commander-owned world sprites (such as Powerups
      // and projectiles) to us, keeping their exact state as is.
      if (sprite is! LocalPlayerSprite && sprite is! Rope) {
        if ((sprite is Powerup || sprite.ownerId == oldCommanderId) &&
            sprite.networkType == NetworkType.REMOTE) {
          sprite.ownerId = null;
          sprite.networkType = NetworkType.LOCAL;
          sprite.requestFullFrames();
        }
      }
    }
    if (previousCommanderPlayerInfo != null) {
      gameState.removeOwnedProjectilesForPlayer(
          world, previousCommanderPlayerInfo);
    }
    for (String id in connections.keys) {
      ConnectionWrapper connection = connections[id]!;
      // `connections` comes from PeerWrapper.connections before remaining closed
      // or still-opening peers in the same tick are pruned; skip inactive ones
      // so we don't send pings on closed channels or recycle dead peers.
      if (!connection.isActiveConnection()) {
        continue;
      }
      connection.sendPing();
      PlayerInfoProto? info = gameState.playerInfoByConnectionId(id);
      if (info == null && connection.isValidGameConnection()) {
        info = gameState.getRemovedPlayerInfo(id);
        if (info != null) {
          log.info("Recycling player ${id} back into GameState");
          gameState.addPlayerInfo(info);
        }
      }
      if (info != null) {
        // Ensure connections to peers already in GameState (including clients
        // mid-join with inGame == false) are marked handshake-ready.
        connection.setHandshakeReceived();
        // Make it our responsibility to forward data from other players.
        Sprite? sprite = _spriteIndex[info.spriteId];
        if (sprite == null) {
          sprite = world.spriteIndex.maybeResurrectPlayerSprite(info.spriteId);
        }
        if (sprite?.networkType == NetworkType.REMOTE) {
          sprite?.networkType = NetworkType.REMOTE_FORWARD;
        }
        // Rescue any dead remote player whose spawnIn countdown hadn't reached us before command transfer.
        if (sprite is LocalPlayerSprite &&
            !info.inGame &&
            sprite.spawnIn > LocalPlayerSprite.RESPAWN_TIME &&
            (info.deaths > 0 || info.connectionId == oldCommanderId)) {
          sprite.spawnIn = LocalPlayerSprite.RESPAWN_TIME;
        }
        // Also promote any client-owned auxiliary sprites (e.g. Rope) from
        // active peers so the new commander forwards them across missing P2P links.
        for (int spriteId in _spriteIndex.spriteIds()) {
          Sprite? s = _spriteIndex[spriteId];
          if (s != null &&
              s.ownerId == id &&
              s.networkType == NetworkType.REMOTE) {
            s.networkType = NetworkType.REMOTE_FORWARD;
          }
        }
      } else {
        // Peer is not in GameState yet (e.g. a joining client still in
        // CONNECTING_TO_GAME); keep handshake false so we accept their
        // ClientPlayerSpec!
        connection.resetHandshakeReceived();
      }
    }
    // Ensure our own player doesn't stay stuck at the 1e10 spawnIn sentinel if we died right before taking command.
    final LocalPlayerSprite? selfPlayer = world.playerSprite;
    if (selfPlayer != null &&
        !selfPlayer.inGame() &&
        selfPlayer.spawnIn > LocalPlayerSprite.RESPAWN_TIME &&
        selfPlayer.info.deaths > 0) {
      selfPlayer.spawnIn = LocalPlayerSprite.RESPAWN_TIME;
    }
    world.powerupManager()?.syncWithSpriteIndex();
    gameState.markAsUrgent();
    for (ConnectionWrapper connection in List.of(connections.values)) {
      if (connection.isActiveConnection()) {
        connection.sendSingleUpdate(
            StateUpdate()..gameState = gameState.gameStateProto);
      }
    }
  }

  PeerWrapper getPeer() => peer;
  GameState getGameState() => gameState;

  /**
   * Return a map of connections garantueed to be active.
   */
  Map<String, ConnectionWrapper> safeActiveConnections() {
    Map<String, ConnectionWrapper> activeConnections = {};
    for (ConnectionWrapper wrapper in new List.from(peer.connections.values)) {
      if (wrapper.isActiveConnection()) {
        activeConnections[wrapper.id] = wrapper;
      } else {
        this.peer.healthCheckConnection(wrapper.id);
      }
    }
    return activeConnections;
  }

  /**
   * Return the connection to the server.
   */
  ConnectionWrapper? getServerConnection() {
    if (peer.connections.containsKey(gameState.gameStateProto.actingCommanderId)) {
      return peer.connections[gameState.gameStateProto.actingCommanderId];
    }
    return null;
  }

  final Set<String> _rejectedFullCommanders = <String>{};

  void Function(int remoteVersion) onProtocolVersionMismatch = (_) {
    web.window.location.reload();
  };

  void _disconnectFromFullGamePeers(GameStateProto fullState) {
    for (final PlayerInfoProto p in fullState.playerInfo) {
      if (p.connectionId != peer.id) {
        peer.connections[p.connectionId]?.close("Game full");
      }
    }
  }

  /// Demotes local commander-owned sprites back to REMOTE owned by [newCommanderId].
  void _demoteCommanderSpritesTo(String newCommanderId) {
    List<Sprite> allSprites = [
      for (int spriteId in _spriteIndex.spriteIds()) _spriteIndex[spriteId]!,
      ...(_spriteIndex.pendingSprites() ?? const <Sprite>[]),
    ];
    for (Sprite sprite in allSprites) {
      if (sprite.networkType == NetworkType.REMOTE_FORWARD) {
        sprite.networkType = NetworkType.REMOTE;
      } else if (sprite.networkType == NetworkType.LOCAL &&
          sprite is! LocalPlayerSprite &&
          !(sprite is Rope &&
              sprite.owner?.networkId == world.playerSprite?.networkId)) {
        sprite.networkType = NetworkType.REMOTE;
        sprite.ownerId = newCommanderId;
      }
    }
    world.powerupManager()?.syncWithSpriteIndex();
  }

  late final GameStateUpdateHandler _gameStateUpdateHandler =
      GameStateUpdateHandler(this);
  late final GameDiscoveryAndUrlSync _gameDiscovery =
      GameDiscoveryAndUrlSync(this);
  late final NetworkFpsGovernor _fpsGovernor = NetworkFpsGovernor(this);

  bool isRejectedFullCommander(String commanderId) =>
      _rejectedFullCommanders.contains(commanderId);

  void disconnectFromFullGamePeers(GameStateProto fullState) =>
      _disconnectFromFullGamePeers(fullState);

  bool isSendingCommandTransferTo(String peerId) =>
      _sendingCommandTransferTo == peerId;

  bool consumeAcceptedCommandTransferFromIfStale(
      String peerId, String actingCommanderId) {
    if (_acceptedCommandTransferFrom != null) {
      if (actingCommanderId == _acceptedCommandTransferFrom) {
        return true;
      }
      _acceptedCommandTransferFrom = null;
    }
    return false;
  }

  void reportNetworkEvent(String action) {
    _gaReporter.reportEvent(action, "Network");
  }

  void completePendingCommandTransferIfMatched() {
    if (_pendingCommandTransfer != null &&
        gameState.gameStateProto.actingCommanderId == _pendingCommandTransfer) {
      final String newCommanderId = gameState.gameStateProto.actingCommanderId;
      _demoteCommanderSpritesTo(newCommanderId);
      log.info("Successfully command transfer to ${newCommanderId}");
      _pendingCommandTransfer = null;
      _pendingCommandTransferStartedAt = null;
    }
  }

  /// Clears a stuck pending commander transfer if its target disconnected or
  /// did not acknowledge within [COMMAND_TRANSFER_TIMEOUT].
  void clearPendingCommandTransferIfStaleOrDisconnected([String? closedPeerId]) {
    final String? pending = _pendingCommandTransfer;
    if (pending == null) {
      return;
    }
    if (closedPeerId != null && closedPeerId == pending) {
      log.warning("Pending command transfer target $pending disconnected; clearing transfer.");
      _pendingCommandTransfer = null;
      _pendingCommandTransferStartedAt = null;
      return;
    }
    final ConnectionWrapper? conn = peer.connections[pending];
    if (conn == null || conn.closed) {
      log.warning("Pending command transfer target $pending no longer connected; clearing transfer.");
      _pendingCommandTransfer = null;
      _pendingCommandTransferStartedAt = null;
      return;
    }
    final DateTime? startedAt = _pendingCommandTransferStartedAt;
    if (startedAt != null &&
        clock.now().difference(startedAt) >= COMMAND_TRANSFER_TIMEOUT) {
      log.warning("Pending command transfer to $pending timed out; clearing transfer.");
      _pendingCommandTransfer = null;
      _pendingCommandTransferStartedAt = null;
    }
  }

  final Set<String> departedEndedMatchPeerIds = <String>{};

  DateTime? _demotedAsSplitCommanderAt;

  /// Demotes ourselves in favor of [winnerCommanderId] when two commanders
  /// collide for the same [gameUuid], and notifies our peers so they can
  /// verify or open a connection to [winnerCommanderId].
  void demoteSplitCommanderTo(
      String winnerCommanderId, GameStateProto winningState) {
    _demotedAsSplitCommanderAt = DateTime.now();
    log.info(
        "Split-commander conflict (uuid=${gameState.gameStateProto.gameUuid}): demoting ${peer.id} in favor of $winnerCommanderId.");
    _demoteCommanderSpritesTo(winnerCommanderId);
    if (GameState.updateContainsPlayerWithId(winningState, peer.id!)) {
      gameState.updateFromMap(winningState);
    } else {
      final int? oldLocalSpriteId = world.playerSprite?.networkId;
      world.playerSprite = null;
      if (oldLocalSpriteId != null) {
        world.removeSprite(oldLocalSpriteId);
      }
      gameState.updateFromMap(winningState);
      peer.connections[winnerCommanderId]?.resetHandshakeReceived();
      world.loader.rejoinAsClientAfterSplitCommanderDemotion(winnerCommanderId);
    }
    for (final ConnectionWrapper conn in safeActiveConnections().values) {
      if (conn.id != winnerCommanderId && conn.isValidGameConnection()) {
        conn.sendSingleUpdate(StateUpdate()
          ..gameState = gameState.gameStateProto
          ..attachUniqueDataReceipt(conn));
      }
    }
    world.connectToAllPeersInGameState();
  }

  /// True when connected to an active, non-full game commander.
  bool hasJoinableGame() => _gameDiscovery.hasJoinableGame();

  /// Try and find a connection to another peer with an active game.
  /// Returns true if we got one.
  bool findActiveGameConnection() => _gameDiscovery.findActiveGameConnection();

  /**
   * Returns true if the network is in such a problematic state we should notify the user.
   */
  bool hasNetworkProblem() {
    if (isCommander()) {
      bool hasValidClient = false;
      // Iterate directly without allocating a defensive Map/List copy every frame.
      for (final ConnectionWrapper c in peer.connections.values) {
        if (!c.isValidGameConnection()) continue;
        hasValidClient = true;
        // In a 2-player match (or when all clients stall), freeze until at
        // least one valid client is healthy again.
        if (!c.isProblematicFramesBehind()) {
          return false;
        }
      }
      return hasValidClient;
    }
    final ConnectionWrapper? serverConnection = getServerConnection();
    if (serverConnection == null) {
      return false;
    }
    return commanderFramesBehind >=
        serverConnection.problematicFramesBehindThreshold();
  }

  /// True once this peer is part of an active game (as commander, joinable
  /// client, in `GameState`, or past loader completion).
  bool isPartOfGame() {
    if (isCommander() || hasJoinableGame() || safeLoaderCompleted()) {
      return true;
    }
    final String? selfId = peer.id;
    return selfId != null && gameState.isInGame(selfId);
  }

  /// Disconnects non-commander peers from the signaling server after the acting
  /// commander has been continuously stable for 10s (reducing signaling load),
  /// and reconnects them if they become commander, return to loading, or lose
  /// their active commander connection.
  void _updateSignalingServerConnection(double duration) {
    if (peer.id == null) {
      return;
    }
    peer.setListenForNewPeers(peer.connectedToServer() && !isPartOfGame());
    if (isCommander()) {
      _stableCommanderId = null;
      _stableCommanderDurationSeconds = 0.0;
      if ((!gameState.isAtMaxPlayers() || hasNetworkProblem()) &&
          !peer.connectedToServer()) {
        log.info("Commander needs signaling server; reconnecting.");
        peer.reconnect();
      }
      _syncCommanderGameMetadata();
      return;
    }
    if (safeIsLobbyCommander()) {
      _syncCommanderGameMetadata();
    } else {
      _clearCommanderGameMetadata();
    }

    final ConnectionWrapper? serverConnection = getServerConnection();
    final String commanderId = gameState.gameStateProto.actingCommanderId;
    if (!safeLoaderCompleted() ||
        serverConnection == null ||
        !serverConnection.isActiveConnection()) {
      _stableCommanderId = null;
      _stableCommanderDurationSeconds = 0.0;
      if (!peer.connectedToServer() && !gameState.isAtMaxPlayers()) {
        log.info("Lost active commander or returned to loader; reconnecting to signaling server.");
        peer.reconnect();
      }
      return;
    }

    if (commanderId.isEmpty ||
        commanderId != _stableCommanderId ||
        !serverConnection.isValidGameConnection() ||
        hasNetworkProblem()) {
      _stableCommanderId = commanderId.isEmpty ? null : commanderId;
      _stableCommanderDurationSeconds = 0.0;
      if (hasNetworkProblem() && !peer.connectedToServer()) {
        log.info("Commander stalled; reconnecting to signaling server for ICE restart.");
        peer.reconnect();
      }
      return;
    }

    _stableCommanderDurationSeconds += duration;
    if (_stableCommanderDurationSeconds >= STABLE_COMMANDER_SERVER_DISCONNECT_SECONDS &&
        peer.connectedToServer()) {
      log.info(
          "Commander $commanderId stable for ${_stableCommanderDurationSeconds.toStringAsFixed(1)}s; disconnecting from signaling server.");
      peer.disconnect();
    }
  }

  void _syncCommanderGameMetadata() =>
      _gameDiscovery.syncCommanderGameMetadata();

  void _fallbackToSoloOnNetworkFailure() {
    _hudMessages.display("Network failure");
    for (final ConnectionWrapper c in List.of(safeActiveConnections().values)) {
      c.close("Network failure", sendGoodbye: false);
      peer.removeClosedConnection(c.id);
    }
    _signalingReconnectWaitSeconds = 0.0;
    if (!isCommander() && peer.id != null) {
      convertToCommander({}, null);
    }
  }

  void _clearCommanderGameMetadata() =>
      _gameDiscovery.clearCommanderGameMetadata();

  bool matchesActiveGameUuid(StateUpdate stateUpdate) {
    if (!stateUpdate.hasGameUuid() || stateUpdate.gameUuid.isEmpty) {
      return true;
    }
    final String localUuid = gameState.gameStateProto.gameUuid;
    return localUuid.isNotEmpty && stateUpdate.gameUuid == localUuid;
  }

  void sendMessage(String message, [String? dontSendTo]) {
    StateUpdate update = new StateUpdate()
      ..dataReceipt = message.hashCode
      ..userMessage = message;
    final String gameUuid = gameState.gameStateProto.gameUuid;
    if (gameUuid.isNotEmpty) {
      update.gameUuid = gameUuid;
    }
    GameStateUpdates state = GameStateUpdates()
      ..stateUpdate.add(update);
    peer.sendDataWithKeyFramesToAll(state, dontSendTo: dontSendTo);
  }

  void maybeSendLocalKeyStateUpdate() {
    if (!isCommander()) {
      StateUpdate keyUpdate = StateUpdate();
      keyUpdate.keyState = _localKeyState.toKeyStateProto();
      GameStateUpdates? bundleWithPlayer;
      // Bundle our local player sprite with immediate key-state changes (such as
      // pressing/releasing Fire or movement keys) so the commander receives our
      // up-to-date gun.angle, position, velocity, and selectedWeaponIndex in the
      // same packet rather than acting on stale keyframe data.
      if (!skipWorldSpriteBundleOnKeyUpdateForTest) {
        final ConnectionWrapper? serverConn = getServerConnection();
        final LocalPlayerSprite? selfSprite = world.playerSprite;
        if (serverConn != null &&
            serverConn.isValidGameConnection() &&
            selfSprite != null &&
            selfSprite.networkId != null &&
            selfSprite.networkType == NetworkType.LOCAL &&
            safeLoaderCompleted()) {
          bundleWithPlayer = GameStateUpdates()
            ..stateUpdate.add(keyUpdate)
            ..spriteUpdates.add(toSpriteUpdate(selfSprite, false));
        }
      }
      if (bundleWithPlayer != null) {
        peer.sendDataWithKeyFramesToAll(bundleWithPlayer);
      } else {
        peer.sendSingleStateUpdate(keyUpdate);
      }
    }
  }

  void _recoverOrphanedCommanderIfNeeded() {
    if (peer.id == null ||
        isCommander() ||
        !safeLoaderCompleted() ||
        !gameState.isInGame(peer.id!) ||
        gameState.hasWinner()) {
      return;
    }
    if (getServerConnection() != null) {
      _demotedAsSplitCommanderAt = null;
      return;
    }
    if (_demotedAsSplitCommanderAt != null &&
        DateTime.now().difference(_demotedAsSplitCommanderAt!) <
            const Duration(seconds: 3)) {
      // Allow time for connectToAllPeersInGameState() to reach the winning commander.
      return;
    }
    final Map<String, ConnectionWrapper> active = safeActiveConnections();
    final String? elected = findNewCommander(active);
    if (elected == peer.id) {
      log.warning(
          "Orphaned non-commander ${peer.id} has no connection to actingCommanderId=${gameState.gameStateProto.actingCommanderId}; taking over as commander.");
      convertToCommander(active, null);
      gameState.markAsUrgent();
    } else if (elected != null) {
      log.info(
          "Orphaned non-commander ${peer.id} switching commander to reachable peer $elected.");
      gameState.gameStateProto.actingCommanderId = elected;
      peer.sendSingleStateUpdate(StateUpdate()
        ..commanderSwitchFromClosedConnection = elected
        ..attachSingleTonUniqueDataReceipt());
    }
  }

  void frame(double duration, List<int> removals) {
    _syncCommanderObservation();
    if (!hasReadyConnection()) {
      commanderFramesBehind = 0;
      return;
    }
    _monitorCommanderFps();
    peer.tickConnections(duration, removals);
    _broadcastClientStatusOnProblematicThreshold();
    _tickClientCommanderRecovery(duration);
    _updateSignalingServerConnection(duration);
    _maybeTransferSlowCommander();
  }

  void _syncCommanderObservation() {
    final String currentCommanderId = gameState.gameStateProto.actingCommanderId;
    if (_lastObservedCommanderId.isNotEmpty &&
        currentCommanderId.isNotEmpty &&
        _lastObservedCommanderId != currentCommanderId) {
      // Clear any in-flight ICE restart state for the previous commander on transfer.
      peer.connections[_lastObservedCommanderId]?.resetIceRestartState();
      _signalingReconnectWaitSeconds = 0.0;
    }
    if (currentCommanderId.isNotEmpty) {
      _lastObservedCommanderId = currentCommanderId;
    }
    _recoverOrphanedCommanderIfNeeded();
    if (isCommander() || safeIsLobbyCommander()) {
      _syncCommanderGameMetadata();
    } else {
      _clearCommanderGameMetadata();
    }
  }

  void _monitorCommanderFps() {
    if (!isCommander()) {
      return;
    }
    if (_drawFps.fps() > 0.0 &&
        _drawFps.fps() < (TARGET_SERVER_FRAMES_PER_SECOND / 2)) {
      log.fine(
          "Commander ${peer.id} below FPS threshold! Is ${_drawFps.fps()}");
    }
    _fpsGovernor.updateSlowCommandingFrames(_drawFps.fps());
  }

  void _tickClientCommanderRecovery(double duration) {
    if (isCommander()) {
      return;
    }
    final ConnectionWrapper? serverConnection = getServerConnection();
    if (serverConnection == null) {
      return;
    }
    commanderFramesBehind = serverConnection.recipientFramesBehind();
    final Map<String, ConnectionWrapper> active = safeActiveConnections();
    final bool allConnectionsStalled = active.isNotEmpty &&
        active.values
            .every((ConnectionWrapper c) => c.isProblematicFramesBehind());
    final bool commanderStalledForAllPeers =
        allPeersReportCommanderLagging(serverConnection.id, active);
    // Single-initiator ICE restart rule (clients only, never commander):
    // Trigger against serverConnection once we are >= 2x lag (3.0s) AND
    // either:
    //   1) allConnectionsStalled: every link on this peer stalled (this
    //      peer likely changed/lost its own network), or
    //   2) commanderStalledForAllPeers: we still have healthy peers, and
    //      every healthy peer also reports frameLagMillis >= 1500ms for the
    //      commander via urgent ClientStatusData (commander changed network).
    // If another peer still reaches the commander cleanly, skip ICE
    // restart so that healthy peer can continue relaying.
    final bool shouldAttemptRecovery =
        (allConnectionsStalled || commanderStalledForAllPeers) &&
            serverConnection.isValidGameConnection() &&
            commanderFramesBehind >=
                serverConnection.twoPeerIceRestartThreshold();
    if (!shouldAttemptRecovery) {
      _signalingReconnectWaitSeconds = 0.0;
      return;
    }
    if (!peer.connectedToServer()) {
      if (peer.getLastError() != null ||
          _signalingReconnectWaitSeconds >=
              SIGNALING_RECONNECT_TIMEOUT_SECONDS) {
        // Only fall back to solo "Network failure" if all connections
        // stalled; if healthy peers remain, let commander time out and
        // elect a new commander among surviving peers instead.
        if (allConnectionsStalled) {
          _fallbackToSoloOnNetworkFailure();
        }
        return;
      }
      if (_signalingReconnectWaitSeconds == 0.0) {
        peer.reconnect();
      }
      _signalingReconnectWaitSeconds += duration;
      // Wait for signaling to reconnect before starting ICE restart so
      // ICE_RESTART_OFFER isn't dropped while disconnected.
      serverConnection.markSignalingActivity();
      return;
    }
    _signalingReconnectWaitSeconds = 0.0;
    if (!serverConnection.twoPeerIceRestartAttempted) {
      serverConnection.markTwoPeerIceRestartAttempted();
      serverConnection.restartIceWithTurn();
    }
  }

  void _maybeTransferSlowCommander() {
    // Transfer our commanding role if either render FPS or wall-clock timer rate is too low.
    if (disableCommandTransferHeuristicForTest ||
        !isCommander() ||
        (!isTooSlowForCommanding() && !isTimerRateTooLowForCommanding())) {
      return;
    }
    final String reason = isTimerRateTooLowForCommanding()
        ? "low timer framerate"
        : "slow self framerate";
    log.info(
        "Self framerate is too low (frames=${slowCommandingFrames()}, slowTimer=${slowTimerDurationSeconds().toStringAsFixed(2)}s, timerFps=${getTimerFps().toStringAsFixed(2)}) attempting to transfer command role");
    // Retries automatically on subsequent frames until a ready peer enters GameState.
    transferCommander(reason);
  }

  /**
   * Immediately transfer the commander role to the best connected peer
   * (e.g. when the browser tab is closing or moved to the background).
   * Returns true if a command transfer was initiated.
   */
  bool transferCommander(String reason) {
    clearPendingCommandTransferIfStaleOrDisconnected();
    if (peer.id == null || !isCommander() || _pendingCommandTransfer != null) {
      return false;
    }
    Map<String, ConnectionWrapper> connections = safeActiveConnections();
    String? newCommander = findNewCommander(connections, ignoreSelf: true);
    if (newCommander == null) {
      return false;
    }
    log.info("Transferring command role to $newCommander ($reason)");
    _sendPendingCommandTransfer(connections[newCommander]!, reason);
    return true;
  }

  /**
   * Gracefully closes all active peer connections, sending a goodbye message
   * on each before closing the underlying WebRTC transport.
   */
  void sendGoodbye(String reason) {
    clearPendingCommandTransferIfStaleOrDisconnected();
    if (isCommander() && _pendingCommandTransfer != null) {
      // Notify other active clients of the chosen successor before closing our
      // channels so they don't run a competing election upon seeing goodbye.
      gameState.gameStateProto.actingCommanderId = _pendingCommandTransfer!;
      for (ConnectionWrapper connection in safeActiveConnections().values) {
        if (connection.id != _pendingCommandTransfer &&
            connection.isValidGameConnection()) {
          connection.sendSingleUpdate(
              StateUpdate()..gameState = gameState.gameStateProto);
        }
      }
    }
    for (ConnectionWrapper connection in List.of(peer.connections.values)) {
      if (!connection.closed) {
        connection.close(reason);
      }
    }
  }

  String? _sendingCommandTransferTo;
  String? _acceptedCommandTransferFrom;

  _sendPendingCommandTransfer(ConnectionWrapper connection, String reason) {
    _sendingCommandTransferTo = connection.id;
    try {
      connection.sendCommandTransfer();
    } finally {
      _sendingCommandTransferTo = null;
    }
    // Proactively inform other active peers of the chosen successor so they
    // don't treat the new commander's first GameState as a split-commander
    // conflict against us.
    final GameStateProto handoffState = GameStateProto()
      ..mergeFromMessage(gameState.gameStateProto)
      ..actingCommanderId = connection.id;
    for (ConnectionWrapper other in List.of(safeActiveConnections().values)) {
      if (other.id != connection.id && other.isValidGameConnection()) {
        other.sendSingleUpdate(StateUpdate()..gameState = handoffState);
      }
    }
    _fpsGovernor.resetSlowState();
    log.info("Attempting to transfer command rule due to $reason");
    _pendingCommandTransfer = connection.id;
    _pendingCommandTransferStartedAt = clock.now();
  }

  /// Records an actual wall-clock timer step interval (before any gameplay
  /// delta clamping) so throttled background tabs are detected reliably.
  void recordTimerStep(double elapsedSeconds) =>
      _fpsGovernor.recordTimerStep(elapsedSeconds);

  String? pendingCommandTransfer() => _pendingCommandTransfer;
  void setPendingCommandTransferForTest(String pendingCommandTransfer) {
    _pendingCommandTransfer = pendingCommandTransfer;
    _pendingCommandTransferStartedAt = clock.now();
  }

  bool isCommander() {
    return gameState.gameStateProto.actingCommanderId == this.peer.id;
  }

  String get targetGameUuid => _gameDiscovery.targetGameUuid;
  set targetGameUuid(String value) => _gameDiscovery.targetGameUuid = value;

  void recordDiscoveredGame(String commanderId, GameStateProto proto) =>
      _gameDiscovery.recordDiscoveredGame(commanderId, proto);

  void removeDiscoveredGame(String commanderId) =>
      _gameDiscovery.removeDiscoveredGame(commanderId);

  void clearDiscoveredGames() => _gameDiscovery.clearDiscoveredGames();

  /// Live list of joinable games whose commander connections are still active.
  List<DiscoveredGame> joinableGames() => _gameDiscovery.joinableGames();

  /// Switches the active target game to [commanderId] from [joinableGames].
  bool selectJoinableGame(String commanderId,
          {bool clearTargetFilter = true}) =>
      _gameDiscovery.selectJoinableGame(commanderId,
          clearTargetFilter: clearTargetFilter);

  /// Optional hook invoked whenever the `#!game=<uuid>&peer=<commanderId>` URL
  /// hash is updated (also exposed for unit tests).
  void Function(String hash)? get onGameHashChanged =>
      _gameDiscovery.onGameHashChanged;
  set onGameHashChanged(void Function(String hash)? value) =>
      _gameDiscovery.onGameHashChanged = value;

  bool matchesTargetGameUuid(String incomingUuid) =>
      _gameDiscovery.matchesTargetGameUuid(incomingUuid);

  void clearTargetGameFilter() => _gameDiscovery.clearTargetGameFilter();

  /// Clears `#!game=...&peer=...` from the browser URL hash.
  void clearGameUrlHash() => _gameDiscovery.clearGameUrlHash();

  /// Called when [targetGameUuid] search finishes without finding a matching
  /// game. Clears the filter/URL and closed-peer history so the client can
  /// discover and offer the best ongoing game instead.
  bool fallbackFromMissingTargetGame() =>
      _gameDiscovery.fallbackFromMissingTargetGame();

  /// Keeps the browser address bar synced with `#!game=<uuid>&peer=<commanderId>`
  /// for both host and joiners, updating automatically when command transfers.
  void syncGameUrl() => _gameDiscovery.syncGameUrl();

  void setAsActingCommander() {
    log.info("Setting ${peer.id} as acting commander.");
    gameState.ensureGameUuid();
    gameState.gameStateProto.actingCommanderId = peer.id!;
    gameState.markAsUrgent();
    syncGameUrl();
    // If we have any connections, consider them to be SERVER_TO_CLIENT now.
    for (ConnectionWrapper connection in safeActiveConnections().values) {
      // Announce change in GameState.
      connection.sendPing();
    }
  }

  int slowCommandingFrames() => _fpsGovernor.slowCommandingFrames();
  bool isTooSlowForCommanding() => _fpsGovernor.isTooSlowForCommanding();
  double slowTimerDurationSeconds() => _fpsGovernor.slowTimerDurationSeconds();
  double getTimerFps() => _fpsGovernor.getTimerFps();
  bool isTimerRateTooLowForCommanding() =>
      _fpsGovernor.isTimerRateTooLowForCommanding();

  bool hasReadyConnection() {
    if (peer.connections.length > 0) {
      return true;
    }
    return false;
  }

  bool hasOpenConnection() {
    if (hasReadyConnection()) {
      return safeActiveConnections().length > 0;
    }
    return false;
  }

  List<String> keyFrameDebugData() {
    List<String> debugStrings = [
      "Connected to signal server: ${peer.connectedToServer()}"
    ];
    if (!hasReadyConnection()) {
      return debugStrings;
    }
    for (ConnectionWrapper connection in peer.connections.values) {
      debugStrings.add(
          "${connection.id} FR:${connection.currentFrameRate()} "
              "ms:${connection.expectedLatency().inMilliseconds} "
              "cand:${connection.localCandidateType}/${connection.remoteCandidateType} "
              "by: ${connection.stats()} frames: ${connection.frameStats()}");
    }
    return debugStrings;
  }

  void parseBundle(ConnectionWrapper connection, GameStateUpdates data) {
  for (SpriteUpdate update in data.spriteUpdates) {
      if (update.flags & Sprite.FLAG_COMMANDER_DATA ==
          Sprite.FLAG_COMMANDER_DATA) {
        assert(update.hasSpriteId());
        // parse as commander data update.
        MovingSprite? sprite = (world.spriteIndex[update.spriteId] ??
            world.spriteIndex.getPendingSprite(update.spriteId)) as MovingSprite?;
        if (sprite == null) {
          final PlayerInfoProto? ownerInfo =
              gameState.maybePlayerInfoBySpriteId(update.spriteId);
          if (world.loaderCompleted() &&
              peer.id != null &&
              (gameState.playerInfoByConnectionId(peer.id!)?.inGame ?? false) &&
              (ownerInfo?.inGame ?? true)) {
            log.info(
                "Commander data update for missing sprite ${update.spriteId}");
          }
          continue;
        }
        if (isCommander()) {
          log.warning("Warning: Attempt to update local sprite ${sprite
              .networkId} from network ${connection.id}.");
          continue;
        }
        sprite.commanderToOwnerData(update.commanderToOwnerData);
      } else {
        // Parse as generic update.
        SpriteConstructor constructor = SpriteConstructor.DO_NOT_CREATE;
        // Only try and construct sprite if this is a full frame - we have all
        // the data.
        if (update.flags & Sprite.FLAG_FULL_FRAME == Sprite.FLAG_FULL_FRAME) {
          constructor = SpriteConstructor.values[update.remoteRepresentation];
        }
        MovingSprite? sprite = (_spriteIndex[update.spriteId] ??
            _spriteIndex.getPendingSprite(update.spriteId)) as MovingSprite?;
        if (sprite == null && constructor != SpriteConstructor.DO_NOT_CREATE) {
          sprite = _spriteIndex.CreateSpriteFromNetwork(
              world, update.spriteId, constructor, connection, update);
        }
        if (sprite == null) {
          log.fine("Sprite ${update.toDebugString()} can't be created, constructor: ${constructor}");
          continue;
        }
        if (sprite.networkType == NetworkType.LOCAL) {
          // Never let a remote generic update overwrite our own local sprite.
          continue;
        }
        intListToSpriteProperties(update, sprite);
        if (sprite.networkType == NetworkType.REMOTE &&
            sprite is! LocalPlayerSprite &&
            sprite is! Rope &&
            connection.id == gameState.gameStateProto.actingCommanderId) {
          sprite.ownerId = connection.id;
        }
        // Forward sprite to others.
        if (sprite.networkType == NetworkType.REMOTE_FORWARD) {
          for (ConnectionWrapper receipientConnection
              in safeActiveConnections().values) {
            if (connection.id == receipientConnection.id) {
              // Don't send back from where it came.
              continue;
            }
            // Don't forward if BOTH peers confirm a direct connection between
            // them; checking only one direction drops updates on asymmetric or
            // half-open client-to-client connections.
            if (!_hasMutualDirectConnection(
                connection.id, receipientConnection.id)) {
              GameStateUpdates g = GameStateUpdates()
                 ..spriteUpdates.add(update);
              peer.sendDataWithKeyFramesToAll(
                  g, onlySendTo: receipientConnection.id);
            }
          }
        }
      }
    }
  }

  void _forwardUpdateToDisconnectedPeers(
      ConnectionWrapper source, StateUpdate update) {
    if (!isCommander() || !source.isValidGameConnection()) {
      return;
    }
    for (ConnectionWrapper recipient in safeActiveConnections().values) {
      if (recipient.id == source.id || !recipient.isValidGameConnection()) {
        continue;
      }
      if (!_hasMutualDirectConnection(source.id, recipient.id)) {
        GameStateUpdates forwarded = GameStateUpdates()
          ..stateUpdate.add(update);
        peer.sendDataWithKeyFramesToAll(forwarded, onlySendTo: recipient.id);
      }
    }
  }

  bool _hasMutualDirectConnection(String a, String b) {
    return gameState.isConnected(a, b) && gameState.isConnected(b, a);
  }

  _StateBundlePassCache? _stateBundlePassCache;

  /// Begins a per-tick broadcast cache so shared `LOCAL` sprite updates,
  /// commander-to-owner updates, key states, and the urgent `GameStateProto`
  /// flag are computed once across all peer recipients in a single pass.
  void beginStateBundlePass() {
    _stateBundlePassCache = _StateBundlePassCache();
  }

  /// Ends the current per-tick broadcast cache.
  void endStateBundlePass() {
    _stateBundlePassCache = null;
  }

  void stateBundle(bool keyFrame, GameStateUpdates updates, {String? recipientId}) {
    clearPendingCommandTransferIfStaleOrDisconnected();
    final _StateBundlePassCache? cache = _stateBundlePassCache;
    final bool commander = isCommander();
    final bool includeCommanderData =
        commander && _pendingCommandTransfer == null;

    if (cache != null) {
      List<SpriteUpdate>? localUpdates =
          keyFrame ? cache.localKeyFrameSprites : cache.localDeltaSprites;
      if (localUpdates == null) {
        localUpdates = <SpriteUpdate>[];
        final List<SpriteUpdate>? commanderDataUpdates =
            includeCommanderData && cache.commanderDataSprites == null
                ? <SpriteUpdate>[]
                : null;
        for (int networkId in _spriteIndex.spriteIds()) {
          Sprite sprite = _spriteIndex[networkId]!;
          if (sprite.networkType == NetworkType.LOCAL) {
            localUpdates.add(toSpriteUpdate(sprite as MovingSprite, keyFrame));
          } else if (commanderDataUpdates != null &&
              sprite.hasCommanderToOwnerData()) {
            commanderDataUpdates.add(SpriteUpdate()
              ..spriteId = networkId
              ..flags = Sprite.FLAG_COMMANDER_DATA
              ..commanderToOwnerData = sprite.getCommanderToOwnerData());
          }
        }
        if (keyFrame) {
          cache.localKeyFrameSprites = localUpdates;
        } else {
          cache.localDeltaSprites = localUpdates;
        }
        if (commanderDataUpdates != null) {
          cache.commanderDataSprites = commanderDataUpdates;
        }
      }
      updates.spriteUpdates.addAll(localUpdates);
      if (includeCommanderData) {
        List<SpriteUpdate>? commanderDataUpdates = cache.commanderDataSprites;
        if (commanderDataUpdates == null) {
          commanderDataUpdates = <SpriteUpdate>[];
          for (int networkId in _spriteIndex.spriteIds()) {
            Sprite sprite = _spriteIndex[networkId]!;
            if (sprite.networkType != NetworkType.LOCAL &&
                sprite.hasCommanderToOwnerData()) {
              commanderDataUpdates.add(SpriteUpdate()
                ..spriteId = networkId
                ..flags = Sprite.FLAG_COMMANDER_DATA
                ..commanderToOwnerData = sprite.getCommanderToOwnerData());
            }
          }
          cache.commanderDataSprites = commanderDataUpdates;
        }
        updates.spriteUpdates.addAll(commanderDataUpdates);
      }
      if (commander && keyFrame && recipientId != null) {
        for (int networkId in _spriteIndex.spriteIds()) {
          Sprite sprite = _spriteIndex[networkId]!;
          if (sprite.networkType == NetworkType.REMOTE_FORWARD &&
              sprite is MovingSprite &&
              sprite.ownerId != null &&
              sprite.ownerId != recipientId &&
              !_hasMutualDirectConnection(sprite.ownerId!, recipientId)) {
            updates.spriteUpdates.add(toSpriteUpdate(sprite, true));
          }
        }
      }
    } else {
      for (int networkId in _spriteIndex.spriteIds()) {
        Sprite sprite = _spriteIndex[networkId]!;
        if (sprite.networkType == NetworkType.LOCAL) {
          updates.spriteUpdates.add(toSpriteUpdate(
            sprite as MovingSprite,
            keyFrame,
          ));
        } else if (commander) {
          if (keyFrame &&
              recipientId != null &&
              sprite is MovingSprite &&
              sprite.networkType == NetworkType.REMOTE_FORWARD &&
              sprite.ownerId != null &&
              sprite.ownerId != recipientId &&
              !_hasMutualDirectConnection(sprite.ownerId!, recipientId)) {
            // Guarantee non-commanders without a confirmed mutual direct P2P
            // link receive full-frame client-owned sprites (player sprites,
            // ropes) on the commander's regular monotonic keyframes.
            updates.spriteUpdates.add(toSpriteUpdate(sprite, true));
          }
          if (_pendingCommandTransfer == null &&
              sprite.hasCommanderToOwnerData()) {
            SpriteUpdate update = SpriteUpdate()
              ..spriteId = networkId
              ..flags = Sprite.FLAG_COMMANDER_DATA
              ..commanderToOwnerData = sprite.getCommanderToOwnerData();
            updates.spriteUpdates.add(update);
          }
        }
      }
    }

    final Set<String> currentConnectionIds =
        cache?.currentConnectionIds ?? _currentValidConnectionIds();
    final bool clientStatusChanged = cache?.clientStatusChanged ??
        !_sameConnectionIdSet(_lastReportedConnectionIds, currentConnectionIds);
    if (cache != null) {
      cache.currentConnectionIds = currentConnectionIds;
      cache.clientStatusChanged = clientStatusChanged;
    }

    if (commander &&
        (keyFrame || clientStatusChanged) &&
        peer.id != null &&
        (cache == null || !cache.commanderStatusUpdated)) {
      _handleClientStatusData(peer.id!, _createClientStatusData());
      _lastReportedConnectionIds = currentConnectionIds;
      if (cache != null) {
        cache.commanderStatusUpdated = true;
      }
    }
    if (!commander) {
      final KeyStateProto keyStateProto =
          cache?.keyStateProto ?? _localKeyState.toKeyStateProto();
      if (cache != null) {
        cache.keyStateProto = keyStateProto;
      }
      updates.stateUpdate.add(StateUpdate()..keyState = keyStateProto);
      final String commanderId = gameState.gameStateProto.actingCommanderId;
      if ((keyFrame || clientStatusChanged) &&
          (recipientId == null || recipientId == commanderId)) {
        updates.stateUpdate.add(StateUpdate()
          ..clientStatusData = _createClientStatusData());
        _lastReportedConnectionIds = currentConnectionIds;
      }
    } else {
      final bool sendUrgent = cache != null
          ? (cache.urgentGameState ??= gameState.retrieveAndResetUrgentData())
          : gameState.retrieveAndResetUrgentData();
      if (keyFrame || sendUrgent) {
        gameState
            .playerInfoByConnectionId(peer.id!)
            ?.fps = _drawFps.fps();
        updates.stateUpdate.add(StateUpdate()
          ..gameState = gameState.gameStateProto);
      }
    }
  }

  ClientStatusData _createClientStatusData() {
    ClientStatusData clientStatusData = ClientStatusData()
      ..fps = _drawFps.fps();
    for (ConnectionWrapper c in safeActiveConnections().values) {
      if (!c.isValidGameConnection()) {
        continue;
      }
      clientStatusData.connectionInfo.add(ConnectionInfoProto()
        ..id = c.id
        ..latencyMillis = c
            .expectedLatency()
            .inMilliseconds
        ..frameLagMillis = c.frameLagMillis());
    }
    return clientStatusData;
  }

  /// Returns true when at least one non-stalled peer exists in [active] and
  /// every such peer reports [commanderId] with `frameLagMillis >= 1500ms`
  /// (indicating the commander itself is stalled for everyone, not just us).
  bool allPeersReportCommanderLagging(
      String commanderId, Map<String, ConnectionWrapper> active) {
    final int thresholdMs =
        (ConnectionWrapper.PROBLEMATIC_LAG_SECONDS * 1000).round();
    bool hasHealthyPeer = false;
    for (final ConnectionWrapper c in active.values) {
      if (c.id == commanderId ||
          !c.isValidGameConnection() ||
          c.isProblematicFramesBehind()) {
        continue;
      }
      hasHealthyPeer = true;
      final PlayerInfoProto? peerInfo = gameState.playerInfoByConnectionId(c.id);
      if (peerInfo == null) {
        return false;
      }
      final int idx =
          peerInfo.connectionInfo.indexWhere((info) => info.id == commanderId);
      if (idx == -1 || peerInfo.connectionInfo[idx].frameLagMillis < thresholdMs) {
        return false;
      }
    }
    return hasHealthyPeer;
  }

  Set<String> _currentProblematicConnectionIds() => <String>{
        for (final ConnectionWrapper c in safeActiveConnections().values)
          if (c.isValidGameConnection() && c.isProblematicFramesBehind()) c.id,
      };

  /// Urgently sends [ClientStatusData] (including [frameLagMillis]) to all
  /// working connections whenever any peer crosses the 1.5s lag threshold.
  void _broadcastClientStatusOnProblematicThreshold() {
    final Set<String> currentProblematic = _currentProblematicConnectionIds();
    if (_sameConnectionIdSet(_lastProblematicConnectionIds, currentProblematic)) {
      return;
    }
    _lastProblematicConnectionIds = currentProblematic;
    final ClientStatusData status = _createClientStatusData();
    if (isCommander() && peer.id != null) {
      _handleClientStatusData(peer.id!, status);
      gameState.markAsUrgent();
    }
    for (final ConnectionWrapper c in safeActiveConnections().values) {
      if (c.isValidGameConnection() && !c.isProblematicFramesBehind()) {
        c.sendSingleUpdate(StateUpdate()..clientStatusData = status);
      }
    }
  }

  /// Bridges [WormWorld.performanceGovernor] (and per-peer governors) into
  /// [ConnectionFrameHandler] so visual detail is lowered first and network FPS
  /// is only reduced once visual quality has already stepped down.
  double governedSelfFpsForNetwork() =>
      _fpsGovernor.governedSelfFpsForNetwork();

  double governedRemoteFpsForNetwork(
    String peerId,
    double reportedPeerFps,
    double keyFrameStepSeconds,
  ) =>
      _fpsGovernor.governedRemoteFpsForNetwork(
        peerId,
        reportedPeerFps,
        keyFrameStepSeconds,
      );

  bool safeLoaderCompleted() {
    final WormWorld? w = _world;
    if (w == null) {
      return true;
    }
    try {
      return w.loaderCompleted();
    } catch (_) {
      return true;
    }
  }

  void syncLobbyCommanderMetadata() {
    if (isCommander() || safeIsLobbyCommander()) {
      _syncCommanderGameMetadata();
    } else {
      _clearCommanderGameMetadata();
    }
  }

  T _withLobbyNavigator<T>(T fallback, T Function(LobbyNavigator nav) fn) {
    final WormWorld? w = _world;
    if (w == null) {
      return fallback;
    }
    try {
      return fn(w.loader.lobbyNavigator);
    } catch (_) {
      return fallback;
    }
  }

  bool safeHasActiveWorldSelectPeer(String peerId) => _withLobbyNavigator(
      false, (nav) => nav.hasActiveWorldSelectPeer(peerId));

  bool safeIsLobbyCommander() =>
      _withLobbyNavigator(false, (nav) => nav.isLobbyCommander);

  String safeLobbyUuid() => _withLobbyNavigator("", (nav) => nav.lobbyUuid);

  String safeLobbyCommanderId() =>
      _withLobbyNavigator("", (nav) => nav.lobbyCommanderId);

  int safeLobbyPlayerCount() =>
      _withLobbyNavigator(1, (nav) => nav.lobbyPlayerCount);

  bool safeIsLobbyMember(String peerId) =>
      _withLobbyNavigator(false, (nav) => nav.lobbyMemberIds.contains(peerId));

  final List<void Function(String peerId)> _peerDisconnectListeners = [];

  /// Registers a callback invoked whenever a peer connection is removed.
  void addPeerDisconnectListener(void Function(String peerId) listener) {
    _peerDisconnectListeners.add(listener);
  }

  void notifyPeerDisconnected(String peerId) {
    for (final void Function(String peerId) listener in _peerDisconnectListeners) {
      listener(peerId);
    }
  }

  bool safeIsLobbyRelayAvailable(String commanderConnectionId, String dstPeerId) =>
      _withLobbyNavigator(
          false,
          (nav) =>
              nav.isLobbyRelayAvailable(commanderConnectionId, dstPeerId));

  void handleCommanderLostWhileJoining(
    String droppedCommanderId,
    Map<String, ConnectionWrapper> remainingConnections,
  ) {
    final String? selfId = peer.id;
    // Clear the dropped actingCommanderId FIRST so any fresh WebRTC OFFERs to
    // surviving peers go over serverChannel rather than routing via the dead
    // commander.
    if (gameState.gameStateProto.actingCommanderId == droppedCommanderId) {
      gameState.gameStateProto.actingCommanderId = "";
    }
    _withLobbyNavigator(
      null,
      (nav) => nav.clearRemoteSelectedWorldIfOwnedBy(droppedCommanderId),
    );

    // Connect (or re-initiate never-opened commander-relayed attempts) to any
    // surviving peers we knew from GameState so we can discover the new commander.
    for (PlayerInfoProto p in gameState.playerInfoList()) {
      final String pid = p.connectionId;
      if (pid.isEmpty || pid == droppedCommanderId || pid == selfId) {
        continue;
      }
      final ConnectionWrapper? existing = peer.connections[pid];
      if (existing != null &&
          !existing.wasOpen() &&
          !existing.isActiveConnection()) {
        // Previous OFFER was likely relayed via the dead commander and never
        // reached `pid`; re-initiate cleanly over serverChannel.
        peer.connections.remove(pid);
      }
      if (!peer.hasConnectionTo(pid) && !peer.hasHadConnectionTo(pid)) {
        peer.connectTo(pid);
      }
    }

    bool anyOtherOpenOrOpening = false;
    for (ConnectionWrapper c in peer.connections.values) {
      if (!c.isClosedConnection()) {
        anyOtherOpenOrOpening = true;
        c.resetInitialPingForCommanderSearch();
      }
    }

    if (anyOtherOpenOrOpening) {
      world.resetPartialJoinForNewCommander(null);
    } else {
      gameState.reset();
      world.resetPartialJoinForNewCommander(null);
    }
  }
}

class _StateBundlePassCache {
  List<SpriteUpdate>? localDeltaSprites;
  List<SpriteUpdate>? localKeyFrameSprites;
  List<SpriteUpdate>? commanderDataSprites;
  KeyStateProto? keyStateProto;
  bool? urgentGameState;
  Set<String>? currentConnectionIds;
  bool? clientStatusChanged;
  bool commanderStatusUpdated = false;
}
