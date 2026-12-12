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
// ANVIL PORTAL (ARCANE BEACON -> SKY RIFT PORTAL -> RAINING IRON ANVILS)
// ============================================================================

/// Arcane beacon tossed straight up into the sky; it slows to a halt mid-air
/// (or just below a ceiling), crackles with lightning for [CHARGE_SECONDS],
/// and then slowly opens an [AnvilPortalSprite].
class AnvilPortalBeacon extends WorldDamageProjectile {
  static const double LAUNCH_SPEED = 370.0;
  static const double CHARGE_SECONDS = 0.55;

  double _age = 0.0;
  double _chargeAge = 0.0;
  bool _charging = false;
  bool _opened = false;
  final List<Vec2> _trail = [];

  AnvilPortalBeacon(
      WormWorld world, double x, double y, int imageId, ImageIndex imageIndex)
      : super(world, x, y, imageId, imageIndex) {
    this.spriteType = SpriteType.CUSTOM;
    this.size = Vec2(14.0, 14.0);
    this.mod = Mod.ANVIL_PORTAL;
    this.gravityAffect = 0.85;
    this.bounche = 0.0;
    this.health = 10;
    this.radius = 0.0;
    this.showCounter = false;
    this.invisibleOutsideCanvas = false;
    this.explodeAfter = 3.0;
  }

  AnvilPortalBeacon.createWithOwner(
      WormWorld world, LocalPlayerSprite owner, MovingSprite positionBase)
      : super(world, 0.0, 0.0, world.imageIndex().getImageIdByName("cake.png"),
            world.imageIndex()) {
    this.world = world;
    this.owner = owner;
    this.damage = 0;
    this.mod = Mod.ANVIL_PORTAL;
    this.spriteType = SpriteType.CUSTOM;
    this.size = Vec2(14.0, 14.0);
    this.gravityAffect = 0.85;
    this.bounche = 0.0;
    this.health = 10;
    this.radius = 0.0;
    this.showCounter = false;
    this.invisibleOutsideCanvas = false;
    this.explodeAfter = 3.0;

    final Vec2 ownerCenter = owner.centerPoint();
    this.setCenter(Vec2(
      ownerCenter.x,
      ownerCenter.y - owner.size.y * 0.5 - 8.0,
    ));
    this.velocity = Vec2(0.0, -LAUNCH_SPEED);
  }

  void _startCharging({double yOffset = 0.0}) {
    if (_charging || _opened) return;
    _charging = true;
    _chargeAge = 0.0;
    position.y += yOffset;
    velocity = Vec2.ZERO;
    gravityAffect = 0.0;
    flags |= Sprite.FLAG_NO_GRAVITY;
    world.playSoundAtSprite(this, Sound.FIZZ, multiPlay: true);
  }

  @override
  handleWorldCollide(ByteWorld byteWorld, int direction) {
    if (networkType != NetworkType.REMOTE && !_charging && !_opened) {
      // Stop right below any ceiling we hit and begin lightning charge.
      _startCharging(yOffset: 12.0);
    }
  }

  @override
  collide(MovingSprite? other, ByteWorld? byteWorld, int? direction) {
    if (networkType == NetworkType.REMOTE || remove || _opened || _charging) {
      return;
    }
    if (other is LocalPlayerSprite &&
        owner != null &&
        other.networkId != owner!.networkId &&
        other.inGame()) {
      _startCharging();
      return;
    }
    if (byteWorld != null && direction != null) {
      handleWorldCollide(byteWorld, direction);
    }
  }

  @override
  frame(double duration, int frameStep, [Vec2? gravity]) {
    _age += duration;
    if (_charging) {
      _chargeAge += duration;
      velocity = Vec2.ZERO;
      if (networkType != NetworkType.REMOTE &&
          !_opened &&
          _chargeAge >= CHARGE_SECONDS) {
        explode();
        return;
      }
      super.frame(duration, frameStep, null);
      return;
    }

    _trail.add(centerPoint());
    if (_trail.length > 10) {
      _trail.removeAt(0);
    }
    if (networkType != NetworkType.REMOTE &&
        !_opened &&
        (velocity.y >= 0.0 || centerPoint().y <= 34.0)) {
      _startCharging();
    }
    super.frame(duration, frameStep, gravity);
  }

