import 'dart:js_interop';

import 'package:dart2d/net/helpers.dart';
import 'package:dart2d/net/state_updates.pb.dart';
import 'dart:math';
import 'package:dart2d/sprites/sprites.dart';
import 'package:dart2d/util/canvas_text_cache.dart';
import 'package:dart2d/util/config_params.dart';
import 'package:dart2d/util/death_clip_recorder.dart';
import 'package:dart2d/util/death_score_reporter.dart';
import 'package:dart2d/util/emojis.dart';
import 'package:dart2d/weapons/weapon_state.dart';
import 'package:dart2d/res/imageindex.dart';
import 'package:dart2d/util/bot.dart';
import 'package:dart2d/util/keystate.dart';
import 'package:dart2d/util/mobile_controls.dart';
import 'package:dart2d/worlds/worlds.dart';
import 'package:dart2d/worlds/world_util.dart';
import 'package:dart2d/phys/vec2.dart';
import 'package:logging/logging.dart' show Logger;
import 'package:web/web.dart';

import '../res/sounds.dart';
import '../weapons/abstractweapon.dart';

/**
 * How a server represents itself.
 */
class LocalPlayerSprite extends MovingSprite {
  final Logger log = new Logger('LocalPlayerSprite');
  static const BOUCHYNESS = 0.2;
  static const WALKABLE_HILL_PIXEL_HEIGHT = 4;
  static const MAX_WALK_SPEED = 150.0;
  static const WALK_ACCELERATION_SPEED = 100.0;
  static const JUMP_VELOCITY = -300;
  static final Vec2 DEFAULT_PLAYER_SIZE = new Vec2(42.0, 42.0);
  static int MAX_HEALTH = 100;
  static int MAX_SHIELD = 200;
  static const double RESPAWN_TIME = 6.0;
  static const double JOIN_SCORE_SCREEN_HOLD_SECONDS = 1.0;
  static const double JOIN_SCORE_SCREEN_FADE_SECONDS = 0.5;
  static const double JOIN_SCORE_SCREEN_SECONDS =
      JOIN_SCORE_SCREEN_HOLD_SECONDS + JOIN_SCORE_SCREEN_FADE_SECONDS;
  static const double SPAWN_EFFECT_DURATION = 0.65;
  static const double AIM_SPEED = 2.8;
  static const MAX_SPEED = 500.0;
  double _platformCarryX = 0.0;
  double joinScoreScreenRemaining = 0.0;

  static Map<String, int> _default_controls = {
    "Left": KeyCodeDart.A,
    "Right": KeyCodeDart.D,
    "Aim up": KeyCodeDart.UP,
    "Aim down": KeyCodeDart.DOWN,
    "Jump": KeyCodeDart.W,
    "Fire": KeyCodeDart.F,
    "Rope": KeyCodeDart.S,
    "Prev weapon": KeyCodeDart.Q,
    "Next weapon": KeyCodeDart.E,
  };

  static Set<int> _mappedControls = new Set.from(_default_controls.values);

  Map<String, int> getControls() => _default_controls;

  bool isMappedKey(int code) {
    return _mappedControls.contains(code);
  }

  late WormWorld world;
  int health = MAX_HEALTH;
  int _shieldPoints = 0;
  double _jetPackSec = 0.0;
  double _wingsSec = 0.0;
  double _wingsAnimTime = 0.0;
  Particles? _jetParticles = null;

  late PlayerInfoProto info;
  PlayerInfoProto? _killer = null;
  Mod? _killedByMod = null;
  String? _killedByMessage = null;
  String? _deathScoreText = null;
  Rope? rope = null;
  MobileControls? _mobileControls;
  double? _gunAngleTouchLock = null;
  WeaponState? weaponState = null;

  bool onGround = false;

  // Don't spawn player when created.
  double spawnIn = 10000000000.0;

  late MovingSprite gun;

  double _shieldSec = -1.0;
  double _nextDamageAnimation = 0.0;
  double _walkAnimTime = 0.0;
  static const double DEFAULT_WALK_PREVIEW_SPEED_X = 120.0;

  static double advanceWalkAnimTime(
    double currentTime,
    double duration, {
    double speedX = DEFAULT_WALK_PREVIEW_SPEED_X,
    int frameCount = 4,
  }) {
    final double walkFps = frameCount >= 8
        ? 10.0 + (speedX.abs() / 20.0).clamp(0.0, 8.0)
        : 6.0 + (speedX.abs() / 30.0).clamp(0.0, 6.0);
    return currentTime + duration * walkFps;
  }

  static int walkFrameIndexForTime(double animTime, {int frameCount = 4}) {
    if (frameCount <= 1) {
      return 0;
    }
    return 1 + (animTime.floor() % (frameCount - 1));
  }
  double _spawnEffectRemaining = 0.0;
  double _bingoEffectRemaining = 0.0;
  double _bingoEffectDuration = 1.6;
  int _bingoEffectTier = 0;
  String? _activeEmoji;
  String? _activeChatText;
  final List<String> _emojiList = <String>[];
  double _emojiRemaining = 0.0;

  String? get activeEmoji => _activeEmoji;
  String? get activeChatText => _activeChatText;
  double get emojiRemaining => _emojiRemaining;

  void showEmoji(String emoji) {
    if (_emojiRemaining <= 0.0 || _activeChatText != null) {
      _emojiList.clear();
    }
    _activeChatText = null;
    // Stack additional emojis onto the open speech bubble.
    _emojiList.add(emoji);
    _activeEmoji = _emojiList.join();
    _emojiRemaining = EMOJI_BUBBLE_DURATION;
  }

  void showChatMessage(String text) {
    final String trimmed = text.trim();
    if (trimmed.isEmpty) {
      return;
    }
    _emojiList.clear();
    _activeEmoji = null;
    _activeChatText = trimmed.length > MAX_CHAT_TEXT_LENGTH
        ? trimmed.substring(0, MAX_CHAT_TEXT_LENGTH)
        : trimmed;
    _emojiRemaining = CHAT_BUBBLE_DURATION;
  }
  String _floatingNoticeText = "";
  String _floatingNoticeColor = "#ff8566";
  double _floatingNoticeRemaining = 0.0;
  double _floatingNoticeDuration = 1.5;
  bool _wasInGame = false;
  bool _wasCollisionAuthority = false;
  bool? _remoteCarryingReadyShark;
  bool? _remoteCarryingReadyPencil;
  bool? _remoteCarryingReadyAnvilPortal;
  late StickySprite _shield;

  PlayerInfoProto? get killer => _killer;
  void clearKiller() {
    _killer = null;
  }
  Mod? get killedByMod => _killedByMod;
  String? get killedByMessage => _killedByMessage;
  String? get deathScoreText => _deathScoreText;
  double get spawnEffectRemaining => _spawnEffectRemaining;
  double get bingoEffectRemaining => _bingoEffectRemaining;
  int get bingoEffectTier => _bingoEffectTier;
  double get floatingNoticeRemaining => _floatingNoticeRemaining;
  String get floatingNoticeText => _floatingNoticeText;
  double get weaponSlotsFullMessageRemaining =>
      _floatingNoticeText == "weapon slots full"
          ? _floatingNoticeRemaining
          : 0.0;

  void showFloatingNotice(
    String text, {
    String color = "#fff066",
    double duration = 1.5,
  }) {
    _floatingNoticeText = text;
    _floatingNoticeColor = color;
    _floatingNoticeDuration = max(0.2, duration);
    _floatingNoticeRemaining = _floatingNoticeDuration;
  }

  void showWeaponSlotsFullDenied([double duration = 1.5]) {
    showFloatingNotice("weapon slots full",
        color: "#ff8566", duration: duration);
  }

  void applySuperBingoBonus() {
    if (inGame()) {
      health = MAX_HEALTH;
      _shieldPoints = MAX_SHIELD;
      _shieldSec = max(_shieldSec, 2.6);
    }
    _bingoEffectTier = 2;
    _bingoEffectDuration = 2.4;
    _bingoEffectRemaining = 2.4;
  }

  /**
   * Server constructor.
   */
  LocalPlayerSprite(
      WormWorld world,
      ImageIndex imageIndex,
      MobileControls? mobileControls,
      PlayerInfoProto info,
      Vec2 position,
      int imageId)
      : super.imageBasedSprite(position, imageId, imageIndex) {
    this.world = world;
    this.info = info;
    this._wasInGame = info.inGame == true;
    this._wasCollisionAuthority =
        world.network().isCommander() || _ownedByThisWorld();
    this.collision = this._wasInGame && this._wasCollisionAuthority;
    this._mobileControls = mobileControls;
    this.size = DEFAULT_PLAYER_SIZE;
    this.gun = _createGun(imageIndex);
    this._shield = _createShield(imageIndex);
    this.weaponState =
        new WeaponState(world, this, this.gun, this._mobileControls);
    this.listenFor("Next weapon", () {
      weaponState?.nextWeapon();
    });
    this.listenFor("Prev weapon", () {
      weaponState?.prevWeapon();
    });
  }

  StickySprite _createGun(ImageIndex index) {
    PlayerGunSprite sprite = new PlayerGunSprite(
        this, index.getImageIdByName("gun.png"), index);
    // Keep width at 60.0 so muzzleOffset (gun.size.x * 0.5 == 30.0) stays exact.
    sprite.size = new Vec2(60.0, 19.0);
    return sprite;
  }

  StickySprite _createShield(ImageIndex index) {
    StickySprite shield = new StickySprite(this, index.getImageIdByName("shield.png"),
        index, Sprite.UNLIMITED_LIFETIME);
    shield.size = LocalPlayerSprite.DEFAULT_PLAYER_SIZE.multiply(1.5);
    shield.rotationVelocity = 200.0;
    shield.setImage(index.getImageIdByName("shield.png"), 2);
    return shield;
  }

  bool drawWeaponHelpers() => _ownedByThisWorld();

