part of 'weapon_state.dart';

extension WeaponStateHud on WeaponState {
  _drawIconImageAt(CanvasRenderingContext2D context,
      HTMLImageElement iconImages, int index, num x, num y,
      [int tileSize = WeaponState.ICON_TILE_SIZE]) {
    WeaponState.drawWeaponIconAt(
        context, world.imageIndex(), index, x, y, tileSize, iconImages);
  }

  _drawChangeTime(CanvasRenderingContext2D context,
      HTMLImageElement iconImages, Point<int> buttonCenter) {
    final List<int> gridWeapons = _gridWeaponIndices();
    context.save();
    if (gridWeapons.isNotEmpty) {
      final _WeaponGridLayout layout =
          _computeGridLayout(buttonCenter, gridWeapons.length);

      // Compact dark-glass grid panel.
      context.fillStyle = "rgba(14, 20, 32, 0.88)".toJS;
      context.strokeStyle = "rgba(255, 233, 122, 0.65)".toJS;
      context.lineWidth = 2.0;
      context.beginPath();
      context.roundRect(
          layout.left, layout.top, layout.width, layout.height, 14.0.toJS);
      context.fill();
      context.stroke();

      for (int i = 0; i < gridWeapons.length; i++) {
        final int weaponIdx = gridWeapons[i];
        final bool isSelected = weaponIdx == selectedWeaponIndex;
        final int col = i % layout.cols;
        final int row = i ~/ layout.cols;
        final double tileX =
            layout.left + WeaponState.GRID_PAD + col * (WeaponState.GRID_TILE_SIZE + WeaponState.GRID_GAP);
        final double tileY =
            layout.top + WeaponState.GRID_PAD + row * (WeaponState.GRID_TILE_SIZE + WeaponState.GRID_GAP);

        context.fillStyle = (isSelected
                ? "rgba(72, 92, 132, 0.96)"
                : "rgba(34, 46, 68, 0.85)")
            .toJS;
        context.beginPath();
        context.roundRect(
            tileX, tileY, WeaponState.GRID_TILE_SIZE, WeaponState.GRID_TILE_SIZE, 10.0.toJS);
        context.fill();
        if (isSelected) {
          context.strokeStyle = "#ffe97a".toJS;
          context.lineWidth = 2.4;
          context.stroke();
        }

        _drawIconImageAt(
          context,
          iconImages,
          weapons[weaponIdx].iconIndex,
          tileX,
          tileY,
          WeaponState.GRID_TILE_SIZE,
        );
        _drawWheelClipBadge(
          context,
          weapons[weaponIdx],
          tileX,
          tileY,
          isSelected,
          tileSize: WeaponState.GRID_TILE_SIZE,
        );
      }

      // Draw the currently selected weapon's name cleanly below the grid.
      context.font = 'bold 16px "Trebuchet MS", Arial, sans-serif';
      final String selectedWeaponName = weapons[selectedWeaponIndex].name;
      final double selectedWeaponW =
          measureTextWidth(context, selectedWeaponName);
      final double textX =
          layout.left + (layout.width - selectedWeaponW) * 0.5;
      final double rawTextY = layout.top + layout.height + 18.0;
      final double textY = rawTextY > _viewportHeight() - 4.0
          ? max(16.0, layout.top - 8.0)
          : rawTextY;
      context.lineJoin = "round";
      context.strokeStyle = "#161b24".toJS;
      context.lineWidth = 4.0;
      context.strokeText(selectedWeaponName, textX, textY);
      context.fillStyle = "#ffe97a".toJS;
      context.fillText(selectedWeaponName, textX, textY);
    }
    context.restore();
  }

  /// Draws a compact cartoon clip-size pill badge (`shotsLeft/shotsPerClip`
  /// plus a slim ammo/reload bar) at the bottom of each weapon wheel tile.
  void _drawWheelClipBadge(
    CanvasRenderingContext2D context,
    Weapon weapon,
    double tileX,
    double tileY,
    bool isSelected, {
    int tileSize = WeaponState.ICON_TILE_SIZE,
  }) {
    final int maxShots = weapon.shotsPerClip;
    if (maxShots <= 0) return;

    final bool isReloading = weapon.reloading();
    final int remaining = isReloading ? 0 : weapon.shotsLeft.clamp(0, maxShots);
    final double frac = isReloading
        ? (weapon.reloadTime > 0
            ? (1.0 - weapon.untilReload / weapon.reloadTime).clamp(0.0, 1.0)
            : 0.0)
        : (remaining / maxShots).clamp(0.0, 1.0);
    final bool isLow = !isReloading && (remaining == 1 || frac <= 0.25);

    final String label = isReloading
        ? "${max(0.0, weapon.untilReload).toStringAsFixed(1)}s"
        : "$remaining/$maxShots";

    context.save();
    context.globalAlpha = isSelected ? 1.0 : 0.86;
    context.font = 'bold 10px "Trebuchet MS", Arial, sans-serif';
    final double textW = measureTextWidth(context, label);
    final double pillW = max(32.0, min(tileSize - 4.0, textW + 12.0));
    const double pillH = 17.0;
    final double pillX = tileX + (tileSize - pillW) * 0.5;
    final double pillY = tileY + tileSize - pillH - 2.0;
    const double radius = 6.5;

    // Dark cartoon capsule background.
    context.fillStyle = "rgba(18, 25, 38, 0.90)".toJS;
    context.beginPath();
    context.roundRect(pillX, pillY, pillW, pillH, radius.toJS);
    context.fill();

    // Slim bottom ammo / reload progress bar clipped inside the pill.
    const double barH = 3.5;
    final double barX = pillX + 3.0;
    final double barY = pillY + pillH - barH - 2.0;
    final double barW = pillW - 6.0;
    context.fillStyle = "rgba(255, 255, 255, 0.14)".toJS;
    context.beginPath();
    context.roundRect(barX, barY, barW, barH, 2.0.toJS);
    context.fill();

    if (frac > 0.0) {
      context.fillStyle = (isReloading
              ? "#5ce8ff"
              : (isLow ? "#ff6e48" : "#ffe252"))
          .toJS;
      context.beginPath();
      context.roundRect(barX, barY, max(2.0, barW * frac), barH, 2.0.toJS);
      context.fill();
    }

    // Crisp comic border (gold highlight on the currently selected weapon).
    context.strokeStyle = (isSelected
            ? "#ffe97a"
            : (isReloading ? "#5ce8ff" : "#3a4a61"))
        .toJS;
    context.lineWidth = isSelected ? 1.8 : 1.3;
    context.beginPath();
    context.roundRect(pillX, pillY, pillW, pillH, radius.toJS);
    context.stroke();

    // Centered bold ammo text.
    context.textAlign = "center";
    context.textBaseline = "middle";
    context.fillStyle = (isReloading
            ? "#9ef4ff"
            : (isLow
                ? "#ff9675"
                : (remaining >= maxShots ? "#fff29e" : "#ffffff")))
        .toJS;
    context.fillText(label, pillX + pillW * 0.5, pillY + 7.2);

    context.restore();
  }


