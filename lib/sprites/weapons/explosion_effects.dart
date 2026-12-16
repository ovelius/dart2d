import 'dart:js_interop';
import 'dart:math';

import 'package:dart2d/phys/vec2.dart';
import 'package:dart2d/sprites/sprites.dart';
import 'package:dart2d/worlds/byteworld.dart';
import 'package:dart2d/worlds/world_themes.dart';
import 'package:dart2d/worlds/worm_world.dart';
import 'package:web/web.dart';
class ExplosionPuff {
  double x;
  double y;
  double vx;
  double vy;
  double maxRadius;
  double delay;
  bool isFire;

  ExplosionPuff(this.x, this.y, this.vx, this.vy, this.maxRadius, this.delay, this.isFire);
}

class ExplosionSpark {
  double x;
  double y;
  double vx;
  double vy;
  double life;
  double maxLife;

  ExplosionSpark(this.x, this.y, this.vx, this.vy, this.maxLife) : life = maxLife;
}

/**
 * Multi-layered fiery cartoon explosion effect (smoke billows, glowing fireball
 * puffs, expanding shockwave ring, and streaked sparks). Spawned locally on
 * every peer via ByteWorldDestruction so default explosions stay in sync
 * across the network without extra sprite traffic.
 */
class ExplosionEffect extends MovingSprite {
  final double blastRadius;
  late final double duration;
  double _age = 0.0;
  final List<ExplosionPuff> _smokePuffs = [];
  final List<ExplosionPuff> _firePuffs = [];
  final List<ExplosionSpark> _sparks = [];

  ExplosionEffect(Vec2 center, Vec2 baseVelocity, this.blastRadius,
      {double detailScale = 1.0})
      : super(Vec2.copy(center), Vec2(1.0, 1.0), SpriteType.CUSTOM) {
    this.networkType = NetworkType.LOCAL_ONLY;
    this.collision = false;
    this.invisibleOutsideCanvas = false;
    this.duration = (0.38 + blastRadius / 240.0).clamp(0.38, 0.85);

    final double lod = detailScale.clamp(0.25, 1.0);
    Random rng = WorldDamageProjectile.random;
    int smokeCount =
        max(2, ((5 + (blastRadius / 20).round()).clamp(5, 11) * lod).round());
    int fireCount =
        max(2, ((4 + (blastRadius / 22).round()).clamp(4, 9) * lod).round());
    int sparkCount =
        max(3, ((8 + (blastRadius / 10).round()).clamp(8, 20) * lod).round());

    for (int i = 0; i < smokeCount; i++) {
      double angle = (2.0 * pi * i / smokeCount) + (rng.nextDouble() - 0.5) * 0.5;
      double speed = blastRadius * (0.45 + rng.nextDouble() * 0.75);
      double offset = blastRadius * rng.nextDouble() * 0.25;
      _smokePuffs.add(ExplosionPuff(
        center.x + cos(angle) * offset,
        center.y + sin(angle) * offset,
        cos(angle) * speed + baseVelocity.x * 0.25,
        sin(angle) * speed - 25.0 + baseVelocity.y * 0.25,
        blastRadius * (0.35 + rng.nextDouble() * 0.35),
        rng.nextDouble() * 0.08,
        false,
      ));
    }

    for (int i = 0; i < fireCount; i++) {
      double angle = (2.0 * pi * i / fireCount) + (rng.nextDouble() - 0.5) * 0.6;
      double speed = blastRadius * (0.35 + rng.nextDouble() * 0.75);
      double offset = blastRadius * rng.nextDouble() * 0.2;
      _firePuffs.add(ExplosionPuff(
        center.x + cos(angle) * offset,
        center.y + sin(angle) * offset,
        cos(angle) * speed + baseVelocity.x * 0.3,
        sin(angle) * speed + baseVelocity.y * 0.3,
        blastRadius * (0.32 + rng.nextDouble() * 0.32),
        rng.nextDouble() * 0.05,
        true,
      ));
    }

    for (int i = 0; i < sparkCount; i++) {
      double angle = rng.nextDouble() * 2.0 * pi;
      double speed = blastRadius * (1.8 + rng.nextDouble() * 3.0) + 60.0;
      _sparks.add(ExplosionSpark(
        center.x,
        center.y,
        cos(angle) * speed + baseVelocity.x * 0.4,
        sin(angle) * speed + baseVelocity.y * 0.4,
        duration * (0.45 + rng.nextDouble() * 0.5),
      ));
    }
  }

