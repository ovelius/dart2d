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
// 6. SKUNK CLOUD (TOXIC SKUNK GAS CAPSULE)
// ============================================================================

/// Tossed skunk-striped capsule that settles onto the ground and emits a
/// 30-second toxic green skunk gas cloud dealing ~26 damage/second to anyone
/// inside the area.
class SkunkCapsuleProjectile extends WorldDamageProjectile {
  static const double LAUNCH_SPEED = 360.0;
  static const double SKUNK_REVEAL_DELAY = 1.0;
  static const double CLOUD_DURATION = 30.0;
  static const double GAS_RADIUS = 92.0 * 1.10;
  static const double GAS_DPS = 26.0;
  static const int MAX_HEALTH = 100;

  bool landed = false;
  bool _fartPlayed = false;
  double _landedAge = 0.0;
  double _gasAge = 0.0;
  double _animAge = 0.0;
  double _damageAccum = 0.0;

  SkunkCapsuleProjectile(
      WormWorld world, double x, double y, int imageId, ImageIndex imageIndex)
      : super(world, x, y, imageId, imageIndex) {
    spriteType = SpriteType.CUSTOM;
    size = Vec2(20.0, 14.0);
    mod = Mod.SKUNK;
    radius = GAS_RADIUS;
    this.health = MAX_HEALTH;
    gravityAffect = 0.65;
    bounche = 0.25;
    removeOnCollision = false;
    removeOutOfBounds = false;
    particlesOnExplode = false;
    showCounter = false;
    invisibleOutsideCanvas = false;
  }

  SkunkCapsuleProjectile.createWithOwner(
      WormWorld world, LocalPlayerSprite owner, MovingSprite positionBase)
      : super.createWithOwner(world, owner, 20,
            positionBase: positionBase, size: Vec2(20.0, 14.0)) {
    spriteType = SpriteType.CUSTOM;
    mod = Mod.SKUNK;
    radius = GAS_RADIUS;
    this.health = MAX_HEALTH;
    this.owner = owner;
    gravityAffect = 0.65;
    bounche = 0.25;
    removeOnCollision = false;
    removeOutOfBounds = false;
    particlesOnExplode = false;
    showCounter = false;
    invisibleOutsideCanvas = false;

    final Vec2 muzzleCenter = positionBase.centerPoint();
    final double offset = positionBase.size.sum() / 2.0 + 4.0;
    position.x = muzzleCenter.x + cos(positionBase.angle) * offset - size.x / 2.0;
    position.y = muzzleCenter.y + sin(positionBase.angle) * offset - size.y / 2.0;
    velocity.x = cos(positionBase.angle) * LAUNCH_SPEED + owner.velocity.x * 0.25;
    velocity.y = sin(positionBase.angle) * LAUNCH_SPEED + owner.velocity.y * 0.25;
    angle = 0.0;
  }

  double get landedAge => _landedAge;
  double get gasAge => _gasAge;
  bool get isGasActive => landed && _landedAge >= SKUNK_REVEAL_DELAY;

  @override
  handleWorldCollide(ByteWorld byteWorld, int direction) {
    final bool atTopBound = position.y - size.y < 0;
    final bool atLeftBound = position.x < 0;
    final bool atRightBound =
        byteWorld.width > 0 && position.x + size.x > byteWorld.width;
    final bool atBottomBound =
        byteWorld.height > 0 && position.y > byteWorld.height;
    final bool atMapEdge =
        atTopBound || atLeftBound || atRightBound || atBottomBound;

    if (atMapEdge) {
      if (atTopBound) {
        position.y = size.y;
        if (velocity.y < 0) {
          velocity.y = max(40.0, -velocity.y * bounche);
        }
      }
      if (atBottomBound) {
        position.y = byteWorld.height.toDouble();
        if (velocity.y > 0) {
          velocity.y = -max(120.0, velocity.y * bounche);
        }
      }
      if (atLeftBound) {
        position.x = 0.0;
        if (velocity.x < 0) {
          velocity.x = max(40.0, -velocity.x * bounche);
        }
      }
      if (atRightBound) {
        position.x = max(0.0, byteWorld.width - size.x);
        if (velocity.x > 0) {
          velocity.x = -max(40.0, velocity.x * bounche);
        }
      }
      return;
    }
    final bool hitBelow =
        (direction & MovingSprite.DIR_BELOW) == MovingSprite.DIR_BELOW;
    if (hitBelow || velocity.sum() < 45.0) {
      if (!landed) {
        landed = true;
        fullFramesOverNetwork = 4;
      }
      velocity = Vec2.ZERO;
      flags |= Sprite.FLAG_NO_GRAVITY;
    } else {
      if ((direction & MovingSprite.DIR_ABOVE) == MovingSprite.DIR_ABOVE &&
          velocity.y < 0) {
        velocity.y = -velocity.y * bounche;
      }
      if ((direction & MovingSprite.DIR_LEFT) == MovingSprite.DIR_LEFT &&
          velocity.x < 0) {
        velocity.x = -velocity.x * bounche;
      }
      if ((direction & MovingSprite.DIR_RIGHT) == MovingSprite.DIR_RIGHT &&
          velocity.x > 0) {
        velocity.x = -velocity.x * bounche;
      }
    }
  }

