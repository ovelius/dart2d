import 'dart:js_interop';
import 'dart:math';

import 'package:dart2d/phys/vec2.dart';
import 'package:dart2d/res/imageindex.dart';
import 'package:dart2d/sprites/sprites.dart';
import 'package:dart2d/worlds/byteworld.dart';
import 'package:dart2d/worlds/worm_world.dart';
import 'package:web/web.dart';
class BananaCake extends WorldDamageProjectile {
  @override
  MovementType get movementType => MovementType.BOUNCING;

  double _age = 0.0;
  double _bounceSquash = 0.0;
  double _prevVelX = 0.0;
  double _prevVelY = 0.0;
  bool _hasPrevVel = false;

  BananaCake(WormWorld world, double x, double y, int imageId, ImageIndex imageIndex)
      : super(world, x, y, imageId, imageIndex) {
    this.spriteType = SpriteType.CUSTOM;
    this.size = new Vec2(26.0, 22.0);
    this.mod = Mod.BANANA;
  }

  BananaCake.createWithOwner(WormWorld world, LocalPlayerSprite owner, int damage, MovingSprite positionBase)
      : super(world, 0.0, 0.0, world.imageIndex().getImageIdByName("cake.png"), world.imageIndex()) {
    this.world = world;
    this.owner = owner;
    this.damage = damage;
    this.mod = Mod.BANANA;
    Vec2 ownerCenter = owner.centerPoint();
    this.size = new Vec2(26.0, 22.0);
    this.position.x = ownerCenter.x - size.x / 2;
    this.position.y = ownerCenter.y - size.y / 2;
    this.spriteType = SpriteType.CUSTOM;
    this.velocity.x = cos(positionBase.angle);
    this.velocity.y = sin(positionBase.angle);
    this.velocity = this.velocity.multiply(300.0);
    this.velocity = owner.velocity + this.velocity;
  }

  @override
  handleWorldCollide(ByteWorld world, int direction) {
    super.handleWorldCollide(world, direction);
    _bounceSquash = 1.0;
  }

  @override
  frame(double duration, int frameStep, [Vec2? gravity]) {
    _age += duration;
    super.frame(duration, frameStep, gravity);

    if (_hasPrevVel &&
        ((_prevVelX * velocity.x < -80.0) || (_prevVelY * velocity.y < -80.0))) {
      _bounceSquash = 1.0;
    }
    _prevVelX = velocity.x;
    _prevVelY = velocity.y;
    _hasPrevVel = true;

    if (_bounceSquash > 0.0) {
      _bounceSquash = max(0.0, _bounceSquash - duration * 6.5);
    }
  }

  void _drawMiniBanana(CanvasRenderingContext2D context, double x, double y,
      double scale, double rot) {
    context.save();
    context.translate(x, y);
    context.rotate(rot);
    context.scale(scale, scale);

    context.beginPath();
    context.moveTo(-6.5, -1.0);
    context.bezierCurveTo(-3.0, 4.8, 3.5, 4.8, 6.8, -1.4);
    context.bezierCurveTo(3.5, 1.5, -2.5, 1.6, -6.5, -1.0);
    context.closePath();

    CanvasGradient grad = context.createRadialGradient(-1.0, 0.5, 0.5, 0.0, 1.0, 7.0);
    grad.addColorStop(0.0, "#fff8ad");
    grad.addColorStop(0.45, "#ffe026");
    grad.addColorStop(1.0, "#cf8f00");
    context.fillStyle = grad;
    context.fill();
    context.strokeStyle = "#663f00".toJS;
    context.lineWidth = 0.9;
    context.stroke();

    // Glossy jellybean-style highlight along banana curve.
    context.strokeStyle = "rgba(255, 255, 255, 0.85)".toJS;
    context.lineWidth = 1.0;
    context.lineCap = "round";
    context.beginPath();
    context.moveTo(-3.0, 1.2);
    context.quadraticCurveTo(0.2, 2.7, 3.4, 1.0);
    context.stroke();

    // Dark brown stem & tip.
    context.fillStyle = "#593006".toJS;
    context.beginPath();
    context.arc(6.5, -1.3, 1.1, 0, pi * 2.0);
    context.arc(-6.4, -0.9, 0.9, 0, pi * 2.0);
    context.fill();

    context.restore();
  }