  @override
  explode() {
    if (_opened) return;
    _opened = true;
    if (owner != null) {
      final Vec2 target = centerPoint();
      final double worldW =
          world.byteWorld.width > 0 ? world.byteWorld.width.toDouble() : 800.0;
      final double portalX = target.x.clamp(78.0, max(78.0, worldW - 78.0));
      final double portalY = max(34.0, target.y);
      final AnvilPortalSprite portal =
          AnvilPortalSprite.createWithOwner(world, owner!, portalX, portalY);
      world.addSprite(portal);
      world.playSoundAtPosition(Vec2(portalX, portalY), Sound.PORTAL_OPEN,
          multiPlay: true);
    }
    this.remove = true;
  }

  @override
  int extraSendFlags() => _charging ? Sprite.FLAG_NO_GRAVITY : 0;

  @override
  ExtraSpriteData addExtraNetworkData() {
    final ExtraSpriteData data = super.addExtraNetworkData();
    data.extraBool.add(_charging);
    return data;
  }

  @override
  void parseExtraNetworkData(ExtraSpriteData data) {
    super.parseExtraNetworkData(data);
    if (data.extraBool.length > 2) {
      _charging = data.extraBool[2];
      if (_charging) {
        velocity = Vec2.ZERO;
        gravityAffect = 0.0;
      }
    }
  }

  @override
  draw(CanvasRenderingContext2D context, bool debug) {
    if (_trail.length >= 2) {
      context.save();
      context.lineCap = "round";
      for (int i = 0; i < _trail.length - 1; i++) {
        final double frac = (i + 1) / _trail.length;
        context.strokeStyle =
            "rgba(192, 132, 252, ${(frac * 0.65).toStringAsFixed(2)})".toJS;
        context.lineWidth = 1.5 + frac * 4.0;
        context.beginPath();
        context.moveTo(_trail[i].x, _trail[i].y);
        context.lineTo(_trail[i + 1].x, _trail[i + 1].y);
        context.stroke();
      }
      context.restore();
    }

    final Vec2 c = centerPoint();
    context.save();
    context.translate(c.x, c.y);
    context.rotate(_age * 10.0);

    final CanvasGradient glow =
        context.createRadialGradient(0, 0, 1.0, 0, 0, 11.0);
    glow.addColorStop(0.0, "#f5f3ff");
    glow.addColorStop(0.45, "#a855f7");
    glow.addColorStop(1.0, "rgba(56, 189, 248, 0.0)");
    context.fillStyle = glow;
    context.beginPath();
    context.arc(0, 0, 11.0, 0, pi * 2.0);
    context.fill();

    // Spinning diamond rune core.
    context.fillStyle = "#38bdf8".toJS;
    context.strokeStyle = "#ffffff".toJS;
    context.lineWidth = 1.5;
    context.beginPath();
    context.moveTo(0, -6.5);
    context.lineTo(5.5, 0);
    context.lineTo(0, 6.5);
    context.lineTo(-5.5, 0);
    context.closePath();
    context.fill();
    context.stroke();

    // Crackling lightning bolts while hovering & charging before portal opens.
    if (_charging) {
      context.rotate(-_age * 10.0);
      final double chargeProg = (_chargeAge / CHARGE_SECONDS).clamp(0.0, 1.0);
      final int bolts = 5;
      for (int i = 0; i < bolts; i++) {
        final double baseAngle =
            (i * pi * 2.0 / bolts) + sin(_age * 37.0 + i * 1.9) * 0.45;
        final double len = 18.0 + 22.0 * chargeProg;
        final double midX = cos(baseAngle + 0.25) * (len * 0.5);
        final double midY = sin(baseAngle + 0.25) * (len * 0.5);
        final double endX = cos(baseAngle - 0.15) * len;
        final double endY = sin(baseAngle - 0.15) * len;
        context.strokeStyle = (i.isEven ? "#7dd3fc" : "#e879f9").toJS;
        context.lineWidth = 2.0;
        context.beginPath();
        context.moveTo(0.0, 0.0);
        context.lineTo(midX, midY);
        context.lineTo(endX, endY);
        context.stroke();
      }
    }

    context.restore();
  }

  @override
  SpriteConstructor remoteRepresentation() {
    return SpriteConstructor.ANVIL_BEACON;
  }
}

/// Swirling sky rift that rains down [ANVIL_COUNT] heavy cartoon iron anvils.
class AnvilPortalSprite extends MovingSprite {
  static const int ANVIL_COUNT = 7;
  static const double OPEN_DURATION = 0.80;
  static const double TOTAL_DURATION = 3.65;
  static const double DROP_START_TIME = 0.85;
  static const double DROP_END_TIME = 3.00;
  static const double PORTAL_SCALE = 1.30;
  static const double PORTAL_SPREAD = 64.0 * PORTAL_SCALE;
  static const double PORTAL_WIDTH = 120.0 * PORTAL_SCALE;
  static const double PORTAL_HEIGHT = 36.0 * PORTAL_SCALE;

