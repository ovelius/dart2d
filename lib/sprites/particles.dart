
import 'dart:js_interop';

import 'package:dart2d/net/state_updates.pb.dart';
import 'package:dart2d/sprites/sprites.dart';
import 'package:dart2d/phys/vec2.dart';
import 'package:dart2d/worlds/worm_world.dart';
import 'dart:math';
import 'package:web/web.dart';

class Particles extends MovingSprite {
  static final Random _drawRng = Random();
  static const int _STAMP_SIZE = 64;
  static List<HTMLCanvasElement>? _smokeStamps;
  static List<HTMLCanvasElement>? _flameStamps;
  static HTMLCanvasElement? _steamStamp;
  static bool _stampInitFailed = false;

  static int get cachedStampCountForTest =>
      (_smokeStamps?.length ?? 0) +
      (_flameStamps?.length ?? 0) +
      (_steamStamp != null ? 1 : 0);

  static void resetStampCacheForTest() {
    _smokeStamps = null;
    _flameStamps = null;
    _steamStamp = null;
    _stampInitFailed = false;
  }

  static HTMLCanvasElement _buildRadialStamp(
      void Function(CanvasGradient grad) configureStops) {
    final HTMLCanvasElement canvas = HTMLCanvasElement()
      ..width = _STAMP_SIZE
      ..height = _STAMP_SIZE;
    final CanvasRenderingContext2D ctx = canvas.context2D;
    final double half = _STAMP_SIZE * 0.5;
    final CanvasGradient grad =
        ctx.createRadialGradient(half, half, 0, half, half, half);
    configureStops(grad);
    ctx.fillStyle = grad;
    ctx.fillRect(0, 0, _STAMP_SIZE, _STAMP_SIZE);
    return canvas;
  }

  static void _ensureRadialStamps() {
    if (_smokeStamps != null || _stampInitFailed) {
      return;
    }
    try {
      const List<int> smokeShades = <int>[110, 145, 180, 210];
      _smokeStamps = smokeShades
          .map((int shade) => _buildRadialStamp((CanvasGradient grad) {
                grad.addColorStop(
                    0.0, "rgba($shade, ${shade - 3}, ${shade - 6}, 1.0)");
                grad.addColorStop(0.55, "rgba($shade, $shade, $shade, 0.6)");
                grad.addColorStop(1.0, "rgba($shade, $shade, $shade, 0)");
              }))
          .toList(growable: false);

      const List<double> flameSteps = <double>[0.25, 0.5, 0.75, 1.0];
      _flameStamps = flameSteps
          .map((double flameT) => _buildRadialStamp((CanvasGradient grad) {
                final int gVal = (90 + 165 * flameT).toInt().clamp(0, 255);
                final int bVal = (210 * flameT * flameT).toInt().clamp(0, 255);
                grad.addColorStop(0.0, "rgba(255, $gVal, $bVal, 1.0)");
                grad.addColorStop(
                    0.5, "rgba(255, ${(gVal * 0.65).toInt()}, 15, 0.6)");
                grad.addColorStop(1.0, "rgba(220, 40, 0, 0)");
              }))
          .toList(growable: false);

      _steamStamp = _buildRadialStamp((CanvasGradient grad) {
        grad.addColorStop(0.0, "rgba(242, 232, 218, 1.0)");
        grad.addColorStop(0.6, "rgba(225, 212, 196, 0.5)");
        grad.addColorStop(1.0, "rgba(220, 208, 195, 0)");
      });
    } catch (_) {
      _smokeStamps = null;
      _flameStamps = null;
      _steamStamp = null;
      _stampInitFailed = true;
    }
  }

  final Set<ParticleEffects_ParticleType> RANDOM_VELOCITY_PARTICLES =
      Set.of([ParticleEffects_ParticleType.CONFETTI, ParticleEffects_ParticleType.BLOOD]);
  late double radius;
  late int particleLifeTime;
  List<_Particle> particles = [];
  Sprite? follow;
  Vec2? followOffset = null;
  int? followId;
  late ParticleEffects_ParticleType particleType;
  late double shrinkPerStep;
  // If we should explode.
  int? damage = null;
  Mod mod = Mod.COFFEE;
  late WormWorld world;
  // We got it from network.
  bool sendToNetwork = false;

