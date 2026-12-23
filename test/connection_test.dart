import 'dart:js_interop';

import 'package:clock/clock.dart';
import 'package:dart2d/net/state_updates.pb.dart';
import 'package:test/test.dart';
import 'package:web/web.dart';
import 'lib/test_factories.dart';
import 'lib/test_lib.dart';
import 'package:fixnum/fixnum.dart';
import 'package:dart2d/net/net.dart';
import 'package:dart2d/util/util.dart';
import 'package:mockito/mockito.dart';
import 'lib/test_mocks.mocks.dart';

class FakeClock extends Clock {
  DateTime testTime = DateTime.now();
  DateTime now() {
    return testTime;
  }
}

void main() {
  late MockNetwork mockNetwork;
  late ConfigParams testConfigParams;
  late MockHudMessages mockHudMessages;
  late PacketListenerBindings packetListenerBindings;
  late ConnectionWrapper connection;
  late TestConnection testConnection;
  late FakeClock fakeClock;


  setUp(() {
    logOutputForTest();
    fakeClock = FakeClock();
    mockNetwork = new MockNetwork();
    MockPeerWrapper mockPeerWrapper = MockPeerWrapper();
    MockGameState mockGameState = MockGameState();
    when(mockNetwork.getGameState()).thenReturn(mockGameState);
    when(mockPeerWrapper.id).thenReturn("b");
    when(mockNetwork.getPeer()).thenReturn(mockPeerWrapper);
    when(mockNetwork.isCommander()).thenReturn(false);
    when(mockNetwork.connectionFactory).thenReturn(TestConnectionFactory());
    mockHudMessages = new MockHudMessages();
    testConfigParams = new ConfigParams({});
    packetListenerBindings = new PacketListenerBindings();
    testConnection = new TestConnection("a", null);
    testConnection.buffer = true;
    connection = new ConnectionWrapper(
        mockNetwork, mockHudMessages, "a", packetListenerBindings,
        testConfigParams, new ConnectionFrameHandler(new ConfigParams({})), fakeClock);

    var jsTestConnection = createJSInteropWrapper<TestConnection>(testConnection) as RTCPeerConnection;
    var jsTestDataChannel = createJSInteropWrapper<TestConnection>(testConnection) as RTCDataChannel;
    connection.setRtcConnection(jsTestConnection);
    connection.readyDataChannel(jsTestDataChannel);
  });

  tearDown(() {
   // assertNoLoggedWarnings();
  });

  test('TestConnectionOpenTimeout', () {
    expect(connection.isActiveConnection(), isFalse);
    fakeClock.testTime = fakeClock.testTime.add(ConnectionStats.OPEN_TIMEOUT);
    fakeClock.testTime = fakeClock.testTime.add(Duration(milliseconds: 1));
    // Now closed since never open.
    expect(connection.isClosedConnection(), isTrue);
  });

  test('TestConnectionActivatesTurn', () {
    testConnection.setFakeRemoteDescription();
    expect(connection.isActiveConnection(), isFalse);
    fakeClock.testTime = fakeClock.testTime.add(ConnectionStats.ICE_RESTART_TIME);
    fakeClock.testTime = fakeClock.testTime.add(Duration(milliseconds: 1));

    // Non-offerer side does not trigger TURN ICE restart.
    expect(connection.isClosedConnection(), isFalse);
    expect(testConnection.setConfigurations, 0);

    // Offerer side activates TURN ICE restart after ICE_RESTART_TIME.
    connection.markAsOfferer();
    expect(connection.isClosedConnection(), isFalse);
    expect(testConnection.setConfigurations, 1);
    expect(testConnection.configuration, isNotNull);
  });

  test('TestCompleteNegotiation',() {
    WebRtcDanceProto? webRtcDanceProto = null;
    connection.negotiator.onNegotiationComplete(
            (WebRtcDanceProto proto) => webRtcDanceProto = proto);
    connection.negotiator.sdpReceived("sdp", "offer");
    connection.negotiator.onIceCandidate("candidate1");
    connection.negotiator.onIceCandidate("candidate2");
    connection.negotiator.onIceCandidate(null);

    expect(webRtcDanceProto, WebRtcDanceProto()
        ..sdp = "sdp"
        ..sdpType = "offer"
        ..candidates.add("candidate1")
        ..candidates.add("candidate2"));
  });

  test('TesRestartIce',() {
    WebRtcDanceProto? webRtcDanceProto = null;
    WebRtcDanceProto? iceRestartProto = null;
    connection.negotiator.onNegotiationComplete(
            (WebRtcDanceProto proto) => webRtcDanceProto = proto);
    connection.negotiator.onIceRestartCompleted((WebRtcDanceProto proto) => iceRestartProto = proto);
    connection.negotiator.sdpReceived("sdp", "offer");
    connection.negotiator.onIceCandidate("candidate1");
    connection.negotiator.onIceCandidate("candidate2");
    connection.negotiator.onIceCandidate(null);

    connection.restartIceWithTurn();
    connection.negotiator.sdpReceived("restart_sdp", "offer");

    expect(testConnection.setConfigurations, 1);

    connection.negotiator.onIceCandidate("candidate3");
    connection.negotiator.onIceCandidate("candidate4");
    connection.negotiator.onIceCandidate(null);

    expect(webRtcDanceProto, WebRtcDanceProto()
      ..sdp = "sdp"
      ..sdpType = "offer"
      ..candidates.add("candidate1")
      ..candidates.add("candidate2"));

    expect(iceRestartProto, WebRtcDanceProto()
      ..sdp = "restart_sdp"
      ..sdpType = "offer"
      ..candidates.add("candidate3")
      ..candidates.add("candidate4"));
  });

  test('TestConnectionMarkedOpenThenClosed', () {
    expect(connection.isActiveConnection(), isFalse);
    connection.open();
    expect(connection.isActiveConnection(), isTrue);
    expect(connection.isClosedConnection(), isFalse);
    connection.close("test!");
    expect(connection.isActiveConnection(), isFalse);
    expect(connection.isClosedConnection(), isTrue);
  });

  test('TestReliableDataSend', () {
    GameStateUpdates data = GameStateUpdates()
        ..lastFrameSeen = 1
        ..stateUpdate.add(StateUpdate()
        ..dataReceipt = 123
        ..userMessage = "t");
    connection.sendData(data);
    expect(
        testConnection.nativeBufferedDataAt(0),
        equals(data));
    expect(
        connection.reliableHelper().reliableDataBuffer,
        equals({
          123: data.stateUpdate[0]
        }));

    GameStateUpdates receipt = GameStateUpdates()
        ..lastFrameSeen = 1
        ..stateUpdate.add(StateUpdate()..ackedDataReceipts = 123);
    connection.receiveData(PacketWrapper(receipt.writeToBuffer()));

    expect(connection.reliableHelper().reliableDataBuffer, equals({}));
  });

  test('TestReliableDataReSend', () {
    StateUpdate reliableUpdate =
        StateUpdate()
            ..dataReceipt = 123
            ..spriteRemoval = 111;

    connection.sendSingleUpdate(reliableUpdate);
    connection.sendData(
      GameStateUpdates()
          ..keyFrame = 2
    );

    // Data got added again.
    expect(
        testConnection.nativeBufferedDataAt(1),
        equals(GameStateUpdates()
          ..lastFrameSeen = 0
          ..keyFrame = 2
          ..stateUpdate.add(reliableUpdate)));

    expect(
        connection.reliableHelper().reliableDataBuffer,
        equals({
          123: reliableUpdate,
        }));

    connection.sendData(GameStateUpdates()
      ..keyFrame = 3);

    // Data got added yet again.
    expect(
        testConnection.nativeBufferedDataAt(2),
        equals(GameStateUpdates()
          ..lastFrameSeen = 0
          ..keyFrame = 3
          ..stateUpdate.add(reliableUpdate)));
  });

  test('TestVerifiesReliableData', () {
    StateUpdate reliableUpdate =
    StateUpdate()
      ..dataReceipt = 123
      ..spriteRemoval = 111;

    connection.sendSingleUpdate(reliableUpdate);
    connection.sendData(
        GameStateUpdates()
          ..keyFrame = 2
    );

    GameStateUpdates ackData = GameStateUpdates()
      ..lastFrameSeen = 1
      ..stateUpdate.add(StateUpdate()..ackedDataReceipts = 123);
    connection.receiveData(PacketWrapper(ackData.writeToBuffer()));

    connection.sendData(
        GameStateUpdates()
          ..keyFrame = 2
    );

    // No resend was performed.
    expect(
        testConnection.nativeBufferedDataAt(2),
        equals(GameStateUpdates()
          ..lastFrameSeen = 0
          ..keyFrame = 2));
  });

  test('TestReliableAckScopedToConnection', () {
    final ConnectionWrapper connectionB = ConnectionWrapper(
      mockNetwork,
      mockHudMessages,
      'b',
      packetListenerBindings,
      testConfigParams,
      ConnectionFrameHandler(testConfigParams),
      fakeClock,
    );
    final TestConnection testConnB = TestConnection('b', connectionB)
      ..buffer = true;
    connectionB.setRtcConnection(
        createJSInteropWrapper<TestConnection>(testConnB) as RTCPeerConnection);
    connectionB.readyDataChannel(
        createJSInteropWrapper<TestConnection>(testConnB) as RTCDataChannel);
    connectionB.open();
    connectionB.setHandshakeReceived();

    // No global ackedDataReceipts handler should be bound (prevents leaks & cross-peer cancels).
    expect(
      packetListenerBindings.hasHandler(StateUpdate_Update.ackedDataReceipts),
      isFalse,
    );

    final StateUpdate sharedUpdate = StateUpdate()
      ..dataReceipt = 999
      ..spriteRemoval = 42;
    connection.sendSingleUpdate(sharedUpdate);
    connectionB.sendSingleUpdate(sharedUpdate);
    expect(connection.reliableHelper().reliableDataBuffer.containsKey(999), isTrue);
    expect(connectionB.reliableHelper().reliableDataBuffer.containsKey(999), isTrue);

    // Only peer A ACKs receipt 999 -> peer B MUST still keep it for resend!
    final GameStateUpdates ackFromA = GameStateUpdates()
      ..lastFrameSeen = 1
      ..stateUpdate.add(StateUpdate()..ackedDataReceipts = 999);
    connection.receiveData(PacketWrapper(ackFromA.writeToBuffer()));

    expect(connection.reliableHelper().reliableDataBuffer.containsKey(999), isFalse);
    expect(connectionB.reliableHelper().reliableDataBuffer.containsKey(999), isTrue);
  });


  test('TestReliableData_addsAck', () {
    StateUpdate reliableUpdate =
        StateUpdate()
          ..dataReceipt = 123
          ..spriteRemoval = 111;

    PacketWrapper p = PacketWrapper((GameStateUpdates()
      ..stateUpdate.add(reliableUpdate)
      ..lastFrameSeen = 10
      ..frame = 2).writeToBuffer());

    packetListenerBindings.bindHandler(StateUpdate_Update.spriteRemoval, (_, StateUpdate update) {});

    connection.receiveData(p);

    connection.tick(KEY_FRAME_DEFAULT / 5, []);

    // Data receipt was added to ticked data.
    expect(
        testConnection.nativeBufferedDataAt(0),
        equals(GameStateUpdates()
          ..stateUpdate.add(StateUpdate()..ackedDataReceipts = 123)
          ..frame = 0
          ..lastFrameSeen = 2
          ..keyFrame = 0));
  });

  test('ReliableDataOutsideGame_IsResent', () {
    StateUpdate reliableUpdate =
        StateUpdate()
          ..dataReceipt = 123
          ..spriteRemoval = 111;
    connection.sendSingleUpdate(reliableUpdate);

    // Not a valid game connection.
    expect(connection.isValidGameConnection(), isFalse);
    expect(testConnection.dataBuffer.length, 1);

    for (int i = 0; i < 20; i++) {
      connection.tick(KEY_FRAME_DEFAULT / 5, []);
      if (testConnection.dataBuffer.length > 1) {
        break;
      }
    }
    expect(testConnection.dataBuffer.length, 2);

    // Data is resent anyway.
    expect(
        testConnection.nativeBufferedDataAt(1),
        equals(GameStateUpdates()
          ..stateUpdate.add(reliableUpdate)
          ..frame = 0
          ..lastFrameSeen = 0
          ..keyFrame = 0));
  });

  test('ReceivesNewFrames_IncrementsFrameCounters', () {
    PacketWrapper p = PacketWrapper((GameStateUpdates()
      ..lastFrameSeen = 10
      ..frame = 2).writeToBuffer());
    connection.receiveData(p);

    expect(connection.lastSeenRemoteFrame, equals(2));
    expect(connection.lastDeliveredFrame, equals(10));
  });

  test('SendPingGetReply_setsLatency', () {
    connection.sendPing();

    Int64 expectedPing = Int64(fakeClock.now().millisecondsSinceEpoch);

    expect(testConnection.nativeBufferedDataAt(0), equals(GameStateUpdates()
      ..lastFrameSeen = 0
      ..stateUpdate.add(StateUpdate()..ping = expectedPing)));

    fakeClock.testTime = DateTime.fromMillisecondsSinceEpoch(
        fakeClock.testTime.millisecondsSinceEpoch + 500);

    PacketWrapper p = PacketWrapper((GameStateUpdates()
      ..lastFrameSeen = 1
      ..frame = 2
      ..stateUpdate.add(StateUpdate()..pong = expectedPing)).writeToBuffer());
    connection.receiveData(p);

    expect(connection.expectedLatency(), Duration(milliseconds: 500));
  });

  test('CollectsRtcStatsWithoutInitialPong', () async {
    expect(connection.initialPongReceived(), isFalse);
    expect(connection.expectedLatency(), equals(ConnectionStats.OPEN_TIMEOUT));

    connection.open();
    connection.sendData(GameStateUpdates()..frame = 1);
    await Future.delayed(Duration.zero);

    // TestConnectionFactory.getStats returns currentRoundTripTime: 0.1 (100ms).
    expect(connection.expectedLatency(), equals(Duration(milliseconds: 100)));
  });

  test('SpriteDataNoKeyFrame_ignoresIt', () {
    SpriteUpdate spriteUpdate = SpriteUpdate()
      ..spriteId = 111;
    PacketWrapper p = PacketWrapper((GameStateUpdates()
       ..spriteUpdates.add(spriteUpdate)
      ..lastFrameSeen = 10
      ..frame = 2).writeToBuffer());
    connection.setHandshakeReceived();
    connection.receiveData(p);

    verifyNever(mockNetwork.parseBundle(any, any));
  });

  test('SpriteDataWithFirstKeyFrame_handlesIt', () {
    SpriteUpdate spriteUpdate = SpriteUpdate()
      ..spriteId = 111;
    GameStateUpdates g = GameStateUpdates()
      ..keyFrame = 1
      ..spriteUpdates.add(spriteUpdate)
      ..lastFrameSeen = 10
      ..frame = 2;
    PacketWrapper p = PacketWrapper(g.writeToBuffer());
    connection.setHandshakeReceived();
    connection.receiveData(p);

    verify(mockNetwork.parseBundle(connection, g));
  });

  test('OldSpriteData_isIgnored', () {
    SpriteUpdate spriteUpdate = SpriteUpdate()
      ..spriteId = 111;
    GameStateUpdates g = GameStateUpdates()
      ..keyFrame = 1
      ..spriteUpdates.add(spriteUpdate)
      ..lastFrameSeen = 10
      ..frame = 2;
    PacketWrapper p = PacketWrapper(g.writeToBuffer());
    connection.setHandshakeReceived();

    connection.receiveData(p);
    g.frame = g.frame - 1;
    connection.receiveData(p);

    // Old data wasn't handled.
    verifyNever(mockNetwork.parseBundle(connection, g));
  });

  test('TicConnection_IncrementsFrameCounters', () {
    connection.setHandshakeReceived();
    connection.tick(0.01, []);

    expect(testConnection.nativeBufferedDataAt(0), equals(GameStateUpdates()
       ..frame = 0
       ..lastFrameSeen = 0
       ..keyFrame = 0));

    connection.tick(KEY_FRAME_DEFAULT + 0.1, []);

    expect(testConnection.dataBuffer.length, 2);
    expect(testConnection.nativeBufferedDataAt(1), equals(GameStateUpdates()
      ..frame = 1
      ..lastFrameSeen = 0
      ..keyFrame = 1));
    expect(connection.lastSentFrameTime, equals(fakeClock.testTime));
  });

  test('TickConnection_sendsPingDueToInactivity', () {
    connection.open();
    // Long time ago!
    fakeClock.testTime = DateTime.fromMillisecondsSinceEpoch(fakeClock.testTime.millisecondsSinceEpoch +
        ConnectionWrapper.KEEP_ALIVE_DURATION.inMilliseconds + 1);
    connection.tick(0.1, []);

    Int64 time = Int64(fakeClock.now().millisecondsSinceEpoch);
    expect(testConnection.nativeBufferedDataAt(0), equals(GameStateUpdates()
      ..lastFrameSeen = 0
      ..stateUpdate.add(StateUpdate()..ping = time)));

  });

  test('TickConnection_incrementsFrameCount', () {
    // Long time ago!
    connection.setHandshakeReceived();
    connection.tick(ConnectionFrameHandler.BASE_FRAMERATE_INTERVAL + 0.001 , []);
    connection.tick(ConnectionFrameHandler.BASE_FRAMERATE_INTERVAL + 0.001 , []);
    connection.tick(ConnectionFrameHandler.BASE_FRAMERATE_INTERVAL + 0.001 , []);

    expect(testConnection.dataBuffer.length, 3);

    expect(testConnection.nativeBufferedDataAt(0), equals(GameStateUpdates()
      ..frame = 0
      ..lastFrameSeen = 0
      ..keyFrame = 0));

    expect(testConnection.nativeBufferedDataAt(1), equals(GameStateUpdates()
      ..frame = 1
      ..lastFrameSeen = 0));

    expect(testConnection.nativeBufferedDataAt(2), equals(GameStateUpdates()
      ..frame = 2
      ..lastFrameSeen = 0));

    expect(connection.recipientFramesBehind(), 2);
  });

  test('TickConnectionWithRemovals_alwaysSent', () {
    connection.setHandshakeReceived();

    connection.tick(0.001, []);
    // Removal always sent immediately.
    connection.tick(0.001 , [134]);

    expect(testConnection.dataBuffer.length, 2);

    expect(testConnection.nativeBufferedDataAt(1), equals(GameStateUpdates()
      ..frame = 1
      ..lastFrameSeen = 0
    ..stateUpdate.add(StateUpdate()
        ..dataReceipt = 91834543
        ..spriteRemoval = 134)));
  });

  test('TestConnectionFrameHandler', () {
    ConnectionFrameHandler handler = new ConnectionFrameHandler(new ConfigParams({}));
    expect(handler.tick(0.00001), isTrue);
    expect(handler.keyFrame(), isTrue);
    expect(handler.currentKeyFrame(), 0);

    expect(handler.tick(0.00001), isFalse);
    expect(handler.keyFrame(), isFalse);

    expect(handler.tick(0.1), isTrue);
    expect(handler.keyFrame(), isFalse);

    expect(handler.tick(ConnectionFrameHandler.BASE_KEY_FRAME_RATE_INTERVAL), isTrue);
    expect(handler.keyFrame(), isTrue);
    expect(handler.currentKeyFrame(), 1);
  });

  test('TestConnectionFrameHandlerAdjustFrameRate', () {
    ConnectionFrameHandler handler =
        new ConnectionFrameHandler(new ConfigParams({}));
    expect(handler.currentFrameRate(), ConnectionFrameHandler.MAX_FRAMERATE);

    handler.reportFrameRates(99.0, 88.0);
    expect(handler.currentFrameRate(), ConnectionFrameHandler.MAX_FRAMERATE);

    handler.reportFrameRates(1.0, 88.0);
    expect(handler.currentFrameRate(), ConnectionFrameHandler.MIN_FRAMERATE);

    handler.reportFrameRates(98.0, 30.0);
    expect(handler.currentFrameRate(),
        (0.5 * ConnectionFrameHandler.MAX_FRAMERATE).toInt());

    handler.reportFrameRates(98.0, 25.0);
    expect(handler.currentFrameRate(), ConnectionFrameHandler.MIN_FRAMERATE);
  });

  test('SendFailures_toleratesAtLeastTwoSecondsBeforeClosing', () {
    final bool prevThrowUnexpected = throwIfLoggingUnexpected;
    throwIfLoggingUnexpected = false;
    addTearDown(() => throwIfLoggingUnexpected = prevThrowUnexpected);

    ConnectionWrapper.THROW_SEND_ERRORS_FOR_TEST = false;
    connection.open();
    testConnection.throwOnSend = true;

    // 10 consecutive send errors within < 2 seconds must not close connection.
    for (int i = 0; i < 10; i++) {
      connection.sendData(GameStateUpdates()..frame = i + 1);
      expect(connection.isClosedConnection(), isFalse);
      fakeClock.testTime = fakeClock.testTime.add(Duration(milliseconds: 199));
    }
    // Total elapsed is 10 * 199ms = 1990ms; one more failure at 1990ms stays open.
    connection.sendData(GameStateUpdates()..frame = 11);
    expect(connection.isClosedConnection(), isFalse);

    // Crossing >= 2 seconds of continuous send failures closes the connection.
    fakeClock.testTime = fakeClock.testTime.add(Duration(milliseconds: 10));
    connection.sendData(GameStateUpdates()..frame = 12);
    expect(connection.isClosedConnection(), isTrue);
  });

  test('SendFailures_successfulSendResetsGracePeriod', () {
    final bool prevThrowUnexpected = throwIfLoggingUnexpected;
    throwIfLoggingUnexpected = false;
    addTearDown(() => throwIfLoggingUnexpected = prevThrowUnexpected);

    ConnectionWrapper.THROW_SEND_ERRORS_FOR_TEST = false;
    connection.open();
    testConnection.throwOnSend = true;

    // Fail for 1.5 seconds.
    connection.sendData(GameStateUpdates()..frame = 1);
    fakeClock.testTime = fakeClock.testTime.add(Duration(milliseconds: 1500));
    connection.sendData(GameStateUpdates()..frame = 2);
    connection.sendData(GameStateUpdates()..frame = 3);
    expect(connection.isClosedConnection(), isFalse);

    // One successful send clears the failure timer and counter.
    testConnection.throwOnSend = false;
    connection.sendData(GameStateUpdates()..frame = 4);
    expect(connection.isClosedConnection(), isFalse);

    // Another 1.5 seconds of failures starts a fresh 2-second grace period.
    testConnection.throwOnSend = true;
    fakeClock.testTime = fakeClock.testTime.add(Duration(milliseconds: 100));
    connection.sendData(GameStateUpdates()..frame = 5);
    fakeClock.testTime = fakeClock.testTime.add(Duration(milliseconds: 1500));
    connection.sendData(GameStateUpdates()..frame = 6);
    connection.sendData(GameStateUpdates()..frame = 7);
    expect(connection.isClosedConnection(), isFalse);

    // Reaching 2 full seconds from the new failure streak closes it.
    fakeClock.testTime = fakeClock.testTime.add(Duration(milliseconds: 500));
    connection.sendData(GameStateUpdates()..frame = 8);
    expect(connection.isClosedConnection(), isTrue);
  });

  test('CloseConnection_sendsGoodbyePacket', () {
    connection.open();
    connection.close("tab closing");

    expect(connection.isClosedConnection(), isTrue);
    expect(testConnection.dataBuffer.length, equals(1));
    final GameStateUpdates sent = testConnection.nativeBufferedDataAt(0);
    expect(sent.stateUpdate.length, equals(1));
    expect(sent.stateUpdate[0].whichUpdate(), equals(StateUpdate_Update.goodbye));
    expect(sent.stateUpdate[0].goodbye, equals("tab closing"));
  });

  test('ReceiveGoodbye_closesConnectionAndPrintsPlayerDisconnected', () {
    final MockGameState mockGameState = mockNetwork.getGameState() as MockGameState;
    when(mockGameState.playerInfoByConnectionId("a")).thenReturn(
      PlayerInfoProto()
        ..connectionId = "a"
        ..name = "Alice",
    );
    connection.open();

    final GameStateUpdates goodbye = GameStateUpdates()
      ..frame = 1
      ..lastFrameSeen = 0
      ..stateUpdate.add(StateUpdate()..goodbye = "tab closing");
    connection.receiveData(PacketWrapper(goodbye.writeToBuffer()));

    expect(connection.isClosedConnection(), isTrue);
    // Must not echo a goodbye packet back to the disconnecting peer.
    expect(testConnection.dataBuffer, isEmpty);
    verify(mockHudMessages.display("Alice disconnected")).called(1);
    verifyNever(mockHudMessages.display(argThat(contains("Connection to a closed"))));
  });

  test('CloseWithoutGoodbye_doesNotPrintDisconnectedWhilePlayerInGameState', () {
    final MockGameState mockGameState = mockNetwork.getGameState() as MockGameState;
    when(mockGameState.playerInfoByConnectionId("a")).thenReturn(
      PlayerInfoProto()
        ..connectionId = "a"
        ..name = "Alice",
    );
    connection.open();
    connection.close("ice failed");

    verifyNever(mockHudMessages.display("Alice disconnected"));
  });

  test('markSignalingActivity_keepsConnectionAliveDuringIceRestart', () {
    expectWarningContaining("closed due to inactivity");
    connection.open();

    // Advance 4 seconds (within 5s inactivity limit), then bump via signaling.
    fakeClock.testTime = fakeClock.testTime.add(Duration(seconds: 4));
    connection.markSignalingActivity();
    expect(connection.lastDataReceived(), equals(Duration.zero));

    // Advance another 4 seconds (8s total since last data, 4s since signaling):
    // still alive because signaling bumped _lastDataReceiveTime & lastReceiveTime.
    fakeClock.testTime = fakeClock.testTime.add(Duration(seconds: 4));
    connection.sendData(GameStateUpdates()..frame = 1);
    expect(connection.isClosedConnection(), isFalse);

    // Without further signaling or data, 6 more seconds triggers inactivity close.
    fakeClock.testTime = fakeClock.testTime.add(Duration(seconds: 6));
    connection.sendData(GameStateUpdates()..frame = 2..keyFrame = 1);
    expect(connection.isClosedConnection(), isTrue);
  });

  test('twoPeerIceRestartThreshold_doublesLagThresholdAndResetsOnReceive', () {
    expect(
      connection.twoPeerIceRestartThreshold(),
      equals(connection.problematicFramesBehindThreshold() * 2),
    );
    expect(connection.twoPeerIceRestartAttempted, isFalse);

    connection.markTwoPeerIceRestartAttempted();
    expect(connection.twoPeerIceRestartAttempted, isTrue);

    final PacketWrapper p = PacketWrapper((GameStateUpdates()
      ..frame = 1
      ..lastFrameSeen = 0).writeToBuffer());
    connection.receiveData(p);
    expect(connection.twoPeerIceRestartAttempted, isFalse);
  });

  test('handleIceRestartOffer_ignoresNonOfferAndWrongSignalingState', () async {
    bool sentAnswer = false;
    await connection.handleIceRestartOffer(
      WebRtcDanceProto()
        ..sdpType = 'answer'
        ..sdp = 'fake_sdp',
      (_) => sentAnswer = true,
    );
    expect(sentAnswer, isFalse);

    await connection.handleIceRestartAnswer(
      WebRtcDanceProto()
        ..sdpType = 'answer'
        ..sdp = 'fake_sdp',
    );
  });

  test('restartIceWithTurn_skipsWhenNotInStableState', () {
    testConnection.signalingState = 'have-remote-offer';
    connection.restartIceWithTurn();
    expect(connection.usesTurn, isFalse);
  });

  test('handleIceRestartOffer_waitsForNewCandidatesBeforeSendingAnswer',
      () async {
    testConnection.signalingState = 'stable';
    testConnection.iceGatheringState = 'gathering';
    WebRtcDanceProto? sent;
    final Future<void> future = connection.handleIceRestartOffer(
      WebRtcDanceProto()
        ..sdpType = 'offer'
        ..sdp = 'remote_restart_offer',
      (WebRtcDanceProto answer) => sent = answer,
    );
    // Allow setRemoteDescription/createAnswer/setLocalDescription microtasks to run.
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(sent, isNull,
        reason: 'Answer must wait until new ICE candidates finish gathering');

    connection.negotiator.onIceCandidate(
        'candidate:1 1 udp 2113937151 10.0.0.46 50000 typ host generation 1');
    connection.negotiator.onIceCandidate(null);
    await future;

    expect(sent, isNotNull);
    expect(sent!.sdpType, equals('answer'));
    expect(sent!.candidates, contains(contains('generation 1')));
    expect(testConnection.setConfigurations, equals(1));
    expect(connection.usesTurn, isTrue);
    expect(connection.iceRestartVisualStep, equals(3));

    // Receiving normal game data resets the visual step back to 0.
    connection.receiveData(PacketWrapper((GameStateUpdates()
      ..frame = 2
      ..lastFrameSeen = 1).writeToBuffer()));
    expect(connection.iceRestartVisualStep, equals(0));
  });

  test('iceRestartVisualStep_tracksOffererStepsAndSnakeHelperRenders', () async {
    expect(connection.iceRestartVisualStep, equals(0));
    connection.restartIceWithTurn();
    expect(connection.iceRestartVisualStep, equals(1));
    await Future<void>.delayed(const Duration(milliseconds: 10));

    await connection.handleIceRestartAnswer(
      WebRtcDanceProto()
        ..sdpType = 'answer'
        ..sdp = 'fake_answer',
    );
    expect(connection.iceRestartVisualStep, equals(3));

    // Late trickle candidates or repeated offer calls must not regress step 3.
    connection.setIceRestartVisualStep(2);
    connection.setIceRestartVisualStep(1);
    expect(connection.iceRestartVisualStep, equals(3));

    connection.setIceRestartVisualStep(0);
    expect(connection.iceRestartVisualStep, equals(0));
  });

  test('receiveData_keepsIceRestartVisualStepFrozenWhileNetworkProblemPersists', () {
    connection.open();
    connection.setIceRestartVisualStep(3);
    when(mockNetwork.hasNetworkProblem()).thenReturn(true);

    connection.receiveData(PacketWrapper((GameStateUpdates()
      ..frame = 2
      ..lastFrameSeen = 1).writeToBuffer()));
    expect(connection.iceRestartVisualStep, equals(3));

    when(mockNetwork.hasNetworkProblem()).thenReturn(false);
    connection.receiveData(PacketWrapper((GameStateUpdates()
      ..frame = 3
      ..lastFrameSeen = 1).writeToBuffer()));
    expect(connection.iceRestartVisualStep, equals(0));
  });

  test('setIceConnectionState_mapsWebRtcConnectedAcrossAllIceStates', () {
    expect(connection.iceConnectionState, equals('new'));
    expect(connection.webRtcConnected, isFalse);

    connection.setIceConnectionState('checking');
    expect(connection.webRtcConnected, isFalse);

    connection.setIceConnectionState('connected');
    expect(connection.webRtcConnected, isTrue);

    connection.setIceConnectionState('disconnected');
    expect(connection.webRtcConnected, isFalse);

    connection.setIceConnectionState('completed');
    expect(connection.webRtcConnected, isTrue);

    connection.setIceConnectionState('failed');
    expect(connection.webRtcConnected, isFalse);

    connection.setIceConnectionState('connected');
    expect(connection.webRtcConnected, isTrue);

    connection.setIceConnectionState('closed');
    expect(connection.webRtcConnected, isFalse);
  });

  test('setIceConnectionState_triggersThreeSnakesAndSealedFlareOnReconnect', () {
    // Initial connection with no restart or network issue does not trigger flare.
    connection.setIceConnectionState('connected');
    expect(connection.iceRestartVisualStep, equals(0));
    expect(connection.hasActiveIceSealedFlare, isFalse);

    // Simulate ICE drop + restart in progress at step 1.
    connection.setIceConnectionState('disconnected');
    connection.setIceRestartVisualStep(1);
    expect(connection.iceRestartVisualStep, equals(1));

    // Returning to connected/completed jumps immediately to 3 snakes and starts 300ms flare.
    connection.setIceConnectionState('connected');
    expect(connection.iceRestartVisualStep, equals(3));
    expect(connection.hasActiveIceSealedFlare, isTrue);
    expect(connection.iceConnectedFlareElapsedSeconds, equals(0.0));

    fakeClock.testTime = fakeClock.testTime.add(const Duration(milliseconds: 150));
    expect(connection.hasActiveIceSealedFlare, isTrue);

    fakeClock.testTime = fakeClock.testTime.add(const Duration(milliseconds: 160));
    expect(connection.hasActiveIceSealedFlare, isFalse);
  });

  test('sampleLatency_computesExponentialMovingAverageAndOneWayDelay', () {
    expect(connection.oneWayDelay(), equals(Duration.zero));

    // First sample initializes EMA directly without bias from initial 6000ms default.
    connection.sampleLatency(const Duration(milliseconds: 200));
    expect(connection.expectedLatency(), equals(const Duration(milliseconds: 200)));
    expect(connection.oneWayDelay(), equals(const Duration(milliseconds: 100)));

    // Upward spike is damped by LATENCY_EMA_ALPHA (0.25): 200*0.75 + 400*0.25 = 250ms.
    connection.sampleLatency(const Duration(milliseconds: 400));
    expect(
      connection.expectedLatency().inMilliseconds,
      equals((200 * (1.0 - ConnectionWrapper.LATENCY_EMA_ALPHA) +
              400 * ConnectionWrapper.LATENCY_EMA_ALPHA)
          .round()),
    );

    // Lower RTT sample recovers faster using LATENCY_RECOVERY_ALPHA (0.55).
    connection.sampleLatency(const Duration(milliseconds: 50));
    final int expectedRecovered =
        (250 * (1.0 - ConnectionWrapper.LATENCY_RECOVERY_ALPHA) +
                50 * ConnectionWrapper.LATENCY_RECOVERY_ALPHA)
            .round();
    expect(connection.expectedLatency().inMilliseconds, equals(expectedRecovered));
    expect(connection.oneWayDelay().inMilliseconds,
        equals((expectedRecovered * 0.5).round()));
  });

  test('ZombieConnectionOpenedWithoutDataChannelTimesOut', () {
    final ConnectionWrapper zombie = ConnectionWrapper(
        mockNetwork,
        mockHudMessages,
        "zombie",
        packetListenerBindings,
        testConfigParams,
        ConnectionFrameHandler(ConfigParams({})),
        fakeClock);
    final RTCPeerConnection jsRtc =
        createJSInteropWrapper<TestConnection>(TestConnection("zombie", null))
            as RTCPeerConnection;
    zombie.setRtcConnection(jsRtc);

    // ICE connected calls open() before a DataChannel is ever ready.
    zombie.open();
    expect(zombie.hasReadyDataChannel(), isFalse);
    expect(zombie.isActiveConnection(), isFalse);
    expect(zombie.isClosedConnection(), isFalse);

    fakeClock.testTime = fakeClock.testTime
        .add(ConnectionStats.OPEN_TIMEOUT)
        .add(const Duration(milliseconds: 1));
    expect(zombie.isClosedConnection(), isTrue);
  });

  test('FastRetransmit_ResendsOnNewerLastFrameSeenRespectingRttCooldown', () {
    // Measure an RTT of 120ms so resend cooldown is 120ms.
    connection.sampleLatency(const Duration(milliseconds: 120));
    expect(
      ReliableHelper.effectiveResendCooldown(connection.expectedLatency()),
      equals(const Duration(milliseconds: 120)),
    );

    final StateUpdate reliableUpdate = StateUpdate()
      ..dataReceipt = 456
      ..spriteRemoval = 222;
    connection.sendData(GameStateUpdates()
      ..frame = 10
      ..stateUpdate.add(reliableUpdate));

    // Peer sends a packet acknowledging frame 11 (> 10) without acking receipt 456.
    connection.receiveData(PacketWrapper((GameStateUpdates()
          ..frame = 1
          ..lastFrameSeen = 11)
        .writeToBuffer()));

    // Before 120ms cooldown elapses, a non-keyframe send must NOT fast-retransmit yet.
    fakeClock.testTime =
        fakeClock.testTime.add(const Duration(milliseconds: 50));
    connection.sendData(GameStateUpdates()..frame = 12);
    expect(testConnection.nativeBufferedDataAt(1).stateUpdate, isEmpty);

    // Once 120ms cooldown has elapsed, the next non-keyframe fast-retransmits immediately.
    fakeClock.testTime =
        fakeClock.testTime.add(const Duration(milliseconds: 70));
    connection.sendData(GameStateUpdates()..frame = 13);
    expect(
      testConnection.nativeBufferedDataAt(2).stateUpdate,
      equals(<StateUpdate>[reliableUpdate]),
    );

    // Immediately sending frame 14 does not spam again because sentFrame updated to 13
    // and cooldown reset.
    connection.sendData(GameStateUpdates()..frame = 14);
    expect(testConnection.nativeBufferedDataAt(3).stateUpdate, isEmpty);
  });

  test('ReliableData_DeduplicatesPendingAckReceipts', () {
    packetListenerBindings.bindHandler(
        StateUpdate_Update.spriteRemoval, (_, __) {});
    final StateUpdate incoming = StateUpdate()
      ..dataReceipt = 789
      ..spriteRemoval = 333;
    final GameStateUpdates packet = GameStateUpdates()
      ..lastFrameSeen = 0
      ..stateUpdate.add(incoming);

    // Receive the same reliable packet 3 times before the next outgoing tick.
    connection.receiveData(PacketWrapper(packet.writeToBuffer()));
    connection.receiveData(PacketWrapper(packet.writeToBuffer()));
    connection.receiveData(PacketWrapper(packet.writeToBuffer()));

    connection.tick(KEY_FRAME_DEFAULT, []);
    final GameStateUpdates sent = testConnection.nativeBufferedDataAt(0);
    final List<int> acks = sent.stateUpdate
        .where((StateUpdate u) => u.hasAckedDataReceipts())
        .map((StateUpdate u) => u.ackedDataReceipts)
        .toList();
    expect(acks, equals(<int>[789]));
  });
}