  @override
  bool takesDamage(Mod attackMod) {
    return attackMod != Mod.SKUNK && super.takesDamage(attackMod);
  }

  @override
  void takeDamage(int dmg, LocalPlayerSprite inflictor, Mod attackMod) {
    if (_animAge < 0.35 && inflictor.networkId == owner?.networkId) {
      return;
    }
    health -= dmg;
    fullFramesOverNetwork = 2;
    if (health <= 0 && !remove) {
      remove = true;
      world.playSoundAtSprite(this, Sound.THUD, playSpriteId: true);
    }
  }

  @override
  collide(MovingSprite? other, ByteWorld? byteWorld, int? direction) {
    // Do not detonate on contact; let the capsule rest on terrain and emit gas.
    if (byteWorld != null && other == null) {
      handleWorldCollide(byteWorld, direction ?? 0);
    }
  }

  @override
  frame(double duration, int frameStep, [Vec2? gravity]) {
    _animAge += duration;
    super.frame(duration, frameStep, gravity);

    if (!landed) {
      // Fallback: if falling/stuck too long without DIR_BELOW, reveal skunk.
      if (_animAge > 2.5 && velocity.sum() < 30.0) {
        landed = true;
        fullFramesOverNetwork = 4;
        velocity = Vec2.ZERO;
        flags |= Sprite.FLAG_NO_GRAVITY;
      }
      return;
    }

    _landedAge += duration;
    if (_landedAge < SKUNK_REVEAL_DELAY) {
      return;
    }

    if (!_fartPlayed) {
      _fartPlayed = true;
      if (networkType != NetworkType.REMOTE) {
        fullFramesOverNetwork = 4;
        world.playSoundAtSprite(this, Sound.FART, playSpriteId: true);
      }
    }

    _gasAge += duration;
    if (networkType != NetworkType.REMOTE && owner != null) {
      _damageAccum += duration * GAS_DPS;
      final int dmg = _damageAccum.toInt();
      if (dmg > 0) {
        _damageAccum -= dmg;
        final Vec2 center = centerPoint();
        for (final PlayerInfoProto inf
            in world.network().gameState.playerInfoList()) {
          if (inf.spriteId == owner?.networkId && _gasAge < 0.5) {
            continue;
          }
          final Sprite? s = world.spriteIndex[inf.spriteId];
          if (s is LocalPlayerSprite &&
              s.inGame() &&
              s.takesDamage(Mod.SKUNK) &&
              (s.centerPoint() - center).sum() <= GAS_RADIUS) {
            s.takeDamage(dmg, owner!, Mod.SKUNK);
          }
        }
      }
    }

    if (networkType != NetworkType.REMOTE && _gasAge >= CLOUD_DURATION) {
      this.remove = true;
    } else if (networkType == NetworkType.REMOTE &&
        _gasAge >= CLOUD_DURATION + 1.0) {
      this.remove = true;
    }
  }

