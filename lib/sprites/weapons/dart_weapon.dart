import 'dart:js_interop';
import 'dart:math';

import 'package:dart2d/phys/vec2.dart';
import 'package:dart2d/res/imageindex.dart';
import 'package:dart2d/res/sounds.dart';
import 'package:dart2d/sprites/sprites.dart';
import 'package:dart2d/worlds/byteworld.dart';
import 'package:dart2d/worlds/worm_world.dart';
import 'package:web/web.dart';
/**
 * Dart gun projectile that noses along its flight arc and plays a crisp
 * stick-twang + metallic spark impact effect on removal across all peers.
 */
class DartProjectile extends WorldDamageProjectile {
  bool _impactSpawned = false;

  DartProjectile(
      WormWorld world, double x, double y, int imageId, ImageIndex imageIndex)
      : super(world, x, y, imageId, imageIndex) {
    this.mod = Mod.DARTGUN;
  }

  DartProjectile.createWithOwner(
      WormWorld world, LocalPlayerSprite owner, int damage, MovingSprite positionBase)
      : super.createWithOwner(world, owner, damage,
            positionBase: positionBase, size: new Vec2(20.0, 6.0)) {
    Random rng = WorldDamageProjectile.random;
    this.mod = Mod.DARTGUN;
    double sum = this.velocity.sum();
    this.velocity.x = this.velocity.x + rng.nextDouble() * sum / 8;
    this.velocity.y = this.velocity.y + rng.nextDouble() * sum / 8;
    this.gravityAffect = 0.3;
    this.setImage(world.imageIndex().getImageIdByName("dart.png"), 1);
    this.radius = 2.0;
    this.spawn_sound = Sound.DARTGUN;
    alignAngleWithVelocity(minSpeedSq: 0.0);
  }

  @override
  frame(double duration, int frameStep, [Vec2? gravity]) {
    super.frame(duration, frameStep, gravity);
    alignAngleWithVelocity();
  }

  @override
  collide(MovingSprite? other, ByteWorld? world, int? direction) {
    if (networkType == NetworkType.REMOTE || remove) {
      return;
    }
    if (other is WorldDamageProjectile && !other.remove) {
      // Never intercept own projectiles unless destroying own hunter shark.
      if (!shouldDamageTarget(other)) {
        return;
      }
      if (other is HunterSharkProjectile || other is PencilYetiProjectile) {
        if (owner != null && other.takesDamage(Mod.DARTGUN)) {
          other.takeDamage(damage, owner!, Mod.DARTGUN);
          this.remove = true;
        }
        return;
      }
      if (other is DartProjectile ||
          other is BrickBuilder ||
          other is HomingBeeProjectile ||
          other is HedgehogQuillProjectile ||
          other is PigeonStrikeFlare) {
        other.remove = true;
      } else {
        if (other.owner != null) {
          other.explode();
        }
        other.remove = true;
      }
      this.remove = true;
      return;
    }
    super.collide(other, world, direction);
  }

  @override
  void onRemove() {
    if (_impactSpawned) return;
    _impactSpawned = true;
    world.addSprite(DartImpactEffect(
      world,
      centerPoint(),
      angle,
      velocity,
      size,
      imageId,
    ));
  }

  @override
  SpriteConstructor remoteRepresentation() {
    return SpriteConstructor.DART;
  }
}

/**
 * Local visual impact effect spawned when a DartProjectile hits and is removed:
 * brief stuck-dart twang wobble + metallic tip sparks + dust puff + flight flecks.
 */
class DartImpactEffect extends MovingSprite {
  static const double DURATION = 0.44;
  final WormWorld world;
  final double impactAngle;
  final Vec2 dartSize;
  final int dartImageId;
  double _age = 0.0;
  final List<ExplosionSpark> _sparks = [];
  final List<CandyShard> _flecks = [];
  final List<ExplosionPuff> _dust = [];