  WormWorld world;
  LocalPlayerSprite? owner;
  double _age = 0.0;
  int _anvilsSpawned = 0;
  late final int _easterEggIndex =
      WorldDamageProjectile.random.nextInt(ANVIL_COUNT - 1);
  late final FallingPropKind _easterEggKind =
      WorldDamageProjectile.random.nextBool()
          ? FallingPropKind.TIRE
          : FallingPropKind.PIANO;

  AnvilPortalSprite(this.world, double x, double y)
      : super(Vec2(x - PORTAL_WIDTH * 0.5, y - PORTAL_HEIGHT * 0.5),
            Vec2(PORTAL_WIDTH, PORTAL_HEIGHT), SpriteType.CUSTOM) {
    this.collision = false;
    this.gravityAffect = 0.0;
    this.flags |= Sprite.FLAG_NO_GRAVITY;
    this.invisibleOutsideCanvas = false;
    this.fullFramesOverNetwork = 2;
  }

  AnvilPortalSprite.createWithOwner(
      this.world, LocalPlayerSprite this.owner, double centerX, double centerY)
      : super(Vec2(centerX - PORTAL_WIDTH * 0.5, centerY - PORTAL_HEIGHT * 0.5),
            Vec2(PORTAL_WIDTH, PORTAL_HEIGHT), SpriteType.CUSTOM) {
    this.collision = false;
    this.gravityAffect = 0.0;
    this.flags |= Sprite.FLAG_NO_GRAVITY;
    this.invisibleOutsideCanvas = false;
    this.fullFramesOverNetwork = 2;
  }

  @override
  frame(double duration, int frameStep, [Vec2? gravity]) {
    _age += duration;
    velocity = Vec2.ZERO;

    if (networkType != NetworkType.REMOTE && owner != null) {
      while (_anvilsSpawned < ANVIL_COUNT) {
        final double frac =
            ANVIL_COUNT > 1 ? _anvilsSpawned / (ANVIL_COUNT - 1) : 0.5;
        final double spawnAt =
            DROP_START_TIME + frac * (DROP_END_TIME - DROP_START_TIME);
        if (_age < spawnAt) break;
        _spawnAnvil(_anvilsSpawned);
        _anvilsSpawned++;
      }
      if (_age >= TOTAL_DURATION && !remove) {
        remove = true;
        return;
      }
    }
    super.frame(duration, frameStep, null);
  }

  void _spawnAnvil(int index) {
    if (owner == null) return;
    final Vec2 c = centerPoint();
    final Random rng = WorldDamageProjectile.random;
    final bool isFinalTnt = index == ANVIL_COUNT - 1;
    // Center the final TNT near the middle of the portal; sweep the anvils.
    final double sweep = isFinalTnt
        ? 0.0
        : ((index % 3) - 1) * 0.72 + (rng.nextDouble() - 0.5) * 0.55;
    final double spawnX = c.x + sweep * PORTAL_SPREAD;
    final double spawnY = c.y + 4.0;

    if (isFinalTnt) {
      final PortalTntProjectile tnt =
          PortalTntProjectile.createFromPortal(world, owner!, spawnX, spawnY);
      world.addSprite(tnt);
      world.playSoundAtPosition(Vec2(spawnX, spawnY), Sound.FIZZ,
          multiPlay: true);
    } else {
      final FallingPropKind kind =
          index == _easterEggIndex ? _easterEggKind : FallingPropKind.ANVIL;
      final AnvilProjectile anvil = AnvilProjectile.createFromPortal(
          world, owner!, spawnX, spawnY,
          kind: kind);
      world.addSprite(anvil);
      world.playSoundAtPosition(Vec2(spawnX, spawnY), Sound.SWOSH,
          multiPlay: true);
    }
  }

