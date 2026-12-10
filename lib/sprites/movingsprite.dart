
import 'dart:math' show sin;
import 'package:dart2d/phys/phys.dart';
import 'package:dart2d/sprites/sprite.dart';
import 'package:dart2d/sprites/sprite_index.dart';
import 'package:dart2d/phys/vec2.dart';
import 'package:dart2d/res/imageindex.dart';
import 'package:dart2d/sprites/worm_player.dart';
import 'package:dart2d/worlds/byteworld.dart';
import 'package:web/web.dart';

class MovingSprite extends Sprite {
  static const int DIR_ABOVE = 1;
  static const int DIR_BELOW = 2;
  static const int DIR_LEFT = 4;
  static const int DIR_RIGHT = 8;

  Vec2 velocity = new Vec2();
  double rotationVelocity = 0.0;
  Vec2 acceleration = new Vec2();

  double gravityAffect = 1.0;
  bool collision = true;
  bool removeOutOfBounds = false;
  
  // Set from network. See static FLAG_ fields above.
  int flags = 0;

  // If owned by a player.
  LocalPlayerSprite? owner;

  /// Returns true when [other] is either [owner] itself or another sprite
  /// owned by the same player (`other.owner?.networkId == owner!.networkId`).
  bool isOwnedBySamePlayer(MovingSprite other) {
    if (owner == null) {
      return false;
    }
    final int? myOwnerId = owner!.networkId;
    if (myOwnerId == null) {
      return false;
    }
    return other.networkId == myOwnerId || other.owner?.networkId == myOwnerId;
  }

  bool get friendlyFireCanHit => false;

  /// Returns true when a projectile owned by this player is allowed to hit
  /// and damage [other] (enemies, or sprites with [friendlyFireCanHit] like
  /// [HunterSharkProjectile]).
  bool shouldDamageTarget(MovingSprite other) {
    return !isOwnedBySamePlayer(other) || other.friendlyFireCanHit;
  }

  /// Aligns [angle] with the current [velocity] heading whenever speed exceeds
  /// sqrt([minSpeedSq]). Shared across directional projectiles (e.g. darts and
  /// hunter sharks).
  void alignAngleWithVelocity({double minSpeedSq = 25.0}) {
    if (velocity.x * velocity.x + velocity.y * velocity.y > minSpeedSq) {
      angle = velocity.toAngle();
    }
  }

  /// Nudges a freshly spawned projectile up out of a shallow floor/slope step
  /// (`<= 8px`) when [owner]'s center is in open air and the shot isn't aimed
  /// steeply downward, preventing ground-hugging shots while moving on slopes
  /// from immediately colliding with terrain at the owner's feet.
  void clearShallowGroundStep(
      ByteWorld? byteWorld, LocalPlayerSprite owner, double launchAngle) {
    if (sin(launchAngle) >= 0.35) {
      return;
    }
    if (byteWorld == null || !byteWorld.byteWorldReady()) {
      return;
    }
    final Vec2 ownerCenter = owner.centerPoint();
    if (byteWorld.isSolid(ownerCenter.x.round(), ownerCenter.y.round())) {
      return;
    }
    final int checkX = (position.x + 1.0).toInt();
    final int checkW = (size.x - 2.0).toInt() > 0 ? (size.x - 2.0).toInt() : 1;
    final int aboveY = (position.y - 8.0).toInt();
    if (aboveY >= 0 && byteWorld.isCanvasCollide(checkX, aboveY, checkW, 1)) {
      // Solid wall directly in front (not a low ground step) — do not lift.
      return;
    }
    for (int lift = 0; lift < 8; lift++) {
      final int bottomY = (position.y + size.y - 1.0).toInt();
      if (!byteWorld.isCanvasCollide(checkX, bottomY, checkW, 1)) {
        break;
      }
      position.y -= 1.0;
    }
  }

  final SnapshotInterpolator _interpolator = SnapshotInterpolator();

  MovementType get movementType => MovementType.DYNAMIC;
  bool get usesNetworkInterpolation => movementType != MovementType.BALLISTIC;

  /// Exposes the current interpolated render position (if active) for tests/inspection.
  Vec2 get renderPosition => _interpolator.renderPosition ?? position;
  double? get interpolatedAngle => _interpolator.renderAngle;
  bool get hasNetworkSnapshots => _interpolator.hasSnapshots;

  void advanceNetworkSnapshots(double duration,
      {Vec2? gravity, double rotationVelocity = 0.0}) {
    _interpolator.advance(duration,
        gravity: gravity, rotationVelocity: rotationVelocity);
  }

  /// Records a network state snapshot for Quake 2-style render interpolation
  /// on remote sprites while keeping [position], [velocity], and [angle] at the
  /// latest authoritative snapshot for hit detection and physics.
  void pushNetworkSnapshot(Vec2 pos, Vec2 vel, double newAngle) {
    position = pos;
    velocity = vel;
    angle = newAngle;
    if (usesNetworkInterpolation) {
      _interpolator.push(pos, vel, newAngle);
    }
  }

