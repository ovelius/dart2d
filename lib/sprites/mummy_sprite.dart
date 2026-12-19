import 'dart:js_interop';
import 'dart:math';

import 'package:dart2d/net/state_updates.pb.dart';
import 'package:dart2d/phys/vec2.dart';
import 'package:dart2d/res/sounds.dart';
import 'package:dart2d/sprites/sprites.dart';
import 'package:dart2d/worlds/byteworld.dart';
import 'package:dart2d/worlds/worm_world.dart';
import 'package:web/web.dart';

/// Five destructible body parts forming the Desert Pyramid Mummy.
enum MummyPartType {
  head(30, 30),
  torso(32, 36),
  leftArm(28, 18),
  rightArm(28, 18),
  legs(30, 32);

  final int width;
  final int height;
  const MummyPartType(this.width, this.height);
}

/// Visual and kill-feed theme for a 5-part destructible guardian sprite.
enum GuardianKind {
  mummy,
  skeleton,
  teddyBear,
  dragon,
  cake,
  alien,
  tree,
}

/// Coordinates movement, terrain following, limb-loss behavior, and melee
/// attacks across the 5 [MummyPartSprite]s on the commander.
class _MummyBrain {
  static const double WALK_SPEED = 74.0;
  static const double CRAWL_SPEED = 26.0;
  static const double DRAGON_FLY_SPEED = 96.0;
  static const double DRAGON_BREATH_COOLDOWN_SEC = 0.08;
  static const double DRAGON_BREATH_RANGE = 320.0;
  static const int DRAGON_BREATH_DAMAGE = 3;
  static const double DRAGON_BREATH_RADIUS = 16.0;
  static const double GRAVITY = 420.0;
  static const double MAX_FALL_SPEED = 320.0;
  static const double JUMP_VELOCITY = -210.0;
  static const double ATTACK_COOLDOWN_SEC = 0.9;
  static const double ATTACK_ANIM_SEC = 0.28;
  static const int ATTACK_DAMAGE = 1000;
  static const double HEADLESS_DECAY_SEC = 4.5;
  static const int ALIEN_MAX_SHIELD = 400;

  final WormWorld world;
  final GuardianKind guardianKind;
  late final MummyPartSprite head;
  late final MummyPartSprite torso;
  late final MummyPartSprite leftArm;
  late final MummyPartSprite rightArm;
  late final MummyPartSprite legs;

  double anchorX;
  double anchorY;
  double velocityY = 0.0;
  bool facingLeft = true;
  double walkPhase = 0.0;
  double attackCooldown = 0.0;
  double attackAnim = 0.0;
  double headlessTimer = 0.0;
  double _burnSoundCooldown = 0.0;
  int shieldPoints = 0;
  double shieldFlashTimer = 0.0;
  int _wanderDir = 1;
  double _wanderTimer = 1.8;

  _MummyBrain(
    this.world,
    this.anchorX,
    this.anchorY, {
    this.guardianKind = GuardianKind.mummy,
  }) : shieldPoints =
            guardianKind == GuardianKind.alien ? ALIEN_MAX_SHIELD : 0;

  double get _scale => switch (guardianKind) {
        GuardianKind.dragon => 1.6,
        GuardianKind.tree => 1.4,
        _ => 1.0,
      };

  List<MummyPartSprite> get _parts => [torso, head, legs, leftArm, rightArm];

  MummyPartSprite? get _leader {
    for (final MummyPartSprite p in _parts) {
      if (!p.remove) return p;
    }
    return null;
  }

  bool get hasHead => !head.remove;
  bool get hasTorso => !torso.remove;
  bool get hasLegs => !legs.remove;
  bool get canAttack => !leftArm.remove || !rightArm.remove;

  void step(MummyPartSprite caller, double duration) {
    if (!identical(caller, _leader)) {
      return;
    }
    // Destroyed once both head and torso are gone (or headless decay finishes).
    if (!hasHead) {
      headlessTimer += duration;
      if (!hasTorso || headlessTimer >= HEADLESS_DECAY_SEC) {
        for (final MummyPartSprite p in _parts) {
          p.remove = true;
        }
        return;
      }
    }

    attackCooldown = max(0.0, attackCooldown - duration);
    attackAnim = max(0.0, attackAnim - duration);
    shieldFlashTimer = max(0.0, shieldFlashTimer - duration);
    _burnSoundCooldown = max(0.0, _burnSoundCooldown - duration);
    walkPhase += duration;

    final double s = _scale;
    final ByteWorld bw = world.byteWorld;
    if (guardianKind == GuardianKind.dragon && hasHead) {
      _stepFlyingDragon(duration, bw, s);
      _syncPartPositions();
      if (attackCooldown <= 0.0) {
        _trySprayDragonBreath();
      }
      if (canAttack && attackCooldown <= 0.0) {
        _tryAttackPlayers();
      }
      return;
    }
    // Choose horizontal direction: track nearest player if head is intact.
    final LocalPlayerSprite? target = hasHead ? _findNearestPlayer() : null;
    int moveDir = _wanderDir;
    if (target != null) {
      final double dx = target.centerPoint().x - (anchorX + 16.0 * s);
      if (dx.abs() > 8.0 * s) {
        moveDir = dx < 0 ? -1 : 1;
      } else {
        moveDir = 0;
      }
      facingLeft = dx < 0;
    } else {
      _wanderTimer -= duration;
      if (_wanderTimer <= 0.0) {
        _wanderDir = -_wanderDir;
        _wanderTimer = 1.6;
      }
      moveDir = _wanderDir;
      facingLeft = moveDir < 0;
    }

    final double speed = hasLegs ? WALK_SPEED : CRAWL_SPEED;
    final double bodyBottomOffset = (hasLegs ? 66.0 : 36.0) * s;

    // Horizontal step + terrain climbing / obstacle handling.
    if (moveDir != 0) {
      final double nextX = anchorX + moveDir * speed * duration;
      final double maxX = max(16.0, bw.width - 48.0 * s);
      if (nextX <= 16.0) {
        anchorX = 16.0;
        _wanderDir = 1;
      } else if (nextX >= maxX) {
        anchorX = maxX;
        _wanderDir = -1;
      } else if (bw.byteWorldReady()) {
        final double probeX = nextX + (moveDir > 0 ? 30.0 * s : 2.0 * s);
        final double kneeY = anchorY + bodyBottomOffset - 12.0 * s;
        final double chestY = anchorY + 12.0 * s;
        if (!bw.isCanvasCollide(probeX.round(), kneeY.round()) &&
            !bw.isCanvasCollide(probeX.round(), chestY.round())) {
          anchorX = nextX;
        } else if (!bw.isCanvasCollide(
                probeX.round(), (kneeY - 14.0 * s).round()) &&
            !bw.isCanvasCollide(probeX.round(), chestY.round())) {
          // Step up gentle slopes.
          anchorX = nextX;
          anchorY -= 10.0 * s;
        } else if (hasLegs && velocityY.abs() < 10.0) {
          // Hop over taller obstacles if legs are intact.
          velocityY = JUMP_VELOCITY;
        } else {
          _wanderDir = -_wanderDir;
        }
      } else {
        anchorX = nextX;
      }
    }

    // Gravity & ground snap.
    velocityY = min(MAX_FALL_SPEED, velocityY + GRAVITY * duration);
    anchorY += velocityY * duration;
    if (bw.byteWorldReady()) {
      final int footY = (anchorY + bodyBottomOffset).round();
      final int cx = (anchorX + 16.0 * s).round();
      final int span = (8 * s).round();
      if (bw.isCanvasCollide(cx, footY) ||
          bw.isCanvasCollide(cx - span, footY) ||
          bw.isCanvasCollide(cx + span, footY)) {
        // Push out of ground slightly.
        int lift = 0;
        while (lift < 16 * s &&
            bw.isCanvasCollide(cx, (anchorY + bodyBottomOffset - 1).round())) {
          anchorY -= 1.0;
          lift++;
        }
        velocityY = 0.0;
      }
      if (anchorY + bodyBottomOffset > bw.height - 2.0) {
        anchorY = bw.height - 2.0 - bodyBottomOffset;
        velocityY = 0.0;
      }
    }

    _syncPartPositions();
    if (canAttack && attackCooldown <= 0.0) {
      if (guardianKind == GuardianKind.alien) {
        _tryFireLaserAtNearestPlayer();
      }
      if (attackCooldown <= 0.0) {
        _tryAttackPlayers();
      }
    }
  }