  _drawWeaponHelper(CanvasRenderingContext2D context, Point<int> center, bool drawCurrentWeapon) {
    if (!owner.inGame() || world.network().getGameState().hasWinner()) {
      return;
    }
    HTMLImageElement iconImages = world.imageIndex().getImageByName("weapon_icons.png");
    if (changeTime > 0 && owner.drawWeaponHelpers()) {
      _drawChangeTime(context, iconImages, center);
    }
    if (drawCurrentWeapon) {
      if (changeTime <= 0) {
        context.globalAlpha = 0.3;
      }
      _drawIconImageAt(context, iconImages,
          weapons[selectedWeaponIndex].iconIndex,  center.x  -WeaponState.ICON_SIZE_HALF,  center.y -WeaponState.ICON_SIZE_HALF);
      context.globalAlpha = 1.0;
    }
    if (isRouletteActive && owner.drawWeaponHelpers()) {
      _drawMysteryRouletteHud(context, iconImages);
    }
  }

  /// Draws a Mario Kart-style spinning weapon roulette box in upper-center
  /// screen space, followed by a celebratory winner pop & one-time clip banner!
  void _drawMysteryRouletteHud(
      CanvasRenderingContext2D context, HTMLImageElement iconImages) {
    final List<int> mystery = mysteryWeaponIndices();
    if (mystery.isEmpty || _rouletteTargetWeaponIndex < 0) {
      return;
    }
    final int vw = _viewportWidth();
    final int vh = _viewportHeight();
    final double cx = (vw > 0 ? vw : 800) * 0.5;
    final double cy = max(92.0, (vh > 0 ? vh : 600) * 0.24);
    const double boxSize = 96.0;
    const double halfBox = boxSize * 0.5;

    final bool revealing = isRouletteRevealing;
    final BingoTier bingo = revealing ? _rouletteBingoTier : BingoTier.none;
    final bool isSuper = bingo == BingoTier.superBingo;
    double scale = 1.0;
    double alpha = 1.0;
    if (revealing) {
      final double elapsed =
          _rouletteRevealTotalDuration - _rouletteRevealRemaining;
      if (elapsed < 0.42) {
        final double u = (elapsed / 0.42).clamp(0.0, 1.0);
        final double popAmp = isSuper ? 0.48 : 0.32;
        scale = 1.0 + popAmp * sin(u * pi);
      } else if (isSuper) {
        scale = 1.06 + 0.05 * sin(_laserTime * 14.0);
      }
      if (_rouletteRevealRemaining < 0.28) {
        alpha = (_rouletteRevealRemaining / 0.28).clamp(0.0, 1.0);
      }
    }

    context.save();
    context.globalAlpha = alpha;
    context.translate(cx, cy);
    context.scale(scale, scale);

    // 1. Radiant rotating comic sunburst rays (+ double shockwave ring on Superbingo!).
    if (isSuper) {
      final double elapsed =
          _rouletteRevealTotalDuration - _rouletteRevealRemaining;
      final double ringT = (elapsed / 1.1).clamp(0.0, 1.0);
      if (ringT < 1.0) {
        context.strokeStyle =
            "rgba(255, 240, 110, ${(1.0 - ringT) * 0.85 * alpha})".toJS;
        context.lineWidth = 4.5 * (1.0 - ringT) + 1.0;
        context.beginPath();
        context.arc(0, 0, 52.0 + ringT * 88.0, 0, pi * 2);
        context.stroke();

        context.strokeStyle =
            "rgba(90, 245, 255, ${(1.0 - ringT) * 0.72 * alpha})".toJS;
        context.lineWidth = 3.0 * (1.0 - ringT) + 0.8;
        context.beginPath();
        context.arc(0, 0, 38.0 + ringT * 68.0, 0, pi * 2);
        context.stroke();
      }
    }

    context.save();
    context.rotate(_laserTime * (isSuper ? 3.8 : (revealing ? 2.4 : 4.2)));
    final int rayCount = isSuper ? 16 : 12;
    for (int i = 0; i < rayCount; i++) {
      final double a0 = (i / rayCount) * pi * 2;
      final double a1 = a0 + (isSuper ? 0.16 : 0.19);
      final double rLen =
          (isSuper ? 104.0 : (revealing ? 84.0 : 68.0)) +
              (i.isEven ? 12.0 : 0.0);
      String rayFill;
      if (isSuper) {
        const List<String> rainbowRays = <String>[
          "rgba(255, 236, 96, 0.55)",
          "rgba(92, 244, 255, 0.48)",
          "rgba(255, 112, 232, 0.48)",
          "rgba(116, 255, 148, 0.48)",
        ];
        rayFill = rainbowRays[i % rainbowRays.length];
      } else if (revealing) {
        rayFill = i.isEven
            ? "rgba(255, 232, 92, 0.45)"
            : "rgba(255, 126, 226, 0.32)";
      } else {
        rayFill = i.isEven
            ? "rgba(96, 236, 255, 0.30)"
            : "rgba(218, 122, 255, 0.26)";
      }
      context.fillStyle = rayFill.toJS;
      context.beginPath();
      context.moveTo(0, 0);
      context.arc(0, 0, rLen, a0, a1);
      context.closePath();
      context.fill();
    }
    context.restore();

    // 2. Drop shadow + glossy deep arcade item-box body.
    context.fillStyle = "rgba(8, 12, 24, 0.55)".toJS;
    context.beginPath();
    context.roundRect(
        -halfBox + 3.0, -halfBox + 4.5, boxSize, boxSize, 18.0.toJS);
    context.fill();

    final CanvasGradient boxGrad =
        context.createLinearGradient(0, -halfBox, 0, halfBox);
    if (revealing) {
      boxGrad.addColorStop(0.0, "#47256e");
      boxGrad.addColorStop(0.5, "#281748");
      boxGrad.addColorStop(1.0, "#160d2b");
    } else {
      boxGrad.addColorStop(0.0, "#253966");
      boxGrad.addColorStop(1.0, "#121b33");
    }
    context.fillStyle = boxGrad;
    context.beginPath();
    context.roundRect(-halfBox, -halfBox, boxSize, boxSize, 18.0.toJS);
    context.fill();

    // 3. Clipped interior slot reel (vertical scrolling icons while spinning;
    //    locked glowing winner icon when revealed!).
    context.save();
    context.beginPath();
    context.roundRect(
        -halfBox + 6.0, -halfBox + 6.0, boxSize - 12.0, boxSize - 12.0, 13.0.toJS);
    context.clip();

    if (revealing) {
      final Weapon won = weapons[_rouletteTargetWeaponIndex];
      final CanvasGradient glow =
          context.createRadialGradient(0, 0, 4.0, 0, 0, halfBox);
      glow.addColorStop(0.0, "rgba(255, 240, 128, 0.55)");
      glow.addColorStop(1.0, "rgba(255, 240, 128, 0.0)");
      context.fillStyle = glow;
      context.fillRect(-halfBox, -halfBox, boxSize, boxSize);

      _drawIconImageAt(
        context,
        iconImages,
        won.iconIndex,
        -WeaponState.ICON_SIZE_HALF,
        -WeaponState.ICON_SIZE_HALF,
      );
    } else {
      final int n = mystery.length;
      final int targetPos = max(0, mystery.indexOf(_rouletteTargetWeaponIndex));
      final int baseStep = _rouletteVisualPhase.floor();
      final double frac = _rouletteVisualPhase - baseStep;
      const double slotStride = 74.0;

      for (int offset = -1; offset <= 1; offset++) {
        final int stepIdx = baseStep + offset;
        final int rem = WeaponState.ROULETTE_TOTAL_STEPS - stepIdx;
        final int wIdx = mystery[((targetPos - (rem % n)) + n) % n];
        final double yCenter = (offset - frac) * slotStride;
        context.globalAlpha =
            alpha * (1.0 - (yCenter.abs() / (slotStride * 1.15)).clamp(0.0, 0.55));
        _drawIconImageAt(
          context,
          iconImages,
          weapons[wIdx].iconIndex,
          -WeaponState.ICON_SIZE_HALF,
          yCenter - WeaponState.ICON_SIZE_HALF,
        );
      }
      context.globalAlpha = alpha;
    }
    context.restore();

    // 4. Crisp outer dark ink border + rainbow/gold Mario Kart inner rim!
    context.strokeStyle = "#0e1322".toJS;
    context.lineWidth = 4.5;
    context.beginPath();
    context.roundRect(-halfBox, -halfBox, boxSize, boxSize, 18.0.toJS);
    context.stroke();

    final CanvasGradient rimGrad =
        context.createLinearGradient(-halfBox, -halfBox, halfBox, halfBox);
    if (revealing) {
      rimGrad.addColorStop(0.0, "#fff49c");
      rimGrad.addColorStop(0.5, "#ffcf40");
      rimGrad.addColorStop(1.0, "#ff7ae6");
    } else {
      rimGrad.addColorStop(0.0, "#5ef2ff");
      rimGrad.addColorStop(0.5, "#ffe45e");
      rimGrad.addColorStop(1.0, "#ff73d0");
    }
    context.strokeStyle = rimGrad;
    context.lineWidth = 3.0;
    context.beginPath();
    context.roundRect(
        -halfBox + 2.0, -halfBox + 2.0, boxSize - 4.0, boxSize - 4.0, 16.0.toJS);
    context.stroke();

    // 5. Celebratory sparkle stars on winner reveal (extra lush for Superbingo)!
    if (revealing) {
      final double elapsed =
          _rouletteRevealTotalDuration - _rouletteRevealRemaining;
      final double burstT =
          (elapsed / _rouletteRevealTotalDuration).clamp(0.0, 1.0);
      final int starCount = isSuper ? 14 : 8;
      for (int i = 0; i < starCount; i++) {
        final double a = (i / starCount) * pi * 2 + burstT * (isSuper ? 2.0 : 1.2);
        final double dist =
            (isSuper ? 60.0 : 54.0) + burstT * (isSuper ? 40.0 : 26.0) + (i.isEven ? 6.0 : 0.0);
        final double sx = cos(a) * dist;
        final double sy = sin(a) * dist;
        final double sr =
            ((isSuper ? 7.6 : 6.0) - burstT * 3.0).clamp(2.2, 8.0);
        context.save();
        context.translate(sx, sy);
        context.rotate(burstT * 4.5);
        final String starColor = isSuper
            ? (const <String>["#ffe96b", "#7df9ff", "#ff85f2", "#7dff9b"])[i % 4]
            : (i.isEven ? "#ffe96b" : "#7df9ff");
        context.fillStyle = starColor.toJS;
        context.beginPath();
        for (int p = 0; p < 8; p++) {
          final double pa = p * pi / 4.0;
          final double pr = p.isEven ? sr : sr * 0.32;
          if (p == 0) {
            context.moveTo(cos(pa) * pr, sin(pa) * pr);
          } else {
            context.lineTo(cos(pa) * pr, sin(pa) * pr);
          }
        }
        context.closePath();
        context.fill();
        context.restore();
      }
    }

    // 6. Header & Winner Weapon Name + One-Time Magazine / Bingo Bonus Callout!
    context.textAlign = "center";
    context.textBaseline = "middle";
    context.lineJoin = "round";

    final String topHeader = isSuper
        ? "\u26A1 SUPERBINGO! \u26A1"
        : (revealing ? "\u2605 WINNER! \u2605" : "\u2605 MYSTERY SPIN \u2605");
    context.font = isSuper
        ? '900 18px "Trebuchet MS", Arial, sans-serif'
        : '900 13px "Trebuchet MS", Arial, sans-serif';
    context.strokeStyle = "#120c24".toJS;
    context.lineWidth = isSuper ? 4.6 : 3.8;
    context.strokeText(topHeader, 0, -halfBox - 15.0);
    context.fillStyle = (isSuper
            ? "#fff066"
            : (revealing ? "#ffe96b" : "#9ef4ff"))
        .toJS;
    context.fillText(topHeader, 0, -halfBox - 15.0);

    final int shownIdx = revealing
        ? _rouletteTargetWeaponIndex
        : (_rouletteDisplayWeaponIndex >= 0
            ? _rouletteDisplayWeaponIndex
            : _rouletteTargetWeaponIndex);
    final Weapon shownWeapon = weapons[shownIdx];
    final String weaponTitle =
        revealing ? "${shownWeapon.name.toUpperCase()}!" : shownWeapon.name;
    context.font = revealing
        ? '900 20px "Trebuchet MS", Arial, sans-serif'
        : 'bold 15px "Trebuchet MS", Arial, sans-serif';
    context.strokeStyle = "#120c24".toJS;
    context.lineWidth = 4.5;
    context.strokeText(weaponTitle, 0, halfBox + 17.0);
    context.fillStyle = (revealing ? "#ffe96b" : "#ffffff").toJS;
    context.fillText(weaponTitle, 0, halfBox + 17.0);

    if (revealing) {
      final int clip = shownWeapon.shotsPerClip;
      final String subText =
          "ONE-TIME MAG \u00B7 $clip ${clip == 1 ? 'SHOT' : 'SHOTS'}";
      context.font = 'bold 12px "Trebuchet MS", Arial, sans-serif';
      context.strokeStyle = "#120c24".toJS;
      context.lineWidth = 3.2;
      context.strokeText(subText, 0, halfBox + 36.0);
      context.fillStyle = "#ff9ef5".toJS;
      context.fillText(subText, 0, halfBox + 36.0);

      if (isSuper) {
        const String bonusCallout = "+ FULL SHIELD & FULL HEALTH!";
        context.font = '900 14px "Trebuchet MS", Arial, sans-serif';
        context.strokeStyle = "#101824".toJS;
        context.lineWidth = 3.8;
        context.strokeText(bonusCallout, 0, halfBox + 55.0);
        context.fillStyle = "#7df9ff".toJS;
        context.fillText(bonusCallout, 0, halfBox + 55.0);
      }
    }

    context.restore();
  }


