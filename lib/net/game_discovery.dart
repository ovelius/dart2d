import 'package:dart2d/bindings/annotations.dart';
import 'package:dart2d/net/connection.dart';
import 'package:dart2d/net/network.dart';
import 'package:dart2d/net/peer.dart';
import 'package:dart2d/net/state_updates.pb.dart';
import 'package:dart2d/util/gamestate.dart';
import 'package:logging/logging.dart' show Logger;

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

/// Manages lobby game discovery, target-game URL hash filtering, and
/// signaling-server game metadata publishing for [Network].
class GameDiscoveryAndUrlSync {
  static final Logger log = Logger('GameDiscoveryAndUrlSync');

  final Network _network;

  String targetGameUuid = "";
  String _lastSyncedGameHash = "";
  String _lastPublishedCommanderGameKey = "";
  final Map<String, GameStateProto> _discoveredGamesByCommander = {};

  /// Optional hook invoked whenever the `#!game=<uuid>&peer=<commanderId>` URL
  /// hash is updated (also exposed for unit tests).
  void Function(String hash)? onGameHashChanged;

  GameDiscoveryAndUrlSync(this._network);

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

  bool hasJoinableGame() {
    final ConnectionWrapper? serverConn = _network.getServerConnection();
    if (serverConn == null || !serverConn.isActiveConnection()) {
      return false;
    }
    // Once a winner is declared the match is over and cannot be joined.
    if (_network.gameState.hasWinner()) {
      return false;
    }
    if (_network.gameState.isAtMaxPlayers() &&
        (_network.peer.id == null ||
            !_network.gameState.isInGame(_network.peer.id!))) {
      return false;
    }
    return true;
  }

