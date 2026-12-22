library weapon_state;

import 'dart:js_interop';

import 'package:dart2d/worlds/worm_world.dart';
import 'package:dart2d/weapons/abstractweapon.dart';
import 'package:dart2d/sprites/sprites.dart';
import 'dart:math';
import 'package:dart2d/phys/vec2.dart';
import 'package:dart2d/res/imageindex.dart';
import 'package:web/web.dart';

import '../net/state_updates.pb.dart';
import '../res/sounds.dart';
import '../util/canvas_text_cache.dart';
import '../util/config_params.dart';
import '../util/mobile_controls.dart';

part 'weapon_registry.dart';
part 'weapon_icons.dart';
part 'weapon_hud.dart';


enum BingoTier {
  none,
  superBingo,
}

class BingoProbabilities {
  final double superBingo;

  const BingoProbabilities({
    required this.superBingo,
  });
}

class WeaponState {
  static Random random = new Random();
  static const double SHOW_WEAPON_NAME_TIME = 1.3;
  static const double WEAPON_SWITCH_FIRE_DELAY = 0.10;
  static const double ROULETTE_SPIN_DURATION = 1.85;
  static const double ROULETTE_REVEAL_DURATION = 1.50;
  static const double SUPER_BINGO_REVEAL_DURATION = 2.35;
  static const int ROULETTE_TOTAL_STEPS = 16;

  // Handicap Superbingo probability tuning:
  // - Leader (0% behind): 1% Superbingo.
  // - 50% of maxFrags behind leader: 80% Superbingo.
  static const double LEADER_SUPER_BINGO_PROB = 0.01;
  static const double HALF_DEFICIT_SUPER_BINGO_PROB = 0.80;

  static const int ICON_TILE_SIZE = 68;
  static const int ICON_SIZE_HALF = ICON_TILE_SIZE ~/ 2;
  static const int WHEEL_SIZE = 172;
  static const int SHARK_ICON_INDEX = 15;
  static const int DRAGON_ICON_INDEX = 16;
  static const int BLUEBOTTLE_ICON_INDEX = 17;
  static const int PENCIL_YETI_ICON_INDEX = 18;
  static const int ANVIL_PORTAL_ICON_INDEX = 19;
  static const int FROG_LASH_ICON_INDEX = 20;
  static const double SHARK_MYSTERY_WEIGHT = 0.35;
  static const int SHARK_MIN_DEFICIT_SCORE = 2;
  static const int SHARK_MAX_DEFICIT_SCORE = 4;
  static const double SHARK_MAX_DEFICIT_PROB = 0.50;
  static const int MAX_SPECIAL_WEAPONS = 4;
  static const int RECENT_MYSTERY_HISTORY_LIMIT = 3;
  WormWorld world;
  LocalPlayerSprite owner;
  Sprite gun;
  MobileControls? mobileControls;
  
  double changeTime = 0.0;
  // Separate timer for the selected-weapon pill below the player so dismissing
  // the weapon wheel quickly (e.g. via Fire/Rope/Jump or tapping a slice)
  // keeps the selected weapon name visible.
  double weaponNameTime = 0.0;
  double _laserTime = 0.0;
  bool _wasReloading = false;
  double _reloadReadyFlash = 0.0;
  String _longestWeaponName = "";
  int selectedWeaponIndex = 2;
  int _lastStarterWeaponIndex = 2;

  // Mario Kart-style mystery weapon roulette + handicap bingo state.
  int _rouletteTargetWeaponIndex = -1;
  int _rouletteDisplayWeaponIndex = -1;
  double _rouletteSpinRemaining = 0.0;
  double _rouletteRevealRemaining = 0.0;
  double _rouletteRevealTotalDuration = ROULETTE_REVEAL_DURATION;
  double _rouletteVisualPhase = 0.0;
  int _lastRouletteStepPlayed = -1;
  int _rouletteNonce = 0;
  int _completedRouletteNonce = 0;
  BingoTier _rouletteBingoTier = BingoTier.none;

  String get selectedWeaponName => weapons[selectedWeaponIndex].name;
  bool get isRouletteSpinning =>
      _rouletteSpinRemaining > 0.0 && _rouletteTargetWeaponIndex >= 0;
  bool get isRouletteRevealing =>
      _rouletteSpinRemaining <= 0.0 &&
      _rouletteRevealRemaining > 0.0 &&
      _rouletteTargetWeaponIndex >= 0;
  bool get isRouletteActive => isRouletteSpinning || isRouletteRevealing;
  int get rouletteTargetWeaponIndex => _rouletteTargetWeaponIndex;
  int get rouletteDisplayWeaponIndex => _rouletteDisplayWeaponIndex;
  int get rouletteNonce => _rouletteNonce;
  int get completedRouletteNonce => _completedRouletteNonce;
  double get rouletteSpinRemaining => _rouletteSpinRemaining;
  BingoTier get rouletteBingoTier => _rouletteBingoTier;

  void cancelMysteryRoulette() {
    _rouletteSpinRemaining = 0.0;
    _rouletteRevealRemaining = 0.0;
    _rouletteTargetWeaponIndex = -1;
    _rouletteDisplayWeaponIndex = -1;
    _lastRouletteStepPlayed = -1;
    _rouletteBingoTier = BingoTier.none;
  }

  static const double _BURN_SOUND_COOLDOWN_SECONDS = 0.35;
  double _burnSoundCooldown = 0.0;

  bool get isSandboxMode =>
      world.network().getGameState().gameStateProto.sandboxMode;

