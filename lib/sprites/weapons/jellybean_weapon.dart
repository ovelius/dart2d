import 'dart:js_interop';
import 'dart:math';

import 'package:dart2d/net/state_updates.pb.dart';
import 'package:dart2d/phys/vec2.dart';
import 'package:dart2d/res/imageindex.dart';
import 'package:dart2d/res/sounds.dart';
import 'package:dart2d/sprites/sprites.dart';
import 'package:dart2d/worlds/byteworld.dart';
import 'package:dart2d/worlds/worm_world.dart';
import 'package:web/web.dart';
class _JellybeanFlavor {
  final String base;
  final String light;
  final String dark;
  final String rim;
  final String trailRgb;
  final String? speckle;

  const _JellybeanFlavor(
      this.base, this.light, this.dark, this.rim, this.trailRgb,
      [this.speckle]);
}

/**
 * Glossy, tumbling, bouncing candy jellybean fired by the Jellybean Jet.
 * Draws a curved kidney-bean silhouette with 3D candy shading, sugar glaze
 * highlight, elastic bounce squash-and-stretch, and a colorful jet streak.
 */
class JellybeanProjectile extends WorldDamageProjectile {
  static const int MAX_TRAIL = 6;
  static const List<_JellybeanFlavor> FLAVORS = [
    // Cherry Red
    _JellybeanFlavor("#ff2846", "#ff99ac", "#b00b24", "#660413", "255, 55, 85"),
    // Tangerine Orange
    _JellybeanFlavor("#ff8414", "#ffd185", "#ba4a00", "#6e2900", "255, 145, 35"),
    // Buttered Lemon Yellow (speckled)
    _JellybeanFlavor("#ffe124", "#fff8b0", "#c79a00", "#785c00", "255, 228, 55", "#d48800"),
    // Juicy Lime Green (speckled)
    _JellybeanFlavor("#38db3d", "#b0ffa8", "#158520", "#094f11", "65, 225, 70", "#13701a"),
    // Blueberry Blue
    _JellybeanFlavor("#268bff", "#a3d6ff", "#0d4cb0", "#062b69", "50, 150, 255"),
    // Grape Purple
    _JellybeanFlavor("#9b3dff", "#ddb5ff", "#5a14a6", "#350866", "165, 80, 255"),
    // Bubblegum Pink (speckled)
    _JellybeanFlavor("#ff4db5", "#ffb8e2", "#b51674", "#6b0943", "255, 95, 190", "#bd1578"),
    // Mint Berry Teal
    _JellybeanFlavor("#1fd9b8", "#a8fff0", "#0c806c", "#054a3e", "45, 220, 190"),
  ];

  int flavorIndex = 0;
  double _bounceSquash = 0.0;
  double _prevVelX = 0.0;
  double _prevVelY = 0.0;
  bool _hasPrevVel = false;
  bool _popSpawned = false;
  final List<Vec2> _trail = [];

  JellybeanProjectile(
      WormWorld world, double x, double y, int imageId, ImageIndex imageIndex)
      : super(world, x, y, imageId, imageIndex) {
    this.spriteType = SpriteType.CUSTOM;
    this.size = Vec2(8.0, 6.0);
    this.gravityAffect = 0.1;
    this.bounche = 0.99;
    this.radius = -1.0;
    this.health = 5;
    this.showCounter = false;
    this.mod = Mod.TV;
    this.color = FLAVORS[0].base;
  }