  @override
  draw(CanvasRenderingContext2D context, bool debug) {
    final Vec2 c = centerPoint();
    final double openScale = (_age / OPEN_DURATION).clamp(0.0, 1.0);
    final double closeScale = _age > TOTAL_DURATION - 0.45
        ? ((TOTAL_DURATION - _age) / 0.45).clamp(0.0, 1.0)
        : 1.0;
    final double scale = openScale * closeScale;
    if (scale <= 0.01) return;

    context.save();
    context.translate(c.x, c.y);
    context.scale(scale * PORTAL_SCALE, scale * PORTAL_SCALE);

    // Outer arcane glow.
    final CanvasGradient outerGlow =
        context.createRadialGradient(0, 0, 8.0, 0, 0, 74.0);
    outerGlow.addColorStop(0.0, "rgba(168, 85, 247, 0.85)");
    outerGlow.addColorStop(0.55, "rgba(56, 189, 248, 0.35)");
    outerGlow.addColorStop(1.0, "rgba(15, 23, 42, 0.0)");
    context.fillStyle = outerGlow;
    context.beginPath();
    context.ellipse(0, 0, 74.0, 26.0, 0, 0, pi * 2.0);
    context.fill();

    // Dark dimensional void core.
    context.fillStyle = "#090514".toJS;
    context.strokeStyle = "#e879f9".toJS;
    context.lineWidth = 2.6;
    context.beginPath();
    context.ellipse(0, 0, 58.0, 17.0, 0, 0, pi * 2.0);
    context.fill();
    context.stroke();

    // Swirling inner cyan/violet energy rings.
    final double spin = _age * 4.5;
    for (int i = 0; i < 3; i++) {
      final double rx = 46.0 - i * 11.0;
      final double ry = 13.0 - i * 3.0;
      final double a0 = spin + i * 2.1;
      context.strokeStyle =
          (i.isEven ? "#38bdf8" : "#c084fc").toJS;
      context.lineWidth = 2.0;
      context.beginPath();
      context.ellipse(0, 0, rx, ry, 0, a0, a0 + pi * 1.15);
      context.stroke();
    }

    // Orbiting bright sparks around the rift rim.
    for (int i = 0; i < 6; i++) {
      final double a = spin * 1.4 + i * (pi / 3.0);
      final double sx = cos(a) * 56.0;
      final double sy = sin(a) * 16.0;
      context.fillStyle = (i.isEven ? "#f0abfc" : "#7dd3fc").toJS;
      context.beginPath();
      context.arc(sx, sy, 2.2, 0, pi * 2.0);
      context.fill();
    }

    context.restore();
  }

  @override
  int extraSendFlags() => Sprite.FLAG_NO_GRAVITY;

  @override
  SpriteConstructor remoteRepresentation() {
    return SpriteConstructor.ANVIL_PORTAL;
  }
}

/// Visual/physics variant for props dropped from [AnvilPortalSprite].
enum FallingPropKind { ANVIL, TIRE, PIANO }

/// Heavy cartoon iron anvil (or random Tire / Piano easter egg) dropped from
/// an [AnvilPortalSprite].
class AnvilProjectile extends WorldDamageProjectile {
  static const int ANVIL_DAMAGE = 42;
  static const double LIFETIME_SECONDS = 6.5;

  FallingPropKind _kind = FallingPropKind.ANVIL;
  bool _removed = false;
  double _bounceCooldown = 0.0;
  double _playerHitCooldown = 0.0;
  double _angularVel = 0.0;

  AnvilProjectile(
      WormWorld world, double x, double y, int imageId, ImageIndex imageIndex)
      : super(world, x, y, imageId, imageIndex) {
    this.spriteType = SpriteType.CUSTOM;
    this.mod = Mod.ANVIL_PORTAL;
    this.radius = 0.0;
    this.gravityAffect = 1.45;
    this.removeOnCollision = false;
    this.showCounter = false;
    this.invisibleOutsideCanvas = false;
    this.explodeAfter = LIFETIME_SECONDS;
    _applyKindStats(FallingPropKind.ANVIL);
  }

  AnvilProjectile.createFromPortal(
      WormWorld world, LocalPlayerSprite owner, double centerX, double centerY,
      {FallingPropKind kind = FallingPropKind.ANVIL})
      : super(world, 0.0, 0.0, world.imageIndex().getImageIdByName("cake.png"),
            world.imageIndex()) {
    this.world = world;
    this.owner = owner;
    this.spriteType = SpriteType.CUSTOM;
    this.mod = Mod.ANVIL_PORTAL;
    this.radius = 0.0;
    this.gravityAffect = 1.45;
    this.removeOnCollision = false;
    this.showCounter = false;
    this.invisibleOutsideCanvas = false;
    this.explodeAfter = LIFETIME_SECONDS;
    _applyKindStats(kind);

    setCenter(Vec2(centerX, centerY));
    final Random rng = WorldDamageProjectile.random;
    this.angle = (rng.nextDouble() - 0.5) * 0.35;
    this._angularVel = (rng.nextDouble() - 0.5) * 2.4;
    this.velocity = Vec2(
      (rng.nextDouble() - 0.5) * 260.0,
      190.0 + rng.nextDouble() * 110.0,
    );
  }

