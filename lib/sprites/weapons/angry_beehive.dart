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
// 3. ANGRY BEEHIVE + SOFT-HOMING BEES
// ============================================================================

/// Lobbed golden beehive that bounces on terrain like [CatLitterBox] with a
/// visible countdown timer, then shatters into [BEE_COUNT] buzzing
/// [HomingBeeProjectile]s that chase nearby enemy players.
class AngryBeehive extends WorldDamageProjectile {
  @override
  MovementType get movementType => MovementType.BOUNCING;

  static const int BEE_COUNT = 5;
  static const int BEE_DAMAGE = 11;
  static const double FUSE_SECONDS = 4.0;

  double _age = 0.0;
  double _bounceSquash = 0.0;
  double _prevVelX = 0.0;
  double _prevVelY = 0.0;
  bool _hasPrevVel = false;
  bool _exploded = false;

  AngryBeehive(
      WormWorld world, double x, double y, int imageId, ImageIndex imageIndex)
      : super(world, x, y, imageId, imageIndex) {
    this.spriteType = SpriteType.CUSTOM;
    this.size = new Vec2(26.0, 28.0);
    this.mod = Mod.BEEHIVE;
    this.gravityAffect = 1.0;
    this.bounche = 0.42;
    this.health = 18;
    this.radius = 34.0;
    this.explodeAfter = FUSE_SECONDS;
    this.showCounter = true;
    this.angle = 0.0;
  }

  AngryBeehive.createWithOwner(
      WormWorld world, LocalPlayerSprite owner, int damage, MovingSprite positionBase)
      : super(world, 0.0, 0.0, world.imageIndex().getImageIdByName("cake.png"),
            world.imageIndex()) {
    this.world = world;
    this.owner = owner;
    this.damage = damage;
    this.mod = Mod.BEEHIVE;
    this.spriteType = SpriteType.CUSTOM;
    this.size = new Vec2(26.0, 28.0);
    this.gravityAffect = 1.0;
    this.bounche = 0.42;
    this.health = 18;
    this.radius = 34.0;
    this.explodeAfter = FUSE_SECONDS;
    this.showCounter = true;
    this.angle = 0.0;

    final Vec2 ownerCenter = owner.centerPoint();
    final double offset = max(owner.size.sum() * 0.45, owner.getRadius() + 4.0);
    this.setCenter(Vec2(
      ownerCenter.x + cos(positionBase.angle) * offset,
      ownerCenter.y + sin(positionBase.angle) * offset,
    ));
    clearShallowGroundStep(world.byteWorld, owner, positionBase.angle);
    this.velocity = Vec2(
      cos(positionBase.angle) * 200.0 + owner.velocity.x * 0.6,
      sin(positionBase.angle) * 200.0 + owner.velocity.y * 0.5,
    );
  }