  @override
  draw(CanvasRenderingContext2D context, bool debug) {
    final Vec2 c = centerPoint();
    final double lod = world.effectiveDetailScale;

    if (isGasActive) {
      final double fadeOut =
          (_gasAge > CLOUD_DURATION - 1.5)
              ? ((CLOUD_DURATION - _gasAge) / 1.5).clamp(0.0, 1.0)
              : 1.0;
      final double rampIn = (_gasAge / 0.45).clamp(0.0, 1.0);
      final double alpha = fadeOut * rampIn;
      final double cloudR = GAS_RADIUS * (0.35 + 0.65 * rampIn);

      context.save();

      // 1. Soft toxic green skunk gas field.
      context.globalAlpha = alpha * 0.26;
      context.fillStyle = "#3ce858".toJS;
      context.beginPath();
      context.arc(c.x, c.y, cloudR, 0, pi * 2.0);
      context.fill();

      context.globalAlpha = alpha * 0.45;
      context.strokeStyle = "#6ef562".toJS;
      context.lineWidth = 2.0;
      context.beginPath();
      context.arc(c.x, c.y, cloudR, 0, pi * 2.0);
      context.stroke();

      // 2. Drifting swirling green stink puffs inside the zone.
      final int puffCount = max(4, (10 * lod).round());
      for (int i = 0; i < puffCount; i++) {
        final double phase = (2.0 * pi * i) / puffCount;
        final double orbit = cloudR * (0.28 + 0.50 * ((i % 3) / 2.0));
        final double theta = _animAge * (0.85 + (i % 3) * 0.25) + phase;
        final double px = c.x + cos(theta) * orbit;
        final double py =
            c.y + sin(theta) * orbit * 0.72 - ((_animAge * 14.0 + i * 7.0) % 14.0);
        final double puffR =
            (14.0 + 9.0 * sin(_animAge * 2.4 + i)) * (0.6 + 0.4 * rampIn);
        context.globalAlpha = alpha * 0.28;
        context.fillStyle = (i.isEven ? "#4ef066" : "#24a842").toJS;
        context.beginPath();
        context.arc(px, py, max(4.0, puffR), 0, pi * 2.0);
        context.fill();
      }

      // 3. Rising cartoon stink wisps above the capsule.
      if (lod > 0.35) {
        context.globalAlpha = alpha * 0.7;
        context.strokeStyle = "#a4ff8f".toJS;
        context.lineWidth = 2.0;
        context.lineCap = "round";
        for (int w = -1; w <= 1; w++) {
          final double baseX = c.x + w * 18.0;
          context.beginPath();
          for (int s = 0; s <= 5; s++) {
            final double frac = s / 5.0;
            final double wx =
                baseX + sin(_animAge * 4.5 + w + frac * 4.0) * 5.0;
            final double wy = c.y - 10.0 - frac * (cloudR * 0.65);
            if (s == 0) {
              context.moveTo(wx, wy);
            } else {
              context.lineTo(wx, wy);
            }
          }
          context.stroke();
        }
      }

      context.restore();
    }

    // Draw the black-and-white skunk-themed gas capsule!
    context.save();
    context.translate(c.x, c.y);

    // Cute tiny skunk tail tuft on the left.
    context.fillStyle = "#181c22".toJS;
    context.strokeStyle = "#0a0d12".toJS;
    context.lineWidth = 1.4;
    context.beginPath();
    context.ellipse(-9.5, -3.5, 4.5, 3.0, -0.6, 0, pi * 2.0);
    context.fill();
    context.stroke();
    context.fillStyle = "#f8fafc".toJS;
    context.beginPath();
    context.ellipse(-10.0, -4.0, 2.2, 1.3, -0.6, 0, pi * 2.0);
    context.fill();

    // Capsule body (dark charcoal-black).
    context.fillStyle = "#181c22".toJS;
    context.strokeStyle = "#0a0d12".toJS;
    context.lineWidth = 1.8;
    context.beginPath();
    context.roundRect(-9.0, -5.5, 18.0, 11.0, 5.5.toJS);
    context.fill();
    context.stroke();

    // Crisp white skunk dorsal stripe across the top.
    context.fillStyle = "#f8fafc".toJS;
    context.beginPath();
    context.roundRect(-6.5, -4.2, 13.0, 3.4, 1.7.toJS);
    context.fill();

    // Glowing green gas vent ring in the center.
    final double pulse = landed ? (0.65 + 0.35 * sin(_animAge * 8.0)) : 0.7;
    context.fillStyle =
        "rgba(78, 240, 102, ${pulse.toStringAsFixed(2)})".toJS;
    context.fillRect(-2.0, -5.0, 4.0, 10.0);

    // Tiny skunk ears on right cap.
    context.fillStyle = "#181c22".toJS;
    context.beginPath();
    context.arc(5.5, -5.5, 2.0, 0, pi * 2.0);
    context.arc(8.0, -4.5, 1.8, 0, pi * 2.0);
    context.fill();

    context.restore();

    if (landed) {
      _drawSkunk(context, c);
    }

    if (health > 0 && health < MAX_HEALTH) {
      final double frac = (health / MAX_HEALTH).clamp(0.0, 1.0);
      final double barY = landed ? c.y - 24.0 : c.y - 14.0;
      context.save();
      context.fillStyle = "rgba(0, 0, 0, 0.65)".toJS;
      context.fillRect(c.x - 11.0, barY, 22.0, 3.5);
      context.fillStyle = (frac > 0.4 ? "#4ef066" : "#ff5252").toJS;
      context.fillRect(c.x - 10.0, barY + 0.75, 20.0 * frac, 2.0);
      context.restore();
    }

    if (debug) {
      super.draw(context, true);
    }
  }