  void _applyKindStats(FallingPropKind kind) {
    _kind = kind;
    switch (kind) {
      case FallingPropKind.ANVIL:
        this.size = Vec2(28.0, 20.0);
        this.damage = ANVIL_DAMAGE;
        this.bounche = 0.42;
      case FallingPropKind.TIRE:
        this.size = Vec2(24.0, 24.0);
        this.damage = 28;
        this.bounche = 0.82;
      case FallingPropKind.PIANO:
        this.size = Vec2(34.0, 26.0);
        this.damage = 52;
        this.bounche = 0.25;
    }
  }

  @override
  frame(double duration, int frameStep, [Vec2? gravity]) {
    if (_bounceCooldown > 0.0) {
      _bounceCooldown = max(0.0, _bounceCooldown - duration);
    }
    if (_playerHitCooldown > 0.0) {
      _playerHitCooldown = max(0.0, _playerHitCooldown - duration);
    }
    if (velocity.y.abs() > 18.0 || velocity.x.abs() > 18.0) {
      angle += _angularVel * duration;
      _angularVel *= max(0.0, 1.0 - duration * 2.4);
    } else {
      _angularVel = 0.0;
    }
    super.frame(duration, frameStep, gravity);
  }

  @override
  handleWorldCollide(ByteWorld byteWorld, int direction) {
    super.handleWorldCollide(byteWorld, direction);
    if (networkType == NetworkType.REMOTE || _removed || _bounceCooldown > 0.0) {
      return;
    }
    _bounceCooldown = 0.16;
    if (velocity.y.abs() > 45.0 || velocity.x.abs() > 45.0) {
      final Random rng = WorldDamageProjectile.random;
      _angularVel = velocity.x * 0.045 + (rng.nextDouble() - 0.5) * 7.5;
      world.playSoundAtSprite(this, Sound.THUD, multiPlay: true);
      world.addSprite(AnvilImpactEffect(centerPoint()));
    }
  }

  @override
  collide(MovingSprite? other, ByteWorld? byteWorld, int? direction) {
    if (networkType == NetworkType.REMOTE || remove || _removed) {
      return;
    }
    if (other is AnvilPortalSprite ||
        other is AnvilPortalBeacon ||
        (other is AnvilProjectile &&
            other.owner?.networkId == owner?.networkId)) {
      return;
    }
    if (other != null &&
        owner != null &&
        _playerHitCooldown <= 0.0 &&
        shouldDamageTarget(other) &&
        other.takesDamage(mod)) {
      _playerHitCooldown = 0.25;
      other.takeDamage(damage, owner!, mod);
      other.velocity.y += 180.0;
      world.playSoundAtSprite(this, Sound.THUD, multiPlay: true);
      world.addSprite(AnvilImpactEffect(centerPoint()));
      velocity.y = -velocity.y.abs() * 0.35;
      return;
    }
    if (byteWorld != null && direction != null) {
      handleWorldCollide(byteWorld, direction);
    }
  }

  @override
  void onRemove() {}

  @override
  explode() {
    if (_removed) return;
    _removed = true;
    this.remove = true;
  }

  @override
  draw(CanvasRenderingContext2D context, bool debug) {
    final Vec2 c = centerPoint();
    context.save();
    context.translate(c.x, c.y);

    // Subtle vertical speed lines trailing above the plummeting anvil.
    if (velocity.y > 120.0) {
      context.strokeStyle = "rgba(226, 232, 240, 0.45)".toJS;
      context.lineWidth = 1.4;
      for (final double lx in <double>[-9.0, 0.0, 9.0]) {
        context.beginPath();
        context.moveTo(lx, -12.0);
        context.lineTo(lx, -26.0);
        context.stroke();
      }
    }

    context.rotate(angle);

    switch (_kind) {
      case FallingPropKind.ANVIL:
        _drawAnvilBody(context);
      case FallingPropKind.TIRE:
        _drawTireBody(context);
      case FallingPropKind.PIANO:
        _drawPianoBody(context);
    }

    context.restore();
  }