  WeaponState(this.world, this.owner, this.gun,  this.mobileControls) {
    for (Weapon w in weapons) {
      if (w.name.length > _longestWeaponName.length) {
        _longestWeaponName = w.name;
      }
    }
    mobileControls?.listenForTouch((int x, int y) {
      if (changeTime > 0 && owner.drawWeaponHelpers()) {
        if (mobileControls!.isActionButtonTouch(x, y)) {
          changeTime = 0.0;
          return;
        }
        // Do not hijack taps meant for other buttons (weapon select / sound / debug)!
        if (mobileControls!.isButtonTouch(x, y)) {
          return;
        }
        final int? tappedIdx = weaponIndexAtScreenPoint(
          Point<int>(x, y),
          mobileControls!.buttonLocation(MobileControls.WEAPON_SELECT_BUTTON),
        );
        if (tappedIdx != null) {
          _selectWeaponIndex(tappedIdx);
          weaponNameTime = SHOW_WEAPON_NAME_TIME;
          changeTime = 0.0;
        }
      }
    });
  }

  Weapon getSelectedWeapon() => weapons[selectedWeaponIndex];


  late List<Weapon> weapons = _buildDefaultWeapons(random);

  bool isCarryingReadyShark() => _isCarryingReadyWeapon(Mod.SHARK);

  bool isCarryingReadyPencil() => _isCarryingReadyWeapon(Mod.PENCIL_YETI);

  bool isCarryingReadyAnvilPortal() =>
      _isCarryingReadyWeapon(Mod.ANVIL_PORTAL);

  bool isCarryingSpecialHeldItem() =>
      isCarryingReadyShark() ||
      isCarryingReadyPencil() ||
      isCarryingReadyAnvilPortal();

  bool _isCarryingReadyWeapon(Mod mod) {
    final Weapon w = getSelectedWeapon();
    return w.mod == mod &&
        w.shotsLeft > 0 &&
        !w.reloading() &&
        !isRouletteActive;
  }
  
  bool isWeaponAvailable(int index) {
    if (index < 0 || index >= weapons.length) {
      return false;
    }
    final Weapon w = weapons[index];
    if (!w.isMysteryWeapon || isSandboxMode) {
      return true;
    }
    return w.unlocked && w.shotsLeft > 0;
  }

  List<int> availableWeaponIndices() {
    // Keep non-special (starter) weapons in fixed leading slots so unlocking
    // or consuming special weapons never shifts starter weapon positions.
    return <int>[
      for (int i = 0; i < weapons.length; i++)
        if (!weapons[i].isMysteryWeapon) i,
      for (int i = 0; i < weapons.length; i++)
        if (weapons[i].isMysteryWeapon && isWeaponAvailable(i)) i,
    ];
  }

  List<int> mysteryWeaponIndices() {
    final List<int> indices = <int>[];
    for (int i = 0; i < weapons.length; i++) {
      if (weapons[i].isMysteryWeapon) {
        indices.add(i);
      }
    }
    return indices;
  }

  /// Number of special (mystery) weapons currently carried or mid-spin.
  int carriedSpecialWeaponCount() {
    int count = 0;
    for (final Weapon w in weapons) {
      if (w.isMysteryWeapon && w.unlocked && w.shotsLeft > 0) {
        count++;
      }
    }
    if (_rouletteSpinRemaining > 0.0 &&
        _rouletteTargetWeaponIndex >= 0 &&
        _rouletteTargetWeaponIndex < weapons.length) {
      final Weapon spinning = weapons[_rouletteTargetWeaponIndex];
      if (spinning.isMysteryWeapon &&
          (!spinning.unlocked || spinning.shotsLeft <= 0)) {
        count++;
      }
    }
    return count;
  }

  bool hasFullSpecialWeaponSlots() =>
      carriedSpecialWeaponCount() >= MAX_SPECIAL_WEAPONS;

  /// Handles mystery powerup pickup when all special weapon slots are full.
  /// Grants only Superbingo or last-place full health if eligible; otherwise
  /// returns false so the powerup remains uncollected.
  bool tryConsumeMysteryPowerupWhenFull({double? bingoRollOverride}) {
    if (isSandboxMode ||
        !owner.inGame() ||
        world.network().getGameState().hasWinner()) {
      return false;
    }
    final BingoTier rolledTier = rollBingoTier(bingoRollOverride);
    if (rolledTier == BingoTier.superBingo) {
      owner.applySuperBingoBonus();
      if (owner.drawWeaponHelpers()) {
        world.playSound(Sound.SUPER_BINGO, volume: 0.98, multiPlay: true);
      } else {
        world.playSoundAtSprite(owner, Sound.SUPER_BINGO, multiPlay: true);
      }
      return true;
    }
    if (isStrictlyLastPlace() && owner.health < LocalPlayerSprite.MAX_HEALTH) {
      owner.health = LocalPlayerSprite.MAX_HEALTH;
      return true;
    }
    return false;
  }

  int get unlockedWeaponsBitmask {
    int mask = 0;
    for (int i = 0; i < weapons.length; i++) {
      if (isWeaponAvailable(i)) {
        mask |= (1 << i);
      }
    }
    return mask;
  }

  static BingoProbabilities computeBingoProbabilitiesFor({
    required int playerScore,
    required int leaderScore,
    required int maxFrags,
  }) {
    final int safeMaxFrags = max(1, maxFrags);
    final int fragsBehind = max(0, leaderScore - playerScore);
    final double deficitRatio = fragsBehind / safeMaxFrags;

    double superProb;
    if (deficitRatio <= 0.5) {
      final double t = (deficitRatio / 0.5).clamp(0.0, 1.0);
      superProb = LEADER_SUPER_BINGO_PROB +
          (HALF_DEFICIT_SUPER_BINGO_PROB - LEADER_SUPER_BINGO_PROB) * t;
    } else {
      final double overT = ((deficitRatio - 0.5) / 0.5).clamp(0.0, 1.0);
      superProb = HALF_DEFICIT_SUPER_BINGO_PROB + 0.10 * overT;
    }
    return BingoProbabilities(
      superBingo: superProb.clamp(0.0, 1.0),
    );
  }

