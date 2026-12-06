library dart2d;

import 'dart:math';

import 'package:dart2d/net/net.dart';
import 'package:dart2d/phys/vec2.dart';
import 'package:dart2d/sprites/sprites.dart';
import 'package:dart2d/worlds/worlds.dart';
import 'package:logging/logging.dart' show Logger, Level;
import 'package:test/test.dart';

import 'lib/test_injector.dart';
import 'lib/test_lib.dart';

/// Manual 6-player connection churn stress test.
///
/// Intentionally NOT named `*_test.dart` so `dart test` skips it during
/// automated test runs.
///
/// Run manually with:
///   dart test -j 1 test/six_player_churn_stress.dart
///
/// Optional defines:
///   --dart-define=CHURN_CYCLES=5
///   --dart-define=CHURN_FRAMES_PER_CYCLE=300
void main() {
  const int churnCycles =
      int.fromEnvironment('CHURN_CYCLES', defaultValue: 3);
  const int framesPerCycle =
      int.fromEnvironment('CHURN_FRAMES_PER_CYCLE', defaultValue: 300);

  setUpAll(() {
    configureDependencies();
  });

  setUp(() {
    ConnectionWrapper.THROW_SEND_ERRORS_FOR_TEST = true;
    logOutputForTest();
    clearEnvironment();
    logConnectionData = false;
    Logger.root.level = Level.INFO;
  });

  test('6 players survive random 300-frame connection drops with sprite transfer and recovery', () async {
    expectWarningContaining('Duplicate handshake received');
    expectWarningContaining('Received offer from peer that has connection?');
    expectWarningContaining('Dropping old data');
    expectWarningContaining('Not parsing gamestate from');
    expectWarningContaining('Commander data update for missing');
    expectWarningContaining('Glare tie-break');
    expectWarningContaining('Got suggested command transfer from');

    const List<String> peerIds = <String>['a', 'b', 'c', 'd', 'e', 'f'];
    final List<WormWorld> worlds = <WormWorld>[];
    for (final String id in peerIds) {
      worlds.add(await createTestWorld(id));
    }

    // Start game on 'a' and join all other 5 players.
    worlds.first.startAsServer('Player_a');
    for (int i = 1; i < worlds.length; i++) {
      worlds[i].connectTo('a', 'Player_${peerIds[i]}');
    }

    for (int f = 0; f < 40; f++) {
      for (final WormWorld w in worlds) {
        w.frameDraw(KEY_FRAME_DEFAULT / 5);
      }
    }

    // Verify all 6 players are in GameState and connected in a full mesh.
    for (final WormWorld w in worlds) {
      expect(w.network().getGameState().playerInfoList().length, equals(6));
      for (final String otherId in peerIds) {
        if (otherId == w.network().getPeer().id) continue;
        expect(w.network().getPeer().hasConnectionTo(otherId), isTrue,
            reason: '${w.network().getPeer().id} should be connected to $otherId');
      }
    }

    final Random rng = Random(42);
    for (int cycle = 0; cycle < churnCycles; cycle++) {
      // Pick two distinct peers with an active connection and drop it.
      final List<(int, int)> activePairs = <(int, int)>[];
      for (int i = 0; i < worlds.length; i++) {
        for (int j = i + 1; j < worlds.length; j++) {
          if (worlds[i].network().getPeer().hasConnectionTo(peerIds[j])) {
            activePairs.add((i, j));
          }
        }
      }
      expect(activePairs, isNotEmpty);
      final (int idx1, int idx2) = activePairs[rng.nextInt(activePairs.length)];
      final String id1 = peerIds[idx1];
      final String id2 = peerIds[idx2];

      worlds[idx1].network().getPeer().connections[id2]?.close('chaos drop');
      worlds[idx1].network().getPeer().removeClosedConnection(id2);
      worlds[idx2].network().getPeer().connections[id1]?.close('chaos drop');
      worlds[idx2].network().getPeer().removeClosedConnection(id1);

      late int transferredSpriteId;
      late WormWorld activeCommander;
      for (int frame = 0; frame < framesPerCycle; frame++) {
        if (frame == framesPerCycle - 40) {
          activeCommander = worlds.firstWhere(
            (WormWorld w) => w.network().isCommander(),
            orElse: () => worlds.first,
          );
          final MovingSprite cycleSprite = MovingSprite.imageBasedSprite(
            Vec2(25.0 + cycle * 5.0, 25.0),
            0,
            activeCommander.imageIndex(),
          )..gravityAffect = 0.0;
          activeCommander.addSprite(cycleSprite);
          activeCommander.spriteIndex.putPendingSpritesInWorld();
          transferredSpriteId = cycleSprite.networkId!;
        }
        for (final WormWorld w in worlds) {
          w.frameDraw(0.05);
        }
      }

      // Assert game loop continued, connection recovered, and sprite state
      // transferred to all other peers.
      expect(worlds[idx1].network().getPeer().hasConnectionTo(id2), isTrue,
          reason: '$id1 should eventually reconnect to $id2 in cycle $cycle');

      final String activeCommanderId = activeCommander.network().getPeer().id!;
      int transferredPeerCount = 0;
      for (final WormWorld w in worlds) {
        if (w == activeCommander) continue;
        final String wId = w.network().getPeer().id!;
        final ConnectionWrapper? toCommander =
            w.network().getPeer().connections[activeCommanderId];
        final ConnectionWrapper? fromCommander =
            activeCommander.network().getPeer().connections[wId];
        if (toCommander == null ||
            !toCommander.isValidGameConnection() ||
            !toCommander.hasReceivedFirstKeyFrame() ||
            fromCommander == null ||
            !fromCommander.isValidGameConnection()) {
          continue;
        }
        final Sprite? remoteCopy = w.spriteIndex[transferredSpriteId];
        if (remoteCopy != null) {
          transferredPeerCount++;
        }
      }
      expect(transferredPeerCount, greaterThanOrEqualTo(4),
          reason:
              'Cycle $cycle sprite should transfer to healthy connected peers');
    }
  });
}
