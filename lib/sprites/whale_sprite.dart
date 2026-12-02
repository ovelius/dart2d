import 'package:dart2d/phys/vec2.dart';
import 'package:dart2d/sprites/pixel_masked_sprite.dart';
import 'package:dart2d/sprites/sprite_index.dart';
import 'package:dart2d/worlds/world_generator.dart';
import 'package:dart2d/worlds/worm_world.dart';
import 'package:web/web.dart';

/// Foreground swimming Ocean whale built on [PixelMaskedMovingSprite].
class WhaleSprite extends PixelMaskedMovingSprite {
  static const double WHALE_SCALE = 1.05;
  static const int MASK_WIDTH = 264;
  static const int MASK_HEIGHT = 120;
  static const double LOCAL_ORIGIN_X = 132.0; // Exact MASK_WIDTH / 2 for mirroring.
  static const double LOCAL_ORIGIN_Y = 58.0;
  static const int MASK_FRAMES = 8;
  static const double SWIM_SPEED = 42.0;
  static const double BOB_AMPLITUDE = 14.0;
  static const double BOB_FREQ = 1.1;
  static const double TAIL_CYCLE_FREQ = 2.6;

  WhaleSprite(WormWorld world, double x, double y)
      : super(world, x, y, MASK_WIDTH, MASK_HEIGHT) {
    velocity = Vec2(SWIM_SPEED, 0.0);
    angle = 0.0;
  }

  @override
  String get maskCacheKey => 'ocean_whale';

  @override
  double get maskOriginX => LOCAL_ORIGIN_X;

  @override
  double get maskOriginY => LOCAL_ORIGIN_Y;

  @override
  int get maskFrameCount => MASK_FRAMES;

  @override
  double get maskCycleFreq => TAIL_CYCLE_FREQ;

  @override
  void drawMaskFrame(CanvasRenderingContext2D ctx, double frameTime) {
    WorldGenerator.drawCartoonWhale(
      ctx,
      LOCAL_ORIGIN_X,
      LOCAL_ORIGIN_Y,
      WHALE_SCALE,
      frameTime,
      facingLeft: false,
      includeBubbles: false,
    );
  }

  @override
  frame(double duration, int frames, [Vec2? gravity]) {
    stepPatrolMotion(
      duration,
      frames,
      speed: SWIM_SPEED,
      bobAmplitude: BOB_AMPLITUDE,
      bobFreq: BOB_FREQ,
    );
  }

  @override
  draw(CanvasRenderingContext2D context, bool debug) {
    super.draw(context, debug);
    context.save();
    WorldGenerator.drawCartoonWhale(
      context,
      position.x + size.x / 2.0,
      position.y + size.y / 2.0,
      WHALE_SCALE,
      animTime,
      facingLeft: isFacingLeft,
      includeBubbles: false,
    );
    context.restore();
  }

  @override
  SpriteConstructor remoteRepresentation() {
    return SpriteConstructor.WHALE;
  }
}