  /// Returns true when [owner] strictly holds the lowest score in a 2+ player
  /// match (so neither an all-way tie nor a bottom tie).
  bool isStrictlyLastPlace() {
    final List<PlayerInfoProto> players =
        world.network().getGameState().playerInfoList();
    if (players.length < 2) {
      return false;
    }
    final int myScore = owner.info.score;
    int minScore = players.first.score;
    int maxScore = players.first.score;
    int minCount = 0;
    for (final PlayerInfoProto p in players) {
      if (p.score < minScore) {
        minScore = p.score;
        minCount = 1;
      } else if (p.score == minScore) {
        minCount++;
      }
      if (p.score > maxScore) {
        maxScore = p.score;
      }
    }
    return minScore < maxScore && myScore == minScore && minCount == 1;
  }

  int _leaderScore() {
    int leaderScore = owner.info.score;
    final List<PlayerInfoProto> players =
        world.network().getGameState().playerInfoList();
    for (final PlayerInfoProto p in players) {
      if (p.score > leaderScore) {
        leaderScore = p.score;
      }
    }
    return leaderScore;
  }

  BingoProbabilities currentBingoProbabilities() {
    int maxFrags = 10;
    final dynamic cfg = world.config();
    if (cfg != null) {
      final int configured = cfg.getInt(ConfigParam.MAX_FRAGS);
      if (configured > 0) {
        maxFrags = configured;
      }
    }
    return computeBingoProbabilitiesFor(
      playerScore: owner.info.score,
      leaderScore: _leaderScore(),
      maxFrags: maxFrags,
    );
  }

  BingoTier rollBingoTier([double? rollOverride]) {
    final BingoProbabilities probs = currentBingoProbabilities();
    final double r = (rollOverride ?? random.nextDouble()).clamp(0.0, 0.999999);
    if (r < probs.superBingo) {
      return BingoTier.superBingo;
    }
    return BingoTier.none;
  }

  void applyCommanderSync({
    required int unlockedMask,
    required int rouletteNonce,
    required int rouletteTarget,
    required double rouletteSpinRem,
    int rouletteBingoIndex = 0,
  }) {
    final bool matchEndedOrOut =
        !owner.inGame() || world.network().getGameState().hasWinner();
    for (int i = 0; i < weapons.length; i++) {
      final Weapon w = weapons[i];
      if (!w.isMysteryWeapon) {
        w.unlocked = true;
        continue;
      }
      final bool nowUnlocked = (unlockedMask & (1 << i)) != 0;
      final bool pendingRevealForThisWeapon = !matchEndedOrOut &&
          (rouletteNonce > _rouletteNonce || _rouletteSpinRemaining > 0.0) &&
          rouletteTarget == i &&
          rouletteSpinRem > 0.05;
      if (nowUnlocked && !w.unlocked && !pendingRevealForThisWeapon) {
        w.unlocked = true;
        if (w.shotsLeft <= 0) {
          w.shotsLeft = w.shotsPerClip;
        }
        w.untilReload = 0.0;
        w.untilNextFire = 0.0;
      } else if (!nowUnlocked && w.unlocked && !isSandboxMode) {
        // Don't strip a weapon on client while the local roulette hasn't finished revealing yet.
        if (!(_rouletteSpinRemaining > 0.0 && _rouletteTargetWeaponIndex == i)) {
          w.unlocked = false;
          w.shotsLeft = 0;
          w.untilReload = 0.0;
          if (selectedWeaponIndex == i) {
            selectedWeaponIndex = _fallbackStarterIndex();
          }
        }
      }
    }

    if (matchEndedOrOut) {
      if (isRouletteActive) {
        cancelMysteryRoulette();
      }
      return;
    }

    if (rouletteNonce > _rouletteNonce &&
        rouletteTarget >= 0 &&
        rouletteTarget < weapons.length) {
      _rouletteNonce = rouletteNonce;
      _rouletteTargetWeaponIndex = rouletteTarget;
      final int safeBingo =
          rouletteBingoIndex.clamp(0, BingoTier.values.length - 1);
      _rouletteBingoTier = BingoTier.values[safeBingo];
      if (rouletteSpinRem > 0.05) {
        _rouletteSpinRemaining = rouletteSpinRem;
        _rouletteRevealRemaining = 0.0;
        _lastRouletteStepPlayed = -1;
        _updateRouletteStep(playTickSound: false);
      } else {
        // Spin already finished on commander before packet arrived -> award & reveal!
        _completeMysteryRoulette();
      }
    } else if (rouletteNonce == _rouletteNonce &&
        rouletteNonce > 0 &&
        rouletteTarget >= 0 &&
        rouletteTarget < weapons.length) {
      _rouletteTargetWeaponIndex = rouletteTarget;
      final int safeBingo =
          rouletteBingoIndex.clamp(0, BingoTier.values.length - 1);
      _rouletteBingoTier = BingoTier.values[safeBingo];
      if (_rouletteSpinRemaining > 0.0 && rouletteSpinRem <= 0.0) {
        // Commander already finished spinning -> settle client's final tick promptly.
        _rouletteSpinRemaining = min(_rouletteSpinRemaining, 0.10);
      } else if (_completedRouletteNonce < rouletteNonce &&
          _rouletteSpinRemaining <= 0.0 &&
          rouletteSpinRem <= 0.0) {
        _completeMysteryRoulette();
      }
    }
  }

  int _fallbackStarterIndex() {
    if (isWeaponAvailable(_lastStarterWeaponIndex) &&
        !weapons[_lastStarterWeaponIndex].isMysteryWeapon) {
      return _lastStarterWeaponIndex;
    }
    for (int i = 0; i < weapons.length; i++) {
      if (!weapons[i].isMysteryWeapon) {
        return i;
      }
    }
    return 0;
  }

  void onMysteryWeaponDepleted(Weapon depletedWeapon) {
    if (isSandboxMode) {
      return;
    }
    final int idx = weapons.indexOf(depletedWeapon);
    if (idx >= 0 && selectedWeaponIndex == idx) {
      selectedWeaponIndex = _fallbackStarterIndex();
      final Weapon fallback = weapons[selectedWeaponIndex];
      fallback.untilNextFire = max(
        fallback.untilNextFire,
        max(0.45, depletedWeapon.fireDelay),
      );
      changeTime = 0.85;
      weaponNameTime = 0.85;
    }
  }

