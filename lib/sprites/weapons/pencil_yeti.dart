import 'dart:js_interop';
import 'dart:math';

import 'package:dart2d/net/state_updates.pb.dart';
import 'package:dart2d/phys/vec2.dart';
import 'package:dart2d/res/imageindex.dart';
import 'package:dart2d/res/sounds.dart';
import 'package:dart2d/sprites/sprites.dart';
import 'package:dart2d/worlds/byteworld.dart';
import 'package:dart2d/worlds/world_util.dart';
import 'package:dart2d/worlds/worm_world.dart';
import 'package:web/web.dart';

/// Mystery weapon projectile ("Pencil twist"):
/// 1. For [DRAW_DURATION] (3.7s), a wooden #2 pencil closely traces out a
///    SkiFree/Ski-or-Die style grey yeti (separate oval body, boxy head with
///    angry brows, red dot eyes, black mouth + yellow teeth, stick arms with
///    3-prong claws, and stick legs with 3-prong feet).
/// 2. For [FLARE_DURATION] (0.3s), the completed sketch flares around its edges
///    before springing to life at [RELEASE_TIME] (4.0s).
/// 3. Once alive, it walks and jumps with real gravity at player speed
///    ([WALK_SPEED] = 150.0), or +1/3 faster ([CROWN_CHASE_SPEED]) with a
///    crown-`!` speech bubble when chasing the crowned leader.
/// 4. On a lethal bite, the regular death animation is skipped; instead the
///    yeti opens a huge mouth, swallows the victim sprite, and displays a
///    `"YUMMI!"` speech bubble.
/// 5. On death, [PencilYetiEraseEffect] flips the pencil to its eraser side
///    and scrubs the yeti's last frozen frame away.
class PencilYetiProjectile extends WorldDamageProjectile {
  @override
  MovementType get movementType => MovementType.DYNAMIC;

  static const double YETI_WIDTH = 52.0;
  static const double YETI_HEIGHT = 60.0;
  static const int BITE_DAMAGE = 80;
  static const int BASE_HEALTH = 300;
  static const double BITE_RANGE = 24.0;
  static const double DRAW_DURATION = 3.7;
  static const double FLARE_DURATION = 0.3;
  static const double RELEASE_TIME = DRAW_DURATION + FLARE_DURATION;
  static const double LIFETIME_SECONDS = 60.0;
  static const double DETECT_RANGE = 845.0; // 650.0 * 1.3
  static const double WALK_SPEED = LocalPlayerSprite.MAX_WALK_SPEED * 1.3;
  static const double IDLE_PATROL_SPEED = WALK_SPEED * 0.45;
  static const double CROWN_CHASE_SPEED = WALK_SPEED * (4.0 / 3.0);
  static const double JUMP_VELOCITY = -300.0;
  static const double IDLE_HOP_VELOCITY = -180.0;
  static const double JUMP_COOLDOWN_SECONDS = 0.55;
  static const double STUCK_PROGRESS_EPSILON = 10.0;
  static const double STUCK_JUMP_THRESHOLD_SECONDS = 0.25;
  static const double BITE_PAUSE_SECONDS = 1.0;
  static const double BITE_ANIM_SECONDS = 1.0;
  static const double SWALLOW_DURATION = 2.2;
  static const double YUMMI_BUBBLE_DURATION = 2.4;
  static const double TARGET_LOCK_PAUSE_SECONDS =
      HunterSharkProjectile.TARGET_LOCK_PAUSE_SECONDS;
  static const double TARGET_LOCK_FLARE_DURATION =
      HunterSharkProjectile.TARGET_LOCK_FLARE_DURATION;
  static const double TARGET_SWITCH_DISTANCE_RATIO = 0.70;
  static const int ROGUE_OWNER_DAMAGE_THRESHOLD = 80;

  double _age = 0.0;
  double _bitePauseRemaining = 0.0;
  double _biteAnimRemaining = 0.0;
  double _swallowAnimRemaining = 0.0;
  double _yummiBubbleRemaining = 0.0;
  double _targetLockPauseRemaining = 0.0;
  double _lockFlareRemaining = 0.0;
  double _jumpCooldown = 0.0;
  int? _lockedTargetId;
  int? _swallowedTargetId;
  bool _facingLeft = false;
  bool _chasingCrownTarget = false;
  bool _onGround = false;
  bool _hitWall = false;
  double _stuckTime = 0.0;
  double _lastProgressX = 0.0;
  bool _patrolInitialized = false;
  bool _flareSoundPlayed = false;
  bool _aliveSoundPlayed = false;
  bool _exploded = false;
  bool _rogue = false;
  int _ownerDamageTaken = 0;

  bool get isSketching => _age < DRAW_DURATION;
  bool get isFlaring => _age >= DRAW_DURATION && _age < RELEASE_TIME;
  bool get isInIntro => _age < RELEASE_TIME;
  double get sketchProgress => (_age / DRAW_DURATION).clamp(0.0, 1.0);
  double get flareProgress => _age < DRAW_DURATION
      ? 0.0
      : ((_age - DRAW_DURATION) / FLARE_DURATION).clamp(0.0, 1.0);
  bool get isBiting => _biteAnimRemaining > 0.0;
  bool get isSwallowing => _swallowAnimRemaining > 0.0;
  bool get hasYummiBubble => _yummiBubbleRemaining > 0.0;
  bool get isChasingCrownTarget => _chasingCrownTarget;
  bool get isRogue => _rogue;
  double get lockFlareProgress => _lockFlareRemaining <= 0.0
      ? 0.0
      : (1.0 - _lockFlareRemaining / TARGET_LOCK_FLARE_DURATION)
          .clamp(0.0, 1.0);
  int? get lockedTargetId => _lockedTargetId;
  double get age => _age;

  PencilYetiProjectile(WormWorld world, double x, double y, int imageId,
      ImageIndex imageIndex)
      : super(world, x, y, imageId, imageIndex) {
    _configureDefaults(world);
  }

  PencilYetiProjectile.createWithOwner(
      WormWorld world, LocalPlayerSprite owner, MovingSprite positionBase)
      : super(world, 0.0, 0.0, 0, world.imageIndex()) {
    this.world = world;
    this.owner = owner;
    _configureDefaults(world);
    _facingLeft = cos(positionBase.angle) < 0.0;
    angle = 0.0;
    final Vec2 ownerCenter = owner.centerPoint();
    final double forwardX = _facingLeft ? -42.0 : 42.0;
    setCenter(Vec2(ownerCenter.x + forwardX, ownerCenter.y - 6.0));
    _lastProgressX = position.x;
    velocity = Vec2(0.0, 0.0);
    fullFramesOverNetwork = 4;
  }

  void _configureDefaults(WormWorld world) {
    spriteType = SpriteType.CUSTOM;
    size = Vec2(YETI_WIDTH, YETI_HEIGHT);
    mod = Mod.PENCIL_YETI;
    damage = BITE_DAMAGE;
    radius = 0.0;
    gravityAffect = 0.0;
    flags |= Sprite.FLAG_NO_GRAVITY;
    bounche = 0.15;
    health = BASE_HEALTH;
    showCounter = false;
    removeOnCollision = false;
    explodeAfter = LIFETIME_SECONDS;
    worldCollide = true;
    removeOutOfBounds = false;
    collision = true;
  }

