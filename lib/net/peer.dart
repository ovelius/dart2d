import 'package:clock/clock.dart';
import 'package:dart2d/bindings/annotations.dart';
import 'package:dart2d/net/negotiator.dart';
import 'package:dart2d/net/net.dart';
import 'package:dart2d/net/state_updates.pb.dart';
import 'package:dart2d/util/util.dart';
import 'dart:convert';
import 'package:logging/logging.dart' show Logger;
import 'package:web/web.dart';

class PeerWrapper {
  final Logger log = new Logger('Peer');
  static const int MAX_AUTO_CONNECTIONS = 4;
  static const int MAX_CONNECTIONS = 10;
  /// `sessionStorage` key storing this browser tab's most recently assigned
  /// peer ID so a fast page reload immediately ignores its former self.
  static const String LAST_PEER_ID_SESSION_KEY = 'lastPeer';
  Network _network;
  ConnectionFactory _connectionFactory;
  ServerChannel serverChannel;
  GaReporter _gaReporter;
  HudMessages _hudMessages;
  ConfigParams _configParams;
  PacketListenerBindings _packetListenerBindings;
  SessionStorage? _sessionStorage;
  String? id = null;
  bool _connectedToServer = false;
  bool _listeningForNewPeers = false;
  bool get isListeningForNewPeersForTest => _listeningForNewPeers;
  Map<String, ConnectionWrapper> connections = {};
  var _error;

  // Store active ids from the server to connect to.
  List<String>? _activeIds = null;
  List<String>? get activeIds =>
      _activeIds;

  /// How long a timed-out outbound connection stays tombstoned so a late
  /// WebRTC ANSWER can resurface it without a new signaling round-trip.
  static const Duration TOMBSTONE_TTL = Duration(seconds: 30);

  // Peers we tried to connect with where opening failed completely.
  Set<String> _unreachablePeerIds = new Set();
  // Peers which we have has a connection to, but is now closed.
  Set<String> _closedConnectionPeers = new Set();
  // Timed-out outbound offers parked briefly so a late ANSWER can resurface them.
  final Map<String, ({ConnectionWrapper wrapper, DateTime tombstonedAt})>
      _tombstonedConnections = {};

  int get tombstonedCountForTest => _tombstonedConnections.length;

  void _evictTombstone(String peerId, {bool closeRtc = true}) {
    final entry = _tombstonedConnections.remove(peerId);
    if (entry != null && closeRtc) {
      try {
        entry.wrapper.rtcConnection()?.close();
      } catch (e, _) {
        log.warning("Failed to close tombstoned RTCConnection $e");
      }
    }
  }

  PeerWrapper(this._connectionFactory, this._network, this._hudMessages, this._configParams, this.serverChannel, this._packetListenerBindings, this._gaReporter, [this._sessionStorage]) {
    serverChannel.dataStream().listen((data) => _onServerMessage(data));
    serverChannel.peerAddedStream().listen(_onPeerAdded);
    serverChannel.openAndReadExistingPeers().then((peers) {
      _openPeer(peers[0]);
      _receivePeers(peers);
      setListenForNewPeers(connectedToServer() && !_network.isPartOfGame());
    }).catchError((Object e) {
      error(null, e);
    });
    _packetListenerBindings.bindHandler(StateUpdate_Update.negotiation, (_, StateUpdate update) {

      WebRtcNegotiationProto proto = update.negotiation;
      if (proto.dst != this.id) {
        if (hasConnectionTo(proto.dst)) {
          log.info("Forwarding signaling message ${proto}");
          sendSingleStateUpdate(StateUpdate()..negotiation = proto,
              onlySendTo: proto.dst);
        } else {
          log.warning("Received signaling message to ${proto.dst} which we aren't connected to!");
        }
      } else {
        log.info("Received channel signaling message of ${proto}");
        Map<String, String> data = {
          'src': proto.src,
          'dst': proto.dst,
          'type': proto.type.value.toString()
        };
        _onServerMessage(data, explicitPayload: proto.danceProto);
      }
    });
  }