  PlayerInfoProto _recentMysteryInfo() {
    return world
            .network()
            .getGameState()
            .playerInfoByConnectionId(owner.info.connectionId) ??
        owner.info;
  }

  /// Recent mystery weapon indices rolled for this player (oldest to newest).
  List<int> recentMysteryWeaponIndices() =>
      List<int>.unmodifiable(_recentMysteryInfo().recentMysteryWeapons);

  void _recordRecentMysteryWeapon(int weaponIndex) {
    final PlayerInfoProto info = _recentMysteryInfo();
    final List<int> history = List<int>.from(info.recentMysteryWeapons)
      ..remove(weaponIndex)
      ..add(weaponIndex);
    while (history.length > RECENT_MYSTERY_HISTORY_LIMIT) {
      history.removeAt(0);
    }
    info.recentMysteryWeapons
      ..clear()
      ..addAll(history);
    if (!identical(info, owner.info)) {
      owner.info.recentMysteryWeapons
        ..clear()
        ..addAll(history);
    }
    world.network().gameState.markAsUrgent();
  }

  List<int> _mysteryRouletteCandidatePool(List<int> allMystery) {
    final List<int> lockedPool = allMystery
        .where((int i) => !weapons[i].unlocked || weapons[i].shotsLeft <= 0)
        .toList();
    final Set<int> recent = _recentMysteryInfo().recentMysteryWeapons.toSet();
    final List<int> freshLocked =
        lockedPool.where((int i) => !recent.contains(i)).toList();
    if (freshLocked.isNotEmpty) {
      return freshLocked;
    }
    final List<int> freshAll =
        allMystery.where((int i) => !recent.contains(i)).toList();
    if (freshAll.isNotEmpty) {
      return freshAll;
    }
    return lockedPool.isNotEmpty ? lockedPool : allMystery;
  }

  int triggerMysteryRoulette({
    int? forcedWeaponIndex,
    BingoTier? forcedBingoTier,
    double? bingoRollOverride,
  }) {
    if (isSandboxMode ||
        !owner.inGame() ||
        world.network().getGameState().hasWinner() ||
        hasFullSpecialWeaponSlots()) {
      return -1;
    }
    // If a previous spin was still active, grant its pending weapon & bingo
    // immediately before starting the new spin so picking up two boxes never drops one.
    if (_rouletteSpinRemaining > 0.0 &&
        _rouletteTargetWeaponIndex >= 0 &&
        _rouletteTargetWeaponIndex < weapons.length) {
      final Weapon prev = weapons[_rouletteTargetWeaponIndex];
      prev.unlocked = true;
      prev.shotsLeft = prev.shotsPerClip;
      prev.untilReload = 0.0;
      _applyBingoRewardToOwner(_rouletteBingoTier);
    }

    final List<int> allMystery = mysteryWeaponIndices();
    if (allMystery.isEmpty) {
      return -1;
    }
    final List<int> pool = _mysteryRouletteCandidatePool(allMystery);

    final int winnerIdx = (forcedWeaponIndex != null &&
            forcedWeaponIndex >= 0 &&
            forcedWeaponIndex < weapons.length &&
            weapons[forcedWeaponIndex].isMysteryWeapon)
        ? forcedWeaponIndex
        : _pickWeightedMysteryIndex(pool);
    _recordRecentMysteryWeapon(winnerIdx);

    // Always restore full health when the strictly last-place player picks up a mystery powerup.
    if (isStrictlyLastPlace() && owner.health < LocalPlayerSprite.MAX_HEALTH) {
      owner.health = LocalPlayerSprite.MAX_HEALTH;
    }

    final BingoTier rolledTier =
        forcedBingoTier ?? rollBingoTier(bingoRollOverride);

    _rouletteNonce++;
    _rouletteTargetWeaponIndex = winnerIdx;
    _rouletteBingoTier = rolledTier;
    _rouletteSpinRemaining = ROULETTE_SPIN_DURATION;
    _rouletteRevealRemaining = 0.0;
    _lastRouletteStepPlayed = -1;
    _updateRouletteStep(playTickSound: true);
    return winnerIdx;
  }

  /// Computes effective mystery weight for [idx] in [pool], scaling Mega Shark
  /// up to 50% total pick probability when behind the leader by 4+ score.
  double effectiveMysteryWeightFor(int idx, List<int> pool,
      {int? fragsBehindOverride}) {
    final Weapon w = weapons[idx];
    final double baseWeight = max(0.01, w.mysteryWeight);
    if (w.iconIndex != SHARK_ICON_INDEX || pool.length <= 1) {
      return baseWeight;
    }
    double otherWeight = 0.0;
    for (final int otherIdx in pool) {
      if (otherIdx != idx) {
        otherWeight += max(0.01, weapons[otherIdx].mysteryWeight);
      }
    }
    if (otherWeight <= 0.0) {
      return baseWeight;
    }
    final int fragsBehind =
        max(0, fragsBehindOverride ?? (_leaderScore() - owner.info.score));
    final int rampStart = SHARK_MIN_DEFICIT_SCORE - 1;
    final int rampSpan = max(1, SHARK_MAX_DEFICIT_SCORE - rampStart);
    final double t =
        ((fragsBehind - rampStart) / rampSpan).clamp(0.0, 1.0);
    final double baseProb = baseWeight / (otherWeight + baseWeight);
    final double targetProb =
        (baseProb + (SHARK_MAX_DEFICIT_PROB - baseProb) * t).clamp(0.0, 0.99);
    return otherWeight * targetProb / (1.0 - targetProb);
  }

  double currentSharkProbability([List<int>? poolOverride]) {
    final List<int> allMystery = mysteryWeaponIndices();
    final List<int> lockedPool = allMystery
        .where((int i) => !weapons[i].unlocked || weapons[i].shotsLeft <= 0)
        .toList();
    final List<int> pool =
        poolOverride ?? (lockedPool.isNotEmpty ? lockedPool : allMystery);
    int? sharkIdx;
    double totalWeight = 0.0;
    double sharkWeight = 0.0;
    for (final int idx in pool) {
      final double w = effectiveMysteryWeightFor(idx, pool);
      totalWeight += w;
      if (weapons[idx].iconIndex == SHARK_ICON_INDEX) {
        sharkIdx = idx;
        sharkWeight = w;
      }
    }
    if (sharkIdx == null || totalWeight <= 0.0) {
      return 0.0;
    }
    return sharkWeight / totalWeight;
  }

