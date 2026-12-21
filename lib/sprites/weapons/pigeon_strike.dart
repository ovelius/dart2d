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
// 4. PIGEON AIR STRIKE (SIGNAL FLARE + BOMBER PIGEONS + BIRD DROPPINGS)
// ============================================================================

/// Glowing signal flare that lands on terrain, counts down [LANDED_FUSE] while
/// vulnerable to enemy fire, then locks in (`strikeConfirmed = true`) with an
/// unmistakable incoming-airstrike beacon animation while summoning a squadron
/// of [BomberPigeonProjectile]s across the sky.
class PigeonStrikeFlare extends WorldDamageProjectile {
  static const int PIGEON_COUNT = 5;
  static const int BOMB_DAMAGE = 48;
  static const int FLARE_HEALTH = 30;
  static const double LANDED_FUSE = 2.00;
  static const double ACTIVE_STRIKE_DURATION = 2.50;
  static const double STRIKE_SPREAD = 58.0;
  static const double SPAWN_APPROACH_DIST = 340.0;
  static const double SPAWN_STAGGER_DIST = 70.0;

  bool landed = false;
  bool strikeConfirmed = false;
  double _landedCountdown = LANDED_FUSE;
  double _activeStrikeRemaining = ACTIVE_STRIKE_DURATION;
  double _age = 0.0;
  double _confirmedAge = 0.0;
  bool _calledStrike = false;
  bool _fizzleSpawned = false;

  PigeonStrikeFlare(
      WormWorld world, double x, double y, int imageId, ImageIndex imageIndex)
      : super(world, x, y, imageId, imageIndex) {
    this.spriteType = SpriteType.CUSTOM;
    this.size = new Vec2(14.0, 14.0);
    this.mod = Mod.PIGEON;
    this.gravityAffect = 0.72;
    this.bounche = 0.25;
    this.health = FLARE_HEALTH;
    this.radius = 0.0;
    this.showCounter = false;
    this.invisibleOutsideCanvas = false;
    this.explodeAfter = 9.0;
  }

  PigeonStrikeFlare.createWithOwner(
      WormWorld world, LocalPlayerSprite owner, MovingSprite positionBase)
      : super(world, 0.0, 0.0, world.imageIndex().getImageIdByName("cake.png"),
            world.imageIndex()) {
    this.world = world;
    this.owner = owner;
    this.damage = 5;
    this.mod = Mod.PIGEON;
    this.spriteType = SpriteType.CUSTOM;
    this.size = new Vec2(14.0, 14.0);
    this.gravityAffect = 0.72;
    this.bounche = 0.25;
    this.health = FLARE_HEALTH;
    this.radius = 0.0;
    this.showCounter = false;
    this.invisibleOutsideCanvas = false;
    this.explodeAfter = 9.0;

    final Vec2 ownerCenter = owner.centerPoint();
    final double offset = max(owner.size.sum() * 0.48, owner.getRadius() + 4.0);
    this.setCenter(Vec2(
      ownerCenter.x + cos(positionBase.angle) * offset,
      ownerCenter.y + sin(positionBase.angle) * offset,
    ));
    clearShallowGroundStep(world.byteWorld, owner, positionBase.angle);
    this.velocity = Vec2(
      cos(positionBase.angle) * 360.0 + owner.velocity.x * 0.5,
      sin(positionBase.angle) * 360.0 + owner.velocity.y * 0.35,
    );
  }

  double get armingProgress => strikeConfirmed
      ? 1.0
      : (landed ? (1.0 - _landedCountdown / LANDED_FUSE).clamp(0.0, 1.0) : 0.0);

  @override
  bool takesDamage(Mod attackMod) {
    if (strikeConfirmed) return false;
    return super.takesDamage(attackMod);
  }

  @override
  void takeDamage(int dmg, LocalPlayerSprite inflictor, Mod attackMod) {
    if (strikeConfirmed) return;
    if (_age < 0.35 && inflictor.networkId == owner?.networkId) {
      return;
    }
    health -= dmg;
    if (health <= 0 && !remove) {
      // Destroyed before lock-in â€” fizzle out WITHOUT summoning the airstrike!
      remove = true;
    }
  }

  @override
  void onRemove() {
    if (!strikeConfirmed && !_fizzleSpawned) {
      _fizzleSpawned = true;
      world.addSprite(FlareDestroyedFizzleEffect(centerPoint()));
    }
  }

  @override
  handleWorldCollide(ByteWorld world, int direction) {
    super.handleWorldCollide(world, direction);
    final bool hitBelow =
        (direction & MovingSprite.DIR_BELOW) == MovingSprite.DIR_BELOW;
    final bool touchesSolid = world.byteWorldReady() &&
        world.isCanvasCollide(
          position.x.toInt(),
          position.y.toInt(),
          max(1, size.x.toInt()),
          max(1, size.y.toInt()),
        );
    if (!hitBelow && !touchesSolid && position.y - size.y < 0) {
      // Brushed top open-sky boundary â€” let gravity arc it back down.
      return;
    }
    landed = true;
    velocity.x *= 0.35;
    if (hitBelow && velocity.y.abs() < 20.0) {
      velocity.y = 0.0;
    }
  }

  @override
  collide(MovingSprite? other, ByteWorld? byteWorld, int? direction) {
    if (networkType == NetworkType.REMOTE || remove || strikeConfirmed) {
      return;
    }
    if (other is LocalPlayerSprite &&
        owner != null &&
        other.networkId != owner!.networkId &&
        other.inGame()) {
      landed = true;
      _landedCountdown = 0.0;
      explode();
      return;
    }
    if (byteWorld != null && direction != null) {
      handleWorldCollide(byteWorld, direction);
    }
  }

