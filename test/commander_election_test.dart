library dart2d;

import 'package:dart2d/bindings/annotations.dart';
import 'package:dart2d/net/net.dart';
import 'package:dart2d/net/state_updates.pb.dart';
import 'package:dart2d/worlds/worlds.dart';
import 'package:logging/logging.dart' show Logger, Level;
import 'package:test/test.dart';
import 'lib/test_factories.dart';
import 'lib/test_injector.dart';
import 'lib/test_lib.dart';

void main() {
  setUpAll(() {
    configureDependencies();
    ConnectionWrapper.THROW_SEND_ERRORS_FOR_TEST = true;
    throwIfLoggingUnexpected = false;
    logConnectionData = false;
  });

  setUp(() {
    logOutputForTest();
    clearEnvironment();
    logConnectionData = false;
    Logger.root.level = Level.INFO;
  });

  group('Commander election and split-brain resolution tests', () {
    test('Split commanders with matching gameUuid demote higher ID by lowest natural order and notify peers', () async {
      logConnectionData = false;
      WormWorld worldA = await createTestWorld("a");
      WormWorld worldB = await createTestWorld("b");
      WormWorld worldC = await createTestWorld("c");
      worldA.startAsServer("nameA");
      final String matchUuid = worldA.network().getGameState().gameStateProto.gameUuid;
      expect(matchUuid, isNotEmpty);

      worldB.connectTo("a", "nameB");
      worldC.connectTo("a", "nameC");
      for (int i = 0; i < 12; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      // Drop A<->B link so B only hears from C initially, then simulate split election
      // where C acts as commander for the same matchUuid.
      worldA.network().peer.connections['b']?.close('split');
      worldA.network().peer.removeClosedConnection('b');
      worldB.network().peer.connections['a']?.close('split');
      worldB.network().peer.removeClosedConnection('a');
      worldA.network().peer.reconnect();
      worldB.network().peer.reconnect();

      worldC.network().convertToCommander(
          Map<String, ConnectionWrapper>.from(worldC.network().peer.connections), null);
      expect(worldC.network().getGameState().gameStateProto.gameUuid, equals(matchUuid));

      // Exchange GameStates between A and C: 'a' < 'c', so C must demote to 'a' and notify B.
      for (int i = 0; i < 6; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      expect(worldA.network().isCommander(), isTrue);
      expect(worldC.network().isCommander(), isFalse);
      expect(worldC.network().getGameState().gameStateProto.actingCommanderId, equals('a'));
      expect(worldB.network().getGameState().gameStateProto.actingCommanderId, equals('a'));
      expect(worldB.network().peer.hasConnectionTo('a'), isTrue);
    });

    test('Commanders with different gameUuid still close two-commander connection', () async {
      logConnectionData = false;
      WormWorld worldA = await createTestWorld("a");
      WormWorld worldC = await createTestWorld("c");
      worldA.startAsServer("nameA");
      worldC.startAsServer("nameC");
      expect(worldA.network().getGameState().gameStateProto.gameUuid,
          isNot(equals(worldC.network().getGameState().gameStateProto.gameUuid)));

      worldA.network().peer.connectTo("c");
      for (int i = 0; i < 6; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
      }
      // Both remain commander of their own separate games; connection is closed.
      expect(worldA.network().isCommander(), isTrue);
      expect(worldC.network().isCommander(), isTrue);
      expect(worldA.network().peer.hasConnectionTo("c"), isFalse);
    });

    test('Relay-aware split-commander detection on client B converges commanders without A<->C link', () async {
      logConnectionData = false;
      WormWorld worldA = await createTestWorld("a");
      WormWorld worldB = await createTestWorld("b");
      WormWorld worldC = await createTestWorld("c");
      WormWorld worldD = await createTestWorld("d");
      final TestConnectionFactory connectionFactory =
          getIt<ConnectionFactory>() as TestConnectionFactory;
      connectionFactory
          .failConnection('b', 'd')
          .failConnection('d', 'b')
          .failConnection('c', 'd')
          .failConnection('d', 'c');
      worldA.startAsServer("nameA");

      worldB.connectTo("a", "nameB");
      worldC.connectTo("a", "nameC");
      worldD.connectTo("a", "nameD");
      for (int i = 0; i < 12; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldD.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      // Remove direct A<->C link and block re-creation so only client B bridges A and C.
      connectionFactory.failConnection('a', 'c').failConnection('c', 'a');
      worldA.network().peer.connections['c']?.close('no direct path');
      worldA.network().peer.removeClosedConnection('c');
      worldC.network().peer.connections['a']?.close('no direct path');
      worldC.network().peer.removeClosedConnection('a');

      // Re-add A's PlayerInfo on C so C doesn't drop A as unreachable, and make C commander too.
      worldC.network().getGameState().gameStateProto.actingCommanderId = 'c';
      expect(worldA.network().isCommander(), isTrue);
      expect(worldC.network().isCommander(), isTrue);
      expect(worldA.network().peer.hasConnectionTo('c'), isFalse);

      // Tick C, B, A: B detects both commanders with same gameUuid and relays A's state to C.
      for (int i = 0; i < 6; i++) {
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      expect(worldA.network().isCommander(), isTrue);
      expect(worldC.network().isCommander(), isFalse);
      expect(worldC.network().getGameState().gameStateProto.actingCommanderId, equals('a'));
      expect(worldB.network().getGameState().gameStateProto.actingCommanderId, equals('a'));
    });

    test('Client ignores relayed GameState from lower-ranked commander without flip-flopping player list', () async {
      logConnectionData = false;
      WormWorld worldA = await createTestWorld("a");
      WormWorld worldB = await createTestWorld("b");
      WormWorld worldC = await createTestWorld("c");
      worldA.startAsServer("nameA");
      worldB.connectTo("a", "nameB");
      worldC.connectTo("a", "nameC");
      for (int i = 0; i < 10; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
      }
      expect(worldB.network().getGameState().gameStateProto.actingCommanderId,
          equals('a'));
      final int initialPlayerCount =
          worldB.network().getGameState().playerInfoList().length;
      expect(initialPlayerCount, equals(3));

      // Peer C relays a conflicting GameState claiming lower-ranked 'd' as commander
      // with a different player list (missing 'a') for the same gameUuid.
      final GameStateProto relayedFromLowerCommander =
          (worldB.network().getGameState().gameStateProto.clone()
                as GameStateProto)
            ..actingCommanderId = 'd';
      relayedFromLowerCommander.playerInfo
          .removeWhere((PlayerInfoProto p) => p.connectionId == 'a');

      worldC.network().safeActiveConnections()['b']!.sendSingleUpdate(
          StateUpdate()..gameState = relayedFromLowerCommander);
      worldB.frameDraw(KEY_FRAME_DEFAULT / 5);

      expect(worldB.network().getGameState().gameStateProto.actingCommanderId,
          equals('a'));
      expect(worldB.network().getGameState().playerInfoList().length,
          equals(initialPlayerCount));
    });

    test('commanderIdOutranks uses lowest lexicographical peer ID', () {
      expect(commanderIdOutranks('a', 'c'), isTrue);
      expect(commanderIdOutranks('c', 'a'), isFalse);
      expect(commanderIdOutranks('a', 'a'), isFalse);
    });

    test('Client connectionInfo changes are urgently sent to commander and broadcast on next frame', () async {
      logConnectionData = false;
      WormWorld worldA = await createTestWorld("a");
      WormWorld worldB = await createTestWorld("b");
      WormWorld worldC = await createTestWorld("c");
      worldA.startAsServer("nameA");
      worldB.connectTo("a", "nameB");
      worldC.connectTo("a", "nameC");

      for (int i = 0; i < 12; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 4);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 4);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 4);
      }

      // Sync one full keyframe so all keyframe timers are freshly reset.
      worldB.frameDraw(KEY_FRAME_DEFAULT);
      worldA.frameDraw(KEY_FRAME_DEFAULT);
      worldC.frameDraw(KEY_FRAME_DEFAULT);
      expect(worldA.network().getGameState().playerInfoByConnectionId('b')!.isConnectedTo('c'), isTrue);
      expect(worldC.network().getGameState().playerInfoByConnectionId('b')!.isConnectedTo('c'), isTrue);

      // Drop B<->C link and advance only a tiny non-keyframe step (0.05s).
      worldB.network().peer.connections['c']?.close('link lost');
      worldB.network().peer.removeClosedConnection('c');
      worldC.network().peer.connections['b']?.close('link lost');
      worldC.network().peer.removeClosedConnection('b');

      worldB.frameDraw(0.05);
      expect(worldA.network().getGameState().playerInfoByConnectionId('b')!.isConnectedTo('c'), isFalse);

      worldA.frameDraw(0.05);
      expect(worldC.network().getGameState().playerInfoByConnectionId('b')!.isConnectedTo('c'), isFalse);
    });

    test('commanderSwitchFromClosedConnection converges C back to A when A declines suggestSelfCommander', () async {
      logConnectionData = false;
      WormWorld worldA = await createTestWorld("a");
      WormWorld worldB = await createTestWorld("b");
      WormWorld worldC = await createTestWorld("c");
      WormWorld worldD = await createTestWorld("d");
      final TestConnectionFactory connectionFactory =
          getIt<ConnectionFactory>() as TestConnectionFactory;
      connectionFactory
          .failConnection('b', 'd')
          .failConnection('d', 'b')
          .failConnection('c', 'd')
          .failConnection('d', 'c');
      worldA.startAsServer("nameA");

      worldB.connectTo("a", "nameB");
      worldC.connectTo("a", "nameC");
      worldD.connectTo("a", "nameD");
      for (int i = 0; i < 12; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldD.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      // Drop A<->C: C elects B and sends commanderSwitchFromClosedConnection='b'.
      // A has 2 connections (B, D) >= B's 2 connections (A, C), so A keeps command.
      // B must send its GameState ('a') back to C so C reconnects to A instead of
      // remaining stranded on non-commander B.
      worldA.network().peer.connections['c']?.close('transient drop');
      worldA.network().peer.removeClosedConnection('c');
      worldC.network().peer.connections['a']?.close('transient drop');
      worldC.network().peer.removeClosedConnection('a');

      for (int i = 0; i < 6; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldD.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      expect(worldA.network().isCommander(), isTrue);
      expect(worldB.network().isCommander(), isFalse);
      expect(worldC.network().getGameState().gameStateProto.actingCommanderId, equals('a'));
      expect(worldC.network().peer.hasConnectionTo('a'), isTrue);
    });

    test('commanderSwitchFromClosedConnection transfers command to B when B has strictly more connections than A', () async {
      logConnectionData = false;
      WormWorld worldA = await createTestWorld("a");
      WormWorld worldB = await createTestWorld("b");
      WormWorld worldC = await createTestWorld("c");
      worldA.startAsServer("nameA");

      worldB.connectTo("a", "nameB");
      worldC.connectTo("a", "nameC");
      for (int i = 0; i < 12; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      // Drop A<->C: C elects B. Now B has 2 connections (A, C) > A's 1 connection (B),
      // so B's suggestSelfCommander causes A to transfer command to B.
      worldA.network().peer.connections['c']?.close('link lost');
      worldA.network().peer.removeClosedConnection('c');
      worldC.network().peer.connections['a']?.close('link lost');
      worldC.network().peer.removeClosedConnection('a');

      for (int i = 0; i < 6; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      expect(worldB.network().isCommander(), isTrue);
      expect(worldA.network().isCommander(), isFalse);
      expect(worldA.network().getGameState().gameStateProto.actingCommanderId, equals('b'));
      expect(worldC.network().getGameState().gameStateProto.actingCommanderId, equals('b'));
    });

    test('commanderSwitchFromClosedConnection resolves competing non-commander views via commanderIdOutranks', () async {
      logConnectionData = false;
      WormWorld worldA = await createTestWorld("a");
      WormWorld worldB = await createTestWorld("b");
      WormWorld worldC = await createTestWorld("c");
      worldA.startAsServer("nameA");
      worldB.connectTo("a", "nameB");
      worldC.connectTo("a", "nameC");
      for (int i = 0; i < 12; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      // Simulate C having temporarily switched to 'b', while B still has 'a'.
      // Sending commanderSwitchFromClosedConnection='a' from B to C (or 'b' from C to B)
      // must converge C to 'a' because 'a' outranks 'b'.
      worldC.network().getGameState().gameStateProto.actingCommanderId = 'b';
      worldC.network().peer.connections['b']!.sendSingleUpdate(
          StateUpdate()..commanderSwitchFromClosedConnection = 'b');

      expect(worldB.network().getGameState().gameStateProto.actingCommanderId, equals('a'));
      expect(worldC.network().getGameState().gameStateProto.actingCommanderId, equals('a'));
    });

    test('suggestSelfCommander received by non-commander is ignored safely', () async {
      logConnectionData = false;
      WormWorld worldA = await createTestWorld("a");
      WormWorld worldB = await createTestWorld("b");
      WormWorld worldC = await createTestWorld("c");
      worldA.startAsServer("nameA");
      worldB.connectTo("a", "nameB");
      worldC.connectTo("a", "nameC");
      for (int i = 0; i < 12; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      expect(worldB.network().isCommander(), isFalse);
      worldC.network().peer.connections['b']!.sendSingleUpdate(
        StateUpdate()
          ..suggestSelfCommander = (ClientStatusData()
            ..fps = 60.0
            ..connectionInfo.addAll([
              ConnectionInfoProto()..id = 'a',
              ConnectionInfoProto()..id = 'b',
              ConnectionInfoProto()..id = 'x',
              ConnectionInfoProto()..id = 'y',
            ])),
      );

      expect(worldB.network().pendingCommandTransfer(), isNull);
      expect(worldC.network().isCommander(), isFalse);
      expect(worldA.network().isCommander(), isTrue);
    });

    test('removeClosedConnection converts to commander even if dropped peer is absent from GameState and prunes ghosts', () async {
      logConnectionData = false;
      WormWorld worldA = await createTestWorld("a");
      WormWorld worldB = await createTestWorld("b");
      worldA.startAsServer("nameA");
      worldB.connectTo("a", "nameB");
      for (int i = 0; i < 12; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      // Simulate actingCommanderId pointing to a different/stale peer 'x' while 'a'
      // was already removed from GameState on B, leaving 'a's sprite or 'x' in GameState.
      final int spriteAId = worldB.network().gameState.playerInfoByConnectionId('a')!.spriteId;
      expect(worldB.spriteIndex[spriteAId], isNotNull);

      // Remove 'a' from B's GameState without removing its sprite, and point actingCommanderId to 'a'.
      worldB.network().gameState.gameStateProto.playerInfo.removeWhere((p) => p.connectionId == 'a');
      worldB.network().peer.connections['a']?.close('drop');
      worldB.network().peer.removeClosedConnection('a');

      expect(worldB.network().isCommander(), isTrue);
      expect(worldB.network().gameState.playerInfoList().length, equals(1));
    });

    test('Network.frame recovers orphaned solo non-commander and removes stale remote player sprite', () async {
      logConnectionData = false;
      WormWorld worldA = await createTestWorld("a");
      WormWorld worldB = await createTestWorld("b");
      worldA.startAsServer("nameA");
      worldB.connectTo("a", "nameB");
      for (int i = 0; i < 12; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      final int spriteAId = worldB.network().gameState.playerInfoByConnectionId('a')!.spriteId;
      expect(worldB.spriteIndex[spriteAId], isNotNull);

      // Simulate B ending up with 0 connections while actingCommanderId still points to 'z'
      // (a gone commander) and 'a's player sprite is still in GameState/SpriteIndex.
      worldB.network().peer.connections['a']?.close('gone');
      worldB.network().peer.connections.clear();
      worldB.network().gameState.gameStateProto.actingCommanderId = 'z';
      expect(worldB.network().isCommander(), isFalse);
      expect(worldB.network().hasReadyConnection(), isFalse);

      // Next frameDraw must recover B to commander and prune stale remote player 'a'.
      worldB.frameDraw(0.05);
      worldB.frameDraw(0.05);
      expect(worldB.network().isCommander(), isTrue);
      expect(worldB.network().gameState.playerInfoByConnectionId('a'), isNull);
      expect(worldB.spriteIndex[spriteAId], isNull);
    });

    test('B keeps C in GameState while A bridges A-C, A forwards GameState to C, C heals C->B, and B prunes C once A also loses C', () async {
      logConnectionData = false;
      WormWorld worldA = await createTestWorld("a");
      WormWorld worldB = await createTestWorld("b");
      WormWorld worldC = await createTestWorld("c");
      worldB.startAsServer("nameB");

      worldA.connectTo("b", "nameA");
      worldC.connectTo("b", "nameC");
      for (int i = 0; i < 12; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
      }
      expect(worldB.network().isCommander(), isTrue);
      expect(worldB.network().getGameState().isInGame("c"), isTrue);
      expect(worldA.network().getGameState().isConnected("a", "c"), isTrue);

      // Drop B<->C while A<->B and A<->C remain healthy.
      worldB.network().peer.connections['c']?.close('transient drop');
      worldB.network().peer.removeClosedConnection('c');
      // B must NOT remove C from GameState because A still reaches C.
      expect(worldB.network().getGameState().isInGame("c"), isTrue);

      worldC.network().peer.connections['b']?.close('transient drop');
      worldC.network().peer.removeClosedConnection('b');

      // Pump frames: B keeps C in GameState while A bridges A-C, so C stays in
      // GameState (either A takes over command or C heals C->B).
      for (int i = 0; i < 8; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
      }
      expect(worldA.network().isCommander(), isTrue);
      expect(worldA.network().getGameState().isInGame("c"), isTrue);
      expect(worldC.network().getGameState().isInGame("c"), isTrue);

      // Now if C truly leaves (both A-C and any healed B-C drop and can no
      // longer reconnect), commander prunes C once unreachable from all peers.
      final TestConnectionFactory connectionFactory =
          getIt<ConnectionFactory>() as TestConnectionFactory;
      connectionFactory
          .failConnection('b', 'c', closeImmediately: true)
          .failConnection('c', 'b', closeImmediately: true)
          .failConnection('a', 'c', closeImmediately: true)
          .failConnection('c', 'a', closeImmediately: true);
      worldB.network().peer.connections['c']?.close('real disconnect');
      worldB.network().peer.removeClosedConnection('c');
      worldC.network().peer.connections['b']?.close('real disconnect');
      worldC.network().peer.removeClosedConnection('b');
      // Let B report its dropped C link to commander A before A-C drops.
      for (int i = 0; i < 4; i++) {
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
      }
      worldA.network().peer.connections['c']?.close('real disconnect');
      worldA.network().peer.removeClosedConnection('c');

      for (int i = 0; i < 4; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
      }
      expect(worldA.network().getGameState().isInGame("c"), isFalse);
    });

    test('When B keeps command (B-D alive), A forwards GameState to C and C heals C->B', () async {
      logConnectionData = false;
      WormWorld worldA = await createTestWorld("a");
      WormWorld worldB = await createTestWorld("b");
      WormWorld worldC = await createTestWorld("c");
      WormWorld worldD = await createTestWorld("d");
      final TestConnectionFactory connectionFactory =
          getIt<ConnectionFactory>() as TestConnectionFactory;
      connectionFactory
          .failConnection('a', 'd')
          .failConnection('d', 'a')
          .failConnection('c', 'd')
          .failConnection('d', 'c');
      worldB.startAsServer("nameB");

      worldA.connectTo("b", "nameA");
      worldC.connectTo("b", "nameC");
      worldD.connectTo("b", "nameD");
      for (int i = 0; i < 12; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldD.frameDraw(KEY_FRAME_DEFAULT / 5);
      }
      expect(worldB.network().isCommander(), isTrue);

      // Drop B<->C: B keeps C because A still reaches C, B declines A's
      // suggestSelfCommander (B has A, D = 2 == A's B, C = 2), A forwards
      // GameState to C, and C heals C->B.
      worldB.network().peer.connections['c']?.close('transient drop');
      worldB.network().peer.removeClosedConnection('c');
      worldC.network().peer.connections['b']?.close('transient drop');
      worldC.network().peer.removeClosedConnection('b');

      for (int i = 0; i < 8; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldD.frameDraw(KEY_FRAME_DEFAULT / 5);
      }
      expect(worldB.network().isCommander(), isTrue);
      expect(worldB.network().getGameState().isInGame("c"), isTrue);
      expect(worldC.network().getGameState().gameStateProto.actingCommanderId, equals('b'));
      expect(worldC.network().peer.hasConnectionTo('b'), isTrue);
    });

    test('C gives up healing C->B and switches to A when bridge A loses B', () async {
      logConnectionData = false;
      WormWorld worldA = await createTestWorld("a");
      WormWorld worldB = await createTestWorld("b");
      WormWorld worldC = await createTestWorld("c");
      worldB.startAsServer("nameB");

      worldA.connectTo("b", "nameA");
      worldC.connectTo("b", "nameC");
      for (int i = 0; i < 12; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      // Drop B<->C, but A<->B is still alive.
      worldC.network().peer.connections['b']?.close('drop');
      worldC.network().peer.removeClosedConnection('b');
      // Keep C thinking B is commander (as forwarded by A).
      worldC.network().getGameState().gameStateProto.actingCommanderId = 'b';
      expect(worldC.network().getGameState().isConnected('a', 'b'), isTrue);

      // Simulate A losing B and sending ClientStatusData without 'b'.
      worldA.network().peer.connections['b']?.close('b died');
      worldA.network().peer.removeClosedConnection('b');
      for (int i = 0; i < 6; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
      }
      // C gave up on B and adopted A as commander.
      expect(
          worldC.network().getGameState().gameStateProto.actingCommanderId,
          equals('a'));
      expect(worldA.network().isCommander(), isTrue);
    });

    test('C->B signaling OFFER and B->C ANSWER relay through bridge A when signaling server is disconnected', () async {
      logConnectionData = false;
      WormWorld worldA = await createTestWorld("a");
      WormWorld worldB = await createTestWorld("b");
      WormWorld worldC = await createTestWorld("c");
      WormWorld worldD = await createTestWorld("d");
      final TestConnectionFactory connectionFactory =
          getIt<ConnectionFactory>() as TestConnectionFactory;
      connectionFactory
          .failConnection('a', 'd')
          .failConnection('d', 'a')
          .failConnection('c', 'd')
          .failConnection('d', 'c');
      worldB.startAsServer("nameB");

      worldA.connectTo("b", "nameA");
      worldC.connectTo("b", "nameC");
      worldD.connectTo("b", "nameD");
      for (int i = 0; i < 12; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldD.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      // Disconnect B and C from the signaling server completely!
      worldB.network().peer.disconnect();
      worldC.network().peer.disconnect();
      expect(worldB.network().peer.connectedToServer(), isFalse);
      expect(worldC.network().peer.connectedToServer(), isFalse);

      // Drop B<->C: C must still heal C->B by relaying OFFER/ANSWER through A.
      worldB.network().peer.connections['c']?.close('transient drop');
      worldB.network().peer.removeClosedConnection('c');
      worldC.network().peer.connections['b']?.close('transient drop');
      worldC.network().peer.removeClosedConnection('b');

      for (int i = 0; i < 8; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldD.frameDraw(KEY_FRAME_DEFAULT / 5);
      }
      expect(worldB.network().isCommander(), isTrue);
      expect(worldC.network().peer.hasConnectionTo('b'), isTrue);
      expect(worldC.network().peer.connections['b']!.isActiveConnection(), isTrue);
    });

    test('connectToAllPeersInGameState does not reconnect to closed peer unless it is formerCommanderId', () async {
      logConnectionData = false;
      WormWorld worldA = await createTestWorld("a");
      WormWorld worldB = await createTestWorld("b");
      WormWorld worldC = await createTestWorld("c");
      worldA.startAsServer("nameA");

      worldB.connectTo("a", "nameB");
      worldC.connectTo("a", "nameC");
      for (int i = 0; i < 12; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      // Close B<->C (B was NOT C's commander; A is!).
      worldC.network().peer.connections['b']?.close('non-commander drop');
      worldC.network().peer.removeClosedConnection('b');
      expect(worldC.network().formerCommanderId, isNot(equals('b')));

      // Even if GameState temporarily points actingCommanderId at 'b', C must
      // NOT resetClosedConnection or reconnect to 'b' since 'b' is not formerCommanderId.
      worldC.network().getGameState().gameStateProto.actingCommanderId = 'b';
      worldC.connectToAllPeersInGameState();
      expect(worldC.network().peer.hasConnectionTo('b'), isFalse);
    });

    test(
        'CommanderLeavesWinScreen_WithoutClientToClientConnection_ClientsIsolatedWithContinueOnly',
        () async {
      logConnectionData = false;
      final WormWorld worldA = await createTestWorld("a");
      final WormWorld worldB = await createTestWorld("b");
      final WormWorld worldC = await createTestWorld("c");
      worldA.startAsServer("nameA");

      worldB.connectTo("a", "nameB");
      worldC.connectTo("a", "nameC");
      for (int i = 0; i < 12; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      // Ensure B and C have no direct client-to-client connection.
      worldB.network().peer.connections['c']?.close('no p2p');
      worldB.network().peer.removeClosedConnection('c');
      worldC.network().peer.connections['b']?.close('no p2p');
      worldC.network().peer.removeClosedConnection('b');
      expect(worldB.network().peer.hasConnectionTo('c'), isFalse);
      expect(worldC.network().peer.hasConnectionTo('b'), isFalse);

      // End the match on the win screen.
      final gsA = worldA.network().getGameState();
      gsA.gameStateProto.winnerPlayerId = 'a';
      for (final PlayerInfoProto p in gsA.gameStateProto.playerInfo) {
        p.inGame = false;
      }
      gsA.markAsUrgent();
      for (int i = 0; i < 12; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
      }
      expect(worldA.winScreenActive, isTrue);
      expect(worldB.winScreenActive, isTrue);
      expect(worldC.winScreenActive, isTrue);

      // Both clients vote Rematch while commander A is still present.
      worldB.requestRematchFromWinScreen();
      worldC.requestRematchFromWinScreen();
      for (int i = 0; i < 6; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      // Drop any direct client-to-client connection between B and C right before A leaves.
      worldB.network().peer.connections['c']?.close('no p2p');
      worldB.network().peer.removeClosedConnection('c');
      worldC.network().peer.connections['b']?.close('no p2p');
      worldC.network().peer.removeClosedConnection('b');
      expect(worldB.network().peer.hasConnectionTo('c'), isFalse);
      expect(worldC.network().peer.hasConnectionTo('b'), isFalse);

      // Commander A leaves via Continue -> B and C are isolated with no client-to-client link.
      worldA.continueFromWinScreen();
      for (int i = 0; i < 8; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      // Each client ends up isolated (only 1 player in its GameState -> Continue-only UI, no rematch).
      expect(worldB.network().getGameState().playerInfoList().length, equals(1));
      expect(worldC.network().getGameState().playerInfoList().length, equals(1));
      expect(worldB.winScreenActive, isTrue);
      expect(worldC.winScreenActive, isTrue);
    });
  });
}