  int _pickWeightedMysteryIndex(List<int> pool) {
    final List<double> weights = <double>[
      for (final int idx in pool) effectiveMysteryWeightFor(idx, pool),
    ];
    double totalWeight = 0.0;
    for (final double w in weights) {
      totalWeight += w;
    }
    double roll = random.nextDouble() * totalWeight;
    for (int i = 0; i < pool.length; i++) {
      roll -= weights[i];
      if (roll <= 0.0) {
        return pool[i];
      }
    }
    return pool.last;
  }

  void _applyBingoRewardToOwner(BingoTier tier) {
    if (tier == BingoTier.superBingo) {
      owner.applySuperBingoBonus();
    }
  }

  void _updateRouletteStep({required bool playTickSound}) {
    final List<int> mystery = mysteryWeaponIndices();
    if (mystery.isEmpty || _rouletteTargetWeaponIndex < 0) {
      return;
    }
    final double progress = (1.0 -
            (_rouletteSpinRemaining / ROULETTE_SPIN_DURATION))
        .clamp(0.0, 1.0);
    // Mario Kart-style deceleration: fast blur at first, dramatic slow-down on final ticks.
    final double eased = 1.0 - pow(1.0 - progress, 2.8).toDouble();
    final double exactStep = eased * ROULETTE_TOTAL_STEPS;
    _rouletteVisualPhase = exactStep;
    final int step = exactStep.floor().clamp(0, ROULETTE_TOTAL_STEPS);
    final int targetPos = max(0, mystery.indexOf(_rouletteTargetWeaponIndex));
    final int n = mystery.length;
    final int remainingSteps = ROULETTE_TOTAL_STEPS - step;
    _rouletteDisplayWeaponIndex =
        mystery[((targetPos - (remainingSteps % n)) + n) % n];

    if (step > _lastRouletteStepPlayed && step < ROULETTE_TOTAL_STEPS) {
      _lastRouletteStepPlayed = step;
      if (playTickSound && owner.drawWeaponHelpers()) {
        world.playSound(Sound.ROULETTE_TICK, volume: 0.72, multiPlay: true);
      }
    }
  }

  void _completeMysteryRoulette() {
    _rouletteSpinRemaining = 0.0;
    if (_rouletteTargetWeaponIndex < 0 ||
        _rouletteTargetWeaponIndex >= weapons.length) {
      return;
    }
    _completedRouletteNonce = _rouletteNonce;
    _rouletteDisplayWeaponIndex = _rouletteTargetWeaponIndex;
    _rouletteVisualPhase = ROULETTE_TOTAL_STEPS.toDouble();
    if (_rouletteBingoTier == BingoTier.superBingo) {
      _rouletteRevealTotalDuration = SUPER_BINGO_REVEAL_DURATION;
    } else {
      _rouletteRevealTotalDuration = ROULETTE_REVEAL_DURATION;
    }
    _rouletteRevealRemaining = _rouletteRevealTotalDuration;

    final Weapon won = weapons[_rouletteTargetWeaponIndex];
    won.unlocked = true;
    won.shotsLeft = won.shotsPerClip;
    won.untilReload = 0.0;
    won.untilNextFire = 0.0;
    if (!weapons[selectedWeaponIndex].isMysteryWeapon) {
      _lastStarterWeaponIndex = selectedWeaponIndex;
      selectedWeaponIndex = _rouletteTargetWeaponIndex;
      changeTime = SHOW_WEAPON_NAME_TIME;
      weaponNameTime = SHOW_WEAPON_NAME_TIME;
    }

    _applyBingoRewardToOwner(_rouletteBingoTier);

    final Sound landingSound = _rouletteBingoTier == BingoTier.superBingo
        ? Sound.SUPER_BINGO
        : Sound.ROULETTE_WIN;

    if (owner.drawWeaponHelpers()) {
      world.playSound(landingSound, volume: 0.98, multiPlay: true);
    } else {
      world.playSoundAtSprite(owner, landingSound, multiPlay: true);
    }
  }

  void _selectWeaponIndex(int idx) {
    if (idx != selectedWeaponIndex) {
      selectedWeaponIndex = idx;
      final Weapon w = weapons[selectedWeaponIndex];
      w.untilNextFire = max(w.untilNextFire, WEAPON_SWITCH_FIRE_DELAY);
    }
    if (!weapons[selectedWeaponIndex].isMysteryWeapon) {
      _lastStarterWeaponIndex = selectedWeaponIndex;
    }
  }

  nextWeapon() {
    final List<int> avail = availableWeaponIndices();
    if (avail.isEmpty) return;
    final int pos = avail.indexOf(selectedWeaponIndex);
    _selectWeaponIndex(
        pos < 0 ? avail.first : avail[(pos + 1) % avail.length]);
    changeTime = SHOW_WEAPON_NAME_TIME;
    weaponNameTime = SHOW_WEAPON_NAME_TIME;
    if (world.playerSprite == owner) {
      world.playSound(Sound.WEAPON_SWITCH, volume: 0.45, multiPlay: true);
    }
  }

  prevWeapon() {
    final List<int> avail = availableWeaponIndices();
    if (avail.isEmpty) return;
    final int pos = avail.indexOf(selectedWeaponIndex);
    _selectWeaponIndex(pos <= 0 ? avail.last : avail[pos - 1]);
    changeTime = SHOW_WEAPON_NAME_TIME;
    weaponNameTime = SHOW_WEAPON_NAME_TIME;
    if (world.playerSprite == owner) {
      world.playSound(Sound.WEAPON_SWITCH, volume: 0.45, multiPlay: true);
    }
  }

