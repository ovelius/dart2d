import 'dart:js_interop';
import 'dart:math';

import 'package:dart2d/net/state_updates.pb.dart';
import 'package:dart2d/phys/vec2.dart';
import 'package:dart2d/res/sounds.dart';
import 'package:dart2d/sprites/sprites.dart';
import 'package:dart2d/worlds/byteworld.dart';
import 'package:dart2d/worlds/worm_world.dart';
import 'package:web/web.dart';
// ============================================================================
// BLUEBOTTLE POPPER (FLOATING BOUNCY JELLYFISH MINE)
// ============================================================================

/// Floating jellyfish projectile fired by the BlueBottle Popper weapon.
///
/// Launches fast away from the firing player, quickly decelerates into a gentle
/// floating drift with zero gravity, bounces off walls without exploding, and
/// can be shot by any player to detonate in a radius of jellyfish water
/// splash damage.
class BluebottleProjectile extends WorldDamageProjectile {
  static const double INITIAL_SPEED = 420.0;
  static const double FLOAT_DRIFT_SPEED = 30.0;
  static const double DRAG_PER_SECOND = 3.2;
  static const int WATER_DAMAGE = 65;
  static const double SPLASH_RADIUS = 135.0;
  static const int DROPLET_COUNT = 32;
  static const double SPRITE_SIZE = 58.0;
  static const double VISUAL_SCALE = SPRITE_SIZE / 72.0;
  static const double MAX_LIFETIME_SECONDS = 36.0;
  static const double TRIGGER_FUSE = 0.45;

  double _age = 0.0;
  double _bounceSoundCooldown = 0.0;
  bool _exploded = false;
  bool triggered = false;
  double _triggerCountdown = 0.0;
  double _clientTriggerElapsed = 0.0;
  LocalPlayerSprite? _detonator;

  double get activationProgress {
    if (!triggered) return 0.0;
    if (networkType == NetworkType.REMOTE) {
      return (_clientTriggerElapsed / TRIGGER_FUSE).clamp(0.0, 1.0);
    }
    return (1.0 - (_triggerCountdown / TRIGGER_FUSE)).clamp(0.0, 1.0);
  }

  void _activateTrigger([LocalPlayerSprite? detonator]) {
    if (triggered || _exploded || remove) return;
    triggered = true;
    _triggerCountdown = TRIGGER_FUSE;
    _clientTriggerElapsed = 0.0;
    if (detonator != null) {
      _detonator = detonator;
    }
    velocity = velocity.multiply(0.18);
    fullFramesOverNetwork = 5;
  }

  BluebottleProjectile.remote(WormWorld world)
      : super(world, 0.0, 0.0, world.imageIndex().getImageIdByName("zooka.png"),
            world.imageIndex()) {
    _configureSharedFields();
  }

  BluebottleProjectile.createWithOwner(
      WormWorld world, LocalPlayerSprite owner, MovingSprite gun)
      : super.createWithOwner(world, owner, WATER_DAMAGE,
            positionBase: gun, size: new Vec2(SPRITE_SIZE, SPRITE_SIZE)) {
    _configureSharedFields();
    this.owner = owner;
    final Vec2 dir = new Vec2.fromAngle(gun.angle);
    this.position = gun.centerPoint().add(dir.multiply(24.0));
    this.position.x -= size.x / 2.0;
    this.position.y -= size.y / 2.0;
    this.velocity = dir.multiply(INITIAL_SPEED);
    this.angle = gun.angle;
  }

  void _configureSharedFields() {
    this.spriteType = SpriteType.CUSTOM;
    this.size = new Vec2(SPRITE_SIZE, SPRITE_SIZE);
    this.radius = SPLASH_RADIUS;
    this.damage = WATER_DAMAGE;
    this.bounche = 0.85;
    this.gravityAffect = 0.0;
    this.explodeAfter = MAX_LIFETIME_SECONDS;
    this.showCounter = false;
    this.particlesOnExplode = false;
    this.removeOnCollision = true;
    this.worldCollide = true;
    this.collision = true;
    this.health = 1;
    this.mod = Mod.BLUEBOTTLE;
    this.fullFramesOverNetwork = 15;
    this.invisibleOutsideCanvas = false;
  }