  @override
  frame(double duration, int frameStep, [Vec2? gravity]) {
    _age += duration;
    if (strikeConfirmed) {
      _confirmedAge += duration;
      velocity = Vec2.ZERO;
      gravityAffect = 0.0;
      _activeStrikeRemaining = max(0.0, _activeStrikeRemaining - duration);
      if (networkType != NetworkType.REMOTE &&
          !remove &&
          _activeStrikeRemaining <= 0.0) {
        remove = true;
        return;
      }
      super.frame(duration, frameStep, null);
      return;
    }
    if (networkType != NetworkType.REMOTE && landed && !remove) {
      _landedCountdown -= duration;
      if (_landedCountdown <= 0.0) {
        explode();
        return;
      }
    }
    final bool settledOnClient =
        networkType == NetworkType.REMOTE && landed && velocity.y.abs() < 4.0;
    super.frame(duration, frameStep, settledOnClient ? null : gravity);
  }

  @override
  explode() {
    if (_calledStrike) return;
    _calledStrike = true;
    strikeConfirmed = true;
    landed = true;
    collision = false;
    gravityAffect = 0.0;
    flags |= Sprite.FLAG_NO_GRAVITY;
    velocity = Vec2.ZERO;
    explodeAfter = null;
    _activeStrikeRemaining = ACTIVE_STRIKE_DURATION;
    fullFramesOverNetwork = 4;

    if (owner != null) {
      final Vec2 target = centerPoint();
      final double worldW =
          world.byteWorld.width > 0 ? world.byteWorld.width.toDouble() : 800.0;
      final double worldH =
          world.byteWorld.height > 0 ? world.byteWorld.height.toDouble() : 600.0;
      // Approach from whichever side of the map gives a longer visible flight run!
      final double dirX = target.x > worldW * 0.5 ? 1.0 : -1.0;

      const double pigeonH = 22.0;
      final double minSafeY = pigeonH + 3.0;
      final double maxSafeY = max(minSafeY, worldH - pigeonH - 4.0);
      final double desiredY = min(target.y - 160.0, worldH * 0.16);
      final double baseFlightY = desiredY.clamp(minSafeY, maxSafeY);

      world.playSoundAtPosition(target, Sound.PIGEON_COO, multiPlay: true);

      for (int i = 0; i < PIGEON_COUNT; i++) {
        final double offsetFromCenter =
            (i - (PIGEON_COUNT - 1) * 0.5) * STRIKE_SPREAD;
        final double dropX =
            (target.x + offsetFromCenter).clamp(12.0, max(12.0, worldW - 12.0));
        final double startX =
            dropX - dirX * (SPAWN_APPROACH_DIST + i * SPAWN_STAGGER_DIST);
        final double yJitter = (i.isEven ? -4.0 : 4.0);
        final double startY =
            (baseFlightY + yJitter).clamp(minSafeY, maxSafeY);

        final BomberPigeonProjectile pigeon =
            BomberPigeonProjectile.createForStrike(
          world,
          owner!,
          Vec2(startX, startY),
          dirX: dirX,
          dropX: dropX,
          bombDamage: BOMB_DAMAGE,
        );
        world.addSprite(pigeon);
      }
    }
  }

