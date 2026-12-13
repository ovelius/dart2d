import 'dart:js_interop';
import 'dart:math';

import 'package:dart2d/phys/vec2.dart';
import 'package:dart2d/res/sounds.dart';
import 'package:dart2d/sprites/sprites.dart';
import 'package:dart2d/worlds/worm_world.dart';
import 'package:web/web.dart';

/// Destructible, patrolling Sewer Crocodile that stalks the underground
/// sewer corridors of the City map and chomps players in reach.
class SewerCrocSprite extends PixelMaskedMovingSprite {
  static const int CROC_WIDTH = 128;
  static const int CROC_HEIGHT = 44;
  static const double PATROL_SPEED = 58.0;
  static const int BITE_DAMAGE = 35;
  static const double BITE_COOLDOWN_SEC = 1.0;

  double _biteCooldown = 0.0;

  SewerCrocSprite(WormWorld world, double x, double y)
      : super(world, x, y, CROC_WIDTH, CROC_HEIGHT) {
    velocity = Vec2(PATROL_SPEED, 0.0);
    angle = 0.0;
  }

  @override
  String get maskCacheKey => 'city_sewer_croc_v1';

  @override
  bool get isDestructible => true;

  @override
  void drawMaskFrame(CanvasRenderingContext2D ctx, double frameTime) {
    _drawCroc(ctx, maskOriginX, maskOriginY);
  }

  void _drawCroc(CanvasRenderingContext2D ctx, double cx, double cy) {
    ctx.save();
    ctx.translate(cx, cy);

    // Serrated ridged tail.
    ctx.fillStyle = '#15803d'.toJS;
    ctx.strokeStyle = '#052e16'.toJS;
    ctx.lineWidth = 2.4;
    ctx.beginPath();
    ctx.moveTo(-26, -6);
    ctx.lineTo(-62, 2);
    ctx.lineTo(-26, 12);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Scaly green torso + yellow armored belly plates.
    ctx.fillStyle = '#16a34a'.toJS;
    ctx.beginPath();
    ctx.ellipse(-2, 4, 34, 14, 0, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#fde047'.toJS;
    ctx.beginPath();
    ctx.ellipse(-2, 11, 26, 5.5, 0, 0, pi);
    ctx.fill();

    // Back scutes / ridges.
    ctx.fillStyle = '#14532d'.toJS;
    for (final double sx in const [-24.0, -12.0, 0.0, 12.0]) {
      ctx.beginPath();
      ctx.moveTo(sx - 5, -9);
      ctx.lineTo(sx, -16);
      ctx.lineTo(sx + 5, -9);
      ctx.closePath();
      ctx.fill();
    }

    // Long toothy snout & snapping jaws (+x).
    ctx.fillStyle = '#16a34a'.toJS;
    ctx.beginPath();
    ctx.roundRect(22, -6, 38, 12, 5.0.toJS);
    ctx.fill();
    ctx.stroke();
    ctx.beginPath();
    ctx.roundRect(22, 5, 34, 8, 4.0.toJS);
    ctx.fill();
    ctx.stroke();
    // Sharp white teeth!
    ctx.fillStyle = '#ffffff'.toJS;
    for (final double tx in const [28.0, 36.0, 44.0, 52.0]) {
      ctx.beginPath();
      ctx.moveTo(tx - 2, 5);
      ctx.lineTo(tx, 10);
      ctx.lineTo(tx + 2, 5);
      ctx.fill();
    }

    // Glowing yellow eye + royal sewer gold crown!
    ctx.fillStyle = '#facc15'.toJS;
    ctx.beginPath();
    ctx.arc(24, -8, 4.5, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#0f172a'.toJS;
    ctx.fillRect(24, -10, 1.8, 4.5);

    ctx.fillStyle = '#eab308'.toJS;
    ctx.beginPath();
    ctx.moveTo(14, -12);
    ctx.lineTo(16, -20);
    ctx.lineTo(20, -15);
    ctx.lineTo(24, -21);
    ctx.lineTo(28, -12);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Stubby clawed legs.
    ctx.fillStyle = '#15803d'.toJS;
    for (final double lx in const [-18.0, 14.0]) {
      ctx.beginPath();
      ctx.roundRect(lx - 5, 11, 10, 10, 3.0.toJS);
      ctx.fill();
      ctx.stroke();
    }
    ctx.restore();
  }

  @override
  frame(double duration, int frames, [Vec2? gravity]) {
    animTime += duration;
    if (!remoteControlled()) {
      _biteCooldown = max(0.0, _biteCooldown - duration);
      final double minX = world.byteWorld.width * 0.11;
      final double maxX =
          max(minX + 40.0, world.byteWorld.width * 0.94 - CROC_WIDTH);
      if (position.x <= minX) {
        swimDir = 1.0;
      } else if (position.x >= maxX) {
        swimDir = -1.0;
      }
      velocity.x = swimDir * PATROL_SPEED;
      velocity.y = 0.0;
      angle = swimDir < 0 ? pi : 0.0;
      super.frame(duration, frames, null);

      if (_biteCooldown <= 0.0) {
        _tryBitePlayers();
      }
    } else {
      super.frame(duration, frames, null);
    }
  }

  void _tryBitePlayers() {
    for (final int id in world.spriteIndex.spriteIds()) {
      final Sprite? s = world.spriteIndex[id];
      if (s is! LocalPlayerSprite ||
          s.remove ||
          !s.inGame() ||
          !s.takesDamage(Mod.SEWER_CROC)) {
        continue;
      }
      if (!overlapsSpritePerPixel(s)) {
        continue;
      }
      _biteCooldown = BITE_COOLDOWN_SEC;
      s.takeDamage(BITE_DAMAGE, s, Mod.SEWER_CROC);
      final double pushDir =
          s.centerPoint().x >= (position.x + CROC_WIDTH * 0.5) ? 1.0 : -1.0;
      s.velocity.x = pushDir * 170.0;
      s.velocity.y = min(s.velocity.y, -140.0);
      world.playSoundAtSprite(s, Sound.THUD);
      break;
    }
  }

  @override
  draw(CanvasRenderingContext2D context, bool debug) {
    super.draw(context, debug);
    if (!drawDestructibleCanvas(context, mirror: isFacingLeft)) {
      context.save();
      context.translate(position.x + size.x / 2.0, position.y + size.y / 2.0);
      if (isFacingLeft) {
        context.scale(-1.0, 1.0);
      }
      _drawCroc(context, 0.0, 0.0);
      context.restore();
    }
  }

  @override
  SpriteConstructor remoteRepresentation() => SpriteConstructor.SEWER_CROC;
}
