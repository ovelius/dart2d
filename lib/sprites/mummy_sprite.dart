import 'dart:js_interop';
import 'dart:math';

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

/// Coordinates movement, terrain following, limb-loss behavior, and melee
/// attacks across the 5 [MummyPartSprite]s on the commander.
class _MummyBrain {
  static const double WALK_SPEED = 74.0;
  static const double CRAWL_SPEED = 26.0;
  static const double GRAVITY = 420.0;
  static const double MAX_FALL_SPEED = 320.0;
  static const double JUMP_VELOCITY = -210.0;
  static const double ATTACK_COOLDOWN_SEC = 0.9;
  static const double ATTACK_ANIM_SEC = 0.28;
  static const int ATTACK_DAMAGE = 1000;
  static const double HEADLESS_DECAY_SEC = 4.5;

  final WormWorld world;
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
  int _wanderDir = 1;
  double _wanderTimer = 1.8;

  _MummyBrain(this.world, this.anchorX, this.anchorY);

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
    walkPhase += duration;

    // Choose horizontal direction: track nearest player if head is intact.
    final LocalPlayerSprite? target = hasHead ? _findNearestPlayer() : null;
    int moveDir = _wanderDir;
    if (target != null) {
      final double dx = target.centerPoint().x - (anchorX + 16.0);
      if (dx.abs() > 8.0) {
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
    final ByteWorld bw = world.byteWorld;
    final double bodyBottomOffset = hasLegs ? 66.0 : 36.0;

    // Horizontal step + terrain climbing / obstacle handling.
    if (moveDir != 0) {
      final double nextX = anchorX + moveDir * speed * duration;
      final double maxX = max(16.0, bw.width - 48.0);
      if (nextX <= 16.0) {
        anchorX = 16.0;
        _wanderDir = 1;
      } else if (nextX >= maxX) {
        anchorX = maxX;
        _wanderDir = -1;
      } else if (bw.byteWorldReady()) {
        final double probeX = nextX + (moveDir > 0 ? 30.0 : 2.0);
        final double kneeY = anchorY + bodyBottomOffset - 12.0;
        final double chestY = anchorY + 12.0;
        if (!bw.isCanvasCollide(probeX.round(), kneeY.round()) &&
            !bw.isCanvasCollide(probeX.round(), chestY.round())) {
          anchorX = nextX;
        } else if (!bw.isCanvasCollide(probeX.round(), (kneeY - 14.0).round()) &&
            !bw.isCanvasCollide(probeX.round(), chestY.round())) {
          // Step up gentle sand slopes.
          anchorX = nextX;
          anchorY -= 10.0;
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
      final int cx = (anchorX + 16.0).round();
      if (bw.isCanvasCollide(cx, footY) ||
          bw.isCanvasCollide(cx - 8, footY) ||
          bw.isCanvasCollide(cx + 8, footY)) {
        // Push out of ground slightly.
        int lift = 0;
        while (lift < 16 &&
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
      _tryAttackPlayers();
    }
  }

  void _syncPartPositions() {
    final double bob = hasLegs ? sin(walkPhase * 9.0) * 1.5 : 0.0;
    final double lunge = attackAnim > 0.0 ? (facingLeft ? -8.0 : 8.0) : 0.0;
    final double dirAngle = facingLeft ? pi : 0.0;

    if (!torso.remove) {
      torso.position.x = anchorX;
      torso.position.y = anchorY + bob;
      torso.angle = dirAngle;
    }
    if (!head.remove) {
      head.position.x = anchorX + 1.0;
      head.position.y = anchorY - 28.0 + bob * 1.2;
      head.angle = dirAngle;
    }
    if (!legs.remove) {
      legs.position.x = anchorX + 1.0;
      legs.position.y = anchorY + 34.0;
      legs.angle = dirAngle;
    }
    final double armBaseX = facingLeft ? anchorX - 18.0 : anchorX + 22.0;
    if (!leftArm.remove) {
      leftArm.position.x = armBaseX + lunge;
      leftArm.position.y = anchorY + 3.0 + sin(walkPhase * 7.0) * 2.0;
      leftArm.angle = dirAngle;
    }
    if (!rightArm.remove) {
      rightArm.position.x = armBaseX + (facingLeft ? 4.0 : -4.0) + lunge;
      rightArm.position.y = anchorY + 14.0 - sin(walkPhase * 7.0) * 2.0;
      rightArm.angle = dirAngle;
    }
  }

  LocalPlayerSprite? _findNearestPlayer() {
    LocalPlayerSprite? best;
    double bestDistSq = double.infinity;
    final double cx = anchorX + 16.0;
    final double cy = anchorY + 18.0;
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
    for (final int id in world.spriteIndex.spriteIds()) {
      final Sprite? s = world.spriteIndex[id];
      if (s is! LocalPlayerSprite ||
          s.remove ||
          !s.inGame() ||
          !s.takesDamage(Mod.MUMMY)) {
        continue;
      }
      final bool hit = attackers.any((arm) => arm.overlapsSpritePerPixel(s));
      if (!hit) {
        continue;
      }
      attackCooldown = ATTACK_COOLDOWN_SEC;
      attackAnim = ATTACK_ANIM_SEC;
      s.takeDamage(ATTACK_DAMAGE, s, Mod.MUMMY);
      final double pushDir = s.centerPoint().x >= (anchorX + 16.0) ? 1.0 : -1.0;
      s.velocity.x = pushDir * 190.0;
      s.velocity.y = min(s.velocity.y, -135.0);
      world.playSoundAtSprite(s, Sound.THUD);
      break;
    }
  }
}

/// A single destructible body-part sprite of the Desert Pyramid Mummy built on
/// [PixelMaskedMovingSprite] (the same base mechanism as [SpaceRockSprite] and
/// [WhaleSprite]).
class MummyPartSprite extends PixelMaskedMovingSprite {
  static const double INVINCIBLE_SECONDS = 1.0;

  final MummyPartType? _initialPartType;
  int? _syncedVariant;
  _MummyBrain? _brain;

  MummyPartSprite(
    WormWorld world,
    double x,
    double y, {
    MummyPartType? partType,
  })  : _initialPartType = partType,
        super(
          world,
          x,
          y,
          (partType ?? MummyPartType.torso).width,
          (partType ?? MummyPartType.torso).height,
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
  ) {
    final double anchorX = centerX - MummyPartType.torso.width / 2.0;
    final double anchorY = bottomY - 66.0;
    final _MummyBrain brain = _MummyBrain(world, anchorX, anchorY);

    final MummyPartSprite head = MummyPartSprite(
      world,
      anchorX + 1.0,
      anchorY - 28.0,
      partType: MummyPartType.head,
    ).._brain = brain;
    final MummyPartSprite torso = MummyPartSprite(
      world,
      anchorX,
      anchorY,
      partType: MummyPartType.torso,
    ).._brain = brain;
    final MummyPartSprite leftArm = MummyPartSprite(
      world,
      anchorX - 18.0,
      anchorY + 3.0,
      partType: MummyPartType.leftArm,
    ).._brain = brain;
    final MummyPartSprite rightArm = MummyPartSprite(
      world,
      anchorX - 14.0,
      anchorY + 14.0,
      partType: MummyPartType.rightArm,
    ).._brain = brain;
    final MummyPartSprite legs = MummyPartSprite(
      world,
      anchorX + 1.0,
      anchorY + 34.0,
      partType: MummyPartType.legs,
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

  MummyPartType get partType {
    final int idx =
        (_initialPartType?.index ?? _syncedVariant ?? 1).clamp(0, MummyPartType.values.length - 1);
    return MummyPartType.values[idx];
  }

  bool get isHead => partType == MummyPartType.head;
  bool get isTorso => partType == MummyPartType.torso;
  bool get isHand =>
      partType == MummyPartType.leftArm || partType == MummyPartType.rightArm;
  bool get isLegs => partType == MummyPartType.legs;

  @override
  int get extraNetworkVariant => partType.index;

  @override
  void applyExtraNetworkVariant(int v) {
    if (_initialPartType == null && _syncedVariant != v) {
      _syncedVariant = v;
      final MummyPartType pt = partType;
      size = Vec2(pt.width.toDouble(), pt.height.toDouble());
      resetCachedMaskAndCanvas();
    }
  }

  @override
  String get maskCacheKey => 'desert_mummy_part_v1_${partType.name}';

  @override
  bool get isDestructible => true;

  @override
  void clearAtWorld(Vec2 worldLocation, double radius,
      {bool drawScorch = true}) {
    if (animTime < INVINCIBLE_SECONDS) {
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
    switch (partType) {
      case MummyPartType.head:
        _drawHead(ctx);
        break;
      case MummyPartType.torso:
        _drawTorso(ctx);
        break;
      case MummyPartType.leftArm:
      case MummyPartType.rightArm:
        _drawArm(ctx);
        break;
      case MummyPartType.legs:
        _drawLegs(ctx);
        break;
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
  }

  @override
  SpriteConstructor remoteRepresentation() {
    return SpriteConstructor.MUMMY_PART;
  }
}
