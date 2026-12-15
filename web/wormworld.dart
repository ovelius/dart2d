library spaceworld;

import 'package:dart2d/worlds/worlds.dart';
import 'package:dart2d/res/sounds.dart';
import 'package:dart2d/util/util.dart';
import 'dart:math';
import 'package:dart2d/bindings/annotations.dart';
import 'dart:js_interop';
import 'package:web/web.dart';
import 'injector.dart';
import 'injector.config.dart';
import 'package:logging/logging.dart' show Logger, Level, LogRecord;
import 'dart:async';

const bool RELOAD_ON_ERROR = false;
final Logger log = new Logger('WormWorldMain');

late DateTime lastStep;
late WormWorld world;
GaReporter? gaReporter;

void main() {
  configureDependencies();
  runZonedGuarded(init, (Object error, StackTrace stack) {
    print('Uncaught Dart error: $error\n$stack');
    gaReporter?.reportError('uncaught_dart', error,
        stackTrace: stack, fatal: true);
    if (isDebugLocation(window.location.hostname, window.location.port)) {
      _haltAndRenderCrash('Uncaught Dart error', error, stack);
    }
  });
}

bool _isIosDevice() {
  final String ua = window.navigator.userAgent;
  if (RegExp(r'iPad|iPhone|iPod').hasMatch(ua)) {
    return true;
  }
  return window.navigator.platform == 'MacIntel' &&
      window.navigator.maxTouchPoints > 1;
}