  void _drawFrogLashGuide(CanvasRenderingContext2D context) {
    final LaserSightTrace trace =
        computeLaserSightTrace(maxRange: FrogLashSprite.MAX_RANGE);
    if (trace.totalDistance <= 1.0) return;

    final bool isLocalOwner = owner.drawWeaponHelpers();
    final double reloadDim = (isLocalOwner && reloading()) ? 0.32 : 1.0;
    final double ownerAlpha = (isLocalOwner ? 0.92 : 0.55) * reloadDim;
    final bool lockedOnPlayer = trace.hasLivePlayerInPath;
    final String rgb = lockedOnPlayer ? "92, 255, 141" : "255, 111, 163";
    final double reach = trace.terrainHitDistance ?? trace.totalDistance;

    context.save();
    context.lineCap = "round";

    // Dotted sticky trail along the Frog Lash aim line + target ring at endpoint.
    const double dotSpacing = 18.0;
    for (double dist = 16.0; dist < reach - 6.0; dist += dotSpacing) {
      final double progress = (dist / reach).clamp(0.0, 1.0);
      final double dotAlpha = ownerAlpha * (0.85 - progress * 0.25);
      final double dx = trace.start.x + trace.dir.x * dist;
      final double dy = trace.start.y + trace.dir.y * dist;
      context.fillStyle = "rgba($rgb, ${dotAlpha.toStringAsFixed(2)})".toJS;
      context.beginPath();
      context.arc(dx, dy, lockedOnPlayer ? 2.8 : 2.3, 0.0, pi * 2.0);
      context.fill();
    }

    // Target ring at exact max range / terrain or player hit point.
    final double endX = trace.start.x + trace.dir.x * reach;
    final double endY = trace.start.y + trace.dir.y * reach;
    final double ringPulse = 6.5 + sin(_laserTime * 10.0) * 1.2;
    context.strokeStyle =
        "rgba($rgb, ${(ownerAlpha * 0.90).toStringAsFixed(2)})".toJS;
    context.lineWidth = lockedOnPlayer ? 2.4 : 1.9;
    context.beginPath();
    context.arc(endX, endY, ringPulse, 0.0, pi * 2.0);
    context.stroke();

    context.fillStyle =
        "rgba($rgb, ${(ownerAlpha * 0.95).toStringAsFixed(2)})".toJS;
    context.beginPath();
    context.arc(endX, endY, 2.5, 0.0, pi * 2.0);
    context.fill();

    context.restore();
  }