  void _drawAnvilBody(CanvasRenderingContext2D context) {
    // Classic heavy cartoon iron anvil silhouette.
    context.fillStyle = "#334155".toJS;
    context.strokeStyle = "#0f172a".toJS;
    context.lineWidth = 2.0;
    context.lineJoin = "round";
    context.beginPath();
    // Left pointed horn -> flat top face -> right heel -> waist -> wide foot.
    context.moveTo(-15.0, -5.0);
    context.lineTo(-7.0, -8.5);
    context.lineTo(12.0, -8.5);
    context.lineTo(12.0, -3.5);
    context.quadraticCurveTo(6.5, -2.5, 6.5, 3.5);
    context.lineTo(12.5, 6.5);
    context.lineTo(12.5, 9.5);
    context.lineTo(-11.5, 9.5);
    context.lineTo(-11.5, 6.5);
    context.lineTo(-6.0, 3.5);
    context.quadraticCurveTo(-5.5, -2.0, -15.0, -5.0);
    context.closePath();
    context.fill();
    context.stroke();

    // Metallic bevel highlight along the top face and horn.
    context.strokeStyle = "#cbd5e1".toJS;
    context.lineWidth = 1.6;
    context.beginPath();
    context.moveTo(-12.5, -5.4);
    context.lineTo(-6.8, -7.2);
    context.lineTo(10.5, -7.2);
    context.stroke();
  }

  void _drawTireBody(CanvasRenderingContext2D context) {
    // Bouncy black rubber tire with metallic hubcap.
    context.fillStyle = "#1e293b".toJS;
    context.strokeStyle = "#020617".toJS;
    context.lineWidth = 2.0;
    context.beginPath();
    context.arc(0.0, 0.0, 11.5, 0.0, pi * 2.0);
    context.fill();
    context.stroke();

    // Subtle tread highlight arc.
    context.strokeStyle = "#475569".toJS;
    context.lineWidth = 1.6;
    context.beginPath();
    context.arc(0.0, 0.0, 9.0, -2.2, -0.6);
    context.stroke();

    // Silver rim & spokes.
    context.fillStyle = "#cbd5e1".toJS;
    context.strokeStyle = "#0f172a".toJS;
    context.lineWidth = 1.2;
    context.beginPath();
    context.arc(0.0, 0.0, 5.5, 0.0, pi * 2.0);
    context.fill();
    context.stroke();

    context.fillStyle = "#334155".toJS;
    context.beginPath();
    context.arc(0.0, 0.0, 1.8, 0.0, pi * 2.0);
    context.fill();
  }

  void _drawPianoBody(CanvasRenderingContext2D context) {
    // Classic Looney Tunes upright/grand piano silhouette.
    context.fillStyle = "#0f172a".toJS;
    context.strokeStyle = "#020617".toJS;
    context.lineWidth = 1.8;
    context.lineJoin = "round";
    context.beginPath();
    context.moveTo(-16.0, -11.0);
    context.lineTo(12.0, -11.0);
    context.lineTo(15.0, -1.0);
    context.lineTo(15.0, 7.0);
    context.lineTo(12.0, 7.0);
    context.lineTo(12.0, 12.0);
    context.lineTo(9.0, 12.0);
    context.lineTo(9.0, 7.0);
    context.lineTo(-10.0, 7.0);
    context.lineTo(-10.0, 12.0);
    context.lineTo(-13.0, 12.0);
    context.lineTo(-13.0, 7.0);
    context.lineTo(-16.0, 7.0);
    context.closePath();
    context.fill();
    context.stroke();

    // White keyboard strip + black sharps.
    context.fillStyle = "#f8fafc".toJS;
    context.fillRect(-13.0, 0.0, 26.0, 5.0);
    context.fillStyle = "#020617".toJS;
    for (int i = -2; i <= 2; i++) {
      context.fillRect(i * 4.8 - 1.0, 0.0, 2.0, 3.0);
    }

    // Glossy top lid highlight.
    context.strokeStyle = "#64748b".toJS;
    context.lineWidth = 1.4;
    context.beginPath();
    context.moveTo(-14.0, -9.0);
    context.lineTo(10.0, -9.0);
    context.stroke();
  }

  @override
  ExtraSpriteData addExtraNetworkData() {
    final ExtraSpriteData data = super.addExtraNetworkData();
    data.extraInt.add(_kind.index);
    return data;
  }

  @override
  void parseExtraNetworkData(ExtraSpriteData data) {
    super.parseExtraNetworkData(data);
    if (data.extraInt.length > 3) {
      final int idx = data.extraInt[3].clamp(0, FallingPropKind.values.length - 1);
      _applyKindStats(FallingPropKind.values[idx]);
    }
  }

  @override
  SpriteConstructor remoteRepresentation() {
    return SpriteConstructor.ANVIL_PROJECTILE;
  }
}