  /**
   * Called to establish a connection to another peer.
   */
  ConnectionWrapper connectTo(String id) {
    log.info("Creating connection to '${id}'");
    if (this.id == null) {
      throw "Can't create connection until ID is assigned!";
    }
    ConnectionWrapper? existingConnection = connections[id];
    if (existingConnection != null) {
      log.warning("Already a connection to ${id}!");
      return existingConnection;
    }
    _evictTombstone(id);
    ConnectionWrapper connectionWrapper = new ConnectionWrapper(
        _network, _hudMessages,
        id, _packetListenerBindings, _configParams, new ConnectionFrameHandler(_configParams), clock);
    connectionWrapper.markAsOfferer();
    connectionWrapper.negotiator.onNegotiationComplete((WebRtcDanceProto proto){
      _sendNegotiatorPayload(connectionWrapper.negotiator, proto, WebRtcNegotiationProto_Type.OFFER);
    });
    connectionWrapper.negotiator.onIceRestartCompleted((WebRtcDanceProto proto){
      _sendNegotiatorPayload(connectionWrapper.negotiator, proto, WebRtcNegotiationProto_Type.ICE_RESTART_OFFER);
    });
    connections[id] = connectionWrapper;
    _connectionFactory.connectTo(connectionWrapper, connectionWrapper.negotiator);
    return connectionWrapper;
  }

  void sendNegotiatorPayloadForTest(
      Negotiator negotiator, WebRtcDanceProto proto, WebRtcNegotiationProto_Type type) {
    _sendNegotiatorPayload(negotiator, proto, type);
  }

  void _sendNegotiatorPayload(Negotiator negotiator, WebRtcDanceProto proto, WebRtcNegotiationProto_Type type) {
    final String dst = negotiator.otherId;
    final String commanderId =
        _network.getGameState().gameStateProto.actingCommanderId;
    String? relayId;

    // 1. Prefer routing via active commander if it isn't the destination itself
    //    and either reaches dst or signaling server is offline.
    final ConnectionWrapper? commanderConn = connections[commanderId];
    if (commanderId.isNotEmpty &&
        commanderId != this.id &&
        commanderId != dst &&
        commanderConn != null &&
        commanderConn.isActiveConnection() &&
        !commanderConn.isClosedConnection() &&
        !commanderConn.isProblematicFramesBehind() &&
        (_network.getGameState().isConnected(commanderId, dst) ||
            !serverChannel.isConnected())) {
      relayId = commanderId;
    } else {
      // 2. Otherwise pick any active bridge peer that reaches dst (lowering
      //    signaling server traffic and healing C<->B via A even offline).
      final int thresholdMs =
          (ConnectionWrapper.PROBLEMATIC_LAG_SECONDS * 1000).round();
      for (final ConnectionWrapper c in connections.values) {
        if (c.id == dst ||
            !c.isActiveConnection() ||
            c.isClosedConnection() ||
            c.isProblematicFramesBehind()) {
          continue;
        }
        // Skip bridge peer if it has already reported dst as lagging (>= 1.5s)
        // so ICE_RESTART_OFFER routes via signaling rather than a stalled path.
        final PlayerInfoProto? bridgeInfo =
            _network.gameState.playerInfoByConnectionId(c.id);
        final bool bridgeSeesDstLagging = bridgeInfo != null &&
            bridgeInfo.connectionInfo.any(
                (info) => info.id == dst && info.frameLagMillis >= thresholdMs);
        if (bridgeSeesDstLagging) {
          continue;
        }
        if (_network.safeIsLobbyRelayAvailable(c.id, dst) ||
            _network.getGameState().isConnected(c.id, dst)) {
          relayId = c.id;
          break;
        }
        if (!serverChannel.isConnected()) {
          relayId ??= c.id;
        }
      }
    }

    if (relayId != null) {
      WebRtcNegotiationProto negotiationProto = WebRtcNegotiationProto()
        ..type = type
        ..danceProto = proto
        ..src = this.id!
        ..dst = dst;
      sendSingleStateUpdate(StateUpdate()
          ..negotiation = negotiationProto
          ..attachDataReceipt(relayId)
          , onlySendTo: relayId);
      if (type == WebRtcNegotiationProto_Type.ICE_RESTART_OFFER) {
        connections[dst]?.setIceRestartVisualStep(2);
      }
    } else if (serverChannel.isConnected()) {
      String base64Proto = base64Encode(proto.writeToBuffer());
      serverChannel.sendData(dst, type.value.toString(), base64Proto);
      if (type == WebRtcNegotiationProto_Type.ICE_RESTART_OFFER) {
        connections[dst]?.setIceRestartVisualStep(2);
      }
    } else {
      log.warning(
          "Cannot send $type to $dst: no peer relay and signaling disconnected.");
    }
  }