  JellybeanProjectile.createWithOwner(
      WormWorld world, LocalPlayerSprite owner, int damage, MovingSprite positionBase)
      : super.createWithOwner(world, owner, damage,
            positionBase: positionBase, size: Vec2(8.0, 6.0)) {
    Random rng = WorldDamageProjectile.random;
    this.flavorIndex = rng.nextInt(FLAVORS.length);
    this.color = FLAVORS[flavorIndex].base;
    this.mod = Mod.TV;
    this.spriteType = SpriteType.CUSTOM;
    this.explodeAfter = 15.0;
    this.health = 5;
    this.spawn_sound = Sound.BLUBB;
    this.gravityAffect = 0.1;
    this.bounche = 0.99;
    this.radius = -1.0;
    this.showCounter = false;

    // Pressurized jet stream with centered cone spread and lively speed variance.
    double speedScale = 0.78 + rng.nextDouble() * 0.18;
    this.velocity = this.velocity.multiply(speedScale);
    double sum = this.velocity.sum();
    this.velocity.x += (rng.nextDouble() - 0.5) * sum / 5.5;
    this.velocity.y += (rng.nextDouble() - 0.5) * sum / 5.5;

    // Lively candy tumble spin.
    double spinSign = rng.nextBool() ? 1.0 : -1.0;
    this.rotationVelocity = spinSign * (7.0 + rng.nextDouble() * 8.0);
  }

  @override
  handleWorldCollide(ByteWorld world, int direction) {
    super.handleWorldCollide(world, direction);
    _bounceSquash = 1.0;
    Random rng = WorldDamageProjectile.random;
    double spinSign = rotationVelocity >= 0 ? -1.0 : 1.0;
    rotationVelocity = spinSign * (6.0 + rng.nextDouble() * 10.0);
  }

  @override
  frame(double duration, int frameStep, [Vec2? gravity]) {
    super.frame(duration, frameStep, gravity);

    // Detect sharp velocity reversals so remote clients also play bounce squash.
    if (_hasPrevVel &&
        ((_prevVelX * velocity.x < -100.0) || (_prevVelY * velocity.y < -100.0))) {
      _bounceSquash = 1.0;
    }
    _prevVelX = velocity.x;
    _prevVelY = velocity.y;
    _hasPrevVel = true;

    if (_bounceSquash > 0.0) {
      _bounceSquash = max(0.0, _bounceSquash - duration * 7.5);
    }
  }

  void _traceBeanPath(CanvasRenderingContext2D context, double rx, double ry) {
    context.beginPath();
    context.moveTo(0, -ry);
    context.bezierCurveTo(rx * 0.62, -ry, rx, -ry * 0.65, rx, 0);
    context.bezierCurveTo(rx, ry * 0.62, rx * 0.84, ry * 0.96, rx * 0.48, ry * 0.92);
    context.bezierCurveTo(rx * 0.22, ry * 0.88, rx * 0.16, ry * 0.44, 0, ry * 0.44);
    context.bezierCurveTo(-rx * 0.16, ry * 0.44, -rx * 0.22, ry * 0.88, -rx * 0.48, ry * 0.92);
    context.bezierCurveTo(-rx * 0.84, ry * 0.96, -rx, ry * 0.62, -rx, 0);
    context.bezierCurveTo(-rx, -ry * 0.65, -rx * 0.62, -ry, 0, -ry);
    context.closePath();
  }

