import 'dart:js_interop';

import 'package:dart2d/net/helpers.dart';
import 'package:dart2d/net/state_updates.pb.dart';
import 'package:dart2d/phys/vec2.dart';
import 'package:dart2d/sprites/sprites.dart';
import 'package:dart2d/util/util.dart';
import 'package:dart2d/weapons/weapon_state.dart';
import 'package:logging/logging.dart' show Logger;
import 'package:dart2d/net/connection.dart';
import 'package:web/web.dart';
import 'worm_world.dart';
import 'spawn_point_selector.dart';
import 'dart:math';
import 'package:dart2d/res/imageindex.dart';

final Logger log = new Logger('WormWorld');

Map<int, String> _KEY_TO_NAME = {
  KeyCodeDart.LEFT: "Left",
  KeyCodeDart.RIGHT: "Right",
  KeyCodeDart.DOWN: "Down",
  KeyCodeDart.UP: "Up",
};

String toKey(int code) {
  if (_KEY_TO_NAME.containsKey(code)) {
    return _KEY_TO_NAME[code]!;
  }
  return new String.fromCharCode(code);
}

void _drawCartoonText(CanvasRenderingContext2D context, String text, num x, num y,
    {String fill = "#fff9e6",
    String stroke = "#161b24",
    double strokeWidth = 4.5}) {
  context.lineJoin = "round";
  context.strokeStyle = stroke.toJS;
  context.lineWidth = strokeWidth;
  context.strokeText(text, x, y);
  context.fillStyle = fill.toJS;
  context.fillText(text, x, y);
}

void _drawKeyCap(
  CanvasRenderingContext2D context,
  double x,
  double y,
  double size,
  String label, {
  bool active = true,
}) {
  context.save();
  // Keycap drop/bevel.
  context.fillStyle =
      (active ? "rgba(12, 16, 24, 0.72)" : "rgba(12, 16, 24, 0.28)").toJS;
  context.beginPath();
  context.roundRect(x, y + 3.0, size, size, 7.0.toJS);
  context.fill();

  // Keycap face.
  context.fillStyle =
      (active ? "rgba(62, 78, 104, 0.96)" : "rgba(38, 44, 54, 0.48)").toJS;
  context.beginPath();
  context.roundRect(x, y, size, size, 7.0.toJS);
  context.fill();

  context.strokeStyle =
      (active ? "#b8cde8" : "rgba(130, 140, 155, 0.35)").toJS;
  context.lineWidth = active ? 2.0 : 1.3;
  context.stroke();

  context.font = 'bold 15px "Trebuchet MS", Arial, sans-serif';
  context.fillStyle =
      (active ? "#ffffff" : "rgba(165, 175, 190, 0.42)").toJS;
  final double labelW = measureTextWidth(context, label);
  context.fillText(label, x + (size - labelW) * 0.5, y + size * 0.65);
  context.restore();
}

/**
 * Draws text and an illustrated keyboard diagram to help the player with controls.
 */
void drawControlHelper(CanvasRenderingContext2D context, num controlHelperTime,
    LocalPlayerSprite playerSprite, int width, height) {
  if (controlHelperTime > 0) {
    context.save();
    List<String> keys = playerSprite.getControls().keys.toList();
    const double listW = 200.0;
    const double diagramW = 300.0;
    final double cardW = listW + diagramW;
    final double cardH = max(210.0, 54.0 + keys.length * 26.0);
    final double cardX = max(12.0, width / 2.0 - cardW / 2.0);
    const double cardY = 26.0;

    // Cartoon slate card with bold outline & drop shadow.
    context.fillStyle = "rgba(12, 16, 24, 0.5)".toJS;
    context.beginPath();
    context.roundRect(cardX + 4, cardY + 5, cardW, cardH, 16.0.toJS);
    context.fill();

    context.fillStyle = "rgba(42, 50, 62, 0.92)".toJS;
    context.beginPath();
    context.roundRect(cardX, cardY, cardW, cardH, 16.0.toJS);
    context.fill();
    context.strokeStyle = "#161b24".toJS;
    context.lineWidth = 3.0;
    context.stroke();

    context.font = 'bold 18px "Trebuchet MS", Arial, sans-serif';
    _drawCartoonText(context, "Controls", cardX + 20, cardY + 30,
        fill: "#ffd94a", strokeWidth: 4.0);

    // Left column: full control list.
    context.font = 'bold 15px "Trebuchet MS", Arial, sans-serif';
    for (int i = 0; i < keys.length; i++) {
      String key = keys[i];
      String current = toKey(playerSprite.getControls()[key]!);
      double rowY = cardY + 58.0 + i * 26.0;
      _drawCartoonText(context, "$key: $current", cardX + 22, rowY,
          fill: "#ffffff", strokeWidth: 3.2);
    }

    // Subtle vertical divider between list and keyboard illustration.
    final double dividerX = cardX + listW;
    context.strokeStyle = "rgba(255, 255, 255, 0.14)".toJS;
    context.lineWidth = 1.5;
    context.beginPath();
    context.moveTo(dividerX, cardY + 20.0);
    context.lineTo(dividerX, cardY + cardH - 20.0);
    context.stroke();

    // Right column: illustrated WASD (+ Q/E) and Up/Down arrow keys.
    const double keySize = 36.0;
    const double keyGap = 6.0;
    final double step = keySize + keyGap;
    final double clusterTop = cardY + 62.0;

    // Q W E / A S D cluster.
    final double wasdX = dividerX + 22.0;
    _drawKeyCap(context, wasdX, clusterTop, keySize, "Q");
    _drawKeyCap(context, wasdX + step, clusterTop, keySize, "W");
    _drawKeyCap(context, wasdX + step * 2, clusterTop, keySize, "E");
    _drawKeyCap(context, wasdX, clusterTop + step, keySize, "A");
    _drawKeyCap(context, wasdX + step, clusterTop + step, keySize, "S");
    _drawKeyCap(context, wasdX + step * 2, clusterTop + step, keySize, "D");

    context.font = 'bold 12px "Trebuchet MS", Arial, sans-serif';
    _drawCartoonText(
        context, "Q/E: Weapon   WASD: Move", wasdX - 4.0, clusterTop + step * 2 + 24.0,
        fill: "#d7e3f4", strokeWidth: 2.5);

    // Arrow keys cluster (Left & Right greyed out since unused).
    final double arrowX = wasdX + step * 3 + 22.0;
    _drawKeyCap(context, arrowX + step, clusterTop, keySize, "â†‘", active: true);
    _drawKeyCap(context, arrowX, clusterTop + step, keySize, "â†", active: false);
    _drawKeyCap(context, arrowX + step, clusterTop + step, keySize, "â†“", active: true);
    _drawKeyCap(context, arrowX + step * 2, clusterTop + step, keySize, "â†’", active: false);

    context.font = 'bold 12px "Trebuchet MS", Arial, sans-serif';
    _drawCartoonText(context, "Aim", arrowX + step + 6.0, clusterTop + step * 2 + 24.0,
        fill: "#d7e3f4", strokeWidth: 2.5);

    context.restore();
  }
}

void _drawHeaderPlayerIcon(CanvasRenderingContext2D ctx, double cx, double cy) {
  ctx.save();
  ctx.fillStyle = "#c8d6e5".toJS;
  ctx.beginPath();
  ctx.arc(cx, cy - 4.0, 3.8, 0, pi * 2);
  ctx.fill();
  ctx.beginPath();
  ctx.arc(cx, cy + 6.5, 6.5, pi, pi * 2);
  ctx.fill();
  ctx.restore();
}

