import 'dart:js_interop';

import 'package:clock/clock.dart';
import 'package:dart2d/bindings/annotations.dart';
import 'package:dart2d/net/state_updates.pb.dart';
import 'package:dart2d/util/util.dart';
import 'package:injectable/injectable.dart';
import 'package:web/web.dart';
import 'package:logging/logging.dart' show Logger;
import 'dart:math';
import 'package:dart2d/res/sounds.dart';

@Singleton(scope: 'world')
class MobileControls {
  static const int JUMP_BUTTON = 0;
  static const int FIRE_BUTTON = 1;
  static const int ROPE_BUTTON = 2;
  static const int WEAPON_SELECT_BUTTON = 3;
  static const int SOUND_BUTTON = 4;
  static const int SCORE_BUTTON = 5;
  static const int DEBUG_BUTTON = 6;
  static const int EMOJI_SEND_BUTTON = 7;
  static const int EMOJI_PICKER_BUTTON = 8;
  static const int LEAVE_BUTTON = 9;
  static const int ADD_PLAYERS_BUTTON = 10;

  final Logger log = new Logger('MobileControls');
  static const int BUTTON_SIZE = 50;
  static const int NO_BUTTON_TOUCH = -1;

  late bool _isTouchSupported;
  late KeyState _localKeyState;
  Bot _bot;
  Sounds sounds;
  late String _botNameIfEnabled;
  ConfigParams _configParams;
  late int width, height;
  late int _lastCanvasElementWidth;
  late int _lastCanvasElementHeight;
  late CanvasRenderingContext2D _canvas;
  late HtmlScreen _screen;
  List<Point<int>> _buttons = [];
  List<int> _buttonRadii = [];
  int _buttonRadius = BUTTON_SIZE;
  int _soundButtonRadius = 28;
  Map<int, int> _buttonToKey = {};
  Map<int, int> _touchIdToButtonDown = {};
  Map<int, int> _buttonIdToTouchId = {};
  Map<int, Point<int>> _touchStartPoints = {};
  Map<int, Point<int>> _touchPositions = {};
  Map<int, Point<int>> _touchDeltas = {};
  List<dynamic> _touchListeners = [];
  SelfPlayerInfoProvider _selfPlayerInfoProvider;
  DateTime _lastInput = new DateTime.now();
  String _selectedEmoji = REACTION_EMOJIS[0];
  bool _emojiWheelOpen = false;
  int? _emojiPickerTouchId;
  int? _emojiPickerDragHoveredIdx;
  bool _emojiPickerDragged = false;
  DateTime? _lastEmojiSentAt;
  DateTime? _lastChatSentAt;
  void Function(String emoji)? onSendEmoji;
  void Function(String text)? onSendChat;
  void Function()? onLeaveGame;
  void Function()? onAddPlayers;
  bool Function()? isWeaponSelectorOpen;
  HTMLDivElement? _chatBarOverlay;
  HTMLInputElement? _chatInput;
  bool? _lastChatBarVisible;
  String? _lastChatBarLeft;
  String? _lastChatBarTop;
  String? _lastChatBarWidth;
  HTMLButtonElement? _chatSendButton;

  String get selectedEmoji => _selectedEmoji;
  bool get emojiWheelOpen => _emojiWheelOpen;
  int? get emojiPickerDragHoveredIdx => _emojiPickerDragHoveredIdx;

  void _clearEmojiPickerDragState() {
    _emojiPickerTouchId = null;
    _emojiPickerDragHoveredIdx = null;
    _emojiPickerDragged = false;
  }

  void closeEmojiWheel() {
    _emojiWheelOpen = false;
    _clearEmojiPickerDragState();
  }

  /// Fraction in `[0.0, 1.0]` of the send cooldown remaining (`0.0` = ready).
  double emojiCooldownFraction() {
    final DateTime? last = _lastEmojiSentAt;
    if (last == null) {
      return 0.0;
    }
    final int elapsedMs = clock.now().difference(last).inMilliseconds;
    final int totalMs = EMOJI_SEND_COOLDOWN.inMilliseconds;
    if (elapsedMs >= totalMs) {
      return 0.0;
    }
    return ((totalMs - elapsedMs) / totalMs).clamp(0.0, 1.0);
  }

  bool _triggerSendEmoji() {
    if (emojiCooldownFraction() > 0.0) {
      return false;
    }
    _lastEmojiSentAt = clock.now();
    _emojiWheelOpen = false;
    onSendEmoji?.call(_selectedEmoji);
    return true;
  }

  bool submitChat(String text) {
    final String trimmed = text.trim();
    if (trimmed.isEmpty) {
      return false;
    }
    final DateTime? last = _lastChatSentAt;
    if (last != null && clock.now().difference(last) < CHAT_SEND_COOLDOWN) {
      return false;
    }
    _lastChatSentAt = clock.now();
    onSendChat?.call(trimmed);
    return true;
  }

  void _initChatBarOverlay() {
    try {
      final Element? overlay = document.querySelector('#chat-bar-overlay');
      final Element? input = document.querySelector('#chat-input');
      final Element? sendBtn = document.querySelector('#chat-send');
      if (overlay is! HTMLDivElement || input is! HTMLInputElement) {
        return;
      }
      _chatBarOverlay = overlay;
      _chatInput = input;
      if (sendBtn is HTMLButtonElement) {
        _chatSendButton = sendBtn;
      }
      void sendAndBlur() {
        final String text = _chatInput!.value;
        if (submitChat(text)) {
          _chatInput!.value = '';
        }
        _chatInput!.blur();
      }
      _chatInput!.onKeyDown.listen((KeyboardEvent e) {
        if (e.key == 'Enter') {
          e.preventDefault();
          e.stopPropagation();
          sendAndBlur();
        } else if (e.key == 'Escape') {
          e.preventDefault();
          e.stopPropagation();
          _chatInput!.blur();
        }
      });
      _chatSendButton?.onClick.listen((MouseEvent e) {
        e.preventDefault();
        sendAndBlur();
      });
      document.addEventListener(
          'keydown',
          ((KeyboardEvent e) {
            if (e.key != 'Enter' ||
                _botNameIfEnabled.isNotEmpty ||
                !_isInGame()) {
              return;
            }
            final Element? active = document.activeElement;
            if (active == _chatInput ||
                (active != null &&
                    (active.tagName.toUpperCase() == 'INPUT' ||
                        active.tagName.toUpperCase() == 'TEXTAREA'))) {
              return;
            }
            e.preventDefault();
            _chatInput!.focus();
          }).toJS);
    } catch (_) {
      // Headless / test environments may not define the HTML overlay elements.
    }
  }

