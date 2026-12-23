import 'dart:math';
import 'package:clock/clock.dart';
import 'package:dart2d/net/state_updates.pb.dart';
import 'package:dart2d/sprites/mods.dart';
import 'package:dart2d/util/util.dart';
import 'package:injectable/injectable.dart';
import 'package:logging/logging.dart' show Logger;
import 'dart:core';

/// Deterministic tie-breaker for commander election and split-commander
/// resolution: returns `true` when [candidateId] outranks [currentId]
/// (lowest lexicographical peer ID wins).
bool commanderIdOutranks(String candidateId, String currentId) =>
    candidateId.compareTo(currentId) < 0;

@Singleton(scope: 'world')
class PacketListenerBindings {
  Map<StateUpdate_Update, List<dynamic>> _handlers = {};

  bindHandler(StateUpdate_Update key, dynamic handler) {
    if (!_handlers.containsKey(key)) {
      _handlers[key] = [];
    }
    _handlers[key]?.add(handler);
  }

  List<dynamic> handlerFor(StateUpdate_Update key) {
    assert(_handlers.containsKey(key));
    return _handlers[key]!;
  }

  // Transition method. Eventually there will be handler everywhere.
  bool hasHandler(StateUpdate_Update key) {
    return _handlers.containsKey(key);
  }
}

class ConnectionStats {
  // How long until connection attempt times out.
  static const Duration OPEN_TIMEOUT = const Duration(seconds: 6);
  // Immediate extension once TURN is activated so relay gathering has room on slow networks.
  static const Duration TURN_ACTIVATION_EXTENSION = const Duration(seconds: 4);
  // Additional extension once TURN relay candidates are gathered (sign of progress).
  static const Duration TURN_CANDIDATE_EXTENSION = const Duration(seconds: 4);
  // When we should attempt to restart with ICE.
  static const Duration ICE_RESTART_TIME = const Duration(seconds: 5);
  // How long we don't have a response before we close the connection.
  static const Duration RESPONSE_TIMEOUT = const Duration(seconds: 10);

  int rxBytes = 0;
  int txBytes = 0;
  // The monitored latency of the connection.
  Duration latency = OPEN_TIMEOUT;
  String localCandidateType = '';
  String remoteCandidateType = '';

  Clock _clock;
  late DateTime _attemptOpenTime;
  late DateTime lastSendTime;
  late DateTime lastReceiveTime;

  ConnectionStats(this._clock) {
    final DateTime now = _clock.now();
    _attemptOpenTime = now;
    lastSendTime = now;
    lastReceiveTime = now;
  }

  void gotSignalingMessage() {
    // Reset out open attempt time.
    _attemptOpenTime = _clock.now();
  }

  bool keepAlive() => receiveSentDiffMillis() > (RESPONSE_TIMEOUT.inMilliseconds / 4);

  void open() {
    final DateTime now = _clock.now();
    lastReceiveTime = now;
    lastSendTime = now;
  }

  bool OpenTimeout({bool usesTurn = false, bool turnCandidateGathered = false}) {
    Duration timeout = ConnectionStats.OPEN_TIMEOUT;
    // Extend immediately when TURN activates so relay gathering doesn't race the 6s timeout.
    if (usesTurn) {
      timeout += ConnectionStats.TURN_ACTIVATION_EXTENSION;
    }
    // Extend again once a relay candidate is gathered as a sign of forward progress.
    if (turnCandidateGathered) {
      timeout += ConnectionStats.TURN_CANDIDATE_EXTENSION;
    }
    return _attemptOpenTime.add(timeout).isBefore(_clock.now());
  }

  bool isIceRestartTime() {
    return _attemptOpenTime.add(ConnectionStats.ICE_RESTART_TIME).isBefore(_clock.now());
  }

  bool ReceiveTimeout() {
    // How many millis have we sent data, but not received anything back?
    return sentReceivedDiffMillis() > RESPONSE_TIMEOUT.inMilliseconds;
  }

  int sentReceivedDiffMillis() {
    return lastSendTime.millisecondsSinceEpoch - lastReceiveTime.millisecondsSinceEpoch;
  }

