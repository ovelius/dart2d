import 'package:dart2d/net/state_updates.pb.dart';
import 'package:dart2d/phys/vec2.dart';
import 'package:dart2d/sprites/sprites.dart';
import 'package:dart2d/util/util.dart';
import 'package:dart2d/weapons/abstractweapon.dart';
import 'package:dart2d/weapons/weapon_state.dart';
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
    clearEnvironment();
  });

  tearDown(() {
    clearEnvironment();
  });

  group('Pencil twist (PencilYetiProjectile)', () {
    test('is a 1-shot rare mystery weapon with Mod.PENCIL_YETI metadata and procedural icon', () async {
      final WormWorld world = await createTestWorld('a');
      world.startAsServer('a');
      world.frameDraw(0.6);
      world.frameDraw(0.6);

      final WeaponState ws = world.playerSprite!.weaponState!;
      final Weapon pencilTwist =
          ws.weapons.firstWhere((Weapon w) => w.name == 'Pencil twist');
      expect(pencilTwist.isMysteryWeapon, isTrue);
      expect(pencilTwist.shotsPerClip, equals(1));
      expect(pencilTwist.mysteryWeight, equals(WeaponState.SHARK_MYSTERY_WEIGHT));
      expect(modDisplayName(Mod.PENCIL_YETI), equals('Pencil twist'));
      expect(
        modWeaponIconIndex(Mod.PENCIL_YETI.index),
        equals(WeaponState.PENCIL_YETI_ICON_INDEX),
      );

      final FakeCanvas canvas = FakeCanvas();
      WeaponState.drawWeaponIconAt(
        canvas.context2D,
        world.imageIndex(),
        WeaponState.PENCIL_YETI_ICON_INDEX,
        0,
        0,
      );
    });

    test('sketches with pencil, then comes alive, chases, and chomps enemies', () async {
      final WormWorld worldA = await createTestWorld('a');
      worldA.startAsServer('a');
      worldA.frameDraw(0.6);
      worldA.frameDraw(0.6);
      worldA.playerSprite!.position = Vec2(100, 100);

      final PlayerInfoProto enemyInfo = PlayerInfoProto()
        ..connectionId = 'b'
        ..name = 'enemy'
        ..spriteId = 2000
        ..inGame = true;
      worldA.network().gameState.addPlayerInfo(enemyInfo);
      worldA.network().gameState.updateWithLocalKeyState('b', KeyState());
      final LocalPlayerSprite enemyOnA = LocalPlayerSprite(
        worldA,
        worldA.imageIndex(),
        null,
        enemyInfo,
        Vec2(280, 100),
        0,
      )..networkId = 2000;
      worldA.spriteIndex[2000] = enemyOnA;
      final int initialBHealth = enemyOnA.health;

      final PencilYetiProjectile yeti = PencilYetiProjectile.createWithOwner(
        worldA,
        worldA.playerSprite!,
        worldA.playerSprite!.gun,
      );
      worldA.addSprite(yeti);

      final FakeCanvas canvas = FakeCanvas();

      // Phase 1: sketching -> stays motionless and renders sketch + pencil.
      expect(yeti.isSketching, isTrue);
      for (int i = 0; i < 10; i++) {
        yeti.frame(0.2, 1);
        yeti.draw(canvas.context2D, false);
      }
      expect(yeti.isSketching, isTrue);
      expect(yeti.velocity.x, equals(0.0));
      expect(yeti.velocity.y, equals(0.0));

      // Cross RELEASE_TIME + TARGET_LOCK_PAUSE_SECONDS -> yeti comes alive and chases enemyOnA.
      yeti.frame(PencilYetiProjectile.RELEASE_TIME - 1.9, 1);
      expect(yeti.isSketching, isFalse);
      expect(yeti.isInIntro, isFalse);
      yeti.frame(PencilYetiProjectile.TARGET_LOCK_PAUSE_SECONDS + 0.05, 1);
      expect(yeti.velocity.x, greaterThan(0.0));
      yeti.draw(canvas.context2D, false);

      // Simulate contact bite against enemy player on commander.
      yeti.setCenter(enemyOnA.centerPoint());
      yeti.collide(enemyOnA, worldA.byteWorld, null);

      expect(enemyOnA.health, equals(initialBHealth - PencilYetiProjectile.BITE_DAMAGE));
      expect(yeti.isBiting, isTrue);
      yeti.draw(canvas.context2D, false);
    });

    test('replicates sketch/alive/bite state across SpriteConstructor.PENCIL_YETI', () async {
      final WormWorld world = await createTestWorld('a');
      world.startAsServer('a');
      world.frameDraw(0.6);
      world.frameDraw(0.6);

      final PencilYetiProjectile src = PencilYetiProjectile.createWithOwner(
        world,
        world.playerSprite!,
        world.playerSprite!.gun,
      );
      final double postIntroAge = PencilYetiProjectile.RELEASE_TIME + 0.2;
      src.frame(postIntroAge, 1);
      final ExtraSpriteData data = src.addExtraNetworkData();

      final MovingSprite? dst = SpriteIndex.fromWorldByIndex(
        world,
        9999,
        'a',
        SpriteConstructor.PENCIL_YETI,
      );
      expect(dst, isA<PencilYetiProjectile>());
      final PencilYetiProjectile remoteYeti = dst! as PencilYetiProjectile;
      remoteYeti.parseExtraNetworkData(data);

      expect(remoteYeti.isSketching, isFalse);
      expect(remoteYeti.age, closeTo(postIntroAge, 0.01));
    });

    test('dart gun damages yeti incrementally instead of one-shotting it', () async {
      final WormWorld world = await createTestWorld('a');
      world.startAsServer('a');
      world.frameDraw(0.6);
      world.frameDraw(0.6);

      final PencilYetiProjectile yeti = PencilYetiProjectile.createWithOwner(
        world,
        world.playerSprite!,
        world.playerSprite!.gun,
      );
      world.addSprite(yeti);

      final DartProjectile dart = DartProjectile.createWithOwner(
        world,
        world.playerSprite!,
        15,
        world.playerSprite!.gun,
      );
      dart.collide(yeti, world.byteWorld, null);

      expect(dart.remove, isTrue);
      expect(yeti.remove, isFalse);
      expect(yeti.health, equals(PencilYetiProjectile.BASE_HEALTH - 15));
    });

    test('turns rogue and hunts owner with no kill credit after ROGUE_OWNER_DAMAGE_THRESHOLD owner damage', () async {
      final WormWorld world = await createTestWorld('a');
      world.startAsServer('a');
      world.frameDraw(0.6);
      world.frameDraw(0.6);

      final LocalPlayerSprite owner = world.playerSprite!;
      owner.position = Vec2(100, 100);
      final PencilYetiProjectile yeti = PencilYetiProjectile.createWithOwner(
        world,
        owner,
        owner.gun,
      );
      yeti.setCenter(Vec2(220, 100));
      world.addSprite(yeti);

      // Deal ROGUE_OWNER_DAMAGE_THRESHOLD (80) damage from the owner.
      yeti.takeDamage(
          PencilYetiProjectile.ROGUE_OWNER_DAMAGE_THRESHOLD, owner, Mod.DARTGUN);

      expect(yeti.isRogue, isTrue);
      expect(yeti.owner, isNull);
      expect(yeti.remove, isFalse);

      // Advance past intro + target lock pause: rogue yeti now targets its former owner.
      yeti.frame(PencilYetiProjectile.RELEASE_TIME + 0.05, 1);
      yeti.frame(PencilYetiProjectile.TARGET_LOCK_PAUSE_SECONDS + 0.05, 1);
      expect(yeti.lockedTargetId, equals(owner.networkId));
      expect(yeti.velocity.x, lessThan(0.0));
      yeti.draw(FakeCanvas().context2D, false);

      // Lethal bite on former owner awards no score to anyone.
      owner.health = 10;
      final int initialScore = owner.info.score;
      yeti.setCenter(owner.centerPoint());
      yeti.collide(owner, world.byteWorld, null);

      expect(owner.health, lessThanOrEqualTo(0));
      expect(owner.info.score, equals(initialScore));
    });

    test('resolveTerrainCollision climbs small slopes without wall-hit and stops on tall walls', () async {
      final WormWorld world = await createTestWorld('a');
      world.startAsServer('a');
      world.frameDraw(0.6);
      world.frameDraw(0.6);

      final byteWorld = world.byteWorld;
      byteWorld.setWorldImage(
          world.imageIndex().imageFactory.createWithSize(400, 300));
      while (!byteWorld.bedrockComputed()) {
        byteWorld.bedrockStep();
      }
      // Solid floor at y = 200..240, plus a 2px-high slope step at x = 140..160.
      byteWorld.fillRectAt(Vec2(80.0, 200.0), Vec2(120.0, 40.0), '#000000');
      byteWorld.fillRectAt(Vec2(140.0, 198.0), Vec2(20.0, 2.0), '#000000');

      final PencilYetiProjectile yeti = PencilYetiProjectile.createWithOwner(
        world,
        world.playerSprite!,
        world.playerSprite!.gun,
      );
      yeti.position = Vec2(100, 200 - yeti.size.y);
      yeti.velocity = Vec2(100.0, 0.0);

      // Gentle 2px step triggers DIR_BELOW | DIR_RIGHT -> climbs smoothly, no hitWall.
      final slopeRes = yeti.resolveTerrainCollision(
        byteWorld,
        MovingSprite.DIR_BELOW | MovingSprite.DIR_RIGHT,
        bounciness: 0.0,
        walkableHillHeight: LocalPlayerSprite.WALKABLE_HILL_PIXEL_HEIGHT,
      );
      expect(slopeRes.onGround, isTrue);
      expect(slopeRes.hitWall, isFalse);

      // Tall wall (20px) triggers DIR_BELOW | DIR_RIGHT -> hitWall is true and yeti stops X.
      byteWorld.fillRectAt(Vec2(165.0, 180.0), Vec2(10.0, 20.0), '#000000');
      yeti.frame(PencilYetiProjectile.RELEASE_TIME + 0.05, 1);
      yeti.position = Vec2(165 - yeti.size.x, 200 - yeti.size.y);
      yeti.velocity = Vec2(100.0, 0.0);
      final wallRes = yeti.resolveTerrainCollision(
        byteWorld,
        MovingSprite.DIR_BELOW | MovingSprite.DIR_RIGHT,
        bounciness: 0.0,
        walkableHillHeight: LocalPlayerSprite.WALKABLE_HILL_PIXEL_HEIGHT,
      );
      expect(wallRes.hitWall, isTrue);
      yeti.position = Vec2(165 - yeti.size.x, 200 - yeti.size.y);
      yeti.velocity = Vec2(100.0, 0.0);
      yeti.collide(null, byteWorld, MovingSprite.DIR_BELOW | MovingSprite.DIR_RIGHT);
      expect(yeti.velocity.x, equals(0.0));
    });

    test('keeps existing locked target unless another player is 30% closer', () async {
      expectWarningContaining('Duplicate handshake received');
      expectWarningContaining('Received offer from peer that has connection');
      final WormWorld worldA = await createTestWorld('a');
      final WormWorld worldB = await createTestWorld('b');
      final WormWorld worldC = await createTestWorld('c');
      worldA.startAsServer('a');
      worldA.frameDraw(0.05);
      worldB.connectTo('a', 'b');
      worldC.connectTo('a', 'c');
      for (int i = 0; i < 6; i++) {
        worldA.frameDraw(0.05);
        worldB.frameDraw(0.05);
        worldC.frameDraw(0.05);
      }

      final LocalPlayerSprite enemyB = worldA.spriteIndex[playerId(1)]! as LocalPlayerSprite;
      final LocalPlayerSprite enemyC = worldA.spriteIndex[playerId(2)]! as LocalPlayerSprite;
      enemyB.info.inGame = true;
      enemyB.health = 100;
      enemyC.info.inGame = true;
      enemyC.health = 100;

      final PencilYetiProjectile yeti = PencilYetiProjectile.createWithOwner(
        worldA,
        worldA.playerSprite!,
        worldA.playerSprite!.gun,
      );
      yeti.setCenter(Vec2(100.0, 200.0));
      enemyB.setCenter(Vec2(200.0, 200.0)); // 100px away
      enemyC.setCenter(Vec2(300.0, 200.0)); // 200px away
      worldA.addSprite(yeti);

      // Finish intro and lock onto enemyB (100px).
      yeti.frame(PencilYetiProjectile.RELEASE_TIME + 0.05, 1);
      expect(yeti.lockedTargetId, equals(enemyB.networkId));

      // Move enemyC to 80px (only 20% closer than 100px) -> must keep enemyB.
      enemyB.setCenter(Vec2(200.0, 200.0));
      enemyC.setCenter(Vec2(180.0, 200.0));
      expect(yeti.nearestHostileTarget()?.networkId, equals(enemyB.networkId));

      // Move enemyC to 65px (>30% closer than 100px) -> switches to enemyC.
      enemyC.setCenter(Vec2(165.0, 200.0));
      expect(yeti.nearestHostileTarget()?.networkId, equals(enemyC.networkId));
    });
  });
}
