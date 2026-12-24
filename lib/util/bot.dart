import 'dart:math';

import 'package:dart2d/net/net.dart';
import 'package:dart2d/net/state_updates.pb.dart';
import 'package:dart2d/phys/vec2.dart';
import 'package:dart2d/sprites/sprites.dart';
import 'package:dart2d/util/util.dart';
import 'package:dart2d/weapons/abstractweapon.dart';
import 'package:dart2d/weapons/weapon_state.dart';
import 'package:dart2d/worlds/byteworld.dart';
import 'package:injectable/injectable.dart';
import 'package:logging/logging.dart' show Logger;

/**
 * Adaptive AI bot that can be activated by appending "bot" as an URL argument
 * of the session.
 */
@Injectable()
class Bot {
  static const String LOCAL_BOT_ID_PREFIX = 'bot:';

  /// Returns true if [connectionId] belongs to an in-process local bot.
  static bool isLocalBotConnectionId(String? connectionId) =>
      connectionId != null && connectionId.startsWith(LOCAL_BOT_ID_PREFIX);

  static const double WEAPON_CHANGE_TIME = 3.0;
  static const double WEAPON_CHANGE_SKEW = 4.0;
  static const double CHANGE_TARGET_TIME = 3.0;

  static const double MIN_SIGHT_RANGE = 500.0;
  static const double MAX_SIGHT_RANGE = 850.0;
  static const double THROUGH_WALL_AWARENESS_RANGE = 300.0;
  static const double MIN_POWERUP_RANGE = 220.0;
  static const double MAX_POWERUP_RANGE = 500.0;
  static const double EDGE_TURN_MARGIN = 80.0;
  static const double POWERUP_STUCK_SECONDS = 0.9;
  static const double POWERUP_IGNORE_SECONDS = 6.0;

  final Logger log = new Logger('Bot');
  Network _network;
  SpriteIndex _spriteIndex;
  SelfPlayerInfoProvider _selfPlayerInfoProvider;
  late KeyState _localKeyState;

  double _weaponChangeTime = WEAPON_CHANGE_TIME;
  double _changeTargetTime = CHANGE_TARGET_TIME;
  double _exploreTimeRemaining = 3.0;
  int _exploreDir = 1;
  double _botTime = 0.0;
  double _burstTimer = 0.0;
  Random _random = new Random();

  LocalPlayerSprite? _controlledSprite = null;
  LocalPlayerSprite? _currentTargetSprite = null;

  int _stuckFrames = 0;
  Vec2? _stuckAt = null;
  int? _chasedPowerupId = null;
  double _powerupStuckSeconds = 0.0;
  Vec2? _powerupProgressPos = null;
  final Map<int, double> _ignoredPowerupsUntil = <int, double>{};

  Bot(this._network, this._spriteIndex, this._selfPlayerInfoProvider,
      KeyState localKeyState) {
    this._localKeyState = localKeyState;
    _exploreDir = _random.nextBool() ? 1 : -1;
  }

  /// Normalized difficulty in `[0.0, 1.0]` based on score difference against
  /// the leading opponent: `1.0` when far behind (true aim), `0.5` when tied,
  /// `0.0` when far ahead (relaxed aim & shorter sight).
  double computeDifficulty() {
    final PlayerInfoProto? selfInfo = _selfPlayerInfoProvider.getSelfInfo();
    if (selfInfo == null) {
      return 0.5;
    }
    int bestOpponentScore = selfInfo.score;
    bool foundOpponent = false;
    for (final PlayerInfoProto info in _network.getGameState().playerInfoList()) {
      if (info.connectionId == selfInfo.connectionId) {
        continue;
      }
      if (!foundOpponent || info.score > bestOpponentScore) {
        bestOpponentScore = info.score;
        foundOpponent = true;
      }
    }
    if (!foundOpponent) {
      return 0.5;
    }
    final int scoreDiff = selfInfo.score - bestOpponentScore;
    return ((4 - scoreDiff) / 8.0).clamp(0.0, 1.0);
  }