  @override
  frame(double dt, int frameStep, [Vec2? gravity]) {
    _age += dt;
    double drag = max(0.0, 1.0 - dt * 2.8);
    for (ExplosionPuff p in _smokePuffs) {
      p.x += p.vx * dt;
      p.y += p.vy * dt;
      p.vx *= drag;
      p.vy = p.vy * drag - 18.0 * dt;
    }
    for (ExplosionPuff p in _firePuffs) {
      p.x += p.vx * dt;
      p.y += p.vy * dt;
      p.vx *= drag;
      p.vy *= drag;
    }
    double gravY = gravity != null ? gravity.y * 0.65 : 200.0;
    double sparkDrag = max(0.0, 1.0 - dt * 1.4);
    for (ExplosionSpark s in _sparks) {
      if (s.life <= 0) continue;
      s.life -= dt;
      s.x += s.vx * dt;
      s.y += s.vy * dt;
      s.vx *= sparkDrag;
      s.vy = s.vy * sparkDrag + gravY * dt;
    }
    if (_age >= duration) {
      this.remove = true;
    }
  }

  @override
  draw(CanvasRenderingContext2D context, bool debug) {
    double progress = (_age / duration).clamp(0.0, 1.0);
    if (progress >= 1.0) {
      return;
    }
    Vec2 center = centerPoint();

    context.save();

    // 1. Billowing dark-to-grey smoke puffs behind the fire.
    for (ExplosionPuff p in _smokePuffs) {
      double localT = ((_age - p.delay) / (duration - p.delay)).clamp(0.0, 1.0);
      if (localT <= 0.0) continue;
      double ease = 1.0 - pow(1.0 - localT, 2).toDouble();
      double r = p.maxRadius * (0.35 + 0.75 * ease);
      double alpha = (localT < 0.2 ? localT / 0.2 : (1.0 - localT) / 0.8) * 0.55;
      int shade = (50 + 45 * localT).toInt();
      context.fillStyle = "rgba($shade, ${shade - 4}, ${shade - 6}, ${alpha.toStringAsFixed(2)})".toJS;
      context.beginPath();
      context.arc(p.x, p.y, r, 0, pi * 2.0);
      context.fill();
    }

    // Switch to additive glow for shockwave, fireball, and sparks.
    context.globalCompositeOperation = "lighter";

    // 2. Fast expanding blast shockwave ring.
    if (progress < 0.45) {
      double ringT = progress / 0.45;
      double ringEase = 1.0 - pow(1.0 - ringT, 3).toDouble();
      double ringAlpha = (1.0 - ringT) * 0.9;
      double ringR = max(4.0, blastRadius * (0.3 + 1.15 * ringEase));
      context.strokeStyle = "rgba(255, 225, 140, ${ringAlpha.toStringAsFixed(2)})".toJS;
      context.lineWidth = (4.5 * (1.0 - ringT)) + 0.8;
      context.beginPath();
      context.arc(center.x, center.y, ringR, 0, pi * 2.0);
      context.stroke();
    }

    // 3. Secondary billowing fiery core puffs.
    if (progress < 0.75) {
      double firePhase = progress / 0.75;
      for (ExplosionPuff p in _firePuffs) {
        double localT = ((firePhase - p.delay) / (1.0 - p.delay)).clamp(0.0, 1.0);
        if (localT <= 0.0) continue;
        double ease = 1.0 - pow(1.0 - localT, 2).toDouble();
        double r = p.maxRadius * (0.4 + 0.65 * ease) * (1.0 - localT * 0.35);
        double alpha = (1.0 - localT) * 0.85;
        int gVal = (210 * (1.0 - localT * 0.75)).toInt();
        int bVal = (60 * (1.0 - localT)).toInt();
        context.fillStyle = "rgba(255, $gVal, $bVal, ${alpha.toStringAsFixed(2)})".toJS;
        context.beginPath();
        context.arc(p.x, p.y, max(1.0, r), 0, pi * 2.0);
        context.fill();
      }

      // 4. Blazing central radial gradient flash/fireball.
      double coreAlpha = (1.0 - firePhase);
      double coreEase = 1.0 - pow(1.0 - firePhase, 3).toDouble();
      double coreR = max(6.0, blastRadius * (0.55 + 0.6 * coreEase));
      CanvasGradient grad = context.createRadialGradient(
          center.x, center.y, 0, center.x, center.y, coreR);
      grad.addColorStop(0.0, "rgba(255, 255, 230, ${coreAlpha.toStringAsFixed(2)})");
      grad.addColorStop(0.3, "rgba(255, 185, 35, ${(coreAlpha * 0.92).toStringAsFixed(2)})");
      grad.addColorStop(0.68, "rgba(235, 55, 10, ${(coreAlpha * 0.55).toStringAsFixed(2)})");
      grad.addColorStop(1.0, "rgba(180, 20, 0, 0)");
      context.fillStyle = grad;
      context.beginPath();
      context.arc(center.x, center.y, coreR, 0, pi * 2.0);
      context.fill();
    }

    // 5. Flying streaked sparks / embers.
    context.lineCap = "round";
    for (ExplosionSpark s in _sparks) {
      if (s.life <= 0) continue;
      double sparkAlpha = (s.life / s.maxLife).clamp(0.0, 1.0);
      int gVal = (160 + 95 * sparkAlpha).toInt();
      context.strokeStyle = "rgba(255, $gVal, 80, ${sparkAlpha.toStringAsFixed(2)})".toJS;
      context.lineWidth = 1.5 + 1.5 * sparkAlpha;
      context.beginPath();
      context.moveTo(s.x, s.y);
      context.lineTo(s.x - s.vx * 0.025, s.y - s.vy * 0.025);
      context.stroke();
    }

    context.restore();
  }
}