  void _syncPartPositions() {
    final double s = _scale;
    final double bob = (hasLegs ? sin(walkPhase * 9.0) * 1.5 : 0.0) * s;
    final double lunge =
        (attackAnim > 0.0 ? (facingLeft ? -8.0 : 8.0) : 0.0) * s;
    final double dirAngle = facingLeft ? pi : 0.0;

    if (!torso.remove) {
      torso.position.x = anchorX;
      torso.position.y = anchorY + bob;
      torso.angle = dirAngle;
    }
    if (!head.remove) {
      head.position.x = anchorX + 1.0 * s;
      head.position.y = anchorY - 28.0 * s + bob * 1.2;
      head.angle = dirAngle;
    }
    if (!legs.remove) {
      legs.position.x = anchorX + 1.0 * s;
      legs.position.y = anchorY + 34.0 * s;
      legs.angle = dirAngle;
    }
    final double armBaseX =
        facingLeft ? anchorX - 18.0 * s : anchorX + 22.0 * s;
    if (guardianKind == GuardianKind.dragon) {
      final double flapY = sin(walkPhase * 12.0) * 6.0 * s;
      final double wingBackX =
          facingLeft ? anchorX + 16.0 * s : anchorX - 12.0 * s;
      if (!leftArm.remove) {
        leftArm.position.x = wingBackX;
        leftArm.position.y = anchorY - 4.0 * s + flapY;
        leftArm.angle = dirAngle;
      }
      if (!rightArm.remove) {
        rightArm.position.x = wingBackX + (facingLeft ? 4.0 : -4.0) * s;
        rightArm.position.y = anchorY + 4.0 * s - flapY * 0.6;
        rightArm.angle = dirAngle;
      }
      return;
    }
    if (!leftArm.remove) {
      leftArm.position.x = armBaseX + lunge;
      leftArm.position.y = anchorY + 3.0 * s + sin(walkPhase * 7.0) * 2.0 * s;
      leftArm.angle = dirAngle;
    }
    if (!rightArm.remove) {
      rightArm.position.x =
          armBaseX + (facingLeft ? 4.0 : -4.0) * s + lunge;
      rightArm.position.y =
          anchorY + 14.0 * s - sin(walkPhase * 7.0) * 2.0 * s;
      rightArm.angle = dirAngle;
    }
  }

  LocalPlayerSprite? _findNearestPlayer() {
    LocalPlayerSprite? best;
    double bestDistSq = double.infinity;
    final double cx = anchorX + 16.0 * _scale;
    final double cy = anchorY + 18.0 * _scale;
    for (final int id in world.spriteIndex.spriteIds()) {
      final Sprite? s = world.spriteIndex[id];
      if (s is! LocalPlayerSprite || s.remove || !s.inGame()) {
        continue;
      }
      final Vec2 c = s.centerPoint();
      final double dx = c.x - cx;
      final double dy = c.y - cy;
      final double dSq = dx * dx + dy * dy;
      if (dSq < bestDistSq) {
        bestDistSq = dSq;
        best = s;
      }
    }
    return best;
  }

  void _tryAttackPlayers() {
    final List<MummyPartSprite> attackers = [
      if (!leftArm.remove) leftArm,
      if (!rightArm.remove) rightArm,
    ];
    if (attackers.isEmpty) {
      return;
    }
    final Mod attackMod = switch (guardianKind) {
      GuardianKind.mummy => Mod.MUMMY,
      GuardianKind.skeleton => Mod.SKELETON,
      GuardianKind.teddyBear => Mod.TEDDY_BEAR,
      GuardianKind.dragon => Mod.TREX,
      GuardianKind.cake => Mod.CAKE,
      GuardianKind.alien => Mod.ALIEN,
      GuardianKind.tree => Mod.TREE_GUARDIAN,
    };
    for (final int id in world.spriteIndex.spriteIds()) {
      final Sprite? s = world.spriteIndex[id];
      if (s is! LocalPlayerSprite ||
          s.remove ||
          !s.inGame() ||
          !s.takesDamage(attackMod)) {
        continue;
      }
      final bool hit = attackers.any((arm) => arm.overlapsSpritePerPixel(s));
      if (!hit) {
        continue;
      }
      attackCooldown = ATTACK_COOLDOWN_SEC;
      attackAnim = ATTACK_ANIM_SEC;
      s.takeDamage(ATTACK_DAMAGE, s, attackMod);
      final double pushDir =
          s.centerPoint().x >= (anchorX + 16.0 * _scale) ? 1.0 : -1.0;
      final bool bigStick = guardianKind == GuardianKind.tree;
      s.velocity.x = pushDir * (bigStick ? 250.0 : 190.0);
      s.velocity.y = min(s.velocity.y, bigStick ? -185.0 : -135.0);
      world.playSoundAtSprite(s, Sound.THUD);
      break;
    }
  }

  void _tryFireLaserAtNearestPlayer() {
    final LocalPlayerSprite? target = _findNearestPlayer();
    if (target == null) {
      return;
    }
    final double muzzleX = anchorX + (facingLeft ? -16.0 : 48.0);
    final double muzzleY = anchorY + 10.0;
    final Vec2 targetCenter = target.centerPoint();
    final double dx = targetCenter.x - muzzleX;
    final double dy = targetCenter.y - muzzleY;
    final double dist = sqrt(dx * dx + dy * dy);
    if (dist < 1.0 || dist > 540.0) {
      return;
    }
    final double nx = dx / dist;
    final double ny = dy / dist;
    final WorldDamageProjectile laser = WorldDamageProjectile(
      world,
      muzzleX,
      muzzleY,
      1,
      world.imageIndex(),
    )
      ..spriteType = SpriteType.RECT
      ..color = '#22d3ee'
      ..size = Vec2(22.0, 4.0)
      ..velocity = Vec2(nx * 520.0, ny * 520.0)
      ..angle = atan2(ny, nx)
      ..gravityAffect = 0.0
      ..damage = 44
      ..radius = 12.0
      ..explodeAfter = 1.6
      ..showCounter = false
      ..removeOnCollision = true
      ..mod = Mod.ALIEN;
    world.addSprite(laser);
    world.playSoundAtSprite(laser, Sound.HYPER, multiPlay: true);
    attackCooldown = 1.15;
    attackAnim = ATTACK_ANIM_SEC;
  }

  void _stepFlyingDragon(double duration, ByteWorld bw, double s) {
    final LocalPlayerSprite? target = _findNearestPlayer();
    final double centerX = anchorX + 16.0 * s;
    final double centerY = anchorY + 12.0 * s;
    double vx = 0.0;
    double vy = 0.0;

    if (target != null) {
      final Vec2 tCenter = target.centerPoint();
      // Hover slightly above and within breath range of the nearest player.
      final double dx = tCenter.x - centerX;
      final double dy = (tCenter.y - 36.0) - centerY;
      facingLeft = dx < 0;
      final double dist = sqrt(dx * dx + dy * dy);
      if (dist > 90.0) {
        vx = (dx / dist) * DRAGON_FLY_SPEED;
        vy = (dy / dist) * DRAGON_FLY_SPEED;
      } else {
        // Gentle hover oscillation while roasting nearby player.
        vy = sin(walkPhase * 4.5) * 26.0;
      }
    } else {
      _wanderTimer -= duration;
      if (_wanderTimer <= 0.0) {
        _wanderDir = -_wanderDir;
        _wanderTimer = 2.2;
      }
      facingLeft = _wanderDir < 0;
      vx = _wanderDir * DRAGON_FLY_SPEED * 0.65;
      vy = sin(walkPhase * 3.0) * 22.0;
    }

    final double maxX = max(16.0, bw.width - 48.0 * s);
    final double maxY = max(24.0, bw.height - 96.0);
    anchorX = (anchorX + vx * duration).clamp(16.0, maxX);
    anchorY = (anchorY + vy * duration).clamp(24.0, maxY);
    velocityY = 0.0;
  }

  void _trySprayDragonBreath() {
    final LocalPlayerSprite? target = _findNearestPlayer();
    if (target == null) {
      return;
    }
    final double s = _scale;
    final double muzzleX = anchorX + (facingLeft ? -6.0 * s : 34.0 * s);
    final double muzzleY = anchorY - 12.0 * s;
    final Vec2 targetCenter = target.centerPoint();
    final double dx = targetCenter.x - muzzleX;
    final double dy = targetCenter.y - muzzleY;
    final double dist = sqrt(dx * dx + dy * dy);
    if (dist < 1.0 || dist > DRAGON_BREATH_RANGE) {
      return;
    }
    final double nx = dx / dist;
    final double ny = dy / dist;
    final Particles flame = Particles(
      world,
      null,
      Vec2(muzzleX, muzzleY),
      Vec2(nx * 410.0, ny * 410.0),
      radius: DRAGON_BREATH_RADIUS,
      count: 7,
      lifeTime: 70,
      shrinkPerStep: -0.35,
      particleType: ParticleEffects_ParticleType.FIRE,
    )
      ..sendToNetwork = true
      ..collision = true
      ..damage = DRAGON_BREATH_DAMAGE
      ..mod = Mod.TREX;
    if (_burnSoundCooldown <= 0.0) {
      flame.spawn_sound = Sound.BURN;
      _burnSoundCooldown = 0.45;
    }
    world.addSprite(flame);
    attackCooldown = DRAGON_BREATH_COOLDOWN_SEC;
    attackAnim = 0.12;
  }
}

/// A single destructible body-part sprite of the Desert Pyramid Mummy built on
/// [PixelMaskedMovingSprite] (the same base mechanism as [SpaceRockSprite] and
/// [WhaleSprite]).
class MummyPartSprite extends PixelMaskedMovingSprite {
  static const double INVINCIBLE_SECONDS = 1.0;

  final MummyPartType? _initialPartType;
  final GuardianKind? _initialGuardianKind;
  int? _syncedVariant;
  _MummyBrain? _brain;

  static double _scaleFor(GuardianKind kind) => switch (kind) {
        GuardianKind.dragon => 1.6,
        GuardianKind.tree => 1.4,
        _ => 1.0,
      };

  MummyPartSprite(
    WormWorld world,
    double x,
    double y, {
    MummyPartType? partType,
    GuardianKind? guardianKind,
  })  : _initialPartType = partType,
        _initialGuardianKind = guardianKind,
        super(
          world,
          x,
          y,
          ((partType ?? MummyPartType.torso).width *
                  _scaleFor(guardianKind ?? GuardianKind.mummy))
              .round(),
          ((partType ?? MummyPartType.torso).height *
                  _scaleFor(guardianKind ?? GuardianKind.mummy))
              .round(),
        ) {
    velocity = Vec2.ZERO;
    angle = 0.0;
  }

