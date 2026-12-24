library hud;

import 'dart:js_interop';
import 'package:dart2d/util/bot.dart';
import 'dart:math';
import 'package:clock/clock.dart';
import 'package:dart2d/net/state_updates.pb.dart';
import 'package:dart2d/worlds/worm_world.dart';
import 'package:dart2d/worlds/world_util.dart';
import 'package:dart2d/util/canvas_text_cache.dart';
import 'package:dart2d/util/emojis.dart';
import 'package:dart2d/util/keystate.dart';
import 'package:dart2d/net/net.dart';
import 'package:injectable/injectable.dart';
import 'package:web/web.dart';

enum _HudTone {
  KILL,
  POSITIVE,
  INFO,
  WARNING,
}

class HudMessage {
  String message;
  final double totalDuration;
  double remainingTime;
  double age = 0.0;
  double? displayY;
  final String? senderId;
  final HTMLImageElement? playerImage;
  final int playerFrames;
  late final _HudTone tone;
  HTMLCanvasElement? _cachedBanner;
  double _cachedMaxWidth = -1.0;
  bool _cachedWithPlayerImage = false;

  HudMessage(this.message, this.remainingTime,
      {this.senderId, this.playerImage, this.playerFrames = 1})
      : totalDuration = remainingTime {
    this.tone = _classifyTone(message);
  }

  static _HudTone _classifyTone(String msg) {
    String lower = msg.toLowerCase();
    if (lower.contains("error") ||
        lower.contains("closed") ||
        lower.contains("closing") ||
        lower.contains("disconnected") ||
        lower.contains("full")) {
      return _HudTone.WARNING;
    }
    if (lower.contains("is back!") ||
        lower.contains("connected") ||
        lower.contains("commander") ||
        lower.contains(":)")) {
      return _HudTone.POSITIVE;
    }
    if (lower.contains("connecting to") ||
        lower.contains("got connection") ||
        lower.contains("got server")) {
      return _HudTone.INFO;
    }
    // Default to celebratory/comic combat feed tone (kill messages, etc.).
    return _HudTone.KILL;
  }

  double getAlpha() {
    if (remainingTime <= 0.0) return 0.0;
    double fadeOut = (remainingTime / 0.55).clamp(0.0, 1.0);
    double fadeIn = (age / 0.14).clamp(0.0, 1.0);
    return min(fadeIn, fadeOut);
  }
}

@Singleton(scope: 'world')
class HudMessages {
  static const DEFAULT_DURATION = 4.5;
  static const int MAX_VISIBLE_MESSAGES = 6;
  static const Duration DEDUPE_WINDOW = Duration(seconds: 1);
  late KeyState _localKeyState;
  List<HudMessage> messages = [];
  final Map<String, DateTime> _lastShownAt = <String, DateTime>{};
  final Map<String, DateTime> _lastEmojiFromPeer = <String, DateTime>{};
  bool Function(StateUpdate data)? userMessageFilter;

  HudMessages(
      KeyState localKeyState,
      PacketListenerBindings packetListenerBindings) {
   this._localKeyState = localKeyState;
   packetListenerBindings.bindHandler(StateUpdate_Update.userMessage, (c, StateUpdate data) {
      if (userMessageFilter != null && !userMessageFilter!(data)) {
        return;
      }
      if (extractReactionEmoji(data.userMessage) != null) {
        final DateTime now = clock.now();
        final DateTime? prev = _lastEmojiFromPeer[c.id];
        if (prev != null && now.difference(prev) < EMOJI_RECEIVE_COOLDOWN) {
          return;
        }
        _lastEmojiFromPeer[c.id] = now;
      }
      display(data.userMessage);
   });
  }

  void display(String message, [double period = DEFAULT_DURATION]) {
    // Avoid duplicate "<player> disconnected" banners while already visible.
    if (message.endsWith(" disconnected") &&
        messages.any((m) => m.message == message)) {
      return;
    }
    // Deduplicate identical messages shown within the same 1-second window.
    final DateTime now = clock.now();
    final DateTime? lastShown = _lastShownAt[message];
    if (lastShown != null && now.difference(lastShown) < DEDUPE_WINDOW) {
      return;
    }
    if (messages.any((m) => m.message == message && m.age < 1.0)) {
      return;
    }
    _lastShownAt[message] = now;
    messages.add(new HudMessage(message, period));
    while (messages.length > MAX_VISIBLE_MESSAGES) {
      messages.removeAt(0);
    }
  }