class _DebrisChunk {
  double x;
  double y;
  double vx;
  double vy;
  double angle;
  double spin;
  double life;
  double maxLife;
  int bounces;
  String fillColor;
  final List<double> vxOffsets;
  final List<double> vyOffsets;

  _DebrisChunk({
    required this.x,
    required this.y,
    required this.vx,
    required this.vy,
    required this.angle,
    required this.spin,
    required this.maxLife,
    required this.fillColor,
    required this.vxOffsets,
    required this.vyOffsets,
  })  : life = maxLife,
        bounces = 0;
}

class _DebrisDust {
  double x;
  double y;
  double vx;
  double vy;
  double maxRadius;
  String colorRgb;
  double life;
  double maxLife;

  _DebrisDust(this.x, this.y, this.vx, this.vy, this.maxRadius, this.colorRgb, this.maxLife)
      : life = maxLife;
}

/**
 * Local color-sampled flying terrain debris & dust puffs spawned whenever an
 * explosion carves solid terrain. Chunks fly outward under gravity and bounce
 * off surviving ByteWorld terrain before settling and fading out.
 */
class TerrainDebrisEffect extends MovingSprite {
  final WormWorld world;
  double _age = 0.0;
  double _maxDuration = 0.9;
  final List<_DebrisChunk> _chunks = [];
  final List<_DebrisDust> _dust = [];