  LocalPlayerSprite? nearestHostileTarget() {
    final Vec2 myCenter = centerPoint();
    LocalPlayerSprite? best;
    double bestDistSq = DETECT_RANGE * DETECT_RANGE;
    for (int id in world.spriteIndex.spriteIds()) {
      final Sprite? s = world.spriteIndex[id];
      if (s is LocalPlayerSprite &&
          s.inGame() &&
          s.health > 0 &&
          (owner == null || s.networkId != owner!.networkId)) {
        final Vec2 diff = s.centerPoint() - myCenter;
        final double dSq = diff.x * diff.x + diff.y * diff.y;
        if (dSq < bestDistSq) {
          bestDistSq = dSq;
          best = s;
        }
      }
    }
    if (_lockedTargetId != null) {
      final Sprite? current = world.spriteIndex[_lockedTargetId!];
      if (current is LocalPlayerSprite &&
          current.inGame() &&
          current.health > 0 &&
          (owner == null || current.networkId != owner!.networkId)) {
        final Vec2 diff = current.centerPoint() - myCenter;
        final double currentDistSq = diff.x * diff.x + diff.y * diff.y;
        if (currentDistSq <= DETECT_RANGE * DETECT_RANGE) {
          final double switchThresholdSq =
              currentDistSq * TARGET_SWITCH_DISTANCE_RATIO * TARGET_SWITCH_DISTANCE_RATIO;
          if (best == null || bestDistSq >= switchThresholdSq) {
            return current;
          }
        }
      }
    }
    return best;
  }

  @override
  bool get friendlyFireCanHit => true;

  @override
  void takeDamage(int dmg, LocalPlayerSprite inflictor, Mod attackMod) {
    final bool fromOwner =
        owner != null && inflictor.networkId == owner!.networkId;
    if (attackMod == Mod.PENCIL_YETI && fromOwner) {
      return;
    }
    health -= dmg;
    if (fromOwner) {
      _ownerDamageTaken += dmg;
    }
    if (health > 0 &&
        fromOwner &&
        _ownerDamageTaken >= ROGUE_OWNER_DAMAGE_THRESHOLD) {
      // Owner dealt >= 80 HP to their own yeti: it turns into a crimson
      // Horned Reaper rogue and hunts everyone (including its former owner)!
      owner = null;
      _rogue = true;
      _lockedTargetId = null;
      _chasingCrownTarget = false;
      world.playSoundAtSprite(this, Sound.YETI_ROAR);
      fullFramesOverNetwork = 4;
    }
    fullFramesOverNetwork = max(fullFramesOverNetwork, 2);
    if (health <= 0 && !remove) {
      health = 0;
      explode();
    }
  }

  @override
  explode() {
    if (_exploded) return;
    _exploded = true;
    if (!world.network().isCommander() && networkType == NetworkType.REMOTE) {
      remove = true;
      return;
    }
    final Vec2 c = centerPoint();
    final int lastStepFrame =
        isInIntro ? 0 : ((_age - RELEASE_TIME) * 6.0).floor();
    final PencilYetiEraseEffect eraseEffect = PencilYetiEraseEffect(
      world,
      c.x,
      c.y,
      facingLeft: _facingLeft,
      lastStepFrame: lastStepFrame,
    );
    eraseEffect.spawn_sound = Sound.SWOSH;
    world.addSprite(eraseEffect);
    remove = true;
  }

  @override
  collide(MovingSprite? other, ByteWorld? byteWorld, int? direction) {
    if (remove || isInIntro) {
      velocity = Vec2(0.0, 0.0);
      return;
    }
    if (networkType != NetworkType.REMOTE &&
        other is LocalPlayerSprite &&
        other.inGame() &&
        !isOwnedBySamePlayer(other) &&
        other.takesDamage(Mod.PENCIL_YETI) &&
        _bitePauseRemaining <= 0.0) {
      final Vec2 myCenter = centerPoint();
      final Vec2 targetCenter = other.centerPoint();
      final double dx = targetCenter.x - myCenter.x;
      final double dy = targetCenter.y - myCenter.y;
      if (dx * dx + dy * dy > BITE_RANGE * BITE_RANGE) {
        return;
      }
      // When ownerless/rogue, pass victim as inflictor so no one is credited the kill.
      other.takeDamage(BITE_DAMAGE, owner ?? other, Mod.PENCIL_YETI);
      velocity.x = 0.0;
      fullFramesOverNetwork = 6;
      world.playSoundAtSprite(this, Sound.SHARK_BITE);

      final bool killedTarget = other.health <= 0 || !other.inGame();
      if (killedTarget) {
        _swallowedTargetId = other.networkId;
        _swallowAnimRemaining = SWALLOW_DURATION;
        _bitePauseRemaining = SWALLOW_DURATION + 1.2;
        _biteAnimRemaining = 0.0;
        _yummiBubbleRemaining = 0.0;
      } else {
        _bitePauseRemaining = BITE_PAUSE_SECONDS;
        _biteAnimRemaining = BITE_ANIM_SECONDS;
        final Particles biteSparks = Particles(
          world,
          null,
          other.centerPoint(),
          Vec2(0.0, -30.0),
          radius: 14.0,
          count: 10,
          lifeTime: 18,
          shrinkPerStep: 0.85,
          particleType: ParticleEffects_ParticleType.BLOOD,
        );
        biteSparks.sendToNetwork = true;
        world.addSprite(biteSparks);
      }
      return;
    }
    if (byteWorld != null && direction != null) {
      final terrain = resolveTerrainCollision(
        byteWorld,
        direction,
        bounciness: 0.0,
        walkableHillHeight: LocalPlayerSprite.WALKABLE_HILL_PIXEL_HEIGHT,
      );
      if (terrain.onGround) {
        _onGround = true;
      }
      if (terrain.hitWall) {
        _hitWall = true;
        velocity.x = 0.0;
      }
    }
  }

