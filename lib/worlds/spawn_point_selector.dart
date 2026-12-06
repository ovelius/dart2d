import 'dart:math';

import 'package:dart2d/phys/vec2.dart';
import 'package:dart2d/sprites/sprites.dart';
import 'package:dart2d/worlds/byteworld.dart';
import 'package:dart2d/worlds/worm_world.dart';

/// Selects safe, well-spaced spawn positions for players in a [ByteWorld].
class SpawnPointSelector {
  final ByteWorld byteWorld;
  final Random _random;

  SpawnPointSelector(this.byteWorld, {Random? random})
      : _random = random ?? Random();

  /// Selects a spawn point for a player of [playerSize] in [world], avoiding
  /// active in-game players.
  static Vec2 findForWorld(WormWorld world, [Vec2? playerSize]) {
    final Vec2 size = playerSize ?? LocalPlayerSprite.DEFAULT_PLAYER_SIZE;
    final List<Vec2> avoidPositions = <Vec2>[];
    try {
      for (final int id in world.spriteIndex.spriteIds()) {
        final Sprite? s = world.spriteIndex[id];
        if (s is LocalPlayerSprite && s.inGame() && s != world.playerSprite) {
          avoidPositions.add(s.centerPoint());
        }
      }
    } catch (_) {}
    return SpawnPointSelector(world.byteWorld)
        .selectSpawnPoint(size, avoidPositions: avoidPositions);
  }

  /// Selects a spawn position for [playerSize] in [byteWorld].
  Vec2 selectSpawnPoint(
    Vec2 playerSize, {
    List<Vec2> avoidPositions = const <Vec2>[],
  }) {
    assert(byteWorld.byteWorldReady());
    final int w = byteWorld.width;
    final int h = byteWorld.height;
    final int safeMaxY = max(1, h - playerSize.y.ceil() - 10);
    for (int i = 0; i < 50; i++) {
      final int yBound = i < 40 ? safeMaxY : h;
      final Vec2 point = Vec2(
        _random.nextInt(w).toDouble(),
        _random.nextInt(yBound).toDouble(),
      );
      if (!byteWorld.isCanvasCollide(point.x.toInt(), point.y.toInt())) {
        return point;
      }
    }
    throw "Unable to find random not solid location!";
  }
}