  /// Displays or stacks an emoji reaction HUD message for [senderId].
  void displayEmoji(String senderId, String playerName, String emoji,
      {HTMLImageElement? playerImage,
      int playerFrames = 1,
      double period = DEFAULT_DURATION}) {
    for (int i = messages.length - 1; i >= 0; i--) {
      final HudMessage existing = messages[i];
      if (existing.senderId == senderId) {
        existing.message = '${existing.message}$emoji';
        existing.remainingTime = period;
        existing.age = 0.0;
        return;
      }
    }
    messages.add(HudMessage('$playerName: $emoji', period,
        senderId: senderId,
        playerImage: playerImage,
        playerFrames: playerFrames));
    while (messages.length > MAX_VISIBLE_MESSAGES) {
      messages.removeAt(0);
    }
  }

  bool shouldDrawTable() {
    return _localKeyState.keyIsDown(KeyCodeDart.SHIFT) ||
        _localKeyState.keyIsDown(KeyCodeDart.CTRL) ||
        _localKeyState.keyIsDown(KeyCodeDart.H) ||
        _localKeyState.keyIsDown(KeyCodeDart.HOME) ||
        _localKeyState.keyIsDown(KeyCodeDart.ALT);
  }

  void showGameTable(WormWorld world, CanvasRenderingContext2D context) {
    bool netIssue = world.network().hasNetworkProblem();
    if (shouldDrawTable() || netIssue) {
      context.save();
      if (netIssue) {
        context.fillStyle = "rgb(0, 0, 0, 0.7)".toJS;
        context.fillRect(0, 0, world.width(), world.height());
      }
      drawPlayerStats(context, world, world.width().toInt(), world.height().toInt(), world.spriteIndex, world.imageIndex(), netIssue, true);
      context.restore();
    }
  }

  void _drawBadgeIcon(
      CanvasRenderingContext2D context, double cx, double cy, _HudTone tone) {
    context.save();
    context.translate(cx, cy);
    if (tone == _HudTone.KILL) {
      // Comic 8-point starburst badge for frag/combat messages.
      context.beginPath();
      for (int i = 0; i < 16; i++) {
        double r = i.isEven ? 9.5 : 4.8;
        double a = (i * pi / 8.0) - pi / 2.0;
        double px = cos(a) * r;
        double py = sin(a) * r;
        if (i == 0) {
          context.moveTo(px, py);
        } else {
          context.lineTo(px, py);
        }
      }
      context.closePath();
      context.fillStyle = "#ffcb2e".toJS;
      context.fill();
      context.strokeStyle = "#4d1f00".toJS;
      context.lineWidth = 1.6;
      context.stroke();
      context.fillStyle = "#fff7c2".toJS;
      context.beginPath();
      context.arc(0, 0, 2.8, 0, pi * 2.0);
      context.fill();
    } else if (tone == _HudTone.POSITIVE) {
      // Crisp 5-point star badge for joins / respawns / commander promotion.
      context.beginPath();
      for (int i = 0; i < 10; i++) {
        double r = i.isEven ? 8.5 : 4.0;
        double a = (i * pi / 5.0) - pi / 2.0;
        double px = cos(a) * r;
        double py = sin(a) * r;
        if (i == 0) {
          context.moveTo(px, py);
        } else {
          context.lineTo(px, py);
        }
      }
      context.closePath();
      context.fillStyle = "#5ee85e".toJS;
      context.fill();
      context.strokeStyle = "#104a18".toJS;
      context.lineWidth = 1.5;
      context.stroke();
    } else if (tone == _HudTone.WARNING) {
      // Warning triangle badge.
      context.beginPath();
      context.moveTo(0, -8.0);
      context.lineTo(8.0, 6.5);
      context.lineTo(-8.0, 6.5);
      context.closePath();
      context.fillStyle = "#ff5e4d".toJS;
      context.fill();
      context.strokeStyle = "#4d0b06".toJS;
      context.lineWidth = 1.5;
      context.stroke();
      context.fillStyle = "#ffffff".toJS;
      context.fillRect(-1.1, -3.2, 2.2, 5.0);
      context.fillRect(-1.1, 3.0, 2.2, 2.0);
    } else {
      // Glossy sky-blue info bubble.
      context.beginPath();
      context.arc(0, 0, 7.0, 0, pi * 2.0);
      context.fillStyle = "#4cc3ff".toJS;
      context.fill();
      context.strokeStyle = "#0b3a59".toJS;
      context.lineWidth = 1.5;
      context.stroke();
      context.fillStyle = "#ffffff".toJS;
      context.beginPath();
      context.arc(-2.0, -2.0, 2.0, 0, pi * 2.0);
      context.fill();
    }
    context.restore();
  }