  @override
  frame(double duration, int frameStep, [Vec2? gravity]) {
    final double prevAge = _age;
    _age += duration;

    if (!_flareSoundPlayed && prevAge < DRAW_DURATION && _age >= DRAW_DURATION) {
      _flareSoundPlayed = true;
      world.playSoundAtSprite(this, Sound.SHARK_SUNGLASSES);
    }
    if (!_aliveSoundPlayed && prevAge < RELEASE_TIME && _age >= RELEASE_TIME) {
      _aliveSoundPlayed = true;
      world.playSoundAtSprite(this, Sound.YETI_ROAR);
    }
    if (_biteAnimRemaining > 0.0) {
      _biteAnimRemaining = max(0.0, _biteAnimRemaining - duration);
    }
    if (_lockFlareRemaining > 0.0) {
      _lockFlareRemaining = max(0.0, _lockFlareRemaining - duration);
    }
    if (_swallowAnimRemaining > 0.0) {
      _swallowAnimRemaining = max(0.0, _swallowAnimRemaining - duration);
      if (_swallowAnimRemaining <= 0.0) {
        _yummiBubbleRemaining = YUMMI_BUBBLE_DURATION;
      }
    }
    if (_yummiBubbleRemaining > 0.0) {
      _yummiBubbleRemaining = max(0.0, _yummiBubbleRemaining - duration);
    }

    if (isInIntro) {
      gravityAffect = 0.0;
      flags |= Sprite.FLAG_NO_GRAVITY;
      velocity = Vec2(0.0, 0.0);
    } else {
      gravityAffect = 1.0;
      flags &= ~Sprite.FLAG_NO_GRAVITY;
    }

    if (networkType != NetworkType.REMOTE && !remove) {
      if (_age >= LIFETIME_SECONDS ||
          (explodeAfter != null && explodeAfter! <= 0)) {
        explode();
        return;
      }
      if (_bitePauseRemaining > 0.0) {
        _bitePauseRemaining = max(0.0, _bitePauseRemaining - duration);
      }
      if (_targetLockPauseRemaining > 0.0) {
        _targetLockPauseRemaining =
            max(0.0, _targetLockPauseRemaining - duration);
      }
      if (_jumpCooldown > 0.0) {
        _jumpCooldown = max(0.0, _jumpCooldown - duration);
      }

      if (isInIntro ||
          _bitePauseRemaining > 0.0 ||
          _targetLockPauseRemaining > 0.0) {
        velocity.x = 0.0;
        if (_targetLockPauseRemaining <= 0.0) {
          _chasingCrownTarget = false;
        }
        _stuckTime = 0.0;
        _lastProgressX = position.x;
        if (isInIntro) {
          velocity.y = 0.0;
        }
      } else {
        if ((position.x - _lastProgressX).abs() < STUCK_PROGRESS_EPSILON) {
          _stuckTime += duration;
        } else {
          _stuckTime = 0.0;
          _lastProgressX = position.x;
        }

        final LocalPlayerSprite? target = nearestHostileTarget();
        if (target != null && target.networkId != _lockedTargetId) {
          _lockedTargetId = target.networkId;
          _chasingCrownTarget = world.network().gameState
              .isLeadingByAtLeast(target.info.connectionId, 2);
          _targetLockPauseRemaining = TARGET_LOCK_PAUSE_SECONDS;
          _lockFlareRemaining = TARGET_LOCK_FLARE_DURATION;
          velocity.x = 0.0;
          _patrolInitialized = false;
          _facingLeft = target.centerPoint().x < centerPoint().x;
          world.playSoundAtSprite(this, Sound.YETI_ROAR);
          fullFramesOverNetwork = 4;
        } else if (target != null) {
          _lockedTargetId = target.networkId;
          _chasingCrownTarget = world.network().gameState
              .isLeadingByAtLeast(target.info.connectionId, 2);
          _patrolInitialized = false;
          final double moveSpeed =
              _chasingCrownTarget ? CROWN_CHASE_SPEED : WALK_SPEED;
          final Vec2 toTarget = target.centerPoint() - centerPoint();
          final double desiredSpeedX =
              toTarget.x.abs() < 4.0 ? 0.0 : (toTarget.x > 0 ? moveSpeed : -moveSpeed);
          final double accel = _onGround ? 900.0 : 420.0;
          if (velocity.x < desiredSpeedX) {
            velocity.x = min(desiredSpeedX, velocity.x + accel * duration);
          } else if (velocity.x > desiredSpeedX) {
            velocity.x = max(desiredSpeedX, velocity.x - accel * duration);
          }
          if (toTarget.x.abs() > 2.0) {
            _facingLeft = toTarget.x < 0.0;
          }

          final bool targetAboveNearby =
              toTarget.y < -20.0 && toTarget.x.abs() < 150.0;
          if (_onGround &&
              _jumpCooldown <= 0.0 &&
              (_hitWall ||
                  targetAboveNearby ||
                  _stuckTime > STUCK_JUMP_THRESHOLD_SECONDS)) {
            velocity.y = JUMP_VELOCITY;
            _onGround = false;
            _stuckTime = 0.0;
            _lastProgressX = position.x;
            _jumpCooldown = JUMP_COOLDOWN_SECONDS;
          }
        } else {
          _lockedTargetId = null;
          _chasingCrownTarget = false;
          if (_hitWall) {
            _facingLeft = !_facingLeft;
            _patrolInitialized = false;
          }
          if (!_patrolInitialized || velocity.x.abs() < 5.0) {
            final double dirX = _facingLeft ? -1.0 : 1.0;
            velocity.x = dirX * IDLE_PATROL_SPEED;
            _patrolInitialized = true;
          }
          if (_onGround &&
              _jumpCooldown <= 0.0 &&
              _stuckTime > STUCK_JUMP_THRESHOLD_SECONDS) {
            velocity.y = IDLE_HOP_VELOCITY;
            _onGround = false;
            _stuckTime = 0.0;
            _lastProgressX = position.x;
            _jumpCooldown = JUMP_COOLDOWN_SECONDS;
          }
        }
      }
    } else {
      if (velocity.x.abs() > 2.0) {
        _facingLeft = velocity.x < 0.0;
      }
    }

    _onGround = false;
    _hitWall = false;
    super.frame(duration, frameStep, isInIntro ? null : gravity);
    angle = 0.0;
  }

  @override
  int extraSendFlags() => isInIntro ? Sprite.FLAG_NO_GRAVITY : 0;

  @override
  ExtraSpriteData addExtraNetworkData() {
    explodeAfter ??= max(0.0, LIFETIME_SECONDS - _age);
    final ExtraSpriteData data = super.addExtraNetworkData();
    final int stateFlags = (isSketching ? 1 : 0) |
        (isFlaring ? 2 : 0) |
        (isBiting ? 4 : 0) |
        (_facingLeft ? 8 : 0) |
        (_chasingCrownTarget ? 16 : 0) |
        (_rogue ? 32 : 0);
    data.extraInt.add(stateFlags);
    data.extraInt.add(_lockedTargetId ?? -1);
    data.extraInt.add(_swallowedTargetId ?? -1);
    data.extraFloat.add(_age);
    data.extraFloat.add(_biteAnimRemaining);
    data.extraFloat.add(_swallowAnimRemaining);
    data.extraFloat.add(_yummiBubbleRemaining);
    data.extraFloat.add(_lockFlareRemaining);
    return data;
  }

  @override
  void parseExtraNetworkData(ExtraSpriteData data) {
    super.parseExtraNetworkData(data);
    if (data.extraInt.length >= 4) {
      final int stateFlags = data.extraInt[3];
      _facingLeft = (stateFlags & 8) != 0;
      _chasingCrownTarget = (stateFlags & 16) != 0;
      _rogue = (stateFlags & 32) != 0;
      if (_rogue) {
        owner = null;
      }
    }
    if (data.extraInt.length >= 5) {
      final int? prevLockedId = _lockedTargetId;
      final int? nextLockedId = data.extraInt[4] >= 0 ? data.extraInt[4] : null;
      _lockedTargetId = nextLockedId;
      if (networkType == NetworkType.REMOTE &&
          nextLockedId != null &&
          nextLockedId != prevLockedId) {
        world.playSoundAtSprite(this, Sound.YETI_ROAR);
      }
    }
    if (data.extraInt.length >= 6) {
      _swallowedTargetId = data.extraInt[5] >= 0 ? data.extraInt[5] : null;
    }
    if (data.extraFloat.length >= 4) {
      _age = data.extraFloat[2];
      _biteAnimRemaining = data.extraFloat[3];
    }
    if (data.extraFloat.length >= 6) {
      _swallowAnimRemaining = data.extraFloat[4];
      _yummiBubbleRemaining = data.extraFloat[5];
    }
    if (data.extraFloat.length >= 7) {
      _lockFlareRemaining = data.extraFloat[6];
    }
  }