  @override
  draw(CanvasRenderingContext2D context, bool debug) {
    final Vec2 c = centerPoint();
    context.save();
    context.translate(c.x, c.y);

    if (strikeConfirmed) {
      // ======================================================================
      // CONFIRMED AIRSTRIKE INCOMING ANIMATION!
      // Wide emerald-green sky spotlight, expanding radar shockwaves, scrolling
      // downward target chevrons, ground bullseye, and bobbing "INCOMING!" pill!
      // ======================================================================
      final double fadeOut = _activeStrikeRemaining < 0.45
          ? (_activeStrikeRemaining / 0.45).clamp(0.0, 1.0)
          : 1.0;
      context.globalAlpha = fadeOut;

      final double pulse = (sin(_confirmedAge * 18.0) + 1.0) * 0.5;
      final double beamHalfW = 16.0 + 4.0 * pulse;
      final CanvasGradient skyBeam =
          context.createLinearGradient(0.0, 4.0, 0.0, -210.0);
      skyBeam.addColorStop(
          0.0, "rgba(62, 255, 138, ${(0.52 + 0.22 * pulse).toStringAsFixed(2)})");
      skyBeam.addColorStop(0.55, "rgba(62, 255, 168, 0.22)");
      skyBeam.addColorStop(1.0, "rgba(62, 255, 168, 0.0)");
      context.fillStyle = skyBeam;
      context.fillRect(-beamHalfW, -210.0, beamHalfW * 2.0, 214.0);

      // Bright core beam line.
      context.fillStyle = "rgba(220, 255, 236, 0.78)".toJS;
      context.fillRect(-2.2, -195.0, 4.4, 198.0);

      // Scrolling downward target chevrons inside the beam!
      context.strokeStyle = "rgba(235, 255, 242, 0.90)".toJS;
      context.lineWidth = 2.2;
      context.lineCap = "round";
      final double chevScroll = (_confirmedAge * 115.0) % 34.0;
      for (int k = 0; k < 4; k++) {
        final double cy = -145.0 + k * 34.0 + chevScroll;
        if (cy < -155.0 || cy > -12.0) continue;
        context.beginPath();
        context.moveTo(-8.5, cy - 5.5);
        context.lineTo(0.0, cy + 1.5);
        context.lineTo(8.5, cy - 5.5);
        context.stroke();
      }

      // Expanding concentric green radar confirmation rings!
      for (int rIdx = 0; rIdx < 2; rIdx++) {
        final double ringPhase = ((_confirmedAge * 1.65) + rIdx * 0.5) % 1.0;
        final double ringR = 8.0 + ringPhase * 42.0;
        final double ringA = (1.0 - ringPhase) * 0.82;
        context.strokeStyle =
            "rgba(88, 255, 152, ${ringA.toStringAsFixed(2)})".toJS;
        context.lineWidth = 2.4 * (1.0 - ringPhase * 0.5);
        context.beginPath();
        context.ellipse(0.0, 4.0, ringR, ringR * 0.42, 0.0, 0.0, pi * 2.0);
        context.stroke();
      }

      // Bobbing cartoon "INCOMING!" confirmation badge above the sign.
      final double badgeY = -36.0 + sin(_confirmedAge * 14.0) * 2.5;
      context.font = '900 10px "Trebuchet MS", Arial, sans-serif';
      context.textAlign = "center";
      context.strokeStyle = "#12241a".toJS;
      context.lineWidth = 3.2;
      context.strokeText("INCOMING!", 0.0, badgeY);
      context.fillStyle = "#7dffad".toJS;
      context.fillText("INCOMING!", 0.0, badgeY);
    } else if (landed) {
      // ======================================================================
      // ARMING / CALLING IN PHASE (vulnerable to being destroyed beforehand!):
      // Thin amber-red signal beam + filling circular lock-on progress ring.
      // ======================================================================
      final double prog = armingProgress;
      final double pulse = (sin(_age * 16.0) + 1.0) * 0.5;
      final CanvasGradient skyBeam =
          context.createLinearGradient(0.0, 0.0, 0.0, -95.0);
      skyBeam.addColorStop(
          0.0, "rgba(255, 92, 72, ${(0.32 + 0.22 * pulse).toStringAsFixed(2)})");
      skyBeam.addColorStop(1.0, "rgba(255, 92, 72, 0.0)");
      context.fillStyle = skyBeam;
      context.fillRect(-3.2, -95.0, 6.4, 95.0);

      // Circular arming progress ring filling clockwise around the flare!
      context.strokeStyle = "rgba(20, 24, 32, 0.72)".toJS;
      context.lineWidth = 3.6;
      context.beginPath();
      context.arc(0.0, 0.0, 12.5, 0.0, pi * 2.0);
      context.stroke();

      context.strokeStyle = "#ffcf48".toJS;
      context.lineWidth = 2.2;
      context.lineCap = "round";
      context.beginPath();
      context.arc(
          0.0, 0.0, 12.5, -pi * 0.5, -pi * 0.5 + (pi * 2.0 * prog));
      context.stroke();
    }

    // Subtle glow behind the "DUCK SEASON" sign.
    final double flicker = 12.0 + sin(_age * 24.0) * 2.0;
    context.fillStyle = (strikeConfirmed
            ? "rgba(72, 255, 148, 0.42)"
            : "rgba(255, 224, 72, 0.35)")
        .toJS;
    context.beginPath();
    context.arc(0.0, -8.0, flicker, 0, pi * 2.0);
    context.fill();

    // Wooden post + yellow "DUCK SEASON" poster!
    context.save();
    context.rotate((landed || strikeConfirmed)
        ? (strikeConfirmed ? sin(_confirmedAge * 28.0) * 0.08 : -0.05)
        : _age * 7.5);
    context.lineJoin = "round";

    // Wooden stake planted into the ground.
    context.fillStyle = "#7a4924".toJS;
    context.strokeStyle = "#1c1418".toJS;
    context.lineWidth = 1.5;
    context.beginPath();
    context.roundRect(-2.5, -6.0, 5.0, 14.0, 1.5.toJS);
    context.fill();
    context.stroke();

    // Yellow "DUCK SEASON" poster board.
    const double signW = 28.0;
    const double signH = 19.0;
    const double signX = -signW * 0.5;
    const double signY = -22.0;
    context.fillStyle = "#ffe94d".toJS;
    context.beginPath();
    context.roundRect(signX, signY, signW, signH, 2.5.toJS);
    context.fill();
    context.stroke();

    // Corner nails.
    context.fillStyle = "#3a3f4a".toJS;
    context.beginPath();
    context.arc(signX + 3.0, signY + 2.8, 1.0, 0, pi * 2.0);
    context.arc(signX + signW - 3.0, signY + 2.8, 1.0, 0, pi * 2.0);
    context.fill();

    // Bold stacked "DUCK" / "SEASON" text.
    context.fillStyle = "#16181f".toJS;
    context.textAlign = "center";
    context.textBaseline = "middle";
    context.font = '900 7.5px "Trebuchet MS", Arial, sans-serif';
    context.fillText("DUCK", 0.0, signY + 6.8);
    context.font = '900 5.8px "Trebuchet MS", Arial, sans-serif';
    context.fillText("SEASON", 0.0, signY + 13.8);
    context.restore();

    context.restore();
  }

  @override
  int extraSendFlags() =>
      (strikeConfirmed || (landed && velocity.y.abs() < 2.0))
          ? Sprite.FLAG_NO_GRAVITY
          : 0;

  @override
  ExtraSpriteData addExtraNetworkData() {
    final ExtraSpriteData data = super.addExtraNetworkData();
    data.extraBool.add(landed);
    data.extraBool.add(strikeConfirmed);
    data.extraInt.add((armingProgress * 100.0).round());
    return data;
  }

