import 'dart:math';

import 'package:dart2d/net/helpers.dart';
import 'package:dart2d/net/state_updates.pb.dart';
import 'package:dart2d/phys/vec2.dart';
import 'package:dart2d/sprites/sprites.dart';
import 'package:dart2d/worlds/byteworld.dart';
import 'package:dart2d/worlds/world_themes.dart';
import 'package:dart2d/worlds/worm_world.dart';

/// Powerup location metadata used by [SpawnPointSelector].
class SpawnPowerupTarget {
  final Vec2 position;
  final bool isMystery;

  const SpawnPowerupTarget(this.position, {this.isMystery = false});
}

/// World context used to grade candidate spawn points.
class SpawnContext {
  final List<Vec2> otherPlayerPositions;
  final List<Vec2> hazardPositions;
  final List<SpawnPowerupTarget> powerups;
  final int playerScore;
  final int leaderScore;
  final int totalPowerupsPickedUp;
  final bool hasBottomHazard;

  const SpawnContext({
    this.otherPlayerPositions = const <Vec2>[],
    this.hazardPositions = const <Vec2>[],
    this.powerups = const <SpawnPowerupTarget>[],
    this.playerScore = 0,
    this.leaderScore = 0,
    this.totalPowerupsPickedUp = 0,
    this.hasBottomHazard = false,
  });
}

/// Selects safe, well-spaced spawn positions for players in a [ByteWorld]
/// by sampling [CANDIDATE_COUNT] clear candidates and grading each one.
class SpawnPointSelector {
  /// Number of clear candidate spawn points sampled and graded per selection.
  static const int CANDIDATE_COUNT = 5;

  /// Maximum random sampling attempts before falling back if fewer than
  /// [CANDIDATE_COUNT] clear candidates are found.
  static const int MAX_SAMPLE_ATTEMPTS = 120;

  /// Minimum preferred distance (in world pixels) from other active players;
  /// closer candidates receive a linear penalty.
  static const double MIN_SAFE_PLAYER_DIST = 220.0;

  /// Minimum preferred distance (in world pixels) from active hazards such as
  /// mines, gas clouds, and sharks; closer candidates are penalized.
  static const double MIN_SAFE_HAZARD_DIST = 140.0;

  /// Maximum distance (in world pixels) within which powerups grant a spawn
  /// bonus to trailing players or players without prior powerup pickups.
  static const double POWERUP_BONUS_RADIUS = 360.0;

  /// Minimum distance (in world pixels) from any powerup so players do not
  /// spawn directly on top of a pickup without walking to it.
  static const double MIN_POWERUP_SPAWN_DIST = 60.0;

  /// Score penalty applied when a candidate has no solid ground below it in a
  /// map with a lethal bottom hazard (water or lava).
  static const double FATAL_DROP_PENALTY = -1000.0;

  final ByteWorld byteWorld;
  final Random _random;

  SpawnPointSelector(this.byteWorld, {Random? random})
      : _random = random ?? Random();

  /// Builds a [SpawnContext] from live [world] state and selects the best spawn
  /// point for [spawningPlayer].
  static Vec2 findForWorld(
    WormWorld world, [
    Vec2? playerSize,
    PlayerInfoProto? spawningPlayer,
  ]) {
    final Vec2 size = playerSize ?? LocalPlayerSprite.DEFAULT_PLAYER_SIZE;
    final PlayerInfoProto? targetInfo =
        spawningPlayer ?? world.playerSprite?.info;
    final SpawnContext ctx = contextFromWorld(world, spawningPlayer: targetInfo);
    return SpawnPointSelector(world.byteWorld)
        .selectSpawnPoint(size, context: ctx);
  }