  void _syncChatBarOverlay({required bool visible}) {
    final HTMLDivElement? overlay = _chatBarOverlay;
    if (overlay == null) {
      return;
    }
    if (!visible ||
        (isWeaponSelectorOpen?.call() ?? false) ||
        _buttons.length <= EMOJI_PICKER_BUTTON ||
        width <= 0 ||
        height <= 0) {
      if (_lastChatBarVisible != false) {
        overlay.style.display = 'none';
        _lastChatBarVisible = false;
        if (!visible) {
          _chatInput?.blur();
        }
      }
      return;
    }
    try {
      final DOMRect rect = _canvas.canvas.getBoundingClientRect();
      if (rect.width <= 0 || rect.height <= 0) {
        if (_lastChatBarVisible != false) {
          overlay.style.display = 'none';
          _lastChatBarVisible = false;
        }
        return;
      }
      final double scaleX = rect.width / width;
      final double scaleY = rect.height / height;
      final Point<int> pickBtn = _buttons[EMOJI_PICKER_BUTTON];
      final int pickR = _buttonRadii[EMOJI_PICKER_BUTTON];
      final double leftCanvas = (pickBtn.x + pickR + 10).toDouble();
      final double maxRightCanvas = _isTouchSupported
          ? (_buttons[WEAPON_SELECT_BUTTON].x -
                  _buttonRadii[WEAPON_SELECT_BUTTON] -
                  12)
              .toDouble()
          : min(leftCanvas + 250.0, width - 16.0);
      final double availPx = (maxRightCanvas - leftCanvas) * scaleX;
      if (availPx < 96.0) {
        if (_lastChatBarVisible != false) {
          overlay.style.display = 'none';
          _lastChatBarVisible = false;
        }
        return;
      }
      final double barWidthPx = min(250.0, availPx);
      final String leftCss =
          '${(rect.left + leftCanvas * scaleX).toStringAsFixed(1)}px';
      final String topCss =
          '${(rect.top + pickBtn.y * scaleY).toStringAsFixed(1)}px';
      final String widthCss = '${barWidthPx.toStringAsFixed(1)}px';
      if (_lastChatBarVisible != true) {
        overlay.style.display = 'flex';
        _lastChatBarVisible = true;
      }
      if (_lastChatBarLeft != leftCss) {
        overlay.style.left = leftCss;
        _lastChatBarLeft = leftCss;
      }
      if (_lastChatBarTop != topCss) {
        overlay.style.top = topCss;
        _lastChatBarTop = topCss;
      }
      if (_lastChatBarWidth != widthCss) {
        overlay.style.width = widthCss;
        _lastChatBarWidth = widthCss;
      }
    } catch (_) {
      // Ignore layout errors in headless environments.
    }
  }

  MobileControls(
      this._selfPlayerInfoProvider,
      this._configParams,
      this._bot,
      this.sounds,
      HtmlScreen screen,
      KeyState localKeyState,
      @Named(TOUCH_SUPPORTED) bool touchSupported,
      WorldCanvas canvasElement) {
    this._isTouchSupported = touchSupported;
    this._localKeyState = localKeyState;
    var canvasHack = canvasElement;
    this._canvas = canvasHack.context2D;
    this._screen = screen;
    this.width = canvasHack.width;
    this.height = canvasHack.height;
    this._lastCanvasElementWidth = canvasHack.width;
    this._lastCanvasElementHeight = canvasHack.height;
    this._botNameIfEnabled = _configParams.getString(ConfigParam.BOT_ENABLED);

    _buttonToKey[JUMP_BUTTON] = KeyCodeDart.W;
    _buttonToKey[FIRE_BUTTON] = KeyCodeDart.F;
    _buttonToKey[ROPE_BUTTON] = KeyCodeDart.S;
    _buttonToKey[WEAPON_SELECT_BUTTON] = KeyCodeDart.E;
    _buttonToKey[SCORE_BUTTON] = KeyCodeDart.SHIFT;

    _layoutButtons();
    _initChatBarOverlay();
  }

  bool get isTouchSupported => _isTouchSupported;

  void setTouchSupported(bool supported) {
    _isTouchSupported = supported;
  }

  int get buttonRadius => _buttonRadius;

  int buttonRadiusFor(int index) {
    if (index >= 0 && index < _buttonRadii.length) {
      return _buttonRadii[index];
    }
    return _buttonRadius;
  }

  void updateCanvasSize(int newWidth, int newHeight) {
    if (newWidth <= 0 || newHeight <= 0) {
      return;
    }
    if (newWidth != width || newHeight != height) {
      width = newWidth;
      height = newHeight;
      _layoutButtons();
    }
  }