  void setListenForNewPeers(bool enabled) {
    if (_listeningForNewPeers == enabled) {
      return;
    }
    _listeningForNewPeers = enabled;
    serverChannel.setListenForNewPeers(enabled);
  }

  void _onPeerAdded(String peerId) {
    if (peerId.isEmpty ||
        peerId == this.id ||
        _unreachablePeerIds.contains(peerId) ||
        _network.isPartOfGame()) {
      return;
    }
    if (_configParams.getStringList(ConfigParam.EXPLICIT_PEERS).isNotEmpty) {
      return;
    }
    _activeIds ??= [];
    if (!_activeIds!.contains(peerId)) {
      _activeIds!.add(peerId);
      log.info("Discovered newly arrived peer $peerId from signaling server.");
      autoConnectToPeers();
    }
  }

  /**
   * Disconnect this peer from the server.
   */
  void disconnect() {
    _connectedToServer = false;
    setListenForNewPeers(false);
    serverChannel.disconnect();
  }

  /**
   * Re-connect this peer to the server.
   */
  void reconnect() {
    serverChannel.reconnect(id!);
    _connectedToServer = true;
  }

  void error(unusedThis, e) {
    _error = e;
    _hudMessages.display("Peer error: ${e}");
  }

  void _openPeer(id) {
    this.id = id;
    _connectedToServer = true;
    log.info("Got id ${id}");
    _rememberAndIgnorePreviousSessionPeerId(id.toString());
  }

  void _rememberAndIgnorePreviousSessionPeerId(String newId) {
    final SessionStorage? storage = _sessionStorage;
    if (storage == null) {
      return;
    }
    final String? prevId = storage.getItem(LAST_PEER_ID_SESSION_KEY);
    if (prevId != null && prevId.isNotEmpty && prevId != newId) {
      _unreachablePeerIds.add(prevId);
      log.info("Ignoring previous session peer id $prevId after reload.");
    }
    storage.setItem(LAST_PEER_ID_SESSION_KEY, newId);
  }
  
  /**
   * Receive list of peers from server. Automatically connect. 
   */
  void _receivePeers(List<String> ids) {
    List<String> configIds = _configParams.getStringList(ConfigParam.EXPLICIT_PEERS);
    if (configIds.isEmpty) {
      Set<String> idSets = Set.from(ids);
      idSets.remove(this.id);
      log.info("Received active peers of $idSets");
      _activeIds = List.of(idSets);
    } else {
      log.info("Using peerIds from URL parameters $configIds");
      _activeIds = configIds;
    }
    autoConnectToPeers();
  }

  bool hasMaxAutoConnections() => connections.length >= MAX_AUTO_CONNECTIONS;

  bool _canOpenConnectionFor(String peerId) {
    if (_network.gameState.isInGame(peerId)) {
      return true;
    }
    final int openOrOpening =
        connections.values.where((c) => !c.isClosedConnection()).length;
    return openOrOpening < MAX_CONNECTIONS;
  }

  /// Returns true if [_activeIds] contains at least one peer not yet connected,
  /// closed, or unreachable.
  bool hasUnprobedPeers() {
    final List<String>? peerIds = _activeIds;
    if (peerIds == null) {
      return false;
    }
    return peerIds.any((String id) =>
        id != this.id &&
        !connections.containsKey(id) &&
        !_closedConnectionPeers.contains(id) &&
        !_unreachablePeerIds.contains(id));
  }

  /// True when at least one unprobed peer has an active game in signaling.
  bool hasUnprobedGamePeer() {
    final List<String>? peerIds = _activeIds;
    if (peerIds == null) {
      return false;
    }
    final Map<String, PeerGameInfo> gameInfo = serverChannel.peerGameInfo;
    return peerIds.any((String id) =>
        id != this.id &&
        !connections.containsKey(id) &&
        !_closedConnectionPeers.contains(id) &&
        !_unreachablePeerIds.contains(id) &&
        gameInfo.containsKey(id));
  }

  /// Optional peer ID to connect to first (e.g. from `#!game=...&peer=...`).
  String? preferredPeerId;