  @override
  draw(CanvasRenderingContext2D context, bool debug) {
    Vec2 center = centerPoint();

    context.save();

    // Countdown timer above the pancake.
    if (explodeAfter != null && showCounter) {
      context.fillStyle = "#ffffff".toJS;
      context.strokeStyle = "#2b1604".toJS;
      context.lineWidth = 2.5;
      context.font = "bold 11px Arial";
      String txt = max(0, explodeAfter!.ceil()).toString();
      context.strokeText(txt, center.x - 4, position.y - 6);
      context.fillText(txt, center.x - 4, position.y - 6);
    }

    context.translate(center.x, center.y);

    // Subtle rock with horizontal velocity + elastic bounce squash + pre-detonation pulse.
    double tilt = (velocity.x * 0.0012).clamp(-0.28, 0.28);
    context.rotate(tilt);

    double sx = 1.0;
    double sy = 1.0;
    if (_bounceSquash > 0.01) {
      double wave = sin(_bounceSquash * pi);
      sx += 0.22 * wave;
      sy -= 0.18 * wave;
    }
    double urgency = explodeAfter != null ? ((1.2 - explodeAfter!) / 1.2).clamp(0.0, 1.0) : 0.0;
    if (urgency > 0.0) {
      double pulse = sin(_age * (18.0 + 22.0 * urgency)) * 0.08 * urgency;
      sx += pulse;
      sy += pulse;
    }
    context.scale(sx, sy);

    double rx = size.x * 0.56; // ~14.5px wide pancake
    double ry = size.y * 0.30; // ~6.6px ellipse height

    // 1. Bottom pancake in the stack.
    context.fillStyle = "#c97a26".toJS;
    context.strokeStyle = "#5c2c07".toJS;
    context.lineWidth = 1.2;
    context.beginPath();
    context.ellipse(0, 4.8, rx * 0.96, ry, 0, 0, pi * 2.0);
    context.fill();
    context.stroke();

    // Fluffy pale-golden batter rim on bottom pancake.
    context.fillStyle = "#f2c87d".toJS;
    context.beginPath();
    context.ellipse(0, 3.2, rx * 0.95, ry * 0.92, 0, 0, pi * 2.0);
    context.fill();
    context.stroke();

    // 2. Top pancake in the stack.
    context.fillStyle = "#f2c87d".toJS;
    context.beginPath();
    context.ellipse(0, 0.8, rx, ry, 0, 0, pi * 2.0);
    context.fill();
    context.stroke();

    // Rich griddled golden-brown top surface.
    CanvasGradient topGrad = context.createRadialGradient(-rx * 0.22, -2.5, 1.0, 0, -0.5, rx * 1.1);
    topGrad.addColorStop(0.0, "#f5be5b");
    topGrad.addColorStop(0.55, "#d68224");
    topGrad.addColorStop(1.0, "#9c4e0e");
    context.fillStyle = topGrad;
    context.beginPath();
    context.ellipse(0, -0.6, rx * 0.94, ry * 0.88, 0, 0, pi * 2.0);
    context.fill();

    // Subtle pancake griddle pores.
    context.fillStyle = "rgba(115, 52, 8, 0.45)".toJS;
    for (List<double> pore in [
      [-rx * 0.45, -1.0, 0.9],
      [rx * 0.48, -0.6, 0.85],
      [rx * 0.22, 1.8, 0.75],
      [-rx * 0.18, 2.2, 0.8],
    ]) {
      context.beginPath();
      context.arc(pore[0], pore[1], pore[2], 0, pi * 2.0);
      context.fill();
    }

    // 3. Glossy amber maple syrup pool & drips over the rim.
    context.fillStyle = "rgba(155, 62, 6, 0.88)".toJS;
    context.beginPath();
    context.ellipse(0, -1.0, rx * 0.62, ry * 0.52, 0, 0, pi * 2.0);
    context.fill();
    // Syrup drips cascading down the front edge.
    context.lineCap = "round";
    context.strokeStyle = "rgba(155, 62, 6, 0.9)".toJS;
    context.lineWidth = 2.6;
    context.beginPath();
    context.moveTo(-rx * 0.36, 1.0);
    context.lineTo(-rx * 0.36, 5.2);
    context.moveTo(rx * 0.28, 1.5);
    context.lineTo(rx * 0.28, 6.4);
    context.stroke();
    // Glossy syrup highlight.
    context.strokeStyle = "rgba(255, 200, 120, 0.65)".toJS;
    context.lineWidth = 1.0;
    context.beginPath();
    context.moveTo(-rx * 0.30, -2.4);
    context.quadraticCurveTo(0, -3.5, rx * 0.26, -2.2);
    context.stroke();

    // 4. Melting pat of butter.
    context.fillStyle = "#fff199".toJS;
    context.strokeStyle = "#c99618".toJS;
    context.lineWidth = 0.85;
    context.beginPath();
    context.roundRect(-3.8, -4.4, 7.6, 4.4, 1.4.toJS);
    context.fill();
    context.stroke();

    // 5. Banana coin slices + glossy mini bananas right on top of the pancake!
    for (List<double> slice in [
      [-6.6, -2.0],
      [6.4, -1.8],
    ]) {
      context.fillStyle = "#fff5b8".toJS;
      context.strokeStyle = "#d9a21b".toJS;
      context.lineWidth = 0.9;
      context.beginPath();
      context.ellipse(slice[0], slice[1], 3.4, 2.0, 0, 0, pi * 2.0);
      context.fill();
      context.stroke();
      context.fillStyle = "#c48c2b".toJS;
      context.beginPath();
      context.arc(slice[0], slice[1], 0.7, 0, pi * 2.0);
      context.fill();
    }

    // Two glossy mini bananas perched proudly on top!
    _drawMiniBanana(context, -3.2, -5.6, 0.95, -0.35);
    _drawMiniBanana(context, 3.6, -5.2, 0.92, 0.32);

    // 6. Sizzling bomb fuse & crackling spark on top.
    context.strokeStyle = "#8a6238".toJS;
    context.lineWidth = 1.8;
    context.lineCap = "round";
    context.beginPath();
    context.moveTo(0, -6.5);
    context.quadraticCurveTo(2.5, -11.5, 6.2, -11.2);
    context.stroke();

    // Flickering fuse spark.
    double sparkPhase = _age * (24.0 + 30.0 * urgency);
    double sparkR = 2.6 + sin(sparkPhase) * 1.1 + urgency * 1.6;
    context.save();
    context.globalCompositeOperation = "lighter";
    context.fillStyle = "#ff8811".toJS;
    context.beginPath();
    context.arc(6.5, -11.2, sparkR * 1.5, 0, pi * 2.0);
    context.fill();
    context.fillStyle = "#fff6b0".toJS;
    context.beginPath();
    context.arc(6.5, -11.2, sparkR * 0.75, 0, pi * 2.0);
    context.fill();
    context.restore();

    context.restore();

    if (debug) {
      super.draw(context, true);
    }
  }

