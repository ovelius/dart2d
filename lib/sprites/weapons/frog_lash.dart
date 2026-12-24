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

/// Close-quarter straight-line frog tongue lash.
///
/// Lashes out up to [MAX_RANGE] (~Dragon Breath range), stopping on terrain,
/// max range, or the first enemy player hit. Hitting an enemy player deals
/// [DAMAGE] damage and restores [HEAL_AMOUNT] HP to the attacker with a
/// visible life-steal siphon animation along the retracting tongue.
class FrogLashSprite extends WorldDamageProjectile {
  static const double MAX_RANGE = 288.0;
  static const double EXTEND_SPEED = 1300.0;
  static const double RETRACT_SPEED = 780.0;
  static const double HIT_RETRACT_SPEED = 420.0;
  static const double STEP_SIZE = 4.0;
  static const int DAMAGE = 50;
  static const int HEAL_AMOUNT = 25;

  double _length = 0.0;
  double _maxReachedLength = 0.0;
  double _age = 0.0;
  bool _retracting = false;
  bool _hitPlayer = false;
  bool _resolvedHit = false;
  bool _localHealTriggered = false;
  MovingSprite? _draggedSprite;

  FrogLashSprite(
      WormWorld world, double x, double y, int imageId, ImageIndex imageIndex)
      : super(world, x, y, imageId, imageIndex) {
    _configureDefaults();
  }

  FrogLashSprite.createWithOwner(
      WormWorld world, LocalPlayerSprite owner, MovingSprite gun)
      : super(world, 0.0, 0.0, world.imageIndex().getImageIdByName("cake.png"),
            world.imageIndex()) {
    this.world = world;
    this.owner = owner;
    _configureDefaults();
    this.angle = gun.angle;
    final Vec2 origin = _computeOrigin(owner, this.angle);
    this.setCenter(origin);
  }

  @override
  DrawLayer get drawLayer => DrawLayer.OVERLAY;

  void _configureDefaults() {
    this.spriteType = SpriteType.CUSTOM;
    this.size = Vec2(12.0, 12.0);
    this.mod = Mod.FROG_LASH;
    this.damage = DAMAGE;
    this.gravityAffect = 0.0;
    this.collision = false;
    this.showCounter = false;
    this.invisibleOutsideCanvas = false;
    this.flags |= Sprite.FLAG_NO_GRAVITY;
    this.velocity = Vec2.ZERO;
    this.explodeAfter = 1.5;
  }

  static Vec2 _computeOrigin(LocalPlayerSprite owner, double angle) {
    final Vec2 c = owner.centerPoint();
    final double offset = max(owner.size.x, owner.size.y) * 0.35;
    return Vec2(c.x + cos(angle) * offset, c.y + sin(angle) * offset);
  }

  @override
  frame(double duration, int frameStep, [Vec2? gravity]) {
    _age += duration;
    if (owner != null) {
      this.setCenter(_computeOrigin(owner!, angle));
    }

    if (networkType == NetworkType.REMOTE) {
      // Smoothly animate between synced snapshots on remote peers.
      if (_retracting) {
        if (world.network().isCommander() && !_resolvedHit && owner != null) {
          final Vec2 origin = centerPoint();
          final double dx = cos(angle);
          final double dy = sin(angle);
          final double checkLen = max(_length, _maxReachedLength);
          for (double d = 0.0; d <= checkLen; d += STEP_SIZE) {
            final LocalPlayerSprite? hitPlayer =
                _findHitPlayerAt(origin.x + dx * d, origin.y + dy * d);
            if (hitPlayer != null) {
              _onHitPlayer(hitPlayer);
              break;
            }
            final MovingSprite? hitDraggable =
                _findHitDraggableAt(origin.x + dx * d, origin.y + dy * d);
            if (hitDraggable != null) {
              _latchDraggable(hitDraggable);
              break;
            }
          }
        }
        final double speed = _hitPlayer ? HIT_RETRACT_SPEED : RETRACT_SPEED;
        _length = max(0.0, _length - speed * duration);
        _updateDraggedSpritePosition();
      } else {
        final double targetLength =
            min(MAX_RANGE, _length + EXTEND_SPEED * duration);
        if (world.network().isCommander() && !_resolvedHit && owner != null) {
          final Vec2 origin = centerPoint();
          final double dx = cos(angle);
          final double dy = sin(angle);
          for (double d = _length; d <= targetLength; d += STEP_SIZE) {
            final LocalPlayerSprite? hitPlayer =
                _findHitPlayerAt(origin.x + dx * d, origin.y + dy * d);
            if (hitPlayer != null) {
              _retracting = true;
              _maxReachedLength = d;
              _onHitPlayer(hitPlayer);
              _length = d;
              super.frame(duration, frameStep, null);
              return;
            }
            final MovingSprite? hit =
                _findHitDraggableAt(origin.x + dx * d, origin.y + dy * d);
            if (hit != null) {
              _retracting = true;
              _maxReachedLength = d;
              _latchDraggable(hit);
              break;
            }
          }
        }
        _length = targetLength;
      }
      super.frame(duration, frameStep, null);
      return;
    }

    if (!_retracting) {
      final double targetLength = min(MAX_RANGE, _length + EXTEND_SPEED * duration);
      _advanceAlongLine(targetLength);
      if (_length >= MAX_RANGE && !_retracting) {
        _maxReachedLength = _length;
        _retracting = true;
      }
    } else {
      final double speed = _hitPlayer ? HIT_RETRACT_SPEED : RETRACT_SPEED;
      _length = max(0.0, _length - speed * duration);
      _updateDraggedSpritePosition();
      if (_length <= 0.0 && !remove) {
        remove = true;
        return;
      }
    }

    super.frame(duration, frameStep, null);
  }