  void _drawCartoonBanner(
      CanvasRenderingContext2D context, HudMessage m, double x, double y, double maxWidth) {
    double alpha = m.getAlpha();
    if (alpha <= 0.01) return;

    // Snappy elastic pop-in + gentle slide from the left.
    double popScale = 1.0;
    double slideX = 0.0;
    if (m.age < 0.24) {
      double t = (m.age / 0.24).clamp(0.0, 1.0);
      double easeOut = 1.0 - pow(1.0 - t, 3).toDouble();
      slideX = -26.0 * (1.0 - easeOut);
      popScale = 1.0 - exp(-9.0 * t) * cos(t * pi * 1.8) * 0.22;
    }
    double exitLift = m.remainingTime < 0.55
        ? -10.0 * (1.0 - (m.remainingTime / 0.55).clamp(0.0, 1.0))
        : 0.0;

    bool isKill = m.tone == _HudTone.KILL;
    double pillH = isKill ? 34.0 : 30.0;
    const double pad = 4.0;

    final bool hasReadyImage =
        m.playerImage == null || m.playerImage!.width > 0;
    if (m._cachedBanner == null ||
        (m._cachedMaxWidth - maxWidth).abs() > 0.5 ||
        (!m._cachedWithPlayerImage && hasReadyImage)) {
      String font = isKill
          ? 'bold 17px "Trebuchet MS", "Arial Rounded MT Bold", Arial, sans-serif'
          : 'bold 15px "Trebuchet MS", "Arial Rounded MT Bold", Arial, sans-serif';

      final HTMLCanvasElement cache = HTMLCanvasElement();
      final CanvasRenderingContext2D cctx = cache.context2D;
      cctx.font = font;
      double textW = cctx.measureText(m.message).width.toDouble();
      double padLeft = 34.0;
      double padRight = 16.0;
      double pillW = min(maxWidth, textW + padLeft + padRight);
      double radius = pillH * 0.48;

      cache.width = (pillW + pad * 2 + 4.0).ceil();
      cache.height = (pillH + pad * 2 + 4.0).ceil();
      cctx.save();
      cctx.translate(pad, pad);
      cctx.font = font;

      // Choose comic color theme matching the game's slate-blue icon cards.
      String accentColor;
      String fillTop;
      String fillBottom;
      String textColor;
      switch (m.tone) {
        case _HudTone.KILL:
          accentColor = "#ff9d2e";
          fillTop = "#3d4757";
          fillBottom = "#232a36";
          textColor = "#fff9e6";
          break;
        case _HudTone.POSITIVE:
          accentColor = "#4cd964";
          fillTop = "#374652";
          fillBottom = "#202b33";
          textColor = "#f2fff4";
          break;
        case _HudTone.WARNING:
          accentColor = "#ff5c4d";
          fillTop = "#4a3338";
          fillBottom = "#2e1d22";
          textColor = "#fff0ee";
          break;
        case _HudTone.INFO:
          accentColor = "#4cc3ff";
          fillTop = "#394454";
          fillBottom = "#222a36";
          textColor = "#eef8ff";
          break;
      }

      // 1. Offset comic drop shadow for crisp lift over sky & terrain.
      cctx.fillStyle = "rgba(12, 16, 24, 0.55)".toJS;
      cctx.beginPath();
      cctx.roundRect(3.0, 4.0, pillW, pillH, radius.toJS);
      cctx.fill();

      // 2. Main cartoon rounded slate banner body.
      CanvasGradient bgGrad = cctx.createLinearGradient(0, 0, 0, pillH);
      bgGrad.addColorStop(0.0, fillTop);
      bgGrad.addColorStop(1.0, fillBottom);
      cctx.fillStyle = bgGrad;
      cctx.beginPath();
      cctx.roundRect(0, 0, pillW, pillH, radius.toJS);
      cctx.fill();

      // 3. Subtle glossy cartoon top sheen + colored accent stripe inside the pill.
      cctx.save();
      cctx.beginPath();
      cctx.roundRect(0, 0, pillW, pillH, radius.toJS);
      cctx.clip();
      cctx.fillStyle = "rgba(255, 255, 255, 0.13)".toJS;
      cctx.fillRect(0, 0, pillW, pillH * 0.42);
      cctx.fillStyle = accentColor.toJS;
      cctx.fillRect(0, 0, 7.0, pillH);
      cctx.restore();

      // 4. Bold dark cartoon ink border.
      cctx.strokeStyle = "#161b24".toJS;
      cctx.lineWidth = 2.6;
      cctx.beginPath();
      cctx.roundRect(0, 0, pillW, pillH, radius.toJS);
      cctx.stroke();

      // 5. Left comic icon badge (single player sprite frame for chat/emoji, tone badge otherwise).
      if (m.playerImage != null && m.playerImage!.width > 0) {
        final HTMLImageElement img = m.playerImage!;
        final double frameW = img.width / max(1, m.playerFrames);
        cctx.drawImage(
            img, 0, 0, frameW, img.height, 9.0, pillH / 2.0 - 10.0, 20.0, 20.0);
      } else {
        _drawBadgeIcon(cctx, 19.0, pillH / 2.0, m.tone);
      }

      // 6. Bold outlined cartoon text for effortless readability.
      cctx.textBaseline = "middle";
      cctx.textAlign = "left";
      cctx.lineJoin = "round";
      double textMaxW = max(20.0, pillW - padLeft - padRight);
      double textY = pillH / 2.0 + 0.5;
      cctx.strokeStyle = "#131720".toJS;
      cctx.lineWidth = 3.6;
      cctx.strokeText(m.message, padLeft, textY, textMaxW);
      cctx.fillStyle = textColor.toJS;
      cctx.fillText(m.message, padLeft, textY, textMaxW);
      cctx.restore();

      m._cachedBanner = cache;
      m._cachedMaxWidth = maxWidth;
      m._cachedWithPlayerImage = hasReadyImage;
    }

    context.save();
    context.globalAlpha = alpha;
    context.translate(x + slideX, y + exitLift + pillH / 2.0);
    context.scale(popScale, popScale);
    context.translate(0, -pillH / 2.0);
    context.drawImage(m._cachedBanner!, -pad, -pad);
    context.restore();
  }