  int receiveSentDiffMillis() {
    return lastReceiveTime.millisecondsSinceEpoch - lastSendTime.millisecondsSinceEpoch;
  }

  String stats() => "rx/tx: ${formatBytes(rxBytes)}/${formatBytes(txBytes)}";
}

class _ReliableEntry {
  StateUpdate update;
  int sentFrame;
  DateTime lastSentAt;

  _ReliableEntry(this.update, this.sentFrame, this.lastSentAt);
}

class ReliableHelper {
  // How many items the reliable buffer can contain before we consider the connection dead.
  static const int MAX_RELIABLE_BUFFER_SIZE = 160;
  // Minimum wait before fast-retransmitting an unacked item on low-latency links (1 tick at 20 Hz).
  static const Duration MIN_RESEND_COOLDOWN = Duration(milliseconds: 50);
  // Fallback fast-retransmit cooldown before an RTT sample is available (latency == OPEN_TIMEOUT).
  static const Duration DEFAULT_RESEND_COOLDOWN = Duration(milliseconds: 100);
  // Upper bound on the RTT-derived fast-retransmit cooldown so high-latency links still recover promptly.
  static const Duration MAX_RESEND_COOLDOWN = Duration(milliseconds: 500);

  // Storage of our reliable data.
  Map<int, StateUpdate> reliableDataBuffer = {};
  final Map<int, _ReliableEntry> _reliableEntries = <int, _ReliableEntry>{};

  // Receipts we should send next tick (deduplicated).
  final Set<int> _pendingDataReceipts = <int>{};

  final Clock _clock;

  ReliableHelper(PacketListenerBindings _ignored, [Clock? clock])
      : _clock = clock ?? const Clock();

  /// Removes [receiptId] from this connection's reliable resend buffer.
  /// Called directly by the owning [ConnectionWrapper] so ACKs from one peer
  /// never cancel retransmits to other peers or leak global listener bindings.
  void ackDataReceipt(int receiptId) {
    reliableDataBuffer.remove(receiptId);
    _reliableEntries.remove(receiptId);
  }

  bool reliableBufferOverFlow() => reliableDataBuffer.length > MAX_RELIABLE_BUFFER_SIZE;

  static Duration effectiveResendCooldown(Duration latency) {
    if (latency >= ConnectionStats.OPEN_TIMEOUT) {
      return DEFAULT_RESEND_COOLDOWN;
    }
    if (latency < MIN_RESEND_COOLDOWN) {
      return MIN_RESEND_COOLDOWN;
    }
    if (latency > MAX_RESEND_COOLDOWN) {
      return MAX_RESEND_COOLDOWN;
    }
    return latency;
  }

  /**
   * See if we got any data receipts we need to keep track of.
   */
  void checkForDataReceipt(StateUpdate update) {
    if (update.hasDataReceipt()) {
      _pendingDataReceipts.add(update.dataReceipt);
    }
  }

  /**
   * Add any receives data receipts to the update.
   */
  void addDataReceipts(GameStateUpdates data) {
    for (int receipt in _pendingDataReceipts) {
      data.stateUpdate.add(StateUpdate()
        ..ackedDataReceipts = receipt);
    }
    _pendingDataReceipts.clear();
  }

  /**
   * Maybe add reliable data that needs to be resent (via fast retransmit or keyframe).
   */
  void alsoSendWithStoredData(
    GameStateUpdates data, {
    int lastDeliveredFrame = 0,
    Duration? resendCooldown,
    DateTime? now,
    bool forceAll = false,
  }) {
    final DateTime currentTime = now ?? _clock.now();
    final Duration cooldown = resendCooldown ?? DEFAULT_RESEND_COOLDOWN;
    final Set<int> alreadyInPacket = <int>{
      for (final StateUpdate u in data.stateUpdate)
        if (u.hasDataReceipt()) u.dataReceipt,
    };
    for (final MapEntry<int, _ReliableEntry> mapEntry in _reliableEntries.entries) {
      final int receipt = mapEntry.key;
      if (alreadyInPacket.contains(receipt)) {
        continue;
      }
      final _ReliableEntry entry = mapEntry.value;
      final bool cooldownElapsed =
          currentTime.difference(entry.lastSentAt) >= cooldown;
      final bool fastRetransmit =
          lastDeliveredFrame > entry.sentFrame && cooldownElapsed;
      final bool keyFrameResend = data.hasKeyFrame();
      if (forceAll || fastRetransmit || keyFrameResend) {
        data.stateUpdate.add(entry.update);
        entry.lastSentAt = currentTime;
        if (data.frame > 0) {
          entry.sentFrame = data.frame;
        }
      }
    }
  }