void _drawHeaderStarIcon(CanvasRenderingContext2D ctx, double cx, double cy) {
  ctx.save();
  ctx.fillStyle = "#ffd94a".toJS;
  ctx.strokeStyle = "#2b1600".toJS;
  ctx.lineWidth = 1.5;
  ctx.beginPath();
  const int points = 5;
  const double outerR = 8.0;
  const double innerR = 3.6;
  for (int i = 0; i < points * 2; i++) {
    final double r = i.isEven ? outerR : innerR;
    final double angle = -pi / 2 + i * pi / points;
    final double px = cx + cos(angle) * r;
    final double py = cy + sin(angle) * r;
    if (i == 0) {
      ctx.moveTo(px, py);
    } else {
      ctx.lineTo(px, py);
    }
  }
  ctx.closePath();
  ctx.fill();
  ctx.stroke();
  ctx.restore();
}

void _drawHeaderDeathIcon(CanvasRenderingContext2D ctx, double cx, double cy) {
  ctx.save();
  // Small cartoon skull / crossbones silhouette.
  ctx.fillStyle = "#ff7b7b".toJS;
  ctx.strokeStyle = "#2b0d0d".toJS;
  ctx.lineWidth = 1.4;
  ctx.beginPath();
  ctx.arc(cx, cy - 1.5, 6.0, 0, pi * 2);
  ctx.fill();
  ctx.stroke();
  // Eye sockets.
  ctx.fillStyle = "#2b0d0d".toJS;
  ctx.beginPath();
  ctx.arc(cx - 2.2, cy - 2.0, 1.3, 0, pi * 2);
  ctx.arc(cx + 2.2, cy - 2.0, 1.3, 0, pi * 2);
  ctx.fill();
  // Jaw teeth bar.
  ctx.fillStyle = "#ff7b7b".toJS;
  ctx.fillRect(cx - 3.0, cy + 3.2, 6.0, 3.0);
  ctx.restore();
}

void _drawHeaderPingIcon(CanvasRenderingContext2D ctx, double cx, double cy) {
  ctx.save();
  ctx.fillStyle = "#7ee787".toJS;
  const double barW = 3.0;
  const double gap = 2.0;
  final double startX = cx - (barW * 3 + gap * 2) / 2;
  final double baseY = cy + 6.5;
  for (int i = 0; i < 3; i++) {
    final double barH = 4.5 + i * 3.5;
    ctx.fillRect(startX + i * (barW + gap), baseY - barH, barW, barH);
  }
  ctx.restore();
}

void _drawHeaderFavWeaponIcon(CanvasRenderingContext2D ctx, double cx, double cy) {
  ctx.save();
  ctx.strokeStyle = "#79c0ff".toJS;
  ctx.lineWidth = 1.8;
  ctx.beginPath();
  ctx.arc(cx, cy, 6.2, 0, pi * 2);
  ctx.stroke();
  ctx.beginPath();
  ctx.moveTo(cx - 8.5, cy);
  ctx.lineTo(cx - 3.5, cy);
  ctx.moveTo(cx + 3.5, cy);
  ctx.lineTo(cx + 8.5, cy);
  ctx.moveTo(cx, cy - 8.5);
  ctx.lineTo(cx, cy - 3.5);
  ctx.moveTo(cx, cy + 3.5);
  ctx.lineTo(cx, cy + 8.5);
  ctx.stroke();
  ctx.fillStyle = "#ffe04d".toJS;
  ctx.beginPath();
  ctx.arc(cx, cy, 1.8, 0, pi * 2);
  ctx.fill();
  ctx.restore();
}

void _drawHeaderDamageIcon(CanvasRenderingContext2D ctx, double cx, double cy) {
  ctx.save();
  ctx.fillStyle = "#ffa657".toJS;
  ctx.strokeStyle = "#2b1600".toJS;
  ctx.lineWidth = 1.3;
  ctx.beginPath();
  const int spikes = 7;
  for (int i = 0; i < spikes * 2; i++) {
    final double r = i.isEven ? 8.2 : 4.2;
    final double angle = -pi / 2 + i * pi / spikes;
    final double px = cx + cos(angle) * r;
    final double py = cy + sin(angle) * r;
    if (i == 0) {
      ctx.moveTo(px, py);
    } else {
      ctx.lineTo(px, py);
    }
  }
  ctx.closePath();
  ctx.fill();
  ctx.stroke();
  ctx.fillStyle = "#ffe04d".toJS;
  ctx.beginPath();
  ctx.arc(cx, cy, 2.5, 0, pi * 2);
  ctx.fill();
  ctx.restore();
}

void _drawHeaderPowerupIcon(CanvasRenderingContext2D ctx, double cx, double cy) {
  ctx.save();
  ctx.fillStyle = "#d2a8ff".toJS;
  ctx.strokeStyle = "#1f1235".toJS;
  ctx.lineWidth = 1.4;
  ctx.beginPath();
  ctx.roundRect(cx - 6.5, cy - 6.5, 13.0, 13.0, 3.0.toJS);
  ctx.fill();
  ctx.stroke();

  // Lightning bolt inside crate.
  ctx.fillStyle = "#ffe04d".toJS;
  ctx.beginPath();
  ctx.moveTo(cx + 1.0, cy - 4.5);
  ctx.lineTo(cx - 3.0, cy + 0.5);
  ctx.lineTo(cx + 0.2, cy + 0.5);
  ctx.lineTo(cx - 1.2, cy + 4.5);
  ctx.lineTo(cx + 3.2, cy - 0.5);
  ctx.lineTo(cx, cy - 0.5);
  ctx.closePath();
  ctx.fill();
  ctx.restore();
}

/// Draws the Skyrim-inspired ICE restart snake indicator centered at ([cx], [cy]).
/// [step] == 0 draws a spinning red snake until ICE restart steps begin;
/// [step] 1..3 draws 1..3 snakes crawling bottom-to-top and locking in place,
/// progressing in color from red toward green.
/// When [flareElapsedSeconds] is in `[0, 0.30)`, all 3 snakes are locked and
/// surrounded by a brief "connection sealed" flare.
void drawIceRestartSnakeIcon(
    CanvasRenderingContext2D ctx, double cx, double cy, int step,
    {double? timeSeconds,
    double stepElapsedSeconds = 1.0,
    double? flareElapsedSeconds}) {
  final double t =
      timeSeconds ?? (DateTime.now().millisecondsSinceEpoch / 1000.0);
  final bool flareActive = flareElapsedSeconds != null &&
      flareElapsedSeconds >= 0.0 &&
      flareElapsedSeconds < 0.30;
  if (step <= 0 && !flareActive) {
    _drawSpinningSnake(ctx, cx, cy, t);
    return;
  }
  const List<String> stepColors = <String>["#ff4d4d", "#ffbf36", "#3ee66d"];
  final int count = flareActive ? 3 : step.clamp(1, 3);
  const double spacing = 6.5;
  final double startX = cx - (count - 1) * spacing * 0.5;
  for (int i = 0; i < count; i++) {
    // Earlier snakes (or all 3 during the sealed flare) lock at the top.
    final double progress = (flareActive || i < count - 1)
        ? 1.0
        : (stepElapsedSeconds / 0.35).clamp(0.0, 1.0);
    _drawCrawlingSnake(
        ctx, startX + i * spacing, cy, progress, stepColors[i]);
  }
  if (flareActive) {
    _drawIceSealedFlare(ctx, cx, cy, (flareElapsedSeconds / 0.30).clamp(0.0, 1.0));
  }
}

void _drawIceSealedFlare(
    CanvasRenderingContext2D ctx, double cx, double cy, double progress) {
  final double alpha = (1.0 - progress).clamp(0.0, 1.0);
  final double ringRadius = 9.0 + progress * 8.0;
  ctx.save();
  ctx.strokeStyle = "rgba(110, 255, 165, ${(0.9 * alpha).toStringAsFixed(3)})".toJS;
  ctx.lineWidth = 2.6 * (1.0 - progress * 0.5);
  ctx.beginPath();
  ctx.arc(cx, cy, ringRadius, 0.0, pi * 2.0);
  ctx.stroke();

  ctx.strokeStyle = "rgba(255, 227, 110, ${(0.85 * alpha).toStringAsFixed(3)})".toJS;
  ctx.lineWidth = 1.6;
  const int rays = 6;
  final double innerR = 7.5 + progress * 4.0;
  final double outerR = 12.5 + progress * 7.5;
  for (int i = 0; i < rays; i++) {
    final double a = (pi * 2.0 * i) / rays + progress * 0.35;
    ctx.beginPath();
    ctx.moveTo(cx + cos(a) * innerR, cy + sin(a) * innerR);
    ctx.lineTo(cx + cos(a) * outerR, cy + sin(a) * outerR);
    ctx.stroke();
  }
  ctx.restore();
}