  /// Live list of joinable games whose commander connections are still active.
  List<DiscoveredGame> joinableGames() {
    final Map<String, ConnectionWrapper> active =
        _network.safeActiveConnections();
    final String? selfId = _network.peer.id;
    final List<DiscoveredGame> result = <DiscoveredGame>[];
    final List<String> staleIds = <String>[];

    final String currentCommanderId =
        _network.gameState.gameStateProto.actingCommanderId;
    if (currentCommanderId.isNotEmpty &&
        currentCommanderId != selfId &&
        !_discoveredGamesByCommander.containsKey(currentCommanderId) &&
        active.containsKey(currentCommanderId)) {
      _discoveredGamesByCommander[currentCommanderId] =
          GameStateProto()..mergeFromMessage(_network.gameState.gameStateProto);
    }

    _discoveredGamesByCommander
        .forEach((String commanderId, GameStateProto proto) {
      final ConnectionWrapper? conn = active[commanderId];
      if (conn == null ||
          !conn.isActiveConnection() ||
          conn.isClosedConnection()) {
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

  DiscoveredGame? bestJoinableGame(List<DiscoveredGame> games) {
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
    final ConnectionWrapper? conn =
        _network.safeActiveConnections()[commanderId];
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
      this.clearTargetGameFilter();
    }
    _network.gameState.updateFromMap(proto);
    syncGameUrl();
    _network.world.connectToAllPeersInGameState();
    return true;
  }

  bool matchesTargetGameUuid(String incomingUuid) {
    if (targetGameUuid.isEmpty ||
        _network.isCommander() ||
        _network.isPartOfGame()) {
      return true;
    }
    return incomingUuid == targetGameUuid;
  }

  void clearTargetGameFilter() {
    targetGameUuid = "";
    _network.peer.preferredPeerId = null;
    clearGameUrlHash();
  }

  /// Clears `#!game=...&peer=...` from the browser URL hash.
  void clearGameUrlHash() {
    _lastSyncedGameHash = "";
    onGameHashChanged?.call("");
  }

  /// Called when [targetGameUuid] search finishes without finding a matching
  /// game. Clears the filter/URL and closed-peer history so the client can
  /// discover and offer the best ongoing game instead.
  bool fallbackFromMissingTargetGame() {
    if ((targetGameUuid.isEmpty && _network.peer.preferredPeerId == null) ||
        hasJoinableGame()) {
      return false;
    }
    log.info(
        "Target game $targetGameUuid not found; falling back to ongoing games.");
    clearTargetGameFilter();
    _network.peer.clearClosedConnections();
    return true;
  }

  /// Keeps the browser address bar synced with `#!game=<uuid>&peer=<commanderId>`
  /// for both host and joiners, updating automatically when command transfers.
  void syncGameUrl() {
    final String uuid = _network.gameState.gameStateProto.gameUuid;
    final String commanderId =
        _network.gameState.gameStateProto.actingCommanderId;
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
  }

  void syncCommanderGameMetadata() {
    if (!_network.peer.connectedToServer()) {
      clearCommanderGameMetadata();
      return;
    }
    if (!_network.isCommander()) {
      if (_network.safeIsLobbyCommander()) {
        final String lobbyUuid = _network.safeLobbyUuid();
        final int count = _network.safeLobbyPlayerCount();
        if (lobbyUuid.isEmpty) {
          clearCommanderGameMetadata();
          return;
        }
        final String key =
            "$lobbyUuid|lobby|$count|${GameState.PROTOCOL_VERSION}";
        if (_lastPublishedCommanderGameKey != key) {
          _lastPublishedCommanderGameKey = key;
          _network.peer.serverChannel.updateGameInfo(PeerGameInfo(
            gameId: lobbyUuid,
            mapName: "",
            protocolVersion: GameState.PROTOCOL_VERSION,
            playerCount: count,
            inLobby: true,
          ));
        }
      } else {
        clearCommanderGameMetadata();
      }
      return;
    }
    if (_network.gameState.hasWinner() ||
        _network.gameState.isAtMaxPlayers()) {
      clearCommanderGameMetadata();
      return;
    }
    final String gameId = _network.gameState.gameStateProto.gameUuid;
    final String mapName = _network.gameState.gameStateProto.mapName;
    if (gameId.isEmpty) {
      return;
    }
    final String key = "$gameId|$mapName|${GameState.PROTOCOL_VERSION}";
    if (_lastPublishedCommanderGameKey != key) {
      _lastPublishedCommanderGameKey = key;
      _network.peer.serverChannel.updateGameInfo(PeerGameInfo(
        gameId: gameId,
        mapName: mapName,
        protocolVersion: GameState.PROTOCOL_VERSION,
      ));
    }
  }

  void clearCommanderGameMetadata() {
    if (_lastPublishedCommanderGameKey.isNotEmpty) {
      _lastPublishedCommanderGameKey = "";
      _network.peer.serverChannel.updateGameInfo(null);
    }
  }

  /// Try and find a connection to another peer with an active game.
  /// Returns true if we got one.
  bool findActiveGameConnection() {
    if (_network.peer.id == null || !_network.peer.hasReceivedActiveIds()) {
      return false;
    }
    _network.peer.setListenForNewPeers(
        _network.peer.connectedToServer() && !_network.isPartOfGame());
    final Map<String, ConnectionWrapper> connections =
        _network.safeActiveConnections();
    final List<String> closeAbleNotServer = [];
    // Active connection to the acting commander found; reject if the game is already full.
    final String currentCommanderId =
        _network.gameState.gameStateProto.actingCommanderId;
    if (connections.containsKey(currentCommanderId)) {
      if (_network.gameState.isAtMaxPlayers() &&
          !_network.gameState.isInGame(_network.peer.id!)) {
        removeDiscoveredGame(currentCommanderId);
        connections[currentCommanderId]!.close("Full game connection!");
        final DiscoveredGame? best = bestJoinableGame(joinableGames());
        if (best != null &&
            selectJoinableGame(best.commanderId, clearTargetFilter: false)) {
          return true;
        }
        return false;
      }
      return true;
    } else if (!_network.safeLoaderCompleted()) {
      if (currentCommanderId.isNotEmpty) {
        removeDiscoveredGame(currentCommanderId);
      }
      final DiscoveredGame? best = bestJoinableGame(joinableGames());
      if (best != null &&
          (targetGameUuid.isEmpty ||
              best.gameState.gameUuid == targetGameUuid) &&
          selectJoinableGame(best.commanderId, clearTargetFilter: false)) {
        return true;
      }
    }
    // Probe non-commander peers with pings so silent non-servers can be rotated out.
    final int activityMillis = DateTime.now().millisecondsSinceEpoch - 3000;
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
    if (Set.from(closeAbleNotServer).containsAll(connections.keys)) {
      // Only drop non-server peers to free slots when there are unprobed peers
      // left to try; otherwise keep existing lobby connections alive so peers
      // still in WORLD_SELECT aren't blacklisted before starting a game.
      if (_network.peer.hasMaxAutoConnections() &&
          _network.peer.hasUnprobedPeers()) {
        final List<String> nonWorldSelectPeers = closeAbleNotServer
            .where((String id) =>
                !_network.safeHasActiveWorldSelectPeer(id) &&
                !_network.safeIsLobbyMember(id) &&
                id != _network.safeLobbyCommanderId())
            .toList();
        final List<String> candidates = nonWorldSelectPeers.isNotEmpty
            ? nonWorldSelectPeers
            : (_network.peer.hasUnprobedGamePeer()
                ? closeAbleNotServer
                : const <String>[]);
        if (candidates.isEmpty) {
          // All connected peers are active in WORLD_SELECT and no unprobed peer
          // has an active game in signaling; keep the lobby group intact.
          return true;
        }
        for (int i = 0; i < candidates.length; i++) {
          if (i > 1) break;
          final ConnectionWrapper connection = connections[candidates[i]]!;
          log.info("Closing connection $connection in search for game.");
          connection.close("No game found");
          _network.peer.removeClosedConnection(connection.id);

          if (!_network.peer.autoConnectToPeers()) {
            log.warning(
                "didn't find any commanders, and not able to connect to any more peers. Giving up.");
            return true;
          }
        }
      } else if (_network.peer.noMoreConnectionsAvailable() &&
          // Don't conclude "no game found" while a peer DataChannel is still
          // opening; otherwise PLAYER_SELECT briefly flashes "CREATE NEW GAME".
          !_network.peer.connections.values
              .any((c) => !c.isClosedConnection() && !c.isActiveConnection())) {
        return true;
      } else {
        _network.peer.autoConnectToPeers();
      }
    }
    // Wait on in-flight handshakes before concluding no peers are reachable.
    if (connections.isEmpty) {
      final bool hasOpeningConnection = _network.peer.connections.values
          .any((c) => !c.isClosedConnection() && !c.isActiveConnection());
      if (hasOpeningConnection) {
        return false;
      }
      if (!_network.peer.autoConnectToPeers()) {
        return true;
      }
    }
    return false;
  }
}
