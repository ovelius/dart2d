import 'dart:js_interop';
import 'dart:math';
import 'dart:typed_data';

import 'package:dart2d/net/net.dart';
import 'package:dart2d/phys/vec2.dart';
import 'package:dart2d/res/imageindex.dart';
import 'package:dart2d/sprites/sprites.dart';
import 'package:dart2d/util/util.dart';
import 'package:dart2d/worlds/worlds.dart';
import 'package:mockito/mockito.dart';
import 'package:test/test.dart';
import 'package:web/web.dart';

import 'lib/test_injector.dart';
import 'lib/test_lib.dart';
import 'lib/test_mocks.mocks.dart';

int _countOpaquePixels(HTMLCanvasElement canvas,
    {int startX = 0, int? endX, int startY = 0, int? endY}) {
  final int x0 = startX.clamp(0, canvas.width);
  final int x1 = (endX ?? canvas.width).clamp(x0, canvas.width);
  final int y0 = startY.clamp(0, canvas.height);
  final int y1 = (endY ?? canvas.height).clamp(y0, canvas.height);
  if (x1 <= x0 || y1 <= y0) return 0;
  final Uint8ClampedList data = canvas.context2D
      .getImageData(x0, y0, x1 - x0, y1 - y0)
      .data
      .toDart;
  int count = 0;
  for (int i = 3; i < data.length; i += 4) {
    if (data[i] > 128) count++;
  }
  return count;
}

int _countPixelDifferences(HTMLCanvasElement a, HTMLCanvasElement b) {
  expect(a.width, equals(b.width));
  expect(a.height, equals(b.height));
  final Uint8ClampedList da =
      a.context2D.getImageData(0, 0, a.width, a.height).data.toDart;
  final Uint8ClampedList db =
      b.context2D.getImageData(0, 0, b.width, b.height).data.toDart;
  int diffs = 0;
  for (int i = 0; i < da.length; i += 4) {
    if (da[i] != db[i] ||
        da[i + 1] != db[i + 1] ||
        da[i + 2] != db[i + 2] ||
        da[i + 3] != db[i + 3]) {
      diffs++;
    }
  }
  return diffs;
}

List<double> _averageOpaqueRgb(HTMLCanvasElement canvas) {
  final Uint8ClampedList data = canvas.context2D
      .getImageData(0, 0, canvas.width, canvas.height)
      .data
      .toDart;
  double r = 0, g = 0, b = 0;
  int count = 0;
  for (int i = 0; i < data.length; i += 4) {
    if (data[i + 3] > 128) {
      r += data[i];
      g += data[i + 1];
      b += data[i + 2];
      count++;
    }
  }
  if (count == 0) return [0, 0, 0];
  return [r / count, g / count, b / count];
}