  /**
   * Connect to peers. Maintain connectios.
   */
  bool autoConnectToPeers() {
    List<String>? peerIds = _activeIds;
    if (peerIds == null) {
      throw "Can't execute autoconnect without PeerIds set";
    }
    bool addedConnection = false;
    final List<String> orderedIds = _orderPeersForAutoConnect(peerIds);
    for (String id in orderedIds) {
      // Don't connect to too many peers...
      if (connections.length >= MAX_AUTO_CONNECTIONS) {
        return addedConnection;
      }
      if (id == this.id ||
          connections.containsKey(id) ||
          _closedConnectionPeers.contains(id) ||
          _unreachablePeerIds.contains(id) ||
          !_canOpenConnectionFor(id)) {
        continue;
      }
      final PeerGameInfo? info = serverChannel.peerGameInfo[id];
      final String targetUuid = _network.targetGameUuid;
      final bool isTargetGame = targetUuid.isNotEmpty &&
          info != null &&
          info.gameId == targetUuid;
      if (info != null &&
          info.playerCount >= GameState.maxPlayers &&
          !_network.gameState.isInGame(id) &&
          !_network.safeIsLobbyMember(id) &&
          !isTargetGame) {
        continue;
      }
      addedConnection = true;
      log.info("Auto connecting to id ${id}");
      connectTo(id);
    }
    return addedConnection;
  }

  List<String> _orderPeersForAutoConnect(List<String> peerIds) {
    final Map<String, PeerGameInfo> gameInfo = serverChannel.peerGameInfo;
    final String? preferred = preferredPeerId;
    final String targetUuid = _network.targetGameUuid;
    int priorityFor(String peerId) {
      if (preferred != null && preferred.isNotEmpty && peerId == preferred) {
        return 0;
      }
      final PeerGameInfo? info = gameInfo[peerId];
      if (info != null) {
        if (targetUuid.isNotEmpty &&
            info.gameId == targetUuid &&
            info.protocolVersion == GameState.PROTOCOL_VERSION) {
          return 1;
        }
        if (info.protocolVersion == GameState.PROTOCOL_VERSION) {
          if (info.playerCount < GameState.maxPlayers) {
            return info.inLobby ? 3 : 2;
          }
          return 4;
        }
        return 5;
      }
      return 6;
    }

    final List<String> ordered = List<String>.from(peerIds);
    ordered.sort((String a, String b) {
      final int pCompare = priorityFor(a).compareTo(priorityFor(b));
      if (pCompare != 0) {
        return pCompare;
      }
      final int aCount = gameInfo[a]?.playerCount ?? 0;
      final int bCount = gameInfo[b]?.playerCount ?? 0;
      return bCount.compareTo(aCount);
    });
    return ordered;
  }

  bool hasConnections() {
    return connections.length > 0;
  }
  
  bool hasConnectionTo(var id) {
    return this.id == id || connections.containsKey(id);
  }

  bool hasHadConnectionTo(String id) {
    return _closedConnectionPeers.contains(id);
  }

  void resetClosedConnection(String id) {
    _closedConnectionPeers.remove(id);
  }

  void clearClosedConnections() {
    _closedConnectionPeers.clear();
  }
  /**
   * Callback for a peer connecting to us.
   */
  ConnectionWrapper _createWrapper(String otherPeerId) {
    log.info("Got connection from ${otherPeerId}");
    _hudMessages.display("Got connection from ${otherPeerId}");
    if (connections.containsKey(otherPeerId)) {
      log.warning("Already a connection to ${otherPeerId}!");
    }
    ConnectionWrapper wrapper = new ConnectionWrapper(_network, _hudMessages,
        otherPeerId, _packetListenerBindings, _configParams, new ConnectionFrameHandler(_configParams), clock);
    if (!_network.isCommander()
        && _network.gameState.playerInfoByConnectionId(otherPeerId) != null) {
      wrapper.markAsClientToClientConnection();
    }
    return wrapper;
  }

  void tickConnections(double duration, List<int> removals) {
    List<String> closedConnections = [];
    _network.beginStateBundlePass();
    for (String key in List.of(connections.keys)) {
      ConnectionWrapper? connection = connections[key];
      if (connection == null) {
        // Can actually happen! How fun.
        continue;
      }
      if (connection.isClosedConnection()) {
        closedConnections.add(key);
        continue;
      }
      if (!connection.isActiveConnection()) {
        continue;
      }
      _unreachablePeerIds.remove(key);
      connection.tick(duration, removals);
    }
    _network.endStateBundlePass();
    if (closedConnections.length > 0) {
      for (String id in closedConnections) {
        removeClosedConnection(id);
      }
    }
    if (_tombstonedConnections.isNotEmpty) {
      final DateTime now = clock.now();
      for (final String peerId in List.of(_tombstonedConnections.keys)) {
        final entry = _tombstonedConnections[peerId]!;
        if (now.difference(entry.tombstonedAt) >= TOMBSTONE_TTL) {
          log.info("Tombstone expired for $peerId; closing RTCConnection.");
          _evictTombstone(peerId);
        }
      }
    }
  }