  void _drawLaserSight(CanvasRenderingContext2D context) {
    if (getSelectedWeapon().mod == Mod.FROG_LASH) {
      _drawFrogLashGuide(context);
      return;
    }
    final LaserSightTrace trace = computeLaserSightTrace();
    if (trace.totalDistance <= 1.0) return;

    final bool isLocalOwner = owner.drawWeaponHelpers();
    final double reloadDim = (isLocalOwner && reloading()) ? 0.32 : 1.0;
    final double ownerAlpha = (isLocalOwner ? 1.0 : 0.68) * reloadDim;
    final double pulse = 0.88 + 0.12 * sin(_laserTime * 14.0);
    final double alpha = ownerAlpha * pulse;
    final bool lockedOnPlayer = trace.hasLivePlayerInPath;

    final String outerGlowRgb = lockedOnPlayer ? "32, 248, 112" : "255, 32, 48";
    final String coreBeamRgb = lockedOnPlayer ? "56, 255, 128" : "255, 48, 62";
    final String hotFilamentRgb =
        lockedOnPlayer ? "224, 255, 236" : "255, 232, 234";
    final String pierceGlowRgb =
        lockedOnPlayer ? "42, 240, 116" : "255, 52, 68";
    final String pierceDashRgb =
        lockedOnPlayer ? "96, 255, 156" : "255, 92, 102";

    final double startX = trace.start.x;
    final double startY = trace.start.y;
    final double dirX = trace.dir.x;
    final double dirY = trace.dir.y;
    final double solidEndDist = trace.terrainHitDistance ?? trace.totalDistance;
    final double solidEndX = startX + dirX * solidEndDist;
    final double solidEndY = startY + dirY * solidEndDist;

    context.save();
    context.lineCap = "round";

    // 1. Primary open-air laser beam (turns neon lock-on green when a live player is in path!).
    if (solidEndDist > 0.5) {
      context.strokeStyle = "rgba($outerGlowRgb, ${0.28 * alpha})".toJS;
      context.lineWidth = 6.5;
      context.beginPath();
      context.moveTo(startX, startY);
      context.lineTo(solidEndX, solidEndY);
      context.stroke();

      context.strokeStyle = "rgba($coreBeamRgb, ${0.86 * alpha})".toJS;
      context.lineWidth = 2.2;
      context.beginPath();
      context.moveTo(startX, startY);
      context.lineTo(solidEndX, solidEndY);
      context.stroke();

      context.strokeStyle = "rgba($hotFilamentRgb, ${0.94 * alpha})".toJS;
      context.lineWidth = 0.9;
      context.beginPath();
      context.moveTo(startX, startY);
      context.lineTo(solidEndX, solidEndY);
      context.stroke();
    }

    // 2. Piercing path continuation beyond first terrain hit (animated dashed beam
    // showing the snail will burrow straight through the wall!).
    if (trace.terrainHitDistance != null &&
        trace.terrainHitDistance! < trace.totalDistance - 1.0) {
      final double pierceStart = trace.terrainHitDistance!;
      const double dashLen = 11.0;
      const double gapLen = 9.0;
      const double period = dashLen + gapLen;
      final double phase = (_laserTime * 55.0) % period;

      // Soft outer piercing glow.
      context.strokeStyle = "rgba($pierceGlowRgb, ${0.24 * alpha})".toJS;
      context.lineWidth = 4.2;
      context.beginPath();
      for (double d = pierceStart + phase; d < trace.totalDistance; d += period) {
        final double segEnd = min(d + dashLen, trace.totalDistance);
        context.moveTo(startX + dirX * d, startY + dirY * d);
        context.lineTo(startX + dirX * segEnd, startY + dirY * segEnd);
      }
      context.stroke();

      // Crisp inner piercing laser dashes.
      context.strokeStyle = "rgba($pierceDashRgb, ${0.76 * alpha})".toJS;
      context.lineWidth = 1.5;
      context.beginPath();
      for (double d = pierceStart + phase; d < trace.totalDistance; d += period) {
        final double segEnd = min(d + dashLen, trace.totalDistance);
        context.moveTo(startX + dirX * d, startY + dirY * d);
        context.lineTo(startX + dirX * segEnd, startY + dirY * segEnd);
      }
      context.stroke();

      // Glowing laser contact dot right where the beam hits terrain.
      final double dotR = 3.2 + 0.8 * sin(_laserTime * 18.0);
      context.fillStyle = "rgba($coreBeamRgb, ${0.40 * alpha})".toJS;
      context.beginPath();
      context.arc(solidEndX, solidEndY, dotR * 2.1, 0, 2 * pi);
      context.fill();

      context.fillStyle = "rgba($hotFilamentRgb, ${0.95 * alpha})".toJS;
      context.beginPath();
      context.arc(solidEndX, solidEndY, dotR * 0.85, 0, 2 * pi);
      context.fill();
    }

    // 3. Target-lock laser reticle on any live enemy player along the snail's trajectory!
    for (final Vec2 hit in trace.playerHits) {
      final double lockPulse = 1.0 + 0.22 * sin(_laserTime * 20.0);
      final double ringR = 8.0 * lockPulse;
      context.strokeStyle = "rgba($coreBeamRgb, ${0.92 * alpha})".toJS;
      context.lineWidth = 2.0;
      context.beginPath();
      context.arc(hit.x, hit.y, ringR, 0, 2 * pi);
      context.stroke();

      // Crisp lock-on cardinal ticks around the green target ring.
      context.lineWidth = 1.6;
      context.beginPath();
      context.moveTo(hit.x - ringR - 3.5, hit.y);
      context.lineTo(hit.x - ringR + 1.5, hit.y);
      context.moveTo(hit.x + ringR - 1.5, hit.y);
      context.lineTo(hit.x + ringR + 3.5, hit.y);
      context.moveTo(hit.x, hit.y - ringR - 3.5);
      context.lineTo(hit.x, hit.y - ringR + 1.5);
      context.moveTo(hit.x, hit.y + ringR - 1.5);
      context.lineTo(hit.x, hit.y + ringR + 3.5);
      context.stroke();

      context.fillStyle = "rgba($hotFilamentRgb, ${0.96 * alpha})".toJS;
      context.beginPath();
      context.arc(hit.x, hit.y, 2.8, 0, 2 * pi);
      context.fill();
    }

    // 4. Tiny glowing emitter dot at the gun barrel tip.
    context.fillStyle = "rgba($coreBeamRgb, ${0.52 * alpha})".toJS;
    context.beginPath();
    context.arc(startX, startY, 3.8, 0, 2 * pi);
    context.fill();
    context.fillStyle = "rgba($hotFilamentRgb, ${0.95 * alpha})".toJS;
    context.beginPath();
    context.arc(startX, startY, 1.6, 0, 2 * pi);
    context.fill();

    context.restore();
  }


