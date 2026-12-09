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
// ============================================================================
// 1. SPIKY HEDGEHOG MINE + QUILL BURST
// ============================================================================

/// Lobbed cartoon hedgehog proximity mine that settles on terrain, arms after
/// [ARM_TIME], snoozes with a blinking beacon, and puffs up to detonate with a
/// radial burst of [HedgehogQuillProjectile] needles when an enemy approaches.
class HedgehogMine extends WorldDamageProjectile {
  @override
  MovementType get movementType => MovementType.BOUNCING;

  static const double ARM_TIME = 1.0;
  static const double TRIGGER_FUSE = 0.55;
  static const double PROXIMITY_RADIUS = 92.0;
  static const double BLAST_RADIUS = 105.0;
  static const int QUILL_COUNT = 12;
  static const int QUILL_DAMAGE = 8;
  static const double MAX_LIFETIME_SECONDS = 36.0;

  double _age = 0.0;
  bool armed = false;
  bool triggered = false;
  double _triggerCountdown = TRIGGER_FUSE;
  double _clientTriggerElapsed = 0.0;
  bool _exploded = false;

  HedgehogMine(
      WormWorld world, double x, double y, int imageId, ImageIndex imageIndex)
      : super(world, x, y, imageId, imageIndex) {
    this.spriteType = SpriteType.CUSTOM;
    this.size = new Vec2(24.0, 20.0);
    this.mod = Mod.HEDGEHOG;
    this.bounche = 0.25;
    this.health = 15;
    this.radius = BLAST_RADIUS;
    this.showCounter = false;
    this.explodeAfter = MAX_LIFETIME_SECONDS;
  }

  HedgehogMine.createWithOwner(
      WormWorld world, LocalPlayerSprite owner, int damage, MovingSprite positionBase)
      : super(world, 0.0, 0.0, world.imageIndex().getImageIdByName("cake.png"),
            world.imageIndex()) {
    this.world = world;
    this.owner = owner;
    this.damage = damage;
    this.mod = Mod.HEDGEHOG;
    this.spriteType = SpriteType.CUSTOM;
    this.size = new Vec2(24.0, 20.0);
    this.bounche = 0.25;
    this.health = 15;
    this.radius = BLAST_RADIUS;
    this.showCounter = false;
    this.explodeAfter = MAX_LIFETIME_SECONDS;

    final Vec2 ownerCenter = owner.centerPoint();
    final double offset = max(owner.size.sum() * 0.48, owner.getRadius() + 4.0);
    this.setCenter(Vec2(
      ownerCenter.x + cos(positionBase.angle) * offset,
      ownerCenter.y + sin(positionBase.angle) * offset,
    ));
    clearShallowGroundStep(world.byteWorld, owner, positionBase.angle);
    this.velocity = Vec2(
      cos(positionBase.angle) * 240.0 + owner.velocity.x * 0.65,
      sin(positionBase.angle) * 240.0 + owner.velocity.y * 0.5,
    );
  }

  @override
  handleWorldCollide(ByteWorld world, int direction) {
    super.handleWorldCollide(world, direction);
    if ((direction & MovingSprite.DIR_BELOW) == MovingSprite.DIR_BELOW) {
      velocity.x *= 0.52;
      if (velocity.y.abs() < 18.0) {
        velocity.y = 0.0;
      }
      // Keep bottom sitting cleanly on surface rather than sinking in.
      int guard = 0;
      while (guard++ < 6 &&
          world.isCanvasCollide(
              (position.x + 2).toInt(),
              (position.y + size.y - 1).toInt(),
              max(1, (size.x - 4).toInt()),
              1)) {
        position.y -= 1.0;
      }
    }
  }

  @override
  void takeDamage(int dmg, LocalPlayerSprite inflictor, Mod attackMod) {
    if (_age < 0.35 && inflictor.networkId == owner?.networkId) {
      return;
    }
    health -= dmg;
    if (health <= 0 && !remove) {
      if (networkType != NetworkType.REMOTE && owner != null) {
        explode();
      } else {
        remove = true;
      }
    }
  }

