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
// 2. TURBO MOLE DRILL (BUNKER-BUSTER / TUNNEL CARVER)
// ============================================================================

/// Hard-hatted cartoon mole torpedo that flies through open air, then burrows
/// straight through solid terrain carving a walkable tunnel before detonating
/// after [MAX_DRILL_TIME] (from hitting terrain the first time) or on hitting a player.
class MoleDrillProjectile extends WorldDamageProjectile {
  @override
  MovementType get movementType => MovementType.DYNAMIC;

  static const double LAUNCH_SPEED = 320.0;
  static const double AIR_GRAVITY = 0.85;
  static const double DRILL_SPEED = 150.0;
  static const double MAX_DRILL_TIME = 1.25;
  static const double CARVE_INTERVAL = 0.04;
  static const double TUNNEL_RADIUS = 25.75;
  static const int DRILL_TICK_DAMAGE = 4;
  static const double BLAST_RADIUS = 60.0;

  bool drilling = false;
  bool _hasHitTerrain = false;
  double drillAngle = 0.0;
  double _drillElapsed = 0.0;
  double _carveAccum = 0.0;
  double _age = 0.0;
  bool _exploded = false;

  MoleDrillProjectile(
      WormWorld world, double x, double y, int imageId, ImageIndex imageIndex)
      : super(world, x, y, imageId, imageIndex) {
    this.spriteType = SpriteType.CUSTOM;
    this.size = new Vec2(30.0, 18.0);
    this.mod = Mod.MOLE;
    this.gravityAffect = AIR_GRAVITY;
    this.health = 25;
    this.radius = BLAST_RADIUS;
    this.removeOutOfBounds = false;
    this.showCounter = false;
  }

  MoleDrillProjectile.createWithOwner(
      WormWorld world, LocalPlayerSprite owner, int damage, MovingSprite positionBase)
      : super.createWithOwner(world, owner, damage,
            positionBase: positionBase, size: new Vec2(30.0, 18.0)) {
    this.spriteType = SpriteType.CUSTOM;
    this.mod = Mod.MOLE;
    this.gravityAffect = AIR_GRAVITY;
    this.health = 25;
    this.radius = BLAST_RADIUS;
    this.removeOutOfBounds = false;
    this.showCounter = false;
    this.drillAngle = positionBase.angle;
    this.angle = positionBase.angle;
    this.velocity = Vec2(
      cos(positionBase.angle) * LAUNCH_SPEED + owner.velocity.x * 0.35,
      sin(positionBase.angle) * LAUNCH_SPEED + owner.velocity.y * 0.35,
    );
  }

  bool get isFacingLeft => cos(angle) < 0.0;

  Vec2 _drillVelocity() =>
      Vec2(cos(drillAngle) * DRILL_SPEED, sin(drillAngle) * DRILL_SPEED);

  bool _touchesSolidTerrain(ByteWorld byteWorld) {
    final int xStart = position.x.toInt();
    final int xWidth = size.x.toInt();
    final int yStart = position.y.toInt();
    final int yHeight = size.y.toInt();
    for (int x = 0; x < xWidth; x++) {
      if (byteWorld.isSolid(xStart + x, yStart) ||
          byteWorld.isSolid(xStart + x, yStart + yHeight - 1)) {
        return true;
      }
    }
    for (int y = 0; y < yHeight; y++) {
      if (byteWorld.isSolid(xStart, yStart + y) ||
          byteWorld.isSolid(xStart + xWidth - 1, yStart + y)) {
        return true;
      }
    }
    return false;
  }

