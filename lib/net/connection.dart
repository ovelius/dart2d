import 'dart:convert';
import 'dart:js_interop';

import 'package:dart2d/net/negotiator.dart';
import 'package:dart2d/net/net.dart';
import 'package:fixnum/fixnum.dart';
import 'dart:typed_data';
import 'package:clock/clock.dart';

import 'package:dart2d/net/state_updates.pb.dart';
import 'package:dart2d/util/util.dart';
import 'package:logging/logging.dart' show Logger, Level;
import 'package:web/web.dart';
import 'dart:math';
import 'dart:core';


List<RTCIceServer> getTurnIceServers() => [
      RTCIceServer(urls: 'stun:turn.goog'.toJS),
      // These are free tier credentials from https://www.expressturn.com/#dashboard
      // anyone can sign up an get these, don't bother to steal them.
      RTCIceServer(
          urls: "turn:free.expressturn.com".toJS,
          username: "efT66RHD29KTGKVBBS",
          credential: "up2bRVNNAV1euOlX"),
      // TCP TURN fallback for networks where UDP is blocked.
      RTCIceServer(
          urls: "turn:free.expressturn.com?transport=tcp".toJS,
          username: "efT66RHD29KTGKVBBS",
          credential: "up2bRVNNAV1euOlX"),
    ];

RTCConfiguration getRtcConfigurationWithTurn({bool relayOnly = false}) {
  return relayOnly
      ? RTCConfiguration(
          iceServers: getTurnIceServers().toJS,
          iceTransportPolicy: 'relay')
      : RTCConfiguration(iceServers: getTurnIceServers().toJS);
}

class ConnectionWrapper {
  // If no frame acks/updates are received within this duration, consider the
  // connection stalled (freezes client simulation until caught up).
  static const double PROBLEMATIC_LAG_SECONDS = 1.5;
  static bool THROW_SEND_ERRORS_FOR_TEST = false;
  final Logger log = new Logger('Connection');
  // Close connection due to inactivity (6x problematic lag = 9s, leaving room for ICE restart).
  static final Duration LAST_RECEIVE_DATA_CLOSE_DURATION =
      Duration(milliseconds: (PROBLEMATIC_LAG_SECONDS * 6 * 1000).round());
  static const Duration KEEP_ALIVE_DURATION = Duration(seconds: 2);
  // Require continuous send failures for at least this duration before dropping.
  static const Duration SEND_FAILURE_CLOSE_DURATION = Duration(seconds: 2);
  static const int COLLECT_STATS_EVERY_N_FRAMES = 50;

  Network _network;
  ConfigParams _configParams;
  HudMessages _hudMessages;
  LeakyBucket? _ingressLimit = null;
  LeakyBucket? _egressLimit = null;
  PacketListenerBindings _packetListenerBindings;
  final String id;
  RTCDataChannel? _dataChannel;
  RTCPeerConnection? _rtcConnection;
  int _sendFailures = 0;
  DateTime? _firstSendFailureTime = null;
  double _sendFailureTickSeconds = 0.0;
  // True if connection was successfully opened.
  bool _opened = false;
  bool closed = false;
  bool _usesTurn = false;
  bool _isOfferer = false;
  String _iceConnectionState = 'new';

  bool get isOfferer => _isOfferer;
  bool get forceTurnRelayOnly => _configParams.getBool(ConfigParam.TURN_RELAY_ONLY);
  bool get usesTurn => _usesTurn || forceTurnRelayOnly;
  String get iceConnectionState => _iceConnectionState;

  /// Returns true when WebRTC ICE is in a connected state (`connected` or `completed`).
  bool get webRtcConnected =>
      _iceConnectionState == 'connected' || _iceConnectionState == 'completed';

  void markAsOfferer() {
    _isOfferer = true;
  }

  void setIceConnectionState(String state) {
    final bool wasConnected = webRtcConnected;
    if (_iceConnectionState != state) {
      log.info(
          "ICE state for $id: $_iceConnectionState -> $state (usesTurn=$_usesTurn, relay=${negotiator.turnCandidateGathered})");
    }
    _iceConnectionState = state;
    if (!wasConnected &&
        webRtcConnected &&
        (_iceRestartVisualStep > 0 ||
            _network.hasNetworkProblem() ||
            isProblematicFramesBehind())) {
      setIceRestartVisualStep(3);
      _iceConnectedFlareAt = _clock.now();
    }
  }

  bool _initialPingSent = false;
  bool _initialPongReceived = false;