  void _activateTrigger() {
    if (triggered || remove) return;
    triggered = true;
    armed = true;
    _triggerCountdown = TRIGGER_FUSE;
    _clientTriggerElapsed = 0.0;
    // Startled cartoon hop off the ground as it puffs up to detonate!
    if (velocity.y > -60.0) {
      velocity.y = -115.0;
    }
    velocity.x *= 0.25;
    fullFramesOverNetwork = 5;
    world.playSoundAtSprite(this, Sound.JUMP);
  }

  double get activationProgress {
    if (!triggered) return 0.0;
    if (networkType == NetworkType.REMOTE) {
      return (_clientTriggerElapsed / TRIGGER_FUSE).clamp(0.0, 1.0);
    }
    return (1.0 - (_triggerCountdown / TRIGGER_FUSE)).clamp(0.0, 1.0);
  }

  @override
  collide(MovingSprite? other, ByteWorld? byteWorld, int? direction) {
    if (networkType == NetworkType.REMOTE || remove) {
      return;
    }
    if (other is LocalPlayerSprite &&
        owner != null &&
        other.networkId != owner!.networkId &&
        other.inGame()) {
      if (armed) {
        // Always play the ~0.5s startled puff-up warning before detonating!
        _activateTrigger();
      }
      return;
    }
    if (byteWorld != null && direction != null) {
      handleWorldCollide(byteWorld, direction);
    }
  }

  bool _enemyWithinProximity() {
    final Vec2 myCenter = centerPoint();
    for (int id in world.spriteIndex.spriteIds()) {
      final Sprite? s = world.spriteIndex[id];
      if (s is LocalPlayerSprite &&
          s.inGame() &&
          s.networkId != owner?.networkId) {
        final double dist = (s.centerPoint() - myCenter).sum();
        if (dist <= PROXIMITY_RADIUS + s.getRadius() * 0.35) {
          return true;
        }
      }
    }
    return false;
  }

  @override
  frame(double duration, int frameStep, [Vec2? gravity]) {
    _age += duration;
    if (triggered) {
      _clientTriggerElapsed += duration;
    }
    if (networkType != NetworkType.REMOTE && !remove) {
      if (!armed && _age >= ARM_TIME) {
        armed = true;
      }
      final bool lifetimeEndingSoon =
          explodeAfter != null && explodeAfter! <= TRIGGER_FUSE;
      if (armed && !triggered && (_enemyWithinProximity() || lifetimeEndingSoon)) {
        _activateTrigger();
      } else if (triggered) {
        _triggerCountdown -= duration;
        if (_triggerCountdown <= 0.0) {
          explode();
          return;
        }
      }
    }
    super.frame(duration, frameStep, gravity);
  }

  @override
  explode() {
    if (_exploded) {
      return;
    }
    _exploded = true;
    final Vec2 center = centerPoint();
    if (owner != null) {
      world.explosionAtSprite(
        sprite: this,
        velocity: Vec2(0.0, -40.0),
        addParticles: true,
        damage: damage,
        radius: radius,
        damageDoer: owner!,
        mod: Mod.HEDGEHOG,
      );
      for (int i = 0; i < QUILL_COUNT; i++) {
        final double a = (2.0 * pi * i / QUILL_COUNT) - pi * 0.5;
        final HedgehogQuillProjectile quill =
            HedgehogQuillProjectile.createFromMine(
          world,
          owner!,
          center,
          a,
          QUILL_DAMAGE,
        );
        world.addSprite(quill);
      }
    }
    this.remove = true;
  }