  void _drawTrajectoryGuide(CanvasRenderingContext2D context) {
    final TrajectoryGuideTrace guide = computeTrajectoryGuide();
    if (guide.points.length < 2) return;

    final double alpha = reloading() ? 0.32 : 0.82;
    final List<double> cumDist = [0.0];
    for (int i = 1; i < guide.points.length; i++) {
      final double dx = guide.points[i].x - guide.points[i - 1].x;
      final double dy = guide.points[i].y - guide.points[i - 1].y;
      cumDist.add(cumDist.last + sqrt(dx * dx + dy * dy));
    }
    final double totalArc = cumDist.last;
    if (totalArc < 6.0) return;

    context.save();
    context.globalAlpha = alpha;

    // Static, evenly-spaced guide dots out to the fixed crosshair distance.
    const double dotSpacing = 22.0;
    int segIdx = 0;
    for (double d = 18.0; d < totalArc - 14.0; d += dotSpacing) {
      while (segIdx < cumDist.length - 2 && cumDist[segIdx + 1] < d) {
        segIdx++;
      }
      final double segStart = cumDist[segIdx];
      final double segSpan = max(1e-6, cumDist[segIdx + 1] - segStart);
      final double t = ((d - segStart) / segSpan).clamp(0.0, 1.0);
      final double x = guide.points[segIdx].x +
          (guide.points[segIdx + 1].x - guide.points[segIdx].x) * t;
      final double y = guide.points[segIdx].y +
          (guide.points[segIdx + 1].y - guide.points[segIdx].y) * t;

      context.fillStyle = "rgba(16, 22, 34, 0.80)".toJS;
      context.beginPath();
      context.arc(x, y, 3.0, 0, 2 * pi);
      context.fill();

      context.fillStyle = "#fffdf0".toJS;
      context.beginPath();
      context.arc(x, y, 1.9, 0, 2 * pi);
      context.fill();
    }

    // Simple static crosshair reticle at the fixed endpoint.
    final Vec2 ch = guide.crosshair;
    const double ringR = 6.8;
    const double tickIn = 2.0;
    const double tickOut = 3.2;
    context.lineCap = "round";

    for (int pass = 0; pass < 2; pass++) {
      context.strokeStyle =
          (pass == 0 ? "rgba(16, 22, 34, 0.85)" : "#fffdf0").toJS;
      context.lineWidth = pass == 0 ? 3.0 : 1.5;
      context.beginPath();
      context.arc(ch.x, ch.y, ringR, 0, 2 * pi);
      context.moveTo(ch.x - ringR - tickOut, ch.y);
      context.lineTo(ch.x - ringR + tickIn, ch.y);
      context.moveTo(ch.x + ringR - tickIn, ch.y);
      context.lineTo(ch.x + ringR + tickOut, ch.y);
      context.moveTo(ch.x, ch.y - ringR - tickOut);
      context.lineTo(ch.x, ch.y - ringR + tickIn);
      context.moveTo(ch.x, ch.y + ringR - tickIn);
      context.lineTo(ch.x, ch.y + ringR + tickOut);
      context.stroke();
    }

    context.restore();
  }