  bool _handshakeReceived = false;
  bool _twoPeerIceRestartAttempted = false;
  int _iceRestartVisualStep = 0;
  DateTime? _iceRestartStepChangedAt;
  DateTime? _iceConnectedFlareAt;
  static const double ICE_SEALED_FLARE_SECONDS = 0.30;
  bool get twoPeerIceRestartAttempted => _twoPeerIceRestartAttempted;
  int get iceRestartVisualStep => _iceRestartVisualStep;
  double get iceRestartStepElapsedSeconds => _iceRestartStepChangedAt == null
      ? 1.0
      : _clock.now().difference(_iceRestartStepChangedAt!).inMilliseconds /
          1000.0;
  double? get iceConnectedFlareElapsedSeconds => _iceConnectedFlareAt == null
      ? null
      : _clock.now().difference(_iceConnectedFlareAt!).inMilliseconds / 1000.0;
  bool get hasActiveIceSealedFlare {
    final double? elapsed = iceConnectedFlareElapsedSeconds;
    return elapsed != null && elapsed >= 0.0 && elapsed < ICE_SEALED_FLARE_SECONDS;
  }
  void setIceRestartVisualStep(int step) {
    final int clamped = step.clamp(0, 3);
    // Keep completed steps locked in place until recovery resets to 0.
    if (clamped > 0 && clamped <= _iceRestartVisualStep) {
      return;
    }
    if (_iceRestartVisualStep != clamped) {
      _iceRestartVisualStep = clamped;
      _iceRestartStepChangedAt = clamped > 0 ? _clock.now() : null;
      if (clamped == 0) {
        _iceConnectedFlareAt = null;
      }
    }
  }
  void markTwoPeerIceRestartAttempted() {
    _twoPeerIceRestartAttempted = true;
  }

  void resetIceRestartState() {
    _twoPeerIceRestartAttempted = false;
    setIceRestartVisualStep(0);
  }

  /// Bumps receive and open-attempt timestamps when signaling messages arrive
  /// or are sent so active negotiation does not hit open or receive timeouts.
  void markSignalingActivity() {
    final DateTime now = _clock.now();
    _lastDataReceiveTime = now;
    _connectionStats.lastReceiveTime = now;
    _connectionStats.gotSignalingMessage();
  }

  // Keeping track of remote side frames, latest frame we've seen.
  int lastSeenRemoteFrame = 0;
  late DateTime _lastDataReceiveTime;
  int? _lastSeenKeyFrame = null;

  // The last frame the other side said we sent.
  int lastSentFrame = 0;
  late DateTime lastSentFrameTime;

  int lastDeliveredFrame = 0;

  late ConnectionStats _connectionStats;
  late ReliableHelper _reliableHelper;
  ConnectionFrameHandler _connectionFrameHandler;
  Clock _clock;
  late Negotiator _negotiator;
  Negotiator get negotiator => _negotiator;

  ConnectionWrapper(this._network, this._hudMessages, this.id,
      this._packetListenerBindings, this._configParams,
      this._connectionFrameHandler, this._clock) {
    lastSentFrameTime = _clock.now();
    _lastDataReceiveTime = _clock.now();
    _connectionStats = new ConnectionStats(this._clock);
    _reliableHelper = new ReliableHelper(_packetListenerBindings, this._clock);
    // Start the connection timer.
    if (_configParams.getInt(ConfigParam.INGRESS_BANDWIDTH) > 0) {
      _ingressLimit = new LeakyBucket(
          _configParams.getInt(ConfigParam.INGRESS_BANDWIDTH));
      log.info("Limit ingress bandwidth to ${_configParams.getInt(ConfigParam.INGRESS_BANDWIDTH)  / 1000 } ~kB/s");
    }
    if (_configParams.getInt(ConfigParam.EGRESS_BANDWIDTH) > 0) {
      _egressLimit = new LeakyBucket(
          _configParams.getInt(ConfigParam.EGRESS_BANDWIDTH));
      log.info("Limit egress bandwidth to ${_configParams.getInt(ConfigParam.EGRESS_BANDWIDTH)  / 1000 } ~kB/s");
    }
    log.fine("Created connection to $id");
    _negotiator = Negotiator(this._network.getPeer().id!, this.id);
  }

  int currentKeyFrame() => _connectionFrameHandler.currentKeyFrame();

  int recipientFramesBehind() => (_connectionFrameHandler.currentFrame() - lastDeliveredFrame);
  int frameLagMillis() =>
      ((recipientFramesBehind() * 1000) /
              _connectionFrameHandler.currentFrameRate())
          .round();
  int problematicFramesBehindThreshold() =>
      max(1, (_connectionFrameHandler.currentFrameRate() * PROBLEMATIC_LAG_SECONDS).round());
  int twoPeerIceRestartThreshold() => problematicFramesBehindThreshold() * 2;
  bool isProblematicFramesBehind() =>
      recipientFramesBehind() >= problematicFramesBehindThreshold();