  DartImpactEffect(this.world, Vec2 center, this.impactAngle, Vec2 impactVel,
      this.dartSize, this.dartImageId)
      : super(Vec2.copy(center), Vec2(1.0, 1.0), SpriteType.CUSTOM) {
    this.networkType = NetworkType.LOCAL_ONLY;
    this.collision = false;
    this.invisibleOutsideCanvas = false;

    Random rng = WorldDamageProjectile.random;
    // Tip of the dart sits half a dart-length forward along impactAngle.
    double tipX = center.x + cos(impactAngle) * (dartSize.x * 0.45);
    double tipY = center.y + sin(impactAngle) * (dartSize.x * 0.45);
    double backAngle = impactAngle + pi;

    // 6 crisp metallic ricochet sparks spraying back from the steel tip.
    for (int i = 0; i < 6; i++) {
      double a = backAngle + (rng.nextDouble() - 0.5) * 1.65;
      double speed = 85.0 + rng.nextDouble() * 140.0;
      _sparks.add(ExplosionSpark(
        tipX,
        tipY,
        cos(a) * speed,
        sin(a) * speed - 20.0,
        0.16 + rng.nextDouble() * 0.14,
      ));
    }

    // 3 tiny impact dust puffs at the tip.
    for (int i = 0; i < 3; i++) {
      double a = backAngle + (rng.nextDouble() - 0.5) * 1.4;
      double speed = 22.0 + rng.nextDouble() * 32.0;
      _dust.add(ExplosionPuff(
        tipX,
        tipY,
        cos(a) * speed,
        sin(a) * speed - 10.0,
        4.5 + rng.nextDouble() * 3.5,
        0.0,
        false,
      ));
    }

    // 3 tiny red/yellow dart-flight flecks kicking off near the tail.
    double tailX = center.x - cos(impactAngle) * (dartSize.x * 0.3);
    double tailY = center.y - sin(impactAngle) * (dartSize.x * 0.3);
    const List<String> fleckColors = ["#e62e2e", "#ffd629", "#c7ccd4"];
    for (int i = 0; i < 3; i++) {
      double a = backAngle + (rng.nextDouble() - 0.5) * 1.8;
      double speed = 45.0 + rng.nextDouble() * 75.0;
      _flecks.add(CandyShard(
        tailX,
        tailY,
        cos(a) * speed,
        sin(a) * speed - 30.0,
        rng.nextDouble() * 2.0 * pi,
        (rng.nextBool() ? 1.0 : -1.0) * (8.0 + rng.nextDouble() * 10.0),
        3.2,
        1.8,
        0.24 + rng.nextDouble() * 0.16,
        fleckColors[i % fleckColors.length],
      ));
    }
  }

  @override
  frame(double dt, int frameStep, [Vec2? gravity]) {
    _age += dt;
    double drag = max(0.0, 1.0 - dt * 3.2);
    double gravY = gravity != null ? gravity.y * 0.75 : 220.0;
    for (ExplosionSpark s in _sparks) {
      if (s.life <= 0) continue;
      s.life -= dt;
      s.x += s.vx * dt;
      s.y += s.vy * dt;
      s.vx *= drag;
      s.vy = s.vy * drag + gravY * dt;
    }
    for (ExplosionPuff d in _dust) {
      d.x += d.vx * dt;
      d.y += d.vy * dt;
      d.vx *= drag;
      d.vy = d.vy * drag - 10.0 * dt;
    }
    for (CandyShard f in _flecks) {
      if (f.life <= 0) continue;
      f.life -= dt;
      f.x += f.vx * dt;
      f.y += f.vy * dt;
      f.vx *= drag;
      f.vy = f.vy * drag + gravY * dt;
      f.angle += f.spin * dt;
    }
    if (_age >= DURATION) {
      this.remove = true;
    }
  }