  @override
  draw(CanvasRenderingContext2D context, bool debug) {
    _JellybeanFlavor flavor = FLAVORS[flavorIndex % FLAVORS.length];
    Vec2 center = centerPoint();
    recordTrailPoint(_trail, center, MAX_TRAIL);

    double fadeAlpha = 1.0;
    if (explodeAfter != null && explodeAfter! < 0.35) {
      fadeAlpha = (explodeAfter! / 0.35).clamp(0.0, 1.0);
    }

    context.save();
    context.globalAlpha = fadeAlpha;

    // 1. Vibrant candy-jet motion streak behind moving jellybeans.
    double speedSq = velocity.x * velocity.x + velocity.y * velocity.y;
    if (_trail.length >= 2 && speedSq > 1600.0) {
      context.lineCap = "round";
      context.lineJoin = "round";
      for (int i = 1; i < _trail.length; i++) {
        double frac = i / _trail.length;
        Vec2 p0 = _trail[i - 1];
        Vec2 p1 = _trail[i];
        context.strokeStyle =
            "rgba(${flavor.trailRgb}, ${(frac * 0.48 * fadeAlpha).toStringAsFixed(2)})".toJS;
        context.lineWidth = 1.5 + 4.8 * frac;
        context.beginPath();
        context.moveTo(p0.x, p0.y);
        context.lineTo(p1.x, p1.y);
        context.stroke();
      }
      // Subtle glossy white speed-core inside the jet streak at high speed.
      if (speedSq > 25000.0) {
        Vec2 tail = _trail[_trail.length - 2];
        context.strokeStyle =
            "rgba(255, 255, 255, ${(0.35 * fadeAlpha).toStringAsFixed(2)})".toJS;
        context.lineWidth = 1.8;
        context.beginPath();
        context.moveTo(tail.x, tail.y);
        context.lineTo(center.x, center.y);
        context.stroke();
      }
    }

    // 2. Plump curved 3D jellybean body with bounce squash-and-stretch.
    context.translate(center.x, center.y);
    context.rotate(angle);
    if (_bounceSquash > 0.01) {
      double wave = sin(_bounceSquash * pi);
      context.scale(1.0 + 0.24 * wave, 1.0 - 0.20 * wave);
    }

    double rx = max(6.8, size.x * 0.85);
    double ry = max(4.3, size.y * 0.72);

    _traceBeanPath(context, rx, ry);

    // Translucent glossy candy gradient.
    CanvasGradient bodyGrad = context.createRadialGradient(
        -rx * 0.25, -ry * 0.38, ry * 0.12, 0, ry * 0.08, rx * 1.15);
    bodyGrad.addColorStop(0.0, flavor.light);
    bodyGrad.addColorStop(0.42, flavor.base);
    bodyGrad.addColorStop(1.0, flavor.dark);
    context.fillStyle = bodyGrad;
    context.fill();

    // Gourmet candy speckles on speckled flavors (clipped inside the bean).
    if (flavor.speckle != null) {
      context.save();
      context.clip();
      context.fillStyle = flavor.speckle!.toJS;
      context.globalAlpha = fadeAlpha * 0.65;
      for (List<double> dot in [
        [-rx * 0.36, ry * 0.25, 1.1],
        [rx * 0.18, -ry * 0.05, 0.95],
        [rx * 0.48, ry * 0.32, 1.05],
        [-rx * 0.05, ry * 0.16, 0.85],
      ]) {
        context.beginPath();
        context.arc(dot[0], dot[1], dot[2], 0, pi * 2.0);
        context.fill();
      }
      context.restore();
    }

    // Soft translucent underside bounce-light.
    context.strokeStyle =
        "rgba(255, 255, 255, ${(0.22 * fadeAlpha).toStringAsFixed(2)})".toJS;
    context.lineWidth = 1.0;
    context.lineCap = "round";
    context.beginPath();
    context.moveTo(-rx * 0.58, ry * 0.58);
    context.quadraticCurveTo(-rx * 0.35, ry * 0.72, -rx * 0.18, ry * 0.55);
    context.moveTo(rx * 0.18, ry * 0.55);
    context.quadraticCurveTo(rx * 0.35, ry * 0.72, rx * 0.58, ry * 0.58);
    context.stroke();

    // Crisp cartoon candy rim outline.
    _traceBeanPath(context, rx, ry);
    context.strokeStyle = flavor.rim.toJS;
    context.lineWidth = 1.15;
    context.stroke();

    // Signature glossy white sugar-glaze highlight along the upper arch.
    context.strokeStyle =
        "rgba(255, 255, 255, ${(0.85 * fadeAlpha).toStringAsFixed(2)})".toJS;
    context.lineWidth = 1.75;
    context.lineCap = "round";
    context.beginPath();
    context.moveTo(-rx * 0.44, -ry * 0.36);
    context.quadraticCurveTo(0, -ry * 0.72, rx * 0.42, -ry * 0.36);
    context.stroke();

    // Bright pinpoint specular sparkle on the left shoulder.
    context.fillStyle =
        "rgba(255, 255, 255, ${(0.95 * fadeAlpha).toStringAsFixed(2)})".toJS;
    context.beginPath();
    context.arc(-rx * 0.56, -ry * 0.16, 1.15, 0, pi * 2.0);
    context.fill();

    context.restore();

    if (debug) {
      super.draw(context, true);
    }
  }