  /// Scans ahead along the Brick builder's short ballistic arc (up to [maxScanDist]
  /// pixels) and, if it encounters existing bricks nearby, returns where the
  /// fired brick would land and snap.

  void _drawBrickBuildPreview(CanvasRenderingContext2D context) {
    final BrickBuildPreview? preview = computeBrickBuildPreview();
    if (preview == null) return;

    final double pulse = 0.85 + 0.15 * sin(_laserTime * 10.0);
    final double bx = preview.brickOrigin.x.toDouble();
    final double by = preview.brickOrigin.y.toDouble();
    final double bw = BrickBuilder.BRICK_WIDTH.toDouble();
    final double bh = BrickBuilder.BRICK_HEIGHT.toDouble();

    context.save();
    context.globalAlpha = reloading() ? 0.35 : 0.90;

    // Short scan-ahead beam along the predicted flight arc to the brick hit.
    if (preview.pathPoints.length >= 2) {
      context.strokeStyle =
          "rgba(255, 224, 150, ${0.48 * pulse})".toJS;
      context.lineWidth = 1.8;
      context.beginPath();
      context.moveTo(preview.pathPoints.first.x, preview.pathPoints.first.y);
      for (int i = 1; i < preview.pathPoints.length; i++) {
        context.lineTo(preview.pathPoints[i].x, preview.pathPoints[i].y);
      }
      context.stroke();
    }

    // Translucent brick body preview at the snapped landing slot.
    context.fillStyle = "rgba(186, 62, 24, ${0.38 * pulse})".toJS;
    context.fillRect(bx, by, bw, bh);

    // Crisp mortar-white preview outline.
    context.strokeStyle = "rgba(255, 248, 225, ${0.92 * pulse})".toJS;
    context.lineWidth = 1.6;
    context.strokeRect(bx, by, bw, bh);

    // Subtle inner highlight border so the brick slot stands out over any map.
    context.strokeStyle = "rgba(255, 168, 92, ${0.75 * pulse})".toJS;
    context.lineWidth = 1.0;
    context.strokeRect(bx + 2.0, by + 2.0, bw - 4.0, bh - 4.0);

    context.restore();
  }

  void _drawAnvilPortalUpGuide(CanvasRenderingContext2D context) {
    final Vec2 c = owner.centerPoint();
    final double startY = c.y - owner.size.y * 0.5 - 10.0;
    final double endY = startY - 72.0;
    final double pulse = 0.72 + 0.28 * sin(_laserTime * 7.0);

    context.save();
    context.globalAlpha = pulse;

    // Vertical dashed purple-cyan guidance line pointing straight up.
    context.strokeStyle = "#c084fc".toJS;
    context.lineWidth = 2.6;
    context.lineCap = "round";
    for (int i = 0; i < 4; i++) {
      final double y0 = startY - i * 16.0;
      final double y1 = y0 - 9.0;
      context.beginPath();
      context.moveTo(c.x, y0);
      context.lineTo(c.x, y1);
      context.stroke();
    }

    // Crisp cyan arrowhead at the top pointing straight up into the sky.
    context.fillStyle = "#38bdf8".toJS;
    context.strokeStyle = "#f5f3ff".toJS;
    context.lineWidth = 1.6;
    context.beginPath();
    context.moveTo(c.x, endY - 10.0);
    context.lineTo(c.x - 9.0, endY + 5.0);
    context.lineTo(c.x, endY + 1.0);
    context.lineTo(c.x + 9.0, endY + 5.0);
    context.closePath();
    context.fill();
    context.stroke();

    context.restore();
  }