  LocalPlayerSprite? owner;

  Particles(WormWorld world, Sprite? follow, Vec2 position, Vec2 velocityBase,
  {Vec2? followOffset, double radius = 10.0, int count = 30, int lifeTime = 35, int? spriteLifeTime, shrinkPerStep = 1.0, ParticleEffects_ParticleType particleType = ParticleEffects_ParticleType.COLORFUL}) :
      super(position, new Vec2(1, 1), SpriteType.CUSTOM) {
    this.follow = follow;
    this.velocity = velocityBase;
    this.lifeTime = spriteLifeTime ?? lifeTime;
    this.particleType = particleType;
    this.shrinkPerStep = shrinkPerStep;
    this.followOffset = followOffset;
    this.networkType = NetworkType.LOCAL_ONLY;
    this.invisibleOutsideCanvas = false;
    this.collision = false;
    Random r = new Random();
    for (int i = 0; i < count; i++) {
      _Particle p = _Particle.acquire();
      p.setToRandom(r, radius, follow, followOffset, position, velocityBase, lifeTime,
          RANDOM_VELOCITY_PARTICLES.contains(particleType),
          isRocketTrail: particleType == ParticleEffects_ParticleType.COLORFUL,
          isCoffee: particleType == ParticleEffects_ParticleType.FIRE,
          initialSpawn: true);
      particles.add(p);
    }
    this.radius = radius;
    this.particleLifeTime = lifeTime;
    this.world = world;
  }
  
  Particles.fromNetworkUpdate(ParticleEffects data, WormWorld world)
      : super(new Vec2(), new Vec2(1, 1),  SpriteType.CUSTOM) {
    this.position = Vec2.fromProto(data.position);
    this.velocity = Vec2.fromProto(data.velocity);
    this.radius = data.radius;
    this.particleLifeTime = data.lifetimeFrames;
    this.particleType = data.particleType;
    this.shrinkPerStep = data.shrinkPerStep;
    int count = data.particleCount;
    this.lifeTime = data.spriteLifetimeFrames;
    this.followOffset = Vec2.fromProto(data.followOffset);
    if (data.hasFollowId()) {
      this.followId = data.followId;
    }
    this.networkType = NetworkType.LOCAL_ONLY;
    this.invisibleOutsideCanvas = false;
    Random r = new Random();
    for (int i = 0; i < count; i++) {
       _Particle p = _Particle.acquire();
       p.setToRandom(r, radius, follow, followOffset, position, velocity, particleLifeTime,
           RANDOM_VELOCITY_PARTICLES.contains(particleType),
           isRocketTrail: particleType == ParticleEffects_ParticleType.COLORFUL,
           isCoffee: particleType == ParticleEffects_ParticleType.FIRE,
           initialSpawn: true);
       particles.add(p);
    }
    this.world = world;
  }
  
  ParticleEffects toNetworkUpdate() {
    final int wireSpriteLifeTime =
        (lifeTime == Sprite.UNLIMITED_LIFETIME &&
                particleType == ParticleEffects_ParticleType.SODA)
            ? 20
            : lifeTime;
    ParticleEffects particle = ParticleEffects()
      ..position = position.toProto()
      ..velocity = velocity.toProto()
      ..radius = radius
      ..lifetimeFrames = particleLifeTime
      ..spriteLifetimeFrames = wireSpriteLifeTime
      ..particleType = particleType
      ..shrinkPerStep = shrinkPerStep
      ..particleCount = particles.length;

    if (followOffset != null) {
      particle.followOffset = followOffset!.toProto();
    }
    if (follow?.networkId != null) {
      particle.followId = follow!.networkId!;
    }
    return particle;
  }