void _drawSpinningSnake(CanvasRenderingContext2D ctx, double cx, double cy,
    double t) {
  final double angle = (t * 4.5) % (pi * 2);
  ctx.save();
  ctx.translate(cx, cy);
  ctx.rotate(angle);

  ctx.strokeStyle = "rgba(22, 27, 36, 0.85)".toJS;
  ctx.lineWidth = 4.4;
  ctx.lineCap = "round";
  ctx.beginPath();
  ctx.arc(0.0, 0.0, 8.0, 0.0, pi * 1.5);
  ctx.stroke();

  ctx.strokeStyle = "#ff4d4d".toJS;
  ctx.lineWidth = 2.6;
  ctx.beginPath();
  ctx.arc(0.0, 0.0, 8.0, 0.0, pi * 1.5);
  ctx.stroke();

  final double tipAngle = pi * 1.5;
  ctx.translate(cos(tipAngle) * 8.0, sin(tipAngle) * 8.0);
  ctx.rotate(tipAngle + pi * 0.5);
  ctx.fillStyle = "#ff4d4d".toJS;
  ctx.beginPath();
  ctx.moveTo(4.0, 0.0);
  ctx.lineTo(-2.2, -3.0);
  ctx.lineTo(-2.2, 3.0);
  ctx.closePath();
  ctx.fill();
  ctx.restore();
}

void _drawCrawlingSnake(CanvasRenderingContext2D ctx, double cx, double cy,
    double progress, String color) {
  const double halfH = 8.5;
  // Move bottom -> top (progress 0..1) and lock at top (progress == 1.0).
  final double headY = cy + halfH - progress * (halfH * 2.0 - 2.0);
  final double tailY = min(cy + halfH, headY + 10.0);
  final double phase = progress * pi * 2.0;
  final int segs = 5;

  ctx.save();
  ctx.lineCap = "round";
  ctx.lineJoin = "round";

  void traceBody() {
    ctx.beginPath();
    for (int i = 0; i <= segs; i++) {
      final double f = i / segs;
      final double y = tailY - f * (tailY - headY);
      final double x = cx + sin(f * pi * 2.0 + phase) * 1.9;
      if (i == 0) {
        ctx.moveTo(x, y);
      } else {
        ctx.lineTo(x, y);
      }
    }
  }

  ctx.strokeStyle = "rgba(22, 27, 36, 0.85)".toJS;
  ctx.lineWidth = 3.8;
  traceBody();
  ctx.stroke();

  ctx.strokeStyle = color.toJS;
  ctx.lineWidth = 2.1;
  traceBody();
  ctx.stroke();

  // Snake head pointing up.
  final double headX = cx + sin(pi * 2.0 + phase) * 1.9;
  ctx.fillStyle = color.toJS;
  ctx.beginPath();
  ctx.moveTo(headX, headY - 3.0);
  ctx.lineTo(headX - 2.3, headY + 1.2);
  ctx.lineTo(headX + 2.3, headY + 1.2);
  ctx.closePath();
  ctx.fill();
  ctx.restore();
}

class _ScoreRowData {
  final PlayerInfoProto info;
  final Sprite? sprite;
  final String nameText;
  final String scoreText;
  final String deathsText;
  final String pingText;
  final bool isReconnecting;
  final int iceRestartStep;
  final double iceRestartStepElapsedSeconds;
  final double? iceConnectedFlareElapsedSeconds;
  final int? favWeaponIconIndex;
  final String damageText;
  final String powerupsText;
  final String deathScoreText;
  final double iconW;
  final double rowH;
  final bool isLocalPlayer;
  final bool isCommander;

  _ScoreRowData({
    required this.info,
    required this.sprite,
    required this.nameText,
    required this.scoreText,
    required this.deathsText,
    required this.pingText,
    required this.isReconnecting,
    this.iceRestartStep = 0,
    this.iceRestartStepElapsedSeconds = 1.0,
    this.iceConnectedFlareElapsedSeconds,
    required this.favWeaponIconIndex,
    required this.damageText,
    required this.powerupsText,
    required this.deathScoreText,
    required this.iconW,
    required this.rowH,
    required this.isLocalPlayer,
    required this.isCommander,
  });
}

/// Draws a slightly transparent cartoon gold king crown centered at ([cx], [baseY]).
void _drawHeaderDeathScoreIcon(CanvasRenderingContext2D ctx, double cx, double cy) {
  // Reuse the exact same death skull icon, paired with a gold trophy cup.
  _drawHeaderDeathIcon(ctx, cx - 5.5, cy);
  ctx.save();
  ctx.translate(cx + 6.5, cy);
  ctx.fillStyle = "#ffd859".toJS;
  ctx.strokeStyle = "#161b24".toJS;
  ctx.lineWidth = 1.2;
  // Trophy cup bowl.
  ctx.beginPath();
  ctx.moveTo(-4.2, -5.0);
  ctx.lineTo(4.2, -5.0);
  ctx.quadraticCurveTo(3.8, 1.0, 0.0, 1.8);
  ctx.quadraticCurveTo(-3.8, 1.0, -4.2, -5.0);
  ctx.closePath();
  ctx.fill();
  ctx.stroke();
  // Stem & base.
  ctx.fillRect(-1.2, 1.8, 2.4, 2.8);
  ctx.strokeRect(-1.2, 1.8, 2.4, 2.8);
  ctx.fillRect(-3.4, 4.6, 6.8, 1.8);
  ctx.strokeRect(-3.4, 4.6, 6.8, 1.8);
  ctx.restore();
}

void drawKingCrown(
  CanvasRenderingContext2D context,
  double cx,
  double baseY, {
  double scale = 1.0,
  double alpha = 0.72,
}) {
  context.save();
  context.globalAlpha *= alpha;
  context.translate(cx, baseY);
  context.scale(scale, scale);

  // 3-point gold crown silhouette.
  context.fillStyle = "#ffd94a".toJS;
  context.strokeStyle = "#5c3900".toJS;
  context.lineWidth = 2.0;
  context.lineJoin = "round";
  context.beginPath();
  context.moveTo(-11.0, 0.0);
  context.lineTo(-13.0, -11.0);
  context.lineTo(-5.5, -5.5);
  context.lineTo(0.0, -14.5);
  context.lineTo(5.5, -5.5);
  context.lineTo(13.0, -11.0);
  context.lineTo(11.0, 0.0);
  context.closePath();
  context.fill();
  context.stroke();

  // Crimson gem on center peak and cyan gems on side peaks.
  context.fillStyle = "#ff4d6d".toJS;
  context.beginPath();
  context.arc(0.0, -5.0, 2.1, 0, pi * 2);
  context.fill();
  context.fillStyle = "#4cc9f0".toJS;
  for (final double gx in <double>[-7.5, 7.5]) {
    context.beginPath();
    context.arc(gx, -4.0, 1.5, 0, pi * 2);
    context.fill();
  }
  context.restore();
}