  @override
  draw(CanvasRenderingContext2D context, bool debug) {
    final Vec2 c = centerPoint();
    final bool facingLeft = velocity.x < -5.0;
    final double trigFrac = activationProgress;
    // Rapid comic jitter + progressive pufferfish-style inflation during the 0.55s activation!
    final double jitterX =
        triggered ? sin(_age * 78.0) * (1.8 + 2.8 * trigFrac) : 0.0;
    final double jitterY =
        triggered ? cos(_age * 92.0) * (1.2 + 1.8 * trigFrac) : 0.0;
    final double puffScale = triggered
        ? (1.12 + 0.38 * trigFrac + sin(_age * 55.0) * 0.06)
        : (1.0 + sin(_age * 4.5) * 0.03);

    context.save();
    context.translate(c.x + jitterX, c.y + jitterY);

    // 1. Subtle proximity ring when armed; urgent filling blast-radius countdown ring when triggered!
    if (triggered) {
      context.save();
      // Pulsing red danger zone fill showing the imminent blast radius.
      final double flash = (sin(_age * 38.0) + 1.0) * 0.5;
      context.fillStyle =
          "rgba(255, 52, 42, ${(0.10 + 0.16 * trigFrac + 0.08 * flash).toStringAsFixed(2)})".toJS;
      context.beginPath();
      context.arc(0, 0, BLAST_RADIUS, 0, pi * 2.0);
      context.fill();

      // Faint full blast ring track + bright clockwise countdown arc (0 -> 100% over 0.55s).
      context.strokeStyle = "rgba(255, 80, 68, 0.38)".toJS;
      context.lineWidth = 1.6;
      context.setLineDash([5.0.toJS, 4.0.toJS].toJS);
      context.beginPath();
      context.arc(0, 0, BLAST_RADIUS, 0, pi * 2.0);
      context.stroke();
      context.setLineDash(<JSNumber>[].toJS);

      context.strokeStyle = (trigFrac > 0.65 ? "#ffe44d" : "#ff3b3b").toJS;
      context.lineWidth = 2.8;
      context.lineCap = "round";
      context.beginPath();
      context.arc(
          0, 0, BLAST_RADIUS, -pi * 0.5, -pi * 0.5 + pi * 2.0 * trigFrac);
      context.stroke();
      context.restore();
    } else if (armed) {
      final double pulse = (sin(_age * 5.5) + 1.0) * 0.5;
      context.save();
      context.strokeStyle =
          "rgba(255, 92, 72, ${(0.14 + 0.14 * pulse).toStringAsFixed(2)})".toJS;
      context.lineWidth = 1.2;
      context.setLineDash([5.0.toJS, 5.0.toJS].toJS);
      context.beginPath();
      context.arc(0, 0, PROXIMITY_RADIUS * 0.85, 0, pi * 2.0);
      context.stroke();
      context.setLineDash(<JSNumber>[].toJS);
      context.restore();
    }

    context.save();
    if (facingLeft) {
      context.scale(-1.0, 1.0);
    }
    context.scale(puffScale, puffScale);

    // 2. Crown of sharp cartoon hedgehog quills (bristle sharply outward during activation)!
    final int spikes = triggered ? 11 : 9;
    context.lineJoin = "round";
    for (int i = 0; i < spikes; i++) {
      final double span = triggered ? pi * 1.28 : pi * 0.92;
      final double startA = triggered ? -pi * 1.18 : -pi * 1.05;
      final double a = startA + span * (i / (spikes - 1));
      final double innerR = 7.5;
      final double outerR =
          (triggered ? (15.0 + 5.5 * trigFrac) : 13.5) + (i.isEven ? 1.8 : 0.0);
      context.fillStyle = (triggered && trigFrac > 0.5 && sin(_age * 48.0) > 0.0
              ? "#d94126"
              : (i.isEven ? "#6b3d22" : "#8c5330"))
          .toJS;
      context.strokeStyle = "#1c1410".toJS;
      context.lineWidth = 1.4;
      context.beginPath();
      context.moveTo(cos(a - 0.22) * innerR - 1.5, sin(a - 0.22) * innerR + 1.0);
      context.lineTo(cos(a) * outerR - 1.5, sin(a) * outerR + 1.0);
      context.lineTo(cos(a + 0.22) * innerR - 1.5, sin(a + 0.22) * innerR + 1.0);
      context.closePath();
      context.fill();
      context.stroke();

      // Cream/white-hot quill tip highlight.
      context.fillStyle = (triggered ? "#fffbe0" : "#f7e6bd").toJS;
      context.beginPath();
      context.arc(
          cos(a) * (outerR - 2.2) - 1.5, sin(a) * (outerR - 2.2) + 1.0, 1.2, 0, pi * 2.0);
      context.fill();
    }

    // 3. Blinking LED mine beacon on back (+ comic siren rays when triggered!).
    final bool blinkOn = triggered || (armed && sin(_age * 9.0) > 0.0);
    if (triggered) {
      context.strokeStyle = "#ffe44d".toJS;
      context.lineWidth = 1.8;
      context.lineCap = "round";
      for (final double rayA in const [-2.35, -1.85, -1.25, -0.75]) {
        context.beginPath();
        context.moveTo(-1.5 + cos(rayA) * 5.5, -10.5 + sin(rayA) * 5.5);
        context.lineTo(
            -1.5 + cos(rayA) * (9.5 + 3.5 * trigFrac),
            -10.5 + sin(rayA) * (9.5 + 3.5 * trigFrac));
        context.stroke();
      }
    }
    context.fillStyle = (blinkOn ? "#ff3848" : "#6e222a").toJS;
    context.strokeStyle = "#1c1410".toJS;
    context.lineWidth = 1.3;
    context.beginPath();
    context.arc(-1.5, -10.5, triggered ? 3.6 : 3.0, 0, pi * 2.0);
    context.fill();
    context.stroke();
    if (blinkOn) {
      context.fillStyle =
          (triggered ? "rgba(255, 65, 65, 0.62)" : "rgba(255, 80, 90, 0.42)").toJS;
      context.beginPath();
      context.arc(-1.5, -10.5, triggered ? 8.5 : 6.5, 0, pi * 2.0);
      context.fill();
    }

    // 4. Chubby curled brown body + warm tan snout (flushes hot red right before pop!).
    final bool hotFlash = triggered && sin(_age * (26.0 + 34.0 * trigFrac)) > 0.0;
    context.fillStyle = (hotFlash ? "#b83b28" : "#7a472a").toJS;
    context.strokeStyle = "#1c1410".toJS;
    context.lineWidth = 1.8;
    context.beginPath();
    context.ellipse(-1.5, 1.8, 9.5, 7.6, 0, 0, pi * 2.0);
    context.fill();
    context.stroke();

    context.fillStyle = (hotFlash ? "#ffbfa8" : "#ebc394").toJS;
    context.beginPath();
    context.ellipse(4.8, 2.4, 6.8, 5.8, 0, 0, pi * 2.0);
    context.fill();
    context.stroke();

    // Cute ear, eye (sleeping closed vs startled wide open!), & berry nose.
    context.fillStyle = "#d4a06a".toJS;
    context.beginPath();
    context.arc(2.2, -3.2, 2.6, 0, pi * 2.0);
    context.fill();
    context.stroke();

    if (triggered) {
      context.fillStyle = "#ffffff".toJS;
      context.beginPath();
      context.arc(6.8, 0.5, 3.0, 0, pi * 2.0);
      context.fill();
      context.stroke();
      context.fillStyle = "#141820".toJS;
      context.beginPath();
      context.arc(7.3, 0.5, 1.1, 0, pi * 2.0);
      context.fill();
    } else {
      context.strokeStyle = "#1c1410".toJS;
      context.lineWidth = 1.5;
      context.beginPath();
      context.arc(6.8, 1.2, 2.0, 0.15, pi - 0.15);
      context.stroke();
    }

    context.fillStyle = "#ee3e5c".toJS;
    context.beginPath();
    context.arc(11.6, 2.0, 2.0, 0, pi * 2.0);
    context.fill();
    context.stroke();

    context.restore();

    // 5. Floating "z" when snoozing vs bold comic "!!" alert when triggered!
    if (triggered) {
      final double alertPop = 1.0 + 0.22 * sin(_age * 35.0);
      context.save();
      context.translate(0.0, -21.0 - trigFrac * 4.0);
      context.scale(alertPop, alertPop);
      context.font = '900 15px "Trebuchet MS", Arial, sans-serif';
      context.textAlign = "center";
      context.strokeStyle = "#1c1410".toJS;
      context.lineWidth = 3.5;
      context.strokeText("!!", 0, 0);
      context.fillStyle = (trigFrac > 0.6 ? "#ff5252" : "#ffe44d").toJS;
      context.fillText("!!", 0, 0);
      context.restore();
    } else if (armed) {
      final double zCycle = (_age * 0.9) % 1.0;
      context.globalAlpha = sin(zCycle * pi) * 0.85;
      context.font = 'bold 10px "Trebuchet MS", Arial, sans-serif';
      context.fillStyle = "#fff4c2".toJS;
      context.fillText("z", 6.0 + zCycle * 5.0, -10.0 - zCycle * 9.0);
    }

    context.restore();

    if (debug) {
      super.draw(context, true);
    }
  }