  bool hasReceivedFirstKeyFrame() {
    // The server does not need to wait for keyframes.
    return _lastSeenKeyFrame != null || _network.isCommander();
  }

  bool _remoteAnswerReceived = false;

  void markRemoteAnswerReceived() {
    _remoteAnswerReceived = true;
  }

  /// True for an outbound offer that has not yet been closed or opened and
  /// still has no remote SDP answer (eligible for tombstoning on open timeout).
  bool get awaitingRemoteAnswer =>
      _isOfferer && !closed && !_opened && !_remoteAnswerReceived;

  void close(String reason, {bool sendGoodbye = true, bool silentHud = false}) {
    final bool wasClosed = closed;
    closed = true;
    if (!wasClosed) {
      if (sendGoodbye) {
        _sendGoodbyePacket(reason);
      }
      if (!silentHud) {
        final PlayerInfoProto? activeInfo =
            _network.getGameState().playerInfoByConnectionId(id);
        final PlayerInfoProto? removedInfo =
            _network.getGameState().getRemovedPlayerInfo(id);
        if (activeInfo == null &&
            removedInfo != null &&
            removedInfo.name.isNotEmpty) {
          _hudMessages.display("${removedInfo.name} disconnected");
        } else if (activeInfo == null) {
          _hudMessages.display("Connection to ${id} closed: $reason");
        }
      }
    }
    log.info("Closed connection to ${id} reason: ${reason}");
    _rtcConnection?.close();
  }

  String? _playerNameForConnection() {
    final PlayerInfoProto? info =
        _network.getGameState().playerInfoByConnectionId(id) ??
            _network.getGameState().getRemovedPlayerInfo(id);
    if (info != null && info.name.isNotEmpty) {
      return info.name;
    }
    return null;
  }

  void _sendGoodbyePacket(String reason) {
    if (_dataChannel == null) {
      return;
    }
    try {
      final GameStateUpdates goodbyeUpdate = GameStateUpdates()
        ..frame = _connectionFrameHandler.currentFrame()
        ..lastFrameSeen = lastSeenRemoteFrame
        ..stateUpdate.add(StateUpdate()..goodbye = reason);
      final Uint8List dataBytes = goodbyeUpdate.writeToBuffer();
      _dataChannel?.send(dataBytes.toJS);
    } catch (e) {
      // Best-effort only: data channel may already be closed or unhealthy.
      log.fine("Could not send goodbye to $id: $e");
    }
  }

  void _handleGoodbye(String reason) {
    log.info("Received goodbye from $id (reason: $reason)");
    final String? playerName = _playerNameForConnection();
    if (playerName != null) {
      _hudMessages.display("$playerName disconnected");
      close("Remote goodbye: $reason", sendGoodbye: false, silentHud: true);
    } else {
      close("Remote closed: $reason", sendGoodbye: false);
    }
  }

  void open() {
    if (rtcConnection() == null) {
      throw "Can't open connection if null";
    }
    if (!_opened) {
      // Set the connection to current keyframe.
      // A faulty connection will be dropped quite fast if it lags behind in keyframes.
      _opened = true;
      _lastDataReceiveTime = _clock.now();
      _connectionStats.open();
    }
  }

  void connectToGame(String playerName, int playerImageId) {
    // Send out local data hello. We don't do this as part of the intial handshake but over
    // the actual connection.
    ClientPlayerSpec spec = ClientPlayerSpec()
     ..name = playerName
     ..playerImageId = playerImageId;
    StateUpdate update = StateUpdate()
      ..clientPlayerSpec = spec
      ..attachUniqueDataReceipt(this);

    sendSingleUpdate(update);
  }

  /**
   * Send command to enter game.
   */
  void sendClientEnter() {
    StateUpdate update = StateUpdate()
      ..clientEnter = true
      ..attachUniqueDataReceipt(this);
    sendSingleUpdate(update);
  }

  /**
    * Send command to enter game.
    */
  void sendCommandTransfer() {
    StateUpdate update = StateUpdate()
      ..transferCommand = true
      ..attachUniqueDataReceipt(this);
    sendSingleUpdate(update);
  }