void drawCommanderBadge(CanvasRenderingContext2D context, double cx, double cy) {
  context.save();
  // Small circular teal-blue commander emblem with a gold star/chevron inside.
  context.fillStyle = "#1f6feb".toJS;
  context.strokeStyle = "#161b24".toJS;
  context.lineWidth = 1.6;
  context.beginPath();
  context.arc(cx, cy, 7.2, 0, pi * 2);
  context.fill();
  context.stroke();

  context.strokeStyle = "#ffd94a".toJS;
  context.lineWidth = 2.0;
  context.lineCap = "round";
  context.lineJoin = "round";
  context.beginPath();
  context.moveTo(cx - 3.6, cy + 1.4);
  context.lineTo(cx, cy - 2.6);
  context.lineTo(cx + 3.6, cy + 1.4);
  context.stroke();
  context.restore();
}

final Map<String, Rectangle<double>> winDeathPlayButtonRects =
    <String, Rectangle<double>>{};

void drawPlayerStats(
    CanvasRenderingContext2D context,
    WormWorld world,
    int width, int height,
    SpriteIndex spriteIndex,
    ImageIndex imageIndex,
    bool netIssue,
    bool blackText, {
    bool showMatchSummary = false,
}) {
  if (showMatchSummary) {
    winDeathPlayButtonRects.clear();
  }
  GameState gameState = world.network().gameState;
  List<PlayerInfoProto> infoList = world.network().gameState.playerInfoList();
  Map<String, ConnectionWrapper> connections = world.network().safeActiveConnections();
  final String? localPeerId = world.network().getPeer().getId();
  infoList.sort((PlayerInfoProto info1, PlayerInfoProto info2) {
    final int scoreCmp = info2.score.compareTo(info1.score);
    if (scoreCmp != 0) return scoreCmp;
    return info1.deaths.compareTo(info2.deaths);
  });

  if (infoList.isEmpty) {
    return;
  }

  const double spriteScale = 1.4;
  const int fontSize = 18;
  const double headerH = 30.0;
  const double colGap = 18.0;
  const double padX = 22.0;
  const double padY = 16.0;
  const double rowPadY = 4.0;

  context.save();
  context.font = 'bold ${fontSize}px "Trebuchet MS", Arial, sans-serif';

  final double defaultIconW = LocalPlayerSprite.DEFAULT_PLAYER_SIZE.x * spriteScale;
  final double defaultRowH = LocalPlayerSprite.DEFAULT_PLAYER_SIZE.y * spriteScale;

  double maxPlayerColW = 60.0;
  double maxScoreColW = 36.0;
  double maxDeathsColW = 36.0;
  double maxPingColW = 54.0;
  const double favWeaponColW = 36.0;
  double maxDamageColW = 40.0;
  double maxPowerupsColW = 36.0;
  double maxDeathScoreColW = 44.0;
  double totalRowsH = 0.0;

  final List<_ScoreRowData> rows = [];
  for (int i = 0; i < infoList.length; i++) {
    PlayerInfoProto info = infoList[i];
    Sprite? sprite = spriteIndex[info.spriteId];
    int latency = connections.containsKey(info.connectionId)
        ? connections[info.connectionId]!.expectedLatency().inMilliseconds
        : 0;
    final bool isCommander =
        gameState.gameStateProto.actingCommanderId == info.connectionId;
    final String nameText = info.name;
    final String scoreText = "${info.score}";
    final String deathsText = "${info.deaths}";
    final bool isLocalPlayer =
        localPeerId != null && info.connectionId == localPeerId;
    final bool isLaggingPeer =
        connections[info.connectionId]?.isProblematicFramesBehind() == true;
    final ConnectionWrapper? peerConn = connections[info.connectionId];
    final bool hasSealedFlare = peerConn?.hasActiveIceSealedFlare == true;
    final bool isReconnecting = !isLocalPlayer &&
        ((netIssue && (isCommander || isLaggingPeer)) || hasSealedFlare);
    final int iceRestartStep = peerConn?.iceRestartVisualStep ?? 0;
    final double iceRestartStepElapsedSeconds =
        peerConn?.iceRestartStepElapsedSeconds ?? 1.0;
    final double? iceConnectedFlareElapsedSeconds =
        peerConn?.iceConnectedFlareElapsedSeconds;
    final String pingText = isReconnecting ? "" : "$latency ms";
    final int? favModIdx = showMatchSummary ? info.favoriteModIndex : null;
    final int? favWeaponIconIndex =
        favModIdx != null ? modWeaponIconIndex(favModIdx) : null;
    final String damageText = showMatchSummary ? "${info.totalDamageDealt}" : "";
    final String powerupsText =
        showMatchSummary ? "${info.totalPowerupsPickedUp}" : "";
    final String deathScoreText =
        showMatchSummary ? "${info.highestDeathScore}" : "";
    final double iconW = sprite != null ? sprite.size.x * spriteScale : defaultIconW;
    final double rowH = (sprite != null ? sprite.size.y * spriteScale : defaultRowH) + rowPadY * 2;
    const double commanderBadgeSpace = 20.0;
    final double nameW = iconW +
        10.0 +
        context.measureText(nameText).width.toDouble() +
        (isCommander ? commanderBadgeSpace : 0.0);
    final double scoreW = context.measureText(scoreText).width.toDouble();
    final double deathsW = context.measureText(deathsText).width.toDouble();
    final double pingW = context.measureText(pingText).width.toDouble();

    if (nameW > maxPlayerColW) maxPlayerColW = nameW;
    if (scoreW > maxScoreColW) maxScoreColW = scoreW;
    if (deathsW > maxDeathsColW) maxDeathsColW = deathsW;
    if (pingW > maxPingColW) maxPingColW = pingW;
    if (showMatchSummary) {
      final double dmgW = context.measureText(damageText).width.toDouble();
      final double pwrW = context.measureText(powerupsText).width.toDouble();
      final bool hasClip =
          (isLocalPlayer && world.deathClipRecorder.hasLocalClip) ||
              info.hasDeathClip;
      final double dsW = context.measureText(deathScoreText).width.toDouble() +
          (hasClip ? 30.0 : 0.0);
      if (dmgW > maxDamageColW) maxDamageColW = dmgW;
      if (pwrW > maxPowerupsColW) maxPowerupsColW = pwrW;
      if (dsW > maxDeathScoreColW) maxDeathScoreColW = dsW;
    }
    totalRowsH += rowH;

    rows.add(_ScoreRowData(
      info: info,
      sprite: sprite,
      nameText: nameText,
      scoreText: scoreText,
      deathsText: deathsText,
      pingText: pingText,
      isReconnecting: isReconnecting,
      iceRestartStep: iceRestartStep,
      iceRestartStepElapsedSeconds: iceRestartStepElapsedSeconds,
      iceConnectedFlareElapsedSeconds: iceConnectedFlareElapsedSeconds,
      favWeaponIconIndex: favWeaponIconIndex,
      damageText: damageText,
      powerupsText: powerupsText,
      deathScoreText: deathScoreText,
      iconW: iconW,
      rowH: rowH,
      isLocalPlayer: isLocalPlayer,
      isCommander: isCommander,
    ));
  }

  final double extraSummaryW = showMatchSummary
      ? (colGap +
          favWeaponColW +
          colGap +
          maxDamageColW +
          colGap +
          maxPowerupsColW +
          colGap +
          maxDeathScoreColW)
      : 0.0;
  final double tableW =
      maxPlayerColW + colGap + maxScoreColW + colGap + maxDeathsColW + colGap + maxPingColW + extraSummaryW;
  final double cardW = tableW + padX * 2;
  final double cardH = headerH + 8.0 + totalRowsH + padY * 2;
  final double cardX = width / 2.0 - cardW / 2.0;
  final double cardY = height / 2.0 - cardH / 2.0;

  double fitScale = 1.0;
  if (cardW > width - 16.0 && width > 32) {
    fitScale = (width - 16.0) / cardW;
    context.translate(width / 2.0, height / 2.0);
    context.scale(fitScale, fitScale);
    context.translate(-width / 2.0, -height / 2.0);
  }

  // Drop shadow + cartoon scoreboard card.
  context.fillStyle = "rgba(12, 16, 24, 0.5)".toJS;
  context.beginPath();
  context.roundRect(cardX + 4, cardY + 5, cardW, cardH, 18.0.toJS);
  context.fill();

  context.fillStyle = "rgba(44, 52, 66, 0.90)".toJS;
  context.beginPath();
  context.roundRect(cardX, cardY, cardW, cardH, 18.0.toJS);
  context.fill();
  context.strokeStyle = "#161b24".toJS;
  context.lineWidth = 3.0;
  context.stroke();

  // Column x positions.
  final double colPlayerX = cardX + padX;
  final double colScoreCenterX = colPlayerX + maxPlayerColW + colGap + maxScoreColW / 2;
  final double colDeathsCenterX =
      colPlayerX + maxPlayerColW + colGap + maxScoreColW + colGap + maxDeathsColW / 2;
  final double colDeathScoreCenterX =
      colDeathsCenterX + maxDeathsColW / 2 + colGap + maxDeathScoreColW / 2;
  final double deathScoreBlockW =
      showMatchSummary ? (colGap + maxDeathScoreColW) : 0.0;
  final double colPingCenterX =
      colDeathsCenterX + maxDeathsColW / 2 + deathScoreBlockW + colGap + maxPingColW / 2;
  final double colFavWeaponCenterX =
      colPingCenterX + maxPingColW / 2 + colGap + favWeaponColW / 2;
  final double colDamageCenterX =
      colFavWeaponCenterX + favWeaponColW / 2 + colGap + maxDamageColW / 2;
  final double colPowerupsCenterX =
      colDamageCenterX + maxDamageColW / 2 + colGap + maxPowerupsColW / 2;

  // Header icons.
  final double headerCenterY = cardY + padY + headerH / 2 - 2.0;
  _drawHeaderPlayerIcon(context, colPlayerX + 16.0, headerCenterY);
  _drawHeaderStarIcon(context, colScoreCenterX, headerCenterY);
  _drawHeaderDeathIcon(context, colDeathsCenterX, headerCenterY);
  if (showMatchSummary) {
    _drawHeaderDeathScoreIcon(context, colDeathScoreCenterX, headerCenterY);
  }
  _drawHeaderPingIcon(context, colPingCenterX, headerCenterY);
  if (showMatchSummary) {
    _drawHeaderFavWeaponIcon(context, colFavWeaponCenterX, headerCenterY);
    _drawHeaderDamageIcon(context, colDamageCenterX, headerCenterY);
    _drawHeaderPowerupIcon(context, colPowerupsCenterX, headerCenterY);
  }

  // Header divider line.
  final double dividerY = cardY + padY + headerH;
  context.strokeStyle = "rgba(255, 255, 255, 0.16)".toJS;
  context.lineWidth = 1.5;
  context.beginPath();
  context.moveTo(cardX + padX - 4, dividerY);
  context.lineTo(cardX + cardW - padX + 4, dividerY);
  context.stroke();

  double rowTopY = dividerY + 8.0;
  for (int i = 0; i < rows.length; i++) {
    final _ScoreRowData row = rows[i];
    final double rowCenterY = rowTopY + row.rowH / 2;

    // Highlight our own player row; use subtle zebra stripe for others.
    if (row.isLocalPlayer) {
      context.fillStyle = "rgba(255, 217, 74, 0.20)".toJS;
      context.beginPath();
      context.roundRect(cardX + padX - 8, rowTopY + 1, tableW + 16, row.rowH - 2, 8.0.toJS);
      context.fill();
      context.strokeStyle = "rgba(255, 217, 74, 0.75)".toJS;
      context.lineWidth = 1.5;
      context.stroke();
    } else if (i.isOdd) {
      context.fillStyle = "rgba(255, 255, 255, 0.04)".toJS;
      context.beginPath();
      context.roundRect(cardX + padX - 8, rowTopY + 1, tableW + 16, row.rowH - 2, 8.0.toJS);
      context.fill();
    }

    if (row.sprite != null) {
      HTMLImageElement img = imageIndex.getImageById(row.sprite!.imageId);
      double frameWidth = (img.width / row.sprite!.frames);
      double spriteH = row.rowH - rowPadY * 2;
      context.drawImage(
          img,
          0, 0,
          frameWidth, img.height,
          colPlayerX, rowCenterY - spriteH / 2,
          row.iconW, spriteH);
      if (gameState.isLeadingByAtLeast(row.info.connectionId, 2)) {
        drawKingCrown(
          context,
          colPlayerX + row.iconW * 0.5,
          rowCenterY - spriteH * 0.45,
          scale: 0.78,
          alpha: 0.75,
        );
      }
    }

    final String rowColor = row.isLocalPlayer ? "#ffe36e" : "#ffffff";
    final double textBaselineY = rowCenterY + fontSize * 0.35;

    _drawCartoonText(context, row.nameText, colPlayerX + row.iconW + 10.0, textBaselineY,
        fill: rowColor, strokeWidth: 3.5);
    if (row.isCommander) {
      final double nameTextW = context.measureText(row.nameText).width.toDouble();
      drawCommanderBadge(
          context, colPlayerX + row.iconW + 10.0 + nameTextW + 11.0, rowCenterY);
    }

    final double scoreW = context.measureText(row.scoreText).width.toDouble();
    _drawCartoonText(context, row.scoreText, colScoreCenterX - scoreW / 2, textBaselineY,
        fill: rowColor, strokeWidth: 3.5);

    final double deathsW = context.measureText(row.deathsText).width.toDouble();
    _drawCartoonText(context, row.deathsText, colDeathsCenterX - deathsW / 2, textBaselineY,
        fill: row.isLocalPlayer ? "#ffb3b3" : "#ff9494", strokeWidth: 3.5);

    if (row.isReconnecting) {
      drawIceRestartSnakeIcon(
          context, colPingCenterX, rowCenterY, row.iceRestartStep,
          stepElapsedSeconds: row.iceRestartStepElapsedSeconds,
          flareElapsedSeconds: row.iceConnectedFlareElapsedSeconds);
    } else {
      final double pingW = context.measureText(row.pingText).width.toDouble();
      _drawCartoonText(context, row.pingText, colPingCenterX - pingW / 2, textBaselineY,
          fill: rowColor, strokeWidth: 3.5);
    }

    if (showMatchSummary) {
      if (row.favWeaponIconIndex != null) {
        final int favIconSize = min(26, (row.rowH - 4).round());
        WeaponState.drawWeaponIconAt(
          context,
          imageIndex,
          row.favWeaponIconIndex!,
          colFavWeaponCenterX - favIconSize / 2,
          rowCenterY - favIconSize / 2,
          favIconSize,
        );
      } else {
        final double dashW = context.measureText("-").width.toDouble();
        _drawCartoonText(context, "-", colFavWeaponCenterX - dashW / 2, textBaselineY,
            fill: "#8b949e", strokeWidth: 3.5);
      }

      final double dmgW = context.measureText(row.damageText).width.toDouble();
      _drawCartoonText(context, row.damageText, colDamageCenterX - dmgW / 2, textBaselineY,
          fill: "#ffb86c", strokeWidth: 3.5);

      final double pwrW = context.measureText(row.powerupsText).width.toDouble();
      _drawCartoonText(context, row.powerupsText, colPowerupsCenterX - pwrW / 2, textBaselineY,
          fill: "#e0b8ff", strokeWidth: 3.5);

      final bool hasClip =
          (row.isLocalPlayer && world.deathClipRecorder.hasLocalClip) ||
              row.info.hasDeathClip;
      final double dsW = context.measureText(row.deathScoreText).width.toDouble();
      if (hasClip) {
        const double playW = 24.0;
        const double playH = 20.0;
        const double playGap = 6.0;
        final double totalW = dsW + playGap + playW;
        final double textX = colDeathScoreCenterX - totalW / 2;
        _drawCartoonText(context, row.deathScoreText, textX, textBaselineY,
            fill: "#ffd859", strokeWidth: 3.5);
        final double btnX = textX + dsW + playGap;
        final double btnY = rowCenterY - playH / 2;
        context.fillStyle = "#ffd859".toJS;
        context.beginPath();
        context.roundRect(btnX, btnY, playW, playH, 5.0.toJS);
        context.fill();
        context.strokeStyle = "#161b24".toJS;
        context.lineWidth = 1.6;
        context.stroke();
        // Play triangle icon.
        context.fillStyle = "#161b24".toJS;
        context.beginPath();
        context.moveTo(btnX + 8.5, btnY + 5.0);
        context.lineTo(btnX + 17.5, btnY + playH / 2);
        context.lineTo(btnX + 8.5, btnY + playH - 5.0);
        context.closePath();
        context.fill();

        final double screenX = width / 2.0 + (btnX - width / 2.0) * fitScale;
        final double screenY = height / 2.0 + (btnY - height / 2.0) * fitScale;
        winDeathPlayButtonRects[row.info.connectionId] = Rectangle<double>(
          screenX,
          screenY,
          playW * fitScale,
          playH * fitScale,
        );
      } else {
        _drawCartoonText(
            context, row.deathScoreText, colDeathScoreCenterX - dsW / 2, textBaselineY,
            fill: "#ffd859", strokeWidth: 3.5);
      }
    }

    rowTopY += row.rowH;
  }
  context.restore();
}