  void _drawSkunk(CanvasRenderingContext2D context, Vec2 c) {
    final double fadeIn = (_landedAge / 0.28).clamp(0.0, 1.0);
    final double riseT = (_landedAge / 1.68).clamp(0.0, 1.0);
    final double lift = 11.0 * sin(riseT * pi * 0.5);
    final double windup = (_landedAge / SKUNK_REVEAL_DELAY).clamp(0.0, 1.0);
    final double fadeOut =
        (isGasActive && _gasAge > CLOUD_DURATION - 1.5)
            ? ((CLOUD_DURATION - _gasAge) / 1.5).clamp(0.0, 1.0)
            : 1.0;
    final double tailLift =
        isGasActive
            ? 0.9 + 0.15 * sin(_animAge * 10.0)
            : 0.25 + 0.65 * windup;

    context.save();
    context.globalAlpha = fadeIn * fadeOut;
    context.translate(c.x, c.y - lift);

    // Fluffy raised black-and-white skunk tail on the left.
    context.save();
    context.translate(-7.0, -2.0);
    context.rotate(-0.4 - tailLift);
    context.fillStyle = "#181c22".toJS;
    context.strokeStyle = "#0a0d12".toJS;
    context.lineWidth = 1.6;
    context.beginPath();
    context.ellipse(-5.5, -2.0, 7.5, 4.2, -0.35, 0, pi * 2.0);
    context.fill();
    context.stroke();
    context.fillStyle = "#f8fafc".toJS;
    context.beginPath();
    context.ellipse(-6.5, -2.6, 5.2, 2.0, -0.35, 0, pi * 2.0);
    context.fill();
    context.restore();

    // Plump cartoon skunk body.
    context.fillStyle = "#181c22".toJS;
    context.strokeStyle = "#0a0d12".toJS;
    context.lineWidth = 1.6;
    context.beginPath();
    context.ellipse(0.0, 0.0, 8.5, 6.2, 0, 0, pi * 2.0);
    context.fill();
    context.stroke();

    // White dorsal stripe on skunk's back.
    context.fillStyle = "#f8fafc".toJS;
    context.beginPath();
    context.ellipse(-1.0, -3.8, 5.8, 1.8, -0.1, 0, pi * 2.0);
    context.fill();

    // Little skunk head on the right.
    context.fillStyle = "#181c22".toJS;
    context.strokeStyle = "#0a0d12".toJS;
    context.lineWidth = 1.5;
    context.beginPath();
    context.arc(7.5, -3.0, 4.8, 0, pi * 2.0);
    context.fill();
    context.stroke();

    // White forehead blaze + ears + cute nose & eye.
    context.fillStyle = "#f8fafc".toJS;
    context.beginPath();
    context.ellipse(7.2, -5.2, 2.2, 1.2, 0.3, 0, pi * 2.0);
    context.fill();
    context.fillStyle = "#181c22".toJS;
    context.beginPath();
    context.arc(5.5, -7.2, 1.8, 0, pi * 2.0);
    context.arc(8.6, -7.0, 1.7, 0, pi * 2.0);
    context.fill();
    context.fillStyle = "#ffffff".toJS;
    context.beginPath();
    context.arc(9.0, -3.5, 1.3, 0, pi * 2.0);
    context.fill();
    context.fillStyle = "#0a0d12".toJS;
    context.beginPath();
    context.arc(9.4, -3.5, 0.7, 0, pi * 2.0);
    context.arc(12.2, -2.5, 1.1, 0, pi * 2.0);
    context.fill();

    context.restore();
  }

  @override
  int extraSendFlags() => landed ? Sprite.FLAG_NO_GRAVITY : 0;

  @override
  ExtraSpriteData addExtraNetworkData() {
    final ExtraSpriteData data = super.addExtraNetworkData();
    data.extraBool.add(landed);
    data.extraFloat.add(_landedAge);
    data.extraFloat.add(_gasAge);
    return data;
  }

  @override
  void parseExtraNetworkData(ExtraSpriteData data) {
    super.parseExtraNetworkData(data);
    if (data.extraBool.length >= 3) {
      landed = data.extraBool[2];
    }
    if (data.extraFloat.length >= 2 && data.extraFloat[1] > _landedAge) {
      _landedAge = data.extraFloat[1];
    }
    if (data.extraFloat.length >= 3 && data.extraFloat[2] > _gasAge) {
      _gasAge = data.extraFloat[2];
    }
  }

  @override
  SpriteConstructor remoteRepresentation() {
    return SpriteConstructor.SKUNK_CAPSULE;
  }
}