  void collectRtcStats() {
    _network.connectionFactory.getStats(rtcConnection()).then((String statsJson) {
      Map<String, dynamic> stats = new Map.from(jsonDecode(statsJson));
      // {bytesReceived: 1303458, bytesSent: 426002, currentRoundTripTime: 0, packetsReceived: 3014, packetsSent: 2800}
      final num? rtt = stats["currentRoundTripTime"] as num?;
      if (rtt != null) {
        sampleLatency(Duration(milliseconds: (1000.0 * rtt).toInt()));
      }
      _connectionStats.localCandidateType =
          (stats["localCandidateType"] as String?) ?? '';
      _connectionStats.remoteCandidateType =
          (stats["remoteCandidateType"] as String?) ?? '';
    });
  }

  /**
   * Send ping message with metadata about the connection.
   */
  void sendPing([bool gameStatePing = false]) {
    if (gameStatePing) {
      _initialPingSent = true;
      _initialPongReceived = false;
    }
    StateUpdate update = StateUpdate()
      ..ping = Int64(_clock.now().millisecondsSinceEpoch);
    sendSingleUpdate(update);
  }

  bool lastReceiveActivityOlderThan(int millis) {
    return _connectionStats.lastReceiveTime.millisecondsSinceEpoch < millis;
  }

  bool lastSendActivityOlderThan(int millis) {
    return _connectionStats.lastSendTime.millisecondsSinceEpoch < millis;
  }

  bool initialPongReceived() => _initialPongReceived;
  bool initialPingSent() => _initialPingSent;

  void setHandshakeReceived() {
    _handshakeReceived = true;
  }

  void resetHandshakeReceived() {
    _handshakeReceived = false;
  }

  /**
   * Client to Client connection don't need to wait for handshakes or
   * initial keyframes.
   */
  void markAsClientToClientConnection() {
    setHandshakeReceived();
    _lastSeenKeyFrame = 0;
  }

  void error(error) {
    _hudMessages.display("Connection ${id}: ${error} closing!");
    closed = true;
  }

  Random r = new Random();

  void receiveData(rawData) {
    if (closed) {
      return;
    }
    if (_ingressLimit?.removeTokens(rawData.length) == true) {
      log.fine("Dropping due to ingress bandwidth limitation");
      return;
    }
    DateTime now = _clock.now();
    _lastDataReceiveTime = now;
    _connectionStats.lastReceiveTime = now;
    _twoPeerIceRestartAttempted = false;
    // Keep all 3 snakes frozen until the network problem clears and any
    // 300ms "connection sealed" flare finishes.
    if (!isProblematicFramesBehind() &&
        !_network.hasNetworkProblem() &&
        !hasActiveIceSealedFlare) {
      setIceRestartVisualStep(0);
    }
    Uint8List list = rawData.asUint8List();
    _connectionStats.rxBytes += list.length;
    GameStateUpdates dataMap = GameStateUpdates.fromBuffer(list);
    assert(dataMap.hasLastFrameSeen());
    if (Logger.root.isLoggable(Level.FINE)) {
      log.fine("${id} -> ${_network.getPeer().getId()} data ${dataMap.toDebugString()}");
    }
    // Basic check that we're not about to handle old data.
    // This should be 0 or higher or the data is old.
    int frameDeltaFromLastSeen = dataMap.frame - lastSeenRemoteFrame;
    if (dataMap.frame > lastSeenRemoteFrame) {
      lastSeenRemoteFrame = dataMap.frame;
    }

    if (dataMap.lastFrameSeen > lastDeliveredFrame) {
      // How long time passed since we sent the keyframe?
      lastDeliveredFrame = dataMap.lastFrameSeen;
    }

    if (dataMap.hasKeyFrame()) {
      _lastSeenKeyFrame = dataMap.keyFrame;
    }

    // New path.
    for (StateUpdate update in dataMap.stateUpdate) {
      StateUpdate_Update updateType = update.whichUpdate();
      // See if we need to send data receipts next tick.
      _reliableHelper.checkForDataReceipt(update);
      switch (updateType) {
        case StateUpdate_Update.ping:
          StateUpdate pongUpdate = StateUpdate()
            ..pong = update.ping;
          GameStateUpdates updates = GameStateUpdates()
            ..stateUpdate.add(pongUpdate);
          if (_network.isCommander()) {
            updates.stateUpdate.add(StateUpdate()
              ..gameState = _network.gameState.gameStateProto);
          }
          sendData(updates);
          continue;
        case StateUpdate_Update.pong:
          int latencyMillis = now.millisecondsSinceEpoch - update.pong.toInt();
          sampleLatency(new Duration(milliseconds: latencyMillis.toInt()));
            _initialPongReceived = true;
          continue;
        case StateUpdate_Update.ackedDataReceipts:
          _reliableHelper.ackDataReceipt(update.ackedDataReceipts);
          continue;
        case StateUpdate_Update.goodbye:
          _handleGoodbye(update.goodbye);
          return;
        default:
      }
      if (_packetListenerBindings.hasHandler(updateType)) {
        for (dynamic handler in _packetListenerBindings.handlerFor(updateType)) {
          try {
            handler(this, update);
          } catch (e) {
            log.severe("'${this.id}': Error handling type ${updateType} data ${update.toDebugString()}, error: $e");
            if (THROW_SEND_ERRORS_FOR_TEST) {
              throw e;
            }
          }
        }
      } else {
        throw new ArgumentError("No bound network listener for ${updateType} data: ${dataMap.toDebugString()}");
      }
    }

    // Wait for a first keyframe from this connection.
    if (!hasReceivedFirstKeyFrame()) {
      return;
    }
    // Don't continue handling data if handshake is not finished.
    if (!_handshakeReceived) {
      log.fine("not handling data ${dataMap}, handshake not received.");
      if (_network.getGameState().isInGame(_network.peer.id!) &&
          !_network.isCommander()) {
        // Expected for client-to-client mesh links (which never exchange
        // CommanderGameReply) or after commander role transfer while in-game.
        log.info(
            "Connection $id not handshaken while already in gamestate; marking handshake received.");
        _handshakeReceived = true;
      } else {
        return;
      }
    }

    if (!dataMap.hasFrame() || frameDeltaFromLastSeen >= 0) {
      _network.parseBundle(this, dataMap);
    } else {
      // This can happen quite a lot.
      log.fine("Dropping old data ${frameDeltaFromLastSeen} frames behind!");
    }
  }

