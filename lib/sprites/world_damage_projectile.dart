
import 'dart:js_interop';

import 'package:dart2d/net/state_updates.pb.dart';

import 'package:dart2d/sprites/sprites.dart';
import 'package:dart2d/res/imageindex.dart';
import 'package:dart2d/worlds/byteworld.dart';
import 'package:dart2d/worlds/worm_world.dart';
import 'package:dart2d/phys/vec2.dart';
import 'dart:math';
import 'package:logging/logging.dart' show Logger;

final Logger log = new Logger('DamageProjectile');

/// Records [center] into a projectile motion [trail] only when the rendered
/// position has advanced, keeping remote interpolated trails strictly behind.
void recordTrailPoint(List<Vec2> trail, Vec2 center, int maxTrail) {
  if (trail.isNotEmpty) {
    final Vec2 last = trail.last;
    final double dx = center.x - last.x;
    final double dy = center.y - last.y;
    final double distSq = dx * dx + dy * dy;
    if (distSq > 14400.0) {
      trail.clear();
      trail.add(center);
    } else if (distSq > 4.0) {
      trail.add(center);
      if (trail.length > maxTrail) {
        trail.removeAt(0);
      }
    }
  } else {
    trail.add(center);
  }
}

class WorldDamageProjectile extends MovingSprite {
  @override
  MovementType get movementType => MovementType.BALLISTIC;

  // Visible for testing.
  static Random random = new Random();

  late WormWorld world;
  int damage = 1;

  double bounche = 0.5;
  
  double radius = 15.0;

  // Counter until explode.
  double? explodeAfter = null;

  // Draw the counter?
  bool showCounter = true;

  // Create particles when exploding.
  bool particlesOnExplode = true;

  // Remove when colliding with something.
  bool removeOnCollision = true;

  // Can collide with world ?
  bool worldCollide = true;

  // If this can be take damage/be destroyed.
  int health = -1;

  Vec2? maxSpeed = null;

  Mod mod = Mod.UNKNOWN;
  
  WorldDamageProjectile(WormWorld world, double x, double y, int imageId, ImageIndex imageIndex)
      : super.imageBasedSprite(new Vec2(x, y), imageId, imageIndex) {
    this.world = world;
  }

  bool takesDamage(Mod mod) {
    return health > 0 && mod != Mod.TV;
  }

  void takeDamage(int damage, LocalPlayerSprite inflictor, Mod mod) {
    health -= damage;
    if (health < 0) {
      remove = true;
    }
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
    if (other != null &&
        (owner != null
            ? shouldDamageTarget(other)
            : other is LocalPlayerSprite) &&
        other.takesDamage(mod)) {
      other.takeDamage(damage, owner ?? (other as LocalPlayerSprite), mod);
      if (removeOnCollision) {
        explode();
      }
    }
    if (world != null && direction != null) {
      handleWorldCollide(world, direction);
    }
  }

  handleWorldCollide(ByteWorld world, int direction) {
    if (explodeAfter == null) {
      explode();
    } else if (worldCollide) {
      if (direction & MovingSprite.DIR_BELOW == MovingSprite.DIR_BELOW) {
        if (velocity.y > 0) {
          velocity.y = -velocity.y * bounche;
        }
        // Make the "above" check exclusive, as a hacky way of preferring objects to
        // go upwards.
      } else if(direction & MovingSprite.DIR_ABOVE == MovingSprite.DIR_ABOVE) {
        if (velocity.y < 0) {
          velocity.y = -velocity.y * bounche;
        }
      }
      if(direction & MovingSprite.DIR_LEFT == MovingSprite.DIR_LEFT) {
        if (velocity.x < 0) {
          velocity.x = -velocity.x * bounche;
        }
      }
      if(direction & MovingSprite.DIR_RIGHT == MovingSprite.DIR_RIGHT) {
        if (velocity.x > 0) {
          velocity.x = -velocity.x * bounche;
        }
      }
    }
  }
  explode() {
    if (radius > 0.0) {
      world.explosionAtSprite(
        sprite: this, velocity: velocity.multiply(0.2),
        addParticles: particlesOnExplode,
        damage: damage, radius: radius, damageDoer: owner, mod:mod);
    }
    if (removeOnCollision) {
      this.remove = true;
    }
  }
  
