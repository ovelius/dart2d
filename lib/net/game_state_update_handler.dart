import 'package:dart2d/net/connection.dart';
import 'package:dart2d/net/helpers.dart';
import 'package:dart2d/net/network.dart';
import 'package:dart2d/net/state_updates.dart';
import 'package:dart2d/net/state_updates.pb.dart';
import 'package:dart2d/util/gamestate.dart';
import 'package:dart2d/worlds/lobby_navigator.dart';
import 'package:logging/logging.dart' show Logger;

/// Handles incoming [StateUpdate_Update.gameState] packets for [Network].
///
/// Centralizes protocol-version gating, full-game rejection, map-selection
/// tie-breaking, split-commander resolution (both direct commander-vs-commander
/// and relay-aware detection on shared non-commander clients), and command
/// transfer completion.
class GameStateUpdateHandler {
  static final Logger log = Logger('GameStateUpdateHandler');

  final Network _network;

  GameStateUpdateHandler(this._network);

  /// Processes an incoming [StateUpdate.gameState] from [connection].
  void handle(ConnectionWrapper connection, StateUpdate stateUpdate) {
    final GameStateProto newGameState = stateUpdate.gameState;
    if (_checkProtocolVersionMismatch(newGameState)) {
      return;
    }
    if (_rejectFullGameIfNeeded(connection, newGameState)) {
      _network.removeDiscoveredGame(connection.id);
      return;
    }
    if (!_network.isCommander() &&
        !_network.safeLoaderCompleted() &&
        newGameState.actingCommanderId == connection.id) {
      if (newGameState.winnerPlayerId.isNotEmpty) {
        _network.removeDiscoveredGame(connection.id);
      } else {
        _network.recordDiscoveredGame(connection.id, newGameState);
      }
    }
    if (!_network.safeLoaderCompleted() &&
        newGameState.winnerPlayerId.isNotEmpty) {
      _network.removeDiscoveredGame(connection.id);
      return;
    }
    // Ignore ended-match GameStates from a different match so an old win screen
    // cannot poison or tie-break a peer that has already started a new game.
    if (newGameState.winnerPlayerId.isNotEmpty &&
        newGameState.gameUuid.isNotEmpty &&
        _network.gameState.gameStateProto.gameUuid.isNotEmpty &&
        newGameState.gameUuid != _network.gameState.gameStateProto.gameUuid) {
      _network.removeDiscoveredGame(connection.id);
      return;
    }
    // Once this client is in an active match (or on its win screen), ignore
    // GameStates from any different match UUID so stray or relayed peers from
    // other games cannot overwrite or flip-flop our GameState.
    final String localUuid = _network.gameState.gameStateProto.gameUuid;
    if (_ignoreAfterLocalMapTieBreakWin(connection, newGameState)) {
      return;
    }
    final String? selfId = _network.peer.id;
    final bool selfInGameState = selfId != null &&
        _network.gameState.playerInfoByConnectionId(selfId) != null;
    if (!_network.isCommander() &&
        _network.safeLoaderCompleted() &&
        (_network.gameState.hasWinner() || selfInGameState) &&
        localUuid.isNotEmpty &&
        newGameState.gameUuid.isNotEmpty &&
        newGameState.gameUuid != localUuid) {
      if (_network.gameState.playerInfoByConnectionId(connection.id) == null &&
          connection.id != _network.gameState.gameStateProto.actingCommanderId) {
        log.info(
            "Closing cross-game connection ${connection.id} (uuid=${newGameState.gameUuid} != $localUuid).");
        connection.close("Different game");
      }
      return;
    }
    if (!_network.matchesTargetGameUuid(newGameState.gameUuid)) {
      return;
    }
    if (_network.isCommander() && _network.pendingCommandTransfer() == null) {
      _handleIncomingStateWhileCommander(connection, newGameState);
      return;
    }
    if (!_resolveCompetingCommander(connection, newGameState)) {
      return;
    }

    _applyGameStateAndCleanup(newGameState);
    _forwardGameStateToDisconnectedPeers(connection, newGameState);
    _syncLoaderHandshake();
    _network.completePendingCommandTransferIfMatched();
    _network.world.connectToAllPeersInGameState();
    if (_network.peer.connectedToServer() &&
        _network.gameState.isAtMaxPlayers()) {
      _network.peer.disconnect();
    }
  }