  @override
  void onRemove() {
    if (_popSpawned) return;
    _popSpawned = true;
    world.addSprite(JellybeanPopEffect(
      centerPoint(),
      velocity,
      FLAVORS[flavorIndex % FLAVORS.length],
    ));
  }

  @override
  SpriteConstructor remoteRepresentation() {
    return SpriteConstructor.JELLYBEAN;
  }

  @override
  ExtraSpriteData addExtraNetworkData() {
    ExtraSpriteData data = super.addExtraNetworkData();
    data.extraInt.add(flavorIndex);
    return data;
  }

  @override
  void parseExtraNetworkData(ExtraSpriteData data) {
    super.parseExtraNetworkData(data);
    if (data.extraInt.length > 3) {
      flavorIndex = data.extraInt[3].abs() % FLAVORS.length;
      color = FLAVORS[flavorIndex].base;
    }
  }
}

class CandyShard {
  double x;
  double y;
  double vx;
  double vy;
  double angle;
  double spin;
  double w;
  double h;
  double life;
  double maxLife;
  String fill;

  CandyShard(this.x, this.y, this.vx, this.vy, this.angle, this.spin, this.w,
      this.h, this.maxLife, this.fill)
      : life = maxLife;
}

/**
 * Local visual candy-pop burst spawned whenever a JellybeanProjectile is hit,
 * destroyed, or expires (triggered on all peers via Sprite.onRemove()).
 */
class JellybeanPopEffect extends MovingSprite {
  static const double DURATION = 0.42;
  final _JellybeanFlavor flavor;
  double _age = 0.0;
  final List<CandyShard> _shards = [];
  final List<ExplosionSpark> _sparkles = [];

  JellybeanPopEffect(Vec2 center, Vec2 baseVelocity, this.flavor)
      : super(Vec2.copy(center), Vec2(1.0, 1.0), SpriteType.CUSTOM) {
    this.networkType = NetworkType.LOCAL_ONLY;
    this.collision = false;
    this.invisibleOutsideCanvas = false;

    Random rng = WorldDamageProjectile.random;
    final List<String> shardColors = [flavor.base, flavor.light, flavor.dark];
    for (int i = 0; i < 10; i++) {
      double a = (2.0 * pi * i / 10.0) + (rng.nextDouble() - 0.5) * 0.5;
      double speed = 70.0 + rng.nextDouble() * 145.0;
      _shards.add(CandyShard(
        center.x,
        center.y,
        cos(a) * speed + baseVelocity.x * 0.2,
        sin(a) * speed - 35.0 + baseVelocity.y * 0.2,
        rng.nextDouble() * 2.0 * pi,
        (rng.nextBool() ? 1.0 : -1.0) * (6.0 + rng.nextDouble() * 10.0),
        3.2 + rng.nextDouble() * 3.0,
        2.0 + rng.nextDouble() * 2.0,
        DURATION * (0.65 + 0.35 * rng.nextDouble()),
        shardColors[i % shardColors.length],
      ));
    }
    for (int i = 0; i < 4; i++) {
      double a = (2.0 * pi * i / 4.0) + rng.nextDouble() * 0.8;
      double speed = 55.0 + rng.nextDouble() * 85.0;
      _sparkles.add(ExplosionSpark(
        center.x,
        center.y,
        cos(a) * speed,
        sin(a) * speed - 20.0,
        DURATION * (0.55 + 0.4 * rng.nextDouble()),
      ));
    }
  }