  tick(double duration) {
    _botTime += duration;
    _burstTimer += duration;
    if (!_hasValidControlledSprite()) {
      _resetControlledState();
      if (!_findPlayerSprite()) {
        return;
      }
    }

    final double difficulty = computeDifficulty();
    _verifyTarget(difficulty);
    final Powerup? nearbyPowerup =
        _trackPowerupProgress(_findNearbyPowerup(difficulty), duration, difficulty);
    final int? evadeDir = _computeEvadeDirection(difficulty);

    Vec2? moveGoal = nearbyPowerup?.position;
    if (moveGoal == null && _currentTargetSprite != null) {
      moveGoal = _currentTargetSprite!.position;
    }

    _maybeJumpOrFly(moveGoal, evadeJump: evadeDir != null && _isPointBlank(difficulty) && difficulty >= 0.35);

    if (_currentTargetSprite != null) {
      final double aimError = _aimAtTarget(difficulty);
      _updateFireKey(difficulty, aimError);
    } else {
      _localKeyState.onKeyUp(KeyCodeDart.UP);
      _localKeyState.onKeyUp(KeyCodeDart.DOWN);
      _localKeyState.onKeyUp(KeyCodeDart.F);
    }

    if (evadeDir != null) {
      _walkDirection(evadeDir);
    } else if (moveGoal != null) {
      _walkTowardX(moveGoal.x);
    } else {
      _exploreMap(duration);
    }

    _updateWeaponSelection(duration, difficulty);
  }

  bool _hasValidControlledSprite() {
    final LocalPlayerSprite? sprite = _controlledSprite;
    if (sprite == null || sprite.remove || !sprite.inGame()) {
      return false;
    }
    final PlayerInfoProto? info = _selfPlayerInfoProvider.getSelfInfo();
    if (info == null || !info.inGame) {
      return false;
    }
    return identical(_spriteIndex[info.spriteId], sprite);
  }

  void _resetControlledState() {
    _controlledSprite = null;
    _currentTargetSprite = null;
    _stuckFrames = 0;
    _stuckAt = null;
    _chasedPowerupId = null;
    _powerupStuckSeconds = 0.0;
    _powerupProgressPos = null;
    _ignoredPowerupsUntil.clear();
    _releaseAllKeys();
  }

  void _releaseCombatAndMoveKeys() {
    _localKeyState.onKeyUp(KeyCodeDart.A);
    _localKeyState.onKeyUp(KeyCodeDart.D);
    _localKeyState.onKeyUp(KeyCodeDart.UP);
    _localKeyState.onKeyUp(KeyCodeDart.DOWN);
    _localKeyState.onKeyUp(KeyCodeDart.F);
  }

  void _releaseAllKeys() {
    _releaseCombatAndMoveKeys();
    _localKeyState.onKeyUp(KeyCodeDart.W);
    _localKeyState.onKeyUp(KeyCodeDart.Q);
  }

  bool _findPlayerSprite() {
    PlayerInfoProto? info = _selfPlayerInfoProvider.getSelfInfo();
    if (info == null || !info.inGame) {
      return false;
    }
    Sprite? sprite = _spriteIndex[info.spriteId];
    if (sprite is! LocalPlayerSprite || sprite.remove || !sprite.inGame()) {
      return false;
    }
    _controlledSprite = sprite;
    log.info("Found controller target ${_controlledSprite}");
    _stuckAt = new Vec2.copy(_controlledSprite!.position);
    _stuckFrames = 0;
    return true;
  }

  void _maybeJumpOrFly(Vec2? moveGoal, {bool evadeJump = false}) {
    final LocalPlayerSprite self = _controlledSprite!;
    if (evadeJump) {
      _localKeyState.onKeyDown(KeyCodeDart.W);
      return;
    }
    if (self.jetPackSec > 0 &&
        moveGoal != null &&
        moveGoal.y < self.position.y - 50.0) {
      _localKeyState.onKeyDown(KeyCodeDart.W);
      return;
    }

    final Vec2 stuck = _stuckAt! - self.position;
    if (stuck.x.abs() + stuck.y.abs() < 10) {
      _stuckFrames++;
    } else {
      _stuckFrames = 0;
      _localKeyState.onKeyUp(KeyCodeDart.W);
      _stuckAt = new Vec2.copy(self.position);
    }

    if (_stuckFrames > 7) {
      _localKeyState.onKeyDown(KeyCodeDart.W);
    }
    if (_stuckFrames > 18) {
      _exploreDir = -_exploreDir;
      _stuckFrames = 0;
    }
  }

  double _sightRange(double difficulty) =>
      MIN_SIGHT_RANGE + (MAX_SIGHT_RANGE - MIN_SIGHT_RANGE) * difficulty;