  frame(double duration, int frames, [Vec2? gravity]) {
    Vec2? g = gravity == null ? null : gravity.multiply(duration * 0.1);
    if (followId != null && follow == null
        && world.spriteIndex[followId] != null) {
      follow = world.spriteIndex[followId];
      followId = null;
    }
    bool isRocketTrail = this.particleType == ParticleEffects_ParticleType.COLORFUL;
    double drag = max(0.0, 1.0 - duration * 3.0);
    for(var i = 0; i < particles.length; i++) {
      _Particle p = particles[i];
      p.location.x += p.speed.x * duration;
      p.location.y += p.speed.y * duration;
      if(p.lifeTimeRemaining < 0 || (!isRocketTrail && p.radius < 0)) {
        continue;
      }
      if (isRocketTrail) {
        // Rocket exhaust slows down in air and drifts slightly upward as warm smoke.
        p.speed.x *= drag;
        p.speed.y *= drag;
        p.location.y -= 16.0 * duration;
      } else if (g != null) {
        if (this.particleType != ParticleEffects_ParticleType.FIRE) {
          p.location += g;
        }
        if (RANDOM_VELOCITY_PARTICLES.contains(particleType)) {
          p.speed += g.multiply(6.0);
        }
      }
      p.lifeTimeRemaining--;
      if (!isRocketTrail) {
        p.radius -= shrinkPerStep;
      }
    }
    super.frame(duration, frames, Vec2.ZERO);
  }
  void release() {
    for (_Particle p in particles) {
      _Particle.release(p);
    }
    particles.clear();
  }

  draw(CanvasRenderingContext2D context, bool debug) {
    context.save();
    int dead = 0;
    final Random r = _drawRng;
    final double lod = world.effectiveDetailScale;

    if (particleType == ParticleEffects_ParticleType.COLORFUL) {
      // Realistic rocket exhaust trail (shared by Zooka and Snailgun):
      // young particles glow hot flame at the nozzle, then expand into soft billowing smoke.
      dead = _drawRocketTrail(context, r, lod);
      if (dead == particles.length) {
        this.remove = true;
      }
      context.restore();
      return;
    }

    if (particleType == ParticleEffects_ParticleType.FIRE) {
      // Blazing fire jet (Dragon Breath): glowing flame stream with rising smoke.
      dead = _drawFireStream(context, r, lod);
      if (dead == particles.length) {
        this.remove = true;
      }
      context.restore();
      return;
    }

    if (particleType != ParticleEffects_ParticleType.SODA
     && particleType != ParticleEffects_ParticleType.BLOOD) {
      context.globalCompositeOperation = "lighter";
    }

    bool useSimpleRect = (particleType == ParticleEffects_ParticleType.FIRE || 
                          particleType == ParticleEffects_ParticleType.SODA ||
                          particleType == ParticleEffects_ParticleType.BLOOD ||
                          particleType == ParticleEffects_ParticleType.CONFETTI);

    if (useSimpleRect) {
      for(var i = 0; i < particles.length; i++) {
        _Particle p = particles[i];
        if(p.lifeTimeRemaining < 0 || p.radius < 0) {
          if (follow != null && !follow!.remove) {
            p.setToRandom(r, radius, follow, followOffset, position, velocity, this.particleLifeTime,
               RANDOM_VELOCITY_PARTICLES.contains(particleType));
          } else {
            dead++;
          }
          continue;
        }
        setFillStyle(context, p, r);
        context.fillRect(p.location.x - p.radius, p.location.y - p.radius, p.radius * 2, p.radius * 2);
      }
    } else {
      for(var i = 0; i < particles.length; i++) {
        _Particle p = particles[i];
        if(p.lifeTimeRemaining < 0 || p.radius < 0) {
          if (follow != null && !follow!.remove) {
            p.setToRandom(r, radius, follow, followOffset, position, velocity, this.particleLifeTime,
               RANDOM_VELOCITY_PARTICLES.contains(particleType));
          } else {
            dead++;
          }
          continue;
        }
        
        context.beginPath();
        setFillStyle(context, p, r);
        context.arc(p.location.x, p.location.y, p.radius, 0, pi*2.0);
        context.fill();  
      }
    }
    
    if (dead == particles.length) {
      this.remove = true;
    }
    context.restore();
  }