  @override
  bool get friendlyFireCanHit => true;

  @override
  bool takesDamage(Mod mod) => !_exploded && health > 0;

  @override
  void takeDamage(int damage, LocalPlayerSprite inflictor, Mod mod) {
    if (_exploded) {
      return;
    }
    health -= damage;
    if (health <= 0) {
      _detonator = inflictor;
      explode();
    }
  }

  @override
  collide(MovingSprite? other, ByteWorld? byteWorld, int? direction) {
    if (networkType == NetworkType.REMOTE) {
      return;
    }
    if (other is LocalPlayerSprite &&
        other.inGame() &&
        (owner == null || other.networkId != owner!.networkId)) {
      _activateTrigger();
      return;
    }
    if (other is PixelCollidable) {
      final int dir = (other as PixelCollidable).collisionDirectionFor(this);
      if (dir != 0) {
        handleWorldCollide(this.world.byteWorld, dir);
      }
      return;
    }
    if (byteWorld != null && direction != null) {
      handleWorldCollide(byteWorld, direction);
    }
  }

  @override
  handleWorldCollide(ByteWorld world, int direction) {
    if (!worldCollide) {
      return;
    }
    bool bounced = false;
    if (direction & MovingSprite.DIR_BELOW == MovingSprite.DIR_BELOW) {
      if (velocity.y > 0) {
        velocity.y = -velocity.y * bounche;
        bounced = true;
      }
    } else if (direction & MovingSprite.DIR_ABOVE == MovingSprite.DIR_ABOVE) {
      if (velocity.y < 0) {
        velocity.y = -velocity.y * bounche;
        bounced = true;
      }
    }
    if (direction & MovingSprite.DIR_LEFT == MovingSprite.DIR_LEFT) {
      if (velocity.x < 0) {
        velocity.x = -velocity.x * bounche;
        bounced = true;
      }
    }
    if (direction & MovingSprite.DIR_RIGHT == MovingSprite.DIR_RIGHT) {
      if (velocity.x > 0) {
        velocity.x = -velocity.x * bounche;
        bounced = true;
      }
    }
    if (bounced && _bounceSoundCooldown <= 0.0) {
      _bounceSoundCooldown = 0.16;
      this.world.playSoundAtSprite(this, Sound.BLUEBOTTLE_BOUNCE, multiPlay: true);
    }
  }

  @override
  explode() {
    if (_exploded) {
      return;
    }
    _exploded = true;
    world.playSoundAtSprite(this, Sound.WATER_POP, multiPlay: true);
    final LocalPlayerSprite? damageDoer = _detonator ?? owner;
    if (damageDoer != null) {
      world.explosionAtSprite(
        sprite: this,
        velocity: velocity.multiply(0.15),
        addParticles: false,
        damage: damage,
        radius: radius,
        damageDoer: damageDoer,
        mod: Mod.BLUEBOTTLE,
      );
    }
    _spawnWaterSplashDroplets();
    remove = true;
  }

  void _spawnWaterSplashDroplets() {
    final Vec2 origin = centerPoint();
    world.addSprite(new BluebottleWaterSplashWave(
        world, origin.x, origin.y, SPLASH_RADIUS));
    for (int i = 0; i < DROPLET_COUNT; i++) {
      final double theta = (i * 2.0 * pi) / DROPLET_COUNT +
          (WorldDamageProjectile.random.nextDouble() - 0.5) * 0.24;
      final bool isFastSpray = i.isEven;
      final double speed = isFastSpray
          ? (260.0 + WorldDamageProjectile.random.nextDouble() * 170.0)
          : (140.0 + WorldDamageProjectile.random.nextDouble() * 120.0);
      final double dropRadius = isFastSpray
          ? (4.5 + WorldDamageProjectile.random.nextDouble() * 3.0)
          : (7.0 + WorldDamageProjectile.random.nextDouble() * 4.5);
      final BluebottleWaterDroplet droplet = new BluebottleWaterDroplet(
        world,
        origin.x,
        origin.y,
        new Vec2(cos(theta) * speed, sin(theta) * speed - 65.0),
        dropRadius,
      );
      world.addSprite(droplet);
    }
  }