  /// Advances message ages and removes expired HUD messages.
  void tick(double timeSpent) {
    // Update lifetimes safely (removing expired entries cleanly without skipping).
    for (int i = messages.length - 1; i >= 0; i--) {
      HudMessage m = messages[i];
      m.age += timeSpent;
      m.remainingTime -= timeSpent;
      if (m.remainingTime <= 0) {
        messages.removeAt(i);
      }
    }
  }

  void render(WormWorld world, CanvasRenderingContext2D context, double timeSpent) {
    context.save();
    context.resetTransform();
    showGameTable(world, context);

    tick(timeSpent);

    double maxBannerW = max(180.0, world.width() - 48.0);
    double startX = 20.0;
    double startY = 18.0;
    double rowStride = 40.0;

    for (int i = 0; i < messages.length; i++) {
      HudMessage m = messages[i];
      double targetY = startY + i * rowStride;
      if (m.displayY == null) {
        m.displayY = targetY;
      } else {
        m.displayY = m.displayY! + (targetY - m.displayY!) * min(1.0, timeSpent * 14.0);
      }
      _drawCartoonBanner(context, m, startX, m.displayY!, maxBannerW);
    }

    context.restore();
  }

  static Rectangle<double>? _lastPillRect;
  static Rectangle<double>? _lastDetailsRect;
  static bool _pillHovered = false;
  static bool _pillPinned = false;
  static final Set<int> _pillTouchIds = <int>{};
  static final Set<HTMLCanvasElement> _boundPillCanvases =
      <HTMLCanvasElement>{};

  static bool get isPillDetailsVisible =>
      _pillHovered || _pillPinned || _pillTouchIds.isNotEmpty;

  static Rectangle<double>? get lastPillRect => _lastPillRect;

  static void resetPillInteractionState() {
    _pillHovered = false;
    _pillPinned = false;
    _pillTouchIds.clear();
  }