  void restartIceWithTurn() {
    final RTCPeerConnection? rtc = _rtcConnection;
    if (rtc != null && rtc.signalingState != 'stable') {
      // Avoid glare if a remote offer/answer is already being negotiated.
      log.info(
          "Skipping ICE restart for $id in signalingState=${rtc.signalingState}");
      return;
    }
    markSignalingActivity();
    setIceRestartVisualStep(1);
    negotiator.restartingIce();
    if (rtc != null) {
      rtc.setConfiguration(
          getRtcConfigurationWithTurn(relayOnly: forceTurnRelayOnly));
      // This is a legacy ICE restart flow.
      RTCOfferOptions options = RTCOfferOptions(iceRestart: true);
      rtc.createOffer(options).toDart.then((desc) async {
        if (desc == null || rtc.signalingState != 'stable') {
          log.info(
              "Aborting ICE restart setLocalDescription for $id in signalingState=${rtc.signalingState}");
          return;
        }
        RTCLocalSessionDescriptionInit localInit =
            RTCLocalSessionDescriptionInit();
        localInit.sdp = desc.sdp;
        localInit.type = desc.type;
        await rtc.setLocalDescription(localInit).toDart;
        negotiator.sdpReceived(desc.sdp, desc.type);
      });
    }
    _usesTurn = true;
  }

  /// Applies an incoming ICE restart offer SDP + candidates and produces an answer.
  Future<void> handleIceRestartOffer(
      WebRtcDanceProto proto, void Function(WebRtcDanceProto answer) sendAnswer) async {
    final RTCPeerConnection? rtc = _rtcConnection;
    if (rtc == null) {
      return;
    }
    try {
      if (proto.hasSdp() && proto.hasSdpType()) {
        if (proto.sdpType != 'offer') {
          log.info(
              "Ignoring non-offer ICE restart SDP (${proto.sdpType}) for $id");
          return;
        }
        setIceRestartVisualStep(1);
        if (rtc.signalingState != 'stable') {
          // Roll back our local offer on glare; ignore other non-stable states.
          log.warning(
              "ICE restart offer received for $id in signalingState=${rtc.signalingState}");
          if (rtc.signalingState == 'have-local-offer') {
            await rtc
                .setLocalDescription(
                    RTCLocalSessionDescriptionInit()..type = 'rollback')
                .toDart;
          } else {
            return;
          }
        }
        // Configure TURN on the answerer too so relay (incl. TCP) candidates are gathered.
        rtc.setConfiguration(
            getRtcConfigurationWithTurn(relayOnly: forceTurnRelayOnly));
        _usesTurn = true;
        final RTCSessionDescriptionInit remoteInit =
            RTCSessionDescriptionInit(type: proto.sdpType, sdp: proto.sdp);
        await rtc.setRemoteDescription(remoteInit).toDart;
      }
      for (String candidate in proto.candidates) {
        rtc.addIceCandidate(
            RTCIceCandidateInit(candidate: candidate, sdpMLineIndex: 0));
      }
      if (proto.hasSdp() && proto.hasSdpType()) {
        if (rtc.signalingState != 'have-remote-offer') {
          log.warning(
              "Cannot create ICE restart answer for $id in signalingState=${rtc.signalingState}");
          return;
        }
        final RTCSessionDescriptionInit? desc = await rtc.createAnswer().toDart;
        if (desc != null && rtc.signalingState == 'have-remote-offer') {
          markSignalingActivity();
          setIceRestartVisualStep(2);
          // Capture newly gathered generation-1 candidates before sending the answer.
          negotiator.restartingIce(suppressCallback: true);
          final RTCLocalSessionDescriptionInit localInit =
              RTCLocalSessionDescriptionInit()
                ..sdp = desc.sdp
                ..type = desc.type;
          await rtc.setLocalDescription(localInit).toDart;
          negotiator.sdpReceived(desc.sdp, desc.type);
          // Always wait for new generation-1 candidates (iceGatheringState may still
          // read 'complete' briefly right after setLocalDescription).
          await negotiator.waitForRestartGathering();
          setIceRestartVisualStep(3);
          sendAnswer(negotiator.buildProto());
        }
      }
    } catch (e) {
      log.warning("Failed to handle ICE restart offer for $id: $e");
    }
  }