  fire() {
    weapons[selectedWeaponIndex].fireButton(this);
  }

  think(double duration) {
    changeTime -= duration;
    weaponNameTime -= duration;
    _laserTime += duration;
    if (_burnSoundCooldown > 0.0) {
      _burnSoundCooldown = max(0.0, _burnSoundCooldown - duration);
    }
    if (_reloadReadyFlash > 0.0) {
      _reloadReadyFlash = max(0.0, _reloadReadyFlash - duration * 3.6);
    }

    if (!owner.inGame() || world.network().getGameState().hasWinner()) {
      if (isRouletteActive) {
        cancelMysteryRoulette();
      }
    } else if (_rouletteSpinRemaining > 0.0) {
      _rouletteSpinRemaining -= duration;
      if (_rouletteSpinRemaining <= 0.0) {
        _completeMysteryRoulette();
      } else {
        _updateRouletteStep(playTickSound: true);
      }
    } else if (_rouletteRevealRemaining > 0.0) {
      _rouletteRevealRemaining = max(0.0, _rouletteRevealRemaining - duration);
    }

    final bool sandbox = isSandboxMode;
    weapons[selectedWeaponIndex].think(duration, allowAutoReload: sandbox);
    // Also advance reload timers on starter weapons in the background so switching
    // away and back feels smooth, while depleted mystery weapons stay gone.
    for (int i = 0; i < weapons.length; i++) {
      if (i != selectedWeaponIndex && (!weapons[i].isMysteryWeapon || sandbox)) {
        weapons[i].think(duration, allowAutoReload: sandbox);
      }
    }

    final bool nowReloading = reloading();
    if (_wasReloading && !nowReloading) {
      _reloadReadyFlash = 1.0;
    }
    _wasReloading = nowReloading;
  }

  int _viewportWidth() {
    final int mcW = mobileControls?.width ?? 0;
    return mcW > 0 ? mcW : world.width().toInt();
  }

  int _viewportHeight() {
    final int mcH = mobileControls?.height ?? 0;
    return mcH > 0 ? mcH : world.height().toInt();
  }

  double _effectiveWheelRadius() {
    final double w = _viewportWidth().toDouble();
    final double h = _viewportHeight().toDouble();
    if (w <= 0 || h <= 0) {
      return WHEEL_SIZE.toDouble();
    }
    return min(WHEEL_SIZE.toDouble(), min(w, h) * 0.34)
        .clamp(92.0, WHEEL_SIZE.toDouble());
  }

  weaponStateSelector(Point<int> delta) {
    final List<int> avail = availableWeaponIndices();
    if (avail.isEmpty) {
      return;
    }
    changeTime = SHOW_WEAPON_NAME_TIME;
    final double wheelR = _effectiveWheelRadius();
    final double angleStep = (pi * 2) / avail.length;

    double currentAngle = 0.0;
    int closestWeapon = avail.first;
    double closest = 9999999.0;

    for (final int weaponIdx in avail) {
      double deltaX = (sin(currentAngle) * wheelR) + delta.x;
      double deltaY = (cos(currentAngle) * wheelR) + delta.y;
      double distance = sqrt(deltaX * deltaX + deltaY * deltaY);
      if (distance < closest) {
        closestWeapon = weaponIdx;
        closest = distance;
      }
      currentAngle += angleStep;
    }
    _selectWeaponIndex(closestWeapon);
  }

  static const int GRID_TILE_SIZE = 68;
  static const int GRID_GAP = 8;
  static const int GRID_PAD = 10;

  List<int> _gridWeaponIndices() {
    return availableWeaponIndices();
  }

  _WeaponGridLayout _computeGridLayout(Point<int> buttonCenter, int count) {
    final int cols = min(4, max(1, count));
    final int rows = (count / cols).ceil();
    final int panelW =
        GRID_PAD * 2 + cols * GRID_TILE_SIZE + (cols - 1) * GRID_GAP;
    final int panelH =
        GRID_PAD * 2 + rows * GRID_TILE_SIZE + (rows - 1) * GRID_GAP;
    final int vw = _viewportWidth();
    final int vh = _viewportHeight();

    // Anchor just to the left of the weapon button, aligned near its top.
    int left = buttonCenter.x - ICON_SIZE_HALF - panelW - 8;
    int top = buttonCenter.y - ICON_SIZE_HALF;
    if (vw > panelW + 16) {
      left = left.clamp(8, vw - panelW - 8);
    } else {
      left = max(0, (vw - panelW) ~/ 2);
    }
    const int labelSpace = 24;
    if (vh > panelH + labelSpace + 16) {
      top = top.clamp(8, vh - panelH - labelSpace - 8);
    } else {
      top = max(0, (vh - panelH - labelSpace) ~/ 2);
    }
    return _WeaponGridLayout(
      left: left.toDouble(),
      top: top.toDouble(),
      width: panelW.toDouble(),
      height: panelH.toDouble(),
      cols: cols,
      rows: rows,
    );
  }

  int? weaponIndexAtScreenPoint(Point<int> pt, Point<int> buttonCenter) {
    final List<int> gridWeapons = _gridWeaponIndices();
    if (gridWeapons.isEmpty) {
      return null;
    }
    final _WeaponGridLayout layout =
        _computeGridLayout(buttonCenter, gridWeapons.length);
    for (int i = 0; i < gridWeapons.length; i++) {
      final int col = i % layout.cols;
      final int row = i ~/ layout.cols;
      final double tx = layout.left + GRID_PAD + col * (GRID_TILE_SIZE + GRID_GAP);
      final double ty = layout.top + GRID_PAD + row * (GRID_TILE_SIZE + GRID_GAP);
      if (pt.x >= tx - 4 &&
          pt.x <= tx + GRID_TILE_SIZE + 4 &&
          pt.y >= ty - 4 &&
          pt.y <= ty + GRID_TILE_SIZE + 4) {
        return gridWeapons[i];
      }
    }
    return null;
  }

