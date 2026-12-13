import 'dart:math';

import 'package:dart2d/net/net.dart';
import 'package:dart2d/sprites/mods.dart';
import 'package:dart2d/util/death_score_taunts.dart';
import 'package:injectable/injectable.dart';

/// Categories of gameplay events tracked in the 3-second circular buffer.
enum DeathEventType {
  damage,
  nearDeath,
  powerupPickup,
  ropeAttachProjectile,
  ropeAttachPlayer,
  sharkBoosted,
  emojiTaunt,
  spawn,
  flightFuelEmpty,
  death,
}

/// A single lightweight gameplay event stored in [DeathScoreReporter]'s
/// 3-second ring buffer.
class DeathEvent {
  final double timestamp;
  final DeathEventType type;
  final String victimId;
  final String? sourceId;
  final Mod? mod;
  final int damage;
  final bool shieldBroken;
  final bool wasAirborne;
  final double speed;
  final bool isSelfDamage;
  final bool wasNearDeath;
  final String? detail;

  const DeathEvent({
    required this.timestamp,
    required this.type,
    required this.victimId,
    this.sourceId,
    this.mod,
    this.damage = 0,
    this.shieldBroken = false,
    this.wasAirborne = false,
    this.speed = 0.0,
    this.isSelfDamage = false,
    this.wasNearDeath = false,
    this.detail,
  });
}

/// Scored summary produced by replaying the 3-second circular buffer on death.
class DeathScoreReport {
  final String victimId;
  final String? killerId;
  final int score;
  final int stepCount;
  final List<String> tags;
  final String? highlight;

  const DeathScoreReport({
    required this.victimId,
    required this.killerId,
    required this.score,
    required this.stepCount,
    required this.tags,
    this.highlight,
  });

  String get ratingLabel {
    if (score >= DeathScoreReporter.LEGENDARY_SCORE_THRESHOLD) {
      return 'PURE CHAOS';
    }
    if (score >= DeathScoreReporter.HILARIOUS_SCORE_THRESHOLD) {
      return 'HILARIOUS';
    }
    if (score >= DeathScoreReporter.UNEXPECTED_SCORE_THRESHOLD) {
      return 'UNEXPECTED';
    }
    return 'CLASSIC';
  }

  /// Concise banner string rendered on the player's death screen.
  String formatDeathBanner() {
    if (highlight == null || highlight!.isEmpty) {
      return 'Death score $score';
    }
    return 'Death score $score: $highlight';
  }
}

/// Commander-only 3-second circular event buffer that replays the chain of
/// events leading up to a player's death and scores how chaotic, hilarious, or
/// unexpected it was.
@Singleton(scope: 'world')
class DeathScoreReporter {
  /// Rolling window length in seconds.
  static const double BUFFER_WINDOW_SECONDS = 4.0;

  /// Fixed circular buffer slot count.
  static const int BUFFER_CAPACITY = 256;

  /// Cooldown within which identical noisy damage ticks collapse into one step.
  static const double STEP_DEDUP_WINDOW_SECONDS = 0.40;

  /// Health threshold (with 0 shield) considered "near death".
  static const int NEAR_DEATH_HP_THRESHOLD = 20;

  /// Speed threshold (px/s) considered a high-velocity impact or launch.
  static const double HIGH_SPEED_THRESHOLD = 320.0;

  // --- Scoring Constants ---
  /// Minimum score awarded for any recorded death.
  static const int BASE_DEATH_SCORE = 50;
  /// Points added for each distinct causal step in the 3s replay.
  static const int PER_DISTINCT_STEP_POINTS = 45;
  /// Bonus when the death chain has at least 3 distinct steps.
  static const int THREE_STEP_CHAIN_BONUS = 90;
  /// Bonus when the death chain has at least 5 distinct steps.
  static const int FIVE_STEP_CHAIN_BONUS = 180;