  @override
  void parseExtraNetworkData(ExtraSpriteData data) {
    super.parseExtraNetworkData(data);
    if (data.extraBool.length > 2) {
      landed = data.extraBool[2];
    }
    if (data.extraBool.length > 3) {
      strikeConfirmed = data.extraBool[3];
    }
    if (data.extraInt.length > 3 && !strikeConfirmed) {
      final double remoteProg = (data.extraInt[3] / 100.0).clamp(0.0, 1.0);
      _landedCountdown = LANDED_FUSE * (1.0 - remoteProg);
    }
    if (strikeConfirmed) {
      collision = false;
      gravityAffect = 0.0;
    }
  }

  @override
  SpriteConstructor remoteRepresentation() {
    return SpriteConstructor.PIGEON_FLARE;
  }
}

/// Local fizzle smoke-and-X pop spawned when an enemy destroys a
/// [PigeonStrikeFlare] BEFORE its airstrike locks in!
class FlareDestroyedFizzleEffect extends MovingSprite {
  static const double DURATION = 0.55;
  double _age = 0.0;

  FlareDestroyedFizzleEffect(Vec2 center)
      : super(Vec2.copy(center), Vec2(1.0, 1.0), SpriteType.CUSTOM) {
    this.networkType = NetworkType.LOCAL_ONLY;
    this.collision = false;
    this.invisibleOutsideCanvas = false;
  }

  @override
  frame(double dt, int frameStep, [Vec2? gravity]) {
    _age += dt;
    if (_age >= DURATION) {
      remove = true;
    }
  }

  @override
  draw(CanvasRenderingContext2D context, bool debug) {
    if (_age >= DURATION) return;
    final Vec2 c = centerPoint();
    final double t = (_age / DURATION).clamp(0.0, 1.0);
    final double alpha = 1.0 - t;

    context.save();
    context.translate(c.x, c.y);
    context.globalAlpha = alpha;

    // Rising dead grey smoke puffs.
    context.fillStyle = "rgba(130, 138, 148, 0.78)".toJS;
    for (int i = 0; i < 4; i++) {
      final double a = -pi * 0.85 + (pi * 0.70) * (i / 3.0);
      final double dist = 4.0 + t * 22.0;
      final double r = (4.5 + i * 0.8) * (1.0 - t * 0.35);
      context.beginPath();
      context.arc(cos(a) * dist, sin(a) * dist - t * 10.0, r, 0, pi * 2.0);
      context.fill();
    }

    // Crisp cancelled red "X" pop!
    final double xSize = 5.5 + t * 2.5;
    context.strokeStyle = "#1a1418".toJS;
    context.lineWidth = 4.0;
    context.lineCap = "round";
    context.beginPath();
    context.moveTo(-xSize, -8.0 - xSize - t * 8.0);
    context.lineTo(xSize, -8.0 + xSize - t * 8.0);
    context.moveTo(xSize, -8.0 - xSize - t * 8.0);
    context.lineTo(-xSize, -8.0 + xSize - t * 8.0);
    context.stroke();

    context.strokeStyle = "#ff5252".toJS;
    context.lineWidth = 2.0;
    context.stroke();

    context.restore();
  }
}

/// Chubby aviator bomber pigeon that swoops horizontally across the sky, drops
/// a [PigeonDroppingBomb] at [dropX], and banks upward out of the battlefield.
class BomberPigeonProjectile extends WorldDamageProjectile {
  @override
  MovementType get movementType => MovementType.DYNAMIC;

  static const double FLIGHT_SPEED = 260.0;

  double dirX = 1.0;
  double dropX = 0.0;
  bool droppedBomb = false;
  double _age = 0.0;

  BomberPigeonProjectile(
      WormWorld world, double x, double y, int imageId, ImageIndex imageIndex)
      : super(world, x, y, imageId, imageIndex) {
    this.spriteType = SpriteType.CUSTOM;
    this.size = new Vec2(32.0, 22.0);
    this.mod = Mod.PIGEON;
    this.collision = false;
    this.worldCollide = false;
    this.invisibleOutsideCanvas = false;
    this.gravityAffect = 0.0;
    this.removeOnCollision = false;
    this.particlesOnExplode = false;
    this.radius = 0.0;
    this.showCounter = false;
    this.explodeAfter = 5.0;
  }

  BomberPigeonProjectile.createForStrike(
      WormWorld world, LocalPlayerSprite owner, Vec2 position,
      {required this.dirX, required this.dropX, required int bombDamage})
      : super(world, position.x, position.y,
            world.imageIndex().getImageIdByName("cake.png"), world.imageIndex()) {
    this.world = world;
    this.owner = owner;
    this.damage = bombDamage;
    this.mod = Mod.PIGEON;
    this.spriteType = SpriteType.CUSTOM;
    this.size = new Vec2(32.0, 22.0);
    this.collision = false;
    this.worldCollide = false;
    this.invisibleOutsideCanvas = false;
    this.gravityAffect = 0.0;
    this.flags |= Sprite.FLAG_NO_GRAVITY;
    this.removeOnCollision = false;
    this.particlesOnExplode = false;
    this.radius = 0.0;
    this.showCounter = false;
    this.explodeAfter = 5.0;
    this.velocity = Vec2(dirX * FLIGHT_SPEED, 0.0);
  }

  @override
  collide(MovingSprite? other, ByteWorld? byteWorld, int? direction) {
    // Bomber pigeons fly above the fray ignoring terrain collisions.
  }