  hasCommanderToOwnerData() =>
      world.network().isCommander() && !_isLocallyControlled();

  ExtraSpriteData getCommanderToOwnerData() {
    ExtraSpriteData data = ExtraSpriteData()
        ..extraInt.add(health)
        ..extraInt.add(_shieldPoints)
        ..extraFloat.add(_shieldSec)
        ..extraFloat.add(spawnIn);
    if (_killer != null) {
      data.extraString.add(_killer!.connectionId);
      data.extraString.add(_killedByMessage ?? "");
      data.extraString.add((_killedByMod ?? Mod.UNKNOWN).name);
      data.extraString.add(_deathScoreText ?? "");
    }
    if (weaponState != null) {
      Weapon w = weaponState!.getSelectedWeapon();
      data.extraFloat.add(w.untilReload);
      data.extraFloat.add(w.untilNextFire);
      data.extraInt.add(w.shotsLeft);
    }
    data.extraFloat.add(_jetPackSec);
    data.extraFloat.add(_wingsSec);
    if (weaponState != null) {
      data.extraInt
        ..add(weaponState!.unlockedWeaponsBitmask)
        ..add(weaponState!.rouletteNonce)
        ..add(weaponState!.rouletteTargetWeaponIndex)
        ..add(weaponState!.selectedWeaponIndex)
        ..add(weaponState!.rouletteBingoTier.index);
      data.extraFloat.add(weaponState!.rouletteSpinRemaining);
    }
    return data;
  }

  bool commanderToOwnerData(ExtraSpriteData data) {
    health = data.extraInt[0];
    _shieldPoints = data.extraInt[1];
    _shieldSec = data.extraFloat[0];
    spawnIn = data.extraFloat[1];
    if (data.extraString.isNotEmpty) {
      String killerId = data.extraString[0];
      _killer = world
          .network()
          .gameState
          .playerInfoByConnectionId(killerId);
      if (data.extraString.length > 1 && data.extraString[1].isNotEmpty) {
        _killedByMessage = data.extraString[1];
      }
      if (data.extraString.length > 2) {
        final String modName = data.extraString[2];
        _killedByMod = Mod.values.firstWhere(
          (m) => m.name == modName,
          orElse: () => Mod.UNKNOWN,
        );
      }
      if (data.extraString.length > 3) {
        final String? prevDeathScoreText = _deathScoreText;
        _deathScoreText =
            data.extraString[3].isNotEmpty ? data.extraString[3] : null;
        if (_deathScoreText != null && _deathScoreText != prevDeathScoreText) {
          final int? parsedScore =
              DeathClipRecorder.parseScoreFromBanner(_deathScoreText!);
          if (parsedScore != null) {
            if (_ownedByThisWorld()) {
              world.deathClipRecorder.onLocalDeathScore(
                  parsedScore, _deathScoreText!);
            }
            world.notifyDeathScoreObserved(this, parsedScore, _deathScoreText!);
          }
        }
      }
    }
    if (weaponState != null &&
        data.extraInt.length >= 6 &&
        data.extraFloat.length >= 7) {
      final int bingoIdx = data.extraInt.length >= 8 ? data.extraInt[7] : 0;
      weaponState!.applyCommanderSync(
        unlockedMask: data.extraInt[3],
        rouletteNonce: data.extraInt[4],
        rouletteTarget: data.extraInt[5],
        rouletteSpinRem: data.extraFloat[6],
        rouletteBingoIndex: bingoIdx,
      );
    }
    if (data.extraFloat.length > 3 && weaponState != null) {
      final bool weaponMatches = data.extraInt.length < 7 ||
          data.extraInt[6] == weaponState!.selectedWeaponIndex;
      if (weaponMatches) {
        Weapon w = weaponState!.getSelectedWeapon();
        w.untilReload = data.extraFloat[2];
        w.untilNextFire = data.extraFloat[3];
        w.shotsLeft = data.extraInt[2];
      }
    }
    final int jetPackIdx = weaponState != null ? 4 : 2;
    if (data.extraFloat.length > jetPackIdx) {
      final double remoteJetPackSec = data.extraFloat[jetPackIdx];
      if (remoteJetPackSec > _jetPackSec) {
        _jetPackSec = remoteJetPackSec;
      }
    }
    final int wingsIdx = jetPackIdx + 1;
    if (data.extraFloat.length > wingsIdx) {
      final double remoteWingsSec = data.extraFloat[wingsIdx];
      if (remoteWingsSec > _wingsSec) {
        _wingsSec = remoteWingsSec;
      }
    }
    return true;
  }

  void _collideWithPixelSurface(
      PixelCollidable surface, MovingSprite platform) {
    int dir = surface.collisionDirectionFor(this);
    if (dir == 0) {
      return;
    }
    if (dir & MovingSprite.DIR_BELOW == MovingSprite.DIR_BELOW) {
      onGround = true;
      _platformCarryX = platform.velocity.x;
      if (velocity.y.abs() > 1.0) {
        velocity.y = -velocity.y * BOUCHYNESS;
      } else {
        velocity.y = 0.0;
      }
      int steps = 0;
      while (steps < MovingSprite.MAX_TERRAIN_PUSH_OUT_PIXELS &&
          _hitsHorizontalRow(
              surface, (position.y + size.y - 1.0).toInt(), 1, -1)) {
        position.y--;
        steps++;
      }
    }
    if (dir & MovingSprite.DIR_ABOVE == MovingSprite.DIR_ABOVE) {
      if (velocity.y < 0) {
        velocity.y = -velocity.y * BOUCHYNESS;
      }
      int steps = 0;
      while (steps < MovingSprite.MAX_TERRAIN_PUSH_OUT_PIXELS &&
          _hitsHorizontalRow(surface, (position.y - 1.0).toInt(), 2, -4)) {
        position.y++;
        steps++;
      }
    }
    if (dir & MovingSprite.DIR_LEFT == MovingSprite.DIR_LEFT &&
        (dir & MovingSprite.DIR_BELOW) == 0) {
      if (velocity.x < 0) {
        velocity.x = -velocity.x * BOUCHYNESS;
        position.x++;
      }
    }
    if (dir & MovingSprite.DIR_RIGHT == MovingSprite.DIR_RIGHT &&
        (dir & MovingSprite.DIR_BELOW) == 0) {
      if (velocity.x > 0) {
        velocity.x = -velocity.x * BOUCHYNESS;
        position.x--;
      }
    }
  }

  bool _hitsHorizontalRow(
      PixelCollidable surface, int wy, int xInset, int widthAdj) {
    final int xStart = (position.x + xInset).toInt();
    final int xEnd = xStart + max(1, (size.x + widthAdj).toInt());
    for (int wx = xStart; wx < xEnd; wx++) {
      if (surface.isSolidAtWorld(wx, wy)) {
        return true;
      }
    }
    return false;
  }

  collide(MovingSprite? other, ByteWorld? world, int? direction) {
    if (other is PixelCollidable && other != null) {
      _collideWithPixelSurface(other as PixelCollidable, other);
      return;
    }
    if (world != null && direction != null) {
      final terrain = resolveTerrainCollision(
        world,
        direction,
        bounciness: BOUCHYNESS,
        walkableHillHeight: WALKABLE_HILL_PIXEL_HEIGHT,
      );
      if (terrain.onGround) {
        onGround = true;
      }
    }
  }

  bool inGame() {
    return info.inGame == true;
  }

  /// True while the player's own Mega Shark is still putting on its sunglasses.
  bool isImmobilizedByShark() {
    for (final int id in world.spriteIndex.spriteIds()) {
      final Sprite? s = world.spriteIndex[id];
      if (s is HunterSharkProjectile &&
          !s.remove &&
          s.owner?.networkId == networkId &&
          s.sunglassesProgress < 1.0) {
        return true;
      }
    }
    return false;
  }

  /// True while the player's own Pencil Yeti is still being drawn/flaring.
  bool _isImmobilizedByPencilYeti() {
    for (final int id in world.spriteIndex.spriteIds()) {
      final Sprite? s = world.spriteIndex[id];
      if (s is PencilYetiProjectile &&
          !s.remove &&
          s.owner?.networkId == networkId &&
          s.isInIntro) {
        return true;
      }
    }
    return false;
  }

  bool _isImmobilizedByActiveSummon() =>
      isImmobilizedByShark() || _isImmobilizedByPencilYeti();

  void triggerSpawnEffect() {
    _spawnEffectRemaining = SPAWN_EFFECT_DURATION;
    if (_ownedByThisWorld()) {
      world.playSound(Sound.SPAWN, volume: 0.90, multiPlay: true);
    } else {
      world.playSoundAtSprite(this, Sound.SPAWN, multiPlay: true);
    }
  }