  @override
  void takeDamage(int dmg, LocalPlayerSprite inflictor, Mod attackMod) {
    // Ignore self-inflicted tunnel-carving ticks from our own nose drill.
    if (attackMod == Mod.MOLE && inflictor.networkId == owner?.networkId) {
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

  void _startDrilling() {
    if (drilling) return;
    drilling = true;
    _hasHitTerrain = true;
    if (velocity.x * velocity.x + velocity.y * velocity.y > 4.0) {
      drillAngle = atan2(velocity.y, velocity.x);
    }
    angle = drillAngle;
    gravityAffect = 0.0;
    flags |= Sprite.FLAG_NO_GRAVITY;
    velocity = _drillVelocity();
    _carveAccum = CARVE_INTERVAL; // Carve entry hole immediately on next step.
    world.playSoundAtSprite(this, Sound.MOLE_DIG);
  }

  void _stopDrilling() {
    if (!drilling) return;
    drilling = false;
    gravityAffect = AIR_GRAVITY;
    flags &= ~Sprite.FLAG_NO_GRAVITY;
  }

  bool _hasSolidAhead(ByteWorld byteWorld) {
    final Vec2 c = centerPoint();
    final double probeDist = size.x * 0.30 + TUNNEL_RADIUS + 4.0;
    final int px = (c.x + cos(drillAngle) * probeDist).round();
    final int py = (c.y + sin(drillAngle) * probeDist).round();
    return px >= 0 &&
        py >= 0 &&
        px < byteWorld.width &&
        py < byteWorld.height &&
        byteWorld.isSolid(px, py);
  }

  void _carveTunnelStep() {
    if (owner == null) return;
    final Vec2 c = centerPoint();
    final Vec2 nose = Vec2(
      c.x + cos(drillAngle) * (size.x * 0.30),
      c.y + sin(drillAngle) * (size.x * 0.30),
    );
    world.explosionAt(
      location: nose,
      velocity: _drillVelocity().multiply(-0.25),
      addParticles: false,
      damage: DRILL_TICK_DAMAGE,
      radius: TUNNEL_RADIUS,
      damagerDoer: owner,
      mod: Mod.MOLE,
    );
    // Restore steady burrowing velocity after explosionAt's radial impulse.
    if (drilling) {
      velocity = _drillVelocity();
    }
  }

  @override
  collide(MovingSprite? other, ByteWorld? byteWorld, int? direction) {
    if (networkType == NetworkType.REMOTE || remove) {
      return;
    }
    if (other != null &&
        owner != null &&
        shouldDamageTarget(other) &&
        other.takesDamage(Mod.MOLE)) {
      other.takeDamage(damage, owner!, Mod.MOLE);
      explode();
      return;
    }
    if (byteWorld != null && direction != null) {
      final bool hitSideOrBottomEdge = position.x < 0 ||
          position.x + size.x > byteWorld.width ||
          position.y + size.y > byteWorld.height;
      if (hitSideOrBottomEdge) {
        explode();
        return;
      }
      final bool hitTopSkyEdge = position.y - size.y < 0;
      if (hitTopSkyEdge) {
        if (drilling) {
          explode();
          return;
        }
        if (!_touchesSolidTerrain(byteWorld)) {
          // Arcing through open sky near top of map â€” let gravity bring it down.
          return;
        }
      }
      if (!drilling && _touchesSolidTerrain(byteWorld)) {
        _startDrilling();
        _carveTunnelStep();
        _carveAccum = 0.0;
      }
    }
  }

  @override
  frame(double duration, int frameStep, [Vec2? gravity]) {
    _age += duration;
    if (_hasHitTerrain && networkType != NetworkType.REMOTE && !remove) {
      _drillElapsed += duration;
      if (_drillElapsed >= MAX_DRILL_TIME) {
        explode();
        return;
      }
    }
    if (drilling) {
      gravityAffect = 0.0;
      angle = drillAngle;
      velocity = Vec2(cos(drillAngle) * DRILL_SPEED, sin(drillAngle) * DRILL_SPEED);
      if (networkType != NetworkType.REMOTE && !remove) {
        _carveAccum += duration;
        if (_carveAccum >= CARVE_INTERVAL) {
          _carveAccum = 0.0;
          _carveTunnelStep();
        }
        if (world.byteWorld.byteWorldReady() &&
            !_touchesSolidTerrain(world.byteWorld) &&
            !_hasSolidAhead(world.byteWorld)) {
          _stopDrilling();
        }
      }
    } else if (velocity.x * velocity.x + velocity.y * velocity.y > 25.0) {
      angle = atan2(velocity.y, velocity.x);
    }
    super.frame(duration, frameStep, drilling ? null : gravity);
  }

  @override
  explode() {
    if (_exploded) return;
    _exploded = true;
    if (owner != null) {
      world.explosionAtSprite(
        sprite: this,
        velocity: velocity.multiply(0.25),
        addParticles: true,
        damage: damage,
        radius: radius,
        damageDoer: owner!,
        mod: Mod.MOLE,
      );
    }
    this.remove = true;
  }

  @override
  draw(CanvasRenderingContext2D context, bool debug) {
    final Vec2 c = centerPoint();
    context.save();
    context.translate(c.x, c.y);
    context.rotate(angle);
    if (isFacingLeft) {
      context.scale(1.0, -1.0);
    }

    // 1. Flying dirt clods & spark spray when actively drilling!
    if (drilling) {
      context.fillStyle = "#8c5a32".toJS;
      for (int i = 0; i < 4; i++) {
        final double phase = (_age * 16.0 + i * 0.25) % 1.0;
        final double side = i.isEven ? -1.0 : 1.0;
        final double dx = 6.0 - phase * 22.0;
        final double dy = side * (5.0 + phase * 8.0);
        context.beginPath();
        context.arc(dx, dy, 2.4 * (1.0 - phase * 0.5), 0, pi * 2.0);
        context.fill();
      }
    }

    // 2. Headlamp light cone in front of hard-hat!
    context.save();
    final CanvasGradient beam = context.createLinearGradient(2.0, -9.0, 26.0, -9.0);
    beam.addColorStop(0.0, "rgba(255, 248, 150, 0.55)");
    beam.addColorStop(1.0, "rgba(255, 248, 150, 0.0)");
    context.fillStyle = beam;
    context.beginPath();
    context.moveTo(2.0, -8.5);
    context.lineTo(26.0, -15.0);
    context.lineTo(26.0, -2.0);
    context.closePath();
    context.fill();
    context.restore();

    // 3. Chubby velvet mole body + pink digging paw.
    context.fillStyle = "#5c4a46".toJS;
    context.strokeStyle = "#18161a".toJS;
    context.lineWidth = 1.8;
    context.beginPath();
    context.ellipse(-5.0, 1.0, 9.2, 6.8, 0, 0, pi * 2.0);
    context.fill();
    context.stroke();

    context.fillStyle = "#f2b0a2".toJS;
    context.beginPath();
    context.ellipse(-2.0, 6.8, 3.6, 2.2, 0.2, 0, pi * 2.0);
    context.fill();
    context.stroke();

    // 4. Yellow miner hard-hat + glowing headlamp + cyan visor!
    context.fillStyle = "#ffd633".toJS;
    context.beginPath();
    context.arc(-3.5, -3.5, 6.5, pi, pi * 2.0);
    context.closePath();
    context.fill();
    context.stroke();
    context.fillRect(-10.5, -4.5, 14.0, 2.2);
    context.strokeRect(-10.5, -4.5, 14.0, 2.2);

    context.fillStyle = "#fff9b3".toJS;
    context.beginPath();
    context.arc(2.5, -6.5, 2.0, 0, pi * 2.0);
    context.fill();
    context.stroke();

    context.fillStyle = "#47e3ff".toJS;
    context.beginPath();
    context.roundRect(-2.5, -1.8, 6.0, 3.4, 1.2.toJS);
    context.fill();
    context.stroke();

    // 5. Brass collar + spinning spiral steel drill cone!
    context.fillStyle = "#e8982a".toJS;
    context.fillRect(3.2, -5.8, 2.6, 11.6);
    context.strokeRect(3.2, -5.8, 2.6, 11.6);

    final CanvasGradient steel = context.createLinearGradient(5.8, -6.0, 5.8, 6.0);
    steel.addColorStop(0.0, "#f2f7ff");
    steel.addColorStop(0.5, "#98a8bc");
    steel.addColorStop(1.0, "#515f70");
    context.fillStyle = steel;
    context.beginPath();
    context.moveTo(5.8, -5.8);
    context.lineTo(17.5, 0.0);
    context.lineTo(5.8, 5.8);
    context.closePath();
    context.fill();
    context.stroke();

    // Animated spinning spiral flutes on the drill bit!
    final double spinOffset = (_age * (drilling ? 38.0 : 18.0)) % 4.0;
    context.save();
    context.beginPath();
    context.moveTo(5.8, -5.5);
    context.lineTo(17.2, 0.0);
    context.lineTo(5.8, 5.5);
    context.closePath();
    context.clip();
    context.strokeStyle = "#1d2430".toJS;
    context.lineWidth = 1.3;
    for (double x = 5.0 + spinOffset; x < 17.0; x += 4.0) {
      context.beginPath();
      context.moveTo(x - 1.5, -6.5);
      context.lineTo(x + 1.5, 6.5);
      context.stroke();
    }
    context.restore();

    context.restore();

    if (debug) {
      super.draw(context, true);
    }
  }

  @override
  int extraSendFlags() {
    return drilling ? Sprite.FLAG_NO_GRAVITY : 0;
  }

  @override
  ExtraSpriteData addExtraNetworkData() {
    final ExtraSpriteData data = super.addExtraNetworkData();
    data.extraBool.add(drilling);
    data.extraInt.add((drillAngle * 1000.0).round());
    return data;
  }

  @override
  void parseExtraNetworkData(ExtraSpriteData data) {
    super.parseExtraNetworkData(data);
    if (data.extraBool.length > 2) {
      drilling = data.extraBool[2];
    }
    if (data.extraInt.length > 3) {
      drillAngle = data.extraInt[3] / 1000.0;
    }
    if (drilling) {
      gravityAffect = 0.0;
      angle = drillAngle;
    }
  }

  @override
  SpriteConstructor remoteRepresentation() {
    return SpriteConstructor.MOLE_DRILL;
  }
}

