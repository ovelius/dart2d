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
class Hyper extends WorldDamageProjectile {
  static const String COLOR = "#44e060";
  static const int EFFECTIVE_DISTANCE = 300;
  static const int DPS_BEAM = 30;
  static const int EXPLOSION_BEAM_DAMAGE = 15;
  static const double DEFAULT_BLAST_RADIUS = 75.0;
  static const double SOUND_LOOP = 1.0;
  static const List<String> SNAKE_COLORS = <String>[
    "#3ee866", // Emerald green
    "#ff594f", // Coral red
    "#ffd93d", // Golden yellow
    "#4cc9f0", // Sky blue
    "#b565ff", // Violet
    "#ff9233", // Tangerine
    "#2ec4b6", // Turquoise
    "#ff5ca8", // Hot pink
    "#b8f229", // Lime chartreuse
  ];

  List<LocalPlayerSprite> _spritesInDamageArea = [];
  int get bitingTargetCount => _spritesInDamageArea.length;
  double _time = 0.0;
  double _animAge = 0.0;
  bool _exploded = false;

  double _nextSound = 0.0;

  Hyper(WormWorld world, double x, double y, int imageId, ImageIndex imageIndex)
      : super(world, x, y, imageId, imageIndex);

  Hyper.createWithOwner(WormWorld world, LocalPlayerSprite owner, int damage, MovingSprite positionBase)
      : super(world, 0.0, 0.0, world.imageIndex().getImageIdByName("cake.png"), world.imageIndex()) {
    this.world = world;
    this.owner = owner;
    this.damage = damage;
    this.color = COLOR;
    double ownerSize = positionBase.size.sum() / 2;
    Vec2 positionCenter = positionBase.centerPoint();
    this.size = new Vec2(25.0, 25.0);
    this.position.x = positionCenter.x + cos(positionBase.angle) * ownerSize;
    this.position.y = positionCenter.y + sin(positionBase.angle) * ownerSize;
    this.velocity.x = cos(positionBase.angle);
    this.angle = positionBase.angle;
    this.velocity.y = sin(positionBase.angle);
    this.velocity = this.velocity.multiply(150.0);
    this.velocity = owner.velocity + this.velocity;
    this.spriteType = SpriteType.CUSTOM;
  }

  void _collectDamageSprites() {
    List<LocalPlayerSprite> spritesInDamageArea = [];
    for (PlayerInfoProto inf in world.network().gameState.playerInfoList()) {
      if (inf.spriteId != owner?.networkId) {
        Sprite? s = world.spriteIndex[inf.spriteId];
        if (s is LocalPlayerSprite && s.inGame()) {
          double dst = distanceTo(s);
          if (dst < EFFECTIVE_DISTANCE) {
            spritesInDamageArea.add(s);
          }
        }
      }
    }
    _spritesInDamageArea = spritesInDamageArea;
  }

  frame(double duration, int frameStep, [Vec2? gravity]) {
    _time += duration;
    _animAge += duration;
    _nextSound -= duration;
    int damage = (_time * DPS_BEAM).toInt();
    _time -= (damage / DPS_BEAM);
    _collectDamageSprites();
    if (_nextSound < 0) {
      _nextSound += SOUND_LOOP;
      world.playSoundAtSprite(this, Sound.SNAKE_CLOUD_LOOP, playSpriteId: true);
    }
    if (owner != null) {
      for (LocalPlayerSprite damageSprite in _spritesInDamageArea) {
        if (damageSprite.takesDamage(Mod.HYPER)) {
          damageSprite.takeDamage(damage, owner!, Mod.HYPER);
        }
      }
    }
    super.frame(duration, frameStep, gravity);
  }

