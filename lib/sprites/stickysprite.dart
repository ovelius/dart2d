
import 'movingsprite.dart';
import 'sprite.dart';
import 'package:dart2d/phys/vec2.dart';
import 'package:dart2d/res/imageindex.dart';
import 'package:web/web.dart';

/*
 * A sprite that follows the position of another sprite. 
 */
class StickySprite extends MovingSprite {
 
  late Sprite stickTo;

  StickySprite(Sprite stickTo, int imageId, ImageIndex imageIndex, int lifeTime) :
      super.imageBasedSprite(stickTo.position, imageId, imageIndex) {
    this.stickTo = stickTo;
    this.collision = false;
    this.lifeTime = lifeTime;
  }

  frame(double duration, int frames, [Vec2? gravity]) {
    setCenter(stickTo.centerPoint());
    super.frame(duration, frames);
  }

  @override
  draw(CanvasRenderingContext2D context, bool debug) {
    // Re-sync to stickTo's current render position (e.g. during interpolated draw).
    setCenter(stickTo.centerPoint());
    super.draw(context, debug);
  }
}