  /// Extracts active players, powerups, hazards, and score/theme context
  /// from [world].
  static SpawnContext contextFromWorld(
    WormWorld world, {
    PlayerInfoProto? spawningPlayer,
  }) {
    final List<Vec2> otherPlayers = <Vec2>[];
    final List<Vec2> hazards = <Vec2>[];
    final List<SpawnPowerupTarget> powerups = <SpawnPowerupTarget>[];
    int leaderScore = 0;
    bool hasBottomHazard = false;

    final gs = world.network().getGameState();
    for (final PlayerInfoProto p in gs.playerInfoList()) {
      if (p.score > leaderScore) {
        leaderScore = p.score;
      }
    }
    final ParsedGeneratedMap? activeMap =
        parseGeneratedMapName(gs.gameStateProto.mapName) ??
            parseGeneratedMapName(world.loader.selectedWorldName());
    hasBottomHazard = activeMap?.theme.id == WorldThemeId.ocean ||
        activeMap?.theme.id == WorldThemeId.volcano;

    for (final int id in world.spriteIndex.spriteIds()) {
      final Sprite? s = world.spriteIndex[id];
      if (s == null || s.remove) continue;
      if (s is LocalPlayerSprite) {
        if (s.inGame() &&
            (spawningPlayer == null ||
                s.info.connectionId != spawningPlayer.connectionId)) {
          otherPlayers.add(s.centerPoint());
        }
      } else if (s is Powerup) {
        powerups.add(SpawnPowerupTarget(
          s.centerPoint(),
          isMystery: s.type == PowerUpType.POWERUP,
        ));
      } else if (s is HedgehogMine ||
          s is SkunkCapsuleProjectile ||
          s is HunterSharkProjectile) {
        hazards.add(s.centerPoint());
      }
    }

    return SpawnContext(
      otherPlayerPositions: otherPlayers,
      hazardPositions: hazards,
      powerups: powerups,
      playerScore: spawningPlayer?.score ?? 0,
      leaderScore: leaderScore,
      totalPowerupsPickedUp: spawningPlayer?.totalPowerupsPickedUp ?? 0,
      hasBottomHazard: hasBottomHazard,
    );
  }

  /// Samples up to [CANDIDATE_COUNT] clear points and returns the highest-graded
  /// spawn position for [playerSize] under [context].
  Vec2 selectSpawnPoint(
    Vec2 playerSize, {
    SpawnContext context = const SpawnContext(),
  }) {
    assert(byteWorld.byteWorldReady());
    final List<Vec2> candidates = _sampleClearCandidates(playerSize);
    if (candidates.isEmpty) {
      return byteWorld.randomNotSolidPoint(playerSize);
    }

    Vec2 bestPoint = candidates.first;
    double bestScore = gradeCandidate(bestPoint, playerSize, context);
    for (int i = 1; i < candidates.length; i++) {
      final Vec2 candidate = candidates[i];
      final double score = gradeCandidate(candidate, playerSize, context);
      if (score > bestScore) {
        bestScore = score;
        bestPoint = candidate;
      }
    }
    return bestPoint;
  }

  List<Vec2> _sampleClearCandidates(Vec2 playerSize) {
    final int w = byteWorld.width;
    final int h = byteWorld.height;
    final int pw = max(1, playerSize.x.ceil());
    final int ph = max(1, playerSize.y.ceil());
    final int minX = min(8, max(0, (w - pw) ~/ 2));
    final int maxX = max(minX + 1, w - pw - minX);
    final int safeMaxY = max(2, h - ph - 10);

    final List<Vec2> candidates = <Vec2>[];
    for (int attempt = 0;
        attempt < MAX_SAMPLE_ATTEMPTS && candidates.length < CANDIDATE_COUNT;
        attempt++) {
      final int x = minX + _random.nextInt(maxX - minX);
      final int y = _random.nextInt(safeMaxY);
      if (_isBoxClear(x, y, pw, ph)) {
        candidates.add(Vec2(x.toDouble(), y.toDouble()));
      }
    }
    return candidates;
  }

