part of 'weapon_state.dart';

  void _drawWeaponIconAt(
    CanvasRenderingContext2D context,
    ImageIndex imageIndex,
    int index,
    num x,
    num y, [
    int tileSize = WeaponState.ICON_TILE_SIZE,
    HTMLImageElement? iconImages,
  ]) {
    if (index == WeaponState.SHARK_ICON_INDEX) {
      _drawSharkWeaponIcon(
          context, imageIndex, x.toDouble(), y.toDouble(), tileSize.toDouble());
      return;
    }
    if (index == WeaponState.DRAGON_ICON_INDEX) {
      _drawDragonWeaponIcon(
          context, x.toDouble(), y.toDouble(), tileSize.toDouble());
      return;
    }
    if (index == WeaponState.PENCIL_YETI_ICON_INDEX) {
      _drawPencilYetiWeaponIcon(context, x.toDouble(), y.toDouble(), tileSize.toDouble());
      return;
    }
    if (index == WeaponState.BLUEBOTTLE_ICON_INDEX) {
      _drawBluebottleWeaponIcon(
          context, x.toDouble(), y.toDouble(), tileSize.toDouble());
      return;
    }
    if (index == WeaponState.ANVIL_PORTAL_ICON_INDEX) {
      _drawAnvilPortalWeaponIcon(
          context, x.toDouble(), y.toDouble(), tileSize.toDouble());
      return;
    }
    if (index == Mod.PIGEON.iconIndex) {
      _drawDuckWeaponIcon(
          context, x.toDouble(), y.toDouble(), tileSize.toDouble());
      return;
    }
    if (index == WeaponState.FROG_LASH_ICON_INDEX) {
      _drawFrogLashWeaponIcon(
          context, x.toDouble(), y.toDouble(), tileSize.toDouble());
      return;
    }
    final HTMLImageElement sheet =
        iconImages ?? imageIndex.getImageByName("weapon_icons.png");
    if ((index + 1) * 128 <= sheet.width && sheet.height >= 128) {
      context.drawImage(sheet,
          index * 128, 0, 128, 128,
          x, y,
          tileSize, tileSize);
    } else {
      context.save();
      context.fillStyle = "#424b54".toJS;
      context.beginPath();
      context.roundRect(x, y, tileSize, tileSize, 10.0.toJS);
      context.fill();
      context.restore();
    }
  }

void _drawDuckWeaponIcon(
    CanvasRenderingContext2D context, double x, double y, double size) {
  final double cx = x + size * 0.5;
  final double cy = y + size * 0.5;
  final double r = size * 0.44;
  context.save();
  final CanvasGradient bg =
      context.createRadialGradient(cx, cy - r * 0.25, 2.0, cx, cy, r);
  bg.addColorStop(0.0, "#7fd8ff");
  bg.addColorStop(1.0, "#1c5a96");
  context.fillStyle = bg;
  context.strokeStyle = "#ffe97a".toJS;
  context.lineWidth = max(1.5, size * 0.045);
  context.beginPath();
  context.arc(cx, cy, r, 0.0, pi * 2.0);
  context.fill();
  context.stroke();

  context.translate(cx, cy);
  final double s = size / 64.0;
  context.scale(s, s);
  context.lineJoin = "round";
  context.strokeStyle = "#161a24".toJS;
  context.lineWidth = 2.0;

  // Mallard duck body.
  context.fillStyle = "#8c6244".toJS;
  context.beginPath();
  context.ellipse(-3.5, 4.5, 13.0, 8.5, -0.1, 0.0, pi * 2.0);
  context.fill();
  context.stroke();

  // Wing.
  context.fillStyle = "#6e4b33".toJS;
  context.beginPath();
  context.ellipse(-5.0, 2.5, 7.5, 4.2, -0.35, 0.0, pi * 2.0);
  context.fill();
  context.stroke();

  // Emerald-green head + white neck ring.
  context.fillStyle = "#1f8f54".toJS;
  context.beginPath();
  context.arc(8.5, -7.5, 7.5, 0.0, pi * 2.0);
  context.fill();
  context.stroke();

  context.strokeStyle = "#ffffff".toJS;
  context.lineWidth = 2.2;
  context.beginPath();
  context.moveTo(2.5, -1.5);
  context.quadraticCurveTo(8.0, 0.2, 13.2, -2.5);
  context.stroke();

  // Wide orange duck bill.
  context.fillStyle = "#ff9a1f".toJS;
  context.strokeStyle = "#161a24".toJS;
  context.lineWidth = 1.9;
  context.beginPath();
  context.moveTo(14.5, -8.0);
  context.quadraticCurveTo(24.5, -8.2, 23.8, -5.0);
  context.quadraticCurveTo(23.2, -2.2, 14.2, -3.5);
  context.closePath();
  context.fill();
  context.stroke();

  // Eye.
  context.fillStyle = "#ffffff".toJS;
  context.beginPath();
  context.arc(10.5, -9.5, 2.1, 0.0, pi * 2.0);
  context.fill();
  context.fillStyle = "#161a24".toJS;
  context.beginPath();
  context.arc(11.1, -9.5, 1.0, 0.0, pi * 2.0);
  context.fill();

  // Dropping egg below the duck!
  context.fillStyle = "#fff5db".toJS;
  context.lineWidth = 1.8;
  context.beginPath();
  context.ellipse(-2.0, 18.0, 4.5, 5.8, 0.0, 0.0, pi * 2.0);
  context.fill();
  context.stroke();

  context.restore();
}