  void selectWeaponAtScreenPoint(Point<int> pt, Point<int> buttonCenter) {
    changeTime = SHOW_WEAPON_NAME_TIME;
    weaponNameTime = SHOW_WEAPON_NAME_TIME;
    final int? idx = weaponIndexAtScreenPoint(pt, buttonCenter);
    if (idx != null) {
      _selectWeaponIndex(idx);
    }
  }

  /// Draws the weapon icon for [index] at ([x], [y]) with size [tileSize].
  static void drawWeaponIconAt(
    CanvasRenderingContext2D context,
    ImageIndex imageIndex,
    int index,
    num x,
    num y, [
    int tileSize = ICON_TILE_SIZE,
    HTMLImageElement? iconImages,
  ]) =>
      _drawWeaponIconAt(context, imageIndex, index, x, y, tileSize, iconImages);
  LaserSightTrace computeLaserSightTrace({double maxRange = 2500.0}) {
    final Vec2 center = owner.centerPoint();
    final double dirX = cos(gun.angle);
    final double dirY = sin(gun.angle);
    final double muzzleOffset = gun.size.x * 0.5;
    final double startX = center.x + dirX * muzzleOffset;
    final double startY = center.y + dirY * muzzleOffset;

    double maxDist = maxRange;
    final bool worldReady = world.byteWorld.byteWorldReady();
    if (worldReady) {
      final double maxW = world.byteWorld.width.toDouble();
      final double maxH = world.byteWorld.height.toDouble();
      double boundDist = double.infinity;
      if (dirX.abs() > 1e-6) {
        final double tx = dirX > 0 ? (maxW - startX) / dirX : (0.0 - startX) / dirX;
        if (tx >= 0.0) boundDist = min(boundDist, tx);
      }
      if (dirY.abs() > 1e-6) {
        final double ty = dirY > 0 ? (maxH - startY) / dirY : (0.0 - startY) / dirY;
        if (ty >= 0.0) boundDist = min(boundDist, ty);
      }
      if (boundDist.isFinite) {
        maxDist = boundDist.clamp(0.0, maxRange);
      }
    }

    // Find first terrain contact (the Snailgun pierces straight through terrain,
    // so we show a crisp laser beam up to terrain and a glowing dashed x-ray
    // penetration path beyond it).
    double? terrainHitDist;
    if (worldReady && maxDist > 0.0) {
      const double step = 6.0;
      for (double d = 0.0; d <= maxDist; d += step) {
        final int sx = (startX + dirX * d).round();
        final int sy = (startY + dirY * d).round();
        if (world.byteWorld.isSolid(sx, sy)) {
          // Refine within the last step for a crisp dot right on the surface.
          double refined = max(0.0, d - step);
          while (refined < d &&
              !world.byteWorld.isSolid(
                  (startX + dirX * refined).round(),
                  (startY + dirY * refined).round())) {
            refined += 1.0;
          }
          terrainHitDist = refined;
          break;
        }
      }
    }

    // Find any enemy players along the snail's straight path for target-lock dots.
    final List<Vec2> playerHits = [];
    for (int id in world.spriteIndex.spriteIds()) {
      final Sprite? s = world.spriteIndex[id];
      if (s is LocalPlayerSprite && s != owner && s.inGame()) {
        final Vec2 targetCenter = s.centerPoint();
        final double toX = targetCenter.x - startX;
        final double toY = targetCenter.y - startY;
        final double proj = toX * dirX + toY * dirY;
        if (proj > 0.0 && proj <= maxDist) {
          final double perpSq =
              (toX - dirX * proj) * (toX - dirX * proj) +
              (toY - dirY * proj) * (toY - dirY * proj);
          final double hitRadius = s.getRadius() * 0.95;
          if (perpSq <= hitRadius * hitRadius) {
            playerHits.add(Vec2(startX + dirX * proj, startY + dirY * proj));
          }
        }
      }
    }

    return LaserSightTrace(
      start: Vec2(startX, startY),
      dir: Vec2(dirX, dirY),
      totalDistance: maxDist,
      terrainHitDistance: terrainHitDist,
      playerHits: playerHits,
    );
  }

  static const double AIM_GUIDE_DISTANCE = 170.0;

  static WeaponBallisticsProfile ballisticsForWeapon(Mod mod) {
    switch (mod) {
      case Mod.ZOOKA:
        return const WeaponBallisticsProfile(launchSpeed: 500.0, gravityAffect: 0.05);
      case Mod.HYPER:
        return const WeaponBallisticsProfile(launchSpeed: 150.0, gravityAffect: 0.0);
      case Mod.SNAIL:
        return const WeaponBallisticsProfile(launchSpeed: 500.0, gravityAffect: 0.0);
      case Mod.TV:
        return const WeaponBallisticsProfile(launchSpeed: 435.0, gravityAffect: 0.10);
      case Mod.DARTGUN:
        return const WeaponBallisticsProfile(launchSpeed: 530.0, gravityAffect: 0.30);
      case Mod.SHOTGUN:
        return const WeaponBallisticsProfile(launchSpeed: 540.0, gravityAffect: 0.50);
      case Mod.BRICK:
        return const WeaponBallisticsProfile(launchSpeed: 500.0, gravityAffect: 1.0);
      case Mod.COFFEE:
        return const WeaponBallisticsProfile(launchSpeed: 400.0, gravityAffect: 0.0);
      case Mod.PIGEON:
        return const WeaponBallisticsProfile(launchSpeed: 360.0, gravityAffect: 0.72);
      case Mod.SKUNK:
        return const WeaponBallisticsProfile(launchSpeed: 360.0, gravityAffect: 0.65);
      case Mod.MOLE:
        return const WeaponBallisticsProfile(launchSpeed: 320.0, gravityAffect: 0.85);
      case Mod.HEDGEHOG:
        return const WeaponBallisticsProfile(launchSpeed: 240.0, gravityAffect: 1.0);
      case Mod.BANANA:
        return const WeaponBallisticsProfile(launchSpeed: 300.0, gravityAffect: 1.0);
      case Mod.BEEHIVE:
        return const WeaponBallisticsProfile(launchSpeed: 200.0, gravityAffect: 1.0);
      case Mod.LITTER:
        return const WeaponBallisticsProfile(launchSpeed: 100.0, gravityAffect: 1.0);
      case Mod.SHARK:
        return const WeaponBallisticsProfile(launchSpeed: 120.0, gravityAffect: 0.0);
      default:
        return const WeaponBallisticsProfile(launchSpeed: 350.0, gravityAffect: 0.5);
    }
  }