  @override
  frame(double duration, int frameStep, [Vec2? gravity]) {
    _age += duration;
    if (triggered) {
      _clientTriggerElapsed += duration;
    }
    if (_bounceSoundCooldown > 0.0) {
      _bounceSoundCooldown = max(0.0, _bounceSoundCooldown - duration);
    }
    if (networkType != NetworkType.REMOTE && !_exploded) {
      final bool lifetimeEndingSoon =
          explodeAfter != null && explodeAfter! <= TRIGGER_FUSE;
      if (!triggered && lifetimeEndingSoon) {
        _activateTrigger();
      } else if (triggered) {
        _triggerCountdown -= duration;
        if (_triggerCountdown <= 0.0) {
          explode();
          return;
        }
      }
      final double speed = velocity.sum();
      if (speed > FLOAT_DRIFT_SPEED) {
        final double damped = speed * exp(-DRAG_PER_SECOND * duration);
        final double nextSpeed =
            damped < FLOAT_DRIFT_SPEED ? FLOAT_DRIFT_SPEED : damped;
        velocity = velocity.multiply(nextSpeed / speed);
      }
    }
    super.frame(duration, frameStep, Vec2.ZERO);
  }

  @override
  void onRemove() {
    if (networkType == NetworkType.REMOTE && !_exploded) {
      _exploded = true;
      _spawnWaterSplashDroplets();
    }
    super.onRemove();
  }