  @override
  explode() {
    world.explosionAtSprite(
        sprite: this, velocity: velocity.multiply(0.2),
        addParticles: particlesOnExplode,
        damage: damage, radius: radius, damageDoer: owner!, mod: Mod.BANANA);
    Random rng = WorldDamageProjectile.random;
    const int bananaCount = 9;
    for (int i = 0; i < bananaCount; i++) {
      double angle = (2.0 * pi * i / bananaCount) + (rng.nextDouble() - 0.5) * 0.45;
      double speed = 420.0 + rng.nextDouble() * 140.0;
      Vec2 burstVel = Vec2(
        cos(angle) * speed + velocity.x * 0.35,
        sin(angle) * speed - 70.0 + velocity.y * 0.35,
      );
      BananaClusterProjectile banana = BananaClusterProjectile.createFromPancake(
        world,
        this.owner!,
        centerPoint(),
        burstVel,
      );
      world.addSprite(banana);
    }
    this.remove = true;
  }

  @override
  SpriteConstructor remoteRepresentation() {
    return SpriteConstructor.BANANA_PANCAKE;
  }
}

/**
 * Glossy, tumbling cartoon banana cluster bomblet spawned when BananaCake explodes.
 * Styled to match JellybeanProjectile with crisp outlines, 3D candy-like yellow shading,
 * curved white specular glaze highlight, and a sunny golden motion streak.
 */
class BananaClusterProjectile extends WorldDamageProjectile {
  static const int MAX_TRAIL = 6;
  final List<Vec2> _trail = [];

  BananaClusterProjectile(
      WormWorld world, double x, double y, int imageId, ImageIndex imageIndex)
      : super(world, x, y, imageId, imageIndex) {
    this.spriteType = SpriteType.CUSTOM;
    this.size = new Vec2(14.0, 9.0);
    this.mod = Mod.BANANA;
    this.color = "#ffe026";
  }

  BananaClusterProjectile.createFromPancake(
      WormWorld world, LocalPlayerSprite owner, Vec2 origin, Vec2 burstVelocity)
      : super(world, origin.x, origin.y, world.imageIndex().getImageIdByName("banana.png"),
            world.imageIndex()) {
    Random rng = WorldDamageProjectile.random;
    this.world = world;
    this.owner = owner;
    this.damage = 30;
    this.mod = Mod.BANANA;
    this.spriteType = SpriteType.CUSTOM;
    this.color = "#ffe026";
    this.size = new Vec2(14.0, 9.0);
    this.setCenter(origin);
    this.velocity = Vec2.copy(burstVelocity);
    this.angle = rng.nextDouble() * 2.0 * pi;
    double spinSign = rng.nextBool() ? 1.0 : -1.0;
    this.rotationVelocity = spinSign * (11.0 + rng.nextDouble() * 9.0);
    this.radius = 40.0;
  }