  frame(double duration, int frameStep, [Vec2? gravity]) {
    if (networkType != NetworkType.REMOTE) {
      if (explodeAfter != null) {
        explodeAfter = explodeAfter! - duration;
        if (explodeAfter! < 0) {
          explode();
        }
      }
    }
    Vec2? maxSpeed = this.maxSpeed;
    if (maxSpeed != null) {
      if (maxSpeed.x > 0 && velocity.x > maxSpeed.x) {
        this.velocity.x = maxSpeed.x;
        this.acceleration.x = 0;
      }
      if (maxSpeed.x < 0 && velocity.x < maxSpeed.x) {
        this.velocity.x = maxSpeed.x;
        this.acceleration.x = 0;
      }
      if (maxSpeed.y > 0 && velocity.y > maxSpeed.y) {
        this.velocity.y = maxSpeed.y;
        this.acceleration.y = 0;
      }
      if (maxSpeed.y < 0 && velocity.y < maxSpeed.y) {
        this.velocity.y = maxSpeed.y;
        this.acceleration.y = 0;
      }
    }
    super.frame(duration, frameStep, gravity);
  }
  
  draw(var context, bool debug) {
    context.save();
    if (explodeAfter != null && showCounter) {
      context.fillStyle = "#ffffff".toJS;
      context.fillText(
        explodeAfter!.toInt().toString(), position.x, position.y - size.y);
    }
    super.draw(context, debug);
    context.restore();
  }

  SpriteConstructor remoteRepresentation() {
    return SpriteConstructor.DAMAGE_PROJECTILE;
  }

  ExtraSpriteData addExtraNetworkData() {
    ExtraSpriteData data = ExtraSpriteData()
     ..extraFloat.add(radius)
     ..extraInt.add(damage)
     ..extraInt.add(owner == null ? -1 : owner!.networkId!)
     ..extraInt.add(health)
     ..extraBool.add(showCounter)
     ..extraBool.add(removeOnCollision);
    if (explodeAfter != null) {
      data.extraFloat.add(explodeAfter!);
    }
    return data;
  }

  void parseExtraNetworkData(ExtraSpriteData data) {
    radius = data.extraFloat[0];
    damage = data.extraInt[0];
    showCounter = data.extraBool[0];
    removeOnCollision = data.extraBool[1];
    int ownerId = data.extraInt[1];
    health = data.extraInt[2];
    this.owner = (world.spriteIndex[ownerId] ??
        world.spriteIndex.getPendingSprite(ownerId)) as LocalPlayerSprite?;
    if (data.extraFloat.length > 1) {
      this.explodeAfter = data.extraFloat[1];
    }
  }

  WorldDamageProjectile.createWithOwner(WormWorld world, LocalPlayerSprite owner, int damage, {MovingSprite? positionBase = null, Vec2? size = null})
     : super.imageBasedSprite(new Vec2(), world.imageIndex().getImageIdByName("zooka.png"), world.imageIndex()) {
    if (positionBase == null) {
      positionBase = owner;
    }
    this.world = world;
    this.owner = owner;
    this.damage = damage;
    this.size = size == null? new Vec2(15.0, 7.0) : size;
    double ownerSize = owner.size.sum() / 2;
    Vec2 positionCenter = owner.centerPoint();
    this.setCenter(Vec2(positionCenter.x + cos(positionBase.angle) * ownerSize,
        positionCenter.y + sin(positionBase.angle) * ownerSize));
    clearShallowGroundStep(world.byteWorld, owner, positionBase.angle);
    this.velocity.x = cos(positionBase.angle);
    this.angle = positionBase.angle;
    this.velocity.y = sin(positionBase.angle);
    this.velocity = this.velocity.multiply(500.0);
    final double forwardCarry = max(
      0.0,
      owner.velocity.x * cos(positionBase.angle) +
          owner.velocity.y * sin(positionBase.angle),
    ) * 0.35;
    this.velocity.x += cos(positionBase.angle) * forwardCarry;
    this.velocity.y += sin(positionBase.angle) * forwardCarry;
  }
}