  draw(CanvasRenderingContext2D context, bool debug) {
    context.save();
    final Vec2 center = centerPoint();
    final double lod = world.effectiveDetailScale;

    // 1. Subtle swirling mist beneath the crawling snake pit (20% tighter radius).
    final double cloudRadius = max(29.0, getRadius() * 2.9) * 0.80;
    if (lod > 0.35) {
      context.fillStyle = "rgba(46, 196, 110, 0.16)".toJS;
      context.beginPath();
      context.arc(center.x, center.y, cloudRadius * 1.12, 0, pi * 2.0);
      context.fill();
    }

    // 2. For nearby targets, a snake reaches out from the pit and bites them!
    int targetIdx = 0;
    for (LocalPlayerSprite sprite in _spritesInDamageArea) {
      if (sprite.inGame()) {
        final String snakeColor =
            SNAKE_COLORS[targetIdx % SNAKE_COLORS.length];
        _drawBitingSnake(context, center, sprite.centerPoint(), snakeColor, targetIdx);
        targetIdx++;
      }
    }

    super.draw(context, debug);

    // 3. Dense writhing snake pit: tightly packed multi-ring snakes crawling around each other.
    final int snakeCount = max(6, (SNAKE_COLORS.length * 2.5 * lod).round());
    final double orbitR = cloudRadius * 0.82;
    const int bodySegments = 7;
    context.lineCap = "round";
    context.lineJoin = "round";
    for (int i = 0; i < snakeCount; i++) {
      final String bodyColor = SNAKE_COLORS[i % SNAKE_COLORS.length];
      final double speed = 4.4 + (i % 4) * 0.75;
      final double phase = (2.0 * pi * i) / snakeCount;
      final double headTheta = _animAge * speed + phase;
      final double ringFrac = 0.24 + 0.64 * ((i % 4) / 3.0);
      final double ringR =
          orbitR * (ringFrac + 0.14 * sin(_animAge * 2.7 + i * 1.7));

      // Draw dark cartoon outline then colored snake body along the swirling pit.
      for (int pass = 0; pass < 2; pass++) {
        context.beginPath();
        for (int seg = bodySegments; seg >= 0; seg--) {
          final double t = seg / bodySegments;
          final double theta = headTheta - t * 1.15;
          final double wobble =
              sin(_animAge * 11.0 + i * 2.1 - seg * 0.9) * 2.6;
          final double r = max(2.0, ringR + wobble);
          final double px = center.x + cos(theta) * r;
          final double py = center.y + sin(theta) * r;
          if (seg == bodySegments) {
            context.moveTo(px, py);
          } else {
            context.lineTo(px, py);
          }
        }
        context.strokeStyle = (pass == 0 ? "#101820" : bodyColor).toJS;
        context.lineWidth = pass == 0 ? 5.6 : 3.2;
        context.stroke();
      }

      // Draw cartoon snake head + eyes + flicking forked tongue at headTheta.
      final double headWobble = sin(_animAge * 11.0 + i * 2.1) * 2.6;
      final double headR = max(2.0, ringR + headWobble);
      final double hx = center.x + cos(headTheta) * headR;
      final double hy = center.y + sin(headTheta) * headR;
      final double tangentAngle = headTheta + pi * 0.5;
      drawSnakeHead(context, hx, hy, tangentAngle, bodyColor,
          openMouth: false, phase: i.toDouble(), animAge: _animAge);
    }

    context.restore();
  }