/// Metallic spark burst and shockwave ring spawned when an [AnvilProjectile] lands.
class AnvilImpactEffect extends MovingSprite {
  static const double DURATION = 0.45;
  double _age = 0.0;
  final List<List<double>> _sparks = [];

  AnvilImpactEffect(Vec2 center)
      : super(Vec2.copy(center), Vec2(1.0, 1.0), SpriteType.CUSTOM) {
    this.networkType = NetworkType.LOCAL_ONLY;
    this.collision = false;
    this.invisibleOutsideCanvas = false;

    final Random rng = WorldDamageProjectile.random;
    for (int i = 0; i < 10; i++) {
      final double a = -pi + (pi * i / 9.0) + (rng.nextDouble() - 0.5) * 0.25;
      final double spd = 90.0 + rng.nextDouble() * 140.0;
      _sparks.add([
        center.x,
        center.y,
        cos(a) * spd,
        sin(a) * spd - 30.0,
        2.0 + rng.nextDouble() * 2.2,
      ]);
    }
  }

  @override
  frame(double dt, int frameStep, [Vec2? gravity]) {
    _age += dt;
    final double gravY = gravity != null ? gravity.y : 300.0;
    for (final List<double> s in _sparks) {
      s[0] += s[2] * dt;
      s[1] += s[3] * dt;
      s[2] *= max(0.0, 1.0 - dt * 2.2);
      s[3] += gravY * dt;
    }
    if (_age >= DURATION) {
      remove = true;
    }
  }

  @override
  draw(CanvasRenderingContext2D context, bool debug) {
    if (_age >= DURATION) return;
    final Vec2 c = centerPoint();
    final double t = (_age / DURATION).clamp(0.0, 1.0);
    context.save();
    context.globalAlpha = 1.0 - t;

    // Expanding shockwave ring.
    context.strokeStyle = "#facc15".toJS;
    context.lineWidth = 3.0 * (1.0 - t) + 0.8;
    context.beginPath();
    context.ellipse(c.x, c.y, 8.0 + t * 34.0, 3.5 + t * 13.0, 0, 0, pi * 2.0);
    context.stroke();

    // Flying orange-gold metallic sparks.
    for (final List<double> s in _sparks) {
      context.fillStyle = "#fde047".toJS;
      context.beginPath();
      context.arc(s[0], s[1], s[4] * (1.0 - t * 0.4), 0, pi * 2.0);
      context.fill();
    }

    context.restore();
  }
}

/// Finale red TNT crate with a burning fuse dropped as the last projectile
/// from [AnvilPortalSprite] to blast players away after the anvils bounce.
class PortalTntProjectile extends WorldDamageProjectile {
  static const int TNT_DAMAGE = 48;
  static const double TNT_RADIUS = 82.0;
  static const double FUSE_SECONDS = 1.60;

  bool _exploded = false;
  double _age = 0.0;

  PortalTntProjectile(
      WormWorld world, double x, double y, int imageId, ImageIndex imageIndex)
      : super(world, x, y, imageId, imageIndex) {
    this.spriteType = SpriteType.CUSTOM;
    this.size = Vec2(24.0, 24.0);
    this.mod = Mod.ANVIL_PORTAL;
    this.damage = TNT_DAMAGE;
    this.radius = TNT_RADIUS;
    this.gravityAffect = 1.15;
    this.bounche = 0.24;
    this.removeOnCollision = false;
    this.showCounter = false;
    this.invisibleOutsideCanvas = false;
    this.explodeAfter = FUSE_SECONDS;
  }

  PortalTntProjectile.createFromPortal(
      WormWorld world, LocalPlayerSprite owner, double centerX, double centerY)
      : super(world, 0.0, 0.0, world.imageIndex().getImageIdByName("cake.png"),
            world.imageIndex()) {
    this.world = world;
    this.owner = owner;
    this.spriteType = SpriteType.CUSTOM;
    this.size = Vec2(24.0, 24.0);
    this.mod = Mod.ANVIL_PORTAL;
    this.damage = TNT_DAMAGE;
    this.radius = TNT_RADIUS;
    this.gravityAffect = 1.15;
    this.bounche = 0.24;
    this.removeOnCollision = false;
    this.showCounter = false;
    this.invisibleOutsideCanvas = false;
    this.explodeAfter = FUSE_SECONDS;

    setCenter(Vec2(centerX, centerY));
    final Random rng = WorldDamageProjectile.random;
    this.velocity = Vec2(
      0.0,
      195.0 + rng.nextDouble() * 45.0,
    );
  }