  void sendSingleStateUpdate(StateUpdate data,
      {String? dontSendTo = null, String? onlySendTo = null}) {
    GameStateUpdates g = GameStateUpdates();
    g.stateUpdate.add(data);
    sendDataWithKeyFramesToAll(g, dontSendTo:dontSendTo, onlySendTo:onlySendTo);
  }

  void sendDataWithKeyFramesToAll(GameStateUpdates data,
      {String? dontSendTo, String? onlySendTo}) {
    List<String> closedConnections = [];
    for (String key in onlySendTo == null ? List.of(connections.keys) : [onlySendTo]) {
      ConnectionWrapper? connection = connections[key];
      if (connection == null) {
        continue;
      }
      if (dontSendTo != null && dontSendTo == connection.id) {
        continue;
      }
      if (connection.isClosedConnection()) {
        closedConnections.add(key);
        continue;
      }
      if (!connection.isActiveConnection()) {
        continue;
      }
      final GameStateUpdates perPeer = GameStateUpdates()..mergeFromMessage(data);
      perPeer.frame = connection.getCurrentFrame();
      connection.sendData(perPeer);
    }
    if (closedConnections.length > 0) {
      for (String id in closedConnections) {
        removeClosedConnection(id);
      }
    }
  }

  /**
   * See if connection with this ID is healthy.
   */
  void healthCheckConnection(String id) {
    ConnectionWrapper? wrapper = connections[id];
    if (wrapper != null && wrapper.isClosedConnection()) {
      removeClosedConnection(id);
    }
  }

  /**
   * Remove connection with this ID.
   */
  void removeClosedConnection(String id) {
    if (!this.connections.containsKey(id)) {
      return;
    }
    // Replace active connections with a copy excluding `id` up front so any
    // downstream calls (e.g. sendMessage / convertToCommander) can't re-enter
    // removal for `id` or concurrently modify an active map iterator.
    Map<String, ConnectionWrapper> connectionsCopy = new Map.from(this.connections);
    ConnectionWrapper? wrapper = connectionsCopy.remove(id);
    this.connections = connectionsCopy;
    log.info("Removing connection for ${id}");
    _network.clearPendingCommandTransferIfStaleOrDisconnected(id);
    _network.notifyPeerDisconnected(id);
    final String oldCommanderId =
        _network.gameState.gameStateProto.actingCommanderId;
    if (!_network.isCommander() && id == oldCommanderId && oldCommanderId.isNotEmpty) {
      _network.formerCommanderId = oldCommanderId;
      if (wrapper != null && wrapper.twoPeerIceRestartAttempted) {
        _hudMessages.display("Network failure");
      }
    }
    if (_network.isCommander()) {
      if (_network.shouldKeepDisconnectedPlayer(id)) {
        log.info(
            "Keeping $id in GameState while another connected peer still reaches $id");
      } else {
        log.info("Removing GameState for ${id}");
        _network.gameState.removeByConnectionId(_network.world, id);
      }
      _network.pruneUnreachableDisconnectedPlayers();
      // The crucial step of verifying we still have a server.
    } else {
      final bool loaderDone = _network.safeLoaderCompleted();
      String? commanderId = _network.findNewCommander(connectionsCopy);
      if (commanderId != null) {
        // We got elected the new commander, first task is to remove the old.
        if (commanderId == this.id) {
          if (!loaderDone) {
            log.info(
                "Commander $id dropped while ${this.id} is still loading; resetting partial join to search remaining peers.");
            _network.handleCommanderLostWhileJoining(id, connectionsCopy);
          } else {
            log.info("Server ${this.id}: Removing GameState for ${id}");
            PlayerInfoProto? info =
                _network.gameState.removeByConnectionId(_network.world, id);
            _network.convertToCommander(connectionsCopy, info);
            _network.gameState.markAsUrgent();
          }
        } else {
          PlayerInfoProto? info =
              _network.gameState.playerInfoByConnectionId(commanderId);
          // Start treating the other peer as commander.
          _network.gameState.gameStateProto.actingCommanderId = commanderId;
          log.info("Commander is now ${commanderId}");
          if (info != null) {
            _hudMessages.display("Elected new commander ${info.name}");
          }
          sendSingleStateUpdate(StateUpdate()
            ..commanderSwitchFromClosedConnection = commanderId
            ..attachSingleTonUniqueDataReceipt());
        }
        // Only search for a replacement commander if the game hasn't already ended;
        // REJECT_ENDED closes the commander link after attaching the winner state.
      } else if (!loaderDone &&
          id == oldCommanderId &&
          !_network.gameState.hasWinner()) {
        log.info(
            "Commander $id dropped before ${this.id} finished joining; searching remaining peers for new commander.");
        _network.handleCommanderLostWhileJoining(id, connectionsCopy);
      } else {
        log.info("Not switching commander after dropping ${id}");
      }
    }
    // Reconnect peer to server to allow receiving connections yet again.
    if (!connectedToServer()) {
      reconnect();
    }
    // Connection never opened — mark peer unreachable so we don't retry it.
    final String closeContext =
        "ice=${wrapper?.iceConnectionState ?? 'unknown'}|turn=${wrapper?.usesTurn ?? false}";
    if (wrapper != null && !wrapper.wasOpen()) {
      _unreachablePeerIds.add(id);
      _closedConnectionPeers.add(id);
      _gaReporter.reportEvent("closed_never_open", "Connection", 1, closeContext);
    } else {
      _closedConnectionPeers.add(id);
      _gaReporter.reportEvent("closed_after_open", "Connection", 1, closeContext);
    }
    if (wrapper != null && !wrapper.wasOpen() && wrapper.awaitingRemoteAnswer) {
      _evictTombstone(id);
      _tombstonedConnections[id] =
          (wrapper: wrapper, tombstonedAt: clock.now());
      log.info("Tombstoned connection to $id awaiting late ANSWER.");
      return;
    }
    // Close the underlying WebRTC connection.
    try {
      wrapper?.rtcConnection()?.close();
    } catch (e, _) {
      log.warning("Failed to close RTCConnection ${e}");
    }
  }