  void _drawBitingSnake(
    CanvasRenderingContext2D context,
    Vec2 origin,
    Vec2 target,
    String bodyColor,
    int seedIndex,
  ) {
    final double dx = target.x - origin.x;
    final double dy = target.y - origin.y;
    final double dist = sqrt(dx * dx + dy * dy);
    if (dist < 1.0) return;
    final double dirAngle = atan2(dy, dx);
    final double nx = -dy / dist;
    final double ny = dx / dist;
    const int steps = 10;

    context.save();
    context.lineCap = "round";
    context.lineJoin = "round";
    for (int pass = 0; pass < 2; pass++) {
      context.beginPath();
      for (int s = 0; s <= steps; s++) {
        final double frac = s / steps;
        final double envelope = sin(frac * pi);
        final double wave = sin(frac * pi * 3.0 - _animAge * 16.0 + seedIndex) *
            10.0 *
            envelope;
        final double px = origin.x + dx * frac + nx * wave;
        final double py = origin.y + dy * frac + ny * wave;
        if (s == 0) {
          context.moveTo(px, py);
        } else {
          context.lineTo(px, py);
        }
      }
      context.strokeStyle = (pass == 0 ? "#101820" : bodyColor).toJS;
      context.lineWidth = pass == 0 ? 7.2 : 4.4;
      context.stroke();
    }
    drawSnakeHead(
      context,
      target.x,
      target.y,
      dirAngle,
      bodyColor,
      openMouth: true,
      phase: seedIndex.toDouble(),
      animAge: _animAge,
    );
    context.restore();
  }

  static void drawSnakeHead(
    CanvasRenderingContext2D context,
    double x,
    double y,
    double angle,
    String bodyColor, {
    required bool openMouth,
    required double phase,
    required double animAge,
  }) {
    context.save();
    context.translate(x, y);
    context.rotate(angle);

    if (openMouth) {
      // Animated biting jaws + tiny white fangs!
      final double jaw = 0.25 + 0.35 * (0.5 + 0.5 * sin(animAge * 24.0 + phase));
      for (final int side in <int>[-1, 1]) {
        context.save();
        context.rotate(side * jaw);
        context.fillStyle = bodyColor.toJS;
        context.strokeStyle = "#101820".toJS;
        context.lineWidth = 1.4;
        context.beginPath();
        context.ellipse(2.0, side * 1.4, 5.2, 2.3, 0, 0, pi * 2.0);
        context.fill();
        context.stroke();
        // Tiny fang.
        context.fillStyle = "#ffffff".toJS;
        context.beginPath();
        context.moveTo(4.2, side * 0.4);
        context.lineTo(5.6, -side * 1.2);
        context.lineTo(6.2, side * 0.6);
        context.closePath();
        context.fill();
        context.restore();
      }
    } else {
      // Flicking forked red tongue on crawling snakes.
      if (sin(animAge * 14.0 + phase * 1.9) > 0.1) {
        context.strokeStyle = "#ff2b4a".toJS;
        context.lineWidth = 1.2;
        context.beginPath();
        context.moveTo(4.0, 0);
        context.lineTo(7.4, 0);
        context.lineTo(9.0, -1.6);
        context.moveTo(7.4, 0);
        context.lineTo(9.0, 1.6);
        context.stroke();
      }
      context.fillStyle = bodyColor.toJS;
      context.strokeStyle = "#101820".toJS;
      context.lineWidth = 1.4;
      context.beginPath();
      context.ellipse(1.0, 0, 4.0, 2.8, 0, 0, pi * 2.0);
      context.fill();
      context.stroke();
    }

    // Two tiny cartoon eyes.
    context.fillStyle = "#ffffff".toJS;
    context.beginPath();
    context.arc(1.2, -1.5, 1.3, 0, pi * 2.0);
    context.arc(1.2, 1.5, 1.3, 0, pi * 2.0);
    context.fill();
    context.fillStyle = "#101820".toJS;
    context.beginPath();
    context.arc(1.6, -1.5, 0.7, 0, pi * 2.0);
    context.arc(1.6, 1.5, 0.7, 0, pi * 2.0);
    context.fill();

    context.restore();
  }

  drawSeed(CanvasRenderingContext2D ctx, num x,y,r) {
    num fractions = 3;
    num xM = r;
    num yM = r;
    num xStep = (xM - x) / fractions;
    num yStep = (yM - y) / fractions;
    for (int i = 0; i < fractions; i++) {
      num nextX = xStep * WorldDamageProjectile.random.nextDouble();
      num nextY = yStep * WorldDamageProjectile.random.nextDouble();
      ctx.globalAlpha = 1.0 - (i / fractions);
      drawPath(ctx, xM, yM, xM + nextX, yM + nextY);
      xM += nextX;
      yM += nextY;
    }
  }