  int _drawRocketTrail(
      CanvasRenderingContext2D context, Random r, double lod) {
    int dead = 0;
    double maxLife = max(1, this.particleLifeTime).toDouble();
    final bool lowDetail = lod <= 0.35;
    _ensureRadialStamps();
    final List<HTMLCanvasElement>? smokeStamps = _smokeStamps;
    final List<HTMLCanvasElement>? flameStamps = _flameStamps;

    // First handle respawns and draw billowing smoke puffs (normal alpha blend).
    context.globalCompositeOperation = "source-over";
    for (int i = 0; i < particles.length; i++) {
      _Particle p = particles[i];
      if (p.lifeTimeRemaining < 0) {
        if (follow != null && !follow!.remove) {
          p.setToRandom(r, radius, follow, followOffset, position, velocity, this.particleLifeTime,
              false, isRocketTrail: true, initialSpawn: false);
        } else {
          dead++;
          continue;
        }
      }
      if (lowDetail && i.isOdd) {
        continue;
      }
      double lifeFrac = (p.lifeTimeRemaining / maxLife).clamp(0.0, 1.0);
      if (lifeFrac > 0.85) {
        continue;
      }
      double ageFrac = 1.0 - lifeFrac;
      double smokeRadius = max(1.5, p.radius * (0.65 + 1.35 * ageFrac));
      double smokeAlpha = (lifeFrac < 0.7 ? lifeFrac / 0.7 : (0.85 - lifeFrac) / 0.15) * 0.42;
      if (smokeAlpha <= 0.01) {
        continue;
      }
      if (!lowDetail && smokeStamps != null) {
        final int bucket = (ageFrac * (smokeStamps.length - 1))
            .round()
            .clamp(0, smokeStamps.length - 1);
        context.globalAlpha = smokeAlpha;
        context.drawImage(
          smokeStamps[bucket],
          p.location.x - smokeRadius,
          p.location.y - smokeRadius,
          smokeRadius * 2,
          smokeRadius * 2,
        );
      } else {
        int shade = (95 + (115 * ageFrac)).toInt().clamp(90, 215);
        context.globalAlpha = 1.0;
        context.fillStyle =
            "rgba($shade, $shade, $shade, ${(smokeAlpha * 0.65).toStringAsFixed(2)})"
                .toJS;
        context.beginPath();
        context.arc(p.location.x, p.location.y, smokeRadius * 0.78, 0, pi * 2.0);
        context.fill();
      }
    }

    // Second pass: hot glowing exhaust flame right behind the rocket nozzle.
    context.globalCompositeOperation = lowDetail ? "source-over" : "lighter";
    for (int i = 0; i < particles.length; i++) {
      _Particle p = particles[i];
      if (p.lifeTimeRemaining < 0) {
        continue;
      }
      if (lowDetail && i.isOdd) {
        continue;
      }
      double lifeFrac = (p.lifeTimeRemaining / maxLife).clamp(0.0, 1.0);
      if (lifeFrac <= 0.68) {
        continue;
      }
      double flameT = ((lifeFrac - 0.68) / 0.32).clamp(0.0, 1.0); // 1.0 = hottest at nozzle
      double flameRadius = max(1.5, p.radius * (0.55 + 0.55 * flameT));
      double flameAlpha = (0.35 + 0.65 * flameT).clamp(0.0, 1.0);
      if (!lowDetail && flameStamps != null) {
        final int bucket = (flameT * (flameStamps.length - 1))
            .round()
            .clamp(0, flameStamps.length - 1);
        context.globalAlpha = flameAlpha;
        context.drawImage(
          flameStamps[bucket],
          p.location.x - flameRadius,
          p.location.y - flameRadius,
          flameRadius * 2,
          flameRadius * 2,
        );
      } else {
        int gVal = (90 + 165 * flameT).toInt().clamp(0, 255);
        int bVal = (210 * flameT * flameT).toInt().clamp(0, 255);
        context.globalAlpha = 1.0;
        context.fillStyle =
            "rgba(255, $gVal, $bVal, ${(flameAlpha * 0.78).toStringAsFixed(2)})"
                .toJS;
        context.beginPath();
        context.arc(p.location.x, p.location.y, flameRadius * 0.80, 0, pi * 2.0);
        context.fill();
      }
    }
    context.globalAlpha = 1.0;

    return dead;
  }