  /**
   * Return true if we have tried all possible ways of getting a connection
   * and should retort to being server ourselves.
   */
  bool connectionsExhausted() {
    if (_activeIds == null) {
      return false;
    }
    return _closedConnectionPeers.containsAll(_activeIds!);
  }

  bool noMoreConnectionsAvailable() {
    if (_activeIds == null) {
      return false;
    }
    return !hasUnprobedPeers();
  }

  /**
   * See if we've received a list of active peers.
   */
  bool hasReceivedActiveIds() {
    return _activeIds != null;
  }

  /**
   * Callback for receiving a message from signaling server.
   */
  void handleServerMessageForTest(Map<String, String> json) =>
      _onServerMessage(json);

  _onServerMessage(Map<String, String> json, {WebRtcDanceProto? explicitPayload = null}) {
    WebRtcNegotiationProto_Type? type = WebRtcNegotiationProto_Type.valueOf(int.parse(json['type']!));
    log.info("Got ServerChannel type ${type} data ${json}");
    if (type == null) {
      throw ArgumentError("Received message of unknown type ${json['type']}");
    }
    String? payload = json['payload'];
    String? src = json['src'];
    String? dst = json['dst'];

    WebRtcDanceProto? proto = explicitPayload;
    if (proto == null && payload != null) {
      proto = WebRtcDanceProto.fromBuffer(base64Decode(payload));
    }

    if (src == null || dst == null || proto == null) {
      log.severe("Received malformed message of type $type, missing src or dst");
      return;
    }

    switch (type) {
      case WebRtcNegotiationProto_Type.OFFER:
        ConnectionWrapper? connection = connections[src];
        bool acceptOffer = connection == null;
        if (connection != null) {
          if (!connection.wasOpen() &&
              !connection.isActiveConnection() &&
              this.id != null &&
              this.id!.compareTo(src) > 0) {
            // Simultaneous offer collision (glare): polite peer (larger ID)
            // yields and replaces its unopened outbound connection with the
            // incoming offer.
            log.info(
                "Glare tie-break: yielding unopened outbound connection to $src and accepting offer.");
            connections.remove(src);
            connection.closed = true;
            connection.rtcConnection()?.close();
            acceptOffer = true;
          } else if (!connection.wasOpen() && !connection.isActiveConnection()) {
            log.info(
                "Glare tie-break: keeping outbound connection to $src and ignoring incoming offer.");
          } else if (connection.isActiveConnection()) {
            log.info(
                "Ignoring duplicate offer from $src; connection already active.");
          } else {
            log.warning(
                "Received offer from peer that has connection? ${src} Existing connection: ${connection}");
          }
        }
        if (acceptOffer && !_canOpenConnectionFor(src)) {
          log.info(
              "Ignoring offer from $src: at max connections ($MAX_CONNECTIONS).");
          acceptOffer = false;
        }
        if (acceptOffer) {
          log.info("Handling offer from ${src} offer: ${proto.toDebugString()}");
          _evictTombstone(src);
          ConnectionWrapper wrapper = _createWrapper(src);
          wrapper.negotiator.onNegotiationComplete((WebRtcDanceProto proto) {
            wrapper.markSignalingActivity();
            _sendNegotiatorPayload(wrapper.negotiator, proto, WebRtcNegotiationProto_Type.ANSWER);
          });
          wrapper.negotiator.onIceRestartCompleted((WebRtcDanceProto proto) {
            final WebRtcNegotiationProto_Type restartType =
                _network.isCommander()
                    ? WebRtcNegotiationProto_Type.CANDIDATES
                    : WebRtcNegotiationProto_Type.ICE_RESTART_OFFER;
            _sendNegotiatorPayload(wrapper.negotiator, proto, restartType);
          });
          _connectionFactory.createInboundConnection(wrapper, wrapper.negotiator, proto);
          connections[src] = wrapper;
        }
        break;
      case WebRtcNegotiationProto_Type.ANSWER:
        ConnectionWrapper? connection = connections[src];
        if (connection == null) {
          final entry = _tombstonedConnections[src];
          if (entry != null) {
            if (clock.now().difference(entry.tombstonedAt) < TOMBSTONE_TTL) {
              _tombstonedConnections.remove(src);
              connection = entry.wrapper;
              connections[src] = connection;
              _unreachablePeerIds.remove(src);
              _closedConnectionPeers.remove(src);
              connection.markSignalingActivity();
              log.info("Resurfaced tombstoned connection to '$src' on late ANSWER.");
            } else {
              _evictTombstone(src);
            }
          }
        }
        if (connection == null) {
          log.warning("Received answer from unknown connection '$src'! Connections: ${connections.keys}");
        } else {
          log.info("Handling answer from ${src} offer: ${proto.toDebugString()}");
          connection.markRemoteAnswerReceived();
          _connectionFactory.handleGotAnswer(connection.rtcConnection(), proto);
        }
        break;
      case WebRtcNegotiationProto_Type.ICE_RESTART_OFFER:
        ConnectionWrapper? connection = connections[src];
        if (connection == null) {
          log.warning("Received ICE restart offer from unknown connection '$src'! Connections: ${connections.keys}");
          return;
        }
        connection.markSignalingActivity();
        connection.handleIceRestartOffer(proto, (WebRtcDanceProto answer) {
          _sendNegotiatorPayload(
              connection.negotiator, answer, WebRtcNegotiationProto_Type.ICE_RESTART_ANSWER);
        });
        break;
      case WebRtcNegotiationProto_Type.ICE_RESTART_ANSWER:
        ConnectionWrapper? connection = connections[src];
        if (connection == null) {
          log.warning("Received ICE restart answer from unknown connection '$src'! Connections: ${connections.keys}");
          return;
        }
        connection.markSignalingActivity();
        connection.handleIceRestartAnswer(proto);
        break;
      case WebRtcNegotiationProto_Type.CANDIDATES:
        ConnectionWrapper? connection = connections[src];
        if (connection == null) {
          log.warning("Received candidates from unknown connection '$src'! Connections: ${connections.keys}");
          return;
        }
        connection.markSignalingActivity();
        for (String candidate in proto.candidates) {
          RTCIceCandidateInit init = new RTCIceCandidateInit(candidate:candidate, sdpMLineIndex:0);
          connection.rtcConnection()?.addIceCandidate(init);
        }
        break;
      default:
        log.severe("Unhandled message ${json}");
        break;
    }
  }

  getLastError() => this._error;
  getId() => this.id;

  bool connectedToServer() {
    return _connectedToServer && id != null;
  }
}