  drawPath(CanvasRenderingContext2D ctx, num startX, startY, num destX, destY) {
    ctx.beginPath();
    ctx.moveTo(startX, startY);
    ctx.lineTo(destX, destY);
    ctx.stroke();
  }

  collide(MovingSprite? other, ByteWorld? world, int? direction) {
    if (networkType == NetworkType.REMOTE) {
      return;
    }
    if (other is PixelCollidable) {
      final int dir = (other as PixelCollidable).collisionDirectionFor(this);
      if (dir != 0) {
        handleWorldCollide(this.world.byteWorld, dir);
      }
      return;
    }
    if (owner != null && other != null && shouldDamageTarget(other) && other.takesDamage(Mod.HYPER)) {
      other.takeDamage(damage, owner!, Mod.HYPER);
      explode();
      return;
    }
    if (world != null && other == null) {
      explode();
    }
  }

  @override
  explode() {
    if (_exploded) {
      return;
    }
    _exploded = true;

    double blastRadius = max(radius, DEFAULT_BLAST_RADIUS);
    Vec2 blastCenter = centerPoint();

    if (owner != null) {
      world.explosionAtSprite(
        sprite: this,
        velocity: velocity.multiply(0.2),
        addParticles: false,
        damage: damage,
        radius: blastRadius,
        damageDoer: owner!,
        mod: Mod.HYPER,
      );
      // BFG-style tracer damage burst to enemies in range on detonation.
      _collectDamageSprites();
      for (LocalPlayerSprite target in _spritesInDamageArea) {
        if (target.takesDamage(Mod.HYPER)) {
          target.takeDamage(EXPLOSION_BEAM_DAMAGE, owner!, Mod.HYPER);
        }
      }
    }

    // Spawn the network-transferable BFG red energy explosion visual.
    HyperExplosion explosion = HyperExplosion.create(world, blastCenter, blastRadius * 2.2);
    explosion.spawn_sound = Sound.EXPLOSION_LARGE;
    world.addSprite(explosion);

    this.remove = true;
  }

  SpriteConstructor remoteRepresentation() {
    return SpriteConstructor.HYPER;
  }
}

/**
 * Network-transferable BFG-style neon red energy explosion spawned when a
 * Neon Blaster (Hyper) projectile detonates.
 */
class HyperExplosion extends MovingSprite {
  static const double DURATION = 0.65;
  static const int BOLT_COUNT = 14;

  late WormWorld world;
  double _age = 0.0;
  double maxRadius = 165.0;
  final List<ExplosionSpark> _plasmaSparks = [];

  HyperExplosion(this.world, double x, double y)
      : super(Vec2(x, y), Vec2(1.0, 1.0), SpriteType.CUSTOM) {
    this.color = Hyper.COLOR;
    this.collision = false;
    this.invisibleOutsideCanvas = false;
    this.fullFramesOverNetwork = 3;
    _initPlasmaSparks();
  }

  HyperExplosion.create(this.world, Vec2 center, this.maxRadius)
      : super(Vec2.copy(center), Vec2(1.0, 1.0), SpriteType.CUSTOM) {
    this.color = Hyper.COLOR;
    this.collision = false;
    this.invisibleOutsideCanvas = false;
    this.fullFramesOverNetwork = 3;
    _initPlasmaSparks();
  }

  void _initPlasmaSparks() {
    Random rng = WorldDamageProjectile.random;
    _plasmaSparks.clear();
    for (int i = 0; i < 20; i++) {
      double angle = rng.nextDouble() * 2.0 * pi;
      double speed = 120.0 + rng.nextDouble() * 260.0;
      _plasmaSparks.add(ExplosionSpark(
        0.0,
        0.0,
        cos(angle) * speed,
        sin(angle) * speed,
        DURATION * (0.5 + 0.5 * rng.nextDouble()),
      ));
    }
  }