  void _drawSpawnEffectBackdrop(CanvasRenderingContext2D context) {
    final double elapsed =
        (SPAWN_EFFECT_DURATION - _spawnEffectRemaining).clamp(0.0, SPAWN_EFFECT_DURATION);
    final double t = (elapsed / SPAWN_EFFECT_DURATION).clamp(0.0, 1.0);
    final Vec2 c = centerPoint();
    final double footY = position.y + size.y;

    context.save();

    // 1. Narrowing golden-cyan sky drop beam during the first 0.38s!
    if (t < 0.58) {
      final double bt = (t / 0.58).clamp(0.0, 1.0);
      final double beamAlpha = (1.0 - bt) * 0.72;
      final double halfW = (size.x * 0.62) * (1.0 - bt * 0.72);
      final CanvasGradient beamGrad =
          context.createLinearGradient(c.x, footY, c.x, footY - 125.0);
      beamGrad.addColorStop(0.0, "rgba(255, 244, 158, ${beamAlpha.toStringAsFixed(2)})");
      beamGrad.addColorStop(0.45, "rgba(110, 244, 255, ${(beamAlpha * 0.65).toStringAsFixed(2)})");
      beamGrad.addColorStop(1.0, "rgba(110, 244, 255, 0.0)");
      context.fillStyle = beamGrad;
      context.fillRect(c.x - halfW, footY - 125.0, halfW * 2.0, 125.0);
    }

    // 2. Expanding ground arrival shockwave ring at the player's feet.
    final double ringR = 10.0 + t * 42.0;
    final double ringAlpha = (1.0 - t) * 0.85;
    context.strokeStyle =
        "rgba(255, 238, 128, ${ringAlpha.toStringAsFixed(2)})".toJS;
    context.lineWidth = 3.0 * (1.0 - t * 0.6) + 0.8;
    context.beginPath();
    context.ellipse(c.x, footY - 2.0, ringR, ringR * 0.36, 0.0, 0.0, pi * 2.0);
    context.stroke();

    // Soft warm glow behind the arriving player.
    if (t < 0.65) {
      final double ga = (1.0 - t / 0.65) * 0.45;
      final CanvasGradient halo = context.createRadialGradient(
          c.x, c.y, 2.0, c.x, c.y, size.x * 0.9);
      halo.addColorStop(0.0, "rgba(255, 252, 200, ${ga.toStringAsFixed(2)})");
      halo.addColorStop(1.0, "rgba(255, 230, 110, 0.0)");
      context.fillStyle = halo;
      context.beginPath();
      context.arc(c.x, c.y, size.x * 0.9, 0.0, pi * 2.0);
      context.fill();
    }

    context.restore();
  }

  void _applySpawnPopTransform(CanvasRenderingContext2D context) {
    final double elapsed =
        (SPAWN_EFFECT_DURATION - _spawnEffectRemaining).clamp(0.0, SPAWN_EFFECT_DURATION);
    if (elapsed >= 0.44) return;
    final double p = (elapsed / 0.44).clamp(0.0, 1.0);
    // Elastic cartoon drop-squash-bounce curve!
    double sx = 1.0;
    double sy = 1.0;
    if (p < 0.32) {
      final double u = p / 0.32;
      sx = 0.56 + (1.20 - 0.56) * u;
      sy = 1.42 + (0.82 - 1.42) * u;
    } else if (p < 0.68) {
      final double u = (p - 0.32) / 0.36;
      sx = 1.20 + (0.94 - 1.20) * u;
      sy = 0.82 + (1.06 - 0.82) * u;
    } else {
      final double u = (p - 0.68) / 0.32;
      sx = 0.94 + (1.0 - 0.94) * u;
      sy = 1.06 + (1.0 - 1.06) * u;
    }
    final double pivotX = position.x + size.x * 0.5;
    final double pivotY = position.y + size.y;
    context.translate(pivotX, pivotY);
    context.scale(sx, sy);
    context.translate(-pivotX, -pivotY);
  }

  void _drawSpawnEffectForeground(CanvasRenderingContext2D context) {
    final double elapsed =
        (SPAWN_EFFECT_DURATION - _spawnEffectRemaining).clamp(0.0, SPAWN_EFFECT_DURATION);
    final double t = (elapsed / SPAWN_EFFECT_DURATION).clamp(0.0, 1.0);
    final double ease = 1.0 - pow(1.0 - t, 2.4).toDouble();
    final double alpha = (1.0 - t).clamp(0.0, 1.0);
    final Vec2 c = centerPoint();
    final double footY = position.y + size.y - 3.0;

    context.save();
    context.globalAlpha = alpha;

    // 1. Six cartoon arrival poof clouds billow outward around the feet!
    for (int i = 0; i < 6; i++) {
      final double side = i < 3 ? -1.0 : 1.0;
      final int idx = i % 3;
      final double px = c.x + side * (8.0 + idx * 7.5 + ease * (16.0 + idx * 8.0));
      final double py = footY - idx * 3.5 - ease * (6.0 + idx * 5.0);
      final double pr = (6.8 - idx * 1.1) * (1.0 - t * 0.45);
      context.fillStyle = "#fffdf2".toJS;
      context.strokeStyle = "#1a2230".toJS;
      context.lineWidth = 1.4;
      context.beginPath();
      context.arc(px, py, max(1.2, pr), 0.0, pi * 2.0);
      context.fill();
      context.stroke();
    }

    // 2. Seven twinkling 4-point cartoon stars popping outward & upward!
    for (int i = 0; i < 7; i++) {
      final double a = -pi * 0.92 + (pi * 0.84) * (i / 6.0);
      final double dist = 12.0 + ease * (28.0 + (i.isEven ? 10.0 : 0.0));
      final double sx = c.x + cos(a) * dist;
      final double sy = c.y + sin(a) * dist - ease * 10.0;
      final double sr = (4.8 - (i % 2) * 1.0) * (1.0 - t * 0.35);
      context.save();
      context.translate(sx, sy);
      context.rotate(t * 2.6 * (i.isEven ? 1.0 : -1.0));
      context.fillStyle = (i.isEven ? "#ffe44d" : "#7df9ff").toJS;
      context.strokeStyle = "#18202c".toJS;
      context.lineWidth = 1.2;
      context.beginPath();
      context.moveTo(0.0, -sr);
      context.lineTo(sr * 0.30, -sr * 0.30);
      context.lineTo(sr, 0.0);
      context.lineTo(sr * 0.30, sr * 0.30);
      context.lineTo(0.0, sr);
      context.lineTo(-sr * 0.30, sr * 0.30);
      context.lineTo(-sr, 0.0);
      context.lineTo(-sr * 0.30, -sr * 0.30);
      context.closePath();
      context.fill();
      context.stroke();
      context.restore();
    }

    context.restore();
  }

  draw(CanvasRenderingContext2D context, bool debug) {
    context.save();
    if (!inGame()) {
      this.velocity.x = 0.0;
      this.velocity.y = 0.0;
      if (rope != null) {
        rope!.remove = true;
        rope = null;
      }
      context.restore();
      return;
    }
    if (_spawnEffectRemaining > 0.0) {
      _drawSpawnEffectBackdrop(context);
    }
    if (hasWingsBoost) {
      _drawSpicyChickenWings(context);
    }
    weaponState?.draw(context);
    context.save();
    if (_spawnEffectRemaining > 0.0) {
      _applySpawnPopTransform(context);
    }
    if (isCarryingReadyPencilForDisplay()) {
      _drawCarriedPencil(context);
    } else if (!isCarryingReadySharkForDisplay() &&
        !isCarryingReadyAnvilPortalForDisplay()) {
      context.save();
      gun.draw(context, debug);
      if (weaponState?.getSelectedWeapon().mod == Mod.FROG_LASH) {
        _drawFrogMouthAttachment(context);
      }
      context.restore();
    }
    if (_shieldSec > 0) {
      context.save();
      super.draw(context, debug);
      context.restore();
      context.save();
      _shield.draw(context, debug);
      context.restore();
    } else {
      super.draw(context, debug);
    }
    if (world.network().gameState.isLeadingByAtLeast(info.connectionId, 2)) {
      final Vec2 center = centerPoint();
      drawKingCrown(
        context,
        center.x,
        center.y - size.y * 0.48,
        scale: 0.95,
        alpha: 0.72,
      );
    }
    context.restore();
    if (_spawnEffectRemaining > 0.0) {
      _drawSpawnEffectForeground(context);
    }
    if (_bingoEffectRemaining > 0.0) {
      _drawBingoAuraEffect(context);
    }
    if (_floatingNoticeRemaining > 0.0 && drawWeaponHelpers()) {
      _drawFloatingNotice(context);
    }
    if (isCarryingReadySharkForDisplay()) {
      _drawCarriedShark(context);
    }
    context.save();
    drawHealthBar(context);
    if ((_activeEmoji != null || _activeChatText != null) &&
        _emojiRemaining > 0.0) {
      _drawEmojiSpeechBubble(context);
    }
    context.restore();
    context.restore();
  }