  // Separate SkiFree/Ski-or-Die silhouette strokes:
  // oval body, boxy head with corner horns, stick arms + 3-prong claws,
  // and stick legs + 3-prong feet.
  static const List<Point<double>> _bodyOutlinePts = [
    Point(-12, -2),
    Point(-6, -7),
    Point(6, -7),
    Point(12, -2),
    Point(13, 8),
    Point(8, 15),
    Point(-8, 15),
    Point(-13, 8),
    Point(-12, -2),
  ];
  static const List<Point<double>> _headOutlinePts = [
    Point(-9, -8),
    Point(-10, -25),
    Point(-12, -31),
    Point(-6, -27),
    Point(6, -27),
    Point(12, -31),
    Point(10, -25),
    Point(9, -8),
    Point(-9, -8),
  ];
  static const List<Point<double>> _leftLegPts = [
    Point(-6, 15),
    Point(-9, 24),
    Point(-10, 29),
  ];
  static const List<Point<double>> _rightLegPts = [
    Point(6, 15),
    Point(9, 24),
    Point(10, 29),
  ];
  static const List<Point<double>> _leftArmPts = [
    Point(-12, -2),
    Point(-22, -6),
    Point(-26, -18),
  ];
  static const List<Point<double>> _rightArmPts = [
    Point(12, -2),
    Point(22, -6),
    Point(26, -18),
  ];

  @override
  draw(CanvasRenderingContext2D context, bool debug) {
    final Vec2 c = centerPoint();
    final bool sketching = isSketching;
    final bool flaring = isFlaring;

    // Frantic 14 FPS flipbook cadence once alive for jittery retro leg spasms.
    final int stepFrame =
        isInIntro ? 0 : ((_age - RELEASE_TIME) * 14.0).floor();
    final bool isStandingStill = velocity.x.abs() <= 5.0;
    final bool faceCamera =
        isInIntro || isStandingStill || isBiting || isSwallowing || hasYummiBubble;
    final double bobY =
        isInIntro ? 0.0 : (sin(stepFrame * 1.1).abs() * -2.0).roundToDouble();

    if (sketching) {
      context.save();
      context.translate(c.x, c.y + bobY);
      if (_facingLeft) {
        context.scale(-1.0, 1.0);
      }
      _drawSketchingYeti(context, sketchProgress);
      context.restore();
    } else if (flaring) {
      context.save();
      context.translate(c.x, c.y + bobY);
      if (_facingLeft) {
        context.scale(-1.0, 1.0);
      }
      _drawFlaringCompleteSketch(context, flareProgress);
      context.restore();
    } else {
      final double swallowT = isSwallowing
          ? (1.0 - _swallowAnimRemaining / SWALLOW_DURATION).clamp(0.0, 1.0)
          : 0.0;
      final bool huntingChomp =
          _lockedTargetId != null && !isSwallowing && !hasYummiBubble;
      final bool fastChompOpen = huntingChomp && sin(_age * 38.0) > 0.0;

      context.save();
      context.translate(c.x.roundToDouble(), (c.y + bobY).roundToDouble());
      if (_facingLeft) {
        context.scale(-1.0, 1.0);
      }
      if (faceCamera) {
        _drawAlivePoseStatic(
          context,
          stepFrame,
          facingLeft: _facingLeft,
          biting: isBiting,
          swallowProgress: swallowT,
          pattingTummy: hasYummiBubble,
          fastChompOpen: fastChompOpen,
          rogue: _rogue,
        );
      } else {
        _drawSideWalkPoseStatic(
          context,
          stepFrame,
          fastChompOpen: fastChompOpen,
          rogue: _rogue,
        );
      }
      if (isSwallowing) {
        _drawSwallowedVictimInMouth(context, swallowT);
      }
      context.restore();
    }

    final double lockFlareT = lockFlareProgress;
    if (_lockFlareRemaining > 0.0 && lockFlareT > 0.0 && lockFlareT < 1.0) {
      HunterSharkProjectile.drawLensFlare(
        context,
        c.x,
        c.y + bobY - 19.0,
        lockFlareT,
        isRed: true,
        scale: 0.72,
      );
      if (_lockedTargetId != null) {
        final Sprite? targetSprite = world.spriteIndex[_lockedTargetId!];
        if (targetSprite is LocalPlayerSprite && targetSprite.inGame()) {
          final Vec2 tc = targetSprite.centerPoint();
          HunterSharkProjectile.drawLensFlare(
            context,
            tc.x,
            tc.y,
            lockFlareT,
            isRed: true,
            scale: 0.72,
          );
        }
      }
    }

    if (!isInIntro && hasYummiBubble) {
      _drawTextSpeechBubble(
          context, c.x, c.y - YETI_HEIGHT * 0.5 - 22.0, "YUMMI!");
    } else if (!isInIntro && _chasingCrownTarget) {
      _drawCrownSpeechBubble(context, c.x, c.y - YETI_HEIGHT * 0.5 - 20.0);
    }

    if (debug) {
      super.draw(context, true);
    }
  }

  /// Draws the victim player's sprite at full size being pulled into the
  /// giant mouth and swallowed whole without shrinking.
  void _drawSwallowedVictimInMouth(
      CanvasRenderingContext2D context, double swallowT) {
    if (_swallowedTargetId == null || swallowT > 0.80) {
      return;
    }
    final Sprite? target = world.spriteIndex[_swallowedTargetId!];
    if (target == null) {
      return;
    }
    final double pullU = (swallowT / 0.55).clamp(0.0, 1.0);
    final double disappearU =
        swallowT < 0.55 ? 0.0 : ((swallowT - 0.55) / 0.25).clamp(0.0, 1.0);
    final double pullX = (1.0 - pullU) * 22.0;
    final double pullY = -10.0 + sin(pullU * pi) * -6.0 + pullU * 9.0 + disappearU * 4.0;

    context.save();
    if (swallowT >= 0.55) {
      // Clip to the inside of the giant mouth as the player disappears whole.
      context.beginPath();
      context.rect(-22.0, -20.0, 44.0, 38.0);
      context.clip();
      context.globalAlpha = (1.0 - disappearU).clamp(0.0, 1.0);
    }
    context.translate(pullX, pullY);
    context.rotate(pullU * 0.28);
    final HTMLImageElement img = world.imageIndex().getImageById(target.imageId);
    if (img.width > 0 && img.height > 0) {
      final double fw = (img.width / max(1, target.frames)).toDouble();
      final double fh = img.height.toDouble();
      context.drawImage(
        img,
        0,
        0,
        fw,
        fh,
        -17.0,
        -17.0,
        34.0,
        34.0,
      );
    }
    context.restore();
  }

  void _drawTextSpeechBubble(
      CanvasRenderingContext2D context, double bx, double by, String text) {
    const double w = 68.0;
    const double h = 24.0;
    context.save();
    context.fillStyle = "#fffdf2".toJS;
    context.strokeStyle = "#111111".toJS;
    context.lineWidth = 2.0;
    context.beginPath();
    context.roundRect(bx - w * 0.5, by - h * 0.5, w, h, 8.0.toJS);
    context.fill();
    context.stroke();

    context.beginPath();
    context.moveTo(bx - 5.0, by + h * 0.5 - 1.0);
    context.lineTo(bx - 1.0, by + h * 0.5 + 7.0);
    context.lineTo(bx + 5.0, by + h * 0.5 - 1.0);
    context.closePath();
    context.fill();
    context.stroke();

    context.font = "bold 13px Comic Sans MS, Arial, sans-serif";
    context.textAlign = "center";
    context.textBaseline = "middle";
    context.fillStyle = "#e63946".toJS;
    context.fillText(text, bx, by + 1.0);
    context.restore();
  }