  bool _applyingIceRestartAnswer = false;

  /// Applies an incoming ICE restart answer SDP + any candidates on the offerer.
  Future<void> handleIceRestartAnswer(WebRtcDanceProto proto) async {
    final RTCPeerConnection? rtc = _rtcConnection;
    if (rtc == null || _applyingIceRestartAnswer) {
      return;
    }
    _applyingIceRestartAnswer = true;
    try {
      if (proto.hasSdp() && proto.hasSdpType()) {
        if (rtc.signalingState != 'have-local-offer') {
          log.info(
              "Ignoring ICE restart answer for $id in signalingState=${rtc.signalingState}");
          return;
        }
        setIceRestartVisualStep(3);
        final RTCSessionDescriptionInit remoteInit =
            RTCSessionDescriptionInit(type: proto.sdpType, sdp: proto.sdp);
        await rtc.setRemoteDescription(remoteInit).toDart;
      }
      for (String candidate in proto.candidates) {
        rtc.addIceCandidate(
            RTCIceCandidateInit(candidate: candidate, sdpMLineIndex: 0));
      }
    } catch (e) {
      log.warning("Failed to apply ICE restart answer for $id: $e");
    } finally {
      _applyingIceRestartAnswer = false;
    }
  }

  void checkIfShouldClose(int keyFrame) {
    if (!_opened) {
      return;
    }
    if (lastDataReceived() > LAST_RECEIVE_DATA_CLOSE_DURATION) {
      log.warning(
          "Connection to $id closed due to inactivity, last active ${lastDataReceived()} dropping");
      close("Not responding");
      return;
    }
  }

  int getCurrentFrame() => _connectionFrameHandler.currentFrame();

  /**
   * Advance connection time. Maybe send data. Maybe send keyframe.
   */
  void tick(double duration, List<int> removals) {
    if (_firstSendFailureTime != null) {
      _sendFailureTickSeconds += duration;
    }
    // Tickle connection with some data in case it's about to go cold.
    if (_opened && lastDataReceived() > KEEP_ALIVE_DURATION) {
      sendPing();
    }

    if (!_connectionFrameHandler.tick(duration) && removals.isEmpty) {
      // Don't send any data this tick....no updates to provide!
      return;
    }
    GameStateUpdates data = GameStateUpdates()
      ..frame = _connectionFrameHandler.currentFrame();
    _reliableHelper.addDataReceipts(data);


    for (int remove in removals) {
      data.stateUpdate.add(StateUpdate()
        ..dataReceipt = uniqueDataReceiptString("removal_$remove")
        ..spriteRemoval = remove);
    }

    
    if (_connectionFrameHandler.keyFrame()) {
      _network.stateBundle(true, data, recipientId: id);
      data.keyFrame = _connectionFrameHandler.currentKeyFrame();
      // Maybe adjust connection framerate via PerformanceGovernor (visuals drop
      // first; network FPS only steps down once visual quality has stepped down).
      PlayerInfoProto? info = _network.getGameState().playerInfoByConnectionId(id);
      if (info != null) {
        final double governedPeerFps = _network.governedRemoteFpsForNetwork(
          id,
          info.fps,
          KEY_FRAME_DEFAULT,
        );
        final double governedSelfFps = _network.governedSelfFpsForNetwork();
        if (governedPeerFps > 0.0 && governedSelfFps > 0.0) {
          _connectionFrameHandler.reportFrameRates(
              governedPeerFps, governedSelfFps);
        }
      }
    } else {
      // Send regular data.
      _network.stateBundle(false, data, recipientId: id);
    }

    if (!_handshakeReceived && !_connectionFrameHandler.keyFrame()) {
      // Don't send delta updates if not a valid game connection.
      return;
    }
    sendData(data);
  }