int _textSize = 40;

const String WIN_CONTINUE_BUTTON_TEXT = "CONTINUE";
const String WIN_REMATCH_BUTTON_TEXT = "REMATCH";

({double width, double height, double y, double leftX, double gap})
    _winButtonLayout(int width, int height) {
  const double gap = 16.0;
  const double btnH = 54.0;
  final double btnW = min(210.0, max(120.0, (width - 64.0 - gap) * 0.5));
  final double totalW = btnW * 2.0 + gap;
  final double leftX = (width - totalW) * 0.5;
  final double y = min(height - btnH - 18.0, max(height * 0.78, height - 80.0));
  return (width: btnW, height: btnH, y: y, leftX: leftX, gap: gap);
}

Rectangle<double> winContinueButtonRect(int width, int height,
    {bool showRematch = true}) {
  if (!showRematch) {
    final double w = min(280.0, max(160.0, width - 48.0));
    const double h = 54.0;
    final double x = (width - w) * 0.5;
    final double y = min(height - h - 18.0, max(height * 0.78, height - 80.0));
    return Rectangle<double>(x, y, w, h);
  }
  final layout = _winButtonLayout(width, height);
  return Rectangle<double>(layout.leftX, layout.y, layout.width, layout.height);
}

Rectangle<double> winRematchButtonRect(int width, int height) {
  final layout = _winButtonLayout(width, height);
  return Rectangle<double>(
      layout.leftX + layout.width + layout.gap, layout.y, layout.width, layout.height);
}