  void _layoutButtons() {
    final int shortSide = min(width, height);
    _buttonRadius = (shortSide * 0.095).round().clamp(30, 48);
    final int fireRadius = (_buttonRadius * 1.06).round().clamp(32, 50);
    _soundButtonRadius = (_buttonRadius * 0.68).round().clamp(22, 32);

    final int edgeMargin = max(14, (_buttonRadius * 0.38).round());
    final int gridStep = (_buttonRadius * 2.34).round();

    final int rightColX = max(fireRadius + edgeMargin,
        width - edgeMargin - fireRadius);
    final int leftColX = max(_buttonRadius + edgeMargin, rightColX - gridStep);
    final int bottomRowY = max(fireRadius + edgeMargin,
        height - edgeMargin - fireRadius);
    final int topRowY = max(_buttonRadius + edgeMargin, bottomRowY - gridStep);

    // Clean, aligned 2x2 bottom-right thumb grid:
    //   [ROPE]    [JUMP]
    //   [WEAPON]  [FIRE]
    final Point<int> ropePos = Point<int>(leftColX, topRowY);
    final Point<int> jumpPos = Point<int>(rightColX, topRowY);
    final Point<int> weaponPos = Point<int>(leftColX, bottomRowY);
    final Point<int> firePos = Point<int>(rightColX, bottomRowY);

    // Top-center trio: [SOUND]  [SCORE]  [ADD PLAYERS], with SCORE centered horizontally.
    final int soundY = (edgeMargin + _soundButtonRadius)
        .clamp(_soundButtonRadius + 6, height ~/ 2);
    final int trioStep = _soundButtonRadius * 2 + 12;
    final Point<int> scorePos = Point<int>(width ~/ 2, soundY);
    final Point<int> soundPos = Point<int>(width ~/ 2 - trioStep, soundY);
    final Point<int> addPlayersPos = Point<int>(width ~/ 2 + trioStep, soundY);

    // Center-left debug (F2) toggle button (compact so it stays clear of the left-thumb zone).
    final int debugRadius = (_soundButtonRadius * 0.70).round().clamp(14, 18);
    const int debugMargin = 8;
    final Point<int> debugPos = Point<int>(
      debugMargin + debugRadius,
      height ~/ 2,
    );

    // Bottom-left emoji send & picker buttons, ~20% smaller than action buttons.
    final int emojiRadius = (_buttonRadius * 0.80).round();
    final int emojiGridStep = (gridStep * 0.80).round();
    final int emojiY = bottomRowY;
    final int emojiSendX = edgeMargin + emojiRadius;
    final int emojiPickerX = emojiSendX + emojiGridStep;
    final Point<int> emojiSendPos = Point<int>(emojiSendX, emojiY);
    final Point<int> emojiPickerPos = Point<int>(emojiPickerX, emojiY);

    // Top-left leave game button, same size as the sound button.
    final Point<int> leavePos =
        Point<int>(edgeMargin + _soundButtonRadius, soundY);

    _buttons = <Point<int>>[
      jumpPos,
      firePos,
      ropePos,
      weaponPos,
      soundPos,
      scorePos,
      debugPos,
      emojiSendPos,
      emojiPickerPos,
      leavePos,
      addPlayersPos,
    ];
    _buttonRadii = <int>[
      _buttonRadius,
      fireRadius,
      _buttonRadius,
      _buttonRadius,
      _soundButtonRadius,
      _soundButtonRadius,
      debugRadius,
      emojiRadius,
      emojiRadius,
      _soundButtonRadius,
      _soundButtonRadius,
    ];
  }

  bool hasButton(int index) => index >= 0 && index < _buttons.length;

  Point<int> buttonLocation(int index) {
    return _buttons[index];
  }

  bool _isGameplayControlsActive() {
    if (!_isTouchSupported || _botNameIfEnabled.isNotEmpty) {
      return false;
    }
    try {
      final PlayerInfoProto? selfInfo = _selfPlayerInfoProvider.getSelfInfo();
      if (selfInfo == null || !selfInfo.inGame) {
        return false;
      }
    } catch (_) {
      return false;
    }
    // Never disable controls based on `screen.orientation`: phones with iOS/Android
    // Portrait Orientation Lock report `portrait-primary` even when held sideways!
    return true;
  }

  int _hitTestButton(int x, int y) {
    // Allow a small 10% touch halo while prioritizing the closest button center.
    int bestIndex = -1;
    double bestDistSq = double.infinity;
    for (int i = 0; i < _buttons.length; i++) {
      final Point<int> btn = _buttons[i];
      final double hitR = _buttonRadii[i] * 1.10;
      final double dx = (x - btn.x).toDouble();
      final double dy = (y - btn.y).toDouble();
      final double distSq = dx * dx + dy * dy;
      if (distSq <= hitR * hitR && distSq < bestDistSq) {
        bestDistSq = distSq;
        bestIndex = i;
      }
    }
    return bestIndex;
  }

  bool isButtonTouch(int x, int y) {
    return _hitTestButton(x, y) != -1;
  }

  bool isActionButtonTouch(int x, int y) {
    final int hit = _hitTestButton(x, y);
    return hit == FIRE_BUTTON || hit == JUMP_BUTTON || hit == ROPE_BUTTON;
  }

  bool _isInGame() {
    if (_botNameIfEnabled.isNotEmpty) {
      return false;
    }
    try {
      final PlayerInfoProto? selfInfo = _selfPlayerInfoProvider.getSelfInfo();
      return selfInfo != null && selfInfo.inGame;
    } catch (_) {
      return false;
    }
  }

  bool isSoundButtonHit(int x, int y) {
    if (!_isInGame() || SOUND_BUTTON >= _buttons.length) {
      return false;
    }
    final Point<int> btn = _buttons[SOUND_BUTTON];
    final double hitR = _buttonRadii[SOUND_BUTTON] * 1.15;
    final double dx = (x - btn.x).toDouble();
    final double dy = (y - btn.y).toDouble();
    return dx * dx + dy * dy <= hitR * hitR;
  }