  void _advanceAlongLine(double targetLength) {
    final Vec2 origin = centerPoint();
    final double dx = cos(angle);
    final double dy = sin(angle);

    while (_length < targetLength && !_retracting) {
      final double nextLen = min(targetLength, _length + STEP_SIZE);
      final double px = origin.x + dx * nextLen;
      final double py = origin.y + dy * nextLen;

      // 1. Check enemy players first so close-range shots feel crisp.
      final LocalPlayerSprite? hitTarget = _findHitPlayerAt(px, py);
      if (hitTarget != null) {
        _length = nextLen;
        _maxReachedLength = nextLen;
        _retracting = true;
        _onHitPlayer(hitTarget);
        return;
      }

      // 2. Check powerups and projectiles so the tongue latches on and drags them back.
      final MovingSprite? hitDraggable = _findHitDraggableAt(px, py);
      if (hitDraggable != null && owner != null) {
        _length = nextLen;
        _maxReachedLength = nextLen;
        _retracting = true;
        _latchDraggable(hitDraggable);
        return;
      }

      // 3. Check solid terrain.
      if (world.byteWorld.byteWorldReady() &&
          world.byteWorld.isCanvasCollide(px.round() - 2, py.round() - 2, 4, 4)) {
        _length = nextLen;
        _maxReachedLength = nextLen;
        _retracting = true;
        return;
      }

      _length = nextLen;
    }
  }

  void _latchDraggable(MovingSprite target) {
    _resolvedHit = true;
    _draggedSprite = target;
    requestFullFrames();
    if (owner != null &&
        world.network().isCommander() &&
        target is! Powerup) {
      world.deathScoreReporter()?.recordRopeAttachProjectile(
        ownerId: owner!.info.connectionId,
        projectileOwnerId: target.ownerId,
        detail: target.runtimeType.toString(),
      );
    }
  }

  LocalPlayerSprite? _findHitPlayerAt(double px, double py) {
    if (_resolvedHit || owner == null) {
      return null;
    }
    for (final int id in world.spriteIndex.spriteIds()) {
      final Sprite? s = world.spriteIndex[id];
      if (s is! LocalPlayerSprite || !s.inGame()) {
        continue;
      }
      if (s.networkId == owner!.networkId) {
        continue;
      }
      final Vec2 tc = s.centerPoint();
      final double hitR = max(s.size.x, s.size.y) * 0.66 + 3.5;
      final double ddx = px - tc.x;
      final double ddy = py - tc.y;
      if (ddx * ddx + ddy * ddy <= hitR * hitR) {
        return s;
      }
    }
    return null;
  }

  void _updateDraggedSpritePosition() {
    final MovingSprite? s = _draggedSprite;
    if (s == null || s.remove) {
      _draggedSprite = null;
      return;
    }
    if (_length <= 0.0 && owner != null) {
      s.setCenter(owner!.centerPoint());
      s.velocity = Vec2.ZERO;
      _draggedSprite = null;
      return;
    }
    final Vec2 origin = centerPoint();
    final double tipX = origin.x + cos(angle) * _length;
    final double tipY = origin.y + sin(angle) * _length;
    s.setCenter(Vec2(tipX, tipY));
    s.velocity = Vec2.ZERO;
  }