void _drawSharkWeaponIcon(CanvasRenderingContext2D context,
      ImageIndex imgIdx, double x, double y, double size) {
    final double cx = x + size * 0.5;
    final double cy = y + size * 0.5;
    final double r = size * 0.44;
    context.save();
    final CanvasGradient bg =
        context.createRadialGradient(cx, cy - r * 0.25, 2.0, cx, cy, r);
    bg.addColorStop(0.0, "#66e8ff");
    bg.addColorStop(1.0, "#0e4d78");
    context.fillStyle = bg;
    context.strokeStyle = "#ffe97a".toJS;
    context.lineWidth = max(1.5, size * 0.045);
    context.beginPath();
    context.arc(cx, cy, r, 0.0, pi * 2.0);
    context.fill();
    context.stroke();

    final int? sharkId = imgIdx.imageByName["shark.png"];
    if (sharkId != null && sharkId >= 0 && sharkId < imgIdx.images.length) {
      final HTMLImageElement sharkImg = imgIdx.getImageById(sharkId);
      if (sharkImg.width > 0 && sharkImg.height > 0) {
        final double srcW = HunterSharkProjectile.frameWidthForImage(sharkImg);
        final double drawW = size * 0.84;
        final double drawH = drawW * (sharkImg.height / srcW);
        context.drawImage(
          sharkImg,
          0,
          0,
          srcW,
          sharkImg.height,
          cx - drawW * 0.5,
          cy - drawH * 0.5,
          drawW,
          drawH,
        );
      }
    }
    context.restore();
  }