  /// Records only an angle snapshot (e.g. for attached child sprites like [PlayerGunSprite])
  /// without touching [position] or [velocity] or triggering position teleport resets.
  void pushAngleSnapshot(double newAngle) {
    angle = newAngle;
    _interpolator.push(Vec2.ZERO, Vec2.ZERO, newAngle);
  }

  /// Draws the sprite at its Quake 2-interpolated render position/angle when
  /// available, leaving authoritative [position] and [angle] untouched.
  void drawWithInterpolation(CanvasRenderingContext2D context, bool debug) {
    final Vec2? interpPos = _interpolator.renderPosition;
    final double? interpAngle = _interpolator.renderAngle;
    if (usesNetworkInterpolation &&
        interpPos != null &&
        interpAngle != null &&
        remoteControlled()) {
      final Vec2 savedPos = position;
      final double savedAngle = angle;
      position = interpPos;
      angle = interpAngle;
      try {
        draw(context, debug);
      } finally {
        position = savedPos;
        angle = savedAngle;
      }
    } else {
      draw(context, debug);
    }
  }

  MovingSprite.empty(ImageIndex imageIndex): super.empty(imageIndex);

  MovingSprite(Vec2 position, Vec2 size, SpriteType spriteType)
      : super(position, size, spriteType);

  MovingSprite.imageBasedSprite(Vec2 position, int imageId, ImageIndex imageIndex)
      : super.imageBasedSprite(position, imageId, imageIndex);

  frame(double duration, int frames, [Vec2? gravity]) {
    assert(duration >= .0);

    // Protect against low framerates.
    if (duration > 0.2) {
      duration = 0.2;
    }

    if (usesNetworkInterpolation &&
        remoteControlled() &&
        _interpolator.hasSnapshots) {
      final Vec2? effectiveGravity =
          (gravity != null && (flags & Sprite.FLAG_NO_GRAVITY) == 0)
              ? gravity.multiply(gravityAffect)
              : null;
      _interpolator.advance(
        duration,
        gravity: effectiveGravity,
        rotationVelocity: rotationVelocity,
      );
    }
        
    if (flags & Sprite.FLAG_NO_MOVEMENTS == 0) {
      velocity = velocity.add(
          acceleration.multiply(duration));

      position = position.add(
          velocity.multiply(duration));

      // Don't execute tiny movements. stop them.
      if (velocity.x.abs() < 0.05) {
        velocity.x = 0.0;
      }
      // Don't execute tiny movements. stop them.
      if (velocity.y.abs() < 0.05) {
        velocity.y = 0.0;
      }
    }
    
    if (gravity != null && (flags & Sprite.FLAG_NO_GRAVITY) == 0) {
      _checkIsStill(duration);
      velocity = velocity.add(gravity.multiply(duration * gravityAffect));
    }

    angle += rotationVelocity * duration;

    super.frame(duration, frames, gravity);
  }

  Vec2 _lastPosition = Vec2();
  double _stillDuration = 0.0;
  double? baseGravity = 0.0;

  /**
   * check if sprite is very very still.. in which case we can disable gravity
   * for it temporary...
   */
  void _checkIsStill(double duration) {
    if (baseGravity == null || baseGravity == 0.0) {
      baseGravity = gravityAffect;
      return;
    }
    double positionDelta = (position.x - _lastPosition.x).abs() + (position.y - _lastPosition.y).abs();
    if (positionDelta < 1.5) {
      _stillDuration += duration;
      gravityAffect = 0.0;
    } else {
      _stillDuration = 0.0;
      _lastPosition = position;
    }
    if (_stillDuration > 0.3) {
      gravityAffect = 0.0;
      velocity.y = 0.0;
    } else {
      gravityAffect = baseGravity!;
    }
  }

  collide(MovingSprite? other, ByteWorld? world, int? direction) {
  }

  static const int MAX_TERRAIN_PUSH_OUT_PIXELS = 8;

