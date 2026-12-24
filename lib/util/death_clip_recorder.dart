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
  bool showLoadingOverlay(
    String label,
    int receivedBytes,
    int totalBytes, {
    String? statusText,
    void Function()? onClose,
  });
  bool showReplayOverlay(
    Uint8List mp4Bytes,
    int score,
    String label, {
    void Function()? onClose,
  });
  void hideReplayOverlay();
  void reset();
}

class JsDeathClipBackend implements DeathClipBackend {
  web.HTMLDivElement? _overlayEl;
  web.HTMLDivElement? _progressBarFillEl;
  web.HTMLDivElement? _progressTextEl;
  String? _activeObjectUrl;
  void Function()? _onClose;
  JSFunction? _keydownListener;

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

  web.HTMLDivElement _buildBackdropShell(
    String label, {
    void Function()? onClose,
  }) {
    _onClose = onClose;
    final web.HTMLDivElement backdrop =
        web.document.createElement('div') as web.HTMLDivElement
          ..id = 'death-replay-overlay'
          ..style.cssText =
              'position:fixed;inset:0;z-index:50;display:flex;flex-direction:column;'
              'align-items:center;justify-content:center;padding:20px;'
              'background:rgba(8,10,18,0.90);backdrop-filter:blur(4px);'
              'font-family:"Trebuchet MS",Arial,sans-serif;pointer-events:auto;';

    final web.HTMLButtonElement topCloseBtn =
        web.document.createElement('button') as web.HTMLButtonElement
          ..textContent = '×'
          ..title = 'Close replay (Esc)'
          ..style.cssText =
              'position:fixed;top:16px;right:18px;width:48px;height:48px;'
              'border-radius:999px;background:rgba(28,34,52,0.92);'
              'border:2px solid #ffd859;color:#ffffff;font-size:30px;'
              'font-weight:bold;line-height:1;cursor:pointer;'
              'display:flex;align-items:center;justify-content:center;'
              'box-shadow:0 4px 16px rgba(0,0,0,0.6);';
    topCloseBtn.onClick.listen((_) => _closeFromUi());
    backdrop.appendChild(topCloseBtn);

    backdrop.onClick.listen((web.MouseEvent ev) {
      if (ev.target == backdrop) {
        _closeFromUi();
      }
    });

    _keydownListener = ((web.KeyboardEvent ev) {
      if (ev.key == 'Escape') {
        _closeFromUi();
      }
    }).toJS;
    web.window.addEventListener('keydown', _keydownListener!);

    final web.HTMLDivElement card =
        web.document.createElement('div') as web.HTMLDivElement
          ..style.cssText =
              'width:min(848px,92vw);max-height:88vh;display:flex;'
              'flex-direction:column;gap:10px;background:rgba(16,20,30,0.96);'
              'border:2px solid #ffd859;border-radius:14px;padding:14px;'
              'box-shadow:0 12px 36px rgba(0,0,0,0.7);color:#fff;';

    final web.HTMLDivElement header =
        web.document.createElement('div') as web.HTMLDivElement
          ..style.cssText =
              'display:flex;align-items:center;justify-content:space-between;'
              'gap:10px;font-size:15px;font-weight:bold;color:#ffd859;';

    final web.HTMLSpanElement title =
        web.document.createElement('span') as web.HTMLSpanElement
          ..textContent = label
          ..style.cssText =
              'overflow:hidden;text-overflow:ellipsis;white-space:nowrap;';
    header.appendChild(title);
    card.appendChild(header);
    backdrop.appendChild(card);
    return backdrop;
  }

  void _closeFromUi() {
    final void Function()? cb = _onClose;
    hideReplayOverlay();
    cb?.call();
  }

  @override
  bool showLoadingOverlay(
    String label,
    int receivedBytes,
    int totalBytes, {
    String? statusText,
    void Function()? onClose,
  }) {
    final double pct = totalBytes > 0
        ? (receivedBytes * 100.0 / totalBytes).clamp(0.0, 100.0)
        : 0.0;
    final String progressLabel = statusText ??
        (totalBytes > 0
            ? '${pct.round()}% (${(receivedBytes / 1024).round()} KB / ${(totalBytes / 1024).round()} KB)'
            : 'Requesting death replay...');

    if (_overlayEl != null &&
        _progressBarFillEl != null &&
        _progressTextEl != null) {
      _progressBarFillEl!.style.width = '${pct.toStringAsFixed(1)}%';
      _progressTextEl!.textContent = progressLabel;
      return true;
    }

    hideReplayOverlay();
    final web.HTMLDivElement backdrop =
        _buildBackdropShell(label, onClose: onClose);
    final web.Element card = backdrop.lastElementChild!;

    final web.HTMLDivElement box =
        web.document.createElement('div') as web.HTMLDivElement
          ..style.cssText =
              'padding:28px 16px;display:flex;flex-direction:column;'
              'align-items:center;gap:12px;background:#0b0e17;border-radius:10px;';

    final web.HTMLDivElement track =
        web.document.createElement('div') as web.HTMLDivElement
          ..style.cssText =
              'width:min(420px,80%);height:14px;background:#1e2638;'
              'border-radius:999px;overflow:hidden;border:1px solid #33405c;';

    final web.HTMLDivElement fill =
        web.document.createElement('div') as web.HTMLDivElement
          ..style.cssText =
              'height:100%;width:${pct.toStringAsFixed(1)}%;'
              'background:linear-gradient(90deg,#ff9f1c,#ffd859);'
              'transition:width 0.08s linear;';
    track.appendChild(fill);
    box.appendChild(track);

    final web.HTMLDivElement text =
        web.document.createElement('div') as web.HTMLDivElement
          ..textContent = progressLabel
          ..style.cssText = 'font-size:13px;color:#d6deeb;';
    box.appendChild(text);

    card.appendChild(box);
    _progressBarFillEl = fill;
    _progressTextEl = text;

    final web.Element? host =
        web.document.getElementById('container') ?? web.document.body;
    host?.appendChild(backdrop);
    _overlayEl = backdrop;
    return true;
  }