void _drawDragonWeaponIcon(
      CanvasRenderingContext2D context, double x, double y, double size) {
    final double cx = x + size * 0.5;
    final double cy = y + size * 0.5;
    final double r = size * 0.44;
    context.save();
    final CanvasGradient bg =
        context.createRadialGradient(cx + r * 0.15, cy, 2.0, cx, cy, r);
    bg.addColorStop(0.0, "#fb923c");
    bg.addColorStop(0.55, "#b91c1c");
    bg.addColorStop(1.0, "#450a0a");
    context.fillStyle = bg;
    context.strokeStyle = "#ffe97a".toJS;
    context.lineWidth = max(1.5, size * 0.045);
    context.beginPath();
    context.arc(cx, cy, r, 0.0, pi * 2.0);
    context.fill();
    context.stroke();

    // Clip artwork inside the badge.
    context.beginPath();
    context.arc(cx, cy, r * 0.94, 0.0, pi * 2.0);
    context.clip();

    // Normalized coordinate space centered on (cx, cy), scaled by s.
    context.translate(cx, cy);
    final double s = size / 64.0;
    context.scale(s, s);

    // Blazing fire breath cone shooting from dragon jaws to the right!
    final CanvasGradient flameGrad = context.createLinearGradient(-2, 2, 26, 0);
    flameGrad.addColorStop(0.0, "#fef08a");
    flameGrad.addColorStop(0.45, "#f97316");
    flameGrad.addColorStop(1.0, "#dc2626");
    context.fillStyle = flameGrad;
    context.beginPath();
    context.moveTo(-2, 0);
    context.quadraticCurveTo(10, -10, 26, -7);
    context.quadraticCurveTo(18, -1, 27, 3);
    context.quadraticCurveTo(16, 8, 23, 13);
    context.quadraticCurveTo(8, 12, -2, 6);
    context.closePath();
    context.fill();

    // White-hot inner flame tongue.
    context.fillStyle = "#fffbeb".toJS;
    context.beginPath();
    context.moveTo(-1, 2);
    context.quadraticCurveTo(8, -2, 16, 1);
    context.quadraticCurveTo(8, 6, -1, 4);
    context.closePath();
    context.fill();

    // Dragon swept golden horns.
    context.fillStyle = "#fde047".toJS;
    context.strokeStyle = "#1e1b18".toJS;
    context.lineWidth = 1.6;
    context.beginPath();
    context.moveTo(-14, -10);
    context.lineTo(-24, -22);
    context.lineTo(-9, -14);
    context.closePath();
    context.fill();
    context.stroke();

    // Dragon head & open jaws (crimson-red scales).
    context.fillStyle = "#ef4444".toJS;
    context.beginPath();
    context.moveTo(-22, 16);
    context.quadraticCurveTo(-24, -6, -12, -14);
    context.quadraticCurveTo(-2, -16, 4, -7);
    context.lineTo(1, -2);
    context.lineTo(-8, 1);
    context.lineTo(2, 8);
    context.quadraticCurveTo(-6, 15, -14, 14);
    context.closePath();
    context.fill();
    context.stroke();

    // White fangs & fierce glowing yellow eye.
    context.fillStyle = "#ffffff".toJS;
    context.beginPath();
    context.moveTo(-2, -3);
    context.lineTo(0, 1);
    context.lineTo(2, -3);
    context.closePath();
    context.fill();

    context.fillStyle = "#fde047".toJS;
    context.beginPath();
    context.ellipse(-9, -7, 3.2, 2.0, -0.3, 0, pi * 2.0);
    context.fill();
    context.fillStyle = "#111827".toJS;
    context.beginPath();
    context.arc(-8.5, -7, 1.1, 0, pi * 2.0);
    context.fill();

    context.restore();
  }