  /// Spawns all 5 articulated destructible mummy parts centered at
  /// ([centerX], [bottomY]) and returns them in `[head, torso, leftArm, rightArm, legs]` order.
  static List<MummyPartSprite> spawnMummy(
    WormWorld world,
    double centerX,
    double bottomY,
  ) =>
      _spawnGuardian(world, centerX, bottomY, kind: GuardianKind.mummy);

  /// Spawns all 5 articulated destructible skeleton parts centered at
  /// ([centerX], [bottomY]) and returns them in `[head, torso, leftArm, rightArm, legs]` order.
  static List<MummyPartSprite> spawnSkeleton(
    WormWorld world,
    double centerX,
    double bottomY,
  ) =>
      _spawnGuardian(world, centerX, bottomY, kind: GuardianKind.skeleton);

  /// Spawns all 5 articulated destructible teddy bear parts centered at
  /// ([centerX], [bottomY]) and returns them in `[head, torso, leftArm, rightArm, legs]` order.
  static List<MummyPartSprite> spawnTeddyBear(
    WormWorld world,
    double centerX,
    double bottomY,
  ) =>
      _spawnGuardian(world, centerX, bottomY, kind: GuardianKind.teddyBear);

  /// Spawns all 5 articulated destructible Volcano Dragon parts centered at
  /// ([centerX], [bottomY]) and returns them in `[head, torso, leftArm, rightArm, legs]` order.
  static List<MummyPartSprite> spawnDragon(
    WormWorld world,
    double centerX,
    double bottomY,
  ) =>
      _spawnGuardian(world, centerX, bottomY, kind: GuardianKind.dragon);

  /// Spawns all 5 articulated destructible cake parts centered at
  /// ([centerX], [bottomY]) and returns them in `[head, torso, leftArm, rightArm, legs]` order.
  static List<MummyPartSprite> spawnCake(
    WormWorld world,
    double centerX,
    double bottomY,
  ) =>
      _spawnGuardian(world, centerX, bottomY, kind: GuardianKind.cake);

  /// Spawns all 5 articulated destructible alien guardian parts centered at
  /// ([centerX], [bottomY]) and returns them in `[head, torso, leftArm, rightArm, legs]` order.
  static List<MummyPartSprite> spawnAlien(
    WormWorld world,
    double centerX,
    double bottomY,
  ) =>
      _spawnGuardian(world, centerX, bottomY, kind: GuardianKind.alien);

  /// Spawns all 5 articulated destructible Jungle Tree Guardian parts centered at
  /// ([centerX], [bottomY]) and returns them in `[head, torso, leftArm, rightArm, legs]` order.
  static List<MummyPartSprite> spawnTree(
    WormWorld world,
    double centerX,
    double bottomY,
  ) =>
      _spawnGuardian(world, centerX, bottomY, kind: GuardianKind.tree);

  static List<MummyPartSprite> _spawnGuardian(
    WormWorld world,
    double centerX,
    double bottomY, {
    required GuardianKind kind,
  }) {
    final double s = _scaleFor(kind);
    final double anchorX = centerX - (MummyPartType.torso.width * s) / 2.0;
    final double anchorY = bottomY - 66.0 * s;
    final _MummyBrain brain =
        _MummyBrain(world, anchorX, anchorY, guardianKind: kind);

    final MummyPartSprite head = MummyPartSprite(
      world,
      anchorX + 1.0 * s,
      anchorY - 28.0 * s,
      partType: MummyPartType.head,
      guardianKind: kind,
    ).._brain = brain;
    final MummyPartSprite torso = MummyPartSprite(
      world,
      anchorX,
      anchorY,
      partType: MummyPartType.torso,
      guardianKind: kind,
    ).._brain = brain;
    final MummyPartSprite leftArm = MummyPartSprite(
      world,
      anchorX - 18.0 * s,
      anchorY + 3.0 * s,
      partType: MummyPartType.leftArm,
      guardianKind: kind,
    ).._brain = brain;
    final MummyPartSprite rightArm = MummyPartSprite(
      world,
      anchorX - 14.0 * s,
      anchorY + 14.0 * s,
      partType: MummyPartType.rightArm,
      guardianKind: kind,
    ).._brain = brain;
    final MummyPartSprite legs = MummyPartSprite(
      world,
      anchorX + 1.0 * s,
      anchorY + 34.0 * s,
      partType: MummyPartType.legs,
      guardianKind: kind,
    ).._brain = brain;

    brain.head = head;
    brain.torso = torso;
    brain.leftArm = leftArm;
    brain.rightArm = rightArm;
    brain.legs = legs;

    final List<MummyPartSprite> parts = [head, torso, leftArm, rightArm, legs];
    for (final MummyPartSprite part in parts) {
      world.addSprite(part);
    }
    return parts;
  }

  GuardianKind get guardianKind {
    if (_initialGuardianKind != null) {
      return _initialGuardianKind;
    }
    final int baseVariant = (_syncedVariant ?? 0) % 100;
    final int kindIdx = (baseVariant ~/ MummyPartType.values.length)
        .clamp(0, GuardianKind.values.length - 1);
    return GuardianKind.values[kindIdx];
  }

  MummyPartType get partType {
    final int baseVariant = (_syncedVariant ?? 1) % 100;
    final int rawIdx =
        _initialPartType?.index ?? (baseVariant % MummyPartType.values.length);
    final int idx = rawIdx.clamp(0, MummyPartType.values.length - 1);
    return MummyPartType.values[idx];
  }

  bool get isHead => partType == MummyPartType.head;
  bool get isTorso => partType == MummyPartType.torso;
  bool get isHand =>
      partType == MummyPartType.leftArm || partType == MummyPartType.rightArm;
  bool get isLegs => partType == MummyPartType.legs;

  bool get hasActiveShield {
    if (guardianKind != GuardianKind.alien) {
      return false;
    }
    if (_brain != null) {
      return _brain!.shieldPoints > 0;
    }
    return (_syncedVariant ?? 0) >= 100;
  }

  bool get _isShieldVisible {
    if (!hasActiveShield) {
      return false;
    }
    if (_brain != null) {
      return _brain!.shieldFlashTimer > 0.0;
    }
    return (_syncedVariant ?? 0) >= 200;
  }

  @override
  int get extraNetworkVariant =>
      guardianKind.index * MummyPartType.values.length +
      partType.index +
      (isTorso && hasActiveShield
          ? (_isShieldVisible ? 200 : 100)
          : 0);

  double get renderScale => _scaleFor(guardianKind);

  @override
  void applyExtraNetworkVariant(int v) {
    if (_initialPartType == null && _syncedVariant != v) {
      _syncedVariant = v;
      final MummyPartType pt = partType;
      final double s = renderScale;
      size = Vec2(pt.width * s, pt.height * s);
      resetCachedMaskAndCanvas();
    }
  }

  @override
  String get maskCacheKey => switch (guardianKind) {
        GuardianKind.mummy => 'desert_mummy_part_v1_${partType.name}',
        GuardianKind.skeleton => 'spooky_skeleton_part_v1_${partType.name}',
        GuardianKind.teddyBear => 'toyland_teddy_part_v1_${partType.name}',
        GuardianKind.dragon => 'volcano_dragon_part_v1_${partType.name}',
        GuardianKind.cake => 'candy_cake_part_v1_${partType.name}',
        GuardianKind.alien => 'lunar_alien_part_v1_${partType.name}',
        GuardianKind.tree => 'jungle_tree_part_v1_${partType.name}',
      };

  @override
  bool get isDestructible => true;

  @override
  bool takesDamage(Mod mod) =>
      guardianKind == GuardianKind.alien &&
      (_brain?.shieldPoints ?? 0) > 0 &&
      mod != Mod.ALIEN;

  @override
  void takeDamage(int damage, LocalPlayerSprite inflictor, Mod mod) {
    final _MummyBrain? b = _brain;
    if (b == null || guardianKind != GuardianKind.alien || b.shieldPoints <= 0) {
      return;
    }
    b.shieldPoints = max(0, b.shieldPoints - max(1, damage));
    b.shieldFlashTimer = 0.45;
    world.playSoundAtSprite(this, Sound.THUD, multiPlay: true);
  }

  @override
  void clearAtWorld(Vec2 worldLocation, double radius,
      {bool drawScorch = true}) {
    if (animTime < INVINCIBLE_SECONDS) {
      return;
    }
    if (hasActiveShield &&
        worldLocation.x + radius >= position.x &&
        worldLocation.x - radius <= position.x + size.x &&
        worldLocation.y + radius >= position.y &&
        worldLocation.y - radius <= position.y + size.y) {
      if (_brain != null) {
        _brain!.shieldFlashTimer = 0.45;
      }
      return;
    }
    super.clearAtWorld(worldLocation, radius, drawScorch: drawScorch);
  }

  @override
  void drawMaskFrame(CanvasRenderingContext2D ctx, double frameTime) {
    _drawPart(ctx, maskOriginX, maskOriginY);
  }