  static Rectangle<double>? _pillTouchRect() {
    final Rectangle<double>? r = _lastPillRect;
    if (r == null) {
      return null;
    }
    const double pad = 10.0;
    return Rectangle<double>(
      r.left - pad,
      r.top - pad,
      r.width + pad * 2.0,
      r.height + pad * 2.0,
    );
  }

  static bool handlePillTouchDown(int touchId, Point<double> pt) {
    final Rectangle<double>? hit = _pillTouchRect();
    if (hit != null && hit.containsPoint(pt)) {
      _pillTouchIds.add(touchId);
      return true;
    }
    return false;
  }

  static void handlePillTouchUp(int touchId) {
    _pillTouchIds.remove(touchId);
  }

  static Point<double>? _canvasPointFromClient(
      HTMLCanvasElement canvas, num clientX, num clientY) {
    final DOMRect rect = canvas.getBoundingClientRect();
    if (rect.width <= 0 || rect.height <= 0) {
      return null;
    }
    return Point<double>(
      (clientX - rect.left) * (canvas.width / rect.width),
      (clientY - rect.top) * (canvas.height / rect.height),
    );
  }

  static Point<double>? _canvasPointFromMouse(
      HTMLCanvasElement canvas, MouseEvent e) =>
      _canvasPointFromClient(canvas, e.clientX, e.clientY);

  static void _ensurePillListeners(HTMLCanvasElement canvas) {
    if (_boundPillCanvases.contains(canvas)) {
      return;
    }
    _boundPillCanvases.add(canvas);
    canvas.addEventListener(
      'mousemove',
      ((Event ev) {
        final MouseEvent e = ev as MouseEvent;
        final Point<double>? pt = _canvasPointFromMouse(canvas, e);
        if (pt == null) {
          return;
        }
        final bool overPill =
            _lastPillRect != null && _lastPillRect!.containsPoint(pt);
        final bool overDetails = _pillHovered &&
            _lastDetailsRect != null &&
            _lastDetailsRect!.containsPoint(pt);
        _pillHovered = overPill || overDetails;
      }).toJS,
    );
    canvas.addEventListener(
      'mouseleave',
      ((Event _) {
        _pillHovered = false;
      }).toJS,
    );
    canvas.addEventListener(
      'click',
      ((Event ev) {
        final MouseEvent e = ev as MouseEvent;
        final Point<double>? pt = _canvasPointFromMouse(canvas, e);
        if (pt == null) {
          return;
        }
        if (_lastPillRect != null && _lastPillRect!.containsPoint(pt)) {
          _pillPinned = !_pillPinned;
          return;
        }
        if (_pillPinned &&
            (_lastDetailsRect == null ||
                !_lastDetailsRect!.containsPoint(pt))) {
          _pillPinned = false;
        }
      }).toJS,
    );
    final AddEventListenerOptions passiveOpts =
        AddEventListenerOptions(passive: true);
    canvas.addEventListener(
      'touchstart',
      ((Event ev) {
        final TouchEvent e = ev as TouchEvent;
        final TouchList touches = e.changedTouches;
        for (int i = 0; i < touches.length; i++) {
          final Touch? t = touches.item(i);
          if (t == null) {
            continue;
          }
          final Point<double>? pt =
              _canvasPointFromClient(canvas, t.clientX, t.clientY);
          if (pt != null) {
            handlePillTouchDown(t.identifier, pt);
          }
        }
      }).toJS,
      passiveOpts,
    );
    final JSFunction onPillTouchEndOrCancel = ((Event ev) {
      final TouchEvent e = ev as TouchEvent;
      final TouchList touches = e.changedTouches;
      for (int i = 0; i < touches.length; i++) {
        final Touch? t = touches.item(i);
        if (t != null) {
          handlePillTouchUp(t.identifier);
        }
      }
    }).toJS;
    canvas.addEventListener('touchend', onPillTouchEndOrCancel, passiveOpts);
    canvas.addEventListener('touchcancel', onPillTouchEndOrCancel, passiveOpts);
  }