  void _drawEmojiSpeechBubble(CanvasRenderingContext2D context) {
    final String? emoji = _activeEmoji;
    final String? chatText = _activeChatText;
    if ((emoji == null && chatText == null) || _emojiRemaining <= 0.0) {
      return;
    }
    final double totalDuration =
        chatText != null ? CHAT_BUBBLE_DURATION : EMOJI_BUBBLE_DURATION;
    final double elapsed = totalDuration - _emojiRemaining;
    final double popScale = elapsed < 0.16
        ? (0.55 + (elapsed / 0.16) * 0.55)
        : (elapsed < 0.26 ? (1.10 - ((elapsed - 0.16) / 0.10) * 0.10) : 1.0);
    final double alpha =
        _emojiRemaining < 0.35 ? (_emojiRemaining / 0.35).clamp(0.0, 1.0) : 1.0;

    final double cx = position.x + size.x * 0.5;
    final double bottomY = position.y - 20.0;
    const int maxCols = 7;
    const double cellW = 28.0;
    const double cellH = 30.0;
    const double chatLineH = 17.0;
    List<String> chatLines = const <String>[];
    double bubbleW;
    double bubbleH;
    int count = 1;
    int rows = 1;
    if (chatText != null) {
      context.font = 'bold 13px Arial, sans-serif';
      chatLines = _wrapSpeechBubbleText(context, chatText, maxLineWidth: 168.0);
      double widest = 0.0;
      for (final String line in chatLines) {
        final double w = measureTextWidth(context, line);
        if (w > widest) widest = w;
      }
      bubbleW = max(68.0, widest + 24.0);
      bubbleH = max(40.0, 14.0 + chatLines.length * chatLineH);
    } else {
      count = max(1, _emojiList.length);
      final int cols = min(count, maxCols);
      rows = (count / maxCols).ceil();
      bubbleW = max(58.0, 20.0 + cols * cellW);
      bubbleH = max(50.0, 18.0 + rows * cellH);
    }
    const double r = 14.0;

    context.save();
    context.globalAlpha = alpha;
    context.translate(cx, bottomY);
    context.scale(popScale, popScale);

    // Speech bubble body + tail pointing down toward player.
    final double x0 = -bubbleW * 0.5;
    final double y0 = -bubbleH - 10.0;
    context.beginPath();
    context.moveTo(x0 + r, y0);
    context.lineTo(x0 + bubbleW - r, y0);
    context.quadraticCurveTo(x0 + bubbleW, y0, x0 + bubbleW, y0 + r);
    context.lineTo(x0 + bubbleW, y0 + bubbleH - r);
    context.quadraticCurveTo(
        x0 + bubbleW, y0 + bubbleH, x0 + bubbleW - r, y0 + bubbleH);
    context.lineTo(8.0, y0 + bubbleH);
    context.lineTo(0.0, -1.0);
    context.lineTo(-8.0, y0 + bubbleH);
    context.lineTo(x0 + r, y0 + bubbleH);
    context.quadraticCurveTo(x0, y0 + bubbleH, x0, y0 + bubbleH - r);
    context.lineTo(x0, y0 + r);
    context.quadraticCurveTo(x0, y0, x0 + r, y0);
    context.closePath();

    context.fillStyle = "rgba(255, 255, 255, 0.96)".toJS;
    context.fill();
    context.strokeStyle = "rgba(22, 32, 48, 0.92)".toJS;
    context.lineWidth = 2.6;
    context.stroke();

    context.textAlign = "center";
    context.textBaseline = "middle";
    context.fillStyle = "#111111".toJS;
    if (chatText != null) {
      context.font = 'bold 13px Arial, sans-serif';
      final double startY =
          y0 + (bubbleH - chatLines.length * chatLineH) * 0.5 + chatLineH * 0.5;
      for (int i = 0; i < chatLines.length; i++) {
        context.fillText(chatLines[i], 0.0, startY + i * chatLineH);
      }
    } else {
      context.font = '24px Arial, sans-serif';
      // Wrap emojis at maxCols (7) per row, expanding vertically inside the bubble.
      final double startY =
          y0 + (bubbleH - rows * cellH) * 0.5 + cellH * 0.5 + 1.0;
      for (int row = 0; row < rows; row++) {
        final int startIdx = row * maxCols;
        final int endIdx = min(startIdx + maxCols, _emojiList.length);
        final int rowCols = endIdx - startIdx;
        final double rowStartX = -(rowCols - 1) * cellW * 0.5;
        for (int c = 0; c < rowCols; c++) {
          context.fillText(
              _emojiList[startIdx + c], rowStartX + c * cellW, startY + row * cellH);
        }
      }
    }
    context.restore();
  }

  static List<String> _wrapSpeechBubbleText(
    CanvasRenderingContext2D context,
    String text, {
    required double maxLineWidth,
  }) {
    final List<String> words = text.split(RegExp(r'\s+'));
    final List<String> lines = <String>[];
    String current = '';
    for (final String word in words) {
      if (word.isEmpty) continue;
      final String candidate = current.isEmpty ? word : '$current $word';
      if (measureTextWidth(context, candidate) <= maxLineWidth) {
        current = candidate;
      } else {
        if (current.isNotEmpty) {
          lines.add(current);
          current = word;
        } else {
          // Single very long token: split hard so it stays inside the bubble.
          String chunk = '';
          for (int i = 0; i < word.length; i++) {
            final String next = chunk + word[i];
            if (measureTextWidth(context, next) > maxLineWidth && chunk.isNotEmpty) {
              lines.add(chunk);
              chunk = word[i];
            } else {
              chunk = next;
            }
          }
          current = chunk;
        }
      }
    }
    if (current.isNotEmpty) {
      lines.add(current);
    }
    return lines.isEmpty ? <String>[text] : lines;
  }

  void _drawBingoAuraEffect(CanvasRenderingContext2D context) {
    final bool isSuper = _bingoEffectTier >= 2;
    final double total = max(0.2, _bingoEffectDuration);
    final double elapsed = (total - _bingoEffectRemaining).clamp(0.0, total);
    final double t = (elapsed / total).clamp(0.0, 1.0);
    final double alpha = (1.0 - t * 0.85).clamp(0.0, 1.0);
    final Vec2 c = centerPoint();

    context.save();
    context.globalAlpha = alpha;

    // 1. Expanding jackpot shockwave ring(s) around the player!
    final double ringR = size.x * 0.55 + t * (isSuper ? 78.0 : 44.0);
    context.strokeStyle =
        (isSuper ? "rgba(255, 238, 96, 0.90)" : "rgba(104, 255, 156, 0.85)")
            .toJS;
    context.lineWidth = (isSuper ? 4.2 : 3.0) * (1.0 - t * 0.65) + 0.8;
    context.beginPath();
    context.arc(c.x, c.y, ringR, 0.0, pi * 2.0);
    context.stroke();

    if (isSuper) {
      final double innerR = size.x * 0.42 + t * 52.0;
      context.strokeStyle = "rgba(96, 245, 255, 0.85)".toJS;
      context.lineWidth = 3.0 * (1.0 - t * 0.5) + 0.8;
      context.beginPath();
      context.arc(c.x, c.y, innerR, 0.0, pi * 2.0);
      context.stroke();

      final CanvasGradient halo =
          context.createRadialGradient(c.x, c.y, 4.0, c.x, c.y, size.x * 1.15);
      halo.addColorStop(0.0, "rgba(255, 244, 130, 0.42)");
      halo.addColorStop(0.55, "rgba(110, 245, 255, 0.24)");
      halo.addColorStop(1.0, "rgba(255, 110, 236, 0.0)");
      context.fillStyle = halo;
      context.beginPath();
      context.arc(c.x, c.y, size.x * 1.15, 0.0, pi * 2.0);
      context.fill();
    }

    // 2. Orbiting / rising stars around the player.
    final int count = isSuper ? 8 : 5;
    for (int i = 0; i < count; i++) {
      final double a = (i / count) * pi * 2.0 + elapsed * (isSuper ? 5.2 : 3.4);
      final double orbitR = size.x * 0.72 + (isSuper ? 10.0 * sin(elapsed * 8.0 + i) : 4.0);
      final double sx = c.x + cos(a) * orbitR;
      final double sy = c.y + sin(a) * orbitR * 0.75 - t * 14.0;
      final double sr = isSuper ? 5.2 : 4.0;
      context.fillStyle = (isSuper
              ? (i.isEven ? "#ffe96b" : "#7df9ff")
              : "#7dff9e")
          .toJS;
      context.beginPath();
      for (int p = 0; p < 8; p++) {
        final double pa = p * pi / 4.0;
        final double pr = p.isEven ? sr : sr * 0.34;
        if (p == 0) {
          context.moveTo(sx + cos(pa) * pr, sy + sin(pa) * pr);
        } else {
          context.lineTo(sx + cos(pa) * pr, sy + sin(pa) * pr);
        }
      }
      context.closePath();
      context.fill();
    }

    // 3. Floating world-space comic callout above remote players so opponents see it too!
    if (!_ownedByThisWorld() && isSuper) {
      const String badge = "⚡ SUPERBINGO! ⚡";
      context.font = '900 12px "Trebuchet MS", Arial, sans-serif';
      context.textAlign = "center";
      context.textBaseline = "middle";
      context.strokeStyle = "#101824".toJS;
      context.lineWidth = 3.2;
      final double labelY = position.y - 18.0 - t * 16.0;
      context.strokeText(badge, c.x, labelY);
      context.fillStyle = "#fff066".toJS;
      context.fillText(badge, c.x, labelY);
    }

    context.restore();
  }

  void _drawFloatingNotice(CanvasRenderingContext2D context) {
    final double total = max(0.2, _floatingNoticeDuration);
    final double elapsed = (total - _floatingNoticeRemaining).clamp(0.0, total);
    final double t = (elapsed / total).clamp(0.0, 1.0);
    final double alpha =
        t < 0.7 ? 1.0 : ((1.0 - t) / 0.3).clamp(0.0, 1.0);
    final Vec2 c = centerPoint();
    final double labelY = position.y - 20.0 - t * 12.0;

    context.save();
    context.globalAlpha = alpha;
    context.font = '800 18px "Trebuchet MS", Arial, sans-serif';
    context.textAlign = "center";
    context.textBaseline = "middle";
    context.strokeStyle = "#101824".toJS;
    context.lineWidth = 4.2;
    context.strokeText(_floatingNoticeText, c.x, labelY);
    context.fillStyle = _floatingNoticeColor.toJS;
    context.fillText(_floatingNoticeText, c.x, labelY);
    context.restore();
  }

  bool drawHealthBar(CanvasRenderingContext2D context) {
    if (!_ownedByThisWorld()) {
      return false;
    }
    if (shieldPoints <= 0 && health == MAX_HEALTH) {
      // Don't draw if max health.
      return true;
    }
    final double barWidth = size.x + 18.0;
    final double barX = position.x + (size.x - barWidth) * 0.5;
    final double barY = position.y + size.y + 8.0;
    final double healthHeight = 9.5;
    final double healthFrac = (health / MAX_HEALTH).clamp(0.0, 1.0);

    // Pick juicy cartoon health fill colors based on remaining HP.
    final String topColor;
    final String bottomColor;
    if (healthFrac > 0.55) {
      topColor = "#7dff74";
      bottomColor = "#20bd42";
    } else if (healthFrac > 0.25) {
      topColor = "#ffe252";
      bottomColor = "#eb8614";
    } else {
      topColor = "#ff6b6b";
      bottomColor = "#d41e32";
    }

    context.save();
    context.globalAlpha = 0.94;
    _drawCartoonStatusBar(
      context,
      x: barX,
      y: barY,
      width: barWidth,
      height: healthHeight,
      fraction: healthFrac,
      fillTop: topColor,
      fillBottom: bottomColor,
    );

    if (_shieldPoints > 0) {
      final double shieldHeight = 8.0;
      final double shieldY = barY + healthHeight + 3.5;
      final double shieldFrac = (_shieldPoints / MAX_SHIELD).clamp(0.0, 1.0);

      // Subtle electric-cyan outer glow behind the shield bar.
      context.fillStyle = "rgba(86, 232, 255, 0.30)".toJS;
      context.beginPath();
      context.roundRect(
        barX - 2.0,
        shieldY - 2.0,
        barWidth + 4.0,
        shieldHeight + 4.0,
        ((shieldHeight + 4.0) * 0.5).toJS,
      );
      context.fill();

      _drawCartoonStatusBar(
        context,
        x: barX,
        y: shieldY,
        width: barWidth,
        height: shieldHeight,
        fraction: shieldFrac,
        fillTop: "#8ef6ff",
        fillBottom: "#1e90ff",
      );
    }

    context.restore();
    return true;
  }