void main() {
  setUpAll(() {
    configureDependencies();
  });

  setUp(() {
    logOutputForTest();
    clearEnvironment();
    WorldGenerator.clearCache();
  });

  tearDown(() {
    assertNoLoggedWarnings();
  });

  group('WorldThemes and WorldGenerator tests', () {
    test('Defines 12 distinct themes (with Villa, low-G Lunar, Ocean, Desert, Farm, City) and 30% wider worlds', () {
      expect(WorldGenerator.DEFAULT_WIDTH, equals(2080));
      expect(WorldGenerator.DEFAULT_HEIGHT, equals(900));

      expect(WORLD_THEMES, hasLength(12));
      final Set<String> keys = WORLD_THEMES.map((t) => t.key).toSet();
      expect(keys, hasLength(12));
      expect(
          keys,
          containsAll([
            'villa',
            'spooky',
            'volcano',
            'glacier',
            'candy',
            'lunar',
            'toyland',
            'jungle',
            'ocean',
            'desert',
            'farm',
            'city',
          ]));
      for (final WorldThemeSpec t in WORLD_THEMES) {
        expect(t.key.toLowerCase(), isNot(contains('pippi')));
        expect(t.name.toLowerCase(), isNot(contains('pippi')));
        expect(t.subtitle.toLowerCase(), isNot(contains('pippi')));
      }

      final WorldThemeSpec lunar = worldThemeById(WorldThemeId.lunar);
      expect(lunar.isLowGravity, isTrue);
      expect(lunar.gravity, equals(LUNAR_WORLD_GRAVITY));
      expect(lunar.gravity, lessThan(DEFAULT_WORLD_GRAVITY));

      for (final WorldThemeSpec t in WORLD_THEMES) {
        if (t.id != WorldThemeId.lunar) {
          expect(t.gravity, equals(DEFAULT_WORLD_GRAVITY));
        }
      }
    });

    test('encodeGeneratedMapName and parseGeneratedMapName roundtrip cleanly', () {
      final String encoded = encodeGeneratedMapName(WorldThemeId.lunar, 123456);
      expect(encoded, equals('gen:lunar:123456'));
      final ParsedGeneratedMap? parsed = parseGeneratedMapName(encoded);
      expect(parsed, isNotNull);
      expect(parsed!.theme.id, equals(WorldThemeId.lunar));
      expect(parsed.seed, equals(123456));
      expect(parseGeneratedMapName('world_map.png'), isNull);
      expect(parseGeneratedMapName('gen:unknown:42'), isNull);
    });

    test('Generates terrain, bedrock, previews, and gameplay sky for all 8 themes', () {
      FakeCanvas skyCanvas = FakeCanvas();
      for (final WorldThemeSpec theme in WORLD_THEMES) {
        final GeneratedWorldResult res = WorldGenerator.generate(
          theme.id,
          4242,
          width: 400,
          height: 225,
        );
        expect(res.terrainCanvas.width, equals(400));
        expect(res.terrainCanvas.height, equals(225));
        final int terrainOpaque = _countOpaquePixels(res.terrainCanvas);
        final int bedrockOpaque = _countOpaquePixels(res.bedrockCanvas);
        expect(terrainOpaque, greaterThan(5000),
            reason: 'Theme ${theme.key} should have substantial playable terrain');
        expect(bedrockOpaque, greaterThan(1000),
            reason: 'Theme ${theme.key} should include clear thematic indestructible bedrock');
        expect(terrainOpaque, greaterThan(bedrockOpaque),
            reason: 'Theme ${theme.key} should have destructible terrain beyond bedrock');

        final HTMLCanvasElement preview = WorldGenerator.getThemePreview(theme);
        expect(preview.width, greaterThan(0));
        expect(preview.height, greaterThan(0));

        WorldGenerator.drawGameplaySky(
            skyCanvas.context2D, skyCanvas.width, skyCanvas.height, theme, 1.5,
            seed: 4242);
      }
    });

    test('ByteWorld preserves generated bedrock pixels when blasting terrain', () async {
      final GeneratedWorldResult gen = WorldGenerator.generate(
        WorldThemeId.toyland,
        99,
        width: 320,
        height: 180,
      );
      final HTMLImageElement img = HTMLImageElement();
      img.src = gen.toDataUrl();
      await img.onLoad.first;

      final ByteWorld bw = ByteWorld(
        FakeImageFactory(),
        320,
        180,
        FakeImageDataFactory(),
        FakeCanvasFactory(),
      );
      bw.setWorldImage(img, bedrockCanvas: gen.bedrockCanvas);
      expect(bw.byteWorldReady(), isTrue);

      // Find an actual opaque bedrock pixel coordinate.
      final Uint8ClampedList bData = gen.bedrockCanvas.context2D
          .getImageData(0, 0, gen.bedrockCanvas.width, gen.bedrockCanvas.height)
          .data
          .toDart;
      int? bedrockX;
      int? bedrockY;
      for (int y = 0; y < gen.bedrockCanvas.height && bedrockX == null; y++) {
        for (int x = 0; x < gen.bedrockCanvas.width; x++) {
          if (bData[(y * gen.bedrockCanvas.width + x) * 4 + 3] > 200) {
            bedrockX = x;
            bedrockY = y;
            break;
          }
        }
      }
      expect(bedrockX, isNotNull);
      expect(bw.isSolid(bedrockX!, bedrockY!), isTrue);

      // Wait for the async _bedrockImage data URL to decode so clearAt restores bedrock.
      await Future.delayed(Duration(milliseconds: 50));

      // Blast right on top of the bedrock pixel -> bedrock must remain solid!
      bw.clearAt(Vec2(bedrockX.toDouble(), bedrockY.toDouble()), 22.0);
      expect(bw.isSolid(bedrockX, bedrockY), isTrue);
    });

    test('Mega Man 3x3 selector navigates around center player tile and selects generated map', () async {
      WormWorld worldA = await createTestWorld(
        'a',
        signalPeerOpen: true,
        setPlayer: true,
        setPlayerImage: true,
        selectMap: false,
        completeLoader: false,
        loadImages: true,
        initByteWorld: false,
      );
      PlayerWorldSelector selector = getIt<PlayerWorldSelector>();
      KeyState keyState = worldA.localKeyState;

      // Render Mega Man 3x3 selector with player sprite in the center.
      selector.frame(0.05);

      // Navigate with 4-way arrow keys (never lands on center).
      int initial = selector.selectedMapIndex;
      keyState.onKeyDown(KeyCodeDart.RIGHT);
      keyState.onKeyUp(KeyCodeDart.RIGHT);
      expect(selector.selectedMapIndex, isNot(equals(initial)));

      keyState.onKeyDown(KeyCodeDart.DOWN);
      keyState.onKeyUp(KeyCodeDart.DOWN);
      selector.frame(0.05);

      // Confirm selection -> produces a valid gen:<theme>:<seed> map key!
      selector.maybeSelectPlayerOrMap();
      expect(selector.selectedWorldName, isNotNull);
      expect(parseGeneratedMapName(selector.selectedWorldName), isNotNull);
    });

    test('WormWorld applies Lunar low gravity when Lunar map is active', () async {
      WormWorld worldA = await createTestWorld('a');
      worldA.startAsServer('playerA');

      // Lunar map sets low gravity.
      worldA.network().getGameState().gameStateProto.mapName =
          encodeGeneratedMapName(WorldThemeId.lunar, 777);
      worldA.frameDraw(0.02);
      expect(worldA.gravity.y, equals(LUNAR_WORLD_GRAVITY));

      // Villa map restores standard gravity.
      worldA.network().getGameState().gameStateProto.mapName =
          encodeGeneratedMapName(WorldThemeId.villa, 888);
      worldA.frameDraw(0.02);
      expect(worldA.gravity.y, equals(DEFAULT_WORLD_GRAVITY));
    });

    test('Commander preserves mapName and syncs vector skybox descriptor to remote client', () async {
      WormWorld worldA = await createTestWorld('a');
      final String lunarKey = encodeGeneratedMapName(WorldThemeId.lunar, 5150);
      worldA.network().getGameState().gameStateProto.mapName = lunarKey;
      // Calling setAsActingCommander must NOT wipe mapName!
      worldA.network().setAsActingCommander();
      expect(worldA.network().getGameState().gameStateProto.mapName, equals(lunarKey));

      // Verify a joining client receives the exact one-time vector skybox descriptor via GameStateProto.
      WormWorld worldB = await createTestWorld('b', selectMap: false);
      worldB.network().getGameState().updateFromMap(
          worldA.network().getGameState().gameStateProto);
      expect(worldB.network().getGameState().gameStateProto.mapName, equals(lunarKey));
      worldB.frameDraw(0.02);
      expect(worldB.gravity.y, equals(LUNAR_WORLD_GRAVITY));
    });

    test('End-to-end late joiner receives one-time vector skybox and Lunar low gravity over network', () async {
      expectWarningContaining('Duplicate handshake received');
      expectWarningContaining('Commander data update for missing sprite');
      expectWarningContaining('Dropping old data');
      final String lunarKey = encodeGeneratedMapName(WorldThemeId.lunar, 9001);

      WormWorld worldA = await createTestWorld('a');
      worldA.startAsServer('CommanderA');
      worldA.network().getGameState().gameStateProto.mapName = lunarKey;
      worldA.frameDraw(0.02);
      expect(worldA.gravity.y, equals(LUNAR_WORLD_GRAVITY));

      // Late-joining client connects over test peer transport with no pre-selected map.
      WormWorld worldB = await createTestWorld('b', selectMap: false);
      expect(worldB.network().getGameState().gameStateProto.mapName, isEmpty);

      worldB.connectTo('a', 'ClientB');
      for (int i = 0; i < 6; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT + 0.01);
        worldB.frameDraw(KEY_FRAME_DEFAULT + 0.01);
      }

      // Client B received the compact `gen:lunar:9001` descriptor once via CommanderGameReply.
      expect(worldB.network().getGameState().gameStateProto.mapName,
          equals(lunarKey));
      expect(worldB.gravity.y, equals(LUNAR_WORLD_GRAVITY));
    });

    test('Commander migration preserves vector skybox descriptor and Lunar low gravity', () async {
      expectWarningContaining('Duplicate handshake received');
      expectWarningContaining('Commander data update for missing sprite');
      expectWarningContaining('Received offer from peer that has connection');
      expectWarningContaining('Not parsing gamestate from');
      expectWarningContaining('Not drawing name');
      expectWarningContaining('Dropping old data');
      final String lunarKey = encodeGeneratedMapName(WorldThemeId.lunar, 7777);

      WormWorld worldA = await createTestWorld('a');
      WormWorld worldB = await createTestWorld('b', selectMap: false);
      WormWorld worldC = await createTestWorld('c', selectMap: false);

      worldA.startAsServer('nameA');
      worldA.network().getGameState().gameStateProto.mapName = lunarKey;
      worldA.frameDraw(0.02);

      worldB.connectTo('a', 'nameB');
      worldC.connectTo('a', 'nameC');
      for (int i = 0; i < 6; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT + 0.01);
        worldB.frameDraw(KEY_FRAME_DEFAULT + 0.01);
        worldC.frameDraw(KEY_FRAME_DEFAULT + 0.01);
      }
      expect(worldB.network().getGameState().gameStateProto.mapName, equals(lunarKey));
      expect(worldC.network().getGameState().gameStateProto.mapName, equals(lunarKey));

      // Drop commander A so B/C elect a new commander.
      testConnections['a']!.forEach((e) => e.signalClose());
      for (int i = 0; i < 20; i++) {
        worldB.frameDraw(KEY_FRAME_DEFAULT / 8);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 8);
      }

      expect(worldB.isCommander || worldC.isCommander, isTrue);
      expect(worldB.network().getGameState().gameStateProto.mapName, equals(lunarKey));
      expect(worldC.network().getGameState().gameStateProto.mapName, equals(lunarKey));
      expect(worldB.gravity.y, equals(LUNAR_WORLD_GRAVITY));
      expect(worldC.gravity.y, equals(LUNAR_WORLD_GRAVITY));
    });

    test('Seeded vector skybox is pixel-deterministic, varies by seed/theme, and animates over time', () {
      final WorldThemeSpec lunar = worldThemeById(WorldThemeId.lunar);
      final WorldThemeSpec villa = worldThemeById(WorldThemeId.villa);
      final WorldThemeSpec jungle = worldThemeById(WorldThemeId.jungle);

      HTMLCanvasElement makeCanvas() => HTMLCanvasElement()
        ..width = 240
        ..height = 135;

      // Same (theme, seed, time) after cache clear -> pixel-identical across peers!
      final HTMLCanvasElement c1 = makeCanvas();
      final HTMLCanvasElement c2 = makeCanvas();
      WorldGenerator.drawGameplaySky(c1.context2D, 240, 135, lunar, 2.5, seed: 31415);
      WorldGenerator.clearCache();
      WorldGenerator.drawGameplaySky(c2.context2D, 240, 135, lunar, 2.5, seed: 31415);
      expect(_countPixelDifferences(c1, c2), equals(0),
          reason: 'Two peers with the same vector descriptor must render identical skyboxes');

      // Different seed -> deterministic vector variation (planet/star positions shift).
      final HTMLCanvasElement cDiffSeed = makeCanvas();
      WorldGenerator.drawGameplaySky(
          cDiffSeed.context2D, 240, 135, lunar, 2.5, seed: 99999);
      expect(_countPixelDifferences(c1, cDiffSeed), greaterThan(100));

      // Live animation advances over time (twinkling stars / drifting clouds).
      final HTMLCanvasElement cLater = makeCanvas();
      WorldGenerator.drawGameplaySky(
          cLater.context2D, 240, 135, villa, 0.0, seed: 123);
      final HTMLCanvasElement cLater2 = makeCanvas();
      WorldGenerator.drawGameplaySky(
          cLater2.context2D, 240, 135, villa, 12.0, seed: 123);
      expect(_countPixelDifferences(cLater, cLater2), greaterThan(50));

      // Villa vs Jungle skyboxes are clearly distinct.
      final HTMLCanvasElement cJungle = makeCanvas();
      WorldGenerator.drawGameplaySky(
          cJungle.context2D, 240, 135, jungle, 0.0, seed: 123);
      expect(_countPixelDifferences(cLater, cJungle), greaterThan(15000));
    });

    test('Default 2080x900 generation populates terrain and thematic bedrock across all 3 horizontal zones', () {
      final GeneratedWorldResult? villa =
          WorldGenerator.generateFromMapKey('gen:villa:2026');
      expect(villa, isNotNull);
      expect(villa!.terrainCanvas.width, equals(2080));
      expect(villa.terrainCanvas.height, equals(900));
      expect(villa.bedrockCanvas.width, equals(2080));
      expect(villa.bedrockCanvas.height, equals(900));

      // Split the 2080px arena into left, center, and right thirds and verify
      // both destructible terrain and thematic bedrock span the entire wider map.
      final int third = 2080 ~/ 3;
      for (int zone = 0; zone < 3; zone++) {
        final int x0 = zone * third;
        final int x1 = (zone == 2) ? 2080 : (zone + 1) * third;
        final int zoneTerrain =
            _countOpaquePixels(villa.terrainCanvas, startX: x0, endX: x1);
        final int zoneBedrock =
            _countOpaquePixels(villa.bedrockCanvas, startX: x0, endX: x1);
        expect(zoneTerrain, greaterThan(80000),
            reason: 'Zone $zone of wider 2080px Villa world should have rich terrain');
        expect(zoneBedrock, greaterThan(2000),
            reason: 'Zone $zone of wider 2080px Villa world should include bedrock');
      }
    });

    test('All 8 themes distribute bedrock across the map, are deterministic by seed, and Villa differs from Jungle', () {
      for (final WorldThemeSpec theme in WORLD_THEMES) {
        final GeneratedWorldResult a = WorldGenerator.generate(
          theme.id,
          1337,
          width: 416,
          height: 180,
        );
        // Bedrock spans left and right halves of the arena on every theme.
        final int leftBedrock =
            _countOpaquePixels(a.bedrockCanvas, startX: 0, endX: 208);
        final int rightBedrock =
            _countOpaquePixels(a.bedrockCanvas, startX: 208, endX: 416);
        expect(leftBedrock, greaterThan(400),
            reason: '${theme.key} should have bedrock in left half');
        expect(rightBedrock, greaterThan(400),
            reason: '${theme.key} should have bedrock in right half');

        // Re-generating same (theme, seed) after cache clear is pixel-identical.
        WorldGenerator.clearCache();
        final GeneratedWorldResult b = WorldGenerator.generate(
          theme.id,
          1337,
          width: 416,
          height: 180,
        );
        expect(_countPixelDifferences(a.terrainCanvas, b.terrainCanvas), equals(0),
            reason: '${theme.key} terrain must be deterministic for same seed');
        expect(_countPixelDifferences(a.bedrockCanvas, b.bedrockCanvas), equals(0),
            reason: '${theme.key} bedrock must be deterministic for same seed');
      }

      // Different seeds produce meaningfully different layouts.
      final GeneratedWorldResult villa1 =
          WorldGenerator.generate(WorldThemeId.villa, 101, width: 416, height: 180);
      final GeneratedWorldResult villa2 =
          WorldGenerator.generate(WorldThemeId.villa, 909, width: 416, height: 180);
      expect(_countPixelDifferences(villa1.terrainCanvas, villa2.terrainCanvas),
          greaterThan(2500));

      // Villa (bright sunny cottage meadow) and Jungle (deep emerald ruins) are visually distinct.
      final GeneratedWorldResult jungle =
          WorldGenerator.generate(WorldThemeId.jungle, 101, width: 416, height: 180);
      expect(_countPixelDifferences(villa1.terrainCanvas, jungle.terrainCanvas),
          greaterThan(15000));
      final List<double> villaRgb = _averageOpaqueRgb(villa1.terrainCanvas);
      final List<double> jungleRgb = _averageOpaqueRgb(jungle.terrainCanvas);
      final double colorDelta = (villaRgb[0] - jungleRgb[0]).abs() +
          (villaRgb[1] - jungleRgb[1]).abs() +
          (villaRgb[2] - jungleRgb[2]).abs();
      expect(colorDelta, greaterThan(35.0),
          reason: 'Villa and Jungle should have clearly distinct color palettes');
    });

    test('ByteWorld blasts destructible terrain while preserving thematic bedrock on Villa and Lunar', () async {
      for (final WorldThemeId themeId in const [WorldThemeId.villa, WorldThemeId.lunar]) {
        final GeneratedWorldResult gen = WorldGenerator.generate(
          themeId,
          77,
          width: 416,
          height: 180,
        );
        final HTMLImageElement img = HTMLImageElement();
        img.src = gen.toDataUrl();
        await img.onLoad.first;

        final ByteWorld bw = ByteWorld(
          FakeImageFactory(),
          416,
          180,
          FakeImageDataFactory(),
          FakeCanvasFactory(),
        );
        bw.setWorldImage(img, bedrockCanvas: gen.bedrockCanvas);
        await Future.delayed(Duration(milliseconds: 50));

        final Uint8ClampedList tData = gen.terrainCanvas.context2D
            .getImageData(0, 0, gen.terrainCanvas.width, gen.terrainCanvas.height)
            .data
            .toDart;
        final Uint8ClampedList bData = gen.bedrockCanvas.context2D
            .getImageData(0, 0, gen.bedrockCanvas.width, gen.bedrockCanvas.height)
            .data
            .toDart;

        int? bedrockX, bedrockY;
        int? destructibleX, destructibleY;
        for (int y = 4; y < 176; y++) {
          for (int x = 4; x < 412; x++) {
            final int aIdx = (y * 416 + x) * 4 + 3;
            if (bedrockX == null && bData[aIdx] > 220) {
              bedrockX = x;
              bedrockY = y;
            }
            if (destructibleX == null && tData[aIdx] > 220 && bData[aIdx] == 0) {
              // Pick a destructible pixel far from bedrock so a small blast clears it cleanly.
              bool nearBedrock = false;
              for (int dy = -6; dy <= 6 && !nearBedrock; dy++) {
                for (int dx = -6; dx <= 6; dx++) {
                  final int ny = (y + dy).clamp(0, 179);
                  final int nx = (x + dx).clamp(0, 415);
                  if (bData[(ny * 416 + nx) * 4 + 3] > 0) {
                    nearBedrock = true;
                    break;
                  }
                }
              }
              if (!nearBedrock) {
                destructibleX = x;
                destructibleY = y;
              }
            }
            if (bedrockX != null && destructibleX != null) break;
          }
          if (bedrockX != null && destructibleX != null) break;
        }

        expect(bedrockX, isNotNull);
        expect(destructibleX, isNotNull);
        expect(bw.isSolid(bedrockX!, bedrockY!), isTrue);
        expect(bw.isSolid(destructibleX!, destructibleY!), isTrue);

        // Blasting destructible terrain clears it; blasting bedrock keeps it solid!
        bw.clearAt(Vec2(destructibleX.toDouble(), destructibleY.toDouble()), 5.0);
        expect(bw.isSolid(destructibleX, destructibleY), isFalse,
            reason: 'Destructible terrain in ${themeId.name} should clear on blast');

        bw.clearAt(Vec2(bedrockX.toDouble(), bedrockY.toDouble()), 18.0);
        expect(bw.isSolid(bedrockX, bedrockY), isTrue,
            reason: 'Thematic bedrock in ${themeId.name} must survive blast');
      }
    });

    test('Mega Man 3x3 selector hops cleanly over center player cell from every outer tile', () async {
      WormWorld worldA = await createTestWorld(
        'a',
        signalPeerOpen: true,
        setPlayer: true,
        setPlayerImage: true,
        selectMap: false,
        completeLoader: false,
        loadImages: true,
        initByteWorld: false,
      );
      PlayerWorldSelector selector = getIt<PlayerWorldSelector>();
      KeyState keyState = worldA.localKeyState;

      // Exercise all 4 arrow directions repeatedly and ensure selection always
      // changes to a valid outer theme index in 0..7.
      const List<int> dirs = [
        KeyCodeDart.RIGHT,
        KeyCodeDart.DOWN,
        KeyCodeDart.LEFT,
        KeyCodeDart.UP,
      ];
      final Set<int> visited = {selector.selectedMapIndex};
      for (int round = 0; round < 3; round++) {
        for (final int key in dirs) {
          final int before = selector.selectedMapIndex;
          keyState.onKeyDown(key);
          keyState.onKeyUp(key);
          final int after = selector.selectedMapIndex;
          expect(after, inInclusiveRange(0, WORLD_THEMES.length - 1));
          expect(after, isNot(equals(before)));
          visited.add(after);
        }
      }
      expect(visited.length, greaterThanOrEqualTo(4));
    });

    test('All 8 themes have solid bottom edge (no under-world spawn gap) and no pre-carved ground holes', () {
      const int w = 416;
      const int h = 180;
      for (final WorldThemeSpec theme in WORLD_THEMES) {
        if (theme.id == WorldThemeId.ocean) {
          // Ocean intentionally has open drowning water along the bottom edge.
          continue;
        }
        final GeneratedWorldResult gen =
            WorldGenerator.generate(theme.id, 4242, width: w, height: h);
        final Uint8ClampedList data = gen.terrainCanvas.context2D
            .getImageData(0, 0, w, h)
            .data
            .toDart;

        // 1. Entire bottom strip (y = h - 4 .. h - 1) must be 100% solid across all x!
        int bottomEmpty = 0;
        for (int y = h - 4; y < h; y++) {
          for (int x = 0; x < w; x++) {
            if (data[(y * w + x) * 4 + 3] <= 128) {
              bottomEmpty++;
            }
          }
        }
        expect(bottomEmpty, equals(0),
            reason: 'Theme ${theme.key} must not have an empty gap along the bottom edge');

        // 2. Deep central ground band (y = 88%..97%, x = 15%..85%) must be solid (no pre-destroyed carved tunnels!).
        int deepCenterEmpty = 0;
        for (int y = (h * 0.89).toInt(); y < h - 4; y++) {
          for (int x = (w * 0.15).toInt(); x < (w * 0.85).toInt(); x++) {
            if (data[(y * w + x) * 4 + 3] <= 128) {
              deepCenterEmpty++;
            }
          }
        }
        expect(deepCenterEmpty, equals(0),
            reason: 'Theme ${theme.key} must not have pre-destroyed carved holes in the ground');
      }
    });

    test('Toy Land theme populates terrain, bedrock, and animated skybox', () {
      expect(worldThemeByKey('nonexistent_world'), isNull);
      expect(worldThemeByKey('city'), isNotNull);
      final WorldThemeSpec? toyland = worldThemeByKey('toyland');
      expect(toyland, isNotNull);
      expect(toyland!.id, equals(WorldThemeId.toyland));
      expect(toyland.name, equals('TOY LAND'));
      expect(toyland.gravity, equals(DEFAULT_WORLD_GRAVITY));

      final GeneratedWorldResult? res =
          WorldGenerator.generateFromMapKey('gen:toyland:2026');
      expect(res, isNotNull);
      final int third = 2080 ~/ 3;
      for (int zone = 0; zone < 3; zone++) {
        final int x0 = zone * third;
        final int x1 = (zone == 2) ? 2080 : (zone + 1) * third;
        expect(_countOpaquePixels(res!.terrainCanvas, startX: x0, endX: x1),
            greaterThan(80000));
        expect(_countOpaquePixels(res.bedrockCanvas, startX: x0, endX: x1),
            greaterThan(2000));
      }

      final HTMLCanvasElement sky0 = HTMLCanvasElement()
        ..width = 240
        ..height = 135;
      final HTMLCanvasElement sky1 = HTMLCanvasElement()
        ..width = 240
        ..height = 135;
      WorldGenerator.drawGameplaySky(sky0.context2D, 240, 135, toyland, 0.0,
          seed: 77);
      WorldGenerator.drawGameplaySky(sky1.context2D, 240, 135, toyland, 6.0,
          seed: 77);
      expect(_countPixelDifferences(sky0, sky1), greaterThan(50));
    });

    test('Jungle has strong multi-tier verticality and Spooky/Volcano/Candy render enriched landmarks cleanly', () {
      const int w = 416;
      const int h = 180;
      final GeneratedWorldResult jungle =
          WorldGenerator.generate(WorldThemeId.jungle, 2026, width: w, height: h);
      final GeneratedWorldResult villa =
          WorldGenerator.generate(WorldThemeId.villa, 2026, width: w, height: h);

      // Count solid pixels in the upper-canopy band (top 22% of map height: y = 0..39).
      // Vertically-focused Jungle (high canopy altar + strange deity + stacked tiers)
      // should have substantially more high-altitude playable terrain than Villa!
      int countBandOpaque(HTMLCanvasElement c, int y0, int y1) {
        final Uint8ClampedList d =
            c.context2D.getImageData(0, y0, w, y1 - y0).data.toDart;
        int n = 0;
        for (int i = 3; i < d.length; i += 4) {
          if (d[i] > 128) n++;
        }
        return n;
      }

      final int jungleUpper = countBandOpaque(jungle.terrainCanvas, 0, 40);
      final int villaUpper = countBandOpaque(villa.terrainCanvas, 0, 40);
      expect(jungleUpper, greaterThan(villaUpper + 800),
          reason: 'Jungle should be more vertically focused in the upper canopy than Villa');
      expect(countBandOpaque(jungle.terrainCanvas, 40, 100), greaterThan(2500),
          reason: 'Jungle mid-canopy cliff mesas and strange statues should populate middle band');

      // Verify Spooky (skeletons & drifting ghosts), Volcano (dino skeletons), and Candy
      // (varied confections) generate rich terrain and previews cleanly!
      for (final WorldThemeId id in const [
        WorldThemeId.spooky,
        WorldThemeId.volcano,
        WorldThemeId.candy,
        WorldThemeId.jungle,
      ]) {
        final WorldThemeSpec spec = worldThemeById(id);
        final GeneratedWorldResult gen =
            WorldGenerator.generate(id, 888, width: w, height: h);
        expect(_countOpaquePixels(gen.terrainCanvas), greaterThan(12000));
        final HTMLCanvasElement preview = WorldGenerator.getThemePreview(spec);
        expect(_countOpaquePixels(preview), greaterThan(2000));
      }
    });

    test('All 12 worlds including Ocean, Desert (+30% wide), Farm, and City (+50% tall, -10% narrow) generate at expected sizes', () {
      expect(WORLD_THEMES.length, equals(12));

      final GeneratedWorldResult? ocean =
          WorldGenerator.generateFromMapKey('gen:ocean:101');
      expect(ocean, isNotNull);
      expect(ocean!.terrainCanvas.width, equals(2080));
      expect(ocean.terrainCanvas.height, equals(900));
      expect(_countOpaquePixels(ocean.terrainCanvas), greaterThan(50000));

      final GeneratedWorldResult? desert =
          WorldGenerator.generateFromMapKey('gen:desert:202');
      expect(desert, isNotNull);
      expect(desert!.terrainCanvas.width, equals(2704)); // +30% wider
      expect(desert.terrainCanvas.height, equals(900));
      expect(_countOpaquePixels(desert.terrainCanvas), greaterThan(50000));

      final GeneratedWorldResult? farm =
          WorldGenerator.generateFromMapKey('gen:farm:303');
      expect(farm, isNotNull);
      expect(farm!.terrainCanvas.width, equals(2080));
      expect(farm.terrainCanvas.height, equals(900));
      expect(_countOpaquePixels(farm.terrainCanvas), greaterThan(50000));

      final GeneratedWorldResult? city =
          WorldGenerator.generateFromMapKey('gen:city:404');
      expect(city, isNotNull);
      expect(city!.terrainCanvas.width, equals(2160));
      expect(city.terrainCanvas.height, equals(1800)); // +100% taller
      expect(_countOpaquePixels(city.terrainCanvas), greaterThan(50000));
      // Widened right-hand street contains the Big Rigs semi-truck above streetY.
      expect(
        _countOpaquePixels(
          city.terrainCanvas,
          startX: (2160 * 0.87).round(),
          endX: (2160 * 0.97).round(),
          startY: (1800 * 0.41).round(),
          endY: (1800 * 0.46).round(),
        ),
        greaterThan(3000),
      );

      for (final WorldThemeId id in const [
        WorldThemeId.ocean,
        WorldThemeId.desert,
        WorldThemeId.farm,
        WorldThemeId.city,
      ]) {
        final HTMLCanvasElement preview =
            WorldGenerator.getThemePreview(worldThemeById(id));
        expect(_countOpaquePixels(preview), greaterThan(2000));
      }
    });

    test('Ocean world kills player with Mod.DROWNING self-death when falling below the water surface', () async {
      final WormWorld world = await createTestWorld('ocean_drown_1');
      world.startAsServer('diver');
      final String oceanKey = encodeGeneratedMapName(WorldThemeId.ocean, 101);
      world.network().getGameState().gameStateProto.mapName = oceanKey;
      world.byteWorld.setWorldImage(
          world.imageIndex().imageFactory.createWithSize(416, 180));
      while (!world.byteWorld.bedrockComputed()) {
        world.byteWorld.bedrockStep();
      }

      final LocalPlayerSprite player = world.playerSprite!;
      player.info.inGame = true;
      player.position = Vec2(208.0, world.byteWorld.height - player.size.y - 1.0);
      player.velocity = Vec2(0.0, 20.0);

      player.frame(0.05, 1, Vec2.ZERO);

      expect(player.health, lessThanOrEqualTo(0));
      expect(player.inGame(), isFalse);
      expect(selfKillMessage('diver', Mod.DROWNING), isNotEmpty);
    });

    test('Ocean world does not drop not-in-game client into bottom water before entering game', () async {
      final WormWorld world = await createTestWorld('ocean_join_1');
      world.startAsServer('host');
      final String oceanKey = encodeGeneratedMapName(WorldThemeId.ocean, 101);
      world.network().getGameState().gameStateProto.mapName = oceanKey;
      world.byteWorld.setWorldImage(
          world.imageIndex().imageFactory.createWithSize(416, 180));
      while (!world.byteWorld.bedrockComputed()) {
        world.byteWorld.bedrockStep();
      }

      // Simulate a newly connected player waiting to enter the game (inGame == false).
      final LocalPlayerSprite player = world.playerSprite!;
      player.info.inGame = false;
      player.collision = false;
      player.spawnIn = 10000000000.0;
      player.position = Vec2(208.0, 20.0);
      player.velocity = Vec2(0.0, 120.0);

      // Simulate multiple frames with strong gravity while not yet in game.
      for (int i = 0; i < 60; i++) {
        player.frame(0.05, i + 1, Vec2(0.0, 400.0));
      }

      // Must stay at its spawn height rather than falling through terrain to the ocean floor.
      expect(player.position.y, equals(20.0));
      expect(player.velocity.y, equals(0.0));

      // Entering the game should keep the player alive above the water.
      player.info.inGame = true;
      player.collision = true;
      player.health = LocalPlayerSprite.MAX_HEALTH;
      player.frame(0.05, 61, Vec2(0.0, 400.0));
      expect(player.inGame(), isTrue);
      expect(player.health, equals(LocalPlayerSprite.MAX_HEALTH));

      // randomNotSolidPoint should also avoid spawning at the lethal bottom edge.
      for (int i = 0; i < 20; i++) {
        final Vec2 p =
            world.byteWorld.randomNotSolidPoint(LocalPlayerSprite.DEFAULT_PLAYER_SIZE);
        expect(
          p.y + LocalPlayerSprite.DEFAULT_PLAYER_SIZE.y,
          lessThan(world.byteWorld.height - 6.0),
        );
      }
    });

    test('City world has an explorable 3-level underground sewer tunnel system with open vertical access shafts', () {
      final GeneratedWorldResult? city =
          WorldGenerator.generateFromMapKey('gen:city:404');
      expect(city, isNotNull);
      final int w = city!.terrainCanvas.width;
      final int h = city.terrainCanvas.height;
      final Uint8ClampedList data =
          city.terrainCanvas.context2D.getImageData(0, 0, w, h).data.toDart;

      bool isOpen(int x, int y) => data[(y * w + x) * 4 + 3] == 0;

      // All 3 stacked horizontal walkable sewer corridors (levels 1, 2, 3).
      final List<int> levelMidYs = [
        (h * 0.548).round(),
        (h * 0.692).round(),
        (h * 0.836).round(),
      ];
      for (final int midY in levelMidYs) {
        for (int x = (w * 0.14).round(); x <= (w * 0.92).round(); x += 8) {
          expect(isOpen(x, midY), isTrue,
              reason: 'Expected open walkable sewer corridor at x=$x, y=$midY');
        }
      }

      // Open vertical manhole shafts (138px wide) dropping from street level (0.46 * h) down into Level 2.
      for (final double frac in [0.22, 0.46, 0.70, 0.945]) {
        final int sx = (w * frac).round();
        for (int y = (h * 0.46).round(); y <= levelMidYs[1]; y += 6) {
          for (final int dx in const [-40, 0, 40]) {
            expect(isOpen(sx + dx, y), isTrue,
                reason: 'Expected wide open upper sewer shaft at x=${sx + dx}, y=$y');
          }
        }
      }

      // Open staggered deep vertical shafts (138px wide) connecting Level 2 down into Level 3.
      for (final double frac in [0.14, 0.35, 0.58, 0.83]) {
        final int sx = (w * frac).round();
        for (int y = levelMidYs[1]; y <= levelMidYs[2]; y += 6) {
          for (final int dx in const [-40, 0, 40]) {
            expect(isOpen(sx + dx, y), isTrue,
                reason: 'Expected wide open deep sewer shaft at x=${sx + dx}, y=$y');
          }
        }
      }
    });

    test('Ocean world places a sunken statue of seeded random size in the bottom water', () {
      const int w = 520;
      const int h = 225;
      final GeneratedWorldResult a =
          WorldGenerator.generate(WorldThemeId.ocean, 101, width: w, height: h);
      final GeneratedWorldResult b =
          WorldGenerator.generate(WorldThemeId.ocean, 2026, width: w, height: h);

      // Left (0.324) or right (0.676) bottom water channel should contain the sunken statue's pixels.
      final int leftChannelPixels = _countOpaquePixels(
        a.terrainCanvas,
        startX: (w * 0.305).round(),
        endX: (w * 0.343).round(),
      );
      final int rightChannelPixels = _countOpaquePixels(
        a.terrainCanvas,
        startX: (w * 0.657).round(),
        endX: (w * 0.695).round(),
      );
      final int channelPixels = leftChannelPixels > rightChannelPixels
          ? leftChannelPixels
          : rightChannelPixels;
      expect(channelPixels, greaterThan(200),
          reason: 'Ocean water channel should feature the sunken statue');
      expect(_countPixelDifferences(a.terrainCanvas, b.terrainCanvas),
          greaterThan(150),
          reason: 'Sunken statue size/channel should vary randomly by seed');
    });

    test('Player selector lays out all 12 fighters (including Pig, Gorilla, Wolf, Raccoon) in 3 rows of 4', () async {
      expect(PlayerWorldSelector.PLAYER_SPRITES, containsAll([
        'pig98.png',
        'gorilla98.png',
        'wolf98.png',
        'raccoon98.png',
      ]));
      expect(PlayerWorldSelector.PLAYER_SPRITES.length, equals(12));
      expect(PlayerWorldSelector.PLAYER_SPRITE_SIZES.length, equals(12));
      for (final String sprite in PlayerWorldSelector.PLAYER_SPRITES) {
        expect(PLAYER_SOURCES, contains(sprite));
        expect(PlayerWorldSelector.playerSpriteWidth(sprite), greaterThan(0));
      }

      await createTestWorld(
        'selector_test',
        signalPeerOpen: true,
        setPlayer: false,
        setPlayerImage: false,
        selectMap: false,
        completeLoader: false,
        loadImages: true,
        initByteWorld: false,
      );
      final PlayerWorldSelector selector = getIt<PlayerWorldSelector>();
      selector.reset();
      selector.frame(0.05);

      final List<Rectangle<double>> cards = selector.playerCardRectsForTest!;
      expect(cards.length, equals(12));
      final Set<int> rowTops = cards.map((c) => c.top.round()).toSet();
      final Set<int> colLefts = cards.map((c) => c.left.round()).toSet();
      expect(rowTops.length, equals(3), reason: '12 players must form 3 rows');
      expect(colLefts.length, equals(4), reason: '12 players must form 4 columns');
    });
  });
}