  void sendSingleUpdate(StateUpdate singleUpdate) {
    assert(singleUpdate.whichUpdate() != StateUpdate_Update.notSet);
    GameStateUpdates g = GameStateUpdates();
    g.stateUpdate.add(singleUpdate);
    sendData(g);
  }

  void sendData(GameStateUpdates data) {
    if (_reliableHelper.reliableBufferOverFlow()) {
      log.warning(
          "Connection to $id too many reliable packets behind ${_reliableHelper.reliableDataBuffer.length}, dropping!");
      close("Reliable overflow");
      return;
    }
    if (_opened && _connectionStats.ReceiveTimeout()) {
      log.warning(
          "Connection to $id not responsive, dropping!");
      close("Not responding receive timeout");
      return;
    }

    DateTime now = _clock.now();
    if (data.frame > lastSentFrame) {
      lastSentFrame = data.frame;
      lastSentFrameTime = now;
    }
    _connectionStats.lastSendTime = now;
    final Duration resendCooldown =
        ReliableHelper.effectiveResendCooldown(_connectionStats.latency);

    data.lastFrameSeen = lastSeenRemoteFrame;
    if (data.hasKeyFrame()) {
      // Check how many keyframes the remote peer is currenlty behind.
      // We might decide to close the connection because of this.
      checkIfShouldClose(data.keyFrame);
    }
    // Resend any unacked reliable updates that are due via fast retransmit or keyframe,
    // then store newly sent reliable updates with their sentFrame and timestamp.
    _reliableHelper.alsoSendWithStoredData(
      data,
      lastDeliveredFrame: lastDeliveredFrame,
      resendCooldown: resendCooldown,
      now: now,
    );
    _reliableHelper.storeAwayReliableData(data, now: now);
    _maybeCollectRtcStats(data);
    Uint8List dataBytes = data.writeToBuffer();

    if (_egressLimit?.removeTokens(dataBytes.length) == true) {
      log.fine("Dropping due to egress bandwith limitation");
      return;
    }
    _connectionStats.txBytes += dataBytes.length;

    try {
      if (Logger.root.isLoggable(Level.FINE)) {
        log.fine("${id} -> ${_network.getPeer().getId()} data ${data}");
      }
      _dataChannel?.send(dataBytes.toJS);
      _sendFailures = 0;
      _firstSendFailureTime = null;
      _sendFailureTickSeconds = 0.0;
    } catch (e) {
      if (THROW_SEND_ERRORS_FOR_TEST) {
        log.severe("Error sending ${data}!");
        throw e;
      }
      _sendFailures++;
      _firstSendFailureTime ??= now;
      final Duration wallFailureDuration = now.difference(_firstSendFailureTime!);
      final Duration tickFailureDuration =
          Duration(milliseconds: (_sendFailureTickSeconds * 1000).round());
      final Duration failureDuration = wallFailureDuration > tickFailureDuration
          ? wallFailureDuration
          : tickFailureDuration;
      if (_sendFailures > 2 && failureDuration >= SEND_FAILURE_CLOSE_DURATION) {
        log.severe(
            "Failed to send to $id for ${failureDuration.inMilliseconds}ms ($_sendFailures failures): $e, closing connection");
        close("Failed to send data");
      } else if (_sendFailures == 1) {
        log.warning("Transient send failure to $id: $e");
      }
    }
  }

  void _maybeCollectRtcStats(GameStateUpdates data) {
    if (!isActiveConnection()) {
      return;
    }
    if (data.frame <= 0 ||
        (data.frame != 1 && data.frame % COLLECT_STATS_EVERY_N_FRAMES != 0)) {
      return;
    }
    collectRtcStats();
  }

  void readyDataChannel(RTCDataChannel dataChannel) {
    _dataChannel = dataChannel;
  }

  bool hasReadyDataChannel() => _dataChannel != null;

  void setRtcConnection(RTCPeerConnection rtcConnection) {
    _rtcConnection = rtcConnection;
  }

  Duration lastDataReceived() {
    return Duration(milliseconds: _clock
        .now()
        .millisecondsSinceEpoch - _lastDataReceiveTime.millisecondsSinceEpoch);
  }