  void _drawCartoonStatusBar(
    CanvasRenderingContext2D context, {
    required double x,
    required double y,
    required double width,
    required double height,
    required double fraction,
    required String fillTop,
    required String fillBottom,
  }) {
    final double radius = height * 0.5;

    // Cartoon drop shadow.
    context.fillStyle = "rgba(10, 16, 26, 0.45)".toJS;
    context.beginPath();
    context.roundRect(x + 1.4, y + 1.8, width, height, radius.toJS);
    context.fill();

    // Recessed dark trough.
    context.fillStyle = "rgba(18, 24, 36, 0.88)".toJS;
    context.beginPath();
    context.roundRect(x, y, width, height, radius.toJS);
    context.fill();

    // Clipped glossy fill gradient.
    if (fraction > 0.0) {
      context.save();
      context.beginPath();
      context.roundRect(x, y, width, height, radius.toJS);
      context.clip();

      final double fillW = width * fraction;
      final CanvasGradient grad = context.createLinearGradient(0, y, 0, y + height);
      grad.addColorStop(0.0, fillTop);
      grad.addColorStop(1.0, fillBottom);
      context.fillStyle = grad;
      context.fillRect(x, y, fillW, height);

      // Glossy top cartoon highlight strip.
      context.fillStyle = "rgba(255, 255, 255, 0.36)".toJS;
      context.fillRect(x, y + 0.8, fillW, height * 0.38);
      context.restore();
    }

    // Subtle quarter-segment divider ticks for quick readability.
    context.strokeStyle = "rgba(12, 18, 28, 0.35)".toJS;
    context.lineWidth = 1.0;
    for (int i = 1; i < 4; i++) {
      final double tx = x + width * (i * 0.25);
      context.beginPath();
      context.moveTo(tx, y + 1.5);
      context.lineTo(tx, y + height - 1.5);
      context.stroke();
    }

    // Crisp cartoon dark ink border.
    context.strokeStyle = "#121b28".toJS;
    context.lineWidth = 2.0;
    context.beginPath();
    context.roundRect(x, y, width, height, radius.toJS);
    context.stroke();
  }

  bool _ownedByThisWorld() {
    return info.connectionId == world.network().peer.getId();
  }

  bool _isLocallyControlled() {
    return _ownedByThisWorld() ||
        (Bot.isLocalBotConnectionId(info.connectionId) &&
            world.network().isCommander());
  }

  bool _updatePosition = false;

  bool maybeRespawn(double duration) {
    if (_isLocallyControlled()) {
      if (!inGame() && spawnIn < RESPAWN_TIME / 2) {
        if (_updatePosition) {
          position = findPlayerSpawnPoint(world, size, info);
          _updatePosition = false;
          _deathScoreText = null;
        }
      } else {
        _updatePosition = true;
      }
    }
    if (!world.network().isCommander()) {
      return false;
    }
    if (!inGame() && !world.network().getGameState().hasWinner()) {
      spawnIn -= duration;
      if (spawnIn < 0) {
        velocity = new Vec2();
        world.displayHudMessageAndSendToNetwork("${info.name} is back!");
        world.network().gameState.markAsUrgent();
        info.inGame = true;
        collision = true;
        health = MAX_HEALTH;
        _deathScoreText = null;
        world.deathScoreReporter()?.recordSpawn(playerId: info.connectionId);
      }
    }
    return true;
  }

  void _updateAnimationFrame(double duration) {
    if (frames >= 4) {
      if (!onGround) {
        _walkAnimTime = 0.0;
        this.frameIndex = velocity.y < 0.0 ? min(2, frames - 1) : min(3, frames - 1);
      } else if (velocity.x.abs() < 10.0) {
        _walkAnimTime = 0.0;
        this.frameIndex = 0;
      } else {
        _walkAnimTime = advanceWalkAnimTime(
          _walkAnimTime,
          duration,
          speedX: velocity.x,
          frameCount: frames,
        );
        this.frameIndex =
            walkFrameIndexForTime(_walkAnimTime, frameCount: frames);
      }
      return;
    }
    if (velocity.x.abs() < 10.0) {
      this.frameIndex = 0;
    }
  }

  frame(double duration, int frames, [Vec2? gravity]) {
    maybeRespawn(duration);
    final bool hasCollisionAuthority =
        world.network().isCommander() || _ownedByThisWorld();
    final bool nowInGame =
        inGame() && !world.network().getGameState().hasWinner();
    if (nowInGame &&
        (!_wasInGame || (hasCollisionAuthority && !_wasCollisionAuthority))) {
      if (hasCollisionAuthority) {
        collision = true;
      }
      if (!_wasInGame) {
        if (health <= 0) {
          health = MAX_HEALTH;
        }
        triggerSpawnEffect();
      }
    }
    _wasInGame = nowInGame;
    _wasCollisionAuthority = hasCollisionAuthority;
    if (_spawnEffectRemaining > 0.0) {
      _spawnEffectRemaining = max(0.0, _spawnEffectRemaining - duration);
    }
    if (_bingoEffectRemaining > 0.0) {
      _bingoEffectRemaining = max(0.0, _bingoEffectRemaining - duration);
    }
    if (_emojiRemaining > 0.0) {
      _emojiRemaining = max(0.0, _emojiRemaining - duration);
      if (_emojiRemaining == 0.0) {
        _activeEmoji = null;
        _activeChatText = null;
        _emojiList.clear();
      }
    }
    if (_floatingNoticeRemaining > 0.0) {
      _floatingNoticeRemaining =
          max(0.0, _floatingNoticeRemaining - duration);
    }
    if (joinScoreScreenRemaining > 0.0) {
      joinScoreScreenRemaining = max(0.0, joinScoreScreenRemaining - duration);
    }
    final bool immobilized = !inGame() || _isImmobilizedByActiveSummon();
    if (immobilized) {
      velocity = Vec2.ZERO;
      acceleration = Vec2.ZERO;
    }
    checkControlKeys(duration);
    checkShouldFire();
    if (_isLocallyControlled()) {
      getKeyState().clearLatchedKeys();
    }
    if (!immobilized && _platformCarryX != 0.0) {
      position.x += _platformCarryX * duration;
      _platformCarryX = 0.0;
    }
    super.frame(duration, frames, immobilized ? null : gravity);
    gun.frame(duration, frames, gravity);
    _shield.frame(duration, frames, gravity);
    _shieldSec -= duration;
    final double prevJet = _jetPackSec;
    final double prevWings = _wingsSec;
    _jetPackSec -= duration;
    _wingsSec -= duration;
    if (world.network().isCommander() && inGame() && !onGround) {
      if (prevJet > 0.0 && _jetPackSec <= 0.0) {
        world.deathScoreReporter()?.recordFlightFuelEmpty(
              playerId: info.connectionId,
              detail: 'jetpack',
            );
      }
      if (prevWings > 0.0 && _wingsSec <= 0.0) {
        world.deathScoreReporter()?.recordFlightFuelEmpty(
              playerId: info.connectionId,
              detail: 'wings',
            );
      }
    }
    if (_wingsSec > 0.0) {
      final double flapSpeed = !onGround || velocity.x.abs() > 40.0 ? 18.0 : 8.5;
      _wingsAnimTime += duration * flapSpeed;
    }
    _nextDamageAnimation -= duration;
    weaponState?.think(duration);
    _updateAnimationFrame(duration);
    if (world.network().isCommander() &&
        inGame() &&
        world.byteWorld.byteWorldReady() &&
        position.y + size.y >= world.byteWorld.height - 6.0) {
      final ParsedGeneratedMap? activeMap =
          parseGeneratedMapName(
                  world.network().getGameState().gameStateProto.mapName) ??
              parseGeneratedMapName(world.loader.selectedWorldName());
      if (activeMap?.theme.id == WorldThemeId.ocean) {
        world.playSoundAtSprite(this, Sound.WATER_POP, multiPlay: true);
        takeDamage(health + _shieldPoints + 100, this, Mod.DROWNING);
      } else if (activeMap?.theme.id == WorldThemeId.volcano) {
        world.playSoundAtSprite(this, Sound.LAVA_SIZZLE, multiPlay: true);
        takeDamage(health + _shieldPoints + 100, this, Mod.LAVA);
      }
    }
  }