  @override
  draw(var context, bool debug) {
    final Vec2 c = centerPoint();
    final double trigFrac = activationProgress;
    final double bob = sin(_age * 3.6) * 5.0 * (1.0 - trigFrac * 0.7);
    final double swell = 1.0 +
        trigFrac * 0.55 +
        (triggered ? sin(_age * 38.0) * 0.06 * trigFrac : 0.0);
    final double pulse = (1.0 + sin(_age * 5.2) * 0.08) * swell;
    final double squashX = (1.0 + sin(_age * 5.2) * 0.06) * swell;
    final double squashY = (1.0 - sin(_age * 5.2) * 0.05) * swell;
    context.save();
    context.translate(c.x, c.y + bob);
    context.scale(squashX * VISUAL_SCALE, squashY * VISUAL_SCALE);

    // High-contrast outer bioluminescent aura (shifts angry magenta-red on trigger).
    final CanvasGradient aura =
        context.createRadialGradient(0.0, 0.0, 6.0, 0.0, 0.0, 42.0 * pulse);
    if (triggered) {
      aura.addColorStop(0.0, "rgba(244, 63, 94, ${(0.45 + trigFrac * 0.35).toStringAsFixed(2)})");
      aura.addColorStop(0.65, "rgba(217, 70, 239, 0.30)");
    } else {
      aura.addColorStop(0.0, "rgba(34, 211, 238, 0.45)");
      aura.addColorStop(0.65, "rgba(37, 99, 235, 0.22)");
    }
    aura.addColorStop(1.0, "rgba(15, 23, 42, 0.0)");
    context.fillStyle = aura;
    context.beginPath();
    context.arc(0.0, 0.0, 42.0 * pulse, 0, pi * 2.0);
    context.fill();

    // 7 detailed swaying stinging tentacles with dark contrast outlines & beads.
    context.lineCap = "round";
    for (int i = -3; i <= 3; i++) {
      final double baseX = i * 7.2;
      final double sway1 = sin(_age * 5.5 + i * 1.1) * 7.5;
      final double sway2 = cos(_age * 4.4 + i * 1.4) * 9.0;
      final double len = 34.0 + (3 - i.abs()) * 4.5;

      // Dark navy outline for strong contrast.
      context.strokeStyle = "#081229".toJS;
      context.lineWidth = (i == 0 ? 5.6 : 4.2);
      context.beginPath();
      context.moveTo(baseX, 6.0);
      context.bezierCurveTo(
          baseX + sway1, 16.0, baseX - sway1 * 0.7, 26.0, baseX + sway2, len);
      context.stroke();

      // Bright electric cyan / neon violet inner tentacle.
      context.strokeStyle = i.isEven ? "#38bdf8".toJS : "#c084fc".toJS;
      context.lineWidth = (i == 0 ? 3.2 : 2.1);
      context.beginPath();
      context.moveTo(baseX, 6.0);
      context.bezierCurveTo(
          baseX + sway1, 16.0, baseX - sway1 * 0.7, 26.0, baseX + sway2, len);
      context.stroke();

      // Glowing stinging bead at tentacle tip.
      context.fillStyle = "#e0f2fe".toJS;
      context.strokeStyle = "#081229".toJS;
      context.lineWidth = 1.2;
      context.beginPath();
      context.arc(baseX + sway2, len, 2.3, 0, pi * 2.0);
      context.fill();
      context.stroke();
    }

    // Main Portuguese man-o'-war bell dome with bold dark outline & vivid gradient.
    final CanvasGradient bellGrad =
        context.createRadialGradient(-8.0, -14.0, 4.0, 0.0, -4.0, 32.0);
    bellGrad.addColorStop(0.0, "#a5f3fc");
    bellGrad.addColorStop(0.45, "#0ea5e9");
    bellGrad.addColorStop(1.0, "#1e3a8a");
    context.fillStyle = bellGrad;
    context.strokeStyle = "#081229".toJS;
    context.lineWidth = 3.2;
    context.beginPath();
    context.arc(0.0, -4.0, 27.0, pi, 0.0, false);
    // Scalloped frilly bottom rim.
    context.quadraticCurveTo(27.0, 9.0, 18.0, 9.5);
    context.quadraticCurveTo(9.0, 4.0, 0.0, 10.0);
    context.quadraticCurveTo(-9.0, 4.0, -18.0, 9.5);
    context.quadraticCurveTo(-27.0, 9.0, -27.0, -4.0);
    context.closePath();
    context.fill();
    context.stroke();

    // Inner bright rim highlight & radial bell ribs.
    context.strokeStyle = "rgba(224, 242, 254, 0.75)".toJS;
    context.lineWidth = 1.6;
    for (int r = -2; r <= 2; r++) {
      context.beginPath();
      context.moveTo(0.0, -28.0);
      context.quadraticCurveTo(r * 9.0, -12.0, r * 10.5, 6.0);
      context.stroke();
    }

    // Translucent bioluminescent inner core.
    context.fillStyle = "rgba(186, 230, 253, 0.55)".toJS;
    context.beginPath();
    context.ellipse(0.0, -8.0, 14.0, 10.0, 0.0, 0, pi * 2.0);
    context.fill();

    // Prominent magenta-violet dorsal sail / gas float crest on top.
    final CanvasGradient crestGrad =
        context.createLinearGradient(-16.0, -34.0, 16.0, -24.0);
    crestGrad.addColorStop(0.0, "#f0abfc");
    crestGrad.addColorStop(0.5, "#c026d3");
    crestGrad.addColorStop(1.0, "#7e22ce");
    context.fillStyle = crestGrad;
    context.strokeStyle = "#081229".toJS;
    context.lineWidth = 2.6;
    context.beginPath();
    context.moveTo(-16.0, -24.0);
    context.quadraticCurveTo(-6.0, -38.0, 4.0, -33.0);
    context.quadraticCurveTo(15.0, -36.0, 17.0, -23.0);
    context.quadraticCurveTo(0.0, -20.0, -16.0, -24.0);
    context.closePath();
    context.fill();
    context.stroke();

    // Crisp cartoon eyes (turn angry red with furrowed brows while swelling to pop).
    for (final double ex in <double>[-7.5, 7.5]) {
      context.fillStyle = "#ffffff".toJS;
      context.strokeStyle = "#081229".toJS;
      context.lineWidth = 1.8;
      context.beginPath();
      context.ellipse(ex, -6.5, 4.2, triggered ? 4.0 : 5.0, 0.0, 0, pi * 2.0);
      context.fill();
      context.stroke();

      context.fillStyle = (triggered ? "#ef4444" : "#081229").toJS;
      context.beginPath();
      context.arc(ex + 0.6, -6.0, triggered ? 2.5 : 2.2, 0, pi * 2.0);
      context.fill();

      context.fillStyle = "#ffffff".toJS;
      context.beginPath();
      context.arc(ex - 0.5, -7.6, 1.0, 0, pi * 2.0);
      context.fill();

      if (triggered) {
        // Furrowed angry brow sloping inward toward the center.
        final double sign = ex < 0 ? 1.0 : -1.0;
        context.strokeStyle = "#081229".toJS;
        context.lineWidth = 2.6;
        context.lineCap = "round";
        context.beginPath();
        context.moveTo(ex - sign * 5.0, -12.5);
        context.lineTo(ex + sign * 4.5, -9.2);
        context.stroke();
      }
    }

    // Crisp white specular bubble highlight on upper-left dome.
    context.fillStyle = "rgba(255, 255, 255, 0.9)".toJS;
    context.beginPath();
    context.ellipse(-12.0, -16.5, 6.2, 3.0, -0.5, 0, pi * 2.0);
    context.fill();

    context.restore();
  }