void init() {
  final bool isIOS = _isIosDevice();
  final bool maxQuality =
      ConfigParams(Uri.parse(window.location.href).queryParametersAll)
          .getBool(ConfigParam.MAX_QUALITY);
  HTMLCanvasElement canvasElement = (document.querySelector("#canvas") as HTMLCanvasElement);
  // Request an opaque 2D context so mobile browsers (especially iOS WebKit)
  // skip per-frame full-screen alpha compositing against the DOM background.
  canvasElement.getContext('2d', {'alpha': false}.jsify());
  final int maxCanvasW = (isIOS && !maxQuality) ? 960 : canvasElement.width;
  final int maxCanvasH = (isIOS && !maxQuality) ? 540 : canvasElement.height;
  canvasElement.width =
      min(maxCanvasW, max(window.screen.width, window.screen.height));
  canvasElement.height =
      min(maxCanvasH, min(window.screen.width, window.screen.height));

  getIt.initWorldScope();
  world = getIt<WormWorld>();
  if (isIOS && !maxQuality) {
    world.performanceGovernor.capMaxQualityTier(QualityTier.medium);
  }
  gaReporter = getIt<GaReporter>();

  setKeyListeners(world, canvasElement);
  setPageLifecycleListeners(world);

  final Sounds sounds = getIt<Sounds>();
  final JSFunction unlockAudioHandler = ((Event _) => sounds.unlockAudio()).toJS;
  window.addEventListener('touchstart', unlockAudioHandler);
  window.addEventListener('touchend', unlockAudioHandler);
  window.addEventListener('pointerdown', unlockAudioHandler);
  window.addEventListener('mouseup', unlockAudioHandler);
  window.addEventListener('click', unlockAudioHandler);
  window.addEventListener('keydown', unlockAudioHandler);

  Logger.root.onRecord.listen((LogRecord rec) {
    String msg = '${rec.loggerName}: ${rec.level.name}: ${rec
        .time}: ${rec
        .message}';
    print(msg);
    if (rec.level >= Level.SEVERE) {
      gaReporter?.reportError(
        rec.loggerName,
        rec.error ?? rec.message,
        stackTrace: rec.stackTrace,
        fatal: false,
      );
    }
  });

  // Register non-passive touch listeners and map viewport touch coordinates to
  // internal canvas coordinates so CSS scaling, centering, and fullscreen work
  // accurately on all mobile browsers.
  MobileControls controls = getIt<MobileControls>();
  final AddEventListenerOptions touchOpts =
      AddEventListenerOptions(passive: false);

  Point<int> clientCoordsToCanvasPoint(num clientX, num clientY) {
    final DOMRect rect = canvasElement.getBoundingClientRect();
    if (rect.width <= 0 || rect.height <= 0) {
      return Point<int>(clientX.round(), clientY.round());
    }
    final double scaleX = canvasElement.width / rect.width;
    final double scaleY = canvasElement.height / rect.height;
    final int x = ((clientX - rect.left) * scaleX).round();
    final int y = ((clientY - rect.top) * scaleY).round();
    return Point<int>(
      x.clamp(0, max(0, canvasElement.width - 1)),
      y.clamp(0, max(0, canvasElement.height - 1)),
    );
  }

  Point<int> toCanvasPoint(Touch t) =>
      clientCoordsToCanvasPoint(t.clientX, t.clientY);

  int lastTouchMillis = 0;

  canvasElement.addEventListener(
      'touchstart',
      ((Event ev) {
        lastTouchMillis = DateTime.now().millisecondsSinceEpoch;
        final TouchEvent e = ev as TouchEvent;
        e.preventDefault();
        final TouchList touches = e.changedTouches;
        for (int i = 0; i < touches.length; i++) {
          final Touch? t = touches.item(i);
          if (t != null) {
            final Point<int> pt = toCanvasPoint(t);
            if (HudMessages.handlePillTouchDown(
                t.identifier, Point<double>(pt.x.toDouble(), pt.y.toDouble()))) {
              continue;
            }
            controls.touchDown(t.identifier, pt.x, pt.y);
          }
        }
      }).toJS,
      touchOpts);

  canvasElement.addEventListener(
      'touchmove',
      ((Event ev) {
        lastTouchMillis = DateTime.now().millisecondsSinceEpoch;
        final TouchEvent e = ev as TouchEvent;
        e.preventDefault();
        final TouchList touches = e.changedTouches;
        for (int i = 0; i < touches.length; i++) {
          final Touch? t = touches.item(i);
          if (t != null) {
            final Point<int> pt = toCanvasPoint(t);
            controls.touchMove(t.identifier, pt.x, pt.y);
          }
        }
      }).toJS,
      touchOpts);

  final JSFunction onTouchEndOrCancel = ((Event ev) {
    lastTouchMillis = DateTime.now().millisecondsSinceEpoch;
    final TouchEvent e = ev as TouchEvent;
    e.preventDefault();
    final TouchList touches = e.changedTouches;
    for (int i = 0; i < touches.length; i++) {
      final Touch? t = touches.item(i);
      if (t != null) {
        HudMessages.handlePillTouchUp(t.identifier);
        controls.touchUp(t.identifier);
      }
    }
  }).toJS;

  canvasElement.addEventListener('touchend', onTouchEndOrCancel, touchOpts);
  canvasElement.addEventListener('touchcancel', onTouchEndOrCancel, touchOpts);

  // Fallback for pointer/mouse taps on browsers or hybrid touchscreens that
  // dispatch pointer/click events instead of TouchEvents (guarded by
  // lastTouchMillis so touch devices never double-fire!).
  canvasElement.addEventListener(
      'click',
      ((Event ev) {
        final int now = DateTime.now().millisecondsSinceEpoch;
        if (now - lastTouchMillis < 650) {
          return;
        }
        if (!world.loaderCompleted() || world.winScreenActive) {
          final MouseEvent m = ev as MouseEvent;
          final Point<int> pt = clientCoordsToCanvasPoint(m.clientX, m.clientY);
          final bool wasTouch = controls.isTouchSupported;
          controls.touchDown(-99, pt.x, pt.y);
          controls.touchUp(-99);
          controls.setTouchSupported(wasTouch);
        } else {
          final MouseEvent m = ev as MouseEvent;
          final Point<int> pt = clientCoordsToCanvasPoint(m.clientX, m.clientY);
          controls.handleSoundButtonClick(pt.x, pt.y);
        }
      }).toJS);
  window.addEventListener(
      'blur',
      ((Event _) {
        controls.releaseAllTouches();
      }).toJS);

  startTimer();
}