  /**
   * return true
   */
  bool checkControlKeys(double duration) {
    if (!_isLocallyControlled()) {
      return false;
    }
    if (!inGame()) {
      return true;
    }
    if (_isImmobilizedByActiveSummon()) {
      velocity = Vec2.ZERO;
      acceleration = Vec2.ZERO;
      if (_jetParticles != null) {
        _jetParticles!.remove = true;
        _jetParticles = null;
      }
      return true;
    }
    double? left = keyIsDownStrength("Left");
    double? right = keyIsDownStrength("Right");
    double? aimUp = keyIsDownStrength("Aim up");
    double? aimDown = keyIsDownStrength("Aim down");

    _applyVel(right, left);

    if (keyIsDown("Jump") && rope != null) {
      world.removeSprite(rope!.networkId!);
      rope = null;
    }

    if (_jetPackSec <= 0 || !keyIsDown("Jump")) {
      if (_jetParticles != null) {
        _jetParticles!.remove = true;
        _jetParticles = null;
      }
    }

    if (keyIsDown("Jump")) {
      _dismissWeaponSelectorOnActionIfTouch();
      if (_jetPackSec > 0) {
        velocity.y -= 700 * duration;
        if (_jetParticles != null && _jetParticles!.remove) {
          _jetParticles = null;
        }
        if (_jetParticles == null) {
          _jetParticles = new Particles(weaponState!.world,
              this, new Vec2.copy(this.position), new Vec2(0, velocity.y + 50),
              followOffset: new Vec2(0, size.y / 2), radius: 10.0, count: 10,
              lifeTime: 10, spriteLifeTime: Sprite.UNLIMITED_LIFETIME,
              shrinkPerStep: 0.8, particleType:  ParticleEffects_ParticleType.SODA);
          _jetParticles!.sendToNetwork = true;
          _jetParticles!.spawn_sound = Sound.FIZZ;
          world.addSprite(_jetParticles!);
        }
      } else if (onGround) {
        final double jumpMult = hasWingsBoost ? sqrt(2) : 1.0;
        velocity.y += JUMP_VELOCITY * jumpMult;
        world.playSoundAtSprite(this, Sound.JUMP);
        onGround = false;
      }
    }

    if (aimUp != null) {
      _gunUp(duration * aimUp);
    } else if (aimDown != null) {
      _gunDown(duration * aimDown);
    }

    if (keyIsDown("Rope")) {
      _dismissWeaponSelectorOnActionIfTouch();
      _fireRope();
    }

    if (_mobileControls != null) {
      Point<int>? delta = _mobileControls!.getTouchDeltaForButton();
      if (_mobileControls!.buttonIsDown()) {
        if (_gunAngleTouchLock == null) {
          _gunAngleTouchLock = gun.angle;
        }
        if (delta != null) {
          checkMobileControls(delta.x, delta.y);
        }
      } else {
        _gunAngleTouchLock = null;
      }
      if (_mobileControls!.buttonIsDown(MobileControls.WEAPON_SELECT_BUTTON)) {
        Point<int>? delta = _mobileControls!
            .getTouchDeltaForButton(MobileControls.WEAPON_SELECT_BUTTON);
        if (delta != null &&
            (delta.x * delta.x + delta.y * delta.y) >= 18 * 18) {
          final Point<int> btnCenter = _mobileControls!
              .buttonLocation(MobileControls.WEAPON_SELECT_BUTTON);
          weaponState?.selectWeaponAtScreenPoint(
            Point<int>(btnCenter.x - delta.x, btnCenter.y - delta.y),
            btnCenter,
          );
        }
      }
    }
    return true;
  }

  int extraSendFlags() {
   return 0;
  }

  void _applyVel(double? right, double? left) {
    final double speedMult = hasWingsBoost ? 1.7 : 1.0;
    final double walkAccel = WALK_ACCELERATION_SPEED * speedMult;
    final double maxWalk = MAX_WALK_SPEED * speedMult;
    if (left != null) {
      if (velocity.x > -maxWalk * left) {
        velocity.x -= walkAccel * left;
      }
      if (velocity.x < -maxWalk * left) {
        velocity.x = -maxWalk * left;
      }
      if (velocity.x < -maxWalk) {
        velocity.x = -maxWalk;
      }
      if (angle < pi * 2) {
        gun.angle -= (gun.angle + pi / 2) * 2;
        if (_gunAngleTouchLock != null) {
          _gunAngleTouchLock = _gunAngleTouchLock! - (_gunAngleTouchLock! + pi / 2) * 2;
        }
        angle = pi * 2 + 0.01;
      }
    } else if (right != null) {
      if (velocity.x < maxWalk * right) {
        velocity.x += walkAccel * right;
      }
      if (velocity.x > maxWalk * right) {
        velocity.x = maxWalk * right;
      }
      if (velocity.x > maxWalk) {
        velocity.x = maxWalk;
      }
      if (angle != 0.0) {
        angle = 0.0;
        gun.angle -= (gun.angle + pi / 2) * 2;
        if (_gunAngleTouchLock != null) {
          _gunAngleTouchLock = _gunAngleTouchLock! - (_gunAngleTouchLock! + pi / 2) * 2;
        }
      }
    } else {
      velocity.x = velocity.x * 0.94;
    }
  }

  bool checkMobileControls(int xD, yD) {
    if (angle != 0.0) {
      gun.angle = _gunAngleTouchLock! + (yD * 0.02);
      if (gun.angle > -pi / 2) {
        gun.angle = -pi / 2;
      }
      if (gun.angle < -(pi + pi / 3)) {
        gun.angle = -(pi + pi / 3);
      }
    } else {
      gun.angle = _gunAngleTouchLock! - (yD * 0.02);
      if (gun.angle > pi / 3) {
        gun.angle = pi / 3;
      }
      if (gun.angle < -pi / 2) {
        gun.angle = -pi / 2;
      }
    }

    const int moveDeadzonePx = 12;
    if (xD > moveDeadzonePx) {
      _applyVel(null, ((xD.abs() - moveDeadzonePx) / 36.0).clamp(0.0, 1.0));
    } else if (xD < -moveDeadzonePx) {
      _applyVel(((xD.abs() - moveDeadzonePx) / 36.0).clamp(0.0, 1.0), null);
    } else {
      _applyVel(null, null);
    }
    return true;
  }

  void _dismissWeaponSelectorOnActionIfTouch() {
    if (_mobileControls?.isTouchSupported == true &&
        weaponState != null &&
        weaponState!.changeTime > 0) {
      weaponState!.changeTime = 0.0;
    }
  }

  bool checkShouldFire() {
    if (!world.network().isCommander()) {
      return false;
    }
    if (keyIsDown("Fire") && inGame()) {
      _dismissWeaponSelectorOnActionIfTouch();
      weaponState?.fire();
    }
    return true;
  }

  void _gunDown(double duration) {
    if (angle != 0.0) {
      gun.angle -= duration * AIM_SPEED;
      if (gun.angle < -(pi + pi / 3)) {
        gun.angle = -(pi + pi / 3);
      }
    } else {
      gun.angle += duration * AIM_SPEED;
      if (gun.angle > pi / 3) {
        gun.angle = pi / 3;
      }
    }
  }

  void _gunUp(double duration) {
    // Diffent if facing left or right.
    if (angle != 0.0) {
      gun.angle += duration * AIM_SPEED;
      if (gun.angle > -pi / 2) {
        gun.angle = -pi / 2;
      }
    } else {
      gun.angle -= duration * AIM_SPEED;
      if (gun.angle < -pi / 2) {
        gun.angle = -pi / 2;
      }
    }
  }

  void _fireRope() {
    world.playSoundAtSprite(this, Sound.WHIP);
    if (rope != null) {
      world.removeSprite(rope!.networkId!);
    }
    rope = new Rope.createWithOwner(this.world, this, this.gun.angle, 600.0);
    world.addSprite(rope!);
  }

  bool takesDamage(Mod mod) {
    return collision;
  }

  void takeDamage(int damage, LocalPlayerSprite inflictor, Mod mod) {
    if (world.network().isCommander()) {
      final int prevPool = max(0, health) + max(0, _shieldPoints);
      if (_shieldPoints > 0) {
        _shieldSec = 0.8;
        _shieldPoints -= damage;
        if (_shieldPoints < 0) {
          health += _shieldPoints;
          _shieldPoints = 0;
          _shieldSec = 0.0;
        }
      } else {
        health -= damage;
      }
      final PlayerInfoProto attackerInfo = inflictor == this
          ? info
          : ((inflictor.networkId != null
                  ? world
                      .network()
                      .gameState
                      .maybePlayerInfoBySpriteId(inflictor.networkId!)
                  : null) ??
              inflictor.info);
      final int dealtToOther = min(damage, prevPool);
      if (dealtToOther > 0 &&
          inflictor != this &&
          inflictor.info.connectionId != info.connectionId) {
        attackerInfo.recordDamageDealt(dealtToOther);
      }
      final bool shieldBrokeNow =
          prevPool > 0 && _shieldPoints <= 0 && damage > 0;
      if (damage > 0) {
        world.deathScoreReporter()?.recordDamage(
              victimId: info.connectionId,
              sourceId: attackerInfo.connectionId,
              mod: mod,
              damage: damage,
              shieldBroken: shieldBrokeNow,
              wasAirborne: !onGround,
              speed: velocity.sum(),
              isSelfDamage:
                  inflictor == this || attackerInfo.connectionId == info.connectionId,
            );
        if (health > 0 &&
            health <= DeathScoreReporter.NEAR_DEATH_HP_THRESHOLD &&
            _shieldPoints <= 0) {
          world.deathScoreReporter()?.recordNearDeath(
                victimId: info.connectionId,
                sourceId: attackerInfo.connectionId,
                mod: mod,
              );
        }
      }
      if (health <= 0) {
        world
            .network()
            .gameState
            .markAsUrgent();
        info.deaths++;
        info.inGame = false;
        collision = false;
        _killer = world
            .network()
            .gameState
            .playerInfoBySpriteId(inflictor.networkId!);
        final DeathScoreReport? deathReport =
            world.deathScoreReporter()?.evaluateDeath(
                  victimId: info.connectionId,
                  killerId: _killer?.connectionId ?? attackerInfo.connectionId,
                  killingMod: mod,
                  killingDamage: damage,
                  wasRouletteSpinning: weaponState?.isRouletteSpinning ?? false,
                  killerDead: _killer != null && _killer != info && !_killer!.inGame,
                );
        _deathScoreText = deathReport?.formatDeathBanner();
        if (deathReport != null) {
          info.recordDeathScore(deathReport.score);
          if (_ownedByThisWorld()) {
            world.deathClipRecorder.onLocalDeathScore(
                deathReport.score, _deathScoreText!);
          }
          world.notifyDeathScoreObserved(
              this, deathReport.score, _deathScoreText!);
        }
        if (_killer != null && _killer != info) {
          _killer!.score++;
          _killer!.recordKillWithMod(mod.index);
          world.gaReporter().reportEvent("weapon_kill", "Balance", 1, mod.name);
          world.checkWinner(killer!);
        }
        spawnIn = RESPAWN_TIME;
        _killedByMod = mod;
        _deathMessage(mod);
        if (mod != Mod.PENCIL_YETI) {
          _addDeathParticles();
        }
      } else if (_shieldPoints <= 0) {
        _addDamageParticles();
      }
    }
  }