  /// When a non-commander bridge (A) receives GameState from commander (B),
  /// forward it to any connected peer (C) that is still in GameState but has
  /// no direct link to B so C stays aligned and can heal C->B.
  void _forwardGameStateToDisconnectedPeers(
      ConnectionWrapper source, GameStateProto newGameState) {
    // Only relay GameState if this peer has joined and is part of the game.
    if (_network.isCommander() ||
        _network.peer.id == null ||
        !_network.safeLoaderCompleted() ||
        !GameState.updateContainsPlayerWithId(newGameState, _network.peer.id!) ||
        source.id != newGameState.actingCommanderId ||
        newGameState.actingCommanderId.isEmpty) {
      return;
    }
    final String commanderId = newGameState.actingCommanderId;
    for (final ConnectionWrapper conn
        in _network.safeActiveConnections().values) {
      if (conn.id == commanderId || !conn.isValidGameConnection()) {
        continue;
      }
      if (GameState.updateContainsPlayerWithId(newGameState, conn.id) &&
          !_network.gameState.isConnected(commanderId, conn.id)) {
        conn.sendSingleUpdate(StateUpdate()
          ..gameState = newGameState
          ..attachUniqueDataReceipt(conn));
      }
    }
  }

  bool _checkProtocolVersionMismatch(GameStateProto newGameState) {
    if (newGameState.hasProtocolVersion() &&
        newGameState.protocolVersion > GameState.PROTOCOL_VERSION) {
      log.warning(
          "Remote protocol version ${newGameState.protocolVersion} > local ${GameState.PROTOCOL_VERSION}; reloading.");
      _network.onProtocolVersionMismatch(newGameState.protocolVersion);
      return true;
    }
    return false;
  }

  bool _rejectFullGameIfNeeded(
      ConnectionWrapper connection, GameStateProto newGameState) {
    if (!_network.isCommander() &&
        newGameState.playerInfo.length >= GameState.maxPlayers &&
        !GameState.updateContainsPlayerWithId(newGameState, _network.peer.id!) &&
        (_network.isRejectedFullCommander(newGameState.actingCommanderId) ||
            connection.id != newGameState.actingCommanderId ||
            !_network.safeLoaderCompleted())) {
      log.info(
          "Ignoring full GameState from ${connection.id} (${newGameState.playerInfo.length}/${GameState.maxPlayers}); staying in lobby.");
      _network.disconnectFromFullGamePeers(newGameState);
      connection.close("Game full");
      return true;
    }
    return false;
  }

  bool _ignoreAfterLocalMapTieBreakWin(
      ConnectionWrapper connection, GameStateProto newGameState) {
    final CommanderTieBreakOutcome tieBreakOutcome =
        _network.world.loader.lobbyNavigator
            .resolveIncomingCommanderGameState(connection, newGameState);
    if (tieBreakOutcome == CommanderTieBreakOutcome.localWinsIgnoreRemote) {
      log.info(
          "Ignoring simultaneous commander GameState from ${connection.id} after winning map tie-break.");
      return true;
    }
    return false;
  }