  bool _hasLineOfSight(Vec2 from, Vec2 to) {
    final ByteWorld byteWorld = _controlledSprite!.world.byteWorld;
    if (!byteWorld.byteWorldReady()) {
      return true;
    }
    final Vec2 delta = to - from;
    final double dist = sqrt(delta.x * delta.x + delta.y * delta.y);
    if (dist <= 16.0) {
      return true;
    }
    final int steps = (dist / 16.0).ceil();
    for (int i = 1; i < steps; i++) {
      final double t = i / steps;
      final int x = (from.x + delta.x * t).round();
      final int y = (from.y + delta.y * t).round();
      if (byteWorld.isSolid(x, y)) {
        return false;
      }
    }
    return true;
  }

  bool _canSeeCandidate(LocalPlayerSprite candidate, double sightRange) {
    final double dist = _controlledSprite!.distanceTo(candidate);
    if (dist > sightRange) {
      return false;
    }
    if (dist <= THROUGH_WALL_AWARENESS_RANGE) {
      return true;
    }
    return _hasLineOfSight(_controlledSprite!.position, candidate.position);
  }

  void _verifyTarget(double difficulty) {
    log.fine("Identify: ${_controlledSprite} target ${_currentTargetSprite}");
    final double leashRange = _sightRange(difficulty) * 1.25;
    if (_currentTargetSprite != null) {
      if (!_currentTargetSprite!.inGame() ||
          _currentTargetSprite!.remove ||
          _controlledSprite!.distanceTo(_currentTargetSprite!) > leashRange) {
        log.info("Target lost ${_currentTargetSprite}");
        _currentTargetSprite = null;
      }
    }
    if (_currentTargetSprite == null) {
      _currentTargetSprite = _findNewTarget(difficulty);
      if (_currentTargetSprite != null) {
        log.info(
            "Selected target ${_currentTargetSprite} delta position: ${_controlledSprite!.position - _currentTargetSprite!.position}");
      }
    } else if (_changeTargetTime < 0) {
      _changeTargetTime = CHANGE_TARGET_TIME;
      _currentTargetSprite = _findNewTarget(difficulty);
    }
  }

  LocalPlayerSprite? _findNewTarget(double difficulty) {
    final double sightRange = _sightRange(difficulty);
    LocalPlayerSprite? selectedSprite = null;
    double shortestDistance = double.infinity;
    for (PlayerInfoProto info in _network.getGameState().playerInfoList()) {
      Sprite? candidate = _spriteIndex[info.spriteId];
      if (candidate is! LocalPlayerSprite ||
          candidate.remove ||
          !candidate.inGame() ||
          candidate.networkId == _controlledSprite!.networkId) {
        continue;
      }
      if (!_canSeeCandidate(candidate, sightRange)) {
        continue;
      }
      double dst = _controlledSprite!.distanceTo(candidate);
      if (dst < shortestDistance) {
        shortestDistance = dst;
        selectedSprite = candidate;
      }
    }
    return selectedSprite;
  }

  Powerup? _findNearbyPowerup(double difficulty) {
    final LocalPlayerSprite self = _controlledSprite!;
    final double searchRange =
        MIN_POWERUP_RANGE + (MAX_POWERUP_RANGE - MIN_POWERUP_RANGE) * difficulty;
    Powerup? best = null;
    double bestScore = double.infinity;
    for (final int id in _spriteIndex.spriteIds()) {
      final Sprite? s = _spriteIndex[id];
      if (s is! Powerup || s.remove) {
        continue;
      }
      if ((_ignoredPowerupsUntil[id] ?? 0.0) > _botTime) {
        continue;
      }
      if (!_isUsefulPowerup(s, self)) {
        continue;
      }
      final double dist = self.distanceTo(s);
      if (dist > searchRange) {
        continue;
      }
      // Prefer mystery weapons and urgent health pickups.
      double weightedDist = dist;
      if (s.type == PowerUpType.POWERUP) {
        weightedDist *= 0.65;
      } else if (s.type == PowerUpType.HEALTH && self.health < 50) {
        weightedDist *= 0.60;
      }
      if (weightedDist < bestScore) {
        bestScore = weightedDist;
        best = s;
      }
    }
    return best;
  }

