import 'package:dart2d/net/helpers.dart';
import 'package:dart2d/net/network.dart';
import 'package:dart2d/util/util.dart';
import 'package:dart2d/worlds/worlds.dart';

/// Tracks timer/render FPS, background-tab throttling, and per-peer
/// [PerformanceGovernor] network rate limits for [Network].
class NetworkFpsGovernor {
  static const double LOW_TIMER_FPS_THRESHOLD =
      TARGET_SERVER_FRAMES_PER_SECOND / 2;
  static const double LOW_TIMER_TRANSFER_DURATION_SECONDS = 5.0;

  final Network _network;

  // Rolling 0.5s wall-clock window to measure actual browser timer rate before delta clamping.
  double _timerWindowSeconds = 0.0;
  int _timerWindowFrames = 0;
  double _timerFpsValue = 0.0;
  double _slowTimerDurationSeconds = 0.0;
  int _slowCommandingFrames = 0;
  final Map<String, PerformanceGovernor> _remotePeerGovernors =
      <String, PerformanceGovernor>{};

  NetworkFpsGovernor(this._network);

  int slowCommandingFrames() => _slowCommandingFrames;
  bool isTooSlowForCommanding() => _slowCommandingFrames > 5;
  double slowTimerDurationSeconds() => _slowTimerDurationSeconds;
  double getTimerFps() => _timerFpsValue;
  bool isTimerRateTooLowForCommanding() =>
      _slowTimerDurationSeconds >= LOW_TIMER_TRANSFER_DURATION_SECONDS;

  void resetSlowState() {
    _slowCommandingFrames = 0;
    _slowTimerDurationSeconds = 0.0;
  }

  void updateSlowCommandingFrames(double currentFps) {
    if (currentFps > 0.0 && currentFps < TARGET_SERVER_FRAMES_PER_SECOND / 2) {
      _slowCommandingFrames++;
    } else {
      _slowCommandingFrames = 0;
    }
  }

  /// Records an actual wall-clock timer step interval (before any gameplay
  /// delta clamping) so throttled background tabs are detected reliably.
  void recordTimerStep(double elapsedSeconds) {
    if (elapsedSeconds <= 0.0) {
      return;
    }
    // Keep the rolling timer FPS fresh even while non-commander.
    _timerWindowSeconds += elapsedSeconds;
    _timerWindowFrames++;
    if (_timerWindowSeconds >= 0.5) {
      _timerFpsValue = _timerWindowFrames / _timerWindowSeconds;
      _timerWindowSeconds = 0.0;
      _timerWindowFrames = 0;
    }
    if (!_network.isCommander()) {
      _slowTimerDurationSeconds = 0.0;
      return;
    }
    final bool stepIsSlow =
        elapsedSeconds > (1.0 / LOW_TIMER_FPS_THRESHOLD);
    final bool windowIsSlow =
        _timerFpsValue > 0.0 && _timerFpsValue < LOW_TIMER_FPS_THRESHOLD;
    // Accumulate only on slow ticks; hold steady during the 0.5s recovery window.
    if (stepIsSlow) {
      _slowTimerDurationSeconds += elapsedSeconds;
    } else if (!windowIsSlow) {
      _slowTimerDurationSeconds = 0.0;
    }
  }

  /// Bridges [WormWorld.performanceGovernor] (and per-peer governors) into
  /// [ConnectionFrameHandler] so visual detail is lowered first and network FPS
  /// is only reduced once visual quality has already stepped down.
  double governedSelfFpsForNetwork() {
    try {
      return _network.world.performanceGovernor.equivalentDrawFpsForNetwork(
        minRate: ConnectionFrameHandler.MIN_FRAMERATE,
        maxRate: ConnectionFrameHandler.MAX_FRAMERATE,
      );
    } catch (_) {
      final double raw = _network.getCurrentFps();
      return raw > 0.0 ? raw : 60.0;
    }
  }

  double governedRemoteFpsForNetwork(
    String peerId,
    double reportedPeerFps,
    double keyFrameStepSeconds,
  ) {
    // Before a peer has reported its first 1s FPS sample (`<= 0.0`), keep full
    // network framerate rather than prematurely throttling to 6 Hz.
    if (reportedPeerFps <= 0.0) {
      return 60.0;
    }
    final PerformanceGovernor peerGov =
        _remotePeerGovernors.putIfAbsent(peerId, () => PerformanceGovernor());
    final bool peerIsCommander =
        _network.getGameState().gameStateProto.actingCommanderId == peerId;
    peerGov.update(
      keyFrameStepSeconds.clamp(0.05, 1.30),
      reportedPeerFps,
      isCommander: peerIsCommander,
      maxDt: 1.50,
    );
    return peerGov.equivalentDrawFpsForNetwork(
      minRate: ConnectionFrameHandler.MIN_FRAMERATE,
      maxRate: ConnectionFrameHandler.MAX_FRAMERATE,
    );
  }
}