  void _drawPart(CanvasRenderingContext2D ctx, double cx, double cy) {
    ctx.save();
    ctx.translate(cx, cy);
    final double s = renderScale;
    if (s != 1.0) {
      ctx.scale(s, s);
    }
    switch ((guardianKind, partType)) {
      case (GuardianKind.mummy, MummyPartType.head):
        _drawHead(ctx);
      case (GuardianKind.mummy, MummyPartType.torso):
        _drawTorso(ctx);
      case (GuardianKind.mummy, MummyPartType.leftArm):
      case (GuardianKind.mummy, MummyPartType.rightArm):
        _drawArm(ctx);
      case (GuardianKind.mummy, MummyPartType.legs):
        _drawLegs(ctx);
      case (GuardianKind.skeleton, MummyPartType.head):
        _drawSkeletonHead(ctx);
      case (GuardianKind.skeleton, MummyPartType.torso):
        _drawSkeletonTorso(ctx);
      case (GuardianKind.skeleton, MummyPartType.leftArm):
      case (GuardianKind.skeleton, MummyPartType.rightArm):
        _drawSkeletonArm(ctx);
      case (GuardianKind.skeleton, MummyPartType.legs):
        _drawSkeletonLegs(ctx);
      case (GuardianKind.teddyBear, MummyPartType.head):
        _drawTeddyHead(ctx);
      case (GuardianKind.teddyBear, MummyPartType.torso):
        _drawTeddyTorso(ctx);
      case (GuardianKind.teddyBear, MummyPartType.leftArm):
      case (GuardianKind.teddyBear, MummyPartType.rightArm):
        _drawTeddyArm(ctx);
      case (GuardianKind.teddyBear, MummyPartType.legs):
        _drawTeddyLegs(ctx);
      case (GuardianKind.dragon, MummyPartType.head):
        _drawDragonHead(ctx);
      case (GuardianKind.dragon, MummyPartType.torso):
        _drawDragonTorso(ctx);
      case (GuardianKind.dragon, MummyPartType.leftArm):
      case (GuardianKind.dragon, MummyPartType.rightArm):
        _drawDragonWing(ctx);
      case (GuardianKind.dragon, MummyPartType.legs):
        _drawDragonLegs(ctx);
      case (GuardianKind.cake, MummyPartType.head):
        _drawCakeHead(ctx);
      case (GuardianKind.cake, MummyPartType.torso):
        _drawCakeTorso(ctx);
      case (GuardianKind.cake, MummyPartType.leftArm):
      case (GuardianKind.cake, MummyPartType.rightArm):
        _drawCakeArm(ctx);
      case (GuardianKind.cake, MummyPartType.legs):
        _drawCakeLegs(ctx);
      case (GuardianKind.alien, MummyPartType.head):
        _drawAlienHead(ctx);
      case (GuardianKind.alien, MummyPartType.torso):
        _drawAlienTorso(ctx);
      case (GuardianKind.alien, MummyPartType.leftArm):
      case (GuardianKind.alien, MummyPartType.rightArm):
        _drawAlienArm(ctx);
      case (GuardianKind.alien, MummyPartType.legs):
        _drawAlienLegs(ctx);
      case (GuardianKind.tree, MummyPartType.head):
        _drawTreeHead(ctx);
      case (GuardianKind.tree, MummyPartType.torso):
        _drawTreeTorso(ctx);
      case (GuardianKind.tree, MummyPartType.leftArm):
      case (GuardianKind.tree, MummyPartType.rightArm):
        _drawTreeArm(ctx);
      case (GuardianKind.tree, MummyPartType.legs):
        _drawTreeLegs(ctx);
    }
    ctx.restore();
  }

  void _drawBandageBase(CanvasRenderingContext2D ctx, double x, double y,
      double w, double h, double radius) {
    final CanvasGradient grad = ctx.createLinearGradient(x, y, x + w, y + h);
    grad.addColorStop(0.0, '#fbf3df');
    grad.addColorStop(0.45, '#e3d2ae');
    grad.addColorStop(0.85, '#c2ab7d');
    grad.addColorStop(1.0, '#967d52');
    ctx.fillStyle = grad;
    ctx.strokeStyle = '#3d2b16'.toJS;
    ctx.lineWidth = 1.8;
    ctx.beginPath();
    ctx.roundRect(x, y, w, h, radius.toJS);
    ctx.fill();
    ctx.stroke();
  }

  void _drawWrapStripes(
      CanvasRenderingContext2D ctx, double x1, double x2, List<double> ys) {
    for (int i = 0; i < ys.length; i++) {
      final double yA = ys[i];
      final double yB = ys[i] + (i.isEven ? 3.0 : -3.0);
      // Warm highlight edge of overlapping linen wrap.
      ctx.strokeStyle = 'rgba(255, 250, 235, 0.55)'.toJS;
      ctx.lineWidth = 1.2;
      ctx.beginPath();
      ctx.moveTo(x1, yA - 1.0);
      ctx.lineTo(x2, yB - 1.0);
      ctx.stroke();
      // Shadow fold seam.
      ctx.strokeStyle = 'rgba(84, 62, 34, 0.82)'.toJS;
      ctx.lineWidth = 1.5;
      ctx.beginPath();
      ctx.moveTo(x1, yA);
      ctx.lineTo(x2, yB);
      ctx.stroke();
    }
  }