  double get age => _age;

  @override
  int extraSendFlags() {
    return Sprite.FLAG_NO_GRAVITY | Sprite.FLAG_NO_MOVEMENTS;
  }

  @override
  ExtraSpriteData addExtraNetworkData() {
    return ExtraSpriteData()
      ..extraFloat.add(_age)
      ..extraFloat.add(maxRadius);
  }

  @override
  void parseExtraNetworkData(ExtraSpriteData data) {
    if (data.extraFloat.isNotEmpty) {
      double remoteAge = data.extraFloat[0];
      if (remoteAge > _age) {
        _age = remoteAge;
      }
    }
    if (data.extraFloat.length > 1 && data.extraFloat[1] > 0) {
      maxRadius = data.extraFloat[1];
    }
  }

  @override
  frame(double duration, int frameStep, [Vec2? gravity]) {
    _age += duration;
    double drag = max(0.0, 1.0 - duration * 2.2);
    for (ExplosionSpark s in _plasmaSparks) {
      if (s.life <= 0) continue;
      s.life -= duration;
      s.x += s.vx * duration;
      s.y += s.vy * duration;
      s.vx *= drag;
      s.vy *= drag;
    }
    if (networkType != NetworkType.REMOTE && _age >= DURATION) {
      this.remove = true;
    } else if (networkType == NetworkType.REMOTE && _age >= DURATION * 1.25) {
      // Fallback cleanup in case a spriteRemoval packet is dropped.
      this.remove = true;
    }
  }