  @override
  frame(double duration, int frameStep, [Vec2? gravity]) {
    _age += duration;
    gravityAffect = 0.0;
    if (networkType != NetworkType.REMOTE && !remove) {
      final Vec2 c = centerPoint();
      final bool reachedDrop = dirX >= 0 ? c.x >= dropX : c.x <= dropX;
      if (!droppedBomb && reachedDrop && owner != null) {
        droppedBomb = true;
        final PigeonDroppingBomb bomb = PigeonDroppingBomb.createFromPigeon(
          world,
          owner!,
          Vec2(c.x, c.y + 8.0),
          Vec2(velocity.x * 0.04, 165.0),
          damage,
        );
        world.addSprite(bomb);
        // Bank gently upward & speed away after bomb release!
        velocity = Vec2(dirX * (FLIGHT_SPEED * 1.25), -38.0);
      }
      // Cleanly exit once past map horizontal bounds after dropping bomb.
      if (droppedBomb &&
          (position.x < -size.x - 40.0 ||
              position.x > world.byteWorld.width + size.x + 40.0 ||
              position.y < -size.y)) {
        remove = true;
        return;
      }
    }
    super.frame(duration, frameStep, null);
  }

  @override
  explode() {
    this.remove = true;
  }

  @override
  draw(CanvasRenderingContext2D context, bool debug) {
    final Vec2 c = centerPoint();
    final double flap = sin(_age * 24.0) * 6.0;

    context.save();
    context.translate(c.x, c.y);
    if (dirX < 0) {
      context.scale(-1.0, 1.0);
    }

    // Curled mallard duck tail feathers.
    context.fillStyle = "#5c4330".toJS;
    context.strokeStyle = "#1c2029".toJS;
    context.lineWidth = 1.6;
    context.beginPath();
    context.moveTo(-9.5, 1.0);
    context.lineTo(-16.5, -2.5);
    context.lineTo(-15.0, 4.5);
    context.closePath();
    context.fill();
    context.stroke();

    // Plump mallard duck body + creamy breast + white neck ring.
    context.fillStyle = "#8c6244".toJS;
    context.strokeStyle = "#1c2029".toJS;
    context.lineWidth = 1.8;
    context.beginPath();
    context.ellipse(-1.2, 1.8, 10.8, 7.0, 0, 0, pi * 2.0);
    context.fill();
    context.stroke();

    context.fillStyle = "#f2e5d0".toJS;
    context.beginPath();
    context.ellipse(3.8, 3.2, 5.2, 4.2, -0.2, 0, pi * 2.0);
    context.fill();

    // Emerald-green mallard head + white collar ring.
    context.fillStyle = "#1f8f54".toJS;
    context.strokeStyle = "#1c2029".toJS;
    context.lineWidth = 1.8;
    context.beginPath();
    context.arc(8.8, -3.2, 5.3, 0, pi * 2.0);
    context.fill();
    context.stroke();

    context.strokeStyle = "#ffffff".toJS;
    context.lineWidth = 1.8;
    context.beginPath();
    context.moveTo(4.6, 0.8);
    context.quadraticCurveTo(8.5, 2.0, 12.2, 0.2);
    context.stroke();

    // Leather aviator cap + brass pilot goggles + wide orange duck bill!
    context.fillStyle = "#7d4120".toJS;
    context.strokeStyle = "#1c2029".toJS;
    context.lineWidth = 1.5;
    context.beginPath();
    context.arc(8.4, -4.0, 5.3, pi, pi * 2.0);
    context.closePath();
    context.fill();
    context.stroke();

    context.fillStyle = "#ffd24c".toJS;
    context.fillRect(8.4, -5.8, 5.2, 2.8);
    context.strokeRect(8.4, -5.8, 5.2, 2.8);

    // Wide flat cartoon duck bill.
    context.fillStyle = "#ff9a1f".toJS;
    context.strokeStyle = "#1c2029".toJS;
    context.lineWidth = 1.6;
    context.beginPath();
    context.moveTo(13.0, -3.3);
    context.quadraticCurveTo(20.5, -3.4, 20.0, -1.2);
    context.quadraticCurveTo(19.6, 0.7, 12.8, -0.1);
    context.closePath();
    context.fill();
    context.stroke();

    // Flapping brown duck wing with blue speculum stripe.
    context.fillStyle = "#6e4b33".toJS;
    context.beginPath();
    context.moveTo(-4.0, 0.5);
    context.quadraticCurveTo(-9.0, -9.0 + flap, 1.5, -5.5 + flap * 0.6);
    context.quadraticCurveTo(3.5, 1.0, -4.0, 0.5);
    context.closePath();
    context.fill();
    context.stroke();

    context.fillStyle = "#2b78e4".toJS;
    context.beginPath();
    context.ellipse(-2.5, -1.5 + flap * 0.35, 3.0, 1.3, -0.25, 0, pi * 2.0);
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
    data.extraInt.add(dirX >= 0 ? 1 : -1);
    data.extraInt.add(dropX.round());
    data.extraBool.add(droppedBomb);
    return data;
  }

  @override
  void parseExtraNetworkData(ExtraSpriteData data) {
    super.parseExtraNetworkData(data);
    if (data.extraInt.length > 3) {
      dirX = data.extraInt[3] >= 0 ? 1.0 : -1.0;
    }
    if (data.extraInt.length > 4) {
      dropX = data.extraInt[4].toDouble();
    }
    if (data.extraBool.length > 2) {
      droppedBomb = data.extraBool[2];
    }
  }

  @override
  SpriteConstructor remoteRepresentation() {
    return SpriteConstructor.BOMBER_PIGEON;
  }
}

/// Explosive cartoon bird dropping ("splat!") released by [BomberPigeonProjectile].
class PigeonDroppingBomb extends WorldDamageProjectile {
  static const double BLAST_RADIUS = 58.0;
  static const int _MAX_TRAIL = 5;

  final List<Vec2> _trail = [];
  double _age = 0.0;
  bool _exploded = false;
  bool _splatSpawned = false;