  void _addDeathParticles() {
    int blood = world.config().getInt(ConfigParam.BLOOD);
    bool bloodEnabled = blood > 0;
    String killerId =
        (_killer != null && _killer != info) ? _killer!.connectionId : "";
    PlayerDeathEffect effect = PlayerDeathEffect.create(
      world,
      this,
      bloodEnabled: bloodEnabled,
      bloodCount: bloodEnabled ? blood : 0,
      killerConnectionId: killerId,
    );
    world.addSprite(effect);
  }

  void _addDamageParticles() {
    if (_nextDamageAnimation < 0) {
      int blood = world.config().getInt(ConfigParam.BLOOD);
      int countLifeTime = blood > 0 ? blood : 120;
      final double lod = world.effectiveDetailScale;
      final int scaledCount = max(3, ((countLifeTime / 10) * lod).round());
      Particles p = Particles(
          world,
          null,
          centerPoint(),
          Vec2(200, 300),
          radius: 8.0,
          count: scaledCount,
          lifeTime: (countLifeTime / 2).toInt(),
          shrinkPerStep: 0.3,
          particleType: blood > 0 ?
              ParticleEffects_ParticleType.BLOOD :
              ParticleEffects_ParticleType.CONFETTI);
      p.sendToNetwork = true;
      world.addSprite(p);
      world.playSoundAtSprite(this, Sound.OW);
      _nextDamageAnimation = 0.3;
    }
  }

  void _deathMessage(Mod mod) {
    if (_killer != null) {
      if (_killer == info) {
        final String message = selfKillMessage(info.name, mod);
        _killedByMessage = message;
        world.displayHudMessageAndSendToNetwork(message);
        world
            .gaReporter()
            .reportEvent("weapon_self_kill", "Balance", 1, mod.name);
      } else {
        final String message = killedMessage(info.name, killer!.name, mod);
        _killedByMessage = message;
        world.displayHudMessageAndSendToNetwork(message);
      }
    } else {
      final String message = "${info.name} went poof!";
      _killedByMessage = message;
      world.displayHudMessageAndSendToNetwork(message);
    }
  }

  KeyState getKeyState() {
    KeyState? keyState = world.network().getGameState().getKeyStateFor(info.connectionId);
    if (keyState == null) {
      throw "No keystate for ${info.connectionId} in world ${world}";
    }
    return keyState;
  }

  bool listenFor(String key, dynamic f) {
    assert(getControls().containsKey(key));
    getKeyState().registerListener(getControls()[key]!, f);
    return true;
  }

  bool keyIsDown(String key) {
    assert(getControls().containsKey(key));
    return getKeyState().keyDownOrLatched(getControls()[key]!);
  }

  double? keyIsDownStrength(String key) {
    assert(getControls().containsKey(key));
    return getKeyState().keyIsDownStrength(getControls()[key]!);
  }

  ExtraSpriteData addExtraNetworkData() {
    ExtraSpriteData data = ExtraSpriteData()
      ..extraFloat.add(gun.angle)
      ..extraInt.add(weaponState!.selectedWeaponIndex)
      ..extraBool.add(weaponState?.isCarryingReadyShark() ?? false)
      ..extraBool.add(weaponState?.isCarryingReadyPencil() ?? false)
      ..extraBool.add(weaponState?.isCarryingReadyAnvilPortal() ?? false);
    if (world.network().isCommander()) {
      data.extraInt
        ..add(health)
        ..add(_shieldPoints);
      data.extraFloat
        ..add(_shieldSec)
        ..add(_jetPackSec);
      if (weaponState != null) {
        final Weapon selected = weaponState!.getSelectedWeapon();
        data.extraInt
          ..add(weaponState!.unlockedWeaponsBitmask)
          ..add(weaponState!.rouletteNonce)
          ..add(weaponState!.rouletteTargetWeaponIndex)
          ..add(weaponState!.rouletteBingoTier.index)
          ..add(selected.shotsLeft);
        data.extraFloat
          ..add(weaponState!.rouletteSpinRemaining)
          ..add(spawnIn)
          ..add(selected.untilReload)
          ..add(_wingsSec);
      } else {
        data.extraFloat
          ..add(spawnIn)
          ..add(_wingsSec);
      }
    } else if (weaponState != null) {
      data.extraInt.add(weaponState!.completedRouletteNonce);
    }
    return data;
  }

  void parseExtraNetworkData(ExtraSpriteData data) {
    final double incomingGunAngle = data.extraFloat[0];
    // Even though the gun is always rendered attached to the player, its aim angle
    // arrives via extraFloat[0] and still needs snapshot interpolation/extrapolation.
    if (!_ownedByThisWorld()) {
      gun.pushAngleSnapshot(incomingGunAngle);
    } else {
      gun.angle = incomingGunAngle;
    }
    if (data.extraBool.isNotEmpty) {
      _remoteCarryingReadyShark = data.extraBool[0];
    }
    if (data.extraBool.length > 1) {
      _remoteCarryingReadyPencil = data.extraBool[1];
    }
    if (data.extraBool.length > 2) {
      _remoteCarryingReadyAnvilPortal = data.extraBool[2];
    }
    if (weaponState != null &&
        data.extraInt.length >= 6 &&
        data.extraFloat.length >= 4 &&
        !world.network().isCommander()) {
      final int bingoIdx = data.extraInt.length >= 7 ? data.extraInt[6] : 0;
      weaponState!.applyCommanderSync(
        unlockedMask: data.extraInt[3],
        rouletteNonce: data.extraInt[4],
        rouletteTarget: data.extraInt[5],
        rouletteSpinRem: data.extraFloat[3],
        rouletteBingoIndex: bingoIdx,
      );
    }
    if (weaponState != null) {
      if (!_ownedByThisWorld()) {
        final int requestedIdx = data.extraInt[0];
        if (!world.network().isCommander()) {
          weaponState!.selectedWeaponIndex = requestedIdx;
        } else {
          final int clientCompletedNonce =
              data.extraInt.length >= 2 ? data.extraInt[1] : 0;
          final bool clientCaughtUpWithRoulette =
              !weaponState!.isRouletteSpinning &&
              clientCompletedNonce >= weaponState!.completedRouletteNonce;
          if (clientCaughtUpWithRoulette &&
              weaponState!.isWeaponAvailable(requestedIdx)) {
            weaponState!.selectedWeaponIndex = requestedIdx;
          }
        }
      }
    }
    if (!world.network().isCommander() &&
        data.extraInt.length >= 3 &&
        data.extraFloat.length >= 2) {
      health = data.extraInt[1];
      _shieldPoints = data.extraInt[2];
      _shieldSec = data.extraFloat[1];
      if (data.extraFloat.length > 2 && !_ownedByThisWorld()) {
        _jetPackSec = data.extraFloat[2];
      }
      // Keep spawnIn synced across all peers so a dead player still respawns after command transfer.
      final int spawnInIdx = weaponState != null ? 4 : 3;
      if (data.extraFloat.length > spawnInIdx) {
        spawnIn = data.extraFloat[spawnInIdx];
      }
      // Sync selected weapon ammo and reload timer across all peers so command transfer preserves them.
      if (weaponState != null &&
          data.extraInt.length >= 8 &&
          data.extraFloat.length >= 6) {
        final Weapon selected = weaponState!.getSelectedWeapon();
        selected.shotsLeft = data.extraInt[7];
        selected.untilReload = data.extraFloat[5];
      }
      final int wingsIdx = weaponState != null ? 6 : 4;
      if (data.extraFloat.length > wingsIdx) {
        final double remoteWingsSec = data.extraFloat[wingsIdx];
        if (!_ownedByThisWorld() || remoteWingsSec > _wingsSec) {
          _wingsSec = remoteWingsSec;
        }
      }
    }
  }

  bool _carryingFlagForDisplay(
    bool? remoteFlag,
    bool Function(WeaponState) localCheck,
  ) {
    if (_ownedByThisWorld()) {
      return weaponState != null && localCheck(weaponState!);
    }
    if (remoteFlag != null) {
      return remoteFlag;
    }
    return weaponState != null && localCheck(weaponState!);
  }

  bool isCarryingReadySharkForDisplay() => _carryingFlagForDisplay(
      _remoteCarryingReadyShark, (ws) => ws.isCarryingReadyShark());

  bool isCarryingReadyPencilForDisplay() => _carryingFlagForDisplay(
      _remoteCarryingReadyPencil, (ws) => ws.isCarryingReadyPencil());

  bool isCarryingReadyAnvilPortalForDisplay() => _carryingFlagForDisplay(
      _remoteCarryingReadyAnvilPortal, (ws) => ws.isCarryingReadyAnvilPortal());