  /// Toggles mute or handles emoji button/wheel clicks on desktop.
  bool handleSoundButtonClick(int x, int y) {
    if (!_isInGame()) {
      return false;
    }
    if (_emojiWheelOpen) {
      final int? picked = _hitTestEmojiWheel(x, y);
      if (picked != null) {
        _selectedEmoji = REACTION_EMOJIS[picked];
        _emojiWheelOpen = false;
        return true;
      }
    }
    if (isSoundButtonHit(x, y)) {
      sounds.soundEnabled = !sounds.soundEnabled;
      log.info("Sound enabled ${sounds.soundEnabled}");
      return true;
    }
    if (_isButtonHit(SCORE_BUTTON, x, y)) {
      if (_localKeyState.keyIsDown(KeyCodeDart.SHIFT)) {
        _localKeyState.onKeyUp(KeyCodeDart.SHIFT);
      } else {
        _localKeyState.onKeyDown(KeyCodeDart.SHIFT);
      }
      return true;
    }
    if (_isButtonHit(EMOJI_SEND_BUTTON, x, y)) {
      _triggerSendEmoji();
      return true;
    }
    if (_isButtonHit(EMOJI_PICKER_BUTTON, x, y)) {
      _emojiWheelOpen = !_emojiWheelOpen;
      return true;
    }
    if (_isButtonHit(LEAVE_BUTTON, x, y)) {
      onLeaveGame?.call();
      return true;
    }
    if (_isButtonHit(ADD_PLAYERS_BUTTON, x, y)) {
      onAddPlayers?.call();
      return true;
    }
    return false;
  }

  bool _isButtonHit(int index, int x, int y) {
    if (index < 0 || index >= _buttons.length) {
      return false;
    }
    final Point<int> btn = _buttons[index];
    final double hitR = _buttonRadii[index] * 1.15;
    final double dx = (x - btn.x).toDouble();
    final double dy = (y - btn.y).toDouble();
    return dx * dx + dy * dy <= hitR * hitR;
  }

  draw(double duration) {
    if (_botNameIfEnabled.isNotEmpty) {
      _bot.tick(duration);
      return;
    }
    final HTMLCanvasElement c = _canvas.canvas;
    if (c.width > 0 &&
        c.height > 0 &&
        (c.width != _lastCanvasElementWidth ||
            c.height != _lastCanvasElementHeight)) {
      _lastCanvasElementWidth = c.width;
      _lastCanvasElementHeight = c.height;
      updateCanvasSize(c.width, c.height);
    }

    PlayerInfoProto? selfInfo = _selfPlayerInfoProvider.getSelfInfo();
    if (selfInfo == null || !selfInfo.inGame) {
      _syncChatBarOverlay(visible: false);
      if (_touchIdToButtonDown.isNotEmpty) {
        releaseAllTouches();
      }
      return;
    }
    _syncChatBarOverlay(visible: true);

    if (!_isTouchSupported) {
      _canvas.save();
      _drawLeaveButton();
      _drawSoundButton();
      _drawScoreButton();
      _drawAddPlayersButton();
      _drawEmojiButtons();
      if (_emojiWheelOpen) {
        _drawEmojiWheel();
      }
      _canvas.restore();
      return;
    }

    _canvas.save();

    // 1. Draw left-thumb virtual joystick feedback when actively moving/aiming.
    _drawActiveJoystickFeedback();

    // 2. Draw action buttons & weapon button frame.
    _drawCartoonActionButton(
      index: JUMP_BUTTON,
      label: "JUMP",
      accentHex: "#4cd964",
      fillRgb: "36, 78, 56",
    );
    _drawCartoonActionButton(
      index: FIRE_BUTTON,
      label: "FIRE",
      accentHex: "#ff6b4a",
      fillRgb: "92, 34, 34",
    );
    _drawCartoonActionButton(
      index: ROPE_BUTTON,
      label: "ROPE",
      accentHex: "#5ce6ff",
      fillRgb: "30, 62, 88",
    );
    _drawWeaponButtonBackdrop();
    _drawLeaveButton();
    _drawSoundButton();
    _drawScoreButton();
    _drawAddPlayersButton();
    if (_configParams.getBool(ConfigParam.SANDBOX)) {
      _drawDebugButton();
    }
    _drawEmojiButtons();
    if (_emojiWheelOpen) {
      _drawEmojiWheel();
    }

    _canvas.restore();
  }

  void _drawActiveJoystickFeedback() {
    final int? moveTouchId = _buttonIdToTouchId[NO_BUTTON_TOUCH];
    if (moveTouchId == null) {
      return;
    }
    final Point<int>? origin = _touchStartPoints[moveTouchId];
    if (origin == null) {
      return;
    }
    final Point<int> current = _touchPositions[moveTouchId] ?? origin;
    final double baseR = _buttonRadius * 1.15;
    final double knobR = _buttonRadius * 0.48;
    double dx = (current.x - origin.x).toDouble();
    double dy = (current.y - origin.y).toDouble();
    final double dist = sqrt(dx * dx + dy * dy);
    if (dist > baseR && dist > 0) {
      dx = dx / dist * baseR;
      dy = dy / dist * baseR;
    }

    _canvas.save();
    _canvas.fillStyle = "rgba(16, 26, 44, 0.28)".toJS;
    _canvas.strokeStyle = "rgba(255, 255, 255, 0.48)".toJS;
    _canvas.lineWidth = 2.5;
    _canvas.beginPath();
    _canvas.arc(origin.x, origin.y, baseR, 0, pi * 2);
    _canvas.fill();
    _canvas.stroke();

    _canvas.fillStyle = "rgba(255, 232, 110, 0.68)".toJS;
    _canvas.strokeStyle = "rgba(18, 28, 44, 0.85)".toJS;
    _canvas.lineWidth = 2.5;
    _canvas.beginPath();
    _canvas.arc(origin.x + dx, origin.y + dy, knobR, 0, pi * 2);
    _canvas.fill();
    _canvas.stroke();
    _canvas.restore();
  }