  bool _isBoxClear(int x, int y, int pw, int ph) {
    final int stepX = max(1, pw ~/ 3);
    final int stepY = max(1, ph ~/ 3);
    for (int sx = x; sx <= x + pw - 1; sx += stepX) {
      for (int sy = y; sy <= y + ph - 1; sy += stepY) {
        if (byteWorld.isSolid(sx, sy)) {
          return false;
        }
      }
    }
    // Also check far bottom-right corner in case step didn't land exactly on it.
    return !byteWorld.isSolid(x + pw - 1, y + ph - 1);
  }

  /// Grades a single [candidate] top-left spawn position using [context].
  /// Higher scores represent safer, more favorable spawn locations.
  double gradeCandidate(
    Vec2 candidate,
    Vec2 playerSize,
    SpawnContext context,
  ) {
    double score = 0.0;
    final Vec2 center = Vec2(
      candidate.x + playerSize.x * 0.5,
      candidate.y + playerSize.y * 0.5,
    );

    // 1. Keep distance from other active players.
    if (context.otherPlayerPositions.isNotEmpty) {
      double minDist = double.infinity;
      for (final Vec2 other in context.otherPlayerPositions) {
        final double d = _distance(center, other);
        if (d < minDist) minDist = d;
      }
      if (minDist < MIN_SAFE_PLAYER_DIST) {
        score -= 220.0 * (1.0 - minDist / MIN_SAFE_PLAYER_DIST);
      } else {
        score += min(40.0, (minDist - MIN_SAFE_PLAYER_DIST) * 0.08);
      }
    }

    // 2. Penalize proximity to active hazards (mines, gas clouds, sharks, snakes).
    if (context.hazardPositions.isNotEmpty) {
      double minHazardDist = double.infinity;
      for (final Vec2 hazard in context.hazardPositions) {
        final double d = _distance(center, hazard);
        if (d < minHazardDist) minHazardDist = d;
      }
      if (minHazardDist < MIN_SAFE_HAZARD_DIST) {
        score -= 260.0 * (1.0 - minHazardDist / MIN_SAFE_HAZARD_DIST);
      }
    }

    // 3. Penalize spawning directly on top of a powerup so the player must at
    // least walk a little bit to pick it up.
    if (context.powerups.isNotEmpty) {
      double minAnyPowerupDist = double.infinity;
      for (final SpawnPowerupTarget p in context.powerups) {
        final double d = _distance(center, p.position);
        if (d < minAnyPowerupDist) minAnyPowerupDist = d;
      }
      if (minAnyPowerupDist < MIN_POWERUP_SPAWN_DIST) {
        score -= 240.0 * (1.0 - minAnyPowerupDist / MIN_POWERUP_SPAWN_DIST);
      }
    }

    // 4. Low-score players get a bonus for spawning near (but not on) any powerup.
    final int deficit = max(0, context.leaderScore - context.playerScore);
    if (deficit > 0 && context.powerups.isNotEmpty) {
      double minPowerupDist = double.infinity;
      for (final SpawnPowerupTarget p in context.powerups) {
        final double d = _distance(center, p.position);
        if (d < minPowerupDist) minPowerupDist = d;
      }
      if (minPowerupDist >= MIN_POWERUP_SPAWN_DIST &&
          minPowerupDist < POWERUP_BONUS_RADIUS) {
        final double bonusScale = min(90.0, 35.0 + deficit * 15.0);
        final double t = (minPowerupDist - MIN_POWERUP_SPAWN_DIST) /
            (POWERUP_BONUS_RADIUS - MIN_POWERUP_SPAWN_DIST);
        score += (1.0 - t) * bonusScale;
      }
    }

    // 5. Players who have never picked up a powerup get a bonus near (but not on)
    // mystery powerups.
    if (context.totalPowerupsPickedUp == 0 && context.powerups.isNotEmpty) {
      double minMysteryDist = double.infinity;
      for (final SpawnPowerupTarget p in context.powerups) {
        if (!p.isMystery) continue;
        final double d = _distance(center, p.position);
        if (d < minMysteryDist) minMysteryDist = d;
      }
      if (minMysteryDist >= MIN_POWERUP_SPAWN_DIST &&
          minMysteryDist < POWERUP_BONUS_RADIUS) {
        final double t = (minMysteryDist - MIN_POWERUP_SPAWN_DIST) /
            (POWERUP_BONUS_RADIUS - MIN_POWERUP_SPAWN_DIST);
        score += (1.0 - t) * 85.0;
      }
    }

    // 5. Big negative if dropping straight down leads into bottom water/lava.
    // 6. Penalize spawning over empty air; fatal if bottom water/lava is active.
    final double? dropToGround = _dropDistanceToSolid(candidate, playerSize);
    if (dropToGround == null) {
      if (context.hasBottomHazard) {
        score += FATAL_DROP_PENALTY;
      } else {
        // No solid terrain underneath: player falls all the way to the world floor.
        score -= 45.0;
      }
    } else if (dropToGround > 340.0) {
      // Very long mid-air drop leaves the player exposed before landing.
      score -= 20.0;
    }

    // 6. Negative if the player has too little room to maneuver around the spawn.
    // 7. Negative if the player has too little room to maneuver around the spawn.
    score += _maneuverRoomScore(candidate, playerSize);

    return score;
  }