  /// Draws a compact connection-quality, peer-count, and auto-reconnect pill
  /// in the upper-right corner on both the loading screen and in-game HUD.
  static void drawNetworkStatusPill(
    CanvasRenderingContext2D context,
    Network network,
    double canvasWidth, {
    double timeSeconds = 0.0,
  }) {
    if (canvasWidth <= 0.0) {
      return;
    }
    _ensurePillListeners(context.canvas);
    final bool isCommander = network.isCommander();
    final GameStateProto gs = network.getGameState().gameStateProto;
    final String selfId = network.peer.id ?? '';
    final Map<String, ConnectionWrapper> active = network.safeActiveConnections();
    final Map<String, ConnectionWrapper> allPeerConns = network.peer.connections;
    final bool hasNetProb = network.hasNetworkProblem();
    final bool connectedToSignaling = network.peer.connectedToServer();
    final bool loaderCompleted = network.safeLoaderCompleted();
    final ConnectionWrapper? serverConn =
        isCommander ? null : network.getServerConnection();
    final int expectedRemote = gs.playerInfo
        .where((p) =>
            p.connectionId != selfId &&
            !Bot.isLocalBotConnectionId(p.connectionId))
        .length;

    int workingCount = 0;
    int maxClientLatencyMs = 0;
    bool hasAnyLatencySample = false;
    int maxIceRestartStep = 0;
    double maxIceStepElapsed = 1.0;
    int pendingOutgoingCount = 0;
    int openNonClosedCount = 0;
    int? latencyMs;
    final bool inGamePool = loaderCompleted && expectedRemote > 0;
    if (inGamePool) {
      for (final ConnectionWrapper c in active.values) {
        if (!c.isClosedConnection() && c.isValidGameConnection()) {
          workingCount++;
          if (c.hasLatencySample) {
            hasAnyLatencySample = true;
            final int ms = c.expectedLatency().inMilliseconds;
            if (ms > maxClientLatencyMs) {
              maxClientLatencyMs = ms;
            }
          }
        }
      }
    }
    for (final ConnectionWrapper c in allPeerConns.values) {
      if (c.isClosedConnection()) {
        continue;
      }
      openNonClosedCount++;
      final bool isConnectedPreGame = c.wasOpen();
      if (!inGamePool && isConnectedPreGame) {
        workingCount++;
        if (c.hasLatencySample) {
          hasAnyLatencySample = true;
          final int ms = c.expectedLatency().inMilliseconds;
          if (ms > maxClientLatencyMs) {
            maxClientLatencyMs = ms;
          }
        }
      }
      if (inGamePool ? !c.isValidGameConnection() : !isConnectedPreGame) {
        pendingOutgoingCount++;
      }
      if (c.iceRestartVisualStep > maxIceRestartStep) {
        maxIceRestartStep = c.iceRestartVisualStep;
        maxIceStepElapsed = c.iceRestartStepElapsedSeconds;
      }
    }
    if (inGamePool && !isCommander) {
      if (serverConn != null &&
          !serverConn.isClosedConnection() &&
          serverConn.isValidGameConnection() &&
          serverConn.hasLatencySample) {
        latencyMs = serverConn.expectedLatency().inMilliseconds;
      }
    } else if (workingCount > 0 && hasAnyLatencySample) {
      latencyMs = maxClientLatencyMs;
    }
    final int denom = max(expectedRemote, max(workingCount, openNonClosedCount));
    final bool showCloudOff = !connectedToSignaling;
    final bool isCreatingMore =
        pendingOutgoingCount > 0 || (!inGamePool && !connectedToSignaling);
    final bool hasProblem = hasNetProb ||
        maxIceRestartStep > 0 ||
        (inGamePool && workingCount < expectedRemote);
    final bool showSpinner = hasProblem || pendingOutgoingCount > 0;

    int litBars = 0;
    String accentColor;
    if (latencyMs == null || workingCount == 0) {
      litBars = 0;
      accentColor = hasProblem
          ? '#ff5e4d'
          : (isCreatingMore ? '#5ce6ff' : 'rgba(255, 255, 255, 0.45)');
    } else if (latencyMs <= 60) {
      litBars = 4;
      accentColor = '#5ee85e';
    } else if (latencyMs <= 130) {
      litBars = 3;
      accentColor = '#d9e84a';
    } else if (latencyMs <= 220) {
      litBars = 2;
      accentColor = '#ff9f3b';
    } else {
      litBars = 1;
      accentColor = '#ff5e4d';
    }
    if (hasProblem && litBars > 1) {
      accentColor = '#ffbe3b';
    }

    final String pingText = latencyMs == null
        ? '--ms'
        : (latencyMs <= 0 ? '<1ms' : '${latencyMs}ms');
    final String countText =
        loaderCompleted ? '$workingCount/$denom' : '$workingCount';
    final String label = '$pingText · $countText';

    context.save();
    context.resetTransform();
    context.font = 'bold 12px Arial, sans-serif';
    final double textW = measureTextWidth(context, label);
    final double badgeW = isCommander ? 18.0 : 0.0;
    const double barsW = 22.0;
    final double cloudW = showCloudOff ? 20.0 : 0.0;
    final double spinW = showSpinner ? 22.0 : 0.0;
    final double pillW = badgeW + barsW + textW + cloudW + spinW + 18.0;
    const double pillH = 26.0;
    final double x = max(8.0, canvasWidth - pillW - 12.0);
    const double y = 8.0;
    const double r = 13.0;

    final double pulse = hasProblem ? (0.65 + 0.35 * sin(timeSeconds * 6.0)) : 1.0;

    context.fillStyle = 'rgba(14, 22, 36, 0.78)'.toJS;
    context.beginPath();
    context.roundRect(x, y, pillW, pillH, r.toJS);
    context.fill();
    context.globalAlpha = pulse;
    context.strokeStyle = accentColor.toJS;
    context.lineWidth = 1.6;
    context.stroke();
    context.globalAlpha = 1.0;

    double cursorX = x + 10.0;
    if (isCommander) {
      drawCommanderBadge(context, cursorX + 5.0, y + pillH * 0.5);
      cursorX += badgeW;
    }

    final double byBottom = y + pillH - 6.0;
    for (int b = 0; b < 4; b++) {
      final double bh = 4.0 + b * 3.0;
      context.fillStyle =
          (b < litBars ? accentColor : 'rgba(255, 255, 255, 0.22)').toJS;
      context.fillRect(cursorX + b * 4.5, byBottom - bh, 3.0, bh);
    }
    cursorX += barsW;

    context.fillStyle = '#f4f7fb'.toJS;
    context.textAlign = 'left';
    context.textBaseline = 'middle';
    context.fillText(label, cursorX, y + pillH * 0.5 + 0.5);
    cursorX += textW + 4.0;

    if (showCloudOff) {
      _drawDisconnectedCloudIcon(context, cursorX + 9.0, y + pillH * 0.5);
      cursorX += cloudW;
    }

    if (showSpinner) {
      drawIceRestartSnakeIcon(
        context,
        cursorX + 10.0,
        y + pillH * 0.5,
        maxIceRestartStep,
        timeSeconds: timeSeconds > 0.0 ? timeSeconds : null,
        stepElapsedSeconds: maxIceStepElapsed,
      );
    }

    _lastPillRect = Rectangle<double>(x, y, pillW, pillH);
    if (isPillDetailsVisible) {
      _drawNetworkDetailsPanel(
        context,
        gs,
        selfId,
        isCommander,
        connectedToSignaling,
        allPeerConns,
        canvasWidth,
        y + pillH + 6.0,
      );
    } else {
      _lastDetailsRect = null;
    }

    context.restore();
  }