  void _drawCartoonActionButton({
    required int index,
    required String label,
    required String accentHex,
    required String fillRgb,
  }) {
    final Point<int> btn = _buttons[index];
    final bool pressed = buttonIsDown(index);
    final double r = _buttonRadii[index] * (pressed ? 0.93 : 1.0);

    _canvas.save();
    // Subtle drop shadow.
    _canvas.fillStyle = "rgba(8, 14, 24, 0.40)".toJS;
    _canvas.beginPath();
    _canvas.arc(btn.x + 2, btn.y + 3, r, 0, pi * 2);
    _canvas.fill();

    // Translucent tinted button body.
    _canvas.fillStyle =
        "rgba($fillRgb, ${pressed ? '0.82' : '0.58'})".toJS;
    _canvas.beginPath();
    _canvas.arc(btn.x, btn.y, r, 0, pi * 2);
    _canvas.fill();

    // Crisp dark outer ring + bright inner rim.
    _canvas.strokeStyle = "rgba(14, 20, 30, 0.85)".toJS;
    _canvas.lineWidth = 3.2;
    _canvas.stroke();

    _canvas.strokeStyle = (pressed ? "#ffe97a" : accentHex).toJS;
    _canvas.lineWidth = pressed ? 3.0 : 2.2;
    _canvas.beginPath();
    _canvas.arc(btn.x, btn.y, max(4.0, r - 2.5), 0, pi * 2);
    _canvas.stroke();

    // Bold readable label centered inside button.
    final int fontPx = (r * 0.36).round().clamp(11, 17);
    _canvas.font = '900 ${fontPx}px "Trebuchet MS", Arial, sans-serif';
    _canvas.textAlign = "center";
    _canvas.textBaseline = "middle";
    _canvas.lineJoin = "round";
    _canvas.strokeStyle = "#101824".toJS;
    _canvas.lineWidth = 3.2;
    _canvas.strokeText(label, btn.x, btn.y + 0.5);
    _canvas.fillStyle = (pressed ? "#ffe97a" : "#ffffff").toJS;
    _canvas.fillText(label, btn.x, btn.y + 0.5);
    _canvas.restore();
  }

  void _drawWeaponButtonBackdrop() {
    final Point<int> btn = _buttons[WEAPON_SELECT_BUTTON];
    final bool pressed = buttonIsDown(WEAPON_SELECT_BUTTON);
    final double r = _buttonRadii[WEAPON_SELECT_BUTTON].toDouble();

    _canvas.save();
    _canvas.fillStyle =
        "rgba(20, 30, 48, ${pressed ? '0.72' : '0.46'})".toJS;
    _canvas.beginPath();
    _canvas.arc(btn.x, btn.y, r, 0, pi * 2);
    _canvas.fill();

    _canvas.strokeStyle = (pressed ? "#ffe97a" : "rgba(255, 255, 255, 0.55)").toJS;
    _canvas.lineWidth = 2.2;
    _canvas.stroke();
    _canvas.restore();
  }

  void _drawSoundButton() {
    final Point<int> btn = _buttons[SOUND_BUTTON];
    final double r = _buttonRadii[SOUND_BUTTON].toDouble();

    _canvas.save();
    _canvas.fillStyle = "rgba(18, 26, 40, 0.56)".toJS;
    _canvas.beginPath();
    _canvas.arc(btn.x, btn.y, r, 0, pi * 2);
    _canvas.fill();
    _canvas.strokeStyle = "rgba(255, 255, 255, 0.45)".toJS;
    _canvas.lineWidth = 1.8;
    _canvas.stroke();

    final int fontPx = (r * 0.82).round().clamp(16, 24);
    _canvas.font = '${fontPx}px Arial, sans-serif';
    _canvas.textAlign = "center";
    _canvas.textBaseline = "middle";
    final String sound = sounds.soundEnabled ? "🔊" : "🔇";
    _canvas.fillStyle = "#ffffff".toJS;
    _canvas.fillText(sound, btn.x, btn.y + 1);
    _canvas.restore();
  }

  void _drawScoreButton() {
    final Point<int> btn = _buttons[SCORE_BUTTON];
    final bool pressed =
        buttonIsDown(SCORE_BUTTON) || _localKeyState.keyIsDown(KeyCodeDart.SHIFT);
    final double r = _buttonRadii[SCORE_BUTTON].toDouble();

    _canvas.save();
    _canvas.fillStyle =
        "rgba(18, 26, 40, ${pressed ? '0.82' : '0.56'})".toJS;
    _canvas.beginPath();
    _canvas.arc(btn.x, btn.y, r, 0, pi * 2);
    _canvas.fill();
    _canvas.strokeStyle =
        (pressed ? "#ffe97a" : "rgba(255, 255, 255, 0.45)").toJS;
    _canvas.lineWidth = pressed ? 2.4 : 1.8;
    _canvas.stroke();

    final int fontPx = (r * 0.76).round().clamp(14, 22);
    _canvas.font = '${fontPx}px Arial, sans-serif';
    _canvas.textAlign = "center";
    _canvas.textBaseline = "middle";
    _canvas.fillStyle = (pressed ? "#ffe97a" : "#ffffff").toJS;
    _canvas.fillText("🏆", btn.x, btn.y + 1);
    _canvas.restore();
  }

  void _drawAddPlayersButton() {
    final Point<int> btn = _buttons[ADD_PLAYERS_BUTTON];
    final double r = _buttonRadii[ADD_PLAYERS_BUTTON].toDouble();

    _canvas.save();
    _canvas.fillStyle = "rgba(18, 26, 40, 0.56)".toJS;
    _canvas.beginPath();
    _canvas.arc(btn.x, btn.y, r, 0, pi * 2);
    _canvas.fill();
    _canvas.strokeStyle = "rgba(255, 255, 255, 0.45)".toJS;
    _canvas.lineWidth = 1.8;
    _canvas.stroke();

    // Person silhouette + plus sign.
    final double cx = btn.x.toDouble();
    final double cy = btn.y.toDouble();
    final double s = r * 0.42;
    _canvas.fillStyle = "#ffffff".toJS;
    _canvas.strokeStyle = "#ffffff".toJS;
    _canvas.lineWidth = max(1.8, r * 0.095);
    _canvas.lineCap = "round";

    // Head.
    _canvas.beginPath();
    _canvas.arc(cx - s * 0.25, cy - s * 0.42, s * 0.36, 0, pi * 2);
    _canvas.fill();

    // Shoulders arc.
    _canvas.beginPath();
    _canvas.arc(cx - s * 0.25, cy + s * 0.78, s * 0.68, pi * 1.15, pi * 1.85);
    _canvas.stroke();

    // Plus sign on the right.
    final double px = cx + s * 0.68;
    final double py = cy - s * 0.05;
    final double arm = s * 0.36;
    _canvas.beginPath();
    _canvas.moveTo(px - arm, py);
    _canvas.lineTo(px + arm, py);
    _canvas.moveTo(px, py - arm);
    _canvas.lineTo(px, py + arm);
    _canvas.stroke();
    _canvas.restore();
  }