  MovingSprite? _findHitDraggableAt(double px, double py) {
    if (_resolvedHit || owner == null) {
      return null;
    }
    for (final int id in world.spriteIndex.spriteIds()) {
      final Sprite? s = world.spriteIndex[id];
      if (s is! MovingSprite || s.remove || identical(s, this)) {
        continue;
      }
      if (s is! Powerup && s is! WorldDamageProjectile) {
        continue;
      }
      if (s is FrogLashSprite ||
          (s is PigeonStrikeFlare && s.strikeConfirmed)) {
        continue;
      }
      final Vec2 pc = s.centerPoint();
      final double hitR = max(s.size.x, s.size.y) * 0.66 + 3.5;
      final double ddx = px - pc.x;
      final double ddy = py - pc.y;
      if (ddx * ddx + ddy * ddy <= hitR * hitR) {
        return s;
      }
    }
    return null;
  }

  void _onHitPlayer(LocalPlayerSprite target) {
    if (_resolvedHit || owner == null) {
      return;
    }
    _resolvedHit = true;
    requestFullFrames();

    final int targetHealthBefore = max(0, target.health);
    final int targetShieldBefore = max(0, target.shieldPoints);
    target.takeDamage(DAMAGE, owner!, Mod.FROG_LASH);
    final int healthDamageDealt =
        max(0, targetHealthBefore - max(0, target.health));
    final int shieldDamageDealt =
        max(0, targetShieldBefore - max(0, target.shieldPoints));
    final int totalDamageDealt = healthDamageDealt + shieldDamageDealt;
    if (totalDamageDealt <= 0) {
      return;
    }

    _hitPlayer = true;
    final int totalGain =
        ((totalDamageDealt * HEAL_AMOUNT) / DAMAGE).round().clamp(1, HEAL_AMOUNT);
    final int shieldGain = shieldDamageDealt <= 0
        ? 0
        : ((shieldDamageDealt * HEAL_AMOUNT) / DAMAGE)
            .round()
            .clamp(0, totalGain);
    final int healthGain = max(0, totalGain - shieldGain);

    if (healthGain > 0) {
      final int missingHp = max(0, LocalPlayerSprite.MAX_HEALTH - owner!.health);
      final int healedHp = min(healthGain, missingHp);
      if (healedHp > 0) {
        owner!.health += healedHp;
      }
    }
    if (shieldGain > 0) {
      final int missingShield =
          max(0, LocalPlayerSprite.MAX_SHIELD - owner!.shieldPoints);
      final int gainedShield = min(shieldGain, missingShield);
      if (gainedShield > 0) {
        owner!.shieldPoints += gainedShield;
      }
    }

    final String notice;
    final String noticeColor;
    if (healthGain > 0 && shieldGain > 0) {
      notice = '+$healthGain HP +$shieldGain SH';
      noticeColor = '#5cff8d';
    } else if (shieldGain > 0) {
      notice = '+$shieldGain SH';
      noticeColor = '#56e8ff';
    } else {
      notice = '+$healthGain HP';
      noticeColor = '#5cff8d';
    }
    owner!.showFloatingNotice(
      notice,
      color: noticeColor,
      duration: 1.4,
    );
    world.playSoundAtPosition(
      owner!.centerPoint(),
      Sound.FROG_HEAL,
      multiPlay: true,
    );
    world.network().gameState.markAsUrgent();
  }

  @override
  collide(MovingSprite? other, ByteWorld? byteWorld, int? direction) {
    // Handled via exact straight-line ray-march in frame().
  }