  @override
  frame(double dt, int frameStep, [Vec2? gravity]) {
    _age += dt;
    double drag = max(0.0, 1.0 - dt * 2.4);
    double gravY = gravity != null ? gravity.y * 0.8 : 240.0;
    for (CandyShard s in _shards) {
      if (s.life <= 0) continue;
      s.life -= dt;
      s.x += s.vx * dt;
      s.y += s.vy * dt;
      s.vx *= drag;
      s.vy = s.vy * drag + gravY * dt;
      s.angle += s.spin * dt;
    }
    for (ExplosionSpark sp in _sparkles) {
      if (sp.life <= 0) continue;
      sp.life -= dt;
      sp.x += sp.vx * dt;
      sp.y += sp.vy * dt;
      sp.vx *= drag;
      sp.vy *= drag;
    }
    if (_age >= DURATION) {
      this.remove = true;
    }
  }

  @override
  draw(CanvasRenderingContext2D context, bool debug) {
    if (_age >= DURATION) return;
    Vec2 center = centerPoint();

    context.save();

    // 1. Snappy candy-colored pop ring & bright center flash.
    if (_age < 0.22) {
      double rt = (_age / 0.22).clamp(0.0, 1.0);
      double ease = 1.0 - pow(1.0 - rt, 3).toDouble();
      double alpha = 1.0 - rt;

      context.strokeStyle =
          "rgba(${flavor.trailRgb}, ${(alpha * 0.9).toStringAsFixed(2)})".toJS;
      context.lineWidth = 2.6 * alpha + 0.7;
      context.beginPath();
      context.arc(center.x, center.y, 4.0 + 18.0 * ease, 0, pi * 2.0);
      context.stroke();

      if (_age < 0.11) {
        double ft = 1.0 - (_age / 0.11);
        context.fillStyle =
            "rgba(255, 255, 255, ${(ft * 0.9).toStringAsFixed(2)})".toJS;
        context.beginPath();
        context.arc(center.x, center.y, 4.5 + 4.5 * (1.0 - ft), 0, pi * 2.0);
        context.fill();
      }
    }

    // 2. Tumbling glossy candy shell shards with crisp outlines.
    for (CandyShard s in _shards) {
      if (s.life <= 0) continue;
      double alpha = (s.life / s.maxLife).clamp(0.0, 1.0);
      context.save();
      context.translate(s.x, s.y);
      context.rotate(s.angle);
      context.globalAlpha = alpha;
      context.fillStyle = s.fill.toJS;
      context.strokeStyle = flavor.rim.toJS;
      context.lineWidth = 0.9;
      context.beginPath();
      context.ellipse(0, 0, s.w * 0.55, s.h * 0.55, 0, 0, pi * 2.0);
      context.fill();
      context.stroke();
      // Tiny sugar glint.
      context.fillStyle = "rgba(255, 255, 255, 0.8)".toJS;
      context.beginPath();
      context.arc(-s.w * 0.18, -s.h * 0.18, 0.75, 0, pi * 2.0);
      context.fill();
      context.restore();
    }

    // 3. Crisp 4-point sugar-glaze sparkles.
    for (ExplosionSpark sp in _sparkles) {
      if (sp.life <= 0) continue;
      double alpha = (sp.life / sp.maxLife).clamp(0.0, 1.0);
      double r = 3.5 * alpha + 1.0;
      context.save();
      context.translate(sp.x, sp.y);
      context.globalAlpha = alpha;
      context.fillStyle = "#ffffff".toJS;
      context.beginPath();
      context.moveTo(0, -r);
      context.lineTo(r * 0.32, -r * 0.32);
      context.lineTo(r, 0);
      context.lineTo(r * 0.32, r * 0.32);
      context.lineTo(0, r);
      context.lineTo(-r * 0.32, r * 0.32);
      context.lineTo(-r, 0);
      context.lineTo(-r * 0.32, -r * 0.32);
      context.closePath();
      context.fill();
      context.restore();
    }

    context.restore();
  }
}

