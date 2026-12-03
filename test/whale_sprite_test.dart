import 'dart:typed_data';

import 'package:dart2d/net/state_updates.dart';
import 'package:dart2d/net/state_updates.pb.dart';
import 'package:dart2d/phys/phys.dart';
import 'package:dart2d/phys/vec2.dart';
import 'package:dart2d/sprites/sprites.dart';
import 'package:dart2d/worlds/world_themes.dart';
import 'package:dart2d/worlds/worm_world.dart';
import 'package:test/test.dart';

import 'lib/test_injector.dart';
import 'lib/test_lib.dart';

void main() {
  setUpAll(() {
    configureDependencies();
  });

  setUp(() {
    logOutputForTest();
    testConnections.clear();
    testPeers.clear();
  });

  test('WhaleSprite per-pixel collision ignores transparent AABB corners',
      () async {
    WormWorld world = await createTestWorld("a");
    world.startAsServer("a");

    final WhaleSprite whale = WhaleSprite(world, 100.0, 100.0);
    // Solid 100x40 rectangle centered horizontally inside the 264x120 mask,
    // leaving corners transparent.
    final Uint8List mask =
        Uint8List(WhaleSprite.MASK_WIDTH * WhaleSprite.MASK_HEIGHT);
    for (int y = 40; y < 80; y++) {
      for (int x = 80; x < 180; x++) {
        mask[y * WhaleSprite.MASK_WIDTH + x] = 1;
      }
    }
    whale.setTestMask(mask);

    // Inside whale AABB (100..364, 100..220) but in transparent top-left corner.
    final MovingSprite cornerProbe =
        MovingSprite(Vec2(105.0, 105.0), Vec2(16.0, 16.0), SpriteType.RECT);
    expect(collision(whale, cornerProbe, 0.016), isFalse);

    // Overlapping solid interior (180..280, 140..180).
    final MovingSprite solidProbe =
        MovingSprite(Vec2(200.0, 150.0), Vec2(16.0, 16.0), SpriteType.RECT);
    expect(collision(whale, solidProbe, 0.016), isTrue);
  });

  test('WhaleSprite mirrors pixel mask when facingLeft', () async {
    WormWorld world = await createTestWorld("a");
    world.startAsServer("a");

    final WhaleSprite whale = WhaleSprite(world, 0.0, 0.0);
    final Uint8List mask =
        Uint8List(WhaleSprite.MASK_WIDTH * WhaleSprite.MASK_HEIGHT);
    // Single asymmetric block on the right half (x = 200, y = 50).
    mask[50 * WhaleSprite.MASK_WIDTH + 200] = 1;
    whale.setTestMask(mask);

    whale.velocity.x = WhaleSprite.SWIM_SPEED;
    expect(whale.isFacingLeft, isFalse);
    expect(whale.isSolidAtWorld(200, 50), isTrue);
    expect(whale.isSolidAtWorld(WhaleSprite.MASK_WIDTH - 1 - 200, 50), isFalse);

    whale.velocity.x = -WhaleSprite.SWIM_SPEED;
    expect(whale.isFacingLeft, isTrue);
    expect(whale.isSolidAtWorld(200, 50), isFalse);
    expect(whale.isSolidAtWorld(WhaleSprite.MASK_WIDTH - 1 - 200, 50), isTrue);
  });

  test('LocalPlayerSprite stands on top of WhaleSprite and rides horizontally',
      () async {
    WormWorld world = await createTestWorld("a");
    world.startAsServer("a");
    world.frameDraw();

    final WhaleSprite whale = WhaleSprite(world, 100.0, 200.0);
    final Uint8List mask =
        Uint8List(WhaleSprite.MASK_WIDTH * WhaleSprite.MASK_HEIGHT);
    for (int y = 40; y < 80; y++) {
      for (int x = 60; x < 200; x++) {
        mask[y * WhaleSprite.MASK_WIDTH + x] = 1;
      }
    }
    whale.setTestMask(mask);
    whale.velocity = Vec2(42.0, 0.0);

    final LocalPlayerSprite player =
        world.spriteIndex[playerId(0)] as LocalPlayerSprite;
    world.network().getGameState().playerInfoByConnectionId("a")?.inGame = true;
    player.position = Vec2(200.0, 240.0 - player.size.y + 1.0);
    player.velocity = Vec2(0.0, 5.0);
    player.onGround = false;

    expect(whale.collisionDirectionFor(player) & MovingSprite.DIR_BELOW,
        equals(MovingSprite.DIR_BELOW));

    final double startX = player.position.x;
    player.collide(whale, null, null);
    expect(player.onGround, isTrue);

    player.frame(0.2, 1, Vec2(0.0, 0.0));
    expect(player.position.x, greaterThan(startX + 5.0));
  });

  test('SpriteConstructor.WHALE constructs WhaleSprite', () async {
    WormWorld world = await createTestWorld("a");
    final MovingSprite? sprite = SpriteIndex.fromWorldByIndex(
        world, 99, "a", SpriteConstructor.WHALE);
    expect(sprite, isA<WhaleSprite>());
    expect(sprite!.remoteRepresentation(), equals(SpriteConstructor.WHALE));
  });

  test('SpaceRockSprite spins and rotates per-pixel collision mask', () async {
    WormWorld world = await createTestWorld("a");
    world.startAsServer("a");

    final SpaceRockSprite rock = SpaceRockSprite(world, 0.0, 0.0, variant: 0);
    // Horizontal bar through center (y = 108, x = 40..176).
    final Uint8List mask =
        Uint8List(SpaceRockSprite.ROCK_SIZE * SpaceRockSprite.ROCK_SIZE);
    for (int y = 100; y <= 116; y++) {
      for (int x = 40; x <= 176; x++) {
        mask[y * SpaceRockSprite.ROCK_SIZE + x] = 1;
      }
    }
    rock.setTestMask(mask);

    // At angle 0, (165, 108) is solid and (108, 165) is transparent.
    expect(rock.isSolidAtWorld(165, 108), isTrue);
    expect(rock.isSolidAtWorld(108, 165), isFalse);

    // Rotate 90 degrees (pi / 2): bar becomes vertical!
    rock.angle = 1.57079632679;
    expect(rock.isSolidAtWorld(108, 165), isTrue);
    expect(rock.isSolidAtWorld(165, 108), isFalse);

    // Spins in place without translational drift.
    final double beforeAngle = rock.angle;
    rock.frame(0.2, 1);
    expect(rock.velocity.x, equals(0.0));
    expect(rock.velocity.y, equals(0.0));
    expect(rock.angle, isNot(equals(beforeAngle)));

    final MovingSprite? constructed = SpriteIndex.fromWorldByIndex(
        world, 101, "a", SpriteConstructor.SPACE_ROCK);
    expect(constructed, isA<SpaceRockSprite>());
    expect(
        constructed!.remoteRepresentation(), equals(SpriteConstructor.SPACE_ROCK));
  });

  test('SpaceRockSprite is destructible locally and via network clear updates',
      () async {
    WormWorld world = await createTestWorld("a");
    world.startAsServer("a");

    final SpaceRockSprite rock = SpaceRockSprite(world, 0.0, 0.0, variant: 0);
    // Solid circular mask of radius 70 centered at (108, 108).
    final Uint8List mask =
        Uint8List(SpaceRockSprite.ROCK_SIZE * SpaceRockSprite.ROCK_SIZE);
    for (int y = 0; y < SpaceRockSprite.ROCK_SIZE; y++) {
      for (int x = 0; x < SpaceRockSprite.ROCK_SIZE; x++) {
        final double dx = x - 108.0;
        final double dy = y - 108.0;
        if (dx * dx + dy * dy <= 70.0 * 70.0) {
          mask[y * SpaceRockSprite.ROCK_SIZE + x] = 1;
        }
      }
    }
    rock.setTestMask(mask);
    world.addSprite(rock);
    world.spriteIndex.putPendingSpritesInWorld();

    // Hit at (150, 108) while rotated 0 rad.
    expect(rock.isSolidAtWorld(150, 108), isTrue);
    expect(rock.isSolidAtWorld(60, 108), isTrue);
    world.clearWorldArea(Vec2(150.0, 108.0), 20.0);
    expect(rock.isSolidAtWorld(150, 108), isFalse);
    expect(rock.isSolidAtWorld(60, 108), isTrue);

    // Network destruction update carves at the new rotated world position.
    rock.angle = 1.57079632679; // 90 deg
    expect(rock.isSolidAtWorld(108, 60), isTrue);
    world.clearFromNetworkUpdate(
        world.destructionAsNetworkUpdate(Vec2(108.0, 60.0), Vec2.ZERO, 18.0, 0, false));
    expect(rock.isSolidAtWorld(108, 60), isFalse);
  });

  test('SpaceRockSprite transfers variant and existing craters to late-joining peer',
      () async {
    WormWorld worldA = await createTestWorld("a");
    worldA.startAsServer("a");
    WormWorld worldB = await createTestWorld("b");

    final SpaceRockSprite hostRock =
        SpaceRockSprite(worldA, 0.0, 0.0, variant: 1);
    hostRock.networkId = 42; // Even ID, yet explicit variant 1!
    final Uint8List hostMask =
        Uint8List(SpaceRockSprite.ROCK_SIZE * SpaceRockSprite.ROCK_SIZE);
    hostMask.fillRange(0, hostMask.length, 1);
    hostRock.setTestMask(hostMask);

    // Host blasts a crater at (140, 108) before client B joins.
    hostRock.clearAtWorld(Vec2(140.0, 108.0), 18.0);
    expect(hostRock.isSolidAtWorld(140, 108), isFalse);

    // Keyframe update sent to newly joined client B.
    final SpriteUpdate keyframe = toSpriteUpdate(hostRock, true);

    final SpaceRockSprite remoteRock = SpaceRockSprite(worldB, 0.0, 0.0);
    remoteRock.networkId = 42;
    remoteRock.networkType = NetworkType.REMOTE;
    final Uint8List remoteMask =
        Uint8List(SpaceRockSprite.ROCK_SIZE * SpaceRockSprite.ROCK_SIZE);
    remoteMask.fillRange(0, remoteMask.length, 1);
    remoteRock.setTestMask(remoteMask);

    intListToSpriteProperties(keyframe, remoteRock);
    expect(remoteRock.variant, equals(1));
    expect(remoteRock.isSolidAtWorld(140, 108), isFalse);
    expect(remoteRock.isSolidAtWorld(70, 108), isTrue);
  });

  test('Rope pins to exact hit offset on WhaleSprite and follows movement',
      () async {
    WormWorld world = await createTestWorld("a");
    world.startAsServer("a");
    world.frameDraw();

    final LocalPlayerSprite player =
        world.spriteIndex[playerId(0)] as LocalPlayerSprite;
    world.network().getGameState().playerInfoByConnectionId("a")?.inGame = true;
    player.position = Vec2(100.0, 260.0);

    final WhaleSprite whale = WhaleSprite(world, 100.0, 100.0);
    final Rope rope = Rope.createWithOwner(world, player, 0.0, 100.0);
    // Attach at a non-center offset (180, 130) => offset (80, 30) from whale.position.
    rope.position = Vec2(180.0, 130.0);
    rope.collide(whale, null, null);
    expect(rope.locked, isTrue);
    expect(rope.lockedOnOther, equals(whale));

    whale.position = Vec2(150.0, 115.0);
    rope.frame(0.016, 1, Vec2(0.0, 0.0));
    expect(rope.position.x, closeTo(230.0, 0.01));
    expect(rope.position.y, closeTo(145.0, 0.01));
  });

  test('WorldDamageProjectile explodes on solid PixelCollidable pixels',
      () async {
    WormWorld world = await createTestWorld("a");
    world.startAsServer("a");
    world.frameDraw();

    final SpaceRockSprite rock = SpaceRockSprite(world, 100.0, 100.0, variant: 0);
    final Uint8List mask =
        Uint8List(SpaceRockSprite.ROCK_SIZE * SpaceRockSprite.ROCK_SIZE);
    for (int y = 60; y < 156; y++) {
      for (int x = 60; x < 156; x++) {
        mask[y * SpaceRockSprite.ROCK_SIZE + x] = 1;
      }
    }
    rock.setTestMask(mask);

    final WorldDamageProjectile proj =
        WorldDamageProjectile(world, 190.0, 190.0, 0, world.imageIndex());
    proj.owner = world.spriteIndex[playerId(0)] as LocalPlayerSprite;
    proj.size = Vec2(10.0, 10.0);
    proj.velocity = Vec2(80.0, 0.0);
    proj.radius = 12.0;

    // Transparent corner probe does not trigger collision.
    final WorldDamageProjectile cornerProj =
        WorldDamageProjectile(world, 105.0, 105.0, 0, world.imageIndex());
    cornerProj.size = Vec2(10.0, 10.0);
    expect(collision(rock, cornerProj, 0.016), isFalse);

    // Solid interior hit triggers explode -> remove = true.
    expect(collision(rock, proj, 0.016), isTrue);
    proj.collide(rock, null, null);
    expect(proj.remove, isTrue);
  });

  test('SpaceRockSprite sets remove = true when fewer than 16 pixels remain',
      () async {
    WormWorld world = await createTestWorld("a");
    world.startAsServer("a");

    final SpaceRockSprite rock = SpaceRockSprite(world, 0.0, 0.0, variant: 0);
    final Uint8List mask =
        Uint8List(SpaceRockSprite.ROCK_SIZE * SpaceRockSprite.ROCK_SIZE);
    // Small 10x10 patch centered at (108, 108).
    for (int y = 103; y < 113; y++) {
      for (int x = 103; x < 113; x++) {
        mask[y * SpaceRockSprite.ROCK_SIZE + x] = 1;
      }
    }
    rock.setTestMask(mask);
    expect(rock.remove, isFalse);

    rock.clearAtWorld(Vec2(108.0, 108.0), 20.0);
    expect(rock.remove, isTrue);
  });

  test('Lunar theme is 2500px wide and spawns 2 SpaceRockSprites once; Ocean spawns 1 WhaleSprite',
      () async {
    final WorldThemeSpec lunarSpec = worldThemeById(WorldThemeId.lunar);
    expect(lunarSpec.width, equals(2500));

    WormWorld lunarWorld = await createTestWorld("a");
    lunarWorld.startAsServer("a");
    lunarWorld.network().getGameState().gameStateProto.mapName =
        encodeGeneratedMapName(WorldThemeId.lunar, 1);
    lunarWorld.frameDraw();
    lunarWorld.frameDraw();

    final List<SpaceRockSprite> rocks = lunarWorld.spriteIndex
        .spriteIds()
        .map((id) => lunarWorld.spriteIndex[id])
        .whereType<SpaceRockSprite>()
        .toList();
    expect(rocks.length, equals(2));

    WormWorld oceanWorld = await createTestWorld("b");
    oceanWorld.startAsServer("b");
    oceanWorld.network().getGameState().gameStateProto.mapName =
        encodeGeneratedMapName(WorldThemeId.ocean, 1);
    oceanWorld.frameDraw();
    oceanWorld.frameDraw();

    final List<WhaleSprite> whales = oceanWorld.spriteIndex
        .spriteIds()
        .map((id) => oceanWorld.spriteIndex[id])
        .whereType<WhaleSprite>()
        .toList();
    expect(whales.length, equals(1));
  });
}