  TerrainDebrisEffect(
    this.world,
    Vec2 center,
    Vec2 baseVelocity,
    double blastRadius,
    List<String> terrainColors, {
    bool fullExplosion = true,
    double budgetScale = 1.0,
  }) : super(Vec2.copy(center), Vec2(1.0, 1.0), SpriteType.CUSTOM) {
    this.networkType = NetworkType.LOCAL_ONLY;
    this.collision = false;
    this.invisibleOutsideCanvas = false;

    double clampedScale = budgetScale.clamp(0.0, 1.0);
    if (terrainColors.isEmpty || clampedScale <= 0.0) {
      this.remove = true;
      return;
    }

    Random rng = WorldDamageProjectile.random;
    int chunkCount;
    int dustCount;
    if (fullExplosion) {
      int baseChunks = (7 + (blastRadius / 6.0).round()).clamp(7, 20);
      int baseDust = (4 + (blastRadius / 18.0).round()).clamp(4, 9);
      chunkCount = max(1, (baseChunks * clampedScale).round());
      dustCount = (baseDust * clampedScale).round();
    } else {
      // Carving weapons (Snailgun, Coffee Burn, Shotgun): keep debris very light.
      int baseChunks = (1 + (blastRadius / 14.0).round()).clamp(1, 3);
      chunkCount = (baseChunks * clampedScale).round();
      dustCount = (blastRadius >= 16.0 && clampedScale >= 0.9) ? 1 : 0;
    }

    if (chunkCount <= 0 && dustCount <= 0) {
      this.remove = true;
      return;
    }

    final WorldThemeId? activeTheme =
        (parseGeneratedMapName(
                    world.network().getGameState().gameStateProto.mapName) ??
                parseGeneratedMapName(world.loader.selectedWorldName()))
            ?.theme
            .id;

    if (activeTheme == WorldThemeId.desert && fullExplosion && clampedScale >= 0.6) {
      dustCount = min(11, dustCount + 2);
    }

    for (int i = 0; i < chunkCount; i++) {
      double angle = (2.0 * pi * i / chunkCount) + (rng.nextDouble() - 0.5) * 0.55;
      double speed = fullExplosion
          ? (95.0 + blastRadius * 2.4) * (0.55 + rng.nextDouble() * 0.85)
          : (60.0 + blastRadius * 1.4) * (0.55 + rng.nextDouble() * 0.75);
      double offsetR = blastRadius * rng.nextDouble() * 0.45;
      double chunkSize = fullExplosion
          ? (2.4 + (blastRadius / 28.0) + rng.nextDouble() * 2.8).clamp(2.4, 6.8)
          : (1.8 + rng.nextDouble() * 1.8).clamp(1.8, 3.8);

      List<double> vxOff = [];
      List<double> vyOff = [];
      String fillColor = terrainColors[rng.nextInt(terrainColors.length)];
      if (activeTheme == WorldThemeId.city) {
        // Distinct rectangular bricks and grey concrete bits!
        final double hw = chunkSize * (i % 3 == 0 ? 0.95 : 1.35);
        final double hh = chunkSize * 0.65;
        vxOff = [-hw, hw, hw, -hw];
        vyOff = [-hh, -hh, hh, hh];
        if (i % 4 == 0) {
          fillColor = rng.nextBool() ? 'rgb(181, 73, 58)' : 'rgb(108, 118, 134)';
        }
      } else if (activeTheme == WorldThemeId.farm && i.isEven) {
        // Slatted wooden splinters & straw bits alongside earthy chunks!
        final double hw = chunkSize * 1.55;
        final double hh = chunkSize * 0.36;
        vxOff = [-hw, hw, hw * 0.82, -hw];
        vyOff = [-hh, -hh * 0.5, hh, hh * 0.8];
      } else if (activeTheme == WorldThemeId.desert ||
          activeTheme == WorldThemeId.ocean) {
        // Clean sandy sandstone / weathered stone blocks!
        final double hw = chunkSize * (0.85 + rng.nextDouble() * 0.35);
        final double hh = chunkSize * (0.65 + rng.nextDouble() * 0.30);
        vxOff = [-hw, hw * 0.95, hw, -hw * 0.9];
        vyOff = [-hh, -hh * 0.9, hh, hh * 0.95];
      } else {
        // Build an irregular 5-vertex angular rock polygon.
        const int verts = 5;
        for (int v = 0; v < verts; v++) {
          double va = (2.0 * pi * v / verts) + (rng.nextDouble() - 0.5) * 0.45;
          double vr = chunkSize * (0.62 + rng.nextDouble() * 0.48);
          vxOff.add(cos(va) * vr);
          vyOff.add(sin(va) * vr);
        }
      }

      double maxLife = fullExplosion
          ? 0.72 + rng.nextDouble() * 0.58
          : 0.38 + rng.nextDouble() * 0.28;
      if (maxLife > _maxDuration) _maxDuration = maxLife;

      _chunks.add(_DebrisChunk(
        x: center.x + cos(angle) * offsetR,
        y: center.y + sin(angle) * offsetR,
        vx: cos(angle) * speed + baseVelocity.x * 0.25,
        vy: sin(angle) * speed - (fullExplosion ? 65.0 + rng.nextDouble() * 75.0 : 35.0 + rng.nextDouble() * 35.0) + baseVelocity.y * 0.25,
        angle: rng.nextDouble() * 2.0 * pi,
        spin: (rng.nextBool() ? 1.0 : -1.0) * (5.0 + rng.nextDouble() * 12.0),
        maxLife: maxLife,
        fillColor: fillColor,
        vxOffsets: vxOff,
        vyOffsets: vyOff,
      ));
    }

    for (int i = 0; i < dustCount; i++) {
      double angle = (2.0 * pi * i / dustCount) + (rng.nextDouble() - 0.5) * 0.5;
      double speed = blastRadius * (0.5 + rng.nextDouble() * 0.75) + 18.0;
      double offsetR = blastRadius * (0.25 + rng.nextDouble() * 0.45);
      String raw = terrainColors[rng.nextInt(terrainColors.length)];
      String dustRgb = _extractDustRgb(raw);
      double maxLife = fullExplosion
          ? 0.48 + rng.nextDouble() * 0.32
          : 0.32 + rng.nextDouble() * 0.18;
      _dust.add(_DebrisDust(
        center.x + cos(angle) * offsetR,
        center.y + sin(angle) * offsetR,
        cos(angle) * speed,
        sin(angle) * speed - 22.0,
        (blastRadius * 0.28 + rng.nextDouble() * 6.0).clamp(5.0, 22.0),
        dustRgb,
        maxLife,
      ));
    }
  }