  bool isActiveConnection() {
    return _opened && !closed && _dataChannel != null && _rtcConnection != null;
  }

  bool hasSendFailures() => _sendFailures > 0;

  bool wasOpen() => _opened;

  bool isClosedConnection() {
    if (closed) {
      return true;
    }
    // Timed out waiting to become open.
    if (!_opened) {
      if (_connectionStats.OpenTimeout(
          usesTurn: usesTurn,
          turnCandidateGathered: negotiator.turnCandidateGathered)) {
        return true;
        // Try to save ourselves with TURN.
      } else if (_isOfferer &&
          _connectionStats.isIceRestartTime() &&
          !usesTurn &&
          _rtcConnection?.remoteDescription != null) {
        // Only the offerer triggers TURN ICE restart to avoid glare and redundant relays.
        // TODO: Consider enabling TURN ICE restart on both ends in the future.
        restartIceWithTurn();
      }
      return false;
    }
    if (_dataChannel == null &&
        _connectionStats.OpenTimeout(
            usesTurn: usesTurn,
            turnCandidateGathered: negotiator.turnCandidateGathered)) {
      return true;
    }

    return _connectionStats.ReceiveTimeout();
  }

  bool isValidGameConnection() {
    return !isClosedConnection() && this._handshakeReceived;
  }

  // EMA smoothing factor for RTT samples (collected ~every 50 frames / 2.5-5s
  // via WebRTC stats, plus occasional pongs). Alpha=0.25 gives a ~4-sample
  // time constant (~10-20s): damps single-sample jitter spikes to 25% so
  // projectile fast-forwarding stays stable, while still adapting within
  // a few samples after a real route change (e.g., ICE restart / TURN switch).
  static const double LATENCY_EMA_ALPHA = 0.25;
  // Faster recovery when a fresh RTT sample is lower than the current EMA so
  // signal bars and fast-forward recover promptly after a spike or ICE restart,
  // while upward spikes remain damped at LATENCY_EMA_ALPHA.
  static const double LATENCY_RECOVERY_ALPHA = 0.55;
  bool _hasLatencySample = false;
  double _emaLatencyMillis = 0.0;

  void sampleLatency(Duration latency) {
    if (latency.inMilliseconds < 0) {
      log.warning("None positive latency of $latency ignored");
      return;
    }
    if (!_hasLatencySample) {
      _hasLatencySample = true;
      _emaLatencyMillis = latency.inMilliseconds.toDouble();
    } else {
      final double sampleMs = latency.inMilliseconds.toDouble();
      final double alpha = sampleMs < _emaLatencyMillis
          ? LATENCY_RECOVERY_ALPHA
          : LATENCY_EMA_ALPHA;
      _emaLatencyMillis = _emaLatencyMillis * (1.0 - alpha) + sampleMs * alpha;
    }
    this._connectionStats.latency =
        Duration(milliseconds: _emaLatencyMillis.round());
  }

  bool get hasLatencySample => _hasLatencySample;

  Duration expectedLatency() => _connectionStats.latency;
  Duration oneWayDelay() => _hasLatencySample
      ? Duration(milliseconds: (_emaLatencyMillis * 0.5).round())
      : Duration.zero;
  String get localCandidateType => _connectionStats.localCandidateType;
  String get remoteCandidateType => _connectionStats.remoteCandidateType;
  /// Returns true if either leg uses a TURN relay candidate.
  /// See WebRTC Stats spec:
  /// https://www.w3.org/TR/webrtc-stats/#dom-rtcicecandidatetype-relay
  bool get isTurnConnection =>
      localCandidateType == 'relay' || remoteCandidateType == 'relay';

  ReliableHelper reliableHelper() => _reliableHelper;

  RTCPeerConnection? rtcConnection() => _rtcConnection;

  int currentFrameRate() => _connectionFrameHandler.currentFrameRate();

  toString() => "Connection to ${id} FR:${_connectionFrameHandler.currentFrameRate()} ms:${expectedLatency().inMilliseconds} cand:${localCandidateType}/${remoteCandidateType} GC: ${isValidGameConnection()} pi/Po ${_initialPingSent}/${_initialPongReceived}";

  String stats() => _connectionStats.stats();

  String frameStats() => "Frames S/D: ${_connectionFrameHandler.currentFrame()}/${lastDeliveredFrame} R: ${lastSeenRemoteFrame}";

  int uniqueDataReceiptString(String key) {
    return "${key}_$id".hashCode;
  }

  void resetInitialPingForCommanderSearch() {
    _initialPingSent = false;
    _initialPongReceived = false;
  }
}