  /// Bonus when the victim took damage while airborne.
  static const int AIRBORNE_HIT_POINTS = 60;
  /// Bonus when the victim took damage at or above [HIGH_SPEED_THRESHOLD].
  static const int HIGH_SPEED_POINTS = 70;
  /// Bonus when the victim's shield was broken in the 3s window.
  static const int SHIELD_BREAK_POINTS = 40;
  /// Bonus per additional distinct enemy attacker in the 3s window.
  static const int MULTI_ATTACKER_PER_EXTRA_POINTS = 85;
  /// Killing blow damage at or above this value earns [OVERKILL_BONUS_POINTS].
  static const int OVERKILL_DAMAGE_THRESHOLD = 45;
  /// Bonus for a heavy killing blow (>= [OVERKILL_DAMAGE_THRESHOLD]).
  static const int OVERKILL_BONUS_POINTS = 55;
  /// Bonus when the victim damaged or killed themselves.
  static const int SELF_OWN_POINTS = 110;

  /// Bonus for attaching a rope to any projectile within 3s before dying.
  static const int ROPE_ON_PROJECTILE_POINTS = 180;
  /// Higher bonus for attaching a rope to the killer's own projectile.
  static const int ROPE_ON_KILLER_PROJECTILE_POINTS = 260;
  /// Bonus for grappling another player with a rope within 3s before dying.
  static const int ROPE_ON_PLAYER_POINTS = 95;

  /// Bonus for surviving at near-death HP briefly before the fatal hit.
  static const int NEAR_DEATH_SURVIVAL_POINTS = 100;
  /// Bonus for grabbing a powerup while near death just before dying.
  static const int CLUTCH_POWERUP_POINTS = 90;
  /// Bonus when the killer clutched a near-death powerup and revenge-killed.
  static const int REVENGE_KILL_POINTS = 175;
  /// Bonus when both killer and victim died within the same 3s window.
  static const int KARMA_MUTUAL_KILL_POINTS = 140;

  /// Bonus when 2 distinct players took damage in the same 3s chaos window.
  static const int CHAOS_MULTI_VICTIM_POINTS = 120;
  /// Higher bonus when 3+ distinct players took damage in the same 3s window.
  static const int CHAOS_EVERYONE_DAMAGED_POINTS = 150;
  /// Bonus for environmental or comedy finishes (lava, drowning, shark, etc.).
  static const int ENVIRONMENTAL_FINISH_POINTS = 110;
  /// Bonus for dying while the mystery weapon roulette is still spinning.
  static const int ROULETTE_TRAGEDY_POINTS = 85;
  /// Bonus when killed by a shark whose speed was boosted in the 3s window.
  static const int TURBO_SHARK_POINTS = 190;
  /// Higher bonus when you boosted the shark yourself before it killed you.
  static const int TURBO_SHARK_BACKFIRE_POINTS = 240;
  /// Bonus when the victim sent an emoji reaction within 3s before dying.
  static const int FAMOUS_LAST_WORDS_POINTS = 135;
  /// Bonus for dying within 3s of spawning.
  static const int SPAWN_SPEEDRUN_POINTS = 160;
  /// Bonus when jetpack or wings fuel ran out mid-air within 3s before dying.
  static const int ICARUS_POINTS = 130;
  /// Bonus when the killer was already dead when their lingering attack killed.
  static const int POSTHUMOUS_KILL_POINTS = 185;
  /// Bonus when weapon/blast damage knocked the victim into lava or water.
  static const int KNOCKED_INTO_HAZARD_POINTS = 155;
  /// Bonus when hit by a swarm/trap weapon then finished by another weapon.
  static const int SWARM_TRAP_COMBO_POINTS = 125;

  // --- Rating Thresholds ---
  /// Minimum score labeled as `UNEXPECTED`.
  static const int UNEXPECTED_SCORE_THRESHOLD = 220;
  /// Minimum score labeled as `HILARIOUS`.
  static const int HILARIOUS_SCORE_THRESHOLD = 400;
  /// Minimum score labeled as `PURE CHAOS`.
  static const int LEGENDARY_SCORE_THRESHOLD = 650;

  final Network _network;
  final List<DeathEvent?> _ring =
      List<DeathEvent?>.filled(BUFFER_CAPACITY, null);
  int _writeIndex = 0;
  int _count = 0;
  double _now = 0.0;
  final Map<String, DeathScoreReport> _lastReportByVictim =
      <String, DeathScoreReport>{};

  DeathScoreReporter(this._network);

  double get now => _now;

  bool get _isCommander => _network.isCommander();

  DeathScoreReport? lastReportFor(String victimId) =>
      _lastReportByVictim[victimId];