  _draw(CanvasRenderingContext2D context) {
    context.save();
    final bool carryingSpecial = isCarryingSpecialHeldItem();
    if (isCarryingReadyAnvilPortal() && owner.drawWeaponHelpers()) {
      _drawAnvilPortalUpGuide(context);
    } else if (!carryingSpecial) {
      if (getSelectedWeapon().hasLaserSight) {
        _drawLaserSight(context);
      } else if (owner.drawWeaponHelpers()) {
        _drawTrajectoryGuide(context);
        if (getSelectedWeapon().name == "Brick builder") {
          _drawBrickBuildPreview(context);
        }
      }
    }
    if (owner.drawWeaponHelpers()) {
      if (!carryingSpecial) {
        _drawMagazineIndicator(context);
      }
      if (reloading()) {
        _drawReloadIndicator(context);
      }
      if (weaponNameTime > 0) {
        _drawSelectedWeaponBelowPlayer(context);
      }
    }
    context.restore();
  }

  void _drawSelectedWeaponBelowPlayer(CanvasRenderingContext2D context) {
    final Weapon weapon = getSelectedWeapon();
    final Vec2 center = owner.centerPoint();
    final double alpha = (weaponNameTime / 0.25).clamp(0.0, 1.0);
    const int iconSize = 22;
    const double padX = 8.0;
    const double gap = 6.0;
    const double pillH = 28.0;

    context.save();
    context.globalAlpha = alpha * 0.94;
    context.font = 'bold 12px "Trebuchet MS", Arial, sans-serif';
    final double textW = measureTextWidth(context, weapon.name);
    final double pillW = padX * 2 + iconSize + gap + textW;
    final double pillX = center.x - pillW * 0.5;
    final double pillY = owner.position.y + owner.size.y + 28.0;

    context.fillStyle = "rgba(14, 20, 32, 0.90)".toJS;
    context.strokeStyle = "#ffe97a".toJS;
    context.lineWidth = 1.6;
    context.beginPath();
    context.roundRect(pillX, pillY, pillW, pillH, (pillH * 0.5).toJS);
    context.fill();
    context.stroke();

    final HTMLImageElement iconImages =
        world.imageIndex().getImageByName("weapon_icons.png");
    _drawIconImageAt(
      context,
      iconImages,
      weapon.iconIndex,
      pillX + padX,
      pillY + (pillH - iconSize) * 0.5,
      iconSize,
    );

    context.textAlign = "left";
    context.textBaseline = "middle";
    context.fillStyle = "#ffe97a".toJS;
    context.fillText(
      weapon.name,
      pillX + padX + iconSize + gap,
      pillY + pillH * 0.52,
    );
    context.restore();
  }

  /// Draws a fresh cartoon reload widget cleanly above the clip size indicator:
  /// a compact glossy rounded pill with a spinning cartoon reload arrow glyph
  /// and a smooth candy-gradient progress bar with gliding shine.
  void _drawReloadIndicator(CanvasRenderingContext2D context) {
    final Weapon weapon = getSelectedWeapon();
    final double progress = weapon.reloadTime > 0.0
        ? (1.0 - (weapon.untilReload / weapon.reloadTime)).clamp(0.0, 1.0)
        : 1.0;

    final Vec2 center = owner.centerPoint();
    final double bobY = sin(_laserTime * 7.5) * 1.2;
    const double pillW = 62.0;
    const double pillH = 15.0;
    const double radius = pillH * 0.5;
    final double pillX = center.x - pillW * 0.5;
    final double pillY = owner.position.y - 31.0 + bobY;

    context.save();
    context.globalAlpha = 0.95;

    // Cartoon drop shadow.
    context.fillStyle = "rgba(10, 16, 28, 0.45)".toJS;
    context.beginPath();
    context.roundRect(pillX + 1.4, pillY + 1.8, pillW, pillH, radius.toJS);
    context.fill();

    // Glossy cartoon slate-navy capsule body.
    final CanvasGradient bodyGrad =
        context.createLinearGradient(0, pillY, 0, pillY + pillH);
    bodyGrad.addColorStop(0.0, "#243b5c");
    bodyGrad.addColorStop(1.0, "#132036");
    context.fillStyle = bodyGrad;
    context.beginPath();
    context.roundRect(pillX, pillY, pillW, pillH, radius.toJS);
    context.fill();

    // Glossy top shine strip.
    context.fillStyle = "rgba(255, 255, 255, 0.16)".toJS;
    context.beginPath();
    context.roundRect(
        pillX + 3.0, pillY + 1.2, pillW - 6.0, pillH * 0.36, (radius * 0.5).toJS);
    context.fill();

    // Bold cartoon ink border + subtle golden accent rim.
    context.strokeStyle = "#0e1726".toJS;
    context.lineWidth = 2.0;
    context.beginPath();
    context.roundRect(pillX, pillY, pillW, pillH, radius.toJS);
    context.stroke();

    // Spinning circular reload arrow icon on the left side of the pill.
    final double iconCx = pillX + 9.0;
    final double iconCy = pillY + pillH * 0.5;
    const double iconR = 4.2;
    context.save();
    context.translate(iconCx, iconCy);
    context.rotate(_laserTime * 6.5);
    context.strokeStyle = "#ffe454".toJS;
    context.fillStyle = "#ffe454".toJS;
    context.lineWidth = 1.6;
    context.lineCap = "round";
    for (int half = 0; half < 2; half++) {
      final double startA = half * pi + 0.35;
      final double endA = startA + pi * 0.65;
      context.beginPath();
      context.arc(0, 0, iconR, startA, endA);
      context.stroke();

      // Tiny arrowhead at end of arc.
      final double ax = cos(endA) * iconR;
      final double ay = sin(endA) * iconR;
      final double tangent = endA + pi * 0.5;
      context.beginPath();
      context.moveTo(ax + cos(tangent) * 2.2, ay + sin(tangent) * 2.2);
      context.lineTo(ax + cos(endA) * 1.9 - cos(tangent) * 1.2,
          ay + sin(endA) * 1.9 - sin(tangent) * 1.2);
      context.lineTo(ax - cos(endA) * 1.7 - cos(tangent) * 1.2,
          ay - sin(endA) * 1.7 - sin(tangent) * 1.2);
      context.closePath();
      context.fill();
    }
    context.restore();

    // Smooth candy-gradient reload progress track to the right of the icon.
    final double trackX = pillX + 16.5;
    final double trackW = pillW - 21.5;
    const double trackH = 7.0;
    final double trackY = pillY + (pillH - trackH) * 0.5;
    const double trackR = trackH * 0.5;

    context.fillStyle = "rgba(8, 14, 24, 0.82)".toJS;
    context.beginPath();
    context.roundRect(trackX, trackY, trackW, trackH, trackR.toJS);
    context.fill();

    if (progress > 0.0) {
      context.save();
      context.beginPath();
      context.roundRect(trackX, trackY, trackW, trackH, trackR.toJS);
      context.clip();

      final double fillW = max(trackH * 0.6, trackW * progress);
      final CanvasGradient fillGrad =
          context.createLinearGradient(trackX, 0, trackX + trackW, 0);
      fillGrad.addColorStop(0.0, "#47f0ff");
      fillGrad.addColorStop(0.55, "#6dff8f");
      fillGrad.addColorStop(1.0, "#ffe44d");
      context.fillStyle = fillGrad;
      context.fillRect(trackX, trackY, fillW, trackH);

      // Gliding cartoon shine highlight across the reload bar.
      final double sheenX =
          trackX + ((_laserTime * 75.0) % (trackW + 24.0)) - 12.0;
      final CanvasGradient sheen =
          context.createLinearGradient(sheenX - 7.0, 0, sheenX + 7.0, 0);
      sheen.addColorStop(0.0, "rgba(255, 255, 255, 0.0)");
      sheen.addColorStop(0.5, "rgba(255, 255, 255, 0.62)");
      sheen.addColorStop(1.0, "rgba(255, 255, 255, 0.0)");
      context.fillStyle = sheen;
      context.fillRect(trackX, trackY, fillW, trackH);

      // Glossy top highlight.
      context.fillStyle = "rgba(255, 255, 255, 0.34)".toJS;
      context.fillRect(trackX, trackY + 0.6, fillW, trackH * 0.36);
      context.restore();
    }

    context.strokeStyle = "rgba(255, 255, 255, 0.30)".toJS;
    context.lineWidth = 0.9;
    context.beginPath();
    context.roundRect(trackX, trackY, trackW, trackH, trackR.toJS);
    context.stroke();

    context.restore();
  }