  @override
  int extraSendFlags() =>
      (armed && !triggered && velocity.y.abs() < 2.0)
          ? Sprite.FLAG_NO_GRAVITY
          : 0;

  @override
  ExtraSpriteData addExtraNetworkData() {
    final ExtraSpriteData data = super.addExtraNetworkData();
    data.extraBool.add(armed);
    data.extraBool.add(triggered);
    data.extraInt.add((activationProgress * 100.0).round());
    return data;
  }

  @override
  void parseExtraNetworkData(ExtraSpriteData data) {
    super.parseExtraNetworkData(data);
    if (data.extraBool.length > 2) {
      armed = data.extraBool[2];
    }
    if (data.extraBool.length > 3) {
      triggered = data.extraBool[3];
    }
    if (data.extraInt.length > 3 && triggered) {
      _clientTriggerElapsed =
          (data.extraInt[3] / 100.0).clamp(0.0, 1.0) * TRIGGER_FUSE;
    }
  }

  @override
  SpriteConstructor remoteRepresentation() {
    return SpriteConstructor.HEDGEHOG_MINE;
  }
}

/// High-speed sharp quill needle fired in a 360-degree burst when [HedgehogMine] detonates.
class HedgehogQuillProjectile extends WorldDamageProjectile {
  HedgehogQuillProjectile(
      WormWorld world, double x, double y, int imageId, ImageIndex imageIndex)
      : super(world, x, y, imageId, imageIndex) {
    this.spriteType = SpriteType.CUSTOM;
    this.size = new Vec2(14.0, 5.0);
    this.mod = Mod.HEDGEHOG;
    this.gravityAffect = 0.18;
    this.radius = 10.0;
    this.particlesOnExplode = false;
    this.showCounter = false;
  }

