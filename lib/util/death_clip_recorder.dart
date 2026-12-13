import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:dart2d/util/mp4_muxer.dart';
import 'package:dart2d/util/performance_governor.dart';
import 'package:web/web.dart' as web;

typedef EncodedChunkCallback = void Function(
  Uint8List? avcC,
  Uint8List data,
  bool isKey,
  int timestampUs,
  int durationUs,
);

/// Backend bridge for [DeathClipRecorder], defaulting to `window.DeathClipEncoder`
/// in the browser and replaceable in unit tests.
abstract class DeathClipBackend {
  void init(EncodedChunkCallback onChunk);
  bool isSupported();
  void captureFrame(web.HTMLCanvasElement canvas);
  bool showReplayOverlay(Uint8List mp4Bytes, int score, String label);
  void hideReplayOverlay();
  void reset();
}

class JsDeathClipBackend implements DeathClipBackend {
  web.HTMLDivElement? _overlayEl;
  String? _activeObjectUrl;

  JSObject? get _bridge {
    final JSAny? obj = globalContext['DeathClipEncoder'];
    if (obj == null || obj.isUndefinedOrNull) {
      return null;
    }
    return obj as JSObject;
  }

  @override
  void init(EncodedChunkCallback onChunk) {
    final JSFunction jsOnChunk = ((
      JSUint8Array? avcC,
      JSUint8Array data,
      JSBoolean isKey,
      JSNumber timestampUs,
      JSNumber durationUs,
    ) {
      onChunk(
        avcC?.toDart,
        data.toDart,
        isKey.toDart,
        timestampUs.toDartInt,
        durationUs.toDartInt,
      );
    }).toJS;
    _bridge?.callMethod('init'.toJS, jsOnChunk);
  }

  @override
  bool isSupported() {
    final JSObject? b = _bridge;
    if (b == null) return false;
    final JSAny? res = b.callMethod('isSupported'.toJS);
    return (res as JSBoolean?)?.toDart ?? false;
  }

  @override
  void captureFrame(web.HTMLCanvasElement canvas) {
    _bridge?.callMethod('captureFrame'.toJS, canvas);
  }

  @override
  bool showReplayOverlay(Uint8List mp4Bytes, int score, String label) {
    hideReplayOverlay();

    final web.Blob blob = web.Blob(
      <JSAny>[mp4Bytes.toJS].toJS,
      web.BlobPropertyBag(type: 'video/mp4'),
    );
    final String url = web.URL.createObjectURL(blob);
    _activeObjectUrl = url;

    final web.HTMLDivElement wrap =
        web.document.createElement('div') as web.HTMLDivElement
          ..id = 'death-replay-overlay'
          ..style.cssText =
              'position:fixed;right:14px;bottom:14px;z-index:25;width:min(320px,42vw);'
              'background:rgba(16,20,30,0.92);border:2px solid #ffd859;border-radius:12px;'
              'padding:8px;box-shadow:0 8px 24px rgba(0,0,0,0.55);color:#fff;'
              'font-family:"Trebuchet MS",Arial,sans-serif;pointer-events:auto;';

    final web.HTMLDivElement header =
        web.document.createElement('div') as web.HTMLDivElement
          ..style.cssText =
              'display:flex;align-items:center;justify-content:space-between;gap:8px;'
              'margin-bottom:6px;font-size:12px;font-weight:bold;color:#ffd859;';

    final web.HTMLSpanElement title =
        web.document.createElement('span') as web.HTMLSpanElement
          ..textContent = label
          ..style.cssText =
              'overflow:hidden;text-overflow:ellipsis;white-space:nowrap;';
    header.appendChild(title);

    final web.HTMLDivElement actions =
        web.document.createElement('div') as web.HTMLDivElement
          ..style.cssText =
              'display:flex;align-items:center;gap:6px;flex-shrink:0;';

    final web.HTMLAnchorElement dl =
        web.document.createElement('a') as web.HTMLAnchorElement
          ..href = url
          ..download = 'wormworld-death-$score.mp4'
          ..textContent = 'MP4'
          ..style.cssText =
              'color:#161b24;background:#ffd859;padding:2px 6px;border-radius:6px;'
              'text-decoration:none;font-size:11px;font-weight:bold;';
    actions.appendChild(dl);

    final web.HTMLButtonElement closeBtn =
        web.document.createElement('button') as web.HTMLButtonElement
          ..textContent = '×'
          ..style.cssText =
              'background:transparent;border:none;color:#ccc;font-size:16px;line-height:1;'
              'cursor:pointer;padding:0 2px;';
    closeBtn.onClick.listen((_) => hideReplayOverlay());
    actions.appendChild(closeBtn);
    header.appendChild(actions);
    wrap.appendChild(header);

    final web.HTMLVideoElement video =
        web.document.createElement('video') as web.HTMLVideoElement
          ..src = url
          ..autoplay = true
          ..loop = true
          ..muted = true
          ..playsInline = true
          ..controls = true
          ..style.cssText =
              'width:100%;display:block;border-radius:8px;background:#000;';
    wrap.appendChild(video);

    final web.Element? host =
        web.document.getElementById('container') ?? web.document.body;
    host?.appendChild(wrap);
    _overlayEl = wrap;
    return true;
  }