  Powerup? _trackPowerupProgress(
      Powerup? powerup, double duration, double difficulty) {
    final int? powerupId = powerup?.networkId;
    if (powerup == null || powerupId == null) {
      _chasedPowerupId = null;
      _powerupStuckSeconds = 0.0;
      _powerupProgressPos = null;
      return powerup;
    }
    final Vec2 pos = _controlledSprite!.position;
    if (_chasedPowerupId != powerupId) {
      _chasedPowerupId = powerupId;
      _powerupStuckSeconds = 0.0;
      _powerupProgressPos = Vec2.copy(pos);
      return powerup;
    }
    final Vec2 delta = pos - _powerupProgressPos!;
    if (delta.x.abs() + delta.y.abs() < 10.0) {
      _powerupStuckSeconds += duration;
    } else {
      _powerupStuckSeconds = 0.0;
      _powerupProgressPos = Vec2.copy(pos);
    }
    if (_powerupStuckSeconds >= POWERUP_STUCK_SECONDS) {
      _ignoredPowerupsUntil[powerupId] = _botTime + POWERUP_IGNORE_SECONDS;
      _chasedPowerupId = null;
      _powerupStuckSeconds = 0.0;
      _powerupProgressPos = null;
      _exploreDir = -_exploreDir;
      return _findNearbyPowerup(difficulty);
    }
    return powerup;
  }

  bool _isPointBlank(double difficulty) {
    if (_currentTargetSprite == null) {
      return false;
    }
    final double closeRange = 55.0 + 75.0 * difficulty;
    return _controlledSprite!.distanceTo(_currentTargetSprite!) <= closeRange;
  }

  int? _computeEvadeDirection(double difficulty) {
    final LocalPlayerSprite? target = _currentTargetSprite;
    if (target == null || !_canSeeCandidate(target, _sightRange(difficulty))) {
      return null;
    }
    final LocalPlayerSprite self = _controlledSprite!;
    final double dx = self.position.x - target.position.x;
    final double dy = target.position.y - self.position.y;
    final double overheadHalfWidth = 30.0 + 38.0 * difficulty;
    final bool isDirectlyAbove = dy > 20.0 && dx.abs() < overheadHalfWidth;
    if (!isDirectlyAbove && !_isPointBlank(difficulty)) {
      return null;
    }
    int dir = dx.abs() >= 4.0 ? (dx > 0 ? 1 : -1) : _exploreDir;
    final ByteWorld byteWorld = self.world.byteWorld;
    if (byteWorld.byteWorldReady() && byteWorld.width > EDGE_TURN_MARGIN * 2) {
      if (dir < 0 && self.position.x < EDGE_TURN_MARGIN) {
        dir = 1;
      } else if (dir > 0 && self.position.x > byteWorld.width - EDGE_TURN_MARGIN) {
        dir = -1;
      }
    }
    return dir;
  }

  bool _isUsefulPowerup(Powerup p, LocalPlayerSprite self) {
    switch (p.type) {
      case PowerUpType.HEALTH:
        return self.health < LocalPlayerSprite.MAX_HEALTH;
      case PowerUpType.SHIELD:
        return self.shieldPoints < LocalPlayerSprite.MAX_SHIELD;
      case PowerUpType.JETPACK:
        return self.jetPackSec < 15.0;
      case PowerUpType.WINGS:
        return self.wingsSec < 15.0;
      case PowerUpType.POWERUP:
        return self.weaponState != null;
    }
  }

  void _exploreMap(double duration) {
    _exploreTimeRemaining -= duration;
    final ByteWorld byteWorld = _controlledSprite!.world.byteWorld;
    if (byteWorld.byteWorldReady()) {
      final double x = _controlledSprite!.position.x;
      if (x < EDGE_TURN_MARGIN) {
        _exploreDir = 1;
        _exploreTimeRemaining = 2.5 + _random.nextDouble() * 2.0;
      } else if (x > byteWorld.width - EDGE_TURN_MARGIN) {
        _exploreDir = -1;
        _exploreTimeRemaining = 2.5 + _random.nextDouble() * 2.0;
      }
    }
    if (_exploreTimeRemaining <= 0.0) {
      _exploreDir = _random.nextBool() ? 1 : -1;
      _exploreTimeRemaining = 2.0 + _random.nextDouble() * 2.5;
    }
    _walkDirection(_exploreDir);
  }

  void _walkTowardX(double targetX) {
    final double dx = targetX - _controlledSprite!.position.x;
    if (dx.abs() < 6.0) {
      _localKeyState.onKeyUp(KeyCodeDart.A);
      _localKeyState.onKeyUp(KeyCodeDart.D);
      return;
    }
    _walkDirection(dx > 0 ? 1 : -1);
  }