  void reset() {
    _ring.fillRange(0, BUFFER_CAPACITY, null);
    _writeIndex = 0;
    _count = 0;
    _now = 0.0;
    _lastReportByVictim.clear();
  }

  /// Advances the reporter's monotonic world clock.
  void tick(double duration) {
    if (!_isCommander || duration <= 0.0) {
      return;
    }
    _now += duration;
  }

  void _push(DeathEvent event) {
    if (!_isCommander) {
      return;
    }
    _ring[_writeIndex] = event;
    _writeIndex = (_writeIndex + 1) % BUFFER_CAPACITY;
    if (_count < BUFFER_CAPACITY) {
      _count++;
    }
  }

  /// Returns all events in `[_now - BUFFER_WINDOW_SECONDS, _now]` in
  /// chronological order.
  List<DeathEvent> recentEvents() {
    if (_count == 0) {
      return const <DeathEvent>[];
    }
    final double cutoff = _now - BUFFER_WINDOW_SECONDS;
    final int startIdx =
        _count < BUFFER_CAPACITY ? 0 : _writeIndex;
    final List<DeathEvent> out = <DeathEvent>[];
    for (int i = 0; i < _count; i++) {
      final DeathEvent? ev = _ring[(startIdx + i) % BUFFER_CAPACITY];
      if (ev != null && ev.timestamp >= cutoff) {
        out.add(ev);
      }
    }
    return out;
  }

  void recordDamage({
    required String victimId,
    String? sourceId,
    required Mod mod,
    required int damage,
    bool shieldBroken = false,
    bool wasAirborne = false,
    double speed = 0.0,
    bool isSelfDamage = false,
  }) {
    _push(DeathEvent(
      timestamp: _now,
      type: DeathEventType.damage,
      victimId: victimId,
      sourceId: sourceId,
      mod: mod,
      damage: damage,
      shieldBroken: shieldBroken,
      wasAirborne: wasAirborne,
      speed: speed,
      isSelfDamage: isSelfDamage,
    ));
  }

  void recordNearDeath({
    required String victimId,
    String? sourceId,
    required Mod mod,
  }) {
    _push(DeathEvent(
      timestamp: _now,
      type: DeathEventType.nearDeath,
      victimId: victimId,
      sourceId: sourceId,
      mod: mod,
      wasNearDeath: true,
    ));
  }

  void recordPowerupPickup({
    required String victimId,
    required String powerupName,
    bool wasNearDeath = false,
  }) {
    _push(DeathEvent(
      timestamp: _now,
      type: DeathEventType.powerupPickup,
      victimId: victimId,
      wasNearDeath: wasNearDeath,
      detail: powerupName,
    ));
  }

  void recordRopeAttachProjectile({
    required String ownerId,
    String? projectileOwnerId,
    String? detail,
  }) {
    _push(DeathEvent(
      timestamp: _now,
      type: DeathEventType.ropeAttachProjectile,
      victimId: ownerId,
      sourceId: projectileOwnerId,
      detail: detail,
    ));
  }

  void recordRopeAttachPlayer({
    required String ownerId,
    required String targetPlayerId,
  }) {
    _push(DeathEvent(
      timestamp: _now,
      type: DeathEventType.ropeAttachPlayer,
      victimId: ownerId,
      sourceId: targetPlayerId,
    ));
  }

  /// Records a shark receiving a speed boost (e.g. shot or blasted by explosion).
  void recordSharkBoosted({
    required String boosterId,
    double speed = 0.0,
    int? sharkId,
  }) {
    _push(DeathEvent(
      timestamp: _now,
      type: DeathEventType.sharkBoosted,
      victimId: boosterId,
      sourceId: boosterId,
      mod: Mod.SHARK,
      speed: speed,
      detail: sharkId?.toString(),
    ));
  }

  /// Records a player sending an emoji reaction ("famous last words").
  void recordEmojiTaunt({
    required String playerId,
    String? emoji,
  }) {
    _push(DeathEvent(
      timestamp: _now,
      type: DeathEventType.emojiTaunt,
      victimId: playerId,
      detail: emoji,
    ));
  }

  /// Records a player spawning into the match.
  void recordSpawn({required String playerId}) {
    _push(DeathEvent(
      timestamp: _now,
      type: DeathEventType.spawn,
      victimId: playerId,
    ));
  }