  /// Draws a discreet cartoon magazine indicator above the local player:
  /// - Small clips (<= 6 shots): individual rounded ammo pips.
  /// - Large clips (> 6 shots): a slim rounded cartoon ammo bar.
  void _drawMagazineIndicator(CanvasRenderingContext2D context) {
    final Weapon weapon = getSelectedWeapon();
    final int maxShots = weapon.shotsPerClip;
    if (maxShots <= 0) return;

    final bool isReloading = reloading();
    final int remaining = isReloading ? 0 : weapon.shotsLeft.clamp(0, maxShots);
    final double frac = remaining / maxShots;
    final Vec2 center = owner.centerPoint();
    final double baseY = owner.position.y - 10.0;
    // Stay subtle when full, become clearly visible as the clip drains or reloads.
    final bool isFull = !isReloading && remaining >= maxShots;
    final bool isLow = !isReloading && (remaining == 1 || frac <= 0.25);
    final double alpha = _reloadReadyFlash > 0.0
        ? 0.96
        : (isFull ? 0.45 : (isReloading ? 0.72 : 0.88));
    final double popScale = 1.0 + _reloadReadyFlash * 0.16;

    context.save();
    context.globalAlpha = alpha;
    if (_reloadReadyFlash > 0.01) {
      context.translate(center.x, baseY);
      context.scale(popScale, popScale);
      context.translate(-center.x, -baseY);
    }

    if (maxShots <= 6) {
      final double pipW = maxShots == 1 ? 12.0 : 7.0;
      final double pipH = 5.0;
      final double gap = 3.0;
      final double totalW = maxShots * pipW + (maxShots - 1) * gap;
      final double startX = center.x - totalW * 0.5;
      final double y = baseY - pipH * 0.5;
      final double r = pipH * 0.5;

      for (int i = 0; i < maxShots; i++) {
        final double x = startX + i * (pipW + gap);
        final bool filled = i < remaining;
        if (filled) {
          context.fillStyle = (isLow ? "#ff7a45" : "#ffe252").toJS;
        } else {
          context.fillStyle = "rgba(18, 24, 36, 0.55)".toJS;
        }
        context.beginPath();
        context.roundRect(x, y, pipW, pipH, r.toJS);
        context.fill();

        if (filled) {
          context.fillStyle = "rgba(255, 255, 255, 0.45)".toJS;
          context.fillRect(x + 1.0, y + 0.7, pipW - 2.0, pipH * 0.35);
        }

        context.strokeStyle = "#121b28".toJS;
        context.lineWidth = 1.3;
        context.beginPath();
        context.roundRect(x, y, pipW, pipH, r.toJS);
        context.stroke();
      }
    } else {
      const double barW = 38.0;
      const double barH = 5.0;
      final double x = center.x - barW * 0.5;
      final double y = baseY - barH * 0.5;
      const double r = barH * 0.5;

      // Dark trough.
      context.fillStyle = "rgba(18, 24, 36, 0.72)".toJS;
      context.beginPath();
      context.roundRect(x, y, barW, barH, r.toJS);
      context.fill();

      // Clipped ammo fill.
      if (frac > 0.0) {
        context.save();
        context.beginPath();
        context.roundRect(x, y, barW, barH, r.toJS);
        context.clip();
        final double fillW = barW * frac;
        context.fillStyle = (isLow ? "#ff684a" : "#ffe054").toJS;
        context.fillRect(x, y, fillW, barH);
        context.fillStyle = "rgba(255, 255, 255, 0.38)".toJS;
        context.fillRect(x, y + 0.6, fillW, barH * 0.38);
        context.restore();
      }

      // Crisp thin comic border.
      context.strokeStyle = "#121b28".toJS;
      context.lineWidth = 1.4;
      context.beginPath();
      context.roundRect(x, y, barW, barH, r.toJS);
      context.stroke();
    }

    context.restore();
  }

}

class _WeaponGridLayout {
  final double left;
  final double top;
  final double width;
  final double height;
  final int cols;
  final int rows;

  const _WeaponGridLayout({
    required this.left,
    required this.top,
    required this.width,
    required this.height,
    required this.cols,
    required this.rows,
  });
}