Timer? _hiddenStepTimer;
Timer? _watchdogTimer;
int? _rafId;
int _scheduledStepId = 0;
bool _inStep = false;
bool _reloadScheduledOnCrash = false;
late final JSFunction _rafCallback = ((num _) {
  _rafId = null;
  _runScheduledStep(_scheduledStepId);
}).toJS;

void startTimer() {
  lastStep = new DateTime.now();
  _watchdogTimer?.cancel();
  // Single persistent watchdog avoids per-frame setTimeout/clearTimeout churn
  // while still stepping if requestAnimationFrame stalls when occluded.
  _watchdogTimer = new Timer.periodic(const Duration(milliseconds: 200), (_) {
    final int elapsedMs =
        DateTime.now().millisecondsSinceEpoch - lastStep.millisecondsSinceEpoch;
    if (elapsedMs >= 200 && !_reloadScheduledOnCrash) {
      _runScheduledStep(_scheduledStepId);
    }
  });
  _scheduleNextStep(TIMEOUT_MILLIS);
}

void _cancelStepTimers() {
  if (_rafId != null) {
    window.cancelAnimationFrame(_rafId!);
    _rafId = null;
  }
  _hiddenStepTimer?.cancel();
  _hiddenStepTimer = null;
  _watchdogTimer?.cancel();
  _watchdogTimer = null;
}

void _runScheduledStep(int scheduleId) {
  if (scheduleId != _scheduledStepId) {
    return;
  }
  if (_hiddenStepTimer != null) {
    _hiddenStepTimer!.cancel();
    _hiddenStepTimer = null;
  }
  step();
}

void _scheduleNextStep(int fallbackDelayMillis) {
  final int scheduleId = ++_scheduledStepId;
  if (_rafId != null) {
    window.cancelAnimationFrame(_rafId!);
    _rafId = null;
  }
  if (_hiddenStepTimer != null) {
    _hiddenStepTimer!.cancel();
    _hiddenStepTimer = null;
  }
  if (!document.hidden) {
    _rafId = window.requestAnimationFrame(_rafCallback);
  } else {
    _hiddenStepTimer = new Timer(
        new Duration(milliseconds: max(1, fallbackDelayMillis)),
        () => _runScheduledStep(scheduleId));
  }
}

void step() {
  if (_inStep || _reloadScheduledOnCrash) {
    return;
  }
  _inStep = true;
  try {
    DateTime startStep = new DateTime.now();
    int millis =
        startStep.millisecondsSinceEpoch - lastStep.millisecondsSinceEpoch;
    double rawSecs = max(0, millis) / 1000.0;
    double secs = rawSecs.clamp(0.0, 0.1);

    world.network().recordTimerStep(rawSecs);
    world.frameDraw(secs);

    lastStep = startStep;
    int frameTimeMillis = new DateTime.now().millisecondsSinceEpoch -
        startStep.millisecondsSinceEpoch;

    int newStepMillis = max(1, TIMEOUT_MILLIS - frameTimeMillis);
    _scheduleNextStep(newStepMillis);
  } catch (e, stack) {
    log.severe("Main game loop crashed: $e\n$stack");
    try {
      gaReporter?.reportError("game_loop_crash", e,
          stackTrace: stack, fatal: true);
    } catch (_) {}
    if (isDebugLocation(window.location.hostname, window.location.port)) {
      _haltAndRenderCrash("Main game loop crashed", e, stack);
    } else {
      _reloadScheduledOnCrash = true;
      ++_scheduledStepId;
      _cancelStepTimers();
      Timer(const Duration(seconds: 1), () {
        window.location.reload();
      });
    }
  } finally {
    _inStep = false;
  }
}