  PigeonDroppingBomb(
      WormWorld world, double x, double y, int imageId, ImageIndex imageIndex)
      : super(world, x, y, imageId, imageIndex) {
    this.spriteType = SpriteType.CUSTOM;
    this.size = new Vec2(16.0, 20.0);
    this.mod = Mod.PIGEON;
    this.gravityAffect = 1.15;
    this.health = 8;
    this.radius = BLAST_RADIUS;
    this.removeOutOfBounds = true;
    this.showCounter = false;
  }

  PigeonDroppingBomb.createFromPigeon(WormWorld world, LocalPlayerSprite owner,
      Vec2 origin, Vec2 initialVel, int damage)
      : super(world, 0.0, 0.0, world.imageIndex().getImageIdByName("cake.png"),
            world.imageIndex()) {
    this.world = world;
    this.owner = owner;
    this.damage = damage;
    this.mod = Mod.PIGEON;
    this.spriteType = SpriteType.CUSTOM;
    this.size = new Vec2(16.0, 20.0);
    this.gravityAffect = 1.15;
    this.health = 8;
    this.radius = BLAST_RADIUS;
    this.removeOutOfBounds = true;
    this.showCounter = false;
    this.setCenter(origin);
    this.velocity = initialVel;
    this.angle = atan2(initialVel.y, initialVel.x);
  }

  @override
  frame(double duration, int frameStep, [Vec2? gravity]) {
    _age += duration;
    super.frame(duration, frameStep, gravity);
    if (velocity.x * velocity.x + velocity.y * velocity.y > 16.0) {
      angle = atan2(velocity.y, velocity.x);
    }
    final Vec2 c = centerPoint();
    if (_trail.isEmpty || (c - _trail.last).sum() > 6.0) {
      _trail.add(c);
      if (_trail.length > _MAX_TRAIL) {
        _trail.removeAt(0);
      }
    }
  }