  void _drawLeaveButton() {
    final Point<int> btn = _buttons[LEAVE_BUTTON];
    final double r = _buttonRadii[LEAVE_BUTTON].toDouble();

    _canvas.save();
    _canvas.fillStyle = "rgba(18, 26, 40, 0.56)".toJS;
    _canvas.beginPath();
    _canvas.arc(btn.x, btn.y, r, 0, pi * 2);
    _canvas.fill();
    _canvas.strokeStyle = "rgba(255, 255, 255, 0.45)".toJS;
    _canvas.lineWidth = 1.8;
    _canvas.stroke();

    // Exit door with right-pointing arrow icon.
    final double cx = btn.x.toDouble();
    final double cy = btn.y.toDouble();
    final double s = r * 0.44;
    _canvas.strokeStyle = "#ffffff".toJS;
    _canvas.lineWidth = max(1.8, r * 0.10);
    _canvas.lineCap = "round";
    _canvas.lineJoin = "round";

    // Open doorframe on the left.
    _canvas.beginPath();
    _canvas.moveTo(cx + s * 0.15, cy - s * 0.95);
    _canvas.lineTo(cx - s * 0.85, cy - s * 0.95);
    _canvas.lineTo(cx - s * 0.85, cy + s * 0.95);
    _canvas.lineTo(cx + s * 0.15, cy + s * 0.95);
    _canvas.stroke();

    // Arrow pointing out to the right.
    _canvas.beginPath();
    _canvas.moveTo(cx - s * 0.25, cy);
    _canvas.lineTo(cx + s * 0.95, cy);
    _canvas.moveTo(cx + s * 0.45, cy - s * 0.48);
    _canvas.lineTo(cx + s * 0.95, cy);
    _canvas.lineTo(cx + s * 0.45, cy + s * 0.48);
    _canvas.stroke();

    _canvas.restore();
  }

  void _drawDebugButton() {
    final Point<int> btn = _buttons[DEBUG_BUTTON];
    final bool active = _localKeyState.debug;
    final double r = _buttonRadii[DEBUG_BUTTON].toDouble();

    _canvas.save();
    _canvas.fillStyle =
        "rgba(18, 26, 40, ${active ? '0.82' : '0.46'})".toJS;
    _canvas.beginPath();
    _canvas.arc(btn.x, btn.y, r, 0, pi * 2);
    _canvas.fill();
    _canvas.strokeStyle =
        (active ? "#ffe97a" : "rgba(255, 255, 255, 0.38)").toJS;
    _canvas.lineWidth = active ? 2.2 : 1.6;
    _canvas.stroke();

    final int fontPx = (r * 0.56).round().clamp(10, 14);
    _canvas.font = 'bold ${fontPx}px "Trebuchet MS", Arial, sans-serif';
    _canvas.textAlign = "center";
    _canvas.textBaseline = "middle";
    _canvas.fillStyle =
        (active ? "#ffe97a" : "rgba(255, 255, 255, 0.80)").toJS;
    _canvas.fillText("F2", btn.x, btn.y + 0.5);
    _canvas.restore();
  }

  static const int _EMOJI_GRID_COLS = 4;
  static const double _EMOJI_CELL_SIZE = 35.0;
  static const double _EMOJI_CELL_GAP = 5.0;

  ({double left, double top, double w, double h}) _emojiGridBounds() {
    final Point<int> picker = _buttons[EMOJI_PICKER_BUTTON];
    final double pickerR = _buttonRadii[EMOJI_PICKER_BUTTON].toDouble();
    final int cols = _EMOJI_GRID_COLS;
    final int rows = (REACTION_EMOJIS.length / cols).ceil();
    const double pad = 8.0;
    final double w =
        pad * 2 + cols * _EMOJI_CELL_SIZE + (cols - 1) * _EMOJI_CELL_GAP;
    final double h =
        pad * 2 + rows * _EMOJI_CELL_SIZE + (rows - 1) * _EMOJI_CELL_GAP;
    final double left = (picker.x - w * 0.5).clamp(8.0, max(8.0, width - w - 8.0));
    final double top =
        (picker.y - pickerR - 10.0 - h).clamp(8.0, max(8.0, height - h - 8.0));
    return (left: left, top: top, w: w, h: h);
  }

  List<Point<double>> _emojiWheelItemCenters() {
    final bounds = _emojiGridBounds();
    const double pad = 8.0;
    const double step = _EMOJI_CELL_SIZE + _EMOJI_CELL_GAP;
    return List<Point<double>>.generate(REACTION_EMOJIS.length, (int i) {
      final int col = i % _EMOJI_GRID_COLS;
      final int row = i ~/ _EMOJI_GRID_COLS;
      return Point<double>(
        bounds.left + pad + _EMOJI_CELL_SIZE * 0.5 + col * step,
        bounds.top + pad + _EMOJI_CELL_SIZE * 0.5 + row * step,
      );
    });
  }

  int? _hitTestEmojiWheel(int x, int y) {
    final List<Point<double>> centers = _emojiWheelItemCenters();
    const double halfHit = _EMOJI_CELL_SIZE * 0.55;
    for (int i = 0; i < centers.length; i++) {
      if ((x - centers[i].x).abs() <= halfHit &&
          (y - centers[i].y).abs() <= halfHit) {
        return i;
      }
    }
    return null;
  }

  Point<int> emojiWheelItemPosition(int index) {
    final Point<double> c = _emojiWheelItemCenters()[index];
    return Point<int>(c.x.round(), c.y.round());
  }