  static void _drawNetworkDetailsPanel(
    CanvasRenderingContext2D context,
    GameStateProto gs,
    String selfId,
    bool isCommander,
    bool connectedToSignaling,
    Map<String, ConnectionWrapper> allPeerConns,
    double canvasWidth,
    double topY,
  ) {
    final List<({String text, String color})> rows =
        <({String text, String color})>[];
    final String cmdId = gs.actingCommanderId;
    final String shortSelf =
        selfId.length > 10 ? '${selfId.substring(0, 8)}...' : selfId;
    final String shortCmd =
        cmdId.length > 10 ? '${cmdId.substring(0, 8)}...' : cmdId;
    rows.add((
      text: isCommander
          ? 'Role: Commander ($shortSelf)'
          : 'Role: Client ($shortSelf -> cmd ${cmdId.isEmpty ? "none" : shortCmd})',
      color: '#e8f1ff',
    ));
    rows.add((
      text: connectedToSignaling
          ? 'Signaling: Connected'
          : 'Signaling: Disconnected',
      color: connectedToSignaling ? '#5ee85e' : '#ff8c7a',
    ));

    if (allPeerConns.isEmpty) {
      rows.add((
        text: 'Connections: none',
        color: 'rgba(220, 232, 248, 0.75)',
      ));
    } else {
      rows.add((
        text: 'Connections (${allPeerConns.length}):',
        color: '#b8d6ff',
      ));
      for (final ConnectionWrapper c in allPeerConns.values) {
        String? name;
        for (final PlayerInfoProto p in gs.playerInfo) {
          if (p.connectionId == c.id && p.name.trim().isNotEmpty) {
            name = p.name.trim();
            break;
          }
        }
        final String peerLabel = name != null
            ? name
            : (c.id.length > 10 ? '${c.id.substring(0, 10)}...' : c.id);
        final String stateLabel = c.isClosedConnection()
            ? 'CLOSED'
            : (c.isValidGameConnection()
                ? 'IN-GAME'
                : (c.wasOpen() ? 'OPEN' : 'CONNECTING'));
        final String rttLabel = c.hasLatencySample
            ? '${c.expectedLatency().inMilliseconds}ms'
            : '--ms';
        final String cand =
            (c.localCandidateType.isNotEmpty || c.remoteCandidateType.isNotEmpty)
                ? ' ${c.localCandidateType}/${c.remoteCandidateType}'
                : '';
        final String rowColor = c.isClosedConnection()
            ? '#ff6b6b'
            : (c.isValidGameConnection()
                ? '#5ee85e'
                : (c.wasOpen() ? '#5ce6ff' : '#ffbe3b'));
        rows.add((
          text: '• $peerLabel: $stateLabel · $rttLabel · FR:${c.currentFrameRate()}$cand',
          color: rowColor,
        ));
      }
    }

    context.font = '600 12px Consolas, "Courier New", monospace';
    double maxTextW = 180.0;
    for (final row in rows) {
      final double w = measureTextWidth(context, row.text);
      if (w > maxTextW) {
        maxTextW = w;
      }
    }
    const double padX = 12.0;
    const double padY = 10.0;
    const double lineH = 18.0;
    final double panelW = min(canvasWidth - 16.0, maxTextW + padX * 2);
    final double panelH = rows.length * lineH + padY * 2;
    final double panelX = max(8.0, canvasWidth - panelW - 12.0);
    _lastDetailsRect = Rectangle<double>(panelX, topY, panelW, panelH);

    context.fillStyle = 'rgba(10, 18, 30, 0.92)'.toJS;
    context.beginPath();
    context.roundRect(panelX, topY, panelW, panelH, 10.0.toJS);
    context.fill();
    context.strokeStyle = 'rgba(120, 180, 255, 0.55)'.toJS;
    context.lineWidth = 1.4;
    context.stroke();

    context.textAlign = 'left';
    context.textBaseline = 'middle';
    for (int i = 0; i < rows.length; i++) {
      context.fillStyle = rows[i].color.toJS;
      context.fillText(
        rows[i].text,
        panelX + padX,
        topY + padY + i * lineH + lineH * 0.5,
      );
    }
  }

