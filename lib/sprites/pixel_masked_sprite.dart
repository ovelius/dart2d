import 'dart:js_interop';
import 'dart:math';
import 'dart:typed_data';

import 'package:dart2d/net/state_updates.pb.dart';
import 'package:dart2d/phys/vec2.dart';
import 'package:dart2d/sprites/movingsprite.dart';
import 'package:dart2d/sprites/sprite.dart';
import 'package:dart2d/worlds/byteworld.dart';
import 'package:dart2d/worlds/worm_world.dart';
import 'package:web/web.dart';

/// Interface for foreground sprites that expose a per-pixel solid collision
/// mask instead of relying solely on bounding circles.
abstract class PixelCollidable {
  bool isSolidAtWorld(int wx, int wy);
  bool overlapsSpritePerPixel(MovingSprite other);
  int collisionDirectionFor(MovingSprite other);
}

/// Reusable base class for moving foreground sprites (creatures, platforms,
/// vehicles) with offscreen-baked per-pixel collision masks, horizontal
/// mirroring, and optional patrol movement.
///
/// Subclasses only need to implement [drawMaskFrame], [draw] (or
/// [drawVisual]), and [remoteRepresentation]. All per-pixel collision with
/// players, projectiles, and ropes works automatically via [PixelCollidable].
abstract class PixelMaskedMovingSprite extends MovingSprite
    implements PixelCollidable {
  static const int _ALPHA_THRESHOLD = 40;
  static final Map<String, List<Uint8List>> _maskCache = {};

  final WormWorld world;
  double animTime = 0.0;
  double swimDir = 1.0;
  Uint8List? _overrideMask;
  Uint8List? _instanceMask;
  HTMLCanvasElement? _instanceCanvas;
  final List<double> _carvedOps = [];
  int _destructionVersion = 0;
  int _appliedCarvedOpsCount = 0;

  PixelMaskedMovingSprite(
    this.world,
    double x,
    double y,
    int maskWidth,
    int maskHeight,
  ) : super(
          Vec2(x, y),
          Vec2(maskWidth.toDouble(), maskHeight.toDouble()),
          SpriteType.CUSTOM,
        ) {
    gravityAffect = 0.0;
    collision = true;
    invisibleOutsideCanvas = false;
    networkType = NetworkType.LOCAL;
    fullFramesOverNetwork = 4;
  }

  int get extraNetworkVariant => 0;

  void applyExtraNetworkVariant(int variant) {}

  void resetCachedMaskAndCanvas() {
    _instanceMask = null;
    _instanceCanvas = null;
  }

  String get maskCacheKey;
  int get maskWidth => size.x.toInt();
  int get maskHeight => size.y.toInt();
  double get maskOriginX => maskWidth / 2.0;
  double get maskOriginY => maskHeight / 2.0;
  int get maskFrameCount => 1;
  double get maskCycleFreq => 1.0;
  bool get useRotationForMask => false;
  bool get isDestructible => false;

  /// Draws a single un-mirrored frame centered at ([maskOriginX], [maskOriginY])
  /// for collision mask baking.
  void drawMaskFrame(CanvasRenderingContext2D ctx, double frameTime);

  /// Draws the per-pixel destructible offscreen canvas if initialized,
  /// returning `true` if drawn or `false` if the caller should draw fallback.
  bool drawDestructibleCanvas(
    CanvasRenderingContext2D context, {
    bool rotate = false,
    bool mirror = false,
  }) {
    final HTMLCanvasElement? cached = destructibleCanvas;
    if (cached == null) {
      return false;
    }
    context.save();
    context.translate(position.x + size.x / 2.0, position.y + size.y / 2.0);
    if (rotate && angle != 0.0) {
      context.rotate(angle);
    }
    if (mirror) {
      context.scale(-1.0, 1.0);
    }
    context.drawImage(cached, -size.x / 2.0, -size.y / 2.0);
    context.restore();
    return true;
  }

  /// Analytical fallback mask used in headless VM unit tests where no DOM
  /// canvas exists.
  Uint8List buildFallbackMask() {
    final Uint8List mask = Uint8List(maskWidth * maskHeight);
    final double rx = max(1.0, maskWidth * 0.42);
    final double ry = max(1.0, maskHeight * 0.34);
    for (int y = 0; y < maskHeight; y++) {
      final double dy = (y - maskOriginY) / ry;
      for (int x = 0; x < maskWidth; x++) {
        final double dx = (x - maskOriginX) / rx;
        if (dx * dx + dy * dy <= 1.0) {
          mask[y * maskWidth + x] = 1;
        }
      }
    }
    return mask;
  }

  /// Test hook to inject a deterministic mask without a browser DOM canvas.
  void setTestMask(Uint8List mask) {
    assert(mask.length == maskWidth * maskHeight);
    _overrideMask = mask;
  }

  bool get isFacingLeft {
    if (velocity.x.abs() > 0.5) {
      return velocity.x < 0;
    }
    return angle > pi * 0.5 && angle < pi * 1.5;
  }

  int get _currentMaskIndex {
    if (maskFrameCount <= 1) {
      return 0;
    }
    final double cycle = (animTime * maskCycleFreq) / (2.0 * pi);
    final int idx = ((cycle - cycle.floor()) * maskFrameCount).floor();
    return idx.clamp(0, maskFrameCount - 1);
  }

  Uint8List get _activeMask {
    if (_overrideMask != null) {
      return _overrideMask!;
    }
    if (isDestructible) {
      _ensureInstanceMask();
      return _instanceMask!;
    }
    final List<Uint8List> masks =
        _maskCache.putIfAbsent(maskCacheKey, _bakeMasks);
    return masks[_currentMaskIndex];
  }

  HTMLCanvasElement? get destructibleCanvas {
    if (!isDestructible) {
      return null;
    }
    _ensureInstanceCanvas();
    return _instanceCanvas;
  }

  void _ensureInstanceMask() {
    if (_instanceMask != null) {
      return;
    }
    final List<Uint8List> base =
        _maskCache.putIfAbsent(maskCacheKey, _bakeMasks);
    _instanceMask = Uint8List.fromList(base[0]);
  }

  void _ensureInstanceCanvas() {
    if (_instanceCanvas != null) {
      return;
    }
    final HTMLCanvasElement canvas =
        document.createElement('canvas') as HTMLCanvasElement;
    canvas.width = maskWidth;
    canvas.height = maskHeight;
    drawMaskFrame(canvas.context2D, 0.0);
    _instanceCanvas = canvas;
  }

  /// Carves a circular crater at [worldLocation] with [radius] out of this
  /// sprite's per-pixel collision mask and offscreen canvas.
  void clearAtWorld(Vec2 worldLocation, double radius,
      {bool drawScorch = true}) {
    if (!isDestructible || remove || radius <= 0.0) {
      return;
    }
    if (worldLocation.x + radius < position.x ||
        worldLocation.x - radius > position.x + size.x ||
        worldLocation.y + radius < position.y ||
        worldLocation.y - radius > position.y + size.y) {
      return;
    }

    final double dx = worldLocation.x - (position.x + maskOriginX);
    final double dy = worldLocation.y - (position.y + maskOriginY);
    double lx;
    double ly;
    if (useRotationForMask && angle != 0.0) {
      final double c = cos(-angle);
      final double s = sin(-angle);
      lx = dx * c - dy * s + maskOriginX;
      ly = dx * s + dy * c + maskOriginY;
    } else {
      lx = dx + maskOriginX;
      if (isFacingLeft) {
        lx = maskWidth - lx;
      }
      ly = dy + maskOriginY;
    }

    if (_applyLocalCarve(lx, ly, radius, drawScorch: drawScorch) &&
        !remoteControlled()) {
      _carvedOps.addAll([lx, ly, radius]);
      _destructionVersion++;
      _appliedCarvedOpsCount = _carvedOps.length ~/ 3;
      fullFramesOverNetwork = 4;
    }
  }

  bool _applyLocalCarve(double lx, double ly, double radius,
      {bool drawScorch = true}) {
    final Uint8List mask = _activeMask;
    final int minX = max(0, (lx - radius).floor());
    final int maxX = min(maskWidth - 1, (lx + radius).ceil());
    final int minY = max(0, (ly - radius).floor());
    final int maxY = min(maskHeight - 1, (ly + radius).ceil());
    final double rSq = radius * radius;
    bool carvedAny = false;
    for (int y = minY; y <= maxY; y++) {
      final double dyPix = y - ly;
      final int row = y * maskWidth;
      for (int x = minX; x <= maxX; x++) {
        final double dxPix = x - lx;
        if (dxPix * dxPix + dyPix * dyPix <= rSq) {
          if (mask[row + x] != 0) {
            mask[row + x] = 0;
            carvedAny = true;
          }
        }
      }
    }

    if (carvedAny) {
      _ensureInstanceCanvas();
      final HTMLCanvasElement? canvas = _instanceCanvas;
      if (canvas != null) {
        final CanvasRenderingContext2D ctx = canvas.context2D;
        ctx.save();
        if (drawScorch) {
          ctx.globalCompositeOperation = 'source-atop';
          ctx.strokeStyle = 'rgba(42, 36, 30, 0.72)'.toJS;
          ctx.lineWidth = max(2.5, radius * 0.28);
          ctx.beginPath();
          ctx.arc(lx, ly, radius, 0, pi * 2.0);
          ctx.stroke();
        }
        ctx.globalCompositeOperation = 'destination-out';
        ctx.fillStyle = '#000000'.toJS;
        ctx.beginPath();
        ctx.arc(lx, ly, radius, 0, pi * 2.0);
        ctx.fill();
        ctx.restore();
      }
      // Remove sprite if fewer than 16 solid pixels remain.
      int remaining = 0;
      for (int i = 0; i < mask.length; i++) {
        if (mask[i] != 0) {
          remaining++;
          if (remaining >= 16) {
            break;
          }
        }
      }
      if (remaining < 16) {
        remove = true;
      }
    }
    return carvedAny;
  }

  @override
  ExtraSpriteData addExtraNetworkData() {
    final ExtraSpriteData data = ExtraSpriteData()
      ..extraInt.add(extraNetworkVariant)
      ..extraInt.add(_destructionVersion);
    if (isDestructible && lastSentKeyFrame && _carvedOps.isNotEmpty) {
      data.extraFloat.addAll(_carvedOps);
    }
    return data;
  }

  @override
  void parseExtraNetworkData(ExtraSpriteData data) {
    if (data.extraInt.isNotEmpty) {
      applyExtraNetworkVariant(data.extraInt[0]);
    }
    if (!isDestructible || data.extraInt.length < 2) {
      return;
    }
    final int remoteVersion = data.extraInt[1];
    if (data.extraFloat.isNotEmpty && remoteVersion > _destructionVersion) {
      final int totalOps = data.extraFloat.length ~/ 3;
      for (int i = _appliedCarvedOpsCount; i < totalOps; i++) {
        final int base = i * 3;
        final double lx = data.extraFloat[base];
        final double ly = data.extraFloat[base + 1];
        final double r = data.extraFloat[base + 2];
        _applyLocalCarve(lx, ly, r, drawScorch: true);
        _carvedOps.addAll([lx, ly, r]);
      }
      _appliedCarvedOpsCount = totalOps;
      _destructionVersion = remoteVersion;
    }
  }

  List<Uint8List> _bakeMasks() {
    try {
      final List<Uint8List> masks = [];
      final int count = max(1, maskFrameCount);
      final double cycleSec = (2.0 * pi) / max(0.001, maskCycleFreq);
      for (int i = 0; i < count; i++) {
        final HTMLCanvasElement canvas =
            document.createElement('canvas') as HTMLCanvasElement;
        canvas.width = maskWidth;
        canvas.height = maskHeight;
        final CanvasRenderingContext2D ctx = canvas.context2D;
        final double frameTime = (i / count) * cycleSec;
        drawMaskFrame(ctx, frameTime);
        final Uint8ClampedList rgba =
            ctx.getImageData(0, 0, maskWidth, maskHeight).data.toDart;
        final Uint8List alphaMask = Uint8List(maskWidth * maskHeight);
        for (int p = 0, a = 3; p < alphaMask.length; p++, a += 4) {
          alphaMask[p] = rgba[a] > _ALPHA_THRESHOLD ? 1 : 0;
        }
        masks.add(alphaMask);
      }
      return masks;
    } catch (_) {
      final Uint8List fallback = buildFallbackMask();
      return List<Uint8List>.filled(max(1, maskFrameCount), fallback,
          growable: false);
    }
  }

  @override
  bool isSolidAtWorld(int wx, int wy) {
    int lx;
    int ly;
    if (useRotationForMask && angle != 0.0) {
      final double dx = wx - (position.x + maskOriginX);
      final double dy = wy - (position.y + maskOriginY);
      final double c = cos(-angle);
      final double s = sin(-angle);
      lx = (dx * c - dy * s + maskOriginX).floor();
      ly = (dx * s + dy * c + maskOriginY).floor();
    } else {
      lx = wx - position.x.floor();
      ly = wy - position.y.floor();
      if (isFacingLeft) {
        lx = maskWidth - 1 - lx;
      }
    }
    if (lx < 0 || lx >= maskWidth || ly < 0 || ly >= maskHeight) {
      return false;
    }
    return _activeMask[ly * maskWidth + lx] != 0;
  }

  @override
  bool overlapsSpritePerPixel(MovingSprite other) {
    final int x1 = max(position.x.floor(), other.position.x.floor());
    final int y1 = max(position.y.floor(), other.position.y.floor());
    final int x2 = min(
      (position.x + size.x).ceil(),
      (other.position.x + other.size.x).ceil(),
    );
    final int y2 = min(
      (position.y + size.y).ceil(),
      (other.position.y + other.size.y).ceil(),
    );
    if (x1 >= x2 || y1 >= y2) {
      return false;
    }
    final int step = (other.size.x <= 16 && other.size.y <= 16) ? 1 : 2;
    for (int y = y1; y < y2; y += step) {
      for (int x = x1; x < x2; x += step) {
        if (isSolidAtWorld(x, y)) {
          return true;
        }
      }
    }
    return isSolidAtWorld(x2 - 1, y1) ||
        isSolidAtWorld(x1, y2 - 1) ||
        isSolidAtWorld(x2 - 1, y2 - 1);
  }

  @override
  int collisionDirectionFor(MovingSprite other) {
    final int xStart = other.position.x.toInt();
    final int xWidth = max(1, other.size.x.toInt());
    final int yStart = other.position.y.toInt();
    final int yHeight = max(1, other.size.y.toInt());

    int collisionAngles = 0;
    for (int x = 0; x < xWidth; x++) {
      if (isSolidAtWorld(xStart + x, yStart)) {
        collisionAngles |= MovingSprite.DIR_ABOVE;
      }
      if (isSolidAtWorld(xStart + x, yStart + yHeight - 1)) {
        collisionAngles |= MovingSprite.DIR_BELOW;
      }
    }
    for (int y = 0; y < yHeight; y++) {
      if (isSolidAtWorld(xStart, yStart + y)) {
        collisionAngles |= MovingSprite.DIR_LEFT;
      }
      if (isSolidAtWorld(xStart + xWidth - 1, yStart + y)) {
        collisionAngles |= MovingSprite.DIR_RIGHT;
      }
    }
    if (collisionAngles == 0 && overlapsSpritePerPixel(other)) {
      if (other.velocity.y.abs() >= other.velocity.x.abs()) {
        collisionAngles |= other.velocity.y >= 0
            ? MovingSprite.DIR_BELOW
            : MovingSprite.DIR_ABOVE;
      } else {
        collisionAngles |= other.velocity.x >= 0
            ? MovingSprite.DIR_RIGHT
            : MovingSprite.DIR_LEFT;
      }
    }
    return collisionAngles;
  }

  /// Standard horizontal patrol + gentle vertical bobbing motion for
  /// commander-owned moving platforms/creatures.
  void stepPatrolMotion(
    double duration,
    int frames, {
    required double speed,
    required double bobAmplitude,
    required double bobFreq,
    double marginX = 24.0,
    double minY = 24.0,
    double maxYRatio = 0.55,
    bool updateAngleFromDir = true,
  }) {
    animTime += duration;
    if (!remoteControlled()) {
      final int worldWidth = world.byteWorld.width;
      final int worldHeight = world.byteWorld.height;
      final double maxX = worldWidth > maskWidth + marginX * 2
          ? (worldWidth - maskWidth - marginX)
          : marginX;
      if (position.x <= marginX) {
        swimDir = 1.0;
      } else if (position.x >= maxX) {
        swimDir = -1.0;
      }
      velocity.x = swimDir * speed;
      velocity.y = cos(animTime * bobFreq) * bobAmplitude;
      if (updateAngleFromDir) {
        angle = swimDir < 0 ? pi : 0.0;
      }

      super.frame(duration, frames, null);

      final double maxY = worldHeight > maskHeight + 80
          ? (worldHeight * maxYRatio - maskHeight)
              .clamp(minY + 10.0, worldHeight - maskHeight - 40.0)
          : minY + 10.0;
      if (position.y < minY) {
        position.y = minY;
      } else if (position.y > maxY) {
        position.y = maxY;
      }
    } else {
      super.frame(duration, frames, null);
    }
  }

  @override
  collide(MovingSprite? other, ByteWorld? world, int? direction) {
    // Interactions are resolved on the colliding sprite side via PixelCollidable.
  }
}