  @override
  void takeDamage(int dmg, LocalPlayerSprite inflictor, Mod attackMod) {
    if (attackMod == Mod.PIGEON && inflictor.networkId == owner?.networkId) {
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
  collide(MovingSprite? other, ByteWorld? byteWorld, int? direction) {
    if (networkType == NetworkType.REMOTE || remove) {
      return;
    }
    if (other is BomberPigeonProjectile ||
        (other is PigeonDroppingBomb &&
            other.owner?.networkId == owner?.networkId)) {
      return;
    }
    super.collide(other, byteWorld, direction);
  }

  @override
  void onRemove() {
    if (_splatSpawned) return;
    _splatSpawned = true;
    world.addSprite(PigeonSplatEffect(centerPoint(), velocity));
  }

  @override
  explode() {
    if (_exploded) return;
    _exploded = true;
    if (owner != null) {
      world.explosionAtSprite(
        sprite: this,
        velocity: velocity.multiply(0.2),
        addParticles: true,
        damage: damage,
        radius: radius,
        damageDoer: owner!,
        mod: Mod.PIGEON,
      );
      if (networkType != NetworkType.REMOTE) {
        final Vec2 spawnCenter = centerPoint();
        for (final double dir in <double>[-1.0, 1.0]) {
          world.addSprite(DucklingClusterProjectile.createCluster(
            world,
            owner!,
            Vec2(spawnCenter.x + dir * 4.0, spawnCenter.y - 4.0),
            dirX: dir,
          ));
        }
      }
    }
    this.remove = true;
  }

  @override
  draw(CanvasRenderingContext2D context, bool debug) {
    final Vec2 c = centerPoint();

    // 1. Soft cream air-trail behind the falling egg.
    if (_trail.length >= 2) {
      context.save();
      for (int i = 0; i < _trail.length - 1; i++) {
        final double frac = (i + 1) / _trail.length;
        final Vec2 pt = _trail[i];
        context.fillStyle =
            "rgba(255, 246, 214, ${(0.45 * frac).toStringAsFixed(2)})".toJS;
        context.beginPath();
        context.arc(pt.x, pt.y, 1.2 + 1.6 * frac, 0, pi * 2.0);
        context.fill();
      }
      context.restore();
    }

    // 2. Plump cartoon duck egg (wider rounded bottom, tapered top)!
    final double wobble = sin(_age * 22.0) * 0.05;
    context.save();
    context.translate(c.x, c.y);
    context.rotate(angle - pi * 0.5);
    context.scale(1.0 + wobble, 1.0 - wobble);

    final CanvasGradient eggGrad =
        context.createRadialGradient(-2.0, -1.0, 1.2, 0.0, 1.5, 10.5);
    eggGrad.addColorStop(0.0, "#ffffff");
    eggGrad.addColorStop(0.6, "#fff5db");
    eggGrad.addColorStop(1.0, "#e3cca0");

    context.fillStyle = eggGrad;
    context.strokeStyle = "#1c222d".toJS;
    context.lineWidth = 1.8;
    context.lineJoin = "round";
    context.beginPath();
    context.moveTo(0.0, -9.5);
    context.bezierCurveTo(4.2, -9.2, 7.0, -2.5, 6.8, 3.0);
    context.bezierCurveTo(6.6, 7.6, 3.6, 9.8, 0.0, 9.8);
    context.bezierCurveTo(-3.6, 9.8, -6.6, 7.6, -6.8, 3.0);
    context.bezierCurveTo(-7.0, -2.5, -4.2, -9.2, 0.0, -9.5);
    context.closePath();
    context.fill();
    context.stroke();

    // Subtle warm tan egg speckles + glossy shell highlight.
    context.fillStyle = "#c9a675".toJS;
    context.beginPath();
    context.arc(2.6, 3.4, 1.0, 0, pi * 2.0);
    context.arc(-2.8, 5.0, 0.8, 0, pi * 2.0);
    context.arc(1.8, -2.6, 0.7, 0, pi * 2.0);
    context.fill();

    context.fillStyle = "#ffffff".toJS;
    context.beginPath();
    context.ellipse(-2.3, -1.8, 1.4, 2.8, -0.22, 0, pi * 2.0);
    context.fill();

    context.restore();
  }

  @override
  SpriteConstructor remoteRepresentation() {
    return SpriteConstructor.PIGEON_BOMB;
  }
}

/// Juicy white & olive cartoon splat burst spawned on all peers when a
/// [PigeonDroppingBomb] impacts!
class PigeonSplatEffect extends MovingSprite {
  static const double DURATION = 0.46;
  double _age = 0.0;
  final List<List<double>> _droplets = [];

  PigeonSplatEffect(Vec2 center, Vec2 impactVel)
      : super(Vec2.copy(center), Vec2(1.0, 1.0), SpriteType.CUSTOM) {
    this.networkType = NetworkType.LOCAL_ONLY;
    this.collision = false;
    this.invisibleOutsideCanvas = false;

    final Random rng = WorldDamageProjectile.random;
    for (int i = 0; i < 11; i++) {
      final double a = -pi + (pi * i / 10.0) + (rng.nextDouble() - 0.5) * 0.35;
      final double spd = 75.0 + rng.nextDouble() * 145.0;
      _droplets.add([
        center.x,
        center.y,
        cos(a) * spd + impactVel.x * 0.1,
        sin(a) * spd - 35.0,
        2.4 + rng.nextDouble() * 3.0,
        i % 3 == 0 ? 1.0 : 0.0, // 1 = olive fleck, 0 = creamy white splat
      ]);
    }
  }

  @override
  frame(double dt, int frameStep, [Vec2? gravity]) {
    _age += dt;
    final double gravY = gravity != null ? gravity.y * 0.85 : 255.0;
    for (final List<double> d in _droplets) {
      d[0] += d[2] * dt;
      d[1] += d[3] * dt;
      d[2] *= max(0.0, 1.0 - dt * 2.5);
      d[3] += gravY * dt;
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
    final double alpha = 1.0 - t;

    context.save();
    context.globalAlpha = alpha;

    // Expanding sunny egg-yolk ring at impact site!
    if (t < 0.55) {
      final double rt = t / 0.55;
      context.strokeStyle =
          "rgba(255, 208, 48, ${(1.0 - rt).toStringAsFixed(2)})".toJS;
      context.lineWidth = 3.6 * (1.0 - rt) + 0.8;
      context.beginPath();
      context.ellipse(c.x, c.y, 8.0 + rt * 28.0, 4.0 + rt * 12.0, 0, 0, pi * 2.0);
      context.stroke();
    }

    // Flying cartoon egg yolk & white eggshell shards.
    context.strokeStyle = "#1c222d".toJS;
    context.lineWidth = 1.1;
    for (final List<double> d in _droplets) {
      final double r = d[4] * (1.0 - t * 0.35);
      context.fillStyle = (d[5] > 0.5 ? "#fff6dc" : "#ffbe1a").toJS;
      context.beginPath();
      context.arc(d[0], d[1], r, 0, pi * 2.0);
      context.fill();
      context.stroke();
    }

    context.restore();
  }
}

/// Small yellow duckling released in pairs when a Duck Strike egg explodes.
/// Flies outward and slightly upward until hitting terrain/players, then pops
/// into a small featherball with light chip damage.
class DucklingClusterProjectile extends WorldDamageProjectile {
  static const int CLUSTER_DAMAGE = 12;
  static const double CLUSTER_RADIUS = 15.0;
  static const double HORIZONTAL_SPEED = 140.0;
  static const double UPWARD_SPEED = -120.0;

  double _age = 0.0;
  bool _exploded = false;
  bool _featherballSpawned = false;

  DucklingClusterProjectile(
      WormWorld world, double x, double y, int imageId, ImageIndex imageIndex)
      : super(world, x, y, imageId, imageIndex) {
    this.spriteType = SpriteType.CUSTOM;
    this.size = Vec2(12.0, 12.0);
    this.mod = Mod.PIGEON;
    this.damage = CLUSTER_DAMAGE;
    this.radius = CLUSTER_RADIUS;
    this.gravityAffect = 0.65;
    this.bounche = 0.0;
    this.showCounter = false;
    this.invisibleOutsideCanvas = false;
    this.explodeAfter = 3.5;
  }

  DucklingClusterProjectile.createCluster(
    WormWorld world,
    LocalPlayerSprite owner,
    Vec2 center, {
    required double dirX,
  }) : super(world, 0.0, 0.0, world.imageIndex().getImageIdByName("cake.png"),
            world.imageIndex()) {
    this.world = world;
    this.owner = owner;
    this.spriteType = SpriteType.CUSTOM;
    this.size = Vec2(12.0, 12.0);
    this.mod = Mod.PIGEON;
    this.damage = CLUSTER_DAMAGE;
    this.radius = CLUSTER_RADIUS;
    this.gravityAffect = 0.65;
    this.bounche = 0.0;
    this.showCounter = false;
    this.invisibleOutsideCanvas = false;
    this.explodeAfter = 3.5;
    this.setCenter(center);
    this.velocity = Vec2(dirX * HORIZONTAL_SPEED, UPWARD_SPEED);
  }

  @override
  frame(double duration, int frameStep, [Vec2? gravity]) {
    _age += duration;
    if (networkType != NetworkType.REMOTE &&
        !remove &&
        world.byteWorld.byteWorldReady() &&
        position.y > world.byteWorld.height + 60.0) {
      remove = true;
      return;
    }
    super.frame(duration, frameStep, gravity);
  }

  @override
  collide(MovingSprite? other, ByteWorld? byteWorld, int? direction) {
    if (networkType == NetworkType.REMOTE || remove) {
      return;
    }
    if (other is BomberPigeonProjectile ||
        other is PigeonDroppingBomb ||
        other is DucklingClusterProjectile) {
      return;
    }
    if (other is LocalPlayerSprite &&
        owner != null &&
        other.networkId == owner!.networkId &&
        _age < 0.25) {
      return;
    }
    super.collide(other, byteWorld, direction);
  }

  @override
  void onRemove() {
    if (_featherballSpawned) return;
    _featherballSpawned = true;
    world.addSprite(DucklingFeatherballEffect(centerPoint()));
  }

  @override
  explode() {
    if (_exploded) return;
    _exploded = true;
    if (owner != null) {
      world.explosionAtSprite(
        sprite: this,
        velocity: velocity.multiply(0.2),
        addParticles: true,
        damage: damage,
        radius: radius,
        damageDoer: owner!,
        mod: Mod.PIGEON,
      );
    }
    this.remove = true;
  }

  @override
  draw(CanvasRenderingContext2D context, bool debug) {
    final Vec2 c = centerPoint();
    final double dir = velocity.x < 0 ? -1.0 : 1.0;
    final double flap = sin(_age * 30.0) * 3.2;

    context.save();
    context.translate(c.x, c.y);
    context.scale(dir, 1.0);
    context.lineJoin = "round";

    // Fluffy yellow duckling body.
    context.fillStyle = "#ffe042".toJS;
    context.strokeStyle = "#1c2029".toJS;
    context.lineWidth = 1.4;
    context.beginPath();
    context.ellipse(-1.0, 1.2, 5.2, 4.0, 0, 0, pi * 2.0);
    context.fill();
    context.stroke();

    // Round duckling head.
    context.beginPath();
    context.arc(3.4, -2.6, 3.3, 0, pi * 2.0);
    context.fill();
    context.stroke();

    // Tiny orange bill.
    context.fillStyle = "#ff911a".toJS;
    context.beginPath();
    context.moveTo(6.0, -3.0);
    context.quadraticCurveTo(9.5, -2.8, 9.2, -1.6);
    context.quadraticCurveTo(8.8, -0.6, 5.8, -1.2);
    context.closePath();
    context.fill();
    context.stroke();

    // Eye.
    context.fillStyle = "#1c2029".toJS;
    context.beginPath();
    context.arc(4.4, -3.3, 0.85, 0, pi * 2.0);
    context.fill();

    // Stubby flapping wing.
    context.fillStyle = "#f4c928".toJS;
    context.beginPath();
    context.ellipse(-1.4, 0.2 + flap * 0.35, 2.8, 1.6, -0.35, 0, pi * 2.0);
    context.fill();
    context.stroke();

    context.restore();
  }

  @override
  SpriteConstructor remoteRepresentation() {
    return SpriteConstructor.DUCKLING_CLUSTER;
  }
}

/// Small puffy yellow-and-white featherball burst when a [DucklingClusterProjectile] hits.
class DucklingFeatherballEffect extends MovingSprite {
  static const double DURATION = 0.45;
  double _age = 0.0;
  final List<List<double>> _feathers = [];

  DucklingFeatherballEffect(Vec2 center)
      : super(Vec2.copy(center), Vec2(1.0, 1.0), SpriteType.CUSTOM) {
    this.networkType = NetworkType.LOCAL_ONLY;
    this.collision = false;
    this.invisibleOutsideCanvas = false;

    final Random rng = WorldDamageProjectile.random;
    for (int i = 0; i < 9; i++) {
      final double a = (pi * 2.0 * i / 9.0) + (rng.nextDouble() - 0.5) * 0.4;
      final double spd = 35.0 + rng.nextDouble() * 65.0;
      _feathers.add([
        center.x,
        center.y,
        cos(a) * spd,
        sin(a) * spd - 20.0,
        a,
        2.5 + rng.nextDouble() * 2.0,
        i.isEven ? 1.0 : 0.0,
      ]);
    }
  }

  @override
  frame(double dt, int frameStep, [Vec2? gravity]) {
    _age += dt;
    for (final List<double> f in _feathers) {
      f[0] += f[2] * dt;
      f[1] += f[3] * dt;
      f[2] *= max(0.0, 1.0 - dt * 3.5);
      f[3] = f[3] * max(0.0, 1.0 - dt * 2.5) + 40.0 * dt;
      f[4] += dt * 4.5;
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
    final double alpha = 1.0 - t;

    context.save();
    context.globalAlpha = alpha;

    // Small puffy featherball cloud ring at impact.
    if (t < 0.6) {
      final double rt = t / 0.6;
      context.fillStyle =
          "rgba(255, 240, 150, ${(0.55 * (1.0 - rt)).toStringAsFixed(2)})".toJS;
      context.beginPath();
      context.arc(c.x, c.y, 6.0 + rt * 14.0, 0, pi * 2.0);
      context.fill();
    }

    // Drifting yellow & cream feathers.
    context.strokeStyle = "#1c2029".toJS;
    context.lineWidth = 0.9;
    for (final List<double> f in _feathers) {
      context.save();
      context.translate(f[0], f[1]);
      context.rotate(f[4]);
      context.fillStyle = (f[6] > 0.5 ? "#ffe042" : "#fff7d6").toJS;
      context.beginPath();
      context.ellipse(0, 0, f[5], f[5] * 0.45, 0, 0, pi * 2.0);
      context.fill();
      context.stroke();
      context.restore();
    }

    context.restore();
  }
}