  HedgehogQuillProjectile.createFromMine(WormWorld world,
      LocalPlayerSprite owner, Vec2 origin, double launchAngle, int damage)
      : super(world, 0.0, 0.0, world.imageIndex().getImageIdByName("dart.png"),
            world.imageIndex()) {
    this.world = world;
    this.owner = owner;
    this.damage = damage;
    this.mod = Mod.HEDGEHOG;
    this.spriteType = SpriteType.CUSTOM;
    this.size = new Vec2(14.0, 5.0);
    this.gravityAffect = 0.18;
    this.radius = 14.0;
    this.particlesOnExplode = false;
    this.showCounter = false;
    this.explodeAfter = 0.75;
    this.bounche = 0.0;
    this.angle = launchAngle;
    this.setCenter(Vec2(
      origin.x + cos(launchAngle) * 10.0,
      origin.y + sin(launchAngle) * 10.0,
    ));
    this.velocity = Vec2(cos(launchAngle) * 400.0, sin(launchAngle) * 400.0);
  }

  @override
  handleWorldCollide(ByteWorld world, int direction) {
    explode();
  }

  @override
  frame(double duration, int frameStep, [Vec2? gravity]) {
    super.frame(duration, frameStep, gravity);
    if (velocity.x * velocity.x + velocity.y * velocity.y > 16.0) {
      angle = atan2(velocity.y, velocity.x);
    }
  }

  @override
  draw(CanvasRenderingContext2D context, bool debug) {
    final Vec2 c = centerPoint();
    context.save();
    context.translate(c.x, c.y);
    context.rotate(angle);

    context.strokeStyle = "#1c1410".toJS;
    context.lineWidth = 1.4;
    context.fillStyle = "#6e3e22".toJS;
    context.beginPath();
    context.moveTo(-7.0, 0.0);
    context.lineTo(-1.0, -2.4);
    context.lineTo(7.5, 0.0);
    context.lineTo(-1.0, 2.4);
    context.closePath();
    context.fill();
    context.stroke();

    // Ivory tip.
    context.fillStyle = "#fff1c9".toJS;
    context.beginPath();
    context.moveTo(1.5, -1.4);
    context.lineTo(7.2, 0.0);
    context.lineTo(1.5, 1.4);
    context.closePath();
    context.fill();

    context.restore();
  }

  @override
  SpriteConstructor remoteRepresentation() {
    return SpriteConstructor.HEDGEHOG_QUILL;
  }
}