  int _drawFireStream(
      CanvasRenderingContext2D context, Random r, double lod) {
    int dead = 0;
    double maxLife = max(1, this.particleLifeTime).toDouble();
    final bool lowDetail = lod <= 0.35;
    _ensureRadialStamps();
    final HTMLCanvasElement? steamStamp = _steamStamp;
    context.globalCompositeOperation = "source-over";

    // Pass 1: Soft rising dark smoke wisps drifting off aging flames (skipped on LOW FPS).
    for (int i = 0; i < particles.length; i++) {
      _Particle p = particles[i];
      if (p.lifeTimeRemaining < 0 || p.radius < 0) {
        if (follow != null && !follow!.remove) {
          p.setToRandom(r, radius, follow, followOffset, position, velocity,
              this.particleLifeTime, false, isCoffee: true);
        } else {
          dead++;
          continue;
        }
      }
      if (lowDetail) {
        continue;
      }
      double lifeFrac = (p.lifeTimeRemaining / maxLife).clamp(0.0, 1.0);
      double ageFrac = 1.0 - lifeFrac;
      if (ageFrac < 0.28) {
        continue;
      }
      double smokeVis = ((ageFrac - 0.28) / 0.35).clamp(0.0, 1.0) *
          (lifeFrac < 0.35 ? lifeFrac / 0.35 : 1.0);
      if (smokeVis <= 0.02) {
        continue;
      }
      double smokeRise = (6.0 + 18.0 * ageFrac) * (0.75 + 0.5 * (p.g / 255.0));
      double smokeRadius = (p.radius * 1.05).clamp(4.5, 26.0);
      double smokeAlpha = 0.22 * smokeVis;
      double sx = p.location.x;
      double sy = p.location.y - smokeRise;
      if (steamStamp != null) {
        context.globalAlpha = smokeAlpha;
        context.drawImage(
          steamStamp,
          sx - smokeRadius,
          sy - smokeRadius,
          smokeRadius * 2,
          smokeRadius * 2,
        );
      } else {
        context.globalAlpha = 1.0;
        context.fillStyle =
            "rgba(64, 52, 46, ${(smokeAlpha * 0.7).toStringAsFixed(2)})".toJS;
        context.beginPath();
        context.arc(sx, sy, smokeRadius * 0.72, 0, pi * 2.0);
        context.fill();
      }
    }
    context.globalAlpha = 1.0;

    // Pass 2: Blazing Dragon Breath fire tongues + white-gold inner core!
    for (int i = 0; i < particles.length; i++) {
      _Particle p = particles[i];
      if (p.lifeTimeRemaining < 0 || p.radius < 0) {
        continue;
      }
      double lifeFrac = (p.lifeTimeRemaining / maxLife).clamp(0.0, 1.0);
      double flameR = (p.radius * (0.68 + 0.25 * (1.0 - lifeFrac))).clamp(3.0, 18.0);
      double alpha = (lifeFrac < 0.30 ? (lifeFrac / 0.30) * 0.95 : 0.95).clamp(0.0, 0.95);

      // Transition color from white-gold -> fiery orange -> deep crimson ember.
      int fr;
      int fg;
      int fb;
      if (lifeFrac > 0.65) {
        double t = (lifeFrac - 0.65) / 0.35;
        fr = 255;
        fg = (195 + 55 * t).toInt();
        fb = (45 + 145 * t).toInt();
      } else if (lifeFrac > 0.30) {
        double t = (lifeFrac - 0.30) / 0.35;
        fr = (220 + 35 * t).toInt();
        fg = (55 + 140 * t).toInt();
        fb = (10 + 35 * t).toInt();
      } else {
        double t = lifeFrac / 0.30;
        fr = (140 + 80 * t).toInt();
        fg = (18 + 37 * t).toInt();
        fb = 8;
      }

      // Elongated flame streak along velocity.
      double speedSq = p.speed.x * p.speed.x + p.speed.y * p.speed.y;
      if (speedSq > 400.0) {
        context.strokeStyle =
            "rgba($fr, $fg, $fb, ${(alpha * 0.72).toStringAsFixed(2)})".toJS;
        context.lineWidth = flameR * 1.35;
        context.lineCap = "round";
        context.beginPath();
        context.moveTo(p.location.x, p.location.y);
        context.lineTo(
            p.location.x - p.speed.x * 0.028, p.location.y - p.speed.y * 0.028);
        context.stroke();
      }

      // Outer flame puff.
      context.fillStyle = "rgba($fr, $fg, $fb, ${alpha.toStringAsFixed(2)})".toJS;
      context.beginPath();
      context.arc(p.location.x, p.location.y, flameR, 0, pi * 2.0);
      context.fill();

      // Hot yellow-white core on fresh flames.
      if (lifeFrac > 0.42 && flameR > 3.2) {
        context.fillStyle =
            "rgba(255, 248, 195, ${(alpha * 0.78 * lifeFrac).toStringAsFixed(2)})"
                .toJS;
        context.beginPath();
        context.arc(p.location.x, p.location.y, flameR * 0.48, 0, pi * 2.0);
        context.fill();
      }
    }

    return dead;
  }
  