  /// Resolves axis-aligned terrain collision against [world] with slope-climbing
  /// support up to [walkableHillHeight] pixels and ring-search recovery if
  /// push-out exceeds [MAX_TERRAIN_PUSH_OUT_PIXELS].
  ({bool onGround, bool hitWall}) resolveTerrainCollision(
    ByteWorld world,
    int direction, {
    double bounciness = 0.2,
    int walkableHillHeight = 4,
  }) {
    final double origX = position.x;
    final double origY = position.y;
    bool hitPushLimit = false;
    bool landed = false;
    bool hitWall = false;

    if (direction & DIR_BELOW == DIR_BELOW) {
      landed = true;
      if (velocity.y.abs() > 1.0) {
        velocity.y = -velocity.y * bounciness;
      } else {
        velocity.y = 0.0;
      }
      if (direction != DIR_BELOW) {
        // Go back right a bit.
        if (direction & DIR_LEFT == DIR_LEFT) {
          int steps = 0;
          while (steps < MAX_TERRAIN_PUSH_OUT_PIXELS &&
              world.isCanvasCollide(
                  position.x.toInt(),
                  position.y.toInt(),
                  // Allow a few pixels of incline...
                  1,
                  size.y.toInt() - walkableHillHeight)) {
            position.x++;
            steps++;
          }
          if (steps > 0) hitWall = true;
          if (steps >= MAX_TERRAIN_PUSH_OUT_PIXELS) hitPushLimit = true;
          direction -= DIR_LEFT;
        }
        // Go back left a bit.
        if (direction & DIR_RIGHT == DIR_RIGHT) {
          int steps = 0;
          while (steps < MAX_TERRAIN_PUSH_OUT_PIXELS &&
              world.isCanvasCollide(
                  position.x.toInt() + size.x.toInt(),
                  position.y.toInt(),
                  // Allow a few pixels of incline...
                  1,
                  size.y.toInt() - walkableHillHeight)) {
            position.x--;
            steps++;
          }
          if (steps > 0) hitWall = true;
          if (steps >= MAX_TERRAIN_PUSH_OUT_PIXELS) hitPushLimit = true;
          direction -= DIR_RIGHT;
        }
      }
      // Check one more time, but y -1.
      int steps = 0;
      while (steps < MAX_TERRAIN_PUSH_OUT_PIXELS &&
          world.isCanvasCollide(
              (position.x + 1).toInt(),
              (position.y + size.y - 1.0).toInt(),
              (size.x - 1).toInt(),
              1)) {
        position.y--;
        steps++;
      }
      if (steps >= MAX_TERRAIN_PUSH_OUT_PIXELS) hitPushLimit = true;
    }
    if (direction & DIR_ABOVE == DIR_ABOVE) {
      if (velocity.y < 0) {
        velocity.y = -velocity.y * bounciness;
      }
      // Check one more time, but more above..
      int steps = 0;
      while (steps < MAX_TERRAIN_PUSH_OUT_PIXELS &&
          world.isCanvasCollide(
              (position.x + 2).toInt(),
              (position.y - 1).toInt(),
              (size.x - 4).toInt(),
              1)) {
        position.y++;
        steps++;
      }
      if (steps >= MAX_TERRAIN_PUSH_OUT_PIXELS) hitPushLimit = true;
    }

    if (hitPushLimit) {
      position.x = origX;
      position.y = origY;
      moveToClosestNonSolid(world);
      return (onGround: landed, hitWall: false);
    }

    if (direction & DIR_LEFT == DIR_LEFT) {
      hitWall = true;
      if (velocity.x < 0) {
        velocity.x = -velocity.x * bounciness;
        position.x++;
      }
    }
    if (direction & DIR_RIGHT == DIR_RIGHT) {
      hitWall = true;
      if (velocity.x > 0) {
        velocity.x = -velocity.x * bounciness;
        position.x--;
      }
    }
    return (onGround: landed, hitWall: hitWall);
  }

  /// Searches outward in expanding rings from the current position for the
  /// closest non-solid area that fits this sprite's bounding box.
  void moveToClosestNonSolid(ByteWorld world) {
    final int w = size.x.toInt();
    final int h = size.y.toInt();
    final int startX = position.x.round();
    final int startY = position.y.round();
    const int maxRadius = 64;
    for (int r = 1; r <= maxRadius; r += 2) {
      double bestDistSq = double.infinity;
      int? bestX;
      int? bestY;
      for (int dx = -r; dx <= r; dx += 2) {
        for (final int dy in [-r, r]) {
          final int nx = startX + dx;
          final int ny = startY + dy;
          if (!world.isCanvasCollide(nx, ny, w, h)) {
            final double d = (dx * dx + dy * dy).toDouble();
            if (d < bestDistSq) {
              bestDistSq = d;
              bestX = nx;
              bestY = ny;
            }
          }
        }
      }
      for (int dy = -r + 2; dy <= r - 2; dy += 2) {
        for (final int dx in [-r, r]) {
          final int nx = startX + dx;
          final int ny = startY + dy;
          if (!world.isCanvasCollide(nx, ny, w, h)) {
            final double d = (dx * dx + dy * dy).toDouble();
            if (d < bestDistSq) {
              bestDistSq = d;
              bestX = nx;
              bestY = ny;
            }
          }
        }
      }
      if (bestX != null && bestY != null) {
        position.x = bestX.toDouble();
        position.y = bestY.toDouble();
        return;
      }
    }
  }

  SpriteConstructor remoteRepresentation() {
    return SpriteConstructor.MOVING_SPRITE;
  }
}