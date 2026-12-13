import 'dart:convert';
import 'dart:js_interop';
import 'dart:math';
import 'dart:typed_data';
import 'package:dart2d/phys/vec2.dart';
import 'package:dart2d/bindings/annotations.dart';
import 'package:dart2d/worlds/world_themes.dart';
import 'package:injectable/injectable.dart';
import 'package:logging/logging.dart';
import 'package:web/web.dart' hide Int32List, Uint32List;
import 'package:dart2d/net/state_updates.pb.dart';

/**
 * Represents the destructable world.
 */
@Singleton(scope: 'world')
class ByteWorld {
  static const int SEED_LOG_MAX_OPS = 300;
  static const String SEED_LOG_PREFIX = 'seedlog:';

  /// Minimum number of 4-connected solid non-bedrock pixels required for a
  /// destructible terrain island to remain standing after [clearAt] carves
  /// terrain. Any disconnected sliver smaller than this threshold is crumbled
  /// immediately in-place (without re-entering [clearAt]) so tiny floating
  /// crumbs cannot snag players or block projectiles.
  static const int MIN_ISLAND_PIXELS = 10;

  final Logger log = new Logger('ByteWorld');
  int _worldModificationCount = 0;
  bool _loadedFromPngSnapshot = false;
  final List<Map<String, Object>> _seedModificationLog = <Map<String, Object>>[];

  int get worldModificationCount => _worldModificationCount;
  bool get hasExceededSeedLogCap =>
      _loadedFromPngSnapshot || _worldModificationCount > SEED_LOG_MAX_OPS;

  void _recordModification(Map<String, Object> op) {
    _worldModificationCount++;
    if (!_loadedFromPngSnapshot && _worldModificationCount <= SEED_LOG_MAX_OPS) {
      _seedModificationLog.add(op);
    } else if (_seedModificationLog.isNotEmpty) {
      _seedModificationLog.clear();
    }
  }