  void _handleIncomingStateWhileCommander(
      ConnectionWrapper connection, GameStateProto newGameState) {
    if (_network.isSendingCommandTransferTo(connection.id) ||
        _network.isSendingCommandTransferTo(newGameState.actingCommanderId) ||
        _network.consumeAcceptedCommandTransferFromIfStale(
            connection.id, newGameState.actingCommanderId)) {
      return;
    }
    final String localUuid = _network.gameState.gameStateProto.gameUuid;
    final String remoteUuid = newGameState.gameUuid;
    if (localUuid.isNotEmpty &&
        localUuid == remoteUuid &&
        newGameState.actingCommanderId.isNotEmpty &&
        newGameState.actingCommanderId != _network.peer.id) {
      final String remoteCommanderId = newGameState.actingCommanderId;
      if (_network.departedEndedMatchPeerIds.contains(remoteCommanderId)) {
        return;
      }
      if (commanderIdOutranks(remoteCommanderId, _network.peer.id!)) {
        _network.demoteSplitCommanderTo(remoteCommanderId, newGameState);
        return;
      }
      // We outrank the remote commander: keep command and send our GameState
      // back so the losing commander demotes itself.
      log.info(
          "Split-commander conflict (uuid=$localUuid): ${_network.peer.id} outranks $remoteCommanderId; keeping command.");
      connection.sendSingleUpdate(StateUpdate()
        ..gameState = _network.gameState.gameStateProto
        ..attachUniqueDataReceipt(connection));
      return;
    }
    log.warning(
        "Not parsing gamestate from ${connection.id} because we are commander!");
    // Expected staggered-continue flow: when this commander is still on the
    // win screen of an ended match (hasWinner) and a peer that already clicked
    // Continue starts hosting a new match (winnerPlayerId is empty), keep the
    // WebRTC connection open so this player can immediately see and join the
    // new match once they click Continue.
    if (_network.gameState.hasWinner() && newGameState.winnerPlayerId.isEmpty) {
      return;
    }
    if (!GameState.updateContainsPlayerWithId(
            newGameState, _network.peer.id!) &&
        newGameState.actingCommanderId == connection.id) {
      connection.close("two commanders talking to eachother");
      _network.reportNetworkEvent("two_commander_connection");
    }
  }

