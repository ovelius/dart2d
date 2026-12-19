import 'dart:js_interop';
import 'dart:math';

import 'package:web/web.dart';

import 'world_themes.dart';

enum _BedrockStyle {
  ironVault,
  gothicRune,
  lavaForged,
  frostCrystal,
  peppermintSteel,
  titaniumHazard,
  toyBrick,
  mayanGold,
  coralBasalt,
  sandstoneTomb,
  barnStone,
  subwayConcrete,
}

class GeneratedWorldResult {
  final String mapKey;
  final WorldThemeSpec theme;
  final int seed;
  final HTMLCanvasElement terrainCanvas;
  final HTMLCanvasElement bedrockCanvas;

  GeneratedWorldResult({
    required this.mapKey,
    required this.theme,
    required this.seed,
    required this.terrainCanvas,
    required this.bedrockCanvas,
  });

  String toDataUrl() => terrainCanvas.toDataUrl('image/png');
}

/// Deterministic cartoon procedural world generator for all 8 ZooBlast themes.
/// Produces both the destructible terrain canvas (rich cel-shaded Worms/Liero
/// islands, towers, caves, floating platforms, props & gimmicks) and a matching
/// thematic indestructible bedrock canvas, plus a deterministic one-time vector
/// skybox synced across the network via `gen:<theme>:<seed>`.
class WorldGenerator {
  // 30% wider than the original 1600px arenas for sprawling Worms/Liero battles!
  static const int DEFAULT_WIDTH = 2080;
  static const int DEFAULT_HEIGHT = 900;

  static final Map<String, GeneratedWorldResult> _cache = {};
  static final Map<WorldThemeId, HTMLCanvasElement> _previewCache = {};
  static final Map<String, HTMLCanvasElement> _skyCache = {};

  static GeneratedWorldResult? getCached(String mapKey) => _cache[mapKey];

  static void clearCache() {
    _cache.clear();
    _previewCache.clear();
    _skyCache.clear();
  }

  /// Generates (or returns cached) deterministic world for [mapKey] (`gen:<theme>:<seed>`).
  static GeneratedWorldResult? generateFromMapKey(
    String mapKey, {
    int? width,
    int? height,
  }) {
    final ParsedGeneratedMap? parsed = parseGeneratedMapName(mapKey);
    if (parsed == null) return null;
    return generate(parsed.theme.id, parsed.seed,
        width: width, height: height, mapKey: mapKey);
  }

  static GeneratedWorldResult generate(
    WorldThemeId themeId,
    int seed, {
    int? width,
    int? height,
    String? mapKey,
  }) {
    final WorldThemeSpec theme = worldThemeById(themeId);
    final int outWidth = width ?? theme.width;
    final int outHeight = height ?? theme.height;
    final String key = mapKey ?? encodeGeneratedMapName(themeId, seed);
    final GeneratedWorldResult? existing = _cache[key];
    if (existing != null &&
        existing.terrainCanvas.width == outWidth &&
        existing.terrainCanvas.height == outHeight) {
      return existing;
    }

    final Random rng = Random(seed);

    final HTMLCanvasElement terrain = HTMLCanvasElement()
      ..width = outWidth
      ..height = outHeight;
    final HTMLCanvasElement bedrock = HTMLCanvasElement()
      ..width = outWidth
      ..height = outHeight;

    final CanvasRenderingContext2D tCtx = terrain.context2D;
    final CanvasRenderingContext2D bCtx = bedrock.context2D;
    tCtx.clearRect(0, 0, outWidth, outHeight);
    bCtx.clearRect(0, 0, outWidth, outHeight);

    final double sx = outWidth / theme.width;
    final double sy = outHeight / theme.height;
    tCtx.save();
    bCtx.save();
    if (outWidth != theme.width || outHeight != theme.height) {
      tCtx.scale(sx, sy);
      bCtx.scale(sx, sy);
    }

    switch (themeId) {
      case WorldThemeId.villa:
        _generateVilla(tCtx, bCtx, theme.width, theme.height, rng);
        break;
      case WorldThemeId.spooky:
        _generateSpooky(tCtx, bCtx, theme.width, theme.height, rng);
        break;
      case WorldThemeId.volcano:
        _generateVolcano(tCtx, bCtx, theme.width, theme.height, rng);
        break;
      case WorldThemeId.glacier:
        _generateGlacier(tCtx, bCtx, theme.width, theme.height, rng);
        break;
      case WorldThemeId.candy:
        _generateCandy(tCtx, bCtx, theme.width, theme.height, rng);
        break;
      case WorldThemeId.lunar:
        _generateLunar(tCtx, bCtx, theme.width, theme.height, rng);
        break;
      case WorldThemeId.toyland:
        _generateToyland(tCtx, bCtx, theme.width, theme.height, rng);
        break;
      case WorldThemeId.jungle:
        _generateJungle(tCtx, bCtx, theme.width, theme.height, rng);
        break;
      case WorldThemeId.ocean:
        _generateOcean(tCtx, bCtx, theme.width, theme.height, rng);
        break;
      case WorldThemeId.desert:
        _generateDesert(tCtx, bCtx, theme.width, theme.height, rng);
        break;
      case WorldThemeId.farm:
        _generateFarm(tCtx, bCtx, theme.width, theme.height, rng);
        break;
      case WorldThemeId.city:
        _generateCity(tCtx, bCtx, theme.width, theme.height, rng);
        break;
    }

    _drawBuriedUndergroundFeatures(tCtx, theme.id, theme.width, theme.height, rng);

    tCtx.restore();
    bCtx.restore();

    // Composite the indestructible bedrock onto the playable terrain canvas so
    // it is visible, solid, and automatically preserved on explosions.
    tCtx.save();
    tCtx.globalCompositeOperation = 'source-over';
    tCtx.drawImage(bedrock, 0, 0);
    tCtx.restore();

    final GeneratedWorldResult result = GeneratedWorldResult(
      mapKey: key,
      theme: theme,
      seed: seed,
      terrainCanvas: terrain,
      bedrockCanvas: bedrock,
    );
    if (_cache.length > 6) {
      _cache.remove(_cache.keys.first);
    }
    _cache[key] = result;
    return result;
  }

  /// Renders (and caches) a crisp Mega Man boss-tile portrait for [theme].
  static HTMLCanvasElement getThemePreview(WorldThemeSpec theme,
      {int width = 180, int height = 132}) {
    final HTMLCanvasElement? cached = _previewCache[theme.id];
    if (cached != null && cached.width == width && cached.height == height) {
      return cached;
    }
    final HTMLCanvasElement canvas = HTMLCanvasElement()
      ..width = width
      ..height = height;
    final CanvasRenderingContext2D ctx = canvas.context2D;
    final double w = width.toDouble();
    final double h = height.toDouble();

    drawGameplaySky(ctx, width, height, theme, 1.2,
        compact: true, seed: theme.id.index * 97 + 13);

    switch (theme.id) {
      case WorldThemeId.villa:
        _drawPreviewVilla(ctx, w, h);
        break;
      case WorldThemeId.spooky:
        _drawPreviewSpooky(ctx, w, h);
        break;
      case WorldThemeId.volcano:
        _drawPreviewVolcano(ctx, w, h);
        break;
      case WorldThemeId.glacier:
        _drawPreviewGlacier(ctx, w, h);
        break;
      case WorldThemeId.candy:
        _drawPreviewCandy(ctx, w, h);
        break;
      case WorldThemeId.lunar:
        _drawPreviewLunar(ctx, w, h);
        break;
      case WorldThemeId.toyland:
        _drawPreviewToyland(ctx, w, h);
        break;
      case WorldThemeId.jungle:
        _drawPreviewJungle(ctx, w, h);
        break;
      case WorldThemeId.ocean:
        _drawPreviewOcean(ctx, w, h);
        break;
      case WorldThemeId.desert:
        _drawPreviewDesert(ctx, w, h);
        break;
      case WorldThemeId.farm:
        _drawPreviewFarm(ctx, w, h);
        break;
      case WorldThemeId.city:
        _drawPreviewCity(ctx, w, h);
        break;
    }

    _previewCache[theme.id] = canvas;
    return canvas;
  }

  // =========================================================================
  // DETERMINISTIC ONE-TIME VECTOR SKYBOX (SYNCED VIA `gen:<theme>:<seed>`)
  // =========================================================================

  /// Draws the live themed cartoon vector skybox behind the destructible
  /// ByteWorld during gameplay (and inside Mega Man preview portraits).
  ///
  /// The static vector layers (gradients, planets/moons/sun, distant silhouettes)
  /// are deterministically generated from [seed] and cached once per
  /// `(theme, seed, width, height)` offscreen canvas, while lightweight drifting
  /// clouds, twinkling stars, embers, and aurora waves animate smoothly on top.
  static void drawGameplaySky(
    CanvasRenderingContext2D ctx,
    int width,
    int height,
    WorldThemeSpec theme,
    double time, {
    bool compact = false,
    int seed = 0,
    double detailScale = 1.0,
  }) {
    if (width <= 0 || height <= 0) return;

    final String cacheKey =
        '${theme.key}:$seed:${width}x$height:${compact ? 1 : 0}';
    HTMLCanvasElement? staticSky = _skyCache[cacheKey];
    if (staticSky == null) {
      staticSky = HTMLCanvasElement()
        ..width = width
        ..height = height;
      _renderStaticVectorSkybox(
          staticSky.context2D, width, height, theme, compact, seed);
      if (_skyCache.length > 8) {
        _skyCache.remove(_skyCache.keys.first);
      }
      _skyCache[cacheKey] = staticSky;
    }

    ctx.save();
    ctx.drawImage(staticSky, 0, 0);

    // At LOW quality tier, render only the cached offscreen static skybox (`1 drawImage`,
    // zero per-frame animated vector loops) to immediately recover frame rate!
    if (!compact && detailScale <= 0.35) {
      ctx.restore();
      return;
    }

    final double w = width.toDouble();
    final double h = height.toDouble();
    final double skyLod = compact ? 1.0 : detailScale.clamp(0.45, 1.0);

    // Lightweight live animated overlay (clouds, twinkles, embers, snow, aurora).
    switch (theme.id) {
      case WorldThemeId.villa:
        _drawSkyClouds(ctx, w, h, compact ? 0.34 : 0.92, time * 0.85, '#ffffff',
            0.84, seed,
            detailScale: skyLod);
        break;
      case WorldThemeId.spooky:
        _drawSkyStars(
            ctx, w, h, ((compact ? 14 : 40) * skyLod).round(), time, seed);
        _drawSkyClouds(ctx, w, h, compact ? 0.34 : 0.88, time * 0.65, '#5c3c8c',
            0.46, seed,
            detailScale: skyLod);
        _drawDriftingSpookyGhosts(ctx, w, h, time, seed, compact,
            detailScale: skyLod);
        break;
      case WorldThemeId.volcano:
        _drawSkyClouds(ctx, w, h, compact ? 0.34 : 0.90, time * 0.80, '#59282c',
            0.48, seed,
            detailScale: skyLod);
        if (!compact) {
          _drawRisingEmbers(ctx, w, h, time, seed, detailScale: skyLod);
        }
        break;
      case WorldThemeId.glacier:
        _drawAuroraRibbon(ctx, w, h, compact, time, detailScale: skyLod);
        _drawSkyClouds(ctx, w, h, compact ? 0.32 : 0.82, time * 0.50, '#ffffff',
            0.66, seed,
            detailScale: skyLod);
        if (!compact) {
          _drawDriftingSnow(ctx, w, h, time, seed, detailScale: skyLod);
        }
        break;
      case WorldThemeId.candy:
        _drawSkyClouds(ctx, w, h, compact ? 0.34 : 0.86, time * 0.65, '#fff0fa',
            0.86, seed,
            detailScale: skyLod);
        break;
      case WorldThemeId.lunar:
        _drawSkyStars(
            ctx, w, h, ((compact ? 22 : 70) * skyLod).round(), time, seed);
        break;
      case WorldThemeId.toyland:
        _drawSkyClouds(ctx, w, h, compact ? 0.34 : 0.86, time * 0.70, '#ffffff',
            0.86, seed,
            detailScale: skyLod);
        if (!compact) {
          _drawFloatingToyBalloons(ctx, w, h, time, seed, detailScale: skyLod);
        }
        break;
      case WorldThemeId.jungle:
        _drawSkyClouds(ctx, w, h, compact ? 0.32 : 0.82, time * 0.52, '#fff8de',
            0.64, seed,
            detailScale: skyLod);
        break;
      case WorldThemeId.ocean:
        _drawOceanSunbeams(ctx, w, h, time, compact, detailScale: skyLod);
        _drawSchoolingFish(ctx, w, h, time, seed, compact, detailScale: skyLod);
        _drawOceanCreatures(ctx, w, h, time, compact, detailScale: skyLod);
        if (!compact) {
          _drawOceanBubbles(ctx, w, h, time, seed, detailScale: skyLod);
        }
        break;
      case WorldThemeId.desert:
        _drawSkyClouds(ctx, w, h, compact ? 0.28 : 0.65, time * 0.45, '#fff4d6',
            0.48, seed,
            detailScale: skyLod);
        if (!compact) {
          _drawDesertHeatHaze(ctx, w, h, time, detailScale: skyLod);
        }
        break;
      case WorldThemeId.farm:
        _drawSkyClouds(ctx, w, h, compact ? 0.34 : 0.88, time * 0.75, '#ffffff',
            0.88, seed,
            detailScale: skyLod);
        _drawDistantWindmills(ctx, w, h, time, compact, detailScale: skyLod);
        break;
      case WorldThemeId.city:
        _drawSkyClouds(ctx, w, h, compact ? 0.30 : 0.78, time * 0.55, '#ffb58a',
            0.48, seed,
            detailScale: skyLod);
        break;
    }

    ctx.restore();
  }

  /// Renders the deterministic seeded static vector layers of a skybox once.
  static void _renderStaticVectorSkybox(
    CanvasRenderingContext2D ctx,
    int width,
    int height,
    WorldThemeSpec theme,
    bool compact,
    int seed,
  ) {
    final double w = width.toDouble();
    final double h = height.toDouble();
    final Random rng = Random(seed ^ (theme.id.index * 7919));

    final CanvasGradient sky = ctx.createLinearGradient(0, 0, 0, h);
    sky.addColorStop(0.0, theme.skyColors[0]);
    sky.addColorStop(0.55, theme.skyColors[1]);
    sky.addColorStop(1.0, theme.skyColors[2]);
    ctx.fillStyle = sky;
    ctx.fillRect(0, 0, w, h);

    switch (theme.id) {
      case WorldThemeId.villa:
        final double sunX = w * (0.76 + rng.nextDouble() * 0.12);
        final double sunY = h * (0.16 + rng.nextDouble() * 0.06);
        _drawSkySun(ctx, sunX, sunY, compact ? 16 : 44, '#ffe966');
        // Soft sunlit Swedish archipelago hills & shimmering summer bay on the horizon!
        ctx.fillStyle = 'rgba(104, 198, 224, 0.28)'.toJS;
        ctx.fillRect(0, h * 0.78, w, h * 0.22);
        _drawHorizonRidge(ctx, w, h, h * 0.74, compact ? 14 : 38,
            'rgba(96, 184, 128, 0.32)', rng);
        _drawHorizonRidge(ctx, w, h, h * 0.82, compact ? 10 : 28,
            'rgba(72, 162, 102, 0.30)', rng);
        break;
      case WorldThemeId.spooky:
        final double mx = w * (0.72 + rng.nextDouble() * 0.12);
        final double my = h * (0.20 + rng.nextDouble() * 0.07);
        final double mr = compact ? 19 : 54;
        final CanvasGradient glow =
            ctx.createRadialGradient(mx, my, mr * 0.4, mx, my, mr * 2.6);
        glow.addColorStop(0.0, 'rgba(255, 246, 185, 0.50)');
        glow.addColorStop(1.0, 'rgba(255, 246, 185, 0.0)');
        ctx.fillStyle = glow;
        ctx.beginPath();
        ctx.arc(mx, my, mr * 2.6, 0, 2 * pi);
        ctx.fill();
        ctx.fillStyle = '#fff5bd'.toJS;
        ctx.beginPath();
        ctx.arc(mx, my, mr, 0, 2 * pi);
        ctx.fill();
        // Moon craters.
        ctx.fillStyle = 'rgba(196, 182, 132, 0.36)'.toJS;
        ctx.beginPath();
        ctx.arc(mx - mr * 0.28, my - mr * 0.12, mr * 0.22, 0, 2 * pi);
        ctx.arc(mx + mr * 0.24, my + mr * 0.24, mr * 0.16, 0, 2 * pi);
        ctx.fill();
        // Distant spooky ridge & silhouetted dead castle spires.
        _drawHorizonRidge(ctx, w, h, h * 0.76, compact ? 16 : 44,
            'rgba(32, 18, 56, 0.42)', rng);
        break;
      case WorldThemeId.volcano:
        // Fiery rising glow from below + jagged distant volcanic mountain silhouettes.
        final CanvasGradient heat =
            ctx.createLinearGradient(0, h * 0.48, 0, h);
        heat.addColorStop(0.0, 'rgba(255, 110, 36, 0.0)');
        heat.addColorStop(1.0, 'rgba(255, 92, 24, 0.46)');
        ctx.fillStyle = heat;
        ctx.fillRect(0, h * 0.48, w, h * 0.52);
        // Jagged volcano cones in the distance.
        ctx.fillStyle = 'rgba(66, 20, 26, 0.42)'.toJS;
        ctx.beginPath();
        ctx.moveTo(0, h);
        for (int i = 0; i <= 8; i++) {
          final double x = (i / 8.0) * w;
          final double peak = (i.isOdd)
              ? h * (0.50 + rng.nextDouble() * 0.12)
              : h * (0.76 + rng.nextDouble() * 0.08);
          ctx.lineTo(x, peak);
        }
        ctx.lineTo(w, h);
        ctx.closePath();
        ctx.fill();
        break;
      case WorldThemeId.glacier:
        // Distant jagged snowy alpine peaks!
        ctx.fillStyle = 'rgba(130, 198, 242, 0.34)'.toJS;
        ctx.beginPath();
        ctx.moveTo(0, h);
        for (int i = 0; i <= 10; i++) {
          final double x = (i / 10.0) * w;
          final double py = i.isOdd
              ? h * (0.54 + rng.nextDouble() * 0.12)
              : h * (0.76 + rng.nextDouble() * 0.06);
          ctx.lineTo(x, py);
        }
        ctx.lineTo(w, h);
        ctx.closePath();
        ctx.fill();
        break;
      case WorldThemeId.candy:
        // Pastel rainbow arc + distant frosting hills!
        final double rx = w * 0.5;
        final double ry = h * 0.94;
        final double rr = min(w, h) * (compact ? 0.75 : 0.80);
        const List<String> bandColors = [
          'rgba(255, 118, 152, 0.25)',
          'rgba(255, 206, 98, 0.25)',
          'rgba(130, 245, 168, 0.25)',
          'rgba(116, 224, 255, 0.25)',
        ];
        final double bw = compact ? 5.0 : 15.0;
        for (int i = 0; i < bandColors.length; i++) {
          ctx.strokeStyle = bandColors[i].toJS;
          ctx.lineWidth = bw;
          ctx.beginPath();
          ctx.arc(rx, ry, rr - i * bw, pi, 2 * pi);
          ctx.stroke();
        }
        _drawHorizonRidge(ctx, w, h, h * 0.80, compact ? 12 : 34,
            'rgba(255, 156, 206, 0.28)', rng);
        break;
      case WorldThemeId.lunar:
        // Soft cosmic nebula wash!
        final CanvasGradient neb =
            ctx.createRadialGradient(w * 0.55, h * 0.35, 10, w * 0.55, h * 0.35, w * 0.55);
        neb.addColorStop(0.0, 'rgba(130, 82, 230, 0.24)');
        neb.addColorStop(0.6, 'rgba(52, 130, 220, 0.10)');
        neb.addColorStop(1.0, 'rgba(10, 16, 38, 0.0)');
        ctx.fillStyle = neb;
        ctx.fillRect(0, 0, w, h);

        // Glowing Earth-rise!
        final double px = w * (0.18 + rng.nextDouble() * 0.08);
        final double py = h * (0.22 + rng.nextDouble() * 0.07);
        final double pr = compact ? 13 : 38;
        final CanvasGradient eGlow =
            ctx.createRadialGradient(px, py, pr * 0.7, px, py, pr * 1.9);
        eGlow.addColorStop(0.0, 'rgba(102, 206, 255, 0.42)');
        eGlow.addColorStop(1.0, 'rgba(102, 206, 255, 0.0)');
        ctx.fillStyle = eGlow;
        ctx.beginPath();
        ctx.arc(px, py, pr * 1.9, 0, 2 * pi);
        ctx.fill();
        ctx.fillStyle = '#48b2ff'.toJS;
        ctx.beginPath();
        ctx.arc(px, py, pr, 0, 2 * pi);
        ctx.fill();
        ctx.fillStyle = '#5ce07a'.toJS;
        ctx.beginPath();
        ctx.arc(px - pr * 0.25, py - pr * 0.15, pr * 0.42, 0, 2 * pi);
        ctx.arc(px + pr * 0.30, py + pr * 0.22, pr * 0.32, 0, 2 * pi);
        ctx.fill();
        // White cloud swirl on Earth.
        ctx.fillStyle = 'rgba(255, 255, 255, 0.55)'.toJS;
        ctx.beginPath();
        ctx.ellipse(px + pr * 0.12, py - pr * 0.22, pr * 0.45, pr * 0.14, -0.3, 0, 2 * pi);
        ctx.fill();

        // Ringed Saturn planet on the right!
        final double sx = w * (0.76 + rng.nextDouble() * 0.08);
        final double sy = h * (0.20 + rng.nextDouble() * 0.08);
        final double sr = compact ? 10 : 28;
        ctx.strokeStyle = 'rgba(255, 224, 130, 0.78)'.toJS;
        ctx.lineWidth = compact ? 3.0 : 7.5;
        ctx.beginPath();
        ctx.ellipse(sx, sy, sr * 1.95, sr * 0.45, -0.28, 0, 2 * pi);
        ctx.stroke();
        ctx.fillStyle = '#f5a862'.toJS;
        ctx.beginPath();
        ctx.arc(sx, sy, sr, 0, 2 * pi);
        ctx.fill();
        break;
      case WorldThemeId.toyland:
        final double sunX = w * (0.14 + rng.nextDouble() * 0.10);
        final double sunY = h * (0.16 + rng.nextDouble() * 0.05);
        _drawSkySun(ctx, sunX, sunY, compact ? 15 : 42, '#ffe85c');
        // Festive colorful playroom bunting garlands across the upper sky!
        _drawToySkyBunting(ctx, w, h, compact, rng);
        // Distant pastel toy-block castle silhouettes & Ferris wheel on the horizon!
        _drawToyHorizonCastle(ctx, w, h, compact, rng);
        break;
      case WorldThemeId.jungle:
        _drawSkySun(ctx, w * (0.76 + rng.nextDouble() * 0.08), h * 0.17,
            compact ? 15 : 42, '#ffe878');
        // Soft sunlit canopy rays + layered misty jungle mountains!
        _drawHorizonRidge(ctx, w, h, h * 0.66, compact ? 14 : 42,
            'rgba(32, 122, 98, 0.26)', rng);
        _drawHorizonRidge(ctx, w, h, h * 0.78, compact ? 12 : 34,
            'rgba(22, 96, 74, 0.30)', rng);
        break;
      case WorldThemeId.ocean:
        // Bright aqua surface shimmer band at top of underwater vista + distant kelp/reef ridges.
        final CanvasGradient surfGrad = ctx.createLinearGradient(0, 0, 0, h * 0.24);
        surfGrad.addColorStop(0.0, 'rgba(130, 255, 240, 0.38)');
        surfGrad.addColorStop(1.0, 'rgba(46, 196, 212, 0.0)');
        ctx.fillStyle = surfGrad;
        ctx.fillRect(0, 0, w, h * 0.24);
        _drawHorizonRidge(ctx, w, h, h * 0.72, compact ? 14 : 34,
            'rgba(6, 52, 74, 0.42)', rng);
        _drawHorizonRidge(ctx, w, h, h * 0.84, compact ? 10 : 26,
            'rgba(4, 34, 52, 0.50)', rng);
        break;
      case WorldThemeId.desert:
        _drawSkySun(ctx, w * 0.78, h * 0.20, compact ? 18 : 54, '#ffe169');
        // Towering distant pyramids on the horizon!
        for (final List<double> dp in [
          [w * 0.22, h * 0.76, compact ? 42.0 : 120.0, compact ? 36.0 : 108.0],
          [w * 0.42, h * 0.76, compact ? 54.0 : 155.0, compact ? 48.0 : 138.0],
          [w * 0.70, h * 0.76, compact ? 36.0 : 105.0, compact ? 30.0 : 92.0],
        ]) {
          ctx.fillStyle = 'rgba(196, 114, 52, 0.36)'.toJS;
          ctx.beginPath();
          ctx.moveTo(dp[0], dp[1] - dp[3]);
          ctx.lineTo(dp[0] + dp[2], dp[1]);
          ctx.lineTo(dp[0] - dp[2], dp[1]);
          ctx.closePath();
          ctx.fill();
        }
        // Distant date palm silhouettes along the oasis ridge!
        for (final double px in [w * 0.10, w * 0.14, w * 0.86, w * 0.90]) {
          final double baseY = h * 0.76;
          final double palmH = compact ? 16.0 : 44.0;
          ctx.strokeStyle = 'rgba(138, 72, 28, 0.45)'.toJS;
          ctx.lineWidth = compact ? 1.8 : 4.0;
          ctx.beginPath();
          ctx.moveTo(px, baseY);
          ctx.lineTo(px + (px < w * 0.5 ? 4 : -4), baseY - palmH);
          ctx.stroke();
          ctx.fillStyle = 'rgba(138, 72, 28, 0.45)'.toJS;
          for (int f = 0; f < 5; f++) {
            final double fa = -pi * 0.85 + f * 0.42;
            ctx.beginPath();
            ctx.ellipse(px + cos(fa) * palmH * 0.28, baseY - palmH + sin(fa) * palmH * 0.2,
                palmH * 0.32, palmH * 0.08, fa, 0, pi * 2.0);
            ctx.fill();
          }
        }
        _drawHorizonRidge(ctx, w, h, h * 0.76, compact ? 10 : 28,
            'rgba(218, 128, 56, 0.36)', rng);
        _drawHorizonRidge(ctx, w, h, h * 0.84, compact ? 8 : 20,
            'rgba(184, 96, 40, 0.40)', rng);
        break;
      case WorldThemeId.farm:
        _drawSkySun(ctx, w * 0.16, h * 0.16, compact ? 15 : 42, '#ffe966');
        _drawHorizonRidge(ctx, w, h, h * 0.74, compact ? 14 : 38,
            'rgba(104, 194, 88, 0.34)', rng);
        _drawHorizonRidge(ctx, w, h, h * 0.83, compact ? 10 : 26,
            'rgba(74, 162, 64, 0.40)', rng);
        break;
      case WorldThemeId.city:
        _drawSkySun(ctx, w * 0.80, h * 0.22, compact ? 16 : 46, '#ffd278');
        // Two-layer distant city skyline silhouettes (skyscrapers + water towers + antennas).
        final int backCount = compact ? 10 : 22;
        final double btw = w / backCount;
        ctx.fillStyle = 'rgba(34, 30, 68, 0.44)'.toJS;
        for (int i = 0; i < backCount; i++) {
          final double th = h * (0.28 + rng.nextDouble() * 0.34);
          ctx.fillRect(i * btw, h - th, btw * 0.90, th);
        }
        ctx.fillStyle = 'rgba(20, 22, 46, 0.58)'.toJS;
        for (int i = 0; i < backCount; i++) {
          final double bx = i * btw + btw * 0.12;
          final double th = h * (0.18 + rng.nextDouble() * 0.28);
          final double bw = btw * 0.82;
          ctx.fillRect(bx, h - th, bw, th);
          if (i % 3 == 0) {
            ctx.fillRect(bx + bw * 0.48, h - th - (compact ? 10 : 28), 2,
                compact ? 10 : 28);
          }
        }
        break;
    }
  }

  static void _drawHorizonRidge(
    CanvasRenderingContext2D ctx,
    double w,
    double h,
    double baseY,
    double amp,
    String color,
    Random rng,
  ) {
    final double p1 = rng.nextDouble() * 2 * pi;
    final double p2 = rng.nextDouble() * 2 * pi;
    ctx.fillStyle = color.toJS;
    ctx.beginPath();
    ctx.moveTo(0, h);
    for (int i = 0; i <= 16; i++) {
      final double u = i / 16.0;
      final double y = baseY + sin(u * pi * 3.0 + p1) * amp * 0.65 +
          cos(u * pi * 6.5 + p2) * amp * 0.35;
      ctx.lineTo(u * w, y);
    }
    ctx.lineTo(w, h);
    ctx.closePath();
    ctx.fill();
  }

  static void _drawSkySun(
      CanvasRenderingContext2D ctx, double x, double y, double r, String color) {
    final CanvasGradient halo =
        ctx.createRadialGradient(x, y, r * 0.4, x, y, r * 3.1);
    halo.addColorStop(0.0, 'rgba(255, 248, 175, 0.55)');
    halo.addColorStop(1.0, 'rgba(255, 248, 175, 0.0)');
    ctx.fillStyle = halo;
    ctx.beginPath();
    ctx.arc(x, y, r * 3.1, 0, 2 * pi);
    ctx.fill();

    ctx.fillStyle = color.toJS;
    ctx.beginPath();
    ctx.arc(x, y, r, 0, 2 * pi);
    ctx.fill();
  }

  static void _drawSkyStars(CanvasRenderingContext2D ctx, double w, double h,
      int count, double time, int seed) {
    final int s = seed.abs() % 997;
    for (int i = 0; i < count; i++) {
      final double sx = ((i * 97 + s * 13 + 19) % 1000) / 1000.0 * w;
      final double sy = ((i * 53 + s * 7 + 11) % 740) / 1000.0 * h;
      final double twinkle =
          0.35 + 0.65 * (sin(time * 2.5 + i * 1.7 + s) * 0.5 + 0.5);
      final double sr = (i % 4 == 0 ? 2.2 : 1.3);
      ctx.fillStyle = 'rgba(255, 252, 224, $twinkle)'.toJS;
      ctx.beginPath();
      ctx.arc(sx, sy, sr, 0, 2 * pi);
      ctx.fill();
    }
  }

  static void _drawSkyClouds(CanvasRenderingContext2D ctx, double w, double h,
      double scale, double time, String color, double alpha, int seed,
      {double detailScale = 1.0}) {
    final double offset = (seed.abs() % 100) / 100.0;
    final int cloudCount = max(2, (6 * detailScale).round());
    ctx.save();
    ctx.globalAlpha = alpha;
    ctx.fillStyle = color.toJS;
    for (int i = 0; i < cloudCount; i++) {
      final double speed = 0.007 + (i % 3) * 0.0045;
      final double cx =
          (((i * 0.19 + offset) + time * speed) % 1.26 - 0.13) * w;
      final double cy = h * (0.12 + (i % 3) * 0.11);
      final double s = scale * (0.72 + (i % 3) * 0.22);
      ctx.beginPath();
      ctx.arc(cx - 24 * s, cy + 4 * s, 14 * s, 0, 2 * pi);
      ctx.arc(cx - 6 * s, cy - 6 * s, 20 * s, 0, 2 * pi);
      ctx.arc(cx + 16 * s, cy - 2 * s, 17 * s, 0, 2 * pi);
      ctx.arc(cx + 30 * s, cy + 5 * s, 13 * s, 0, 2 * pi);
      ctx.fill();
    }
    ctx.restore();
  }

  static void _drawAuroraRibbon(CanvasRenderingContext2D ctx, double w, double h,
      bool compact, double time,
      {double detailScale = 1.0}) {
    ctx.save();
    final int bands = detailScale < 0.8 ? 1 : 2;
    for (int band = 0; band < bands; band++) {
      ctx.strokeStyle = (band == 0
              ? 'rgba(116, 255, 212, 0.30)'
              : 'rgba(130, 210, 255, 0.24)')
          .toJS;
      ctx.lineWidth = compact ? 9 : 26;
      ctx.lineCap = 'round';
      ctx.beginPath();
      for (int i = 0; i <= 14; i++) {
        final double x = (i / 14.0) * w;
        final double y = h * (0.20 + band * 0.07) +
            sin(i * 0.6 + time * (0.65 + band * 0.2) + band) *
                (compact ? 7 : 22);
        if (i == 0) {
          ctx.moveTo(x, y);
        } else {
          ctx.lineTo(x, y);
        }
      }
      ctx.stroke();
    }
    ctx.restore();
  }

  static void _drawRisingEmbers(
      CanvasRenderingContext2D ctx, double w, double h, double time, int seed,
      {double detailScale = 1.0}) {
    final int s = seed.abs() % 500;
    final int count = max(6, (24 * detailScale).round());
    for (int i = 0; i < count; i++) {
      final double u = ((i * 71 + s) % 100) / 100.0;
      final double v = 1.0 - (((i * 0.17) + time * (0.08 + (i % 3) * 0.03)) % 1.0);
      final double x = u * w + sin(time * 2.2 + i) * 14.0;
      final double y = v * h;
      ctx.fillStyle = (i.isEven
              ? 'rgba(255, 214, 78, 0.72)'
              : 'rgba(255, 118, 42, 0.65)')
          .toJS;
      ctx.beginPath();
      ctx.arc(x, y, i % 3 == 0 ? 2.6 : 1.7, 0, 2 * pi);
      ctx.fill();
    }
  }

  static void _drawDriftingSnow(
      CanvasRenderingContext2D ctx, double w, double h, double time, int seed,
      {double detailScale = 1.0}) {
    final int s = seed.abs() % 500;
    final int count = max(6, (26 * detailScale).round());
    ctx.fillStyle = 'rgba(255, 255, 255, 0.68)'.toJS;
    for (int i = 0; i < count; i++) {
      final double u = ((i * 83 + s) % 100) / 100.0;
      final double v = ((i * 0.13) + time * (0.06 + (i % 3) * 0.025)) % 1.0;
      final double x = u * w + sin(time * 1.4 + i) * 16.0;
      final double y = v * h;
      ctx.beginPath();
      ctx.arc(x, y, i % 3 == 0 ? 2.5 : 1.6, 0, 2 * pi);
      ctx.fill();
    }
  }

  // =========================================================================
  // SHARED PROCEDURAL TERRAIN & THEMATIC BEDROCK BUILDING BLOCKS
  // =========================================================================

  static List<double> _buildHeightfield(
    int w,
    double baseY,
    double amp,
    Random rng, {
    int step = 20,
    double edgeDrop = 95.0,
    double minY = 230.0,
    double maxY = 820.0,
  }) {
    final int count = (w ~/ step) + 2;
    final int archetype = rng.nextInt(5);
    final double p1 = rng.nextDouble() * 2 * pi;
    final double p2 = rng.nextDouble() * 2 * pi;
    final double p3 = rng.nextDouble() * 2 * pi;
    final double f1 = 1.9 + rng.nextDouble() * 1.4;
    final double f2 = 4.2 + rng.nextDouble() * 2.2;
    final double f3 = 7.8 + rng.nextDouble() * 3.6;
    final bool flipAsym = rng.nextBool();

    final List<double> ys = List.filled(count, baseY);
    for (int i = 0; i < count; i++) {
      final double u = (i * step) / w;
      final double detail = sin(u * pi * f2 + p2) * amp * 0.28 +
          cos(u * pi * f3 + p3) * amp * 0.14;
      final double macro = switch (archetype) {
        // 1: Twin high cliffs flanking a deep central canyon/valley.
        1 => -cos(u * pi * 2.0) * amp * 0.92 +
            (u > 0.36 && u < 0.64 ? amp * 0.45 : 0.0),
        // 2: Towering central mesa/plateau flanked by low valleys.
        2 => cos(u * pi * 2.0) * amp * 0.92 -
            (u > 0.34 && u < 0.66 ? amp * 0.35 : 0.0),
        // 3: Quantized stepped battle terraces / cliff staircases.
        3 => ((((u * 5.0).floor() % 2 == 0) ? -1.0 : 1.0) * amp * 0.52) +
            ((u * 5.0).floor() - 2.0) * amp * 0.18,
        // 4: Asymmetric high fortress cliff on one side, low basin on the other.
        4 => ((flipAsym ? (0.5 - u) : (u - 0.5)) * 2.0) * amp * 0.95,
        // 0: Classic rolling hills.
        _ => sin(u * pi * f1 + p1) * amp * 0.58,
      };
      final double edgeDist = min(u, 1.0 - u);
      final double edgeFactor = edgeDist < 0.08 ? (1.0 - edgeDist / 0.08) : 0.0;
      final double y = (baseY + macro + detail + edgeFactor * edgeFactor * edgeDrop)
          .clamp(minY, maxY);
      ys[i] = y;
    }
    return ys;
  }

  static double _sampleHeight(List<double> heights, double x, int step) {
    final double idx = x / step;
    final int i0 = idx.floor().clamp(0, heights.length - 1);
    final int i1 = (i0 + 1).clamp(0, heights.length - 1);
    final double t = (idx - i0).clamp(0.0, 1.0);
    return heights[i0] * (1.0 - t) + heights[i1] * t;
  }

  static void _drawCartoonGround(
    CanvasRenderingContext2D ctx,
    int w,
    int h,
    List<double> heights,
    int step,
    Random rng, {
    required String fillTop,
    required String fillMid,
    required String fillBottom,
    required String outlineColor,
    required String turfTop,
    required String turfBottom,
    required String turfOutline,
    required String pebbleColor,
    double turfThickness = 26.0,
    double bottomPadding = 0.0,
    List<String>? layerBands,
  }) {
    final double bottomY = h + 6.0 - bottomPadding;

    ctx.save();
    ctx.beginPath();
    ctx.moveTo(-4.0, bottomY);
    for (int i = 0; i < heights.length; i++) {
      ctx.lineTo((i * step).toDouble(), heights[i]);
    }
    ctx.lineTo(w + 4.0, bottomY);
    ctx.closePath();

    final CanvasGradient bodyGrad =
        ctx.createLinearGradient(0, h * 0.35, 0, bottomY);
    bodyGrad.addColorStop(0.0, fillTop);
    bodyGrad.addColorStop(0.55, fillMid);
    bodyGrad.addColorStop(1.0, fillBottom);
    ctx.fillStyle = bodyGrad;
    ctx.fill();

    // Embedded pebbles, strata & optional cake/rock bands clipped to terrain body.
    ctx.save();
    ctx.clip();

    if (layerBands != null && layerBands.isNotEmpty) {
      final double bandH = 42.0;
      for (int b = 0; b < layerBands.length; b++) {
        ctx.fillStyle = layerBands[b].toJS;
        final double by = h * 0.56 + b * bandH * 1.45;
        ctx.fillRect(0, by, w.toDouble(), bandH);
      }
    }

    ctx.fillStyle = pebbleColor.toJS;
    for (int i = 0; i < 95; i++) {
      final double px = rng.nextDouble() * w;
      final double topY = _sampleHeight(heights, px, step);
      final double py =
          topY + 32.0 + rng.nextDouble() * max(20.0, bottomY - topY - 38.0);
      final double rx = 8.0 + rng.nextDouble() * 22.0;
      final double ry = 5.0 + rng.nextDouble() * 12.0;
      ctx.beginPath();
      ctx.ellipse(px, py, rx, ry, rng.nextDouble() * pi, 0, 2 * pi);
      ctx.fill();
    }
    ctx.restore();

    ctx.strokeStyle = outlineColor.toJS;
    ctx.lineWidth = 4.5;
    ctx.stroke();

    // Scalloped cartoon turf/snow/frosting cap hugging the surface.
    ctx.beginPath();
    for (int i = 0; i < heights.length; i++) {
      final double x = (i * step).toDouble();
      final double y = heights[i] - 4.0;
      if (i == 0) {
        ctx.moveTo(x, y);
      } else {
        ctx.lineTo(x, y);
      }
    }
    for (int i = heights.length - 1; i >= 0; i--) {
      final double x = (i * step).toDouble();
      final double scallop = (i.isEven ? 1.20 : 0.72) * turfThickness;
      ctx.lineTo(x, heights[i] + scallop);
    }
    ctx.closePath();

    final CanvasGradient turfGrad =
        ctx.createLinearGradient(0, h * 0.32, 0, h * 0.85);
    turfGrad.addColorStop(0.0, turfTop);
    turfGrad.addColorStop(1.0, turfBottom);
    ctx.fillStyle = turfGrad;
    ctx.fill();
    ctx.strokeStyle = turfOutline.toJS;
    ctx.lineWidth = 3.6;
    ctx.stroke();
    ctx.restore();
  }

  static void _drawFloatingCartoonIsland(
    CanvasRenderingContext2D ctx, {
    required double cx,
    required double cy,
    required double width,
    required double height,
    required String rockTop,
    required String rockBottom,
    required String rockOutline,
    required String turfTop,
    required String turfBottom,
    required String turfOutline,
  }) {
    final double hw = width * 0.5;
    ctx.save();
    ctx.translate(cx, cy);

    final CanvasGradient rockGrad = ctx.createLinearGradient(0, 0, 0, height);
    rockGrad.addColorStop(0.0, rockTop);
    rockGrad.addColorStop(1.0, rockBottom);
    ctx.fillStyle = rockGrad;
    ctx.strokeStyle = rockOutline.toJS;
    ctx.lineWidth = 3.8;
    ctx.beginPath();
    ctx.moveTo(-hw * 0.92, 0);
    ctx.quadraticCurveTo(-hw * 0.64, height * 0.70, -hw * 0.14, height);
    ctx.quadraticCurveTo(hw * 0.18, height * 0.90, hw * 0.42, height * 0.60);
    ctx.quadraticCurveTo(hw * 0.80, height * 0.40, hw * 0.92, 0);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    final CanvasGradient turfGrad = ctx.createLinearGradient(0, -18, 0, 18);
    turfGrad.addColorStop(0.0, turfTop);
    turfGrad.addColorStop(1.0, turfBottom);
    ctx.fillStyle = turfGrad;
    ctx.strokeStyle = turfOutline.toJS;
    ctx.lineWidth = 3.4;
    ctx.beginPath();
    ctx.moveTo(-hw, 4);
    ctx.quadraticCurveTo(-hw * 0.5, -18, 0, -14);
    ctx.quadraticCurveTo(hw * 0.55, -18, hw, 4);
    ctx.quadraticCurveTo(hw * 0.68, 16, hw * 0.35, 7);
    ctx.quadraticCurveTo(0, 19, -hw * 0.35, 8);
    ctx.quadraticCurveTo(-hw * 0.72, 16, -hw, 4);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    ctx.restore();
  }

  /// Draws a destructible hanging rope & wooden plank bridge between two points.
  static void _drawRopeBridge(CanvasRenderingContext2D ctx, double x0, double y0,
      double x1, double y1,
      {double sag = 28.0, String woodColor = '#b8763e'}) {
    ctx.save();
    final int planks = max(6, ((x1 - x0).abs() ~/ 22));
    // Twin sagging rope handrails.
    ctx.strokeStyle = '#5c3d1e'.toJS;
    ctx.lineWidth = 4.2;
    for (final double dy in const [-18.0, 2.0]) {
      ctx.beginPath();
      ctx.moveTo(x0, y0 + dy);
      ctx.quadraticCurveTo(
          (x0 + x1) * 0.5, (y0 + y1) * 0.5 + sag + dy, x1, y1 + dy);
      ctx.stroke();
    }
    // Wooden walkway planks.
    for (int i = 0; i <= planks; i++) {
      final double t = i / planks;
      final double px = x0 + (x1 - x0) * t;
      final double py = (1 - t) * (1 - t) * y0 +
          2 * (1 - t) * t * ((y0 + y1) * 0.5 + sag) +
          t * t * y1;
      ctx.fillStyle = woodColor.toJS;
      ctx.strokeStyle = '#331c0b'.toJS;
      ctx.lineWidth = 2.4;
      ctx.fillRect(px - 8, py - 4, 16, 10);
      ctx.strokeRect(px - 8, py - 4, 16, 10);
    }
    ctx.restore();
  }

  // -------------------------------------------------------------------------
  // UNMISTAKABLE THEMATIC INDESTRUCTIBLE BEDROCK SECTIONS
  // -------------------------------------------------------------------------

  static Map<String, String> _stylePalette(_BedrockStyle style) {
    switch (style) {
      case _BedrockStyle.ironVault:
        return {
          'top': '#747e91',
          'bottom': '#394050',
          'trim': '#f0b840',
          'rivet': '#ffe680',
          'accent': '#ffd04d',
        };
      case _BedrockStyle.gothicRune:
        return {
          'top': '#545c73',
          'bottom': '#232838',
          'trim': '#9b74e8',
          'rivet': '#d4a6ff',
          'accent': '#ff9c3b',
        };
      case _BedrockStyle.lavaForged:
        return {
          'top': '#5a4e61',
          'bottom': '#241e29',
          'trim': '#ff6a22',
          'rivet': '#ffd24d',
          'accent': '#ff8a2e',
        };
      case _BedrockStyle.frostCrystal:
        return {
          'top': '#b8f7ff',
          'bottom': '#2e8cd1',
          'trim': '#174882',
          'rivet': '#ffffff',
          'accent': '#e0fcff',
        };
      case _BedrockStyle.peppermintSteel:
        return {
          'top': '#ff7da8',
          'bottom': '#b5285c',
          'trim': '#ffffff',
          'rivet': '#fff2a6',
          'accent': '#ffffff',
        };
      case _BedrockStyle.titaniumHazard:
        return {
          'top': '#cdd9ed',
          'bottom': '#5f708a',
          'trim': '#ffbe2e',
          'rivet': '#ffe45e',
          'accent': '#242936',
        };
      case _BedrockStyle.toyBrick:
        return {
          'top': '#ff4d4d',
          'bottom': '#c41e28',
          'trim': '#ffe047',
          'rivet': '#48b8ff',
          'accent': '#ffe047',
        };
      case _BedrockStyle.mayanGold:
        return {
          'top': '#d4c18c',
          'bottom': '#7a6842',
          'trim': '#ffd238',
          'rivet': '#fff099',
          'accent': '#4fd974',
        };
      case _BedrockStyle.coralBasalt:
        return {
          'top': '#2a6f97',
          'bottom': '#133c55',
          'trim': '#48cae4',
          'rivet': '#90e0ef',
          'accent': '#ff758f',
        };
      case _BedrockStyle.sandstoneTomb:
        return {
          'top': '#d8a65a',
          'bottom': '#8a5a26',
          'trim': '#ffd166',
          'rivet': '#fff0a8',
          'accent': '#e07a38',
        };
      case _BedrockStyle.barnStone:
        return {
          'top': '#a87c56',
          'bottom': '#5e3c23',
          'trim': '#f4a261',
          'rivet': '#ffe0a3',
          'accent': '#e63946',
        };
      case _BedrockStyle.subwayConcrete:
        return {
          'top': '#5c677d',
          'bottom': '#2b3242',
          'trim': '#ff4dc4',
          'rivet': '#5ce6ff',
          'accent': '#ffbe2e',
        };
    }
  }

  /// Draws an unmistakable heavy armored indestructible bedrock block onto [bCtx]
  /// with double dark ink border, metallic bevel, thematic pattern, and embossed rivets.
  static void _drawBedrockBlock(
    CanvasRenderingContext2D bCtx, {
    required double x,
    required double y,
    required double w,
    required double h,
    required _BedrockStyle style,
    bool diagonalStripes = false,
  }) {
    if (w <= 8.0 || h <= 8.0) return;
    final Map<String, String> pal = _stylePalette(style);
    bCtx.save();
    final double r = max(0.0, min(9.0, min(w, h) * 0.22));

    // Metallic/stone gradient body.
    final CanvasGradient grad = bCtx.createLinearGradient(x, y, x, y + h);
    grad.addColorStop(0.0, pal['top']!);
    grad.addColorStop(1.0, pal['bottom']!);
    bCtx.fillStyle = grad;
    bCtx.beginPath();
    bCtx.roundRect(x, y, w, h, r.toJS);
    bCtx.fill();

    // Clipped thematic patterns & glossy steel bevel.
    bCtx.save();
    bCtx.beginPath();
    bCtx.roundRect(x, y, w, h, r.toJS);
    bCtx.clip();

    if (diagonalStripes ||
        style == _BedrockStyle.peppermintSteel ||
        style == _BedrockStyle.titaniumHazard) {
      bCtx.strokeStyle = (style == _BedrockStyle.peppermintSteel
              ? 'rgba(255, 255, 255, 0.55)'
              : 'rgba(16, 18, 26, 0.34)')
          .toJS;
      bCtx.lineWidth = 9.0;
      for (double sx = x - h; sx < x + w + h; sx += 24.0) {
        bCtx.beginPath();
        bCtx.moveTo(sx, y + h);
        bCtx.lineTo(sx + h, y);
        bCtx.stroke();
      }
    } else if (style == _BedrockStyle.frostCrystal) {
      // Faceted crystalline shine lines.
      bCtx.fillStyle = 'rgba(255, 255, 255, 0.28)'.toJS;
      bCtx.beginPath();
      bCtx.moveTo(x, y);
      bCtx.lineTo(x + w * 0.45, y);
      bCtx.lineTo(x + w * 0.25, y + h);
      bCtx.lineTo(x, y + h);
      bCtx.closePath();
      bCtx.fill();
    } else if (style == _BedrockStyle.ironVault) {
      // Heavy forged iron straps across the vault!
      bCtx.fillStyle = 'rgba(24, 28, 38, 0.45)'.toJS;
      bCtx.fillRect(x, y + h * 0.38, w, h * 0.24);
      bCtx.fillRect(x + w * 0.44, y, w * 0.12, h);
    }

    // Crisp specular highlight bar along top edge.
    bCtx.fillStyle = 'rgba(255, 255, 255, 0.32)'.toJS;
    bCtx.fillRect(x + 4, y + 4, w - 8, min(8.0, h * 0.26));

    // Bottom dark shadow bevel.
    bCtx.fillStyle = 'rgba(0, 0, 0, 0.28)'.toJS;
    bCtx.fillRect(x + 4, y + h - min(8.0, h * 0.24), w - 8, min(8.0, h * 0.24));
    bCtx.restore();

    // Inner bright thematic trim frame.
    bCtx.strokeStyle = pal['trim']!.toJS;
    bCtx.lineWidth = 2.8;
    bCtx.beginPath();
    bCtx.roundRect(x + 4, y + 4, w - 8, h - 8, max(0.0, r - 2).toJS);
    bCtx.stroke();

    // Heavy unmistakable outer armored border!
    bCtx.strokeStyle = '#12151f'.toJS;
    bCtx.lineWidth = 4.6;
    bCtx.beginPath();
    bCtx.roundRect(x, y, w, h, r.toJS);
    bCtx.stroke();

    // Center thematic emblem (keyhole / rune / diamond / X-bolt) for instant readability!
    final double cx = x + w * 0.5;
    final double cy = y + h * 0.5;
    if (w >= 46 && h >= 24) {
      bCtx.fillStyle = pal['accent']!.toJS;
      bCtx.strokeStyle = '#12151f'.toJS;
      bCtx.lineWidth = 2.0;
      if (style == _BedrockStyle.ironVault) {
        // Golden vault keyhole emblem!
        bCtx.beginPath();
        bCtx.arc(cx, cy - 3, 5.2, 0, 2 * pi);
        bCtx.fill();
        bCtx.stroke();
        bCtx.fillRect(cx - 2.6, cy, 5.2, 8.0);
        bCtx.strokeRect(cx - 2.6, cy, 5.2, 8.0);
      } else if (style == _BedrockStyle.gothicRune ||
          style == _BedrockStyle.lavaForged ||
          style == _BedrockStyle.mayanGold) {
        // Glowing diamond rune/gem!
        bCtx.beginPath();
        bCtx.moveTo(cx, cy - 8);
        bCtx.lineTo(cx + 8, cy);
        bCtx.lineTo(cx, cy + 8);
        bCtx.lineTo(cx - 8, cy);
        bCtx.closePath();
        bCtx.fill();
        bCtx.stroke();
      }
    }

    // Heavy embossed rivets along the edges!
    bCtx.fillStyle = pal['rivet']!.toJS;
    bCtx.strokeStyle = '#12151f'.toJS;
    bCtx.lineWidth = 1.6;
    final double inset = min(11.0, min(w, h) * 0.25);
    final int horizRivets = max(2, min(6, (w ~/ 46) + 1));
    for (int i = 0; i < horizRivets; i++) {
      final double rx = x + inset + (w - inset * 2) * (i / (horizRivets - 1));
      for (final double ry in [y + inset, y + h - inset]) {
        bCtx.beginPath();
        bCtx.arc(rx, ry, 3.6, 0, 2 * pi);
        bCtx.fill();
        bCtx.stroke();
      }
    }
    bCtx.restore();
  }

  /// Draws a classic Worms/Liero indestructible steel truss girder/bridge onto [bCtx]!
  static void _drawBedrockGirder(
    CanvasRenderingContext2D bCtx, {
    required double x,
    required double y,
    required double w,
    double h = 30.0,
    required _BedrockStyle style,
  }) {
    final Map<String, String> pal = _stylePalette(style);
    bCtx.save();
    // Solid backing web so projectiles never clip through girder gaps.
    bCtx.fillStyle = pal['bottom']!.toJS;
    bCtx.fillRect(x + 2, y + 2, w - 4, h - 4);

    // X-bracing diagonal truss struts!
    final int bays = max(3, (w ~/ 34));
    final double bayW = (w - 16) / bays;
    bCtx.strokeStyle = pal['top']!.toJS;
    bCtx.lineWidth = 4.2;
    for (int i = 0; i < bays; i++) {
      final double bx = x + 8 + i * bayW;
      bCtx.beginPath();
      bCtx.moveTo(bx, y + 6);
      bCtx.lineTo(bx + bayW, y + h - 6);
      bCtx.moveTo(bx + bayW, y + 6);
      bCtx.lineTo(bx, y + h - 6);
      bCtx.stroke();
    }

    // Top & bottom thick armored flanges.
    for (final double fy in [y, y + h - 9.0]) {
      final CanvasGradient fl = bCtx.createLinearGradient(x, fy, x, fy + 9);
      fl.addColorStop(0.0, pal['top']!);
      fl.addColorStop(1.0, pal['bottom']!);
      bCtx.fillStyle = fl;
      bCtx.fillRect(x, fy, w, 9.0);
      bCtx.strokeStyle = '#12151f'.toJS;
      bCtx.lineWidth = 3.2;
      bCtx.strokeRect(x, fy, w, 9.0);
    }

    // End-cap plates with bright bolts!
    for (final double ex in [x, x + w - 12.0]) {
      bCtx.fillStyle = pal['trim']!.toJS;
      bCtx.fillRect(ex, y, 12.0, h);
      bCtx.strokeStyle = '#12151f'.toJS;
      bCtx.lineWidth = 3.2;
      bCtx.strokeRect(ex, y, 12.0, h);
    }

    // Rivets along top flange.
    bCtx.fillStyle = pal['rivet']!.toJS;
    bCtx.strokeStyle = '#12151f'.toJS;
    bCtx.lineWidth = 1.4;
    for (double rx = x + 18; rx < x + w - 14; rx += 26) {
      bCtx.beginPath();
      bCtx.arc(rx, y + 4.5, 2.8, 0, 2 * pi);
      bCtx.fill();
      bCtx.stroke();
    }
    bCtx.restore();
  }

  /// Draws an indestructible armored vertical pillar/monolith with plinth & cap!
  static void _drawBedrockPillar(
    CanvasRenderingContext2D bCtx, {
    required double cx,
    required double topY,
    required double height,
    double width = 44.0,
    required _BedrockStyle style,
  }) {
    // Main armored column shaft.
    _drawBedrockBlock(
      bCtx,
      x: cx - width * 0.5,
      y: topY + 12,
      w: width,
      h: max(20.0, height - 24),
      style: style,
    );
    // Wider top capital & bottom base plinth!
    _drawBedrockBlock(
      bCtx,
      x: cx - width * 0.66,
      y: topY,
      w: width * 1.32,
      h: 18,
      style: style,
    );
    _drawBedrockBlock(
      bCtx,
      x: cx - width * 0.66,
      y: topY + height - 18,
      w: width * 1.32,
      h: 18,
      style: style,
    );
  }

  /// Draws an arched indestructible vault roof (e.g. cellar vault / dungeon arch)
  /// that shields a hollow tunnel or bunker underneath!
  static void _drawBedrockArchVault(
    CanvasRenderingContext2D bCtx, {
    required double cx,
    required double y,
    required double span,
    double thickness = 26.0,
    required _BedrockStyle style,
  }) {
    final Map<String, String> pal = _stylePalette(style);
    final double rOuter = span * 0.5;
    final double rInner = max(14.0, rOuter - thickness);
    bCtx.save();
    bCtx.beginPath();
    bCtx.arc(cx, y, rOuter, pi * 1.06, pi * 1.94);
    bCtx.arc(cx, y, rInner, pi * 1.94, pi * 1.06, true);
    bCtx.closePath();

    final CanvasGradient g =
        bCtx.createLinearGradient(cx, y - rOuter, cx, y - rInner * 0.5);
    g.addColorStop(0.0, pal['top']!);
    g.addColorStop(1.0, pal['bottom']!);
    bCtx.fillStyle = g;
    bCtx.fill();

    // Keystone & iron band dividers along the arch.
    bCtx.strokeStyle = pal['trim']!.toJS;
    bCtx.lineWidth = 3.2;
    for (int i = 1; i <= 5; i++) {
      final double a = pi * (1.08 + i * 0.14);
      bCtx.beginPath();
      bCtx.moveTo(cx + cos(a) * rInner, y + sin(a) * rInner);
      bCtx.lineTo(cx + cos(a) * rOuter, y + sin(a) * rOuter);
      bCtx.stroke();
    }

    bCtx.strokeStyle = '#12151f'.toJS;
    bCtx.lineWidth = 4.4;
    bCtx.beginPath();
    bCtx.arc(cx, y, rOuter, pi * 1.06, pi * 1.94);
    bCtx.arc(cx, y, rInner, pi * 1.94, pi * 1.06, true);
    bCtx.closePath();
    bCtx.stroke();

    // Bright rivets along the arch spine.
    bCtx.fillStyle = pal['rivet']!.toJS;
    bCtx.lineWidth = 1.4;
    final double rMid = (rOuter + rInner) * 0.5;
    for (int i = 0; i < 5; i++) {
      final double a = pi * (1.16 + i * 0.17);
      bCtx.beginPath();
      bCtx.arc(cx + cos(a) * rMid, y + sin(a) * rMid, 3.4, 0, 2 * pi);
      bCtx.fill();
      bCtx.stroke();
    }
    bCtx.restore();
  }

  // -------------------------------------------------------------------------
  // SHARED NATURE PROPS
  // -------------------------------------------------------------------------

  static void _drawPalmTree(CanvasRenderingContext2D ctx, double x, double y,
      double scale, double lean) {
    ctx.save();
    ctx.translate(x, y);
    ctx.strokeStyle = '#472a12'.toJS;
    ctx.lineWidth = 14.0 * scale;
    ctx.lineCap = 'round';
    ctx.beginPath();
    ctx.moveTo(0, 4);
    ctx.quadraticCurveTo(lean * 0.4, -44 * scale, lean, -88 * scale);
    ctx.stroke();

    ctx.strokeStyle = '#9c6635'.toJS;
    ctx.lineWidth = 9.0 * scale;
    ctx.beginPath();
    ctx.moveTo(0, 4);
    ctx.quadraticCurveTo(lean * 0.4, -44 * scale, lean, -88 * scale);
    ctx.stroke();

    ctx.translate(lean, -88 * scale);
    const List<double> angles = [-2.6, -1.85, -1.0, -0.25, 0.45, 1.05];
    for (int i = 0; i < angles.length; i++) {
      ctx.save();
      ctx.rotate(angles[i]);
      ctx.fillStyle = (i.isEven ? '#4fd647' : '#38b53a').toJS;
      ctx.strokeStyle = '#184f1a'.toJS;
      ctx.lineWidth = 2.6 * scale;
      ctx.beginPath();
      ctx.moveTo(0, 0);
      ctx.quadraticCurveTo(22 * scale, -14 * scale, 48 * scale, 5 * scale);
      ctx.quadraticCurveTo(22 * scale, 6 * scale, 0, 0);
      ctx.fill();
      ctx.stroke();
      ctx.restore();
    }
    ctx.fillStyle = '#633c1b'.toJS;
    ctx.strokeStyle = '#29170a'.toJS;
    ctx.lineWidth = 2.0 * scale;
    for (final double cx in const [-5.0, 5.0]) {
      ctx.beginPath();
      ctx.arc(cx * scale, 6 * scale, 6 * scale, 0, 2 * pi);
      ctx.fill();
      ctx.stroke();
    }
    ctx.restore();
  }

  static void _drawPineTree(
    CanvasRenderingContext2D ctx,
    double x,
    double y,
    double scale, {
    required String leafLight,
    required String leafDark,
    required String outline,
    bool snowyCap = false,
  }) {
    ctx.save();
    ctx.translate(x, y);
    ctx.fillStyle = '#734624'.toJS;
    ctx.strokeStyle = '#2b180b'.toJS;
    ctx.lineWidth = 2.4 * scale;
    ctx.fillRect(-6 * scale, -18 * scale, 12 * scale, 22 * scale);
    ctx.strokeRect(-6 * scale, -18 * scale, 12 * scale, 22 * scale);

    for (int tier = 0; tier < 3; tier++) {
      final double ty = (-18 - tier * 20) * scale;
      final double tw = (34 - tier * 7) * scale;
      final double th = (32 - tier * 3) * scale;
      ctx.fillStyle = (tier.isEven ? leafDark : leafLight).toJS;
      ctx.strokeStyle = outline.toJS;
      ctx.lineWidth = 2.8 * scale;
      ctx.beginPath();
      ctx.moveTo(0, ty - th);
      ctx.lineTo(-tw, ty);
      ctx.lineTo(tw, ty);
      ctx.closePath();
      ctx.fill();
      ctx.stroke();

      if (snowyCap) {
        ctx.fillStyle = '#ffffff'.toJS;
        ctx.beginPath();
        ctx.moveTo(0, ty - th);
        ctx.lineTo(-tw * 0.45, ty - th * 0.52);
        ctx.lineTo(tw * 0.45, ty - th * 0.52);
        ctx.closePath();
        ctx.fill();
      }
    }
    ctx.restore();
  }

  // =========================================================================
  // 1. VILLA â€” WHIMSICAL CROOKED SWEDISH GARDEN COTTAGE
  // =========================================================================
  /// Draws roomy, theme-specific buried underground relics, fossils, and
  /// secret pockets onto the solid terrain (`source-atop` / `destination-out`)
  /// so players discover them while blasting/digging below the surface.
  static void _drawBuriedUndergroundFeatures(
    CanvasRenderingContext2D ctx,
    WorldThemeId themeId,
    int w,
    int h,
    Random rng,
  ) {
    final double wf = w.toDouble();
    final double hf = h.toDouble();
    // Place buried items deep enough inside the ground layer (y ~ 0.78..0.90*h)
    // while keeping Desert's central pyramid tomb (0.50*w) untouched.
    final double leftX = wf * (0.16 + rng.nextDouble() * 0.08);
    final double rightX = wf * (0.74 + rng.nextDouble() * 0.08);
    final double deepY = hf * 0.83;

    void drawPocket(double cx, double cy, double pw, double ph, String rim) {
      ctx.save();
      ctx.globalCompositeOperation = 'source-atop';
      ctx.strokeStyle = rim.toJS;
      ctx.lineWidth = 10.0;
      ctx.beginPath();
      ctx.roundRect(cx - pw * 0.5, cy - ph * 0.5, pw, ph, 22.0.toJS);
      ctx.stroke();
      ctx.globalCompositeOperation = 'destination-out';
      ctx.fillStyle = '#000000'.toJS;
      ctx.beginPath();
      ctx.roundRect(cx - pw * 0.5, cy - ph * 0.5, pw, ph, 22.0.toJS);
      ctx.fill();
      ctx.restore();
    }

    ctx.save();
    switch (themeId) {
      case WorldThemeId.desert:
        // 1. Prehistoric Beachcomber Fossil (shark skeleton + surfboard + flip-flop).
        ctx.globalCompositeOperation = 'source-atop';
        ctx.save();
        ctx.translate(leftX, deepY);
        ctx.fillStyle = '#fef3c7'.toJS;
        ctx.strokeStyle = '#78350f'.toJS;
        ctx.lineWidth = 2.0;
        ctx.beginPath();
        ctx.ellipse(-26, 0, 26, 7, -0.2, 0, pi * 2.0);
        ctx.fill();
        ctx.stroke();
        ctx.fillStyle = '#06b6d4'.toJS;
        ctx.fillRect(-38, -2, 24, 4);
        ctx.strokeStyle = '#fef3c7'.toJS;
        ctx.lineWidth = 2.4;
        ctx.beginPath();
        ctx.moveTo(10, 4);
        ctx.lineTo(44, 4);
        for (final double rx in const [18.0, 26.0, 34.0]) {
          ctx.moveTo(rx, -4);
          ctx.lineTo(rx, 12);
        }
        ctx.stroke();
        ctx.restore();

        // 2. Cat-Mummy's Secret Cubby (gold-and-blue cat sarcophagus).
        drawPocket(rightX, deepY, 114, 74, '#b45309');
        ctx.globalCompositeOperation = 'source-over';
        ctx.save();
        ctx.translate(rightX, deepY + 28);
        ctx.fillStyle = '#eab308'.toJS;
        ctx.strokeStyle = '#1e3a8a'.toJS;
        ctx.lineWidth = 2.0;
        ctx.beginPath();
        ctx.roundRect(-12, -38, 24, 38, 6.0.toJS);
        ctx.fill();
        ctx.stroke();
        ctx.beginPath();
        ctx.moveTo(-10, -38);
        ctx.lineTo(-12, -48);
        ctx.lineTo(-3, -38);
        ctx.moveTo(10, -38);
        ctx.lineTo(12, -48);
        ctx.lineTo(3, -38);
        ctx.fill();
        ctx.fillStyle = '#22c55e'.toJS;
        ctx.beginPath();
        ctx.arc(-4, -28, 2.0, 0, pi * 2.0);
        ctx.arc(4, -28, 2.0, 0, pi * 2.0);
        ctx.fill();
        ctx.restore();
        break;

      case WorldThemeId.spooky:
        // 1. Vampire's Cozy Nap Nook (crimson velvet + coffin + alarm clock).
        drawPocket(leftX, deepY, 118, 76, '#7f1d1d');
        ctx.globalCompositeOperation = 'source-over';
        ctx.save();
        ctx.translate(leftX, deepY + 28);
        ctx.fillStyle = '#78350f'.toJS;
        ctx.strokeStyle = '#1c1917'.toJS;
        ctx.lineWidth = 2.0;
        ctx.fillRect(-30, -16, 46, 16);
        ctx.strokeRect(-30, -16, 46, 16);
        ctx.fillStyle = '#facc15'.toJS;
        ctx.beginPath();
        ctx.arc(28, -8, 7, 0, pi * 2.0);
        ctx.fill();
        ctx.stroke();
        ctx.restore();

        // 2. Mad-Scientist Relic Strata (copper coils + neon brain-in-a-jar).
        ctx.globalCompositeOperation = 'source-atop';
        ctx.save();
        ctx.translate(rightX, deepY);
        ctx.fillStyle = 'rgba(186, 230, 253, 0.72)'.toJS;
        ctx.strokeStyle = '#334155'.toJS;
        ctx.lineWidth = 2.2;
        ctx.beginPath();
        ctx.roundRect(-14, -20, 28, 36, 6.0.toJS);
        ctx.fill();
        ctx.stroke();
        ctx.fillStyle = '#84cc16'.toJS;
        ctx.beginPath();
        ctx.ellipse(0, 0, 9, 11, 0, 0, pi * 2.0);
        ctx.fill();
        ctx.restore();
        break;

      case WorldThemeId.volcano:
        // 1. Stuck Retro Mole-Drill Pod wedged diagonally in basalt!
        ctx.globalCompositeOperation = 'source-atop';
        ctx.save();
        ctx.translate(leftX, deepY);
        ctx.rotate(0.42);
        ctx.fillStyle = '#dc2626'.toJS;
        ctx.strokeStyle = '#1c1917'.toJS;
        ctx.lineWidth = 2.4;
        ctx.beginPath();
        ctx.roundRect(-24, -14, 34, 28, 6.0.toJS);
        ctx.fill();
        ctx.stroke();
        ctx.fillStyle = '#eab308'.toJS;
        ctx.beginPath();
        ctx.moveTo(10, -14);
        ctx.lineTo(34, 0);
        ctx.lineTo(10, 14);
        ctx.closePath();
        ctx.fill();
        ctx.stroke();
        ctx.restore();

        // 2. Superheated Magma-Popcorn Pocket!
        drawPocket(rightX, deepY, 114, 74, '#9a3412');
        ctx.globalCompositeOperation = 'source-over';
        ctx.save();
        ctx.translate(rightX, deepY + 26);
        ctx.fillStyle = '#ef4444'.toJS;
        ctx.fillRect(-14, -20, 28, 20);
        ctx.fillStyle = '#ffffff'.toJS;
        ctx.fillRect(-6, -20, 6, 20);
        ctx.fillStyle = '#fef08a'.toJS;
        for (final (double px, double py) in [(-10.0, -24.0), (0.0, -27.0), (9.0, -23.0), (20.0, -4.0)]) {
          ctx.beginPath();
          ctx.arc(px, py, 5.5, 0, pi * 2.0);
          ctx.fill();
        }
        ctx.restore();
        break;

      case WorldThemeId.glacier:
        // 1. Frozen Woolly Mammoth suspended in clear ice!
        ctx.globalCompositeOperation = 'source-atop';
        ctx.save();
        ctx.translate(leftX, deepY);
        ctx.fillStyle = '#78350f'.toJS;
        ctx.strokeStyle = '#291507'.toJS;
        ctx.lineWidth = 2.2;
        ctx.beginPath();
        ctx.ellipse(-6, 2, 24, 18, 0, 0, pi * 2.0);
        ctx.fill();
        ctx.stroke();
        ctx.beginPath();
        ctx.arc(16, -6, 13, 0, pi * 2.0);
        ctx.fill();
        ctx.stroke();
        ctx.strokeStyle = '#fef3c7'.toJS;
        ctx.lineWidth = 4.0;
        ctx.beginPath();
        ctx.moveTo(24, 2);
        ctx.quadraticCurveTo(38, 12, 42, -4);
        ctx.stroke();
        ctx.restore();

        // 2. Yeti's Cozy Ice-Cave Den (armchair & hot cocoa)!
        drawPocket(rightX, deepY, 114, 74, '#0284c7');
        ctx.globalCompositeOperation = 'source-over';
        ctx.save();
        ctx.translate(rightX, deepY + 26);
        ctx.fillStyle = '#dc2626'.toJS;
        ctx.fillRect(-20, -24, 22, 24);
        ctx.fillStyle = '#78350f'.toJS;
        ctx.fillRect(10, -10, 14, 10);
        ctx.fillStyle = '#ffffff'.toJS;
        ctx.fillRect(14, -18, 8, 8);
        ctx.restore();
        break;

      case WorldThemeId.candy:
        // 1. Gummy-Bear Rock-Candy Mine!
        ctx.globalCompositeOperation = 'source-atop';
        ctx.save();
        ctx.translate(leftX, deepY);
        ctx.fillStyle = '#ec4899'.toJS;
        for (final double vx in const [-26.0, -4.0, 18.0]) {
          ctx.beginPath();
          ctx.moveTo(vx, 12);
          ctx.lineTo(vx + 8, -18);
          ctx.lineTo(vx + 16, 12);
          ctx.closePath();
          ctx.fill();
        }
        ctx.fillStyle = '#facc15'.toJS;
        ctx.beginPath();
        ctx.arc(-18, -6, 6, pi, 0);
        ctx.fill();
        ctx.restore();

        // 2. "Prize Baked Inside the Cake" Capsule + Diamond Ring!
        drawPocket(rightX, deepY, 114, 74, '#be185d');
        ctx.globalCompositeOperation = 'source-over';
        ctx.save();
        ctx.translate(rightX, deepY + 24);
        ctx.fillStyle = '#facc15'.toJS;
        ctx.beginPath();
        ctx.arc(-14, -10, 12, 0, pi);
        ctx.fill();
        ctx.strokeStyle = '#eab308'.toJS;
        ctx.lineWidth = 3.0;
        ctx.beginPath();
        ctx.arc(10, -10, 8, 0, pi * 2.0);
        ctx.stroke();
        ctx.fillStyle = '#38bdf8'.toJS;
        ctx.beginPath();
        ctx.moveTo(10, -24);
        ctx.lineTo(16, -18);
        ctx.lineTo(10, -14);
        ctx.lineTo(4, -18);
        ctx.closePath();
        ctx.fill();
        ctx.restore();
        break;

      case WorldThemeId.lunar:
        // 1. Golden Swiss-Cheese Core + Space Mouse!
        ctx.globalCompositeOperation = 'source-atop';
        ctx.save();
        ctx.translate(wf * 0.56, deepY);
        ctx.fillStyle = '#facc15'.toJS;
        ctx.beginPath();
        ctx.roundRect(-48, -22, 96, 44, 14.0.toJS);
        ctx.fill();
        ctx.fillStyle = '#ca8a04'.toJS;
        for (final (double hx, double hy, double hr) in [
          (-26.0, -6.0, 7.0),
          (6.0, 8.0, 9.0),
          (28.0, -8.0, 6.0),
        ]) {
          ctx.beginPath();
          ctx.arc(hx, hy, hr, 0, pi * 2.0);
          ctx.fill();
        }
        ctx.restore();

        // 2. Crashed Retro Tin-Can Satellite!
        ctx.globalCompositeOperation = 'source-atop';
        ctx.save();
        ctx.translate(rightX, deepY);
        ctx.fillStyle = '#cbd5e1'.toJS;
        ctx.strokeStyle = '#334155'.toJS;
        ctx.lineWidth = 2.0;
        ctx.beginPath();
        ctx.arc(0, 0, 14, 0, pi * 2.0);
        ctx.fill();
        ctx.stroke();
        ctx.beginPath();
        ctx.moveTo(-10, -10);
        ctx.lineTo(-28, -24);
        ctx.moveTo(10, -10);
        ctx.lineTo(28, -24);
        ctx.stroke();
        ctx.fillStyle = '#ef4444'.toJS;
        ctx.beginPath();
        ctx.arc(0, -4, 3.0, 0, pi * 2.0);
        ctx.fill();
        ctx.restore();
        break;

      case WorldThemeId.toyland:
        // 1. Giant Wind-Up Clockwork Works (interlocking gears)!
        ctx.globalCompositeOperation = 'source-atop';
        ctx.save();
        ctx.translate(leftX, deepY);
        for (final (double gx, double gy, double gr, String gc) in [
          (-18.0, 0.0, 16.0, '#eab308'),
          (14.0, 8.0, 14.0, '#ef4444'),
          (16.0, -18.0, 11.0, '#3b82f6'),
        ]) {
          ctx.fillStyle = gc.toJS;
          ctx.strokeStyle = '#1e293b'.toJS;
          ctx.lineWidth = 2.0;
          ctx.beginPath();
          ctx.arc(gx, gy, gr, 0, pi * 2.0);
          ctx.fill();
          ctx.stroke();
        }
        ctx.restore();

        // 2. "Lost Under the Couch" Pocket (sock, coins & pencil)!
        drawPocket(rightX, deepY, 116, 74, '#92400e');
        ctx.globalCompositeOperation = 'source-over';
        ctx.save();
        ctx.translate(rightX, deepY + 24);
        ctx.fillStyle = '#ef4444'.toJS;
        ctx.fillRect(-24, -18, 12, 18);
        ctx.fillStyle = '#ffffff'.toJS;
        ctx.fillRect(-24, -12, 12, 4);
        ctx.fillStyle = '#facc15'.toJS;
        ctx.beginPath();
        ctx.arc(6, -6, 5, 0, pi * 2.0);
        ctx.arc(16, -5, 5, 0, pi * 2.0);
        ctx.fill();
        ctx.restore();
        break;

      case WorldThemeId.jungle:
        // 1. Giant Amber-Trapped Mosquito!
        ctx.globalCompositeOperation = 'source-atop';
        ctx.save();
        ctx.translate(leftX, deepY);
        ctx.fillStyle = '#f59e0b'.toJS;
        ctx.strokeStyle = '#78350f'.toJS;
        ctx.lineWidth = 2.4;
        ctx.beginPath();
        ctx.ellipse(0, 0, 26, 18, 0.2, 0, pi * 2.0);
        ctx.fill();
        ctx.stroke();
        ctx.fillStyle = '#1c1917'.toJS;
        ctx.beginPath();
        ctx.ellipse(0, 2, 8, 4, 0, 0, pi * 2.0);
        ctx.fill();
        ctx.fillStyle = 'rgba(255, 255, 255, 0.65)'.toJS;
        ctx.beginPath();
        ctx.ellipse(-4, -5, 9, 3.5, -0.5, 0, pi * 2.0);
        ctx.fill();
        ctx.restore();

        // 2. Golden Banana Idol Vault!
        drawPocket(rightX, deepY, 114, 74, '#57534e');
        ctx.globalCompositeOperation = 'source-over';
        ctx.save();
        ctx.translate(rightX, deepY + 26);
        ctx.fillStyle = '#991b1b'.toJS;
        ctx.fillRect(-18, -10, 36, 10);
        ctx.strokeStyle = '#facc15'.toJS;
        ctx.lineWidth = 5.0;
        ctx.lineCap = 'round';
        ctx.beginPath();
        ctx.arc(0, -22, 10, 0.2 * pi, 0.9 * pi);
        ctx.stroke();
        ctx.restore();
        break;

      case WorldThemeId.ocean:
        // 1. Buried Brass Deep-Sea Diving Helmet with glowing crab eyes!
        ctx.globalCompositeOperation = 'source-atop';
        ctx.save();
        ctx.translate(wf * 0.20, hf * 0.88);
        ctx.fillStyle = '#d97706'.toJS;
        ctx.strokeStyle = '#451a03'.toJS;
        ctx.lineWidth = 2.2;
        ctx.beginPath();
        ctx.arc(0, 0, 18, 0, pi * 2.0);
        ctx.fill();
        ctx.stroke();
        ctx.fillStyle = '#0f172a'.toJS;
        ctx.beginPath();
        ctx.arc(0, 0, 9, 0, pi * 2.0);
        ctx.fill();
        ctx.fillStyle = '#ef4444'.toJS;
        ctx.beginPath();
        ctx.arc(-3, 0, 2.2, 0, pi * 2.0);
        ctx.arc(3, 0, 2.2, 0, pi * 2.0);
        ctx.fill();
        ctx.restore();

        // 2. Sleeping Giant Clam Nook with glowing pink pearl!
        drawPocket(wf * 0.80, hf * 0.86, 110, 72, '#0e7490');
        ctx.globalCompositeOperation = 'source-over';
        ctx.save();
        ctx.translate(wf * 0.80, hf * 0.86 + 24);
        ctx.fillStyle = '#a855f7'.toJS;
        ctx.beginPath();
        ctx.ellipse(0, -6, 22, 10, 0, 0, pi);
        ctx.fill();
        ctx.fillStyle = '#fbcfe8'.toJS;
        ctx.beginPath();
        ctx.arc(0, -10, 7, 0, pi * 2.0);
        ctx.fill();
        ctx.restore();
        break;

      case WorldThemeId.farm:
        // 1. Colossal Underground Carrot!
        ctx.globalCompositeOperation = 'source-atop';
        ctx.save();
        ctx.translate(leftX, deepY);
        ctx.fillStyle = '#f97316'.toJS;
        ctx.strokeStyle = '#7c2d12'.toJS;
        ctx.lineWidth = 2.4;
        ctx.beginPath();
        ctx.moveTo(-18, -28);
        ctx.lineTo(18, -28);
        ctx.lineTo(0, 34);
        ctx.closePath();
        ctx.fill();
        ctx.stroke();
        ctx.restore();

        // 2. Badger's Timber-Propped Living Room!
        drawPocket(rightX, deepY, 116, 74, '#78350f');
        ctx.globalCompositeOperation = 'source-over';
        ctx.save();
        ctx.translate(rightX, deepY + 26);
        ctx.fillStyle = '#dc2626'.toJS;
        ctx.fillRect(-16, -14, 24, 14);
        ctx.fillStyle = '#ffffff'.toJS;
        ctx.fillRect(-10, -14, 6, 14);
        ctx.restore();
        break;

      case WorldThemeId.villa:
        // 1. Garden Gnomes' Secret Hot Tub!
        drawPocket(leftX, deepY, 118, 76, '#7c2d12');
        ctx.globalCompositeOperation = 'source-over';
        ctx.save();
        ctx.translate(leftX, deepY + 26);
        ctx.fillStyle = '#92400e'.toJS;
        ctx.fillRect(-26, -16, 52, 16);
        ctx.fillStyle = '#38bdf8'.toJS;
        ctx.fillRect(-22, -18, 44, 4);
        // Gnome red hat!
        ctx.fillStyle = '#ef4444'.toJS;
        ctx.beginPath();
        ctx.moveTo(-14, -18);
        ctx.lineTo(-8, -32);
        ctx.lineTo(-2, -18);
        ctx.closePath();
        ctx.fill();
        ctx.restore();

        // 2. Buried 1980s Time Capsule (cassette tape + roller skate)!
        ctx.globalCompositeOperation = 'source-atop';
        ctx.save();
        ctx.translate(rightX, deepY);
        ctx.fillStyle = '#94a3b8'.toJS;
        ctx.strokeStyle = '#1e293b'.toJS;
        ctx.lineWidth = 2.2;
        ctx.beginPath();
        ctx.roundRect(-22, -12, 44, 24, 8.0.toJS);
        ctx.fill();
        ctx.stroke();
        ctx.fillStyle = '#ec4899'.toJS;
        ctx.fillRect(-10, -6, 20, 12);
        ctx.restore();
        break;

      case WorldThemeId.city:
        // 1. 1983 Video-Game Landfill Layer buried under the deep foundation!
        ctx.globalCompositeOperation = 'source-atop';
        ctx.save();
        ctx.translate(wf * 0.25, hf * 0.94);
        for (int i = 0; i < 6; i++) {
          ctx.fillStyle = i.isEven ? '#9ca3af'.toJS : '#d6d3d1'.toJS;
          ctx.strokeStyle = '#1f2937'.toJS;
          ctx.lineWidth = 1.6;
          ctx.fillRect(-38 + i * 13, (i % 2) * 5 - 8, 12, 16);
          ctx.strokeRect(-38 + i * 13, (i % 2) * 5 - 8, 12, 16);
        }
        ctx.restore();

        // 2. Secret Heist Escape-Tunnel Room ("$" money bags)!
        drawPocket(wf * 0.72, hf * 0.93, 114, 70, '#475569');
        ctx.globalCompositeOperation = 'source-over';
        ctx.save();
        ctx.translate(wf * 0.72, hf * 0.93 + 24);
        for (final double mx in const [-16.0, 10.0]) {
          ctx.fillStyle = '#d97706'.toJS;
          ctx.beginPath();
          ctx.arc(mx, -10, 11, 0, pi * 2.0);
          ctx.fill();
          ctx.fillStyle = '#fef08a'.toJS;
          ctx.font = 'bold 10px sans-serif';
          ctx.textAlign = 'center';
          ctx.fillText(r'$', mx, -7);
        }
        ctx.restore();
        break;
    }
    ctx.restore();
  }

  /// Carves a bowl-shaped surface crater (`destination-out`) with a subtle
  /// shaded inner rim (`source-atop`) for sculpted static terrain variety.
  static void _carveTerrainCrater(
    CanvasRenderingContext2D ctx,
    double cx,
    double cy,
    double rx,
    double ry,
  ) {
    ctx.save();
    ctx.globalCompositeOperation = 'source-atop';
    ctx.strokeStyle = 'rgba(0, 0, 0, 0.28)'.toJS;
    ctx.lineWidth = 8.0;
    ctx.beginPath();
    ctx.ellipse(cx, cy, rx + 3, ry + 3, 0, 0, pi * 2.0);
    ctx.stroke();

    ctx.globalCompositeOperation = 'destination-out';
    ctx.fillStyle = '#000000'.toJS;
    ctx.beginPath();
    ctx.ellipse(cx, cy, rx, ry, 0, 0, pi * 2.0);
    ctx.fill();
    ctx.restore();
  }

  /// Draws a randomized stack of destructible themed crates/barrels/boxes
  /// (`26x26px` each) on top of [groundY] for varied cover.
  static void _drawCrateStack(
    CanvasRenderingContext2D ctx,
    double x,
    double groundY,
    Random rng, {
    String style = 'wood',
    int maxCols = 2,
  }) {
    const double s = 26.0;
    final int cols = 1 + rng.nextInt(maxCols);
    final (String fill, String stroke, String accent) = switch (style) {
      'hazard' => ('#ef4444', '#450a0a', '#facc15'),
      'gift' => ('#ec4899', '#831843', '#fef08a'),
      'ice' => ('#bae6fd', '#0369a1', '#f0f9ff'),
      'stone' => ('#a8a29e', '#44403c', '#eab308'),
      'hay' => ('#facc15', '#713f12', '#ca8a04'),
      _ => ('#c4874b', '#3b220e', '#8f5927'),
    };
    ctx.save();
    for (int c = 0; c < cols; c++) {
      final int stackH = 1 + rng.nextInt(2);
      final double bx = x + (c - (cols - 1) * 0.5) * (s + 2.0) - s * 0.5;
      for (int r = 0; r < stackH; r++) {
        final double by = groundY - (r + 1) * s + 2.0;
        final CanvasGradient boxGrad = ctx.createLinearGradient(bx, by, bx + s, by + s);
        boxGrad.addColorStop(0.0, fill);
        boxGrad.addColorStop(1.0, stroke);
        ctx.fillStyle = boxGrad;
        ctx.strokeStyle = stroke.toJS;
        ctx.lineWidth = 2.4;
        ctx.beginPath();
        ctx.roundRect(bx, by, s, s, 3.0.toJS);
        ctx.fill();
        ctx.stroke();

        // Inner recessed plank/panel & top-left highlight bevel.
        ctx.strokeStyle = 'rgba(255, 255, 255, 0.32)'.toJS;
        ctx.lineWidth = 1.4;
        ctx.strokeRect(bx + 2.5, by + 2.5, s - 5.0, s - 5.0);

        ctx.strokeStyle = accent.toJS;
        ctx.lineWidth = 2.0;
        if (style == 'gift' || style == 'hazard') {
          ctx.fillStyle = accent.toJS;
          ctx.fillRect(bx + s * 0.4, by + 2, s * 0.2, s - 4);
          ctx.fillRect(bx + 2, by + s * 0.4, s - 4, s * 0.2);
          if (style == 'gift') {
            // Bow loops on top of gift box!
            ctx.beginPath();
            ctx.arc(bx + s * 0.36, by - 2.0, 3.5, 0, pi * 2.0);
            ctx.arc(bx + s * 0.64, by - 2.0, 3.5, 0, pi * 2.0);
            ctx.fill();
          }
        } else {
          ctx.beginPath();
          ctx.moveTo(bx + 4, by + 4);
          ctx.lineTo(bx + s - 4, by + s - 4);
          ctx.moveTo(bx + s - 4, by + 4);
          ctx.lineTo(bx + 4, by + s - 4);
          ctx.stroke();
          // Corner rivets.
          ctx.fillStyle = stroke.toJS;
          for (final (double rx, double ry) in [
            (bx + 4.5, by + 4.5),
            (bx + s - 4.5, by + 4.5),
            (bx + 4.5, by + s - 4.5),
            (bx + s - 4.5, by + s - 4.5),
          ]) {
            ctx.beginPath();
            ctx.arc(rx, ry, 1.3, 0, pi * 2.0);
            ctx.fill();
          }
        }
      }
    }
    ctx.restore();
  }

  /// Big, visually unmistakable cartoon easter-egg setpieces per theme.
  static void _drawDesertSetpieces(
    CanvasRenderingContext2D ctx,
    List<double> heights,
    int step,
    int w,
    Random rng,
  ) {
    // 1. Giant Sandworm Maw + Secondary Segmented Tail erupting from dunes!
    final double mawX = w * (0.16 + rng.nextDouble() * 0.05);
    final double mawY = _sampleHeight(heights, mawX, step) + 6;
    ctx.save();
    ctx.translate(mawX, mawY);
    // Segmented armored worm collar rings.
    ctx.fillStyle = '#9333ea'.toJS;
    ctx.strokeStyle = '#3b0764'.toJS;
    ctx.lineWidth = 2.8;
    ctx.beginPath();
    ctx.arc(0, -16, 33, pi, 0);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#7e22ce'.toJS;
    ctx.beginPath();
    ctx.arc(0, -18, 26, pi, 0);
    ctx.fill();
    ctx.stroke();
    // Deep concentric throat & radial ring of sharp teeth.
    ctx.fillStyle = '#1c1917'.toJS;
    ctx.beginPath();
    ctx.arc(0, -18, 18, pi, 0);
    ctx.fill();
    ctx.fillStyle = '#fef3c7'.toJS;
    for (int i = 0; i < 8; i++) {
      final double a = pi + (i + 0.5) * (pi / 8.0);
      ctx.beginPath();
      ctx.moveTo(cos(a) * 19, -18 + sin(a) * 19);
      ctx.lineTo(cos(a) * 11, -18 + sin(a) * 11);
      ctx.lineTo(cos(a + 0.14) * 19, -18 + sin(a + 0.14) * 19);
      ctx.closePath();
      ctx.fill();
    }
    ctx.restore();

    // Curving segmented sandworm tail on opposite dune!
    final double tailX = w * (0.66 + rng.nextDouble() * 0.04);
    final double tailY = _sampleHeight(heights, tailX, step) + 4;
    ctx.save();
    ctx.translate(tailX, tailY);
    for (int s = 0; s < 4; s++) {
      ctx.fillStyle = s.isEven ? '#7e22ce'.toJS : '#d97706'.toJS;
      ctx.strokeStyle = '#3b0764'.toJS;
      ctx.lineWidth = 2.2;
      ctx.beginPath();
      ctx.ellipse(s * 6.0, -s * 11.0 - 6, 13.0 - s * 2.2, 8.0 - s * 1.0, 0.25, 0, pi * 2.0);
      ctx.fill();
      ctx.stroke();
    }
    ctx.restore();

    // 2. Lone Turquoise Porta-Potty with vent pipe, "OCCUPIED" sign & tumbleweed!
    final double ppX = w * (0.86 + rng.nextDouble() * 0.04);
    final double ppY = _sampleHeight(heights, ppX, step) + 2;
    ctx.save();
    ctx.translate(ppX, ppY);
    ctx.fillStyle = '#e2e8f0'.toJS;
    ctx.strokeStyle = '#083344'.toJS;
    ctx.lineWidth = 2.0;
    ctx.fillRect(6, -66, 6, 14);
    ctx.strokeRect(6, -66, 6, 14);
    ctx.fillStyle = '#06b6d4'.toJS;
    ctx.lineWidth = 2.6;
    ctx.beginPath();
    ctx.roundRect(-16, -54, 32, 54, 4.0.toJS);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#f8fafc'.toJS;
    ctx.fillRect(-14, -54, 28, 9);
    ctx.strokeRect(-10, -40, 20, 36);
    // Door vents & red occupied latch.
    ctx.fillStyle = '#0e7490'.toJS;
    for (final double vy in const [-36.0, -32.0, -28.0]) {
      ctx.fillRect(-6, vy, 12, 2);
    }
    ctx.fillStyle = '#ef4444'.toJS;
    ctx.fillRect(3, -22, 5, 5);
    // Tumbleweed resting at base!
    ctx.strokeStyle = '#92400e'.toJS;
    ctx.lineWidth = 1.6;
    ctx.beginPath();
    ctx.arc(-22, -7, 7, 0, pi * 2.0);
    ctx.stroke();
    ctx.restore();

    // 3. Painted-On Cliff Tunnel with paint bucket, brush & fused TNT Crate!
    final double tunX = w * (0.31 + rng.nextDouble() * 0.05);
    final double tunY = _sampleHeight(heights, tunX, step) + 4;
    ctx.save();
    ctx.translate(tunX, tunY);
    ctx.fillStyle = '#b45309'.toJS;
    ctx.strokeStyle = '#451a03'.toJS;
    ctx.lineWidth = 2.8;
    ctx.beginPath();
    ctx.roundRect(-30, -58, 60, 58, 7.0.toJS);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#09090b'.toJS;
    ctx.beginPath();
    ctx.arc(0, -24, 18, pi, 0);
    ctx.lineTo(18, 0);
    ctx.lineTo(-18, 0);
    ctx.closePath();
    ctx.fill();
    // Black paint bucket & brush!
    ctx.fillStyle = '#94a3b8'.toJS;
    ctx.fillRect(-26, -12, 10, 12);
    ctx.strokeRect(-26, -12, 10, 12);
    ctx.fillStyle = '#09090b'.toJS;
    ctx.fillRect(-25, -13, 8, 3);
    // Fused red TNT crate!
    ctx.fillStyle = '#dc2626'.toJS;
    ctx.fillRect(34, -24, 24, 24);
    ctx.strokeRect(34, -24, 24, 24);
    ctx.fillStyle = '#fef08a'.toJS;
    ctx.fillRect(36, -16, 20, 9);
    ctx.fillStyle = '#7f1d1d'.toJS;
    ctx.font = 'bold 7.5px sans-serif';
    ctx.textAlign = 'center';
    ctx.fillText('TNT', 46, -9);
    ctx.strokeStyle = '#fbbf24'.toJS;
    ctx.lineWidth = 1.8;
    ctx.beginPath();
    ctx.moveTo(46, -24);
    ctx.quadraticCurveTo(50, -34, 58, -32);
    ctx.stroke();
    ctx.restore();
  }

  static void _drawSpookySetpieces(
    CanvasRenderingContext2D ctx,
    List<double> heights,
    int step,
    int w,
    Random rng,
  ) {
    // 1. Crypt Disco Ball with faceted grid, dual light beams & dancing skeleton!
    final double dbX = w * 0.50;
    final double dbY = _sampleHeight(heights, dbX, step) - 18;
    ctx.save();
    ctx.translate(dbX, dbY);
    ctx.fillStyle = 'rgba(192, 132, 252, 0.24)'.toJS;
    ctx.beginPath();
    ctx.moveTo(0, 0);
    ctx.lineTo(-42, 46);
    ctx.lineTo(10, 46);
    ctx.closePath();
    ctx.fill();
    ctx.fillStyle = 'rgba(34, 211, 238, 0.22)'.toJS;
    ctx.beginPath();
    ctx.moveTo(0, 0);
    ctx.lineTo(-10, 46);
    ctx.lineTo(42, 46);
    ctx.closePath();
    ctx.fill();
    ctx.fillStyle = '#e2e8f0'.toJS;
    ctx.strokeStyle = '#334155'.toJS;
    ctx.lineWidth = 2.0;
    ctx.beginPath();
    ctx.arc(0, 0, 13, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.strokeStyle = '#94a3b8'.toJS;
    ctx.lineWidth = 1.0;
    ctx.beginPath();
    ctx.moveTo(-13, 0);
    ctx.lineTo(13, 0);
    ctx.moveTo(0, -13);
    ctx.lineTo(0, 13);
    ctx.stroke();
    ctx.restore();

    // 2. Ghost-Trap Box tethered by cable to bubbling Neon Ectoplasm Slime Puddle!
    final double gtX = w * (0.28 + rng.nextDouble() * 0.06);
    final double gtY = _sampleHeight(heights, gtX, step) + 2;
    ctx.save();
    ctx.translate(gtX, gtY);
    ctx.strokeStyle = '#18181b'.toJS;
    ctx.lineWidth = 2.6;
    ctx.beginPath();
    ctx.moveTo(12, -6);
    ctx.quadraticCurveTo(22, -16, 30, -2);
    ctx.stroke();
    ctx.fillStyle = '#84cc16'.toJS;
    ctx.beginPath();
    ctx.ellipse(38, 0, 24, 6.5, 0, 0, pi * 2.0);
    ctx.fill();
    ctx.fillStyle = '#bef264'.toJS;
    ctx.beginPath();
    ctx.arc(34, -6, 3.5, 0, pi * 2.0);
    ctx.arc(44, -8, 2.5, 0, pi * 2.0);
    ctx.fill();
    ctx.fillStyle = '#facc15'.toJS;
    ctx.strokeStyle = '#18181b'.toJS;
    ctx.lineWidth = 2.2;
    ctx.fillRect(-15, -14, 30, 14);
    ctx.strokeRect(-15, -14, 30, 14);
    ctx.fillStyle = '#18181b'.toJS;
    for (final double sx in const [-10.0, 0.0, 10.0]) {
      ctx.fillRect(sx - 2, -14, 4, 14);
    }
    ctx.fillStyle = '#ef4444'.toJS;
    ctx.beginPath();
    ctx.arc(-8, -17, 2.5, 0, pi * 2.0);
    ctx.fill();
    ctx.restore();
  }

  static void _drawVolcanoSetpieces(
    CanvasRenderingContext2D ctx,
    List<double> heights,
    int step,
    int w,
    int h,
    Random rng,
  ) {
    // 1. Chrome Robot Arm giving a heroic Thumbs-Up out of bubbling lava!
    final double armX = w * (0.52 + (rng.nextDouble() - 0.5) * 0.08);
    final double armY = h - 28.0;
    ctx.save();
    ctx.translate(armX, armY);
    final CanvasGradient chrome = ctx.createLinearGradient(-10, -68, 12, 0);
    chrome.addColorStop(0.0, '#f8fafc');
    chrome.addColorStop(0.5, '#94a3b8');
    chrome.addColorStop(1.0, '#475569');
    ctx.fillStyle = chrome;
    ctx.strokeStyle = '#1e293b'.toJS;
    ctx.lineWidth = 2.4;
    ctx.fillRect(-8, -36, 16, 38);
    ctx.strokeRect(-8, -36, 16, 38);
    ctx.beginPath();
    ctx.roundRect(-12, -54, 24, 20, 5.0.toJS);
    ctx.fill();
    ctx.stroke();
    ctx.beginPath();
    ctx.roundRect(-4, -70, 9, 18, 4.0.toJS);
    ctx.fill();
    ctx.stroke();
    // Knuckle lines & lava glow ring at wrist.
    ctx.strokeStyle = '#334155'.toJS;
    ctx.lineWidth = 1.5;
    for (final double ky in const [-48.0, -43.0, -38.0]) {
      ctx.beginPath();
      ctx.moveTo(4, ky);
      ctx.lineTo(11, ky);
      ctx.stroke();
    }
    ctx.fillStyle = '#fb923c'.toJS;
    ctx.beginPath();
    ctx.ellipse(0, 2, 16, 4.5, 0, 0, pi * 2.0);
    ctx.fill();
    ctx.restore();

    // 2. Hot-Pink Flamingo Floatie wearing sunglasses + tiny beach umbrella!
    final double flX = w * 0.34;
    final double flY = h - 22.0;
    ctx.save();
    ctx.translate(flX, flY);
    ctx.fillStyle = '#f472b6'.toJS;
    ctx.strokeStyle = '#831843'.toJS;
    ctx.lineWidth = 2.2;
    ctx.beginPath();
    ctx.ellipse(0, 0, 23, 10, 0, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#f9a8d4'.toJS;
    ctx.beginPath();
    ctx.ellipse(-2, -3, 12, 5, 0, 0, pi * 2.0);
    ctx.fill();
    ctx.fillStyle = '#f472b6'.toJS;
    ctx.beginPath();
    ctx.arc(14, -19, 7, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#18181b'.toJS;
    ctx.beginPath();
    ctx.moveTo(21, -19);
    ctx.lineTo(27, -15);
    ctx.lineTo(21, -14);
    ctx.closePath();
    ctx.fill();
    ctx.fillRect(11, -22, 9, 4);
    ctx.restore();
  }

  static void _drawGlacierSetpieces(
    CanvasRenderingContext2D ctx,
    List<double> heights,
    int step,
    int w,
    Random rng,
  ) {
    // 1. Frozen-Solid Caveman with bone club in a Clear Ice Cube!
    final double iceX = w * (0.34 + rng.nextDouble() * 0.06);
    final double iceY = _sampleHeight(heights, iceX, step) + 2;
    ctx.save();
    ctx.translate(iceX, iceY);
    ctx.fillStyle = 'rgba(186, 230, 253, 0.82)'.toJS;
    ctx.strokeStyle = '#0284c7'.toJS;
    ctx.lineWidth = 2.6;
    ctx.fillRect(-25, -54, 50, 54);
    ctx.strokeRect(-25, -54, 50, 54);
    // Caveman inside ice: spotted tunic, wide eyes & bone club!
    ctx.fillStyle = '#d97706'.toJS;
    ctx.fillRect(-10, -32, 20, 22);
    ctx.fillStyle = '#78350f'.toJS;
    ctx.beginPath();
    ctx.arc(-4, -26, 2.5, 0, pi * 2.0);
    ctx.arc(4, -18, 2.5, 0, pi * 2.0);
    ctx.fill();
    ctx.fillStyle = '#fde68a'.toJS;
    ctx.beginPath();
    ctx.arc(0, -40, 8.5, 0, pi * 2.0);
    ctx.fill();
    ctx.fillStyle = '#ffffff'.toJS;
    ctx.beginPath();
    ctx.arc(-3, -41, 2.4, 0, pi * 2.0);
    ctx.arc(3, -41, 2.4, 0, pi * 2.0);
    ctx.fill();
    ctx.fillStyle = '#f5f5f4'.toJS;
    ctx.fillRect(11, -38, 5, 18);
    // Ice sheen diagonal highlight.
    ctx.strokeStyle = 'rgba(255, 255, 255, 0.72)'.toJS;
    ctx.lineWidth = 3.0;
    ctx.beginPath();
    ctx.moveTo(-18, -48);
    ctx.lineTo(-6, -36);
    ctx.moveTo(8, -16);
    ctx.lineTo(18, -6);
    ctx.stroke();
    ctx.restore();

    // 2. Yellow Submarine Conning Tower & Periscope bursting through pack ice!
    final double subX = w * (0.86 + rng.nextDouble() * 0.04);
    final double subY = _sampleHeight(heights, subX, step) + 2;
    ctx.save();
    ctx.translate(subX, subY);
    ctx.fillStyle = '#facc15'.toJS;
    ctx.strokeStyle = '#713f12'.toJS;
    ctx.lineWidth = 2.4;
    ctx.beginPath();
    ctx.roundRect(-24, -28, 48, 28, 8.0.toJS);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#eab308'.toJS;
    ctx.fillRect(-24, -18, 48, 4);
    ctx.fillRect(-4, -48, 8, 22);
    ctx.strokeRect(-4, -48, 8, 22);
    ctx.fillRect(-4, -48, 17, 7);
    ctx.strokeRect(-4, -48, 17, 7);
    ctx.fillStyle = '#38bdf8'.toJS;
    ctx.beginPath();
    ctx.arc(-9, -13, 4.5, 0, pi * 2.0);
    ctx.arc(9, -13, 4.5, 0, pi * 2.0);
    ctx.arc(13, -44.5, 2.5, 0, pi * 2.0);
    ctx.fill();
    ctx.restore();
  }

  static void _drawCandySetpieces(
    CanvasRenderingContext2D ctx,
    List<double> heights,
    int step,
    int w,
    Random rng,
  ) {
    // 1. Colossal Cracked Jawbreaker Meteor with rainbow layers & tiny pickaxe!
    final double jbX = w * (0.22 + rng.nextDouble() * 0.06);
    final double jbY = _sampleHeight(heights, jbX, step) + 4;
    ctx.save();
    ctx.translate(jbX, jbY - 22);
    const List<String> layers = ['#ec4899', '#facc15', '#38bdf8', '#4ade80', '#ffffff'];
    for (int i = 0; i < layers.length; i++) {
      ctx.fillStyle = layers[i].toJS;
      ctx.strokeStyle = '#4a044e'.toJS;
      ctx.lineWidth = 2.2;
      ctx.beginPath();
      ctx.arc(0, 0, 29.0 - i * 5.2, 0, pi * 2.0);
      ctx.fill();
      if (i == 0) ctx.stroke();
    }
    // Tiny pickaxe wedged in the top!
    ctx.strokeStyle = '#78350f'.toJS;
    ctx.lineWidth = 3.0;
    ctx.beginPath();
    ctx.moveTo(4, -24);
    ctx.lineTo(14, -42);
    ctx.stroke();
    ctx.strokeStyle = '#94a3b8'.toJS;
    ctx.beginPath();
    ctx.moveTo(6, -42);
    ctx.lineTo(22, -38);
    ctx.stroke();
    ctx.restore();

    // 2. Fizzing Cola-Bottle Geyser with tumbling mints & foamy plume!
    final double cbX = w * (0.78 + rng.nextDouble() * 0.05);
    final double cbY = _sampleHeight(heights, cbX, step) + 2;
    ctx.save();
    ctx.translate(cbX, cbY);
    ctx.rotate(-0.18);
    ctx.fillStyle = '#78350f'.toJS;
    ctx.strokeStyle = '#291507'.toJS;
    ctx.lineWidth = 2.4;
    ctx.beginPath();
    ctx.roundRect(-13, -48, 26, 48, 8.0.toJS);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#ef4444'.toJS;
    ctx.fillRect(-13, -32, 26, 12);
    ctx.fillStyle = '#ffffff'.toJS;
    ctx.beginPath();
    ctx.arc(-2, -52, 3.2, 0, pi * 2.0);
    ctx.arc(3, -55, 3.2, 0, pi * 2.0);
    ctx.fill();
    ctx.fillStyle = '#fef3c7'.toJS;
    for (final List<double> b in const [
      [0.0, -60.0, 9.5],
      [-7.0, -72.0, 7.5],
      [8.0, -78.0, 6.5],
      [0.0, -88.0, 5.5],
    ]) {
      ctx.beginPath();
      ctx.arc(b[0], b[1], b[2], 0, pi * 2.0);
      ctx.fill();
    }
    ctx.restore();
  }

  static void _drawLunarSetpieces(
    CanvasRenderingContext2D ctx,
    List<double> heights,
    int step,
    int w,
    Random rng,
  ) {
    // 1. Parked Cherry-Red Convertible in Space with windshield & astronaut!
    final double carX = w * (0.44 + rng.nextDouble() * 0.06);
    final double carY = _sampleHeight(heights, carX, step) + 2;
    ctx.save();
    ctx.translate(carX, carY);
    ctx.fillStyle = '#ef4444'.toJS;
    ctx.strokeStyle = '#450a0a'.toJS;
    ctx.lineWidth = 2.4;
    ctx.beginPath();
    ctx.roundRect(-30, -22, 60, 16, 6.0.toJS);
    ctx.fill();
    ctx.stroke();
    // Windshield & chrome bumper!
    ctx.strokeStyle = '#38bdf8'.toJS;
    ctx.lineWidth = 3.0;
    ctx.beginPath();
    ctx.moveTo(8, -22);
    ctx.lineTo(18, -32);
    ctx.stroke();
    ctx.fillStyle = '#ffffff'.toJS;
    ctx.strokeStyle = '#1e293b'.toJS;
    ctx.lineWidth = 2.0;
    ctx.beginPath();
    ctx.arc(-4, -29, 7.5, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#facc15'.toJS;
    ctx.fillRect(-2, -31, 6, 4);
    ctx.fillStyle = '#18181b'.toJS;
    ctx.beginPath();
    ctx.arc(-17, -5, 7.5, 0, pi * 2.0);
    ctx.arc(17, -5, 7.5, 0, pi * 2.0);
    ctx.fill();
    ctx.fillStyle = '#cbd5e1'.toJS;
    ctx.beginPath();
    ctx.arc(-17, -5, 3.0, 0, pi * 2.0);
    ctx.arc(17, -5, 3.0, 0, pi * 2.0);
    ctx.fill();
    ctx.restore();

    // 2. Mini-Saucer with Glowing Green Cow-Abduction Beam & Spotted Cow!
    final double ufoX = w * (0.72 + rng.nextDouble() * 0.05);
    final double ufoY = _sampleHeight(heights, ufoX, step) - 64;
    ctx.save();
    ctx.translate(ufoX, ufoY);
    ctx.fillStyle = 'rgba(132, 204, 22, 0.32)'.toJS;
    ctx.beginPath();
    ctx.moveTo(-10, 8);
    ctx.lineTo(-28, 62);
    ctx.lineTo(28, 62);
    ctx.lineTo(10, 8);
    ctx.closePath();
    ctx.fill();
    ctx.fillStyle = '#38bdf8'.toJS;
    ctx.strokeStyle = '#0f172a'.toJS;
    ctx.lineWidth = 2.0;
    ctx.beginPath();
    ctx.arc(0, -3, 12, pi, 0);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#94a3b8'.toJS;
    ctx.beginPath();
    ctx.ellipse(0, 0, 28, 8.5, 0, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    // Dangling spotted cow inside beam!
    ctx.fillStyle = '#ffffff'.toJS;
    ctx.beginPath();
    ctx.ellipse(0, 36, 11, 6.5, 0.25, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#18181b'.toJS;
    ctx.beginPath();
    ctx.arc(-3, 35, 3, 0, pi * 2.0);
    ctx.arc(4, 38, 2.5, 0, pi * 2.0);
    ctx.fill();
    ctx.restore();
  }

  static void _drawToylandSetpieces(
    CanvasRenderingContext2D ctx,
    List<double> heights,
    int step,
    int w,
    Random rng,
  ) {
    // 1. Giant Squeaky Yellow Rubber Duck with Pirate Eyepatch & Wing!
    final double dkX = w * (0.37 + rng.nextDouble() * 0.06);
    final double dkY = _sampleHeight(heights, dkX, step) + 2;
    ctx.save();
    ctx.translate(dkX, dkY);
    ctx.fillStyle = '#facc15'.toJS;
    ctx.strokeStyle = '#713f12'.toJS;
    ctx.lineWidth = 2.6;
    ctx.beginPath();
    ctx.ellipse(0, -16, 27, 16, 0, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#fde047'.toJS;
    ctx.beginPath();
    ctx.ellipse(-4, -15, 13, 8, -0.15, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#facc15'.toJS;
    ctx.beginPath();
    ctx.arc(15, -36, 13, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#f97316'.toJS;
    ctx.beginPath();
    ctx.ellipse(28, -34, 8, 4.5, 0, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.strokeStyle = '#0f172a'.toJS;
    ctx.lineWidth = 2.0;
    ctx.beginPath();
    ctx.moveTo(4, -42);
    ctx.lineTo(26, -34);
    ctx.stroke();
    ctx.fillStyle = '#0f172a'.toJS;
    ctx.beginPath();
    ctx.arc(18, -38, 4.0, 0, pi * 2.0);
    ctx.fill();
    ctx.restore();

    // 2. Sprung Jack-in-the-Box Jester with hinged lid, crank & jester bells!
    final double jbX = w * (0.62 + rng.nextDouble() * 0.06);
    final double jbY = _sampleHeight(heights, jbX, step) + 2;
    ctx.save();
    ctx.translate(jbX, jbY);
    ctx.fillStyle = '#ef4444'.toJS;
    ctx.strokeStyle = '#1e293b'.toJS;
    ctx.lineWidth = 2.4;
    ctx.fillRect(-19, -32, 38, 32);
    ctx.strokeRect(-19, -32, 38, 32);
    ctx.fillStyle = '#fef08a'.toJS;
    ctx.fillRect(-11, -32, 8, 32);
    ctx.fillRect(5, -32, 8, 32);
    // Open lid & crank handle.
    ctx.fillStyle = '#3b82f6'.toJS;
    ctx.fillRect(-28, -40, 12, 8);
    ctx.strokeRect(-28, -40, 12, 8);
    ctx.strokeStyle = '#64748b'.toJS;
    ctx.lineWidth = 3.0;
    ctx.beginPath();
    ctx.moveTo(0, -32);
    ctx.lineTo(-8, -44);
    ctx.lineTo(8, -54);
    ctx.lineTo(0, -64);
    ctx.stroke();
    ctx.fillStyle = '#a855f7'.toJS;
    ctx.beginPath();
    ctx.arc(0, -72, 10, 0, pi * 2.0);
    ctx.fill();
    ctx.fillStyle = '#facc15'.toJS;
    ctx.beginPath();
    ctx.arc(-11, -82, 3.5, 0, pi * 2.0);
    ctx.arc(11, -82, 3.5, 0, pi * 2.0);
    ctx.fill();
    ctx.restore();
  }

  static void _drawJungleSetpieces(
    CanvasRenderingContext2D ctx,
    List<double> heights,
    int step,
    int w,
    Random rng,
  ) {
    // 1. Temple Rolling Stone Boulder + Dropped Fedora Hat & Coiled Whip!
    final double bX = w * (0.28 + rng.nextDouble() * 0.06);
    final double bY = _sampleHeight(heights, bX, step) + 2;
    ctx.save();
    ctx.translate(bX, bY);
    ctx.fillStyle = '#78716c'.toJS;
    ctx.strokeStyle = '#292524'.toJS;
    ctx.lineWidth = 3.0;
    ctx.beginPath();
    ctx.arc(0, -28, 28, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.strokeStyle = '#44403c'.toJS;
    ctx.lineWidth = 2.0;
    ctx.beginPath();
    ctx.moveTo(-12, -40);
    ctx.lineTo(4, -26);
    ctx.lineTo(-4, -14);
    ctx.stroke();
    // Dropped brown fedora with dark band!
    ctx.fillStyle = '#92400e'.toJS;
    ctx.strokeStyle = '#292524'.toJS;
    ctx.beginPath();
    ctx.ellipse(38, -4, 15, 4.5, 0, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.fillRect(30, -14, 16, 10);
    ctx.fillStyle = '#1c1917'.toJS;
    ctx.fillRect(30, -8, 16, 3);
    ctx.restore();

    // 2. Giant Googly-Eyed Carnivorous Flytrap with teeth & pith helmet!
    final double fpX = w * (0.74 + rng.nextDouble() * 0.05);
    final double fpY = _sampleHeight(heights, fpX, step) + 2;
    ctx.save();
    ctx.translate(fpX, fpY);
    ctx.strokeStyle = '#15803d'.toJS;
    ctx.lineWidth = 6.5;
    ctx.beginPath();
    ctx.moveTo(0, 0);
    ctx.quadraticCurveTo(-8, -24, 0, -44);
    ctx.stroke();
    ctx.fillStyle = '#dc2626'.toJS;
    ctx.strokeStyle = '#450a0a'.toJS;
    ctx.lineWidth = 2.4;
    ctx.beginPath();
    ctx.arc(0, -52, 19, 0.18 * pi, 1.82 * pi);
    ctx.lineTo(0, -52);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#ffffff'.toJS;
    for (final double tx in const [6.0, 12.0]) {
      ctx.beginPath();
      ctx.arc(tx, -57, 2.2, 0, pi * 2.0);
      ctx.arc(tx, -47, 2.2, 0, pi * 2.0);
      ctx.fill();
    }
    ctx.beginPath();
    ctx.arc(-6, -65, 5.5, 0, pi * 2.0);
    ctx.arc(5, -63, 5.5, 0, pi * 2.0);
    ctx.fill();
    ctx.fillStyle = '#0f172a'.toJS;
    ctx.beginPath();
    ctx.arc(-6, -65, 2.2, 0, pi * 2.0);
    ctx.arc(5, -63, 2.2, 0, pi * 2.0);
    ctx.fill();
    ctx.restore();
  }

  static void _drawOceanSetpieces(
    CanvasRenderingContext2D ctx,
    double Function(double) lowerSurfaceY,
    double wf,
  ) {
    // 1. Sunken Cartoon Pineapple House with cross-hatch skin & steel vault door!
    final double px = wf * 0.21;
    final double py = lowerSurfaceY(px) + 4;
    ctx.save();
    ctx.translate(px, py);
    ctx.fillStyle = '#16a34a'.toJS;
    for (final double a in const [-0.45, 0.0, 0.45]) {
      ctx.beginPath();
      ctx.ellipse(a * 24, -68, 8, 22, a, 0, pi * 2.0);
      ctx.fill();
    }
    ctx.fillStyle = '#f97316'.toJS;
    ctx.strokeStyle = '#7c2d12'.toJS;
    ctx.lineWidth = 2.6;
    ctx.beginPath();
    ctx.ellipse(0, -30, 25, 35, 0, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#94a3b8'.toJS;
    ctx.beginPath();
    ctx.roundRect(-7, -22, 14, 22, 7.0.toJS);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#38bdf8'.toJS;
    ctx.beginPath();
    ctx.arc(-10, -40, 6, 0, pi * 2.0);
    ctx.arc(10, -40, 6, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.restore();

    // 2. Red Telephone Booth with window panes & glowing anglerfish bulb inside!
    final double tx = wf * 0.78;
    final double ty = lowerSurfaceY(tx) + 4;
    ctx.save();
    ctx.translate(tx, ty);
    ctx.fillStyle = '#dc2626'.toJS;
    ctx.strokeStyle = '#450a0a'.toJS;
    ctx.lineWidth = 2.4;
    ctx.fillRect(-15, -54, 30, 54);
    ctx.strokeRect(-15, -54, 30, 54);
    ctx.fillStyle = '#fef08a'.toJS;
    ctx.fillRect(-10, -44, 20, 30);
    ctx.strokeStyle = '#7f1d1d'.toJS;
    ctx.lineWidth = 1.6;
    ctx.beginPath();
    ctx.moveTo(0, -44);
    ctx.lineTo(0, -14);
    ctx.moveTo(-10, -29);
    ctx.lineTo(10, -29);
    ctx.stroke();
    ctx.restore();
  }

  static void _drawFarmSetpieces(
    CanvasRenderingContext2D ctx,
    List<double> heights,
    int step,
    double wf,
    Random rng,
  ) {
    // 1. House-Sized State-Fair Mega-Pumpkin with ribs, door & "1st PRIZE" ribbon!
    final double px = wf * (0.48 + (rng.nextDouble() - 0.5) * 0.08);
    final double py = _sampleHeight(heights, px, step) + 4;
    ctx.save();
    ctx.translate(px, py);
    ctx.fillStyle = '#15803d'.toJS;
    ctx.fillRect(-5, -62, 10, 14);
    ctx.fillStyle = '#f97316'.toJS;
    ctx.strokeStyle = '#7c2d12'.toJS;
    ctx.lineWidth = 2.8;
    ctx.beginPath();
    ctx.ellipse(0, -26, 36, 28, 0, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.strokeStyle = '#c2410c'.toJS;
    ctx.lineWidth = 2.0;
    ctx.beginPath();
    ctx.ellipse(0, -26, 18, 28, 0, 0, pi * 2.0);
    ctx.stroke();
    ctx.fillStyle = '#78350f'.toJS;
    ctx.fillRect(-7, -20, 14, 20);
    ctx.strokeRect(-7, -20, 14, 20);
    // Blue 1st-prize rosette ribbon!
    ctx.fillStyle = '#2563eb'.toJS;
    ctx.fillRect(14, -26, 4, 14);
    ctx.fillRect(20, -26, 4, 14);
    ctx.beginPath();
    ctx.arc(19, -30, 8, 0, pi * 2.0);
    ctx.fill();
    ctx.restore();
  }

  static void _drawVillaSetpieces(
    CanvasRenderingContext2D ctx,
    List<double> heights,
    int step,
    int w,
    Random rng,
  ) {
    // 1. Topiary T-Rex Hedge Sculpture holding silver hedge clippers!
    final double tx = w * (0.45 + (rng.nextDouble() - 0.5) * 0.06);
    final double ty = _sampleHeight(heights, tx, step) + 2;
    ctx.save();
    ctx.translate(tx, ty);
    ctx.fillStyle = '#16a34a'.toJS;
    ctx.strokeStyle = '#052e16'.toJS;
    ctx.lineWidth = 2.4;
    ctx.beginPath();
    ctx.roundRect(-16, -46, 30, 46, 6.0.toJS);
    ctx.fill();
    ctx.stroke();
    ctx.beginPath();
    ctx.roundRect(-4, -66, 30, 22, 6.0.toJS);
    ctx.fill();
    ctx.stroke();
    // Tiny T-Rex arms + silver clippers!
    ctx.strokeStyle = '#94a3b8'.toJS;
    ctx.lineWidth = 2.2;
    ctx.beginPath();
    ctx.moveTo(14, -32);
    ctx.lineTo(26, -36);
    ctx.moveTo(14, -32);
    ctx.lineTo(26, -28);
    ctx.stroke();
    ctx.fillStyle = '#ffffff'.toJS;
    ctx.beginPath();
    ctx.arc(16, -57, 3.8, 0, pi * 2.0);
    ctx.fill();
    ctx.restore();

    // 2. Polka-Dot Kiddie Pool with Giant Grey Shark Fin!
    final double kpX = w * (0.86 + rng.nextDouble() * 0.04);
    final double kpY = _sampleHeight(heights, kpX, step) + 2;
    ctx.save();
    ctx.translate(kpX, kpY);
    ctx.fillStyle = '#38bdf8'.toJS;
    ctx.strokeStyle = '#0369a1'.toJS;
    ctx.lineWidth = 2.4;
    ctx.beginPath();
    ctx.roundRect(-28, -14, 56, 14, 6.0.toJS);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#ffffff'.toJS;
    for (final double dx in const [-18.0, -6.0, 6.0, 18.0]) {
      ctx.beginPath();
      ctx.arc(dx, -7, 2.5, 0, pi * 2.0);
      ctx.fill();
    }
    ctx.fillStyle = '#64748b'.toJS;
    ctx.beginPath();
    ctx.moveTo(-6, -14);
    ctx.quadraticCurveTo(4, -36, 15, -14);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    ctx.restore();
  }

  static void _drawCitySetpieces(
    CanvasRenderingContext2D ctx,
    double wf,
    double hf,
    double streetY,
  ) {
    // 1. Rooftop Searchlight "Zoo-Signal" beaming a glowing circle & duck silhouette!
    ctx.save();
    final double sx = wf * 0.50;
    final double sy = hf * 0.23 - 20.0;
    ctx.fillStyle = 'rgba(250, 204, 21, 0.22)'.toJS;
    ctx.beginPath();
    ctx.moveTo(sx, sy);
    ctx.lineTo(sx - 46, sy - 114);
    ctx.lineTo(sx + 46, sy - 114);
    ctx.closePath();
    ctx.fill();
    ctx.fillStyle = 'rgba(254, 240, 138, 0.55)'.toJS;
    ctx.beginPath();
    ctx.ellipse(sx, sy - 114, 34, 16, 0, 0, pi * 2.0);
    ctx.fill();
    ctx.fillStyle = '#334155'.toJS;
    ctx.fillRect(sx - 8, sy - 10, 16, 12);
    ctx.restore();

    // 2. Mini-Kaiju Ape clinging to Building 4's rooftop antenna!
    ctx.save();
    final double kx = wf * 0.785;
    final double ky = hf * 0.17 - 12.0;
    ctx.translate(kx, ky);
    ctx.fillStyle = '#44403c'.toJS;
    ctx.strokeStyle = '#0c0a09'.toJS;
    ctx.lineWidth = 2.0;
    ctx.beginPath();
    ctx.ellipse(0, -14, 13, 16, 0, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.beginPath();
    ctx.arc(0, -32, 9, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#fef08a'.toJS;
    ctx.beginPath();
    ctx.arc(-3, -34, 1.8, 0, pi * 2.0);
    ctx.arc(3, -34, 1.8, 0, pi * 2.0);
    ctx.fill();
    ctx.restore();
  }

  /// Shared cartoon wooden/painted sign helper for playful world easter eggs.
  static void _drawEasterEggSign(
    CanvasRenderingContext2D ctx,
    double x,
    double y,
    String text, {
    double tilt = -0.05,
    String bg = '#f5d79b',
    String border = '#4a2e10',
    String textColor = '#3b1e08',
  }) {
    ctx.save();
    ctx.translate(x, y);
    ctx.rotate(tilt);
    ctx.fillStyle = '#7c4d25'.toJS;
    ctx.strokeStyle = border.toJS;
    ctx.lineWidth = 2.0;
    ctx.fillRect(-3.5, -24, 7, 26);
    ctx.strokeRect(-3.5, -24, 7, 26);

    final double bw = max(56.0, text.length * 6.2 + 14.0);
    ctx.fillStyle = bg.toJS;
    ctx.beginPath();
    ctx.roundRect(-bw * 0.5, -46, bw, 24, 5.0.toJS);
    ctx.fill();
    ctx.stroke();

    ctx.fillStyle = textColor.toJS;
    ctx.font = 'bold 9.5px sans-serif';
    ctx.textAlign = 'center';
    ctx.textBaseline = 'middle';
    ctx.fillText(text, 0, -34);
    ctx.restore();
  }

  static void _generateVilla(
    CanvasRenderingContext2D ctx,
    CanvasRenderingContext2D bCtx,
    int w,
    int h,
    Random rng,
  ) {
    const int step = 20;
    final List<double> heights =
        _buildHeightfield(w, h * 0.65, 95.0, rng, step: step, edgeDrop: 95.0);

    // Randomize whether the crooked villa sits on the left or right meadow!
    final bool flipVilla = rng.nextBool();
    final double villaX = flipVilla
        ? w * (0.63 + rng.nextDouble() * 0.06)
        : w * (0.30 + rng.nextDouble() * 0.06);
    final double villaGroundY = _sampleHeight(heights, villaX, step).clamp(500.0, 610.0);
    for (int i = 0; i < heights.length; i++) {
      final double x = (i * step).toDouble();
      final double dx = (x - villaX).abs();
      if (dx < 165.0) {
        final double blend = max(0.0, 1.0 - dx / 165.0);
        heights[i] = heights[i] * (1.0 - blend) + villaGroundY * blend;
      }
    }

    // Sunny Swedish summer meadow soil & lush bright grass!
    _drawCartoonGround(
      ctx,
      w,
      h,
      heights,
      step,
      rng,
      fillTop: '#c48f58',
      fillMid: '#9c6839',
      fillBottom: '#6b4222',
      outlineColor: '#3b2210',
      turfTop: '#a4f754',
      turfBottom: '#42ba38',
      turfOutline: '#1c5c19',
      pebbleColor: 'rgba(84, 52, 24, 0.30)',
      turfThickness: 30.0,
    );

    // Wildflower meadow tufts (daisies, buttercups, red poppies) all along the hills!
    const List<String> flowerColors = ['#ffffff', '#ffe44d', '#ff5978', '#80d8ff'];
    for (int i = 0; i < 42; i++) {
      final double fx = 40.0 + rng.nextDouble() * (w - 80.0);
      if ((fx - villaX).abs() < 155.0) continue;
      final double fy = _sampleHeight(heights, fx, step);
      ctx.fillStyle = flowerColors[i % flowerColors.length].toJS;
      ctx.strokeStyle = '#2d471d'.toJS;
      ctx.lineWidth = 1.6;
      ctx.beginPath();
      ctx.arc(fx, fy - 5, 4.5, 0, 2 * pi);
      ctx.fill();
      ctx.stroke();
      ctx.fillStyle = '#ffd230'.toJS;
      ctx.beginPath();
      ctx.arc(fx, fy - 5, 1.8, 0, 2 * pi);
      ctx.fill();
    }

    // White wooden garden picket fence stretches!
    _drawPicketFence(ctx, heights, step, w * 0.08, w * 0.20);
    _drawPicketFence(ctx, heights, step, w * 0.49, w * 0.57);

    // HERO CENTERPIECE: Crooked Multi-Story Colorful Wooden Villa + Spotted Horse + Monkey!
    _drawCrookedVilla(ctx, villaX, villaGroundY + 6.0);
    _drawSpottedHorse(
        ctx, villaX + (flipVilla ? -112.0 : 112.0), villaGroundY - 2.0, 1.0);
    _drawVillaMonkey(
        ctx, villaX + (flipVilla ? -118.0 : 118.0), villaGroundY - 91.0, 1.15,
        facingLeft: !flipVilla);
    final double carX = villaX + (flipVilla ? -210.0 : 210.0);
    _drawVillaHypercar(
        ctx, carX, _sampleHeight(heights, carX, step) + 2.0, 1.08,
        facingLeft: !flipVilla);

    // GIMMICK 2: Giant Gnarled Lemonade/Soda Tree with dangling glass bottles & hollow hideout!
    final double treeX = flipVilla
        ? w * (0.28 + rng.nextDouble() * 0.05)
        : w * (0.64 + rng.nextDouble() * 0.05);
    final double treeY = _sampleHeight(heights, treeX, step) + 6.0;
    _drawSodaTree(ctx, treeX, treeY);

    // GIMMICK 3: Overflowing Pirate Gold Treasure Chest on the opposite meadow ridge!
    final double chestX = flipVilla
        ? w * (0.14 + rng.nextDouble() * 0.04)
        : w * (0.81 + rng.nextDouble() * 0.04);
    final double chestY = _sampleHeight(heights, chestX, step) + 2.0;
    _drawTreasureChest(ctx, chestX, chestY, 1.15);

    // Hidden Underground "Fika" Cellar Nook (steaming coffee & cinnamon bun)!
    ctx.save();
    ctx.globalCompositeOperation = 'source-atop';
    ctx.fillStyle = '#3b2210'.toJS;
    ctx.fillRect(villaX - 32, villaGroundY + 52, 64, 34);
    ctx.fillStyle = '#d97706'.toJS;
    ctx.beginPath();
    ctx.arc(villaX - 10, villaGroundY + 72, 8, 0, 2 * pi);
    ctx.fill();
    ctx.fillStyle = '#f8fafc'.toJS;
    ctx.fillRect(villaX + 8, villaGroundY + 64, 14, 14);
    ctx.restore();

    // Cute apple trees on the left & right hills!
    _drawAppleTree(ctx, w * 0.13, _sampleHeight(heights, w * 0.13, step) + 4, 0.95);
    _drawAppleTree(ctx, w * 0.91, _sampleHeight(heights, w * 0.91, step) + 4, 0.90);

    // 3 Floating sunlit meadow hillocks + wooden rope bridge connecting sky islands!
    final List<List<double>> islands = [
      [w * 0.16, h * 0.27, 250.0, 92.0],
      [w * 0.53, h * 0.22, 285.0, 98.0],
      [w * 0.84, h * 0.29, 245.0, 90.0],
    ];
    for (int i = 0; i < islands.length; i++) {
      final List<double> isl = islands[i];
      _drawFloatingCartoonIsland(
        ctx,
        cx: isl[0],
        cy: isl[1],
        width: isl[2],
        height: isl[3],
        rockTop: '#b57b4a',
        rockBottom: '#6c4427',
        rockOutline: '#3a2211',
        turfTop: '#a4f754',
        turfBottom: '#42ba38',
        turfOutline: '#1c5c19',
      );
      if (i != 1) {
        _drawAppleTree(ctx, isl[0] + (i == 0 ? -38 : 34), isl[1] - 10, 0.62);
      } else {
        // Mini pirate flag & lookout barrel on center sky-island!
        _drawGardenFlag(ctx, isl[0], isl[1] - 12);
      }
    }
    // Rope bridge spanning from left island toward center island!
    _drawRopeBridge(
      ctx,
      islands[0][0] + 105,
      islands[0][1] - 4,
      islands[1][0] - 125,
      islands[1][1] - 4,
      sag: 38.0,
    );

    // THEMATIC INDESTRUCTIBLE BEDROCK (7 CLEAR SECTIONS):
    // 1. Iron-bound stone cellar vault arch protecting the villa's secret cellar!
    _drawBedrockArchVault(
      bCtx,
      cx: villaX,
      y: villaGroundY + 122,
      span: 184.0,
      thickness: 26.0,
      style: _BedrockStyle.ironVault,
    );
    // 2-3. Reinforced stone-and-iron villa foundation pillars on left & right of porch.
    _drawBedrockBlock(
      bCtx,
      x: villaX - 126,
      y: villaGroundY + 12,
      w: 102,
      h: 32,
      style: _BedrockStyle.ironVault,
    );
    _drawBedrockBlock(
      bCtx,
      x: villaX + 34,
      y: villaGroundY + 12,
      w: 112,
      h: 32,
      style: _BedrockStyle.ironVault,
    );
    // 4. Heavy gold-trimmed pirate treasure-vault slab beneath the overflowing chest!
    _drawBedrockBlock(
      bCtx,
      x: chestX - 64,
      y: chestY + 24,
      w: 128,
      h: 36,
      style: _BedrockStyle.ironVault,
    );
    // Villa Easter Eggs: "NO HORSE INDOORS!" sign + sunglasses garden flamingo + garden crate stacks.
    _drawVillaSetpieces(ctx, heights, step, w, rng);
    _drawCrateStack(ctx, w * (0.19 + rng.nextDouble() * 0.04), _sampleHeight(heights, w * 0.20, step), rng, style: 'wood');
    _drawCrateStack(ctx, w * (0.73 + rng.nextDouble() * 0.04), _sampleHeight(heights, w * 0.74, step), rng, style: 'wood');
    _drawEasterEggSign(
      ctx,
      villaX - 96,
      villaGroundY + 2,
      'NO HORSE INDOORS!',
      tilt: -0.06,
    );
    ctx.save();
    ctx.translate(w * 0.34, _sampleHeight(heights, w * 0.34, step) + 2);
    ctx.strokeStyle = '#64748b'.toJS;
    ctx.lineWidth = 2.2;
    ctx.beginPath();
    ctx.moveTo(0, 0);
    ctx.lineTo(0, -18);
    ctx.stroke();
    ctx.fillStyle = '#f472b6'.toJS;
    ctx.strokeStyle = '#831843'.toJS;
    ctx.lineWidth = 1.8;
    ctx.beginPath();
    ctx.ellipse(-2, -22, 10, 6.5, -0.2, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.beginPath();
    ctx.arc(8, -32, 4.5, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#0f172a'.toJS;
    ctx.fillRect(6, -34, 6, 3);
    ctx.restore();
    // 5. Armored iron root-cellar roof girder under the lemonade tree!
    _drawBedrockGirder(
      bCtx,
      x: treeX - 82,
      y: treeY + 46,
      w: 164,
      h: 28,
      style: _BedrockStyle.ironVault,
    );
    // 6. Reinforced garden bridge girder connecting villa hill & right meadow!
    _drawBedrockGirder(
      bCtx,
      x: w * 0.455,
      y: h * 0.49,
      w: 175,
      h: 28,
      style: _BedrockStyle.ironVault,
    );
    // 7. Heavy iron-banded sky-island anchor beneath the center floating hillock!
    _drawBedrockBlock(
      bCtx,
      x: islands[1][0] - 54,
      y: islands[1][1] + 24,
      w: 108,
      h: 28,
      style: _BedrockStyle.ironVault,
    );
  }

  static void _drawCrookedVilla(
      CanvasRenderingContext2D ctx, double cx, double baseY) {
    ctx.save();
    ctx.translate(cx, baseY);

    // Wooden porch/veranda deck extending to the right (where the spotted horse stands!).
    ctx.fillStyle = '#d99852'.toJS;
    ctx.strokeStyle = '#3b210e'.toJS;
    ctx.lineWidth = 3.8;
    ctx.fillRect(-130, -14, 286, 18);
    ctx.strokeRect(-130, -14, 286, 18);

    // Porch awning posts & mint-green scalloped overhang roof on the right!
    ctx.fillStyle = '#f5f2e6'.toJS;
    ctx.fillRect(142, -96, 10, 84);
    ctx.strokeRect(142, -96, 10, 84);
    ctx.fillStyle = '#6be09a'.toJS;
    ctx.beginPath();
    ctx.moveTo(64, -108);
    ctx.lineTo(164, -90);
    ctx.lineTo(164, -76);
    ctx.lineTo(64, -84);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Main crooked 2-story sunny-yellow clapboard house body!
    ctx.fillStyle = '#ffe054'.toJS;
    ctx.strokeStyle = '#3b2410'.toJS;
    ctx.lineWidth = 4.2;
    ctx.beginPath();
    ctx.moveTo(-116, -14);
    ctx.lineTo(-124, -172);
    ctx.lineTo(84, -178);
    ctx.lineTo(76, -14);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Horizontal clapboard plank lines + mint-green corner trims!
    ctx.strokeStyle = 'rgba(184, 128, 22, 0.35)'.toJS;
    ctx.lineWidth = 2.0;
    for (double y = -34; y > -168; y -= 18) {
      ctx.beginPath();
      ctx.moveTo(-116, y);
      ctx.lineTo(76, y);
      ctx.stroke();
    }
    ctx.fillStyle = '#5ee09e'.toJS;
    ctx.strokeStyle = '#1f4f36'.toJS;
    ctx.lineWidth = 3.0;
    ctx.fillRect(-124, -172, 16, 158);
    ctx.strokeRect(-124, -172, 16, 158);
    ctx.fillRect(64, -178, 16, 164);
    ctx.strokeRect(64, -178, 16, 164);

    // Quirky crooked pink-and-mint upper lookout turret on the left!
    ctx.fillStyle = '#ff92b8'.toJS;
    ctx.strokeStyle = '#4a1b2e'.toJS;
    ctx.lineWidth = 3.6;
    ctx.beginPath();
    ctx.moveTo(-112, -172);
    ctx.lineTo(-106, -242);
    ctx.lineTo(-42, -246);
    ctx.lineTo(-46, -172);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Crooked red-and-white striped main gabled roof!
    ctx.save();
    ctx.beginPath();
    ctx.moveTo(-142, -168);
    ctx.lineTo(-20, -252);
    ctx.lineTo(106, -174);
    ctx.closePath();
    ctx.fillStyle = '#e84848'.toJS;
    ctx.fill();
    ctx.save();
    ctx.clip();
    ctx.fillStyle = '#fff5e4'.toJS;
    for (double sx = -150; sx < 120; sx += 28) {
      ctx.fillRect(sx, -260, 12, 110);
    }
    ctx.restore();
    ctx.strokeStyle = '#471212'.toJS;
    ctx.lineWidth = 4.2;
    ctx.stroke();
    ctx.restore();

    // Pointy mint-blue turret roof cap + whimsical crooked brick chimney!
    ctx.fillStyle = '#4ec4e8'.toJS;
    ctx.strokeStyle = '#173f54'.toJS;
    ctx.lineWidth = 3.6;
    ctx.beginPath();
    ctx.moveTo(-118, -240);
    ctx.lineTo(-78, -296);
    ctx.lineTo(-32, -242);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    ctx.fillStyle = '#c45242'.toJS;
    ctx.strokeStyle = '#3b1510'.toJS;
    ctx.lineWidth = 3.2;
    ctx.beginPath();
    ctx.moveTo(24, -220);
    ctx.lineTo(36, -278);
    ctx.lineTo(62, -274);
    ctx.lineTo(54, -206);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Cute crooked windows with pink shutters!
    for (final List<double> win in const [
      [-76.0, -138.0],
      [12.0, -140.0],
      [-76.0, -214.0],
    ]) {
      ctx.fillStyle = '#ff7eb0'.toJS;
      ctx.strokeStyle = '#4a1b2e'.toJS;
      ctx.lineWidth = 2.4;
      ctx.fillRect(win[0] - 24, win[1] - 14, 10, 30);
      ctx.strokeRect(win[0] - 24, win[1] - 14, 10, 30);
      ctx.fillRect(win[0] + 14, win[1] - 14, 10, 30);
      ctx.strokeRect(win[0] + 14, win[1] - 14, 10, 30);

      ctx.fillStyle = '#fff5b8'.toJS;
      ctx.fillRect(win[0] - 14, win[1] - 14, 28, 30);
      ctx.strokeRect(win[0] - 14, win[1] - 14, 28, 30);
      ctx.beginPath();
      ctx.moveTo(win[0], win[1] - 14);
      ctx.lineTo(win[0], win[1] + 16);
      ctx.moveTo(win[0] - 14, win[1] + 1);
      ctx.lineTo(win[0] + 14, win[1] + 1);
      ctx.stroke();
    }

    // Carve a hollow playable ground-floor doorway/parlor room so animals can fight inside!
    ctx.globalCompositeOperation = 'destination-out';
    ctx.beginPath();
    ctx.arc(-20, -54, 34, pi, 2 * pi);
    ctx.lineTo(14, -14);
    ctx.lineTo(-54, -14);
    ctx.closePath();
    ctx.fill();

    ctx.restore();
  }

  /// Draws a charming white cartoon horse with playful black polka dots on the veranda!
  static void _drawSpottedHorse(
      CanvasRenderingContext2D ctx, double x, double y, double s) {
    ctx.save();
    ctx.translate(x, y);
    ctx.scale(s, s);
    ctx.strokeStyle = '#24242b'.toJS;
    ctx.lineWidth = 3.0;

    // 4 sturdy white legs with dark hooves.
    for (final double lx in const [-20.0, -10.0, 10.0, 20.0]) {
      ctx.fillStyle = '#ffffff'.toJS;
      ctx.fillRect(lx - 3.5, -24, 7, 22);
      ctx.strokeRect(lx - 3.5, -24, 7, 22);
      ctx.fillStyle = '#363640'.toJS;
      ctx.fillRect(lx - 4, -5, 8, 5);
    }
    // Swishy tail.
    ctx.strokeStyle = '#363640'.toJS;
    ctx.lineWidth = 4.5;
    ctx.beginPath();
    ctx.moveTo(-24, -36);
    ctx.quadraticCurveTo(-36, -30, -34, -16);
    ctx.stroke();

    // Plump white horse body + neck & friendly head.
    ctx.fillStyle = '#ffffff'.toJS;
    ctx.strokeStyle = '#24242b'.toJS;
    ctx.lineWidth = 3.2;
    ctx.beginPath();
    ctx.ellipse(0, -34, 26, 15, 0, 0, 2 * pi);
    ctx.fill();
    ctx.stroke();

    // Neck & head.
    ctx.beginPath();
    ctx.moveTo(14, -40);
    ctx.lineTo(26, -64);
    ctx.lineTo(42, -56);
    ctx.lineTo(38, -46);
    ctx.lineTo(26, -46);
    ctx.lineTo(22, -32);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Playful black polka dots across body & neck!
    ctx.fillStyle = '#24242b'.toJS;
    for (final List<double> dot in const [
      [-12.0, -38.0, 3.8],
      [-2.0, -29.0, 4.4],
      [8.0, -39.0, 3.5],
      [15.0, -30.0, 3.2],
      [-16.0, -28.0, 2.8],
      [21.0, -50.0, 2.6],
    ]) {
      ctx.beginPath();
      ctx.arc(dot[0], dot[1], dot[2], 0, 2 * pi);
      ctx.fill();
    }
    // Cute eye & bright red bridle!
    ctx.fillStyle = '#24242b'.toJS;
    ctx.beginPath();
    ctx.arc(31, -56, 2.2, 0, 2 * pi);
    ctx.fill();
    ctx.strokeStyle = '#e84848'.toJS;
    ctx.lineWidth = 2.4;
    ctx.beginPath();
    ctx.moveTo(35, -47);
    ctx.lineTo(38, -56);
    ctx.stroke();
    ctx.restore();
  }

  /// Draws Pippi-style cheeky squirrel monkey wearing a blue vest and yellow
  /// straw boater hat, anchored at bottom-center ([x], [baseY]).
  static void _drawVillaMonkey(
    CanvasRenderingContext2D ctx,
    double x,
    double baseY,
    double scale, {
    bool facingLeft = true,
  }) {
    ctx.save();
    ctx.translate(x, baseY);
    ctx.scale(scale * (facingLeft ? -1.0 : 1.0), scale);

    // Long playful curled squirrel-monkey tail with dark tuft tip.
    ctx.strokeStyle = '#241406'.toJS;
    ctx.lineWidth = 6.2;
    ctx.lineCap = 'round';
    ctx.beginPath();
    ctx.moveTo(-7, -10);
    ctx.quadraticCurveTo(-24, -10, -25, -26);
    ctx.quadraticCurveTo(-25, -39, -15, -36);
    ctx.stroke();
    ctx.strokeStyle = '#9a5b28'.toJS;
    ctx.lineWidth = 3.4;
    ctx.stroke();
    ctx.fillStyle = '#3b1e08'.toJS;
    ctx.beginPath();
    ctx.arc(-14, -36, 2.8, 0, pi * 2.0);
    ctx.fill();

    // Agile little monkey feet & tan legs gripping the perch.
    ctx.fillStyle = '#f2c18d'.toJS;
    ctx.strokeStyle = '#2e1607'.toJS;
    ctx.lineWidth = 2.0;
    for (final double fx in const [-6.0, 6.0]) {
      ctx.beginPath();
      ctx.ellipse(fx, -2, 5.2, 2.8, 0, 0, pi * 2.0);
      ctx.fill();
      ctx.stroke();
    }

    // Fur body dressed in Pippi monkey's bright blue waistcoat + gold buttons!
    ctx.fillStyle = '#9a5b28'.toJS;
    ctx.strokeStyle = '#2e1607'.toJS;
    ctx.lineWidth = 2.4;
    ctx.beginPath();
    ctx.ellipse(0, -14, 10.5, 11.5, 0, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();

    ctx.fillStyle = '#2563eb'.toJS;
    ctx.strokeStyle = '#0f172a'.toJS;
    ctx.lineWidth = 2.0;
    ctx.beginPath();
    ctx.roundRect(-8.5, -23, 17, 15, 5.0.toJS);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#facc15'.toJS;
    for (final double by in const [-18.5, -13.0]) {
      ctx.beginPath();
      ctx.arc(3.5, by, 1.4, 0, pi * 2.0);
      ctx.fill();
    }

    // Waving front monkey arm + little tan hand.
    ctx.strokeStyle = '#2e1607'.toJS;
    ctx.lineWidth = 5.4;
    ctx.beginPath();
    ctx.moveTo(6, -18);
    ctx.quadraticCurveTo(15, -22, 16, -31);
    ctx.stroke();
    ctx.strokeStyle = '#9a5b28'.toJS;
    ctx.lineWidth = 3.0;
    ctx.stroke();
    ctx.fillStyle = '#f2c18d'.toJS;
    ctx.strokeStyle = '#2e1607'.toJS;
    ctx.lineWidth = 1.6;
    ctx.beginPath();
    ctx.arc(16, -32, 3.0, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();

    // Big round monkey ears.
    for (final double ex in const [-10.0, 9.5]) {
      ctx.fillStyle = '#9a5b28'.toJS;
      ctx.strokeStyle = '#2e1607'.toJS;
      ctx.lineWidth = 2.0;
      ctx.beginPath();
      ctx.arc(ex, -34, 4.4, 0, pi * 2.0);
      ctx.fill();
      ctx.stroke();
      ctx.fillStyle = '#f2c18d'.toJS;
      ctx.beginPath();
      ctx.arc(ex, -34, 2.3, 0, pi * 2.0);
      ctx.fill();
    }

    // Squirrel-monkey head with cream-white facial mask & cute dark muzzle!
    ctx.fillStyle = '#9a5b28'.toJS;
    ctx.strokeStyle = '#2e1607'.toJS;
    ctx.lineWidth = 2.4;
    ctx.beginPath();
    ctx.arc(1, -33, 9.5, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();

    // Cream face mask.
    ctx.fillStyle = '#fff5df'.toJS;
    ctx.beginPath();
    ctx.arc(-1, -34, 4.6, 0, pi * 2.0);
    ctx.arc(5, -34, 4.6, 0, pi * 2.0);
    ctx.ellipse(2, -29, 6.2, 4.5, 0, 0, pi * 2.0);
    ctx.fill();

    // Dark expressive muzzle, rosy smile & mischievous eyes!
    ctx.fillStyle = '#4a2c16'.toJS;
    ctx.beginPath();
    ctx.ellipse(3.5, -28.5, 4.4, 3.0, 0, 0, pi * 2.0);
    ctx.fill();
    ctx.fillStyle = '#ffffff'.toJS;
    ctx.beginPath();
    ctx.arc(-0.5, -34.2, 2.2, 0, pi * 2.0);
    ctx.arc(5.5, -34.2, 2.2, 0, pi * 2.0);
    ctx.fill();
    ctx.fillStyle = '#0f172a'.toJS;
    ctx.beginPath();
    ctx.arc(0.0, -34.2, 1.2, 0, pi * 2.0);
    ctx.arc(6.0, -34.2, 1.2, 0, pi * 2.0);
    ctx.fill();

    // Iconic yellow straw boater hat with red ribbon tilted cheekily on head!
    ctx.save();
    ctx.translate(1, -41);
    ctx.rotate(-0.12);
    ctx.fillStyle = '#fde047'.toJS;
    ctx.strokeStyle = '#78350f'.toJS;
    ctx.lineWidth = 2.0;
    ctx.beginPath();
    ctx.ellipse(0, 0, 12.5, 3.2, 0, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.beginPath();
    ctx.roundRect(-7, -7, 14, 7, 2.5.toJS);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#dc2626'.toJS;
    ctx.fillRect(-7, -2.5, 14, 2.5);
    ctx.restore();

    ctx.restore();
  }

  /// Draws a sleek orange-and-carbon Swedish-style mid-engine hypercar
  /// with a teardrop wraparound canopy and swan-neck wing.
  static void _drawVillaHypercar(
    CanvasRenderingContext2D ctx,
    double x,
    double baseY,
    double scale, {
    bool facingLeft = false,
  }) {
    ctx.save();
    ctx.translate(x, baseY);
    ctx.scale(scale * (facingLeft ? -1.0 : 1.0), scale);

    // Top-mounted swan-neck carbon rear wing!
    ctx.fillStyle = '#0f172a'.toJS;
    ctx.strokeStyle = '#090d14'.toJS;
    ctx.lineWidth = 2.0;
    ctx.fillRect(-46, -34, 4, 14);
    ctx.beginPath();
    ctx.moveTo(-60, -37);
    ctx.lineTo(-34, -34);
    ctx.lineTo(-36, -30);
    ctx.lineTo(-58, -32);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#ff6b1a'.toJS;
    ctx.fillRect(-60, -38, 4, 8);

    // Low teardrop sculpted orange hypercar body!
    final CanvasGradient bodyGrad = ctx.createLinearGradient(-56, -28, 58, -4);
    bodyGrad.addColorStop(0.0, '#ff8a3d');
    bodyGrad.addColorStop(0.55, '#f95a0c');
    bodyGrad.addColorStop(1.0, '#c2410c');
    ctx.fillStyle = bodyGrad;
    ctx.strokeStyle = '#1e1b18'.toJS;
    ctx.lineWidth = 2.6;
    ctx.beginPath();
    ctx.moveTo(-54, -8);
    ctx.lineTo(-56, -22);
    ctx.quadraticCurveTo(-24, -27, -4, -28);
    ctx.quadraticCurveTo(22, -26, 48, -19);
    ctx.quadraticCurveTo(60, -15, 58, -7);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Exposed carbon-fiber lower front splitter, side skirt & rear diffuser.
    ctx.fillStyle = '#111827'.toJS;
    ctx.fillRect(-55, -10, 114, 4.5);
    ctx.beginPath();
    ctx.moveTo(48, -10);
    ctx.lineTo(62, -7.5);
    ctx.lineTo(48, -5.5);
    ctx.closePath();
    ctx.fill();

    // Fighter-jet wraparound glass cockpit canopy!
    final CanvasGradient glassGrad = ctx.createLinearGradient(-22, -37, 24, -18);
    glassGrad.addColorStop(0.0, '#0f172a');
    glassGrad.addColorStop(0.55, '#334155');
    glassGrad.addColorStop(1.0, '#93c5fd');
    ctx.fillStyle = glassGrad;
    ctx.strokeStyle = '#090d14'.toJS;
    ctx.lineWidth = 2.4;
    ctx.beginPath();
    ctx.moveTo(-26, -24);
    ctx.quadraticCurveTo(-12, -39, 6, -37);
    ctx.quadraticCurveTo(22, -35, 32, -21);
    ctx.quadraticCurveTo(10, -18, -26, -24);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    // Glossy diagonal windshield glare + signature dihedral door seam.
    ctx.strokeStyle = 'rgba(255, 255, 255, 0.65)'.toJS;
    ctx.lineWidth = 1.8;
    ctx.beginPath();
    ctx.moveTo(10, -33);
    ctx.lineTo(22, -24);
    ctx.stroke();

    // Deep sculpted carbon side air intake scoop & dihedral door line.
    ctx.fillStyle = '#0f172a'.toJS;
    ctx.beginPath();
    ctx.moveTo(-22, -21);
    ctx.lineTo(-4, -22);
    ctx.lineTo(-8, -12);
    ctx.lineTo(-24, -13);
    ctx.closePath();
    ctx.fill();

    // Swept LED headlight blade & red rear tail-light accent.
    ctx.fillStyle = '#fef08a'.toJS;
    ctx.beginPath();
    ctx.moveTo(42, -17);
    ctx.lineTo(54, -14);
    ctx.lineTo(48, -12);
    ctx.closePath();
    ctx.fill();
    ctx.fillStyle = '#ef4444'.toJS;
    ctx.fillRect(-55, -20, 4, 7);

    // Twin 5-spoke carbon hypercar wheels with orange brake calipers!
    for (final double wx in const [-33.0, 34.0]) {
      const double wy = -10.0;
      ctx.fillStyle = '#0f172a'.toJS;
      ctx.strokeStyle = '#05070a'.toJS;
      ctx.lineWidth = 2.4;
      ctx.beginPath();
      ctx.arc(wx, wy, 10.5, 0, pi * 2.0);
      ctx.fill();
      ctx.stroke();
      ctx.fillStyle = '#cbd5e1'.toJS;
      ctx.beginPath();
      ctx.arc(wx, wy, 6.2, 0, pi * 2.0);
      ctx.fill();
      // 5 spoke cutouts.
      ctx.strokeStyle = '#1e293b'.toJS;
      ctx.lineWidth = 1.6;
      for (int s = 0; s < 5; s++) {
        final double a = s * (2 * pi / 5.0);
        ctx.beginPath();
        ctx.moveTo(wx, wy);
        ctx.lineTo(wx + cos(a) * 6.0, wy + sin(a) * 6.0);
        ctx.stroke();
      }
      // Signature orange brake caliper glint!
      ctx.fillStyle = '#ff6b1a'.toJS;
      ctx.beginPath();
      ctx.arc(wx + 2.2, wy - 2.0, 2.2, 0, pi * 2.0);
      ctx.fill();
    }

    ctx.restore();
  }

  /// Draws a giant gnarled soda/lemonade tree with hollow hideout nook & hanging glass bottles!
  static void _drawSodaTree(CanvasRenderingContext2D ctx, double x, double y) {
    ctx.save();
    ctx.translate(x, y);

    // Wide gnarled trunk with spreading roots.
    ctx.fillStyle = '#8c5a32'.toJS;
    ctx.strokeStyle = '#361f0e'.toJS;
    ctx.lineWidth = 4.2;
    ctx.beginPath();
    ctx.moveTo(-46, 8);
    ctx.quadraticCurveTo(-30, -40, -26, -124);
    ctx.lineTo(28, -124);
    ctx.quadraticCurveTo(32, -40, 48, 8);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Lush puffy multi-lobe summer canopy!
    const List<List<double>> puffs = [
      [-64.0, -148.0, 56.0],
      [0.0, -176.0, 68.0],
      [66.0, -146.0, 54.0],
      [-32.0, -118.0, 46.0],
      [36.0, -118.0, 46.0],
    ];
    for (int i = 0; i < puffs.length; i++) {
      ctx.fillStyle = (i.isEven ? '#5ee048' : '#3eb836').toJS;
      ctx.strokeStyle = '#184f18'.toJS;
      ctx.lineWidth = 3.8;
      ctx.beginPath();
      ctx.arc(puffs[i][0], puffs[i][1], puffs[i][2], 0, 2 * pi);
      ctx.fill();
      ctx.stroke();
    }

    // Dangling shiny green glass lemonade/soda bottles hanging from the branches!
    for (final List<double> b in const [
      [-68.0, -114.0],
      [-18.0, -138.0],
      [32.0, -142.0],
      [74.0, -112.0],
    ]) {
      ctx.fillStyle = '#70f58c'.toJS;
      ctx.strokeStyle = '#195428'.toJS;
      ctx.lineWidth = 2.2;
      ctx.fillRect(b[0] - 4, b[1] - 12, 8, 16);
      ctx.strokeRect(b[0] - 4, b[1] - 12, 8, 16);
      ctx.fillStyle = '#ffe854'.toJS;
      ctx.fillRect(b[0] - 2.5, b[1] - 17, 5, 5);
    }

    // Carve a roomy hollow tree-trunk hideout hole (>=52px wide for player clearance)!
    ctx.globalCompositeOperation = 'destination-out';
    ctx.beginPath();
    ctx.ellipse(0, -34, 27, 30, 0, 0, 2 * pi);
    ctx.fill();
    ctx.restore();
  }

  static void _drawTreasureChest(
      CanvasRenderingContext2D ctx, double x, double y, double s) {
    ctx.save();
    ctx.translate(x, y);
    ctx.scale(s, s);
    // Open curved chest lid.
    ctx.fillStyle = '#8f4d22'.toJS;
    ctx.strokeStyle = '#2e1608'.toJS;
    ctx.lineWidth = 3.2;
    ctx.beginPath();
    ctx.arc(0, -34, 28, pi, 2 * pi);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    // Glittering mound of gold coins + big red ruby!
    ctx.fillStyle = '#ffd83b'.toJS;
    for (final List<double> c in const [
      [-16.0, -32.0],
      [-6.0, -37.0],
      [5.0, -38.0],
      [16.0, -32.0],
      [0.0, -31.0],
    ]) {
      ctx.beginPath();
      ctx.arc(c[0], c[1], 7.5, 0, 2 * pi);
      ctx.fill();
      ctx.stroke();
    }
    ctx.fillStyle = '#ff3864'.toJS;
    ctx.beginPath();
    ctx.moveTo(0, -46);
    ctx.lineTo(7, -38);
    ctx.lineTo(0, -30);
    ctx.lineTo(-7, -38);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    // Chest wooden base with golden metal bands!
    ctx.fillStyle = '#a85d28'.toJS;
    ctx.fillRect(-30, -32, 60, 34);
    ctx.strokeRect(-30, -32, 60, 34);
    ctx.fillStyle = '#ffce38'.toJS;
    ctx.fillRect(-30, -20, 60, 7);
    ctx.fillRect(-6, -32, 12, 18);
    ctx.strokeRect(-6, -32, 12, 18);
    ctx.restore();
  }

  static void _drawAppleTree(
      CanvasRenderingContext2D ctx, double x, double y, double s) {
    ctx.save();
    ctx.translate(x, y);
    ctx.scale(s, s);
    // Shaded bark trunk + wood grain lines.
    final CanvasGradient trunk = ctx.createLinearGradient(-10, 0, 10, 0);
    trunk.addColorStop(0.0, '#9a5f32');
    trunk.addColorStop(1.0, '#6b3e1d');
    ctx.fillStyle = trunk;
    ctx.strokeStyle = '#331c0b'.toJS;
    ctx.lineWidth = 3.2;
    ctx.fillRect(-10, -48, 20, 52);
    ctx.strokeRect(-10, -48, 20, 52);
    ctx.strokeStyle = '#4a2a12'.toJS;
    ctx.lineWidth = 1.6;
    ctx.beginPath();
    ctx.moveTo(-3, -40);
    ctx.lineTo(-3, -8);
    ctx.moveTo(4, -32);
    ctx.lineTo(4, -4);
    ctx.stroke();

    // Leafy canopy with sunlit top highlight puffs.
    ctx.fillStyle = '#52cf40'.toJS;
    ctx.strokeStyle = '#184d16'.toJS;
    ctx.lineWidth = 3.4;
    ctx.beginPath();
    ctx.arc(-20, -64, 24, 0, 2 * pi);
    ctx.arc(18, -62, 24, 0, 2 * pi);
    ctx.arc(0, -82, 28, 0, 2 * pi);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = 'rgba(187, 247, 208, 0.35)'.toJS;
    ctx.beginPath();
    ctx.arc(-6, -88, 16, 0, 2 * pi);
    ctx.fill();

    // Glossy red apples with stems & white shine dots!
    for (final List<double> a in const [
      [-16.0, -68.0],
      [14.0, -58.0],
      [2.0, -84.0],
      [-4.0, -54.0],
    ]) {
      ctx.fillStyle = '#ff4444'.toJS;
      ctx.strokeStyle = '#7f1d1d'.toJS;
      ctx.lineWidth = 1.4;
      ctx.beginPath();
      ctx.arc(a[0], a[1], 5.5, 0, 2 * pi);
      ctx.fill();
      ctx.stroke();
      ctx.fillStyle = '#ffffff'.toJS;
      ctx.beginPath();
      ctx.arc(a[0] - 1.8, a[1] - 1.8, 1.5, 0, 2 * pi);
      ctx.fill();
    }
    ctx.restore();
  }

  static void _drawPicketFence(CanvasRenderingContext2D ctx, List<double> heights,
      int step, double x0, double x1) {
    ctx.save();
    ctx.fillStyle = '#fffaf0'.toJS;
    ctx.strokeStyle = '#4a453c'.toJS;
    ctx.lineWidth = 2.2;
    for (double x = x0; x <= x1; x += 16.0) {
      final double y = _sampleHeight(heights, x, step) + 2.0;
      ctx.beginPath();
      ctx.moveTo(x - 4.5, y);
      ctx.lineTo(x - 4.5, y - 22);
      ctx.lineTo(x, y - 29);
      ctx.lineTo(x + 4.5, y - 22);
      ctx.lineTo(x + 4.5, y);
      ctx.closePath();
      ctx.fill();
      ctx.stroke();
    }
    ctx.restore();
  }

  static void _drawGardenFlag(CanvasRenderingContext2D ctx, double x, double y) {
    ctx.save();
    ctx.translate(x, y);
    ctx.fillStyle = '#f5f0e0'.toJS;
    ctx.strokeStyle = '#33281c'.toJS;
    ctx.lineWidth = 2.6;
    ctx.fillRect(-3, -64, 6, 66);
    ctx.strokeRect(-3, -64, 6, 66);
    // Cheerful yellow/blue pennants!
    ctx.fillStyle = '#389cff'.toJS;
    ctx.beginPath();
    ctx.moveTo(3, -62);
    ctx.lineTo(44, -52);
    ctx.lineTo(3, -40);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#ffe040'.toJS;
    ctx.fillRect(3, -53, 28, 4.5);
    ctx.restore();
  }

  // =========================================================================
  // 2. SPOOKY CASTLE (SpÃ¶kslott & Pumpaland)
  // =========================================================================
  static void _generateSpooky(
    CanvasRenderingContext2D ctx,
    CanvasRenderingContext2D bCtx,
    int w,
    int h,
    Random rng,
  ) {
    const int step = 20;
    final List<double> heights =
        _buildHeightfield(w, h * 0.68, 95.0, rng, step: step, edgeDrop: 90.0);

    _drawCartoonGround(
      ctx,
      w,
      h,
      heights,
      step,
      rng,
      fillTop: '#564770',
      fillMid: '#3a2f52',
      fillBottom: '#231b36',
      outlineColor: '#120d1f',
      turfTop: '#8462d4',
      turfBottom: '#46307d',
      turfOutline: '#1d1238',
      pebbleColor: 'rgba(20, 14, 34, 0.44)',
      turfThickness: 26.0,
    );

    final double cryptX = w * 0.5;
    final double cryptY = _sampleHeight(heights, cryptX, step) + 106.0;

    // 4 crooked gothic castle towers spread across the 2080px skyline!
    final List<double> towerXs = [
      w * (0.16 + rng.nextDouble() * 0.03),
      w * (0.39 + rng.nextDouble() * 0.03),
      w * (0.61 + rng.nextDouble() * 0.03),
      w * (0.83 + rng.nextDouble() * 0.03),
    ];
    final List<double> towerTops = [];
    for (int i = 0; i < towerXs.length; i++) {
      final double tx = towerXs[i];
      final double baseY = _sampleHeight(heights, tx, step) + 12.0;
      final double tw = (i == 1 || i == 2 ? 156.0 : 124.0) + (rng.nextDouble() - 0.5) * 18.0;
      final double th =
          (i == 1 ? 260.0 : (i == 2 ? 235.0 : 180.0)) + rng.nextDouble() * 65.0;
      towerTops.add(baseY - th);
      _drawSpookyTower(ctx, tx, baseY, tw, th, rng);
    }

    // Rickety haunted wooden catwalk bridges linking the side towers!
    _drawRopeBridge(
      ctx,
      towerXs[0] + 58,
      towerTops[0] + 44,
      towerXs[1] - 74,
      towerTops[1] + 58,
      sag: 24.0,
      woodColor: '#694e78',
    );
    _drawRopeBridge(
      ctx,
      towerXs[2] + 74,
      towerTops[2] + 54,
      towerXs[3] - 58,
      towerTops[3] + 42,
      sag: 24.0,
      woodColor: '#694e78',
    );

    // GIMMICK: Giant Hollow Jack-o'-Lantern Hideout & Bubbling Witch Cauldron!
    final double giantPumpX = w * 0.50;
    final double giantPumpY = _sampleHeight(heights, giantPumpX, step) + 4.0;
    _drawGiantHollowPumpkin(ctx, giantPumpX, giantPumpY);

    final double cauldronX = w * 0.28;
    _drawWitchCauldron(ctx, cauldronX, _sampleHeight(heights, cauldronX, step) + 2);

    // GIMMICK 2: Giant Half-Buried Ossuary Skull & Grinning Skeletons across the graveyard!
    final double giantSkullX = w * 0.72;
    _drawGiantSpookySkull(
        ctx, giantSkullX, _sampleHeight(heights, giantSkullX, step) + 10.0, 1.0);

    for (final List<double> sk in [
      [w * 0.11, 1.0, 1.0],
      [w * 0.34, 0.95, -1.0],
      [w * 0.56, 0.95, 1.0],
      [w * 0.89, 1.0, -1.0],
    ]) {
      final double sx = sk[0];
      final double sy = _sampleHeight(heights, sx, step) + 2.0;
      _drawCartoonSkeleton(ctx, sx, sy, sk[1], facingLeft: sk[2] < 0);
    }
    // Bony lookout skeletons perched atop gothic castle battlements!
    _drawCartoonSkeleton(
        ctx, towerXs[0], towerTops[0] - 2.0, 0.82, facingLeft: false);
    _drawCartoonSkeleton(
        ctx, towerXs[2], towerTops[2] - 2.0, 0.82, facingLeft: true);

    // Gnarled dead trees, glowing jack-o'-lanterns & tilted gravestones!
    for (int i = 0; i < 7; i++) {
      final double px = w * (0.07 + i * 0.145 + rng.nextDouble() * 0.02);
      if ((px - giantPumpX).abs() < 80 || (px - giantSkullX).abs() < 75) {
        continue;
      }
      final double py = _sampleHeight(heights, px, step);
      if (i % 3 == 0) {
        _drawDeadTree(ctx, px, py + 4, 0.95);
      } else if (i % 3 == 1) {
        _drawPumpkin(ctx, px, py - 6, 1.05);
      } else {
        _drawGravestone(ctx, px, py - 2, (rng.nextDouble() - 0.5) * 0.28);
      }
    }

    // 3 Floating haunted stone ledges in the moonlight + solid ectoplasm ghosts!
    for (int i = 0; i < 3; i++) {
      final double lx = w * (0.27 + i * 0.23);
      final double ly = h * (0.22 + (i == 1 ? -0.04 : 0.06));
      _drawFloatingCartoonIsland(
        ctx,
        cx: lx,
        cy: ly,
        width: 205.0,
        height: 78.0,
        rockTop: '#54466b',
        rockBottom: '#2c233d',
        rockOutline: '#120d1f',
        turfTop: '#8462d4',
        turfBottom: '#46307d',
        turfOutline: '#1d1238',
      );
      _drawPumpkin(ctx, lx + (i.isEven ? -44 : 44), ly - 16, 0.92);
      _drawCartoonSkeleton(
          ctx, lx + (i.isEven ? 34 : -34), ly - 12, 0.78, facingLeft: i.isOdd);
    }

    // Hovering solid cartoon bedsheet ghosts haunting the castle alleys & mid-air!
    _drawSolidSpookyGhost(ctx, w * 0.19, h * 0.40, 1.05, facingLeft: false);
    _drawSolidSpookyGhost(ctx, w * 0.50, h * 0.36, 1.15, facingLeft: true);
    _drawSolidSpookyGhost(ctx, w * 0.80, h * 0.41, 1.0, facingLeft: true);
    // Spooky Easter Eggs: cheeky "NO WI-FI" gravestone + rubber ducky + haunted crate stacks!
    _drawSpookySetpieces(ctx, heights, step, w, rng);
    _drawCrateStack(ctx, w * (0.25 + rng.nextDouble() * 0.03), _sampleHeight(heights, w * 0.26, step), rng, style: 'wood');
    _drawCrateStack(ctx, w * (0.76 + rng.nextDouble() * 0.03), _sampleHeight(heights, w * 0.77, step), rng, style: 'wood');
    _drawEasterEggSign(
      ctx,
      w * 0.33,
      _sampleHeight(heights, w * 0.33, step) + 2,
      'R.I.P. NO WI-FI',
      tilt: 0.08,
      bg: '#94a3b8',
      border: '#1e293b',
      textColor: '#0f172a',
    );
    _drawEasterEggSign(
      ctx,
      w * 0.72,
      _sampleHeight(heights, w * 0.72, step) + 2,
      'BRB',
      tilt: -0.07,
      bg: '#94a3b8',
      border: '#1e293b',
      textColor: '#0f172a',
    );
    ctx.save();
    ctx.translate(w * 0.62, _sampleHeight(heights, w * 0.62, step) - 4);
    ctx.fillStyle = '#facc15'.toJS;
    ctx.strokeStyle = '#713f12'.toJS;
    ctx.lineWidth = 1.6;
    ctx.beginPath();
    ctx.ellipse(0, 0, 7, 5, 0, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.beginPath();
    ctx.arc(5, -5, 3.8, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#f97316'.toJS;
    ctx.fillRect(8, -6, 4, 2.5);
    ctx.restore();

    // THEMATIC INDESTRUCTIBLE BEDROCK (7 CLEAR SECTIONS):
    // 1-4. Forged black-iron rune foundations anchoring every gothic tower!
    for (int i = 0; i < towerXs.length; i++) {
      final double tx = towerXs[i];
      final double baseY = _sampleHeight(heights, tx, step) + 18.0;
      _drawBedrockBlock(
        bCtx,
        x: tx - 56,
        y: baseY,
        w: 112,
        h: 34,
        style: _BedrockStyle.gothicRune,
      );
    }
    // 5. Arched gothic dungeon vault ceiling shielding the center crypt!
    _drawBedrockArchVault(
      bCtx,
      cx: cryptX,
      y: cryptY + 12,
      span: 196.0,
      thickness: 26.0,
      style: _BedrockStyle.gothicRune,
    );
    // 6. Heavy wrought-iron sky-bridge girder spanning between the two central keep towers!
    _drawBedrockGirder(
      bCtx,
      x: towerXs[1] + 74,
      y: min(towerTops[1], towerTops[2]) + 72,
      w: (towerXs[2] - towerXs[1]) - 148,
      h: 28,
      style: _BedrockStyle.gothicRune,
    );
    // 7. Armored gothic crypt pillar on the right wing!
    _drawBedrockPillar(
      bCtx,
      cx: w * 0.72,
      topY: h * 0.68,
      height: 120,
      width: 44,
      style: _BedrockStyle.gothicRune,
    );
  }

  static void _drawSpookyTower(CanvasRenderingContext2D ctx, double cx,
      double baseY, double w, double h, Random rng) {
    final double x = cx - w * 0.5;
    final double topY = baseY - h;

    ctx.save();
    final CanvasGradient wall = ctx.createLinearGradient(x, topY, x + w, topY);
    wall.addColorStop(0.0, '#6a5d88');
    wall.addColorStop(0.6, '#4d4169');
    wall.addColorStop(1.0, '#362d4d');
    ctx.fillStyle = wall;
    ctx.strokeStyle = '#151024'.toJS;
    ctx.lineWidth = 4.0;
    ctx.fillRect(x, topY, w, h);
    ctx.strokeRect(x, topY, w, h);

    // Stone brick accents.
    ctx.strokeStyle = 'rgba(20, 12, 36, 0.35)'.toJS;
    ctx.lineWidth = 2.0;
    for (double by = topY + 26; by < baseY - 20; by += 26) {
      ctx.beginPath();
      ctx.moveTo(x + 4, by);
      ctx.lineTo(x + w - 4, by);
      ctx.stroke();
    }

    // Battlements.
    const int merlons = 4;
    final double mw = w / (merlons * 2 - 1);
    for (int i = 0; i < merlons; i++) {
      final double mx = x + i * mw * 2;
      ctx.fillStyle = '#5e517c'.toJS;
      ctx.strokeStyle = '#151024'.toJS;
      ctx.lineWidth = 3.2;
      ctx.fillRect(mx - 2, topY - 18, mw + 4, 20);
      ctx.strokeRect(mx - 2, topY - 18, mw + 4, 20);
    }

    // Crooked witch-hat spire + tattered banner!
    final double tilt = (rng.nextDouble() - 0.5) * 32.0;
    ctx.fillStyle = '#2d1c4a'.toJS;
    ctx.beginPath();
    ctx.moveTo(x - 14, topY - 16);
    ctx.lineTo(cx + tilt, topY - 102);
    ctx.lineTo(x + w + 14, topY - 16);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Tattered orange/purple pennant atop the spire!
    ctx.fillStyle = '#ff7b24'.toJS;
    ctx.beginPath();
    ctx.moveTo(cx + tilt, topY - 102);
    ctx.lineTo(cx + tilt + 34, topY - 94);
    ctx.lineTo(cx + tilt, topY - 82);
    ctx.closePath();
    ctx.fill();

    // Glowing yellow haunted arched windows.
    for (int row = 0; row < 2; row++) {
      final double wy = topY + 42.0 + row * 72.0;
      if (wy + 34 > baseY - 18) continue;
      ctx.fillStyle = '#ffcf4d'.toJS;
      ctx.strokeStyle = '#19112b'.toJS;
      ctx.lineWidth = 3.0;
      ctx.beginPath();
      ctx.arc(cx, wy, 15, pi, 2 * pi);
      ctx.lineTo(cx + 15, wy + 24);
      ctx.lineTo(cx - 15, wy + 24);
      ctx.closePath();
      ctx.fill();
      ctx.stroke();
    }

    // Hollow playable guard-room archway at base of tower!
    ctx.globalCompositeOperation = 'destination-out';
    ctx.beginPath();
    ctx.arc(cx, baseY - 40, w * 0.28, pi, 2 * pi);
    ctx.lineTo(cx + w * 0.28, baseY - 10);
    ctx.lineTo(cx - w * 0.28, baseY - 10);
    ctx.closePath();
    ctx.fill();
    ctx.restore();
  }

  static void _drawGiantHollowPumpkin(
      CanvasRenderingContext2D ctx, double x, double y) {
    ctx.save();
    ctx.translate(x, y);
    ctx.fillStyle = '#3b8c32'.toJS;
    ctx.strokeStyle = '#183814'.toJS;
    ctx.lineWidth = 3.6;
    ctx.fillRect(-8, -108, 16, 24);
    ctx.strokeRect(-8, -108, 16, 24);

    ctx.fillStyle = '#ff7d1a'.toJS;
    ctx.strokeStyle = '#3b1804'.toJS;
    ctx.lineWidth = 4.2;
    ctx.beginPath();
    ctx.ellipse(0, -44, 68, 52, 0, 0, 2 * pi);
    ctx.fill();
    ctx.stroke();

    // Pumpkin rib lines.
    ctx.strokeStyle = '#b54608'.toJS;
    ctx.lineWidth = 2.6;
    for (final double rx in const [28.0, 50.0]) {
      ctx.beginPath();
      ctx.ellipse(0, -44, rx, 50, 0, 0, 2 * pi);
      ctx.stroke();
    }

    // Hollow grinning doorway inside the giant pumpkin!
    ctx.globalCompositeOperation = 'destination-out';
    ctx.beginPath();
    ctx.arc(0, -30, 26, pi, 2 * pi);
    ctx.lineTo(26, -4);
    ctx.lineTo(-26, -4);
    ctx.closePath();
    ctx.fill();
    ctx.restore();
  }

  static void _drawWitchCauldron(
      CanvasRenderingContext2D ctx, double x, double y) {
    ctx.save();
    ctx.translate(x, y);
    // Glowing neon-green potion bubbles with glossy highlights!
    ctx.strokeStyle = '#195414'.toJS;
    ctx.lineWidth = 2.6;
    for (final List<double> b in const [
      [-14.0, -46.0, 10.0],
      [4.0, -52.0, 12.0],
      [18.0, -44.0, 8.0],
      [-2.0, -68.0, 6.0],
    ]) {
      ctx.fillStyle = '#6eff54'.toJS;
      ctx.beginPath();
      ctx.arc(b[0], b[1], b[2], 0, 2 * pi);
      ctx.fill();
      ctx.stroke();
      ctx.fillStyle = '#ecfccb'.toJS;
      ctx.beginPath();
      ctx.arc(b[0] - b[2] * 0.3, b[1] - b[2] * 0.3, b[2] * 0.28, 0, 2 * pi);
      ctx.fill();
    }
    // Cast-iron cauldron pot with metallic sheen, rim rivets & glowing embers below!
    ctx.fillStyle = '#fb923c'.toJS;
    ctx.beginPath();
    ctx.ellipse(0, 6, 22, 5, 0, 0, 2 * pi);
    ctx.fill();
    final CanvasGradient iron = ctx.createRadialGradient(-10, -28, 4, 0, -22, 32);
    iron.addColorStop(0.0, '#475569');
    iron.addColorStop(1.0, '#1e293b');
    ctx.fillStyle = iron;
    ctx.strokeStyle = '#0f111a'.toJS;
    ctx.lineWidth = 3.6;
    ctx.beginPath();
    ctx.arc(0, -22, 30, 0, 2 * pi);
    ctx.fill();
    ctx.stroke();
    ctx.fillRect(-34, -44, 68, 10);
    ctx.strokeRect(-34, -44, 68, 10);
    ctx.fillStyle = '#94a3b8'.toJS;
    for (final double rx in const [-26.0, -10.0, 10.0, 26.0]) {
      ctx.beginPath();
      ctx.arc(rx, -39, 1.8, 0, 2 * pi);
      ctx.fill();
    }
    ctx.restore();
  }

  static void _drawDeadTree(
      CanvasRenderingContext2D ctx, double x, double y, double s) {
    ctx.save();
    ctx.translate(x, y);
    ctx.scale(s, s);
    ctx.strokeStyle = '#261a33'.toJS;
    ctx.lineWidth = 11.0;
    ctx.lineCap = 'round';
    ctx.beginPath();
    ctx.moveTo(0, 4);
    ctx.quadraticCurveTo(-8, -42, 4, -84);
    ctx.moveTo(-2, -46);
    ctx.quadraticCurveTo(-30, -64, -42, -92);
    ctx.moveTo(2, -56);
    ctx.quadraticCurveTo(28, -74, 44, -98);
    ctx.stroke();
    // Glowing spooky eyes in trunk!
    ctx.fillStyle = '#ffe84d'.toJS;
    ctx.beginPath();
    ctx.arc(-4, -34, 2.6, 0, 2 * pi);
    ctx.arc(4, -34, 2.6, 0, 2 * pi);
    ctx.fill();
    ctx.restore();
  }

  static void _drawPumpkin(
      CanvasRenderingContext2D ctx, double x, double y, double s) {
    ctx.save();
    ctx.translate(x, y);
    ctx.fillStyle = '#3b8c32'.toJS;
    ctx.strokeStyle = '#183814'.toJS;
    ctx.lineWidth = 2.4 * s;
    ctx.fillRect(-3 * s, -24 * s, 6 * s, 9 * s);
    ctx.strokeRect(-3 * s, -24 * s, 6 * s, 9 * s);

    ctx.fillStyle = '#ff851b'.toJS;
    ctx.strokeStyle = '#3b1804'.toJS;
    ctx.lineWidth = 3.0 * s;
    ctx.beginPath();
    ctx.ellipse(0, -6 * s, 18 * s, 14 * s, 0, 0, 2 * pi);
    ctx.fill();
    ctx.stroke();

    ctx.fillStyle = '#fff066'.toJS;
    ctx.beginPath();
    ctx.moveTo(-8 * s, -9 * s);
    ctx.lineTo(-4 * s, -13 * s);
    ctx.lineTo(-2 * s, -8 * s);
    ctx.closePath();
    ctx.fill();
    ctx.beginPath();
    ctx.moveTo(8 * s, -9 * s);
    ctx.lineTo(4 * s, -13 * s);
    ctx.lineTo(2 * s, -8 * s);
    ctx.closePath();
    ctx.fill();
    ctx.beginPath();
    ctx.arc(0, -3 * s, 7 * s, 0.15 * pi, 0.85 * pi);
    ctx.fill();
    ctx.restore();
  }

  static void _drawGravestone(
      CanvasRenderingContext2D ctx, double x, double y, double angle) {
    ctx.save();
    ctx.translate(x, y);
    ctx.rotate(angle);
    final CanvasGradient stone = ctx.createLinearGradient(-15, -39, 15, 4);
    stone.addColorStop(0.0, '#a1a1aa');
    stone.addColorStop(1.0, '#63667a');
    ctx.fillStyle = stone;
    ctx.strokeStyle = '#242533'.toJS;
    ctx.lineWidth = 3.0;
    ctx.beginPath();
    ctx.arc(0, -24, 15, pi, 2 * pi);
    ctx.lineTo(15, 4);
    ctx.lineTo(-15, 4);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    // Carved cross, weathered crack & moss tuft!
    ctx.strokeStyle = '#3b3c4d'.toJS;
    ctx.lineWidth = 2.2;
    ctx.beginPath();
    ctx.moveTo(0, -28);
    ctx.lineTo(0, -12);
    ctx.moveTo(-6, -22);
    ctx.lineTo(6, -22);
    ctx.moveTo(14, -10);
    ctx.lineTo(7, -5);
    ctx.stroke();
    ctx.fillStyle = '#4d7c0f'.toJS;
    ctx.beginPath();
    ctx.arc(-11, 2, 4.5, pi, 0);
    ctx.fill();
    ctx.restore();
  }

  /// Animated translucent ghosts drifting across the moonlit Spooky skybox!
  static void _drawDriftingSpookyGhosts(
    CanvasRenderingContext2D ctx,
    double w,
    double h,
    double time,
    int seed,
    bool compact, {
    double detailScale = 1.0,
  }) {
    final int count = compact ? 2 : max(2, (5 * detailScale).round());
    final int s = seed.abs() % 500;
    final double scale = compact ? 0.45 : 1.0;
    ctx.save();
    for (int i = 0; i < count; i++) {
      final double dir = i.isEven ? 1.0 : -1.0;
      final double speed = 0.014 + (i % 3) * 0.005;
      final double rawU =
          ((i * 0.23 + (s % 97) / 97.0) + time * speed * dir) % 1.24;
      final double u = (rawU < 0 ? rawU + 1.24 : rawU) - 0.12;
      final double gx = u * w;
      final double gy = h * (0.18 + (i % 3) * 0.12) +
          sin(time * 2.1 + i * 1.7) * (compact ? 4.0 : 12.0);

      ctx.save();
      ctx.translate(gx, gy);
      ctx.scale(dir < 0 ? -scale : scale, scale);
      ctx.globalAlpha = compact ? 0.55 : 0.46;

      // Soft ectoplasm aura.
      ctx.fillStyle = 'rgba(164, 245, 255, 0.30)'.toJS;
      ctx.beginPath();
      ctx.arc(0, -2, 24, 0, 2 * pi);
      ctx.fill();

      // Wavy ghost sheet silhouette.
      ctx.fillStyle = '#e8fbff'.toJS;
      ctx.beginPath();
      ctx.arc(0, -8, 13, pi, 2 * pi);
      ctx.lineTo(13, 10);
      ctx.quadraticCurveTo(8, 5, 4, 11);
      ctx.quadraticCurveTo(0, 5, -4, 11);
      ctx.quadraticCurveTo(-8, 5, -13, 10);
      ctx.closePath();
      ctx.fill();

      // Hollow spooky eyes & 'O' mouth.
      ctx.fillStyle = '#241645'.toJS;
      ctx.beginPath();
      ctx.ellipse(-4.2, -9, 2.2, 3.2, 0, 0, 2 * pi);
      ctx.ellipse(4.2, -9, 2.2, 3.2, 0, 0, 2 * pi);
      ctx.ellipse(0.5, -2.5, 2.5, 3.4, 0, 0, 2 * pi);
      ctx.fill();
      ctx.restore();
    }
    ctx.restore();
  }

  /// Draws a solid destructible cartoon ghost hovering in the Spooky arena!
  static void _drawSolidSpookyGhost(
    CanvasRenderingContext2D ctx,
    double cx,
    double cy,
    double s, {
    bool facingLeft = false,
  }) {
    ctx.save();
    ctx.translate(cx, cy);
    ctx.scale(facingLeft ? -s : s, s);

    final CanvasGradient body = ctx.createLinearGradient(0, -40, 0, 34);
    body.addColorStop(0.0, '#f4ffff');
    body.addColorStop(0.65, '#c7f5ff');
    body.addColorStop(1.0, '#8ad9f5');
    ctx.fillStyle = body;
    ctx.strokeStyle = '#1d1438'.toJS;
    ctx.lineWidth = 3.8;

    // Classic domed ghost body with stubby outstretched arms & wavy tail!
    ctx.beginPath();
    ctx.arc(0, -12, 28, pi, 2 * pi);
    // Right stubby arm.
    ctx.quadraticCurveTo(42, -8, 40, 2);
    ctx.quadraticCurveTo(36, 10, 27, 6);
    ctx.lineTo(28, 28);
    // Scalloped sheet hem.
    ctx.quadraticCurveTo(18, 18, 10, 30);
    ctx.quadraticCurveTo(0, 18, -10, 30);
    ctx.quadraticCurveTo(-18, 18, -28, 28);
    ctx.lineTo(-27, 6);
    // Left stubby arm.
    ctx.quadraticCurveTo(-38, 10, -40, 0);
    ctx.quadraticCurveTo(-40, -10, -28, -12);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Spooky glowing eyes & wailing mouth!
    ctx.fillStyle = '#1d1438'.toJS;
    ctx.beginPath();
    ctx.ellipse(-8, -14, 5.2, 7.2, -0.1, 0, 2 * pi);
    ctx.ellipse(9, -14, 5.2, 7.2, 0.1, 0, 2 * pi);
    ctx.fill();
    ctx.fillStyle = '#7affd4'.toJS;
    ctx.beginPath();
    ctx.arc(-7, -15, 2.0, 0, 2 * pi);
    ctx.arc(10, -15, 2.0, 0, 2 * pi);
    ctx.fill();

    ctx.fillStyle = '#1d1438'.toJS;
    ctx.beginPath();
    ctx.ellipse(1, 2, 7.0, 9.0, 0, 0, 2 * pi);
    ctx.fill();
    ctx.restore();
  }

  /// Draws a giant half-buried grinning cartoon bone skull & crossed femurs!
  static void _drawGiantSpookySkull(
      CanvasRenderingContext2D ctx, double cx, double baseY, double s) {
    ctx.save();
    ctx.translate(cx, baseY);
    ctx.scale(s, s);
    ctx.strokeStyle = '#1c132b'.toJS;
    ctx.lineWidth = 4.0;

    // Crossed femur bones jutting out behind the giant cranium!
    ctx.fillStyle = '#e8dec8'.toJS;
    for (final double rot in const [-0.46, 0.46]) {
      ctx.save();
      ctx.translate(0, -34);
      ctx.rotate(rot);
      ctx.fillRect(-68, -7, 136, 14);
      ctx.strokeRect(-68, -7, 136, 14);
      for (final double ex in const [-68.0, 68.0]) {
        for (final double ey in const [-6.0, 6.0]) {
          ctx.beginPath();
          ctx.arc(ex, ey, 8.0, 0, 2 * pi);
          ctx.fill();
          ctx.stroke();
        }
      }
      ctx.restore();
    }

    // Giant ivory cranium + blocky grinning jaw!
    final CanvasGradient bone = ctx.createLinearGradient(0, -96, 0, 4);
    bone.addColorStop(0.0, '#fff9eb');
    bone.addColorStop(1.0, '#cfc2a6');
    ctx.fillStyle = bone;
    ctx.beginPath();
    ctx.arc(0, -50, 46, pi * 0.88, pi * 2.12);
    ctx.lineTo(32, -4);
    ctx.lineTo(-32, -4);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Dark eye sockets with eerie purple pinpoints + triangular nose!
    ctx.fillStyle = '#1c132b'.toJS;
    ctx.beginPath();
    ctx.ellipse(-16, -48, 11, 13, -0.12, 0, 2 * pi);
    ctx.ellipse(16, -48, 11, 13, 0.12, 0, 2 * pi);
    ctx.fill();
    ctx.fillStyle = '#d47aff'.toJS;
    ctx.beginPath();
    ctx.arc(-16, -48, 3.5, 0, 2 * pi);
    ctx.arc(16, -48, 3.5, 0, 2 * pi);
    ctx.fill();

    ctx.fillStyle = '#1c132b'.toJS;
    ctx.beginPath();
    ctx.moveTo(0, -38);
    ctx.lineTo(7, -26);
    ctx.lineTo(-7, -26);
    ctx.closePath();
    ctx.fill();

    // Grinning teeth row!
    ctx.fillStyle = '#fffdf5'.toJS;
    for (double tx = -22; tx <= 14; tx += 9) {
      ctx.fillRect(tx, -20, 8, 13);
      ctx.strokeRect(tx, -20, 8, 13);
    }
    ctx.restore();
  }

  /// Draws a full standing cartoon skeleton (skull, ribcage, pelvis, waving arms)!
  static void _drawCartoonSkeleton(
    CanvasRenderingContext2D ctx,
    double x,
    double y,
    double s, {
    bool facingLeft = false,
  }) {
    ctx.save();
    ctx.translate(x, y);
    ctx.scale(facingLeft ? -s : s, s);
    ctx.strokeStyle = '#1a1129'.toJS;
    ctx.fillStyle = '#f7f0de'.toJS;
    ctx.lineWidth = 2.8;
    ctx.lineCap = 'round';

    // Leg bones.
    for (final double lx in const [-7.0, 7.0]) {
      ctx.fillRect(lx - 2.5, -24, 5, 24);
      ctx.strokeRect(lx - 2.5, -24, 5, 24);
    }
    // Pelvis & spine.
    ctx.beginPath();
    ctx.roundRect(-11, -30, 22, 8, 4.0.toJS);
    ctx.fill();
    ctx.stroke();
    ctx.fillRect(-2.5, -58, 5, 28);
    ctx.strokeRect(-2.5, -58, 5, 28);

    // 3 curved ribs!
    for (int r = 0; r < 3; r++) {
      final double ry = -54.0 + r * 7.5;
      ctx.beginPath();
      ctx.roundRect(-13, ry, 26, 4.5, 2.2.toJS);
      ctx.fill();
      ctx.stroke();
    }

    // Waving bony arms!
    ctx.strokeStyle = '#1a1129'.toJS;
    ctx.lineWidth = 6.5;
    ctx.beginPath();
    ctx.moveTo(-12, -53);
    ctx.lineTo(-23, -40);
    ctx.moveTo(12, -53);
    ctx.lineTo(24, -68);
    ctx.stroke();
    ctx.strokeStyle = '#f7f0de'.toJS;
    ctx.lineWidth = 3.2;
    ctx.stroke();

    // Grinning skull head!
    ctx.strokeStyle = '#1a1129'.toJS;
    ctx.lineWidth = 2.8;
    ctx.fillStyle = '#fff9eb'.toJS;
    ctx.beginPath();
    ctx.arc(0, -72, 13, 0, 2 * pi);
    ctx.fill();
    ctx.stroke();
    ctx.fillRect(-7, -63, 14, 7);
    ctx.strokeRect(-7, -63, 14, 7);

    ctx.fillStyle = '#1a1129'.toJS;
    ctx.beginPath();
    ctx.arc(-4.5, -73, 3.2, 0, 2 * pi);
    ctx.arc(4.5, -73, 3.2, 0, 2 * pi);
    ctx.fill();
    ctx.restore();
  }

  // =========================================================================
  // 3. VOLCANO CRATER (Vulkan & Lavakrater)
  // =========================================================================
  static void _generateVolcano(
    CanvasRenderingContext2D ctx,
    CanvasRenderingContext2D bCtx,
    int w,
    int h,
    Random rng,
  ) {
    const int step = 20;
    final List<double> heights =
        _buildHeightfield(w, h * 0.62, 115.0, rng, step: step, edgeDrop: 95.0);

    // Sculpt a dramatic double-caldera volcanic ridge across the 2080px arena!
    for (int i = 0; i < heights.length; i++) {
      final double u = (i * step) / w;
      final double dCenter = (u - 0.5).abs();
      if (dCenter < 0.12) {
        heights[i] += (1.0 - dCenter / 0.12) * 155.0;
      } else if (dCenter < 0.28) {
        heights[i] -= sin(((dCenter - 0.12) / 0.16) * pi) * 145.0;
      }
      heights[i] = heights[i].clamp(210.0, h - 105.0);
    }

    _drawCartoonGround(
      ctx,
      w,
      h,
      heights,
      step,
      rng,
      fillTop: '#6b4244',
      fillMid: '#4a292d',
      fillBottom: '#2b161a',
      outlineColor: '#170a0d',
      turfTop: '#ff7b2e',
      turfBottom: '#b83228',
      turfOutline: '#381010',
      pebbleColor: 'rgba(255, 130, 48, 0.25)',
      turfThickness: 22.0,
    );

    // Glowing cartoon lava veins & magma cascades!
    ctx.save();
    ctx.globalCompositeOperation = 'source-atop';
    for (int v = 0; v < 10; v++) {
      final double vx = w * (0.08 + v * 0.095);
      final double vy = _sampleHeight(heights, vx, step) + 30.0;
      ctx.strokeStyle = '#ff9824'.toJS;
      ctx.lineWidth = 8.0;
      ctx.lineCap = 'round';
      ctx.beginPath();
      ctx.moveTo(vx, vy);
      ctx.quadraticCurveTo(vx + (rng.nextDouble() - 0.5) * 100, vy + 95,
          vx + (rng.nextDouble() - 0.5) * 70, h.toDouble());
      ctx.stroke();

      ctx.strokeStyle = '#fff078'.toJS;
      ctx.lineWidth = 2.8;
      ctx.stroke();
    }
    ctx.restore();

    // GIMMICK 1: Giant Fossil Ribcage Bridge arching over the central lava caldera!
    _drawFossilRibBridge(ctx, w * 0.50, h * 0.57, 250.0);

    // GIMMICK 1B: Giant Dinosaur Skeletons (T-Rex, Triceratops Skull, & Embedded Ammonites/Bones)!
    ctx.save();
    ctx.globalCompositeOperation = 'source-atop';
    for (int f = 0; f < 8; f++) {
      final double fx = w * (0.10 + f * 0.112);
      final double fy = _sampleHeight(heights, fx, step) + 64.0 + (f % 3) * 32.0;
      _drawEmbeddedDinoFossil(ctx, fx, min(h - 48.0, fy), isSpiral: f.isEven);
    }
    ctx.restore();

    final double trexX = w * 0.23;
    _drawTRexSkeleton(
        ctx, trexX, _sampleHeight(heights, trexX, step) + 8.0, 1.0,
        facingLeft: false);

    final double trikeX = w * 0.77;
    _drawTriceratopsSkullFossil(
        ctx, trikeX, _sampleHeight(heights, trikeX, step) + 10.0, 1.05,
        facingLeft: true);

    // GIMMICK 2: Glowing Magma Crystal Clusters & Steaming Fumarole Chimneys!
    for (int i = 0; i < 6; i++) {
      final double cx = w * (0.11 + i * 0.155);
      if ((cx - trexX).abs() < 88 || (cx - trikeX).abs() < 82) continue;
      final double cy = _sampleHeight(heights, cx, step) + 4.0;
      if (i == 1 || i == 4) {
        _drawFumaroleChimney(ctx, cx, cy);
      } else {
        _drawCrystalCluster(ctx, cx, cy, '#ff8e2b', '#ffe866', '#4a140c');
      }
    }

    // GIMMICK 3: Weathered volcanic Rauk formations (eroded monolithic rock stacks)!
    final List<List<double>> rauks = [
      [w * 0.075, 118.0, 48.0, 0.0],
      [w * 0.102, 76.0, 34.0, 1.0],
      [w * 0.345, 128.0, 52.0, 2.0],
      [w * 0.645, 122.0, 50.0, 0.0],
      [w * 0.895, 114.0, 46.0, 1.0],
    ];
    for (final List<double> r in rauks) {
      final double rx = r[0];
      final double ry = _sampleHeight(heights, rx, step) + 12.0;
      _drawVolcanoRauk(ctx, rx, ry, r[1], r[2], variant: r[3].toInt());
    }

    // 4 Floating obsidian-and-lava sky islets (+ skeletal Pterodactyl roost)!
    for (int i = 0; i < 4; i++) {
      final double ix = w * (0.15 + i * 0.235 + (rng.nextDouble() - 0.5) * 0.03);
      final double iy = h * (0.24 + (i.isOdd ? -0.04 : 0.05));
      _drawFloatingCartoonIsland(
        ctx,
        cx: ix,
        cy: iy,
        width: 225.0,
        height: 84.0,
        rockTop: '#5e3b3e',
        rockBottom: '#2d181c',
        rockOutline: '#170a0d',
        turfTop: '#ff8a36',
        turfBottom: '#c23426',
        turfOutline: '#381010',
      );
      if (i == 1) {
        _drawPterodactylSkeleton(ctx, ix, iy - 16, 0.92);
      } else if (i.isEven) {
        _drawCrystalCluster(ctx, ix + 34, iy - 10, '#ff6a22', '#fff078', '#42100a');
      }
    }

    // THEMATIC INDESTRUCTIBLE BEDROCK (7 CLEAR SECTIONS):
    // 1-4. Forged volcanic iron-basalt blast pillars with fiery runes!
    for (int i = 0; i < 4; i++) {
      final double bx = w * (0.14 + i * 0.24);
      final double by = min(h - 145.0, _sampleHeight(heights, bx, step) + 38.0);
      _drawBedrockPillar(
        bCtx,
        cx: bx,
        topY: by,
        height: 108,
        width: 50,
        style: _BedrockStyle.lavaForged,
      );
    }
    // 5. Armored heat-shielded magma bridge girder across the central caldera!
    _drawBedrockGirder(
      bCtx,
      x: w * 0.5 - 92,
      y: h * 0.66,
      w: 184,
      h: 30,
      style: _BedrockStyle.lavaForged,
    );
    // Volcano Easter Eggs: scorched "DON'T TOUCH LAVA" sign + caveman square wheel + craters & hazard barrels!
    _drawVolcanoSetpieces(ctx, heights, step, w, h, rng);
    for (int i = 0; i < 2; i++) {
      final double cx = w * (0.26 + i * 0.48 + (rng.nextDouble() - 0.5) * 0.06);
      _carveTerrainCrater(ctx, cx, _sampleHeight(heights, cx, step), 44.0 + rng.nextDouble() * 18.0, 26.0);
    }
    _drawCrateStack(ctx, w * (0.18 + rng.nextDouble() * 0.03), _sampleHeight(heights, w * 0.19, step), rng, style: 'hazard');
    _drawCrateStack(ctx, w * (0.80 + rng.nextDouble() * 0.03), _sampleHeight(heights, w * 0.81, step), rng, style: 'hazard');
    _drawEasterEggSign(
      ctx,
      w * 0.43,
      _sampleHeight(heights, w * 0.43, step) + 2,
      "DON'T TOUCH LAVA",
      tilt: -0.09,
      bg: '#fed7aa',
      border: '#431407',
      textColor: '#7c2d12',
    );
    ctx.save();
    ctx.globalCompositeOperation = 'source-atop';
    final double cwY = h * 0.80;
    ctx.strokeStyle = '#fde68a'.toJS;
    ctx.lineWidth = 2.0;
    ctx.strokeRect(w * 0.22 - 10, cwY - 10, 20, 20);
    ctx.beginPath();
    ctx.moveTo(w * 0.22 - 12, cwY - 12);
    ctx.lineTo(w * 0.22 + 12, cwY + 12);
    ctx.arc(w * 0.22 + 30, cwY, 10, 0, pi * 2.0);
    ctx.stroke();
    ctx.restore();
    // 6-7. Volcanic bunker arch vaults shielding the left & right lava tubes (with >=48px pillar gap)!
    _drawBedrockArchVault(
      bCtx,
      cx: w * 0.295,
      y: h * 0.72,
      span: 136,
      thickness: 24,
      style: _BedrockStyle.lavaForged,
    );
    _drawBedrockArchVault(
      bCtx,
      cx: w * 0.705,
      y: h * 0.73,
      span: 136,
      thickness: 24,
      style: _BedrockStyle.lavaForged,
    );
  }

  static void _drawVolcanoRauk(
    CanvasRenderingContext2D ctx,
    double cx,
    double baseY,
    double height,
    double width, {
    int variant = 0,
  }) {
    ctx.save();
    ctx.translate(cx, baseY);

    final double hw = width * 0.5;
    final CanvasGradient bodyGrad = ctx.createLinearGradient(0, -height, 0, 6);
    bodyGrad.addColorStop(0.0, '#784c4e');
    bodyGrad.addColorStop(0.55, '#4e2c30');
    bodyGrad.addColorStop(1.0, '#2b161a');

    // Classic eroded Gotland-style Rauk silhouette: rugged base, pinched waist, overhanging cap.
    ctx.beginPath();
    if (variant == 0) {
      // Hooded / leaning "Hoburgsgubben" profile.
      ctx.moveTo(-hw * 1.05, 8);
      ctx.lineTo(-hw * 0.88, -height * 0.24);
      ctx.lineTo(-hw * 0.52, -height * 0.48);
      ctx.lineTo(-hw * 0.78, -height * 0.72);
      ctx.lineTo(-hw * 0.56, -height * 0.96);
      ctx.lineTo(hw * 0.18, -height);
      ctx.lineTo(hw * 0.72, -height * 0.82);
      ctx.lineTo(hw * 0.44, -height * 0.54);
      ctx.lineTo(hw * 0.68, -height * 0.28);
      ctx.lineTo(hw * 1.02, 8);
    } else if (variant == 1) {
      // Pinched-waist mushroom sea-stack.
      ctx.moveTo(-hw * 1.00, 8);
      ctx.lineTo(-hw * 0.62, -height * 0.34);
      ctx.lineTo(-hw * 0.42, -height * 0.56);
      ctx.lineTo(-hw * 0.84, -height * 0.78);
      ctx.lineTo(-hw * 0.60, -height * 0.98);
      ctx.lineTo(hw * 0.52, -height * 0.95);
      ctx.lineTo(hw * 0.82, -height * 0.74);
      ctx.lineTo(hw * 0.44, -height * 0.52);
      ctx.lineTo(hw * 0.66, -height * 0.28);
      ctx.lineTo(hw * 0.98, 8);
    } else {
      // Tall stepped basalt monolith.
      ctx.moveTo(-hw * 1.08, 8);
      ctx.lineTo(-hw * 0.90, -height * 0.30);
      ctx.lineTo(-hw * 0.64, -height * 0.36);
      ctx.lineTo(-hw * 0.74, -height * 0.68);
      ctx.lineTo(-hw * 0.40, -height * 0.96);
      ctx.lineTo(hw * 0.28, -height);
      ctx.lineTo(hw * 0.58, -height * 0.76);
      ctx.lineTo(hw * 0.42, -height * 0.50);
      ctx.lineTo(hw * 0.80, -height * 0.32);
      ctx.lineTo(hw * 1.04, 8);
    }
    ctx.closePath();

    ctx.fillStyle = bodyGrad;
    ctx.fill();

    // Stratified sedimentary/basalt erosion bands clipped inside the Rauk body.
    ctx.save();
    ctx.clip();
    for (int band = 1; band <= 5; band++) {
      final double by = -height * (band / 6.0);
      ctx.strokeStyle =
          (band.isEven ? 'rgba(23, 10, 13, 0.45)' : 'rgba(255, 142, 66, 0.22)')
              .toJS;
      ctx.lineWidth = band.isEven ? 3.2 : 2.0;
      ctx.beginPath();
      ctx.moveTo(-hw * 1.2, by + (band.isOdd ? -2.0 : 2.0));
      ctx.quadraticCurveTo(0, by + (band.isEven ? 4.0 : -3.0), hw * 1.2, by);
      ctx.stroke();
    }
    // Warm volcanic rim highlight along the top cap.
    ctx.strokeStyle = 'rgba(255, 152, 62, 0.55)'.toJS;
    ctx.lineWidth = 4.5;
    ctx.beginPath();
    ctx.moveTo(-hw * 0.75, -height * 0.94);
    ctx.lineTo(hw * 0.70, -height * 0.94);
    ctx.stroke();
    ctx.restore();

    ctx.strokeStyle = '#170a0d'.toJS;
    ctx.lineWidth = 3.2;
    ctx.lineJoin = 'round';
    ctx.stroke();

    ctx.restore();
  }

  static void _drawFossilRibBridge(
      CanvasRenderingContext2D ctx, double cx, double y, double span) {
    ctx.save();
    // Curved pale bone spine walkway.
    ctx.strokeStyle = '#3b2e26'.toJS;
    ctx.lineWidth = 16.0;
    ctx.lineCap = 'round';
    ctx.beginPath();
    ctx.moveTo(cx - span * 0.5, y + 18);
    ctx.quadraticCurveTo(cx, y - 24, cx + span * 0.5, y + 18);
    ctx.stroke();

    ctx.strokeStyle = '#efe5cf'.toJS;
    ctx.lineWidth = 10.0;
    ctx.stroke();

    // Arching fossil ribs along the spine (>=50px spacing)!
    for (int i = -2; i <= 2; i++) {
      final double rx = cx + i * (span / 5.0);
      final double ry = y - 4 + (i.abs() * 4.5);
      ctx.strokeStyle = '#3b2e26'.toJS;
      ctx.lineWidth = 10.0;
      ctx.beginPath();
      ctx.moveTo(rx, ry);
      ctx.quadraticCurveTo(rx - 12, ry - 42, rx + 8, ry - 54);
      ctx.stroke();
      ctx.strokeStyle = '#f5eedc'.toJS;
      ctx.lineWidth = 5.5;
      ctx.stroke();
    }
    ctx.restore();
  }

  /// Draws a massive towering T-Rex fossil skeleton standing on a volcanic ridge!
  static void _drawTRexSkeleton(
    CanvasRenderingContext2D ctx,
    double x,
    double groundY,
    double s, {
    bool facingLeft = false,
  }) {
    ctx.save();
    ctx.translate(x, groundY);
    ctx.scale(facingLeft ? -s : s, s);
    ctx.lineCap = 'round';
    ctx.lineJoin = 'round';

    void boneStroke(void Function() pathFn, double width) {
      ctx.strokeStyle = '#291a16'.toJS;
      ctx.lineWidth = width + 5.0;
      ctx.beginPath();
      pathFn();
      ctx.stroke();
      ctx.strokeStyle = '#f5ebd6'.toJS;
      ctx.lineWidth = width;
      ctx.stroke();
    }

    // 1. Sweeping segmented dinosaur tail ramp (-120..0) + arched spine & neck (0..42)!
    boneStroke(() {
      ctx.moveTo(-122, -16);
      ctx.quadraticCurveTo(-64, -34, -18, -74);
      ctx.quadraticCurveTo(14, -96, 36, -128);
    }, 9.0);

    // Vertebrae dorsal spikes along tail & back.
    for (int v = 0; v < 8; v++) {
      final double t = v / 7.0;
      final double vx = -104.0 + t * 130.0;
      final double vy = -22.0 - t * 88.0;
      boneStroke(() {
        ctx.moveTo(vx, vy);
        ctx.lineTo(vx - 4, vy - 11);
      }, 4.5);
    }

    // 2. Powerful hind leg bones & 3-toed talons!
    for (final double dx in const [-16.0, 6.0]) {
      boneStroke(() {
        ctx.moveTo(dx, -72);
        ctx.lineTo(dx - 12, -38);
        ctx.lineTo(dx + 6, -8);
        ctx.lineTo(dx + 20, -2);
      }, 8.0);
    }

    // 3. Curved thoracic dinosaur ribs + tiny 2-clawed T-Rex arms!
    for (int r = 0; r < 5; r++) {
      final double rx = -10.0 + r * 9.5;
      final double ry = -78.0 - r * 7.5;
      boneStroke(() {
        ctx.moveTo(rx, ry);
        ctx.quadraticCurveTo(rx + 8, ry + 20, rx - 4, ry + 34);
      }, 5.0);
    }
    boneStroke(() {
      ctx.moveTo(30, -106);
      ctx.lineTo(46, -94);
      ctx.lineTo(52, -98);
    }, 4.2);

    // 4. Fierce fossilized T-Rex skull with fenestrae & jagged teeth!
    ctx.fillStyle = '#f7efe0'.toJS;
    ctx.strokeStyle = '#291a16'.toJS;
    ctx.lineWidth = 3.8;
    // Upper cranium & snout.
    ctx.beginPath();
    ctx.moveTo(26, -152);
    ctx.lineTo(86, -146);
    ctx.lineTo(90, -126);
    ctx.lineTo(32, -124);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Open lower mandible jaw.
    ctx.beginPath();
    ctx.moveTo(30, -122);
    ctx.lineTo(82, -108);
    ctx.lineTo(78, -100);
    ctx.lineTo(26, -112);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Sharp ivory teeth!
    ctx.fillStyle = '#ffffff'.toJS;
    for (double tx = 48; tx <= 82; tx += 9) {
      ctx.beginPath();
      ctx.moveTo(tx, -125);
      ctx.lineTo(tx + 3.5, -116);
      ctx.lineTo(tx + 7, -125);
      ctx.closePath();
      ctx.fill();
      ctx.stroke();
    }

    // Dark skull eye & temporal fenestra sockets.
    ctx.fillStyle = '#291a16'.toJS;
    ctx.beginPath();
    ctx.ellipse(46, -138, 7.5, 6.5, -0.15, 0, 2 * pi);
    ctx.ellipse(68, -136, 6.5, 4.8, 0, 0, 2 * pi);
    ctx.fill();
    ctx.restore();
  }

  /// Draws a giant half-buried Triceratops horned fossil skull & crest!
  static void _drawTriceratopsSkullFossil(
    CanvasRenderingContext2D ctx,
    double x,
    double groundY,
    double s, {
    bool facingLeft = false,
  }) {
    ctx.save();
    ctx.translate(x, groundY);
    ctx.scale(facingLeft ? -s : s, s);
    ctx.fillStyle = '#f2e8d0'.toJS;
    ctx.strokeStyle = '#291a16'.toJS;
    ctx.lineWidth = 3.8;
    ctx.lineJoin = 'round';

    // Trailing spine vertebrae emerging behind the frill.
    for (int i = 0; i < 4; i++) {
      ctx.beginPath();
      ctx.roundRect(-92.0 + i * 16.0, -28.0 - i * 4.0, 14, 20, 4.0.toJS);
      ctx.fill();
      ctx.stroke();
    }

    // Broad scalloped Triceratops bony neck frill!
    ctx.beginPath();
    ctx.moveTo(-18, -18);
    ctx.quadraticCurveTo(-56, -68, -22, -96);
    ctx.quadraticCurveTo(8, -100, 14, -52);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Beaked horned skull!
    ctx.beginPath();
    ctx.moveTo(-12, -58);
    ctx.lineTo(58, -32);
    ctx.lineTo(66, -12);
    ctx.lineTo(-8, -8);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Two long sweeping brow horns + nose horn!
    ctx.fillStyle = '#fff9eb'.toJS;
    ctx.beginPath();
    ctx.moveTo(8, -62);
    ctx.lineTo(68, -96);
    ctx.lineTo(20, -50);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    ctx.beginPath();
    ctx.moveTo(42, -38);
    ctx.lineTo(64, -58);
    ctx.lineTo(54, -28);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Hollow eye socket.
    ctx.fillStyle = '#291a16'.toJS;
    ctx.beginPath();
    ctx.arc(12, -40, 8.0, 0, 2 * pi);
    ctx.fill();
    ctx.restore();
  }

  /// Draws a skeletal winged Pterodactyl fossil perched atop an obsidian sky islet!
  static void _drawPterodactylSkeleton(
      CanvasRenderingContext2D ctx, double cx, double y, double s) {
    ctx.save();
    ctx.translate(cx, y);
    ctx.scale(s, s);
    ctx.strokeStyle = '#291a16'.toJS;
    ctx.fillStyle = '#f5ebd6'.toJS;
    ctx.lineWidth = 3.2;
    ctx.lineCap = 'round';

    // Outstretched bony wing spars!
    for (final double side in const [-1.0, 1.0]) {
      ctx.strokeStyle = '#291a16'.toJS;
      ctx.lineWidth = 7.5;
      ctx.beginPath();
      ctx.moveTo(0, -26);
      ctx.lineTo(side * 38, -54);
      ctx.lineTo(side * 76, -28);
      ctx.stroke();
      ctx.strokeStyle = '#f5ebd6'.toJS;
      ctx.lineWidth = 3.8;
      ctx.stroke();
    }

    // Ribbed torso & long crested beak skull!
    ctx.strokeStyle = '#291a16'.toJS;
    ctx.lineWidth = 3.0;
    ctx.fillRect(-5, -42, 10, 34);
    ctx.strokeRect(-5, -42, 10, 34);
    ctx.beginPath();
    ctx.moveTo(-18, -62);
    ctx.lineTo(0, -56);
    ctx.lineTo(38, -48);
    ctx.lineTo(0, -42);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    ctx.restore();
  }

  /// Draws an embedded ammonite spiral shell or dino femur fossil inside volcanic rock!
  static void _drawEmbeddedDinoFossil(
      CanvasRenderingContext2D ctx, double x, double y,
      {bool isSpiral = true}) {
    ctx.save();
    ctx.translate(x, y);
    ctx.strokeStyle = 'rgba(245, 232, 204, 0.42)'.toJS;
    ctx.lineWidth = 3.5;
    ctx.lineCap = 'round';
    if (isSpiral) {
      ctx.beginPath();
      for (int i = 0; i <= 26; i++) {
        final double a = i * 0.42;
        final double r = 2.0 + i * 0.85;
        if (i == 0) {
          ctx.moveTo(cos(a) * r, sin(a) * r);
        } else {
          ctx.lineTo(cos(a) * r, sin(a) * r);
        }
      }
      ctx.stroke();
    } else {
      ctx.rotate(-0.28);
      ctx.beginPath();
      ctx.moveTo(-22, 0);
      ctx.lineTo(22, 0);
      ctx.stroke();
      ctx.fillStyle = 'rgba(245, 232, 204, 0.42)'.toJS;
      for (final double ex in const [-24.0, 24.0]) {
        ctx.beginPath();
        ctx.arc(ex, -4, 5, 0, 2 * pi);
        ctx.arc(ex, 4, 5, 0, 2 * pi);
        ctx.fill();
      }
    }
    ctx.restore();
  }

  static void _drawFumaroleChimney(
      CanvasRenderingContext2D ctx, double x, double y) {
    ctx.save();
    ctx.translate(x, y);
    ctx.fillStyle = '#472a2e'.toJS;
    ctx.strokeStyle = '#1a0a0d'.toJS;
    ctx.lineWidth = 3.8;
    ctx.beginPath();
    ctx.moveTo(-30, 8);
    ctx.lineTo(-18, -56);
    ctx.lineTo(18, -56);
    ctx.lineTo(30, 8);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    // Glowing magma fissure & rising steam puffs!
    ctx.strokeStyle = '#fb923c'.toJS;
    ctx.lineWidth = 2.2;
    ctx.beginPath();
    ctx.moveTo(-6, -48);
    ctx.lineTo(-10, -26);
    ctx.lineTo(-4, -10);
    ctx.stroke();
    ctx.fillStyle = 'rgba(226, 232, 240, 0.52)'.toJS;
    for (final List<double> p in const [[-4.0, -70.0, 8.0], [5.0, -82.0, 10.0], [-2.0, -96.0, 7.0]]) {
      ctx.beginPath();
      ctx.arc(p[0], p[1], p[2], 0, 2 * pi);
      ctx.fill();
    }
    // Glowing lava mouth rim!
    ctx.fillStyle = '#ff9824'.toJS;
    ctx.strokeStyle = '#1a0a0d'.toJS;
    ctx.lineWidth = 3.0;
    ctx.beginPath();
    ctx.ellipse(0, -56, 17, 6, 0, 0, 2 * pi);
    ctx.fill();
    ctx.stroke();
    ctx.restore();
  }

  static void _drawCrystalCluster(CanvasRenderingContext2D ctx, double x,
      double y, String mainColor, String brightColor, String outline) {
    ctx.save();
    ctx.translate(x, y);
    const List<List<double>> shards = [
      [-18.0, -34.0, -0.32, 13.0],
      [0.0, -50.0, 0.04, 16.0],
      [18.0, -36.0, 0.30, 13.0],
    ];
    for (final List<double> sh in shards) {
      ctx.save();
      ctx.rotate(sh[2]);
      ctx.fillStyle = mainColor.toJS;
      ctx.strokeStyle = outline.toJS;
      ctx.lineWidth = 3.0;
      ctx.beginPath();
      ctx.moveTo(-sh[3] * 0.5, 4);
      ctx.lineTo(-sh[3] * 0.45, sh[1] * 0.72);
      ctx.lineTo(0, sh[1]);
      ctx.lineTo(sh[3] * 0.45, sh[1] * 0.72);
      ctx.lineTo(sh[3] * 0.5, 4);
      ctx.closePath();
      ctx.fill();
      ctx.stroke();
      ctx.fillStyle = brightColor.toJS;
      ctx.beginPath();
      ctx.moveTo(-2, 0);
      ctx.lineTo(-2, sh[1] * 0.74);
      ctx.lineTo(0, sh[1] * 0.92);
      ctx.lineTo(3, sh[1] * 0.65);
      ctx.closePath();
      ctx.fill();
      ctx.restore();
    }
    ctx.restore();
  }

  // =========================================================================
  // 4. FROSTY GLACIER (Arktisk IsglaciÃ¤r)
  // =========================================================================
  static void _generateGlacier(
    CanvasRenderingContext2D ctx,
    CanvasRenderingContext2D bCtx,
    int w,
    int h,
    Random rng,
  ) {
    const int step = 20;
    final List<double> heights =
        _buildHeightfield(w, h * 0.63, 125.0, rng, step: step, edgeDrop: 100.0);

    _drawCartoonGround(
      ctx,
      w,
      h,
      heights,
      step,
      rng,
      fillTop: '#7be0ff',
      fillMid: '#3da8e6',
      fillBottom: '#1d6ab5',
      outlineColor: '#0e3466',
      turfTop: '#ffffff',
      turfBottom: '#c8f2ff',
      turfOutline: '#2a75b8',
      pebbleColor: 'rgba(255, 255, 255, 0.30)',
      turfThickness: 30.0,
    );

    // GIMMICK 1: Frozen Arctic Ship Hull sticking diagonally out of an icy slope!
    final double shipX = w * 0.31;
    _drawFrozenShip(ctx, shipX, _sampleHeight(heights, shipX, step) + 8.0);

    // GIMMICK 2: Striped Arctic Lighthouse on the right glacier peak!
    final double lightX = w * 0.77;
    _drawArcticLighthouse(ctx, lightX, _sampleHeight(heights, lightX, step) + 8.0);

    // GIMMICK 3: Igloo Village + Cheerful Snowmen + Snowy Pine Forest + Ice Crystals!
    final double iglooX = w * 0.52;
    _drawIgloo(ctx, iglooX, _sampleHeight(heights, iglooX, step) + 6, 1.35);
    _drawIgloo(ctx, iglooX + 128, _sampleHeight(heights, iglooX + 128, step) + 6, 0.95);

    _drawSnowman(ctx, w * 0.15, _sampleHeight(heights, w * 0.15, step) + 2, 1.05);
    _drawSnowman(ctx, w * 0.66, _sampleHeight(heights, w * 0.66, step) + 2, 0.95);
    // Glacier Easter Eggs: "MELT = BAD" sign + frozen fish + ice-block cover stacks!
    _drawGlacierSetpieces(ctx, heights, step, w, rng);
    _drawCrateStack(ctx, w * (0.28 + rng.nextDouble() * 0.04), _sampleHeight(heights, w * 0.30, step), rng, style: 'ice');
    _drawCrateStack(ctx, w * (0.71 + rng.nextDouble() * 0.04), _sampleHeight(heights, w * 0.72, step), rng, style: 'ice');
    _drawEasterEggSign(
      ctx,
      w * 0.19,
      _sampleHeight(heights, w * 0.19, step) + 2,
      'MELT = BAD',
      tilt: 0.06,
      bg: '#e0f2fe',
      border: '#0c4a6e',
      textColor: '#0369a1',
    );
    ctx.save();
    ctx.globalCompositeOperation = 'source-atop';
    ctx.strokeStyle = '#e0f2fe'.toJS;
    ctx.lineWidth = 2.0;
    final double fx = w * 0.45;
    final double fy = h * 0.82;
    ctx.beginPath();
    ctx.moveTo(fx - 18, fy);
    ctx.lineTo(fx + 16, fy);
    for (final double rx in const [-10.0, -2.0, 6.0]) {
      ctx.moveTo(fx + rx, fy - 7);
      ctx.lineTo(fx + rx, fy + 7);
    }
    ctx.stroke();
    ctx.restore();

    for (final double frac in const [0.08, 0.21, 0.44, 0.88, 0.94]) {
      final double tx = w * frac;
      _drawPineTree(
        ctx,
        tx,
        _sampleHeight(heights, tx, step) + 2,
        0.92 + rng.nextDouble() * 0.28,
        leafLight: '#5ce0b0',
        leafDark: '#2b9c88',
        outline: '#124a48',
        snowyCap: true,
      );
    }

    // 4 Floating ice plateaus with giant hanging icicles!
    for (int i = 0; i < 4; i++) {
      final double ix = w * (0.15 + i * 0.235 + (rng.nextDouble() - 0.5) * 0.03);
      final double iy = h * (0.24 + (i.isOdd ? -0.04 : 0.06));
      _drawFloatingCartoonIsland(
        ctx,
        cx: ix,
        cy: iy,
        width: 235.0,
        height: 82.0,
        rockTop: '#74d9ff',
        rockBottom: '#2979c7',
        rockOutline: '#0e3466',
        turfTop: '#ffffff',
        turfBottom: '#c9f2ff',
        turfOutline: '#2a75b8',
      );
      _drawIcicles(ctx, ix - 80, iy + 52, 160, 7);
      if (i == 1) {
        _drawCrystalCluster(ctx, ix, iy - 12, '#80f4ff', '#ffffff', '#144c82');
      }
    }

    // Hero Polar Landmark: Santa's ornate gold-and-crimson sleigh led by 3
    // leaping jingle-bell reindeer (with Rudolph up front) soaring across the aurora sky!
    _drawGlacierSantaSleigh(ctx, w * 0.62, h * 0.14, 1.02, facingLeft: false);

    // THEMATIC INDESTRUCTIBLE BEDROCK (7 CLEAR SECTIONS):
    // 1-3. Faceted diamond-ice crystal pillars locked in steel frames!
    for (final double frac in const [0.18, 0.50, 0.84]) {
      final double bx = w * frac;
      final double by = min(h - 145.0, _sampleHeight(heights, bx, step) + 34.0);
      _drawBedrockPillar(
        bCtx,
        cx: bx,
        topY: by,
        height: 102,
        width: 48,
        style: _BedrockStyle.frostCrystal,
      );
    }
    // 4-5. Reinforced iron ship-keel & lighthouse foundations!
    _drawBedrockBlock(
      bCtx,
      x: shipX - 66,
      y: _sampleHeight(heights, shipX, step) + 14,
      w: 132,
      h: 34,
      style: _BedrockStyle.frostCrystal,
    );
    _drawBedrockBlock(
      bCtx,
      x: lightX - 52,
      y: _sampleHeight(heights, lightX, step) + 12,
      w: 104,
      h: 34,
      style: _BedrockStyle.frostCrystal,
    );
    // 6-7. Armored frost-steel glacier sky-bridges!
    _drawBedrockGirder(
      bCtx,
      x: w * 0.34,
      y: h * 0.42,
      w: 170,
      h: 28,
      style: _BedrockStyle.frostCrystal,
    );
    _drawBedrockGirder(
      bCtx,
      x: w * 0.62,
      y: h * 0.40,
      w: 165,
      h: 28,
      style: _BedrockStyle.frostCrystal,
    );
  }

  /// Draws Santa's ornate gold-trimmed crimson sleigh overflowing with toys,
  /// candy canes & gift boxes, pulled by three galloping jingle-bell reindeer
  /// (with red-nosed Rudolph in the lead) across the glacier aurora sky.
  static void _drawGlacierSantaSleigh(
    CanvasRenderingContext2D ctx,
    double cx,
    double y,
    double scale, {
    bool facingLeft = false,
  }) {
    ctx.save();
    ctx.translate(cx, y);
    ctx.scale(scale * (facingLeft ? -1.0 : 1.0), scale);
    ctx.rotate(-0.07);

    // 1. Magical glittering gold stardust trail streaming behind the sleigh!
    for (final List<double> star in const [
      [-172.0, 4.0, 5.2],
      [-156.0, -6.0, 3.8],
      [-146.0, 12.0, 4.6],
      [-126.0, 18.0, 3.2],
      [-186.0, -2.0, 3.0],
    ]) {
      final double sx = star[0];
      final double sy = star[1];
      final double sr = star[2];
      ctx.fillStyle = '#fef08a'.toJS;
      ctx.beginPath();
      ctx.moveTo(sx, sy - sr);
      ctx.lineTo(sx + sr * 0.35, sy - sr * 0.35);
      ctx.lineTo(sx + sr, sy);
      ctx.lineTo(sx + sr * 0.35, sy + sr * 0.35);
      ctx.lineTo(sx, sy + sr);
      ctx.lineTo(sx - sr * 0.35, sy + sr * 0.35);
      ctx.lineTo(sx - sr, sy);
      ctx.lineTo(sx - sr * 0.35, sy - sr * 0.35);
      ctx.closePath();
      ctx.fill();
    }

    // 2. Flowing leather reins & jingle-bell harnesses linking Santa to all 3 reindeer!
    ctx.strokeStyle = '#92400e'.toJS;
    ctx.lineWidth = 2.2;
    for (final List<double> reinEnd in const [
      [18.0, -14.0],
      [76.0, -22.0],
      [134.0, -30.0],
    ]) {
      ctx.beginPath();
      ctx.moveTo(-42, -26);
      ctx.quadraticCurveTo(
          (-42 + reinEnd[0]) * 0.5, -6, reinEnd[0], reinEnd[1]);
      ctx.stroke();
    }

    // 3. Three staggered galloping reindeer (Wheel, Dasher & glowing red-nosed lead Rudolph)!
    const List<List<double>> team = [
      [12.0, 2.0, 0.0],
      [68.0, -7.0, 0.0],
      [126.0, -16.0, 1.0],
    ];
    for (final List<double> r in team) {
      final double rx = r[0];
      final double ry = r[1];
      final bool isLead = r[2] > 0.5;
      ctx.save();
      ctx.translate(rx, ry);

      // Leaping front & hind reindeer legs + dark hooves.
      ctx.strokeStyle = '#3b200c'.toJS;
      ctx.lineWidth = 6.2;
      ctx.lineCap = 'round';
      for (final List<double> leg in const [
        [-12.0, -2.0, -24.0, 10.0],
        [-8.0, -2.0, -18.0, 13.0],
        [10.0, -4.0, 22.0, 6.0],
        [14.0, -4.0, 26.0, 2.0],
      ]) {
        ctx.strokeStyle = '#3b200c'.toJS;
        ctx.lineWidth = 6.2;
        ctx.beginPath();
        ctx.moveTo(leg[0], leg[1]);
        ctx.lineTo(leg[2], leg[3]);
        ctx.stroke();
        ctx.strokeStyle = '#8b5a2b'.toJS;
        ctx.lineWidth = 3.4;
        ctx.stroke();
      }

      // Sleek chestnut-brown torso + white fluffy scut tail & cream chest!
      ctx.fillStyle = '#f8fafc'.toJS;
      ctx.beginPath();
      ctx.ellipse(-20, -10, 5.5, 3.2, -0.5, 0, pi * 2.0);
      ctx.fill();

      ctx.fillStyle = '#9c6230'.toJS;
      ctx.strokeStyle = '#3b200c'.toJS;
      ctx.lineWidth = 2.4;
      ctx.beginPath();
      ctx.ellipse(0, -8, 19, 10, -0.1, 0, pi * 2.0);
      ctx.fill();
      ctx.stroke();

      // Festive red & green saddle blanket + jingle bell collar!
      ctx.fillStyle = '#dc2626'.toJS;
      ctx.fillRect(-8, -17, 14, 9);
      ctx.strokeRect(-8, -17, 14, 9);
      ctx.fillStyle = '#16a34a'.toJS;
      ctx.fillRect(-8, -12, 14, 4);

      // Upright reindeer neck + harness collar studded with gold jingle bells.
      ctx.strokeStyle = '#3b200c'.toJS;
      ctx.lineWidth = 10.5;
      ctx.beginPath();
      ctx.moveTo(12, -10);
      ctx.lineTo(20, -24);
      ctx.stroke();
      ctx.strokeStyle = '#9c6230'.toJS;
      ctx.lineWidth = 6.8;
      ctx.stroke();

      ctx.strokeStyle = '#dc2626'.toJS;
      ctx.lineWidth = 3.2;
      ctx.beginPath();
      ctx.moveTo(9, -15);
      ctx.lineTo(21, -17);
      ctx.stroke();
      ctx.fillStyle = '#facc15'.toJS;
      for (final double bx in const [11.5, 16.0, 20.5]) {
        ctx.beginPath();
        ctx.arc(bx, -14, 2.1, 0, pi * 2.0);
        ctx.fill();
      }

      // Branching golden-cream antlers!
      ctx.strokeStyle = '#4a2c11'.toJS;
      ctx.lineWidth = 4.2;
      ctx.beginPath();
      ctx.moveTo(19, -29);
      ctx.quadraticCurveTo(16, -42, 8, -46);
      ctx.moveTo(15, -36);
      ctx.lineTo(22, -44);
      ctx.moveTo(12, -41);
      ctx.lineTo(14, -49);
      ctx.stroke();
      ctx.strokeStyle = '#fde68a'.toJS;
      ctx.lineWidth = 2.0;
      ctx.stroke();

      // Reindeer head, perky ear, bright eye & glowing red Rudolph nose!
      ctx.fillStyle = '#a86f38'.toJS;
      ctx.strokeStyle = '#3b200c'.toJS;
      ctx.lineWidth = 2.2;
      ctx.beginPath();
      ctx.ellipse(23, -25, 9, 6.2, 0.15, 0, pi * 2.0);
      ctx.fill();
      ctx.stroke();
      ctx.fillStyle = '#ffffff'.toJS;
      ctx.beginPath();
      ctx.arc(23.5, -26.5, 2.2, 0, pi * 2.0);
      ctx.fill();
      ctx.fillStyle = '#0f172a'.toJS;
      ctx.beginPath();
      ctx.arc(24.2, -26.5, 1.1, 0, pi * 2.0);
      ctx.fill();
      if (isLead) {
        // Soft red Rudolph glow halo + shiny ruby nose!
        ctx.fillStyle = 'rgba(255, 64, 96, 0.42)'.toJS;
        ctx.beginPath();
        ctx.arc(32, -24, 6.2, 0, pi * 2.0);
        ctx.fill();
        ctx.fillStyle = '#ff2244'.toJS;
        ctx.strokeStyle = '#7f1d1d'.toJS;
        ctx.lineWidth = 1.4;
        ctx.beginPath();
        ctx.arc(32, -24, 3.2, 0, pi * 2.0);
        ctx.fill();
        ctx.stroke();
      } else {
        ctx.fillStyle = '#1e1b18'.toJS;
        ctx.beginPath();
        ctx.arc(31, -24, 2.3, 0, pi * 2.0);
        ctx.fill();
      }
      ctx.restore();
    }

    // 4. Overflowing gift sack, wrapped presents & peppermint candy cane in sleigh back!
    ctx.fillStyle = '#b45309'.toJS;
    ctx.strokeStyle = '#451a03'.toJS;
    ctx.lineWidth = 2.8;
    ctx.beginPath();
    ctx.ellipse(-104, -36, 23, 20, -0.15, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    // Colorful wrapped gifts poking out above toy sack!
    ctx.fillStyle = '#16a34a'.toJS;
    ctx.fillRect(-124, -56, 18, 18);
    ctx.strokeRect(-124, -56, 18, 18);
    ctx.fillStyle = '#facc15'.toJS;
    ctx.fillRect(-117, -56, 4, 18);
    ctx.fillRect(-124, -49, 18, 4);

    ctx.fillStyle = '#3b82f6'.toJS;
    ctx.fillRect(-104, -60, 16, 16);
    ctx.strokeRect(-104, -60, 16, 16);
    ctx.fillStyle = '#ef4444'.toJS;
    ctx.fillRect(-98, -60, 4, 16);
    // Candy cane hook curving out of sack.
    ctx.strokeStyle = '#ffffff'.toJS;
    ctx.lineWidth = 4.2;
    ctx.lineCap = 'round';
    ctx.beginPath();
    ctx.moveTo(-88, -36);
    ctx.lineTo(-84, -62);
    ctx.arc(-89, -62, 5.0, 0, pi, true);
    ctx.stroke();
    ctx.strokeStyle = '#ef4444'.toJS;
    ctx.lineWidth = 2.0;
    ctx.stroke();

    // 5. Jolly Santa Claus holding the reins!
    ctx.save();
    ctx.translate(-68, -28);
    // Red coat torso + black belt + gold buckle.
    ctx.fillStyle = '#dc2626'.toJS;
    ctx.strokeStyle = '#450a0a'.toJS;
    ctx.lineWidth = 2.6;
    ctx.beginPath();
    ctx.ellipse(0, 0, 17, 16, 0, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#111827'.toJS;
    ctx.fillRect(-16, -2, 32, 5.5);
    ctx.fillStyle = '#facc15'.toJS;
    ctx.fillRect(-3, -3, 7, 7);
    // Rosy Santa head + fluffy white beard & red pom-pom hat!
    ctx.fillStyle = '#fecaca'.toJS;
    ctx.strokeStyle = '#450a0a'.toJS;
    ctx.beginPath();
    ctx.arc(1, -19, 10, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#ffffff'.toJS;
    ctx.beginPath();
    ctx.moveTo(-9, -18);
    ctx.quadraticCurveTo(2, -1, 13, -16);
    ctx.quadraticCurveTo(3, -12, -9, -18);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    // Red floppy Santa hat + white trim + pom-pom.
    ctx.fillStyle = '#dc2626'.toJS;
    ctx.beginPath();
    ctx.moveTo(-9, -24);
    ctx.quadraticCurveTo(-2, -38, -16, -34);
    ctx.quadraticCurveTo(-4, -28, 10, -24);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#ffffff'.toJS;
    ctx.beginPath();
    ctx.roundRect(-10, -27, 21, 5.5, 3.0.toJS);
    ctx.fill();
    ctx.stroke();
    ctx.beginPath();
    ctx.arc(-16, -34, 3.8, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    // Mittened hand reaching forward onto reins!
    ctx.fillStyle = '#16a34a'.toJS;
    ctx.beginPath();
    ctx.arc(18, -4, 4.8, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.restore();

    // 6. Ornate Crimson & Gold Carved Sleigh Hull + Swirling Golden Runners!
    // Golden runners & scroll stanchions beneath sleigh!
    ctx.strokeStyle = '#854d0e'.toJS;
    ctx.lineWidth = 6.0;
    ctx.lineCap = 'round';
    ctx.beginPath();
    ctx.moveTo(-142, 12);
    ctx.lineTo(-26, 12);
    ctx.quadraticCurveTo(-6, 12, -4, -4);
    ctx.moveTo(-120, 12);
    ctx.lineTo(-114, -4);
    ctx.moveTo(-54, 12);
    ctx.lineTo(-48, -4);
    ctx.stroke();
    ctx.strokeStyle = '#facc15'.toJS;
    ctx.lineWidth = 3.2;
    ctx.stroke();

    // Crimson sleigh body with gold scalloped scrollwork & glowing front brass lantern!
    final CanvasGradient sleighGrad = ctx.createLinearGradient(-142, -36, -24, 6);
    sleighGrad.addColorStop(0.0, '#ef4444');
    sleighGrad.addColorStop(0.6, '#dc2626');
    sleighGrad.addColorStop(1.0, '#991b1b');
    ctx.fillStyle = sleighGrad;
    ctx.strokeStyle = '#450a0a'.toJS;
    ctx.lineWidth = 3.2;
    ctx.beginPath();
    ctx.moveTo(-142, -36);
    ctx.quadraticCurveTo(-132, 6, -112, 4);
    ctx.lineTo(-34, 4);
    ctx.quadraticCurveTo(-18, 2, -20, -24);
    ctx.quadraticCurveTo(-36, -28, -44, -14);
    ctx.lineTo(-86, -14);
    ctx.quadraticCurveTo(-112, -42, -142, -36);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Gold decorative sleigh trim rail!
    ctx.strokeStyle = '#fde047'.toJS;
    ctx.lineWidth = 2.8;
    ctx.beginPath();
    ctx.moveTo(-138, -32);
    ctx.quadraticCurveTo(-110, -37, -86, -12);
    ctx.lineTo(-42, -12);
    ctx.quadraticCurveTo(-34, -24, -22, -22);
    ctx.stroke();

    // Warm glowing brass lantern hanging from the sleigh bow!
    ctx.fillStyle = '#fef08a'.toJS;
    ctx.strokeStyle = '#854d0e'.toJS;
    ctx.lineWidth = 2.0;
    ctx.fillRect(-19, -18, 8, 11);
    ctx.strokeRect(-19, -18, 8, 11);

    ctx.restore();
  }

  static void _drawFrozenShip(CanvasRenderingContext2D ctx, double x, double y) {
    ctx.save();
    ctx.translate(x, y);
    ctx.rotate(-0.22);
    // Wooden mast & tattered white sail!
    ctx.fillStyle = '#734420'.toJS;
    ctx.strokeStyle = '#291508'.toJS;
    ctx.lineWidth = 3.2;
    ctx.fillRect(-5, -135, 10, 105);
    ctx.strokeRect(-5, -135, 10, 105);

    ctx.fillStyle = '#e8f6ff'.toJS;
    ctx.strokeStyle = '#265c8c'.toJS;
    ctx.beginPath();
    ctx.moveTo(5, -126);
    ctx.quadraticCurveTo(56, -98, 42, -52);
    ctx.lineTo(5, -62);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Tilted wooden ship hull + portholes!
    ctx.fillStyle = '#9e5a2b'.toJS;
    ctx.strokeStyle = '#30190a'.toJS;
    ctx.lineWidth = 4.0;
    ctx.beginPath();
    ctx.moveTo(-78, -36);
    ctx.lineTo(86, -42);
    ctx.lineTo(62, 6);
    ctx.lineTo(-56, 6);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    ctx.fillStyle = '#ffd24d'.toJS;
    for (final double px in const [-32.0, 0.0, 32.0]) {
      ctx.beginPath();
      ctx.arc(px, -18, 7, 0, 2 * pi);
      ctx.fill();
      ctx.stroke();
    }
    ctx.restore();
  }

  static void _drawArcticLighthouse(
      CanvasRenderingContext2D ctx, double x, double y) {
    ctx.save();
    ctx.translate(x, y);
    // Striped red & white tapered tower!
    ctx.beginPath();
    ctx.moveTo(-32, 6);
    ctx.lineTo(-20, -148);
    ctx.lineTo(20, -148);
    ctx.lineTo(32, 6);
    ctx.closePath();
    ctx.fillStyle = '#ffffff'.toJS;
    ctx.fill();
    ctx.save();
    ctx.clip();
    ctx.fillStyle = '#e84848'.toJS;
    for (double sy = -132; sy < 10; sy += 42) {
      ctx.fillRect(-40, sy, 80, 20);
    }
    ctx.restore();
    ctx.strokeStyle = '#1b263b'.toJS;
    ctx.lineWidth = 3.8;
    ctx.stroke();

    // Glowing yellow beacon lantern room + dome cap!
    ctx.fillStyle = '#fff066'.toJS;
    ctx.fillRect(-16, -176, 32, 28);
    ctx.strokeRect(-16, -176, 32, 28);
    ctx.fillStyle = '#e84848'.toJS;
    ctx.beginPath();
    ctx.arc(0, -176, 20, pi, 2 * pi);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    ctx.restore();
  }

  static void _drawSnowman(
      CanvasRenderingContext2D ctx, double x, double y, double s) {
    ctx.save();
    ctx.translate(x, y);
    ctx.scale(s, s);
    ctx.fillStyle = '#ffffff'.toJS;
    ctx.strokeStyle = '#256099'.toJS;
    ctx.lineWidth = 3.0;
    ctx.beginPath();
    ctx.arc(0, -14, 18, 0, 2 * pi);
    ctx.fill();
    ctx.stroke();
    ctx.beginPath();
    ctx.arc(0, -38, 13, 0, 2 * pi);
    ctx.fill();
    ctx.stroke();
    // Red scarf!
    ctx.fillStyle = '#ff4a5e'.toJS;
    ctx.fillRect(-13, -30, 26, 6);
    // Carrot nose!
    ctx.fillStyle = '#ff8c24'.toJS;
    ctx.beginPath();
    ctx.moveTo(4, -39);
    ctx.lineTo(20, -36);
    ctx.lineTo(4, -33);
    ctx.closePath();
    ctx.fill();
    // Top hat!
    ctx.fillStyle = '#262b38'.toJS;
    ctx.fillRect(-13, -52, 26, 4);
    ctx.fillRect(-9, -68, 18, 16);
    ctx.restore();
  }

  static void _drawIcicles(CanvasRenderingContext2D ctx, double startX,
      double y, double span, int count) {
    ctx.save();
    ctx.fillStyle = '#c9f6ff'.toJS;
    ctx.strokeStyle = '#1b5e9c'.toJS;
    ctx.lineWidth = 2.4;
    for (int i = 0; i < count; i++) {
      final double ix = startX + (i + 0.5) * (span / count);
      final double len = 24.0 + (i % 3) * 14.0;
      ctx.beginPath();
      ctx.moveTo(ix - 8, y);
      ctx.lineTo(ix, y + len);
      ctx.lineTo(ix + 8, y);
      ctx.closePath();
      ctx.fill();
      ctx.stroke();
    }
    ctx.restore();
  }

  static void _drawIgloo(
      CanvasRenderingContext2D ctx, double x, double y, double s) {
    ctx.save();
    ctx.translate(x, y);
    ctx.fillStyle = '#e8fbff'.toJS;
    ctx.strokeStyle = '#256aa8'.toJS;
    ctx.lineWidth = 3.4 * s;
    ctx.beginPath();
    ctx.arc(0, 0, 40 * s, pi, 2 * pi);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Shaded entrance tunnel arch (visual depth, no cramped <44px cutout trap)!
    ctx.fillStyle = '#0f294a'.toJS;
    ctx.beginPath();
    ctx.arc(14 * s, 0, 15 * s, pi, 2 * pi);
    ctx.closePath();
    ctx.fill();
    ctx.strokeStyle = '#1d4d80'.toJS;
    ctx.lineWidth = 2.2 * s;
    ctx.stroke();
    ctx.restore();
  }

  // =========================================================================
  // 5. CANDY KINGDOM (Godis- & Pannkaksland)
  // =========================================================================
  static void _generateCandy(
    CanvasRenderingContext2D ctx,
    CanvasRenderingContext2D bCtx,
    int w,
    int h,
    Random rng,
  ) {
    const int step = 20;
    final List<double> heights =
        _buildHeightfield(w, h * 0.65, 110.0, rng, step: step, edgeDrop: 90.0);

    // Multi-layer Neapolitan cake terrain (chocolate, vanilla cream, strawberry)!
    _drawCartoonGround(
      ctx,
      w,
      h,
      heights,
      step,
      rng,
      fillTop: '#9c5b3a',
      fillMid: '#784226',
      fillBottom: '#4a2614',
      outlineColor: '#29130a',
      turfTop: '#ff9ad2',
      turfBottom: '#f25ca2',
      turfOutline: '#8c1d54',
      pebbleColor: 'rgba(255, 224, 150, 0.25)',
      turfThickness: 34.0,
      layerBands: const ['#fff2c9', '#ff9ec9', '#8a4c2e'],
    );

    // Sprinkles & glossy cherries across the frosting!
    const List<String> sprinkleColors = [
      '#ffe44d',
      '#5cf2ff',
      '#7dff74',
      '#ffffff',
      '#ff6b4a',
    ];
    for (int i = 0; i < 110; i++) {
      final double sx = rng.nextDouble() * w;
      final double sy =
          _sampleHeight(heights, sx, step) + 4.0 + rng.nextDouble() * 20.0;
      ctx.save();
      ctx.translate(sx, sy);
      ctx.rotate(rng.nextDouble() * pi);
      ctx.fillStyle = sprinkleColors[i % sprinkleColors.length].toJS;
      ctx.beginPath();
      ctx.roundRect(-5.5, -2.4, 11, 4.8, 2.4.toJS);
      ctx.fill();
      ctx.restore();
    }

    // GIMMICK 1: Gingerbread Cottage with hollow archway + Giant Cupcake Tower!
    final double gHouseX = w * 0.25;
    _drawGingerbreadHouse(ctx, gHouseX, _sampleHeight(heights, gHouseX, step) + 6);

    final double cupX = w * 0.74;
    _drawGiantCupcake(ctx, cupX, _sampleHeight(heights, cupX, step) + 8);

    // GIMMICK 1B: Rich Candy Variations â€” Triple-Scoop Ice Cream Cone, Segmented Chocolate Bar
    // Ramp, Pastel French Macaron Stack, Giant Gummy Bears, Licorice Allsorts & Wrapped Bonbons!
    final double coneX = w * 0.11;
    _drawIceCreamConeTower(
        ctx, coneX, _sampleHeight(heights, coneX, step) + 10.0);

    final double chocoX = w * 0.40;
    _drawChocolateBarRamp(
        ctx, chocoX, _sampleHeight(heights, chocoX, step) + 10.0, -0.26);

    final double macaronX = w * 0.61;
    _drawMacaronStack(
        ctx, macaronX, _sampleHeight(heights, macaronX, step) + 8.0);

    final double licoriceX = w * 0.89;
    _drawLicoriceAllsortsStack(
        ctx, licoriceX, _sampleHeight(heights, licoriceX, step) + 8.0);

    // Swedish Lösgodis Variety: Dammsugare, Pastel Foam Cars, Hallon/Lakrits-båtar,
    // Two-Tone Sour Skulls, Polkagris, Lakritssnurra & Kanelbulle!
    _drawSwedishCandyPiece(ctx, w * 0.18, _sampleHeight(heights, w * 0.18, step) + 2.0, 0); // Dammsugare
    _drawSwedishCandyPiece(ctx, w * 0.50, _sampleHeight(heights, w * 0.50, step) + 2.0, 1); // Pastel Foam Cars
    _drawSwedishCandyPiece(ctx, w * 0.82, _sampleHeight(heights, w * 0.82, step) + 2.0, 2); // Two-Tone Sour Skull
    _drawSwedishCandyPiece(ctx, w * 0.30, _sampleHeight(heights, w * 0.30, step) + 2.0, 3); // Hallon/Lakrits-båtar
    _drawSwedishCandyPiece(ctx, w * 0.68, _sampleHeight(heights, w * 0.68, step) + 2.0, 4); // Lakritssnurra

    // GIMMICK 2: Arched Red-and-White Candy Cane Bridge spanning the center valley!
    _drawCandyCaneBridge(ctx, w * 0.50, h * 0.56, 260.0);

    // GIMMICK 3: GIANT FLOATING FROSTED DONUTS + TWISTED-WRAPPER HARD CANDY PLATFORMS!
    final List<List<double>> donuts = [
      [w * 0.16, h * 0.29, 80.0, 28.0],
      [w * 0.39, h * 0.21, 90.0, 32.0],
      [w * 0.62, h * 0.23, 88.0, 31.0],
      [w * 0.84, h * 0.29, 80.0, 27.0],
    ];
    const List<String> glazes = ['#ff6eb8', '#66ecff', '#ffe054', '#7dff74'];
    for (int i = 0; i < donuts.length; i++) {
      final double dx = donuts[i][0] + (rng.nextDouble() - 0.5) * 26;
      final double dy = donuts[i][1] + (rng.nextDouble() - 0.5) * 20;
      _drawFrostedDonut(ctx, dx, dy, donuts[i][2], donuts[i][3], glazes[i]);
    }

    // Floating twisted-wrapper hard candy bonbons in mid-air (>=48px above girders)!
    _drawWrappedBonbonCandy(
        ctx, w * 0.28, h * 0.29, '#ff62b0', '#fff0fa', 1.05, -0.08);
    _drawWrappedBonbonCandy(
        ctx, w * 0.50, h * 0.16, '#4be6ff', '#fff9d2', 1.10, 0.0);
    _drawWrappedBonbonCandy(
        ctx, w * 0.73, h * 0.29, '#b26bff', '#ffe866', 1.05, 0.08);

    // Mixed Swedish Lösgodis & Polkagris along the hills (randomized per seed)!
    for (int i = 0; i < 6; i++) {
      final double lx = w * (0.06 + i * 0.168 + rng.nextDouble() * 0.015);
      if ((lx - gHouseX).abs() < 80 ||
          (lx - cupX).abs() < 80 ||
          (lx - coneX).abs() < 55 ||
          (lx - chocoX).abs() < 65 ||
          (lx - macaronX).abs() < 60) {
        continue;
      }
      final double ly = _sampleHeight(heights, lx, step);
      final int kind = (i + rng.nextInt(5)) % 8;
      if (kind == 5) {
        _drawLollipop(ctx, lx, ly, i.isEven ? '#ff5488' : '#4be6ff', 1.05);
      } else if (kind == 6) {
        _drawGummyBear(ctx, lx, ly + 2.0, '#68f27c', '#1c9636', 0.95, 0.0);
      } else if (kind == 7) {
        _drawCandyCornCluster(ctx, lx, ly + 4.0);
      } else {
        _drawSwedishCandyPiece(ctx, lx, ly + 2.0, kind);
      }
    }

    // THEMATIC INDESTRUCTIBLE BEDROCK (7 CLEAR SECTIONS):
    // 1-4. Steel-riveted peppermint candy blocks along the hills!
    for (int i = 0; i < 4; i++) {
      final double bx = w * (0.14 + i * 0.24);
      final double by = min(h - 95.0, _sampleHeight(heights, bx, step) + 44.0);
      _drawBedrockBlock(
        bCtx,
        x: bx - 56,
        y: by,
        w: 112,
        h: 36,
        style: _BedrockStyle.peppermintSteel,
        diagonalStripes: true,
      );
    }
    // 5-6. Armored peppermint sky-girders connecting the floating donuts!
    _drawBedrockGirder(
      bCtx,
      x: w * 0.24,
      y: h * 0.39,
      w: 175,
      h: 28,
      style: _BedrockStyle.peppermintSteel,
    );
    _drawBedrockGirder(
      bCtx,
      x: w * 0.70,
      y: h * 0.39,
      w: 175,
      h: 28,
      style: _BedrockStyle.peppermintSteel,
    );
    // 7. Reinforced peppermint arch vault shielding the center valley!
    _drawBedrockArchVault(
      bCtx,
      cx: w * 0.50,
      y: h * 0.76,
      span: 180,
      thickness: 26,
      style: _BedrockStyle.peppermintSteel,
    );
    // Candy Easter Eggs: "DENTIST CLOSED" sign + Excalibur toothbrush + gift-box stacks!
    _drawCandySetpieces(ctx, heights, step, w, rng);
    _drawCrateStack(ctx, w * (0.18 + rng.nextDouble() * 0.04), _sampleHeight(heights, w * 0.20, step), rng, style: 'gift');
    _drawCrateStack(ctx, w * (0.81 + rng.nextDouble() * 0.04), _sampleHeight(heights, w * 0.82, step), rng, style: 'gift');
    _drawEasterEggSign(
      ctx,
      gHouseX + 68,
      _sampleHeight(heights, gHouseX + 68, step) + 2,
      'DENTIST CLOSED',
      tilt: -0.05,
      bg: '#fce7f3',
      border: '#831843',
      textColor: '#9d174d',
    );
    ctx.save();
    final double tbX = w * 0.86;
    final double tbY = _sampleHeight(heights, tbX, step);
    ctx.translate(tbX, tbY);
    ctx.rotate(0.18);
    ctx.fillStyle = '#facc15'.toJS;
    ctx.strokeStyle = '#713f12'.toJS;
    ctx.lineWidth = 1.8;
    ctx.fillRect(-3, -36, 6, 38);
    ctx.strokeRect(-3, -36, 6, 38);
    ctx.fillStyle = '#ffffff'.toJS;
    ctx.fillRect(3, -36, 9, 8);
    ctx.restore();
  }

  static void _drawGingerbreadHouse(
      CanvasRenderingContext2D ctx, double x, double y) {
    ctx.save();
    ctx.translate(x, y);
    ctx.fillStyle = '#c47438'.toJS;
    ctx.strokeStyle = '#4a230b'.toJS;
    ctx.lineWidth = 4.0;
    ctx.fillRect(-66, -110, 132, 112);
    ctx.strokeRect(-66, -110, 132, 112);

    // Frosted white icing roof with colorful gumdrops!
    ctx.fillStyle = '#fff5fa'.toJS;
    ctx.strokeStyle = '#8c1d54'.toJS;
    ctx.lineWidth = 4.0;
    ctx.beginPath();
    ctx.moveTo(-82, -106);
    ctx.lineTo(0, -176);
    ctx.lineTo(82, -106);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    const List<String> drops = ['#ff4d79', '#ffe047', '#5ce6ff', '#78f266'];
    for (int i = 0; i < 4; i++) {
      ctx.fillStyle = drops[i].toJS;
      ctx.beginPath();
      ctx.arc(-45 + i * 30, -116 - (i == 1 || i == 2 ? 22 : 0), 9, pi, 2 * pi);
      ctx.fill();
    }

    // Hollow cookie doorway!
    ctx.globalCompositeOperation = 'destination-out';
    ctx.beginPath();
    ctx.arc(0, -34, 24, pi, 2 * pi);
    ctx.lineTo(24, 2);
    ctx.lineTo(-24, 2);
    ctx.closePath();
    ctx.fill();
    ctx.restore();
  }

  static void _drawGiantCupcake(
      CanvasRenderingContext2D ctx, double x, double y) {
    ctx.save();
    ctx.translate(x, y);
    // Striped pastel cupcake paper wrapper!
    ctx.fillStyle = '#5ee0ff'.toJS;
    ctx.strokeStyle = '#195478'.toJS;
    ctx.lineWidth = 3.8;
    ctx.beginPath();
    ctx.moveTo(-58, -74);
    ctx.lineTo(58, -74);
    ctx.lineTo(42, 6);
    ctx.lineTo(-42, 6);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Swirled pink frosting crown!
    ctx.fillStyle = '#ff85c4'.toJS;
    ctx.strokeStyle = '#8c1d54'.toJS;
    ctx.beginPath();
    ctx.arc(-28, -82, 34, 0, 2 * pi);
    ctx.arc(28, -82, 34, 0, 2 * pi);
    ctx.arc(0, -112, 38, 0, 2 * pi);
    ctx.fill();
    ctx.stroke();

    // Glossy red cherry on top!
    ctx.fillStyle = '#ff2e4c'.toJS;
    ctx.strokeStyle = '#5c0c18'.toJS;
    ctx.lineWidth = 3.0;
    ctx.beginPath();
    ctx.arc(0, -156, 16, 0, 2 * pi);
    ctx.fill();
    ctx.stroke();
    ctx.restore();
  }

  static void _drawCandyCaneBridge(
      CanvasRenderingContext2D ctx, double cx, double y, double span) {
    ctx.save();
    ctx.strokeStyle = '#6e1634'.toJS;
    ctx.lineWidth = 22.0;
    ctx.lineCap = 'round';
    ctx.beginPath();
    ctx.moveTo(cx - span * 0.5, y + 20);
    ctx.quadraticCurveTo(cx, y - 34, cx + span * 0.5, y + 20);
    ctx.stroke();

    ctx.strokeStyle = '#ffffff'.toJS;
    ctx.lineWidth = 15.0;
    ctx.stroke();

    ctx.strokeStyle = '#ff4466'.toJS;
    ctx.lineWidth = 15.0;
    ctx.setLineDash([14.toJS, 14.toJS].toJS);
    ctx.stroke();
    ctx.restore();
  }

  static void _drawFrostedDonut(
    CanvasRenderingContext2D ctx,
    double cx,
    double cy,
    double outerR,
    double innerR,
    String glazeColor,
  ) {
    ctx.save();
    ctx.fillStyle = '#e8a85c'.toJS;
    ctx.strokeStyle = '#5c3114'.toJS;
    ctx.lineWidth = 4.0;
    ctx.beginPath();
    ctx.arc(cx, cy, outerR, 0, 2 * pi);
    ctx.fill();
    ctx.stroke();

    ctx.fillStyle = glazeColor.toJS;
    ctx.beginPath();
    ctx.arc(cx, cy - 3, outerR * 0.86, 0, 2 * pi);
    ctx.fill();

    for (int i = 0; i < 16; i++) {
      final double a = (i / 16.0) * 2 * pi;
      final double r = innerR + (outerR - innerR) * (0.35 + (i % 3) * 0.16);
      ctx.save();
      ctx.translate(cx + cos(a) * r, cy + sin(a) * r);
      ctx.rotate(a + 0.6);
      ctx.fillStyle = (i.isEven ? '#ffffff' : '#ffe854').toJS;
      ctx.fillRect(-5, -2, 10, 4);
      ctx.restore();
    }

    ctx.globalCompositeOperation = 'destination-out';
    ctx.beginPath();
    ctx.arc(cx, cy, innerR, 0, 2 * pi);
    ctx.fill();

    ctx.globalCompositeOperation = 'source-over';
    ctx.strokeStyle = '#5c3114'.toJS;
    ctx.lineWidth = 3.5;
    ctx.beginPath();
    ctx.arc(cx, cy, innerR, 0, 2 * pi);
    ctx.stroke();
    ctx.restore();
  }

  static void _drawLollipop(CanvasRenderingContext2D ctx, double x, double y,
      String color, double s) {
    ctx.save();
    ctx.translate(x, y);
    ctx.strokeStyle = '#ffffff'.toJS;
    ctx.lineWidth = 6.5 * s;
    ctx.beginPath();
    ctx.moveTo(0, 6);
    ctx.lineTo(0, -56 * s);
    ctx.stroke();

    ctx.fillStyle = color.toJS;
    ctx.strokeStyle = '#47152e'.toJS;
    ctx.lineWidth = 3.2 * s;
    ctx.beginPath();
    ctx.arc(0, -68 * s, 22 * s, 0, 2 * pi);
    ctx.fill();
    ctx.stroke();

    ctx.strokeStyle = '#ffffff'.toJS;
    ctx.lineWidth = 3.2 * s;
    ctx.beginPath();
    ctx.arc(0, -68 * s, 12 * s, 0, 1.5 * pi);
    ctx.stroke();
    ctx.restore();
  }

  /// Draws a glossy translucent-style giant cartoon Gummy Bear!
  static void _drawGummyBear(
    CanvasRenderingContext2D ctx,
    double x,
    double groundY,
    String lightColor,
    String darkColor,
    double s,
    double tilt,
  ) {
    ctx.save();
    ctx.translate(x, groundY);
    ctx.rotate(tilt);
    ctx.scale(s, s);

    final CanvasGradient g = ctx.createLinearGradient(-22, -78, 22, 0);
    g.addColorStop(0.0, lightColor);
    g.addColorStop(1.0, darkColor);
    ctx.fillStyle = g;
    ctx.strokeStyle = '#380e24'.toJS;
    ctx.lineWidth = 3.4;

    // Chubby ears.
    for (final double ex in const [-15.0, 15.0]) {
      ctx.beginPath();
      ctx.arc(ex, -72, 9.0, 0, 2 * pi);
      ctx.fill();
      ctx.stroke();
    }
    // Plump gummy torso & feet.
    ctx.beginPath();
    ctx.roundRect(-24, -48, 48, 46, 18.0.toJS);
    ctx.fill();
    ctx.stroke();
    for (final double fx in const [-16.0, 16.0]) {
      ctx.beginPath();
      ctx.arc(fx, -8, 10.5, 0, 2 * pi);
      ctx.fill();
      ctx.stroke();
      ctx.beginPath();
      ctx.arc(fx * 1.25, -34, 8.5, 0, 2 * pi);
      ctx.fill();
      ctx.stroke();
    }
    // Round gummy head!
    ctx.beginPath();
    ctx.arc(0, -58, 20.0, 0, 2 * pi);
    ctx.fill();
    ctx.stroke();

    // Jelly gloss highlights & cute face!
    ctx.fillStyle = 'rgba(255, 255, 255, 0.45)'.toJS;
    ctx.beginPath();
    ctx.ellipse(-7, -65, 5.5, 3.5, -0.4, 0, 2 * pi);
    ctx.ellipse(-8, -28, 5.0, 10.0, -0.15, 0, 2 * pi);
    ctx.fill();

    ctx.fillStyle = '#380e24'.toJS;
    ctx.beginPath();
    ctx.arc(-7, -58, 2.5, 0, 2 * pi);
    ctx.arc(7, -58, 2.5, 0, 2 * pi);
    ctx.arc(0, -52, 3.2, 0, 2 * pi);
    ctx.fill();
    ctx.restore();
  }

  /// Draws a giant twisted-wrapper hard candy bonbon platform!
  static void _drawWrappedBonbonCandy(
    CanvasRenderingContext2D ctx,
    double cx,
    double cy,
    String mainColor,
    String stripeColor,
    double s,
    double angle,
  ) {
    ctx.save();
    ctx.translate(cx, cy);
    ctx.rotate(angle);
    ctx.scale(s, s);
    ctx.strokeStyle = '#47152e'.toJS;
    ctx.lineWidth = 3.4;

    // Left & right crinkled fan wrapper tails!
    ctx.fillStyle = mainColor.toJS;
    for (final double side in const [-1.0, 1.0]) {
      ctx.beginPath();
      ctx.moveTo(side * 34, 0);
      ctx.lineTo(side * 66, -20);
      ctx.lineTo(side * 60, -6);
      ctx.lineTo(side * 68, 0);
      ctx.lineTo(side * 60, 6);
      ctx.lineTo(side * 66, 20);
      ctx.closePath();
      ctx.fill();
      ctx.stroke();
    }

    // Plump oval hard-candy body with diagonal sugar stripes!
    ctx.beginPath();
    ctx.ellipse(0, 0, 38, 24, 0, 0, 2 * pi);
    ctx.fill();
    ctx.save();
    ctx.clip();
    ctx.fillStyle = stripeColor.toJS;
    for (double sx = -42; sx <= 36; sx += 18) {
      ctx.beginPath();
      ctx.moveTo(sx, -28);
      ctx.lineTo(sx + 9, -28);
      ctx.lineTo(sx - 5, 28);
      ctx.lineTo(sx - 14, 28);
      ctx.closePath();
      ctx.fill();
    }
    ctx.fillStyle = 'rgba(255, 255, 255, 0.42)'.toJS;
    ctx.beginPath();
    ctx.ellipse(-8, -10, 18, 5, -0.15, 0, 2 * pi);
    ctx.fill();
    ctx.restore();

    ctx.beginPath();
    ctx.ellipse(0, 0, 38, 24, 0, 0, 2 * pi);
    ctx.stroke();
    ctx.restore();
  }

  /// Draws a tall crispy waffle-cone triple-scoop ice cream tower!
  static void _drawIceCreamConeTower(
      CanvasRenderingContext2D ctx, double x, double groundY) {
    ctx.save();
    ctx.translate(x, groundY);
    ctx.strokeStyle = '#4a230b'.toJS;
    ctx.lineWidth = 3.6;

    // Golden waffle cone base!
    ctx.fillStyle = '#e09b48'.toJS;
    ctx.beginPath();
    ctx.moveTo(-36, -86);
    ctx.lineTo(36, -86);
    ctx.lineTo(14, 6);
    ctx.lineTo(-14, 6);
    ctx.closePath();
    ctx.fill();
    ctx.save();
    ctx.clip();
    ctx.strokeStyle = 'rgba(110, 52, 14, 0.45)'.toJS;
    ctx.lineWidth = 2.0;
    for (double d = -90; d <= 50; d += 16) {
      ctx.beginPath();
      ctx.moveTo(-40, d);
      ctx.lineTo(40, d + 48);
      ctx.moveTo(40, d);
      ctx.lineTo(-40, d + 48);
      ctx.stroke();
    }
    ctx.restore();
    ctx.strokeStyle = '#4a230b'.toJS;
    ctx.lineWidth = 3.6;
    ctx.stroke();

    // Rolled wafer stick jutting out the top!
    ctx.save();
    ctx.translate(18, -168);
    ctx.rotate(0.35);
    ctx.fillStyle = '#f2be72'.toJS;
    ctx.fillRect(-6, -34, 12, 44);
    ctx.strokeRect(-6, -34, 12, 44);
    ctx.restore();

    // 3 stacked scoops: Mint-chip, Mango-gold, Strawberry!
    const List<List<dynamic>> scoops = [
      [0.0, -98.0, 36.0, '#72f2b8'],
      [-6.0, -134.0, 31.0, '#ffd84d'],
      [4.0, -166.0, 26.0, '#ff78b4'],
    ];
    for (final List<dynamic> sc in scoops) {
      ctx.fillStyle = (sc[3] as String).toJS;
      ctx.beginPath();
      ctx.arc(sc[0] as double, sc[1] as double, sc[2] as double, 0, 2 * pi);
      ctx.fill();
      ctx.stroke();
    }
    // Chocolate chips on mint scoop!
    ctx.fillStyle = '#4a230b'.toJS;
    for (final List<double> ch in const [
      [-14.0, -100.0],
      [8.0, -94.0],
      [16.0, -106.0],
    ]) {
      ctx.beginPath();
      ctx.arc(ch[0], ch[1], 3.2, 0, 2 * pi);
      ctx.fill();
    }
    ctx.restore();
  }

  /// Draws a giant segmented milk-chocolate bar angled as a climbable ramp!
  static void _drawChocolateBarRamp(
      CanvasRenderingContext2D ctx, double x, double groundY, double tilt) {
    ctx.save();
    ctx.translate(x, groundY);
    ctx.rotate(tilt);

    // Molded cocoa slab.
    ctx.fillStyle = '#6e3619'.toJS;
    ctx.strokeStyle = '#2b1105'.toJS;
    ctx.lineWidth = 3.8;
    ctx.beginPath();
    ctx.roundRect(-64, -92, 128, 86, 6.0.toJS);
    ctx.fill();
    ctx.stroke();

    // 2x4 beveled chocolate pips!
    for (int r = 0; r < 2; r++) {
      for (int c = 0; c < 4; c++) {
        final double px = -56.0 + c * 28.5;
        final double py = -84.0 + r * 36.0;
        ctx.fillStyle = '#874522'.toJS;
        ctx.fillRect(px, py, 24, 30);
        ctx.strokeRect(px, py, 24, 30);
        ctx.fillStyle = 'rgba(255, 210, 175, 0.25)'.toJS;
        ctx.fillRect(px + 3, py + 3, 18, 5);
      }
    }

    // Torn golden foil & pink paper wrapper around the lower half!
    ctx.fillStyle = '#ffd845'.toJS;
    ctx.beginPath();
    ctx.moveTo(-68, -36);
    ctx.lineTo(-32, -48);
    ctx.lineTo(4, -34);
    ctx.lineTo(38, -46);
    ctx.lineTo(68, -32);
    ctx.lineTo(68, 4);
    ctx.lineTo(-68, 4);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    ctx.fillStyle = '#ff5c9e'.toJS;
    ctx.fillRect(-68, -20, 136, 24);
    ctx.strokeRect(-68, -20, 136, 24);
    ctx.restore();
  }

  /// Draws a stack of 3 pastel French Macaron cookies!
  static void _drawMacaronStack(
      CanvasRenderingContext2D ctx, double x, double groundY) {
    ctx.save();
    ctx.translate(x, groundY);
    const List<List<dynamic>> macs = [
      [0.0, -18.0, 50.0, '#b98aff', '#fff5fa'],
      [6.0, -54.0, 44.0, '#6ef2b8', '#fff8cc'],
      [-4.0, -86.0, 38.0, '#ff9c6e', '#ffffff'],
    ];
    ctx.strokeStyle = '#471b33'.toJS;
    ctx.lineWidth = 3.2;
    for (final List<dynamic> m in macs) {
      final double mx = m[0] as double;
      final double my = m[1] as double;
      final double hw = m[2] as double;
      final String shell = m[3] as String;
      final String cream = m[4] as String;

      // Bottom shell.
      ctx.fillStyle = shell.toJS;
      ctx.beginPath();
      ctx.roundRect(mx - hw, my + 4, hw * 2, 13, 6.5.toJS);
      ctx.fill();
      ctx.stroke();
      // Cream filling.
      ctx.fillStyle = cream.toJS;
      ctx.beginPath();
      ctx.roundRect(mx - hw * 0.94, my - 3, hw * 1.88, 9, 4.5.toJS);
      ctx.fill();
      ctx.stroke();
      // Domed top shell.
      ctx.fillStyle = shell.toJS;
      ctx.beginPath();
      ctx.roundRect(mx - hw, my - 16, hw * 2, 15, 7.5.toJS);
      ctx.fill();
      ctx.stroke();
    }
    ctx.restore();
  }

  /// Draws a colorful stack of classic layered Licorice Allsorts cubes!
  static void _drawLicoriceAllsortsStack(
      CanvasRenderingContext2D ctx, double x, double groundY) {
    ctx.save();
    ctx.translate(x, groundY);
    ctx.strokeStyle = '#1c1218'.toJS;
    ctx.lineWidth = 3.2;
    const List<List<dynamic>> blocks = [
      [-4.0, -44.0, 68.0, 46.0, '#ff74b8', '#262026', '#ffe44d'],
      [6.0, -84.0, 54.0, 40.0, '#5ce6ff', '#262026', '#ffffff'],
    ];
    for (final List<dynamic> b in blocks) {
      final double bx = (b[0] as double) - (b[2] as double) * 0.5;
      final double by = b[1] as double;
      final double bw = b[2] as double;
      final double bh = b[3] as double;
      final double lh = bh / 3.0;
      final List<String> layers = [
        b[4] as String,
        b[5] as String,
        b[6] as String,
      ];
      for (int l = 0; l < 3; l++) {
        ctx.fillStyle = layers[l].toJS;
        ctx.fillRect(bx, by + l * lh, bw, lh + 1);
      }
      ctx.strokeRect(bx, by, bw, bh);
    }
    ctx.restore();
  }

  /// Draws a trio of tri-color Candy Corn wedges!
  static void _drawCandyCornCluster(
      CanvasRenderingContext2D ctx, double x, double groundY) {
    ctx.save();
    ctx.translate(x, groundY);
    for (final List<double> c in const [
      [-18.0, 0.78, -0.18],
      [18.0, 0.82, 0.18],
      [0.0, 1.05, 0.0],
    ]) {
      ctx.save();
      ctx.translate(c[0], 0);
      ctx.rotate(c[2]);
      ctx.scale(c[1], c[1]);
      ctx.beginPath();
      ctx.moveTo(-18, 2);
      ctx.lineTo(-4, -46);
      ctx.quadraticCurveTo(0, -54, 4, -46);
      ctx.lineTo(18, 2);
      ctx.closePath();
      ctx.save();
      ctx.clip();
      ctx.fillStyle = '#ffe038'.toJS;
      ctx.fillRect(-22, -14, 44, 18);
      ctx.fillStyle = '#ff841f'.toJS;
      ctx.fillRect(-22, -34, 44, 20);
      ctx.fillStyle = '#ffffff'.toJS;
      ctx.fillRect(-22, -56, 44, 22);
      ctx.restore();
      ctx.strokeStyle = '#4a1f08'.toJS;
      ctx.lineWidth = 3.0;
      ctx.stroke();
      ctx.restore();
    }
    ctx.restore();
  }

  // =========================================================================
  // 6. LUNAR BASE (Open Saturn V Crater + 4 Diggable Corners + Mineshaft!)
  // =========================================================================
  /// Draws iconic Swedish lösgodis pieces (Dammsugare, Foam Cars, Sour Skull,
  /// Hallon/Lakrits-båtar, Lakritssnurra, Polkagris, Kanelbulle).
  static void _drawSwedishCandyPiece(
    CanvasRenderingContext2D ctx,
    double x,
    double groundY,
    int kind,
  ) {
    ctx.save();
    ctx.translate(x, groundY);
    switch (kind % 5) {
      case 0:
        // Dammsugare (Punschrulle): shaded green marzipan roll + dark chocolate ends + sugar highlight!
        final CanvasGradient marzipan = ctx.createLinearGradient(0, -26, 0, 0);
        marzipan.addColorStop(0.0, '#86efac');
        marzipan.addColorStop(0.55, '#4ade80');
        marzipan.addColorStop(1.0, '#16a34a');
        ctx.fillStyle = marzipan;
        ctx.strokeStyle = '#14532d'.toJS;
        ctx.lineWidth = 2.6;
        ctx.beginPath();
        ctx.roundRect(-28, -26, 56, 26, 10.0.toJS);
        ctx.fill();
        ctx.stroke();
        ctx.fillStyle = '#3b1c0a'.toJS;
        ctx.fillRect(-28, -26, 12, 26);
        ctx.fillRect(16, -26, 12, 26);
        ctx.strokeRect(-28, -26, 56, 26);
        // Glossy sugar highlight & chocolate drizzle.
        ctx.strokeStyle = 'rgba(255, 255, 255, 0.55)'.toJS;
        ctx.lineWidth = 2.0;
        ctx.beginPath();
        ctx.moveTo(-12, -21);
        ctx.lineTo(12, -21);
        ctx.stroke();
        break;
      case 1:
        // Pastel Swedish Marshmallow Cars (pink, mint, white) with wheel arches & windows!
        final List<(double, String)> cars = [
          (-18.0, '#f9a8d4'),
          (18.0, '#86efac'),
          (0.0, '#f8fafc'),
        ];
        for (int i = 0; i < cars.length; i++) {
          final double cx = cars[i].$1;
          final double cy = i == 2 ? -22.0 : -8.0;
          ctx.fillStyle = cars[i].$2.toJS;
          ctx.strokeStyle = '#64748b'.toJS;
          ctx.lineWidth = 2.0;
          ctx.beginPath();
          ctx.roundRect(cx - 16, cy - 10, 32, 14, 6.0.toJS);
          ctx.fill();
          ctx.stroke();
          ctx.beginPath();
          ctx.arc(cx - 2, cy - 10, 8, pi, 0);
          ctx.fill();
          ctx.stroke();
          ctx.fillStyle = 'rgba(255, 255, 255, 0.55)'.toJS;
          ctx.beginPath();
          ctx.arc(cx - 8, cy + 3, 4.0, 0, pi * 2.0);
          ctx.arc(cx + 8, cy + 3, 4.0, 0, pi * 2.0);
          ctx.fill();
        }
        break;
      case 2:
        // Two-Tone Sour Candy Skull (pink & black) with hollow teeth & sugar crystals!
        ctx.fillStyle = '#ec4899'.toJS;
        ctx.strokeStyle = '#18181b'.toJS;
        ctx.lineWidth = 2.6;
        ctx.beginPath();
        ctx.arc(0, -24, 20, 0, pi * 2.0);
        ctx.fill();
        ctx.fillStyle = '#18181b'.toJS;
        ctx.beginPath();
        ctx.arc(0, -24, 20, -pi * 0.5, pi * 0.5);
        ctx.fill();
        ctx.beginPath();
        ctx.arc(0, -24, 20, 0, pi * 2.0);
        ctx.stroke();
        ctx.fillStyle = '#fef08a'.toJS;
        ctx.beginPath();
        ctx.arc(-7, -26, 4.2, 0, pi * 2.0);
        ctx.arc(7, -26, 4.2, 0, pi * 2.0);
        ctx.fill();
        ctx.fillRect(-5, -15, 2.5, 4);
        ctx.fillRect(-1, -15, 2.5, 4);
        ctx.fillRect(3, -15, 2.5, 4);
        break;
      case 3:
        // Hallonbåt & Lakritsbåt with boat hull shading & sugar sparkles!
        for (final (double bx, String col) in [(-16.0, '#ef4444'), (16.0, '#18181b')]) {
          ctx.fillStyle = col.toJS;
          ctx.strokeStyle = '#450a0a'.toJS;
          ctx.lineWidth = 2.2;
          ctx.beginPath();
          ctx.moveTo(bx - 18, -14);
          ctx.lineTo(bx + 18, -14);
          ctx.lineTo(bx + 11, 0);
          ctx.lineTo(bx - 11, 0);
          ctx.closePath();
          ctx.fill();
          ctx.stroke();
          ctx.fillStyle = 'rgba(255, 255, 255, 0.35)'.toJS;
          ctx.fillRect(bx - 12, -11, 24, 3);
        }
        break;
      default:
        // Lakritssnurra (coiled black licorice wheel with multi-turn spiral)!
        ctx.fillStyle = '#18181b'.toJS;
        ctx.strokeStyle = '#09090b'.toJS;
        ctx.lineWidth = 2.6;
        ctx.beginPath();
        ctx.arc(0, -20, 20, 0, pi * 2.0);
        ctx.fill();
        ctx.stroke();
        ctx.strokeStyle = '#52525b'.toJS;
        ctx.lineWidth = 2.0;
        for (final double r in const [14.0, 8.0]) {
          ctx.beginPath();
          ctx.arc(0, -20, r, 0, pi * 1.7);
          ctx.stroke();
        }
        break;
    }
    ctx.restore();
  }

  static void _generateLunar(
    CanvasRenderingContext2D ctx,
    CanvasRenderingContext2D bCtx,
    int w,
    int h,
    Random rng,
  ) {
    const int step = 24;
    final int count = (w / step).ceil() + 1;
    // Open central launch crater (y ~ 0.72*h) flanked by raised diggable
    // bottom-left & bottom-right plateaus (y ~ 0.50*h).
    final List<double> heights = List<double>.generate(count, (int i) {
      final double x = min(w.toDouble(), i * step.toDouble());
      final double t = x / w;
      double base;
      if (t < 0.24) {
        base = h * 0.50;
      } else if (t < 0.34) {
        final double u = (t - 0.24) / 0.10;
        final double s = u * u * (3.0 - 2.0 * u);
        base = h * (0.50 + 0.22 * s);
      } else if (t <= 0.66) {
        base = h * 0.72;
      } else if (t <= 0.76) {
        final double u = (t - 0.66) / 0.10;
        final double s = u * u * (3.0 - 2.0 * u);
        base = h * (0.72 - 0.22 * s);
      } else {
        base = h * 0.50;
      }
      // Keep the central Saturn V launchpad flat, gentle organic craters elsewhere.
      final double padFade = ((t - 0.50).abs() / 0.08).clamp(0.0, 1.0);
      final double wave =
          (sin(t * pi * 5.0 + 0.6) * 14.0 + (rng.nextDouble() - 0.5) * 16.0) *
              padFade;
      return (base + wave).clamp(h * 0.42, h * 0.80);
    });

    _drawCartoonGround(
      ctx,
      w,
      h,
      heights,
      step,
      rng,
      fillTop: '#d8d6c2',
      fillMid: '#aba998',
      fillBottom: '#78766a',
      outlineColor: '#36363d',
      turfTop: '#f2efd8',
      turfBottom: '#c9c6b0',
      turfOutline: '#4f4e52',
      pebbleColor: 'rgba(84, 82, 76, 0.34)',
      turfThickness: 22.0,
    );

    // Top-left & top-right diggable lunar rock overhangs (players jump on the
    // giant spinning moonrocks to reach and dig into the top corners!).
    _drawLunarCornerOverhang(ctx, w, h, leftSide: true);
    _drawLunarCornerOverhang(ctx, w, h, leftSide: false);

    // Classic cheese-moon craters across both bottom terrain and top corners!
    ctx.save();
    ctx.globalCompositeOperation = 'source-atop';
    for (int i = 0; i < 36; i++) {
      final double cx = rng.nextDouble() * w;
      final bool inTopCorner =
          (cx < w * 0.25 || cx > w * 0.75) && rng.nextDouble() < 0.35;
      final double cy = inTopCorner
          ? rng.nextDouble() * (h * 0.25)
          : _sampleHeight(heights, cx, step) +
              30.0 +
              rng.nextDouble() *
                  max(20.0, h - _sampleHeight(heights, cx, step) - 56.0);
      final double r = 12.0 + rng.nextDouble() * 26.0;
      ctx.fillStyle = 'rgba(92, 90, 84, 0.45)'.toJS;
      ctx.beginPath();
      ctx.arc(cx, cy, r, 0, 2 * pi);
      ctx.fill();
      ctx.strokeStyle = 'rgba(255, 252, 232, 0.48)'.toJS;
      ctx.lineWidth = 2.4;
      ctx.beginPath();
      ctx.arc(cx, cy, r * 0.88, 0.1 * pi, 0.9 * pi);
      ctx.stroke();
    }
    ctx.restore();

    // Clean, smooth mineshaft on the left plateau leading down to an
    // underground chamber housing the Buried UFO + realistic Alien!
    final double shaftX = w * 0.17;
    final double shaftSurfaceTop = min(
      _sampleHeight(heights, shaftX - 54.0, step),
      min(
        _sampleHeight(heights, shaftX, step),
        _sampleHeight(heights, shaftX + 54.0, step),
      ),
    );
    final double shaftTopY = shaftSurfaceTop - 24.0;
    final double mineFloorY = h * 0.84;
    final double mineTopY = h * 0.70;
    final double chamberLeft = w * 0.12;
    final double chamberRight = w * 0.33;

    ctx.save();
    ctx.globalCompositeOperation = 'destination-out';
    ctx.fillStyle = '#000000'.toJS;
    // Smooth vertical mineshaft entrance.
    ctx.beginPath();
    ctx.roundRect(
        shaftX - 54.0, shaftTopY, 108.0, mineFloorY - shaftTopY, 20.0.toJS);
    ctx.fill();
    // Clean horizontal mine chamber at the bottom of the shaft.
    ctx.beginPath();
    ctx.roundRect(chamberLeft, mineTopY, chamberRight - chamberLeft,
        mineFloorY - mineTopY, 34.0.toJS);
    ctx.fill();
    // Right-side sealed Lunar Lander & Monolith vaults (diggable!).
    final double landerVaultX = w * 0.78;
    final double landerVaultY = h * 0.77;
    ctx.beginPath();
    ctx.roundRect(
        landerVaultX - 74.0, landerVaultY - 40.0, 148.0, 80.0, 28.0.toJS);
    ctx.fill();
    final double monolithVaultX = w * 0.91;
    final double monolithVaultY = h * 0.75;
    ctx.beginPath();
    ctx.roundRect(
        monolithVaultX - 42.0, monolithVaultY - 44.0, 84.0, 88.0, 20.0.toJS);
    ctx.fill();
    ctx.restore();

    // Mine support timbering & hanging amber/cyan lamps in the alien mineshaft!
    ctx.save();
    for (double lx = chamberLeft + 46.0; lx < chamberRight - 40.0; lx += 130.0) {
      ctx.fillStyle = '#52525b'.toJS;
      ctx.fillRect(lx - 14.0, mineTopY - 2.0, 28.0, 6.0);
      ctx.strokeStyle = '#1e293b'.toJS;
      ctx.lineWidth = 2.0;
      ctx.beginPath();
      ctx.moveTo(lx, mineTopY + 4.0);
      ctx.lineTo(lx, mineTopY + 14.0);
      ctx.stroke();
      ctx.fillStyle = '#38bdf8'.toJS;
      ctx.beginPath();
      ctx.arc(lx, mineTopY + 16.0, 4.5, 0, pi * 2.0);
      ctx.fill();
    }
    ctx.restore();

    // Space Easter Eggs: Buried UFO inside the mineshaft,
    // plus sealed Moon Lander & Monolith in the right-hand vaults!
    _drawBuriedUfo(ctx, w * 0.22, mineFloorY - 20.0);
    _drawLunarLander(ctx, landerVaultX, landerVaultY + 36.0);
    _drawSpaceMonolith(ctx, monolithVaultX, monolithVaultY + 38.0);
    _drawMoonOreCrystals(ctx, chamberLeft + 26.0, mineFloorY, '#38bdf8');
    _drawMoonOreCrystals(ctx, w * 0.24, mineFloorY, '#34d399');

    // GIMMICK 1: Towering Apollo Saturn V Rocket in the wide open center!
    final double rocketX = w * 0.50;
    final double rocketY = _sampleHeight(heights, rocketX, step) + 4.0;
    _drawSaturnVRocket(ctx, rocketX, rocketY, 1.0);
    _drawLunarRocket(
        ctx, w * 0.065, _sampleHeight(heights, w * 0.065, step) + 4.0);
    _drawLunarCheeseEasterEgg(
        ctx, w * 0.94, _sampleHeight(heights, w * 0.94, step) + 2.0);

    // GIMMICK 2: Glass-Domed Lunar Colony Habitats + Moon Rover + Radar + Flag!
    final double dome1X = w * 0.37;
    _drawLunarDome(ctx, dome1X, _sampleHeight(heights, dome1X, step) + 6);
    final double dome2X = w * 0.80;
    _drawLunarDome(ctx, dome2X, _sampleHeight(heights, dome2X, step) + 6);

    final double roverX = w * 0.62;
    _drawMoonRover(ctx, roverX, _sampleHeight(heights, roverX, step) + 2);
    // Lunar Easter Eggs: "NO PARKING" ticket + "HOLE IN 1" flag + Swiss cheese + surface craters!
    _drawLunarSetpieces(ctx, heights, step, w, rng);
    for (int i = 0; i < 3; i++) {
      final double cx = w * (0.44 + i * 0.16 + (rng.nextDouble() - 0.5) * 0.04);
      _carveTerrainCrater(ctx, cx, _sampleHeight(heights, cx, step), 38.0 + rng.nextDouble() * 20.0, 22.0);
    }
    _drawCrateStack(ctx, w * (0.55 + rng.nextDouble() * 0.03), _sampleHeight(heights, w * 0.56, step), rng, style: 'stone');
    _drawEasterEggSign(
      ctx,
      roverX + 34,
      _sampleHeight(heights, roverX + 34, step) + 2,
      'NO PARKING',
      tilt: 0.08,
      bg: '#fef08a',
      border: '#713f12',
      textColor: '#854d0e',
    );
    _drawEasterEggSign(
      ctx,
      w * 0.85,
      _sampleHeight(heights, w * 0.85, step) + 2,
      'HOLE IN 1',
      tilt: -0.04,
      bg: '#dcfce7',
      border: '#14532d',
      textColor: '#166534',
    );
    ctx.save();
    ctx.globalCompositeOperation = 'source-atop';
    ctx.fillStyle = '#facc15'.toJS;
    ctx.beginPath();
    ctx.moveTo(w * 0.58, h * 0.83);
    ctx.lineTo(w * 0.58 + 26, h * 0.83 - 10);
    ctx.lineTo(w * 0.58 + 26, h * 0.83 + 6);
    ctx.closePath();
    ctx.fill();
    ctx.restore();

    _drawSatelliteDish(
        ctx, w * 0.115, _sampleHeight(heights, w * 0.115, step) + 2);
    _drawSatelliteDish(
        ctx, w * 0.70, _sampleHeight(heights, w * 0.70, step) + 2);
    _drawLunarFlag(ctx, w * 0.91, _sampleHeight(heights, w * 0.91, step) + 2);

    // THEMATIC INDESTRUCTIBLE BEDROCK:
    _drawBedrockBlock(
      bCtx,
      x: rocketX - 74,
      y: rocketY + 4,
      w: 148,
      h: 30,
      style: _BedrockStyle.titaniumHazard,
      diagonalStripes: true,
    );
    _drawBedrockBlock(
      bCtx,
      x: dome1X - 58,
      y: _sampleHeight(heights, dome1X, step) + 8,
      w: 116,
      h: 26,
      style: _BedrockStyle.titaniumHazard,
      diagonalStripes: true,
    );
    _drawBedrockBlock(
      bCtx,
      x: dome2X - 58,
      y: _sampleHeight(heights, dome2X, step) + 8,
      w: 116,
      h: 26,
      style: _BedrockStyle.titaniumHazard,
      diagonalStripes: true,
    );
    _drawBedrockBlock(
      bCtx,
      x: w * 0.035,
      y: _sampleHeight(heights, w * 0.065, step) + 18,
      w: 96,
      h: 24,
      style: _BedrockStyle.titaniumHazard,
      diagonalStripes: true,
    );
  }

  /// Smooth diggable lunar rock overhang in the top-left or top-right corner.
  static void _drawLunarCornerOverhang(
    CanvasRenderingContext2D ctx,
    int w,
    int h, {
    required bool leftSide,
  }) {
    ctx.save();
    final double edgeX = leftSide ? 0.0 : w.toDouble();
    final double dir = leftSide ? 1.0 : -1.0;
    final double spanX = w * 0.24;
    final double dropY = h * 0.30;

    final CanvasGradient grad = ctx.createLinearGradient(0, 0, 0, dropY);
    grad.addColorStop(0.0, '#78766a');
    grad.addColorStop(0.55, '#aba998');
    grad.addColorStop(1.0, '#d8d6c2');

    ctx.fillStyle = grad;
    ctx.strokeStyle = '#36363d'.toJS;
    ctx.lineWidth = 4.0;
    ctx.beginPath();
    ctx.moveTo(edgeX, 0.0);
    ctx.lineTo(edgeX + dir * spanX, 0.0);
    ctx.quadraticCurveTo(
      edgeX + dir * (spanX * 0.88),
      dropY * 0.55,
      edgeX + dir * (spanX * 0.54),
      dropY * 0.72,
    );
    ctx.quadraticCurveTo(
      edgeX + dir * (spanX * 0.26),
      dropY * 1.08,
      edgeX,
      dropY,
    );
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    ctx.restore();
  }

  /// Hidden Apollo-style Lunar Lander inside a sealed moon cavern!
  static void _drawLunarLander(
    CanvasRenderingContext2D ctx,
    double x,
    double groundY,
  ) {
    ctx.save();
    ctx.translate(x, groundY);

    // 4 spindly landing struts + footpads.
    ctx.strokeStyle = '#cbd5e1'.toJS;
    ctx.lineWidth = 2.8;
    for (final List<double> leg in const [
      [-28.0, 0.0, -16.0, -22.0],
      [28.0, 0.0, 16.0, -22.0],
      [-14.0, 2.0, -8.0, -22.0],
      [14.0, 2.0, 8.0, -22.0],
    ]) {
      ctx.beginPath();
      ctx.moveTo(leg[0], leg[1]);
      ctx.lineTo(leg[2], leg[3]);
      ctx.stroke();
      ctx.fillStyle = '#eab308'.toJS;
      ctx.fillRect(leg[0] - 5.0, leg[1] - 2.0, 10.0, 3.0);
    }

    // Gold-foil Mylar descent stage.
    final CanvasGradient gold = ctx.createLinearGradient(-22, -38, 22, -16);
    gold.addColorStop(0.0, '#fde047');
    gold.addColorStop(0.5, '#eab308');
    gold.addColorStop(1.0, '#a16207');
    ctx.fillStyle = gold;
    ctx.strokeStyle = '#1e293b'.toJS;
    ctx.lineWidth = 2.0;
    ctx.beginPath();
    ctx.roundRect(-22.0, -38.0, 44.0, 20.0, 4.0.toJS);
    ctx.fill();
    ctx.stroke();

    // Dark silver/charcoal ascent crew cabin + triangular cockpit windows.
    ctx.fillStyle = '#334155'.toJS;
    ctx.beginPath();
    ctx.moveTo(-16.0, -38.0);
    ctx.lineTo(-12.0, -56.0);
    ctx.lineTo(12.0, -56.0);
    ctx.lineTo(16.0, -38.0);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    ctx.fillStyle = '#38bdf8'.toJS;
    ctx.beginPath();
    ctx.moveTo(-10.0, -44.0);
    ctx.lineTo(-4.0, -52.0);
    ctx.lineTo(-2.0, -44.0);
    ctx.closePath();
    ctx.fill();
    ctx.beginPath();
    ctx.moveTo(10.0, -44.0);
    ctx.lineTo(4.0, -52.0);
    ctx.lineTo(2.0, -44.0);
    ctx.closePath();
    ctx.fill();

    // Dish antenna on top.
    ctx.strokeStyle = '#e2e8f0'.toJS;
    ctx.lineWidth = 2.0;
    ctx.beginPath();
    ctx.moveTo(0.0, -56.0);
    ctx.lineTo(0.0, -64.0);
    ctx.stroke();
    ctx.beginPath();
    ctx.arc(0.0, -66.0, 6.0, pi * 0.15, pi * 0.85);
    ctx.stroke();
    ctx.restore();
  }

  /// Buried Alien Flying Saucer / UFO Easter Egg!
  static void _drawBuriedUfo(
    CanvasRenderingContext2D ctx,
    double x,
    double y,
  ) {
    ctx.save();
    ctx.translate(x, y);
    ctx.rotate(-0.18);

    // Glowing cyan dome.
    ctx.fillStyle = '#38bdf8'.toJS;
    ctx.strokeStyle = '#0f172a'.toJS;
    ctx.lineWidth = 2.0;
    ctx.beginPath();
    ctx.arc(0.0, -6.0, 16.0, pi, 0.0);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Metallic saucer hull.
    final CanvasGradient hull = ctx.createLinearGradient(-38, -6, 38, 10);
    hull.addColorStop(0.0, '#cbd5e1');
    hull.addColorStop(0.5, '#64748b');
    hull.addColorStop(1.0, '#334155');
    ctx.fillStyle = hull;
    ctx.beginPath();
    ctx.ellipse(0.0, 0.0, 38.0, 11.0, 0.0, 0.0, pi * 2.0);
    ctx.fill();
    ctx.stroke();

    // Glowing porthole lights along rim.
    for (final double lx in const [-24.0, -12.0, 0.0, 12.0, 24.0]) {
      ctx.fillStyle = '#fde047'.toJS;
      ctx.beginPath();
      ctx.arc(lx, 1.0, 2.8, 0.0, pi * 2.0);
      ctx.fill();
    }
    ctx.restore();
  }

  /// Iconic black space monolith standing in a deep secret grotto.
  static void _drawSpaceMonolith(
    CanvasRenderingContext2D ctx,
    double x,
    double groundY,
  ) {
    ctx.save();
    ctx.translate(x, groundY);
    final CanvasGradient grad = ctx.createLinearGradient(-11, -64, 11, 0);
    grad.addColorStop(0.0, '#1e293b');
    grad.addColorStop(0.5, '#090d16');
    grad.addColorStop(1.0, '#020617');
    ctx.fillStyle = grad;
    ctx.strokeStyle = '#eab308'.toJS;
    ctx.lineWidth = 1.6;
    ctx.fillRect(-11.0, -64.0, 22.0, 64.0);
    ctx.strokeRect(-11.0, -64.0, 22.0, 64.0);
    ctx.restore();
  }

  /// Glowing alien crystal clusters along deep lunar mine floors.
  static void _drawMoonOreCrystals(
    CanvasRenderingContext2D ctx,
    double x,
    double groundY,
    String color,
  ) {
    ctx.save();
    ctx.translate(x, groundY);
    ctx.fillStyle = color.toJS;
    ctx.strokeStyle = '#0f172a'.toJS;
    ctx.lineWidth = 1.5;
    for (final List<double> shard in const [
      [-9.0, 0.0, -13.0, -18.0, -4.0, -16.0],
      [-2.0, 0.0, -2.0, -26.0, 6.0, -22.0],
      [6.0, 0.0, 12.0, -15.0, 14.0, -10.0],
    ]) {
      ctx.beginPath();
      ctx.moveTo(shard[0], shard[1]);
      ctx.lineTo(shard[2], shard[3]);
      ctx.lineTo(shard[4], shard[5]);
      ctx.lineTo(shard[0] + 6.0, shard[1]);
      ctx.closePath();
      ctx.fill();
      ctx.stroke();
    }
    ctx.restore();
  }

  /// Golden Swiss cheese wedge + mouse astronaut easter egg on the Moon!
  static void _drawLunarCheeseEasterEgg(
      CanvasRenderingContext2D ctx, double x, double y) {
    ctx.save();
    ctx.translate(x, y);
    ctx.scale(2.1, 2.1);

    // Big golden Swiss cheese wedge resting on the lunar dust.
    ctx.fillStyle = '#fde047'.toJS;
    ctx.strokeStyle = '#854d0e'.toJS;
    ctx.lineWidth = 2.4;
    ctx.beginPath();
    ctx.moveTo(-26, 0);
    ctx.lineTo(26, 0);
    ctx.lineTo(26, -24);
    ctx.lineTo(-26, -10);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Darker shaded side face on the right.
    ctx.fillStyle = '#eab308'.toJS;
    ctx.beginPath();
    ctx.moveTo(10, -20);
    ctx.lineTo(26, -24);
    ctx.lineTo(26, 0);
    ctx.lineTo(10, 0);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Swiss cheese holes.
    ctx.fillStyle = '#a16207'.toJS;
    for (final List<double> h in const [
      [-14.0, -6.0, 3.2],
      [-2.0, -9.0, 4.0],
      [18.0, -10.0, 3.5],
      [16.0, -19.0, 2.2],
    ]) {
      ctx.beginPath();
      ctx.arc(h[0], h[1], h[2], 0, pi * 2.0);
      ctx.fill();
    }

    // Tiny mouse-astronaut helmet peeking behind the cheese!
    ctx.fillStyle = '#cbd5e1'.toJS;
    ctx.strokeStyle = '#334155'.toJS;
    ctx.lineWidth = 1.6;
    ctx.beginPath();
    ctx.arc(-18, -16, 4.5, 0, pi * 2.0);
    ctx.arc(-9, -15, 4.5, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#e2e8f0'.toJS;
    ctx.beginPath();
    ctx.arc(-13.5, -13, 6.5, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#38bdf8'.toJS;
    ctx.beginPath();
    ctx.arc(-12.5, -13.5, 3.6, 0, pi * 2.0);
    ctx.fill();

    // Signpost: "MOON CHEESE".
    ctx.fillStyle = '#78350f'.toJS;
    ctx.fillRect(30, -28, 3, 28);
    ctx.fillStyle = '#fef9c3'.toJS;
    ctx.strokeStyle = '#854d0e'.toJS;
    ctx.lineWidth = 1.8;
    ctx.fillRect(14, -44, 36, 17);
    ctx.strokeRect(14, -44, 36, 17);
    ctx.fillStyle = '#713f12'.toJS;
    ctx.font = 'bold 6px sans-serif';
    ctx.textAlign = 'center';
    ctx.fillText('100%', 32, -37);
    ctx.fillText('CHEESE', 32, -30);

    ctx.restore();
  }

  static void _drawLunarRocket(
      CanvasRenderingContext2D ctx, double x, double y) {
    ctx.save();
    ctx.translate(x, y);

    // Steel thruster bell nozzle & warm exhaust ember under the skirt.
    ctx.fillStyle = '#475569'.toJS;
    ctx.strokeStyle = '#1e293b'.toJS;
    ctx.lineWidth = 2.4;
    ctx.beginPath();
    ctx.moveTo(-14, -15);
    ctx.lineTo(14, -15);
    ctx.lineTo(20, 2);
    ctx.lineTo(-20, 2);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#f97316'.toJS;
    ctx.beginPath();
    ctx.ellipse(0, 2, 11.0, 4.0, 0.0, 0.0, pi * 2.0);
    ctx.fill();

    // Swept red rocket tail fins with white racing stripe & rivets!
    ctx.strokeStyle = '#241a26'.toJS;
    ctx.lineWidth = 3.2;
    for (final double dir in const [-1.0, 1.0]) {
      final CanvasGradient finGrad =
          ctx.createLinearGradient(0, -44, dir * 52, 4);
      finGrad.addColorStop(0.0, '#f87171');
      finGrad.addColorStop(0.6, '#dc2626');
      finGrad.addColorStop(1.0, '#991b1b');
      ctx.fillStyle = finGrad;
      ctx.beginPath();
      ctx.moveTo(dir * 24, -46);
      ctx.quadraticCurveTo(dir * 46, -24, dir * 54, 6);
      ctx.lineTo(dir * 20, -10);
      ctx.closePath();
      ctx.fill();
      ctx.stroke();
      // White racing trim on fin edge.
      ctx.strokeStyle = 'rgba(255,255,255,0.65)'.toJS;
      ctx.lineWidth = 2.0;
      ctx.beginPath();
      ctx.moveTo(dir * 26, -38);
      ctx.lineTo(dir * 46, -2);
      ctx.stroke();
      ctx.strokeStyle = '#241a26'.toJS;
      ctx.lineWidth = 3.2;
    }

    // Center stabilizer fin.
    ctx.fillStyle = '#dc2626'.toJS;
    ctx.beginPath();
    ctx.moveTo(-4, -36);
    ctx.lineTo(4, -36);
    ctx.lineTo(5, 4);
    ctx.lineTo(-5, 4);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Cylindrical shaded white fuselage!
    final CanvasGradient hullGrad = ctx.createLinearGradient(-32, 0, 32, 0);
    hullGrad.addColorStop(0.0, '#cbd5e1');
    hullGrad.addColorStop(0.32, '#ffffff');
    hullGrad.addColorStop(0.75, '#e2e8f0');
    hullGrad.addColorStop(1.0, '#94a3b8');
    ctx.fillStyle = hullGrad;
    ctx.beginPath();
    ctx.moveTo(0, -162);
    ctx.quadraticCurveTo(36, -110, 28, -14);
    ctx.lineTo(-28, -14);
    ctx.quadraticCurveTo(-36, -110, 0, -162);
    ctx.closePath();
    ctx.fill();

    // Hull details clipped inside fuselage: red belly band, panel seams,
    // access hatch + ladder rungs, and rivets!
    ctx.save();
    ctx.clip();
    // Retro red & dark-slate waist stripe.
    ctx.fillStyle = '#e84848'.toJS;
    ctx.fillRect(-36, -54, 72, 12);
    ctx.fillStyle = '#1e293b'.toJS;
    ctx.fillRect(-36, -42, 72, 4);

    // Vertical & horizontal panel seam lines.
    ctx.strokeStyle = 'rgba(71, 85, 105, 0.45)'.toJS;
    ctx.lineWidth = 1.4;
    for (final double py in const [-104.0, -64.0, -26.0]) {
      ctx.beginPath();
      ctx.moveTo(-36, py);
      ctx.lineTo(36, py);
      ctx.stroke();
    }
    ctx.beginPath();
    ctx.moveTo(-8, -118);
    ctx.lineTo(-8, -14);
    ctx.stroke();

    // Crew access hatch & mini ladder rungs on lower hull.
    ctx.fillStyle = '#cbd5e1'.toJS;
    ctx.strokeStyle = '#475569'.toJS;
    ctx.lineWidth = 1.6;
    ctx.beginPath();
    ctx.roundRect(6.0, -37.0, 14.0, 19.0, 3.0.toJS);
    ctx.fill();
    ctx.stroke();
    for (final double ry in const [-32.0, -27.0, -22.0]) {
      ctx.beginPath();
      ctx.moveTo(-20.0, ry);
      ctx.lineTo(-12.0, ry);
      ctx.stroke();
    }

    // Rivet dots along panel seam.
    ctx.fillStyle = '#475569'.toJS;
    for (double rx = -22.0; rx <= 22.0; rx += 7.0) {
      ctx.beginPath();
      ctx.arc(rx, -61.0, 1.1, 0, pi * 2.0);
      ctx.fill();
    }
    ctx.restore();

    // Outer hull stroke.
    ctx.strokeStyle = '#241a26'.toJS;
    ctx.lineWidth = 3.2;
    ctx.beginPath();
    ctx.moveTo(0, -162);
    ctx.quadraticCurveTo(36, -110, 28, -14);
    ctx.lineTo(-28, -14);
    ctx.quadraticCurveTo(-36, -110, 0, -162);
    ctx.closePath();
    ctx.stroke();

    // Nose spire antenna!
    ctx.strokeStyle = '#cbd5e1'.toJS;
    ctx.lineWidth = 2.6;
    ctx.beginPath();
    ctx.moveTo(0, -162);
    ctx.lineTo(0, -182);
    ctx.stroke();
    ctx.fillStyle = '#fde047'.toJS;
    ctx.beginPath();
    ctx.arc(0, -183, 2.8, 0, pi * 2.0);
    ctx.fill();

    // Shaded red nose cone with metallic collar ring!
    final CanvasGradient noseGrad = ctx.createLinearGradient(-22, -162, 22, -118);
    noseGrad.addColorStop(0.0, '#f87171');
    noseGrad.addColorStop(0.55, '#e84848');
    noseGrad.addColorStop(1.0, '#991b1b');
    ctx.fillStyle = noseGrad;
    ctx.strokeStyle = '#241a26'.toJS;
    ctx.lineWidth = 3.0;
    ctx.beginPath();
    ctx.moveTo(0, -162);
    ctx.quadraticCurveTo(18, -138, 22, -118);
    ctx.lineTo(-22, -118);
    ctx.quadraticCurveTo(-18, -138, 0, -162);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#94a3b8'.toJS;
    ctx.fillRect(-22, -118, 44, 4);

    // Layered porthole: steel bezel + bolts + glowing cyan glass + glint!
    ctx.fillStyle = '#64748b'.toJS;
    ctx.strokeStyle = '#1e293b'.toJS;
    ctx.lineWidth = 2.2;
    ctx.beginPath();
    ctx.arc(0, -84, 16.5, 0, 2 * pi);
    ctx.fill();
    ctx.stroke();

    final CanvasGradient glass = ctx.createRadialGradient(-4, -88, 2, 0, -84, 13);
    glass.addColorStop(0.0, '#a5f3fc');
    glass.addColorStop(0.6, '#22d3ee');
    glass.addColorStop(1.0, '#0284c7');
    ctx.fillStyle = glass;
    ctx.beginPath();
    ctx.arc(0, -84, 12.2, 0, 2 * pi);
    ctx.fill();
    ctx.stroke();

    // Specular window glint & bezel bolts.
    ctx.fillStyle = 'rgba(255, 255, 255, 0.78)'.toJS;
    ctx.beginPath();
    ctx.ellipse(-4.5, -88.5, 4.2, 2.2, -0.5, 0, 2 * pi);
    ctx.fill();
    ctx.fillStyle = '#0f172a'.toJS;
    for (int i = 0; i < 6; i++) {
      final double a = (i / 6.0) * pi * 2.0;
      ctx.beginPath();
      ctx.arc(cos(a) * 14.2, -84 + sin(a) * 14.2, 1.2, 0, 2 * pi);
      ctx.fill();
    }
    ctx.restore();
  }

  /// Draws a towering Apollo Saturn V rocket with 5 F-1 engine nozzles,
  /// iconic black-and-white roll patterns, vertical "USA" stencil, tapered
  /// interstage, Apollo command/service module, and launch escape tower.
  static void _drawSaturnVRocket(
    CanvasRenderingContext2D ctx,
    double x,
    double baseY,
    double scale,
  ) {
    ctx.save();
    ctx.translate(x, baseY);
    ctx.scale(scale, scale);

    // 1. Five heavy steel F-1 rocket engine bells along the bottom skirt!
    ctx.strokeStyle = '#0f172a'.toJS;
    ctx.lineWidth = 2.4;
    for (final double ex in const [-23.0, -11.5, 0.0, 11.5, 23.0]) {
      final CanvasGradient nozGrad =
          ctx.createLinearGradient(ex - 6, -12, ex + 6, 8);
      nozGrad.addColorStop(0.0, '#64748b');
      nozGrad.addColorStop(0.6, '#334155');
      nozGrad.addColorStop(1.0, '#1e293b');
      ctx.fillStyle = nozGrad;
      ctx.beginPath();
      ctx.moveTo(ex - 4.0, -12);
      ctx.lineTo(ex + 4.0, -12);
      ctx.lineTo(ex + 7.2, 6);
      ctx.lineTo(ex - 7.2, 6);
      ctx.closePath();
      ctx.fill();
      ctx.stroke();
    }

    // Center & outer F-1 delta stabilizer tail fins!
    ctx.fillStyle = '#111827'.toJS;
    ctx.strokeStyle = '#0f172a'.toJS;
    ctx.lineWidth = 2.8;
    ctx.beginPath();
    ctx.moveTo(-31, -64);
    ctx.lineTo(-56, -4);
    ctx.lineTo(-32, -10);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    ctx.beginPath();
    ctx.moveTo(31, -64);
    ctx.lineTo(56, -4);
    ctx.lineTo(32, -10);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    // White fairing highlight stripes on the left/right tail fins.
    ctx.fillStyle = '#f8fafc'.toJS;
    ctx.beginPath();
    ctx.moveTo(-32, -52);
    ctx.lineTo(-47, -11);
    ctx.lineTo(-33, -14);
    ctx.closePath();
    ctx.fill();
    ctx.beginPath();
    ctx.moveTo(32, -52);
    ctx.lineTo(47, -11);
    ctx.lineTo(33, -14);
    ctx.closePath();
    ctx.fill();

    // Crisp metallic cylinder shading helper gradient across rocket stages.
    final CanvasGradient bodyGrad = ctx.createLinearGradient(-34, 0, 34, 0);
    bodyGrad.addColorStop(0.0, '#ffffff');
    bodyGrad.addColorStop(0.55, '#eef2f7');
    bodyGrad.addColorStop(1.0, '#cbd5e1');

    // 2. S-IC First Stage (-180 .. -10) with flared aft engine skirt (-34 .. -10).
    ctx.fillStyle = bodyGrad;
    ctx.strokeStyle = '#1e293b'.toJS;
    ctx.lineWidth = 3.0;
    ctx.beginPath();
    ctx.moveTo(-30, -180);
    ctx.lineTo(30, -180);
    ctx.lineTo(30, -34);
    ctx.lineTo(35, -10);
    ctx.lineTo(-35, -10);
    ctx.lineTo(-30, -34);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Lower & upper S-IC black-and-white roll pattern panels!
    ctx.fillStyle = '#111827'.toJS;
    ctx.fillRect(-30, -76, 16, 42);
    ctx.fillRect(14, -76, 16, 42);
    ctx.fillRect(-33, -34, 18, 24);
    ctx.fillRect(15, -34, 18, 24);
    ctx.fillRect(-10, -180, 20, 26);

    // Classic vertical red/navy USA stencil + mini US flag banner on S-IC!
    ctx.save();
    ctx.fillStyle = '#dc2626'.toJS;
    ctx.font = '900 12px "Arial Black", sans-serif';
    ctx.textAlign = 'center';
    ctx.textBaseline = 'middle';
    ctx.fillText('U', 0, -140);
    ctx.fillText('S', 0, -126);
    ctx.fillText('A', 0, -112);
    // Tiny crisp red-white-blue flag emblem below USA.
    ctx.fillStyle = '#ffffff'.toJS;
    ctx.strokeStyle = '#1e293b'.toJS;
    ctx.lineWidth = 1.2;
    ctx.fillRect(-9, -98, 18, 11);
    ctx.strokeRect(-9, -98, 18, 11);
    ctx.fillStyle = '#dc2626'.toJS;
    ctx.fillRect(-9, -96, 18, 2.2);
    ctx.fillRect(-9, -91, 18, 2.2);
    ctx.fillStyle = '#1d4ed8'.toJS;
    ctx.fillRect(-9, -98, 8, 6);
    ctx.restore();

    // Dark interstage ring (-196 .. -180).
    ctx.fillStyle = '#1f2937'.toJS;
    ctx.strokeStyle = '#0f172a'.toJS;
    ctx.lineWidth = 2.6;
    ctx.fillRect(-30, -196, 60, 16);
    ctx.strokeRect(-30, -196, 60, 16);

    // 3. S-II Second Stage (-280 .. -196) + Tapered S-IVB Interstage (-304 .. -280).
    ctx.fillStyle = bodyGrad;
    ctx.fillRect(-28, -280, 56, 84);
    ctx.strokeRect(-28, -280, 56, 84);
    ctx.fillStyle = '#111827'.toJS;
    ctx.fillRect(-28, -212, 56, 14);
    ctx.fillRect(-28, -280, 14, 14);
    ctx.fillRect(14, -280, 14, 14);

    // Conical S-II -> S-IVB adapter frustum.
    ctx.fillStyle = '#111827'.toJS;
    ctx.beginPath();
    ctx.moveTo(-28, -280);
    ctx.lineTo(-19, -304);
    ctx.lineTo(19, -304);
    ctx.lineTo(28, -280);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#f8fafc'.toJS;
    ctx.beginPath();
    ctx.moveTo(-10, -280);
    ctx.lineTo(-7, -304);
    ctx.lineTo(7, -304);
    ctx.lineTo(10, -280);
    ctx.closePath();
    ctx.fill();

    // 4. S-IVB Third Stage (-354 .. -304) with black instrument-unit ring.
    ctx.fillStyle = bodyGrad;
    ctx.fillRect(-19, -354, 38, 50);
    ctx.strokeRect(-19, -354, 38, 50);
    ctx.fillStyle = '#111827'.toJS;
    ctx.fillRect(-19, -316, 10, 12);
    ctx.fillRect(9, -316, 10, 12);
    ctx.fillRect(-19, -354, 38, 10);

    // 5. Apollo Service Module (-382 .. -354), Command Module (-402 .. -382),
    // and needle Launch Escape System tower (-446 .. -402)!
    ctx.fillStyle = '#94a3b8'.toJS;
    ctx.beginPath();
    ctx.moveTo(-19, -354);
    ctx.lineTo(-14, -382);
    ctx.lineTo(14, -382);
    ctx.lineTo(19, -354);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Metallic Apollo Command Module cone.
    ctx.fillStyle = '#e2e8f0'.toJS;
    ctx.beginPath();
    ctx.moveTo(-14, -382);
    ctx.lineTo(-5, -402);
    ctx.lineTo(5, -402);
    ctx.lineTo(14, -382);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Launch Escape System lattice truss & pointed tip!
    ctx.strokeStyle = '#dc2626'.toJS;
    ctx.lineWidth = 2.0;
    ctx.beginPath();
    ctx.moveTo(-6, -402);
    ctx.lineTo(-3, -424);
    ctx.moveTo(6, -402);
    ctx.lineTo(3, -424);
    ctx.moveTo(-5, -412);
    ctx.lineTo(5, -412);
    ctx.stroke();
    ctx.fillStyle = '#ffffff'.toJS;
    ctx.strokeStyle = '#1e293b'.toJS;
    ctx.lineWidth = 2.0;
    ctx.beginPath();
    ctx.moveTo(-4.5, -422);
    ctx.lineTo(0, -446);
    ctx.lineTo(4.5, -422);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Vertical dark umbilical fuel line & crisp section seam accent.
    ctx.strokeStyle = '#334155'.toJS;
    ctx.lineWidth = 2.2;
    ctx.beginPath();
    ctx.moveTo(22, -18);
    ctx.lineTo(22, -196);
    ctx.stroke();

    ctx.restore();
  }

  static void _drawMoonRover(CanvasRenderingContext2D ctx, double x, double y) {
    ctx.save();
    ctx.translate(x, y);
    ctx.fillStyle = '#ffd23f'.toJS;
    ctx.strokeStyle = '#242938'.toJS;
    ctx.lineWidth = 3.2;
    ctx.fillRect(-34, -28, 68, 18);
    ctx.strokeRect(-34, -28, 68, 18);
    // Antenna mast.
    ctx.beginPath();
    ctx.moveTo(-20, -28);
    ctx.lineTo(-26, -54);
    ctx.stroke();
    ctx.fillStyle = '#ff5468'.toJS;
    ctx.beginPath();
    ctx.arc(-26, -56, 4.5, 0, 2 * pi);
    ctx.fill();
    // 3 chunky moon wheels!
    ctx.fillStyle = '#384052'.toJS;
    for (final double wx in const [-24.0, 0.0, 24.0]) {
      ctx.beginPath();
      ctx.arc(wx, -8, 10, 0, 2 * pi);
      ctx.fill();
      ctx.stroke();
    }
    ctx.restore();
  }

  static void _drawLunarFlag(CanvasRenderingContext2D ctx, double x, double y) {
    ctx.save();
    ctx.translate(x, y);
    ctx.fillStyle = '#dce4f2'.toJS;
    ctx.strokeStyle = '#242a38'.toJS;
    ctx.lineWidth = 2.6;
    ctx.fillRect(-3, -72, 6, 74);
    ctx.strokeRect(-3, -72, 6, 74);
    ctx.fillStyle = '#ffe047'.toJS;
    ctx.fillRect(3, -70, 44, 26);
    ctx.strokeRect(3, -70, 44, 26);
    ctx.fillStyle = '#26345c'.toJS;
    ctx.beginPath();
    ctx.arc(25, -57, 7, 0, 2 * pi);
    ctx.fill();
    ctx.restore();
  }

  static void _drawMoonAsteroid(
      CanvasRenderingContext2D ctx, double cx, double cy, double rx, double ry) {
    ctx.save();
    ctx.translate(cx, cy);
    final CanvasGradient grad =
        ctx.createRadialGradient(-rx * 0.25, -ry * 0.3, 6, 0, 0, rx);
    grad.addColorStop(0.0, '#f0edd6');
    grad.addColorStop(0.65, '#b8b5a2');
    grad.addColorStop(1.0, '#78766b');
    ctx.fillStyle = grad;
    ctx.strokeStyle = '#36363d'.toJS;
    ctx.lineWidth = 3.8;
    ctx.beginPath();
    ctx.ellipse(0, 0, rx, ry, 0, 0, 2 * pi);
    ctx.fill();
    ctx.stroke();

    ctx.fillStyle = 'rgba(84, 82, 74, 0.45)'.toJS;
    ctx.beginPath();
    ctx.arc(-rx * 0.32, -ry * 0.12, ry * 0.28, 0, 2 * pi);
    ctx.arc(rx * 0.26, ry * 0.18, ry * 0.22, 0, 2 * pi);
    ctx.fill();
    ctx.restore();
  }

  static void _drawLunarDome(CanvasRenderingContext2D ctx, double x, double y) {
    ctx.save();
    ctx.translate(x, y);
    final CanvasGradient glass =
        ctx.createRadialGradient(-16, -26, 6, 0, -10, 56);
    glass.addColorStop(0.0, '#c2f7ff');
    glass.addColorStop(0.6, '#58c4f2');
    glass.addColorStop(1.0, '#2a6cb5');
    ctx.fillStyle = glass;
    ctx.strokeStyle = '#183052'.toJS;
    ctx.lineWidth = 3.8;
    ctx.beginPath();
    ctx.arc(0, 0, 52, pi, 2 * pi);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Mini green alien plant inside the habitat!
    ctx.fillStyle = '#5ee86e'.toJS;
    ctx.beginPath();
    ctx.arc(-12, -16, 10, 0, 2 * pi);
    ctx.arc(10, -22, 8, 0, 2 * pi);
    ctx.fill();

    ctx.fillStyle = '#c8d2e0'.toJS;
    ctx.fillRect(-56, -10, 112, 16);
    ctx.strokeRect(-56, -10, 112, 16);
    ctx.restore();
  }

  static void _drawSatelliteDish(
      CanvasRenderingContext2D ctx, double x, double y) {
    ctx.save();
    ctx.translate(x, y);
    ctx.strokeStyle = '#323c4d'.toJS;
    ctx.lineWidth = 6.0;
    ctx.beginPath();
    ctx.moveTo(0, 4);
    ctx.lineTo(0, -34);
    ctx.stroke();

    ctx.fillStyle = '#e0e8f5'.toJS;
    ctx.strokeStyle = '#222c3d'.toJS;
    ctx.lineWidth = 3.2;
    ctx.beginPath();
    ctx.arc(0, -48, 24, 0.2 * pi, 1.15 * pi);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    ctx.restore();
  }

  // =========================================================================
  // 7. TOY LAND (Playroom Blocks & Giant Toys)
  // =========================================================================
  static void _drawToySkyBunting(
    CanvasRenderingContext2D ctx,
    double w,
    double h,
    bool compact,
    Random rng,
  ) {
    const List<String> flagColors = [
      'rgba(255, 82, 82, 0.72)',
      'rgba(255, 212, 59, 0.75)',
      'rgba(56, 178, 255, 0.72)',
      'rgba(76, 217, 100, 0.72)',
      'rgba(185, 108, 255, 0.72)',
    ];
    final int spans = compact ? 2 : 3;
    final double spanW = w / spans;
    final double sag = compact ? 12.0 : 34.0;
    final double flagW = compact ? 9.0 : 22.0;
    final double flagH = compact ? 11.0 : 26.0;
    final int colorOffset = rng.nextInt(flagColors.length);

    ctx.save();
    for (int s = 0; s < spans; s++) {
      final double x0 = s * spanW;
      final double x1 = (s + 1) * spanW;
      final double y0 = h * (0.04 + (s.isEven ? 0.0 : 0.03));
      final double y1 = h * (0.04 + (s.isOdd ? 0.0 : 0.03));

      ctx.strokeStyle = 'rgba(82, 56, 36, 0.45)'.toJS;
      ctx.lineWidth = compact ? 1.4 : 2.6;
      ctx.beginPath();
      ctx.moveTo(x0, y0);
      ctx.quadraticCurveTo((x0 + x1) * 0.5, (y0 + y1) * 0.5 + sag, x1, y1);
      ctx.stroke();

      final int count = max(4, (spanW ~/ (flagW * 1.35)));
      for (int i = 0; i < count; i++) {
        final double t = (i + 0.5) / count;
        final double px = x0 + (x1 - x0) * t;
        final double py = (1 - t) * (1 - t) * y0 +
            2 * (1 - t) * t * ((y0 + y1) * 0.5 + sag) +
            t * t * y1;
        ctx.fillStyle =
            flagColors[(i + s + colorOffset) % flagColors.length].toJS;
        ctx.beginPath();
        ctx.moveTo(px - flagW * 0.48, py);
        ctx.lineTo(px + flagW * 0.48, py);
        ctx.lineTo(px, py + flagH);
        ctx.closePath();
        ctx.fill();
      }
    }
    ctx.restore();
  }

  static void _drawToyHorizonCastle(
    CanvasRenderingContext2D ctx,
    double w,
    double h,
    bool compact,
    Random rng,
  ) {
    ctx.save();
    // Soft rolling pastel playroom hills in the background.
    _drawHorizonRidge(
        ctx, w, h, h * 0.78, compact ? 10 : 28, 'rgba(120, 214, 152, 0.30)', rng);

    // Distant pastel toy-block towers & conical roofs!
    const List<String> pastelTowers = [
      'rgba(255, 118, 118, 0.28)',
      'rgba(98, 182, 255, 0.28)',
      'rgba(255, 208, 86, 0.30)',
      'rgba(168, 128, 255, 0.26)',
    ];
    final int towerCount = compact ? 5 : 9;
    final double slotW = w / towerCount;
    for (int i = 0; i < towerCount; i++) {
      final double tw = slotW * (0.36 + rng.nextDouble() * 0.18);
      final double tx = i * slotW + (slotW - tw) * 0.5;
      final double th = h * (0.16 + rng.nextDouble() * 0.18);
      final double ty = h - th;
      ctx.fillStyle = pastelTowers[i % pastelTowers.length].toJS;
      ctx.fillRect(tx, ty, tw, th);
      // Conical toy castle turret cap!
      ctx.beginPath();
      ctx.moveTo(tx - tw * 0.12, ty);
      ctx.lineTo(tx + tw * 0.5, ty - tw * 0.65);
      ctx.lineTo(tx + tw * 1.12, ty);
      ctx.closePath();
      ctx.fill();
    }

    // Distant pastel Ferris wheel silhouette on one side!
    if (!compact) {
      final double wx = w * (0.74 + rng.nextDouble() * 0.12);
      final double wy = h * 0.64;
      final double wr = h * 0.16;
      ctx.strokeStyle = 'rgba(255, 126, 168, 0.32)'.toJS;
      ctx.lineWidth = 4.0;
      ctx.beginPath();
      ctx.arc(wx, wy, wr, 0, 2 * pi);
      ctx.stroke();
      for (int s = 0; s < 8; s++) {
        final double a = (s / 8.0) * 2 * pi;
        ctx.beginPath();
        ctx.moveTo(wx, wy);
        ctx.lineTo(wx + cos(a) * wr, wy + sin(a) * wr);
        ctx.stroke();
      }
      ctx.beginPath();
      ctx.moveTo(wx - wr * 0.55, h);
      ctx.lineTo(wx, wy);
      ctx.lineTo(wx + wr * 0.55, h);
      ctx.stroke();
    }
    ctx.restore();
  }

  static void _drawFloatingToyBalloons(
    CanvasRenderingContext2D ctx,
    double w,
    double h,
    double time,
    int seed, {
    double detailScale = 1.0,
  }) {
    const List<String> colors = [
      'rgba(255, 86, 94, 0.78)',
      'rgba(255, 208, 56, 0.80)',
      'rgba(66, 184, 255, 0.78)',
      'rgba(92, 224, 118, 0.78)',
      'rgba(196, 116, 255, 0.78)',
    ];
    final int s = seed.abs() % 500;
    final int balloonCount = max(2, (6 * detailScale).round());
    ctx.save();
    for (int i = 0; i < balloonCount; i++) {
      final double baseU = ((i * 173 + s * 11 + 40) % 920 + 40) / 1000.0;
      final double bob = sin(time * 1.3 + i * 1.9) * 14.0;
      final double sway = cos(time * 0.9 + i * 1.4) * 10.0;
      final double bx = baseU * w + sway;
      final double by = h * (0.20 + (i % 3) * 0.10) + bob;
      // Wavy string.
      ctx.strokeStyle = 'rgba(90, 72, 60, 0.42)'.toJS;
      ctx.lineWidth = 1.6;
      ctx.beginPath();
      ctx.moveTo(bx, by + 16);
      ctx.quadraticCurveTo(bx + 5, by + 28, bx - 2, by + 40);
      ctx.stroke();
      // Balloon oval.
      ctx.fillStyle = colors[(i + s) % colors.length].toJS;
      ctx.beginPath();
      ctx.ellipse(bx, by, 13.0, 16.5, 0, 0, 2 * pi);
      ctx.fill();
      // Gloss highlight.
      ctx.fillStyle = 'rgba(255, 255, 255, 0.48)'.toJS;
      ctx.beginPath();
      ctx.ellipse(bx - 4.5, by - 5.5, 3.2, 5.2, -0.3, 0, 2 * pi);
      ctx.fill();
    }
    ctx.restore();
  }

  static void _generateToyland(
    CanvasRenderingContext2D ctx,
    CanvasRenderingContext2D bCtx,
    int w,
    int h,
    Random rng,
  ) {
    const int step = 20;
    // Rolling playroom hills keeping deep ground 100% solid down to bottom edge!
    final List<double> heights = _buildHeightfield(
      w,
      h * 0.69,
      86.0,
      rng,
      step: step,
      edgeDrop: 68.0,
      minY: 500.0,
      maxY: 752.0,
    );

    // Warm honey-maple wooden toybox floor with colorful rainbow playmat strata
    // and bright stitched green felt playmat turf on top!
    _drawCartoonGround(
      ctx,
      w,
      h,
      heights,
      step,
      rng,
      fillTop: '#e8b068',
      fillMid: '#c98842',
      fillBottom: '#965d24',
      outlineColor: '#361d0a',
      turfTop: '#56e36f',
      turfBottom: '#22a648',
      turfOutline: '#104a22',
      pebbleColor: 'rgba(130, 74, 24, 0.28)',
      turfThickness: 28.0,
      layerBands: const [
        'rgba(255, 92, 92, 0.24)',
        'rgba(56, 174, 255, 0.24)',
        'rgba(255, 214, 56, 0.24)',
      ],
    );

    // 1. Stacked Wooden ABC / 1-2-3 Alphabet Block Forts on left, center-left, and right!
    final List<String> blockLetters = ['A', 'B', 'C', '1', '2', '3'];
    final List<String> blockTrimColors = [
      '#ff4d4d',
      '#2e8cff',
      '#30c95b',
      '#ff9924',
      '#a864ff',
      '#ff5ca8',
    ];
    final double leftFortX = w * (0.14 + rng.nextDouble() * 0.03);
    final double leftBaseY = _sampleHeight(heights, leftFortX, step) + 10.0;
    _drawAlphabetBlock(ctx, leftFortX - 42, leftBaseY - 86, 88,
        blockLetters[0], blockTrimColors[0]);
    _drawAlphabetBlock(ctx, leftFortX + 42, leftBaseY - 86, 88,
        blockLetters[1], blockTrimColors[1]);
    _drawAlphabetBlock(ctx, leftFortX, leftBaseY - 174, 88,
        blockLetters[2], blockTrimColors[2]);

    final double rightFortX = w * (0.84 + rng.nextDouble() * 0.03);
    final double rightBaseY = _sampleHeight(heights, rightFortX, step) + 10.0;
    _drawAlphabetBlock(ctx, rightFortX - 42, rightBaseY - 86, 88,
        blockLetters[3], blockTrimColors[3]);
    _drawAlphabetBlock(ctx, rightFortX + 42, rightBaseY - 86, 88,
        blockLetters[4], blockTrimColors[4]);
    _drawAlphabetBlock(ctx, rightFortX, rightBaseY - 174, 88,
        blockLetters[5], blockTrimColors[5]);

    // 2. Interlocking Studded Plastic LEGO-style Brick Towers & Battlements!
    final List<double> towerXs = [
      w * (0.31 + rng.nextDouble() * 0.03),
      w * (0.67 + rng.nextDouble() * 0.03),
    ];
    for (int t = 0; t < towerXs.length; t++) {
      final double tx = towerXs[t];
      final double baseY = _sampleHeight(heights, tx, step) + 14.0;
      _drawPlasticBrickTower(ctx, tx, baseY, rows: 5 + (rng.nextInt(2)), seedOffset: t * 3);
    }

    // 3. Giant Bright Cartoon Wooden Toy Steam Train in the central playroom valley!
    final double trainX = w * (0.48 + rng.nextDouble() * 0.04);
    final double trainY = _sampleHeight(heights, trainX, step) + 6.0;
    _drawWoodenToyTrain(ctx, trainX, trainY);

    // 4. Giant Retro Tin Wind-Up Robot & Rainbow Ring-Stacker Props!
    final double robotX = w * 0.245;
    _drawTinWindUpRobot(ctx, robotX, _sampleHeight(heights, robotX, step) + 8.0);
    // Toyland Easter Eggs: "WET PAINT!" + paint puddle + "STEP ON BRICK = OUCH" + gift-box cover stacks!
    _drawToylandSetpieces(ctx, heights, step, w, rng);
    _drawCrateStack(ctx, w * (0.19 + rng.nextDouble() * 0.03), _sampleHeight(heights, w * 0.20, step), rng, style: 'gift', maxCols: 3);
    _drawCrateStack(ctx, w * (0.79 + rng.nextDouble() * 0.03), _sampleHeight(heights, w * 0.80, step), rng, style: 'gift', maxCols: 3);
    ctx.save();
    final double paintX = w * 0.39;
    final double paintY = _sampleHeight(heights, paintX, step);
    ctx.fillStyle = '#3b82f6'.toJS;
    ctx.beginPath();
    ctx.ellipse(paintX + 18, paintY + 2, 22, 5, 0, 0, pi * 2.0);
    ctx.fill();
    ctx.restore();
    _drawEasterEggSign(
      ctx,
      paintX,
      paintY + 2,
      'WET PAINT!',
      tilt: -0.06,
      bg: '#dbeafe',
      border: '#1e3a8a',
      textColor: '#1d4ed8',
    );
    _drawEasterEggSign(
      ctx,
      w * 0.62,
      _sampleHeight(heights, w * 0.62, step) + 2,
      'STEP ON BRICK = OUCH',
      tilt: 0.05,
      bg: '#fee2e2',
      border: '#7f1d1d',
      textColor: '#991b1b',
    );

    final double stackerX = w * 0.76;
    _drawRingStackerToy(
        ctx, stackerX, _sampleHeight(heights, stackerX, step) + 8.0);

    // 5. Floating Domino & Studded Plastic Brick Aerial Platforms linked by Xylophone Bridges!
    final List<List<dynamic>> skyPlatforms = [
      [w * 0.20, h * 0.27, 236.0, '#ff4d4d', '#c41e28'],
      [w * 0.50, h * 0.22, 260.0, '#2e8cff', '#1859b8'],
      [w * 0.80, h * 0.27, 236.0, '#ffd426', '#c99708'],
    ];
    for (int i = 0; i < skyPlatforms.length; i++) {
      final List<dynamic> p = skyPlatforms[i];
      _drawFloatingToyBrickPlatform(
        ctx,
        cx: p[0] as double,
        cy: p[1] as double,
        width: p[2] as double,
        height: 44.0,
        topColor: p[3] as String,
        bottomColor: p[4] as String,
      );
    }
    // Rainbow xylophone bridges connecting the upper floating brick platforms!
    _drawXylophoneBridge(ctx, w * 0.20 + 110, h * 0.27 + 8, w * 0.50 - 122,
        h * 0.22 + 8);
    _drawXylophoneBridge(ctx, w * 0.50 + 122, h * 0.22 + 8, w * 0.80 - 110,
        h * 0.27 + 8);

    // 6. THEMATIC INDESTRUCTIBLE BEDROCK: Heavy Studded Toy Baseplates & Bolted Beams
    // distributed cleanly across left, center, and right zones!
    _drawToyStuddedBedrockPlate(
      bCtx,
      x: leftFortX - 96,
      y: leftBaseY - 4,
      w: 192,
      h: 28,
      topColor: '#ff4d4d',
      bottomColor: '#b81822',
    );
    _drawToyStuddedBedrockPlate(
      bCtx,
      x: towerXs[0] - 88,
      y: _sampleHeight(heights, towerXs[0], step) - 96,
      w: 176,
      h: 26,
      topColor: '#2e8cff',
      bottomColor: '#1656b0',
    );
    _drawToyStuddedBedrockPlate(
      bCtx,
      x: trainX - 118,
      y: trainY + 12,
      w: 236,
      h: 28,
      topColor: '#ffd426',
      bottomColor: '#c7920a',
    );
    _drawToyStuddedBedrockPlate(
      bCtx,
      x: towerXs[1] - 88,
      y: _sampleHeight(heights, towerXs[1], step) - 96,
      w: 176,
      h: 26,
      topColor: '#30c95b',
      bottomColor: '#178737',
    );
    _drawToyStuddedBedrockPlate(
      bCtx,
      x: rightFortX - 96,
      y: rightBaseY - 4,
      w: 192,
      h: 28,
      topColor: '#ff4d4d',
      bottomColor: '#b81822',
    );
  }

  /// Draws an indestructible LEGO-style studded armored baseplate onto [bCtx].
  static void _drawToyStuddedBedrockPlate(
    CanvasRenderingContext2D bCtx, {
    required double x,
    required double y,
    required double w,
    required double h,
    required String topColor,
    required String bottomColor,
  }) {
    bCtx.save();
    // Raised plastic studs along the top edge!
    const double studW = 18.0;
    const double studH = 8.0;
    for (double sx = x + 10; sx <= x + w - studW - 8; sx += 28.0) {
      bCtx.fillStyle = topColor.toJS;
      bCtx.strokeStyle = '#12151f'.toJS;
      bCtx.lineWidth = 3.0;
      bCtx.beginPath();
      bCtx.roundRect(sx, y - studH + 2, studW, studH, 3.0.toJS);
      bCtx.fill();
      bCtx.stroke();
      bCtx.fillStyle = 'rgba(255, 255, 255, 0.40)'.toJS;
      bCtx.fillRect(sx + 3, y - studH + 4, studW - 6, 2.5);
    }

    // Main armored baseplate body with bold comic outline and rivets.
    _drawBedrockBlock(
      bCtx,
      x: x,
      y: y,
      w: w,
      h: h,
      style: _BedrockStyle.toyBrick,
    );

    // Tinted plastic overlay band so left/center/right baseplates showcase primary toy colors.
    bCtx.save();
    bCtx.beginPath();
    bCtx.roundRect(x + 5, y + 5, w - 10, h - 10, 4.0.toJS);
    bCtx.clip();
    final CanvasGradient g = bCtx.createLinearGradient(x, y, x, y + h);
    g.addColorStop(0.0, topColor);
    g.addColorStop(1.0, bottomColor);
    bCtx.fillStyle = g;
    bCtx.fillRect(x + 5, y + 5, w - 10, h - 10);
    bCtx.fillStyle = 'rgba(255, 255, 255, 0.30)'.toJS;
    bCtx.fillRect(x + 6, y + 6, w - 12, 5.0);
    // Silver Meccano bolts across the baseplate!
    bCtx.fillStyle = '#fff5bd'.toJS;
    bCtx.strokeStyle = '#12151f'.toJS;
    bCtx.lineWidth = 1.8;
    for (double bx = x + 22; bx < x + w - 16; bx += 36.0) {
      bCtx.beginPath();
      bCtx.arc(bx, y + h * 0.5, 4.0, 0, 2 * pi);
      bCtx.fill();
      bCtx.stroke();
    }
    bCtx.restore();
    bCtx.restore();
  }

  /// Draws a classic beveled wooden ABC / 123 toy block centered horizontally at [cx]
  /// with top edge at [topY].
  static void _drawAlphabetBlock(
    CanvasRenderingContext2D ctx,
    double cx,
    double topY,
    double size,
    String letter,
    String accentColor,
  ) {
    final double x = cx - size * 0.5;
    final double y = topY;
    ctx.save();
    // Colored painted outer frame.
    ctx.fillStyle = accentColor.toJS;
    ctx.strokeStyle = '#291507'.toJS;
    ctx.lineWidth = 4.0;
    ctx.beginPath();
    ctx.roundRect(x, y, size, size, 8.0.toJS);
    ctx.fill();
    ctx.stroke();

    // Recessed warm cream maple wood face.
    final double inset = size * 0.14;
    final CanvasGradient wood =
        ctx.createLinearGradient(x, y + inset, x, y + size - inset);
    wood.addColorStop(0.0, '#fff3cf');
    wood.addColorStop(1.0, '#edd08a');
    ctx.fillStyle = wood;
    ctx.strokeStyle = '#6e3f19'.toJS;
    ctx.lineWidth = 2.6;
    ctx.beginPath();
    ctx.roundRect(
        x + inset, y + inset, size - inset * 2, size - inset * 2, 4.0.toJS);
    ctx.fill();
    ctx.stroke();

    // Bold painted block letter in the center!
    ctx.fillStyle = accentColor.toJS;
    ctx.strokeStyle = '#291507'.toJS;
    ctx.lineWidth = 3.0;
    ctx.font = '900 ${(size * 0.50).round()}px "Comic Sans MS", sans-serif';
    ctx.textAlign = 'center';
    ctx.textBaseline = 'middle';
    ctx.strokeText(letter, cx, y + size * 0.53);
    ctx.fillText(letter, cx, y + size * 0.53);
    ctx.restore();
  }

  /// Draws a multi-course interlocking studded plastic LEGO-style brick tower!
  static void _drawPlasticBrickTower(
    CanvasRenderingContext2D ctx,
    double cx,
    double baseY, {
    int rows = 5,
    int seedOffset = 0,
  }) {
    const List<List<String>> brickPalettes = [
      ['#ff4d4d', '#c71e29'],
      ['#2e8cff', '#185ab8'],
      ['#ffd426', '#cfa00c'],
      ['#34c759', '#1c8c38'],
      ['#ff8c24', '#c95c0c'],
    ];
    const double rowH = 38.0;
    const double baseW = 168.0;

    ctx.save();
    for (int r = 0; r < rows; r++) {
      final double rw = baseW - (r >= rows - 1 ? 28.0 : 0.0);
      final double rx = cx - rw * 0.5 + (r.isOdd ? 6.0 : -6.0);
      final double ry = baseY - (r + 1) * rowH;
      final List<String> pal =
          brickPalettes[(r + seedOffset) % brickPalettes.length];

      // Top cylindrical plastic studs on the uppermost course (and exposed shoulders).
      for (double sx = rx + 10; sx <= rx + rw - 24; sx += 28.0) {
        ctx.fillStyle = pal[0].toJS;
        ctx.strokeStyle = '#1b202e'.toJS;
        ctx.lineWidth = 2.8;
        ctx.fillRect(sx, ry - 8, 16, 9);
        ctx.strokeRect(sx, ry - 8, 16, 9);
      }

      final CanvasGradient bg = ctx.createLinearGradient(rx, ry, rx, ry + rowH);
      bg.addColorStop(0.0, pal[0]);
      bg.addColorStop(1.0, pal[1]);
      ctx.fillStyle = bg;
      ctx.strokeStyle = '#1b202e'.toJS;
      ctx.lineWidth = 3.8;
      ctx.fillRect(rx, ry, rw, rowH);
      ctx.strokeRect(rx, ry, rw, rowH);

      // Vertical seam splitting each course into 2 interlocking bricks + specular shine!
      final double seamX = rx + rw * (r.isEven ? 0.5 : 0.38);
      ctx.beginPath();
      ctx.moveTo(seamX, ry);
      ctx.lineTo(seamX, ry + rowH);
      ctx.stroke();

      ctx.fillStyle = 'rgba(255, 255, 255, 0.30)'.toJS;
      ctx.fillRect(rx + 4, ry + 4, rw - 8, 6);
    }
    ctx.restore();
  }

  /// Draws a giant cheerful painted wooden toy steam locomotive!
  static void _drawWoodenToyTrain(
      CanvasRenderingContext2D ctx, double cx, double groundY) {
    ctx.save();
    ctx.translate(cx, groundY);

    // Solid red chassis beam.
    ctx.fillStyle = '#d92b38'.toJS;
    ctx.strokeStyle = '#24140e'.toJS;
    ctx.lineWidth = 4.0;
    ctx.beginPath();
    ctx.roundRect(-124, -46, 248, 28, 6.0.toJS);
    ctx.fill();
    ctx.stroke();

    // Royal-blue engineer cab at the rear (-116..-22).
    final CanvasGradient cabG = ctx.createLinearGradient(-116, -142, -116, -46);
    cabG.addColorStop(0.0, '#3898ff');
    cabG.addColorStop(1.0, '#1d5ec4');
    ctx.fillStyle = cabG;
    ctx.fillRect(-114, -138, 94, 92);
    ctx.strokeRect(-114, -138, 94, 92);

    // Golden curved cab roof overhang.
    ctx.fillStyle = '#ffd426'.toJS;
    ctx.beginPath();
    ctx.roundRect(-124, -152, 114, 18, 7.0.toJS);
    ctx.fill();
    ctx.stroke();

    // Bright sky-tinted cab window (solid painted glass so no tricky tiny holes).
    ctx.fillStyle = '#bff0ff'.toJS;
    ctx.beginPath();
    ctx.roundRect(-94, -120, 54, 44, 6.0.toJS);
    ctx.fill();
    ctx.stroke();

    // Cherry-red cylindrical boiler (-20..96).
    final CanvasGradient boilerG = ctx.createLinearGradient(0, -118, 0, -46);
    boilerG.addColorStop(0.0, '#ff5454');
    boilerG.addColorStop(1.0, '#b81d28');
    ctx.fillStyle = boilerG;
    ctx.fillRect(-20, -114, 118, 68);
    ctx.strokeRect(-20, -114, 118, 68);
    // Golden brass boiler bands.
    ctx.fillStyle = '#ffd426'.toJS;
    ctx.fillRect(12, -114, 12, 68);
    ctx.strokeRect(12, -114, 12, 68);
    ctx.fillRect(56, -114, 12, 68);
    ctx.strokeRect(56, -114, 12, 68);

    // Flared smokestack & puffy solid cotton-ball steam clouds (climbable steps!).
    ctx.fillStyle = '#364054'.toJS;
    ctx.beginPath();
    ctx.moveTo(64, -114);
    ctx.lineTo(54, -158);
    ctx.lineTo(94, -158);
    ctx.lineTo(84, -114);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    ctx.fillStyle = '#fff9eb'.toJS;
    for (final List<double> puff in const [
      [74.0, -176.0, 18.0],
      [52.0, -196.0, 22.0],
      [22.0, -212.0, 25.0],
    ]) {
      ctx.beginPath();
      ctx.arc(puff[0], puff[1], puff[2], 0, 2 * pi);
      ctx.fill();
      ctx.stroke();
    }

    // Yellow cowcatcher wedge at the front (+98..+138).
    ctx.fillStyle = '#ffd426'.toJS;
    ctx.beginPath();
    ctx.moveTo(98, -46);
    ctx.lineTo(138, -20);
    ctx.lineTo(98, -20);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Big painted wooden spoked wheels!
    for (final List<double> wh in const [
      [-72.0, -22.0, 28.0],
      [4.0, -20.0, 24.0],
      [68.0, -20.0, 24.0],
    ]) {
      ctx.fillStyle = '#ffd426'.toJS;
      ctx.beginPath();
      ctx.arc(wh[0], wh[1], wh[2], 0, 2 * pi);
      ctx.fill();
      ctx.stroke();
      ctx.fillStyle = '#ff4d4d'.toJS;
      ctx.beginPath();
      ctx.arc(wh[0], wh[1], wh[2] * 0.42, 0, 2 * pi);
      ctx.fill();
      ctx.stroke();
    }
    ctx.restore();
  }

  /// Draws a retro painted tin wind-up robot with a brass key on its side!
  static void _drawTinWindUpRobot(
      CanvasRenderingContext2D ctx, double cx, double groundY) {
    ctx.save();
    ctx.translate(cx, groundY);
    ctx.strokeStyle = '#182232'.toJS;
    ctx.lineWidth = 3.8;

    // Chunky red tin boots & legs.
    ctx.fillStyle = '#ff4d4d'.toJS;
    ctx.fillRect(-34, -44, 26, 44);
    ctx.strokeRect(-34, -44, 26, 44);
    ctx.fillRect(8, -44, 26, 44);
    ctx.strokeRect(8, -44, 26, 44);

    // Brass wind-up key sticking out the left side!
    ctx.fillStyle = '#ffd426'.toJS;
    ctx.fillRect(-68, -98, 24, 12);
    ctx.strokeRect(-68, -98, 24, 12);
    ctx.beginPath();
    ctx.arc(-76, -106, 12, 0, 2 * pi);
    ctx.arc(-76, -80, 12, 0, 2 * pi);
    ctx.fill();
    ctx.stroke();

    // Teal tin torso.
    final CanvasGradient bodyG = ctx.createLinearGradient(-44, -128, 44, -44);
    bodyG.addColorStop(0.0, '#45d9d2');
    bodyG.addColorStop(1.0, '#1f9199');
    ctx.fillStyle = bodyG;
    ctx.beginPath();
    ctx.roundRect(-44, -128, 88, 86, 8.0.toJS);
    ctx.fill();
    ctx.stroke();

    // Chest meter panel.
    ctx.fillStyle = '#fff5bd'.toJS;
    ctx.fillRect(-26, -110, 52, 34);
    ctx.strokeRect(-26, -110, 52, 34);
    ctx.strokeStyle = '#ff4d4d'.toJS;
    ctx.beginPath();
    ctx.moveTo(-18, -86);
    ctx.lineTo(-4, -102);
    ctx.lineTo(8, -90);
    ctx.lineTo(18, -104);
    ctx.stroke();

    // Robot head + glowing yellow eyes + red bulb antenna!
    ctx.strokeStyle = '#182232'.toJS;
    ctx.fillStyle = '#45d9d2'.toJS;
    ctx.beginPath();
    ctx.roundRect(-30, -176, 60, 48, 8.0.toJS);
    ctx.fill();
    ctx.stroke();

    ctx.fillStyle = '#ffe047'.toJS;
    ctx.beginPath();
    ctx.arc(-12, -154, 7.5, 0, 2 * pi);
    ctx.arc(12, -154, 7.5, 0, 2 * pi);
    ctx.fill();
    ctx.stroke();

    ctx.fillRect(-4, -194, 8, 18);
    ctx.strokeRect(-4, -194, 8, 18);
    ctx.fillStyle = '#ff4d4d'.toJS;
    ctx.beginPath();
    ctx.arc(0, -200, 9.0, 0, 2 * pi);
    ctx.fill();
    ctx.stroke();
    ctx.restore();
  }

  /// Draws a giant rainbow toddler ring-stacker pyramid!
  static void _drawRingStackerToy(
      CanvasRenderingContext2D ctx, double cx, double groundY) {
    ctx.save();
    ctx.translate(cx, groundY);
    ctx.strokeStyle = '#26170b'.toJS;
    ctx.lineWidth = 3.8;

    // Wooden rocking base & center peg.
    ctx.fillStyle = '#e8b068'.toJS;
    ctx.beginPath();
    ctx.roundRect(-64, -20, 128, 22, 10.0.toJS);
    ctx.fill();
    ctx.stroke();
    ctx.fillRect(-10, -148, 20, 130);
    ctx.strokeRect(-10, -148, 20, 130);

    const List<List<dynamic>> rings = [
      [56.0, '#ff4d4d'],
      [48.0, '#ff9824'],
      [40.0, '#ffd426'],
      [32.0, '#34c759'],
      [24.0, '#2e8cff'],
    ];
    for (int i = 0; i < rings.length; i++) {
      final double hw = rings[i][0] as double;
      final double ry = -44.0 - i * 22.0;
      ctx.fillStyle = (rings[i][1] as String).toJS;
      ctx.beginPath();
      ctx.roundRect(-hw, ry, hw * 2, 22.0, 11.0.toJS);
      ctx.fill();
      ctx.stroke();
    }
    // Yellow topper ball.
    ctx.fillStyle = '#ffe047'.toJS;
    ctx.beginPath();
    ctx.arc(0, -158, 14.0, 0, 2 * pi);
    ctx.fill();
    ctx.stroke();
    ctx.restore();
  }

  /// Draws a floating oversized LEGO-style plastic building brick platform!
  static void _drawFloatingToyBrickPlatform(
    CanvasRenderingContext2D ctx, {
    required double cx,
    required double cy,
    required double width,
    required double height,
    required String topColor,
    required String bottomColor,
  }) {
    final double x = cx - width * 0.5;
    final double y = cy - height * 0.5;
    ctx.save();
    // Top studs!
    for (double sx = x + 12; sx <= x + width - 28; sx += 30.0) {
      ctx.fillStyle = topColor.toJS;
      ctx.strokeStyle = '#1b202e'.toJS;
      ctx.lineWidth = 3.0;
      ctx.fillRect(sx, y - 9, 18, 10);
      ctx.strokeRect(sx, y - 9, 18, 10);
    }

    final CanvasGradient g = ctx.createLinearGradient(x, y, x, y + height);
    g.addColorStop(0.0, topColor);
    g.addColorStop(1.0, bottomColor);
    ctx.fillStyle = g;
    ctx.strokeStyle = '#1b202e'.toJS;
    ctx.lineWidth = 4.0;
    ctx.beginPath();
    ctx.roundRect(x, y, width, height, 6.0.toJS);
    ctx.fill();
    ctx.stroke();

    // Gloss highlight & domino-style white pips along the front!
    ctx.fillStyle = 'rgba(255, 255, 255, 0.34)'.toJS;
    ctx.fillRect(x + 6, y + 5, width - 12, 6);
    ctx.fillStyle = '#ffffff'.toJS;
    for (double px = x + 28; px < x + width - 20; px += 44.0) {
      ctx.beginPath();
      ctx.arc(px, y + height * 0.58, 4.5, 0, 2 * pi);
      ctx.fill();
    }
    ctx.restore();
  }

  /// Draws a colorful rainbow xylophone-bar suspension bridge between two ledges!
  static void _drawXylophoneBridge(
      CanvasRenderingContext2D ctx, double x0, double y0, double x1, double y1,
      {double sag = 24.0}) {
    const List<String> barColors = [
      '#ff4d4d',
      '#ff9824',
      '#ffd426',
      '#34c759',
      '#2e8cff',
      '#a864ff',
    ];
    ctx.save();
    final int bars = max(6, ((x1 - x0).abs() ~/ 24));
    ctx.strokeStyle = '#4a2e16'.toJS;
    ctx.lineWidth = 3.8;
    ctx.beginPath();
    ctx.moveTo(x0, y0 + 2);
    ctx.quadraticCurveTo((x0 + x1) * 0.5, (y0 + y1) * 0.5 + sag + 2, x1, y1 + 2);
    ctx.stroke();

    for (int i = 0; i <= bars; i++) {
      final double t = i / bars;
      final double px = x0 + (x1 - x0) * t;
      final double py = (1 - t) * (1 - t) * y0 +
          2 * (1 - t) * t * ((y0 + y1) * 0.5 + sag) +
          t * t * y1;
      ctx.fillStyle = barColors[i % barColors.length].toJS;
      ctx.strokeStyle = '#1b202e'.toJS;
      ctx.lineWidth = 2.4;
      ctx.beginPath();
      ctx.roundRect(px - 9, py - 5, 18, 11, 3.0.toJS);
      ctx.fill();
      ctx.stroke();
    }
    ctx.restore();
  }

  // =========================================================================
  // 8. JUNGLE TEMPLE (Vertikal Djungelravin & Mystiska Statyer)
  // =========================================================================
  static void _generateJungle(
    CanvasRenderingContext2D ctx,
    CanvasRenderingContext2D bCtx,
    int w,
    int h,
    Random rng,
  ) {
    const int step = 20;
    final List<double> heights = _buildHeightfield(
      w,
      h * 0.68,
      95.0,
      rng,
      step: step,
      edgeDrop: 65.0,
      minY: 360.0,
      maxY: 752.0,
    );

    // Sculpt steep vertical jungle mesas & deep canyon shafts so Jungle plays
    // noticeably more vertically than the other worlds while keeping bottom ground solid!
    for (int i = 0; i < heights.length; i++) {
      final double u = (i * step) / w;
      if ((u - 0.22).abs() < 0.085) {
        final double t = cos(((u - 0.22) / 0.085) * pi * 0.5);
        heights[i] -= t * t * 210.0;
      } else if ((u - 0.78).abs() < 0.085) {
        final double t = cos(((u - 0.78) / 0.085) * pi * 0.5);
        heights[i] -= t * t * 205.0;
      } else if ((u - 0.50).abs() < 0.10) {
        final double t = cos(((u - 0.50) / 0.10) * pi * 0.5);
        heights[i] += t * 72.0;
      }
      heights[i] = heights[i].clamp(370.0, 754.0);
    }

    // Rich deep emerald rainforest terrain (distinctly darker/lusher than Villa!).
    _drawCartoonGround(
      ctx,
      w,
      h,
      heights,
      step,
      rng,
      fillTop: '#7a6345',
      fillMid: '#54422c',
      fillBottom: '#332618',
      outlineColor: '#1a120a',
      turfTop: '#3ecf5e',
      turfBottom: '#1a7538',
      turfOutline: '#0d3b1c',
      pebbleColor: 'rgba(38, 28, 14, 0.40)',
      turfThickness: 32.0,
    );

    // 1. Stepped Ancient Stone Temple in the deep central canyon + Towering Multi-Faced
    // Strange Totem Pillars rising vertically out of the side valleys!
    final double centerTempleX = w * (0.50 + (rng.nextDouble() - 0.5) * 0.03);
    _drawJunglePyramid(
      ctx,
      centerTempleX,
      _sampleHeight(heights, centerTempleX, step) + 18.0,
      230.0,
      195.0,
    );

    final double leftTotemX = w * 0.09;
    _drawStrangeTotemColumn(
        ctx, leftTotemX, _sampleHeight(heights, leftTotemX, step) + 10.0, 3);
    final double rightTotemX = w * 0.91;
    _drawStrangeTotemColumn(
        ctx, rightTotemX, _sampleHeight(heights, rightTotemX, step) + 10.0, 3);

    // 2. Strange Ancient Jungle Statues perched on the tall vertical cliff mesas!
    final double leftMesaX = w * 0.22;
    final double leftMesaY = _sampleHeight(heights, leftMesaX, step) + 8.0;
    _drawStrangeMoaiFrogIdol(ctx, leftMesaX, leftMesaY, 1.05, facingLeft: false);
    _drawSerpentHeadLedge(ctx, leftMesaX + 86, leftMesaY + 62, facingLeft: false);

    final double rightMesaX = w * 0.78;
    final double rightMesaY = _sampleHeight(heights, rightMesaX, step) + 8.0;
    _drawStrangeMoaiFrogIdol(ctx, rightMesaX, rightMesaY, 1.05, facingLeft: true);
    _drawSerpentHeadLedge(ctx, rightMesaX - 86, rightMesaY + 62, facingLeft: true);

    // 3. Multi-tiered Vertical Canopy Cliff Platforms (Mid-Canopy & High-Canopy Tiers!)
    // creating 3 distinct vertical combat elevations connected by bridges & hanging vines!
    final List<List<double>> midLedges = [
      [w * 0.36, h * 0.43, 195.0, 74.0],
      [w * 0.64, h * 0.42, 195.0, 74.0],
    ];
    final List<List<double>> highLedges = [
      [w * 0.18, h * 0.19, 215.0, 78.0],
      [w * 0.50, h * 0.14, 235.0, 82.0],
      [w * 0.82, h * 0.19, 215.0, 78.0],
    ];

    for (final List<double> l in [...midLedges, ...highLedges]) {
      _drawFloatingCartoonIsland(
        ctx,
        cx: l[0],
        cy: l[1],
        width: l[2],
        height: l[3],
        rockTop: '#806d52',
        rockBottom: '#473826',
        rockOutline: '#1f160c',
        turfTop: '#3ecf5e',
        turfBottom: '#1a7538',
        turfOutline: '#0d3b1c',
      );
      // Hanging vertical jungle vines trailing below every canopy island!
      _drawHangingJungleVines(ctx, l[0] - l[2] * 0.34, l[1] + l[3] * 0.52, 3, 92.0);
      _drawHangingJungleVines(ctx, l[0] + l[2] * 0.24, l[1] + l[3] * 0.52, 2, 78.0);
    }

    // Four-armed mystery guardian idol crowning the highest central canopy altar!
    _drawFourArmedJungleDeity(
        ctx, highLedges[1][0], highLedges[1][1] - 10.0, 0.96);
    _drawAncientJungleTree(ctx, midLedges[0][0], midLedges[0][1] - 33.0);
    _drawPalmTree(ctx, highLedges[0][0] - 42, highLedges[0][1] - 10, 0.76, 18);
    _drawPalmTree(ctx, highLedges[2][0] + 42, highLedges[2][1] - 10, 0.76, -18);

    // Steep ascending vine-plank bridges linking mesas -> mid-canopy -> high-canopy!
    _drawRopeBridge(
      ctx,
      leftMesaX + 54,
      leftMesaY + 6,
      midLedges[0][0] - 84,
      midLedges[0][1] - 2,
      sag: 22.0,
      woodColor: '#8c6239',
    );
    _drawRopeBridge(
      ctx,
      midLedges[1][0] + 84,
      midLedges[1][1] - 2,
      rightMesaX - 54,
      rightMesaY + 6,
      sag: 22.0,
      woodColor: '#8c6239',
    );
    _drawRopeBridge(
      ctx,
      highLedges[0][0] + 96,
      highLedges[0][1] - 2,
      highLedges[1][0] - 106,
      highLedges[1][1] + 4,
      sag: 26.0,
      woodColor: '#8c6239',
    );
    _drawRopeBridge(
      ctx,
      highLedges[1][0] + 106,
      highLedges[1][1] + 4,
      highLedges[2][0] - 96,
      highLedges[2][1] - 2,
      sag: 26.0,
      woodColor: '#8c6239',
    );

    // Lush Bamboo Clusters & Giant Palms along canyon edges!
    for (final double frac in const [0.35, 0.64]) {
      final double px = w * frac;
      final double py = _sampleHeight(heights, px, step);
      _drawPalmTree(ctx, px, py, 1.02, frac < 0.5 ? 24 : -24);
      _drawBambooCluster(ctx, px + (frac < 0.5 ? -34 : 34), py + 4);
    }

    // THEMATIC INDESTRUCTIBLE BEDROCK (VERTICAL GOLDEN RUIN COLUMNS & SKY ALTARS):
    // 1-2. Tall vertical golden obelisk pillars inside the left & right cliff mesas!
    _drawBedrockPillar(
      bCtx,
      cx: leftMesaX,
      topY: leftMesaY + 26,
      height: 185,
      width: 46,
      style: _BedrockStyle.mayanGold,
    );
    _drawBedrockPillar(
      bCtx,
      cx: rightMesaX,
      topY: rightMesaY + 26,
      height: 185,
      width: 46,
      style: _BedrockStyle.mayanGold,
    );
    // 3-4. Elevated golden sky-altar girders at mid-canopy height on both sides!
    _drawBedrockGirder(
      bCtx,
      x: midLedges[0][0] - 78,
      y: midLedges[0][1] + 18,
      w: 156,
      h: 26,
      style: _BedrockStyle.mayanGold,
    );
    _drawBedrockGirder(
      bCtx,
      x: midLedges[1][0] - 78,
      y: midLedges[1][1] + 18,
      w: 156,
      h: 26,
      style: _BedrockStyle.mayanGold,
    );
    // 5. High-canopy sacred golden sun-altar slab beneath the top center deity!
    _drawBedrockBlock(
      bCtx,
      x: highLedges[1][0] - 84,
      y: highLedges[1][1] + 14,
      w: 168,
      h: 28,
      style: _BedrockStyle.mayanGold,
    );
    // 6. Ancient gold-trimmed temple vault arch below the central pyramid chamber!
    _drawJungleSetpieces(ctx, heights, step, w, rng);
    _drawBedrockArchVault(
      bCtx,
      cx: centerTempleX,
      y: _sampleHeight(heights, centerTempleX, step) + 115.0,
      span: 188,
      thickness: 26,
      style: _BedrockStyle.mayanGold,
    );
  }

  static void _drawJunglePyramid(CanvasRenderingContext2D ctx, double cx,
      double baseY, double baseW, double totalH) {
    const int tiers = 4;
    final double tierH = totalH / tiers;
    ctx.save();
    for (int t = 0; t < tiers; t++) {
      final double tw = baseW * (1.0 - t * 0.19);
      final double ty = baseY - (t + 1) * tierH;
      final CanvasGradient st =
          ctx.createLinearGradient(cx - tw * 0.5, ty, cx + tw * 0.5, ty);
      st.addColorStop(0.0, '#c9ba92');
      st.addColorStop(1.0, '#8c7d58');
      ctx.fillStyle = st;
      ctx.strokeStyle = '#332b1c'.toJS;
      ctx.lineWidth = 3.8;
      ctx.fillRect(cx - tw * 0.5, ty, tw, tierH + 2);
      ctx.strokeRect(cx - tw * 0.5, ty, tw, tierH + 2);

      // Mossy vine overhang on tier lip!
      ctx.fillStyle = '#38ba48'.toJS;
      ctx.fillRect(cx - tw * 0.5 + 4, ty, tw - 8, 8);
    }
    // Gleaming golden Mayan sun idol at summit!
    ctx.fillStyle = '#ffd638'.toJS;
    ctx.strokeStyle = '#4a3208'.toJS;
    ctx.lineWidth = 3.2;
    ctx.fillRect(cx - 22, baseY - totalH - 26, 44, 26);
    ctx.strokeRect(cx - 22, baseY - totalH - 26, 44, 26);
    // Jungle Easter Egg: winking Mayan smiley glyph on the idol!
    ctx.fillStyle = '#4a3208'.toJS;
    ctx.beginPath();
    ctx.arc(cx - 7, baseY - totalH - 16, 2.2, 0, pi * 2.0);
    ctx.fill();
    ctx.fillRect(cx + 4, baseY - totalH - 17, 6, 2.2);
    ctx.beginPath();
    ctx.arc(cx, baseY - totalH - 12, 6, 0.1 * pi, 0.9 * pi);
    ctx.stroke();

    // Hollow inner temple chamber at ground level!
    ctx.globalCompositeOperation = 'destination-out';
    ctx.beginPath();
    ctx.arc(cx, baseY - 22, 30, pi, 2 * pi);
    ctx.lineTo(cx + 30, baseY + 4);
    ctx.lineTo(cx - 30, baseY + 4);
    ctx.closePath();
    ctx.fill();
    // Jungle Easter Egg: Golden Banana resting on stone pedestal inside chamber!
    ctx.globalCompositeOperation = 'source-over';
    ctx.fillStyle = '#78716c'.toJS;
    ctx.fillRect(cx - 10, baseY - 12, 20, 12);
    ctx.strokeStyle = '#facc15'.toJS;
    ctx.lineWidth = 4.5;
    ctx.lineCap = 'round';
    ctx.beginPath();
    ctx.arc(cx, baseY - 20, 9, 0.2 * pi, 0.9 * pi);
    ctx.stroke();
    ctx.restore();
  }

  /// Towering multi-faced strange stone totem pillar (3 stacked bizarre masks)!
  static void _drawStrangeTotemColumn(
      CanvasRenderingContext2D ctx, double x, double baseY, int faces) {
    ctx.save();
    ctx.translate(x, baseY);
    const double faceH = 74.0;
    ctx.strokeStyle = '#241e14'.toJS;
    ctx.lineWidth = 3.8;

    for (int i = 0; i < faces; i++) {
      final double ty = -(i + 1) * faceH;
      final double w = 68.0 - i * 4.0;
      final CanvasGradient stone =
          ctx.createLinearGradient(-w * 0.5, ty, w * 0.5, ty);
      stone.addColorStop(0.0, i.isEven ? '#aba082' : '#968c6e');
      stone.addColorStop(1.0, '#695f47');
      ctx.fillStyle = stone;
      ctx.beginPath();
      ctx.roundRect(-w * 0.5, ty, w, faceH + 2, 8.0.toJS);
      ctx.fill();
      ctx.stroke();

      // Jutting stone ears / wings on middle & top masks!
      if (i > 0) {
        ctx.fillStyle = '#877c60'.toJS;
        for (final double side in const [-1.0, 1.0]) {
          ctx.beginPath();
          ctx.moveTo(side * w * 0.5, ty + 14);
          ctx.lineTo(side * (w * 0.5 + 24), ty + 4);
          ctx.lineTo(side * (w * 0.5 + 18), ty + 36);
          ctx.lineTo(side * w * 0.5, ty + 42);
          ctx.closePath();
          ctx.fill();
          ctx.stroke();
        }
      }

      if (i == 0) {
        // Bottom mask: Wide-mouthed fanged guardian!
        ctx.fillStyle = '#45ff82'.toJS;
        ctx.fillRect(-22, ty + 16, 14, 10);
        ctx.strokeRect(-22, ty + 16, 14, 10);
        ctx.fillRect(8, ty + 16, 14, 10);
        ctx.strokeRect(8, ty + 16, 14, 10);
        ctx.fillStyle = '#241e14'.toJS;
        ctx.fillRect(-20, ty + 42, 40, 18);
        ctx.fillStyle = '#efe6cf'.toJS;
        ctx.fillRect(-16, ty + 44, 8, 12);
        ctx.fillRect(8, ty + 44, 8, 12);
      } else if (i == 1) {
        // Middle mask: Upside-down spiral-eyed trickster face!
        ctx.fillStyle = '#5cf2ff'.toJS;
        ctx.beginPath();
        ctx.arc(-13, ty + 44, 8, 0, 2 * pi);
        ctx.arc(13, ty + 44, 8, 0, 2 * pi);
        ctx.fill();
        ctx.stroke();
        ctx.fillStyle = '#ffd238'.toJS;
        ctx.beginPath();
        ctx.moveTo(-14, ty + 20);
        ctx.lineTo(14, ty + 20);
        ctx.lineTo(0, ty + 34);
        ctx.closePath();
        ctx.fill();
        ctx.stroke();
      } else {
        // Top mask: Strange 3-eyed horned sky-cyclops idol!
        ctx.fillStyle = '#ff52a8'.toJS;
        ctx.beginPath();
        ctx.arc(0, ty + 28, 12, 0, 2 * pi);
        ctx.fill();
        ctx.stroke();
        ctx.fillStyle = '#241e14'.toJS;
        ctx.beginPath();
        ctx.ellipse(0, ty + 28, 3.5, 9.0, 0, 0, 2 * pi);
        ctx.fill();
        // Golden crescent horns!
        ctx.fillStyle = '#ffd638'.toJS;
        ctx.beginPath();
        ctx.moveTo(-26, ty + 2);
        ctx.lineTo(-34, ty - 24);
        ctx.lineTo(-10, ty + 2);
        ctx.moveTo(26, ty + 2);
        ctx.lineTo(34, ty - 24);
        ctx.lineTo(10, ty + 2);
        ctx.closePath();
        ctx.fill();
        ctx.stroke();
      }
    }
    ctx.restore();
  }

  /// Enigmatic tilted Moai-meets-Aztec-frog monolith with glowing mystic third eye
  /// and a protruding carved stone tongue step!
  static void _drawStrangeMoaiFrogIdol(
    CanvasRenderingContext2D ctx,
    double x,
    double baseY,
    double s, {
    bool facingLeft = false,
  }) {
    ctx.save();
    ctx.translate(x, baseY);
    ctx.scale(facingLeft ? -s : s, s);
    ctx.rotate(-0.08);
    ctx.strokeStyle = '#241e14'.toJS;
    ctx.lineWidth = 4.0;

    final CanvasGradient body = ctx.createLinearGradient(-44, -148, 44, 0);
    body.addColorStop(0.0, '#b5aa8c');
    body.addColorStop(1.0, '#6e644b');
    ctx.fillStyle = body;
    ctx.beginPath();
    ctx.moveTo(-42, 6);
    ctx.lineTo(-34, -138);
    ctx.lineTo(28, -146);
    ctx.lineTo(44, -64);
    ctx.lineTo(36, 6);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Mossy stone headdress crown!
    ctx.fillStyle = '#38ba48'.toJS;
    ctx.beginPath();
    ctx.roundRect(-38, -154, 72, 16, 6.0.toJS);
    ctx.fill();
    ctx.stroke();

    // Spiral stone ear-spool on the back!
    ctx.fillStyle = '#ffd238'.toJS;
    ctx.beginPath();
    ctx.arc(-34, -78, 14, 0, 2 * pi);
    ctx.fill();
    ctx.stroke();

    // Heavy brow ridge, long angular Moai nose & glowing cyan mystic forehead gem!
    ctx.fillStyle = '#5cf7ff'.toJS;
    ctx.beginPath();
    ctx.moveTo(4, -132);
    ctx.lineTo(13, -120);
    ctx.lineTo(4, -108);
    ctx.lineTo(-5, -120);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    ctx.fillStyle = '#45ff82'.toJS;
    ctx.beginPath();
    ctx.ellipse(14, -94, 10, 7, -0.1, 0, 2 * pi);
    ctx.fill();
    ctx.stroke();

    ctx.fillStyle = '#998e72'.toJS;
    ctx.beginPath();
    ctx.moveTo(18, -104);
    ctx.lineTo(50, -68);
    ctx.lineTo(22, -64);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Protruding carved stone tongue ledge!
    ctx.fillStyle = '#d96c75'.toJS;
    ctx.beginPath();
    ctx.roundRect(14, -42, 46, 16, 7.0.toJS);
    ctx.fill();
    ctx.stroke();
    ctx.restore();
  }

  /// Strange ancient four-armed stone deity statue crowning the highest canopy terrace!
  static void _drawFourArmedJungleDeity(
      CanvasRenderingContext2D ctx, double cx, double baseY, double s) {
    ctx.save();
    ctx.translate(cx, baseY);
    ctx.scale(s, s);
    ctx.strokeStyle = '#241e14'.toJS;
    ctx.lineWidth = 3.6;

    // 4 outstretched stone arms holding glowing emerald & gold orbs!
    for (final double side in const [-1.0, 1.0]) {
      for (final List<double> arm in const [
        [-48.0, -78.0],
        [-30.0, -44.0],
      ]) {
        ctx.strokeStyle = '#241e14'.toJS;
        ctx.lineWidth = 12.0;
        ctx.lineCap = 'round';
        ctx.beginPath();
        ctx.moveTo(side * 18, arm[0]);
        ctx.lineTo(side * 52, arm[1]);
        ctx.stroke();
        ctx.strokeStyle = '#aba082'.toJS;
        ctx.lineWidth = 6.5;
        ctx.stroke();

        ctx.strokeStyle = '#241e14'.toJS;
        ctx.lineWidth = 2.8;
        ctx.fillStyle = (arm[1] < -60 ? '#45ff82' : '#ffd638').toJS;
        ctx.beginPath();
        ctx.arc(side * 54, arm[1] - 6, 8.0, 0, 2 * pi);
        ctx.fill();
        ctx.stroke();
      }
    }

    // Cross-legged stone pedestal & torso + tall stepped sun headdress!
    ctx.fillStyle = '#a39778'.toJS;
    ctx.lineWidth = 3.6;
    ctx.beginPath();
    ctx.roundRect(-38, -24, 76, 26, 10.0.toJS);
    ctx.fill();
    ctx.stroke();
    ctx.beginPath();
    ctx.roundRect(-24, -68, 48, 46, 8.0.toJS);
    ctx.fill();
    ctx.stroke();
    ctx.beginPath();
    ctx.roundRect(-22, -108, 44, 42, 8.0.toJS);
    ctx.fill();
    ctx.stroke();

    // Weird 3-eyed mask & golden fan crown!
    ctx.fillStyle = '#ffd638'.toJS;
    ctx.beginPath();
    ctx.arc(0, -108, 26, pi, 2 * pi);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    ctx.fillStyle = '#5cf7ff'.toJS;
    for (final double ex in const [-10.0, 0.0, 10.0]) {
      ctx.beginPath();
      ctx.arc(ex, -88 - (ex == 0.0 ? 7.0 : 0.0), 4.2, 0, 2 * pi);
      ctx.fill();
      ctx.stroke();
    }
    ctx.restore();
  }

  /// Carved stone feathered-serpent head jutting horizontally from a vertical cliff wall!
  static void _drawSerpentHeadLedge(
      CanvasRenderingContext2D ctx, double x, double y,
      {bool facingLeft = false}) {
    ctx.save();
    ctx.translate(x, y);
    if (facingLeft) ctx.scale(-1, 1);
    ctx.fillStyle = '#9e9274'.toJS;
    ctx.strokeStyle = '#241e14'.toJS;
    ctx.lineWidth = 3.6;
    ctx.beginPath();
    ctx.moveTo(-26, -22);
    ctx.lineTo(44, -22);
    ctx.lineTo(54, -4);
    ctx.lineTo(36, 14);
    ctx.lineTo(-26, 18);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Moss top cap & glowing eye + fang!
    ctx.fillStyle = '#3ecf5e'.toJS;
    ctx.fillRect(-24, -26, 66, 8);
    ctx.strokeRect(-24, -26, 66, 8);
    ctx.fillStyle = '#ffd638'.toJS;
    ctx.beginPath();
    ctx.arc(24, -8, 5.5, 0, 2 * pi);
    ctx.fill();
    ctx.stroke();
    ctx.restore();
  }

  /// Hanging vertical jungle vines with leaves dangling below canopy islands!
  static void _drawHangingJungleVines(CanvasRenderingContext2D ctx, double startX,
      double startY, int count, double maxLen) {
    ctx.save();
    for (int i = 0; i < count; i++) {
      final double vx = startX + i * 24.0;
      final double len = maxLen * (0.68 + (i % 3) * 0.16);
      ctx.strokeStyle = '#0d3b1c'.toJS;
      ctx.lineWidth = 7.0;
      ctx.lineCap = 'round';
      ctx.beginPath();
      ctx.moveTo(vx, startY);
      ctx.quadraticCurveTo(vx + (i.isEven ? 8 : -8), startY + len * 0.5, vx, startY + len);
      ctx.stroke();
      ctx.strokeStyle = '#2eb84b'.toJS;
      ctx.lineWidth = 3.6;
      ctx.stroke();
    }
    ctx.restore();
  }

  static void _drawBambooCluster(
      CanvasRenderingContext2D ctx, double x, double y) {
    ctx.save();
    ctx.translate(x, y);
    for (final List<double> b in const [
      [-10.0, 84.0, -0.08],
      [0.0, 98.0, 0.04],
      [11.0, 76.0, 0.10],
    ]) {
      ctx.save();
      ctx.translate(b[0], 0);
      ctx.rotate(b[2]);
      ctx.fillStyle = '#6de04e'.toJS;
      ctx.strokeStyle = '#184f18'.toJS;
      ctx.lineWidth = 2.4;
      ctx.fillRect(-4, -b[1], 8, b[1] + 4);
      ctx.strokeRect(-4, -b[1], 8, b[1] + 4);
      ctx.restore();
    }
    ctx.restore();
  }

  // =========================================================================
  // MEGA MAN 3x3 BOSS-PORTRAIT MINI DIORAMAS (180 x 132)
  // =========================================================================

  static void _drawPreviewVilla(CanvasRenderingContext2D ctx, double w, double h) {
    // Sunny Swedish garden hill.
    ctx.fillStyle = '#5ee048'.toJS;
    ctx.strokeStyle = '#1c5c19'.toJS;
    ctx.lineWidth = 2.6;
    ctx.beginPath();
    ctx.arc(w * 0.5, h * 1.15, w * 0.62, pi, 2 * pi);
    ctx.fill();
    ctx.stroke();

    // Cute miniature crooked yellow villa with red-and-white roof!
    ctx.save();
    ctx.translate(w * 0.44, h * 0.84);
    ctx.scale(0.32, 0.32);
    _drawCrookedVilla(ctx, 0, 0);
    _drawSpottedHorse(ctx, 114, -4, 1.15);
    _drawVillaMonkey(ctx, 118, -97.0, 1.40, facingLeft: true);
    ctx.restore();
    _drawVillaHypercar(ctx, w * 0.80, h * 0.86, 0.34, facingLeft: true);
  }

  static void _drawPreviewSpooky(CanvasRenderingContext2D ctx, double w, double h) {
    ctx.fillStyle = '#423363'.toJS;
    ctx.beginPath();
    ctx.arc(w * 0.5, h * 1.05, w * 0.55, pi, 2 * pi);
    ctx.fill();
    ctx.fillStyle = '#5a4c7a'.toJS;
    ctx.strokeStyle = '#151024'.toJS;
    ctx.lineWidth = 2.4;
    ctx.fillRect(w * 0.34, h * 0.42, w * 0.30, h * 0.45);
    ctx.strokeRect(w * 0.34, h * 0.42, w * 0.30, h * 0.45);
    ctx.fillStyle = '#2a1847'.toJS;
    ctx.beginPath();
    ctx.moveTo(w * 0.30, h * 0.42);
    ctx.lineTo(w * 0.50, h * 0.16);
    ctx.lineTo(w * 0.68, h * 0.42);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#ffd24d'.toJS;
    ctx.fillRect(w * 0.45, h * 0.52, w * 0.08, h * 0.13);
    _drawSolidSpookyGhost(ctx, w * 0.21, h * 0.44, 0.44, facingLeft: false);
    _drawCartoonSkeleton(ctx, w * 0.78, h * 0.84, 0.48, facingLeft: true);
    _drawPumpkin(ctx, w * 0.22, h * 0.82, 0.58);
  }

  static void _drawPreviewVolcano(CanvasRenderingContext2D ctx, double w, double h) {
    ctx.fillStyle = '#593338'.toJS;
    ctx.strokeStyle = '#1a0b0e'.toJS;
    ctx.lineWidth = 2.6;
    ctx.beginPath();
    ctx.moveTo(w * 0.08, h);
    ctx.lineTo(w * 0.38, h * 0.36);
    ctx.lineTo(w * 0.62, h * 0.36);
    ctx.lineTo(w * 0.92, h);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#ff7b24'.toJS;
    ctx.beginPath();
    ctx.arc(w * 0.5, h * 0.36, 18, pi, 2 * pi);
    ctx.fill();
    ctx.fillStyle = '#fff066'.toJS;
    ctx.beginPath();
    ctx.arc(w * 0.5, h * 0.34, 10, 0, 2 * pi);
    ctx.fill();
    _drawTRexSkeleton(ctx, w * 0.54, h * 0.86, 0.34, facingLeft: false);
    drawVolcanoLava(ctx, w, h, 1.2, detailScale: 1.0);
  }

  static void _drawPreviewGlacier(CanvasRenderingContext2D ctx, double w, double h) {
    _drawFloatingCartoonIsland(ctx,
        cx: w * 0.5,
        cy: h * 0.64,
        width: w * 0.76,
        height: h * 0.30,
        rockTop: '#74d9ff',
        rockBottom: '#2979c7',
        rockOutline: '#0e3466',
        turfTop: '#ffffff',
        turfBottom: '#c9f2ff',
        turfOutline: '#2a75b8');
    _drawIgloo(ctx, w * 0.46, h * 0.60, 0.55);
    _drawSnowman(ctx, w * 0.70, h * 0.60, 0.55);
    _drawGlacierSantaSleigh(ctx, w * 0.49, h * 0.24, 0.38, facingLeft: false);
  }

  static void _drawPreviewCandy(CanvasRenderingContext2D ctx, double w, double h) {
    _drawFrostedDonut(ctx, w * 0.50, h * 0.44, 32, 11, '#ff6eb8');
    _drawGummyBear(ctx, w * 0.21, h * 0.86, '#68f27c', '#1c9636', 0.48, 0.08);
    _drawWrappedBonbonCandy(
        ctx, w * 0.77, h * 0.72, '#4be6ff', '#fff9d2', 0.42, -0.15);
    _drawLollipop(ctx, w * 0.82, h * 0.52, '#ffe054', 0.44);
  }

  static void _drawPreviewLunar(CanvasRenderingContext2D ctx, double w, double h) {
    _drawMoonAsteroid(ctx, w * 0.5, h * 0.78, 66, 26);
    _drawMoonAsteroid(ctx, w * 0.20, h * 0.34, 22, 13);
    _drawSaturnVRocket(ctx, w * 0.52, h * 0.72, 0.20);
    ctx.save();
    ctx.translate(w * 0.26, h * 0.70);
    ctx.scale(0.26, 0.26);
    _drawLunarRocket(ctx, 0, 0);
    ctx.restore();
  }

  static void _drawPreviewToyland(
      CanvasRenderingContext2D ctx, double w, double h) {
    // Playmat turf base.
    ctx.fillStyle = '#3ad65c'.toJS;
    ctx.strokeStyle = '#104a22'.toJS;
    ctx.lineWidth = 2.4;
    ctx.fillRect(0, h * 0.74, w, h * 0.26);
    ctx.strokeRect(-2, h * 0.74, w + 4, h * 0.28);

    // Mini studded LEGO-style brick stack on the left!
    const List<List<dynamic>> bricks = [
      [0.10, 0.56, 0.34, 0.18, '#2e8cff'],
      [0.14, 0.38, 0.28, 0.18, '#ffd426'],
      [0.17, 0.22, 0.22, 0.16, '#ff4d4d'],
    ];
    for (final List<dynamic> b in bricks) {
      final double bx = (b[0] as double) * w;
      final double by = (b[1] as double) * h;
      final double bw = (b[2] as double) * w;
      final double bh = (b[3] as double) * h;
      ctx.fillStyle = (b[4] as String).toJS;
      ctx.strokeStyle = '#1b202e'.toJS;
      ctx.lineWidth = 2.2;
      // Top studs.
      for (double sx = bx + 5; sx <= bx + bw - 12; sx += 13) {
        ctx.fillRect(sx, by - 4, 8, 5);
        ctx.strokeRect(sx, by - 4, 8, 5);
      }
      ctx.fillRect(bx, by, bw, bh);
      ctx.strokeRect(bx, by, bw, bh);
    }

    // Wooden 'A' alphabet block on the right!
    _drawAlphabetBlock(ctx, w * 0.68, h * 0.40, h * 0.35, 'A', '#ff4d4d');
  }

  static void _drawPreviewJungle(CanvasRenderingContext2D ctx, double w, double h) {
    _drawFloatingCartoonIsland(
      ctx,
      cx: w * 0.72,
      cy: h * 0.32,
      width: w * 0.42,
      height: h * 0.18,
      rockTop: '#806d52',
      rockBottom: '#473826',
      rockOutline: '#1f160c',
      turfTop: '#3ecf5e',
      turfBottom: '#1a7538',
      turfOutline: '#0d3b1c',
    );
    _drawStrangeTotemColumn(ctx, w * 0.28, h * 0.90, 3);
    _drawStrangeMoaiFrogIdol(ctx, w * 0.72, h * 0.88, 0.42, facingLeft: true);
  }

  // =========================================================================
  // 9. OCEAN / REEF / SUNKEN SHIP (2080x900) + BOTTOM WATER HAZARD
  // =========================================================================

  static void drawOceanWater(
    CanvasRenderingContext2D ctx,
    double w,
    double h,
    double time, {
    double detailScale = 1.0,
  }) {
    final double baseY = h - 22.0;
    final double amp = 5.5;
    final double freq = 0.018;
    final double step = detailScale < 0.5 ? 28.0 : 16.0;

    ctx.save();
    ctx.fillStyle = 'rgba(18, 162, 224, 0.86)'.toJS;
    ctx.beginPath();
    ctx.moveTo(0, h);
    for (double x = 0; x <= w + step; x += step) {
      final double wy = baseY + sin(x * freq + time * -2.4) * amp;
      ctx.lineTo(x, wy);
    }
    ctx.lineTo(w, h);
    ctx.closePath();
    ctx.fill();

    ctx.strokeStyle = 'rgba(255, 255, 255, 0.82)'.toJS;
    ctx.lineWidth = 3.0;
    ctx.beginPath();
    for (double x = 0; x <= w + step; x += step) {
      final double wy = baseY + sin(x * freq + time * -2.4) * amp;
      if (x == 0) {
        ctx.moveTo(x, wy);
      } else {
        ctx.lineTo(x, wy);
      }
    }
    ctx.stroke();
    ctx.restore();
  }

  static void drawVolcanoLava(
    CanvasRenderingContext2D ctx,
    double w,
    double h,
    double time, {
    double detailScale = 1.0,
  }) {
    final double baseY = h - 22.0;
    final double amp = 4.5;
    final double freq = 0.016;
    final double step = detailScale < 0.5 ? 28.0 : 16.0;

    ctx.save();
    final CanvasGradient grad = ctx.createLinearGradient(0, baseY - amp, 0, h);
    grad.addColorStop(0.0, 'rgba(255, 118, 22, 0.90)');
    grad.addColorStop(0.55, 'rgba(232, 54, 12, 0.94)');
    grad.addColorStop(1.0, 'rgba(176, 22, 8, 0.96)');
    ctx.fillStyle = grad;

    ctx.beginPath();
    ctx.moveTo(0, h);
    for (double x = 0; x <= w + step; x += step) {
      final double wy = baseY +
          sin(x * freq + time * -1.8) * amp +
          cos(x * 0.031 + time * 1.1) * 1.4;
      ctx.lineTo(x, wy);
    }
    ctx.lineTo(w, h);
    ctx.closePath();
    ctx.fill();

    // Glowing molten crust highlight along the wave crest.
    ctx.strokeStyle = 'rgba(255, 230, 96, 0.90)'.toJS;
    ctx.lineWidth = 3.0;
    ctx.beginPath();
    for (double x = 0; x <= w + step; x += step) {
      final double wy = baseY +
          sin(x * freq + time * -1.8) * amp +
          cos(x * 0.031 + time * 1.1) * 1.4;
      if (x == 0) {
        ctx.moveTo(x, wy);
      } else {
        ctx.lineTo(x, wy);
      }
    }
    ctx.stroke();

    // Subtle rising magma bubbles in the foreground lava layer.
    if (detailScale >= 0.5) {
      final int bubbleCount = max(4, (w / 140.0).round());
      for (int i = 0; i < bubbleCount; i++) {
        final double bx = (i + 0.5) * (w / bubbleCount) +
            sin(time * 0.9 + i * 2.1) * 18.0;
        final double phase = (time * 0.8 + i * 0.37) % 1.0;
        final double by = h - 4.0 - phase * 16.0;
        final double br = 2.2 + sin(phase * pi) * 2.6;
        ctx.fillStyle = 'rgba(255, 240, 128, ${0.75 * (1.0 - phase * 0.5)})'.toJS;
        ctx.beginPath();
        ctx.arc(bx, by, br, 0, 2 * pi);
        ctx.fill();
      }
    }
    ctx.restore();
  }

  static void _drawOceanSunbeams(
    CanvasRenderingContext2D ctx,
    double w,
    double h,
    double time,
    bool compact, {
    double detailScale = 1.0,
  }) {
    final int beamCount = max(3, ((compact ? 4 : 7) * detailScale).round());
    ctx.save();
    for (int i = 0; i < beamCount; i++) {
      final double bx = w * (0.08 + i * (0.86 / beamCount)) +
          sin(time * 0.45 + i * 1.3) * (compact ? 6.0 : 24.0);
      final double topW = (compact ? 12.0 : 38.0);
      final double botW = (compact ? 36.0 : 120.0);
      final double sway = (compact ? 22.0 : 88.0) + sin(time * 0.35 + i) * 14.0;
      final CanvasGradient beam = ctx.createLinearGradient(bx, 0, bx + sway, h * 0.85);
      beam.addColorStop(0.0, 'rgba(170, 255, 245, 0.22)');
      beam.addColorStop(0.55, 'rgba(90, 225, 235, 0.08)');
      beam.addColorStop(1.0, 'rgba(40, 180, 210, 0.0)');
      ctx.fillStyle = beam;
      ctx.beginPath();
      ctx.moveTo(bx - topW * 0.5, 0);
      ctx.lineTo(bx + topW * 0.5, 0);
      ctx.lineTo(bx + sway + botW * 0.5, h * 0.88);
      ctx.lineTo(bx + sway - botW * 0.5, h * 0.88);
      ctx.closePath();
      ctx.fill();
    }
    ctx.restore();
  }

  static void _drawSchoolingFish(
    CanvasRenderingContext2D ctx,
    double w,
    double h,
    double time,
    int seed,
    bool compact, {
    double detailScale = 1.0,
  }) {
    final int fishCount = max(6, ((compact ? 8 : 22) * detailScale).round());
    const List<String> reefFishColors = [
      'rgba(6, 42, 66, 0.36)',
      '#ff8c42', // Clownfish orange
      '#ffd166', // Yellow tang
      '#4cc9f0', // Blue chromis
      '#ff6f91', // Coral wrasse
    ];
    ctx.save();
    for (int i = 0; i < fishCount; i++) {
      final bool goRight = i < fishCount ~/ 2;
      final double speed = (goRight ? 28.0 : -24.0) * (0.80 + (i % 4) * 0.14);
      final double baseX = ((seed * 37 + i * 137) % w.toInt()).toDouble();
      final double x = ((baseX + time * speed) % (w + 60.0) + (w + 60.0)) % (w + 60.0) - 30.0;
      final double y = h * (0.18 + ((i * 0.11 + (goRight ? 0.0 : 0.16)) % 0.54)) +
          sin(time * 2.5 + i * 0.9) * (compact ? 2.5 : 8.0);
      final double fLen = compact ? 8.0 : (14.0 + (i % 3) * 3.5);
      final double fH = fLen * 0.45;
      final double dir = goRight ? 1.0 : -1.0;

      final bool isSilhouette = i % 3 == 0;
      ctx.globalAlpha = isSilhouette ? 0.42 : 0.78;
      ctx.fillStyle = reefFishColors[isSilhouette ? 0 : (1 + (i % 4))].toJS;
      ctx.beginPath();
      ctx.ellipse(x, y, fLen * 0.5, fH * 0.5, 0, 0, pi * 2.0);
      ctx.moveTo(x - dir * fLen * 0.42, y);
      ctx.lineTo(x - dir * fLen * 0.80, y - fH * 0.58);
      ctx.lineTo(x - dir * fLen * 0.80, y + fH * 0.58);
      ctx.closePath();
      ctx.fill();

      if (!isSilhouette && !compact) {
        // White clownfish stripe or bright eye dot.
        if (i % 4 == 0) {
          ctx.fillStyle = 'rgba(255, 255, 255, 0.85)'.toJS;
          ctx.fillRect(x - 1.5, y - fH * 0.42, 3.0, fH * 0.84);
        }
        ctx.fillStyle = '#081b26'.toJS;
        ctx.beginPath();
        ctx.arc(x + dir * fLen * 0.25, y - fH * 0.08, 1.5, 0, pi * 2.0);
        ctx.fill();
      }
    }
    ctx.restore();
  }

  static void _drawOceanCreatures(
    CanvasRenderingContext2D ctx,
    double w,
    double h,
    double time,
    bool compact, {
    double detailScale = 1.0,
  }) {
    if (detailScale < 0.4) return;
    final double s = compact ? 0.46 : 1.0;

    // 1. Swimming Cartoon Purple Octopus with 6 waving tentacles!
    final double octX = ((w * 0.22 + time * 18.0) % (w + 140.0)) - 70.0;
    final double octY = h * 0.34 + sin(time * 2.1) * 18.0 * s;
    _drawCartoonOctopus(ctx, octX, octY, s * 0.88, time, '#a855f7', '#3b0764');

    // 2. Pulsing Spiky Pufferfish cruising mid-right water!
    final double pufX = w - (((w * 0.30 + time * 14.0) % (w + 140.0)) - 70.0);
    final double pufY = h * 0.46 + cos(time * 1.8) * 14.0 * s;
    _drawCartoonPufferfish(ctx, pufX, pufY, s * 0.85, time, facingLeft: true);

    // 3. Drifting Bioluminescent Jellyfish!
    if (!compact) {
      for (int j = 0; j < 2; j++) {
        final double jx = w * (0.28 + j * 0.44) + sin(time * 0.7 + j * 2.0) * 28.0;
        final double jy = h * (0.20 + j * 0.12) + cos(time * 1.6 + j) * 14.0;
        ctx.save();
        ctx.translate(jx, jy);
        ctx.globalAlpha = 0.65;
        ctx.fillStyle = (j == 0 ? '#ff85c0' : '#72efdd').toJS;
        ctx.beginPath();
        ctx.arc(0, 0, 14.0, pi, 0);
        ctx.closePath();
        ctx.fill();
        ctx.strokeStyle = (j == 0 ? '#ffc2e2' : '#b8fff3').toJS;
        ctx.lineWidth = 2.0;
        for (int t = -2; t <= 2; t++) {
          ctx.beginPath();
          ctx.moveTo(t * 4.5, 0);
          ctx.quadraticCurveTo(
              t * 4.5 + sin(time * 4.0 + t) * 5.0, 12.0, t * 5.0, 24.0);
          ctx.stroke();
        }
        ctx.restore();
      }
    }
  }

  static void _drawOceanBubbles(
    CanvasRenderingContext2D ctx,
    double w,
    double h,
    double time,
    int seed, {
    double detailScale = 1.0,
  }) {
    final int count = max(6, (18 * detailScale).round());
    ctx.save();
    for (int i = 0; i < count; i++) {
      final double bx = ((seed * 53 + i * 119) % w.toInt()).toDouble() +
          sin(time * 2.2 + i) * 6.0;
      final double speed = 32.0 + (i % 4) * 11.0;
      final double by = h - (((time * speed + i * 73.0) % (h * 0.92)));
      final double r = 2.5 + (i % 4) * 1.6;
      ctx.globalAlpha = 0.42;
      ctx.strokeStyle = '#d8ffff'.toJS;
      ctx.lineWidth = 1.5;
      ctx.beginPath();
      ctx.arc(bx, by, r, 0, pi * 2.0);
      ctx.stroke();
      ctx.fillStyle = 'rgba(255, 255, 255, 0.55)'.toJS;
      ctx.beginPath();
      ctx.arc(bx - r * 0.3, by - r * 0.3, r * 0.25, 0, pi * 2.0);
      ctx.fill();
    }
    ctx.restore();
  }

  /// Draws a large friendly cartoon blue/humpback whale with pleated belly,
  /// sweeping pectoral flipper, undulating tail flukes, and blowhole bubbles.
  static void drawCartoonWhale(
    CanvasRenderingContext2D ctx,
    double x,
    double y,
    double scale,
    double time, {
    bool facingLeft = false,
    bool includeBubbles = true,
  }) {
    ctx.save();
    ctx.translate(x, y);
    ctx.scale(scale * (facingLeft ? -1.0 : 1.0), scale);

    final double tailBob = sin(time * 2.6) * 8.0;

    // Sweeping horizontal tail flukes undulating at the back.
    ctx.fillStyle = '#1e40af'.toJS;
    ctx.strokeStyle = '#071630'.toJS;
    ctx.lineWidth = 3.0;
    ctx.beginPath();
    ctx.moveTo(-78, -4 + tailBob * 0.4);
    ctx.quadraticCurveTo(-110, -28 + tailBob, -122, -22 + tailBob);
    ctx.quadraticCurveTo(-102, -4 + tailBob * 0.7, -96, 2 + tailBob * 0.5);
    ctx.quadraticCurveTo(-108, 18 + tailBob, -118, 26 + tailBob);
    ctx.quadraticCurveTo(-96, 24 + tailBob, -76, 8 + tailBob * 0.4);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Small curved dorsal fin along upper back ridge.
    ctx.fillStyle = '#1d4ed8'.toJS;
    ctx.beginPath();
    ctx.moveTo(-34, -30);
    ctx.quadraticCurveTo(-48, -48, -56, -40);
    ctx.quadraticCurveTo(-48, -28, -50, -24);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Huge sleek whale body!
    final CanvasGradient whaleGrad =
        ctx.createLinearGradient(0, -44, 0, 38);
    whaleGrad.addColorStop(0.0, '#3b82f6');
    whaleGrad.addColorStop(0.55, '#1d4ed8');
    whaleGrad.addColorStop(1.0, '#0f2b5b');
    ctx.fillStyle = whaleGrad;
    ctx.beginPath();
    ctx.moveTo(-84, 2 + tailBob * 0.3);
    ctx.quadraticCurveTo(-42, -44, 42, -42);
    ctx.quadraticCurveTo(106, -40, 112, -2);
    ctx.quadraticCurveTo(108, 34, 42, 34);
    ctx.quadraticCurveTo(-24, 34, -84, 2 + tailBob * 0.3);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Pale-blue & cream pleated baleen throat/belly!
    ctx.save();
    ctx.clip();
    ctx.fillStyle = '#dbeafe'.toJS;
    ctx.beginPath();
    ctx.moveTo(114, 6);
    ctx.quadraticCurveTo(54, 4, 8, 12);
    ctx.quadraticCurveTo(-36, 22, -74, 14);
    ctx.lineTo(-74, 44);
    ctx.lineTo(116, 44);
    ctx.closePath();
    ctx.fill();
    ctx.strokeStyle = '#93c5fd'.toJS;
    ctx.lineWidth = 1.8;
    for (final double gy in const [15.0, 21.0, 27.0]) {
      ctx.beginPath();
      ctx.moveTo(104, gy - 4);
      ctx.quadraticCurveTo(44, gy + 4, -10, gy);
      ctx.stroke();
    }
    ctx.restore();
    // Re-stroke crisp outer whale silhouette.
    ctx.strokeStyle = '#071630'.toJS;
    ctx.lineWidth = 3.0;
    ctx.beginPath();
    ctx.moveTo(-84, 2 + tailBob * 0.3);
    ctx.quadraticCurveTo(-42, -44, 42, -42);
    ctx.quadraticCurveTo(106, -40, 112, -2);
    ctx.quadraticCurveTo(108, 34, 42, 34);
    ctx.quadraticCurveTo(-24, 34, -84, 2 + tailBob * 0.3);
    ctx.closePath();
    ctx.stroke();

    // Sweeping humpback pectoral flipper!
    ctx.fillStyle = '#2563eb'.toJS;
    ctx.beginPath();
    ctx.moveTo(14, 10);
    ctx.quadraticCurveTo(-4, 44, -22, 52);
    ctx.quadraticCurveTo(-2, 50, 24, 26);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Friendly cartoon whale eye, smile line, barnacles & blowhole bubbles!
    ctx.fillStyle = '#ffffff'.toJS;
    ctx.beginPath();
    ctx.arc(70, -6, 6.0, 0, pi * 2.0);
    ctx.fill();
    ctx.fillStyle = '#0f172a'.toJS;
    ctx.beginPath();
    ctx.arc(72, -6, 3.0, 0, pi * 2.0);
    ctx.fill();
    ctx.strokeStyle = '#071630'.toJS;
    ctx.lineWidth = 2.4;
    ctx.beginPath();
    ctx.moveTo(64, 10);
    ctx.quadraticCurveTo(88, 12, 106, 2);
    ctx.stroke();

    // Subtle cream barnacle spots on brow & tiny blowhole bubbles.
    if (includeBubbles) {
      ctx.fillStyle = 'rgba(219, 234, 254, 0.72)'.toJS;
      for (final List<double> b in const [
        [58.0, -48.0, 3.6],
        [64.0, -58.0, 2.8],
        [54.0, -67.0, 2.2],
      ]) {
        ctx.beginPath();
        ctx.arc(b[0], b[1] - (sin(time * 2.4 + b[0]) * 2.0), b[2], 0, pi * 2.0);
        ctx.fill();
      }
    }

    ctx.restore();
  }

  static void _drawCartoonOctopus(
    CanvasRenderingContext2D ctx,
    double x,
    double y,
    double scale,
    double time,
    String bodyColor,
    String outlineColor,
  ) {
    ctx.save();
    ctx.translate(x, y);
    ctx.scale(scale, scale);

    // 6 Waving tentacles underneath!
    ctx.strokeStyle = outlineColor.toJS;
    ctx.lineWidth = 7.5;
    ctx.lineCap = 'round';
    for (int pass = 0; pass < 2; pass++) {
      ctx.strokeStyle = (pass == 0 ? outlineColor : bodyColor).toJS;
      ctx.lineWidth = pass == 0 ? 8.2 : 4.8;
      for (int i = -2; i <= 2; i++) {
        final double wave = sin(time * 4.2 + i * 0.9) * 8.0;
        ctx.beginPath();
        ctx.moveTo(i * 5.0, 4);
        ctx.quadraticCurveTo(i * 8.0 + wave, 18, i * 11.0 - wave * 0.6, 28);
        ctx.stroke();
      }
    }

    // Bulbous octopus head!
    ctx.fillStyle = bodyColor.toJS;
    ctx.strokeStyle = outlineColor.toJS;
    ctx.lineWidth = 2.6;
    ctx.beginPath();
    ctx.ellipse(0, -4, 16, 14, 0, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();

    // Cute cartoon eyes + spots.
    ctx.fillStyle = 'rgba(255, 255, 255, 0.35)'.toJS;
    ctx.beginPath();
    ctx.arc(-6, -10, 3.2, 0, pi * 2.0);
    ctx.arc(5, -12, 2.4, 0, pi * 2.0);
    ctx.fill();

    ctx.fillStyle = '#ffffff'.toJS;
    ctx.beginPath();
    ctx.arc(-5, -2, 4.2, 0, pi * 2.0);
    ctx.arc(5, -2, 4.2, 0, pi * 2.0);
    ctx.fill();
    ctx.fillStyle = '#08101c'.toJS;
    ctx.beginPath();
    ctx.arc(-4.5, -2, 2.1, 0, pi * 2.0);
    ctx.arc(5.5, -2, 2.1, 0, pi * 2.0);
    ctx.fill();
    ctx.restore();
  }

  static void _drawCartoonPufferfish(
    CanvasRenderingContext2D ctx,
    double x,
    double y,
    double scale,
    double time, {
    bool facingLeft = false,
  }) {
    final double puff = 1.0 + 0.14 * (0.5 + 0.5 * sin(time * 3.0));
    ctx.save();
    ctx.translate(x, y);
    ctx.scale(scale * (facingLeft ? -1.0 : 1.0) * puff, scale * puff);

    // Tail fin.
    ctx.fillStyle = '#ff9f1c'.toJS;
    ctx.strokeStyle = '#4a2605'.toJS;
    ctx.lineWidth = 2.2;
    ctx.beginPath();
    ctx.moveTo(-13, 0);
    ctx.lineTo(-22, -7);
    ctx.lineTo(-22, 7);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Radial spiky puffer spines!
    ctx.strokeStyle = '#5c3108'.toJS;
    ctx.lineWidth = 2.2;
    for (int i = 0; i < 10; i++) {
      final double a = (2.0 * pi * i) / 10.0;
      ctx.beginPath();
      ctx.moveTo(cos(a) * 12, sin(a) * 12);
      ctx.lineTo(cos(a) * 19, sin(a) * 19);
      ctx.stroke();
    }

    // Round puffer body + cream belly!
    ctx.fillStyle = '#ffd166'.toJS;
    ctx.strokeStyle = '#4a2605'.toJS;
    ctx.lineWidth = 2.6;
    ctx.beginPath();
    ctx.arc(0, 0, 14, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#fff5d6'.toJS;
    ctx.beginPath();
    ctx.arc(2, 4, 9, 0.1, pi - 0.1);
    ctx.fill();

    // Big round eye + surprised "O" mouth!
    ctx.fillStyle = '#ffffff'.toJS;
    ctx.beginPath();
    ctx.arc(6, -4, 4.2, 0, pi * 2.0);
    ctx.fill();
    ctx.fillStyle = '#0a1018'.toJS;
    ctx.beginPath();
    ctx.arc(7, -4, 2.0, 0, pi * 2.0);
    ctx.fill();
    ctx.fillStyle = '#ff6f91'.toJS;
    ctx.beginPath();
    ctx.arc(12, 2, 2.2, 0, pi * 2.0);
    ctx.fill();
    ctx.restore();
  }

  static void _drawKelpStalk(
    CanvasRenderingContext2D ctx,
    double x,
    double baseY,
    double height,
    String color,
    String outlineColor,
  ) {
    ctx.save();
    for (int pass = 0; pass < 2; pass++) {
      ctx.strokeStyle = (pass == 0 ? outlineColor : color).toJS;
      ctx.lineWidth = pass == 0 ? 11.0 : 6.0;
      ctx.lineCap = 'round';
      ctx.beginPath();
      ctx.moveTo(x, baseY);
      ctx.bezierCurveTo(
        x - 16,
        baseY - height * 0.35,
        x + 18,
        baseY - height * 0.70,
        x - 6,
        baseY - height,
      );
      ctx.stroke();
    }
    // Side kelp leaf blades & tiny rising bubbles!
    ctx.fillStyle = color.toJS;
    ctx.strokeStyle = outlineColor.toJS;
    ctx.lineWidth = 1.6;
    for (final double t in const [0.35, 0.65]) {
      final double ly = baseY - height * t;
      ctx.beginPath();
      ctx.ellipse(x + (t < 0.5 ? -8 : 8), ly, 8, 3.5, t < 0.5 ? -0.4 : 0.4, 0, 2 * pi);
      ctx.fill();
      ctx.stroke();
    }
    ctx.restore();
  }

  static void _drawGiantClamAndStarfish(
    CanvasRenderingContext2D ctx,
    double x,
    double y,
  ) {
    ctx.save();
    ctx.translate(x, y);
    // Pastel lavender-pink giant clam with gleaming pearl!
    ctx.fillStyle = '#f48fb1'.toJS;
    ctx.strokeStyle = '#5c1432'.toJS;
    ctx.lineWidth = 2.8;
    ctx.beginPath();
    ctx.ellipse(0, -14, 22, 12, -0.25, pi, 0);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    ctx.beginPath();
    ctx.ellipse(0, 0, 22, 9, 0, 0, pi);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#fff9f0'.toJS;
    ctx.beginPath();
    ctx.arc(0, -6, 6.0, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();

    // Bright orange 5-arm starfish next to clam!
    ctx.translate(34, -4);
    ctx.fillStyle = '#ff7b3b'.toJS;
    ctx.strokeStyle = '#592007'.toJS;
    ctx.lineWidth = 2.2;
    ctx.beginPath();
    for (int i = 0; i < 10; i++) {
      final double a = (pi * 2.0 * i / 10.0) - pi * 0.5;
      final double r = i.isEven ? 11.0 : 4.8;
      if (i == 0) {
        ctx.moveTo(cos(a) * r, sin(a) * r);
      } else {
        ctx.lineTo(cos(a) * r, sin(a) * r);
      }
    }
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    ctx.restore();
  }

  static void _drawDesertHeatHaze(
    CanvasRenderingContext2D ctx,
    double w,
    double h,
    double time, {
    double detailScale = 1.0,
  }) {
    if (detailScale < 0.45) return;
    ctx.save();
    for (int band = 0; band < 3; band++) {
      final double baseY = h * (0.64 + band * 0.08);
      ctx.strokeStyle = 'rgba(255, 244, 195, ${0.14 - band * 0.03})'.toJS;
      ctx.lineWidth = 4.0 + band * 2.0;
      ctx.beginPath();
      for (double x = 0; x <= w; x += 36.0) {
        final double y = baseY + sin(x * 0.015 + time * 3.2 + band * 1.7) * 5.5;
        if (x == 0) {
          ctx.moveTo(x, y);
        } else {
          ctx.lineTo(x, y);
        }
      }
      ctx.stroke();
    }
    ctx.restore();
  }

  static void _drawDistantWindmills(
    CanvasRenderingContext2D ctx,
    double w,
    double h,
    double time,
    bool compact, {
    double detailScale = 1.0,
  }) {
    final List<List<double>> mills = compact
        ? [
            [w * 0.72, h * 0.74, 0.45],
          ]
        : [
            [w * 0.14, h * 0.72, 0.85],
            [w * 0.64, h * 0.75, 1.0],
            [w * 0.88, h * 0.71, 0.72],
          ];
    ctx.save();
    for (int i = 0; i < mills.length; i++) {
      final double mx = mills[i][0];
      final double baseY = mills[i][1];
      final double s = mills[i][2];
      final double towerH = (compact ? 24.0 : 72.0) * s;
      // Steel lattice pylon tower.
      ctx.strokeStyle = 'rgba(72, 114, 96, 0.58)'.toJS;
      ctx.lineWidth = compact ? 1.5 : 2.6;
      ctx.beginPath();
      ctx.moveTo(mx - 10 * s, baseY);
      ctx.lineTo(mx, baseY - towerH);
      ctx.lineTo(mx + 10 * s, baseY);
      ctx.stroke();

      // Slowly turning rotor blades!
      final double hubY = baseY - towerH;
      final double r = (compact ? 11.0 : 32.0) * s;
      ctx.save();
      ctx.translate(mx, hubY);
      ctx.rotate(time * (0.65 + i * 0.15));
      ctx.fillStyle = 'rgba(245, 250, 255, 0.72)'.toJS;
      for (int b = 0; b < 6; b++) {
        ctx.rotate(pi / 3.0);
        ctx.beginPath();
        ctx.moveTo(0, -1.5 * s);
        ctx.lineTo(r, -4.5 * s);
        ctx.lineTo(r, 4.5 * s);
        ctx.lineTo(0, 1.5 * s);
        ctx.closePath();
        ctx.fill();
      }
      ctx.restore();
    }
    ctx.restore();
  }

  static void _drawCoralCluster(
    CanvasRenderingContext2D ctx,
    double x,
    double y,
    String fillColor,
    String outlineColor,
    double scale, {
    bool brainCoral = false,
  }) {
    ctx.save();
    ctx.translate(x, y);
    ctx.scale(scale, scale);
    ctx.fillStyle = fillColor.toJS;
    ctx.strokeStyle = outlineColor.toJS;
    ctx.lineWidth = 3.2;
    ctx.lineCap = 'round';
    if (brainCoral) {
      ctx.beginPath();
      ctx.arc(0, -12, 24, pi, 0);
      ctx.closePath();
      ctx.fill();
      ctx.stroke();
      ctx.strokeStyle = 'rgba(255, 245, 220, 0.55)'.toJS;
      ctx.lineWidth = 2.2;
      ctx.beginPath();
      ctx.arc(-8, -14, 7, 0.2, pi * 0.9);
      ctx.arc(7, -15, 7, 0.1, pi * 0.9);
      ctx.stroke();
    } else {
      for (final List<double> b in [
        [0, 0, -18, -42, 11],
        [0, 0, 0, -54, 12],
        [0, 0, 19, -40, 10],
      ]) {
        ctx.beginPath();
        ctx.moveTo(b[0] - b[4] * 0.45, b[1]);
        ctx.quadraticCurveTo(b[2] * 0.4, b[3] * 0.55, b[2], b[3]);
        ctx.arc(b[2], b[3], b[4] * 0.48, pi, 0);
        ctx.quadraticCurveTo(b[2] * 0.5 + b[4] * 0.45, b[3] * 0.55,
            b[0] + b[4] * 0.45, b[1]);
        ctx.closePath();
        ctx.fill();
        ctx.stroke();
      }
    }
    ctx.restore();
  }

  static void _drawMarbleColumnAndAmphora(
    CanvasRenderingContext2D ctx,
    double x,
    double y, {
    bool brokenTop = true,
    bool withAmphora = true,
  }) {
    ctx.save();
    ctx.translate(x, y);
    // Weathered cream marble column.
    ctx.fillStyle = '#e6dec8'.toJS;
    ctx.strokeStyle = '#3d4854'.toJS;
    ctx.lineWidth = 3.2;
    ctx.fillRect(-18, -110, 36, 114);
    ctx.strokeRect(-18, -110, 36, 114);
    // Vertical fluting lines.
    ctx.strokeStyle = 'rgba(92, 108, 124, 0.45)'.toJS;
    ctx.lineWidth = 2.0;
    for (final double fx in [-9, 0, 9]) {
      ctx.beginPath();
      ctx.moveTo(fx, -104);
      ctx.lineTo(fx, -4);
      ctx.stroke();
    }
    // Base & capital.
    ctx.fillStyle = '#d4cab0'.toJS;
    ctx.strokeStyle = '#3d4854'.toJS;
    ctx.lineWidth = 3.2;
    ctx.fillRect(-24, -12, 48, 14);
    ctx.strokeRect(-24, -12, 48, 14);
    if (brokenTop) {
      ctx.beginPath();
      ctx.moveTo(-22, -110);
      ctx.lineTo(-4, -124);
      ctx.lineTo(10, -114);
      ctx.lineTo(22, -120);
      ctx.lineTo(22, -104);
      ctx.lineTo(-22, -104);
      ctx.closePath();
      ctx.fill();
      ctx.stroke();
    }

    if (withAmphora) {
      // Terracotta Greek amphora leaning at column base!
      ctx.save();
      ctx.translate(34, -14);
      ctx.rotate(0.28);
      ctx.fillStyle = '#d97248'.toJS;
      ctx.strokeStyle = '#471d0c'.toJS;
      ctx.lineWidth = 2.6;
      ctx.beginPath();
      ctx.ellipse(0, 0, 11, 16, 0, 0, pi * 2.0);
      ctx.fill();
      ctx.stroke();
      ctx.fillRect(-5, -22, 10, 8);
      ctx.strokeRect(-5, -22, 10, 8);
      ctx.restore();
    }
    ctx.restore();
  }

  /// Draws a weathered ancient sea-king marble statue draped in kelp and holding
  /// a patina trident, partially submerged in the ocean water at ([x], [baseY]).
  static void _drawSunkenStatue(
    CanvasRenderingContext2D ctx,
    double x,
    double baseY,
    double scale, {
    double tilt = 0.0,
    bool facingLeft = false,
  }) {
    ctx.save();
    ctx.translate(x, baseY);
    ctx.rotate(tilt);
    ctx.scale(scale * (facingLeft ? -1.0 : 1.0), scale);

    // Submerged cracked stone pedestal resting on the sea bottom.
    final CanvasGradient pedGrad = ctx.createLinearGradient(-34, -36, 34, 0);
    pedGrad.addColorStop(0.0, '#cbd5e1');
    pedGrad.addColorStop(0.55, '#8fa3b3');
    pedGrad.addColorStop(1.0, '#526575');
    ctx.fillStyle = pedGrad;
    ctx.strokeStyle = '#1e293b'.toJS;
    ctx.lineWidth = 3.0;
    ctx.beginPath();
    ctx.moveTo(-34, 4);
    ctx.lineTo(-28, -32);
    ctx.lineTo(28, -32);
    ctx.lineTo(34, 4);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Pedestal cornice ledge & chisel cracks.
    ctx.fillStyle = '#cbd5e1'.toJS;
    ctx.fillRect(-31, -38, 62, 9);
    ctx.strokeRect(-31, -38, 62, 9);
    ctx.strokeStyle = '#334155'.toJS;
    ctx.lineWidth = 2.0;
    ctx.beginPath();
    ctx.moveTo(-12, -29);
    ctx.lineTo(-6, -15);
    ctx.lineTo(-14, -4);
    ctx.moveTo(15, -24);
    ctx.lineTo(10, -10);
    ctx.stroke();

    // Flowing ancient marble toga robes rising from the pedestal.
    final CanvasGradient marbleGrad =
        ctx.createLinearGradient(-26, -145, 26, -36);
    marbleGrad.addColorStop(0.0, '#e2e8f0');
    marbleGrad.addColorStop(0.55, '#9fb1bf');
    marbleGrad.addColorStop(1.0, '#64748b');
    ctx.fillStyle = marbleGrad;
    ctx.strokeStyle = '#1e293b'.toJS;
    ctx.lineWidth = 3.0;
    ctx.beginPath();
    ctx.moveTo(-22, -38);
    ctx.quadraticCurveTo(-24, -76, -19, -110);
    ctx.lineTo(20, -110);
    ctx.quadraticCurveTo(25, -72, 23, -38);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Draped chisel robe folds & belt sashes.
    ctx.strokeStyle = '#475569'.toJS;
    ctx.lineWidth = 2.0;
    ctx.beginPath();
    ctx.moveTo(-12, -108);
    ctx.quadraticCurveTo(-4, -74, -10, -40);
    ctx.moveTo(2, -106);
    ctx.quadraticCurveTo(10, -72, 6, -40);
    ctx.moveTo(-18, -86);
    ctx.quadraticCurveTo(2, -74, 20, -90);
    ctx.stroke();

    // Broken chiseled left arm stump (classic sunken ruins touch).
    ctx.fillStyle = marbleGrad;
    ctx.strokeStyle = '#1e293b'.toJS;
    ctx.lineWidth = 2.8;
    ctx.beginPath();
    ctx.moveTo(-19, -108);
    ctx.lineTo(-34, -92);
    ctx.lineTo(-28, -80);
    ctx.lineTo(-17, -92);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Right arm raised forward holding an oxidized-bronze Poseidon Trident!
    ctx.beginPath();
    ctx.moveTo(18, -106);
    ctx.lineTo(35, -122);
    ctx.lineTo(29, -130);
    ctx.lineTo(13, -112);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Oxidized verdigris/bronze Trident staff & 3 prongs.
    ctx.strokeStyle = '#134e4a'.toJS;
    ctx.lineWidth = 6.5;
    ctx.lineCap = 'round';
    ctx.beginPath();
    ctx.moveTo(33, -38);
    ctx.lineTo(33, -162);
    ctx.stroke();
    ctx.strokeStyle = '#2dd4bf'.toJS;
    ctx.lineWidth = 3.6;
    ctx.stroke();
    // Trident fork head.
    ctx.strokeStyle = '#134e4a'.toJS;
    ctx.lineWidth = 5.4;
    ctx.beginPath();
    ctx.moveTo(21, -158);
    ctx.lineTo(21, -175);
    ctx.moveTo(45, -158);
    ctx.lineTo(45, -175);
    ctx.moveTo(21, -158);
    ctx.quadraticCurveTo(33, -150, 45, -158);
    ctx.moveTo(33, -155);
    ctx.lineTo(33, -182);
    ctx.stroke();
    ctx.strokeStyle = '#5eead4'.toJS;
    ctx.lineWidth = 2.6;
    ctx.stroke();

    // Classical bearded marble head & spiked sea-crown.
    ctx.fillStyle = '#cbd5e1'.toJS;
    ctx.strokeStyle = '#1e293b'.toJS;
    ctx.lineWidth = 2.8;
    ctx.beginPath();
    ctx.arc(0, -128, 16, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    // Carved marble beard & wavy brow.
    ctx.fillStyle = '#94a3b8'.toJS;
    ctx.beginPath();
    ctx.moveTo(-11, -123);
    ctx.quadraticCurveTo(0, -103, 11, -123);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    // Three-spiked ancient sea-crown!
    ctx.fillStyle = '#a38d4c'.toJS;
    ctx.strokeStyle = '#1e293b'.toJS;
    ctx.lineWidth = 2.2;
    ctx.beginPath();
    ctx.moveTo(-14, -140);
    ctx.lineTo(-16, -154);
    ctx.lineTo(-6, -145);
    ctx.lineTo(0, -160);
    ctx.lineTo(6, -145);
    ctx.lineTo(16, -154);
    ctx.lineTo(14, -140);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Draping green sea-kelp ribbons & barnacle clusters from decades underwater!
    ctx.strokeStyle = '#10b981'.toJS;
    ctx.lineWidth = 3.8;
    ctx.beginPath();
    ctx.moveTo(-16, -108);
    ctx.quadraticCurveTo(-24, -82, -16, -54);
    ctx.moveTo(-26, -30);
    ctx.quadraticCurveTo(-18, -14, -26, -2);
    ctx.stroke();
    ctx.fillStyle = '#fef3c7'.toJS;
    ctx.strokeStyle = '#475569'.toJS;
    ctx.lineWidth = 1.2;
    for (final List<double> b in const [
      [-14.0, -50.0, 3.0],
      [14.0, -64.0, 2.8],
      [18.0, -24.0, 3.2],
      [-20.0, -18.0, 2.6],
    ]) {
      ctx.beginPath();
      ctx.arc(b[0], b[1], b[2], 0, pi * 2.0);
      ctx.fill();
      ctx.stroke();
    }

    ctx.restore();
  }

  /// Draws a large, richly detailed sunken pirate galleon shipwreck with stern
  /// castle cabin windows, captain's wheel, cracked open hull ribs, cannons,
  /// snapped twin masts, tattered sails, rigging ratlines, and dropped anchor.
  static void _drawOceanShipwreck(
    CanvasRenderingContext2D ctx,
    double x,
    double baseY,
    double scale,
  ) {
    ctx.save();
    ctx.translate(x, baseY);
    ctx.scale(scale, scale);
    ctx.rotate(-0.08);

    // 1. Snapped bowsprit spar & iron anchor chain dropping off the prow!
    ctx.fillStyle = '#7c4822'.toJS;
    ctx.strokeStyle = '#241105'.toJS;
    ctx.lineWidth = 3.2;
    ctx.beginPath();
    ctx.moveTo(126, -34);
    ctx.lineTo(198, -68);
    ctx.lineTo(203, -58);
    ctx.lineTo(132, -20);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Hanging chain & heavy rusted iron anchor down to seabed.
    ctx.strokeStyle = '#475569'.toJS;
    ctx.lineWidth = 3.0;
    ctx.beginPath();
    ctx.moveTo(164, -18);
    ctx.quadraticCurveTo(176, 8, 166, 36);
    ctx.stroke();
    ctx.strokeStyle = '#1e293b'.toJS;
    ctx.lineWidth = 4.2;
    ctx.lineCap = 'round';
    ctx.beginPath();
    ctx.moveTo(166, 28);
    ctx.lineTo(166, 52);
    ctx.moveTo(156, 34);
    ctx.lineTo(176, 34);
    ctx.moveTo(154, 46);
    ctx.quadraticCurveTo(166, 56, 178, 46);
    ctx.stroke();

    // 2. Twin snapped masts, yardarms, ratline shrouds & tattered sails!
    // Main tall mast (-18) & tilted broken foremast (74).
    ctx.strokeStyle = '#4a2a12'.toJS;
    ctx.lineWidth = 2.0;
    for (int r = 0; r < 6; r++) {
      final double ry = -28.0 - r * 20.0;
      final double hw = 26.0 - r * 3.2;
      ctx.beginPath();
      ctx.moveTo(-18 - hw, ry);
      ctx.lineTo(-18 + hw, ry);
      ctx.stroke();
    }
    ctx.beginPath();
    ctx.moveTo(-46, -24);
    ctx.lineTo(-22, -148);
    ctx.lineTo(10, -24);
    ctx.moveTo(46, -24);
    ctx.lineTo(74, -110);
    ctx.lineTo(100, -24);
    ctx.stroke();

    // Main oak mast & splinters at snapped tip.
    ctx.fillStyle = '#9c5d30'.toJS;
    ctx.strokeStyle = '#241105'.toJS;
    ctx.lineWidth = 3.4;
    ctx.beginPath();
    ctx.moveTo(-25, -18);
    ctx.lineTo(-23, -184);
    ctx.lineTo(-17, -172);
    ctx.lineTo(-11, -188);
    ctx.lineTo(-9, -18);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Horizontal yardarm + tattered moss-stained canvas mainsail!
    ctx.fillStyle = '#6b3c1b'.toJS;
    ctx.fillRect(-76, -144, 118, 9);
    ctx.strokeRect(-76, -144, 118, 9);
    ctx.fillStyle = 'rgba(240, 232, 206, 0.88)'.toJS;
    ctx.strokeStyle = '#47321d'.toJS;
    ctx.lineWidth = 2.4;
    ctx.beginPath();
    ctx.moveTo(-72, -135);
    ctx.lineTo(36, -135);
    ctx.quadraticCurveTo(44, -96, 30, -68);
    ctx.lineTo(12, -78);
    ctx.lineTo(-4, -64);
    ctx.lineTo(-24, -84);
    ctx.lineTo(-44, -66);
    ctx.quadraticCurveTo(-78, -94, -72, -135);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Crow's nest lookout basket near top of mainmast!
    ctx.fillStyle = '#5c3317'.toJS;
    ctx.fillRect(-42, -162, 50, 16);
    ctx.strokeRect(-42, -162, 50, 16);

    // Snapped forward foremast + tattered pirate pennant!
    ctx.save();
    ctx.translate(74, -22);
    ctx.rotate(0.14);
    ctx.fillStyle = '#8c5328'.toJS;
    ctx.beginPath();
    ctx.moveTo(-7, 0);
    ctx.lineTo(-5, -108);
    ctx.lineTo(0, -96);
    ctx.lineTo(6, -104);
    ctx.lineTo(7, 0);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#5c3317'.toJS;
    ctx.fillRect(-34, -74, 68, 8);
    ctx.strokeRect(-34, -74, 68, 8);
    // Tattered dark pirate pennant at foremast tip.
    ctx.fillStyle = '#1e293b'.toJS;
    ctx.beginPath();
    ctx.moveTo(4, -98);
    ctx.lineTo(44, -90);
    ctx.lineTo(30, -82);
    ctx.lineTo(40, -76);
    ctx.lineTo(4, -74);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    ctx.restore();

    // 3. Torn-open inner wooden hull ribcage + dark sunken hold cavity!
    ctx.fillStyle = '#291306'.toJS;
    ctx.strokeStyle = '#1a0a02'.toJS;
    ctx.lineWidth = 3.0;
    ctx.beginPath();
    ctx.moveTo(-110, -24);
    ctx.lineTo(106, -28);
    ctx.lineTo(86, 22);
    ctx.lineTo(-86, 22);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Curved exposed oak hull ribs arching up from the split deck!
    ctx.strokeStyle = '#5c3317'.toJS;
    ctx.lineWidth = 9.0;
    ctx.lineCap = 'round';
    for (final double rx in const [-92.0, -64.0, -34.0, -4.0, 26.0, 56.0, 84.0]) {
      ctx.beginPath();
      ctx.moveTo(rx, 8);
      ctx.quadraticCurveTo(rx + (rx < 0 ? -14 : 14), -38, rx * 0.94, -68);
      ctx.stroke();
    }

    // 4. Raised Aft Poop-Deck Stern Castle with cabin windows, captain's wheel & gold trim!
    ctx.fillStyle = '#7c4822'.toJS;
    ctx.strokeStyle = '#241105'.toJS;
    ctx.lineWidth = 3.6;
    ctx.beginPath();
    ctx.moveTo(-172, -62);
    ctx.lineTo(-88, -50);
    ctx.lineTo(-78, -14);
    ctx.lineTo(-158, -14);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    // Ornate golden railing along poop deck!
    ctx.strokeStyle = '#facc15'.toJS;
    ctx.lineWidth = 3.0;
    ctx.beginPath();
    ctx.moveTo(-172, -66);
    ctx.lineTo(-88, -54);
    ctx.stroke();
    // Glowing turquoise stern cabin windows!
    ctx.fillStyle = '#5eead4'.toJS;
    ctx.strokeStyle = '#241105'.toJS;
    ctx.lineWidth = 2.2;
    for (final double wx in const [-150.0, -126.0, -104.0]) {
      ctx.beginPath();
      ctx.roundRect(wx - 7, -48, 14, 18, 4.0.toJS);
      ctx.fill();
      ctx.stroke();
    }
    // Tilted wooden Captain's Wheel on stern deck!
    ctx.save();
    ctx.translate(-92, -68);
    ctx.strokeStyle = '#a36436'.toJS;
    ctx.lineWidth = 3.2;
    ctx.beginPath();
    ctx.arc(0, 0, 12, 0, pi * 2.0);
    ctx.stroke();
    for (int s = 0; s < 6; s++) {
      final double a = s * pi / 3.0;
      ctx.beginPath();
      ctx.moveTo(0, 0);
      ctx.lineTo(cos(a) * 15, sin(a) * 15);
      ctx.stroke();
    }
    ctx.restore();

    // 5. Large sweeping main wooden hull planking, gunports, cannons & kelp/barnacles!
    final CanvasGradient hullGrad = ctx.createLinearGradient(0, -32, 0, 48);
    hullGrad.addColorStop(0.0, '#a36436');
    hullGrad.addColorStop(0.55, '#7c4822');
    hullGrad.addColorStop(1.0, '#42220c');
    ctx.fillStyle = hullGrad;
    ctx.strokeStyle = '#241105'.toJS;
    ctx.lineWidth = 4.0;
    ctx.beginPath();
    ctx.moveTo(-162, -26);
    ctx.lineTo(164, -36);
    ctx.quadraticCurveTo(154, 16, 118, 46);
    ctx.lineTo(-124, 46);
    ctx.quadraticCurveTo(-154, 18, -162, -26);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Longitudinal plank seam lines across hull.
    ctx.strokeStyle = 'rgba(36, 17, 5, 0.42)'.toJS;
    ctx.lineWidth = 2.0;
    for (final double py in const [-12.0, 4.0, 20.0, 34.0]) {
      ctx.beginPath();
      ctx.moveTo(-148, py);
      ctx.lineTo(148, py - 6);
      ctx.stroke();
    }
    // Golden trim rub-rail & black cannon gunports with protruding cannon barrels!
    ctx.strokeStyle = '#d97706'.toJS;
    ctx.lineWidth = 4.0;
    ctx.beginPath();
    ctx.moveTo(-160, -22);
    ctx.lineTo(160, -32);
    ctx.stroke();
    for (final double gx in const [-68.0, -18.0, 34.0, 86.0]) {
      const double gy = -8.0;
      ctx.fillStyle = '#0f172a'.toJS;
      ctx.strokeStyle = '#d97706'.toJS;
      ctx.lineWidth = 2.0;
      ctx.beginPath();
      ctx.arc(gx, gy, 8.5, 0, pi * 2.0);
      ctx.fill();
      ctx.stroke();
      // Protruding cast-iron cannon barrel on alternating ports!
      if (gx > -50 && gx < 60) {
        ctx.fillStyle = '#334155'.toJS;
        ctx.strokeStyle = '#090d14'.toJS;
        ctx.fillRect(gx - 3, gy - 4, 16, 7);
        ctx.strokeRect(gx - 3, gy - 4, 16, 7);
      }
    }

    // Underwater barnacle clusters & draping green sea-kelp along the keel!
    ctx.strokeStyle = '#10b981'.toJS;
    ctx.lineWidth = 4.2;
    ctx.lineCap = 'round';
    ctx.beginPath();
    ctx.moveTo(-120, 40);
    ctx.quadraticCurveTo(-132, 18, -118, 2);
    ctx.moveTo(94, 42);
    ctx.quadraticCurveTo(106, 20, 92, 0);
    ctx.stroke();
    ctx.fillStyle = '#fef3c7'.toJS;
    ctx.strokeStyle = '#475569'.toJS;
    ctx.lineWidth = 1.2;
    for (final List<double> b in const [
      [-104.0, 32.0, 3.6],
      [-94.0, 36.0, 2.8],
      [48.0, 30.0, 3.4],
      [58.0, 34.0, 2.6],
      [112.0, 22.0, 3.2],
    ]) {
      ctx.beginPath();
      ctx.arc(b[0], b[1], b[2], 0, pi * 2.0);
      ctx.fill();
      ctx.stroke();
    }

    ctx.restore();
  }

  /// Returns the top turf-surface Y coordinate on a [_drawFloatingCartoonIsland]
  /// at horizontal position [x], plus [embed] pixels so props sit flush in sand.
  static double _floatingIslandSurfaceY(
    double cx,
    double cy,
    double width,
    double x, {
    double embed = 5.0,
  }) {
    final double hw = width * 0.5;
    final double u = ((x - cx).abs() / hw).clamp(0.0, 1.0);
    // Exact quadratic Bezier Y from (0, -14) -> control (0.5*hw, -18) -> (hw, 4).
    final double localY =
        (1.0 - u) * (1.0 - u) * -14.0 + 2.0 * (1.0 - u) * u * -18.0 + u * u * 4.0;
    return cy + localY + embed;
  }

  static void _generateOcean(
    CanvasRenderingContext2D tCtx,
    CanvasRenderingContext2D bCtx,
    int w,
    int h,
    Random rng,
  ) {
    final double wf = w.toDouble();
    final double hf = h.toDouble();

    // 3 Large coral & sunken-ruin landmasses with narrower open water channels between them!
    final List<List<double>> islands = [
      [wf * 0.16, hf * 0.72, 600, 300],
      [wf * 0.50, hf * 0.73, 650, 290],
      [wf * 0.84, hf * 0.71, 600, 305],
    ];
    for (int i = 0; i < islands.length; i++) {
      final isl = islands[i];
      // Darker compacted silt under warm sandy gold seabed!
      _drawFloatingCartoonIsland(
        tCtx,
        cx: isl[0],
        cy: isl[1],
        width: isl[2],
        height: isl[3],
        rockTop: '#4c5c63',
        rockBottom: '#1c2c38',
        rockOutline: '#091521',
        turfTop: '#f5d27a',
        turfBottom: '#c7973e',
        turfOutline: '#6b4714',
      );
      // Weathered sunken stone brick courses embedded cleanly into the seabed.
      tCtx.save();
      tCtx.fillStyle = '#8fa3ad'.toJS;
      tCtx.strokeStyle = '#2d414d'.toJS;
      tCtx.lineWidth = 2.4;
      for (int b = -2; b <= 2; b++) {
        tCtx.fillRect(isl[0] + b * 48 - 20, isl[1] + 22, 42, 18);
        tCtx.strokeRect(isl[0] + b * 48 - 20, isl[1] + 22, 42, 18);
      }
      tCtx.restore();

      _drawBedrockBlock(
        bCtx,
        x: isl[0] - 110,
        y: isl[1] + 42,
        w: 220,
        h: 44,
        style: _BedrockStyle.coralBasalt,
      );
    }

    // Elevated reef ledges & sunken marble temple arches!
    final List<List<double>> ledges = [
      [wf * 0.25, hf * 0.36, 305, 105],
      [wf * 0.51, hf * 0.28, 325, 110],
      [wf * 0.77, hf * 0.37, 295, 102],
    ];
    for (final List<double> plat in ledges) {
      _drawFloatingCartoonIsland(
        tCtx,
        cx: plat[0],
        cy: plat[1],
        width: plat[2],
        height: plat[3],
        rockTop: '#4f6570',
        rockBottom: '#1e3240',
        rockOutline: '#0b1926',
        turfTop: '#f2ca6b',
        turfBottom: '#bf8b32',
        turfOutline: '#634112',
      );
    }

    double lowerSurfaceY(double x) {
      int bestIdx = 0;
      double bestDist = (x - islands[0][0]).abs();
      for (int i = 1; i < islands.length; i++) {
        final double d = (x - islands[i][0]).abs();
        if (d < bestDist) {
          bestDist = d;
          bestIdx = i;
        }
      }
      final List<double> isl = islands[bestIdx];
      return _floatingIslandSurfaceY(isl[0], isl[1], isl[2], x, embed: 6.0);
    }

    double ledgeSurfaceY(int ledgeIdx, double x) {
      final List<double> plat = ledges[ledgeIdx];
      return _floatingIslandSurfaceY(plat[0], plat[1], plat[2], x, embed: 5.0);
    }

    // Large richly detailed sunken pirate galleon shipwreck resting on the center reef!
    _drawOceanShipwreck(
        tCtx, wf * 0.50, lowerSurfaceY(wf * 0.50) + 6.0, 1.08);

    // Sunken ancient sea-king statue of seeded random size (larger by default) partially submerged IN the water channel!
    final double statueScale = 1.08 + rng.nextDouble() * 0.84;
    final double statueX = rng.nextBool() ? wf * 0.324 : wf * 0.676;
    final double statueTilt = (rng.nextDouble() - 0.5) * 0.18;
    _drawSunkenStatue(
      tCtx,
      statueX,
      hf + 4.0,
      statueScale,
      tilt: statueTilt,
      facingLeft: rng.nextBool(),
    );

    // Sunken ruins: broken marble fluted columns, amphorae, treasure chest, & lush coral reef!
    _drawMarbleColumnAndAmphora(
        tCtx, wf * 0.09, lowerSurfaceY(wf * 0.09), brokenTop: true, withAmphora: true);
    _drawMarbleColumnAndAmphora(
        tCtx, wf * 0.22, lowerSurfaceY(wf * 0.22), brokenTop: false, withAmphora: false);
    _drawMarbleColumnAndAmphora(
        tCtx, wf * 0.90, lowerSurfaceY(wf * 0.90), brokenTop: true, withAmphora: true);
    _drawTreasureChest(tCtx, wf * 0.78, lowerSurfaceY(wf * 0.78), 1.15);

    // Tall swaying kelp stalks & giant pearl clams with starfish!
    for (final List<double> k in [
      [wf * 0.05, 118.0],
      [wf * 0.26, 96.0],
      [wf * 0.41, 108.0],
      [wf * 0.59, 112.0],
      [wf * 0.74, 98.0],
      [wf * 0.94, 122.0],
    ]) {
      _drawKelpStalk(
          tCtx, k[0], lowerSurfaceY(k[0]) + 4.0, k[1], '#2ed988', '#094a2d');
    }
    _drawGiantClamAndStarfish(tCtx, wf * 0.14, lowerSurfaceY(wf * 0.14));
    _drawGiantClamAndStarfish(tCtx, wf * 0.85, lowerSurfaceY(wf * 0.85));

    // Rich multicolored corals across ALL lower & upper reef tiers!
    _drawCoralCluster(tCtx, wf * 0.07, lowerSurfaceY(wf * 0.07), '#ff6f91', '#59122d', 1.15);
    _drawCoralCluster(tCtx, wf * 0.18, lowerSurfaceY(wf * 0.18), '#c77dff', '#3c096c', 1.05, brainCoral: true);
    _drawCoralCluster(tCtx, wf * 0.28, lowerSurfaceY(wf * 0.28), '#ff914d', '#5e2306', 1.10);
    _drawCoralCluster(tCtx, wf * 0.37, lowerSurfaceY(wf * 0.37), '#ffd166', '#5c3c08', 1.05, brainCoral: true);
    _drawCoralCluster(tCtx, wf * 0.62, lowerSurfaceY(wf * 0.62), '#3ee8b5', '#0a4d3a', 1.20);
    _drawCoralCluster(tCtx, wf * 0.66, lowerSurfaceY(wf * 0.66), '#ff6f91', '#59122d', 0.95, brainCoral: true);
    _drawCoralCluster(tCtx, wf * 0.73, lowerSurfaceY(wf * 0.73), '#ff914d', '#5e2306', 1.05);
    _drawCoralCluster(tCtx, wf * 0.82, lowerSurfaceY(wf * 0.82), '#c77dff', '#3c096c', 1.10, brainCoral: true);
    _drawCoralCluster(tCtx, wf * 0.92, lowerSurfaceY(wf * 0.92), '#3ee8b5', '#0a4d3a', 1.05);

    // Upper coral reef ledges decorated with perched corals, octopus & pufferfish!
    _drawCoralCluster(tCtx, wf * 0.21, ledgeSurfaceY(0, wf * 0.21), '#3ee8b5', '#0a4d3a', 0.92);
    _drawCoralCluster(tCtx, wf * 0.29, ledgeSurfaceY(0, wf * 0.29), '#ff6f91', '#59122d', 0.88, brainCoral: true);
    _drawCartoonPufferfish(tCtx, wf * 0.25, hf * 0.26, 1.15, 0.4, facingLeft: false);

    _drawCoralCluster(tCtx, wf * 0.47, ledgeSurfaceY(1, wf * 0.47), '#ff914d', '#5e2306', 0.95);
    _drawCoralCluster(tCtx, wf * 0.55, ledgeSurfaceY(1, wf * 0.55), '#c77dff', '#3c096c', 0.90, brainCoral: true);
    _drawCartoonOctopus(
        tCtx, wf * 0.51, ledgeSurfaceY(1, wf * 0.51) - 24.0, 1.20, 0.6, '#ff5ca8', '#590d38');

    _drawCoralCluster(tCtx, wf * 0.73, ledgeSurfaceY(2, wf * 0.73), '#ffd166', '#5c3c08', 0.90, brainCoral: true);
    _drawCoralCluster(tCtx, wf * 0.81, ledgeSurfaceY(2, wf * 0.81), '#3ee8b5', '#0a4d3a', 0.92);
    // Ocean Easter Eggs: sunken "NO FISHING" sign + yellow toy submarine + message bottle!
    _drawOceanSetpieces(tCtx, lowerSurfaceY, wf);
    _drawEasterEggSign(
      tCtx,
      wf * 0.34,
      lowerSurfaceY(wf * 0.34) + 2,
      'NO FISHING',
      tilt: -0.10,
      bg: '#bae6fd',
      border: '#0c4a6e',
      textColor: '#0369a1',
    );
    tCtx.save();
    final double subX = wf * 0.64;
    final double subY = lowerSurfaceY(subX) - 6;
    tCtx.translate(subX, subY);
    tCtx.rotate(0.22);
    tCtx.fillStyle = '#facc15'.toJS;
    tCtx.strokeStyle = '#713f12'.toJS;
    tCtx.lineWidth = 2.0;
    tCtx.beginPath();
    tCtx.ellipse(0, 0, 18, 9, 0, 0, pi * 2.0);
    tCtx.fill();
    tCtx.stroke();
    tCtx.fillRect(-4, -15, 8, 7);
    tCtx.strokeRect(-4, -15, 8, 7);
    tCtx.fillStyle = '#38bdf8'.toJS;
    tCtx.beginPath();
    tCtx.arc(-5, 0, 3, 0, pi * 2.0);
    tCtx.arc(5, 0, 3, 0, pi * 2.0);
    tCtx.fill();
    tCtx.restore();
  }

  static void _drawPreviewOcean(CanvasRenderingContext2D ctx, double w, double h) {
    final double islCx = w * 0.50;
    final double islCy = h * 0.68;
    final double islW = w * 0.78;
    _drawFloatingCartoonIsland(
      ctx,
      cx: islCx,
      cy: islCy,
      width: islW,
      height: h * 0.30,
      rockTop: '#4c5c63',
      rockBottom: '#1c2c38',
      rockOutline: '#091521',
      turfTop: '#f5d27a',
      turfBottom: '#c7973e',
      turfOutline: '#6b4714',
    );
    double previewSurfaceY(double x) =>
        _floatingIslandSurfaceY(islCx, islCy, islW, x, embed: 3.0);
    _drawCoralCluster(ctx, w * 0.18, previewSurfaceY(w * 0.18), '#ff6f91', '#59122d', 0.44);
    _drawCoralCluster(ctx, w * 0.30, previewSurfaceY(w * 0.30), '#c77dff', '#3c096c', 0.38, brainCoral: true);
    _drawCoralCluster(ctx, w * 0.72, previewSurfaceY(w * 0.72), '#ff914d', '#5e2306', 0.40);
    _drawCoralCluster(ctx, w * 0.82, previewSurfaceY(w * 0.82), '#3ee8b5', '#0a4d3a', 0.42, brainCoral: true);
    _drawOceanShipwreck(ctx, w * 0.50, previewSurfaceY(w * 0.50) + 2.0, 0.25);
    drawCartoonWhale(ctx, w * 0.54, h * 0.16, 0.44, 1.2, facingLeft: true);
    _drawCartoonOctopus(ctx, w * 0.28, h * 0.35, 0.56, 0.5, '#ff5ca8', '#590d38');
    _drawCartoonPufferfish(ctx, w * 0.78, h * 0.36, 0.56, 0.4, facingLeft: true);
    _drawSunkenStatue(ctx, w * 0.12, h + 2.0, 0.48, tilt: -0.06, facingLeft: false);
    drawOceanWater(ctx, w, h, 1.2, detailScale: 1.0);
  }

  // =========================================================================
  // 10. DESERT / PYRAMID / SPHINX / MUMMIES (2704x900, +30% WIDER)
  // =========================================================================

  static void _drawObelisk(
    CanvasRenderingContext2D ctx,
    double x,
    double baseY,
    double height,
  ) {
    ctx.save();
    ctx.translate(x, baseY);
    final double wBot = height * 0.24;
    final double wTop = height * 0.14;
    final CanvasGradient sandstone = ctx.createLinearGradient(-wBot * 0.5, 0, wBot * 0.5, 0);
    sandstone.addColorStop(0.0, '#f3d08a');
    sandstone.addColorStop(1.0, '#c69348');
    ctx.fillStyle = sandstone;
    ctx.strokeStyle = '#522c0c'.toJS;
    ctx.lineWidth = 3.2;
    ctx.beginPath();
    ctx.moveTo(-wBot * 0.5, 0);
    ctx.lineTo(-wTop * 0.5, -height * 0.84);
    ctx.lineTo(0, -height);
    ctx.lineTo(wTop * 0.5, -height * 0.84);
    ctx.lineTo(wBot * 0.5, 0);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Gleaming golden pyramidion cap!
    ctx.fillStyle = '#facc15'.toJS;
    ctx.beginPath();
    ctx.moveTo(-wTop * 0.5, -height * 0.84);
    ctx.lineTo(0, -height);
    ctx.lineTo(wTop * 0.5, -height * 0.84);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Turquoise & terracotta hieroglyph inlays!
    ctx.fillStyle = '#24a8b8'.toJS;
    ctx.fillRect(-wTop * 0.35, -height * 0.72, wTop * 0.70, 8);
    ctx.fillStyle = '#b84e24'.toJS;
    for (double hy = -height * 0.58; hy < -18.0; hy += 18.0) {
      ctx.fillRect(-4, hy, 8, 9);
    }
    ctx.restore();
  }

  static void _drawDesertPyramid(
    CanvasRenderingContext2D ctx,
    double x,
    double baseY,
    double halfW,
    double peakY, {
    int stoneCourses = 8,
    bool hasCapstone = true,
  }) {
    ctx.save();
    final CanvasGradient pyrGrad =
        ctx.createLinearGradient(x - halfW, peakY, x + halfW, baseY);
    pyrGrad.addColorStop(0.0, '#ffe896');
    pyrGrad.addColorStop(0.55, '#dfa046');
    pyrGrad.addColorStop(1.0, '#a66220');
    ctx.fillStyle = pyrGrad;
    ctx.strokeStyle = '#4a2408'.toJS;
    ctx.lineWidth = 4.2;
    ctx.beginPath();
    ctx.moveTo(x, peakY);
    ctx.lineTo(x + halfW, baseY);
    ctx.lineTo(x - halfW, baseY);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    ctx.strokeStyle = 'rgba(74, 36, 8, 0.28)'.toJS;
    ctx.lineWidth = 2.0;
    for (int stepRow = 1; stepRow <= stoneCourses; stepRow++) {
      final double u = stepRow / (stoneCourses + 1);
      final double sy = peakY + (baseY - peakY) * u;
      final double sx = halfW * u;
      ctx.beginPath();
      ctx.moveTo(x - sx, sy);
      ctx.lineTo(x + sx, sy);
      ctx.stroke();
    }

    if (hasCapstone) {
      final double capFrac = 0.16;
      ctx.fillStyle = '#ffd54f'.toJS;
      ctx.strokeStyle = '#4a2408'.toJS;
      ctx.beginPath();
      ctx.moveTo(x, peakY);
      ctx.lineTo(x + halfW * capFrac, peakY + (baseY - peakY) * capFrac);
      ctx.lineTo(x - halfW * capFrac, peakY + (baseY - peakY) * capFrac);
      ctx.closePath();
      ctx.fill();
      ctx.stroke();
    }

    final double doorW = max(34.0, halfW * 0.22);
    final double doorH = max(36.0, (baseY - peakY) * 0.16);
    ctx.fillStyle = '#522c0c'.toJS;
    ctx.fillRect(x - doorW * 0.5, baseY - doorH, doorW, doorH);
    ctx.fillStyle = '#24a8b8'.toJS;
    ctx.fillRect(x - doorW * 0.58, baseY - doorH - 10, doorW * 1.16, 10);
    ctx.restore();
  }

  /// Draws the torchlit royal tomb chamber & enthroned Golden Pharaoh inside
  /// the Great Pyramid, anchored at bottom-center ([x], [chamberBottomY]).
  static void _drawDesertPharaohChamber(
    CanvasRenderingContext2D ctx,
    double x,
    double chamberBottomY,
  ) {
    ctx.save();
    ctx.translate(x, chamberBottomY);

    // Ornate carved sandstone, lapis-blue & gold chamber frame.
    ctx.fillStyle = '#1d5bb8'.toJS;
    ctx.strokeStyle = '#3b1c06'.toJS;
    ctx.lineWidth = 3.5;
    ctx.beginPath();
    ctx.roundRect(-88, -138, 176, 138, 10.0.toJS);
    ctx.fill();
    ctx.stroke();

    // Inner torchlit burial room with warm amber glow.
    final CanvasGradient glow = ctx.createRadialGradient(0, -68, 10, 0, -68, 96);
    glow.addColorStop(0.0, '#854d16');
    glow.addColorStop(0.55, '#4a230a');
    glow.addColorStop(1.0, '#210e04');
    ctx.fillStyle = glow;
    ctx.strokeStyle = '#ffd166'.toJS;
    ctx.lineWidth = 2.6;
    ctx.beginPath();
    ctx.roundRect(-78, -128, 156, 120, 7.0.toJS);
    ctx.fill();
    ctx.stroke();

    // Winged sun-disc emblem centered atop the tomb lintel.
    ctx.fillStyle = '#ffd166'.toJS;
    ctx.strokeStyle = '#4a2408'.toJS;
    ctx.lineWidth = 1.6;
    ctx.beginPath();
    ctx.moveTo(-28, -133);
    ctx.quadraticCurveTo(-12, -138, 0, -131);
    ctx.quadraticCurveTo(12, -138, 28, -133);
    ctx.quadraticCurveTo(12, -127, 0, -131);
    ctx.quadraticCurveTo(-12, -127, -28, -133);
    ctx.fill();
    ctx.beginPath();
    ctx.arc(0, -132, 5.0, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();

    // Twin flaming brass wall sconces flanking the Pharaoh.
    for (final double tx in const [-58.0, 58.0]) {
      ctx.fillStyle = '#d97706'.toJS;
      ctx.fillRect(tx - 3, -72, 6, 18);
      ctx.fillStyle = '#ff6b00'.toJS;
      ctx.beginPath();
      ctx.ellipse(tx, -80, 6.5, 10.0, 0, 0, pi * 2.0);
      ctx.fill();
      ctx.fillStyle = '#fff176'.toJS;
      ctx.beginPath();
      ctx.ellipse(tx, -78, 3.2, 5.8, 0, 0, pi * 2.0);
      ctx.fill();
    }

    // Golden canopic jars on the chamber floor beside the Pharaoh.
    for (final double jx in const [-44.0, 44.0]) {
      ctx.fillStyle = '#f59e0b'.toJS;
      ctx.strokeStyle = '#4a2408'.toJS;
      ctx.lineWidth = 1.8;
      ctx.beginPath();
      ctx.roundRect(jx - 7, -28, 14, 20, 4.0.toJS);
      ctx.fill();
      ctx.stroke();
      ctx.fillStyle = '#ffd54f'.toJS;
      ctx.beginPath();
      ctx.arc(jx, -31, 5.0, 0, pi * 2.0);
      ctx.fill();
      ctx.stroke();
    }

    // Royal Golden Pharaoh standing in the center of the tomb chamber!
    // Golden base plinth & crisp pleated royal linen skirt.
    ctx.fillStyle = '#d97706'.toJS;
    ctx.strokeStyle = '#3b1c06'.toJS;
    ctx.lineWidth = 2.2;
    ctx.fillRect(-24, -14, 48, 8);
    ctx.strokeRect(-24, -14, 48, 8);

    ctx.fillStyle = '#fef3c7'.toJS;
    ctx.beginPath();
    ctx.moveTo(-16, -54);
    ctx.lineTo(16, -54);
    ctx.lineTo(19, -14);
    ctx.lineTo(-19, -14);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    // Gold belt & royal sash apron.
    ctx.fillStyle = '#facc15'.toJS;
    ctx.fillRect(-17, -55, 34, 7);
    ctx.strokeRect(-17, -55, 34, 7);
    ctx.fillRect(-5, -48, 10, 34);
    ctx.strokeRect(-5, -48, 10, 34);

    // Bronze upper torso + jeweled turquoise-and-gold Usekh collar.
    ctx.fillStyle = '#c68642'.toJS;
    ctx.fillRect(-15, -76, 30, 22);
    ctx.strokeRect(-15, -76, 30, 22);
    ctx.fillStyle = '#22d3ee'.toJS;
    ctx.beginPath();
    ctx.arc(0, -76, 17, 0, pi);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    ctx.strokeStyle = '#facc15'.toJS;
    ctx.lineWidth = 2.0;
    ctx.beginPath();
    ctx.arc(0, -76, 12, 0.15, pi - 0.15);
    ctx.stroke();

    // Crossed Pharaoh arms holding golden Crook & Flail!
    ctx.strokeStyle = '#facc15'.toJS;
    ctx.lineWidth = 3.2;
    ctx.lineCap = 'round';
    ctx.beginPath();
    ctx.moveTo(-11, -54);
    ctx.lineTo(10, -78);
    ctx.arc(13, -78, 4.5, pi, 0.2);
    ctx.moveTo(11, -54);
    ctx.lineTo(-10, -78);
    ctx.lineTo(-15, -70);
    ctx.stroke();

    // Blue-and-gold striped Nemes headdress with lappets over shoulders.
    ctx.fillStyle = '#1d4ed8'.toJS;
    ctx.strokeStyle = '#1e1b4b'.toJS;
    ctx.lineWidth = 2.2;
    ctx.beginPath();
    ctx.moveTo(-22, -74);
    ctx.quadraticCurveTo(-24, -108, 0, -110);
    ctx.quadraticCurveTo(24, -108, 22, -74);
    ctx.lineTo(14, -70);
    ctx.lineTo(11, -94);
    ctx.lineTo(-11, -94);
    ctx.lineTo(-14, -70);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    ctx.strokeStyle = '#facc15'.toJS;
    ctx.lineWidth = 2.0;
    for (final double sy in const [-102.0, -95.0, -87.0]) {
      ctx.beginPath();
      ctx.moveTo(-19, sy);
      ctx.lineTo(19, sy);
      ctx.stroke();
    }

    // Sun-kissed Pharaoh face, kohl eyes, braided false beard & cobra uraeus.
    ctx.fillStyle = '#c68642'.toJS;
    ctx.strokeStyle = '#3b1c06'.toJS;
    ctx.lineWidth = 2.0;
    ctx.beginPath();
    ctx.arc(0, -91, 11.5, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    // Ceremonial striped Pharaoh false beard.
    ctx.fillStyle = '#1e293b'.toJS;
    ctx.fillRect(-3.5, -80, 7, 13);
    ctx.strokeRect(-3.5, -80, 7, 13);
    // Kohl-lined cartoon eyes.
    ctx.fillStyle = '#ffffff'.toJS;
    ctx.beginPath();
    ctx.ellipse(-4.5, -92, 3.0, 2.0, 0, 0, pi * 2.0);
    ctx.ellipse(4.5, -92, 3.0, 2.0, 0, 0, pi * 2.0);
    ctx.fill();
    ctx.fillStyle = '#0f172a'.toJS;
    ctx.beginPath();
    ctx.arc(-4.5, -92, 1.3, 0, pi * 2.0);
    ctx.arc(4.5, -92, 1.3, 0, pi * 2.0);
    ctx.fill();
    // Golden cobra uraeus crest on the Pharaoh's brow!
    ctx.fillStyle = '#facc15'.toJS;
    ctx.strokeStyle = '#4a2408'.toJS;
    ctx.lineWidth = 1.4;
    ctx.beginPath();
    ctx.arc(0, -104, 3.6, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();

    ctx.restore();
  }

  static void _drawDesertCamelWithPrimate(
    CanvasRenderingContext2D ctx,
    double x,
    double baseY,
    double scale, {
    bool facingLeft = false,
  }) {
    ctx.save();
    ctx.translate(x, baseY);
    ctx.scale(scale * (facingLeft ? -1.0 : 1.0), scale);

    // 4 Spindly cartoon legs!
    ctx.strokeStyle = '#4a2408'.toJS;
    ctx.lineWidth = 9.0;
    ctx.lineCap = 'round';
    for (final double lx in [-24.0, -14.0, 14.0, 24.0]) {
      ctx.strokeStyle = '#4a2408'.toJS;
      ctx.lineWidth = 9.0;
      ctx.beginPath();
      ctx.moveTo(lx, -28);
      ctx.lineTo(lx + (lx.abs() > 20 ? 3 : -2), 0);
      ctx.stroke();
      ctx.strokeStyle = '#d99b43'.toJS;
      ctx.lineWidth = 5.0;
      ctx.stroke();
    }

    // Plump sandy body + two cartoon humps!
    ctx.fillStyle = '#e0a54b'.toJS;
    ctx.strokeStyle = '#4a2408'.toJS;
    ctx.lineWidth = 3.2;
    ctx.beginPath();
    ctx.ellipse(0, -38, 36, 18, 0, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    // Twin humps.
    ctx.beginPath();
    ctx.arc(-14, -52, 13, pi, 0);
    ctx.arc(10, -52, 13, pi, 0);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Red-and-gold woven saddle blanket!
    ctx.fillStyle = '#d63031'.toJS;
    ctx.fillRect(-16, -48, 28, 16);
    ctx.strokeRect(-16, -48, 28, 16);
    ctx.fillStyle = '#ffd166'.toJS;
    ctx.fillRect(-16, -37, 28, 4);

    // Sweeping camel neck & head with cheerful pirate bandana!
    ctx.strokeStyle = '#4a2408'.toJS;
    ctx.lineWidth = 14.0;
    ctx.beginPath();
    ctx.moveTo(28, -36);
    ctx.quadraticCurveTo(44, -40, 44, -68);
    ctx.stroke();
    ctx.strokeStyle = '#e0a54b'.toJS;
    ctx.lineWidth = 9.0;
    ctx.stroke();

    ctx.fillStyle = '#e8b35e'.toJS;
    ctx.strokeStyle = '#4a2408'.toJS;
    ctx.lineWidth = 3.0;
    ctx.beginPath();
    ctx.ellipse(50, -70, 14, 9, 0.1, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    // Pirate red head bandana & eye!
    ctx.fillStyle = '#d63031'.toJS;
    ctx.beginPath();
    ctx.arc(46, -74, 9, pi, 0);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#ffffff'.toJS;
    ctx.beginPath();
    ctx.arc(52, -71, 3.0, 0, pi * 2.0);
    ctx.fill();
    ctx.fillStyle = '#0f172a'.toJS;
    ctx.beginPath();
    ctx.arc(53, -71, 1.5, 0, pi * 2.0);
    ctx.fill();

    // Cute desert primate / monkey perched cheerfully between the camel's humps!
    ctx.save();
    ctx.translate(-2, -62);
    ctx.fillStyle = '#7c4a26'.toJS;
    ctx.strokeStyle = '#2e1607'.toJS;
    ctx.lineWidth = 2.4;
    ctx.beginPath();
    ctx.ellipse(0, 0, 9, 10, 0, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.beginPath();
    ctx.arc(1, -13, 8, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    //Tan monkey face & curled tail.
    ctx.fillStyle = '#f2c18d'.toJS;
    ctx.beginPath();
    ctx.ellipse(2, -12, 5.5, 5.0, 0, 0, pi * 2.0);
    ctx.fill();
    ctx.strokeStyle = '#7c4a26'.toJS;
    ctx.lineWidth = 3.2;
    ctx.beginPath();
    ctx.moveTo(-7, 2);
    ctx.quadraticCurveTo(-18, -6, -15, -18);
    ctx.stroke();
    ctx.restore();

    ctx.restore();
  }

  /// Draws a richly sculpted Great Sphinx with lion haunches, extended paws,
  /// striped lapis-and-gold Nemes headdress, uraeus cobra, carved masonry, and
  /// Dream Stele tablet, anchored at ([x], [baseY]).
  static void _drawDesertSphinx(
    CanvasRenderingContext2D ctx,
    double x,
    double baseY,
    double scale,
  ) {
    ctx.save();
    ctx.translate(x, baseY);
    ctx.scale(scale, scale);

    // Carved sandstone pedestal plinth buried in the desert dune.
    final CanvasGradient plinthGrad =
        ctx.createLinearGradient(-136, -12, 98, 22);
    plinthGrad.addColorStop(0.0, '#eab668');
    plinthGrad.addColorStop(0.65, '#c9853b');
    plinthGrad.addColorStop(1.0, '#99581c');
    ctx.fillStyle = plinthGrad;
    ctx.strokeStyle = '#4a2408'.toJS;
    ctx.lineWidth = 3.6;
    ctx.beginPath();
    ctx.roundRect(-134, -8, 232, 30, 8.0.toJS);
    ctx.fill();
    ctx.stroke();

    // Sandstone body gradient for recumbent lion torso & haunches.
    final CanvasGradient stoneGrad =
        ctx.createLinearGradient(-110, -120, 96, 8);
    stoneGrad.addColorStop(0.0, '#ffdf91');
    stoneGrad.addColorStop(0.50, '#dfa048');
    stoneGrad.addColorStop(1.0, '#a66220');

    // Curled lion tail wrapping along the right hind flank!
    ctx.strokeStyle = '#4a2408'.toJS;
    ctx.lineWidth = 10.0;
    ctx.lineCap = 'round';
    ctx.beginPath();
    ctx.moveTo(86, -18);
    ctx.quadraticCurveTo(108, -32, 94, -56);
    ctx.stroke();
    ctx.strokeStyle = '#d4903d'.toJS;
    ctx.lineWidth = 5.4;
    ctx.stroke();
    ctx.fillStyle = '#a66220'.toJS;
    ctx.strokeStyle = '#4a2408'.toJS;
    ctx.lineWidth = 2.2;
    ctx.beginPath();
    ctx.ellipse(93, -58, 6.0, 4.5, -0.5, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();

    // Sculpted lion back, raised shoulders & rear haunch curve!
    ctx.fillStyle = stoneGrad;
    ctx.strokeStyle = '#4a2408'.toJS;
    ctx.lineWidth = 3.6;
    ctx.beginPath();
    ctx.moveTo(-88, -6);
    ctx.quadraticCurveTo(-88, -66, -48, -68);
    ctx.quadraticCurveTo(4, -56, 56, -64);
    ctx.quadraticCurveTo(96, -64, 92, -6);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Carved rear haunch crease & weathered limestone block masonry lines!
    ctx.strokeStyle = 'rgba(74, 36, 8, 0.34)'.toJS;
    ctx.lineWidth = 2.2;
    ctx.beginPath();
    ctx.arc(62, -26, 26, -2.5, -0.2);
    ctx.stroke();
    for (final double my in const [-48.0, -32.0, -18.0]) {
      ctx.beginPath();
      ctx.moveTo(-42, my);
      ctx.lineTo(84, my);
      ctx.stroke();
    }
    for (final List<double> seam in const [
      [-10.0, -48.0, -10.0, -32.0],
      [28.0, -48.0, 28.0, -32.0],
      [10.0, -32.0, 10.0, -18.0],
      [48.0, -32.0, 48.0, -18.0],
      [-26.0, -18.0, -26.0, -6.0],
    ]) {
      ctx.beginPath();
      ctx.moveTo(seam[0], seam[1]);
      ctx.lineTo(seam[2], seam[3]);
      ctx.stroke();
    }

    // Far front lion paw + near giant outstretched lion paw!
    for (final List<double> paw in const [
      [-132.0, -20.0, 62.0, 18.0],
      [-124.0, -12.0, 74.0, 22.0],
    ]) {
      ctx.fillStyle = stoneGrad;
      ctx.strokeStyle = '#4a2408'.toJS;
      ctx.lineWidth = 3.0;
      ctx.beginPath();
      ctx.roundRect(paw[0], paw[1], paw[2], paw[3], 9.0.toJS);
      ctx.fill();
      ctx.stroke();
      // Chiseled lion toe joints at front edge of paw.
      ctx.strokeStyle = '#4a2408'.toJS;
      ctx.lineWidth = 1.8;
      for (final double ty in [paw[1] + 6, paw[1] + 12]) {
        ctx.beginPath();
        ctx.moveTo(paw[0] + 2, ty);
        ctx.lineTo(paw[0] + 14, ty);
        ctx.stroke();
      }
    }

    // Carved Dream Stele hieroglyph tablet between the giant front paws!
    ctx.fillStyle = '#c8873c'.toJS;
    ctx.strokeStyle = '#4a2408'.toJS;
    ctx.lineWidth = 2.4;
    ctx.beginPath();
    ctx.roundRect(-90, -34, 24, 30, 8.0.toJS);
    ctx.fill();
    ctx.stroke();
    ctx.strokeStyle = '#24a8b8'.toJS;
    ctx.lineWidth = 1.6;
    ctx.beginPath();
    ctx.moveTo(-84, -24);
    ctx.lineTo(-72, -24);
    ctx.moveTo(-84, -18);
    ctx.lineTo(-72, -18);
    ctx.moveTo(-84, -12);
    ctx.lineTo(-72, -12);
    ctx.stroke();

    // Royal blue-and-gold striped Nemes headdress wings & chest lappets!
    ctx.fillStyle = '#1d5bb8'.toJS;
    ctx.strokeStyle = '#1e1b4b'.toJS;
    ctx.lineWidth = 3.2;
    ctx.beginPath();
    ctx.moveTo(-98, -74);
    ctx.quadraticCurveTo(-104, -118, -62, -122);
    ctx.quadraticCurveTo(-22, -118, -26, -70);
    ctx.lineTo(-34, -44);
    ctx.lineTo(-50, -44);
    ctx.lineTo(-52, -62);
    ctx.lineTo(-76, -62);
    ctx.lineTo(-78, -44);
    ctx.lineTo(-92, -44);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Alternating golden sandstone stripes across the Nemes headdress!
    ctx.strokeStyle = '#ffd166'.toJS;
    ctx.lineWidth = 2.6;
    for (final double sy in const [-111.0, -101.0, -91.0, -81.0]) {
      ctx.beginPath();
      ctx.moveTo(-94, sy);
      ctx.lineTo(-30, sy);
      ctx.stroke();
    }
    for (final double ly in const [-68.0, -58.0, -50.0]) {
      ctx.beginPath();
      ctx.moveTo(-92, ly);
      ctx.lineTo(-80, ly);
      ctx.moveTo(-48, ly);
      ctx.lineTo(-36, ly);
      ctx.stroke();
    }

    // Jeweled turquoise-and-gold Usekh collar across chest below chin.
    ctx.fillStyle = '#24a8b8'.toJS;
    ctx.strokeStyle = '#4a2408'.toJS;
    ctx.lineWidth = 2.2;
    ctx.beginPath();
    ctx.arc(-64, -64, 18, 0.1, pi - 0.1);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Chiseled Sandstone Sphinx Face!
    final CanvasGradient faceGrad =
        ctx.createLinearGradient(-84, -108, -44, -64);
    faceGrad.addColorStop(0.0, '#ffe39c');
    faceGrad.addColorStop(0.65, '#e8ad4a');
    faceGrad.addColorStop(1.0, '#ba7628');
    ctx.fillStyle = faceGrad;
    ctx.strokeStyle = '#4a2408'.toJS;
    ctx.lineWidth = 3.0;
    ctx.beginPath();
    ctx.ellipse(-64, -85, 22, 23, 0, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();

    // Carved brow ridge, kohl eyes, broken sandstone nose scar & serene mouth!
    ctx.strokeStyle = '#4a2408'.toJS;
    ctx.lineWidth = 2.4;
    ctx.beginPath();
    ctx.moveTo(-80, -93);
    ctx.quadraticCurveTo(-73, -96, -67, -92);
    ctx.moveTo(-61, -92);
    ctx.quadraticCurveTo(-55, -96, -48, -93);
    ctx.stroke();
    ctx.fillStyle = '#ffffff'.toJS;
    ctx.beginPath();
    ctx.ellipse(-73, -89, 4.2, 2.6, 0, 0, pi * 2.0);
    ctx.ellipse(-55, -89, 4.2, 2.6, 0, 0, pi * 2.0);
    ctx.fill();
    ctx.fillStyle = '#1e293b'.toJS;
    ctx.beginPath();
    ctx.arc(-74, -89, 1.8, 0, pi * 2.0);
    ctx.arc(-56, -89, 1.8, 0, pi * 2.0);
    ctx.fill();
    // Iconic weathered broken-nose chisel notch + calm carved lips.
    ctx.fillStyle = '#a86420'.toJS;
    ctx.beginPath();
    ctx.moveTo(-68, -87);
    ctx.lineTo(-63, -87);
    ctx.lineTo(-62, -79);
    ctx.lineTo(-69, -79);
    ctx.closePath();
    ctx.fill();
    ctx.strokeStyle = '#4a2408'.toJS;
    ctx.lineWidth = 2.0;
    ctx.beginPath();
    ctx.moveTo(-72, -73);
    ctx.quadraticCurveTo(-64, -71, -56, -73);
    ctx.stroke();

    // Braided stone Pharaoh beard under the chin.
    ctx.fillStyle = '#1d5bb8'.toJS;
    ctx.strokeStyle = '#4a2408'.toJS;
    ctx.lineWidth = 2.0;
    ctx.fillRect(-68, -64, 8, 15);
    ctx.strokeRect(-68, -64, 8, 15);

    // Rearing Golden Cobra Uraeus crest centered on the headdress!
    ctx.fillStyle = '#facc15'.toJS;
    ctx.strokeStyle = '#4a2408'.toJS;
    ctx.lineWidth = 2.0;
    ctx.beginPath();
    ctx.ellipse(-64, -112, 4.5, 7.5, 0, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.beginPath();
    ctx.arc(-66, -120, 4.2, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();

    ctx.restore();
  }

  /// Computes the deterministic world-space bounds of the Pharaoh's tomb
  /// chamber inside the central Great Pyramid for [WorldThemeId.desert].
  static ({
    double left,
    double top,
    double right,
    double bottom,
    double centerX,
    double bottomY,
  }) computeDesertPharaohTombBounds(int w, int h, int seed) {
    const int step = 20;
    final double hf = h.toDouble();
    final List<double> heights = _buildHeightfield(
      w,
      hf * 0.70,
      78.0,
      Random(seed),
      step: step,
      edgeDrop: 40.0,
      minY: hf * 0.52,
      maxY: hf * 0.80,
    );
    final double pyrX = w * 0.50;
    final double pyrBaseY = _sampleHeight(heights, pyrX, step) + 26.0;
    final double chamberBottomY = pyrBaseY - 106.0;
    return (
      left: pyrX - 78.0,
      top: chamberBottomY - 128.0,
      right: pyrX + 78.0,
      bottom: chamberBottomY - 8.0,
      centerX: pyrX,
      bottomY: chamberBottomY - 8.0,
    );
  }

  /// Returns the world-space bounding box of the giant center pumpkin in the
  /// Spooky world (`WorldThemeId.spooky`) for the given dimensions and seed,
  /// plus the spawn anchor (`centerX`, `bottomY`) for the Pumpkin Skeleton.
  static ({
    double left,
    double top,
    double right,
    double bottom,
    double centerX,
    double bottomY,
  }) computeSpookyGiantPumpkinBounds(int w, int h, int seed) {
    const int step = 20;
    final List<double> heights = _buildHeightfield(
      w,
      h * 0.68,
      95.0,
      Random(seed),
      step: step,
      edgeDrop: 90.0,
    );
    final double giantPumpX = w * 0.50;
    final double giantPumpY = _sampleHeight(heights, giantPumpX, step) + 4.0;
    return (
      left: giantPumpX - 68.0,
      top: giantPumpY - 96.0,
      right: giantPumpX + 68.0,
      bottom: giantPumpY + 8.0,
      centerX: giantPumpX,
      bottomY: giantPumpY,
    );
  }

  /// Returns the world-space bounding box of the central wooden toy train in
  /// Toy Land (`WorldThemeId.toyland`) for the given dimensions and seed, plus
  /// the spawn anchor (`centerX`, `bottomY`) for the Giant Teddy Bear.
  static ({
    double left,
    double top,
    double right,
    double bottom,
    double centerX,
    double bottomY,
  }) computeToylandTrainBounds(int w, int h, int seed) {
    const int step = 20;
    final List<double> heights = _buildHeightfield(
      w,
      h * 0.69,
      86.0,
      Random(seed),
      step: step,
      edgeDrop: 68.0,
      minY: 500.0,
      maxY: 752.0,
    );
    final double trainCenterX = w * 0.50;
    final double trainY = _sampleHeight(heights, trainCenterX, step) + 6.0;
    return (
      left: trainCenterX - 110.0,
      top: trainY - 140.0,
      right: trainCenterX + 100.0,
      bottom: trainY - 18.0,
      centerX: trainCenterX,
      bottomY: trainY - 18.0,
    );
  }

  /// Draws the Ancient Jungle Tree doodad on the mid-canopy island (`WorldThemeId.jungle`).
  static void _drawAncientJungleTree(
      CanvasRenderingContext2D ctx, double cx, double baseY) {
    ctx.save();
    ctx.translate(cx, baseY);

    // Spreading roots & gnarled mahogany trunk.
    ctx.fillStyle = '#5c3a21'.toJS;
    ctx.strokeStyle = '#241409'.toJS;
    ctx.lineWidth = 2.4;
    ctx.beginPath();
    ctx.moveTo(-28, 8);
    ctx.quadraticCurveTo(-18, -14, -15, -62);
    ctx.lineTo(15, -62);
    ctx.quadraticCurveTo(18, -14, 28, 8);
    ctx.quadraticCurveTo(8, 2, 0, 7);
    ctx.quadraticCurveTo(-8, 2, -28, 8);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Bark ridges & moss patches.
    ctx.strokeStyle = '#3b2312'.toJS;
    ctx.lineWidth = 1.6;
    for (final double rx in const [-7.0, 2.0, 9.0]) {
      ctx.beginPath();
      ctx.moveTo(rx, -4);
      ctx.lineTo(rx - 1.5, -52);
      ctx.stroke();
    }

    // Hollow dark bark face with glowing amber spirit eyes.
    ctx.fillStyle = '#1d1007'.toJS;
    ctx.beginPath();
    ctx.ellipse(0, -34, 9, 12, 0, 0, pi * 2);
    ctx.fill();
    ctx.fillStyle = '#fbbf24'.toJS;
    ctx.beginPath();
    ctx.arc(-4.0, -36, 2.4, 0, pi * 2);
    ctx.arc(4.0, -36, 2.4, 0, pi * 2);
    ctx.fill();

    // Lush multi-lobed emerald canopy.
    for (final List<double> lobe in const [
      [-26.0, -72.0, 22.0],
      [26.0, -72.0, 22.0],
      [-14.0, -90.0, 24.0],
      [14.0, -90.0, 24.0],
      [0.0, -78.0, 28.0],
    ]) {
      ctx.fillStyle = '#1e7e34'.toJS;
      ctx.strokeStyle = '#0c3b17'.toJS;
      ctx.lineWidth = 2.2;
      ctx.beginPath();
      ctx.arc(lobe[0], lobe[1], lobe[2], 0, pi * 2);
      ctx.fill();
      ctx.stroke();
      ctx.fillStyle = '#38b24d'.toJS;
      ctx.beginPath();
      ctx.arc(lobe[0] - 4, lobe[1] - 4, lobe[2] * 0.58, 0, pi * 2);
      ctx.fill();
    }

    ctx.restore();
  }

  /// Returns the world-space bounding box of the Ancient Jungle Tree doodad on
  /// `midLedges[0]` (`WorldThemeId.jungle`), plus its spawn anchor.
  static ({
    double left,
    double top,
    double right,
    double bottom,
    double centerX,
    double bottomY,
  }) computeJungleTreeBounds(int w, int h, int seed) {
    final double treeX = w * 0.36;
    final double treeBaseY = h * 0.43 - 33.0;
    return (
      left: treeX - 48.0,
      top: treeBaseY - 114.0,
      right: treeX + 48.0,
      bottom: treeBaseY - 4.0,
      centerX: treeX,
      bottomY: treeBaseY,
    );
  }

  /// Returns the world-space bounding box of the towering T-Rex fossil
  /// skeleton on the left ridge of the Volcano world (`WorldThemeId.volcano`),
  /// plus its spawn anchor (`centerX`, `bottomY`).
  static ({
    double left,
    double top,
    double right,
    double bottom,
    double centerX,
    double bottomY,
  }) computeVolcanoTRexBounds(int w, int h, int seed) {
    const int step = 20;
    final List<double> heights = _buildHeightfield(
      w,
      h * 0.62,
      115.0,
      Random(seed),
      step: step,
      edgeDrop: 95.0,
    );
    for (int i = 0; i < heights.length; i++) {
      final double u = (i * step) / w;
      final double dCenter = (u - 0.5).abs();
      if (dCenter < 0.12) {
        heights[i] += (1.0 - dCenter / 0.12) * 155.0;
      } else if (dCenter < 0.28) {
        heights[i] -= sin(((dCenter - 0.12) / 0.16) * pi) * 145.0;
      }
      heights[i] = heights[i].clamp(210.0, h - 105.0);
    }
    final double trexX = w * 0.23;
    final double trexGroundY = _sampleHeight(heights, trexX, step) + 8.0;
    return (
      left: trexX - 115.0,
      top: trexGroundY - 155.0,
      right: trexX + 95.0,
      bottom: trexGroundY - 4.0,
      centerX: trexX,
      bottomY: trexGroundY,
    );
  }

  /// Returns the world-space bounding box of the "DENTIST CLOSED" sign in
  /// Candyland (`WorldThemeId.candy`), plus the spawn anchor (`centerX`,
  /// `bottomY`) for the Killer Cake.
  static ({
    double left,
    double top,
    double right,
    double bottom,
    double centerX,
    double bottomY,
  }) computeCandyDentistSignBounds(int w, int h, int seed) {
    const int step = 20;
    final List<double> heights = _buildHeightfield(
      w,
      h * 0.65,
      110.0,
      Random(seed),
      step: step,
      edgeDrop: 90.0,
    );
    final double signX = w * 0.25 + 68.0;
    final double signY = _sampleHeight(heights, signX, step) + 2.0;
    return (
      left: signX - 48.0,
      top: signY - 46.0,
      right: signX + 48.0,
      bottom: signY - 22.0,
      centerX: signX,
      bottomY: signY,
    );
  }

  /// Returns the world-space bounding box of the left Lunar rocket in
  /// `WorldThemeId.lunar`, plus the spawn anchor (`centerX`, `bottomY`) for
  /// the Alien Guardian.
  static ({
    double left,
    double top,
    double right,
    double bottom,
    double centerX,
    double bottomY,
  }) computeLunarRocketBounds(int w, int h, int seed) {
    const int step = 24;
    final int count = (w / step).ceil() + 1;
    final Random rng = Random(seed);
    final List<double> heights = List<double>.generate(count, (int i) {
      final double x = min(w.toDouble(), i * step.toDouble());
      final double t = x / w;
      double base;
      if (t < 0.24) {
        base = h * 0.50;
      } else if (t < 0.34) {
        final double u = (t - 0.24) / 0.10;
        final double s = u * u * (3.0 - 2.0 * u);
        base = h * (0.50 + 0.22 * s);
      } else if (t <= 0.66) {
        base = h * 0.72;
      } else if (t <= 0.76) {
        final double u = (t - 0.66) / 0.10;
        final double s = u * u * (3.0 - 2.0 * u);
        base = h * (0.72 - 0.22 * s);
      } else {
        base = h * 0.50;
      }
      final double padFade = ((t - 0.50).abs() / 0.08).clamp(0.0, 1.0);
      final double wave =
          (sin(t * pi * 5.0 + 0.6) * 14.0 + (rng.nextDouble() - 0.5) * 16.0) *
              padFade;
      return (base + wave).clamp(h * 0.42, h * 0.80);
    });
    final double rocketX = w * 0.065;
    final double rocketY = _sampleHeight(heights, rocketX, step) + 4.0;
    return (
      left: rocketX - 32.0,
      top: rocketY - 160.0,
      right: rocketX + 32.0,
      bottom: rocketY - 8.0,
      centerX: rocketX,
      bottomY: rocketY,
    );
  }

  static void _generateDesert(
    CanvasRenderingContext2D tCtx,
    CanvasRenderingContext2D bCtx,
    int w,
    int h,
    Random rng,
  ) {
    final double wf = w.toDouble();
    final double hf = h.toDouble();

    // Sculpted rolling desert dunes over carved sandstone & ancient tomb brick!
    const int step = 20;
    final List<double> heights = _buildHeightfield(
      w,
      hf * 0.70,
      78.0,
      rng,
      step: step,
      edgeDrop: 40.0,
      minY: hf * 0.52,
      maxY: hf * 0.80,
    );

    _drawCartoonGround(
      tCtx,
      w,
      h,
      heights,
      step,
      rng,
      fillTop: '#c97838',
      fillMid: '#9c5222',
      fillBottom: '#612d10',
      outlineColor: '#3d1906',
      turfTop: '#ffe384',
      turfBottom: '#e09d3e',
      turfOutline: '#874c14',
      pebbleColor: 'rgba(255, 226, 150, 0.32)',
      turfThickness: 36.0,
    );

    // Carved sandstone brick mortar lines across the subterranean tomb layer!
    tCtx.save();
    tCtx.strokeStyle = 'rgba(61, 25, 6, 0.30)'.toJS;
    tCtx.lineWidth = 2.4;
    for (int row = 0; row < 6; row++) {
      final double ry = hf * 0.78 + row * 28.0;
      tCtx.beginPath();
      tCtx.moveTo(0, ry);
      tCtx.lineTo(wf, ry);
      tCtx.stroke();
      for (double bx = (row.isEven ? 0.0 : 32.0); bx < wf; bx += 64.0) {
        tCtx.beginPath();
        tCtx.moveTo(bx, ry);
        tCtx.lineTo(bx, ry + 28.0);
        tCtx.stroke();
      }
    }
    tCtx.restore();

    // Crumbling sandstone cliffs & hieroglyph-carved temple blocks in upper tiers!
    for (final List<double> plat in [
      [wf * 0.13, hf * 0.40, 310, 96],
      [wf * 0.30, hf * 0.27, 240, 82],
      [wf * 0.70, hf * 0.27, 240, 82],
      [wf * 0.87, hf * 0.38, 310, 98],
    ]) {
      _drawFloatingCartoonIsland(
        tCtx,
        cx: plat[0],
        cy: plat[1],
        width: plat[2],
        height: plat[3],
        rockTop: '#c97838',
        rockBottom: '#783b16',
        rockOutline: '#3d1906',
        turfTop: '#ffe384',
        turfBottom: '#e09d3e',
        turfOutline: '#874c14',
      );
      // Warm pouring sand-fall ribbon cascading from sandstone cliff edge!
      tCtx.save();
      tCtx.fillStyle = 'rgba(255, 224, 128, 0.55)'.toJS;
      tCtx.fillRect(plat[0] + plat[2] * 0.24, plat[1] + 20, 14, 150);
      tCtx.restore();
    }

    // LARGE Central Great Pyramid + Two Mini Pyramids flanking the desert expanse!
    final double pyrX = wf * 0.50;
    final double pyrBaseY = _sampleHeight(heights, pyrX, step) + 26.0;
    _drawDesertPyramid(
      tCtx,
      pyrX,
      pyrBaseY,
      330.0,
      hf * 0.16,
      stoneCourses: 10,
      hasCapstone: true,
    );
    _drawDesertPharaohChamber(tCtx, pyrX, pyrBaseY - 106.0);
    _drawDesertPyramid(
      tCtx,
      wf * 0.21,
      _sampleHeight(heights, wf * 0.21, step) + 18.0,
      135.0,
      hf * 0.44,
      stoneCourses: 5,
      hasCapstone: true,
    );
    _drawDesertPyramid(
      tCtx,
      wf * 0.72,
      _sampleHeight(heights, wf * 0.72, step) + 18.0,
      118.0,
      hf * 0.48,
      stoneCourses: 4,
      hasCapstone: true,
    );

    // Pirate Camel + Perched Primate & Caravan Companion across the dunes!
    _drawDesertCamelWithPrimate(
      tCtx,
      wf * 0.34,
      _sampleHeight(heights, wf * 0.34, step) + 4.0,
      1.05,
      facingLeft: false,
    );
    _drawDesertCamelWithPrimate(
      tCtx,
      wf * 0.90,
      _sampleHeight(heights, wf * 0.90, step) + 4.0,
      0.88,
      facingLeft: true,
    );

    // Weathered Obelisks + Date Palms + Sphinx + Mummies across the wide 2704px expanse!
    _drawObelisk(tCtx, wf * 0.16, _sampleHeight(heights, wf * 0.16, step) + 8, 165);
    _drawObelisk(tCtx, wf * 0.88, _sampleHeight(heights, wf * 0.88, step) + 8, 155);
    _drawPalmTree(tCtx, wf * 0.08, _sampleHeight(heights, wf * 0.08, step) + 8, 1.0, 16);
    _drawPalmTree(tCtx, wf * 0.93, _sampleHeight(heights, wf * 0.93, step) + 8, 0.95, -18);

    // Detailed Great Sphinx guarding the right desert dunes!
    _drawDesertSphinx(
      tCtx,
      wf * 0.805,
      _sampleHeight(heights, wf * 0.805, step) + 8.0,
      1.05,
    );

    // Cartoon Mummies guarding left & right tombs!
    for (final double mx in [wf * 0.24, wf * 0.65]) {
      final double my = _sampleHeight(heights, mx, step) + 6;
      tCtx.save();
      tCtx.fillStyle = '#f5eedc'.toJS;
      tCtx.strokeStyle = '#4a3c28'.toJS;
      tCtx.lineWidth = 3.0;
      tCtx.beginPath();
      tCtx.roundRect(mx - 17, my - 50, 34, 54, 12.0.toJS);
      tCtx.fill();
      tCtx.stroke();
      tCtx.beginPath();
      tCtx.arc(mx, my - 62, 16, 0, pi * 2.0);
      tCtx.fill();
      tCtx.stroke();
      tCtx.strokeStyle = '#9c8f73'.toJS;
      tCtx.lineWidth = 2.2;
      for (double by = my - 42; by < my; by += 10.0) {
        tCtx.beginPath();
        tCtx.moveTo(mx - 15, by);
        tCtx.lineTo(mx + 15, by + 4);
        tCtx.stroke();
      }
      tCtx.fillStyle = '#76ff03'.toJS;
      tCtx.beginPath();
      tCtx.arc(mx - 5, my - 62, 3.2, 0, pi * 2.0);
      tCtx.arc(mx + 5, my - 62, 3.2, 0, pi * 2.0);
      tCtx.fill();
      tCtx.restore();
    }

    // Desert Easter Eggs: "OASIS 999 KM ->" sign + hieroglyphs + wind-carved craters & stone crates!
    _drawDesertSetpieces(tCtx, heights, step, w, rng);
    _carveTerrainCrater(tCtx, wf * (0.29 + rng.nextDouble() * 0.05), _sampleHeight(heights, wf * 0.31, step), 46.0, 24.0);
    _drawCrateStack(tCtx, wf * (0.62 + rng.nextDouble() * 0.03), _sampleHeight(heights, wf * 0.63, step), rng, style: 'stone');
    _drawEasterEggSign(
      tCtx,
      wf * 0.36,
      _sampleHeight(heights, wf * 0.36, step) + 2,
      'OASIS 999 KM ->',
      tilt: -0.06,
    );
    tCtx.save();
    tCtx.globalCompositeOperation = 'source-atop';
    tCtx.strokeStyle = '#fde68a'.toJS;
    tCtx.lineWidth = 1.8;
    final double hY = hf * 0.80;
    tCtx.beginPath();
    tCtx.arc(wf * 0.14, hY, 5, 0, pi * 2.0);
    tCtx.moveTo(wf * 0.14, hY + 5);
    tCtx.lineTo(wf * 0.14, hY + 18);
    tCtx.moveTo(wf * 0.14, hY + 10);
    tCtx.lineTo(wf * 0.14 + 14, hY + 6);
    tCtx.stroke();
    tCtx.restore();

    // Sandstone Tomb Bedrock Foundations!
    _drawBedrockBlock(
      bCtx,
      x: wf * 0.20 - 110,
      y: hf * 0.82,
      w: 220,
      h: 44,
      style: _BedrockStyle.sandstoneTomb,
    );
    _drawBedrockBlock(
      bCtx,
      x: pyrX - 110,
      y: pyrBaseY - 46,
      w: 220,
      h: 44,
      style: _BedrockStyle.sandstoneTomb,
    );
    _drawBedrockBlock(
      bCtx,
      x: wf * 0.80 - 110,
      y: hf * 0.82,
      w: 220,
      h: 44,
      style: _BedrockStyle.sandstoneTomb,
    );
  }

  static void _drawPreviewDesert(CanvasRenderingContext2D ctx, double w, double h) {
    ctx.fillStyle = '#e5a448'.toJS;
    ctx.fillRect(0, h * 0.72, w, h * 0.28);
    _drawDesertPyramid(ctx, w * 0.42, h * 0.76, w * 0.26, h * 0.20, stoneCourses: 4);
    _drawDesertPyramid(ctx, w * 0.69, h * 0.76, w * 0.12, h * 0.46, stoneCourses: 2);
    _drawDesertCamelWithPrimate(ctx, w * 0.19, h * 0.73, 0.36, facingLeft: false);
    _drawDesertSphinx(ctx, w * 0.84, h * 0.77, 0.24);
  }

  // =========================================================================
  // 11. FARM / BARNYARD (2080x900)
  // =========================================================================

  static void _drawWoodenFenceSpan(
    CanvasRenderingContext2D ctx,
    List<double> heights,
    int step,
    double startX,
    double endX,
  ) {
    ctx.save();
    for (double x = startX; x <= endX; x += 28.0) {
      final double y = _sampleHeight(heights, x, step);
      ctx.fillStyle = '#9c6638'.toJS;
      ctx.strokeStyle = '#3b220e'.toJS;
      ctx.lineWidth = 2.4;
      ctx.fillRect(x - 4, y - 34, 8, 38);
      ctx.strokeRect(x - 4, y - 34, 8, 38);
      // Nail heads on each fence post!
      ctx.fillStyle = '#475569'.toJS;
      ctx.beginPath();
      ctx.arc(x, y - 26, 1.5, 0, 2 * pi);
      ctx.arc(x, y - 14, 1.5, 0, 2 * pi);
      ctx.fill();
    }
    for (final double railOff in [-26.0, -14.0]) {
      ctx.beginPath();
      for (double x = startX; x <= endX; x += 14.0) {
        final double y = _sampleHeight(heights, x, step) + railOff;
        if (x == startX) {
          ctx.moveTo(x, y);
        } else {
          ctx.lineTo(x, y);
        }
      }
      ctx.strokeStyle = '#3b220e'.toJS;
      ctx.lineWidth = 7.0;
      ctx.stroke();
      ctx.strokeStyle = '#b57b47'.toJS;
      ctx.lineWidth = 4.0;
      ctx.stroke();
    }
    ctx.restore();
  }

  /// Draws a friendly cartoon Holstein dairy cow anchored at ([x], [baseY]).
  static void _drawFarmCow(
    CanvasRenderingContext2D ctx,
    double x,
    double baseY,
    double scale, {
    bool facingLeft = false,
  }) {
    ctx.save();
    ctx.translate(x, baseY);
    ctx.scale(scale * (facingLeft ? -1.0 : 1.0), scale);

    // Swishing cow tail & black tail tuft.
    ctx.strokeStyle = '#1f2937'.toJS;
    ctx.lineWidth = 4.0;
    ctx.lineCap = 'round';
    ctx.beginPath();
    ctx.moveTo(-30, -39);
    ctx.quadraticCurveTo(-43, -34, -40, -18);
    ctx.stroke();
    ctx.fillStyle = '#1f2937'.toJS;
    ctx.beginPath();
    ctx.ellipse(-40, -16, 4.0, 6.0, 0.25, 0, pi * 2.0);
    ctx.fill();

    // Four sturdy cartoon legs with dark hooves.
    for (final List<double> leg in const [
      [-21.0, 1.0],
      [-11.0, 0.0],
      [11.0, 1.0],
      [21.0, 0.0],
    ]) {
      final double lx = leg[0];
      final bool isBack = leg[1] > 0.5;
      ctx.fillStyle = (isBack ? '#e2e8f0' : '#ffffff').toJS;
      ctx.strokeStyle = '#1f2937'.toJS;
      ctx.lineWidth = 2.8;
      ctx.fillRect(lx - 4.0, -24, 8.0, 24);
      ctx.strokeRect(lx - 4.0, -24, 8.0, 24);
      ctx.fillStyle = '#1f2937'.toJS;
      ctx.fillRect(lx - 4.2, -5, 8.4, 5);
    }

    // Pink udder tucked underneath.
    ctx.fillStyle = '#f9a8d4'.toJS;
    ctx.strokeStyle = '#9d174d'.toJS;
    ctx.lineWidth = 2.4;
    ctx.beginPath();
    ctx.ellipse(-8, -21, 9.5, 6.5, 0, 0, pi);
    ctx.fill();
    ctx.stroke();

    // Plump white body with bold Holstein spots.
    ctx.save();
    ctx.beginPath();
    ctx.ellipse(0, -37, 32, 19, 0, 0, pi * 2.0);
    ctx.fillStyle = '#ffffff'.toJS;
    ctx.fill();
    ctx.save();
    ctx.clip();
    ctx.fillStyle = '#1f2937'.toJS;
    ctx.beginPath();
    ctx.ellipse(-15, -43, 12, 9, -0.35, 0, pi * 2.0);
    ctx.fill();
    ctx.beginPath();
    ctx.ellipse(7, -33, 11, 8, 0.4, 0, pi * 2.0);
    ctx.fill();
    ctx.beginPath();
    ctx.ellipse(-2, -52, 8, 6, 0.1, 0, pi * 2.0);
    ctx.fill();
    ctx.restore();
    ctx.strokeStyle = '#1f2937'.toJS;
    ctx.lineWidth = 3.2;
    ctx.stroke();
    ctx.restore();

    // Red collar & golden brass cowbell!
    ctx.strokeStyle = '#dc2626'.toJS;
    ctx.lineWidth = 4.6;
    ctx.beginPath();
    ctx.moveTo(22, -48);
    ctx.lineTo(27, -31);
    ctx.stroke();
    ctx.fillStyle = '#facc15'.toJS;
    ctx.strokeStyle = '#854d0e'.toJS;
    ctx.lineWidth = 2.2;
    ctx.beginPath();
    ctx.moveTo(23, -31);
    ctx.lineTo(31, -31);
    ctx.lineTo(33, -22);
    ctx.lineTo(21, -22);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Floppy cow ear & cream horns behind the head.
    ctx.fillStyle = '#1f2937'.toJS;
    ctx.strokeStyle = '#1f2937'.toJS;
    ctx.lineWidth = 2.4;
    ctx.beginPath();
    ctx.ellipse(21, -52, 8.5, 4.2, -0.4, 0, pi * 2.0);
    ctx.fill();
    ctx.fillStyle = '#fef3c7'.toJS;
    ctx.strokeStyle = '#78350f'.toJS;
    ctx.lineWidth = 2.2;
    for (final double hx in const [27.0, 38.0]) {
      ctx.beginPath();
      ctx.moveTo(hx - 2, -57);
      ctx.quadraticCurveTo(hx, -68, hx + (hx > 30 ? 5 : -5), -66);
      ctx.quadraticCurveTo(hx + 3, -61, hx + 2, -57);
      ctx.closePath();
      ctx.fill();
      ctx.stroke();
    }

    // Friendly white cow head + pink muzzle + expressive eye.
    ctx.fillStyle = '#ffffff'.toJS;
    ctx.strokeStyle = '#1f2937'.toJS;
    ctx.lineWidth = 3.0;
    ctx.beginPath();
    ctx.ellipse(34, -48, 14, 12, 0.1, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    // Black eye-patch spot.
    ctx.fillStyle = '#1f2937'.toJS;
    ctx.beginPath();
    ctx.arc(34, -52, 5.2, 0, pi * 2.0);
    ctx.fill();
    // Big pink snout.
    ctx.fillStyle = '#fbcfe8'.toJS;
    ctx.strokeStyle = '#9d174d'.toJS;
    ctx.lineWidth = 2.4;
    ctx.beginPath();
    ctx.ellipse(42, -41, 10.5, 7.2, 0.08, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#831843'.toJS;
    ctx.beginPath();
    ctx.arc(39, -42, 1.8, 0, pi * 2.0);
    ctx.arc(46, -41.5, 1.8, 0, pi * 2.0);
    ctx.fill();
    // Cheerful eye.
    ctx.fillStyle = '#ffffff'.toJS;
    ctx.beginPath();
    ctx.arc(35, -52, 3.2, 0, pi * 2.0);
    ctx.fill();
    ctx.fillStyle = '#0f172a'.toJS;
    ctx.beginPath();
    ctx.arc(36, -52, 1.6, 0, pi * 2.0);
    ctx.fill();

    ctx.restore();
  }

  /// Draws a proud cartoon barnyard turkey with fanned autumn tail feathers.
  static void _drawFarmTurkey(
    CanvasRenderingContext2D ctx,
    double x,
    double baseY,
    double scale, {
    bool facingLeft = false,
  }) {
    ctx.save();
    ctx.translate(x, baseY);
    ctx.scale(scale * (facingLeft ? -1.0 : 1.0), scale);

    // Big fanned harvest tail feathers behind the turkey!
    const List<String> featherColors = [
      '#dc2626',
      '#ea580c',
      '#f59e0b',
      '#dc2626',
      '#ea580c',
      '#f59e0b',
      '#b91c1c',
    ];
    for (int i = 0; i < featherColors.length; i++) {
      final double angle = -2.92 + i * 0.30;
      ctx.save();
      ctx.translate(-8, -22);
      ctx.rotate(angle);
      ctx.fillStyle = featherColors[i].toJS;
      ctx.strokeStyle = '#451a03'.toJS;
      ctx.lineWidth = 2.2;
      ctx.beginPath();
      ctx.ellipse(17, 0, 17, 6.0, 0, 0, pi * 2.0);
      ctx.fill();
      ctx.stroke();
      ctx.fillStyle = '#fde68a'.toJS;
      ctx.beginPath();
      ctx.ellipse(27, 0, 4.2, 3.4, 0, 0, pi * 2.0);
      ctx.fill();
      ctx.restore();
    }

    // Two orange clawed turkey legs.
    ctx.strokeStyle = '#f97316'.toJS;
    ctx.lineWidth = 3.6;
    ctx.lineCap = 'round';
    for (final double lx in const [-5.0, 6.0]) {
      ctx.beginPath();
      ctx.moveTo(lx, -13);
      ctx.lineTo(lx, -1);
      ctx.lineTo(lx + 5, 0);
      ctx.moveTo(lx, -1);
      ctx.lineTo(lx - 4, 0);
      ctx.stroke();
    }

    // Plump chestnut turkey body & scalloped wing.
    ctx.fillStyle = '#8b4513'.toJS;
    ctx.strokeStyle = '#3e1c06'.toJS;
    ctx.lineWidth = 2.8;
    ctx.beginPath();
    ctx.ellipse(1, -21, 17, 14, -0.08, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#b45309'.toJS;
    ctx.beginPath();
    ctx.ellipse(-2, -20, 10, 7, 0.25, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();

    // Upright neck & slate-blue head + bright red wattle & yellow beak.
    ctx.strokeStyle = '#3e1c06'.toJS;
    ctx.lineWidth = 10.5;
    ctx.beginPath();
    ctx.moveTo(11, -26);
    ctx.quadraticCurveTo(16, -33, 15, -40);
    ctx.stroke();
    ctx.strokeStyle = '#6d3611'.toJS;
    ctx.lineWidth = 6.5;
    ctx.stroke();

    ctx.fillStyle = '#5b7fa6'.toJS;
    ctx.strokeStyle = '#1e293b'.toJS;
    ctx.lineWidth = 2.4;
    ctx.beginPath();
    ctx.arc(15, -41, 7.8, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();

    // Red dangling wattle under chin & snood over beak.
    ctx.fillStyle = '#ef4444'.toJS;
    ctx.strokeStyle = '#7f1d1d'.toJS;
    ctx.lineWidth = 1.8;
    ctx.beginPath();
    ctx.ellipse(18.5, -32.5, 3.2, 5.2, 0.15, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();

    // Yellow triangular beak.
    ctx.fillStyle = '#fbbf24'.toJS;
    ctx.strokeStyle = '#78350f'.toJS;
    ctx.lineWidth = 2.0;
    ctx.beginPath();
    ctx.moveTo(21, -42);
    ctx.lineTo(31, -39.5);
    ctx.lineTo(21, -36.5);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Red snood draped over upper beak.
    ctx.fillStyle = '#ef4444'.toJS;
    ctx.beginPath();
    ctx.ellipse(22.5, -42.5, 2.5, 4.2, -0.3, 0, pi * 2.0);
    ctx.fill();

    // Alert cartoon eye.
    ctx.fillStyle = '#ffffff'.toJS;
    ctx.beginPath();
    ctx.arc(17.5, -43, 2.8, 0, pi * 2.0);
    ctx.fill();
    ctx.fillStyle = '#0f172a'.toJS;
    ctx.beginPath();
    ctx.arc(18.2, -43, 1.4, 0, pi * 2.0);
    ctx.fill();

    ctx.restore();
  }

  /// Draws a wooden farm warning sign reading "DO NOT ENTER PASTURE".
  static void _drawPastureWarningSign(
    CanvasRenderingContext2D ctx,
    double x,
    double baseY,
    double scale,
  ) {
    ctx.save();
    ctx.translate(x, baseY);
    ctx.scale(scale, scale);
    ctx.rotate(-0.04);

    // Sturdy timber post driven into the barnyard turf.
    ctx.fillStyle = '#8b5a2b'.toJS;
    ctx.strokeStyle = '#3b220e'.toJS;
    ctx.lineWidth = 2.8;
    ctx.fillRect(-7, -118, 14, 122);
    ctx.strokeRect(-7, -118, 14, 122);

    // Weathered cream signboard backed by a warm brown wooden frame.
    ctx.fillStyle = '#a46b39'.toJS;
    ctx.beginPath();
    ctx.roundRect(-50, -116, 100, 66, 6.0.toJS);
    ctx.fill();
    ctx.stroke();

    ctx.fillStyle = '#fff8e1'.toJS;
    ctx.strokeStyle = '#7c2d12'.toJS;
    ctx.lineWidth = 2.0;
    ctx.beginPath();
    ctx.roundRect(-45, -111, 90, 56, 4.0.toJS);
    ctx.fill();
    ctx.stroke();

    // Red top warning header banner!
    ctx.fillStyle = '#dc2626'.toJS;
    ctx.beginPath();
    ctx.roundRect(-44, -110, 88, 20, 3.0.toJS);
    ctx.fill();

    // Silver nailheads securing the signboard to the post.
    ctx.fillStyle = '#cbd5e1'.toJS;
    ctx.strokeStyle = '#334155'.toJS;
    ctx.lineWidth = 1.2;
    for (final double ny in const [-113.0, -54.0]) {
      ctx.beginPath();
      ctx.arc(0, ny, 2.2, 0, pi * 2.0);
      ctx.fill();
      ctx.stroke();
    }

    // Crisp warning lettering: DO NOT / ENTER / PASTURE!
    ctx.textAlign = 'center';
    ctx.textBaseline = 'middle';
    ctx.fillStyle = '#ffffff'.toJS;
    ctx.font = '900 13px "Arial Black", "Trebuchet MS", sans-serif';
    ctx.fillText('DO NOT', 0, -100);

    ctx.fillStyle = '#991b1b'.toJS;
    ctx.font = '900 15px "Arial Black", "Trebuchet MS", sans-serif';
    ctx.fillText('ENTER', 0, -80);

    ctx.fillStyle = '#1e293b'.toJS;
    ctx.font = '900 13px "Arial Black", "Trebuchet MS", sans-serif';
    ctx.fillText('PASTURE', 0, -63);

    ctx.restore();
  }

  /// Draws a tall static timber-and-stone barnyard windmill with giant
  /// cross-lattice canvas sails, anchored at bottom-center ([x], [baseY]).
  static void _drawFarmStaticWindmill(
    CanvasRenderingContext2D ctx,
    double x,
    double baseY,
    double scale, {
    double towerHeight = 350.0,
    double bladeLength = 122.0,
  }) {
    ctx.save();
    ctx.translate(x, baseY);
    ctx.scale(scale, scale);

    // Tapered octagonal cream-plaster & timber tower body.
    const double baseHalfW = 46.0;
    const double topHalfW = 24.0;
    final CanvasGradient towerGrad =
        ctx.createLinearGradient(-baseHalfW, 0, baseHalfW, 0);
    towerGrad.addColorStop(0.0, '#fff7e6');
    towerGrad.addColorStop(0.6, '#eadbc0');
    towerGrad.addColorStop(1.0, '#bfa982');
    ctx.fillStyle = towerGrad;
    ctx.strokeStyle = '#3b220e'.toJS;
    ctx.lineWidth = 3.8;
    ctx.beginPath();
    ctx.moveTo(-baseHalfW, 8);
    ctx.lineTo(-topHalfW, -towerHeight);
    ctx.lineTo(topHalfW, -towerHeight);
    ctx.lineTo(baseHalfW, 8);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Stone masonry base & arched oak mill door.
    ctx.fillStyle = '#7c8b99'.toJS;
    ctx.beginPath();
    ctx.moveTo(-baseHalfW - 4, 10);
    ctx.lineTo(-42, -52);
    ctx.lineTo(42, -52);
    ctx.lineTo(baseHalfW + 4, 10);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    ctx.fillStyle = '#5c3c24'.toJS;
    ctx.strokeStyle = '#291709'.toJS;
    ctx.lineWidth = 3.0;
    ctx.beginPath();
    ctx.roundRect(-14, -40, 28, 44, 10.0.toJS);
    ctx.fill();
    ctx.stroke();

    // Decorative horizontal wooden balcony collars & warm mill windows!
    ctx.fillStyle = '#9c6334'.toJS;
    for (final double frac in const [0.36, 0.68, 0.94]) {
      final double wy = -towerHeight * frac;
      final double hw = baseHalfW + (topHalfW - baseHalfW) * frac + 6.0;
      ctx.fillRect(-hw, wy, hw * 2, 10);
      ctx.strokeRect(-hw, wy, hw * 2, 10);
    }
    for (final double wy in [
      -towerHeight * 0.24,
      -towerHeight * 0.52,
      -towerHeight * 0.80,
    ]) {
      ctx.fillStyle = '#ffe066'.toJS;
      ctx.strokeStyle = '#291709'.toJS;
      ctx.lineWidth = 2.4;
      ctx.beginPath();
      ctx.roundRect(-10, wy, 20, 24, 6.0.toJS);
      ctx.fill();
      ctx.stroke();
    }

    // Classic barn-red conical cap roof & little arrow weathervane.
    ctx.fillStyle = '#d63031'.toJS;
    ctx.strokeStyle = '#471010'.toJS;
    ctx.lineWidth = 3.8;
    ctx.beginPath();
    ctx.moveTo(-topHalfW - 10, -towerHeight);
    ctx.lineTo(0, -towerHeight - 46);
    ctx.lineTo(topHalfW + 10, -towerHeight);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Brass finial / arrow vane on cap tip.
    ctx.strokeStyle = '#facc15'.toJS;
    ctx.lineWidth = 2.6;
    ctx.beginPath();
    ctx.moveTo(0, -towerHeight - 46);
    ctx.lineTo(0, -towerHeight - 66);
    ctx.moveTo(-14, -towerHeight - 60);
    ctx.lineTo(14, -towerHeight - 60);
    ctx.stroke();

    // Giant 4-blade static wooden lattice windmill sails angled at a crisp X-tilt!
    final double hubY = -towerHeight + 16.0;
    ctx.save();
    ctx.translate(0, hubY);
    ctx.rotate(pi * 0.21);
    for (int i = 0; i < 4; i++) {
      ctx.save();
      ctx.rotate(i * pi * 0.5);
      // Cream canvas sailcloth panel + brown lattice rungs.
      ctx.fillStyle = 'rgba(255, 248, 224, 0.94)'.toJS;
      ctx.strokeStyle = '#3b220e'.toJS;
      ctx.lineWidth = 2.4;
      ctx.fillRect(2, -16, bladeLength - 18, 22);
      ctx.strokeRect(2, -16, bladeLength - 18, 22);
      // Lattice grid ribs inside sail.
      ctx.strokeStyle = '#7c4d25'.toJS;
      ctx.lineWidth = 1.6;
      for (double lx = 18; lx < bladeLength - 16; lx += 16.0) {
        ctx.beginPath();
        ctx.moveTo(lx, -16);
        ctx.lineTo(lx, 6);
        ctx.stroke();
      }
      // Heavy wooden sail spar beam.
      ctx.fillStyle = '#6b4423'.toJS;
      ctx.strokeStyle = '#291709'.toJS;
      ctx.lineWidth = 2.6;
      ctx.fillRect(-3, -3, bladeLength, 7);
      ctx.strokeRect(-3, -3, bladeLength, 7);
      ctx.restore();
    }
    // Center rotor hub with gold cap.
    ctx.fillStyle = '#475569'.toJS;
    ctx.strokeStyle = '#1e293b'.toJS;
    ctx.lineWidth = 2.8;
    ctx.beginPath();
    ctx.arc(0, 0, 12, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#facc15'.toJS;
    ctx.beginPath();
    ctx.arc(0, 0, 5, 0, pi * 2.0);
    ctx.fill();
    ctx.restore();

    ctx.restore();
  }

  /// Draws a classic green-and-yellow cartoon farm tractor anchored at ([x], [baseY]).
  static void _drawFarmTractor(
    CanvasRenderingContext2D ctx,
    double x,
    double baseY,
    double scale, {
    bool facingLeft = false,
  }) {
    ctx.save();
    ctx.translate(x, baseY);
    ctx.scale(scale * (facingLeft ? -1.0 : 1.0), scale);

    // Tall vertical exhaust stack & little puff cloud on engine hood.
    ctx.fillStyle = '#334155'.toJS;
    ctx.strokeStyle = '#0f172a'.toJS;
    ctx.lineWidth = 2.4;
    ctx.fillRect(22, -76, 7, 30);
    ctx.strokeRect(22, -76, 7, 30);
    ctx.fillStyle = 'rgba(226, 232, 240, 0.60)'.toJS;
    ctx.beginPath();
    ctx.arc(22, -84, 5.5, 0, pi * 2.0);
    ctx.arc(15, -90, 7.0, 0, pi * 2.0);
    ctx.fill();

    // Green engine hood & yellow racing stripe!
    ctx.fillStyle = '#16a34a'.toJS;
    ctx.strokeStyle = '#052e16'.toJS;
    ctx.lineWidth = 3.0;
    ctx.beginPath();
    ctx.roundRect(-8, -50, 56, 28, 6.0.toJS);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#facc15'.toJS;
    ctx.fillRect(-4, -39, 48, 6);

    // Front radiator grille & bright round headlight.
    ctx.fillStyle = '#1e293b'.toJS;
    ctx.fillRect(42, -46, 6, 20);
    ctx.fillStyle = '#fef08a'.toJS;
    ctx.strokeStyle = '#854d0e'.toJS;
    ctx.lineWidth = 2.0;
    ctx.beginPath();
    ctx.arc(50, -39, 4.5, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();

    // Tractor glass cab / canopy over rear axle.
    ctx.fillStyle = '#93c5fd'.toJS;
    ctx.strokeStyle = '#052e16'.toJS;
    ctx.lineWidth = 3.0;
    ctx.beginPath();
    ctx.roundRect(-36, -78, 34, 34, 5.0.toJS);
    ctx.fill();
    ctx.stroke();
    // Green tractor cab roof & orange hazard strobe.
    ctx.fillStyle = '#16a34a'.toJS;
    ctx.beginPath();
    ctx.roundRect(-40, -84, 42, 9, 4.0.toJS);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#fb923c'.toJS;
    ctx.beginPath();
    ctx.arc(-19, -87, 4.0, 0, pi * 2.0);
    ctx.fill();

    // Rear mudguard fender.
    ctx.fillStyle = '#15803d'.toJS;
    ctx.strokeStyle = '#052e16'.toJS;
    ctx.lineWidth = 2.8;
    ctx.beginPath();
    ctx.arc(-22, -24, 30, pi, -0.15);
    ctx.lineTo(-22, -24);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Giant rugged rear tire + smaller front tire with bright yellow hubs!
    for (final List<double> wheel in const [
      [-22.0, -24.0, 24.0, 12.0],
      [34.0, -14.0, 14.0, 7.0],
    ]) {
      final double wx = wheel[0];
      final double wy = wheel[1];
      final double r = wheel[2];
      final double rimR = wheel[3];
      ctx.fillStyle = '#1f2937'.toJS;
      ctx.strokeStyle = '#090d14'.toJS;
      ctx.lineWidth = 3.2;
      ctx.beginPath();
      ctx.arc(wx, wy, r, 0, pi * 2.0);
      ctx.fill();
      ctx.stroke();
      ctx.fillStyle = '#facc15'.toJS;
      ctx.lineWidth = 2.0;
      ctx.beginPath();
      ctx.arc(wx, wy, rimR, 0, pi * 2.0);
      ctx.fill();
      ctx.stroke();
    }

    ctx.restore();
  }

  /// Draws a large red-and-gold combine harvester with rotating front header
  /// reel, panoramic cab, and elevated grain unloading auger.
  static void _drawFarmCombine(
    CanvasRenderingContext2D ctx,
    double x,
    double baseY,
    double scale, {
    bool facingLeft = true,
  }) {
    ctx.save();
    ctx.translate(x, baseY);
    ctx.scale(scale * (facingLeft ? 1.0 : -1.0), scale);

    // Sweeping elevated grain-unloading auger pipe extending out the back/top.
    ctx.strokeStyle = '#1e293b'.toJS;
    ctx.lineWidth = 12.0;
    ctx.lineCap = 'round';
    ctx.beginPath();
    ctx.moveTo(24, -64);
    ctx.lineTo(84, -92);
    ctx.lineTo(94, -82);
    ctx.stroke();
    ctx.strokeStyle = '#e2e8f0'.toJS;
    ctx.lineWidth = 7.0;
    ctx.stroke();

    // Main crimson harvester grain hopper & engine body!
    ctx.fillStyle = '#dc2626'.toJS;
    ctx.strokeStyle = '#450a0a'.toJS;
    ctx.lineWidth = 3.4;
    ctx.beginPath();
    ctx.moveTo(-42, -58);
    ctx.lineTo(54, -72);
    ctx.lineTo(74, -44);
    ctx.lineTo(68, -20);
    ctx.lineTo(-42, -20);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Golden-yellow combine livery stripe & side cooling louver vents.
    ctx.fillStyle = '#facc15'.toJS;
    ctx.fillRect(-36, -42, 98, 9);
    ctx.fillStyle = '#1f2937'.toJS;
    ctx.fillRect(18, -56, 28, 12);

    // Elevated panoramic glass operator cab & roof beacon!
    ctx.fillStyle = '#93c5fd'.toJS;
    ctx.strokeStyle = '#0f172a'.toJS;
    ctx.lineWidth = 3.0;
    ctx.beginPath();
    ctx.moveTo(-44, -56);
    ctx.lineTo(-38, -94);
    ctx.lineTo(4, -94);
    ctx.lineTo(10, -58);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#dc2626'.toJS;
    ctx.beginPath();
    ctx.roundRect(-42, -102, 50, 9, 4.0.toJS);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#facc15'.toJS;
    ctx.beginPath();
    ctx.arc(-16, -106, 4.5, 0, pi * 2.0);
    ctx.fill();

    // Front header feeder throat + serrated sickle cutterbar + pickup reel!
    ctx.fillStyle = '#475569'.toJS;
    ctx.strokeStyle = '#0f172a'.toJS;
    ctx.lineWidth = 2.6;
    ctx.beginPath();
    ctx.moveTo(-38, -42);
    ctx.lineTo(-68, -22);
    ctx.lineTo(-64, -8);
    ctx.lineTo(-36, -24);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Header trough + toothed silver cutter blade along ground.
    ctx.fillStyle = '#b91c1c'.toJS;
    ctx.beginPath();
    ctx.roundRect(-94, -22, 34, 18, 4.0.toJS);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#e2e8f0'.toJS;
    ctx.fillRect(-98, -7, 26, 5);

    // Yellow spoked front harvest pickup reel!
    const double rx = -84.0;
    const double ry = -28.0;
    ctx.strokeStyle = '#b45309'.toJS;
    ctx.lineWidth = 4.6;
    for (int spoke = 0; spoke < 6; spoke++) {
      final double ang = spoke * pi / 3.0 + 0.2;
      ctx.beginPath();
      ctx.moveTo(rx, ry);
      ctx.lineTo(rx + cos(ang) * 19.0, ry + sin(ang) * 19.0);
      ctx.stroke();
    }
    ctx.strokeStyle = '#facc15'.toJS;
    ctx.lineWidth = 2.6;
    ctx.beginPath();
    ctx.arc(rx, ry, 18.0, 0, pi * 2.0);
    ctx.stroke();
    ctx.fillStyle = '#f59e0b'.toJS;
    ctx.beginPath();
    ctx.arc(rx, ry, 5.5, 0, pi * 2.0);
    ctx.fill();

    // Heavy treaded front drive wheel + smaller rear steerable wheel!
    for (final List<double> wheel in const [
      [-24.0, -23.0, 23.0, 11.5],
      [48.0, -14.0, 14.0, 7.0],
    ]) {
      final double wx = wheel[0];
      final double wy = wheel[1];
      final double r = wheel[2];
      final double rimR = wheel[3];
      ctx.fillStyle = '#1f2937'.toJS;
      ctx.strokeStyle = '#090d14'.toJS;
      ctx.lineWidth = 3.2;
      ctx.beginPath();
      ctx.arc(wx, wy, r, 0, pi * 2.0);
      ctx.fill();
      ctx.stroke();
      ctx.fillStyle = '#facc15'.toJS;
      ctx.lineWidth = 2.0;
      ctx.beginPath();
      ctx.arc(wx, wy, rimR, 0, pi * 2.0);
      ctx.fill();
      ctx.stroke();
    }

    ctx.restore();
  }

  static void _generateFarm(
    CanvasRenderingContext2D tCtx,
    CanvasRenderingContext2D bCtx,
    int w,
    int h,
    Random rng,
  ) {
    final double wf = w.toDouble();
    final double hf = h.toDouble();

    // Rich rolling barnyard hills with topsoil, meadow grass & central mud pit!
    const int step = 20;
    final List<double> heights = _buildHeightfield(
      w,
      hf * 0.68,
      74.0,
      rng,
      step: step,
      edgeDrop: 40.0,
      minY: hf * 0.54,
      maxY: hf * 0.78,
    );
    // Dip central mud pit basin.
    for (int i = 0; i < heights.length; i++) {
      final double u = (i * step) / wf;
      if ((u - 0.50).abs() < 0.09) {
        final double t = cos(((u - 0.50) / 0.09) * pi * 0.5);
        heights[i] += t * 54.0;
      }
    }

    _drawCartoonGround(
      tCtx,
      w,
      h,
      heights,
      step,
      rng,
      fillTop: '#9c6839',
      fillMid: '#734824',
      fillBottom: '#472a12',
      outlineColor: '#291709',
      turfTop: '#7fe64c',
      turfBottom: '#3e9e26',
      turfOutline: '#1a5210',
      pebbleColor: 'rgba(64, 38, 16, 0.35)',
      turfThickness: 30.0,
    );

    // Mud pit puddle fill in the center dip!
    final double mudY = _sampleHeight(heights, wf * 0.50, step);
    tCtx.save();
    tCtx.fillStyle = '#6b4426'.toJS;
    tCtx.strokeStyle = '#2e1a0c'.toJS;
    tCtx.lineWidth = 3.5;
    tCtx.beginPath();
    tCtx.ellipse(wf * 0.50, mudY + 8, 145, 22, 0, 0, pi * 2.0);
    tCtx.fill();
    tCtx.stroke();
    tCtx.restore();

    // Wooden post-and-rail fences along the sunny meadows!
    _drawWoodenFenceSpan(tCtx, heights, step, wf * 0.06, wf * 0.14);
    _drawWoodenFenceSpan(tCtx, heights, step, wf * 0.34, wf * 0.43);
    _drawWoodenFenceSpan(tCtx, heights, step, wf * 0.57, wf * 0.68);

    // Classic Big Red Barn with white trim, gambrel roof & X-doors!
    final double barnX = wf * 0.23;
    final double barnY = _sampleHeight(heights, barnX, step) + 8;
    tCtx.save();
    tCtx.fillStyle = '#d63031'.toJS;
    tCtx.strokeStyle = '#471010'.toJS;
    tCtx.lineWidth = 4.2;
    tCtx.fillRect(barnX - 96, barnY - 102, 192, 114);
    tCtx.strokeRect(barnX - 96, barnY - 102, 192, 114);
    tCtx.fillStyle = '#5c3c24'.toJS;
    tCtx.beginPath();
    tCtx.moveTo(barnX - 112, barnY - 102);
    tCtx.lineTo(barnX - 66, barnY - 154);
    tCtx.lineTo(barnX, barnY - 174);
    tCtx.lineTo(barnX + 66, barnY - 154);
    tCtx.lineTo(barnX + 112, barnY - 102);
    tCtx.closePath();
    tCtx.fill();
    tCtx.stroke();
    tCtx.strokeStyle = '#ffffff'.toJS;
    tCtx.lineWidth = 4.2;
    tCtx.strokeRect(barnX - 38, barnY - 62, 76, 74);
    tCtx.beginPath();
    tCtx.moveTo(barnX - 38, barnY - 62);
    tCtx.lineTo(barnX + 38, barnY + 12);
    tCtx.moveTo(barnX + 38, barnY - 62);
    tCtx.lineTo(barnX - 38, barnY + 12);
    tCtx.stroke();
    // Upper hayloft shutter window.
    tCtx.fillStyle = '#2e1a0e'.toJS;
    tCtx.fillRect(barnX - 18, barnY - 134, 36, 30);
    tCtx.strokeRect(barnX - 18, barnY - 134, 36, 30);
    tCtx.restore();

    // Twin Steel/Red Grain Silos on the right pasture!
    for (final List<double> silo in [
      [wf * 0.77, 178.0],
      [wf * 0.85, 148.0],
    ]) {
      final double sx = silo[0];
      final double sy = _sampleHeight(heights, sx, step) + 8;
      final double sh = silo[1];
      tCtx.save();
      tCtx.fillStyle = '#cfd8dc'.toJS;
      tCtx.strokeStyle = '#37474f'.toJS;
      tCtx.lineWidth = 3.8;
      tCtx.fillRect(sx - 38, sy - sh, 76, sh + 14);
      tCtx.strokeRect(sx - 38, sy - sh, 76, sh + 14);
      tCtx.fillStyle = '#e53935'.toJS;
      tCtx.beginPath();
      tCtx.arc(sx, sy - sh, 38, pi, 0);
      tCtx.closePath();
      tCtx.fill();
      tCtx.stroke();
      tCtx.restore();
    }

    // Slatted Wooden Loft Platforms & Sunny Golden Hay Bale Stacks!
    for (final List<double> plat in [
      [wf * 0.34, hf * 0.44, 210, 74],
      [wf * 0.66, hf * 0.42, 210, 74],
      [wf * 0.50, hf * 0.28, 250, 82],
    ]) {
      // Wooden plank deck on hay/timber!
      _drawFloatingCartoonIsland(
        tCtx,
        cx: plat[0],
        cy: plat[1],
        width: plat[2],
        height: plat[3],
        rockTop: '#b87a3d',
        rockBottom: '#6e4219',
        rockOutline: '#381e09',
        turfTop: '#ffe066',
        turfBottom: '#d99e26',
        turfOutline: '#6b440c',
      );
    }

    // Rope bridge between left loft & center hayloft!
    _drawRopeBridge(
      tCtx,
      wf * 0.34 + 90,
      hf * 0.44 - 8,
      wf * 0.50 - 110,
      hf * 0.28 - 8,
      sag: 28.0,
    );

    // Towering Static Farm Windmill on the right hillside!
    _drawFarmStaticWindmill(
      tCtx,
      wf * 0.905,
      _sampleHeight(heights, wf * 0.905, step) + 8.0,
      1.0,
      towerHeight: 350.0,
      bladeLength: 122.0,
    );

    // Farm Tractor & Big Combine Harvester working the rolling fields!
    _drawFarmTractor(
      tCtx,
      wf * 0.062,
      _sampleHeight(heights, wf * 0.062, step) + 4.0,
      1.05,
      facingLeft: false,
    );
    _drawFarmCombine(
      tCtx,
      wf * 0.65,
      _sampleHeight(heights, wf * 0.65, step) + 4.0,
      1.04,
      facingLeft: true,
    );

    // Scattered Wooden Crates & Feed Buckets on the pasture!
    for (final double cx in [wf * 0.162, wf * 0.35, wf * 0.81]) {
      final double cy = _sampleHeight(heights, cx, step);
      tCtx.save();
      tCtx.fillStyle = '#c4874b'.toJS;
      tCtx.strokeStyle = '#3b220e'.toJS;
      tCtx.lineWidth = 2.8;
      tCtx.fillRect(cx - 18, cy - 32, 36, 36);
      tCtx.strokeRect(cx - 18, cy - 32, 36, 36);
      tCtx.beginPath();
      tCtx.moveTo(cx - 18, cy - 32);
      tCtx.lineTo(cx + 18, cy + 4);
      tCtx.stroke();
      // Metal feed bucket beside crate.
      tCtx.fillStyle = '#90a4ae'.toJS;
      tCtx.fillRect(cx + 22, cy - 16, 16, 18);
      tCtx.strokeRect(cx + 22, cy - 16, 16, 18);
      tCtx.restore();
    }

    // "DO NOT ENTER PASTURE" wooden warning sign beside the pasture fence!
    _drawPastureWarningSign(
      tCtx,
      wf * 0.415,
      _sampleHeight(heights, wf * 0.415, step) + 4.0,
      1.05,
    );

    // Grazing Holstein Dairy Cows + Farm Easter Eggs ("FREE EGGS" & peeking mud-pit pig) + hay stacks!
    _drawFarmSetpieces(tCtx, heights, step, wf, rng);
    _drawCrateStack(tCtx, wf * (0.42 + rng.nextDouble() * 0.03), _sampleHeight(heights, wf * 0.43, step), rng, style: 'hay', maxCols: 3);
    _drawCrateStack(tCtx, wf * (0.58 + rng.nextDouble() * 0.03), _sampleHeight(heights, wf * 0.59, step), rng, style: 'wood');
    _drawEasterEggSign(
      tCtx,
      wf * 0.37,
      _sampleHeight(heights, wf * 0.37, step) + 2,
      'FREE EGGS',
      tilt: 0.05,
    );
    tCtx.save();
    final double pigX = wf * 0.50;
    final double pigY = _sampleHeight(heights, pigX, step) + 2;
    tCtx.fillStyle = '#f9a8d4'.toJS;
    tCtx.strokeStyle = '#831843'.toJS;
    tCtx.lineWidth = 1.8;
    tCtx.beginPath();
    tCtx.arc(pigX, pigY - 4, 10, pi, 0);
    tCtx.closePath();
    tCtx.fill();
    tCtx.stroke();
    tCtx.fillStyle = '#f472b6'.toJS;
    tCtx.beginPath();
    tCtx.ellipse(pigX, pigY - 2, 5, 3.2, 0, 0, pi * 2.0);
    tCtx.fill();
    tCtx.restore();
    _drawFarmCow(
      tCtx,
      wf * 0.132,
      _sampleHeight(heights, wf * 0.132, step) + 4.0,
      1.08,
      facingLeft: false,
    );
    _drawFarmCow(
      tCtx,
      wf * 0.725,
      _sampleHeight(heights, wf * 0.725, step) + 4.0,
      1.02,
      facingLeft: true,
    );
    _drawFarmCow(
      tCtx,
      wf * 0.955,
      _sampleHeight(heights, wf * 0.955, step) + 4.0,
      0.84,
      facingLeft: true,
    );

    // Strutting Barnyard Turkeys on the meadow & perched atop the right hayloft!
    _drawFarmTurkey(
      tCtx,
      wf * 0.31,
      _sampleHeight(heights, wf * 0.31, step) + 3.0,
      1.05,
      facingLeft: false,
    );
    _drawFarmTurkey(
      tCtx,
      wf * 0.59,
      _sampleHeight(heights, wf * 0.59, step) + 3.0,
      0.98,
      facingLeft: true,
    );
    _drawFarmTurkey(
      tCtx,
      wf * 0.66,
      hf * 0.42 - 12.0,
      0.92,
      facingLeft: false,
    );

    _drawBedrockBlock(
      bCtx,
      x: wf * 0.22 - 110,
      y: hf * 0.82,
      w: 220,
      h: 44,
      style: _BedrockStyle.barnStone,
    );
    _drawBedrockBlock(
      bCtx,
      x: wf * 0.50 - 95,
      y: hf * 0.82,
      w: 190,
      h: 40,
      style: _BedrockStyle.barnStone,
    );
    _drawBedrockBlock(
      bCtx,
      x: wf * 0.78 - 110,
      y: hf * 0.82,
      w: 220,
      h: 44,
      style: _BedrockStyle.barnStone,
    );
  }

  static void _drawPreviewFarm(CanvasRenderingContext2D ctx, double w, double h) {
    ctx.fillStyle = '#5ac43c'.toJS;
    ctx.fillRect(0, h * 0.72, w, h * 0.28);
    ctx.fillStyle = '#d63031'.toJS;
    ctx.strokeStyle = '#471010'.toJS;
    ctx.lineWidth = 2.5;
    ctx.fillRect(w * 0.18, h * 0.36, w * 0.38, h * 0.38);
    ctx.strokeRect(w * 0.18, h * 0.36, w * 0.38, h * 0.38);
    ctx.fillStyle = '#cfd8dc'.toJS;
    ctx.fillRect(w * 0.62, h * 0.34, w * 0.14, h * 0.40);
    ctx.fillStyle = '#f0b840'.toJS;
    ctx.fillRect(w * 0.50, h * 0.58, w * 0.14, h * 0.16);
    _drawFarmStaticWindmill(ctx, w * 0.85, h * 0.74, 0.21, towerHeight: 310.0, bladeLength: 108.0);
    _drawFarmTractor(ctx, w * 0.09, h * 0.78, 0.28, facingLeft: false);
    _drawFarmCombine(ctx, w * 0.62, h * 0.78, 0.26, facingLeft: true);
    _drawFarmCow(ctx, w * 0.25, h * 0.78, 0.38, facingLeft: false);
    _drawFarmTurkey(ctx, w * 0.76, h * 0.78, 0.38, facingLeft: true);
    _drawPastureWarningSign(ctx, w * 0.91, h * 0.78, 0.28);
  }

  // =========================================================================
  // 12. CITY / ROOFTOPS / 3-LEVEL SEWERS (2160x1800, +100% TALLER)
  // =========================================================================

  static void _drawBrickBuilding(
    CanvasRenderingContext2D ctx,
    double x,
    double topY,
    double width,
    double height, {
    required String brickColor,
    required String awningColor,
    required Random rng,
    bool hasWaterTower = false,
    bool hasAntenna = false,
  }) {
    ctx.save();
    // Main warm brick facade!
    ctx.fillStyle = brickColor.toJS;
    ctx.strokeStyle = '#241418'.toJS;
    ctx.lineWidth = 4.0;
    ctx.fillRect(x, topY, width, height);
    ctx.strokeRect(x, topY, width, height);

    // Brick masonry mortar courses so explosions sample warm brick + mortar tones!
    ctx.strokeStyle = 'rgba(235, 220, 200, 0.20)'.toJS;
    ctx.lineWidth = 1.6;
    for (double by = topY + 28; by < topY + height - 20; by += 18.0) {
      ctx.beginPath();
      ctx.moveTo(x + 2, by);
      ctx.lineTo(x + width - 2, by);
      ctx.stroke();
    }

    // Layered tar & concrete cornice rooftop ledge!
    ctx.fillStyle = '#474f5c'.toJS;
    ctx.strokeStyle = '#1b1f26'.toJS;
    ctx.lineWidth = 3.5;
    ctx.fillRect(x - 10, topY - 14, width + 20, 22);
    ctx.strokeRect(x - 10, topY - 14, width + 20, 22);
    ctx.fillStyle = '#232830'.toJS;
    ctx.fillRect(x - 6, topY - 16, width + 12, 8);

    // Apartment windows!
    for (double wy = topY + 34; wy < topY + height - 120; wy += 64.0) {
      for (double wx = x + 28; wx < x + width - 48; wx += 58.0) {
        ctx.fillStyle = (rng.nextInt(3) != 0 ? '#ffe478' : '#56d4ff').toJS;
        ctx.strokeStyle = '#1b1f26'.toJS;
        ctx.lineWidth = 2.4;
        ctx.fillRect(wx, wy, 30, 38);
        ctx.strokeRect(wx, wy, 30, 38);
      }
    }

    // Fire escape zig-zag balconies on right facade edge!
    ctx.strokeStyle = '#222833'.toJS;
    ctx.lineWidth = 3.2;
    for (double fy = topY + 72; fy < topY + height - 150; fy += 128.0) {
      ctx.strokeRect(x + width - 36, fy, 48, 22);
      ctx.beginPath();
      ctx.moveTo(x + width - 26, fy + 22);
      ctx.lineTo(x + width + 4, fy + 86);
      ctx.stroke();
    }

    // Striped street-level shop awning!
    final double awY = topY + height - 92;
    for (int s = 0; s < 6; s++) {
      final double sx = x + 16 + s * ((width - 32) / 6.0);
      final double sw = (width - 32) / 6.0;
      ctx.fillStyle = (s.isEven ? awningColor : '#ffffff').toJS;
      ctx.strokeStyle = '#1b1f26'.toJS;
      ctx.lineWidth = 2.0;
      ctx.fillRect(sx, awY, sw, 26);
      ctx.strokeRect(sx, awY, sw, 26);
    }

    // Rooftop wooden water tower on stilts!
    if (hasWaterTower) {
      final double wtx = x + width * 0.28;
      ctx.strokeStyle = '#2b313d'.toJS;
      ctx.lineWidth = 3.6;
      ctx.beginPath();
      ctx.moveTo(wtx - 24, topY - 14);
      ctx.lineTo(wtx - 16, topY - 62);
      ctx.moveTo(wtx + 24, topY - 14);
      ctx.lineTo(wtx + 16, topY - 62);
      ctx.stroke();
      ctx.fillStyle = '#a66b38'.toJS;
      ctx.strokeStyle = '#381e0a'.toJS;
      ctx.fillRect(wtx - 26, topY - 110, 52, 50);
      ctx.strokeRect(wtx - 26, topY - 110, 52, 50);
      ctx.fillStyle = '#5c6675'.toJS;
      ctx.beginPath();
      ctx.moveTo(wtx - 30, topY - 110);
      ctx.lineTo(wtx, topY - 134);
      ctx.lineTo(wtx + 30, topY - 110);
      ctx.closePath();
      ctx.fill();
      ctx.stroke();
    }

    // Rooftop TV Antenna!
    if (hasAntenna) {
      final double ax = x + width * 0.72;
      ctx.strokeStyle = '#d4dce8'.toJS;
      ctx.lineWidth = 3.0;
      ctx.beginPath();
      ctx.moveTo(ax, topY - 14);
      ctx.lineTo(ax, topY - 82);
      ctx.moveTo(ax - 22, topY - 66);
      ctx.lineTo(ax + 22, topY - 66);
      ctx.moveTo(ax - 15, topY - 50);
      ctx.lineTo(ax + 15, topY - 50);
      ctx.stroke();
    }
    ctx.restore();
  }

  /// Draws a Miami-style neon rooftop billboard featuring the "Zooblast" game
  /// title and the cool sunglasses shark leaping over synthwave surf.
  static void _drawMiamiZooblastBillboard(
    CanvasRenderingContext2D ctx,
    double cx,
    double baseY,
    double scale,
  ) {
    ctx.save();
    ctx.translate(cx, baseY);
    ctx.scale(scale, scale);

    // Steel support trusses & rooftop spotlights anchoring the billboard.
    ctx.fillStyle = '#2b3342'.toJS;
    ctx.strokeStyle = '#0f141c'.toJS;
    ctx.lineWidth = 2.8;
    for (final double px in const [-92.0, 92.0]) {
      ctx.fillRect(px - 6, -24, 12, 30);
      ctx.strokeRect(px - 6, -24, 12, 30);
    }
    ctx.fillStyle = '#475569'.toJS;
    ctx.fillRect(-132, -26, 264, 7);
    ctx.strokeRect(-132, -26, 264, 7);
    for (final double lx in const [-74.0, 0.0, 74.0]) {
      ctx.fillStyle = '#ffe066'.toJS;
      ctx.beginPath();
      ctx.arc(lx, -22, 3.6, 0, pi * 2.0);
      ctx.fill();
    }

    // Outer steel & hot-neon pink/cyan Miami frame.
    ctx.fillStyle = '#121524'.toJS;
    ctx.strokeStyle = '#090b12'.toJS;
    ctx.lineWidth = 4.0;
    ctx.beginPath();
    ctx.roundRect(-132, -158, 264, 134, 12.0.toJS);
    ctx.fill();
    ctx.stroke();

    ctx.strokeStyle = '#ff2e93'.toJS;
    ctx.lineWidth = 4.2;
    ctx.beginPath();
    ctx.roundRect(-127, -153, 254, 124, 9.0.toJS);
    ctx.stroke();

    ctx.strokeStyle = '#00f5d4'.toJS;
    ctx.lineWidth = 2.0;
    ctx.beginPath();
    ctx.roundRect(-122, -148, 244, 114, 7.0.toJS);
    ctx.stroke();

    // Clipped Miami Vice sunset & synthwave ocean artwork inside panel!
    ctx.save();
    ctx.beginPath();
    ctx.roundRect(-120, -146, 240, 110, 6.0.toJS);
    ctx.clip();

    // Twilight purple -> hot magenta -> warm Miami sunset sky gradient.
    final CanvasGradient miamiSky = ctx.createLinearGradient(0, -146, 0, -36);
    miamiSky.addColorStop(0.0, '#160b36');
    miamiSky.addColorStop(0.42, '#6d1360');
    miamiSky.addColorStop(0.75, '#f43f6a');
    miamiSky.addColorStop(1.0, '#ff9f43');
    ctx.fillStyle = miamiSky;
    ctx.fillRect(-120, -146, 240, 110);

    // Striped retro Miami setting sun on left-center!
    final CanvasGradient sunGrad = ctx.createLinearGradient(0, -132, 0, -56);
    sunGrad.addColorStop(0.0, '#fff36b');
    sunGrad.addColorStop(0.55, '#ff7b3b');
    sunGrad.addColorStop(1.0, '#ff2e93');
    ctx.fillStyle = sunGrad;
    ctx.beginPath();
    ctx.arc(-50, -88, 38, 0, pi * 2.0);
    ctx.fill();
    // Classic 80s horizontal scanline cutouts across lower half of sun.
    ctx.fillStyle = '#8b155f'.toJS;
    for (final List<double> bar in const [
      [-86.0, 2.5],
      [-78.0, 3.2],
      [-69.0, 4.0],
      [-59.0, 4.8],
    ]) {
      ctx.fillRect(-92, bar[0], 84, bar[1]);
    }

    // Distant Miami Art Deco hotel silhouettes & left/right palm trees.
    ctx.fillStyle = '#1b0c3b'.toJS;
    for (final List<double> deco in const [
      [-114.0, -78.0, 16.0],
      [-94.0, -86.0, 14.0],
      [-26.0, -76.0, 14.0],
      [-8.0, -84.0, 16.0],
    ]) {
      ctx.fillRect(deco[0], deco[1], deco[2], -46 - deco[1]);
    }
    // Silhouetted Miami palm tree curving up on far left edge.
    ctx.strokeStyle = '#120826'.toJS;
    ctx.lineWidth = 4.6;
    ctx.lineCap = 'round';
    ctx.beginPath();
    ctx.moveTo(-114, -44);
    ctx.quadraticCurveTo(-110, -84, -96, -110);
    ctx.stroke();
    ctx.fillStyle = '#120826'.toJS;
    for (final double ang in const [-2.7, -2.0, -1.2, -0.4, 0.35]) {
      ctx.save();
      ctx.translate(-96, -110);
      ctx.rotate(ang);
      ctx.beginPath();
      ctx.ellipse(11, 0, 12, 3.2, 0, 0, pi * 2.0);
      ctx.fill();
      ctx.restore();
    }

    // Neon aqua Miami ocean bay strip along the billboard bottom!
    final CanvasGradient waterGrad = ctx.createLinearGradient(0, -56, 0, -34);
    waterGrad.addColorStop(0.0, '#00f5d4');
    waterGrad.addColorStop(0.5, '#0891b2');
    waterGrad.addColorStop(1.0, '#0c2340');
    ctx.fillStyle = waterGrad;
    ctx.fillRect(-120, -56, 240, 22);
    ctx.strokeStyle = 'rgba(255, 255, 255, 0.72)'.toJS;
    ctx.lineWidth = 2.0;
    ctx.beginPath();
    ctx.moveTo(-120, -55);
    for (double wx = -108; wx <= 120; wx += 18.0) {
      ctx.quadraticCurveTo(wx - 9, -59, wx, -55);
    }
    ctx.stroke();

    // Sunglass Shark leaping dynamically from the right Miami surf!
    ctx.save();
    ctx.translate(68, -74);
    // Curved blue-grey dorsal torso & snout facing left-upward.
    final CanvasGradient sharkGrad =
        ctx.createLinearGradient(-46, -40, 28, 36);
    sharkGrad.addColorStop(0.0, '#4f8cb5');
    sharkGrad.addColorStop(0.55, '#2b5878');
    sharkGrad.addColorStop(1.0, '#18374f');
    ctx.fillStyle = sharkGrad;
    ctx.strokeStyle = '#09111c'.toJS;
    ctx.lineWidth = 2.6;
    // Tall swept dorsal fin.
    ctx.beginPath();
    ctx.moveTo(8, -22);
    ctx.quadraticCurveTo(22, -48, 34, -46);
    ctx.quadraticCurveTo(30, -28, 32, -10);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    // Main leaping shark body.
    ctx.beginPath();
    ctx.moveTo(42, 42);
    ctx.quadraticCurveTo(36, -12, -8, -32);
    ctx.quadraticCurveTo(-46, -42, -52, -26);
    ctx.quadraticCurveTo(-44, -14, -18, -10);
    ctx.quadraticCurveTo(-44, -2, -38, 10);
    ctx.quadraticCurveTo(-18, 12, 2, 42);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    // Crisp white shark underbelly + wide toothy grin!
    ctx.fillStyle = '#f1f5f9'.toJS;
    ctx.beginPath();
    ctx.moveTo(16, 40);
    ctx.quadraticCurveTo(4, 14, -16, -2);
    ctx.quadraticCurveTo(-4, -8, 18, 8);
    ctx.quadraticCurveTo(26, 22, 32, 40);
    ctx.closePath();
    ctx.fill();
    // Gill slits on cheek.
    ctx.strokeStyle = '#0f2336'.toJS;
    ctx.lineWidth = 1.8;
    for (final double gx in const [-6.0, -1.0, 4.0]) {
      ctx.beginPath();
      ctx.moveTo(gx, -8);
      ctx.quadraticCurveTo(gx + 3, -1, gx + 1, 6);
      ctx.stroke();
    }
    // Pectoral fin sweeping right.
    ctx.fillStyle = '#366f96'.toJS;
    ctx.strokeStyle = '#09111c'.toJS;
    ctx.lineWidth = 2.2;
    ctx.beginPath();
    ctx.moveTo(14, 4);
    ctx.quadraticCurveTo(38, 10, 44, 24);
    ctx.quadraticCurveTo(24, 22, 8, 14);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    // Open jaw interior + white shark teeth + pink tongue!
    ctx.fillStyle = '#7f1d3a'.toJS;
    ctx.beginPath();
    ctx.moveTo(-42, -20);
    ctx.quadraticCurveTo(-18, -12, -16, -6);
    ctx.quadraticCurveTo(-24, 4, -36, 4);
    ctx.closePath();
    ctx.fill();
    ctx.fillStyle = '#fb7185'.toJS;
    ctx.beginPath();
    ctx.ellipse(-25, 0, 7, 3.2, -0.2, 0, pi * 2.0);
    ctx.fill();
    ctx.fillStyle = '#ffffff'.toJS;
    for (double tx = -42; tx <= -24; tx += 5.5) {
      ctx.beginPath();
      ctx.moveTo(tx, -19);
      ctx.lineTo(tx + 2.6, -13);
      ctx.lineTo(tx + 5.0, -18);
      ctx.closePath();
      ctx.fill();
    }

    // Iconic Black Wayfarer Sunglasses with gold rivets & Miami neon sheen!
    ctx.save();
    ctx.translate(-27, -27);
    ctx.rotate(-0.18);
    ctx.fillStyle = '#0b0e14'.toJS;
    ctx.strokeStyle = '#05070a'.toJS;
    ctx.lineWidth = 1.6;
    ctx.beginPath();
    ctx.roundRect(-14, -5.5, 13, 9.2, 2.5.toJS);
    ctx.roundRect(1.5, -5.5, 12.5, 9.0, 2.5.toJS);
    ctx.fill();
    ctx.stroke();
    // Nose bridge & temple arm.
    ctx.fillRect(-2, -4.5, 4.5, 2.8);
    ctx.fillRect(13.5, -4.5, 10.0, 2.6);
    // Gold wayfarer rivets.
    ctx.fillStyle = '#ffd166'.toJS;
    ctx.fillRect(-13.0, -4.2, 2.0, 1.4);
    ctx.fillRect(11.6, -4.2, 2.0, 1.4);
    // Glossy cyan-white diagonal Miami lens sheen.
    ctx.strokeStyle = '#67e8f9'.toJS;
    ctx.lineWidth = 1.6;
    ctx.beginPath();
    ctx.moveTo(-10.5, 1.6);
    ctx.lineTo(-5.2, -3.2);
    ctx.moveTo(4.8, 1.6);
    ctx.lineTo(10.0, -3.2);
    ctx.stroke();
    ctx.restore();

    // Neon ocean splash droplets around shark waist!
    ctx.fillStyle = '#a5f3fc'.toJS;
    for (final List<double> drop in const [
      [-10.0, 22.0, 3.2],
      [-2.0, 16.0, 2.4],
      [34.0, 20.0, 3.0],
      [42.0, 13.0, 2.2],
    ]) {
      ctx.beginPath();
      ctx.arc(drop[0], drop[1], drop[2], 0, pi * 2.0);
      ctx.fill();
    }
    ctx.restore();

    // Bold Miami-style "Zooblast" neon game title!
    ctx.save();
    ctx.font = 'italic 900 32px "Trebuchet MS", "Arial Black", sans-serif';
    ctx.textAlign = 'center';
    ctx.textBaseline = 'middle';
    // Hot-pink neon shadow offset.
    ctx.fillStyle = '#ff2e93'.toJS;
    ctx.fillText('Zooblast', -42, -108);
    // Deep twilight outline + bright cyan-white Miami chrome fill.
    ctx.strokeStyle = '#120826'.toJS;
    ctx.lineWidth = 5.2;
    ctx.strokeText('Zooblast', -45, -111);
    final CanvasGradient titleGrad = ctx.createLinearGradient(0, -126, 0, -96);
    titleGrad.addColorStop(0.0, '#ffffff');
    titleGrad.addColorStop(0.55, '#67e8f9');
    titleGrad.addColorStop(1.0, '#ff85d0');
    ctx.fillStyle = titleGrad;
    ctx.fillText('Zooblast', -45, -111);
    // Neon Miami swoosh underline beneath "Zooblast".
    ctx.strokeStyle = '#00f5d4'.toJS;
    ctx.lineWidth = 2.8;
    ctx.beginPath();
    ctx.moveTo(-108, -92);
    ctx.quadraticCurveTo(-45, -86, 12, -94);
    ctx.stroke();
    ctx.restore();

    ctx.restore();
    ctx.restore();
  }

  /// Draws a cheeky cartoon sewer rat perched on a ledge or pipe, optionally
  /// next to a wedge of Swiss cheese.
  static void _drawSewerRat(
    CanvasRenderingContext2D ctx,
    double x,
    double baseY,
    double scale, {
    bool facingLeft = false,
    bool hasCheese = false,
  }) {
    ctx.save();
    ctx.translate(x, baseY);
    ctx.scale(scale * (facingLeft ? -1.0 : 1.0), scale);

    // Optional Swiss cheese wedge resting by the rat's front paws!
    if (hasCheese) {
      ctx.fillStyle = '#fde047'.toJS;
      ctx.strokeStyle = '#a16207'.toJS;
      ctx.lineWidth = 1.8;
      ctx.beginPath();
      ctx.moveTo(19, 0);
      ctx.lineTo(34, 0);
      ctx.lineTo(29, -10);
      ctx.closePath();
      ctx.fill();
      ctx.stroke();
      ctx.fillStyle = '#ca8a04'.toJS;
      ctx.beginPath();
      ctx.arc(25, -3.5, 1.5, 0, pi * 2.0);
      ctx.arc(29, -6.0, 1.2, 0, pi * 2.0);
      ctx.fill();
    }

    // Long curvy pink rat tail trailing behind.
    ctx.strokeStyle = '#f48fb1'.toJS;
    ctx.lineWidth = 2.8;
    ctx.lineCap = 'round';
    ctx.beginPath();
    ctx.moveTo(-12, -4);
    ctx.quadraticCurveTo(-24, -2, -26, -11);
    ctx.quadraticCurveTo(-27, -18, -33, -15);
    ctx.stroke();

    // Cute pink paws gripping the ledge.
    ctx.fillStyle = '#fda4af'.toJS;
    ctx.strokeStyle = '#1e293b'.toJS;
    ctx.lineWidth = 1.5;
    for (final double px in const [-6.0, 7.0]) {
      ctx.beginPath();
      ctx.ellipse(px, -1.5, 4.2, 2.2, 0, 0, pi * 2.0);
      ctx.fill();
      ctx.stroke();
    }

    // Plump grey-slate rat torso + lighter belly.
    ctx.fillStyle = '#6b7280'.toJS;
    ctx.strokeStyle = '#1e293b'.toJS;
    ctx.lineWidth = 2.2;
    ctx.beginPath();
    ctx.ellipse(-1, -8, 13, 8.2, -0.06, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#cbd5e1'.toJS;
    ctx.beginPath();
    ctx.ellipse(1, -5.5, 8.5, 4.2, 0, 0, pi);
    ctx.fill();

    // Round pink-lined back ear, pointed snout, buck teeth & glowing eye!
    ctx.fillStyle = '#64748b'.toJS;
    ctx.strokeStyle = '#1e293b'.toJS;
    ctx.lineWidth = 1.8;
    ctx.beginPath();
    ctx.arc(3, -17, 5.2, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#fda4af'.toJS;
    ctx.beginPath();
    ctx.arc(3, -17, 2.8, 0, pi * 2.0);
    ctx.fill();

    // Pointed rat head & snout.
    ctx.fillStyle = '#788292'.toJS;
    ctx.strokeStyle = '#1e293b'.toJS;
    ctx.lineWidth = 2.0;
    ctx.beginPath();
    ctx.moveTo(5, -15);
    ctx.quadraticCurveTo(16, -15, 21, -8);
    ctx.quadraticCurveTo(14, -3, 5, -5);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Front pink-lined ear.
    ctx.fillStyle = '#64748b'.toJS;
    ctx.beginPath();
    ctx.arc(7, -16.5, 4.6, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#fda4af'.toJS;
    ctx.beginPath();
    ctx.arc(7, -16.5, 2.4, 0, pi * 2.0);
    ctx.fill();

    // Tiny buck tooth + bright pink twitchy nose!
    ctx.fillStyle = '#ffffff'.toJS;
    ctx.fillRect(15.5, -6.2, 2.5, 2.4);
    ctx.fillStyle = '#f43f5e'.toJS;
    ctx.beginPath();
    ctx.arc(21.2, -8.2, 2.3, 0, pi * 2.0);
    ctx.fill();

    // Glowing mischievous rat eye & whiskers.
    ctx.fillStyle = '#fde047'.toJS;
    ctx.beginPath();
    ctx.arc(12.2, -11.5, 2.4, 0, pi * 2.0);
    ctx.fill();
    ctx.fillStyle = '#0f172a'.toJS;
    ctx.beginPath();
    ctx.arc(12.7, -11.5, 1.1, 0, pi * 2.0);
    ctx.fill();
    ctx.strokeStyle = '#e2e8f0'.toJS;
    ctx.lineWidth = 1.0;
    ctx.beginPath();
    ctx.moveTo(18, -8.5);
    ctx.lineTo(25, -11.5);
    ctx.moveTo(18, -7.2);
    ctx.lineTo(26, -6.5);
    ctx.stroke();

    ctx.restore();
  }

  /// Draws a glossy brown sewer cockroach on a pipe or ledge.
  static void _drawSewerRoach(
    CanvasRenderingContext2D ctx,
    double x,
    double baseY,
    double scale, {
    bool facingLeft = false,
  }) {
    ctx.save();
    ctx.translate(x, baseY);
    ctx.scale(scale * (facingLeft ? -1.0 : 1.0), scale);

    // Six spindly legs.
    ctx.strokeStyle = '#291509'.toJS;
    ctx.lineWidth = 1.4;
    ctx.beginPath();
    for (final double lx in [-7.0, 0.0, 6.0]) {
      ctx.moveTo(lx, -3.0);
      ctx.lineTo(lx - 3.5, 0.0);
      ctx.moveTo(lx, -5.0);
      ctx.lineTo(lx + 2.5, -8.5);
    }
    ctx.stroke();

    // Long swept-back antennae.
    ctx.lineWidth = 1.1;
    ctx.beginPath();
    ctx.moveTo(10.0, -5.5);
    ctx.quadraticCurveTo(18.0, -14.0, 24.0, -12.0);
    ctx.moveTo(10.0, -4.0);
    ctx.quadraticCurveTo(19.0, -9.0, 25.0, -5.0);
    ctx.stroke();

    // Carapace body.
    ctx.fillStyle = '#5c2d14'.toJS;
    ctx.strokeStyle = '#241005'.toJS;
    ctx.lineWidth = 1.5;
    ctx.beginPath();
    ctx.ellipse(0.0, -5.0, 10.5, 4.4, -0.05, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();

    // Wing segment sheen + pronotum shield.
    ctx.fillStyle = '#7c3f1d'.toJS;
    ctx.beginPath();
    ctx.ellipse(6.5, -5.2, 4.2, 3.4, 0, 0, pi * 2.0);
    ctx.fill();
    ctx.strokeStyle = '#3b1b0a'.toJS;
    ctx.lineWidth = 1.0;
    ctx.beginPath();
    ctx.moveTo(-6.0, -5.0);
    ctx.lineTo(2.0, -5.2);
    ctx.stroke();

    ctx.restore();
  }

  /// Draws a warty swamp-green sewer frog perched on a pipe or ledge.
  static void _drawSewerFrog(
    CanvasRenderingContext2D ctx,
    double x,
    double baseY,
    double scale, {
    bool facingLeft = false,
  }) {
    ctx.save();
    ctx.translate(x, baseY);
    ctx.scale(scale * (facingLeft ? -1.0 : 1.0), scale);

    // Folded hind leg.
    ctx.fillStyle = '#15803d'.toJS;
    ctx.strokeStyle = '#052e16'.toJS;
    ctx.lineWidth = 1.6;
    ctx.beginPath();
    ctx.ellipse(-6.0, -4.5, 6.5, 4.5, -0.35, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();

    // Plump frog torso.
    ctx.fillStyle = '#22c55e'.toJS;
    ctx.beginPath();
    ctx.ellipse(1.5, -7.5, 9.5, 6.8, -0.15, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();

    // Pale lime belly/throat.
    ctx.fillStyle = '#bef264'.toJS;
    ctx.beginPath();
    ctx.ellipse(4.5, -5.2, 6.0, 3.5, 0.1, 0, pi * 2.0);
    ctx.fill();

    // Front leg.
    ctx.strokeStyle = '#052e16'.toJS;
    ctx.lineWidth = 2.0;
    ctx.beginPath();
    ctx.moveTo(6.5, -5.0);
    ctx.lineTo(8.5, 0.0);
    ctx.lineTo(11.5, 0.0);
    ctx.stroke();

    // Bulging golden eye + dark pupil + wide grin.
    ctx.fillStyle = '#facc15'.toJS;
    ctx.strokeStyle = '#052e16'.toJS;
    ctx.lineWidth = 1.4;
    ctx.beginPath();
    ctx.arc(6.0, -13.5, 3.4, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#0f172a'.toJS;
    ctx.beginPath();
    ctx.ellipse(6.5, -13.5, 1.5, 1.0, 0, 0, pi * 2.0);
    ctx.fill();

    ctx.strokeStyle = '#14532d'.toJS;
    ctx.lineWidth = 1.3;
    ctx.beginPath();
    ctx.moveTo(4.0, -8.5);
    ctx.quadraticCurveTo(8.5, -7.2, 11.0, -9.2);
    ctx.stroke();

    ctx.restore();
  }

  /// Draws a sewer spider dangling on a silk thread from a ceiling or pipe.
  static void _drawSewerSpider(
    CanvasRenderingContext2D ctx,
    double x,
    double ceilingY,
    double scale, {
    double dropLength = 26.0,
  }) {
    ctx.save();
    ctx.translate(x, ceilingY);
    ctx.scale(scale, scale);

    // Silk web line.
    ctx.strokeStyle = 'rgba(226, 232, 240, 0.65)'.toJS;
    ctx.lineWidth = 1.1;
    ctx.beginPath();
    ctx.moveTo(0, 0);
    ctx.lineTo(0, dropLength);
    ctx.stroke();

    ctx.translate(0, dropLength);

    // Eight jointed legs.
    ctx.strokeStyle = '#0f172a'.toJS;
    ctx.lineWidth = 1.6;
    ctx.beginPath();
    for (int side = -1; side <= 1; side += 2) {
      for (final double dy in [-4.0, -1.0, 2.5, 5.5]) {
        ctx.moveTo(side * 3.0, dy);
        ctx.lineTo(side * 9.5, dy - 3.5);
        ctx.lineTo(side * 12.5, dy + 2.5);
      }
    }
    ctx.stroke();

    // Plump abdomen & head.
    ctx.fillStyle = '#1e1b4b'.toJS;
    ctx.strokeStyle = '#020617'.toJS;
    ctx.lineWidth = 1.5;
    ctx.beginPath();
    ctx.arc(0, -1.5, 5.2, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.beginPath();
    ctx.arc(0, 4.5, 3.6, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();

    // Glowing red spider eyes.
    ctx.fillStyle = '#ef4444'.toJS;
    ctx.beginPath();
    ctx.arc(-1.4, 5.8, 1.0, 0, pi * 2.0);
    ctx.arc(1.4, 5.8, 1.0, 0, pi * 2.0);
    ctx.fill();

    ctx.restore();
  }

  /// Draws a little bat hanging upside-down from a sewer ceiling or pipe.
  static void _drawSewerBat(
    CanvasRenderingContext2D ctx,
    double x,
    double ceilingY,
    double scale,
  ) {
    ctx.save();
    ctx.translate(x, ceilingY);
    ctx.scale(scale, scale);

    // Claws gripping ceiling.
    ctx.strokeStyle = '#94a3b8'.toJS;
    ctx.lineWidth = 1.4;
    ctx.beginPath();
    ctx.moveTo(-3.0, 0.0);
    ctx.lineTo(-2.0, 4.5);
    ctx.moveTo(3.0, 0.0);
    ctx.lineTo(2.0, 4.5);
    ctx.stroke();

    // Folded bat wings wrapping the body.
    ctx.fillStyle = '#334155'.toJS;
    ctx.strokeStyle = '#0f172a'.toJS;
    ctx.lineWidth = 1.6;
    ctx.beginPath();
    ctx.moveTo(0, 4.0);
    ctx.quadraticCurveTo(-11.0, 8.0, -7.5, 20.0);
    ctx.lineTo(-3.0, 17.0);
    ctx.lineTo(0, 21.0);
    ctx.lineTo(3.0, 17.0);
    ctx.lineTo(7.5, 20.0);
    ctx.quadraticCurveTo(11.0, 8.0, 0, 4.0);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Fuzzy head + pointy ears at the bottom (upside-down).
    ctx.fillStyle = '#475569'.toJS;
    ctx.beginPath();
    ctx.arc(0, 18.5, 4.6, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.beginPath();
    ctx.moveTo(-3.8, 21.0);
    ctx.lineTo(-5.5, 26.5);
    ctx.lineTo(-1.0, 22.8);
    ctx.moveTo(3.8, 21.0);
    ctx.lineTo(5.5, 26.5);
    ctx.lineTo(1.0, 22.8);
    ctx.fill();
    ctx.stroke();

    // Amber eyes.
    ctx.fillStyle = '#fbbf24'.toJS;
    ctx.beginPath();
    ctx.arc(-1.6, 19.2, 1.0, 0, pi * 2.0);
    ctx.arc(1.6, 19.2, 1.0, 0, pi * 2.0);
    ctx.fill();

    ctx.restore();
  }

  /// Draws a wiggly segmented worm poking out of a damp sewer mound.
  static void _drawSewerWorm(
    CanvasRenderingContext2D ctx,
    double x,
    double baseY,
    double scale, {
    bool facingLeft = false,
  }) {
    ctx.save();
    ctx.translate(x, baseY);
    ctx.scale(scale * (facingLeft ? -1.0 : 1.0), scale);

    // Small mud mound.
    ctx.fillStyle = '#451a03'.toJS;
    ctx.strokeStyle = '#1c0a00'.toJS;
    ctx.lineWidth = 1.4;
    ctx.beginPath();
    ctx.ellipse(0, 0, 9.0, 3.2, 0, pi, pi * 2.0);
    ctx.fill();
    ctx.stroke();

    // Segmented body curving up and forward.
    final List<List<double>> segs = [
      [-1.0, -3.5, 3.4],
      [1.0, -7.2, 3.3],
      [4.2, -10.2, 3.2],
      [8.0, -11.4, 3.3],
      [11.8, -10.6, 3.4],
    ];
    for (int i = 0; i < segs.length; i++) {
      ctx.fillStyle = (i == 2 ? '#fda4af' : '#fb7185').toJS;
      ctx.strokeStyle = '#9f1239'.toJS;
      ctx.lineWidth = 1.3;
      ctx.beginPath();
      ctx.arc(segs[i][0], segs[i][1], segs[i][2], 0, pi * 2.0);
      ctx.fill();
      ctx.stroke();
    }

    // Tiny eye dot.
    ctx.fillStyle = '#0f172a'.toJS;
    ctx.beginPath();
    ctx.arc(13.2, -11.4, 0.9, 0, pi * 2.0);
    ctx.fill();

    ctx.restore();
  }

  /// Draws a bumpy olive-green sewer alligator resting on the tunnel floor.
  static void _drawSewerAlligator(
    CanvasRenderingContext2D ctx,
    double x,
    double baseY,
    double scale, {
    bool facingLeft = false,
  }) {
    ctx.save();
    ctx.translate(x, baseY);
    ctx.scale(scale * (facingLeft ? -1.0 : 1.0), scale);

    // Long ridged tail sweeping behind.
    ctx.fillStyle = '#4d7c0f'.toJS;
    ctx.strokeStyle = '#1a2e05'.toJS;
    ctx.lineWidth = 2.0;
    ctx.beginPath();
    ctx.moveTo(-22, -6);
    ctx.quadraticCurveTo(-48, -3, -64, -10);
    ctx.quadraticCurveTo(-46, 2, -20, 0);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Main low-slung body.
    ctx.fillStyle = '#65a30d'.toJS;
    ctx.beginPath();
    ctx.ellipse(2, -9, 28, 10, 0, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();

    // Pale ribbed belly.
    ctx.fillStyle = '#fef08a'.toJS;
    ctx.beginPath();
    ctx.ellipse(4, -3.5, 22, 4.5, 0, 0, pi);
    ctx.fill();

    // Dorsal back scutes.
    ctx.fillStyle = '#365314'.toJS;
    for (final double sx in [-34.0, -24.0, -14.0, -4.0, 6.0, 14.0]) {
      ctx.beginPath();
      ctx.moveTo(sx - 3.5, -14.0);
      ctx.lineTo(sx, -20.5);
      ctx.lineTo(sx + 3.5, -14.0);
      ctx.closePath();
      ctx.fill();
      ctx.stroke();
    }

    // Long toothy snout & jaw.
    ctx.fillStyle = '#65a30d'.toJS;
    ctx.beginPath();
    ctx.moveTo(22, -14);
    ctx.lineTo(54, -10);
    ctx.quadraticCurveTo(58, -6, 52, -3);
    ctx.lineTo(24, -4);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Jagged white teeth along the grin!
    ctx.fillStyle = '#ffffff'.toJS;
    for (final double tx in [30.0, 36.0, 42.0, 48.0]) {
      ctx.beginPath();
      ctx.moveTo(tx - 1.8, -5.5);
      ctx.lineTo(tx, -2.0);
      ctx.lineTo(tx + 1.8, -5.5);
      ctx.closePath();
      ctx.fill();
    }

    // Yellow slit eye bump.
    ctx.fillStyle = '#facc15'.toJS;
    ctx.beginPath();
    ctx.arc(28, -16.5, 3.6, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#0f172a'.toJS;
    ctx.fillRect(27.4, -19.0, 1.4, 5.0);

    // Stubby clawed legs.
    ctx.fillStyle = '#4d7c0f'.toJS;
    for (final double lx in [-12.0, 14.0]) {
      ctx.beginPath();
      ctx.ellipse(lx, -2.0, 5.5, 3.5, 0.1, 0, pi * 2.0);
      ctx.fill();
      ctx.stroke();
    }

    ctx.restore();
  }

  /// Draws a pizza-loving ninja-turtle homage standing in the sewer!
  static void _drawNinjaTurtleHomage(
    CanvasRenderingContext2D ctx,
    double x,
    double baseY,
    double scale, {
    bool facingLeft = false,
    String bandanaColor = '#ef4444',
  }) {
    ctx.save();
    ctx.translate(x, baseY);
    ctx.scale(scale * (facingLeft ? -1.0 : 1.0), scale);

    // Domed dark-brown/olive back shell peeking behind torso.
    ctx.fillStyle = '#78350f'.toJS;
    ctx.strokeStyle = '#1c1917'.toJS;
    ctx.lineWidth = 2.0;
    ctx.beginPath();
    ctx.ellipse(-5.5, -21.0, 10.5, 13.5, -0.1, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();

    // Legs & two-toed turtle feet.
    ctx.fillStyle = '#22c55e'.toJS;
    for (final double lx in [-5.0, 5.0]) {
      ctx.fillRect(lx - 3.0, -10.0, 6.0, 10.0);
      ctx.strokeRect(lx - 3.0, -10.0, 6.0, 10.0);
      ctx.beginPath();
      ctx.ellipse(lx + 1.5, -1.5, 4.5, 2.4, 0, 0, pi * 2.0);
      ctx.fill();
      ctx.stroke();
    }

    // Green torso + yellow-tan segmented plastron.
    ctx.fillStyle = '#22c55e'.toJS;
    ctx.beginPath();
    ctx.ellipse(1.0, -21.0, 9.5, 12.0, 0, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#fde047'.toJS;
    ctx.beginPath();
    ctx.ellipse(2.5, -21.0, 6.5, 9.5, 0, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();

    // Utility belt + buckle.
    ctx.fillStyle = '#713f12'.toJS;
    ctx.fillRect(-7.5, -16.5, 17.0, 4.2);
    ctx.strokeRect(-7.5, -16.5, 17.0, 4.2);
    ctx.fillStyle = '#facc15'.toJS;
    ctx.fillRect(0.0, -16.8, 4.8, 4.8);

    // Round green head.
    ctx.fillStyle = '#22c55e'.toJS;
    ctx.beginPath();
    ctx.arc(2.0, -37.5, 8.2, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();

    // Signature colourful eye-mask bandana + trailing ribbon tails!
    ctx.fillStyle = bandanaColor.toJS;
    ctx.beginPath();
    ctx.moveTo(-6.5, -40.5);
    ctx.lineTo(-16.0, -44.0);
    ctx.lineTo(-13.5, -38.5);
    ctx.lineTo(-17.0, -35.0);
    ctx.lineTo(-6.5, -36.5);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    ctx.fillRect(-6.2, -41.0, 16.4, 5.4);
    ctx.strokeRect(-6.2, -41.0, 16.4, 5.4);

    // Determined white eyes inside the mask + big happy grin.
    ctx.fillStyle = '#ffffff'.toJS;
    ctx.beginPath();
    ctx.ellipse(1.8, -38.4, 2.0, 1.5, 0, 0, pi * 2.0);
    ctx.ellipse(6.5, -38.4, 2.0, 1.5, 0, 0, pi * 2.0);
    ctx.fill();
    ctx.fillStyle = '#0f172a'.toJS;
    ctx.beginPath();
    ctx.arc(2.3, -38.4, 0.9, 0, pi * 2.0);
    ctx.arc(7.0, -38.4, 0.9, 0, pi * 2.0);
    ctx.fill();

    ctx.strokeStyle = '#14532d'.toJS;
    ctx.lineWidth = 1.6;
    ctx.beginPath();
    ctx.arc(3.5, -34.0, 3.8, 0.1, pi - 0.2);
    ctx.stroke();

    // Outstretched arm holding a cheesy pepperoni pizza slice!
    ctx.strokeStyle = '#1c1917'.toJS;
    ctx.fillStyle = '#22c55e'.toJS;
    ctx.lineWidth = 2.0;
    ctx.beginPath();
    ctx.moveTo(7.0, -25.0);
    ctx.lineTo(17.0, -27.5);
    ctx.lineTo(17.0, -23.0);
    ctx.lineTo(7.0, -21.0);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Pepperoni pizza slice!
    ctx.fillStyle = '#facc15'.toJS;
    ctx.strokeStyle = '#92400e'.toJS;
    ctx.lineWidth = 1.5;
    ctx.beginPath();
    ctx.moveTo(15.0, -26.5);
    ctx.lineTo(28.5, -35.0);
    ctx.lineTo(29.5, -24.5);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    // Crust edge.
    ctx.strokeStyle = '#d97706'.toJS;
    ctx.lineWidth = 3.0;
    ctx.beginPath();
    ctx.moveTo(28.5, -35.0);
    ctx.lineTo(29.5, -24.5);
    ctx.stroke();
    // Pepperoni dots.
    ctx.fillStyle = '#dc2626'.toJS;
    ctx.beginPath();
    ctx.arc(23.0, -28.0, 1.6, 0, pi * 2.0);
    ctx.arc(26.2, -30.5, 1.5, 0, pi * 2.0);
    ctx.fill();

    ctx.restore();
  }

  /// Draws a discarded rubber car tyre resting on the sewer floor.
  static void _drawSewerTyre(
    CanvasRenderingContext2D ctx,
    double x,
    double baseY,
    double scale, {
    double tilt = 0.0,
  }) {
    ctx.save();
    ctx.translate(x, baseY - 14.0 * scale);
    ctx.rotate(tilt);
    ctx.scale(scale, scale);

    // Outer rubber tyre with chunky tread.
    ctx.fillStyle = '#1e293b'.toJS;
    ctx.strokeStyle = '#020617'.toJS;
    ctx.lineWidth = 2.0;
    ctx.beginPath();
    ctx.arc(0, 0, 14.0, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();

    // Inner sidewall & hollow centre.
    ctx.strokeStyle = '#475569'.toJS;
    ctx.lineWidth = 1.6;
    ctx.beginPath();
    ctx.arc(0, 0, 9.6, 0, pi * 2.0);
    ctx.stroke();

    ctx.fillStyle = '#334155'.toJS;
    ctx.beginPath();
    ctx.arc(0, 0, 6.2, 0, pi * 2.0);
    ctx.fill();
    ctx.strokeStyle = '#0f172a'.toJS;
    ctx.stroke();

    // Subtle tread notches.
    ctx.strokeStyle = '#0f172a'.toJS;
    ctx.lineWidth = 2.0;
    for (int i = 0; i < 8; i++) {
      final double a = i * (pi / 4.0);
      ctx.beginPath();
      ctx.moveTo(cos(a) * 11.2, sin(a) * 11.2);
      ctx.lineTo(cos(a) * 14.0, sin(a) * 14.0);
      ctx.stroke();
    }

    ctx.restore();
  }

  /// Draws a slumped cartoon skeleton resting on the sewer floor.
  static void _drawSewerSkeleton(
    CanvasRenderingContext2D ctx,
    double x,
    double baseY,
    double scale, {
    bool facingLeft = false,
  }) {
    ctx.save();
    ctx.translate(x, baseY);
    ctx.scale(scale * (facingLeft ? -1.0 : 1.0), scale);

    ctx.strokeStyle = '#334155'.toJS;
    ctx.fillStyle = '#f1f5f9'.toJS;
    ctx.lineWidth = 1.6;

    // Outstretched leg bones.
    ctx.beginPath();
    ctx.moveTo(2, -3);
    ctx.lineTo(18, -5);
    ctx.lineTo(28, -2);
    ctx.moveTo(4, -2);
    ctx.lineTo(16, 0);
    ctx.lineTo(24, -1);
    ctx.lineWidth = 3.2;
    ctx.strokeStyle = '#e2e8f0'.toJS;
    ctx.stroke();

    // Pelvis + spine + ribcage.
    ctx.strokeStyle = '#475569'.toJS;
    ctx.lineWidth = 1.6;
    ctx.beginPath();
    ctx.ellipse(2, -4, 5.5, 3.2, 0.1, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();

    ctx.strokeStyle = '#e2e8f0'.toJS;
    ctx.lineWidth = 3.0;
    ctx.beginPath();
    ctx.moveTo(0, -6);
    ctx.quadraticCurveTo(-5, -14, -7, -21);
    ctx.stroke();

    // Curved ribs.
    ctx.lineWidth = 2.0;
    for (final double ry in [-10.0, -13.5, -17.0]) {
      ctx.beginPath();
      ctx.moveTo(-4, ry);
      ctx.quadraticCurveTo(3, ry - 1.5, 4, ry + 2.0);
      ctx.stroke();
    }

    // Skull resting against the shoulder.
    ctx.fillStyle = '#f8fafc'.toJS;
    ctx.strokeStyle = '#334155'.toJS;
    ctx.lineWidth = 1.6;
    ctx.beginPath();
    ctx.arc(-9.0, -25.0, 6.8, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.fillRect(-11.5, -20.5, 6.5, 3.2);
    ctx.strokeRect(-11.5, -20.5, 6.5, 3.2);

    // Dark eye sockets & teeth lines.
    ctx.fillStyle = '#0f172a'.toJS;
    ctx.beginPath();
    ctx.arc(-10.5, -25.5, 1.8, 0, pi * 2.0);
    ctx.arc(-6.0, -25.2, 1.7, 0, pi * 2.0);
    ctx.fill();

    ctx.restore();
  }

  /// Draws an abandoned rusty bicycle propped on the sewer floor.
  static void _drawSewerBike(
    CanvasRenderingContext2D ctx,
    double x,
    double baseY,
    double scale, {
    bool facingLeft = false,
  }) {
    ctx.save();
    ctx.translate(x, baseY);
    ctx.scale(scale * (facingLeft ? -1.0 : 1.0), scale);

    // Two spoked wheels.
    for (final double wx in [-16.0, 16.0]) {
      ctx.strokeStyle = '#1e293b'.toJS;
      ctx.lineWidth = 2.6;
      ctx.beginPath();
      ctx.arc(wx, -10.5, 10.0, 0, pi * 2.0);
      ctx.stroke();

      ctx.strokeStyle = '#94a3b8'.toJS;
      ctx.lineWidth = 1.0;
      for (int s = 0; s < 6; s++) {
        final double a = s * (pi / 3.0);
        ctx.beginPath();
        ctx.moveTo(wx, -10.5);
        ctx.lineTo(wx + cos(a) * 9.0, -10.5 + sin(a) * 9.0);
        ctx.stroke();
      }
    }

    // Rusty diamond frame.
    ctx.strokeStyle = '#b45309'.toJS;
    ctx.lineWidth = 2.4;
    ctx.beginPath();
    ctx.moveTo(-16.0, -10.5);
    ctx.lineTo(-2.0, -10.5);
    ctx.lineTo(-7.0, -23.0);
    ctx.closePath();
    ctx.moveTo(-7.0, -23.0);
    ctx.lineTo(9.0, -23.5);
    ctx.lineTo(-2.0, -10.5);
    ctx.moveTo(16.0, -10.5);
    ctx.lineTo(8.0, -27.5);
    ctx.stroke();

    // Handlebars & saddle.
    ctx.strokeStyle = '#334155'.toJS;
    ctx.lineWidth = 2.2;
    ctx.beginPath();
    ctx.moveTo(8.0, -27.5);
    ctx.lineTo(13.5, -27.5);
    ctx.moveTo(-7.0, -23.0);
    ctx.lineTo(-8.5, -26.5);
    ctx.stroke();

    ctx.fillStyle = '#451a03'.toJS;
    ctx.beginPath();
    ctx.ellipse(-9.0, -27.2, 4.5, 1.8, 0, 0, pi * 2.0);
    ctx.fill();

    ctx.restore();
  }

  /// Draws fossilized dinosaur bones embedded deep beneath the city & sewers.
  static void _drawDinosaurBones(
    CanvasRenderingContext2D ctx,
    double x,
    double centerY,
    double scale, {
    bool facingLeft = false,
  }) {
    ctx.save();
    ctx.translate(x, centerY);
    ctx.scale(scale * (facingLeft ? -1.0 : 1.0), scale);

    ctx.fillStyle = '#e7e5e4'.toJS;
    ctx.strokeStyle = '#57534e'.toJS;
    ctx.lineWidth = 2.0;

    // Long tapering tail + spine vertebrae.
    for (int i = 0; i < 16; i++) {
      final double vx = -110.0 + i * 11.5;
      final double vy = sin(i * 0.35) * 5.0 - (i > 11 ? (i - 11) * 2.5 : 0.0);
      final double r = 2.6 + (i < 9 ? i * 0.25 : 2.2);
      ctx.beginPath();
      ctx.ellipse(vx, vy, r * 1.35, r, 0, 0, pi * 2.0);
      ctx.fill();
      ctx.stroke();
    }

    // Sweeping fossil ribcage.
    ctx.lineWidth = 3.4;
    ctx.strokeStyle = '#d6d3d1'.toJS;
    for (int r = 0; r < 6; r++) {
      final double rx = -18.0 + r * 9.5;
      final double ribDrop = 16.0 + sin(r / 5.0 * pi) * 8.0;
      ctx.beginPath();
      ctx.moveTo(rx, -2.0);
      ctx.quadraticCurveTo(rx + 6.0, ribDrop * 0.55, rx + 2.0, ribDrop);
      ctx.stroke();
    }

    // Pelvis + sturdy fossil femur & foot claws.
    ctx.fillStyle = '#e7e5e4'.toJS;
    ctx.strokeStyle = '#57534e'.toJS;
    ctx.lineWidth = 2.0;
    ctx.beginPath();
    ctx.ellipse(-28.0, 4.0, 9.0, 5.5, -0.3, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.lineWidth = 4.2;
    ctx.strokeStyle = '#d6d3d1'.toJS;
    ctx.beginPath();
    ctx.moveTo(-27.0, 6.0);
    ctx.lineTo(-34.0, 19.0);
    ctx.lineTo(-24.0, 26.0);
    ctx.stroke();

    // Giant toothy T-Rex skull!
    ctx.fillStyle = '#e7e5e4'.toJS;
    ctx.strokeStyle = '#57534e'.toJS;
    ctx.lineWidth = 2.0;
    ctx.beginPath();
    ctx.moveTo(64.0, -16.0);
    ctx.lineTo(104.0, -11.0);
    ctx.quadraticCurveTo(110.0, -4.0, 102.0, 1.0);
    ctx.lineTo(74.0, 1.0);
    ctx.lineTo(66.0, 9.0);
    ctx.lineTo(100.0, 9.0);
    ctx.lineTo(96.0, 15.0);
    ctx.lineTo(60.0, 13.0);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Skull fenestra & eye socket.
    ctx.fillStyle = '#44403c'.toJS;
    ctx.beginPath();
    ctx.ellipse(76.0, -9.0, 5.2, 4.2, -0.2, 0, pi * 2.0);
    ctx.ellipse(90.0, -7.5, 4.0, 2.8, 0.1, 0, pi * 2.0);
    ctx.fill();

    // Sharp fossil teeth!
    ctx.fillStyle = '#fafaf9'.toJS;
    for (final double tx in [76.0, 82.0, 88.0, 94.0, 99.0]) {
      ctx.beginPath();
      ctx.moveTo(tx - 1.8, 1.0);
      ctx.lineTo(tx, 6.2);
      ctx.lineTo(tx + 1.8, 1.0);
      ctx.closePath();
      ctx.fill();
    }

    ctx.restore();
  }

  /// Draws a 2003 "Big Rigs: Over the Road Racing" homage semi-truck with
  /// racing trailer, chrome exhaust stacks, and a "BIG RIGS" plate.
  static void _drawBigRigsTruck(
    CanvasRenderingContext2D ctx,
    double x,
    double streetY,
    double scale, {
    bool facingLeft = true,
  }) {
    ctx.save();
    ctx.translate(x, streetY);
    ctx.scale(scale * (facingLeft ? -1.0 : 1.0), scale);

    // Helper so text stays upright and un-mirrored when facingLeft is true.
    void drawLabel(
      String text,
      double lx,
      double ly, {
      required String font,
      required String color,
      String align = 'center',
    }) {
      ctx.save();
      ctx.translate(lx, ly);
      if (facingLeft) {
        ctx.scale(-1.0, 1.0);
      }
      ctx.font = font;
      ctx.fillStyle = color.toJS;
      ctx.textAlign = align;
      ctx.fillText(text, 0, 0);
      ctx.restore();
    }

    // Dark chassis frame & fifth-wheel hitch connecting trailer and cab.
    ctx.fillStyle = '#1e293b'.toJS;
    ctx.strokeStyle = '#020617'.toJS;
    ctx.lineWidth = 2.0;
    ctx.fillRect(-94.0, -18.0, 194.0, 8.0);
    ctx.strokeRect(-94.0, -18.0, 194.0, 8.0);

    // 1. Box Semi-Trailer with 2003 racing stripes & "BIG RIGS" livery.
    ctx.fillStyle = '#f8fafc'.toJS;
    ctx.strokeStyle = '#0f172a'.toJS;
    ctx.lineWidth = 2.2;
    ctx.fillRect(-100.0, -68.0, 114.0, 51.0);
    ctx.strokeRect(-100.0, -68.0, 114.0, 51.0);

    // Subtle vertical corrugated trailer ribs.
    ctx.strokeStyle = '#cbd5e1'.toJS;
    ctx.lineWidth = 1.0;
    for (double rx = -92.0; rx <= 8.0; rx += 8.0) {
      ctx.beginPath();
      ctx.moveTo(rx, -66.0);
      ctx.lineTo(rx, -19.0);
      ctx.stroke();
    }

    // Diagonal red / blue / gold racing stripes on the trailer.
    ctx.save();
    ctx.beginPath();
    ctx.rect(-99.0, -67.0, 112.0, 49.0);
    ctx.clip();
    ctx.fillStyle = '#dc2626'.toJS;
    ctx.beginPath();
    ctx.moveTo(-102.0, -24.0);
    ctx.lineTo(-54.0, -68.0);
    ctx.lineTo(-40.0, -68.0);
    ctx.lineTo(-88.0, -24.0);
    ctx.closePath();
    ctx.fill();
    ctx.fillStyle = '#1d4ed8'.toJS;
    ctx.beginPath();
    ctx.moveTo(-88.0, -24.0);
    ctx.lineTo(-40.0, -68.0);
    ctx.lineTo(-30.0, -68.0);
    ctx.lineTo(-78.0, -24.0);
    ctx.closePath();
    ctx.fill();
    ctx.fillStyle = '#facc15'.toJS;
    ctx.fillRect(-99.0, -26.0, 112.0, 4.0);
    ctx.restore();

    // Trailer lettering + cheeky 2003 "YOU'RE WINNER!" badge.
    drawLabel(
      'BIG RIGS',
      -34.0,
      -44.0,
      font: '900 13px Impact, Arial Black, sans-serif',
      color: '#b91c1c',
    );
    drawLabel(
      'OVER THE ROAD RACING',
      -34.0,
      -33.0,
      font: 'bold 6.5px Arial, sans-serif',
      color: '#1e3a8a',
    );
    drawLabel(
      "YOU'RE WINNER !",
      -34.0,
      -57.0,
      font: 'bold 5.5px Arial, sans-serif',
      color: '#b45309',
    );

    // 2. Tall twin chrome exhaust stacks behind sleeper cab.
    ctx.fillStyle = '#e2e8f0'.toJS;
    ctx.strokeStyle = '#334155'.toJS;
    ctx.lineWidth = 1.6;
    ctx.fillRect(42.0, -76.0, 4.5, 56.0);
    ctx.strokeRect(42.0, -76.0, 4.5, 56.0);
    ctx.fillRect(48.0, -73.0, 3.8, 53.0);
    ctx.strokeRect(48.0, -73.0, 3.8, 53.0);

    // 3. Long-nose American Sleeper Semi-Cab (glossy crimson + racing flames).
    // Sleeper cabin.
    ctx.fillStyle = '#dc2626'.toJS;
    ctx.strokeStyle = '#1e293b'.toJS;
    ctx.lineWidth = 2.0;
    ctx.fillRect(22.0, -63.0, 24.0, 46.0);
    ctx.strokeRect(22.0, -63.0, 24.0, 46.0);
    // Main cab.
    ctx.fillRect(46.0, -59.0, 30.0, 42.0);
    ctx.strokeRect(46.0, -59.0, 30.0, 42.0);
    // Long hood.
    ctx.beginPath();
    ctx.moveTo(76.0, -43.0);
    ctx.lineTo(100.0, -40.0);
    ctx.lineTo(101.0, -17.0);
    ctx.lineTo(76.0, -17.0);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Gold/yellow racing flame stripe along sleeper, cab & hood.
    ctx.fillStyle = '#facc15'.toJS;
    ctx.beginPath();
    ctx.moveTo(23.0, -32.0);
    ctx.lineTo(99.0, -30.0);
    ctx.lineTo(99.0, -25.0);
    ctx.lineTo(23.0, -27.0);
    ctx.closePath();
    ctx.fill();

    // Angled windshield + side window + chrome sun visor.
    ctx.fillStyle = '#38bdf8'.toJS;
    ctx.strokeStyle = '#0f172a'.toJS;
    ctx.lineWidth = 1.6;
    ctx.fillRect(54.0, -54.0, 18.0, 13.0);
    ctx.strokeRect(54.0, -54.0, 18.0, 13.0);
    ctx.fillStyle = '#e2e8f0'.toJS;
    ctx.fillRect(72.0, -56.0, 6.0, 3.0);

    // Chrome front grille, headlight & heavy front bumper.
    ctx.fillStyle = '#cbd5e1'.toJS;
    ctx.strokeStyle = '#334155'.toJS;
    ctx.fillRect(98.0, -39.0, 5.0, 21.0);
    ctx.strokeRect(98.0, -39.0, 5.0, 21.0);
    ctx.fillStyle = '#fef08a'.toJS;
    ctx.beginPath();
    ctx.arc(100.5, -22.5, 2.5, 0, pi * 2.0);
    ctx.fill();

    ctx.fillStyle = '#e2e8f0'.toJS;
    ctx.strokeStyle = '#1e293b'.toJS;
    ctx.fillRect(94.0, -18.5, 13.0, 7.5);
    ctx.strokeRect(94.0, -18.5, 13.0, 7.5);

    // 4. Prominent "BIG RIGS" license plate mounted on the cab/chassis side!
    ctx.fillStyle = '#fde047'.toJS;
    ctx.strokeStyle = '#0f172a'.toJS;
    ctx.lineWidth = 1.6;
    ctx.fillRect(54.0, -24.5, 36.0, 10.5);
    ctx.strokeRect(54.0, -24.5, 36.0, 10.5);
    drawLabel(
      'BIG RIGS',
      72.0,
      -16.8,
      font: '900 6.5px Arial Black, sans-serif',
      color: '#0f172a',
    );

    // 5. Heavy semi-truck wheels (2 trailer tandem + 2 drive + 1 steer).
    for (final double wx in [-80.0, -57.0, 33.0, 55.0, 86.0]) {
      ctx.fillStyle = '#0f172a'.toJS;
      ctx.strokeStyle = '#020617'.toJS;
      ctx.lineWidth = 1.8;
      ctx.beginPath();
      ctx.arc(wx, -10.5, 10.5, 0, pi * 2.0);
      ctx.fill();
      ctx.stroke();

      ctx.fillStyle = '#cbd5e1'.toJS;
      ctx.beginPath();
      ctx.arc(wx, -10.5, 5.2, 0, pi * 2.0);
      ctx.fill();
      ctx.fillStyle = '#475569'.toJS;
      ctx.beginPath();
      ctx.arc(wx, -10.5, 2.0, 0, pi * 2.0);
      ctx.fill();
    }

    ctx.restore();
  }

  /// Draws a caped masked mallard vigilante hero perched dramatically on a city
  /// rooftop with a billowing purple cape and wide-brimmed fedora.
  static void _drawCapedMallardHero(
    CanvasRenderingContext2D ctx,
    double x,
    double baseY,
    double scale, {
    bool facingLeft = false,
  }) {
    ctx.save();
    ctx.translate(x, baseY);
    ctx.scale(scale * (facingLeft ? -1.0 : 1.0), scale);

    // 1. Billowing purple vigilante cape swept back in the breeze!
    ctx.fillStyle = '#581c87'.toJS;
    ctx.strokeStyle = '#1e1b4b'.toJS;
    ctx.lineWidth = 2.0;
    ctx.beginPath();
    ctx.moveTo(-4.0, -34.0);
    ctx.quadraticCurveTo(-26.0, -30.0, -32.0, -6.0);
    ctx.lineTo(-22.0, -9.0);
    ctx.lineTo(-16.0, -3.0);
    ctx.lineTo(-7.0, -8.0);
    ctx.lineTo(-1.0, -4.0);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // 2. Orange webbed duck feet & legs.
    ctx.fillStyle = '#f97316'.toJS;
    ctx.strokeStyle = '#431407'.toJS;
    ctx.lineWidth = 1.6;
    for (final double lx in [-5.0, 5.0]) {
      ctx.fillRect(lx - 2.0, -10.0, 4.0, 9.0);
      ctx.strokeRect(lx - 2.0, -10.0, 4.0, 9.0);
      ctx.beginPath();
      ctx.moveTo(lx - 3.0, 0.0);
      ctx.lineTo(lx + 7.5, 0.0);
      ctx.lineTo(lx + 4.5, -3.2);
      ctx.lineTo(lx - 2.5, -2.5);
      ctx.closePath();
      ctx.fill();
      ctx.stroke();
    }

    // 3. Double-breasted purple hero coat + popped high collar + white cravat.
    ctx.fillStyle = '#7e22ce'.toJS;
    ctx.strokeStyle = '#1e1b4b'.toJS;
    ctx.lineWidth = 2.0;
    ctx.beginPath();
    ctx.moveTo(-9.0, -32.0);
    ctx.lineTo(9.0, -32.0);
    ctx.lineTo(11.0, -9.0);
    ctx.lineTo(-11.0, -9.0);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Popped cape collar!
    ctx.fillStyle = '#6b21a8'.toJS;
    ctx.beginPath();
    ctx.moveTo(-11.0, -32.0);
    ctx.lineTo(-15.0, -41.0);
    ctx.lineTo(-4.0, -35.0);
    ctx.lineTo(7.0, -35.0);
    ctx.lineTo(12.0, -40.0);
    ctx.lineTo(9.0, -32.0);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Cream turtleneck + gold coat buttons + dark belt.
    ctx.fillStyle = '#f8fafc'.toJS;
    ctx.fillRect(-3.5, -34.0, 7.0, 7.0);
    ctx.fillStyle = '#1e1b4b'.toJS;
    ctx.fillRect(-10.0, -18.0, 20.0, 3.6);
    ctx.fillStyle = '#facc15'.toJS;
    ctx.beginPath();
    ctx.arc(-3.2, -23.0, 1.5, 0, pi * 2.0);
    ctx.arc(3.2, -23.0, 1.5, 0, pi * 2.0);
    ctx.fill();

    // 4. White-feathered duck head + orange bill + purple domino mask!
    ctx.fillStyle = '#f8fafc'.toJS;
    ctx.strokeStyle = '#1e293b'.toJS;
    ctx.lineWidth = 1.8;
    ctx.beginPath();
    ctx.arc(1.0, -42.5, 7.8, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();

    // Purple domino mask across eyes!
    ctx.fillStyle = '#7e22ce'.toJS;
    ctx.fillRect(-5.5, -45.5, 13.5, 5.0);
    ctx.strokeRect(-5.5, -45.5, 13.5, 5.0);
    // Determined white eyes inside the mask.
    ctx.fillStyle = '#ffffff'.toJS;
    ctx.beginPath();
    ctx.ellipse(0.5, -43.0, 2.0, 1.4, -0.15, 0, pi * 2.0);
    ctx.ellipse(5.2, -43.0, 2.0, 1.4, -0.15, 0, pi * 2.0);
    ctx.fill();
    ctx.fillStyle = '#0f172a'.toJS;
    ctx.beginPath();
    ctx.arc(1.0, -43.0, 0.9, 0, pi * 2.0);
    ctx.arc(5.7, -43.0, 0.9, 0, pi * 2.0);
    ctx.fill();

    // Bright orange duck bill!
    ctx.fillStyle = '#fb923c'.toJS;
    ctx.strokeStyle = '#431407'.toJS;
    ctx.lineWidth = 1.6;
    ctx.beginPath();
    ctx.moveTo(6.0, -41.0);
    ctx.quadraticCurveTo(17.5, -42.5, 17.0, -38.5);
    ctx.quadraticCurveTo(16.5, -35.5, 6.0, -36.8);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // 5. Wide-brimmed grey-slate fedora hat tilted heroically!
    ctx.save();
    ctx.translate(0.5, -49.0);
    ctx.rotate(-0.12);
    ctx.fillStyle = '#64748b'.toJS;
    ctx.strokeStyle = '#0f172a'.toJS;
    ctx.lineWidth = 1.8;
    // Crown.
    ctx.beginPath();
    ctx.moveTo(-7.5, 0.0);
    ctx.lineTo(-5.5, -9.5);
    ctx.lineTo(0.0, -8.0);
    ctx.lineTo(5.5, -9.5);
    ctx.lineTo(7.5, 0.0);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    // Dark hatband.
    ctx.fillStyle = '#1e293b'.toJS;
    ctx.fillRect(-7.2, -2.8, 14.4, 2.6);
    // Wide brim.
    ctx.fillStyle = '#64748b'.toJS;
    ctx.beginPath();
    ctx.ellipse(0.0, 0.0, 14.5, 3.0, 0, 0, pi * 2.0);
    ctx.fill();
    ctx.stroke();
    ctx.restore();

    // 6. Outstretched arm holding signature gas-gun!
    ctx.fillStyle = '#7e22ce'.toJS;
    ctx.strokeStyle = '#1e1b4b'.toJS;
    ctx.lineWidth = 1.8;
    ctx.beginPath();
    ctx.moveTo(6.0, -29.0);
    ctx.lineTo(15.5, -31.5);
    ctx.lineTo(15.5, -27.5);
    ctx.lineTo(6.0, -25.0);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();

    // Gas-gun launcher.
    ctx.fillStyle = '#94a3b8'.toJS;
    ctx.strokeStyle = '#0f172a'.toJS;
    ctx.lineWidth = 1.5;
    ctx.fillRect(14.5, -33.0, 9.5, 4.2);
    ctx.strokeRect(14.5, -33.0, 9.5, 4.2);
    ctx.fillRect(14.5, -29.0, 3.2, 4.5);
    ctx.strokeRect(14.5, -29.0, 3.2, 4.5);

    ctx.restore();
  }

  static void _generateCity(
    CanvasRenderingContext2D tCtx,
    CanvasRenderingContext2D bCtx,
    int w,
    int h,
    Random rng,
  ) {
    final double wf = w.toDouble();
    final double hf = h.toDouble();
    final double streetY = hf * 0.46; // 828px on 1800px tall map

    // Three stacked explorable horizontal sewer corridors deep under the city!
    final List<List<double>> sewerLevels = [
      [hf * 0.505, hf * 0.580], // Level 1: Upper Storm Drain (909..1044)
      [hf * 0.648, hf * 0.725], // Level 2: Mid Main Interceptor (1166..1305)
      [hf * 0.792, hf * 0.870], // Level 3: Deep Cistern Vault (1426..1566)
    ];

    // 1. Solid subterranean asphalt, brick masonry, concrete & deep foundation slab.
    tCtx.save();
    final CanvasGradient underGrad =
        tCtx.createLinearGradient(0, streetY, 0, hf);
    underGrad.addColorStop(0.0, '#464f5e');
    underGrad.addColorStop(0.24, '#5a3a3e');
    underGrad.addColorStop(0.58, '#41323b');
    underGrad.addColorStop(0.84, '#2b3240');
    underGrad.addColorStop(1.0, '#181e29');
    tCtx.fillStyle = underGrad;
    tCtx.fillRect(0, streetY, wf, hf - streetY);

    // Asphalt & concrete sidewalk crust along the street.
    tCtx.fillStyle = '#2a303b'.toJS;
    tCtx.fillRect(0, streetY, wf, 22);
    tCtx.fillStyle = '#758296'.toJS;
    tCtx.fillRect(0, streetY, wf, 9);

    // Sewer brick masonry courses in underground walls.
    tCtx.strokeStyle = 'rgba(20, 14, 18, 0.35)'.toJS;
    tCtx.lineWidth = 2.0;
    for (double by = streetY + 34; by < hf - 24; by += 22.0) {
      tCtx.beginPath();
      tCtx.moveTo(0, by);
      tCtx.lineTo(wf, by);
      tCtx.stroke();
    }
    tCtx.restore();

    // 2. Carve the 3-level explorable sewer tunnels + wide vertical access shafts!
    final double tunnelLeft = wf * 0.09;
    final double tunnelRight = wf * 0.985;
    const double shaftW = 138.0; // +50% wider (was 92.0) for roomy vertical traversal
    const double shaftHalfW = shaftW * 0.5;
    final List<double> upperShafts = [wf * 0.205, wf * 0.46, wf * 0.68, wf * 0.945];
    final List<double> deepShafts = [wf * 0.14, wf * 0.35, wf * 0.58, wf * 0.83];

    tCtx.save();
    tCtx.globalCompositeOperation = 'destination-out';
    tCtx.fillStyle = '#000000'.toJS;
    // Carve all 3 vaulted horizontal sewer corridors.
    for (final List<double> lvl in sewerLevels) {
      final double topY = lvl[0];
      final double floorY = lvl[1];
      tCtx.beginPath();
      tCtx.roundRect(
        tunnelLeft,
        topY,
        tunnelRight - tunnelLeft,
        floorY - topY,
        26.0.toJS,
      );
      tCtx.fill();
    }
    // 4 Open vertical access shafts dropping from street through Level 1 & Level 2!
    for (final double sx in upperShafts) {
      tCtx.fillRect(
        sx - shaftHalfW,
        streetY - 4.0,
        shaftW,
        sewerLevels[1][1] - streetY + 6.0,
      );
    }
    // 4 Staggered deep vertical drop-shafts linking Level 2 down into Level 3!
    for (final double sx in deepShafts) {
      tCtx.fillRect(
        sx - shaftHalfW,
        sewerLevels[1][0] - 4.0,
        shaftW,
        sewerLevels[2][1] - sewerLevels[1][0] + 6.0,
      );
    }
    tCtx.restore();

    // 3. Sewer infrastructure: manhole curbs, staggered climb steps in every shaft,
    // green pipe outlets, toxic runoff streams, overhead pipes & sewer rats!
    tCtx.save();
    for (final double sx in upperShafts) {
      // Yellow/black manhole rim bumpers flanking street shaft opening.
      tCtx.fillStyle = '#ffbe2e'.toJS;
      tCtx.strokeStyle = '#141821'.toJS;
      tCtx.lineWidth = 2.5;
      tCtx.fillRect(sx - shaftHalfW - 18.0, streetY - 6.0, 18.0, 12.0);
      tCtx.strokeRect(sx - shaftHalfW - 18.0, streetY - 6.0, 18.0, 12.0);
      tCtx.fillRect(sx + shaftHalfW, streetY - 6.0, 18.0, 12.0);
      tCtx.strokeRect(sx + shaftHalfW, streetY - 6.0, 18.0, 12.0);

      // Staggered steel climb-steps from Level 2 up to Street!
      tCtx.fillStyle = '#8b99ad'.toJS;
      bool leftStep = true;
      for (double stepY = streetY + 38.0;
          stepY < sewerLevels[1][1] - 28.0;
          stepY += 48.0) {
        final double stepX =
            leftStep ? sx - shaftHalfW : sx + shaftHalfW - 24.0;
        tCtx.fillRect(stepX, stepY, 24.0, 10.0);
        tCtx.strokeRect(stepX, stepY, 24.0, 10.0);
        leftStep = !leftStep;
      }
    }
    for (final double sx in deepShafts) {
      // Staggered steel climb-steps linking Level 3 back up into Level 2!
      tCtx.fillStyle = '#8b99ad'.toJS;
      tCtx.strokeStyle = '#141821'.toJS;
      tCtx.lineWidth = 2.5;
      bool leftStep = false;
      for (double stepY = sewerLevels[1][1] + 24.0;
          stepY < sewerLevels[2][1] - 26.0;
          stepY += 46.0) {
        final double stepX =
            leftStep ? sx - shaftHalfW : sx + shaftHalfW - 24.0;
        tCtx.fillRect(stepX, stepY, 24.0, 10.0);
        tCtx.strokeRect(stepX, stepY, 24.0, 10.0);
        leftStep = !leftStep;
      }
    }

    // Green pipe end-caps, toxic floor runoff & overhead rat-perch pipes on every level!
    for (int levelIdx = 0; levelIdx < sewerLevels.length; levelIdx++) {
      final double topY = sewerLevels[levelIdx][0];
      final double floorY = sewerLevels[levelIdx][1];

      tCtx.fillStyle = '#32c759'.toJS;
      tCtx.strokeStyle = '#124f24'.toJS;
      tCtx.lineWidth = 3.5;
      tCtx.fillRect(tunnelLeft - 24.0, floorY - 76.0, 26.0, 68.0);
      tCtx.strokeRect(tunnelLeft - 24.0, floorY - 76.0, 26.0, 68.0);
      tCtx.fillRect(tunnelRight - 2.0, floorY - 76.0, 26.0, 68.0);
      tCtx.strokeRect(tunnelRight - 2.0, floorY - 76.0, 26.0, 68.0);

      // Shallow glowing green sewer runoff stream along top of each floor slab,
      // keeping vertical shaft openings unblocked!
      tCtx.fillStyle = '#36d964'.toJS;
      tCtx.fillRect(
        tunnelLeft + 24.0,
        floorY,
        tunnelRight - tunnelLeft - 48.0,
        8.0,
      );
      final List<double>? floorCutShafts = switch (levelIdx) {
        0 => upperShafts,
        1 => deepShafts,
        _ => null,
      };
      if (floorCutShafts != null) {
        tCtx.save();
        tCtx.globalCompositeOperation = 'destination-out';
        tCtx.fillStyle = '#000000'.toJS;
        for (final double sx in floorCutShafts) {
          tCtx.fillRect(sx - shaftHalfW, floorY - 1.0, shaftW, 10.0);
        }
        tCtx.restore();
      }

      // Diverse critters perched atop the left/right green end-pipes (only 2 rats total!).
      if (levelIdx == 2) {
        _drawSewerRat(
          tCtx,
          tunnelLeft - 8.0,
          floorY - 94.0,
          1.02,
          facingLeft: false,
          hasCheese: true,
        );
      } else if (levelIdx == 0) {
        _drawSewerFrog(tCtx, tunnelLeft - 8.0, floorY - 94.0, 1.05);
      } else {
        _drawSewerRoach(tCtx, tunnelLeft - 8.0, floorY - 94.0, 1.05);
      }

      if (levelIdx == 0) {
        _drawSewerRat(
          tCtx,
          tunnelRight + 8.0,
          floorY - 94.0,
          0.96,
          facingLeft: true,
          hasCheese: true,
        );
      } else if (levelIdx == 1) {
        _drawSewerFrog(
          tCtx,
          tunnelRight + 8.0,
          floorY - 94.0,
          1.0,
          facingLeft: true,
        );
      } else {
        _drawSewerRoach(
          tCtx,
          tunnelRight + 8.0,
          floorY - 94.0,
          1.05,
          facingLeft: true,
        );
      }

      // Overhead rust drainage pipes tucked high near ceiling with diverse sewer critters!
      final List<double> pipeXs = switch (levelIdx) {
        0 => [wf * 0.34, wf * 0.58, wf * 0.82],
        1 => [wf * 0.285, wf * 0.64, wf * 0.765],
        _ => [wf * 0.245, wf * 0.465, wf * 0.705],
      };
      for (int p = 0; p < pipeXs.length; p++) {
        final double px = pipeXs[p];
        final double pipeY = topY + 48.0;
        tCtx.fillStyle = '#8d5b3e'.toJS;
        tCtx.strokeStyle = '#361e12'.toJS;
        tCtx.lineWidth = 2.4;
        tCtx.fillRect(px - 36.0, pipeY, 72.0, 10.0);
        tCtx.strokeRect(px - 36.0, pipeY, 72.0, 10.0);
        final int critterKind = (levelIdx * 3 + p) % 4;
        if (critterKind == 0) {
          _drawSewerRoach(
            tCtx,
            px + (p.isEven ? -8.0 : 8.0),
            pipeY,
            1.0,
            facingLeft: p.isOdd,
          );
        } else if (critterKind == 1) {
          _drawSewerSpider(tCtx, px, pipeY + 10.0, 1.0, dropLength: 24.0);
        } else if (critterKind == 2) {
          _drawSewerBat(tCtx, px + 6.0, pipeY + 10.0, 0.95);
        } else {
          _drawSewerFrog(
            tCtx,
            px + (p.isEven ? -8.0 : 8.0),
            pipeY,
            0.95,
            facingLeft: p.isOdd,
          );
        }
      }

      // Floor props, critters & sewer legends cleanly placed between vertical shafts!
      if (levelIdx == 0) {
        _drawSewerTyre(tCtx, wf * 0.33, floorY, 1.05, tilt: -0.15);
        _drawSewerWorm(tCtx, wf * 0.84, floorY, 1.08, facingLeft: true);
      } else if (levelIdx == 1) {
        _drawNinjaTurtleHomage(
          tCtx,
          wf * 0.46,
          floorY,
          1.06,
          facingLeft: false,
          bandanaColor: '#ef4444',
        );
        _drawSewerBike(tCtx, wf * 0.71, floorY, 1.06, facingLeft: true);
      } else {
        _drawSewerSkeleton(tCtx, wf * 0.24, floorY, 1.06, facingLeft: false);
        _drawSewerAlligator(tCtx, wf * 0.465, floorY, 1.08, facingLeft: true);
        _drawSewerTyre(tCtx, wf * 0.73, floorY, 1.0, tilt: 0.2);
      }
    }
    tCtx.restore();

    // Giant fossilized dinosaur bones buried deep beneath the city & sewers!
    _drawDinosaurBones(tCtx, wf * 0.50, hf * 0.968, 1.35, facingLeft: false);

    // 4. Four Detailed Multi-Story Brick Rooftop Buildings flanking the alleys,
    // leaving a wide open street on the right for the Big Rigs racing truck!
    _drawBrickBuilding(
      tCtx,
      wf * 0.025,
      hf * 0.26,
      wf * 0.145,
      streetY - hf * 0.26 + 4.0,
      brickColor: '#b5493a',
      awningColor: '#e53935',
      rng: rng,
      hasWaterTower: true,
    );
    // Caped masked mallard vigilante perched on the left rooftop!
    _drawCapedMallardHero(
      tCtx,
      wf * 0.132,
      hf * 0.26 - 14.0,
      1.12,
      facingLeft: false,
    );
    _drawBrickBuilding(
      tCtx,
      wf * 0.255,
      hf * 0.18,
      wf * 0.155,
      streetY - hf * 0.18 + 4.0,
      brickColor: '#96474b',
      awningColor: '#2ecc71',
      rng: rng,
      hasAntenna: true,
    );
    _drawBrickBuilding(
      tCtx,
      wf * 0.50,
      hf * 0.23,
      wf * 0.15,
      streetY - hf * 0.23 + 4.0,
      brickColor: '#a85038',
      awningColor: '#ff9800',
      rng: rng,
      hasWaterTower: true,
      hasAntenna: true,
    );
    _drawBrickBuilding(
      tCtx,
      wf * 0.73,
      hf * 0.17,
      wf * 0.115,
      streetY - hf * 0.17 + 4.0,
      brickColor: '#7a4a5e',
      awningColor: '#e91e63',
      rng: rng,
      hasAntenna: true,
    );

    // 2003 "Big Rigs: Over the Road Racing" semi-truck parked on the wide right street!
    _drawBigRigsTruck(tCtx, wf * 0.922, streetY, 1.04, facingLeft: true);
    // City Easter Eggs: fire hydrant + "ZOOBLAST WAS HERE" + street & sewer crate/barrel barricades!
    _drawCitySetpieces(tCtx, wf, hf, streetY);
    _drawCrateStack(tCtx, wf * (0.37 + rng.nextDouble() * 0.03), streetY, rng, style: 'hazard');
    _drawCrateStack(tCtx, wf * (0.61 + rng.nextDouble() * 0.03), streetY, rng, style: 'wood');
    tCtx.save();
    tCtx.fillStyle = '#ef4444'.toJS;
    tCtx.strokeStyle = '#450a0a'.toJS;
    tCtx.lineWidth = 2.0;
    tCtx.fillRect(wf * 0.82 - 7, streetY - 22, 14, 22);
    tCtx.strokeRect(wf * 0.82 - 7, streetY - 22, 14, 22);
    tCtx.fillStyle = '#facc15'.toJS;
    tCtx.font = 'bold 11px sans-serif';
    tCtx.fillText('ZOOBLAST WAS HERE', wf * 0.52, sewerLevels[1][1] - 42);
    tCtx.restore();
    _drawEasterEggSign(
      tCtx,
      wf * 0.79,
      streetY + 2,
      'DOGS ONLY',
      tilt: 0.04,
      bg: '#fee2e2',
      border: '#7f1d1d',
      textColor: '#991b1b',
    );

    // 5. Giant Miami-Style "Zooblast" Sunglass-Shark Rooftop Billboard + Skybridge!
    _drawFloatingCartoonIsland(
      tCtx,
      cx: wf * 0.48,
      cy: hf * 0.105,
      width: 310,
      height: 76,
      rockTop: '#636e80',
      rockBottom: '#333945',
      rockOutline: '#15181f',
      turfTop: '#8e9bad',
      turfBottom: '#576170',
      turfOutline: '#252a33',
    );
    _drawMiamiZooblastBillboard(tCtx, wf * 0.48, hf * 0.105 - 10.0, 1.06);

    // 6. Indestructible subway concrete bedrock girders protecting skybridge,
    // street floor, inter-level sewer slabs & deep foundation!
    _drawBedrockGirder(
      bCtx,
      x: wf * 0.418,
      y: hf * 0.184,
      w: 174,
      h: 26,
      style: _BedrockStyle.subwayConcrete,
    );
    _drawBedrockBlock(
      bCtx,
      x: wf * 0.27,
      y: streetY + 12.0,
      w: 220,
      h: 32,
      style: _BedrockStyle.subwayConcrete,
      diagonalStripes: true,
    );
    _drawBedrockBlock(
      bCtx,
      x: wf * 0.52,
      y: streetY + 12.0,
      w: 220,
      h: 32,
      style: _BedrockStyle.subwayConcrete,
      diagonalStripes: true,
    );
    _drawBedrockBlock(
      bCtx,
      x: wf * 0.27,
      y: hf * 0.598,
      w: 220,
      h: 30,
      style: _BedrockStyle.subwayConcrete,
    );
    _drawBedrockBlock(
      bCtx,
      x: wf * 0.52,
      y: hf * 0.598,
      w: 220,
      h: 30,
      style: _BedrockStyle.subwayConcrete,
    );
    _drawBedrockBlock(
      bCtx,
      x: wf * 0.12,
      y: hf * 0.92,
      w: wf * 0.76,
      h: 46,
      style: _BedrockStyle.subwayConcrete,
    );
  }

  static void _drawPreviewCity(CanvasRenderingContext2D ctx, double w, double h) {
    for (final List<double> b in [
      [w * 0.08, h * 0.36, w * 0.22, h * 0.64],
      [w * 0.34, h * 0.46, w * 0.32, h * 0.54],
      [w * 0.70, h * 0.32, w * 0.22, h * 0.68],
    ]) {
      ctx.fillStyle = '#b5493a'.toJS;
      ctx.strokeStyle = '#241418'.toJS;
      ctx.lineWidth = 2.0;
      ctx.fillRect(b[0], b[1], b[2], b[3]);
      ctx.strokeRect(b[0], b[1], b[2], b[3]);
      ctx.fillStyle = '#ffe066'.toJS;
      ctx.fillRect(b[0] + 6, b[1] + 8, 6, 8);
      ctx.fillRect(b[0] + 18, b[1] + 22, 6, 8);
    }
    // Water tower silhouette on left roof.
    ctx.fillStyle = '#a66b38'.toJS;
    ctx.fillRect(w * 0.14, h * 0.22, w * 0.10, h * 0.10);
    // Miami Zooblast sunglasses-shark billboard perched on the center roof!
    _drawMiamiZooblastBillboard(ctx, w * 0.50, h * 0.46, 0.35);
    ctx.fillStyle = '#32c759'.toJS;
    ctx.fillRect(w * 0.44, h * 0.80, w * 0.14, h * 0.20);
  }
}
