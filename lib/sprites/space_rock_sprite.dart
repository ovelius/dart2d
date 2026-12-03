import 'dart:js_interop';
import 'dart:math';

import 'package:dart2d/phys/vec2.dart';
import 'package:dart2d/sprites/pixel_masked_sprite.dart';
import 'package:dart2d/sprites/sprite_index.dart';
import 'package:dart2d/worlds/worm_world.dart';
import 'package:web/web.dart';

/// Large spinning lunar moonrock built on [PixelMaskedMovingSprite] with
/// terrain-matched regolith colors and rotated per-pixel collision.
class SpaceRockSprite extends PixelMaskedMovingSprite {
  static const int ROCK_SIZE = 216;
  static const double _ORIGIN = ROCK_SIZE / 2.0;

  static const List<double> _RADII_A = [
    88, 76, 92, 72, 84, 90, 74, 86, 78, 91, 80, 70
  ];
  static const List<double> _RADII_B = [
    72, 60, 76, 65, 58, 74, 68, 56, 72, 64
  ];

  final int? _initialVariant;
  int? _syncedVariant;

  SpaceRockSprite(
    WormWorld world,
    double x,
    double y, {
    int? variant,
  })  : _initialVariant = variant,
        super(world, x, y, ROCK_SIZE, ROCK_SIZE) {
    velocity = Vec2.ZERO;
    angle = 0.0;
  }

  int get variant => _initialVariant ?? _syncedVariant ?? ((networkId ?? 0) & 1);

  @override
  int get extraNetworkVariant => variant;

  @override
  void applyExtraNetworkVariant(int v) {
    if (_initialVariant == null && _syncedVariant != v) {
      _syncedVariant = v;
      resetCachedMaskAndCanvas();
    }
  }

  double get _spinSpeed => variant == 0 ? 0.35 : -0.52;

  @override
  String get maskCacheKey => 'lunar_moonrock_v2_$variant';

  @override
  bool get useRotationForMask => true;

  @override
  bool get isDestructible => true;

  @override
  void drawMaskFrame(CanvasRenderingContext2D ctx, double frameTime) {
    _drawRock(ctx, _ORIGIN, _ORIGIN, 0.0);
  }

  void _drawRock(
      CanvasRenderingContext2D ctx, double cx, double cy, double rot) {
    final List<double> radii = variant == 0 ? _RADII_A : _RADII_B;
    final int count = radii.length;

    ctx.save();
    ctx.translate(cx, cy);
    ctx.rotate(rot);

    // Jagged moonrock silhouette.
    ctx.beginPath();
    for (int i = 0; i < count; i++) {
      final double a = (i / count) * pi * 2.0;
      final double r = radii[i];
      final double px = cos(a) * r;
      final double py = sin(a) * r;
      if (i == 0) {
        ctx.moveTo(px, py);
      } else {
        ctx.lineTo(px, py);
      }
    }
    ctx.closePath();

    // Warm lunar regolith palette matching _generateLunar terrain.
    final CanvasGradient grad = ctx.createLinearGradient(-75, -75, 75, 75);
    if (variant == 0) {
      grad.addColorStop(0.0, '#f2efd8');
      grad.addColorStop(0.35, '#d8d6c2');
      grad.addColorStop(0.7, '#aba998');
      grad.addColorStop(1.0, '#78766a');
    } else {
      grad.addColorStop(0.0, '#e8e5ce');
      grad.addColorStop(0.4, '#c9c6b0');
      grad.addColorStop(0.75, '#9e9c8c');
      grad.addColorStop(1.0, '#6e6c61');
    }
    ctx.fillStyle = grad;
    ctx.fill();

    // Sunlit ridge highlight & cheese-moon craters clipped inside rock.
    ctx.save();
    ctx.clip();
    ctx.strokeStyle = 'rgba(255, 252, 232, 0.52)'.toJS;
    ctx.lineWidth = 6.0;
    ctx.beginPath();
    ctx.arc(-16, -16, variant == 0 ? 72 : 56, pi * 0.95, pi * 1.75);
    ctx.stroke();

    final List<List<double>> craters = variant == 0
        ? const [
            [-28.0, -22.0, 17.0],
            [30.0, -14.0, 13.0],
            [8.0, 34.0, 19.0],
            [-36.0, 26.0, 11.0],
            [38.0, 22.0, 9.0],
          ]
        : const [
            [-20.0, -16.0, 14.0],
            [22.0, 12.0, 15.0],
            [-10.0, 26.0, 10.0],
            [18.0, -24.0, 8.5],
          ];
    for (final List<double> c in craters) {
      ctx.fillStyle = 'rgba(92, 90, 84, 0.55)'.toJS;
      ctx.beginPath();
      ctx.arc(c[0], c[1], c[2], 0, pi * 2.0);
      ctx.fill();
      ctx.strokeStyle = 'rgba(255, 252, 232, 0.48)'.toJS;
      ctx.lineWidth = 2.4;
      ctx.beginPath();
      ctx.arc(c[0], c[1], c[2] * 0.88, 0.1 * pi, 0.95 * pi);
      ctx.stroke();
    }
    ctx.restore();

    // Crisp regolith outline matching terrain outlineColor (#36363d).
    ctx.strokeStyle = '#36363d'.toJS;
    ctx.lineWidth = 3.5;
    ctx.beginPath();
    for (int i = 0; i < count; i++) {
      final double a = (i / count) * pi * 2.0;
      final double r = radii[i];
      final double px = cos(a) * r;
      final double py = sin(a) * r;
      if (i == 0) {
        ctx.moveTo(px, py);
      } else {
        ctx.lineTo(px, py);
      }
    }
    ctx.closePath();
    ctx.stroke();

    ctx.restore();
  }

  @override
  frame(double duration, int frames, [Vec2? gravity]) {
    animTime += duration;
    if (!remoteControlled()) {
      velocity = Vec2.ZERO;
      // Keep angle in [0, 2*pi) so Sprite.draw never interprets > 2*pi as flip.
      angle = (angle + _spinSpeed * duration) % (pi * 2.0);
      if (angle < 0.0) {
        angle += pi * 2.0;
      }
    }
    super.frame(duration, frames, null);
  }

  @override
  draw(CanvasRenderingContext2D context, bool debug) {
    super.draw(context, debug);
    final HTMLCanvasElement? cached = destructibleCanvas;
    if (cached != null) {
      context.save();
      context.translate(position.x + size.x / 2.0, position.y + size.y / 2.0);
      context.rotate(angle);
      context.drawImage(cached, -size.x / 2.0, -size.y / 2.0);
      context.restore();
    } else {
      _drawRock(
        context,
        position.x + size.x / 2.0,
        position.y + size.y / 2.0,
        angle,
      );
    }
  }

  @override
  SpriteConstructor remoteRepresentation() {
    return SpriteConstructor.SPACE_ROCK;
  }
}