  setFillStyle(CanvasRenderingContext2D context, _Particle p, Random r) {
    if (this.particleType == ParticleEffects_ParticleType.COLORFUL) {
      double opacity = (p.lifeTimeRemaining / this.particleLifeTime * 100).round() / 100.0;
      CanvasGradient gradient = context.createRadialGradient(
          p.location.x, p.location.y, 0, p.location.x, p.location.y, p.radius);
      String color = "rgba(${p.r},${p.g},${p.b},${opacity})";
      String colorTransparent = "rgba(${p.r},${p.g},${p.b},0)";
      gradient.addColorStop(0, color);
      gradient.addColorStop(0.5, color);
      gradient.addColorStop(1, colorTransparent);
      context.fillStyle = gradient;   
    } else if (this.particleType == ParticleEffects_ParticleType.FIRE) {
      double lifePercentage = p.lifeTimeRemaining / this.particleLifeTime;
      double lifePercentageInverse = 1.0 - lifePercentage;   
      String color = 
          "rgba(${(260 * lifePercentage).toInt()}, ${(10 * lifePercentageInverse).toInt()}, ${(10 * lifePercentageInverse).toInt()}, ${lifePercentageInverse})";
      context.fillStyle = color.toJS;
    } else if (this.particleType == ParticleEffects_ParticleType.SODA) {
      double lifePercentage = p.lifeTimeRemaining / this.particleLifeTime;
      double lifePercentageInverse = 1.0 - lifePercentage;
      String color =
          "rgba(239, 204, 10, ${lifePercentageInverse})";
      context.fillStyle = color.toJS;
    } else if (this.particleType == ParticleEffects_ParticleType.CONFETTI) {
      String color = "rgba(${p.r},${p.g},${p.b},1.0)";
      context.fillStyle = color.toJS;
    } else if(this.particleType == ParticleEffects_ParticleType.BLOOD) {
      String color = "rgba(${80 + r.nextInt(120)},0,0,1.0)";
      context.fillStyle = color.toJS;
    }
  }