  void _drawEmojiButtons() {
    // 1. Send emoji button.
    final Point<int> sendBtn = _buttons[EMOJI_SEND_BUTTON];
    final double sendR = _buttonRadii[EMOJI_SEND_BUTTON].toDouble();
    final double cooldown = emojiCooldownFraction();
    final bool cooling = cooldown > 0.0;

    _canvas.save();
    _canvas.fillStyle =
        "rgba(18, 26, 40, ${cooling ? '0.40' : '0.68'})".toJS;
    _canvas.beginPath();
    _canvas.arc(sendBtn.x, sendBtn.y, sendR, 0, pi * 2);
    _canvas.fill();
    _canvas.strokeStyle =
        (cooling ? "rgba(255, 255, 255, 0.25)" : "#ffe97a").toJS;
    _canvas.lineWidth = 1.8;
    _canvas.stroke();

    if (cooling) {
      _canvas.beginPath();
      _canvas.arc(sendBtn.x, sendBtn.y, sendR - 2.0, -pi / 2,
          -pi / 2 + pi * 2 * cooldown);
      _canvas.strokeStyle = "#5ce6ff".toJS;
      _canvas.lineWidth = 2.4;
      _canvas.stroke();
    }

    final int sendFontPx = (sendR * 0.90).round().clamp(19, 30);
    _canvas.font = '${sendFontPx}px Arial, sans-serif';
    _canvas.textAlign = "center";
    _canvas.textBaseline = "middle";
    _canvas.globalAlpha = cooling ? 0.55 : 1.0;
    _canvas.fillStyle = "#ffffff".toJS;
    final String cornerEmoji =
        (_emojiWheelOpen && _emojiPickerDragHoveredIdx != null)
            ? REACTION_EMOJIS[_emojiPickerDragHoveredIdx!]
            : _selectedEmoji;
    _canvas.fillText(cornerEmoji, sendBtn.x, sendBtn.y + 2);
    _canvas.restore();

    // 2. Emoji picker toggle button.
    final Point<int> pickBtn = _buttons[EMOJI_PICKER_BUTTON];
    final double pickR = _buttonRadii[EMOJI_PICKER_BUTTON].toDouble();

    _canvas.save();
    _canvas.fillStyle =
        "rgba(18, 26, 40, ${_emojiWheelOpen ? '0.88' : '0.58'})".toJS;
    _canvas.beginPath();
    _canvas.arc(pickBtn.x, pickBtn.y, pickR, 0, pi * 2);
    _canvas.fill();
    _canvas.strokeStyle =
        (_emojiWheelOpen ? "#ffe97a" : "rgba(255, 255, 255, 0.45)").toJS;
    _canvas.lineWidth = _emojiWheelOpen ? 2.6 : 1.8;
    _canvas.stroke();

    final int pickFontPx = (pickR * 0.85).round().clamp(18, 27);
    _canvas.font = 'bold ${pickFontPx}px Arial, sans-serif';
    _canvas.textAlign = "center";
    _canvas.textBaseline = "middle";
    _canvas.fillStyle = (_emojiWheelOpen ? "#ffe97a" : "#ffffff").toJS;
    _canvas.fillText("+", pickBtn.x, pickBtn.y + 0.5);
    _canvas.restore();
  }

  void _drawEmojiWheel() {
    final bounds = _emojiGridBounds();
    final List<Point<double>> centers = _emojiWheelItemCenters();
    const double halfCell = _EMOJI_CELL_SIZE * 0.5;
    _canvas.save();

    // Backdrop grid panel.
    _canvas.fillStyle = "rgba(14, 20, 32, 0.90)".toJS;
    _canvas.strokeStyle = "rgba(255, 233, 122, 0.55)".toJS;
    _canvas.lineWidth = 2.0;
    _canvas.beginPath();
    _canvas.roundRect(bounds.left, bounds.top, bounds.w, bounds.h, 12.0.toJS);
    _canvas.fill();
    _canvas.stroke();

    for (int i = 0; i < centers.length; i++) {
      final Point<double> c = centers[i];
      final bool isHovered = _emojiPickerDragHoveredIdx == i;
      final bool isSelected = REACTION_EMOJIS[i] == _selectedEmoji;
      final bool isHighlighted = isHovered || isSelected;
      _canvas.fillStyle =
          "rgba(28, 38, 56, ${isHighlighted ? '0.96' : '0.78'})".toJS;
      _canvas.beginPath();
      _canvas.roundRect(c.x - halfCell, c.y - halfCell, _EMOJI_CELL_SIZE,
          _EMOJI_CELL_SIZE, 8.0.toJS);
      _canvas.fill();
      if (isHighlighted) {
        _canvas.strokeStyle = (isHovered ? "#ffffff" : "#ffe97a").toJS;
        _canvas.lineWidth = isHovered ? 2.8 : 2.2;
        _canvas.stroke();
      }

      _canvas.font = '21px Arial, sans-serif';
      _canvas.textAlign = "center";
      _canvas.textBaseline = "middle";
      _canvas.fillStyle = "#ffffff".toJS;
      _canvas.fillText(REACTION_EMOJIS[i], c.x, c.y + 1);
    }
    _canvas.restore();
  }

  listenForTouch(dynamic d) {
    _touchListeners.add(d);
  }

  bool isPortrait() {
    final dynamic orientation = _screen.orientation;
    if (orientation != null) {
      final String type = orientation.type as String;
      return type.contains("portrait");
    }
    return height > width;
  }

