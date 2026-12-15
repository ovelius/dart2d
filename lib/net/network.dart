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
import 'game_state_update_handler.dart';

// Network has 2 keyframes per second.
const KEY_FRAME_DEFAULT = 1.0 / 2;

/// Snapshot of an active game discovered from a connected commander in the lobby.
class DiscoveredGame {
  final String commanderId;
  final GameStateProto gameState;
  final ConnectionWrapper connection;

  const DiscoveredGame({
    required this.commanderId,
    required this.gameState,
    required this.connection,
  });
}

@Singleton(scope: 'world')
class Network {
  final Logger log = new Logger('Network');
  late WormWorld world;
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
      TARGET_SERVER_FRAMES_PER_SECOND / 2;
  static const double LOW_TIMER_TRANSFER_DURATION_SECONDS = 5.0;
  static const double STABLE_COMMANDER_SERVER_DISCONNECT_SECONDS = 10.0;
  // Rolling 0.5s wall-clock window to measure actual browser timer rate before delta clamping.
  double _timerWindowSeconds = 0.0;
  int _timerWindowFrames = 0;
  double _timerFpsValue = 0.0;
  double _slowTimerDurationSeconds = 0.0;
  String? _stableCommanderId;
  double _stableCommanderDurationSeconds = 0.0;
  String _lastPublishedCommanderGameKey = "";
  double _signalingReconnectWaitSeconds = 0.0;
  static const double SIGNALING_RECONNECT_TIMEOUT_SECONDS = 5.0;
  String _lastObservedCommanderId = "";
  Set<String> _lastProblematicConnectionIds = <String>{};
  // If we are client, this indicates that the commander
  // is unable to ack our data.
  int commanderFramesBehind = 0;
  // How many times we trigger a frame while being very slow at doing so.
  // We may choose to give up our commanding role if this happens too much.
  int _slowCommandingFrames = 0;
  String? _pendingCommandTransfer = null;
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
      KeyState localKeyState) {
    this._hudMessages = hudMessages;
    this._spriteIndex = spriteIndex;
    this._drawFps = clientFrameCounter;
    this._localKeyState = localKeyState;
    peer = new PeerWrapper(_connectionFactory, this, hudMessages, configParams,
        serverChannel, _packetListenerBindings, _gaReporter);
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
    if (playerId == peer.id) {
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
    _discoveredGamesByCommander.clear();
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
          sprite.fullFramesOverNetwork = 6;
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
  bool hasJoinableGame() {
    final ConnectionWrapper? serverConn = getServerConnection();
    if (serverConn == null || !serverConn.isActiveConnection()) {
      return false;
    }
    // Once a winner is declared the match is over and cannot be joined.
    if (gameState.hasWinner()) {
      return false;
    }
    if (gameState.isAtMaxPlayers() &&
        (peer.id == null || !gameState.isInGame(peer.id!))) {
      return false;
    }
    return true;
  }

  /**
   * Try and find a connection to another peer with an active game.
   * Returns true if we got one.
   */
  bool findActiveGameConnection() {
    if (peer.id == null || !peer.hasReceivedActiveIds()) {
      return false;
    }
    peer.setListenForNewPeers(peer.connectedToServer() && !isPartOfGame());
    Map<String, ConnectionWrapper> connections = safeActiveConnections();
    List<String> closeAbleNotServer = [];
    // Active connection to the acting commander found; reject if the game is already full.
    final String currentCommanderId = gameState.gameStateProto.actingCommanderId;
    if (connections.containsKey(currentCommanderId)) {
      if (gameState.isAtMaxPlayers() && !gameState.isInGame(peer.id!)) {
        removeDiscoveredGame(currentCommanderId);
        connections[currentCommanderId]!.close("Full game connection!");
        final DiscoveredGame? best = _bestJoinableGame(joinableGames());
        if (best != null &&
            selectJoinableGame(best.commanderId, clearTargetFilter: false)) {
          return true;
        }
        return false;
      }
      return true;
    } else if (!safeLoaderCompleted()) {
      if (currentCommanderId.isNotEmpty) {
        removeDiscoveredGame(currentCommanderId);
      }
      final DiscoveredGame? best = _bestJoinableGame(joinableGames());
      if (best != null &&
          (targetGameUuid.isEmpty ||
              best.gameState.gameUuid == targetGameUuid) &&
          selectJoinableGame(best.commanderId, clearTargetFilter: false)) {
        return true;
      }
    }
    // Probe non-commander peers with pings so silent non-servers can be rotated out.
    int activityMillis = new DateTime.now().millisecondsSinceEpoch - 3000;
    for (ConnectionWrapper connection in List.of(connections.values)) {
      if (connection.initialPongReceived()) {
        closeAbleNotServer.add(connection.id);
      }
      if (!connection.initialPingSent()) {
        connection.sendPing(true);
      } else if (connection.lastReceiveActivityOlderThan(activityMillis) &&
          connection.lastSendActivityOlderThan(activityMillis)) {
        connection.sendPing();
      }
    }
    // We examined all connections and found no server. Time to take action.
    if (new Set.from(closeAbleNotServer).containsAll(connections.keys)) {
      // Only drop non-server peers to free slots when there are unprobed peers
      // left to try; otherwise keep existing lobby connections alive so peers
      // still in WORLD_SELECT aren't blacklisted before starting a game.
      if (peer.hasMaxAutoConnections() && peer.hasUnprobedPeers()) {
        for (int i = 0; i < closeAbleNotServer.length; i++) {
          // TODO close by some heuristic here?
          if (i > 1) break;
          ConnectionWrapper connection = connections[closeAbleNotServer[i]]!;
          log.info("Closing connection $connection in search for game.");
          connection.close("No game found");

          // Remove right away, so autoConnectToPeers doesn't count this connection.
          // TODO: Should we instead clean connections in autoConnectToPeers?
          peer.removeClosedConnection(connection.id);

          if (!peer.autoConnectToPeers()) {
            // We didn't add any new peers. Bail.
            log.warning(
                "didn't find any commanders, and not able to connect to any more peers. Giving up.");
            return true;
          }
        }
      } else if (peer.noMoreConnectionsAvailable() &&
          // Don't conclude "no game found" while a peer DataChannel is still
          // opening; otherwise PLAYER_SELECT briefly flashes "CREATE NEW GAME".
          !peer.connections.values
              .any((c) => !c.isClosedConnection() && !c.isActiveConnection())) {
        return true;
      } else {
        peer.autoConnectToPeers();
      }
    }
    // Wait on in-flight handshakes before concluding no peers are reachable.
    if (connections.isEmpty) {
      final bool hasOpeningConnection = peer.connections.values
          .any((c) => !c.isClosedConnection() && !c.isActiveConnection());
      if (hasOpeningConnection) {
        return false;
      }
      if (!peer.autoConnectToPeers()) {
        // We didn't add any new peers. Bail.
        return true;
      }
    }
    return false;
  }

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
    _clearCommanderGameMetadata();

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

  void _syncCommanderGameMetadata() {
    if (!peer.connectedToServer() ||
        gameState.hasWinner() ||
        gameState.isAtMaxPlayers()) {
      _clearCommanderGameMetadata();
      return;
    }
    final String gameId = gameState.gameStateProto.gameUuid;
    final String mapName = gameState.gameStateProto.mapName;
    if (gameId.isEmpty) {
      return;
    }
    final String key = "$gameId|$mapName|${GameState.PROTOCOL_VERSION}";
    if (_lastPublishedCommanderGameKey != key) {
      _lastPublishedCommanderGameKey = key;
      peer.serverChannel.updateGameInfo(PeerGameInfo(
        gameId: gameId,
        mapName: mapName,
        protocolVersion: GameState.PROTOCOL_VERSION,
      ));
    }
  }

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

  void _clearCommanderGameMetadata() {
    if (_lastPublishedCommanderGameKey.isNotEmpty) {
      _lastPublishedCommanderGameKey = "";
      peer.serverChannel.updateGameInfo(null);
    }
  }

  void sendMessage(String message, [String? dontSendTo]) {
    StateUpdate update = new StateUpdate()
      ..dataReceipt = message.hashCode
      ..userMessage = message;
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
      // `consumeFullFrame: false` ensures this out-of-band input packet does not
      // decrement `fullFramesOverNetwork` before the regular tick broadcasts to all peers.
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
            ..spriteUpdates.add(
                toSpriteUpdate(selfSprite, false, consumeFullFrame: false));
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
    if (isCommander()) {
      _syncCommanderGameMetadata();
    } else {
      _clearCommanderGameMetadata();
    }
    if (!hasReadyConnection()) {
      commanderFramesBehind = 0;
      return;
    }
    if (isCommander()) {
      if (_drawFps.fps() > 0.0 &&
          _drawFps.fps() < (TARGET_SERVER_FRAMES_PER_SECOND / 2)) {
        // We are running at a very low server framerate. Are we really suitable
        // as commander?
        log.fine(
            "Commander ${peer.id} below FPS threshold! Is ${_drawFps.fps()}");
        _slowCommandingFrames++;
      } else {
        _slowCommandingFrames = 0;
      }
    }
    peer.tickConnections(duration, removals);
    _broadcastClientStatusOnProblematicThreshold();

    if (!isCommander()) {
      ConnectionWrapper? serverConnection = getServerConnection();
      if (serverConnection != null) {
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
        if ((allConnectionsStalled || commanderStalledForAllPeers) &&
            serverConnection.isValidGameConnection() &&
            commanderFramesBehind >=
                serverConnection.twoPeerIceRestartThreshold()) {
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
            } else {
              if (_signalingReconnectWaitSeconds == 0.0) {
                peer.reconnect();
              }
              _signalingReconnectWaitSeconds += duration;
              // Wait for signaling to reconnect before starting ICE restart so
              // ICE_RESTART_OFFER isn't dropped while disconnected.
              serverConnection.markSignalingActivity();
            }
          } else {
            _signalingReconnectWaitSeconds = 0.0;
            if (!serverConnection.twoPeerIceRestartAttempted) {
              serverConnection.markTwoPeerIceRestartAttempted();
              serverConnection.restartIceWithTurn();
            }
          }
        } else {
          _signalingReconnectWaitSeconds = 0.0;
        }
      }
    }
    _updateSignalingServerConnection(duration);

    // Transfer our commanding role if either render FPS or wall-clock timer rate is too low.
    if (!disableCommandTransferHeuristicForTest &&
        isCommander() &&
        (isTooSlowForCommanding() || isTimerRateTooLowForCommanding())) {
      final String reason = isTimerRateTooLowForCommanding()
          ? "low timer framerate"
          : "slow self framerate";
      log.info(
          "Self framerate is too low (frames=$_slowCommandingFrames, slowTimer=${_slowTimerDurationSeconds.toStringAsFixed(2)}s, timerFps=${_timerFpsValue.toStringAsFixed(2)}) attempting to transfer command role");
      // Retries automatically on subsequent frames until a ready peer enters GameState.
      transferCommander(reason);
    }
  }

  /**
   * Immediately transfer the commander role to the best connected peer
   * (e.g. when the browser tab is closing or moved to the background).
   * Returns true if a command transfer was initiated.
   */
  bool transferCommander(String reason) {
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
    _slowCommandingFrames = 0;
    _slowTimerDurationSeconds = 0.0;
    log.info("Attempting to transfer command rule due to $reason");
    _pendingCommandTransfer = connection.id;
  }

  /// Records an actual wall-clock timer step interval (before any gameplay
  /// delta clamping) so throttled background tabs are detected reliably.
  void recordTimerStep(double elapsedSeconds) {
    if (elapsedSeconds <= 0.0) {
      return;
    }
    // Keep the rolling timer FPS fresh even while non-commander.
    _timerWindowSeconds += elapsedSeconds;
    _timerWindowFrames++;
    if (_timerWindowSeconds >= 0.5) {
      _timerFpsValue = _timerWindowFrames / _timerWindowSeconds;
      _timerWindowSeconds = 0.0;
      _timerWindowFrames = 0;
    }
    if (!isCommander()) {
      _slowTimerDurationSeconds = 0.0;
      return;
    }
    final bool stepIsSlow =
        elapsedSeconds > (1.0 / LOW_TIMER_FPS_THRESHOLD);
    final bool windowIsSlow =
        _timerFpsValue > 0.0 && _timerFpsValue < LOW_TIMER_FPS_THRESHOLD;
    // Accumulate only on slow ticks; hold steady during the 0.5s recovery window.
    if (stepIsSlow) {
      _slowTimerDurationSeconds += elapsedSeconds;
    } else if (!windowIsSlow) {
      _slowTimerDurationSeconds = 0.0;
    }
  }

  String? pendingCommandTransfer() => _pendingCommandTransfer;
  void setPendingCommandTransferForTest(String pendingCommandTransfer) {
    _pendingCommandTransfer = pendingCommandTransfer;
  }

  bool isCommander() {
    return gameState.gameStateProto.actingCommanderId == this.peer.id;
  }

  String targetGameUuid = "";
  String _lastSyncedGameHash = "";
  final Map<String, GameStateProto> _discoveredGamesByCommander = {};

  void recordDiscoveredGame(String commanderId, GameStateProto proto) {
    if (commanderId.isEmpty || proto.actingCommanderId != commanderId) {
      return;
    }
    _discoveredGamesByCommander[commanderId] =
        GameStateProto()..mergeFromMessage(proto);
  }

  void removeDiscoveredGame(String commanderId) {
    _discoveredGamesByCommander.remove(commanderId);
  }

  void clearDiscoveredGames() {
    _discoveredGamesByCommander.clear();
  }

  /// Live list of joinable games whose commander connections are still active.
  List<DiscoveredGame> joinableGames() {
    final Map<String, ConnectionWrapper> active = safeActiveConnections();
    final String? selfId = peer.id;
    final List<DiscoveredGame> result = <DiscoveredGame>[];
    final List<String> staleIds = <String>[];

    final String currentCommanderId = gameState.gameStateProto.actingCommanderId;
    if (currentCommanderId.isNotEmpty &&
        currentCommanderId != selfId &&
        !_discoveredGamesByCommander.containsKey(currentCommanderId) &&
        active.containsKey(currentCommanderId)) {
      _discoveredGamesByCommander[currentCommanderId] =
          GameStateProto()..mergeFromMessage(gameState.gameStateProto);
    }

    _discoveredGamesByCommander.forEach((String commanderId, GameStateProto proto) {
      final ConnectionWrapper? conn = active[commanderId];
      if (conn == null || !conn.isActiveConnection() || conn.isClosedConnection()) {
        staleIds.add(commanderId);
        return;
      }
      final bool hasWinner = proto.winnerPlayerId.isNotEmpty;
      final bool selfInGame =
          selfId != null && GameState.updateContainsPlayerWithId(proto, selfId);
      final bool isFull =
          proto.playerInfo.length >= GameState.maxPlayers && !selfInGame;
      if (hasWinner || isFull) {
        staleIds.add(commanderId);
        return;
      }
      result.add(DiscoveredGame(
        commanderId: commanderId,
        gameState: proto,
        connection: conn,
      ));
    });

    for (final String id in staleIds) {
      _discoveredGamesByCommander.remove(id);
    }

    // Keep a stable order (alphabetical by commanderId) so games never flip-flop
    // in the Active Games list as latency samples fluctuate.
    result.sort((DiscoveredGame a, DiscoveredGame b) =>
        a.commanderId.compareTo(b.commanderId));
    return result;
  }

  DiscoveredGame? _bestJoinableGame(List<DiscoveredGame> games) {
    if (games.isEmpty) {
      return null;
    }
    DiscoveredGame best = games.first;
    for (int i = 1; i < games.length; i++) {
      final DiscoveredGame candidate = games[i];
      if (targetGameUuid.isNotEmpty) {
        final bool candMatch = candidate.gameState.gameUuid == targetGameUuid;
        final bool bestMatch = best.gameState.gameUuid == targetGameUuid;
        if (candMatch != bestMatch) {
          if (candMatch) best = candidate;
          continue;
        }
      }
      if (candidate.connection.hasLatencySample !=
          best.connection.hasLatencySample) {
        if (candidate.connection.hasLatencySample) best = candidate;
        continue;
      }
      if (candidate.connection.expectedLatency() <
          best.connection.expectedLatency()) {
        best = candidate;
      }
    }
    return best;
  }

  /// Switches the active target game to [commanderId] from [joinableGames].
  bool selectJoinableGame(String commanderId, {bool clearTargetFilter = true}) {
    final ConnectionWrapper? conn = safeActiveConnections()[commanderId];
    final GameStateProto? proto = _discoveredGamesByCommander[commanderId];
    if (conn == null ||
        !conn.isActiveConnection() ||
        conn.isClosedConnection() ||
        proto == null) {
      _discoveredGamesByCommander.remove(commanderId);
      return false;
    }
    if (clearTargetFilter &&
        targetGameUuid.isNotEmpty &&
        proto.gameUuid != targetGameUuid) {
      clearTargetGameFilter();
    }
    gameState.updateFromMap(proto);
    syncGameUrl();
    world.connectToAllPeersInGameState();
    return true;
  }

  /// Optional hook invoked whenever the `#!game=<uuid>&peer=<commanderId>` URL
  /// hash is updated (also exposed for unit tests).
  void Function(String hash)? onGameHashChanged;

  bool matchesTargetGameUuid(String incomingUuid) {
    if (targetGameUuid.isEmpty || isCommander() || isPartOfGame()) {
      return true;
    }
    return incomingUuid == targetGameUuid;
  }

  void clearTargetGameFilter() {
    targetGameUuid = "";
    peer.preferredPeerId = null;
    clearGameUrlHash();
  }

  /// Clears `#!game=...&peer=...` from the browser URL hash.
  void clearGameUrlHash() {
    _lastSyncedGameHash = "";
    onGameHashChanged?.call("");
    // Temporarily disabled browser URL hashbang override for game link.
    // if (web.window.location.hash.isNotEmpty) {
    //   web.window.history.replaceState(null, '',
    //       '${web.window.location.pathname}${web.window.location.search}');
    // }
  }

  /// Called when [targetGameUuid] search finishes without finding a matching
  /// game. Clears the filter/URL and closed-peer history so the client can
  /// discover and offer the best ongoing game instead.
  bool fallbackFromMissingTargetGame() {
    if ((targetGameUuid.isEmpty && peer.preferredPeerId == null) ||
        hasJoinableGame()) {
      return false;
    }
    log.info(
        "Target game $targetGameUuid not found; falling back to ongoing games.");
    clearTargetGameFilter();
    peer.clearClosedConnections();
    return true;
  }

  /// Keeps the browser address bar synced with `#!game=<uuid>&peer=<commanderId>`
  /// for both host and joiners, updating automatically when command transfers.
  void syncGameUrl() {
    final String uuid = gameState.gameStateProto.gameUuid;
    final String commanderId = gameState.gameStateProto.actingCommanderId;
    if (uuid.isEmpty || commanderId.isEmpty) {
      return;
    }
    final String nextHash =
        '#!game=${Uri.encodeQueryComponent(uuid)}&peer=${Uri.encodeQueryComponent(commanderId)}';
    if (_lastSyncedGameHash == nextHash) {
      return;
    }
    _lastSyncedGameHash = nextHash;
    onGameHashChanged?.call(nextHash);
    // Temporarily disabled browser URL hashbang override for game link.
    // if (web.window.location.hash != nextHash) {
    //   web.window.history.replaceState(null, '', nextHash);
    // }
  }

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

  int slowCommandingFrames() => _slowCommandingFrames;
  bool isTooSlowForCommanding() => _slowCommandingFrames > 5;
  double slowTimerDurationSeconds() => _slowTimerDurationSeconds;
  double getTimerFps() => _timerFpsValue;
  bool isTimerRateTooLowForCommanding() =>
      _slowTimerDurationSeconds >= LOW_TIMER_TRANSFER_DURATION_SECONDS;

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
            log.warning(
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

  void stateBundle(bool keyFrame, GameStateUpdates updates, {String? recipientId}) {
    for (int networkId in _spriteIndex.spriteIds()) {
      Sprite sprite = _spriteIndex[networkId]!;
      if (sprite.networkType == NetworkType.LOCAL) {
        updates.spriteUpdates.add(
            toSpriteUpdate(sprite as MovingSprite, keyFrame));
      } else if (isCommander()) {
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
    final Set<String> currentConnectionIds = _currentValidConnectionIds();
    final bool clientStatusChanged =
        !_sameConnectionIdSet(_lastReportedConnectionIds, currentConnectionIds);
    if (isCommander() && (keyFrame || clientStatusChanged) && peer.id != null) {
      _handleClientStatusData(peer.id!, _createClientStatusData());
      _lastReportedConnectionIds = currentConnectionIds;
    }
    if (!isCommander()) {
      updates.stateUpdate.add(StateUpdate()
        ..keyState = _localKeyState.toKeyStateProto());
      final String commanderId = gameState.gameStateProto.actingCommanderId;
      if ((keyFrame || clientStatusChanged) &&
          (recipientId == null || recipientId == commanderId)) {
        updates.stateUpdate.add(StateUpdate()
          ..clientStatusData = _createClientStatusData());
        _lastReportedConnectionIds = currentConnectionIds;
      }
    } else if (keyFrame || gameState.retrieveAndResetUrgentData()) {
      gameState
          .playerInfoByConnectionId(peer.id!)
          ?.fps = _drawFps.fps();
      updates.stateUpdate.add(StateUpdate()
        ..gameState = gameState.gameStateProto);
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

  final Map<String, PerformanceGovernor> _remotePeerGovernors =
      <String, PerformanceGovernor>{};

  /// Bridges [WormWorld.performanceGovernor] (and per-peer governors) into
  /// [ConnectionFrameHandler] so visual detail is lowered first and network FPS
  /// is only reduced once visual quality has already stepped down.
  double governedSelfFpsForNetwork() {
    try {
      return world.performanceGovernor.equivalentDrawFpsForNetwork(
        minRate: ConnectionFrameHandler.MIN_FRAMERATE,
        maxRate: ConnectionFrameHandler.MAX_FRAMERATE,
      );
    } catch (_) {
      final double raw = getCurrentFps();
      return raw > 0.0 ? raw : 60.0;
    }
  }

  double governedRemoteFpsForNetwork(
    String peerId,
    double reportedPeerFps,
    double keyFrameStepSeconds,
  ) {
    // Before a peer has reported its first 1s FPS sample (`<= 0.0`), keep full
    // network framerate rather than prematurely throttling to 6 Hz.
    if (reportedPeerFps <= 0.0) {
      return 60.0;
    }
    final PerformanceGovernor peerGov =
        _remotePeerGovernors.putIfAbsent(peerId, () => PerformanceGovernor());
    final bool peerIsCommander =
        getGameState().gameStateProto.actingCommanderId == peerId;
    peerGov.update(
      keyFrameStepSeconds.clamp(0.05, 1.30),
      reportedPeerFps,
      isCommander: peerIsCommander,
      maxDt: 1.50,
    );
    return peerGov.equivalentDrawFpsForNetwork(
      minRate: ConnectionFrameHandler.MIN_FRAMERATE,
      maxRate: ConnectionFrameHandler.MAX_FRAMERATE,
    );
  }

  bool safeLoaderCompleted() {
    try {
      return world.loaderCompleted();
    } catch (_) {
      return true;
    }
  }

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
