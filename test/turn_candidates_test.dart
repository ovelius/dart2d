import 'dart:js_interop';

import 'package:clock/clock.dart';
import 'package:dart2d/net/connection.dart';
import 'package:dart2d/net/helpers.dart';
import 'package:dart2d/net/negotiator.dart';
import 'package:dart2d/net/net.dart';
import 'package:dart2d/net/peer.dart';
import 'package:dart2d/net/state_updates.dart';
import 'package:dart2d/net/state_updates.pb.dart';
import 'package:dart2d/util/config_params.dart';
import 'package:dart2d/worlds/loader.dart';
import 'package:dart2d/worlds/worm_world.dart';
import 'package:test/test.dart';
import 'package:web/web.dart';

import 'lib/test_env.dart';
import 'lib/test_factories.dart';
import 'lib/test_injector.dart';

void main() {
  setUpAll(() {
    configureDependencies();
  });

  group('TURN ICE restart', () {
    test('Waits 200ms after first TURN candidate and includes updated SDP in restart proto', () async {
      final Negotiator negotiator = Negotiator('a', 'b');
      WebRtcDanceProto? sentProto;
      negotiator.onIceRestartCompleted((WebRtcDanceProto proto) {
        sentProto = proto;
      });

      negotiator.restartingIce();
      negotiator.sdpReceived('restart_sdp', 'offer');
      expect(negotiator.turnCandidateGathered, isFalse);

      // Non-relay candidate does not trigger TURN state.
      negotiator.onIceCandidate('candidate:1 1 udp 2122260223 192.168.1.2 5000 typ host');
      expect(negotiator.turnCandidateGathered, isFalse);
      expect(sentProto, isNull);

      // First TURN relay candidate sets flag, but waits 200ms.
      negotiator.onIceCandidate('candidate:2 1 udp 16777215 1.2.3.4 3478 typ relay');
      expect(negotiator.turnCandidateGathered, isTrue);
      expect(sentProto, isNull);

      await Future.delayed(const Duration(milliseconds: 250));
      expect(sentProto, isNotNull);
      expect(sentProto!.sdp, equals('restart_sdp'));
      expect(sentProto!.sdpType, equals('offer'));
      expect(sentProto!.candidates.length, equals(2));
    });

    test('Waits for late SDP before firing ICE restart completion if candidates finish first', () async {
      final Negotiator negotiator = Negotiator('a', 'b');
      WebRtcDanceProto? sentProto;
      negotiator.onIceRestartCompleted((WebRtcDanceProto proto) {
        sentProto = proto;
      });

      negotiator.restartingIce();
      negotiator.onIceCandidate('candidate:2 1 udp 16777215 1.2.3.4 3478 typ relay');
      await Future.delayed(const Duration(milliseconds: 250));
      // Candidates finished gathering, but SDP hasn't arrived yet.
      expect(sentProto, isNull);

      // Once createOffer() resolves and calls sdpReceived, completion fires immediately with both.
      negotiator.sdpReceived('late_restart_sdp', 'offer');
      expect(sentProto, isNotNull);
      expect(sentProto!.sdp, equals('late_restart_sdp'));
      expect(sentProto!.sdpType, equals('offer'));
      expect(sentProto!.candidates.length, equals(1));
    });

    test('OpenTimeout extends by 4s when turnCandidateGathered is true', () {
      DateTime now = DateTime(2026, 1, 1, 12, 0, 0);
      final Clock fakeClock = Clock(() => now);
      final ConnectionStats stats = ConnectionStats(fakeClock);

      // At +7s: timed out without TURN candidate, not timed out with TURN candidate.
      now = now.add(const Duration(seconds: 7));
      expect(stats.OpenTimeout(turnCandidateGathered: false), isTrue);
      expect(stats.OpenTimeout(turnCandidateGathered: true), isFalse);

      // At +11s: timed out even with 4s TURN extension (6s + 4s = 10s).
      now = now.add(const Duration(seconds: 4));
      expect(stats.OpenTimeout(turnCandidateGathered: true), isTrue);
    });

    test('OpenTimeout extends on TURN activation (10s) and stacks when candidates gather (14s)', () {
      DateTime now = DateTime(2026, 1, 1, 12, 0, 0);
      final Clock fakeClock = Clock(() => now);
      final ConnectionStats stats = ConnectionStats(fakeClock);

      // At +7s: base 6s timed out, but TURN activation grants +4s (10s total).
      now = now.add(const Duration(seconds: 7));
      expect(stats.OpenTimeout(usesTurn: false), isTrue);
      expect(stats.OpenTimeout(usesTurn: true), isFalse);

      // At +11s: TURN activation alone (10s) timed out, but gathered relay candidates
      // stack another +4s (14s total).
      now = now.add(const Duration(seconds: 4));
      expect(stats.OpenTimeout(usesTurn: true, turnCandidateGathered: false), isTrue);
      expect(stats.OpenTimeout(usesTurn: true, turnCandidateGathered: true), isFalse);

      // At +15s: exceeds full 14s budget (6s + 4s + 4s).
      now = now.add(const Duration(seconds: 4));
      expect(stats.OpenTimeout(usesTurn: true, turnCandidateGathered: true), isTrue);
    });

    test('PeerWrapper handles incoming CANDIDATES and forwards to connection', () async {
      final WormWorld worldA = await createTestWorld('t1');
      await createTestWorld('t2');
      final PeerWrapper peerA = worldA.network().peer;

      peerA.connectTo('t2');
      final ConnectionWrapper conn = peerA.connections['t2']!;
      expect(conn, isNotNull);
      conn.setRtcConnection(RTCPeerConnection());

      final WebRtcNegotiationProto candidatesMsg = WebRtcNegotiationProto()
        ..type = WebRtcNegotiationProto_Type.CANDIDATES
        ..src = 't2'
        ..dst = 't1'
        ..danceProto = (WebRtcDanceProto()
          ..candidates.add('candidate:2 1 udp 16777215 1.2.3.4 3478 typ relay'));

      // Should handle CANDIDATES without throwing and call addIceCandidate on rtcConnection.
      worldA.packetListenerBindings.handlerFor(StateUpdate_Update.negotiation)[0](
        conn,
        StateUpdate()..negotiation = candidatesMsg,
      );
    });
    test('ConnectionWrapper.isTurnConnection defaults to false', () async {
      final WormWorld world = await createTestWorld('t3');
      await createTestWorld('t4');
      world.network().peer.connectTo('t4');
      final ConnectionWrapper conn = world.network().peer.connections['t4']!;

      expect(conn.isTurnConnection, isFalse);
      expect(conn.isOfferer, isTrue);
      final List<String> debug = world.network().keyFrameDebugData();
      expect(debug.any((line) => line.contains('cand:/')), isTrue);
    });

    test('PeerWrapper sets isOfferer only on outbound side and exchanges real ICE_RESTART_OFFER / ICE_RESTART_ANSWER', () async {
      final WormWorld worldA = await createTestWorld('r1');
      final WormWorld worldB = await createTestWorld('r2');
      worldA.network().peer.connectTo('r2');
      final ConnectionWrapper connA = worldA.network().peer.connections['r2']!;
      expect(connA.isOfferer, isTrue);
      final RTCPeerConnection rtcA = RTCPeerConnection();
      rtcA.createDataChannel('data');
      connA.setRtcConnection(rtcA);

      // TestServerChannel delivered the OFFER to r2 and created an inbound connection (non-offerer).
      final ConnectionWrapper connB = worldB.network().peer.connections['r1']!;
      expect(connB.isOfferer, isFalse);
      final RTCPeerConnection rtcB = RTCPeerConnection();
      connB.setRtcConnection(rtcB);

      // Create a real WebRTC offer from rtcA and run ICE_RESTART_OFFER -> ICE_RESTART_ANSWER.
      final RTCSessionDescriptionInit? offer = await rtcA.createOffer().toDart;
      expect(offer, isNotNull);
      await rtcA.setLocalDescription(
        RTCLocalSessionDescriptionInit()
          ..type = offer!.type
          ..sdp = offer.sdp,
      ).toDart;

      WebRtcDanceProto? generatedAnswer;
      await connB.handleIceRestartOffer(
        WebRtcDanceProto()
          ..sdp = offer.sdp
          ..sdpType = offer.type,
        (WebRtcDanceProto answer) {
          generatedAnswer = answer;
        },
      );
      expect(generatedAnswer, isNotNull);
      expect(generatedAnswer!.sdpType, equals('answer'));
      expect(generatedAnswer!.sdp, isNotEmpty);

      // Apply the generated ICE_RESTART_ANSWER back on the offerer.
      await connA.handleIceRestartAnswer(generatedAnswer!);
      expect(rtcA.remoteDescription, isNotNull);
      expect(rtcB.remoteDescription, isNotNull);
    });

    test('Loader CONNECTING_TO_PEER status reflects WebRTC offerer and TURN state', () async {
      final WormWorld world = await createTestWorld(
        'l1',
        setPlayerImage: true,
        selectMap: false,
        completeLoader: false,
        initByteWorld: false,
      );
      await createTestWorld('l2');
      world.network().peer.connectTo('l2');
      final ConnectionWrapper conn = world.network().peer.connections['l2']!;
      conn.setIceConnectionState('checking');
      final String checkingMsg =
          world.loader.buildConnectingStatusMessage(1, '1 peer online');
      expect(checkingMsg, contains('(1/1)'));
      expect(checkingMsg, contains('ICE checking'));
      expect(checkingMsg, contains('l2'));

      conn.setIceConnectionState('new');
      conn.negotiator.restartingIce();
      // Trigger TURN activation flag on negotiator/connection.
      conn.setRtcConnection(RTCPeerConnection());
      conn.restartIceWithTurn();
      final String summoningMsg =
          world.loader.buildConnectingStatusMessage(1, '1 peer online');
      expect(summoningMsg, contains('summoning TURN relay'));

      conn.negotiator.onIceCandidate('candidate:2 1 udp 16777215 1.2.3.4 3478 typ relay');
      final String relayMsg =
          world.loader.buildConnectingStatusMessage(1, '1 peer online');
      expect(relayMsg, contains('TURN relay locked in'));
    });

    test('ConfigParam.TURN_RELAY_ONLY builds relay-only TURN configuration and marks connection usesTurn', () async {
      final ConfigParams params = ConfigParams({'turn_relay_only': ['true']});
      expect(params.getBool(ConfigParam.TURN_RELAY_ONLY), isTrue);
      expect(ConfigParams({}).getBool(ConfigParam.TURN_RELAY_ONLY), isFalse);

      final RTCConfiguration relayConfig = getRtcConfigurationWithTurn(relayOnly: true);
      expect(relayConfig.iceTransportPolicy, equals('relay'));
      expect(relayConfig.iceServers.toDart, isNotEmpty);

      final WormWorld world = await createTestWorld('tr1');
      final ConnectionWrapper conn = ConnectionWrapper(
        world.network(),
        world.hudMessages,
        'tr2',
        world.packetListenerBindings,
        params,
        ConnectionFrameHandler(params),
        const Clock(),
      );
      expect(conn.forceTurnRelayOnly, isTrue);
      expect(conn.usesTurn, isTrue);
    });
  });
}