  void _drawHead(CanvasRenderingContext2D ctx) {
    // Trailing loose bandage ribbon behind the head.
    ctx.fillStyle = '#d8c59e'.toJS;
    ctx.strokeStyle = '#3d2b16'.toJS;
    ctx.lineWidth = 1.4;
    ctx.beginPath();
    ctx.moveTo(-10, -4);
    ctx.quadraticCurveTo(-15, 2, -13, 9);
    ctx.lineTo(-9, 7);
    ctx.quadraticCurveTo(-10, 1, -7, -2);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Rounded skull/wrapped head.
    _drawBandageBase(ctx, -11, -13, 24, 26, 9);

    // Royal blue-and-gold Pharaoh headband & cobra uraeus crest.
    ctx.fillStyle = '#1d4ed8'.toJS;
    ctx.strokeStyle = '#1e1b4b'.toJS;
    ctx.lineWidth = 1.4;
    ctx.fillRect(-11, -9, 24, 4.5);
    ctx.strokeRect(-11, -9, 24, 4.5);
    ctx.fillStyle = '#facc15'.toJS;
    ctx.fillRect(-11, -9, 24, 1.5);
    ctx.beginPath();
    ctx.arc(8, -10.5, 3.0, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();

    // Deep shadowed eye slit with glowing eerie mummy eyes.
    ctx.fillStyle = '#14110f'.toJS;
    ctx.beginPath();
    ctx.roundRect(-2, -3.5, 13.5, 6.0, 2.0.toJS);
    ctx.fill();
    ctx.fillStyle = '#a3e635'.toJS;
    ctx.beginPath();
    ctx.ellipse(2.0, -0.5, 2.3, 1.6, 0, 0, pi * 2.0);
    ctx.ellipse(8.2, -0.5, 2.3, 1.6, 0, 0, pi * 2.0);
    ctx.fill();
    ctx.fillStyle = '#fef08a'.toJS;
    ctx.beginPath();
    ctx.arc(2.3, -0.5, 0.9, 0, pi * 2.0);
    ctx.arc(8.5, -0.5, 0.9, 0, pi * 2.0);
    ctx.fill();

    // Torn jaw gap revealing dark mouth & faint teeth.
    ctx.fillStyle = '#1c1917'.toJS;
    ctx.fillRect(0, 5.5, 10, 3.5);
    ctx.fillStyle = '#e7dcc2'.toJS;
    for (final double tx in const [1.5, 4.5, 7.5]) {
      ctx.fillRect(tx, 5.7, 1.6, 1.8);
    }

    _drawWrapStripes(ctx, -10, 12, const [-11.0, 4.0, 10.5]);
  }

  void _drawTorso(CanvasRenderingContext2D ctx) {
    // Tapered mummy chest/waist silhouette.
    final CanvasGradient grad = ctx.createLinearGradient(-15, -17, 15, 17);
    grad.addColorStop(0.0, '#fbf3df');
    grad.addColorStop(0.5, '#dfcea8');
    grad.addColorStop(1.0, '#a68d5e');
    ctx.fillStyle = grad;
    ctx.strokeStyle = '#3d2b16'.toJS;
    ctx.lineWidth = 1.9;
    ctx.beginPath();
    ctx.moveTo(-14, -16);
    ctx.lineTo(14, -16);
    ctx.lineTo(12, 16);
    ctx.lineTo(-12, 16);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Jeweled turquoise-and-gold Usekh collar + scarab medallion.
    ctx.fillStyle = '#06b6d4'.toJS;
    ctx.strokeStyle = '#3d2b16'.toJS;
    ctx.lineWidth = 1.4;
    ctx.beginPath();
    ctx.arc(1, -15, 11.5, 0.08 * pi, 0.92 * pi);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#facc15'.toJS;
    ctx.beginPath();
    ctx.ellipse(1, -7, 3.8, 2.8, 0, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();

    // Exposed dark rib-gap between torn bandages.
    ctx.fillStyle = '#292018'.toJS;
    ctx.beginPath();
    ctx.roundRect(-7, 1, 13, 6.5, 2.0.toJS);
    ctx.fill();
    ctx.strokeStyle = '#b9a37a'.toJS;
    ctx.lineWidth = 1.3;
    for (final double rx in const [-4.0, -0.5, 3.0]) {
      ctx.beginPath();
      ctx.moveTo(rx, 1.5);
      ctx.lineTo(rx, 7.0);
      ctx.stroke();
    }

    _drawWrapStripes(ctx, -13, 13, const [-2.0, 9.5, 13.5]);
  }

  void _drawArm(CanvasRenderingContext2D ctx) {
    // Wrapped forearm.
    _drawBandageBase(ctx, -13, -5, 17, 10, 4);
    // Golden Pharaoh wrist cuff.
    ctx.fillStyle = '#eab308'.toJS;
    ctx.strokeStyle = '#3d2b16'.toJS;
    ctx.lineWidth = 1.3;
    ctx.fillRect(1, -5.5, 3.5, 11);
    ctx.strokeRect(1, -5.5, 3.5, 11);

    // Bandaged palm + 3 outstretched clawing fingers & thumb.
    ctx.fillStyle = '#dfcea8'.toJS;
    ctx.beginPath();
    ctx.arc(7, 0, 4.2, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.lineCap = 'round';
    ctx.lineWidth = 2.2;
    for (final List<double> finger in const [
      [8.0, -3.0, 13.0, -5.5],
      [9.0, 0.0, 13.5, 0.0],
      [8.0, 3.0, 12.8, 4.8],
      [5.5, -3.5, 7.5, -7.0],
    ]) {
      ctx.strokeStyle = '#3d2b16'.toJS;
      ctx.beginPath();
      ctx.moveTo(finger[0], finger[1]);
      ctx.lineTo(finger[2], finger[3]);
      ctx.stroke();
    }

    _drawWrapStripes(ctx, -11, 0, const [-2.0, 2.2]);
  }

  void _drawLegs(CanvasRenderingContext2D ctx) {
    // Back leg + forward striding leg with bandaged feet and gold anklets.
    _drawBandageBase(ctx, -12, -15, 9.5, 25, 3);
    _drawBandageBase(ctx, 1.5, -15, 9.5, 25, 3);
    // Bandaged feet stepping forward (+x).
    _drawBandageBase(ctx, -12, 8, 12.5, 6.5, 2.5);
    _drawBandageBase(ctx, 1.5, 8, 13.0, 6.5, 2.5);
    // Gold Pharaoh anklets.
    ctx.fillStyle = '#eab308'.toJS;
    ctx.strokeStyle = '#3d2b16'.toJS;
    ctx.lineWidth = 1.2;
    ctx.fillRect(-12, 5.5, 9.5, 2.8);
    ctx.strokeRect(-12, 5.5, 9.5, 2.8);
    ctx.fillRect(1.5, 5.5, 9.5, 2.8);
    ctx.strokeRect(1.5, 5.5, 9.5, 2.8);

    _drawWrapStripes(ctx, -11, -3, const [-10.0, -3.5, 2.5]);
    _drawWrapStripes(ctx, 2.5, 10, const [-9.0, -2.5, 3.0]);
  }

  void _drawBoneSegment(CanvasRenderingContext2D ctx, double x1, double y1,
      double x2, double y2, double thickness) {
    // Dark outline then ivory bone core.
    ctx.lineCap = 'round';
    ctx.strokeStyle = '#26211c'.toJS;
    ctx.lineWidth = thickness + 3.0;
    ctx.beginPath();
    ctx.moveTo(x1, y1);
    ctx.lineTo(x2, y2);
    ctx.stroke();

    ctx.strokeStyle = '#f2ead7'.toJS;
    ctx.lineWidth = thickness;
    ctx.beginPath();
    ctx.moveTo(x1, y1);
    ctx.lineTo(x2, y2);
    ctx.stroke();
  }

  void _drawSkeletonHead(CanvasRenderingContext2D ctx) {
    // Cranium + forward jaw facing +x.
    final CanvasGradient skullGrad =
        ctx.createRadialGradient(-3, -6, 2, 0, -2, 16);
    skullGrad.addColorStop(0.0, '#fbf6e8');
    skullGrad.addColorStop(0.65, '#e5dac1');
    skullGrad.addColorStop(1.0, '#b5a78a');
    ctx.fillStyle = skullGrad;
    ctx.strokeStyle = '#26211c'.toJS;
    ctx.lineWidth = 1.9;
    ctx.beginPath();
    ctx.arc(-1, -4, 11.5, pi * 0.75, pi * 2.15);
    ctx.lineTo(12, 4);
    ctx.lineTo(10.5, 11.5);
    ctx.lineTo(-1, 11.5);
    ctx.lineTo(-4, 6);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Brow ridge shadow.
    ctx.strokeStyle = '#8b7e66'.toJS;
    ctx.lineWidth = 1.3;
    ctx.beginPath();
    ctx.moveTo(1, -6.5);
    ctx.lineTo(10.5, -5.5);
    ctx.stroke();

    // Deep eye socket + eerie spectral green glow.
    ctx.fillStyle = '#181410'.toJS;
    ctx.beginPath();
    ctx.ellipse(5.5, -2.5, 3.6, 3.0, -0.1, 0, pi * 2.0);
    ctx.fill();
    ctx.fillStyle = '#7dff70'.toJS;
    ctx.beginPath();
    ctx.arc(6.3, -2.5, 1.5, 0, pi * 2.0);
    ctx.fill();

    // Nasal cavity + grinning teeth.
    ctx.fillStyle = '#181410'.toJS;
    ctx.beginPath();
    ctx.moveTo(9.5, 1.0);
    ctx.lineTo(11.8, 3.8);
    ctx.lineTo(8.5, 3.8);
    ctx.closePath();
    ctx.fill();

    ctx.fillStyle = '#181410'.toJS;
    ctx.fillRect(0.5, 6.2, 9.8, 3.2);
    ctx.fillStyle = '#fbf6e8'.toJS;
    for (final double tx in const [1.5, 4.2, 6.9, 9.2]) {
      ctx.fillRect(tx, 6.6, 1.7, 2.3);
    }
  }

  void _drawSkeletonTorso(CanvasRenderingContext2D ctx) {
    // Spine column + collarbone + ribs + pelvis.
    _drawBoneSegment(ctx, -1, -15, -1, 15, 4.5);
    _drawBoneSegment(ctx, -11, -13, 11, -13, 3.5);
    ctx.fillStyle = '#e5dac1'.toJS;
    ctx.strokeStyle = '#26211c'.toJS;
    ctx.lineWidth = 1.8;
    ctx.beginPath();
    ctx.roundRect(-11, 8.5, 22, 7.5, 3.5.toJS);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#26211c'.toJS;
    ctx.beginPath();
    ctx.arc(-5.5, 12.2, 2.2, 0, pi * 2.0);
    ctx.arc(5.5, 12.2, 2.2, 0, pi * 2.0);
    ctx.fill();

    // Ribcage arcs (4 pairs of ribs).
    for (final double ry in const [-8.5, -3.5, 1.5, 6.0]) {
      final double halfW = ry > 2.0 ? 10.5 : 13.0;
      _drawBoneSegment(ctx, -halfW, ry + 1.0, 0, ry, 2.6);
      _drawBoneSegment(ctx, 0, ry, halfW, ry + 1.0, 2.6);
    }

    // Glowing spectral heart inside ribcage.
    ctx.fillStyle = '#7dff70'.toJS;
    ctx.beginPath();
    ctx.arc(1.5, -3.5, 3.0, 0, pi * 2.0);
    ctx.fill();
  }

  void _drawSkeletonArm(CanvasRenderingContext2D ctx) {
    // Bony forearm + elbow/wrist knobs + skeletal claw fingers reaching +x.
    _drawBoneSegment(ctx, -11, 0, 5, 0, 4.0);
    ctx.fillStyle = '#f2ead7'.toJS;
    ctx.strokeStyle = '#26211c'.toJS;
    ctx.lineWidth = 1.5;
    ctx.beginPath();
    ctx.arc(-11, 0, 3.2, 0, pi * 2.0);
    ctx.arc(5.5, 0, 3.3, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();

    for (final List<double> finger in const [
      [7.0, -2.5, 12.5, -5.5],
      [7.5, 0.0, 13.2, 0.0],
      [7.0, 2.5, 12.2, 4.8],
      [4.5, -3.0, 7.0, -6.5],
    ]) {
      _drawBoneSegment(ctx, finger[0], finger[1], finger[2], finger[3], 1.8);
    }
  }

  void _drawSkeletonLegs(CanvasRenderingContext2D ctx) {
    // Two bony legs + knee joints + skeletal feet stepping forward (+x).
    _drawBoneSegment(ctx, -7.5, -13, -7.5, 11, 4.2);
    _drawBoneSegment(ctx, 5.5, -13, 5.5, 11, 4.2);

    ctx.fillStyle = '#f2ead7'.toJS;
    ctx.strokeStyle = '#26211c'.toJS;
    ctx.lineWidth = 1.5;
    for (final double lx in const [-7.5, 5.5]) {
      ctx.beginPath();
      ctx.arc(lx, -1.0, 3.2, 0, pi * 2.0);
      ctx.fill();
      ctx.stroke();
    }

    _drawBoneSegment(ctx, -8.5, 12, -1.0, 12, 3.5);
    _drawBoneSegment(ctx, 4.5, 12, 12.5, 12, 3.5);
  }

  void _drawPlushRoundRect(CanvasRenderingContext2D ctx, double x, double y,
      double w, double h, double radius) {
    final CanvasGradient grad = ctx.createLinearGradient(x, y, x + w, y + h);
    grad.addColorStop(0.0, '#d9914e');
    grad.addColorStop(0.55, '#b87032');
    grad.addColorStop(1.0, '#7c4319');
    ctx.fillStyle = grad;
    ctx.strokeStyle = '#2d180a'.toJS;
    ctx.lineWidth = 1.8;
    ctx.beginPath();
    ctx.roundRect(x, y, w, h, radius.toJS);
    ctx.fill();
    ctx.stroke();
  }

  void _drawTeddyHead(CanvasRenderingContext2D ctx) {
    // Round teddy ear on top-left.
    ctx.fillStyle = '#a86228'.toJS;
    ctx.strokeStyle = '#2d180a'.toJS;
    ctx.lineWidth = 1.8;
    ctx.beginPath();
    ctx.arc(-6.5, -10.0, 5.0, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#f5deb3'.toJS;
    ctx.beginPath();
    ctx.arc(-6.5, -10.0, 2.5, 0, pi * 2.0);
    ctx.fill();

    // Plush round head.
    final CanvasGradient headGrad =
        ctx.createRadialGradient(-3, -4, 2, 0, 0, 14);
    headGrad.addColorStop(0.0, '#d9914e');
    headGrad.addColorStop(0.65, '#b87032');
    headGrad.addColorStop(1.0, '#7c4319');
    ctx.fillStyle = headGrad;
    ctx.strokeStyle = '#2d180a'.toJS;
    ctx.lineWidth = 1.9;
    ctx.beginPath();
    ctx.arc(-1, 0, 12.0, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();

    // Cream snout/muzzle facing +x.
    ctx.fillStyle = '#f5deb3'.toJS;
    ctx.strokeStyle = '#5c3312'.toJS;
    ctx.lineWidth = 1.2;
    ctx.beginPath();
    ctx.ellipse(6.5, 3.0, 6.0, 4.8, 0, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();

    // Shiny button nose + stitched smile.
    ctx.fillStyle = '#24150c'.toJS;
    ctx.beginPath();
    ctx.ellipse(10.0, 0.8, 2.5, 1.9, 0, 0, pi * 2.0);
    ctx.fill();
    ctx.strokeStyle = '#24150c'.toJS;
    ctx.lineWidth = 1.2;
    ctx.beginPath();
    ctx.arc(6.8, 4.2, 2.5, 0.1 * pi, 0.85 * pi);
    ctx.stroke();

    // Shiny dark button eye with catchlight.
    ctx.fillStyle = '#18110b'.toJS;
    ctx.beginPath();
    ctx.arc(4.2, -3.5, 2.3, 0, pi * 2.0);
    ctx.fill();
    ctx.fillStyle = '#ffffff'.toJS;
    ctx.beginPath();
    ctx.arc(4.9, -4.3, 0.8, 0, pi * 2.0);
    ctx.fill();
  }

  void _drawTeddyTorso(CanvasRenderingContext2D ctx) {
    // Plump plush torso.
    _drawPlushRoundRect(ctx, -13, -15, 26, 31, 9);

    // Cream oval belly patch.
    ctx.fillStyle = '#f5deb3'.toJS;
    ctx.strokeStyle = '#7c4319'.toJS;
    ctx.lineWidth = 1.2;
    ctx.beginPath();
    ctx.ellipse(2.0, 3.0, 8.2, 9.5, 0, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();

    // Stitched seam down the belly.
    ctx.strokeStyle = 'rgba(92, 51, 18, 0.55)'.toJS;
    ctx.lineWidth = 1.2;
    ctx.beginPath();
    ctx.moveTo(2.0, -5.0);
    ctx.lineTo(2.0, 11.0);
    ctx.stroke();

    // Bright red bow-tie at collar.
    ctx.fillStyle = '#e11d48'.toJS;
    ctx.strokeStyle = '#2d180a'.toJS;
    ctx.lineWidth = 1.3;
    ctx.beginPath();
    ctx.moveTo(2.0, -10.5);
    ctx.lineTo(-4.5, -14.5);
    ctx.lineTo(-4.5, -6.5);
    ctx.closePath();
    ctx.moveTo(2.0, -10.5);
    ctx.lineTo(8.5, -14.5);
    ctx.lineTo(8.5, -6.5);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    ctx.beginPath();
    ctx.arc(2.0, -10.5, 2.2, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
  }

  void _drawTeddyArm(CanvasRenderingContext2D ctx) {
    // Plush rounded arm + cream paw pad at +x.
    _drawPlushRoundRect(ctx, -12, -5.5, 21, 11, 5.5);
    ctx.fillStyle = '#f5deb3'.toJS;
    ctx.strokeStyle = '#5c3312'.toJS;
    ctx.lineWidth = 1.1;
    ctx.beginPath();
    ctx.ellipse(8.5, 0.0, 3.6, 4.0, 0, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
  }

  void _drawTeddyLegs(CanvasRenderingContext2D ctx) {
    // Two plump teddy legs + cream paw soles.
    _drawPlushRoundRect(ctx, -11.5, -14, 10, 22, 4.5);
    _drawPlushRoundRect(ctx, 1.5, -14, 10, 22, 4.5);
    _drawPlushRoundRect(ctx, -11.5, 6, 13.5, 8.5, 4.0);
    _drawPlushRoundRect(ctx, 1.5, 6, 13.5, 8.5, 4.0);

    ctx.fillStyle = '#f5deb3'.toJS;
    ctx.beginPath();
    ctx.ellipse(-2.5, 10.2, 2.6, 2.8, 0, 0, pi * 2.0);
    ctx.ellipse(10.5, 10.2, 2.6, 2.8, 0, 0, pi * 2.0);
    ctx.fill();
  }

  void _drawDragonHead(CanvasRenderingContext2D ctx) {
    // Fierce crimson dragon head facing +x with swept golden horns & fiery eye.
    ctx.strokeStyle = '#3b0a0a'.toJS;
    ctx.lineWidth = 1.6;

    // Swept golden horns.
    ctx.fillStyle = '#fbbf24'.toJS;
    ctx.beginPath();
    ctx.moveTo(-6, -9);
    ctx.lineTo(-14, -15);
    ctx.lineTo(-2, -12);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Crimson upper snout & brow.
    ctx.fillStyle = '#dc2626'.toJS;
    ctx.beginPath();
    ctx.moveTo(-12, -10);
    ctx.lineTo(13, -7);
    ctx.lineTo(14, 1);
    ctx.lineTo(-11, 2);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Open lower jaw.
    ctx.fillStyle = '#b91c1c'.toJS;
    ctx.beginPath();
    ctx.moveTo(-10, 4);
    ctx.lineTo(12, 9);
    ctx.lineTo(10, 13);
    ctx.lineTo(-11, 8);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Glowing amber dragon eye & nostril ember.
    ctx.fillStyle = '#fde047'.toJS;
    ctx.beginPath();
    ctx.ellipse(-2.0, -5.0, 2.8, 2.0, 0, 0, pi * 2.0);
    ctx.fill();
    ctx.fillStyle = '#1f0909'.toJS;
    ctx.beginPath();
    ctx.ellipse(-1.4, -5.0, 0.9, 1.8, 0, 0, pi * 2.0);
    ctx.fill();

    // Sharp ivory fangs.
    ctx.fillStyle = '#ffffff'.toJS;
    for (final double tx in const [0.0, 5.0, 10.0]) {
      ctx.beginPath();
      ctx.moveTo(tx, 1.5);
      ctx.lineTo(tx + 1.4, 5.0);
      ctx.lineTo(tx + 2.8, 1.5);
      ctx.closePath();
      ctx.fill();
    }
  }

  void _drawDragonTorso(CanvasRenderingContext2D ctx) {
    // Scaled crimson dragon torso with golden belly plates & fiery core.
    ctx.fillStyle = '#dc2626'.toJS;
    ctx.strokeStyle = '#3b0a0a'.toJS;
    ctx.lineWidth = 1.6;
    ctx.beginPath();
    ctx.roundRect(-13, -15, 26, 30, 8.0.toJS);
    ctx.fill();
    ctx.stroke();

    // Golden plated underbelly.
    ctx.fillStyle = '#f59e0b'.toJS;
    ctx.beginPath();
    ctx.roundRect(-5, -11, 15, 22, 5.0.toJS);
    ctx.fill();
    ctx.stroke();

    // Belly scale lines.
    ctx.strokeStyle = '#78350f'.toJS;
    ctx.lineWidth = 1.2;
    for (final double y in const [-5.0, 0.0, 5.0]) {
      ctx.beginPath();
      ctx.moveTo(-4, y);
      ctx.lineTo(9, y);
      ctx.stroke();
    }
  }

  void _drawDragonWing(CanvasRenderingContext2D ctx) {
    // Bat-like crimson & orange-veined dragon wing stretching backward (-x).
    ctx.fillStyle = '#991b1b'.toJS;
    ctx.strokeStyle = '#3b0a0a'.toJS;
    ctx.lineWidth = 1.6;
    ctx.beginPath();
    ctx.moveTo(10, 4);
    ctx.lineTo(-12, -8);
    ctx.lineTo(-13, 4);
    ctx.quadraticCurveTo(-5, 2, 0, 7);
    ctx.quadraticCurveTo(4, 3, 10, 4);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Wing bone & gold tip claw.
    ctx.strokeStyle = '#f97316'.toJS;
    ctx.lineWidth = 1.4;
    ctx.beginPath();
    ctx.moveTo(8, 3);
    ctx.lineTo(-11, -7);
    ctx.stroke();
  }

  void _drawDragonLegs(CanvasRenderingContext2D ctx) {
    // Scaled crimson hind legs, golden claws & spiked tail!
    ctx.fillStyle = '#b91c1c'.toJS;
    ctx.strokeStyle = '#3b0a0a'.toJS;
    ctx.lineWidth = 1.6;
    // Spiked tail curving back (-x).
    ctx.beginPath();
    ctx.moveTo(-4, -8);
    ctx.quadraticCurveTo(-14, -4, -14, 6);
    ctx.lineTo(-10, 8);
    ctx.quadraticCurveTo(-9, 0, -2, -2);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Two clawed legs.
    for (final double lx in const [-5.0, 5.0]) {
      ctx.fillStyle = '#dc2626'.toJS;
      ctx.beginPath();
      ctx.roundRect(lx - 3.5, -12, 7, 22, 3.0.toJS);
      ctx.fill();
      ctx.stroke();

      ctx.fillStyle = '#fbbf24'.toJS;
      ctx.beginPath();
      ctx.moveTo(lx + 2, 9);
      ctx.lineTo(lx + 7, 13);
      ctx.lineTo(lx - 2, 12);
      ctx.closePath();
      ctx.fill();
    }
  }

  void _drawCakeHead(CanvasRenderingContext2D ctx) {
    // Whipped-cream crown + cherry + lit birthday candle sitting atop the cake!
    ctx.fillStyle = '#fff7ed'.toJS;
    ctx.strokeStyle = '#5c263c'.toJS;
    ctx.lineWidth = 1.6;
    ctx.beginPath();
    ctx.roundRect(-11, 5, 22, 9, 4.5.toJS);
    ctx.fill();
    ctx.stroke();

    // Striped birthday candle in center.
    ctx.fillStyle = '#fef08a'.toJS;
    ctx.fillRect(-3, -6, 6, 12);
    ctx.strokeRect(-3, -6, 6, 12);
    ctx.fillStyle = '#f43f5e'.toJS;
    ctx.fillRect(-3, -3, 6, 2.5);
    ctx.fillRect(-3, 2, 6, 2.5);

    // Candle flame.
    ctx.fillStyle = '#fb923c'.toJS;
    ctx.beginPath();
    ctx.ellipse(0, -10.5, 3.2, 4.5, 0, 0, pi * 2.0);
    ctx.fill();
    ctx.fillStyle = '#fef08a'.toJS;
    ctx.beginPath();
    ctx.arc(0, -9.8, 1.5, 0, pi * 2.0);
    ctx.fill();

    // Glossy red cherry on the side.
    ctx.fillStyle = '#e11d48'.toJS;
    ctx.strokeStyle = '#4c0519'.toJS;
    ctx.lineWidth = 1.4;
    ctx.beginPath();
    ctx.arc(7.5, 3.5, 4.2, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#ffffff'.toJS;
    ctx.beginPath();
    ctx.arc(8.7, 2.2, 1.1, 0, pi * 2.0);
    ctx.fill();
  }

  void _drawCakeTorso(CanvasRenderingContext2D ctx) {
    // Multi-layer sponge cake body.
    ctx.fillStyle = '#f6c37a'.toJS;
    ctx.strokeStyle = '#4a2114'.toJS;
    ctx.lineWidth = 1.9;
    ctx.beginPath();
    ctx.roundRect(-14, -15, 28, 31, 4.0.toJS);
    ctx.fill();
    ctx.stroke();

    // Chocolate middle cream layer.
    ctx.fillStyle = '#78350f'.toJS;
    ctx.fillRect(-13, -1, 26, 5);

    // Dripping pink strawberry frosting cap.
    ctx.fillStyle = '#ff7eb6'.toJS;
    ctx.strokeStyle = '#831843'.toJS;
    ctx.lineWidth = 1.4;
    ctx.beginPath();
    ctx.moveTo(-14, -15);
    ctx.lineTo(14, -15);
    ctx.lineTo(14, -6);
    ctx.quadraticCurveTo(9, -2, 6, -7);
    ctx.quadraticCurveTo(1, -1, -2, -7);
    ctx.quadraticCurveTo(-8, -2, -14, -6);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Rainbow sprinkles on frosting.
    for (final List<dynamic> sp in const [
      [-9.0, -11.5, '#38bdf8'],
      [-2.0, -12.5, '#fde047'],
      [5.5, -11.0, '#4ade80'],
      [10.0, -12.5, '#ffffff'],
    ]) {
      ctx.fillStyle = (sp[2] as String).toJS;
      ctx.fillRect((sp[0] as double), (sp[1] as double), 3.0, 1.6);
    }

    // Cheeky cake face facing +x!
    ctx.fillStyle = '#1f120b'.toJS;
    ctx.beginPath();
    ctx.arc(3.5, 7.0, 2.0, 0, pi * 2.0);
    ctx.arc(9.5, 7.0, 2.0, 0, pi * 2.0);
    ctx.fill();
    ctx.strokeStyle = '#1f120b'.toJS;
    ctx.lineWidth = 1.5;
    ctx.beginPath();
    ctx.arc(6.5, 9.5, 3.2, 0.1 * pi, 0.9 * pi);
    ctx.stroke();
  }

  void _drawCakeArm(CanvasRenderingContext2D ctx) {
    // Wafer-stick arm + puffy white frosting glove reaching +x.
    ctx.fillStyle = '#eab364'.toJS;
    ctx.strokeStyle = '#4a2114'.toJS;
    ctx.lineWidth = 1.6;
    ctx.beginPath();
    ctx.roundRect(-12, -3.5, 17, 7, 3.0.toJS);
    ctx.fill();
    ctx.stroke();

    ctx.fillStyle = '#fff7ed'.toJS;
    ctx.strokeStyle = '#831843'.toJS;
    ctx.lineWidth = 1.5;
    ctx.beginPath();
    ctx.arc(7.5, 0, 5.0, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
  }

  void _drawCakeLegs(CanvasRenderingContext2D ctx) {
    // Peppermint-striped candy legs + frosted pink cupcake boots!
    for (final double lx in const [-7.5, 4.5]) {
      ctx.fillStyle = '#fff7ed'.toJS;
      ctx.strokeStyle = '#4a2114'.toJS;
      ctx.lineWidth = 1.6;
      ctx.fillRect(lx - 3.5, -14, 7, 22);
      ctx.strokeRect(lx - 3.5, -14, 7, 22);
      ctx.fillStyle = '#f43f5e'.toJS;
      ctx.fillRect(lx - 3.0, -9, 6, 3);
      ctx.fillRect(lx - 3.0, -2, 6, 3);

      // Frosted boot stepping forward (+x).
      ctx.fillStyle = '#ff7eb6'.toJS;
      ctx.strokeStyle = '#831843'.toJS;
      ctx.lineWidth = 1.6;
      ctx.beginPath();
      ctx.roundRect(lx - 4.0, 7, 12.5, 7.5, 3.5.toJS);
      ctx.fill();
      ctx.stroke();
    }
  }

  void _drawAlienHead(CanvasRenderingContext2D ctx) {
    // Antennae on top of the alien cranium.
    ctx.strokeStyle = '#14532d'.toJS;
    ctx.lineWidth = 2.0;
    for (final double ax in const [-4.5, 5.5]) {
      ctx.beginPath();
      ctx.moveTo(ax, -10);
      ctx.lineTo(ax * 1.4, -14.5);
      ctx.stroke();
      ctx.fillStyle = '#22d3ee'.toJS;
      ctx.beginPath();
      ctx.arc(ax * 1.4, -14.5, 2.2, 0, pi * 2.0);
      ctx.fill();
    }

    // Bulbous neon-green alien head facing +x.
    final CanvasGradient grad = ctx.createLinearGradient(-12, -12, 12, 12);
    grad.addColorStop(0.0, '#bbf7d0');
    grad.addColorStop(0.55, '#4ade80');
    grad.addColorStop(1.0, '#16a34a');
    ctx.fillStyle = grad;
    ctx.strokeStyle = '#14532d'.toJS;
    ctx.lineWidth = 1.8;
    ctx.beginPath();
    ctx.ellipse(0.5, -1.5, 11.5, 10.5, 0, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();

    // Large glossy black almond eyes.
    ctx.fillStyle = '#09090b'.toJS;
    for (final List<double> eye in const [
      [1.0, -2.0, -0.35],
      [7.5, -2.0, 0.35],
    ]) {
      ctx.save();
      ctx.translate(eye[0], eye[1]);
      ctx.rotate(eye[2]);
      ctx.beginPath();
      ctx.ellipse(0, 0, 3.0, 4.4, 0, 0, pi * 2.0);
      ctx.fill();
      ctx.fillStyle = '#ffffff'.toJS;
      ctx.beginPath();
      ctx.arc(-0.8, -1.6, 1.0, 0, pi * 2.0);
      ctx.fill();
      ctx.restore();
      ctx.fillStyle = '#09090b'.toJS;
    }

    // Small smirk.
    ctx.strokeStyle = '#14532d'.toJS;
    ctx.lineWidth = 1.4;
    ctx.beginPath();
    ctx.arc(4.5, 4.5, 2.6, 0.1 * pi, 0.85 * pi);
    ctx.stroke();
  }

  void _drawAlienTorso(CanvasRenderingContext2D ctx) {
    // Sleek purple & silver space-guardian suit.
    final CanvasGradient grad = ctx.createLinearGradient(-13, -15, 13, 15);
    grad.addColorStop(0.0, '#a78bfa');
    grad.addColorStop(0.55, '#6d28d9');
    grad.addColorStop(1.0, '#3b0764');
    ctx.fillStyle = grad;
    ctx.strokeStyle = '#1e1b4b'.toJS;
    ctx.lineWidth = 1.9;
    ctx.beginPath();
    ctx.roundRect(-12, -15, 24, 30, 6.0.toJS);
    ctx.fill();
    ctx.stroke();

    // Metallic chest plate + glowing cyan energy core.
    ctx.fillStyle = '#cbd5e1'.toJS;
    ctx.fillRect(-9, -10, 18, 12);
    ctx.fillStyle = '#22d3ee'.toJS;
    ctx.beginPath();
    ctx.arc(2.0, -4.0, 4.0, 0, pi * 2.0);
    ctx.fill();

    // Utility belt.
    ctx.fillStyle = '#0f172a'.toJS;
    ctx.fillRect(-12, 8, 24, 4);
    ctx.fillStyle = '#facc15'.toJS;
    ctx.fillRect(-2, 8, 6, 4);
  }

  void _drawAlienArm(CanvasRenderingContext2D ctx) {
    // Green alien arm holding a futuristic cyan lazergun pointing +x!
    ctx.fillStyle = '#4ade80'.toJS;
    ctx.strokeStyle = '#14532d'.toJS;
    ctx.lineWidth = 1.5;
    ctx.beginPath();
    ctx.roundRect(-12, -3.5, 14, 7, 3.0.toJS);
    ctx.fill();
    ctx.stroke();

    // Raygun / Lazergun body.
    ctx.fillStyle = '#94a3b8'.toJS;
    ctx.strokeStyle = '#0f172a'.toJS;
    ctx.lineWidth = 1.5;
    ctx.beginPath();
    ctx.roundRect(0, -5.0, 11, 6.5, 2.0.toJS);
    ctx.fill();
    ctx.stroke();
    // Handle.
    ctx.fillStyle = '#475569'.toJS;
    ctx.fillRect(1, 1.5, 4, 5.0);
    // Glowing cyan laser emitter rings & tip.
    ctx.fillStyle = '#22d3ee'.toJS;
    ctx.fillRect(9, -3.5, 4, 3.5);
    ctx.beginPath();
    ctx.arc(13.0, -1.8, 2.2, 0, pi * 2.0);
    ctx.fill();
  }

  void _drawAlienLegs(CanvasRenderingContext2D ctx) {
    for (final double lx in const [-5.0, 5.0]) {
      ctx.fillStyle = '#5b21b6'.toJS;
      ctx.strokeStyle = '#1e1b4b'.toJS;
      ctx.lineWidth = 1.7;
      ctx.beginPath();
      ctx.roundRect(lx - 4.0, -13, 8, 21, 3.0.toJS);
      ctx.fill();
      ctx.stroke();

      // Moon-boots stepping +x.
      ctx.fillStyle = '#cbd5e1'.toJS;
      ctx.strokeStyle = '#0f172a'.toJS;
      ctx.lineWidth = 1.6;
      ctx.beginPath();
      ctx.roundRect(lx - 4.0, 7, 12.0, 7.5, 3.5.toJS);
      ctx.fill();
      ctx.stroke();
    }
  }

  @override
  frame(double duration, int frames, [Vec2? gravity]) {
    animTime += duration;
    if (!remoteControlled() && _brain != null) {
      _brain!.step(this, duration);
    }
    super.frame(duration, frames, null);
  }

  @override
  draw(CanvasRenderingContext2D context, bool debug) {
    super.draw(context, debug);
    final bool invincible = animTime < INVINCIBLE_SECONDS;
    if (invincible) {
      context.save();
      context.globalAlpha = 0.65 + 0.35 * sin(animTime * 24.0);
    }
    if (!drawDestructibleCanvas(context, mirror: isFacingLeft)) {
      context.save();
      context.translate(position.x + size.x / 2.0, position.y + size.y / 2.0);
      if (isFacingLeft) {
        context.scale(-1.0, 1.0);
      }
      _drawPart(context, 0.0, 0.0);
      context.restore();
    }
    if (invincible) {
      context.restore();
    }
    if (isTorso && _isShieldVisible) {
      _drawAlienShieldEffect(context);
    }
  }

  void _drawAlienShieldEffect(CanvasRenderingContext2D context) {
    final double cx = position.x + size.x / 2.0;
    final double cy = position.y + size.y / 2.0 - 6.0;
    final bool flashing = (_brain?.shieldFlashTimer ?? 0.0) > 0.0;
    final double pulse = 0.72 + 0.20 * sin(animTime * 10.0);

    context.save();
    context.translate(cx, cy);
    context.globalAlpha = flashing ? 1.0 : pulse;

    final int shieldImgId = world.imageIndex().getImageIdByName("shield.png");
    final HTMLImageElement shieldImg =
        world.imageIndex().getImageById(shieldImgId);
    if (shieldImg.width > 0) {
      final double drawSize = 86.0;
      final int frame = ((animTime * 6.0).floor()) % 2;
      final double fw = shieldImg.width / 2.0;
      context.save();
      context.rotate(animTime * 9.5);
      context.drawImage(
        shieldImg,
        fw * frame,
        0,
        fw,
        shieldImg.height,
        -drawSize / 2.0,
        -drawSize / 2.0,
        drawSize,
        drawSize,
      );
      context.restore();
    }

    // Subtle energy bubble + hit flash ring.
    context.strokeStyle = (flashing ? '#ffffff' : '#22d3ee').toJS;
    context.lineWidth = flashing ? 3.2 : 1.8;
    context.beginPath();
    context.arc(0, 0, 44.0, 0, pi * 2.0);
    context.stroke();

    // Compact shield meter above the Alien Guardian while shielded.
    if (_brain != null) {
      final double frac =
          (_brain!.shieldPoints / _MummyBrain.ALIEN_MAX_SHIELD).clamp(0.0, 1.0);
      context.fillStyle = 'rgba(15, 23, 42, 0.75)'.toJS;
      context.fillRect(-20.0, -56.0, 40.0, 5.0);
      context.fillStyle = '#22d3ee'.toJS;
      context.fillRect(-19.0, -55.0, 38.0 * frac, 3.0);
    }

    context.restore();
  }

  void _drawTreeHead(CanvasRenderingContext2D ctx) {
    // Leafy canopy crown & gnarled bark head with glowing amber eyes.
    ctx.fillStyle = '#5c3a21'.toJS;
    ctx.strokeStyle = '#241409'.toJS;
    ctx.lineWidth = 1.6;
    ctx.beginPath();
    ctx.roundRect(-11, -7, 22, 20, 5.0.toJS);
    ctx.fill();
    ctx.stroke();

    // Leafy hair/crown.
    ctx.fillStyle = '#1e7e34'.toJS;
    ctx.strokeStyle = '#0c3b17'.toJS;
    for (final List<double> leaf in const [
      [-7.0, -9.0, 6.5],
      [0.0, -11.0, 7.0],
      [7.0, -9.0, 6.5],
    ]) {
      ctx.beginPath();
      ctx.arc(leaf[0], leaf[1], leaf[2], 0, pi * 2);
      ctx.fill();
      ctx.stroke();
    }

    // Glowing amber eyes & fierce wooden mouth.
    ctx.fillStyle = '#fbbf24'.toJS;
    ctx.beginPath();
    ctx.arc(2.0, -1.0, 2.1, 0, pi * 2);
    ctx.arc(7.5, -1.0, 2.1, 0, pi * 2);
    ctx.fill();
    ctx.fillStyle = '#1f0e04'.toJS;
    ctx.fillRect(0.0, 5.0, 9.0, 3.2);
  }

  void _drawTreeTorso(CanvasRenderingContext2D ctx) {
    // Thick mossy bark trunk with glowing amber sap knot.
    ctx.fillStyle = '#5c3a21'.toJS;
    ctx.strokeStyle = '#241409'.toJS;
    ctx.lineWidth = 1.6;
    ctx.beginPath();
    ctx.roundRect(-12, -16, 24, 32, 6.0.toJS);
    ctx.fill();
    ctx.stroke();

    // Bark grain & moss shoulder pad.
    ctx.fillStyle = '#2d8a3e'.toJS;
    ctx.beginPath();
    ctx.ellipse(-4, -12, 8, 4.5, -0.2, 0, pi * 2);
    ctx.fill();
    ctx.fillStyle = '#f59e0b'.toJS;
    ctx.beginPath();
    ctx.arc(3.0, 2.0, 3.2, 0, pi * 2);
    ctx.fill();
  }

  void _drawTreeArm(CanvasRenderingContext2D ctx) {
    // Wooden branch arm wielding a large knotted stick/club extending +x.
    ctx.fillStyle = '#5c3a21'.toJS;
    ctx.strokeStyle = '#241409'.toJS;
    ctx.lineWidth = 1.5;
    ctx.beginPath();
    ctx.roundRect(-12, -3, 14, 6, 3.0.toJS);
    ctx.fill();
    ctx.stroke();

    // Large heavy wooden stick/club!
    ctx.fillStyle = '#7c4d2b'.toJS;
    ctx.beginPath();
    ctx.moveTo(0, -2.5);
    ctx.lineTo(13, -6.0);
    ctx.lineTo(13.5, 6.0);
    ctx.lineTo(0, 2.5);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Leafy twig sprouting off the club.
    ctx.fillStyle = '#2d8a3e'.toJS;
    ctx.beginPath();
    ctx.ellipse(9.0, -6.5, 3.2, 1.8, -0.4, 0, pi * 2);
    ctx.fill();
  }

  void _drawTreeLegs(CanvasRenderingContext2D ctx) {
    // Knotted tree-root legs.
    ctx.fillStyle = '#4a2e19'.toJS;
    ctx.strokeStyle = '#241409'.toJS;
    ctx.lineWidth = 1.6;
    for (final double lx in const [-6.0, 5.0]) {
      ctx.beginPath();
      ctx.roundRect(lx - 4.0, -14, 8, 25, 3.0.toJS);
      ctx.fill();
      ctx.stroke();
    }
  }

  @override
  SpriteConstructor remoteRepresentation() {
    return SpriteConstructor.MUMMY_PART;
  }
}