  /// Draws a compact crossed-over cloud icon indicating signaling is offline.
  static void _drawDisconnectedCloudIcon(
    CanvasRenderingContext2D context,
    double cx,
    double cy,
  ) {
    context.save();
    context.translate(cx, cy);

    // Compact cloud silhouette.
    context.fillStyle = 'rgba(205, 220, 240, 0.78)'.toJS;
    context.beginPath();
    context.arc(-3.5, 1.0, 3.2, 0.0, pi * 2.0);
    context.arc(0.0, -1.5, 4.0, 0.0, pi * 2.0);
    context.arc(3.8, 1.0, 3.0, 0.0, pi * 2.0);
    context.fillRect(-3.8, 0.5, 7.8, 3.7);
    context.fill();

    // Dark backing stroke for slash contrast, then crisp diagonal slash.
    context.lineCap = 'round';
    context.strokeStyle = 'rgba(14, 22, 36, 0.92)'.toJS;
    context.lineWidth = 3.2;
    context.beginPath();
    context.moveTo(-6.0, 5.2);
    context.lineTo(6.0, -5.2);
    context.stroke();

    context.strokeStyle = '#ff6b6b'.toJS;
    context.lineWidth = 1.6;
    context.beginPath();
    context.moveTo(-6.0, 5.2);
    context.lineTo(6.0, -5.2);
    context.stroke();

    context.restore();
  }
}