  void _drawCrownSpeechBubble(
      CanvasRenderingContext2D context, double bx, double by) {
    const double w = 36.0;
    const double h = 22.0;
    context.save();
    context.fillStyle = "#fffdf2".toJS;
    context.strokeStyle = "#111111".toJS;
    context.lineWidth = 2.0;
    context.beginPath();
    context.roundRect(bx - w * 0.5, by - h * 0.5, w, h, 8.0.toJS);
    context.fill();
    context.stroke();

    context.beginPath();
    context.moveTo(bx - 4.0, by + h * 0.5 - 1.0);
    context.lineTo(bx - 1.0, by + h * 0.5 + 7.0);
    context.lineTo(bx + 5.0, by + h * 0.5 - 1.0);
    context.closePath();
    context.fill();
    context.stroke();

    drawKingCrown(
      context,
      bx - 6.0,
      by + 2.0,
      scale: 0.72,
      alpha: 1.0,
    );

    context.font = "bold 15px Comic Sans MS, Arial, sans-serif";
    context.textAlign = "left";
    context.textBaseline = "middle";
    context.fillStyle = "#e63946".toJS;
    context.fillText("!", bx + 7.0, by + 1.0);
    context.restore();
  }

  /// Draws a faint ruled notebook-paper square behind the sketch/erase phases.
  static void drawNotebookPaperBackdrop(
    CanvasRenderingContext2D context, {
    double alpha = 1.0,
  }) {
    if (alpha <= 0.0) return;
    context.save();
    context.globalAlpha = alpha.clamp(0.0, 1.0);
    context.fillStyle = "#ffffff".toJS;
    context.strokeStyle = "#8ba8db".toJS;
    context.lineWidth = 1.2;
    context.beginPath();
    context.rect(-32, -34, 64, 68);
    context.fill();
    context.stroke();
    // Subtle ruled notebook lines.
    context.strokeStyle = "rgba(120, 160, 220, 0.42)".toJS;
    context.lineWidth = 0.8;
    context.beginPath();
    for (double y = -22.0; y <= 26.0; y += 12.0) {
      context.moveTo(-31, y);
      context.lineTo(31, y);
    }
    context.stroke();
    context.restore();
  }

  /// Draws the SkiFree-style grey yeti progressively from 0..1 while the
  /// wooden pencil tip closely follows each active stroke!
  void _drawSketchingYeti(CanvasRenderingContext2D context, double p) {
    drawNotebookPaperBackdrop(context);
    context.lineCap = "round";
    context.lineJoin = "round";
    context.strokeStyle = "#111111".toJS;
    context.lineWidth = 2.4;

    Point<double> activeTip = _bodyOutlinePts.first;

    // 1. Separate oval grey body (0.00 -> 0.25).
    if (p > 0.0) {
      final double t = (p / 0.25).clamp(0.0, 1.0);
      if (t >= 1.0) {
        _fillGreyBody(context);
      }
      activeTip = _drawPartialPolyline(context, _bodyOutlinePts, t);
    }

    // 2. Separate boxy grey head with corner horns (0.25 -> 0.50).
    if (p > 0.25) {
      final double t = ((p - 0.25) / 0.25).clamp(0.0, 1.0);
      if (t >= 1.0) {
        _fillGreyHead(context);
      }
      activeTip = _drawPartialPolyline(context, _headOutlinePts, t);
    }

    // 3. Stick legs & 3-prong feet (0.50 -> 0.68).
    if (p > 0.50) {
      final double t = ((p - 0.50) / 0.09).clamp(0.0, 1.0);
      activeTip = _drawPartialPolyline(context, _leftLegPts, t);
      if (t >= 1.0) {
        _drawThreeProngClaw(context, -10, 29, pointingDown: true);
      }
    }
    if (p > 0.59) {
      final double t = ((p - 0.59) / 0.09).clamp(0.0, 1.0);
      activeTip = _drawPartialPolyline(context, _rightLegPts, t);
      if (t >= 1.0) {
        _drawThreeProngClaw(context, 10, 29, pointingDown: true);
      }
    }

    // 4. Stick arms & 3-prong claws (0.68 -> 0.84).
    if (p > 0.68) {
      final double t = ((p - 0.68) / 0.08).clamp(0.0, 1.0);
      activeTip = _drawPartialPolyline(context, _leftArmPts, t);
      if (t >= 1.0) {
        _drawThreeProngClaw(context, -26, -18, pointingDown: false);
      }
    }
    if (p > 0.76) {
      final double t = ((p - 0.76) / 0.08).clamp(0.0, 1.0);
      activeTip = _drawPartialPolyline(context, _rightArmPts, t);
      if (t >= 1.0) {
        _drawThreeProngClaw(context, 26, -18, pointingDown: false);
      }
    }

    // 5. Angry brows, red eyes, and black mouth with yellow teeth (0.84 -> 1.00).
    if (p > 0.84) {
      _drawAngryFaceDetails(context, stepFrame: 0);
      activeTip = const Point<double>(-4.0, -21.0);
    }
    if (p > 0.92) {
      _drawYellowToothMouth(context, giantMouth: false);
      final double mouthU = ((p - 0.92) / 0.08).clamp(0.0, 1.0);
      activeTip = Point<double>(-7.0 + mouthU * 14.0, -14.0);
    }

    drawWoodenPencil(context, activeTip.x, activeTip.y,
        angleOffset: sin(_age * 28.0) * 0.10);
  }

  /// 300ms bright edge-flare around the finished doodle right before it comes alive.
  void _drawFlaringCompleteSketch(CanvasRenderingContext2D context, double t) {
    drawNotebookPaperBackdrop(context, alpha: 1.0 - t);
    final double pulse = sin(t * pi).clamp(0.0, 1.0);

    context.save();
    context.lineCap = "round";
    context.lineJoin = "round";
    context.strokeStyle = "rgba(255, 232, 72, ${0.85 * pulse})".toJS;
    context.lineWidth = 8.0 + pulse * 6.0;
    _strokeFullSilhouette(context);
    context.strokeStyle = "rgba(120, 240, 255, ${0.75 * pulse})".toJS;
    context.lineWidth = 4.0 + pulse * 3.0;
    _strokeFullSilhouette(context);
    context.restore();

    _drawAlivePoseStatic(
      context,
      0,
      facingLeft: _facingLeft,
      biting: false,
      swallowProgress: 0.0,
      headTurn: 0.0,
    );
  }

  void _strokeFullSilhouette(CanvasRenderingContext2D context) {
    context.beginPath();
    for (final List<Point<double>> poly in const [
      _bodyOutlinePts,
      _headOutlinePts,
      _leftLegPts,
      _rightLegPts,
      _leftArmPts,
      _rightArmPts,
    ]) {
      context.moveTo(poly.first.x, poly.first.y);
      for (int i = 1; i < poly.length; i++) {
        context.lineTo(poly[i].x, poly[i].y);
      }
    }
    context.stroke();
  }

  static void _fillGreyBody(CanvasRenderingContext2D context) {
    context.fillStyle = "#b8bcc4".toJS;
    context.beginPath();
    context.ellipse(0, 4, 13, 12.5, 0, 0, pi * 2.0);
    context.fill();
  }

