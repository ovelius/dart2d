import 'dart:math';

import 'package:dart2d/phys/vec2.dart';
import 'package:dart2d/worlds/byteworld.dart';
import 'package:dart2d/worlds/spawn_point_selector.dart';
import 'package:dart2d/worlds/worm_world.dart';
import 'package:test/test.dart';

import 'lib/test_env.dart';
import 'lib/test_injector.dart';
import 'lib/test_lib.dart';

void main() {
  setUpAll(() {
    configureDependencies();
  });

  group('SpawnPointSelector', () {
    late WormWorld world;
    late ByteWorld byteWorld;
    final Vec2 playerSize = Vec2(42.0, 42.0);

    setUpAll(() async {
      world = await createTestWorld('a');
      byteWorld = world.byteWorld;
    });

    setUp(() {
      byteWorld.setWorldImage(
        world.imageIndex().imageFactory.createWithSize(800, 400),
      );
      while (!byteWorld.bedrockComputed()) {
        byteWorld.bedrockStep();
      }
    });

    test('returns a full-box clear point within world bounds', () {
      byteWorld.fillRectAt(Vec2(0.0, 260.0), Vec2(800.0, 140.0), '#444444');

      final SpawnPointSelector selector =
          SpawnPointSelector(byteWorld, random: Random(42));
      final Vec2 point = selector.selectSpawnPoint(playerSize);

      expect(point.x, inInclusiveRange(0.0, byteWorld.width - playerSize.x));
      expect(point.y, inInclusiveRange(0.0, byteWorld.height - playerSize.y));
      expect(byteWorld.isCanvasCollide(point.x.toInt(), point.y.toInt()),
          isFalse);
      expect(
          byteWorld.isCanvasCollide(
              (point.x + playerSize.x - 1).toInt(),
              (point.y + playerSize.y - 1).toInt()),
          isFalse);
    });

    test('penalizes candidates close to other players', () {
      byteWorld.fillRectAt(Vec2(0.0, 300.0), Vec2(800.0, 100.0), '#444444');
      final SpawnPointSelector selector = SpawnPointSelector(byteWorld);

      final SpawnContext ctx = SpawnContext(
        otherPlayerPositions: [Vec2(120.0, 260.0)],
      );
      final double nearEnemy =
          selector.gradeCandidate(Vec2(100.0, 220.0), playerSize, ctx);
      final double farFromEnemy =
          selector.gradeCandidate(Vec2(650.0, 220.0), playerSize, ctx);

      expect(farFromEnemy, greaterThan(nearEnemy + 150.0));
    });

    test('gives low-score players a bonus near powerups', () {
      byteWorld.fillRectAt(Vec2(0.0, 300.0), Vec2(800.0, 100.0), '#444444');
      final SpawnPointSelector selector = SpawnPointSelector(byteWorld);
      final List<SpawnPowerupTarget> powerups = [
        SpawnPowerupTarget(Vec2(140.0, 260.0), isMystery: false),
      ];

      final SpawnContext trailingCtx = SpawnContext(
        powerups: powerups,
        playerScore: 0,
        leaderScore: 3,
        totalPowerupsPickedUp: 2,
      );
      final double trailingNear =
          selector.gradeCandidate(Vec2(220.0, 220.0), playerSize, trailingCtx);
      final double trailingFar =
          selector.gradeCandidate(Vec2(680.0, 220.0), playerSize, trailingCtx);
      expect(trailingNear, greaterThan(trailingFar));

      // Leader / tied player gets no powerup proximity bonus.
      final SpawnContext leaderCtx = SpawnContext(
        powerups: powerups,
        playerScore: 3,
        leaderScore: 3,
        totalPowerupsPickedUp: 2,
      );
      final double leaderNear =
          selector.gradeCandidate(Vec2(220.0, 220.0), playerSize, leaderCtx);
      final double leaderFar =
          selector.gradeCandidate(Vec2(680.0, 220.0), playerSize, leaderCtx);
      expect(leaderNear, closeTo(leaderFar, 1e-6));
    });

    test('gives players who never picked up a powerup a bonus near mystery powerups', () {
      byteWorld.fillRectAt(Vec2(0.0, 300.0), Vec2(800.0, 100.0), '#444444');
      final SpawnPointSelector selector = SpawnPointSelector(byteWorld);
      final List<SpawnPowerupTarget> powerups = [
        SpawnPowerupTarget(Vec2(150.0, 260.0), isMystery: true),
      ];

      final SpawnContext noviceCtx = SpawnContext(
        powerups: powerups,
        playerScore: 2,
        leaderScore: 2,
        totalPowerupsPickedUp: 0,
      );
      final double noviceNear =
          selector.gradeCandidate(Vec2(220.0, 220.0), playerSize, noviceCtx);
      final double noviceFar =
          selector.gradeCandidate(Vec2(680.0, 220.0), playerSize, noviceCtx);
      expect(noviceNear, greaterThan(noviceFar + 50.0));

      final SpawnContext experiencedCtx = SpawnContext(
        powerups: powerups,
        playerScore: 2,
        leaderScore: 2,
        totalPowerupsPickedUp: 1,
      );
      final double expNear = selector.gradeCandidate(
          Vec2(220.0, 220.0), playerSize, experiencedCtx);
      final double expFar = selector.gradeCandidate(
          Vec2(680.0, 220.0), playerSize, experiencedCtx);
      expect(expNear, closeTo(expFar, 1e-6));
    });

    test('penalizes spawning directly on top of a powerup', () {
      byteWorld.fillRectAt(Vec2(0.0, 300.0), Vec2(800.0, 100.0), '#444444');
      final SpawnPointSelector selector = SpawnPointSelector(byteWorld);
      final SpawnContext ctx = SpawnContext(
        powerups: [
          SpawnPowerupTarget(Vec2(150.0, 260.0), isMystery: true),
        ],
        playerScore: 0,
        leaderScore: 3,
        totalPowerupsPickedUp: 0,
      );

      final double onPowerup =
          selector.gradeCandidate(Vec2(140.0, 250.0), playerSize, ctx);
      final double shortWalk =
          selector.gradeCandidate(Vec2(220.0, 220.0), playerSize, ctx);

      expect(onPowerup, lessThan(shortWalk - 150.0));
    });

    test('heavily penalizes spawns that fall straight into bottom water or lava', () {
      // Island only on the left half; right half drops straight to bottom hazard.
      byteWorld.fillRectAt(Vec2(40.0, 300.0), Vec2(280.0, 60.0), '#444444');
      final SpawnPointSelector selector = SpawnPointSelector(byteWorld);

      final SpawnContext hazardCtx = SpawnContext(hasBottomHazard: true);
      final double safeIsland =
          selector.gradeCandidate(Vec2(150.0, 200.0), playerSize, hazardCtx);
      final double fatalDrop =
          selector.gradeCandidate(Vec2(600.0, 200.0), playerSize, hazardCtx);

      expect(fatalDrop, lessThanOrEqualTo(SpawnPointSelector.FATAL_DROP_PENALTY));
      expect(safeIsland, greaterThan(fatalDrop + 900.0));
    });

    test('penalizes cramped spawns with little room to maneuver', () {
      // Open ground everywhere, plus a tight 46x46 pocket inside a solid block on the left.
      byteWorld.fillRectAt(Vec2(0.0, 320.0), Vec2(800.0, 80.0), '#444444');
      byteWorld.fillRectAt(Vec2(60.0, 180.0), Vec2(20.0, 140.0), '#444444');
      byteWorld.fillRectAt(Vec2(126.0, 180.0), Vec2(20.0, 140.0), '#444444');
      byteWorld.fillRectAt(Vec2(60.0, 160.0), Vec2(86.0, 20.0), '#444444');

      final SpawnPointSelector selector = SpawnPointSelector(byteWorld);
      const SpawnContext ctx = SpawnContext();

      final double cramped =
          selector.gradeCandidate(Vec2(82.0, 182.0), playerSize, ctx);
      final double open =
          selector.gradeCandidate(Vec2(500.0, 220.0), playerSize, ctx);

      expect(cramped, lessThan(open - 100.0));
    });

    test('penalizes spawns close to active hazards', () {
      byteWorld.fillRectAt(Vec2(0.0, 300.0), Vec2(800.0, 100.0), '#444444');
      final SpawnPointSelector selector = SpawnPointSelector(byteWorld);

      final SpawnContext ctx = SpawnContext(
        hazardPositions: [Vec2(150.0, 260.0)],
      );
      final double nearHazard =
          selector.gradeCandidate(Vec2(130.0, 220.0), playerSize, ctx);
      final double awayFromHazard =
          selector.gradeCandidate(Vec2(600.0, 220.0), playerSize, ctx);

      expect(awayFromHazard, greaterThan(nearHazard + 150.0));
    });

    test('throws when the entire world is solid', () {
      byteWorld.fillRectAt(Vec2(0.0, 0.0), Vec2(800.0, 400.0), '#444444');

      final SpawnPointSelector selector =
          SpawnPointSelector(byteWorld, random: Random(1));
      expect(
        () => selector.selectSpawnPoint(playerSize),
        throwsA(anything),
      );
    });
  });
}