  /// Records jetpack or wings expiring while the player is mid-air.
  void recordFlightFuelEmpty({
    required String playerId,
    String? detail,
  }) {
    _push(DeathEvent(
      timestamp: _now,
      type: DeathEventType.flightFuelEmpty,
      victimId: playerId,
      wasAirborne: true,
      detail: detail,
    ));
  }

  /// Records a player death, replays the 3-second ring buffer, and returns the
  /// scored [DeathScoreReport] (or `null` if not running on the commander).
  DeathScoreReport? evaluateDeath({
    required String victimId,
    String? killerId,
    required Mod killingMod,
    int killingDamage = 0,
    bool wasRouletteSpinning = false,
    bool killerDead = false,
  }) {
    if (!_isCommander) {
      return null;
    }

    _push(DeathEvent(
      timestamp: _now,
      type: DeathEventType.death,
      victimId: victimId,
      sourceId: killerId,
      mod: killingMod,
      damage: killingDamage,
    ));

    final List<DeathEvent> window = recentEvents();
    int score = BASE_DEATH_SCORE;
    final List<String> tags = <String>[];
    String? topHighlight;
    int topHighlightPoints = 0;

    void addTag(String tag) {
      if (!tags.contains(tag)) {
        tags.add(tag);
      }
    }

    void addBoost(String tag, int points, {String? tauntKey}) {
      score += points;
      addTag(tag);
      if (tauntKey != null && points > topHighlightPoints) {
        topHighlightPoints = points;
        topHighlight = pickDeathScoreTaunt(tauntKey);
      }
    }

    // 1. Count distinct causal steps involving the victim (collapsing rapid
    //    repeated ticks from the same source + mod).
    int stepCount = 0;
    DeathEvent? prevStep;
    final Set<String> attackers = <String>{};
    bool hadAirborne = false;
    bool hadHighSpeed = false;
    bool hadShieldBreak = false;
    bool hadSelfDamage = false;
    bool hadRopeProjectile = false;
    bool hadRopeKillerProjectile = false;
    bool hadRopePlayer = false;
    bool hadNearDeath = false;
    bool hadClutchPowerup = false;
    bool hadEmojiTaunt = false;
    bool hadRecentSpawn = false;
    bool hadFlightFuelEmpty = false;
    bool hadNonHazardDamage = false;
    bool hadSwarmOrTrapCombo = false;

    for (final DeathEvent ev in window) {
      if (ev.victimId != victimId) {
        continue;
      }
      final bool isDuplicateTick = prevStep != null &&
          prevStep.type == ev.type &&
          prevStep.sourceId == ev.sourceId &&
          prevStep.mod == ev.mod &&
          (ev.timestamp - prevStep.timestamp) < STEP_DEDUP_WINDOW_SECONDS;
      if (!isDuplicateTick) {
        stepCount++;
        prevStep = ev;
      }

      switch (ev.type) {
        case DeathEventType.damage:
          if (ev.sourceId != null && ev.sourceId != victimId) {
            attackers.add(ev.sourceId!);
          }
          if (ev.isSelfDamage) hadSelfDamage = true;
          if (ev.wasAirborne) hadAirborne = true;
          if (ev.speed >= HIGH_SPEED_THRESHOLD) hadHighSpeed = true;
          if (ev.shieldBroken) hadShieldBreak = true;
          if (ev.mod != null &&
              ev.mod != Mod.DROWNING &&
              ev.mod != Mod.LAVA) {
            hadNonHazardDamage = true;
          }
          if (ev.mod != null &&
              _isSwarmOrTrapMod(ev.mod!) &&
              ev.mod != killingMod) {
            hadSwarmOrTrapCombo = true;
          }
          break;
        case DeathEventType.ropeAttachProjectile:
          hadRopeProjectile = true;
          if (killerId != null && ev.sourceId == killerId) {
            hadRopeKillerProjectile = true;
          }
          break;
        case DeathEventType.ropeAttachPlayer:
          hadRopePlayer = true;
          break;
        case DeathEventType.nearDeath:
          hadNearDeath = true;
          break;
        case DeathEventType.powerupPickup:
          if (ev.wasNearDeath || hadNearDeath) {
            hadClutchPowerup = true;
          }
          break;
        case DeathEventType.emojiTaunt:
          hadEmojiTaunt = true;
          break;
        case DeathEventType.spawn:
          hadRecentSpawn = true;
          break;
        case DeathEventType.flightFuelEmpty:
          hadFlightFuelEmpty = true;
          break;
        case DeathEventType.sharkBoosted:
        case DeathEventType.death:
          break;
      }
    }

    stepCount = max(1, stepCount);
    score += stepCount * PER_DISTINCT_STEP_POINTS;
    if (stepCount >= 5) {
      addBoost(
        '${stepCount}-Step Chain',
        FIVE_STEP_CHAIN_BONUS,
        tauntKey: 'chain_5',
      );
    } else if (stepCount >= 3) {
      addBoost(
        '${stepCount}-Step Chain',
        THREE_STEP_CHAIN_BONUS,
        tauntKey: 'chain_3',
      );
    }

    // 2. Rope shenanigans.
    if (hadRopeKillerProjectile) {
      addBoost(
        'Roped Killer Shot',
        ROPE_ON_KILLER_PROJECTILE_POINTS,
        tauntKey: 'Roped Killer Shot',
      );
    } else if (hadRopeProjectile) {
      addBoost(
        'Rope-to-Shot',
        ROPE_ON_PROJECTILE_POINTS,
        tauntKey: 'Rope-to-Shot',
      );
    }
    if (hadRopePlayer) {
      addBoost(
        'Player Grapple',
        ROPE_ON_PLAYER_POINTS,
        tauntKey: 'Player Grapple',
      );
    }

    // 3. Near-death clutch & revenge: if the killer survived a near-death +
    //    powerup clutch within the last 3s and then killed their attacker!
    bool killerRevengeClutch = false;
    bool mutualKarma = false;
    if (killerId != null && killerId != victimId) {
      bool killerWasNearDeath = false;
      bool killerClutchedPowerup = false;
      bool victimHitKiller = false;
      for (final DeathEvent ev in window) {
        if (ev.victimId == killerId) {
          if (ev.type == DeathEventType.nearDeath) {
            killerWasNearDeath = true;
          } else if (ev.type == DeathEventType.powerupPickup &&
              (ev.wasNearDeath || killerWasNearDeath)) {
            killerClutchedPowerup = true;
          } else if (ev.type == DeathEventType.damage &&
              ev.sourceId == victimId) {
            victimHitKiller = true;
          } else if (ev.type == DeathEventType.death) {
            mutualKarma = true;
          }
        }
      }
      if (killerWasNearDeath && killerClutchedPowerup && victimHitKiller) {
        killerRevengeClutch = true;
      }
    }

    if (killerRevengeClutch) {
      addBoost(
        'Clutch Revenge',
        REVENGE_KILL_POINTS,
        tauntKey: 'Clutch Revenge',
      );
    } else if (hadClutchPowerup) {
      addBoost(
        'Near-Death Clutch',
        CLUTCH_POWERUP_POINTS,
        tauntKey: 'Near-Death Clutch',
      );
    } else if (hadNearDeath) {
      score += NEAR_DEATH_SURVIVAL_POINTS;
    }

    if (mutualKarma) {
      addBoost(
        'Mutual Karma',
        KARMA_MUTUAL_KILL_POINTS,
        tauntKey: 'Mutual Karma',
      );
    }

    // 4. Chaos: multiple distinct players damaged in the same 3s window.
    final Set<String> allDamagedPlayers = <String>{};
    for (final DeathEvent ev in window) {
      if (ev.type == DeathEventType.damage || ev.type == DeathEventType.death) {
        allDamagedPlayers.add(ev.victimId);
      }
    }
    if (allDamagedPlayers.length >= 3) {
      addBoost(
        'Total Chaos',
        CHAOS_EVERYONE_DAMAGED_POINTS,
        tauntKey: 'Total Chaos',
      );
    } else if (allDamagedPlayers.length >= 2) {
      addBoost(
        'Multi-Hit Chaos',
        CHAOS_MULTI_VICTIM_POINTS,
        tauntKey: 'Multi-Hit Chaos',
      );
    }

    // 5. Combat, physics & environment bonuses.
    if (hadSelfDamage || killerId == victimId) {
      addBoost(
        'Self-Own',
        SELF_OWN_POINTS,
        tauntKey: 'Self-Own',
      );
    }
    if (attackers.length >= 2) {
      addBoost(
        'Crossfire',
        (attackers.length - 1) * MULTI_ATTACKER_PER_EXTRA_POINTS,
        tauntKey: 'Crossfire',
      );
    }
    if (hadAirborne) {
      addBoost(
        'Mid-Air',
        AIRBORNE_HIT_POINTS,
        tauntKey: 'Mid-Air',
      );
    }
    if (hadHighSpeed) {
      addBoost(
        'High-Speed',
        HIGH_SPEED_POINTS,
        tauntKey: 'High-Speed',
      );
    }
    if (hadShieldBreak) {
      score += SHIELD_BREAK_POINTS;
    }
    if (killingDamage >= OVERKILL_DAMAGE_THRESHOLD) {
      addBoost(
        'Overkill',
        OVERKILL_BONUS_POINTS,
        tauntKey: 'Overkill',
      );
    }
    if (_isEnvironmentalOrComedyMod(killingMod)) {
      score += ENVIRONMENTAL_FINISH_POINTS;
      addTag(killingMod.name);
    }
    if (killingMod == Mod.SHARK) {
      bool anySharkBoosted = false;
      bool selfBoostedShark = false;
      for (final DeathEvent ev in window) {
        if (ev.type == DeathEventType.sharkBoosted) {
          anySharkBoosted = true;
          if (ev.victimId == victimId) {
            selfBoostedShark = true;
          }
        }
      }
      if (selfBoostedShark) {
        addBoost(
          'Turbo Shark Backfire',
          TURBO_SHARK_BACKFIRE_POINTS,
          tauntKey: 'Turbo Shark Backfire',
        );
      } else if (anySharkBoosted) {
        addBoost(
          'Turbo Shark',
          TURBO_SHARK_POINTS,
          tauntKey: 'Turbo Shark',
        );
      }
    }
    if (wasRouletteSpinning) {
      addBoost(
        'Spin Interrupted',
        ROULETTE_TRAGEDY_POINTS,
        tauntKey: 'Spin Interrupted',
      );
    }
    if (hadEmojiTaunt) {
      addBoost(
        'Famous Last Words',
        FAMOUS_LAST_WORDS_POINTS,
        tauntKey: 'Famous Last Words',
      );
    }
    if (hadRecentSpawn) {
      addBoost(
        'Spawn Speedrun',
        SPAWN_SPEEDRUN_POINTS,
        tauntKey: 'Spawn Speedrun',
      );
    }
    if (hadFlightFuelEmpty) {
      addBoost(
        'Icarus',
        ICARUS_POINTS,
        tauntKey: 'Icarus',
      );
    }
    if (killerDead && killerId != null && killerId != victimId) {
      addBoost(
        'From Beyond',
        POSTHUMOUS_KILL_POINTS,
        tauntKey: 'From Beyond',
      );
    }
    if ((killingMod == Mod.DROWNING || killingMod == Mod.LAVA) &&
        hadNonHazardDamage) {
      addBoost(
        'Floor Removed',
        KNOCKED_INTO_HAZARD_POINTS,
        tauntKey: 'Floor Removed',
      );
    }
    if (hadSwarmOrTrapCombo) {
      addBoost(
        'Double Ambush',
        SWARM_TRAP_COMBO_POINTS,
        tauntKey: 'Double Ambush',
      );
    }

    final DeathScoreReport report = DeathScoreReport(
      victimId: victimId,
      killerId: killerId,
      score: score,
      stepCount: stepCount,
      tags: tags,
      highlight: topHighlight,
    );
    _lastReportByVictim[victimId] = report;
    return report;
  }

  static bool _isEnvironmentalOrComedyMod(Mod mod) {
    return mod == Mod.DROWNING ||
        mod == Mod.LAVA ||
        mod == Mod.ANVIL_PORTAL ||
        mod == Mod.SHARK ||
        mod == Mod.KITTEN ||
        mod == Mod.PENCIL_YETI ||
        mod == Mod.SKUNK ||
        mod == Mod.BEEHIVE;
  }

  static bool _isSwarmOrTrapMod(Mod mod) {
    return mod == Mod.BEEHIVE ||
        mod == Mod.BLUEBOTTLE ||
        mod == Mod.SKUNK ||
        mod == Mod.HEDGEHOG ||
        mod == Mod.LITTER ||
        mod == Mod.ANVIL_PORTAL;
  }
}
