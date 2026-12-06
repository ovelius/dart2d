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

    setUpAll(() async {
      world = await createTestWorld('a');
      byteWorld = world.byteWorld;
    });

    setUp(() {
      byteWorld.setWorldImage(
        world.imageIndex().imageFactory.createWithSize(400, 300),
      );
      while (!byteWorld.bedrockComputed()) {
        byteWorld.bedrockStep();
      }
    });

    test('returns a non-solid point within world bounds', () {
      byteWorld.fillRectAt(Vec2(0.0, 150.0), Vec2(400.0, 150.0), '#444444');

      final SpawnPointSelector selector =
          SpawnPointSelector(byteWorld, random: Random(42));
      final Vec2 playerSize = Vec2(42.0, 42.0);
      final Vec2 point = selector.selectSpawnPoint(playerSize);

      expect(point.x, inInclusiveRange(0.0, byteWorld.width - 1.0));
      expect(point.y, inInclusiveRange(0.0, byteWorld.height - 1.0));
      expect(byteWorld.isCanvasCollide(point.x.toInt(), point.y.toInt()),
          isFalse);
    });

    test('throws when the entire world is solid', () {
      byteWorld.fillRectAt(Vec2(0.0, 0.0), Vec2(400.0, 300.0), '#444444');

      final SpawnPointSelector selector =
          SpawnPointSelector(byteWorld, random: Random(1));
      expect(
        () => selector.selectSpawnPoint(Vec2(42.0, 42.0)),
        throwsA(anything),
      );
    });
  });
}