  int get chunkCount => _chunks.length;
  int get dustCount => _dust.length;

  static String _extractDustRgb(String rgbStr) {
    // Parse "rgb(r, g, b)" and blend 55% toward warm earthy dust.
    final RegExp re = RegExp(r'(\d+)\s*,\s*(\d+)\s*,\s*(\d+)');
    final RegExpMatch? m = re.firstMatch(rgbStr);
    if (m == null) return "150, 138, 122";
    int r = ((int.parse(m.group(1)!) * 0.45) + (165 * 0.55)).round().clamp(0, 255);
    int g = ((int.parse(m.group(2)!) * 0.45) + (152 * 0.55)).round().clamp(0, 255);
    int b = ((int.parse(m.group(3)!) * 0.45) + (135 * 0.55)).round().clamp(0, 255);
    return "$r, $g, $b";
  }

  @override
  frame(double dt, int frameStep, [Vec2? gravity]) {
    _age += dt;
    double gravY = gravity != null ? gravity.y * 1.35 : 405.0;
    double airDrag = max(0.0, 1.0 - dt * 0.9);
    double dustDrag = max(0.0, 1.0 - dt * 3.0);
    ByteWorld bw = world.byteWorld;
    bool canBounce = bw.worldImageSet();

    for (_DebrisChunk c in _chunks) {
      if (c.life <= 0) continue;
      c.life -= dt;
      c.vx *= airDrag;
      c.vy = c.vy * airDrag + gravY * dt;

      double nextX = c.x + c.vx * dt;
      double nextY = c.y + c.vy * dt;

      if (canBounce && c.bounces < 2 && bw.isSolid(nextX.round(), nextY.round())) {
        bool hitY = bw.isSolid(c.x.round(), nextY.round());
        bool hitX = bw.isSolid(nextX.round(), c.y.round());
        if (hitY) {
          c.vy = -c.vy * 0.42;
          c.vx *= 0.68;
          nextY = c.y;
        }
        if (hitX) {
          c.vx = -c.vx * 0.45;
          nextX = c.x;
        }
        if (!hitX && !hitY) {
          c.vx = -c.vx * 0.42;
          c.vy = -c.vy * 0.42;
          nextX = c.x;
          nextY = c.y;
        }
        c.spin *= -0.65;
        c.bounces++;
      }

      c.x = nextX;
      c.y = nextY;
      c.angle += c.spin * dt;
    }

    for (_DebrisDust d in _dust) {
      if (d.life <= 0) continue;
      d.life -= dt;
      d.x += d.vx * dt;
      d.y += d.vy * dt;
      d.vx *= dustDrag;
      d.vy = d.vy * dustDrag - 12.0 * dt;
    }

    if (_age >= _maxDuration) {
      this.remove = true;
    }
  }