  void _walkDirection(int dir) {
    if (dir >= 0) {
      _localKeyState.onKeyUp(KeyCodeDart.A);
      _localKeyState.onKeyDown(KeyCodeDart.D);
    } else {
      _localKeyState.onKeyUp(KeyCodeDart.D);
      _localKeyState.onKeyDown(KeyCodeDart.A);
    }
  }

  void _updateWeaponSelection(double duration, double difficulty) {
    _weaponChangeTime -= duration;
    _changeTargetTime -= duration;
    final WeaponState? ws = _controlledSprite!.weaponState;
    if (ws != null && difficulty >= 0.35) {
      final Weapon current = ws.getSelectedWeapon();
      if (current.isMysteryWeapon && current.shotsLeft > 0) {
        // Hold onto unlocked mystery weapons instead of cycling away.
        return;
      }
      final bool hasMysteryReady = ws.weapons.any(
          (Weapon w) => w.isMysteryWeapon && w.unlocked && w.shotsLeft > 0);
      if (hasMysteryReady) {
        _localKeyState.onKeyDown(KeyCodeDart.Q);
        _localKeyState.onKeyUp(KeyCodeDart.Q);
        return;
      }
    }
    if (_weaponChangeTime < 0.0) {
      _localKeyState.onKeyDown(KeyCodeDart.Q);
      _localKeyState.onKeyUp(KeyCodeDart.Q);
      _weaponChangeTime =
          WEAPON_CHANGE_TIME + _random.nextDouble() * WEAPON_CHANGE_SKEW;
    }
  }

  void _aimUp() {
    _localKeyState.onKeyUp(KeyCodeDart.DOWN);
    _localKeyState.onKeyDown(KeyCodeDart.UP);
  }

  void _aimDown() {
    _localKeyState.onKeyUp(KeyCodeDart.UP);
    _localKeyState.onKeyDown(KeyCodeDart.DOWN);
  }

  void _releaseAim() {
    _localKeyState.onKeyUp(KeyCodeDart.UP);
    _localKeyState.onKeyUp(KeyCodeDart.DOWN);
  }

  static double _normalizeAngle(double a) {
    while (a > pi) a -= 2 * pi;
    while (a < -pi) a += 2 * pi;
    return a;
  }

  double _aimAtTarget(double difficulty) {
    final LocalPlayerSprite? target = _currentTargetSprite;
    if (target == null) {
      return pi;
    }
    final Vec2 dir = target.position - _controlledSprite!.position;
    final double wobble = sin(_botTime * 2.7) * (1.0 - difficulty) * 0.30;
    final double desiredAngle = dir.toAngle() + wobble;
    final double gunAngle = _controlledSprite!.gun.angle;
    final double diff = _normalizeAngle(desiredAngle - gunAngle);
    final double deadzone = 0.04 + (1.0 - difficulty) * 0.10;

    if (diff.abs() <= deadzone) {
      _releaseAim();
    } else {
      final bool facingLeft = _controlledSprite!.angle > 0.002;
      if (!facingLeft) {
        if (diff < 0) {
          _aimUp();
        } else {
          _aimDown();
        }
      } else {
        if (diff > 0) {
          _aimUp();
        } else {
          _aimDown();
        }
      }
    }
    return diff.abs();
  }

  void _updateFireKey(double difficulty, double aimError) {
    final double fireCone = 0.28 + (1.0 - difficulty) * 0.24;
    if (aimError > fireCone) {
      _localKeyState.onKeyUp(KeyCodeDart.F);
      return;
    }
    if (difficulty < 0.5) {
      // Leading bots fire in bursts so trailing players have breathing room.
      final double cycle = _burstTimer % 1.0;
      final double duty = 0.50 + difficulty * 0.50;
      if (cycle > duty) {
        _localKeyState.onKeyUp(KeyCodeDart.F);
        return;
      }
    }
    _localKeyState.onKeyDown(KeyCodeDart.F);
  }
}

/// [SelfPlayerInfoProvider] pinned to a specific [PlayerInfoProto] (used for
/// in-process local bots running inside the commander's world).
class FixedSelfPlayerInfoProvider extends SelfPlayerInfoProvider {
  final PlayerInfoProto _info;

  FixedSelfPlayerInfoProvider(Network network, this._info) : super(network);

  @override
  PlayerInfoProto? getSelfInfo() => _info;
}