  /// Computes a simple, static, fixed-distance ballistic aim guide from the gun
  /// muzzle based solely on `gun.angle` and the selected weapon's launch speed
  /// and gravity (ignoring player velocity and world terrain collisions).
  TrajectoryGuideTrace computeTrajectoryGuide() {
    final WeaponBallisticsProfile profile =
        ballisticsForWeapon(getSelectedWeapon().mod);
    final Vec2 center = owner.centerPoint();
    final double dirX = cos(gun.angle);
    final double dirY = sin(gun.angle);
    final double muzzleOffset = gun.size.x * 0.5;

    final double startX = center.x + dirX * muzzleOffset;
    final double startY = center.y + dirY * muzzleOffset;
    final double vx = dirX * profile.launchSpeed;
    final double vy = dirY * profile.launchSpeed;

    final double worldGravityY = world.gravity.y;
    final double gy = worldGravityY * profile.gravityAffect;

    const double dt = 0.025;
    const int maxSteps = 60;
    final List<Vec2> points = [Vec2(startX, startY)];
    double px = startX;
    double py = startY;
    double traveled = 0.0;

    for (int i = 1; i <= maxSteps; i++) {
      final double t = i * dt;
      final double nx = startX + vx * t;
      final double ny = startY + vy * t + 0.5 * gy * t * t;
      final double segDx = nx - px;
      final double segDy = ny - py;
      final double segLen = sqrt(segDx * segDx + segDy * segDy);

      if (traveled + segLen >= AIM_GUIDE_DISTANCE && segLen > 1e-6) {
        final double frac = (AIM_GUIDE_DISTANCE - traveled) / segLen;
        points.add(Vec2(px + segDx * frac, py + segDy * frac));
        break;
      }
      traveled += segLen;
      px = nx;
      py = ny;
      points.add(Vec2(px, py));
    }

    return TrajectoryGuideTrace(
      points: points,
      crosshair: points.last,
    );
  }

  BrickBuildPreview? computeBrickBuildPreview({double maxScanDist = 240.0}) {
    if (!world.byteWorld.byteWorldReady()) {
      return null;
    }
    final WeaponBallisticsProfile profile = ballisticsForWeapon(Mod.BRICK);
    final Vec2 center = owner.centerPoint();
    final double dirX = cos(gun.angle);
    final double dirY = sin(gun.angle);
    final double muzzleOffset = gun.size.x * 0.5;

    double px = center.x + dirX * muzzleOffset;
    double py = center.y + dirY * muzzleOffset;
    double vx = dirX * profile.launchSpeed;
    double vy = dirY * profile.launchSpeed;

    final double worldGravityY = world.gravity.y;
    final double gy = worldGravityY * profile.gravityAffect;

    const double dt = 0.008;
    double traveled = 0.0;
    final List<Vec2> pathPoints = [Vec2(px, py)];

    while (traveled < maxScanDist) {
      final double prevX = px;
      final double prevY = py;
      vy += gy * dt;
      px += vx * dt;
      py += vy * dt;
      traveled += sqrt((px - prevX) * (px - prevX) + (py - prevY) * (py - prevY));
      pathPoints.add(Vec2(px, py));

      final int sx = px.round();
      final int sy = py.round();
      if (sx < 0 ||
          sy < 0 ||
          sx >= world.byteWorld.width ||
          sy >= world.byteWorld.height) {
        return null;
      }
      if (world.byteWorld.isSolid(sx, sy)) {
        final ({Point<int> origin, bool snappedToBrick}) aligned =
            BrickBuilder.previewAlignedOrigin(
                world.byteWorld, Vec2(px, py), Vec2(vx, vy));
        if (!aligned.snappedToBrick) {
          return null;
        }
        return BrickBuildPreview(
          pathPoints: pathPoints,
          impactPoint: Vec2(px, py),
          brickOrigin: aligned.origin,
        );
      }
    }
    return null;
  }

  void drawWeaponHelper(
          CanvasRenderingContext2D context, Point<int> center, bool drawCurrentWeapon) =>
      _drawWeaponHelper(context, center, drawCurrentWeapon);

  void draw(CanvasRenderingContext2D context) => _draw(context);

  bool reloading() => weapons[selectedWeaponIndex].reloading();
  int reloadPercent() => weapons[selectedWeaponIndex].reloadPercent();
}


class LaserSightTrace {
  final Vec2 start;
  final Vec2 dir;
  final double totalDistance;
  final double? terrainHitDistance;
  final List<Vec2> playerHits;

  const LaserSightTrace({
    required this.start,
    required this.dir,
    required this.totalDistance,
    required this.terrainHitDistance,
    required this.playerHits,
  });

  bool get hasLivePlayerInPath => playerHits.isNotEmpty;

  String get beamColorMode => hasLivePlayerInPath ? "green" : "red";

  Vec2 get end =>
      Vec2(start.x + dir.x * totalDistance, start.y + dir.y * totalDistance);
}

class WeaponBallisticsProfile {
  final double launchSpeed;
  final double gravityAffect;

  const WeaponBallisticsProfile({
    required this.launchSpeed,
    required this.gravityAffect,
  });
}

class TrajectoryGuideTrace {
  final List<Vec2> points;
  final Vec2 crosshair;

  const TrajectoryGuideTrace({
    required this.points,
    required this.crosshair,
  });
}

class BrickBuildPreview {
  final List<Vec2> pathPoints;
  final Vec2 impactPoint;
  final Point<int> brickOrigin;

  const BrickBuildPreview({
    required this.pathPoints,
    required this.impactPoint,
    required this.brickOrigin,
  });
}