  @override
  ExtraSpriteData addExtraNetworkData() {
    final ExtraSpriteData data = super.addExtraNetworkData();
    data.extraBool.add(triggered);
    data.extraInt.add((activationProgress * 100.0).round());
    return data;
  }

  @override
  void parseExtraNetworkData(ExtraSpriteData data) {
    super.parseExtraNetworkData(data);
    if (data.extraBool.length > 2) {
      triggered = data.extraBool[2];
    }
    if (data.extraInt.length > 3 && triggered) {
      _clientTriggerElapsed =
          (data.extraInt[3] / 100.0).clamp(0.0, 1.0) * TRIGGER_FUSE;
    }
  }

  @override
  int extraSendFlags() => Sprite.FLAG_NO_GRAVITY;

  @override
  SpriteConstructor remoteRepresentation() {
    return SpriteConstructor.BLUEBOTTLE;
  }
}

/// High-contrast expanding water-balloon-popping splash wave when a
/// [BluebottleProjectile] detonates.
class BluebottleWaterSplashWave extends MovingSprite {
  static const double LIFETIME_SECONDS = 0.44;
  final WormWorld world;
  final double maxRadius;
  double _age = 0.0;

  BluebottleWaterSplashWave(
      this.world, double x, double y, this.maxRadius)
      : super(new Vec2(x - maxRadius, y - maxRadius),
            new Vec2(maxRadius * 2.0, maxRadius * 2.0), SpriteType.CUSTOM) {
    this.gravityAffect = 0.0;
    this.collision = false;
    this.networkType = NetworkType.LOCAL_ONLY;
  }

  @override
  frame(double duration, int frameStep, [Vec2? gravity]) {
    _age += duration;
    if (_age >= LIFETIME_SECONDS) {
      remove = true;
      return;
    }
    super.frame(duration, frameStep, Vec2.ZERO);
  }