  @override
  draw(CanvasRenderingContext2D context, bool debug) {
    if (_age >= DURATION) return;
    Vec2 center = centerPoint();
    double tipX = center.x + cos(impactAngle) * (dartSize.x * 0.45);
    double tipY = center.y + sin(impactAngle) * (dartSize.x * 0.45);

    context.save();

    // 1. Subtle impact dust puffs at the dart tip.
    if (_age < 0.30) {
      double dt = (_age / 0.30).clamp(0.0, 1.0);
      double alpha = (1.0 - dt) * 0.45;
      context.fillStyle = "rgba(220, 215, 205, ${alpha.toStringAsFixed(2)})".toJS;
      for (ExplosionPuff d in _dust) {
        double r = d.maxRadius * (0.45 + 0.65 * dt);
        context.beginPath();
        context.arc(d.x, d.y, r, 0, pi * 2.0);
        context.fill();
      }
    }

    // 2. Stuck dart briefly vibrating/twanging around its steel tip before fading out!
    double dartAlpha = _age < 0.24
        ? 1.0
        : (1.0 - ((_age - 0.24) / (DURATION - 0.24))).clamp(0.0, 1.0);
    if (dartAlpha > 0.02) {
      double wobble = sin(_age * 62.0) * exp(-_age * 8.5) * 0.30;
      context.save();
      context.globalAlpha = dartAlpha;
      context.translate(tipX, tipY);
      context.rotate(impactAngle + wobble);
      bool drewImg = false;
      if (dartImageId >= 0) {
        HTMLImageElement img = world.imageIndex().getImageById(dartImageId);
        if (img.width > 0 && img.height > 0) {
          // Draw dart anchored at its right-hand tip (x = 0).
          context.drawImage(
            img,
            0,
            0,
            img.width,
            img.height,
            -dartSize.x,
            -dartSize.y / 2.0,
            dartSize.x,
            dartSize.y,
          );
          drewImg = true;
        }
      }
      if (!drewImg) {
        context.strokeStyle = "#d9dee6".toJS;
        context.lineWidth = 2.0;
        context.beginPath();
        context.moveTo(-dartSize.x, 0);
        context.lineTo(0, 0);
        context.stroke();
      }
      context.restore();
    }

    // 3. Tiny flight flecks kicking off.
    for (CandyShard f in _flecks) {
      if (f.life <= 0) continue;
      double alpha = (f.life / f.maxLife).clamp(0.0, 1.0);
      context.save();
      context.translate(f.x, f.y);
      context.rotate(f.angle);
      context.globalAlpha = alpha;
      context.fillStyle = f.fill.toJS;
      context.fillRect(-f.w / 2.0, -f.h / 2.0, f.w, f.h);
      context.restore();
    }

    // 4. Metallic tip ping ring & ricochet sparks.
    context.globalCompositeOperation = "lighter";
    if (_age < 0.14) {
      double pt = (_age / 0.14).clamp(0.0, 1.0);
      double pa = 1.0 - pt;
      context.strokeStyle =
          "rgba(255, 240, 175, ${(pa * 0.9).toStringAsFixed(2)})".toJS;
      context.lineWidth = 1.8 * pa + 0.5;
      context.beginPath();
      context.arc(tipX, tipY, 2.5 + 10.0 * pt, 0, pi * 2.0);
      context.stroke();
    }

    context.lineCap = "round";
    for (ExplosionSpark s in _sparks) {
      if (s.life <= 0) continue;
      double alpha = (s.life / s.maxLife).clamp(0.0, 1.0);
      context.strokeStyle =
          "rgba(255, ${(190 + 65 * alpha).toInt()}, 110, ${alpha.toStringAsFixed(2)})".toJS;
      context.lineWidth = 1.2 + 1.2 * alpha;
      context.beginPath();
      context.moveTo(s.x, s.y);
      context.lineTo(s.x - s.vx * 0.022, s.y - s.vy * 0.022);
      context.stroke();
    }

    context.restore();
  }
}