  void _drawFrogMouthAttachment(CanvasRenderingContext2D context) {
    final Vec2 gCenter = gun.centerPoint();
    final double muzzleDist = gun.size.x * 0.42;
    context.save();
    context.translate(gCenter.x, gCenter.y);
    context.rotate(gun.angle);
    if (cos(gun.angle) < 0) {
      context.scale(1.0, -1.0);
    }
    context.translate(muzzleDist, 0.0);

    // Green frog snout / lips at the front of the weapon.
    context.fillStyle = "#34c759".toJS;
    context.strokeStyle = "#14532d".toJS;
    context.lineWidth = 1.8;
    context.beginPath();
    context.ellipse(0.0, 0.0, 7.5, 6.2, 0.0, 0.0, pi * 2.0);
    context.fill();
    context.stroke();

    // Open mouth cavity + peek of pink tongue ready to lash.
    context.fillStyle = "#4a0e24".toJS;
    context.beginPath();
    context.ellipse(3.0, 0.5, 4.2, 3.2, 0.0, 0.0, pi * 2.0);
    context.fill();
    context.fillStyle = "#ff6fa3".toJS;
    context.beginPath();
    context.ellipse(4.2, 0.8, 2.8, 1.9, 0.0, 0.0, pi * 2.0);
    context.fill();

    // Cute frog eye bump on top of the snout.
    context.fillStyle = "#34c759".toJS;
    context.beginPath();
    context.arc(-1.5, -5.8, 3.4, 0.0, pi * 2.0);
    context.fill();
    context.stroke();
    context.fillStyle = "#fde047".toJS;
    context.beginPath();
    context.arc(-1.5, -5.8, 2.1, 0.0, pi * 2.0);
    context.fill();
    context.fillStyle = "#0f172a".toJS;
    context.beginPath();
    context.arc(-0.9, -5.8, 1.0, 0.0, pi * 2.0);
    context.fill();

    context.restore();
  }

  void _drawCarriedPencil(CanvasRenderingContext2D context) {
    final Vec2 c = centerPoint();
    final double tipX = c.x + cos(gun.angle) * 34.0;
    final double tipY = c.y + sin(gun.angle) * 34.0;
    context.save();
    context.translate(tipX, tipY);
    context.scale(1.275, 1.275);
    PencilYetiProjectile.drawWoodenPencil(
      context,
      0.0,
      0.0,
      angleOffset: gun.angle + pi + 0.68,
    );
    context.restore();
  }

  void _drawCarriedShark(CanvasRenderingContext2D context) {
    final Vec2 c = centerPoint();
    final bool facingLeft = cos(gun.angle) < 0.0;
    const double sharkW = 46.0;
    const double sharkH = 34.0;
    final double rawTilt = atan2(sin(gun.angle), cos(gun.angle).abs());
    final double aimTilt = (rawTilt * 0.25).clamp(-0.28, 0.28);

    context.save();
    // Mounted directly on the player's shoulder (no floating gap, no gun visible).
    context.translate(c.x + (facingLeft ? -2.0 : 2.0), position.y + 4.0);
    if (!facingLeft) {
      context.scale(-1.0, 1.0);
    }
    context.rotate(-aimTilt);
    final ImageIndex imgIdx = world.imageIndex();
    final int? sharkId = imgIdx.imageByName["shark.png"];
    if (sharkId != null && sharkId >= 0 && sharkId < imgIdx.images.length) {
      final HTMLImageElement sharkImg = imgIdx.getImageById(sharkId);
      if (sharkImg.width > 0 && sharkImg.height > 0) {
        final double srcW = HunterSharkProjectile.frameWidthForImage(sharkImg);
        final bool isSheet = sharkImg.width >= sharkImg.height * 3;
        // Before firing, draw the bare-eyes frame without sunglasses; the shark puts them on after launch.
        final double sx =
            isSheet ? HunterSharkProjectile.BARE_EYES_FRAME * srcW : 0.0;
        context.drawImage(
          sharkImg,
          sx,
          0,
          srcW,
          sharkImg.height,
          -sharkW * 0.5,
          -sharkH * 0.55,
          sharkW,
          sharkH,
        );
      }
    }
    context.restore();
  }

  int get shieldPoints => _shieldPoints;

  void set shieldPoints(int shieldPoints) {
    this._shieldPoints = shieldPoints;
  }

  double get jetPackSec => _jetPackSec;

  void set jetPackSec(double secs) {
    this._jetPackSec = secs;
  }

  double get wingsSec => _wingsSec;

  void set wingsSec(double secs) {
    this._wingsSec = secs;
  }

  bool get hasWingsBoost => _wingsSec > 0.0;

  void _drawSpicyChickenWings(CanvasRenderingContext2D context) {
    final Vec2 center = centerPoint();
    final bool facingLeft = angle > pi;
    final double dir = facingLeft ? 1.0 : -1.0;
    final double flap = sin(_wingsAnimTime) * 0.42;

    context.save();
    // Spicy speed streaks behind the player while moving fast or airborne.
    if (velocity.x.abs() > 35.0 || !onGround) {
      final double streakDir = velocity.x.abs() > 10.0
          ? (velocity.x > 0 ? -1.0 : 1.0)
          : dir;
      context.strokeStyle = 'rgba(255, 110, 20, 0.72)'.toJS;
      context.lineWidth = 2.2;
      context.lineCap = 'round';
      for (int i = 0; i < 3; i++) {
        final double yOff = -size.y * 0.22 + i * (size.y * 0.22);
        final double len = 14.0 + (i == 1 ? 8.0 : 0.0);
        context.beginPath();
        context.moveTo(center.x + streakDir * (size.x * 0.38), center.y + yOff);
        context.lineTo(
            center.x + streakDir * (size.x * 0.38 + len), center.y + yOff);
        context.stroke();
      }
    }

    // Two flapping spicy golden-orange glazed wings on the player's back.
    for (int wingIdx = 0; wingIdx < 2; wingIdx++) {
      final double backOffset = wingIdx == 0 ? 0.22 : 0.10;
      final double yOffset = wingIdx == 0 ? -0.10 : -0.22;
      final double wingFlap = wingIdx == 0 ? flap : -flap * 0.7 - 0.25;
      context.save();
      context.translate(
        center.x + dir * size.x * backOffset,
        center.y + size.y * yOffset,
      );
      context.rotate(dir * (0.45 + wingFlap));

      // Crispy golden-orange wing with spicy red glaze highlight.
      context.fillStyle = (wingIdx == 0 ? '#ff7b1c' : '#e84118').toJS;
      context.strokeStyle = '#6b1400'.toJS;
      context.lineWidth = 1.6;
      context.beginPath();
      context.moveTo(0.0, 0.0);
      context.quadraticCurveTo(dir * 12.0, -14.0, dir * 20.0, -6.0);
      context.quadraticCurveTo(dir * 16.0, 3.0, dir * 6.0, 5.0);
      context.closePath();
      context.fill();
      context.stroke();

      // Glaze highlight.
      context.fillStyle = '#ffd166'.toJS;
      context.beginPath();
      context.ellipse(dir * 9.0, -4.0, 4.0, 1.8, dir * 0.3, 0, pi * 2);
      context.fill();
      context.restore();
    }
    context.restore();
  }

  SpriteConstructor remoteRepresentation() {
    return SpriteConstructor.REMOTE_PLAYER_CLIENT_SPRITE;
  }

  String toString() => "PlayerSprite for ${info.name}";
}

/// Renders the player's equipped cartoon blaster (`gun.png`), keeping the sight
/// rail upright when aiming left (`cos(angle) < 0`) and adding a snappy barrel
/// recoil kick whenever a shot is fired.
class PlayerGunSprite extends StickySprite {
  final LocalPlayerSprite player;
  final ImageIndex _gunImageIndex;
  double _recoil = 0.0;
  int _lastShotsLeft = -1;
  int _lastWeaponIdx = -1;

  PlayerGunSprite(this.player, int imageId, this._gunImageIndex)
      : super(player, imageId, _gunImageIndex, Sprite.UNLIMITED_LIFETIME);

  @override
  frame(double duration, int frames, [Vec2? gravity]) {
    super.frame(duration, frames, gravity);
    if (player.remoteControlled() && hasNetworkSnapshots) {
      advanceNetworkSnapshots(duration);
    }
    final WeaponState? ws = player.weaponState;
    if (ws != null) {
      final int idx = ws.selectedWeaponIndex;
      final int shots = ws.getSelectedWeapon().shotsLeft;
      if (idx == _lastWeaponIdx && _lastShotsLeft >= 0 && shots < _lastShotsLeft) {
        _recoil = 1.0;
      }
      _lastWeaponIdx = idx;
      _lastShotsLeft = shots;
    }
    if (_recoil > 0.0) {
      _recoil = max(0.0, _recoil - duration * 9.0);
    }
  }

  @override
  draw(CanvasRenderingContext2D context, bool debug) {
    // Re-center onto the player's current (interpolated) render position, while
    // rotating with the gun's own interpolated/extrapolated aim angle.
    setCenter(stickTo.centerPoint());
    final Vec2 c = centerPoint();
    final double drawAngle =
        (player.remoteControlled() ? interpolatedAngle : null) ?? angle;
    context.save();
    context.translate(c.x, c.y);
    context.rotate(drawAngle);
    // Flip vertically when aiming left so the orange top sight & grip stay upright!
    if (cos(drawAngle) < 0.0) {
      context.scale(1.0, -1.0);
    }

    final double kick = sin(_recoil * pi * 0.5) * 4.5;
    const double forwardVisualShift = 4.0;
    if (imageId >= 0 && imageId < _gunImageIndex.images.length) {
      final HTMLImageElement image = _gunImageIndex.getImageById(imageId);
      final num srcW = frameWidth > 0 ? frameWidth : image.width;
      final num srcH = image.height;
      if (srcW > 0 && srcH > 0) {
        context.drawImage(
          image,
          frameWidth * frameIndex,
          0,
          srcW,
          srcH,
          -size.x * 0.5 + forwardVisualShift - kick,
          -size.y * 0.5,
          size.x,
          size.y,
        );
      }
    }

    context.restore();
    if (debug) {
      super.draw(context, true);
    }
  }
}