  @override
  draw(var context, bool debug) {
    final double t = (_age / LIFETIME_SECONDS).clamp(0.0, 1.0);
    final double easeOut = 1.0 - pow(1.0 - t, 3).toDouble();
    final double alpha = (1.0 - t * t).clamp(0.0, 1.0);
    final Vec2 c = centerPoint();
    final double ringRadius = 18.0 + (maxRadius - 18.0) * easeOut;

    context.save();
    context.translate(c.x, c.y);

    // Bright initial water-balloon pop flash in the core.
    if (t < 0.45) {
      final double flashAlpha = (1.0 - (t / 0.45)).clamp(0.0, 1.0);
      final double flashR = maxRadius * (0.28 + 0.42 * easeOut);
      final CanvasGradient coreGrad =
          context.createRadialGradient(0.0, 0.0, 2.0, 0.0, 0.0, flashR);
      coreGrad.addColorStop(0.0, "rgba(255, 255, 255, ${flashAlpha.toStringAsFixed(2)})");
      coreGrad.addColorStop(0.5, "rgba(34, 211, 238, ${(flashAlpha * 0.85).toStringAsFixed(2)})");
      coreGrad.addColorStop(1.0, "rgba(2, 132, 199, 0.0)");
      context.fillStyle = coreGrad;
      context.beginPath();
      context.arc(0.0, 0.0, flashR, 0, pi * 2.0);
      context.fill();
    }

    // Spiky water-balloon crown burst ring (high-contrast dark outline + bright aqua).
    const int lobes = 14;
    context.beginPath();
    for (int i = 0; i <= lobes * 2; i++) {
      final double ang = (i * pi) / lobes;
      final double r = i.isEven
          ? ringRadius * 1.08
          : ringRadius * 0.80;
      final double px = cos(ang) * r;
      final double py = sin(ang) * r;
      if (i == 0) {
        context.moveTo(px, py);
      } else {
        context.lineTo(px, py);
      }
    }
    context.closePath();
    context.fillStyle =
        "rgba(56, 189, 248, ${(alpha * 0.28).toStringAsFixed(2)})".toJS;
    context.fill();
    context.strokeStyle =
        "rgba(8, 18, 41, ${(alpha * 0.95).toStringAsFixed(2)})".toJS;
    context.lineWidth = 6.5 * (1.0 - t * 0.4);
    context.stroke();
    context.strokeStyle =
        "rgba(165, 243, 252, ${alpha.toStringAsFixed(2)})".toJS;
    context.lineWidth = 3.2 * (1.0 - t * 0.4);
    context.stroke();

    // Inner white-hot shockwave ring.
    final double innerR = ringRadius * 0.62;
    context.strokeStyle =
        "rgba(255, 255, 255, ${(alpha * 0.9).toStringAsFixed(2)})".toJS;
    context.lineWidth = 2.4;
    context.beginPath();
    context.arc(0.0, 0.0, innerR, 0, pi * 2.0);
    context.stroke();

    context.restore();
  }
}

/// Visual-only jellyfish water droplet spawned when a [BluebottleProjectile]
/// bursts.
class BluebottleWaterDroplet extends MovingSprite {
  static const double LIFETIME_SECONDS = 0.72;
  final WormWorld world;
  final double _radius;
  double _age = 0.0;

  BluebottleWaterDroplet(
      this.world, double x, double y, Vec2 initialVelocity, this._radius)
      : super(new Vec2(x - _radius, y - _radius),
            new Vec2(_radius * 2.0, _radius * 2.0), SpriteType.CUSTOM) {
    this.velocity = initialVelocity;
    this.gravityAffect = 0.45;
    this.collision = false;
    this.networkType = NetworkType.LOCAL_ONLY;
  }

  @override
  frame(double duration, int frameStep, [Vec2? gravity]) {
    _age += duration;
    if (_age >= LIFETIME_SECONDS) {
      remove = true;
      return;
    }
    super.frame(duration, frameStep, gravity);
  }

  @override
  draw(var context, bool debug) {
    final double alpha =
        (1.0 - (_age / LIFETIME_SECONDS)).clamp(0.0, 1.0);
    final Vec2 c = centerPoint();
    final double r = _radius * (0.55 + 0.45 * alpha);
    final double moveAngle = velocity.toAngle();
    context.save();
    context.translate(c.x, c.y);
    context.rotate(moveAngle);

    // High-contrast elongated water-balloon splash teardrop.
    context.fillStyle =
        "rgba(14, 165, 233, ${alpha.toStringAsFixed(2)})".toJS;
    context.strokeStyle =
        "rgba(8, 18, 41, ${(alpha * 0.95).toStringAsFixed(2)})".toJS;
    context.lineWidth = 2.2;
    context.beginPath();
    context.moveTo(r * 1.5, 0.0);
    context.quadraticCurveTo(0.0, r * 1.05, -r * 1.1, 0.0);
    context.quadraticCurveTo(0.0, -r * 1.05, r * 1.5, 0.0);
    context.closePath();
    context.fill();
    context.stroke();

    // Crisp bright cyan core + white specular glint.
    context.fillStyle =
        "rgba(165, 243, 252, ${(alpha * 0.95).toStringAsFixed(2)})".toJS;
    context.beginPath();
    context.ellipse(r * 0.15, -r * 0.22, r * 0.48, r * 0.22, 0.0, 0, pi * 2.0);
    context.fill();

    context.restore();
  }
}