void _drawBluebottleWeaponIcon(
      CanvasRenderingContext2D context, double x, double y, double size) {
    final double cx = x + size * 0.5;
    final double cy = y + size * 0.5;
    final double r = size * 0.44;
    context.save();
    final CanvasGradient bg =
        context.createRadialGradient(cx, cy - r * 0.2, 2.0, cx, cy, r);
    bg.addColorStop(0.0, "#38bdf8");
    bg.addColorStop(0.55, "#1d4ed8");
    bg.addColorStop(1.0, "#0f172a");
    context.fillStyle = bg;
    context.strokeStyle = "#7dd3fc".toJS;
    context.lineWidth = max(1.5, size * 0.045);
    context.beginPath();
    context.arc(cx, cy, r, 0.0, pi * 2.0);
    context.fill();
    context.stroke();

    context.beginPath();
    context.arc(cx, cy, r * 0.94, 0.0, pi * 2.0);
    context.clip();

    context.translate(cx, cy);
    final double s = size / 64.0;
    context.scale(s, s);

    // Trailing blue-violet tentacles with dark contrast outlines.
    context.lineCap = "round";
    for (int i = -2; i <= 2; i++) {
      final double bx = i * 5.2;
      context.strokeStyle = "#081229".toJS;
      context.lineWidth = i == 0 ? 4.0 : 3.2;
      context.beginPath();
      context.moveTo(bx, 2);
      context.quadraticCurveTo(bx + (i.isEven ? 3 : -3), 12, bx + i * 1.2, 22);
      context.stroke();

      context.strokeStyle = i.isEven ? "#38bdf8".toJS : "#c084fc".toJS;
      context.lineWidth = i == 0 ? 2.2 : 1.6;
      context.beginPath();
      context.moveTo(bx, 2);
      context.quadraticCurveTo(bx + (i.isEven ? 3 : -3), 12, bx + i * 1.2, 22);
      context.stroke();
    }

    // Translucent high-contrast bluebottle dome.
    final CanvasGradient bellGrad =
        context.createRadialGradient(-4, -10, 2, 0, -4, 18);
    bellGrad.addColorStop(0.0, "#a5f3fc");
    bellGrad.addColorStop(0.5, "#0ea5e9");
    bellGrad.addColorStop(1.0, "#1e3a8a");
    context.fillStyle = bellGrad;
    context.strokeStyle = "#081229".toJS;
    context.lineWidth = 2.2;
    context.beginPath();
    context.arc(0, -3, 15, pi, 0.0, false);
    context.quadraticCurveTo(15, 5, 10, 5);
    context.quadraticCurveTo(5, 2, 0, 5);
    context.quadraticCurveTo(-5, 2, -10, 5);
    context.quadraticCurveTo(-15, 5, -15, -3);
    context.closePath();
    context.fill();
    context.stroke();

    // Top sail crest with dark outline.
    context.fillStyle = "#c026d3".toJS;
    context.strokeStyle = "#081229".toJS;
    context.lineWidth = 1.8;
    context.beginPath();
    context.ellipse(0, -17, 9, 4.0, -0.1, 0, pi * 2.0);
    context.fill();
    context.stroke();

    // Crisp cartoon eyes matching the BluebottleProjectile.
    for (final double ex in <double>[-4.6, 4.6]) {
      context.fillStyle = "#ffffff".toJS;
      context.strokeStyle = "#081229".toJS;
      context.lineWidth = 1.4;
      context.beginPath();
      context.ellipse(ex, -4.2, 2.7, 3.3, 0.0, 0, pi * 2.0);
      context.fill();
      context.stroke();

      context.fillStyle = "#081229".toJS;
      context.beginPath();
      context.arc(ex + 0.4, -3.9, 1.4, 0, pi * 2.0);
      context.fill();

      context.fillStyle = "#ffffff".toJS;
      context.beginPath();
      context.arc(ex - 0.3, -4.9, 0.65, 0, pi * 2.0);
      context.fill();
    }

    // Glossy highlight bubble.
    context.fillStyle = "rgba(255, 255, 255, 0.9)".toJS;
    context.beginPath();
    context.ellipse(-6.5, -11.0, 3.4, 1.7, -0.45, 0, pi * 2.0);
    context.fill();

    context.restore();
  }

  void _drawPencilYetiWeaponIcon(
      CanvasRenderingContext2D context, double x, double y, double tileSize) {
    final double scale = tileSize / WeaponState.ICON_TILE_SIZE;
    context.save();
    context.translate(x + tileSize * 0.5, y + tileSize * 0.5);
    context.scale(scale, scale);
    context.rotate(-0.68);

    // Bold diagonal #2 wooden pencil centered in the icon tile.
    // Graphite tip.
    context.fillStyle = "#1f2430".toJS;
    context.beginPath();
    context.moveTo(-25, 0);
    context.lineTo(-18, -4.5);
    context.lineTo(-18, 4.5);
    context.closePath();
    context.fill();

    // Wood cone.
    context.fillStyle = "#f2c68d".toJS;
    context.strokeStyle = "#2b2d42".toJS;
    context.lineWidth = 1.6;
    context.beginPath();
    context.moveTo(-18, -4.5);
    context.lineTo(-8, -7.5);
    context.lineTo(-8, 7.5);
    context.lineTo(-18, 4.5);
    context.closePath();
    context.fill();
    context.stroke();

    // Yellow hexagonal shaft + highlight stripe.
    context.fillStyle = "#ffd13b".toJS;
    context.beginPath();
    context.rect(-8, -7.5, 25, 15);
    context.fill();
    context.stroke();
    context.fillStyle = "#ffe885".toJS;
    context.fillRect(-7, -5.5, 23, 3.5);

    // Silver ferrule + pink eraser.
    context.fillStyle = "#cfd8e3".toJS;
    context.beginPath();
    context.rect(17, -7.5, 6, 15);
    context.fill();
    context.stroke();

    context.fillStyle = "#ff7aa8".toJS;
    context.beginPath();
    context.roundRect(23, -7, 7, 14, 3.0.toJS);
    context.fill();
    context.stroke();

    context.restore();
  }

  void _drawAnvilPortalWeaponIcon(
      CanvasRenderingContext2D context, double x, double y, double size) {
    final double cx = x + size * 0.5;
    final double cy = y + size * 0.5;
    context.save();
    context.translate(cx, cy);
    final double s = (size / 64.0) * 1.45;
    context.scale(s, s);

    // Bold cartoon iron anvil centered in the icon tile.
    context.fillStyle = "#475569".toJS;
    context.strokeStyle = "#0f172a".toJS;
    context.lineWidth = 1.9;
    context.lineJoin = "round";
    context.beginPath();
    context.moveTo(-16, -5);
    context.lineTo(-7, -9);
    context.lineTo(13, -9);
    context.lineTo(13, -3.5);
    context.quadraticCurveTo(7, -2.5, 7, 4.5);
    context.lineTo(13, 8);
    context.lineTo(13, 11.5);
    context.lineTo(-12, 11.5);
    context.lineTo(-12, 8);
    context.lineTo(-6, 4.5);
    context.quadraticCurveTo(-5.5, -2.0, -16, -5);
    context.closePath();
    context.fill();
    context.stroke();

    // Metallic bevel highlight along the top face.
    context.strokeStyle = "#e2e8f0".toJS;
    context.lineWidth = 1.5;
    context.beginPath();
    context.moveTo(-13, -5.5);
    context.lineTo(-6.8, -7.4);
    context.lineTo(11.5, -7.4);
    context.stroke();

    context.restore();
  }

  void _drawFrogLashWeaponIcon(
      CanvasRenderingContext2D context, double x, double y, double size) {
    context.save();
    final double cx = x + size * 0.5;
    final double cy = y + size * 0.5;
    context.translate(cx, cy);
    final double s = (size / 64.0) * 1.35;
    context.scale(s, s);

    // Green frog snout / lips matching the gun muzzle attachment.
    context.fillStyle = "#34c759".toJS;
    context.strokeStyle = "#14532d".toJS;
    context.lineWidth = 2.0;
    context.beginPath();
    context.ellipse(-8.0, 3.0, 12.0, 10.0, 0.0, 0.0, pi * 2.0);
    context.fill();
    context.stroke();

    // Open dark mouth cavity on the right side of the snout.
    context.fillStyle = "#4a0e24".toJS;
    context.beginPath();
    context.ellipse(-2.5, 4.0, 6.5, 5.2, 0.0, 0.0, pi * 2.0);
    context.fill();

    // Frog eye bump on top of the snout.
    context.fillStyle = "#34c759".toJS;
    context.beginPath();
    context.arc(-10.5, -7.0, 5.4, 0.0, pi * 2.0);
    context.fill();
    context.stroke();
    context.fillStyle = "#fde047".toJS;
    context.beginPath();
    context.arc(-10.5, -7.0, 3.4, 0.0, pi * 2.0);
    context.fill();
    context.fillStyle = "#0f172a".toJS;
    context.beginPath();
    context.arc(-9.6, -7.0, 1.6, 0.0, pi * 2.0);
    context.fill();

    // Pink tongue lashing straight out of the mouth to the right.
    context.lineCap = "round";
    context.strokeStyle = "#7a1638".toJS;
    context.lineWidth = 7.2;
    context.beginPath();
    context.moveTo(-1.0, 4.0);
    context.lineTo(17.5, 4.0);
    context.stroke();

    context.strokeStyle = "#ff6fa3".toJS;
    context.lineWidth = 4.4;
    context.beginPath();
    context.moveTo(-1.0, 4.0);
    context.lineTo(17.5, 4.0);
    context.stroke();

    context.fillStyle = "#ff4d8d".toJS;
    context.strokeStyle = "#7a1638".toJS;
    context.lineWidth = 1.8;
    context.beginPath();
    context.arc(17.5, 4.0, 4.6, 0.0, pi * 2.0);
    context.fill();
    context.stroke();

    context.restore();
  }