  static void _fillGreyHead(CanvasRenderingContext2D context) {
    context.fillStyle = "#b8bcc4".toJS;
    context.beginPath();
    context.moveTo(_headOutlinePts.first.x, _headOutlinePts.first.y);
    for (int i = 1; i < _headOutlinePts.length; i++) {
      context.lineTo(_headOutlinePts[i].x, _headOutlinePts[i].y);
    }
    context.closePath();
    context.fill();
  }

  static void _drawThreeProngClaw(
    CanvasRenderingContext2D context,
    double x,
    double y, {
    required bool pointingDown,
  }) {
    context.beginPath();
    if (pointingDown) {
      context.moveTo(x - 5, y + 3);
      context.lineTo(x, y);
      context.lineTo(x + 5, y + 3);
      context.moveTo(x, y);
      context.lineTo(x, y + 4);
    } else {
      context.moveTo(x - 4, y - 5);
      context.lineTo(x, y);
      context.lineTo(x + 4, y - 5);
      context.moveTo(x, y);
      context.lineTo(x, y - 6);
    }
    context.stroke();
  }

  Point<double> _drawPartialPolyline(
      CanvasRenderingContext2D context, List<Point<double>> pts, double t) {
    if (pts.length < 2 || t <= 0.0) {
      return pts.first;
    }
    final int totalSegs = pts.length - 1;
    final double scaled = t.clamp(0.0, 1.0) * totalSegs;
    final int fullSegs = scaled.floor();
    final double rem = scaled - fullSegs;

    context.beginPath();
    context.moveTo(pts.first.x, pts.first.y);
    for (int i = 0; i < fullSegs && i < totalSegs; i++) {
      context.lineTo(pts[i + 1].x, pts[i + 1].y);
    }
    Point<double> tip = pts[min(fullSegs, pts.length - 1)];
    if (fullSegs < totalSegs && rem > 0.0) {
      final Point<double> a = pts[fullSegs];
      final Point<double> b = pts[fullSegs + 1];
      tip = Point<double>(a.x + (b.x - a.x) * rem, a.y + (b.y - a.y) * rem);
      context.lineTo(tip.x, tip.y);
    }
    context.stroke();
    return tip;
  }

  static const double _PX = 2.0;

  static void _pxRect(
    CanvasRenderingContext2D context,
    int gx,
    int gy,
    int gw,
    int gh,
    String color,
  ) {
    context.fillStyle = color.toJS;
    context.fillRect(gx * _PX, gy * _PX, gw * _PX, gh * _PX);
  }

  static void _pxLine(
    CanvasRenderingContext2D context,
    int x0,
    int y0,
    int x1,
    int y1,
    String color,
  ) {
    context.fillStyle = color.toJS;
    int dx = (x1 - x0).abs();
    int sx = x0 < x1 ? 1 : -1;
    int dy = -(y1 - y0).abs();
    int sy = y0 < y1 ? 1 : -1;
    int err = dx + dy;
    int x = x0;
    int y = y0;
    while (true) {
      context.fillRect(x * _PX, y * _PX, _PX, _PX);
      if (x == x1 && y == y1) break;
      final int e2 = 2 * err;
      if (e2 >= dy) {
        err += dy;
        x += sx;
      }
      if (e2 <= dx) {
        err += dx;
        y += sy;
      }
    }
  }

  static void _pxOval(
    CanvasRenderingContext2D context,
    int cx,
    int cy,
    int rx,
    int ry,
    String fillColor,
    String borderColor,
  ) {
    for (int dy = -ry; dy <= ry; dy++) {
      final double normY = dy / ry;
      final int halfW = (rx * sqrt(max(0.0, 1.0 - normY * normY))).round();
      if (halfW <= 0) {
        _pxRect(context, cx, cy + dy, 1, 1, borderColor);
        continue;
      }
      if (dy == -ry || dy == ry) {
        _pxRect(context, cx - halfW, cy + dy, halfW * 2 + 1, 1, borderColor);
      } else {
        _pxRect(context, cx - halfW, cy + dy, halfW * 2 + 1, 1, fillColor);
        _pxRect(context, cx - halfW, cy + dy, 1, 1, borderColor);
        _pxRect(context, cx + halfW, cy + dy, 1, 1, borderColor);
      }
    }
  }

  static void _pxClaw(
    CanvasRenderingContext2D context,
    int gx,
    int gy, {
    required bool pointingDown,
  }) {
    if (pointingDown) {
      _pxLine(context, gx, gy, gx - 2, gy + 2, "#111111");
      _pxLine(context, gx, gy, gx, gy + 2, "#111111");
      _pxLine(context, gx, gy, gx + 2, gy + 2, "#111111");
    } else {
      _pxLine(context, gx, gy, gx - 2, gy - 2, "#111111");
      _pxLine(context, gx, gy, gx, gy - 3, "#111111");
      _pxLine(context, gx, gy, gx + 2, gy - 2, "#111111");
    }
  }

  static void drawFrozenPose(
    CanvasRenderingContext2D context,
    double cx,
    double cy,
    int stepFrame, {
    required bool facingLeft,
  }) {
    final double bobY = (sin(stepFrame * 1.1).abs() * -2.0).roundToDouble();
    context.save();
    context.translate(cx.roundToDouble(), (cy + bobY).roundToDouble());
    if (facingLeft) {
      context.scale(-1.0, 1.0);
    }
    _drawAlivePoseStatic(
      context,
      stepFrame,
      facingLeft: facingLeft,
      biting: false,
      swallowProgress: 0.0,
    );
    context.restore();
  }