  @override
  frame(double duration, int frameStep, [Vec2? gravity]) {
    _age += duration;
    super.frame(duration, frameStep, gravity);
  }

  @override
  collide(MovingSprite? other, ByteWorld? byteWorld, int? direction) {
    if (networkType == NetworkType.REMOTE || remove || _exploded) {
      return;
    }
    if (other is AnvilPortalSprite ||
        other is AnvilPortalBeacon ||
        other is AnvilProjectile) {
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
        velocity: Vec2(velocity.x * 0.35, -240.0),
        addParticles: true,
        damage: damage,
        radius: radius,
        damageDoer: owner!,
        mod: Mod.ANVIL_PORTAL,
      );
      world.playSoundAtSprite(this, Sound.EXPLOSION, multiPlay: true);

      // Blast nearby settled anvils flying outward & upward!
      final Vec2 tntCenter = centerPoint();
      final double blastRange = TNT_RADIUS * 2.0;
      for (final int id in world.spriteIndex.spriteIds()) {
        final Sprite? sprite = world.spriteIndex[id];
        if (sprite is AnvilProjectile && !sprite.remove) {
          final Vec2 delta = sprite.centerPoint().subtract(tntCenter);
          final double dist = delta.sum();
          if (dist <= blastRange) {
            final double strength = 1.0 - (dist / blastRange) * 0.45;
            final double dirX = dist > 1.0 ? delta.x / dist : 0.0;
            sprite.velocity.x += dirX * 520.0 * strength;
            sprite.velocity.y = -410.0 * strength - 140.0;
            sprite._angularVel = (dirX != 0.0 ? dirX : 1.0) * 14.0 * strength;
            sprite.explodeAfter = max(sprite.explodeAfter ?? 0.0, 2.5);
          }
        }
      }
    }
    this.remove = true;
  }

  @override
  draw(CanvasRenderingContext2D context, bool debug) {
    final Vec2 c = centerPoint();
    final double fuseFrac = (1.0 - (_age / FUSE_SECONDS)).clamp(0.0, 1.0);
    final double pulse = 1.0 + sin(_age * 24.0) * 0.05 * (1.0 - fuseFrac);

    context.save();
    context.translate(c.x, c.y);
    context.scale(pulse, pulse);
    context.rotate(sin(_age * 6.0) * 0.14);

    // Red TNT crate body with dark cartoon outline.
    context.fillStyle = "#dc2626".toJS;
    context.strokeStyle = "#1e293b".toJS;
    context.lineWidth = 2.0;
    context.beginPath();
    context.roundRect(-11.0, -10.0, 22.0, 22.0, 3.0.toJS);
    context.fill();
    context.stroke();

    // Subtle darker side shading.
    context.fillStyle = "rgba(127, 29, 29, 0.45)".toJS;
    context.fillRect(4.0, -9.0, 6.0, 20.0);

    // White band with bold "TNT" label.
    context.fillStyle = "#f8fafc".toJS;
    context.fillRect(-10.0, -4.5, 20.0, 10.0);
    context.fillStyle = "#0f172a".toJS;
    context.font = "bold 8px sans-serif";
    context.textAlign = "center";
    context.textBaseline = "middle";
    context.fillText("TNT", 0.0, 0.8);

    // Burning fuse cord curving up from the top, shrinking with [fuseFrac].
    final double fuseLen = 3.0 + 11.0 * fuseFrac;
    final double tipX = 4.0 * fuseFrac;
    final double tipY = -10.0 - fuseLen;
    context.strokeStyle = "#334155".toJS;
    context.lineWidth = 2.0;
    context.lineCap = "round";
    context.beginPath();
    context.moveTo(0.0, -10.0);
    context.quadraticCurveTo(tipX * 1.4, -10.0 - fuseLen * 0.55, tipX, tipY);
    context.stroke();

    // Flickering bright spark at the fuse tip.
    final double sparkR = 3.0 + sin(_age * 45.0).abs() * 2.5;
    context.fillStyle = "#f97316".toJS;
    context.beginPath();
    context.arc(tipX, tipY, sparkR, 0, pi * 2.0);
    context.fill();
    context.fillStyle = "#fef08a".toJS;
    context.beginPath();
    context.arc(tipX, tipY, sparkR * 0.55, 0, pi * 2.0);
    context.fill();

    context.restore();
  }

  @override
  SpriteConstructor remoteRepresentation() {
    return SpriteConstructor.PORTAL_TNT;
  }
}