  @override
  draw(CanvasRenderingContext2D context, bool debug) {
    if (_age >= _maxDuration) return;
    context.save();

    // 1. Terrain-tinted dust puffs billowing off the crater rim.
    final bool useDustGradient = world.effectiveDetailScale >= 0.6;
    for (_DebrisDust d in _dust) {
      if (d.life <= 0) continue;
      double frac = (d.life / d.maxLife).clamp(0.0, 1.0);
      double ageFrac = 1.0 - frac;
      double r = d.maxRadius * (0.45 + 0.75 * ageFrac);
      double alpha = (ageFrac < 0.2 ? ageFrac / 0.2 : frac / 0.8) * 0.36;
      if (alpha <= 0.01) continue;
      if (useDustGradient) {
        context.globalAlpha = 1.0;
        CanvasGradient grad =
            context.createRadialGradient(d.x, d.y, 0, d.x, d.y, r);
        grad.addColorStop(
            0.0, "rgba(${d.colorRgb}, ${alpha.toStringAsFixed(2)})");
        grad.addColorStop(1.0, "rgba(${d.colorRgb}, 0)");
        context.fillStyle = grad;
      } else {
        context.globalAlpha = alpha * 0.55;
        context.fillStyle = "rgb(${d.colorRgb})".toJS;
      }
      context.beginPath();
      context.arc(d.x, d.y, r, 0, pi * 2.0);
      context.fill();
    }

    // 2. Tumbling angular rocky terrain chunks sampled from the blasted ground.
    context.strokeStyle = "rgba(20, 14, 10, 0.75)".toJS;
    context.lineWidth = 0.9;
    for (_DebrisChunk c in _chunks) {
      if (c.life <= 0) continue;
      double frac = (c.life / c.maxLife).clamp(0.0, 1.0);
      double alpha = frac < 0.3 ? (frac / 0.3) : 1.0;
      double ca = cos(c.angle);
      double sa = sin(c.angle);
      context.globalAlpha = alpha;

      context.beginPath();
      for (int i = 0; i < c.vxOffsets.length; i++) {
        final double ox = c.vxOffsets[i];
        final double oy = c.vyOffsets[i];
        final double px = c.x + ox * ca - oy * sa;
        final double py = c.y + ox * sa + oy * ca;
        if (i == 0) {
          context.moveTo(px, py);
        } else {
          context.lineTo(px, py);
        }
      }
      context.closePath();

      context.fillStyle = c.fillColor.toJS;
      context.fill();
      context.stroke();
    }

    context.restore();
  }
}