  @override
  draw(CanvasRenderingContext2D context, bool debug) {
    if (_length <= 1.0) {
      return;
    }
    final Vec2 origin = centerPoint();
    final double dx = cos(angle);
    final double dy = sin(angle);
    final double tipX = origin.x + dx * _length;
    final double tipY = origin.y + dy * _length;

    context.save();

    // 1. Dark outline under the tongue.
    context.lineCap = 'round';
    context.strokeStyle = '#7a1638'.toJS;
    context.lineWidth = 9.6;
    context.beginPath();
    context.moveTo(origin.x, origin.y);
    context.lineTo(tipX, tipY);
    context.stroke();

    // 2. Main pink frog tongue body.
    context.strokeStyle = '#ff6fa3'.toJS;
    context.lineWidth = 6.0;
    context.beginPath();
    context.moveTo(origin.x, origin.y);
    context.lineTo(tipX, tipY);
    context.stroke();

    // 3. Glossy inner highlight.
    context.strokeStyle = 'rgba(255, 210, 228, 0.75)'.toJS;
    context.lineWidth = 2.2;
    context.beginPath();
    context.moveTo(origin.x, origin.y);
    context.lineTo(tipX, tipY);
    context.stroke();

    // 4. Sticky rounded tongue tip bulb.
    context.fillStyle = '#ff4d8d'.toJS;
    context.strokeStyle = '#7a1638'.toJS;
    context.lineWidth = 2.0;
    context.beginPath();
    context.arc(tipX, tipY, 6.2, 0.0, pi * 2.0);
    context.fill();
    context.stroke();

    // 5. Life-steal heal animation when a player was hit!
    if (_hitPlayer) {
      final double denom = max(1.0, _maxReachedLength);
      final double retractProgress = (1.0 - _length / denom).clamp(0.0, 1.0);
      // Glowing green heal orb travels along the tongue back to the attacker.
      final double orbX = tipX + (origin.x - tipX) * (0.15 + 0.85 * retractProgress);
      final double orbY = tipY + (origin.y - tipY) * (0.15 + 0.85 * retractProgress);

      // Soft green siphon aura around the attacker.
      final double ownerPulse = 14.0 + sin(_age * 28.0) * 3.0;
      context.strokeStyle =
          'rgba(92, 255, 141, ${(0.85 * (1.0 - retractProgress * 0.4)).toStringAsFixed(2)})'
              .toJS;
      context.lineWidth = 2.6;
      context.beginPath();
      context.arc(origin.x, origin.y, ownerPulse, 0.0, pi * 2.0);
      context.stroke();

      // Trailing emerald heal sparkles.
      for (int i = 0; i < 3; i++) {
        final double t = (retractProgress - i * 0.10).clamp(0.0, 1.0);
        final double sx = tipX + (origin.x - tipX) * t;
        final double sy = tipY + (origin.y - tipY) * t;
        context.fillStyle = 'rgba(130, 255, 175, ${0.75 - i * 0.20})'.toJS;
        context.beginPath();
        context.arc(sx, sy, 4.2 - i * 0.9, 0.0, pi * 2.0);
        context.fill();
      }

      // Bright core life-steal orb.
      context.fillStyle = '#5cff8d'.toJS;
      context.strokeStyle = '#ffffff'.toJS;
      context.lineWidth = 2.0;
      context.beginPath();
      context.arc(orbX, orbY, 6.2, 0.0, pi * 2.0);
      context.fill();
      context.stroke();
    }

    context.restore();
  }

  @override
  ExtraSpriteData addExtraNetworkData() {
    final ExtraSpriteData data = super.addExtraNetworkData();
    data.extraInt.add(owner?.networkId ?? -1);
    data.extraInt.add(_draggedSprite?.networkId ?? -1);
    data.extraFloat.add(_length);
    data.extraFloat.add(_maxReachedLength);
    data.extraBool.add(_retracting);
    data.extraBool.add(_hitPlayer);
    return data;
  }

  @override
  void parseExtraNetworkData(ExtraSpriteData data) {
    super.parseExtraNetworkData(data);
    final int baseIntCount =
        world.network().isCommander() ? 0 : 0; // Appended after super's fields.
    if (data.extraInt.length >= 2) {
      final int ownerNetId = data.extraInt[data.extraInt.length - 2];
      final int draggedNetId = data.extraInt[data.extraInt.length - 1];
      final Sprite? o = world.spriteIndex[ownerNetId];
      if (o is LocalPlayerSprite) {
        this.owner = o;
        if (networkType != NetworkType.LOCAL) {
          this.ownerId = o.info.connectionId;
        }
      }
      final Sprite? d = world.spriteIndex[draggedNetId];
      _draggedSprite = d is MovingSprite && !d.remove ? d : null;
    }
    if (data.extraFloat.length >= 2) {
      _length = data.extraFloat[data.extraFloat.length - 2];
      _maxReachedLength = data.extraFloat[data.extraFloat.length - 1];
    }
    if (data.extraBool.length >= 2) {
      _retracting = data.extraBool[data.extraBool.length - 2];
      final bool nowHit = data.extraBool[data.extraBool.length - 1];
      if (nowHit && !_hitPlayer && !_localHealTriggered && owner != null) {
        _localHealTriggered = true;
        owner!.showFloatingNotice(
          '+$HEAL_AMOUNT HP',
          color: '#5cff8d',
          duration: 1.4,
        );
        world.playSoundAtPosition(
          owner!.centerPoint(),
          Sound.FROG_HEAL,
          multiPlay: true,
        );
      }
      _hitPlayer = nowHit;
    }
    assert(baseIntCount == 0);
  }

  @override
  SpriteConstructor remoteRepresentation() => SpriteConstructor.FROG_LASH;
}