  @override
  draw(CanvasRenderingContext2D context, bool debug) {
    double progress = (_age / DURATION).clamp(0.0, 1.0);
    if (progress >= 1.0) {
      return;
    }
    double alpha = 1.0 - progress;
    double easeOut = 1.0 - pow(1.0 - progress, 3).toDouble();
    double currentRadius = max(8.0, maxRadius * easeOut);
    Vec2 center = centerPoint();

    context.save();

    // 1. Expanding venomous green/teal cloud burst.
    double coreRadius = currentRadius * 0.85;
    if (world.effectiveDetailScale > 0.4) {
      CanvasGradient grad = context.createRadialGradient(
          center.x, center.y, 0, center.x, center.y, coreRadius);
      grad.addColorStop(0.0, "rgba(210, 255, 160, ${(alpha * 0.9).toStringAsFixed(2)})");
      grad.addColorStop(0.35, "rgba(62, 232, 102, ${(alpha * 0.75).toStringAsFixed(2)})");
      grad.addColorStop(0.7, "rgba(26, 140, 82, ${(alpha * 0.4).toStringAsFixed(2)})");
      grad.addColorStop(1.0, "rgba(18, 90, 52, 0)");
      context.fillStyle = grad;
    } else {
      context.fillStyle =
          "rgba(62, 232, 102, ${(alpha * 0.65).toStringAsFixed(2)})".toJS;
    }
    context.beginPath();
    context.arc(center.x, center.y, coreRadius, 0, pi * 2.0);
    context.fill();

    // 2. Outer + inner expanding shockwave rings.
    context.strokeStyle = "rgba(62, 232, 102, ${(alpha * 0.9).toStringAsFixed(2)})".toJS;
    context.lineWidth = 5.0 * alpha + 1.0;
    context.beginPath();
    context.arc(center.x, center.y, currentRadius, 0, pi * 2.0);
    context.stroke();

    context.strokeStyle = "rgba(255, 217, 61, ${(alpha * 0.8).toStringAsFixed(2)})".toJS;
    context.lineWidth = 2.2 * alpha + 0.5;
    context.beginPath();
    context.arc(center.x, center.y, currentRadius * 0.72, 0, pi * 2.0);
    context.stroke();

    // 3. Colorful snakes slithering outward from the blast center!
    final double lod = world.effectiveDetailScale;
    final int activeSnakes = max(4, (BOLT_COUNT * lod).round());
    final double snakeReach = currentRadius * 1.15;
    context.lineCap = "round";
    context.lineJoin = "round";
    for (int i = 0; i < activeSnakes; i++) {
      final double baseAngle = (2.0 * pi * i / activeSnakes);
      final double reach = snakeReach * (0.72 + 0.28 * ((i % 3) / 2.0));
      final String snakeColor =
          Hyper.SNAKE_COLORS[i % Hyper.SNAKE_COLORS.length];
      final double nx = -sin(baseAngle);
      final double ny = cos(baseAngle);
      context.globalAlpha = alpha;
      context.beginPath();
      context.moveTo(center.x, center.y);
      const int segments = 5;
      double prevX = center.x;
      double prevY = center.y;
      double endX = center.x;
      double endY = center.y;
      for (int s = 1; s <= segments; s++) {
        prevX = endX;
        prevY = endY;
        final double frac = s / segments;
        final double wave = sin(frac * pi * 2.5 - _age * 18.0 + i) * 6.5;
        endX = center.x + cos(baseAngle) * reach * frac + nx * wave;
        endY = center.y + sin(baseAngle) * reach * frac + ny * wave;
        context.lineTo(endX, endY);
      }
      context.strokeStyle = "#101820".toJS;
      context.lineWidth = 5.6 * alpha + 1.2;
      context.stroke();
      context.strokeStyle = snakeColor.toJS;
      context.lineWidth = 3.2 * alpha + 0.6;
      context.stroke();
      final double headAngle = atan2(endY - prevY, endX - prevX);
      Hyper.drawSnakeHead(context, endX, endY, headAngle, snakeColor,
          openMouth: true, phase: i.toDouble(), animAge: _age);
    }

    // 4. Brief biting-snake lunges to nearby players during initial burst.
    if (_age < 0.25) {
      double tracerAlpha = (1.0 - _age / 0.25).clamp(0.0, 1.0);
      context.globalAlpha = tracerAlpha;
      int idx = 0;
      for (PlayerInfoProto inf in world.network().gameState.playerInfoList()) {
        Sprite? s = world.spriteIndex[inf.spriteId];
        if (s is LocalPlayerSprite && s.inGame()) {
          Vec2 target = s.centerPoint();
          if ((target - center).sum() < Hyper.EFFECTIVE_DISTANCE) {
            final String col =
                Hyper.SNAKE_COLORS[idx % Hyper.SNAKE_COLORS.length];
            context.strokeStyle = col.toJS;
            context.lineWidth = 4.0 * tracerAlpha + 1.0;
            context.beginPath();
            context.moveTo(center.x, center.y);
            context.lineTo(target.x, target.y);
            context.stroke();
            idx++;
          }
        }
      }
    }

    // 5. Colorful venom sparks shooting outward.
    context.lineCap = "round";
    for (int i = 0; i < _plasmaSparks.length; i++) {
      final ExplosionSpark s = _plasmaSparks[i];
      if (s.life <= 0) continue;
      double sAlpha = (s.life / s.maxLife).clamp(0.0, 1.0);
      double sx = center.x + s.x;
      double sy = center.y + s.y;
      context.globalAlpha = sAlpha;
      context.strokeStyle =
          Hyper.SNAKE_COLORS[i % Hyper.SNAKE_COLORS.length].toJS;
      context.lineWidth = 2.0 + 2.0 * sAlpha;
      context.beginPath();
      context.moveTo(sx, sy);
      context.lineTo(sx - s.vx * 0.03, sy - s.vy * 0.03);
      context.stroke();
    }

    context.restore();
  }

  @override
  SpriteConstructor remoteRepresentation() {
    return SpriteConstructor.HYPER_EXPLOSION;
  }
}