void _haltAndRenderCrash(String title, Object error, StackTrace stack) {
  _reloadScheduledOnCrash = true;
  ++_scheduledStepId;
  _cancelStepTimers();
  try {
    for (final conn in world.network().peer.connections.values.toList()) {
      conn.close("Crash");
    }
  } catch (_) {}

  final HTMLElement? existing =
      document.getElementById('crash-overlay') as HTMLElement?;
  if (existing != null) {
    return;
  }
  final HTMLDivElement overlay = HTMLDivElement()
    ..id = 'crash-overlay'
    ..style.position = 'fixed'
    ..style.inset = '0'
    ..style.zIndex = '999999'
    ..style.backgroundColor = 'rgba(18, 12, 16, 0.94)'
    ..style.color = '#ff8a80'
    ..style.fontFamily = 'monospace'
    ..style.fontSize = '14px'
    ..style.padding = '24px'
    ..style.overflow = 'auto'
    ..style.whiteSpace = 'pre-wrap'
    ..style.userSelect = 'text';
  final HTMLHeadingElement heading = HTMLHeadingElement.h2()
    ..textContent = '$title (${window.location.hostname})'
    ..style.margin = '0 0 12px 0'
    ..style.color = '#ff5252';
  final HTMLPreElement body = document.createElement('pre') as HTMLPreElement
    ..textContent = '$error\n\n$stack'
    ..style.margin = '0'
    ..style.whiteSpace = 'pre-wrap'
    ..style.wordBreak = 'break-word'
    ..style.color = '#f8fafc';
  overlay.append(heading);
  overlay.append(body);
  document.body?.append(overlay);
}

String sanitizeStack(StackTrace s) {
  String trace = s.toString();
  return trace.replaceAll(new RegExp(":"), "_");
}

bool _isTextInputFocused() {
  final Element? active = document.activeElement;
  if (active == null) return false;
  final String tag = active.tagName.toUpperCase();
  return tag == 'INPUT' || tag == 'TEXTAREA';
}

void setKeyListeners(WormWorld world, var canvasElement) {
  window.onkeydown = (KeyboardEvent e) {
    if (_isTextInputFocused()) {
      return;
    }
    world.localKeyState.onKeyDown(e.keyCode);
  }.toJS;
  window.onkeyup = (KeyboardEvent e) {
    // Always release keys even if a text input gained focus before keyup.
    world.localKeyState.onKeyUp(e.keyCode);
  }.toJS;
  window.onblur = (Event _) {
    // Release any held keys (e.g. Alt/Ctrl/Shift from Alt+Tab or DevTools)
    // when the window loses focus so keyup-less holds cannot stick.
    world.localKeyState.clearAllKeys();
  }.toJS;
}

// Immediately hand off the commander role when the tab closes or moves to the
// background so other peers don't freeze waiting for the inactivity timeout or
// throttled background timer (~1 FPS) to trigger a slow-framerate transfer.
void setPageLifecycleListeners(WormWorld world) {
  final onClose = ((Event _) {
    world.network().transferCommander("tab closing");
    world.network().sendGoodbye("tab closing");
  }).toJS;
  // Listen to both beforeunload and pagehide for reliable coverage across tab
  // close, reload, and navigation (transferCommander is idempotent).
  window.addEventListener('beforeunload', onClose);
  window.addEventListener('pagehide', onClose);
  // Browsers heavily throttle or pause timers and rAF in background tabs, so
  // transfer commander immediately if peers are ready, and switch the loop
  // immediately onto Timer ticks so background rate monitoring never stalls on
  // a suspended requestAnimationFrame callback.
  document.addEventListener('visibilitychange', ((Event _) {
    if (document.hidden) {
      world.network().transferCommander("tab backgrounded");
      _scheduleNextStep(TIMEOUT_MILLIS);
    } else {
      _scheduleNextStep(0);
    }
  }).toJS);
}