  void _traceBananaPath(CanvasRenderingContext2D context, double rx, double ry) {
    context.beginPath();
    // Outer convex belly of the banana.
    context.moveTo(-rx, -ry * 0.32);
    context.bezierCurveTo(-rx * 0.48, ry * 1.15, rx * 0.52, ry * 1.15, rx, -ry * 0.38);
    // Right stem tip cap.
    context.bezierCurveTo(rx * 1.04, -ry * 0.62, rx * 0.84, -ry * 0.78, rx * 0.66, -ry * 0.62);
    // Inner concave arch of the banana.
    context.bezierCurveTo(rx * 0.28, ry * 0.24, -rx * 0.28, ry * 0.24, -rx * 0.72, -ry * 0.56);
    // Left blossom tip cap.
    context.bezierCurveTo(-rx * 0.90, -ry * 0.68, -rx * 1.04, -ry * 0.50, -rx, -ry * 0.32);
    context.closePath();
  }

  @override
  draw(CanvasRenderingContext2D context, bool debug) {
    Vec2 center = centerPoint();
    recordTrailPoint(_trail, center, MAX_TRAIL);

    context.save();

    // 1. Vibrant sunny-yellow motion streak behind flying bananas (matching jellybean jet style).
    double speedSq = velocity.x * velocity.x + velocity.y * velocity.y;
    if (_trail.length >= 2 && speedSq > 1600.0) {
      context.lineCap = "round";
      context.lineJoin = "round";
      for (int i = 1; i < _trail.length; i++) {
        double frac = i / _trail.length;
        Vec2 p0 = _trail[i - 1];
        Vec2 p1 = _trail[i];
        context.strokeStyle = "rgba(255, 224, 42, ${(frac * 0.45).toStringAsFixed(2)})".toJS;
        context.lineWidth = 1.6 + 4.4 * frac;
        context.beginPath();
        context.moveTo(p0.x, p0.y);
        context.lineTo(p1.x, p1.y);
        context.stroke();
      }
      if (speedSq > 25000.0) {
        Vec2 tail = _trail[_trail.length - 2];
        context.strokeStyle = "rgba(255, 255, 235, 0.38)".toJS;
        context.lineWidth = 1.6;
        context.beginPath();
        context.moveTo(tail.x, tail.y);
        context.lineTo(center.x, center.y);
        context.stroke();
      }
    }

    // 2. Plump glossy cartoon banana body (matching JellybeanProjectile shading & sheen).
    context.translate(center.x, center.y);
    context.rotate(angle);

    double rx = max(8.8, size.x * 0.65);
    double ry = max(5.2, size.y * 0.58);

    _traceBananaPath(context, rx, ry);

    // 3D glossy sunny banana gradient.
    CanvasGradient grad = context.createRadialGradient(
        -rx * 0.15, ry * 0.05, ry * 0.15, 0, ry * 0.25, rx * 1.15);
    grad.addColorStop(0.0, "#fff9b0");
    grad.addColorStop(0.42, "#ffe024");
    grad.addColorStop(1.0, "#cf8f00");
    context.fillStyle = grad;
    context.fill();

    // Subtle banana ridge contour.
    context.strokeStyle = "rgba(190, 128, 0, 0.45)".toJS;
    context.lineWidth = 0.9;
    context.lineCap = "round";
    context.beginPath();
    context.moveTo(-rx * 0.62, -ry * 0.15);
    context.quadraticCurveTo(0, ry * 0.72, rx * 0.62, -ry * 0.18);
    context.stroke();

    // Crisp cartoon dark-brown rim outline.
    _traceBananaPath(context, rx, ry);
    context.strokeStyle = "#663e00".toJS;
    context.lineWidth = 1.2;
    context.stroke();

    // Dark-brown woody stem & blossom nubs on both tips.
    context.fillStyle = "#593006".toJS;
    context.beginPath();
    context.arc(rx * 0.84, -ry * 0.52, 1.5, 0, pi * 2.0);
    context.fill();
    context.beginPath();
    context.arc(-rx * 0.86, -ry * 0.44, 1.2, 0, pi * 2.0);
    context.fill();

    // Signature jellybean-style curved glossy white specular highlight & sparkle dot.
    context.strokeStyle = "rgba(255, 255, 255, 0.88)".toJS;
    context.lineWidth = 1.6;
    context.lineCap = "round";
    context.beginPath();
    context.moveTo(-rx * 0.46, ry * 0.28);
    context.quadraticCurveTo(0.0, ry * 0.68, rx * 0.44, ry * 0.24);
    context.stroke();

    context.fillStyle = "rgba(255, 255, 255, 0.95)".toJS;
    context.beginPath();
    context.arc(-rx * 0.58, ry * 0.08, 1.1, 0, pi * 2.0);
    context.fill();

    context.restore();

    if (debug) {
      super.draw(context, true);
    }
  }

  @override
  SpriteConstructor remoteRepresentation() {
    return SpriteConstructor.BANANA;
  }
}