void _drawCartoonPillButton(
  CanvasRenderingContext2D context,
  Rectangle<double> r, {
  required String label,
  required String topColor,
  required String bottomColor,
}) {
  context.save();
  context.fillStyle = "rgba(0, 0, 0, 0.55)".toJS;
  context.beginPath();
  context.roundRect(r.left + 3, r.top + 4, r.width, r.height, 14.0.toJS);
  context.fill();

  final CanvasGradient grad =
      context.createLinearGradient(r.left, r.top, r.left, r.top + r.height);
  grad.addColorStop(0.0, topColor);
  grad.addColorStop(1.0, bottomColor);
  context.fillStyle = grad;
  context.strokeStyle = "#161b24".toJS;
  context.lineWidth = 3.5;
  context.beginPath();
  context.roundRect(r.left, r.top, r.width, r.height, 14.0.toJS);
  context.fill();
  context.stroke();

  context.font = 'bold 22px "Trebuchet MS", Arial, sans-serif';
  context.textAlign = "center";
  context.textBaseline = "middle";
  context.fillStyle = "#161b24".toJS;
  context.fillText(label, r.left + r.width * 0.5, r.top + r.height * 0.5 + 1);
  context.restore();
}

void _drawWinButtons(
  CanvasRenderingContext2D context,
  WormWorld world,
  int width,
  int height,
  SpriteIndex spriteIndex,
  ImageIndex imageIndex,
) {
  final List<PlayerInfoProto> players =
      world.network().getGameState().playerInfoList();
  final bool showRematch = players.length >= 2;
  _drawCartoonPillButton(
    context,
    winContinueButtonRect(width, height, showRematch: showRematch),
    label: WIN_CONTINUE_BUTTON_TEXT,
    topColor: "#ffe46b",
    bottomColor: "#f5a623",
  );
  if (!showRematch) {
    return;
  }

  final Rectangle<double> rematchRect = winRematchButtonRect(width, height);
  final bool voted = world.localPlayerVotedRematch;
  _drawCartoonPillButton(
    context,
    rematchRect,
    label: voted ? "$WIN_REMATCH_BUTTON_TEXT \u2713" : WIN_REMATCH_BUTTON_TEXT,
    topColor: voted ? "#a7f3d0" : "#6ee7b7",
    bottomColor: voted ? "#059669" : "#10b981",
  );

  final Set<String> voterIds = world.rematchVoterIds;
  final List<PlayerInfoProto> voters = players
      .where((p) => voterIds.contains(p.connectionId))
      .toList();
  if (voters.isEmpty) {
    return;
  }

  // Draw miniature player sprites for everyone who voted Rematch above the button.
  context.save();
  const double iconSize = 24.0;
  const double iconGap = 8.0;
  final double iconsW =
      voters.length * iconSize + (voters.length - 1) * iconGap;
  final String countLabel = "${voters.length}/${players.length}";
  context.font = 'bold 13px "Trebuchet MS", Arial, sans-serif';
  final double textW = context.measureText(countLabel).width;
  final double pillW = iconsW + textW + 24.0;
  const double pillH = 32.0;
  final double pillX =
      (rematchRect.left + rematchRect.width * 0.5 - pillW * 0.5)
          .clamp(8.0, max(8.0, width - pillW - 8.0));
  final double pillY = rematchRect.top - pillH - 8.0;

  context.fillStyle = "rgba(15, 23, 42, 0.85)".toJS;
  context.strokeStyle = "#10b981".toJS;
  context.lineWidth = 2.0;
  context.beginPath();
  context.roundRect(pillX, pillY, pillW, pillH, 16.0.toJS);
  context.fill();
  context.stroke();

  double cursorX = pillX + 10.0;
  final double iconY = pillY + (pillH - iconSize) * 0.5;
  for (final PlayerInfoProto voter in voters) {
    final LocalPlayerSprite? voterSprite =
        spriteIndex[voter.spriteId] as LocalPlayerSprite?;
    final HTMLImageElement? voterImg = voterSprite == null
        ? null
        : imageIndex.getImageById(voterSprite.imageId);
    if (voterSprite != null && voterImg != null) {
      final double frameW = voterImg.width / max(1, voterSprite.frames);
      context.drawImage(
        voterImg,
        0,
        0,
        frameW,
        voterImg.height,
        cursorX,
        iconY,
        iconSize,
        iconSize,
      );
    } else {
      context.fillStyle = "#34d399".toJS;
      context.beginPath();
      context.arc(cursorX + iconSize * 0.5, iconY + iconSize * 0.5,
          iconSize * 0.45, 0, pi * 2.0);
      context.fill();
      context.fillStyle = "#0f172a".toJS;
      context.textAlign = "center";
      context.textBaseline = "middle";
      final String initial =
          voter.name.isNotEmpty ? voter.name[0].toUpperCase() : "?";
      context.fillText(
          initial, cursorX + iconSize * 0.5, iconY + iconSize * 0.5 + 1);
    }
    cursorX += iconSize + iconGap;
  }

  context.fillStyle = "#a7f3d0".toJS;
  context.textAlign = "left";
  context.textBaseline = "middle";
  context.fillText(countLabel, cursorX - iconGap + 6.0, pillY + pillH * 0.5 + 1);
  context.restore();
}