  bool _canShareFile(web.File file) {
    try {
      final JSObject nav = web.window.navigator as JSObject;
      if (!nav.hasProperty('canShare'.toJS).toDart ||
          !nav.hasProperty('share'.toJS).toDart) {
        return false;
      }
      return web.window.navigator.canShare(
        web.ShareData(files: <web.File>[file].toJS),
      );
    } catch (_) {
      return false;
    }
  }

  void _triggerDownload(String url, String filename) {
    final web.HTMLAnchorElement a =
        web.document.createElement('a') as web.HTMLAnchorElement
          ..href = url
          ..download = filename
          ..style.display = 'none';
    web.document.body?.appendChild(a);
    a.click();
    a.remove();
  }

  @override
  bool showReplayOverlay(
    Uint8List mp4Bytes,
    int score,
    String label, {
    void Function()? onClose,
  }) {
    hideReplayOverlay();

    final web.Blob blob = web.Blob(
      <JSAny>[mp4Bytes.toJS].toJS,
      web.BlobPropertyBag(type: 'video/mp4'),
    );
    final String url = web.URL.createObjectURL(blob);
    _activeObjectUrl = url;

    final String filename = 'wormworld-death-$score.mp4';
    final web.File file = web.File(
      <JSAny>[mp4Bytes.toJS].toJS,
      filename,
      web.FilePropertyBag(type: 'video/mp4'),
    );
    final bool canShare = _canShareFile(file);

    final web.HTMLDivElement backdrop =
        _buildBackdropShell(label, onClose: onClose);
    final web.Element card = backdrop.lastElementChild!;

    final web.HTMLVideoElement video =
        web.document.createElement('video') as web.HTMLVideoElement
          ..src = url
          ..autoplay = true
          ..loop = true
          ..muted = true
          ..playsInline = true
          ..controls = true
          ..style.cssText =
              'width:100%;max-height:70vh;display:block;border-radius:10px;background:#000;';
    card.appendChild(video);

    final web.HTMLDivElement footer =
        web.document.createElement('div') as web.HTMLDivElement
          ..style.cssText =
              'display:flex;justify-content:center;padding-top:4px;';

    const String buttonCss =
        'color:#161b24;background:#ffd859;padding:9px 22px;border-radius:999px;'
        'text-decoration:none;font-size:14px;font-weight:bold;border:none;'
        'cursor:pointer;box-shadow:0 3px 10px rgba(0,0,0,0.4);';

    if (canShare) {
      final web.HTMLButtonElement shareBtn =
          web.document.createElement('button') as web.HTMLButtonElement
            ..textContent = 'Share'
            ..style.cssText = buttonCss;
      shareBtn.onClick.listen((_) async {
        try {
          await web.window.navigator
              .share(web.ShareData(files: <web.File>[file].toJS, title: label))
              .toDart;
        } catch (e) {
          final String err = e.toString();
          if (!err.contains('AbortError')) {
            _triggerDownload(url, filename);
          }
        }
      });
      footer.appendChild(shareBtn);
    } else {
      final web.HTMLAnchorElement dl =
          web.document.createElement('a') as web.HTMLAnchorElement
            ..href = url
            ..download = filename
            ..textContent = 'Download MP4'
            ..style.cssText = buttonCss;
      footer.appendChild(dl);
    }
    card.appendChild(footer);

    final web.Element? host =
        web.document.getElementById('container') ?? web.document.body;
    host?.appendChild(backdrop);
    _overlayEl = backdrop;
    return true;
  }