  /**
   * Take data considered reliable and store away in case we need to resend.
   */
  void storeAwayReliableData(GameStateUpdates dataMap, {DateTime? now}) {
    final DateTime sentAt = now ?? _clock.now();
    for (StateUpdate stateUpdate in dataMap.stateUpdate) {
      if (stateUpdate.hasDataReceipt()) {
        final int receipt = stateUpdate.dataReceipt;
        reliableDataBuffer[receipt] = stateUpdate;
        _reliableEntries[receipt] =
            _ReliableEntry(stateUpdate, dataMap.frame, sentAt);
      }
    }
  }
}

class ConnectionFrameHandler {
  static double KEEP_MAX_NETWORK_FPS = GAME_TARGET_FPS * 0.8;
  static double KEEP_MIN_NETWORKS_FPS = GAME_TARGET_FPS / 2;

  static bool DISABLE_AUTO_ADJUST_FOR_TEST = false;
  final Logger log = new Logger('ConnectionFrameHandler');

  static const int MIN_FRAMERATE = 10;
  static const int MAX_FRAMERATE = 20;
  // Our base framerate for how often we send to network.
  static const double BASE_FRAMERATE_INTERVAL = 1.0 / MAX_FRAMERATE * 1.0;
  // How often to trigger keyframes. Base value is (1.0 / 20.0) * 10.0 = 0.5
  static const double BASE_KEY_FRAME_RATE_INTERVAL = BASE_FRAMERATE_INTERVAL * 10.0;

  static const int STABLE_FRAME_RATE_TUNING_INTERVAL = 5;

  double _nextFrame = 0.0;
  double _nextKeyFrame = 0.0;

  double _currentFrameDelay = BASE_FRAMERATE_INTERVAL;
  double _currentKeyFrameDelay = BASE_KEY_FRAME_RATE_INTERVAL;

  int _maxFrameRate = MAX_FRAMERATE;
  int _currentFrameRate = MAX_FRAMERATE.toInt();
  int _currentFrame = 0;
  int _currentKeyFrame = 0;


  ConnectionFrameHandler(ConfigParams params) {
    final int configured = params.getInt(ConfigParam.MAX_NETWORK_FRAMERATE);
    if (configured > 0) {
      _maxFrameRate = configured;
      _currentFrameRate = _maxFrameRate;
      _currentFrameDelay = 1.0 / _currentFrameRate;
      _currentKeyFrameDelay = _currentFrameDelay * 10.0;
    }
  }

  /**
   * Maybe adjust connection framerate.
   */
  reportFrameRates(double receivingClientFps, double ourFps) {
    // We adjust based on signal of performance issues either locally or remote.
    int newFps = min(_translateFrameRate(receivingClientFps), _translateFrameRate(ourFps));
    _setFrameRate(newFps);
  }

  int _translateFrameRate(double drawFps) {
    if (drawFps > KEEP_MAX_NETWORK_FPS) {
      return _maxFrameRate;
    }
    if (drawFps < KEEP_MIN_NETWORKS_FPS) {
      return min(MIN_FRAMERATE, _maxFrameRate);
    }
    double percentOfTarget = drawFps / GAME_TARGET_FPS;
    return (percentOfTarget * _maxFrameRate).toInt();
  }

  _setFrameRate(int rate) {
    final int minRate = min(MIN_FRAMERATE, _maxFrameRate);
    if (rate > _maxFrameRate) {
      rate = _maxFrameRate;
    }
    if (rate < minRate) {
      rate = minRate;
    }
    if (DISABLE_AUTO_ADJUST_FOR_TEST) {
      log.info("TEST ONLY: Want to set new connection framerate to ${rate}");
      return;
    }
    _currentFrameRate = rate;
    _currentFrameDelay = 1.0 / _currentFrameRate;
    _currentKeyFrameDelay = _currentFrameDelay * 10.0;
  }