  /// Returns a compact `seedlog:...` payload for [mapName] when [mapName] is
  /// procedurally generated and total modifications are within [SEED_LOG_MAX_OPS],
  /// or `null` when full PNG transfer should be used.
  String? exportSeedLogPayload(String mapName) {
    if (hasExceededSeedLogCap || parseGeneratedMapName(mapName) == null) {
      return null;
    }
    return '$SEED_LOG_PREFIX${jsonEncode(<String, Object>{
      'mapName': mapName,
      'ops': _seedModificationLog,
    })}';
  }

  /// Replays a list of compact modification ops onto this [ByteWorld].
  void replaySeedLogOps(List<dynamic> ops) {
    for (final dynamic raw in ops) {
      if (raw is! Map) continue;
      final String? type = raw['t'] as String?;
      if (type == 'f') {
        final double x = (raw['x'] as num).toDouble();
        final double y = (raw['y'] as num).toDouble();
        final double w = (raw['w'] as num).toDouble();
        final double h = (raw['h'] as num).toDouble();
        final String color = raw['c'] as String;
        fillRectAt(Vec2(x, y), Vec2(w, h), color);
      } else if (type == 'c') {
        final double x = (raw['x'] as num).toDouble();
        final double y = (raw['y'] as num).toDouble();
        final double r = (raw['r'] as num).toDouble();
        final bool scorch = (raw['s'] as bool?) ?? true;
        clearAt(Vec2(x, y), r, drawScorch: scorch);
      }
    }
  }
  // Needs to create canvas.
  late CanvasFactory _canvasFactory;
  // Needs to create imageData.
  late ImageDataFactory _imageDataFactory;
  // Needs to create images.
  late ImageFactory _imageFactory;
  late int _width;
  late int _height;
  late Point<int> viewSize;
  // The main canvas object.
  late HTMLCanvasElement? canvas;
  // The part of the world the player can't destroy... if any.
  late HTMLImageElement _bedrockImage;
  // Temporary canvas storage.
  late HTMLCanvasElement _bedrocksCanvas;
  // x line for current bedrock computation.
  int _bedrockLine = -1;
  // CPU-side mirror of terrain solidness (1 = solid, 0 = empty) and bedrock mask.
  // Keeping these in Dart memory avoids `ctx.getImageData()` calls during
  // per-frame collision checks (`isCanvasCollide`), which would otherwise force
  // synchronous GPU->CPU pipeline flushes on every projectile/player check.
  late Uint8List _collisionBuffer;
  late Uint8List _bedrockMask;
  // Pre-allocated buffers for bounded rim flood-fill in [_pruneSmallIslands].
  final Int32List _islandQueue = Int32List(MIN_ISLAND_PIXELS);
  Uint32List? _islandStamp;
  int _islandStampId = 0;
  // CPU-side RGBA mirror of the terrain canvas populated once at map load
  // (`setWorldImage`) and updated on `fillRectAt`. Used by `clearAt` to sample
  // debris colors without calling `ctx.getImageData()` on the hot impact path
  // (interleaving canvas draws/clears with `getImageData` stalls mobile GPUs,
  // e.g. 8x ChickenProjectile impacts or rapid SnailProjectile carving).
  Uint8ClampedList? _terrainRgba;

  ByteWorld(
      ImageFactory imageFactory,
      @Named(WORLD_WIDTH) int width, @Named(WORLD_HEIGHT) int height,
      ImageDataFactory imageDataFactory,
      CanvasFactory canvasFactory) {
    this.viewSize = new Point(width, height);
    this._canvasFactory = canvasFactory;
    this._imageDataFactory = imageDataFactory;
    this._imageFactory = imageFactory;
  }

  /**
   * Initialize the world image. If [bedrockCanvas] is supplied (e.g. from the
   * procedural world generator), uses it directly as the indestructible bedrock
   * layer instead of scanning for legacy RGB sentinel pixels.
   */
  void setWorldImage(HTMLImageElement image,
      {HTMLCanvasElement? bedrockCanvas, bool fromPngSnapshot = false}) {
    _worldModificationCount = 0;
    _loadedFromPngSnapshot = fromPngSnapshot;
    _seedModificationLog.clear();
    canvas = _canvasFactory.createCanvas(image.width, image.height);
    _width = canvas!.width;
    _height = canvas!.height;
    canvas!.context2D.drawImage(image, 0, 0, _width, _height);
    _bedrocksCanvas = _canvasFactory.createCanvas(_width, _height);
    _bedrockLine = 0;
    _collisionBuffer = new Uint8List(_width * _height);
    _bedrockMask = new Uint8List(_width * _height);
    // One-time GPU->CPU readback at map load so gameplay collision checks and
    // explosion debris sampling never need to flush the GPU pipeline later.
    Uint8ClampedList data = canvas!.context2D.getImageData(0, 0, _width, _height).data.toDart;
    _terrainRgba = data;
    for (int i = 0; i < _width * _height; i++) {
      _collisionBuffer[i] = data[i * 4 + 3] > 0 ? 1 : 0;
    }
    if (bedrockCanvas != null && _width > 0 && _height > 0) {
      _bedrocksCanvas.context2D.drawImage(bedrockCanvas, 0, 0, _width, _height);
      final Uint8ClampedList bData =
          _bedrocksCanvas.context2D.getImageData(0, 0, _width, _height).data.toDart;
      for (int i = 0; i < _width * _height; i++) {
        if (bData[i * 4 + 3] > 0) {
          _bedrockMask[i] = 1;
          _collisionBuffer[i] = 1;
          if (data[i * 4 + 3] == 0) {
            final int rgba = i * 4;
            data[rgba] = bData[rgba];
            data[rgba + 1] = bData[rgba + 1];
            data[rgba + 2] = bData[rgba + 2];
            data[rgba + 3] = bData[rgba + 3];
          }
        }
      }
      _bedrockLine = _width + 1;
      _finalizeBedrock();
    }
  }

  bool isSolid(int x, int y) {
    if (x < 0 || x >= _width || y < 0 || y >= _height) return false;
    return _collisionBuffer[y * _width + x] > 0;
  }
  bool worldImageSet() {
    return _bedrockLine >= 0;
  }
  void reset() {
    _bedrockLine = -1;
    _worldModificationCount = 0;
    _loadedFromPngSnapshot = false;
    _seedModificationLog.clear();
  }
  bool bedrockComputed() {
    return (_bedrockLine > _width);
  }

  bool byteWorldReady() {
    return worldImageSet() && bedrockComputed();
  }
  /**
   * calculate a single bedrock segment, or finish bedrock computation.
   */
  void bedrockStep() {
    assert(!bedrockComputed());
    int startX = min(_bedrockLine, _width);
    int computeWidth = min(startX + 1, _width) - startX;
    if (computeWidth > 0) {
      _computeBedrockSegment(startX, computeWidth, _bedrocksCanvas);
    }
    _bedrockLine++;
    if (_bedrockLine > _width) {
      _finalizeBedrock();
    }
  }

  /**
   * create the final bedrock image.
   */
  void _finalizeBedrock() {
    _bedrockImage = _imageFactory.createWithSize(_width, _height);
    _bedrockImage.src = _bedrocksCanvas.toDataUrl("png");
  }

  double percentComplete() => _bedrockLine / _width;


  /**
   * Some colors in the level image can't be destroyed, we find them and put them
   * in it's own image.
   */
  void _computeBedrockSegment(int startX, int computeWidth,
      HTMLCanvasElement bedrockCanvas) {
    Uint8ClampedList data = canvas!.context2D.getImageData(startX, 0, computeWidth, _height).data.toDart;
    ImageData newData = _imageDataFactory.createWithSize(computeWidth, _height);
    Uint8ClampedList newDataArr = newData.data.toDart;
    for (int i = 0; i < (data.length ~/ 4); i++) {
      int p = i * 4;
      // Brownish color.
      // #3b2e01
      if (data[p] == 59 && data[p + 1] == 46 && data[p + 2] == 1) {
        newDataArr[p] = data[p];
        newDataArr[p + 1] = data[p + 1];
        newDataArr[p + 2] = data[p + 2];
        newDataArr[p + 3] = data[p + 3];
      }
      if (data[p] == 255 && data[p + 1] == 145 && data[p + 2] == 34) {
        newDataArr[p] = data[p];
        newDataArr[p + 1] = data[p + 1];
        newDataArr[p + 2] = data[p + 2];
        newDataArr[p + 3] = data[p + 3];
      }
      if (data[p] == 231 && data[p + 1] == 3 && data[p + 2] == 30) {
        newDataArr[p] = data[p];
        newDataArr[p + 1] = data[p + 1];
        newDataArr[p + 2] = data[p + 2];
        newDataArr[p + 3] = data[p + 3];
      }
      if (data[p] == 254 && data[p + 1] == 201 && data[p + 2] == 89) {
        newDataArr[p] = data[p];
        newDataArr[p + 1] = data[p + 1];
        newDataArr[p + 2] = data[p + 2];
        newDataArr[p + 3] = data[p + 3];
      }
      if (data[p] == 254 && data[p + 1] == 201 && data[p + 2] == 89) {
        newDataArr[p] = data[p];
        newDataArr[p + 1] = data[p + 1];
        newDataArr[p + 2] = data[p + 2];
        newDataArr[p + 3] = data[p + 3];
      }
      if (data[p] == 171 && data[p + 1] == 206 && data[p + 2] == 150) {
        newDataArr[p] = data[p];
        newDataArr[p + 1] = data[p + 1];
        newDataArr[p + 2] = data[p + 2];
        newDataArr[p + 3] = data[p + 3];
      }
      if (newDataArr[p + 3] > 0) {
        final int lx = i % computeWidth;
        final int ly = i ~/ computeWidth;
        _bedrockMask[ly * _width + (startX + lx)] = 1;
      }
    }
    bedrockCanvas.context2D.putImageData(newData, startX, 0);
  }

  Uint8ClampedList getImageData(Vec2 pos, Vec2 size) {
    return canvas!.context2D.getImageData(pos.x.toInt(), pos.y.toInt(), size.x.toInt(), size.y.toInt()).data.toDart;
  }

  Uint8ClampedList getImageDataFor(int x, int y, int w, int h) {
    return canvas!.context2D.getImageData(x, y, w, h).data.toDart;
  }

  bool get hasCpuTerrainRgba =>
      _terrainRgba != null && _terrainRgba!.length >= _width * _height * 4;

  /// Checks whether the terrain pixel at ([wx], [wy]) is solid and matches
  /// ([targetR], [targetG], [targetB]) within [tolerance] using the CPU-side
  /// [_terrainRgba] + [_collisionBuffer] (zero GPU->CPU `getImageData` flushes).
  bool matchesCpuTerrainRgb(
    int wx,
    int wy,
    int targetR,
    int targetG,
    int targetB,
    int tolerance, {
    int minAlpha = 200,
  }) {
    if (wx < 0 || wy < 0 || wx >= _width || wy >= _height) return false;
    final Uint8ClampedList? rgba = _terrainRgba;
    if (rgba == null) return false;
    final int idx = wy * _width + wx;
    if (_collisionBuffer[idx] == 0) return false;
    final int p = idx * 4;
    return rgba[p + 3] > minAlpha &&
        (rgba[p] - targetR).abs() <= tolerance &&
        (rgba[p + 1] - targetG).abs() <= tolerance &&
        (rgba[p + 2] - targetB).abs() <= tolerance;
  }

  /// Checks whether the terrain pixel at ([wx], [wy]) is solid and near-white
  /// using the CPU-side [_terrainRgba] + [_collisionBuffer].
  bool isCpuTerrainWhite(int wx, int wy,
      {int minChannel = 250, int minAlpha = 200}) {
    if (wx < 0 || wy < 0 || wx >= _width || wy >= _height) return false;
    final Uint8ClampedList? rgba = _terrainRgba;
    if (rgba == null) return false;
    final int idx = wy * _width + wx;
    if (_collisionBuffer[idx] == 0) return false;
    final int p = idx * 4;
    return rgba[p + 3] > minAlpha &&
        rgba[p] >= minChannel &&
        rgba[p + 1] >= minChannel &&
        rgba[p + 2] >= minChannel;
  }

  void drawAt(CanvasRenderingContext2D canvas, x, y) {
    canvas.drawImage(
       this.canvas!,
       x, y, // Source
       viewSize.x, viewSize.y, // width.
       0, 0, viewSize.x , viewSize.y);
  }
  
  void drawAsMiniMap(var canvas, x, y, [double wScale= 0.1, double hScale = 0.1]) {
    canvas.drawImage(
       this.canvas,
       0, 0, // Source
       _width, _height, // width.
       x, y, _width * wScale, _height * hScale);
  }

  /**
   * Check if any pixel inside area is solid using the in-memory [_collisionBuffer]
   * (zero GPU->CPU `getImageData` readbacks).
   */
  bool isCanvasCollide(int x, int y, [int width = 1, int height = 1]) {
    if (_width <= 0 || _height <= 0) return false;
    final int xStart = max(0, x);
    final int yStart = max(0, y);
    final int xEnd = min(_width, x + width);
    final int yEnd = min(_height, y + height);
    for (int cy = yStart; cy < yEnd; cy++) {
      final int row = cy * _width;
      for (int cx = xStart; cx < xEnd; cx++) {
        if (_collisionBuffer[row + cx] > 0) {
          return true;
        }
      }
    }
    return false;
  }
  
  clearAtRect(int x, int y, int width, int height) {
    canvas!.context2D.clearRect(x, y, width, height);
    final int xStart = max(0, x);
    final int yStart = max(0, y);
    final int xEnd = min(_width, x + width);
    final int yEnd = min(_height, y + height);
    for (int cy = yStart; cy < yEnd; cy++) {
      final int row = cy * _width;
      for (int cx = xStart; cx < xEnd; cx++) {
        if (_bedrockMask[row + cx] == 0) {
          _collisionBuffer[row + cx] = 0;
        }
      }
    }
  }
  
  String asDataUrl() {
    return canvas!.toDataUrl("image/png");
  }

  drawFromNetworkUpdate(ByteWorldDraw data) {
    Vec2 pos = Vec2.fromProto(data.position);
    Vec2 size = Vec2.fromProto(data.size);
    String colorString = data.color;
    fillRectAt(pos, size, colorString);
  }

  fillRectAt(Vec2 pos, Vec2 size, String colorString) {
    _recordModification(<String, Object>{
      't': 'f',
      'x': pos.x,
      'y': pos.y,
      'w': size.x,
      'h': size.y,
      'c': colorString,
    });
    final CanvasRenderingContext2D ctx = canvas!.context2D;
    ctx.save();
    ctx.fillStyle = colorString.toJS;
    ctx.fillRect(pos.x, pos.y, size.x, size.y);

    // For BrickBuilder bricks (`#aa3311`, 54x18), enrich the interior center with
    // realistic kiln-baked terracotta shading, inner bevels, and subtle mineral
    // grain while leaving the outer 2px `#aa3311` perimeter completely untouched
    // for pixel-exact brick alignment & pattern matching.
    if (colorString.toLowerCase() == "#aa3311" &&
        size.x >= 20.0 &&
        size.y >= 10.0) {
      _drawRealisticBrickCenter(ctx, pos.x, pos.y, size.x, size.y);
    }
    ctx.restore();
    
    // Update CPU-side collision & RGBA mirrors (no GPU readback needed).
    final List<int> rgb = _parseHexRgb(colorString);
    int x1 = max(0, pos.x.toInt());
    int y1 = max(0, pos.y.toInt());
    int x2 = min(_width, (pos.x + size.x).toInt());
    int y2 = min(_height, (pos.y + size.y).toInt());
    final Uint8ClampedList? rgbaBuf = _terrainRgba;
    final bool hasRgba =
        rgbaBuf != null && rgbaBuf.length >= _width * _height * 4;
    for (int y = y1; y < y2; y++) {
      final int rowOffset = y * _width;
      for (int x = x1; x < x2; x++) {
        final int idx = rowOffset + x;
        _collisionBuffer[idx] = 1;
        if (hasRgba) {
          final int rgbaIdx = idx * 4;
          rgbaBuf[rgbaIdx] = rgb[0];
          rgbaBuf[rgbaIdx + 1] = rgb[1];
          rgbaBuf[rgbaIdx + 2] = rgb[2];
          rgbaBuf[rgbaIdx + 3] = 255;
        }
      }
    }
  }

  List<int> _parseHexRgb(String colorString) {
    final String s = colorString.trim();
    if (s.startsWith('#')) {
      final String hex = s.substring(1);
      if (hex.length == 6) {
        final int? r = int.tryParse(hex.substring(0, 2), radix: 16);
        final int? g = int.tryParse(hex.substring(2, 4), radix: 16);
        final int? b = int.tryParse(hex.substring(4, 6), radix: 16);
        if (r != null && g != null && b != null) {
          return <int>[r, g, b];
        }
      } else if (hex.length == 3) {
        final int? r = int.tryParse(hex[0] * 2, radix: 16);
        final int? g = int.tryParse(hex[1] * 2, radix: 16);
        final int? b = int.tryParse(hex[2] * 2, radix: 16);
        if (r != null && g != null && b != null) {
          return <int>[r, g, b];
        }
      }
    }
    return const <int>[170, 51, 17];
  }

  /// Renders realistic baked-clay depth, subtle kiln-fired shade variation,
  /// inner chamfer highlights/shadows, and fine mineral grain strictly inside
  /// a 2px margin of a brick so the outer `#aa3311` edges remain exact.
  void _drawRealisticBrickCenter(CanvasRenderingContext2D ctx, double x, double y,
      double w, double h) {
    const double edgeMargin = 2.0;
    final double ix = x + edgeMargin;
    final double iy = y + edgeMargin;
    final double iw = w - edgeMargin * 2.0;
    final double ih = h - edgeMargin * 2.0;
    if (iw <= 4.0 || ih <= 4.0) return;

    // Deterministic seed from brick coordinates so commander & remote clients
    // draw identical clay grain while adjacent bricks look naturally varied.
    final int seed = ((x.round() * 73856093) ^ (y.round() * 19349663)) & 0x7FFFFFFF;
    final Random rng = Random(seed);
    final int shadeJitter = rng.nextInt(15) - 7;

    ctx.save();
    ctx.beginPath();
    ctx.rect(ix, iy, iw, ih);
    ctx.clip();

    // 1. Soft radial terracotta glow toward the brick center fading back to #aa3311.
    final double cx = ix + iw * (0.46 + (rng.nextDouble() - 0.5) * 0.14);
    final double cy = iy + ih * 0.42;
    final CanvasGradient clayGrad =
        ctx.createRadialGradient(cx, cy, 1.5, cx, cy, max(iw, ih) * 0.62);
    final int hiR = (204 + shadeJitter).clamp(180, 224);
    final int hiG = (78 + (shadeJitter ~/ 2)).clamp(60, 96);
    final int hiB = (36 + (shadeJitter ~/ 3)).clamp(24, 50);
    final int midR = (176 + shadeJitter).clamp(156, 194);
    final int midG = (56 + (shadeJitter ~/ 2)).clamp(44, 72);
    final int midB = (21 + (shadeJitter ~/ 3)).clamp(14, 32);
    clayGrad.addColorStop(0.0, "rgb($hiR, $hiG, $hiB)");
    clayGrad.addColorStop(0.62, "rgb($midR, $midG, $midB)");
    clayGrad.addColorStop(1.0, "#992a0c");
    ctx.fillStyle = clayGrad;
    ctx.fillRect(ix, iy, iw, ih);

    // 2. Subtle top-left sunlit clay bevel and bottom-right recessed bevel.
    ctx.fillStyle = "rgba(255, 206, 162, 0.28)".toJS;
    ctx.fillRect(ix + 1.0, iy, iw - 2.0, 2.0);
    ctx.fillRect(ix, iy, 1.5, ih - 2.0);

    ctx.fillStyle = "rgba(56, 12, 2, 0.36)".toJS;
    ctx.fillRect(ix + 1.0, iy + ih - 2.0, iw - 1.0, 2.0);
    ctx.fillRect(ix + iw - 1.5, iy + 1.0, 1.5, ih - 1.0);

    // 3. Subtle horizontal pressed-clay striations across the face.
    for (int s = 0; s < 3; s++) {
      final double sy = iy + 2.5 + rng.nextDouble() * (ih - 5.0);
      final double sx = ix + 2.0 + rng.nextDouble() * (iw * 0.35);
      final double sw = 8.0 + rng.nextDouble() * (iw * 0.45);
      ctx.fillStyle = (s.isEven
              ? "rgba(82, 18, 4, 0.20)"
              : "rgba(245, 162, 112, 0.16)")
          .toJS;
      ctx.fillRect(sx, sy, sw, 1.0);
    }

    // 4. Fine kiln-fired clay pores & sand/mineral flecks concentrated toward center.
    for (int i = 0; i < 18; i++) {
      final double fx = ix + 2.0 + rng.nextDouble() * (iw - 4.0);
      final double fy = iy + 1.5 + rng.nextDouble() * (ih - 3.0);
      final double fr = (i % 4 == 0) ? 1.4 : 0.9;
      ctx.fillStyle = (i % 3 == 0
              ? "rgba(62, 14, 3, 0.42)"
              : (i % 3 == 1
                  ? "rgba(255, 198, 152, 0.28)"
                  : "rgba(128, 30, 8, 0.34)"))
          .toJS;
      ctx.fillRect(fx, fy, fr, fr);
    }

    // 5. Occasional tiny hairline clay micro-crack near the middle.
    if (rng.nextInt(3) == 0) {
      final double kx = ix + iw * (0.28 + rng.nextDouble() * 0.44);
      final double ky = iy + 3.0 + rng.nextDouble() * max(1.0, ih - 8.0);
      ctx.strokeStyle = "rgba(64, 14, 4, 0.36)".toJS;
      ctx.lineWidth = 0.9;
      ctx.beginPath();
      ctx.moveTo(kx, ky);
      ctx.lineTo(kx + (rng.nextDouble() - 0.5) * 6.0, ky + 3.5);
      ctx.stroke();
    }

    ctx.restore();
  }

  void _traceCraterPolygon(CanvasRenderingContext2D ctx, double cx, double cy,
      List<double> radii, double scale) {
    ctx.beginPath();
    int count = radii.length;
    for (int i = 0; i < count; i++) {
      double theta = (2.0 * pi * i) / count;
      double r = radii[i] * scale;
      double px = cx + cos(theta) * r;
      double py = cy + sin(theta) * r;
      if (i == 0) {
        ctx.moveTo(px, py);
      } else {
        ctx.lineTo(px, py);
      }
    }
    ctx.closePath();
  }

  /**
   * Destroy part of the world. From an explosion perhaps?
   * Carves a deterministic jagged crater with a charred scorch rim (via
   * `source-atop` so only solid terrain is tinted) and returns up to
   * [maxColorSamples] sampled RGB colors from the destroyed terrain pixels
   * for spawning debris chunks (pass 0 to skip color sampling when FPS-limited).
   */
  clearAt(Vec2 pos, double radius,
      {int maxColorSamples = 18, bool drawScorch = true}) {
    if (radius <= 0) {
      return <String>[];
    }
    bool useJaggedCrater = radius >= 6.0;
    double maxCraterR = useJaggedCrater ? radius * 1.14 : radius;
    double scorchPad =
        (useJaggedCrater && drawScorch) ? (radius * 0.24).clamp(4.0, 12.0) : 0.0;
    double samplePad = maxCraterR + 2.0;

    int x1 = max(0, (pos.x - samplePad).floor());
    int y1 = max(0, (pos.y - samplePad).floor());
    int x2 = min(_width, (pos.x + samplePad).ceil());
    int y2 = min(_height, (pos.y + samplePad).ceil());
    if (x2 <= x1 || y2 <= y1) {
      return <String>[];
    }
    _recordModification(<String, Object>{
      't': 'c',
      'x': pos.x,
      'y': pos.y,
      'r': radius,
      's': drawScorch,
    });

    int boxW = x2 - x1;
    int boxH = y2 - y1;
    CanvasRenderingContext2D ctx = canvas!.context2D;

    // Deterministic seed from impact coordinates & radius so every peer carves
    // the exact same crater shape and scorch marks with zero extra network data.
    int seed = ((pos.x.round() * 73856093) ^
            (pos.y.round() * 19349663) ^
            (radius.round() * 83492791)) &
        0x7fffffff;
    Random rng = Random(seed);

    // 1. Sample terrain pixel colors inside the blast purely from CPU memory
    // (`_terrainRgba` + `_collisionBuffer`).
    //
    // IMPORTANT PERFORMANCE NOTE:
    // Never call `ctx.getImageData(...)` here! Because steps 2-4 below write to
    // the same GPU-backed 2D canvas, calling `getImageData` before/between
    // blasts forces a synchronous GPU->CPU pipeline flush + readback on every
    // impact. On mobile GPUs (Android Chromium), multi-projectile bursts like
    // Chicken shooter (8 projectiles) or Snail drilling cause severe stutters.
    List<String> sampledColors = <String>[];
    bool hadSolidTerrain = false;
    final Uint8ClampedList? rgbaBuf = _terrainRgba;
    final bool hasCpuRgba =
        rgbaBuf != null && rgbaBuf.length >= _width * _height * 4;
    if (radius >= 5.0 && maxColorSamples > 0 && hasCpuRgba) {
      int targetSamples =
          min(maxColorSamples, (6 + (radius / 5.0).round()).clamp(6, 18));
      int attempts = targetSamples * 6;
      for (int i = 0; i < attempts && sampledColors.length < targetSamples; i++) {
        double a = rng.nextDouble() * 2.0 * pi;
        double d = sqrt(rng.nextDouble()) * radius * 0.92;
        int wx = (pos.x + cos(a) * d).round();
        int wy = (pos.y + sin(a) * d).round();
        if (wx < x1 || wy < y1 || wx >= x2 || wy >= y2) continue;
        int pixelIdx = wy * _width + wx;
        if (_collisionBuffer[pixelIdx] == 0) continue;
        int idx = pixelIdx * 4;
        if (rgbaBuf[idx + 3] > 140) {
          hadSolidTerrain = true;
          int r = rgbaBuf[idx];
          int g = rgbaBuf[idx + 1];
          int b = rgbaBuf[idx + 2];
          // Prefer non-charred colors when available so repeated blasts still
          // show recognizable dirt/rock/brick hues.
          if (r + g + b > 55 || sampledColors.isEmpty && i > attempts ~/ 2) {
            sampledColors.add("rgb($r, $g, $b)");
          }
        }
      }
      if (!hadSolidTerrain) {
        // Fallback quick grid scan so thin ledges still register as solid terrain.
        int step = max(1, (radius / 4).round());
        for (int wy = y1; wy < y2 && !hadSolidTerrain; wy += step) {
          final int rowOffset = wy * _width;
          for (int wx = x1; wx < x2; wx += step) {
            int pixelIdx = rowOffset + wx;
            if (_collisionBuffer[pixelIdx] == 0) continue;
            int idx = pixelIdx * 4;
            if (rgbaBuf[idx + 3] > 140) {
              hadSolidTerrain = true;
              sampledColors.add(
                  "rgb(${rgbaBuf[idx]}, ${rgbaBuf[idx + 1]}, ${rgbaBuf[idx + 2]})");
              break;
            }
          }
        }
      }
    }

    // Build deterministic organic rocky crater radii.
    List<double>? craterRadii;
    if (useJaggedCrater) {
      int segments = (18 + (radius * 0.45).round()).clamp(18, 44);
      double p1 = rng.nextDouble() * 2.0 * pi;
      double p2 = rng.nextDouble() * 2.0 * pi;
      double p3 = rng.nextDouble() * 2.0 * pi;
      craterRadii = List<double>.generate(segments, (int i) {
        double theta = (2.0 * pi * i) / segments;
        double wave = 0.065 * sin(3.0 * theta + p1) +
            0.045 * sin(7.0 * theta + p2) +
            0.030 * sin(13.0 * theta + p3) +
            (rng.nextDouble() - 0.5) * 0.07;
        return radius * (0.96 + wave).clamp(0.84, 1.12);
      });
    }

    // 2. Paint charred soot halo & scorched inner rim onto existing terrain only.
    // (`source-atop` is a no-op on transparent sky pixels, so it stays safe even
    // when color sampling was skipped at low FPS.)
    if (drawScorch &&
        useJaggedCrater &&
        (hadSolidTerrain || maxColorSamples <= 0) &&
        craterRadii != null) {
      ctx.save();
      ctx.globalCompositeOperation = "source-atop";

      double outerScorchR = radius + scorchPad;
      CanvasGradient sootGrad = ctx.createRadialGradient(
          pos.x, pos.y, radius * 0.78, pos.x, pos.y, outerScorchR);
      sootGrad.addColorStop(0.0, "rgba(18, 12, 8, 0.62)");
      sootGrad.addColorStop(0.55, "rgba(28, 19, 13, 0.36)");
      sootGrad.addColorStop(1.0, "rgba(32, 22, 16, 0)");
      ctx.fillStyle = sootGrad;
      ctx.beginPath();
      ctx.arc(pos.x, pos.y, outerScorchR, 0, 2.0 * pi);
      ctx.fill();

      // Crisp dark charred rim hugging the carved rock fracture edge.
      ctx.lineJoin = "round";
      _traceCraterPolygon(ctx, pos.x, pos.y, craterRadii, 1.0);
      ctx.strokeStyle = "rgba(16, 11, 8, 0.72)".toJS;
      ctx.lineWidth = (radius * 0.14).clamp(3.0, 8.0);
      ctx.stroke();

      ctx.strokeStyle = "rgba(72, 54, 42, 0.42)".toJS;
      ctx.lineWidth = 2.0;
      ctx.stroke();

      ctx.restore();
    }

    // 3. Carve the jagged (or smooth tiny) crater hole.
    ctx.save();
    if (craterRadii != null) {
      _traceCraterPolygon(ctx, pos.x, pos.y, craterRadii, 1.0);
    } else {
      ctx.beginPath();
      ctx.arc(pos.x, pos.y, radius, 0, 2 * pi, false);
    }
    ctx.clip();
    ctx.clearRect(x1, y1, boxW, boxH);
    ctx.restore();

    // 4. Re-apply any destroyed or scorched bedrock inside the blast+scorch rect
    // directly from [_bedrocksCanvas] (synchronous GPU canvas-to-canvas blit).
    int bx1 = max(0, (pos.x - (radius + scorchPad + 2.0)).floor());
    int by1 = max(0, (pos.y - (radius + scorchPad + 2.0)).floor());
    int bx2 = min(_width, (pos.x + (radius + scorchPad + 2.0)).ceil());
    int by2 = min(_height, (pos.y + (radius + scorchPad + 2.0)).ceil());
    int bW = bx2 - bx1;
    int bH = by2 - by1;
    if (bW > 0 &&
        bH > 0 &&
        _bedrocksCanvas.width >= bx2 &&
        _bedrocksCanvas.height >= by2) {
      ctx.drawImage(_bedrocksCanvas, bx1, by1, bW, bH, bx1, by1, bW, bH);
    } else if (_bedrockImage.width > 0 && _bedrockImage.height > 0) {
      ctx.drawImage(_bedrockImage, 0, 0);
    }

    // 5. Update [_collisionBuffer] geometrically in pure Dart using [_bedrockMask]
    // — zero GPU->CPU `getImageData` pipeline flushes!
    if (craterRadii == null) {
      final double rSq = radius * radius;
      for (int cy = y1; cy < y2; cy++) {
        final int rowOffset = cy * _width;
        final double dy = (cy + 0.5) - pos.y;
        final double dySq = dy * dy;
        for (int cx = x1; cx < x2; cx++) {
          final int idx = rowOffset + cx;
          if (_bedrockMask[idx] > 0) {
            _collisionBuffer[idx] = 1;
            continue;
          }
          if (_collisionBuffer[idx] == 0) continue;
          final double dx = (cx + 0.5) - pos.x;
          if (dx * dx + dySq <= rSq) {
            _collisionBuffer[idx] = 0;
          }
        }
      }
    } else {
      final int segCount = craterRadii.length;
      final List<double> vx = List<double>.filled(segCount, 0.0);
      final List<double> vy = List<double>.filled(segCount, 0.0);
      double minR = double.infinity;
      double maxR = 0.0;
      for (int i = 0; i < segCount; i++) {
        final double r = craterRadii[i];
        if (r < minR) minR = r;
        if (r > maxR) maxR = r;
        final double theta = (2.0 * pi * i) / segCount;
        vx[i] = cos(theta) * r;
        vy[i] = sin(theta) * r;
      }
      // Inscribed fast-accept circle & circumscribed fast-reject circle.
      final double innerFastSq = (minR * minR) * 0.95;
      final double outerFastSq = maxR * maxR;
      final double invSectorRad = segCount / (2.0 * pi);

      for (int cy = y1; cy < y2; cy++) {
        final int rowOffset = cy * _width;
        final double dy = (cy + 0.5) - pos.y;
        final double dySq = dy * dy;
        for (int cx = x1; cx < x2; cx++) {
          final int idx = rowOffset + cx;
          if (_bedrockMask[idx] > 0) {
            _collisionBuffer[idx] = 1;
            continue;
          }
          if (_collisionBuffer[idx] == 0) continue;
          final double dx = (cx + 0.5) - pos.x;
          final double distSq = dx * dx + dySq;
          if (distSq <= innerFastSq) {
            _collisionBuffer[idx] = 0;
            continue;
          }
          if (distSq > outerFastSq) {
            continue;
          }
          double theta = atan2(dy, dx);
          if (theta < 0.0) theta += 2.0 * pi;
          final int i0 = (theta * invSectorRad).floor() % segCount;
          final int i1 = (i0 + 1) % segCount;
          final double vx0 = vx[i0];
          final double vy0 = vy[i0];
          final double cross =
              (vx[i1] - vx0) * (dy - vy0) - (vy[i1] - vy0) * (dx - vx0);
          if (cross >= 0.0) {
            _collisionBuffer[idx] = 0;
          }
        }
      }
    }

    _pruneSmallIslands(ctx, x1, y1, x2, y2);

    return sampledColors;
  }

  /// Bounded 4-connected flood-fill around `[x1, y1)..[x2, y2)` that removes
  /// any disconnected non-bedrock terrain island with fewer than
  /// [MIN_ISLAND_PIXELS] pixels. Clears [_collisionBuffer] and [ctx] directly
  /// without calling [clearAt] so it cannot trigger recursively.
  void _pruneSmallIslands(
      CanvasRenderingContext2D ctx, int x1, int y1, int x2, int y2) {
    final int total = _width * _height;
    Uint32List? stamp = _islandStamp;
    if (stamp == null || stamp.length != total) {
      stamp = Uint32List(total);
      _islandStamp = stamp;
      _islandStampId = 0;
    }
    if (_islandStampId >= 0x7fff0000) {
      stamp.fillRange(0, total, 0);
      _islandStampId = 0;
    }

    final int rx1 = max(0, x1 - 1);
    final int ry1 = max(0, y1 - 1);
    final int rx2 = min(_width, x2 + 1);
    final int ry2 = min(_height, y2 + 1);

    for (int sy = ry1; sy < ry2; sy++) {
      final int rowOffset = sy * _width;
      for (int sx = rx1; sx < rx2; sx++) {
        final int seed = rowOffset + sx;
        if (_collisionBuffer[seed] == 0 || _bedrockMask[seed] > 0) {
          continue;
        }
        // Only start BFS from rim pixels adjacent to empty space.
        final bool onRim = (sx > 0 && _collisionBuffer[seed - 1] == 0) ||
            (sx + 1 < _width && _collisionBuffer[seed + 1] == 0) ||
            (sy > 0 && _collisionBuffer[seed - _width] == 0) ||
            (sy + 1 < _height && _collisionBuffer[seed + _width] == 0);
        if (!onRim) {
          continue;
        }

        if (_islandStampId >= 0x7ffffff0) {
          stamp.fillRange(0, total, 0);
          _islandStampId = 0;
        }
        final int stampId = ++_islandStampId;
        int head = 0;
        int tail = 0;
        stamp[seed] = stampId;
        _islandQueue[tail++] = seed;
        bool keep = false;

        while (head < tail && !keep) {
          final int cur = _islandQueue[head++];
          final int cx = cur % _width;
          final int cy = cur ~/ _width;

          // Check 4-connected neighbors: left, right, up, down.
          for (int dir = 0; dir < 4; dir++) {
            final int nx = dir == 0
                ? cx - 1
                : dir == 1
                    ? cx + 1
                    : cx;
            final int ny = dir == 2
                ? cy - 1
                : dir == 3
                    ? cy + 1
                    : cy;
            if (nx < 0 || nx >= _width || ny < 0 || ny >= _height) {
              continue;
            }
            final int next = ny * _width + nx;
            if (_collisionBuffer[next] == 0 || stamp[next] == stampId) {
              continue;
            }
            if (_bedrockMask[next] > 0) {
              keep = true;
              break;
            }
            stamp[next] = stampId;
            _islandQueue[tail++] = next;
            if (tail >= MIN_ISLAND_PIXELS) {
              keep = true;
              break;
            }
          }
        }

        if (!keep) {
          for (int i = 0; i < tail; i++) {
            final int p = _islandQueue[i];
            _collisionBuffer[p] = 0;
            final int px = p % _width;
            final int py = p ~/ _width;
            ctx.clearRect(px.toDouble(), py.toDouble(), 1, 1);
          }
        }
      }
    }
  }

  Vec2 randomNotSolidPoint(Vec2 sizeOffset) {
    assert(byteWorldReady());
    Vec2? point = null;
    Random r = Random();
    final int safeMaxY = max(1, _height - sizeOffset.y.ceil() - 10);
    for (int i = 0; i < 50; i++) {
      final int yBound = i < 40 ? safeMaxY : _height;
      point = new Vec2(
          r.nextInt(_width).toDouble(),
          r.nextInt(yBound).toDouble());
      if (!isCanvasCollide(point.x.toInt(), point.y.toInt())) {
        return point;
      }
    }
    throw "Unable to find random not solid location!";
  }

  int get width => _width;
  int get height => _height;
}