  @override
  void hideReplayOverlay() {
    final web.HTMLDivElement? el = _overlayEl;
    if (el != null && el.parentNode != null) {
      el.parentNode!.removeChild(el);
    }
    _overlayEl = null;
    final String? url = _activeObjectUrl;
    if (url != null) {
      web.URL.revokeObjectURL(url);
      _activeObjectUrl = null;
    }
  }

  @override
  void reset() {
    hideReplayOverlay();
    _bridge?.callMethod('reset'.toJS);
  }
}

/// Manages 24 FPS rolling 3-second death clip capture, gated by WebCodecs
/// availability and [PerformanceGovernor].
class DeathClipRecorder {
  static const int TARGET_WIDTH = 848;
  static const int TARGET_HEIGHT = 480;

  /// Target capture framerate (24 FPS -> 41.67 ms interval).
  static const int TARGET_FPS = 24;
  static const double CAPTURE_INTERVAL_SECONDS = 1.0 / TARGET_FPS;

  /// Extra capture duration after death so the KO pop & animation aren't cut off.
  static const double POST_DEATH_CAPTURE_SECONDS = 1.0;

  final DeathClipBackend _backend;
  final DeathClipBuffer _buffer = DeathClipBuffer();
  double _captureAccumulator = 0.0;
  bool _initialized = false;
  int _bestCapturedScore = 0;
  bool _overlayShownForMatch = false;
  int? _pendingSnapshotScore;
  String? _pendingSnapshotLabel;
  double _pendingSnapshotDelayRemaining = 0.0;

  DeathClipRecorder([DeathClipBackend? backend])
      : _backend = backend ?? JsDeathClipBackend();

  int get bestCapturedScore => _bestCapturedScore;
  bool get overlayShownForMatch => _overlayShownForMatch;
  bool get hasPendingPostDeathCapture => _pendingSnapshotScore != null;
  DeathClipBuffer get buffer => _buffer;

  static int? parseScoreFromBanner(String banner) {
    final Match? m = RegExp(r'^Death score (\d+)').firstMatch(banner);
    if (m == null) return null;
    return int.tryParse(m.group(1)!);
  }

  void ensureInitialized() {
    if (_initialized) return;
    _initialized = true;
    _backend.init(_buffer.onEncodedChunk);
  }

  /// Captures a frame at [TARGET_FPS] when WebCodecs is supported and
  /// [qualityTier] is not [QualityTier.low].
  void maybeCaptureFrame(
    double duration,
    web.HTMLCanvasElement canvas,
    QualityTier qualityTier,
  ) {
    ensureInitialized();
    if (!_backend.isSupported() || qualityTier == QualityTier.low) {
      return;
    }
    _captureAccumulator += duration;
    if (_captureAccumulator >= CAPTURE_INTERVAL_SECONDS) {
      _captureAccumulator %= CAPTURE_INTERVAL_SECONDS;
      _backend.captureFrame(canvas);
    }
    if (_pendingSnapshotScore != null) {
      _pendingSnapshotDelayRemaining -= duration;
      if (_pendingSnapshotDelayRemaining <= 0.0) {
        _finalizePendingSnapshot();
      }
    }
  }

  /// Schedules freezing the rolling clip [POST_DEATH_CAPTURE_SECONDS] after
  /// death if [score] beats the best clip captured so far this match.
  bool onLocalDeathScore(int score, String label) {
    if (!_backend.isSupported() || score <= 0 || score <= _bestCapturedScore) {
      return false;
    }
    _bestCapturedScore = score;
    _pendingSnapshotScore = score;
    _pendingSnapshotLabel = label;
    _pendingSnapshotDelayRemaining = POST_DEATH_CAPTURE_SECONDS;
    return true;
  }

  bool _finalizePendingSnapshot() {
    final int? score = _pendingSnapshotScore;
    final String? label = _pendingSnapshotLabel;
    _pendingSnapshotScore = null;
    _pendingSnapshotLabel = null;
    _pendingSnapshotDelayRemaining = 0.0;
    if (score == null || label == null) {
      return false;
    }
    return _buffer.snapshotBestClip(score, label);
  }

  /// Displays the best captured MP4 death replay once at match end.
  bool showOnMatchEnd() {
    if (_pendingSnapshotScore != null) {
      _finalizePendingSnapshot();
    }
    if (_overlayShownForMatch || !_buffer.hasBestClip()) {
      return false;
    }
    final BestDeathClip clip = _buffer.bestClip!;
    final Uint8List? mp4Bytes = _buffer.buildBestClipMp4(
      width: TARGET_WIDTH,
      height: TARGET_HEIGHT,
    );
    if (mp4Bytes == null) {
      return false;
    }
    if (_backend.showReplayOverlay(mp4Bytes, clip.score, clip.label)) {
      _overlayShownForMatch = true;
      return true;
    }
    return false;
  }

  void resetForNewMatch() {
    _captureAccumulator = 0.0;
    _bestCapturedScore = 0;
    _overlayShownForMatch = false;
    _pendingSnapshotScore = null;
    _pendingSnapshotLabel = null;
    _pendingSnapshotDelayRemaining = 0.0;
    _buffer.reset();
    _backend.reset();
  }
}