  /**
   * Tick the connection lifetime. Return true if data should be sent.
   */
  bool tick(double duration) {
    if (_nextFrame < 0) {
      _currentFrame++;
      _nextFrame += _currentFrameDelay;
    }
    if (_nextKeyFrame < 0) {
      _currentKeyFrame++;
      _nextKeyFrame += _currentKeyFrameDelay;
    }
    _nextFrame -= duration;
    _nextKeyFrame -= duration;
    // Consider frame if keyframe or regular frame.
    return _nextFrame < 0 || _nextKeyFrame < 0;
  }

  bool keyFrame() {
    return _nextKeyFrame < 0;
  }

  int currentKeyFrame() => _currentKeyFrame;
  int currentFrame() => _currentFrame;
  int currentFrameRate() => _currentFrameRate;
}

class LeakyBucket {
  final int _fillRatePerMillis;
  late int _tokenBuffer;

  late DateTime _lastCall;

  LeakyBucket(this._fillRatePerMillis, [int? startBuffer = null]) {
    _tokenBuffer = _fillRatePerMillis;
    if (startBuffer != null) {
      _tokenBuffer = startBuffer;
    }
    _lastCall = new DateTime.now();
  }

  bool removeTokens(int tokens) {
    DateTime now = new DateTime.now();
    int durationMillis =
    (now.millisecondsSinceEpoch - _lastCall.millisecondsSinceEpoch);
    _lastCall = now;

    _tokenBuffer += (_fillRatePerMillis  * durationMillis).toInt();
    // Max out to one second of buffer.
    _tokenBuffer = min(_fillRatePerMillis * 1000, _tokenBuffer);

    if (_tokenBuffer < tokens) {
      return false;
    }
    _tokenBuffer -= tokens;
    return true;
  }
}

void _incrementStatCount(List<StatCountProto> entries, int key,
    [int delta = 1]) {
  for (final StatCountProto entry in entries) {
    if (entry.key == key) {
      entry.count = entry.count + delta;
      return;
    }
  }
  entries.add(StatCountProto()
    ..key = key
    ..count = delta);
}

int _statCountFor(List<StatCountProto> entries, int key) {
  for (final StatCountProto entry in entries) {
    if (entry.key == key) {
      return entry.count;
    }
  }
  return 0;
}

int _totalStatCount(List<StatCountProto> entries) {
  int total = 0;
  for (final StatCountProto entry in entries) {
    total += entry.count;
  }
  return total;
}

extension PlayerInfoStatsExtension on PlayerInfoProto {
  void recordPowerupPickup(int typeIndex) {
    _incrementStatCount(powerupsPickedUp, typeIndex);
  }

  int powerupCountFor(int typeIndex) =>
      _statCountFor(powerupsPickedUp, typeIndex);

  int get totalPowerupsPickedUp => _totalStatCount(powerupsPickedUp);

  void recordDamageDealt(int damage) {
    if (damage <= 0) return;
    totalDamageDealt = totalDamageDealt + damage;
  }

  void recordDeathScore(int score) {
    if (score > highestDeathScore) {
      highestDeathScore = score;
    }
  }

  void recordKillWithMod(int modIndex) {
    _incrementStatCount(killsByMod, modIndex);
  }

  int killsForMod(int modIndex) => _statCountFor(killsByMod, modIndex);

  int get totalKillsByMod => _totalStatCount(killsByMod);

  /// Returns the `Mod.index` with the highest kill count, or `null` if no
  /// kills have been recorded yet.
  int? get favoriteModIndex {
    int? bestKey;
    int bestCount = 0;
    for (final StatCountProto entry in killsByMod) {
      if (entry.count > bestCount) {
        bestCount = entry.count;
        bestKey = entry.key;
      }
    }
    return bestKey;
  }

  /// Display name of the player's most-used lethal weapon, or `"-"` if none.
  String get favoriteWeaponName {
    final int? modIdx = favoriteModIndex;
    if (modIdx == null) return "-";
    return modDisplayNameFromIndex(modIdx);
  }
}