  static void _drawSideWalkPoseStatic(
    CanvasRenderingContext2D context,
    int stepFrame, {
    bool fastChompOpen = false,
    bool rogue = false,
  }) {
    final String bodyColor = rogue ? "#b81d1d" : "#c0c0c0";
    final String outlineColor = rogue ? "#240505" : "#111111";
    final String eyeColor = rogue ? "#ffea00" : "#e61919";
    // Erratic 13-frame asymmetric pixel spasm cycle facing +x (mirrored when left).
    const List<int> frontStrideSeq = [-6, 5, -2, 6, 1, -5, 4, -6, 3, -1, 6, -4, 2];
    const List<int> backStrideSeq = [5, -6, 4, -3, 6, -5, -1, 5, -6, 2, -4, 6, -3];
    const List<int> liftFrontSeq = [3, 0, 5, 1, 4, 0, 2, 5, 0, 3, 1, 4, 0];
    const List<int> liftBackSeq = [0, 4, 1, 5, 0, 3, 5, 1, 4, 0, 2, 0, 5];
    const List<int> frontKneeSeq = [2, -3, 3, -1, -3, 2, -2, 3, -1, 2, -3, 1, -2];
    const List<int> backKneeSeq = [-3, 2, -1, 3, -2, 1, 3, -3, 2, -2, 3, -1, 2];
    final int f = stepFrame % frontStrideSeq.length;
    final int frontStride = frontStrideSeq[f];
    final int backStride = backStrideSeq[f];
    final int liftFront = liftFrontSeq[f];
    final int liftBack = liftBackSeq[f];
    final int armSwing = frontStrideSeq[(f + 3) % frontStrideSeq.length] ~/ 2;

    // 1. Back leg (with independent knee spasm) & back arm.
    final int backFootX = -1 + backStride;
    final int backFootY = 14 - liftBack;
    final int backKneeX = -1 + (backStride ~/ 2) + backKneeSeq[f];
    final int backKneeY = 11 - (liftBack ~/ 2);
    _pxLine(context, -1, 8, backKneeX, backKneeY, outlineColor);
    _pxLine(context, backKneeX, backKneeY, backFootX, backFootY, outlineColor);
    _pxClaw(context, backFootX, backFootY, pointingDown: true);

    final int backHandX = 3 - armSwing;
    const int backHandY = -3;
    _pxLine(context, -2, 0, backHandX, backHandY, outlineColor);
    _pxClaw(context, backHandX, backHandY, pointingDown: false);

    // 2. Crisp pixel-art oval body (grey, or crimson Horned Reaper when rogue).
    _pxOval(context, 0, 2, 6, 7, bodyColor, outlineColor);

    // 3. Front leg (with independent knee spasm).
    final int frontFootX = 1 + frontStride;
    final int frontFootY = 14 - liftFront;
    final int frontKneeX = 1 + (frontStride ~/ 2) + frontKneeSeq[f];
    final int frontKneeY = 11 - (liftFront ~/ 2);
    _pxLine(context, 1, 8, frontKneeX, frontKneeY, outlineColor);
    _pxLine(context, frontKneeX, frontKneeY, frontFootX, frontFootY, outlineColor);
    _pxClaw(context, frontFootX, frontFootY, pointingDown: true);

    // 4. Side-profile boxy pixel head facing right (+x).
    _pxRect(context, -3, -13, 8, 9, outlineColor);
    _pxRect(context, -2, -12, 6, 7, bodyColor);
    // Snout & horns (bigger curved demon horns when rogue).
    _pxRect(context, 4, -10, 2, 5, outlineColor);
    _pxRect(context, 3, -9, 2, 3, bodyColor);
    _pxRect(context, -4, rogue ? -16 : -15, 1, rogue ? 3 : 2, outlineColor);
    _pxRect(context, 4, rogue ? -16 : -15, 1, rogue ? 3 : 2, outlineColor);
    if (rogue) {
      _pxRect(context, -5, -17, 1, 1, "#ffaa00");
      _pxRect(context, 5, -17, 1, 1, "#ffaa00");
    }
    // Angry brow + eye.
    _pxLine(context, 1, -12, 4, -11, outlineColor);
    _pxRect(context, 3, -10, 1, 1, eyeColor);
    // Side chomping black mouth + yellow pixel teeth.
    final int mouthDrop = fastChompOpen ? 2 : 0;
    _pxRect(context, 1, -8, 5, 3 + mouthDrop, "#111111");
    if (fastChompOpen) {
      _pxRect(context, 3, -6, 2, 1, "#e61919");
    }
    for (final int tx in const [2, 4]) {
      _pxRect(context, tx, -8, 1, 1, "#ffe600");
      if (fastChompOpen) {
        _pxRect(context, tx, -6 + mouthDrop, 1, 1, "#ffe600");
      }
    }

    // 5. Front reaching pixel arm + 3-prong claw.
    final int frontHandX = 8 + armSwing;
    const int frontHandY = -5;
    _pxLine(context, 3, 0, frontHandX, frontHandY, outlineColor);
    _pxClaw(context, frontHandX, frontHandY, pointingDown: false);
  }

  static void _drawAlivePoseStatic(
    CanvasRenderingContext2D context,
    int stepFrame, {
    required bool facingLeft,
    required bool biting,
    required double swallowProgress,
    bool pattingTummy = false,
    bool fastChompOpen = false,
    bool rogue = false,
    double? headTurn,
  }) {
    final String bodyColor = rogue ? "#b81d1d" : "#c0c0c0";
    final String outlineColor = rogue ? "#240505" : "#111111";
    const List<int> wobbleSeq = [-2, 0, 2, 0];
    const List<int> liftLSeq = [2, 0, 0, 0];
    const List<int> liftRSeq = [0, 0, 2, 0];
    final int f = stepFrame % 4;
    final int legWobble = wobbleSeq[f];
    final int legLiftL = liftLSeq[f];
    final int legLiftR = liftRSeq[f];
    final int armFlail = wobbleSeq[(f + 1) % 4];
    final bool giantMouth =
        swallowProgress > 0.0 && swallowProgress < 0.82;

    // 1. Stick legs + 3-prong pixel feet.
    final int lx = -5 - (legWobble ~/ 2);
    final int ly = 14 - legLiftL;
    final int rx = 5 + (legWobble ~/ 2);
    final int ry = 14 - legLiftR;
    _pxLine(context, -3, 8, -4 + (legWobble ~/ 2), 11, outlineColor);
    _pxLine(context, -4 + (legWobble ~/ 2), 11, lx, ly, outlineColor);
    _pxLine(context, 3, 8, 4 - (legWobble ~/ 2), 11, outlineColor);
    _pxLine(context, 4 - (legWobble ~/ 2), 11, rx, ry, outlineColor);
    _pxClaw(context, lx, ly, pointingDown: true);
    _pxClaw(context, rx, ry, pointingDown: true);

    // 2. Back stick arm + 3-prong pixel claw.
    final int backHandX = -12;
    final int backHandY = -8 + armFlail;
    _pxLine(context, -6, 0, -10, -2 + (armFlail ~/ 2), outlineColor);
    _pxLine(context, -10, -2 + (armFlail ~/ 2), backHandX, backHandY, outlineColor);
    _pxClaw(context, backHandX, backHandY, pointingDown: false);

    // 3. Separate pixel-art oval body (grey, or crimson Horned Reaper when rogue).
    _pxOval(context, 0, 2, 7, 7, bodyColor, outlineColor);

    // 4. Front stick arm: tummy pat after meal, or reaching out.
    if (pattingTummy) {
      final int patY = 2 + (stepFrame % 2 == 0 ? 0 : 2);
      _pxLine(context, 6, 0, 7, 3, outlineColor);
      _pxLine(context, 7, 3, 1, patY, outlineColor);
      _pxRect(context, -1, patY - 1, 1, 1, outlineColor);
      _pxRect(context, -1, patY + 1, 1, 1, outlineColor);
    } else {
      final int frontHandX = 12;
      final int frontHandY = -8 - armFlail;
      _pxLine(context, 6, 0, 10, -2 - (armFlail ~/ 2), outlineColor);
      _pxLine(context, 10, -2 - (armFlail ~/ 2), frontHandX, frontHandY, outlineColor);
      _pxClaw(context, frontHandX, frontHandY, pointingDown: false);
    }

    // 5. Boxy pixel head with horns, angry brows, glowing eyes & yellow teeth.
    _pxRect(context, -5, -13, 11, 9, outlineColor);
    _pxRect(context, -4, -12, 9, 7, bodyColor);
    // Top-left & top-right pixel horns (tall curved Horned Reaper horns when rogue).
    _pxRect(context, -5, rogue ? -15 : -14, 1, rogue ? 2 : 1, outlineColor);
    _pxRect(context, 5, rogue ? -15 : -14, 1, rogue ? 2 : 1, outlineColor);
    if (rogue) {
      _pxRect(context, -6, -16, 1, 1, "#ffaa00");
      _pxRect(context, 6, -16, 1, 1, "#ffaa00");
    }

    _drawAngryFaceDetails(context, stepFrame: stepFrame, rogue: rogue);
    _drawYellowToothMouth(
      context,
      giantMouth: giantMouth || biting,
      fastChompOpen: fastChompOpen,
    );
  }