  void touchDown(int id, int x, int y) {
    // Receiving any real touch event proves touch is supported on this browser!
    _isTouchSupported = true;
    _lastInput = new DateTime.now();
    // Clear any stale state from a previous touch with the same identifier.
    _touchDeltas.remove(id);
    _touchStartPoints[id] = new Point(x, y);
    _touchPositions[id] = new Point(x, y);

    final bool gameplayActive = _isGameplayControlsActive();
    if (gameplayActive && _emojiWheelOpen) {
      final int? pickedEmojiIdx = _hitTestEmojiWheel(x, y);
      if (pickedEmojiIdx != null) {
        _selectedEmoji = REACTION_EMOJIS[pickedEmojiIdx];
        closeEmojiWheel();
        return;
      }
    }
    final int hitButton = gameplayActive ? _hitTestButton(x, y) : -1;

    for (dynamic d in _touchListeners) {
      d(x, y);
    }

    if (!gameplayActive) {
      return;
    }

    if (hitButton != -1) {
      if (hitButton == FIRE_BUTTON ||
          hitButton == JUMP_BUTTON ||
          hitButton == ROPE_BUTTON) {
        closeEmojiWheel();
      }
      if (_buttonToKey.containsKey(hitButton)) {
        // Release previous touch on this button if another finger took it over.
        final int? prevTouch = _buttonIdToTouchId[hitButton];
        if (prevTouch != null && prevTouch != id) {
          _touchIdToButtonDown.remove(prevTouch);
        }
        _buttonIdToTouchId[hitButton] = id;
        _touchIdToButtonDown[id] = hitButton;
        _localKeyState.onKeyDown(_buttonToKey[hitButton]!);
      } else if (hitButton == SOUND_BUTTON) {
        sounds.soundEnabled = !sounds.soundEnabled;
        log.info("Sound enabled ${sounds.soundEnabled}");
      } else if (hitButton == DEBUG_BUTTON &&
          _configParams.getBool(ConfigParam.SANDBOX)) {
        _localKeyState.debug = !_localKeyState.debug;
      } else if (hitButton == EMOJI_SEND_BUTTON) {
        _triggerSendEmoji();
      } else if (hitButton == EMOJI_PICKER_BUTTON) {
        if (_emojiWheelOpen) {
          closeEmojiWheel();
        } else {
          _emojiWheelOpen = true;
          _emojiPickerTouchId = id;
          _emojiPickerDragHoveredIdx = null;
          _emojiPickerDragged = false;
        }
      } else if (hitButton == LEAVE_BUTTON) {
        onLeaveGame?.call();
      } else if (hitButton == ADD_PLAYERS_BUTTON) {
        onAddPlayers?.call();
      }
    } else {
      _touchIdToButtonDown[id] = NO_BUTTON_TOUCH;
      // Do not hijack an already-held movement/aim thumb with a second stray tap.
      if (!_buttonIdToTouchId.containsKey(NO_BUTTON_TOUCH)) {
        _buttonIdToTouchId[NO_BUTTON_TOUCH] = id;
      }
    }
  }

  void touchUp(int id) {
    if (_emojiPickerTouchId == id) {
      if (_emojiWheelOpen) {
        final int? hoveredIdx = _emojiPickerDragHoveredIdx;
        if (hoveredIdx != null) {
          _selectedEmoji = REACTION_EMOJIS[hoveredIdx];
          closeEmojiWheel();
        } else if (_emojiPickerDragged) {
          closeEmojiWheel();
        } else {
          _clearEmojiPickerDragState();
        }
      } else {
        _clearEmojiPickerDragState();
      }
    }
    final int? index = _touchIdToButtonDown.remove(id);
    if (index != null && index != NO_BUTTON_TOUCH && _buttonToKey.containsKey(index)) {
      if (_buttonIdToTouchId[index] == id) {
        _buttonIdToTouchId.remove(index);
        _localKeyState.onKeyUp(_buttonToKey[index]!);
      }
    } else if (index == NO_BUTTON_TOUCH &&
        _buttonIdToTouchId[NO_BUTTON_TOUCH] == id) {
      _buttonIdToTouchId.remove(NO_BUTTON_TOUCH);
      // If another non-button touch is still held down, hand movement control to it.
      for (final MapEntry<int, int> entry in _touchIdToButtonDown.entries) {
        if (entry.value == NO_BUTTON_TOUCH) {
          _buttonIdToTouchId[NO_BUTTON_TOUCH] = entry.key;
          break;
        }
      }
    }
    _touchStartPoints.remove(id);
    _touchPositions.remove(id);
    _touchDeltas.remove(id);
  }

  void touchCancel(int id) {
    touchUp(id);
  }

  void releaseAllTouches() {
    for (final int buttonIdx in _buttonIdToTouchId.keys.toList()) {
      if (buttonIdx != NO_BUTTON_TOUCH && _buttonToKey.containsKey(buttonIdx)) {
        _localKeyState.onKeyUp(_buttonToKey[buttonIdx]!);
      }
    }
    _touchIdToButtonDown.clear();
    _buttonIdToTouchId.clear();
    _touchStartPoints.clear();
    _touchPositions.clear();
    _touchDeltas.clear();
    _clearEmojiPickerDragState();
  }

  void touchMove(int id, int x, int y) {
    final Point<int>? startPoint = _touchStartPoints[id];
    if (startPoint == null) {
      return;
    }
    _touchPositions[id] = new Point(x, y);
    _touchDeltas[id] = new Point(startPoint.x - x, startPoint.y - y);
    _lastInput = new DateTime.now();
    if (_emojiWheelOpen && _emojiPickerTouchId == id) {
      final int? hoveredIdx = _hitTestEmojiWheel(x, y);
      _emojiPickerDragHoveredIdx = hoveredIdx;
      if (hoveredIdx != null) {
        _emojiPickerDragged = true;
      }
    }
  }

  bool buttonIsDown([int index = NO_BUTTON_TOUCH]) {
    return _buttonIdToTouchId.containsKey(index);
  }

  /**
   * Get the current touch delta for a button.
   */
  Point<int>? getTouchDeltaForButton([int index = NO_BUTTON_TOUCH]) {
    int? id = _buttonIdToTouchId[index];
    if (id == null) {
      return null;
    }
    return _touchDeltas[id];
  }

  Duration lastUserInput() {
    return new DateTime.now().difference(_lastInput);
  }
}