void drawWinView(CanvasRenderingContext2D context,
    WormWorld world,
    int width, int height,
    LocalPlayerSprite? player, SpriteIndex spriteIndex, ImageIndex imageIndex) {

  // Skip the win overlay while the local player is still alive/in-game;
  // null player covers joiners rejected with REJECT_ENDED and killed local players.
  if (player != null && player.inGame()) {
    return;
  }
  context.save();
  context.fillStyle = "rgb(0, 0, 0, 0.65)".toJS;
  context.fillRect(0, 0, width, height);
  drawPlayerStats(
      context, world, width, height, spriteIndex, imageIndex, false, false,
      showMatchSummary: true);
  GameState gameState = world.network().getGameState();
  PlayerInfoProto? winner = gameState.playerInfoByConnectionId(gameState.gameStateProto.winnerPlayerId);
  if (winner == null) {
    // Winner already left the game; render a clean fallback banner without spamming warnings.
    context.font = 'bold ${_textSize}px "Trebuchet MS", Arial, sans-serif';
    const String fallback = "Game Over!";
    final double w = context.measureText(fallback).width;
    _drawCartoonText(context, fallback, width / 2 - w / 2, height / 4,
        fill: "#ffe04d", stroke: "#2b1600", strokeWidth: 6.5);
    _drawWinButtons(context, world, width, height, spriteIndex, imageIndex);
    context.restore();
    return;
  }
  LocalPlayerSprite? killerSprite = spriteIndex[winner.spriteId] as LocalPlayerSprite?;
  HTMLImageElement? img =
      killerSprite == null ? null : imageIndex.getImageById(killerSprite.imageId);
  context.font = 'bold ${_textSize}px "Trebuchet MS", Arial, sans-serif';
  String text = "${winner.name} you're winner!";
  final double textW = measureTextWidth(context, text);

  double messageLength = textW + (killerSprite?.size.x ?? 0.0);
  if (messageLength > width) {
    // OOps we are larger than screen. Reduce text size for next frame.
    _textSize -= 2;
  }
  double x = width / 2 - messageLength / 2;
  double y = height / 4;
  _drawCartoonText(context, text, x, y, fill: "#ffe04d", stroke: "#2b1600", strokeWidth: 6.5);

  if (killerSprite != null && img != null) {
    double frameWidth = (img.width / killerSprite.frames);
    context.drawImage(
        img,
        0, 0,
        frameWidth, img.height,
        x + textW + 8,  y - killerSprite.size.y - _textSize / 2,
        killerSprite.size.x * 2, killerSprite.size.y * 2);
  }
  _drawWinButtons(context, world, width, height, spriteIndex, imageIndex);
  context.restore();
}

/// Selects a spawn position for a player sprite of [playerSize] in [world].
Vec2 findPlayerSpawnPoint(
  WormWorld world, [
  Vec2? playerSize,
  PlayerInfoProto? spawningPlayer,
]) {
  return SpawnPointSelector.findForWorld(world, playerSize, spawningPlayer);
}

void drawKilledView(CanvasRenderingContext2D context,
    WormWorld world,
    int width, int height,
    LocalPlayerSprite player, SpriteIndex spriteIndex, ImageIndex imageIndex) {

  if (player.info.deaths == 0 && player.killer == null) {
    // Starting a new game: never show the scorescreen.
    // Joining an existing game: show for 1.0s then fade out over 0.5s.
    if (player.joinScoreScreenRemaining <= 0.0) {
      return;
    }
    final double fadeAlpha = (player.joinScoreScreenRemaining /
            LocalPlayerSprite.JOIN_SCORE_SCREEN_FADE_SECONDS)
        .clamp(0.0, 1.0);
    context.save();
    context.globalAlpha = fadeAlpha;
    context.fillStyle = "rgb(0, 0, 0, 0.65)".toJS;
    context.fillRect(0, 0, width, height);
    drawPlayerStats(context, world, width, height, spriteIndex, imageIndex, false, false);
    context.restore();
    return;
  }

  if (player.inGame()) {
    return;
  }
  // Let the killed player watch the KO pop unobstructed, show a light overlay
  // while zoomed out over the battlefield, then fade clear as the camera zooms
  // into the new spawn location.
  double overlayAlpha = 1.0;
  double backdropAlpha = 0.65;
  if (player.spawnIn <= LocalPlayerSprite.RESPAWN_TIME) {
    double deadElapsed = LocalPlayerSprite.RESPAWN_TIME - player.spawnIn;
    final double overlayStart = player.killedByMod == Mod.PENCIL_YETI
        ? PencilYetiProjectile.SWALLOW_DURATION + 0.5
        : 1.0;
    if (deadElapsed < overlayStart || deadElapsed > 5.5) {
      return;
    }
    double fadeIn = ((deadElapsed - overlayStart) / 0.6).clamp(0.0, 1.0);
    double fadeOut = ((5.5 - deadElapsed) / 0.9).clamp(0.0, 1.0);
    overlayAlpha = min(fadeIn, fadeOut);
    backdropAlpha = 0.30;
  }
  context.save();
  context.globalAlpha = overlayAlpha;
  context.fillStyle = "rgb(0, 0, 0, ${backdropAlpha.toStringAsFixed(2)})".toJS;
  context.fillRect(0, 0, width, height);
  drawPlayerStats(context, world, width, height, spriteIndex, imageIndex, false, false);
  PlayerInfoProto? killer = player.killer;
  if (killer == null) {
    context.restore();
    return;
  }
  final bool isSelfKill = killer == player.info;
  final Mod? killMod = player.killedByMod;
  final bool isKittenKill = killMod == Mod.KITTEN;

  // Build the playful Mod kill message instead of generic "You were killed by ...".
  String text = (player.killedByMessage != null &&
          player.killedByMessage!.isNotEmpty)
      ? player.killedByMessage!
      : (isSelfKill
          ? selfKillMessage(player.info.name, killMod ?? Mod.UNKNOWN)
          : killedMessage(player.info.name, killer.name, killMod ?? Mod.UNKNOWN));

  LocalPlayerSprite? killerSprite =
      spriteIndex[killer.spriteId] as LocalPlayerSprite?;
  HTMLImageElement? img = killerSprite == null
      ? null
      : imageIndex.getImageById(killerSprite.imageId);

  final double avatarW = killerSprite == null ? 0.0 : killerSprite.size.x * 1.75;
  final double avatarH = killerSprite == null ? 0.0 : killerSprite.size.y * 1.75;
  final double kittenW = isKittenKill ? 66.0 : 0.0;
  final double maxBannerW = max(240.0, width - 48.0);

  // Dynamically fit font size so longer mod messages never clip off-screen.
  int fontSize = 30;
  double textW = 0.0;
  while (fontSize >= 16) {
    context.font = 'bold ${fontSize}px "Trebuchet MS", Arial, sans-serif';
    textW = context.measureText(text).width.toDouble();
    final double totalW =
        textW + (avatarW > 0 ? avatarW + 14.0 : 0.0) + (kittenW > 0 ? kittenW + 12.0 : 0.0);
    if (totalW <= maxBannerW) {
      break;
    }
    fontSize -= 2;
  }

  final double totalW = textW +
      (avatarW > 0 ? avatarW + 14.0 : 0.0) +
      (kittenW > 0 ? kittenW + 12.0 : 0.0);
  final double startX = width / 2.0 - totalW / 2.0;
  final double y = height / 4.0;
  final double animTime =
      max(0.0, LocalPlayerSprite.RESPAWN_TIME - player.spawnIn);

  double cursorX = startX;

  // Kitten Easter Egg: draw a cute animated cartoon kitten right beside the mod message!
  if (isKittenKill) {
    _drawKittenEasterEgg(context, cursorX + kittenW * 0.5, y - 4.0, animTime);
    cursorX += kittenW + 12.0;
  }

  _drawCartoonText(
    context,
    text,
    cursorX,
    y,
    fill: isKittenKill ? "#ffe680" : "#fff7e0",
    stroke: "#181d26",
    strokeWidth: max(4.0, fontSize * 0.20),
  );
  cursorX += textW + 14.0;

  if (img != null && killerSprite != null) {
    double frameWidth = (img.width / killerSprite.frames);
    context.drawImage(
        img,
        0,
        0,
        frameWidth,
        img.height,
        cursorX,
        y - avatarH * 0.72,
        avatarW,
        avatarH);
  }
  final String? deathScoreText = player.deathScoreText;
  if (deathScoreText != null && deathScoreText.isNotEmpty) {
    int scoreFontSize = 18;
    double scoreW = 0.0;
    while (scoreFontSize >= 12) {
      context.font =
          'bold ${scoreFontSize}px "Trebuchet MS", Arial, sans-serif';
      scoreW = context.measureText(deathScoreText).width.toDouble();
      if (scoreW <= maxBannerW) {
        break;
      }
      scoreFontSize -= 1;
    }
    _drawCartoonText(
      context,
      deathScoreText,
      width / 2.0 - scoreW / 2.0,
      y + max(32.0, fontSize * 1.15),
      fill: "#ffd859",
      stroke: "#181d26",
      strokeWidth: max(3.0, scoreFontSize * 0.20),
    );
  }
  context.restore();
}