  static void _drawAngryFaceDetails(
    CanvasRenderingContext2D context, {
    required int stepFrame,
    bool rogue = false,
  }) {
    // Angry V-shaped black pixel eyebrows.
    _pxLine(context, -4, -12, -1, -11, "#111111");
    _pxLine(context, 4, -12, 1, -11, "#111111");
    // Two crisp pixel eyes (red normally, blazing yellow when Horned-Reaper rogue).
    final int j = (stepFrame % 2 == 0) ? 1 : 0;
    final String eyeColor = rogue ? "#ffea00" : "#e61919";
    _pxRect(context, -3 + j, -10, 1, 1, eyeColor);
    _pxRect(context, 1 + j, -10, 1, 1, eyeColor);
  }

  static void _drawYellowToothMouth(
    CanvasRenderingContext2D context, {
    required bool giantMouth,
    bool fastChompOpen = false,
  }) {
    if (giantMouth) {
      // Giant wide-open pixelated black mouth large enough to swallow a player whole!
      _pxRect(context, -12, -11, 24, 21, "#111111");
      // Red tongue inside the gaping mouth.
      _pxRect(context, -3, 4, 6, 4, "#e61919");
      // Big yellow upper & lower fang-teeth.
      for (final int tx in const [-8, -4, 0, 4, 8]) {
        _pxRect(context, tx - 1, -11, 2, 3, "#ffe600");
        _pxRect(context, tx - 1, 7, 2, 3, "#ffe600");
      }
      return;
    }

    // Classic SkiFree black mouth bar with bright yellow vertical pixel teeth!
    final int mouthDrop = fastChompOpen ? 2 : 0;
    _pxRect(context, -4, -8, 9, 3 + mouthDrop, "#111111");
    if (fastChompOpen) {
      _pxRect(context, -1, -6, 3, 1, "#e61919");
    }
    for (final int tx in const [-3, -1, 1, 3]) {
      _pxRect(context, tx, -8, 1, 1, "#ffe600");
      if (fastChompOpen) {
        _pxRect(context, tx, -6 + mouthDrop, 1, 1, "#ffe600");
      }
    }
  }

  static void drawWoodenPencil(
    CanvasRenderingContext2D context,
    double originX,
    double originY, {
    double angleOffset = 0.0,
    bool eraserFirst = false,
  }) {
    context.save();
    context.translate(originX, originY);
    context.rotate(-0.68 + angleOffset);
    if (eraserFirst) {
      context.scale(-1.0, 1.0);
      context.translate(-47.0, 0.0);
    }

    context.fillStyle = "#1f2430".toJS;
    context.beginPath();
    context.moveTo(0, 0);
    context.lineTo(5, -2.5);
    context.lineTo(5, 2.5);
    context.closePath();
    context.fill();

    context.fillStyle = "#f2c68d".toJS;
    context.beginPath();
    context.moveTo(5, -2.5);
    context.lineTo(12, -5.0);
    context.lineTo(12, 5.0);
    context.lineTo(5, 2.5);
    context.closePath();
    context.fill();

    context.fillStyle = "#ffd13b".toJS;
    context.strokeStyle = "#2b2d42".toJS;
    context.lineWidth = 1.4;
    context.beginPath();
    context.rect(12, -5, 24, 10);
    context.fill();
    context.stroke();

    context.fillStyle = "#cfd8e3".toJS;
    context.fillRect(36, -5, 5, 10);
    context.fillStyle = "#ff7aa8".toJS;
    context.fillRect(41, -4.5, 6, 9);

    context.restore();
  }

  @override
  SpriteConstructor remoteRepresentation() {
    return SpriteConstructor.PENCIL_YETI;
  }
}

/// Death animation for [PencilYetiProjectile]: the #2 pencil flips around to
/// its pink eraser side and scrubs back and forth, erasing the yeti's last
/// frozen frame top-to-bottom.
class PencilYetiEraseEffect extends MovingSprite {
  static const double DURATION = 2.2;

  double _age = 0.0;
  final bool _facingLeft;
  final int _lastStepFrame;

  PencilYetiEraseEffect(
    WormWorld world,
    double centerX,
    double centerY, {
    bool facingLeft = false,
    int lastStepFrame = 0,
  })  : _facingLeft = facingLeft,
        _lastStepFrame = lastStepFrame,
        super(
          Vec2(centerX - PencilYetiProjectile.YETI_WIDTH * 0.5,
              centerY - PencilYetiProjectile.YETI_HEIGHT * 0.5),
          Vec2(PencilYetiProjectile.YETI_WIDTH,
              PencilYetiProjectile.YETI_HEIGHT),
          SpriteType.CUSTOM,
        ) {
    this.velocity = Vec2.ZERO;
    this.gravityAffect = 0.0;
    this.flags |= Sprite.FLAG_NO_GRAVITY;
    this.collision = false;
    this.networkType = NetworkType.LOCAL;
    this.lifeTime = 180;
  }

  @override
  frame(double duration, int frameStep, [Vec2? gravity]) {
    _age += duration;
    if (_age >= DURATION) {
      remove = true;
    }
  }

  @override
  draw(CanvasRenderingContext2D context, bool debug) {
    final double t = (_age / DURATION).clamp(0.0, 1.0);
    final Vec2 c = centerPoint();
    final double eraseY = -36.0 + t * 72.0;

    // 0. Ruled notebook-paper backdrop during the eraser animation.
    context.save();
    context.translate(c.x, c.y);
    PencilYetiProjectile.drawNotebookPaperBackdrop(
      context,
      alpha: t > 0.75 ? ((1.0 - t) / 0.25).clamp(0.0, 1.0) : 1.0,
    );
    context.restore();

    // 1. Draw the yeti's last frozen frame, clipped away top-to-bottom.
    context.save();
    context.beginPath();
    context.rect(c.x - 42.0, c.y + eraseY, 84.0, 42.0 - eraseY);
    context.clip();
    PencilYetiProjectile.drawFrozenPose(
      context,
      c.x,
      c.y,
      _lastStepFrame,
      facingLeft: _facingLeft,
    );
    context.restore();

    // 2. Pink eraser crumb specks & scrubbing pencil anchored right at (scrubX, eraseY).
    final double scrubX = sin(_age * 24.0) * 18.0;
    context.save();
    context.translate(c.x, c.y);
    context.fillStyle =
        "rgba(255, 122, 168, ${(1.0 - t * 0.8).clamp(0.0, 1.0)})".toJS;
    for (int i = 0; i < 5; i++) {
      final double sx = scrubX + cos(_age * 17.0 + i * 1.4) * 10.0;
      final double sy = eraseY + sin(_age * 21.0 + i * 1.9) * 5.0;
      context.beginPath();
      context.arc(sx, sy, 1.9, 0, pi * 2.0);
      context.fill();
    }
    PencilYetiProjectile.drawWoodenPencil(
      context,
      scrubX,
      eraseY,
      angleOffset: sin(_age * 24.0) * 0.22,
      eraserFirst: true,
    );
    context.restore();
  }

  @override
  SpriteConstructor remoteRepresentation() {
    return SpriteConstructor.PENCIL_YETI_ERASE;
  }
}