  /// Returns vertical distance from the bottom of [candidate] to solid terrain
  /// below, or `null` if no solid terrain exists before the bottom hazard zone.
  double? _dropDistanceToSolid(Vec2 candidate, Vec2 playerSize) {
    final int leftFootX = candidate.x.round().clamp(0, byteWorld.width - 1);
    final int midFootX =
        (candidate.x + playerSize.x * 0.5).round().clamp(0, byteWorld.width - 1);
    final int rightFootX =
        (candidate.x + playerSize.x - 1).round().clamp(0, byteWorld.width - 1);
    final int startY =
        (candidate.y + playerSize.y).round().clamp(0, byteWorld.height - 1);
    final int limitY = max(startY, byteWorld.height - 6);

    for (int y = startY; y < limitY; y += 4) {
      if (byteWorld.isSolid(leftFootX, y) ||
          byteWorld.isSolid(midFootX, y) ||
          byteWorld.isSolid(rightFootX, y)) {
        return (y - startY).toDouble();
      }
    }
    return null;
  }

  double _maneuverRoomScore(Vec2 candidate, Vec2 playerSize) {
    final int x = candidate.x.round();
    final int y = candidate.y.round();
    final int pw = playerSize.x.round();
    final int ph = playerSize.y.round();
    final int midY = (y + ph ~/ 2).clamp(0, byteWorld.height - 1);
    final int midX = (x + pw ~/ 2).clamp(0, byteWorld.width - 1);

    const int maxProbe = 48;
    const int step = 8;

    int leftClear = 0;
    for (int d = step; d <= maxProbe; d += step) {
      if (x - d < 0 || byteWorld.isSolid(x - d, midY)) break;
      leftClear = d;
    }
    int rightClear = 0;
    for (int d = step; d <= maxProbe; d += step) {
      if (x + pw - 1 + d >= byteWorld.width ||
          byteWorld.isSolid(x + pw - 1 + d, midY)) break;
      rightClear = d;
    }
    int upClear = 0;
    for (int d = step; d <= maxProbe; d += step) {
      if (y - d < 0 || byteWorld.isSolid(midX, y - d)) break;
      upClear = d;
    }

    double penalty = 0.0;
    final int horizRoom = leftClear + rightClear;
    if (horizRoom < 40) {
      penalty -= 140.0 * (1.0 - horizRoom / 40.0);
    }
    if (upClear < 16) {
      penalty -= 60.0 * (1.0 - upClear / 16.0);
    }
    return penalty;
  }

  static double _distance(Vec2 a, Vec2 b) {
    final double dx = a.x - b.x;
    final double dy = a.y - b.y;
    return sqrt(dx * dx + dy * dy);
  }
}