  @override
  void hideReplayOverlay() {
    if (_keydownListener != null) {
      web.window.removeEventListener('keydown', _keydownListener!);
      _keydownListener = null;
    }
    final web.HTMLDivElement? el = _overlayEl;
    if (el != null && el.parentNode != null) {
      el.parentNode!.removeChild(el);
    }
    _overlayEl = null;
    _progressBarFillEl = null;
    _progressTextEl = null;
    _onClose = null;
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
  static const double POST_DEATH_CAPTURE_SECONDS = 1.5;

  final DeathClipBackend _backend;
  final DeathClipBuffer _buffer = DeathClipBuffer();
  double _captureAccumulator = 0.0;
  bool _initialized = false;
  int _bestCapturedScore = 0;
  bool _overlayShownForMatch = false;
  bool _overlayOpen = false;
  int? _pendingSnapshotScore;
  String? _pendingSnapshotLabel;
  double _pendingSnapshotDelayRemaining = 0.0;
  Uint8List? _cachedLocalMp4;
  int _cachedLocalMp4Score = 0;

  DeathClipRecorder([DeathClipBackend? backend])
      : _backend = backend ?? JsDeathClipBackend();

  int get bestCapturedScore => _bestCapturedScore;
  bool get overlayShownForMatch => _overlayShownForMatch;
  bool get isOverlayOpen => _overlayOpen;
  bool get hasLocalClip => _buffer.hasBestClip() || _pendingSnapshotScore != null;
  bool get hasPendingPostDeathCapture => _pendingSnapshotScore != null;
  DeathClipBuffer get buffer => _buffer;

  static final RegExp _scoreBannerRegExp = RegExp(r'^Death score (\d+)');

  static int? parseScoreFromBanner(String banner) {
    final Match? m = _scoreBannerRegExp.firstMatch(banner);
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
    final bool ok = _buffer.snapshotBestClip(score, label);
    if (ok) {
      _cachedLocalMp4 = null;
      _cachedLocalMp4Score = 0;
    }
    return ok;
  }

  /// Finalizes any pending post-death snapshot at match end without auto-opening UI.
  bool finalizePendingOnMatchEnd() {
    if (_pendingSnapshotScore != null) {
      return _finalizePendingSnapshot();
    }
    return false;
  }

  /// Returns the muxed MP4 bytes for the best local death clip this match.
  Uint8List? getLocalBestClipMp4() {
    finalizePendingOnMatchEnd();
    final BestDeathClip? clip = _buffer.bestClip;
    if (clip == null) {
      return null;
    }
    if (_cachedLocalMp4 != null && _cachedLocalMp4Score == clip.score) {
      return _cachedLocalMp4;
    }
    final Uint8List? mp4 = _buffer.buildBestClipMp4(
      width: TARGET_WIDTH,
      height: TARGET_HEIGHT,
    );
    if (mp4 != null) {
      _cachedLocalMp4 = mp4;
      _cachedLocalMp4Score = clip.score;
    }
    return mp4;
  }

  /// Opens the fullscreen replay overlay for the local player's best death clip.
  bool showLocalReplay({void Function()? onClose}) {
    final Uint8List? mp4Bytes = getLocalBestClipMp4();
    final BestDeathClip? clip = _buffer.bestClip;
    if (mp4Bytes == null || clip == null) {
      return false;
    }
    if (_backend.showReplayOverlay(
      mp4Bytes,
      clip.score,
      clip.label,
      onClose: () {
        _overlayOpen = false;
        onClose?.call();
      },
    )) {
      _overlayOpen = true;
      _overlayShownForMatch = true;
      return true;
    }
    return false;
  }

  void showRemoteLoading(
    String label,
    int receivedBytes,
    int totalBytes, {
    String? statusText,
    void Function()? onClose,
  }) {
    if (_backend.showLoadingOverlay(
      label,
      receivedBytes,
      totalBytes,
      statusText: statusText,
      onClose: () {
        _overlayOpen = false;
        onClose?.call();
      },
    )) {
      _overlayOpen = true;
    }
  }

  bool showRemoteReplay(
    Uint8List mp4Bytes,
    int score,
    String label, {
    void Function()? onClose,
  }) {
    if (_backend.showReplayOverlay(
      mp4Bytes,
      score,
      label,
      onClose: () {
        _overlayOpen = false;
        onClose?.call();
      },
    )) {
      _overlayOpen = true;
      return true;
    }
    return false;
  }

  void hideOverlay() {
    _overlayOpen = false;
    _backend.hideReplayOverlay();
  }

  /// Displays the best captured MP4 death replay once at match end.
  bool showOnMatchEnd() {
    finalizePendingOnMatchEnd();
    if (_overlayShownForMatch || !_buffer.hasBestClip()) {
      return false;
    }
    return showLocalReplay();
  }

  void resetForNewMatch() {
    _captureAccumulator = 0.0;
    _bestCapturedScore = 0;
    _overlayShownForMatch = false;
    _overlayOpen = false;
    _pendingSnapshotScore = null;
    _pendingSnapshotLabel = null;
    _pendingSnapshotDelayRemaining = 0.0;
    _cachedLocalMp4 = null;
    _cachedLocalMp4Score = 0;
    _buffer.reset();
    _backend.reset();
  }
}
