import 'dart:typed_data';

import 'package:dart2d/phys/phys.dart';
import 'package:dart2d/phys/vec2.dart';
import 'package:dart2d/sprites/sprites.dart';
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
}
