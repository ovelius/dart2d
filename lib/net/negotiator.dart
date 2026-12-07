import 'dart:async';
import 'dart:convert';

import 'package:dart2d/net/state_updates.pb.dart';
import 'package:logging/logging.dart' show Logger;

enum IceState {
  GATHERING,
  GATHER_COMPLETED,
  RESTARTING,
  RESTARTING_COMPLETED;
}

class Negotiator {
  final Logger log = new Logger('Negotiator');

  final String ourId;
  final String otherId;

  Negotiator(this.ourId, this.otherId);

  String? _sdp = null;
  String? _sdpType = null;
  List<String> _iceCandidates = [];

  IceState _iceState = IceState.GATHERING;

  dynamic _onNegotiationComplete;
  dynamic _onIceRestartComplete;
  bool _negotiationCompletedFired = false;
  bool _iceRestartCompletedFired = false;
  bool _turnCandidateGathered = false;
  bool _suppressRestartCallback = false;
  Timer? _turnRestartTimer;
  Completer<void>? _restartCompleter;

  bool get turnCandidateGathered => _turnCandidateGathered;
  IceState get iceState => _iceState;

  onNegotiationComplete(dynamic f) {
    _onNegotiationComplete = f;
  }

  onIceRestartCompleted(dynamic f) {
    _onIceRestartComplete = f;
  }

  void onIceCandidate(String? candidate) {
    if (candidate != null) {
      log.info("Gathered ICE candidate (state=$_iceState): $candidate");
      _iceCandidates.add(candidate);
      if (_iceState == IceState.RESTARTING &&
          _isTurnCandidate(candidate) &&
          !_turnCandidateGathered) {
        _turnCandidateGathered = true;
        _turnRestartTimer?.cancel();
        _turnRestartTimer = Timer(const Duration(milliseconds: 200), () {
          if (_iceState == IceState.RESTARTING) {
            _iceState = IceState.RESTARTING_COMPLETED;
            _completeRestartWaiter();
            _maybeCompleteIceRestart();
          }
        });
      }
    } else {
      if (_iceState == IceState.GATHERING) {
        _iceState = IceState.GATHER_COMPLETED;
        _checkCompleted();
      }
      if (_iceState == IceState.RESTARTING) {
        _turnRestartTimer?.cancel();
        _iceState = IceState.RESTARTING_COMPLETED;
        _completeRestartWaiter();
        _maybeCompleteIceRestart();
      }
    }
  }

  void _completeRestartWaiter() {
    if (_restartCompleter != null && !_restartCompleter!.isCompleted) {
      _restartCompleter!.complete();
    }
  }

  /// Waits for new ICE candidates to finish gathering during an ICE restart
  /// (up to [timeout]), so an answerer includes its fresh candidates.
  Future<void> waitForRestartGathering(
      {Duration timeout = const Duration(milliseconds: 500)}) {
    if (_iceState == IceState.RESTARTING_COMPLETED) {
      return Future<void>.value();
    }
    _restartCompleter ??= Completer<void>();
    return _restartCompleter!.future.timeout(timeout, onTimeout: () {});
  }

  static bool _isTurnCandidate(String candidate) =>
      candidate.contains(' typ relay');

  void restartingIce({bool suppressCallback = false}) {
    _turnRestartTimer?.cancel();
    _iceState = IceState.RESTARTING;
    _iceCandidates.clear();
    _sdp = null;
    _sdpType = null;
    _iceRestartCompletedFired = false;
    _turnCandidateGathered = false;
    _suppressRestartCallback = suppressCallback;
    _restartCompleter = null;
  }

  void _maybeCompleteIceRestart() {
    if (_iceRestartCompletedFired || _suppressRestartCallback) {
      return;
    }
    if (_iceState == IceState.RESTARTING_COMPLETED &&
        _sdp != null &&
        _onIceRestartComplete != null) {
      _iceRestartCompletedFired = true;
      _onIceRestartComplete(buildProto());
    }
  }

  void _checkCompleted() {
    // Don't fire off this event again.
    if (_negotiationCompletedFired) {
      return;
    }
    if (_iceState == IceState.GATHER_COMPLETED && _sdp != null) {
      _onNegotiationComplete(buildProto());
      _negotiationCompletedFired = true;
    }
  }

  void sdpReceived(String sdp, String sdpType) {
    _sdp = sdp;
    _sdpType = sdpType;
    _checkCompleted();
    _maybeCompleteIceRestart();
  }

  fromProto(WebRtcDanceProto proto) {
    _sdp = proto.sdp;
    _sdpType = proto.sdpType;
    for (String candidate in proto.candidates) {
      _iceCandidates.add(candidate);
    }
  }

  WebRtcDanceProto candidateProto() {
    WebRtcDanceProto dance = WebRtcDanceProto();
    for (String candidate in _iceCandidates) {
      dance.candidates.add(candidate);
    }
    return dance;
  }

  WebRtcDanceProto buildProto() {
    if (_sdp == null) {
      throw "Incomplete offer/answer: SDP unset!";
    }
    WebRtcDanceProto dance = candidateProto()
      ..sdpType = _sdpType!
      ..sdp = _sdp!;
    return dance;
  }
}