/// Adorable animated cartoon kitten easter egg shown on the death banner
/// whenever a player is knocked out by a runaway kitten (`Mod.KITTEN`).
void _drawKittenEasterEgg(
    CanvasRenderingContext2D ctx, double cx, double cy, double time) {
  ctx.save();
  ctx.translate(cx, cy);

  final double hop = sin(time * 9.0).abs() * -5.0;
  final double tailWag = sin(time * 12.0) * 4.5;
  final double earTwitch = sin(time * 7.5) * 0.08;

  // Subtle pastel glow halo behind the kitten!
  final CanvasGradient halo = ctx.createRadialGradient(0, 0, 4, 0, 0, 32);
  halo.addColorStop(0.0, "rgba(255, 224, 118, 0.55)");
  halo.addColorStop(1.0, "rgba(255, 224, 118, 0.0)");
  ctx.fillStyle = halo;
  ctx.beginPath();
  ctx.arc(0, 0, 32, 0, pi * 2.0);
  ctx.fill();

  ctx.translate(0, hop);

  // Cute swishing orange tabby tail!
  ctx.strokeStyle = "#1a1f2b".toJS;
  ctx.lineWidth = 6.5;
  ctx.lineCap = "round";
  ctx.beginPath();
  ctx.moveTo(12, 10);
  ctx.quadraticCurveTo(26, 4 + tailWag, 22, -10 + tailWag * 0.7);
  ctx.stroke();
  ctx.strokeStyle = "#ff9e3b".toJS;
  ctx.lineWidth = 3.8;
  ctx.stroke();

  // Plump sitting kitten body + white chest + tiny paws!
  ctx.fillStyle = "#ff9e3b".toJS;
  ctx.strokeStyle = "#1a1f2b".toJS;
  ctx.lineWidth = 2.4;
  ctx.beginPath();
  ctx.ellipse(0, 10, 14, 12, 0, 0, pi * 2.0);
  ctx.fill();
  ctx.stroke();

  ctx.fillStyle = "#fff5e0".toJS;
  ctx.beginPath();
  ctx.ellipse(0, 12, 7.5, 8.0, 0, 0, pi * 2.0);
  ctx.fill();

  for (final double px in const [-6.5, 6.5]) {
    ctx.fillStyle = "#ffffff".toJS;
    ctx.beginPath();
    ctx.ellipse(px, 19.5, 4.2, 2.8, 0, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
  }

  // Big adorable cartoon kitten head with twitching pointy ears!
  ctx.save();
  ctx.rotate(earTwitch);
  ctx.fillStyle = "#ff9e3b".toJS;
  ctx.strokeStyle = "#1a1f2b".toJS;
  ctx.lineWidth = 2.4;
  for (final double side in const [-1.0, 1.0]) {
    ctx.beginPath();
    ctx.moveTo(side * 4, -14);
    ctx.lineTo(side * 13.5, -26);
    ctx.lineTo(side * 15.5, -10);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    ctx.fillStyle = "#ff9eb8".toJS;
    ctx.beginPath();
    ctx.moveTo(side * 6.5, -14.5);
    ctx.lineTo(side * 12.2, -22.5);
    ctx.lineTo(side * 13.5, -12.0);
    ctx.closePath();
    ctx.fill();
    ctx.fillStyle = "#ff9e3b".toJS;
  }

  ctx.beginPath();
  ctx.ellipse(0, -6, 15.5, 13.0, 0, 0, pi * 2.0);
  ctx.fill();
  ctx.stroke();

  // Forehead tabby stripes!
  ctx.fillStyle = "#c45a12".toJS;
  ctx.fillRect(-1.5, -18.5, 3.0, 5.5);
  ctx.fillRect(-6.5, -17.0, 2.4, 4.5);
  ctx.fillRect(4.1, -17.0, 2.4, 4.5);

  // Big sparkling innocent kitten eyes!
  for (final double ex in const [-5.8, 5.8]) {
    ctx.fillStyle = "#7cf55c".toJS;
    ctx.beginPath();
    ctx.arc(ex, -7.0, 3.8, 0, pi * 2.0);
    ctx.fill();
    ctx.fillStyle = "#12151f".toJS;
    ctx.beginPath();
    ctx.arc(ex, -7.0, 2.3, 0, pi * 2.0);
    ctx.fill();
    ctx.fillStyle = "#ffffff".toJS;
    ctx.beginPath();
    ctx.arc(ex - 1.1, -8.3, 1.2, 0, pi * 2.0);
    ctx.fill();
  }

  // Pink nose, happy `:3` mouth & whiskers!
  ctx.fillStyle = "#ff789e".toJS;
  ctx.beginPath();
  ctx.moveTo(-2.2, -3.2);
  ctx.lineTo(2.2, -3.2);
  ctx.lineTo(0, -0.8);
  ctx.closePath();
  ctx.fill();

  ctx.strokeStyle = "#1a1f2b".toJS;
  ctx.lineWidth = 1.6;
  ctx.beginPath();
  ctx.arc(-2.5, -0.5, 2.5, 0.15 * pi, 0.9 * pi);
  ctx.stroke();
  ctx.beginPath();
  ctx.arc(2.5, -0.5, 2.5, 0.1 * pi, 0.85 * pi);
  ctx.stroke();

  ctx.lineWidth = 1.1;
  ctx.beginPath();
  ctx.moveTo(-10, -3);
  ctx.lineTo(-18, -4.5);
  ctx.moveTo(-10, -1);
  ctx.lineTo(-17.5, 1);
  ctx.moveTo(10, -3);
  ctx.lineTo(18, -4.5);
  ctx.moveTo(10, -1);
  ctx.lineTo(17.5, 1);
  ctx.stroke();
  ctx.restore();

  // Tiny comic speech bubble "meow!" floating above the kitten!
  ctx.fillStyle = "#ffffff".toJS;
  ctx.strokeStyle = "#1a1f2b".toJS;
  ctx.lineWidth = 1.8;
  ctx.beginPath();
  ctx.roundRect(-24, -44, 48, 16, 7.0.toJS);
  ctx.fill();
  ctx.stroke();
  ctx.fillStyle = "#ff5c8a".toJS;
  ctx.font = 'bold 10px "Trebuchet MS", Arial, sans-serif';
  ctx.textAlign = "center";
  ctx.textBaseline = "middle";
  ctx.fillText("meow! â™¥", 0, -35.8);

  ctx.restore();
}