  collide(MovingSprite? other, var dynamic, int? direction) {
    if (!world.network().isCommander()) {
      return;
    }
    if (owner != null) {
      if (other != null && damage != null && other.takesDamage(mod) &&
          shouldDamageTarget(other)) {
        other.takeDamage(damage!, owner!, mod);
        lifeTime = 0;
      } else if (direction != null && direction != 0 && damage != null) {
        world.explosionAt(
            location: centerPoint(),
            damage: damage!,
            radius: radius * 1.5,
            damagerDoer: owner);
        lifeTime = 0;
      }
    } else if (other is LocalPlayerSprite &&
        damage != null &&
        other.inGame() &&
        other.takesDamage(mod)) {
      other.takeDamage(damage!, other, mod);
      lifeTime = 0;
    }
  }
}

class _Particle {
  static final List<_Particle> _pool = [];
  
  static _Particle acquire() {
    if (_pool.isEmpty) return _Particle();
    return _pool.removeLast();
  }
  
  static void release(_Particle p) {
    _pool.add(p);
  }

  late Vec2 location;
  late Vec2 speed;
  late int lifeTimeRemaining;
  late int r, g, b;
  late double radius;

  randomColor(Random ra) {
    r = ra.nextInt(255);
    g = ra.nextInt(255);
    b = ra.nextInt(255);
  }
  
  setToRandom(Random ra, double radius, Sprite? follow, Vec2? followOffset, Vec2 location,
      Vec2 velocityBase, int lifeTime, bool randomVelocity,
      {bool isRocketTrail = false, bool isCoffee = false, bool initialSpawn = false}) {
    randomColor(ra);
    if (isRocketTrail) {
      this.radius = radius * (0.45 + 0.55 * ra.nextDouble());
    } else if (isCoffee) {
      this.radius = radius * (0.55 + 0.45 * ra.nextDouble());
    } else {
      this.radius = radius * ra.nextDouble();
    }
    if (follow != null) {
      if (followOffset != null) {
        this.location = follow.centerPoint() + followOffset;
      } else {
        this.location = follow.centerPoint();
      }
      if (isRocketTrail) {
        this.location.x += (ra.nextDouble() - 0.5) * 4.0;
        this.location.y += (ra.nextDouble() - 0.5) * 4.0;
      }
    } else {
      this.location = new Vec2.copy(location);
    }
    double sum = velocityBase.sum();
    if (isRocketTrail) {
      // Gentle billowing exhaust spread trailing behind the projectile.
      double spread = max(18.0, sum * 0.25);
      speed = new Vec2(
          -velocityBase.x * 0.15 + (ra.nextDouble() - 0.5) * spread,
          -velocityBase.y * 0.15 + (ra.nextDouble() - 0.5) * spread);
      if (initialSpawn) {
        // Stagger initial pool lifetimes so emission is continuous rather than clumped.
        lifeTimeRemaining = ra.nextInt(max(1, lifeTime));
      } else {
        // Freshly emitted trail puffs always start hot at the nozzle.
        lifeTimeRemaining = max(1, (lifeTime * (0.85 + 0.15 * ra.nextDouble())).toInt());
      }
      return;
    }
    if (randomVelocity) {
      speed = new Vec2(velocityBase.x * ra.nextDouble(),
          velocityBase.y * ra.nextDouble());
      if (ra.nextBool()) {
        speed.x = -speed.x;
      }
      if (ra.nextBool()) {
        speed.y = -speed.y;
      }
    } else {
      speed = new Vec2(
          velocityBase.x + sum * ra.nextDouble() * 0.1 -
              sum * ra.nextDouble() * 0.1,
          velocityBase.y + sum * ra.nextDouble() * 0.1 -
              sum * ra.nextDouble() * 0.1);
    }
    lifeTimeRemaining = isCoffee
        ? max(1, (lifeTime * (0.7 + 0.3 * ra.nextDouble())).round())
        : ra.nextInt(max(1, lifeTime));
  }
}