  /// Resolves competing commanders seen by a non-commander client.
  ///
  /// Returns `true` if [newGameState] should be applied locally.
  bool _resolveCompetingCommander(
      ConnectionWrapper connection, GameStateProto newGameState) {
    final String oldCommanderId =
        _network.gameState.gameStateProto.actingCommanderId;
    final ConnectionWrapper? oldCommanderConn = oldCommanderId.isNotEmpty
        ? _network.safeActiveConnections()[oldCommanderId]
        : null;
    final String incomingCommanderId = newGameState.actingCommanderId;
    final bool isCompetingCommander = oldCommanderId.isNotEmpty &&
        oldCommanderId != connection.id &&
        incomingCommanderId.isNotEmpty &&
        oldCommanderId != incomingCommanderId;
    final bool isDirectCompetingCommander =
        isCompetingCommander && incomingCommanderId == connection.id;
    final bool isSameGameHandoff =
        _network.gameState.playerInfoByConnectionId(connection.id) != null ||
            _network.gameState.getRemovedPlayerInfo(connection.id) != null ||
            GameState.updateContainsPlayerWithId(
                newGameState, _network.peer.id!);

    // Relay-aware split-commander detection: if a non-commander client sees two
    // active commanders for the same match (matching gameUuid), deterministically
    // pick the outranking commander via [commanderIdOutranks] and relay its
    // GameState to the loser so they converge even without a direct link.
    final String localUuid = _network.gameState.gameStateProto.gameUuid;
    final bool sameMatchUuid =
        localUuid.isNotEmpty && localUuid == newGameState.gameUuid;
    // Only relay split-commander state if this client is an active participant in the game.
    final bool oldCommanderHealthy = oldCommanderConn != null &&
        oldCommanderConn.isActiveConnection() &&
        !oldCommanderConn.hasSendFailures();
    if (_network.peer.id != null &&
        _network.safeLoaderCompleted() &&
        _network.gameState.isInGame(_network.peer.id!) &&
        isCompetingCommander &&
        sameMatchUuid &&
        oldCommanderHealthy) {
      if (commanderIdOutranks(incomingCommanderId, oldCommanderId)) {
        log.info(
            "Relay split-commander resolution (uuid=$localUuid): $incomingCommanderId outranks $oldCommanderId; notifying $oldCommanderId.");
        oldCommanderConn.sendSingleUpdate(StateUpdate()
          ..gameState = newGameState
          ..attachUniqueDataReceipt(oldCommanderConn));
        return true;
      }
      log.info(
          "Relay split-commander resolution (uuid=$localUuid): $oldCommanderId outranks $incomingCommanderId; notifying ${connection.id}.");
      connection.sendSingleUpdate(StateUpdate()
        ..gameState = _network.gameState.gameStateProto
        ..attachUniqueDataReceipt(connection));
      return false;
    }

    // When presented with multiple distinct games while still joining, prefer
    // targetGameUuid (if provided) or the lowest-latency commander, while
    // keeping connections to additional commanders open so the player can
    // browse and pick any active game.
    if (isDirectCompetingCommander &&
        !isSameGameHandoff &&
        !_network.safeLoaderCompleted() &&
        oldCommanderConn != null &&
        oldCommanderConn.isActiveConnection()) {
      final bool preferTargetGame = _network.targetGameUuid.isNotEmpty &&
          newGameState.gameUuid == _network.targetGameUuid &&
          _network.gameState.gameStateProto.gameUuid != _network.targetGameUuid;
      final bool preferLowerLatency = _network.targetGameUuid.isEmpty &&
          connection.expectedLatency() < oldCommanderConn.expectedLatency();
      if (preferTargetGame || preferLowerLatency) {
        log.info(
            "Preferring game commander ${connection.id} (${connection.expectedLatency().inMilliseconds}ms) over $oldCommanderId (${oldCommanderConn.expectedLatency().inMilliseconds}ms).");
        if (_network.gameState.playerInfoByConnectionId(_network.peer.id!) !=
            null) {
          _network.world.resetPartialJoinForNewCommander(connection);
        }
      } else {
        log.info(
            "Keeping game commander $oldCommanderId (${oldCommanderConn.expectedLatency().inMilliseconds}ms); retaining ${connection.id} (${connection.expectedLatency().inMilliseconds}ms) for game browser.");
        return false;
      }
    } else if (_network.gameState.playerInfoByConnectionId(_network.peer.id!) !=
            null &&
        !GameState.updateContainsPlayerWithId(
            newGameState, _network.peer.id!)) {
      if (oldCommanderId != newGameState.actingCommanderId) {
        final bool oldCommanderStillActive = oldCommanderConn != null;
        final bool newCommanderWasPeerInOurGame =
            _network.gameState.playerInfoByConnectionId(connection.id) !=
                    null ||
                _network.gameState.getRemovedPlayerInfo(connection.id) != null;
        if (!_network.safeLoaderCompleted()) {
          if (newGameState.actingCommanderId == connection.id &&
              (!oldCommanderStillActive || newCommanderWasPeerInOurGame)) {
            log.info(
                "Commander changed from $oldCommanderId to ${connection.id} mid-join before our join synced; re-handshaking.");
            _network.world.resetPartialJoinForNewCommander(connection);
          } else {
            return false;
          }
        } else {
          if (newGameState.actingCommanderId == connection.id) {
            connection.close("multiple commander connections");
            _network.reportNetworkEvent("multiple_commanders_connection_closed");
          }
          return false;
        }
      }
    }
    return true;
  }

  void _applyGameStateAndCleanup(GameStateProto newGameState) {
    final List<PlayerInfoProto> previousPlayers =
        List.from(_network.gameState.gameStateProto.playerInfo);
    _network.gameState.updateFromMap(newGameState);
    _network.syncGameUrl();
    _network.world.syncSandboxModeFromGameState();
    for (PlayerInfoProto previous in previousPlayers) {
      if (_network.gameState.playerInfoByConnectionId(previous.connectionId) ==
          null) {
        _network.gameState
            .removeOwnedProjectilesForPlayer(_network.world, previous);
      }
    }
  }

  void _syncLoaderHandshake() {
    if (!_network.safeLoaderCompleted() && !_network.isCommander()) {
      final ConnectionWrapper? serverConn = _network.getServerConnection();
      if (serverConn != null) {
        final bool hasLocalSprite = _network.world.playerSprite != null;
        if (hasLocalSprite && _network.gameState.isInGame(_network.peer.id!)) {
          serverConn.setHandshakeReceived();
        } else if (!hasLocalSprite &&
            _network.gameState.playerInfoByConnectionId(_network.peer.id!) ==
                null) {
          serverConn.resetHandshakeReceived();
        }
      }
    }
  }
}