  @override
  handleWorldCollide(ByteWorld world, int direction) {
    super.handleWorldCollide(world, direction);
    _bounceSquash = 1.0;
    if ((direction & MovingSprite.DIR_BELOW) == MovingSprite.DIR_BELOW) {
      velocity.x *= 0.82;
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

  @override
  frame(double duration, int frameStep, [Vec2? gravity]) {
    _age += duration;
    super.frame(duration, frameStep, gravity);

    if (_hasPrevVel &&
        ((_prevVelX * velocity.x < -40.0) || (_prevVelY * velocity.y < -40.0))) {
      _bounceSquash = 1.0;
    }
    _prevVelX = velocity.x;
    _prevVelY = velocity.y;
    _hasPrevVel = true;

    if (_bounceSquash > 0.0) {
      _bounceSquash = max(0.0, _bounceSquash - duration * 6.5);
    }
  }

  @override
  explode() {
    if (_exploded) return;
    _exploded = true;
    final Vec2 center = centerPoint();
    if (owner != null) {
      world.explosionAtSprite(
        sprite: this,
        velocity: velocity.multiply(0.2),
        addParticles: true,
        damage: damage,
        radius: radius,
        damageDoer: owner!,
        mod: Mod.BEEHIVE,
      );
      world.playSoundAtPosition(center, Sound.BUZZ, multiPlay: true);
      for (int i = 0; i < BEE_COUNT; i++) {
        final double launchAngle =
            -pi * 0.85 + (pi * 0.70) * (i / (BEE_COUNT - 1));
        final HomingBeeProjectile bee = HomingBeeProjectile.createFromHive(
          world,
          owner!,
          center,
          launchAngle,
          BEE_DAMAGE,
          beeSeed: i,
        );
        world.addSprite(bee);
      }
    }
    this.remove = true;
  }

  @override
  draw(CanvasRenderingContext2D context, bool debug) {
    final Vec2 c = centerPoint();
    final double urgency =
        explodeAfter != null ? ((1.8 - explodeAfter!) / 1.8).clamp(0.0, 1.0) : 0.0;

    context.save();

    // Crisp cartoon countdown timer above the hive (matches CatLitterBox).
    if (explodeAfter != null && showCounter) {
      context.fillStyle = (urgency > 0.5 ? "#ffec66" : "#ffffff").toJS;
      context.strokeStyle = "#2b1808".toJS;
      context.lineWidth = 3.0;
      context.font = "bold 12px Arial";
      final String txt = max(0, explodeAfter!.ceil()).toString();
      context.strokeText(txt, c.x - 4.0, position.y - 8.0);
      context.fillText(txt, c.x - 4.0, position.y - 8.0);
    }

    context.translate(c.x, c.y);

    final double wobble =
        sin(_age * (10.0 + 26.0 * urgency)) * (0.06 + 0.14 * urgency);
    context.rotate(wobble);

    double sx = 1.0;
    double sy = 1.0;
    if (_bounceSquash > 0.01) {
      final double wave = sin(_bounceSquash * pi);
      sx += 0.20 * wave;
      sy -= 0.16 * wave;
    }
    if (urgency > 0.0) {
      final double pulse = sin(_age * (16.0 + 24.0 * urgency)) * 0.07 * urgency;
      sx += pulse;
      sy -= pulse * 0.7;
    }
    context.scale(sx, sy);

    context.strokeStyle = "#2b1808".toJS;
    context.lineWidth = 1.7;
    const List<List<double>> tiers = [
      [-6.5, -10.5, 13.0, 5.2],
      [-9.5, -6.2, 19.0, 5.8],
      [-11.0, -1.2, 22.0, 6.2],
      [-9.2, 4.0, 18.4, 5.6],
      [-6.2, 8.6, 12.4, 4.8],
    ];
    for (int i = 0; i < tiers.length; i++) {
      final List<double> t = tiers[i];
      context.fillStyle = (i.isEven ? "#ffcf38" : "#f0a818").toJS;
      context.beginPath();
      context.roundRect(t[0], t[1], t[2], t[3], (t[3] * 0.48).toJS);
      context.fill();
      context.stroke();
    }

    // Dark entrance hole.
    context.fillStyle = "#2b1608".toJS;
    context.beginPath();
    context.ellipse(0.0, 2.0, 3.2, 3.8, 0, 0, pi * 2.0);
    context.fill();

    // Two tiny angry guard bees orbiting the flying hive!
    for (int b = 0; b < 2; b++) {
      final double a = _age * 9.0 + b * pi;
      final double bx = cos(a) * 14.0;
      final double by = sin(a * 1.4) * 8.0 - 4.0;
      context.fillStyle = "#ffe44d".toJS;
      context.beginPath();
      context.arc(bx, by, 2.4, 0, pi * 2.0);
      context.fill();
      context.stroke();
    }

    context.restore();

    if (debug) {
      super.draw(context, true);
    }
  }

  @override
  SpriteConstructor remoteRepresentation() {
    return SpriteConstructor.ANGRY_BEEHIVE;
  }
}

/// Buzzing cartoon bee spawned by [AngryBeehive] that gently steers toward the
/// nearest active enemy player and can be swatted by [DartProjectile] or roasted
/// by Coffee Burn (`health = 1`).
class HomingBeeProjectile extends WorldDamageProjectile {
  @override
  MovementType get movementType => MovementType.DYNAMIC;

  static const double BEE_SPEED = 215.0;
  static const double TURN_RATE = 6.2;
  static const double HOMING_RANGE = 440.0;
  static const double HOMING_DELAY = 0.20;
  static const double FUSE_SECONDS = 3.6;

  int beeSeed = 0;
  double _age = 0.0;
  bool _exploded = false;

  HomingBeeProjectile(
      WormWorld world, double x, double y, int imageId, ImageIndex imageIndex)
      : super(world, x, y, imageId, imageIndex) {
    this.spriteType = SpriteType.CUSTOM;
    this.size = new Vec2(14.0, 12.0);
    this.mod = Mod.BEEHIVE;
    this.gravityAffect = 0.0;
    this.bounche = 0.85;
    this.health = 1;
    this.radius = 16.0;
    this.showCounter = false;
    this.explodeAfter = FUSE_SECONDS;
  }

  HomingBeeProjectile.createFromHive(WormWorld world, LocalPlayerSprite owner,
      Vec2 origin, double launchAngle, int damage,
      {this.beeSeed = 0})
      : super(world, 0.0, 0.0, world.imageIndex().getImageIdByName("cake.png"),
            world.imageIndex()) {
    this.world = world;
    this.owner = owner;
    this.damage = damage;
    this.mod = Mod.BEEHIVE;
    this.spriteType = SpriteType.CUSTOM;
    this.size = new Vec2(14.0, 12.0);
    this.gravityAffect = 0.0;
    this.flags |= Sprite.FLAG_NO_GRAVITY;
    this.bounche = 0.85;
    this.health = 1;
    this.radius = 16.0;
    this.showCounter = false;
    this.explodeAfter = FUSE_SECONDS;
    this.angle = launchAngle;
    this.setCenter(Vec2(
      origin.x + cos(launchAngle) * 10.0,
      origin.y + sin(launchAngle) * 10.0 - 4.0,
    ));
    this.velocity = Vec2(
      cos(launchAngle) * (BEE_SPEED * 0.85),
      sin(launchAngle) * (BEE_SPEED * 0.85) - 35.0,
    );
  }

  LocalPlayerSprite? _nearestEnemy() {
    final Vec2 myCenter = centerPoint();
    LocalPlayerSprite? best;
    double bestDist = HOMING_RANGE;
    for (int id in world.spriteIndex.spriteIds()) {
      final Sprite? s = world.spriteIndex[id];
      if (s is LocalPlayerSprite &&
          s.inGame() &&
          s.networkId != owner?.networkId) {
        final double d = (s.centerPoint() - myCenter).sum();
        if (d < bestDist) {
          bestDist = d;
          best = s;
        }
      }
    }
    return best;
  }

  @override
  frame(double duration, int frameStep, [Vec2? gravity]) {
    _age += duration;
    gravityAffect = 0.0;
    if (networkType != NetworkType.REMOTE && _age >= HOMING_DELAY && !remove) {
      final LocalPlayerSprite? target = _nearestEnemy();
      double curAngle = atan2(velocity.y, velocity.x);
      if (target != null) {
        final Vec2 toTarget = target.centerPoint() - centerPoint();
        final double desired = atan2(toTarget.y, toTarget.x);
        double diff = desired - curAngle;
        while (diff > pi) diff -= 2.0 * pi;
        while (diff < -pi) diff += 2.0 * pi;
        final double maxTurn = TURN_RATE * duration;
        curAngle += diff.clamp(-maxTurn, maxTurn);
      }
      // Subtle figure-8 bee buzz weave.
      final double buzzWeave =
          sin(_age * 18.0 + beeSeed * 1.7) * 1.4 * duration;
      curAngle += buzzWeave;
      velocity = Vec2(cos(curAngle) * BEE_SPEED, sin(curAngle) * BEE_SPEED);
      angle = curAngle;
    } else if (velocity.x * velocity.x + velocity.y * velocity.y > 9.0) {
      angle = atan2(velocity.y, velocity.x);
    }
    super.frame(duration, frameStep, null);
  }

  @override
  void takeDamage(int dmg, LocalPlayerSprite inflictor, Mod attackMod) {
    if (attackMod == Mod.BEEHIVE && inflictor.networkId == owner?.networkId) {
      return;
    }
    super.takeDamage(dmg, inflictor, attackMod);
  }

  @override
  collide(MovingSprite? other, ByteWorld? byteWorld, int? direction) {
    if (networkType == NetworkType.REMOTE || remove) {
      return;
    }
    if (other is HomingBeeProjectile &&
        other.owner?.networkId == owner?.networkId) {
      return;
    }
    super.collide(other, byteWorld, direction);
  }

  @override
  explode() {
    if (_exploded) return;
    _exploded = true;
    if (owner != null) {
      world.explosionAtSprite(
        sprite: this,
        velocity: velocity.multiply(0.2),
        addParticles: false,
        damage: damage,
        radius: radius,
        damageDoer: owner!,
        mod: Mod.BEEHIVE,
      );
    }
    this.remove = true;
  }

  @override
  draw(CanvasRenderingContext2D context, bool debug) {
    final Vec2 c = centerPoint();
    final bool facingLeft = cos(angle) < 0.0;
    final double wingFlutter = sin(_age * 65.0 + beeSeed) * 2.5;

    context.save();
    context.translate(c.x, c.y);
    if (facingLeft) {
      context.scale(-1.0, 1.0);
    }

    // Fluttering translucent wings.
    context.fillStyle = "rgba(220, 248, 255, 0.85)".toJS;
    context.strokeStyle = "#1c1814".toJS;
    context.lineWidth = 1.1;
    context.beginPath();
    context.ellipse(-1.0, -5.0 + wingFlutter * 0.4, 2.8, 4.0, -0.25, 0, pi * 2.0);
    context.fill();
    context.stroke();
    context.beginPath();
    context.ellipse(1.8, -4.6 - wingFlutter * 0.4, 2.5, 3.6, 0.2, 0, pi * 2.0);
    context.fill();
    context.stroke();

    // Sharp rear stinger.
    context.fillStyle = "#1c1814".toJS;
    context.beginPath();
    context.moveTo(-5.5, 0.0);
    context.lineTo(-9.2, 0.5);
    context.lineTo(-5.5, 2.0);
    context.closePath();
    context.fill();

    // Plump yellow & black striped bumblebee body.
    context.fillStyle = "#ffe036".toJS;
    context.lineWidth = 1.5;
    context.beginPath();
    context.ellipse(0.0, 0.5, 6.2, 4.6, 0, 0, pi * 2.0);
    context.fill();
    context.stroke();

    context.fillStyle = "#1c1814".toJS;
    context.fillRect(-2.8, -3.5, 2.0, 8.0);
    context.fillRect(0.6, -3.5, 1.8, 8.0);

    // Fierce tiny eye.
    context.fillStyle = "#ffffff".toJS;
    context.beginPath();
    context.arc(4.0, -0.4, 1.7, 0, pi * 2.0);
    context.fill();
    context.fillStyle = "#111111".toJS;
    context.beginPath();
    context.arc(4.5, -0.4, 0.8, 0, pi * 2.0);
    context.fill();

    context.restore();

    if (debug) {
      super.draw(context, true);
    }
  }

  @override
  int extraSendFlags() => Sprite.FLAG_NO_GRAVITY;

  @override
  ExtraSpriteData addExtraNetworkData() {
    final ExtraSpriteData data = super.addExtraNetworkData();
    data.extraInt.add(beeSeed);
    return data;
  }

  @override
  void parseExtraNetworkData(ExtraSpriteData data) {
    super.parseExtraNetworkData(data);
    if (data.extraInt.length > 3) {
      beeSeed = data.extraInt[3];
    }
  }

  @override
  SpriteConstructor remoteRepresentation() {
    return SpriteConstructor.HOMING_BEE;
  }
}

