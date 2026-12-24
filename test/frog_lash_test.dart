import 'dart:math';

import 'package:dart2d/net/state_updates.pb.dart';
import 'package:dart2d/phys/vec2.dart';
import 'package:dart2d/res/sounds.dart';
import 'package:dart2d/sprites/sprites.dart';
import 'package:dart2d/util/death_score_reporter.dart';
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

  group('Frog Lash (Mod.FROG_LASH)', () {
    test('has 6-shot mystery config, 288px capped aim guide, and stops on terrain', () async {
      final WormWorld world = await createTestWorld('a');
      world.startAsServer('a');
      world.frameDraw(0.6);
      world.frameDraw(0.6);

      final LocalPlayerSprite owner = world.playerSprite!;
      final WeaponState ws = owner.weaponState!;
      final Weapon frogLash =
          ws.weapons.firstWhere((Weapon w) => w.mod == Mod.FROG_LASH);
      expect(frogLash.isMysteryWeapon, isTrue);
      expect(frogLash.hasLaserSight, isTrue);
      expect(frogLash.shotsPerClip, equals(6));
      expect(frogLash.reloadTime, closeTo(2.2, 0.001));
      expect(frogLash.fireDelay, closeTo(0.70, 0.001));
      expect(Mod.FROG_LASH.displayName, equals('Frog Lash'));
      expect(Mod.FROG_LASH.iconIndex, equals(WeaponState.FROG_LASH_ICON_INDEX));

      // Ensure open 600x400 world so aim trace has full 288px open-air clearance.
      world.byteWorld.setWorldImage(
          world.imageIndex().imageFactory.createWithSize(600, 400));
      while (!world.byteWorld.bedrockComputed()) {
        world.byteWorld.bedrockStep();
      }
      owner.position = Vec2(40.0, 200.0);
      owner.gun.angle = 0.0;
      final LaserSightTrace trace =
          ws.computeLaserSightTrace(maxRange: FrogLashSprite.MAX_RANGE);
      expect(trace.totalDistance, closeTo(FrogLashSprite.MAX_RANGE, 0.5));

      // Place solid terrain 90px ahead of owner and fire Frog Lash.
      final Vec2 origin = owner.centerPoint();
      world.byteWorld.fillRectAt(
        Vec2(origin.x + 90.0, origin.y - 20.0),
        Vec2(20.0, 40.0),
        '#885522',
      );
      final FrogLashSprite lash =
          FrogLashSprite.createWithOwner(world, owner, owner.gun);
      world.addSprite(lash);

      for (int i = 0; i < 40 && !lash.remove; i++) {
        world.frameDraw(0.02);
      }
      expect(lash.remove, isTrue);
      expect(lash.networkType, equals(NetworkType.LOCAL));
    });

    test('deals 50 damage and steals 25 HP, 25 shield, or a proportional mix', () async {
      final WormWorld world = await createTestWorld('a');
      world.startAsServer('a');
      world.frameDraw(0.6);
      world.frameDraw(0.6);

      final LocalPlayerSprite attacker = world.playerSprite!;
      attacker.health = 50;
      attacker.gun.angle = 0.0;
      final Vec2 attackerCenter = attacker.centerPoint();

      // Create an enemy player 120px to the right.
      final PlayerInfoProto enemyInfo = PlayerInfoProto()
        ..name = 'EnemyB'
        ..connectionId = 'b'
        ..spriteId = 2000
        ..inGame = true;
      world.network().getGameState().addPlayerInfo(enemyInfo);
      final LocalPlayerSprite enemy = LocalPlayerSprite(
        world,
        world.imageIndex(),
        null,
        enemyInfo,
        Vec2(attackerCenter.x + 120.0, attackerCenter.y),
        world.imageIndex().getImageIdByName('lion88.png'),
      );
      enemy.health = LocalPlayerSprite.MAX_HEALTH;
      enemy.setCenter(Vec2(attackerCenter.x + 120.0, attackerCenter.y));
      world.addSprite(enemy);

      // 1. Unshielded hit -> 50 dmg to enemy, +25 HP to attacker.
      final FrogLashSprite lash1 =
          FrogLashSprite.createWithOwner(world, attacker, attacker.gun);
      world.addSprite(lash1);
      for (int i = 0; i < 45 && !lash1.remove; i++) {
        world.frameDraw(0.02);
      }
      expect(enemy.health, equals(LocalPlayerSprite.MAX_HEALTH - 50));
      expect(attacker.health, equals(75));

      // 2. Full shield absorbing all 50 damage -> 0 HP healed, +25 shield stolen!
      enemy.health = 80;
      final Powerup shieldBox = Powerup(
        Vec2.copy(enemy.centerPoint()),
        PowerUpType.SHIELD,
        world.imageIndex(),
      );
      shieldBox.collide(enemy, world.byteWorld, null);
      final FrogLashSprite lash2 =
          FrogLashSprite.createWithOwner(world, attacker, attacker.gun);
      world.addSprite(lash2);
      for (int i = 0; i < 45 && !lash2.remove; i++) {
        world.frameDraw(0.02);
      }
      expect(enemy.health, equals(80));
      expect(enemy.shieldPoints, equals(LocalPlayerSprite.MAX_SHIELD - 50));
      expect(attacker.health, equals(75));
      expect(attacker.shieldPoints, equals(25));

      // 3. Partial shield (20 shield + 30 HP) -> +10 shield and +15 HP stolen!
      enemy.shieldPoints = 20;
      enemy.health = 80;
      final FrogLashSprite lash3 =
          FrogLashSprite.createWithOwner(world, attacker, attacker.gun);
      world.addSprite(lash3);
      for (int i = 0; i < 45 && !lash3.remove; i++) {
        world.frameDraw(0.02);
      }
      expect(enemy.shieldPoints, equals(0));
      expect(enemy.health, equals(50));
      expect(attacker.shieldPoints, equals(35));
      expect(attacker.health, equals(90));
    });

    test('drags powerups and projectiles back to owner along retracting tongue', () async {
      final WormWorld world = await createTestWorld('a');
      world.startAsServer('a');
      world.frameDraw(0.6);
      world.frameDraw(0.6);

      final LocalPlayerSprite owner = world.playerSprite!;
      owner.health = 60;
      owner.gun.angle = 0.0;
      final Vec2 c = owner.centerPoint();

      // 1. Health powerup 140px to the right -> dragged back and picked up on arrival!
      final Powerup healthBox = Powerup(
        Vec2(c.x + 140.0, c.y),
        PowerUpType.HEALTH,
        world.imageIndex(),
      );
      healthBox.setCenter(Vec2(c.x + 140.0, c.y));
      world.addSprite(healthBox);

      final FrogLashSprite lashPowerup =
          FrogLashSprite.createWithOwner(world, owner, owner.gun);
      world.addSprite(lashPowerup);
      for (int i = 0; i < 40 && !lashPowerup.remove; i++) {
        world.frameDraw(0.02);
      }
      world.frameDraw(0.02);
      expect(healthBox.remove, isTrue);
      expect(owner.health, greaterThan(60));

      // 2. A projectile 140px to the right is also dragged back toward owner.
      final WorldDamageProjectile proj = WorldDamageProjectile(
        world,
        c.x + 140.0,
        c.y,
        world.imageIndex().getImageIdByName('cake.png'),
        world.imageIndex(),
      );
      proj.size = Vec2(16.0, 16.0);
      proj.gravityAffect = 0.0;
      proj.setCenter(Vec2(c.x + 140.0, c.y));
      world.addSprite(proj);

      final FrogLashSprite lashProj =
          FrogLashSprite.createWithOwner(world, owner, owner.gun);
      world.addSprite(lashProj);
      // Pump just past contact into retraction: projectile moves closer to owner!
      for (int i = 0; i < 12; i++) {
        world.frameDraw(0.02);
      }
      expect(proj.centerPoint().x, lessThan(c.x + 130.0));
    });

    test('E2E network sync: client firing Frog Lash replicates tongue and damage/heal state', () async {
      expectWarningContaining('Duplicate handshake received');
      expectWarningContaining('Got client enter before loading completed');
      expectWarningContaining('Dropping old data');
      expectWarningContaining('Commander data update for missing sprite');
      expectWarningContaining('Received data for missing sprite');

      final WormWorld worldA = await createTestWorld('a');
      final WormWorld worldB = await createTestWorld(
        'b',
        signalPeerOpen: false,
        selectMap: false,
        completeLoader: false,
        initByteWorld: false,
      );
      final FakeImageFactory imageFactoryB =
          worldB.imageIndex().imageFactory as FakeImageFactory;

      worldA.startAsServer('HostA');
      await signalOpen(worldB, <String>['a']);
      for (int i = 0; i < 6; i++) {
        worldA.frameDraw(0.05);
        worldB.frameDraw(0.05);
      }
      await imageFactoryB.completeAllImages();
      for (int i = 0; i < 30 && !worldB.loaderCompleted(); i++) {
        worldA.frameDraw(0.05);
        worldB.frameDraw(0.05);
      }
      expect(worldB.loaderCompleted(), isTrue);

      final LocalPlayerSprite playerA = worldA.playerSprite!;
      final LocalPlayerSprite playerB = worldB.playerSprite!;
      // Allow both players' initial spawnIn (1.0s) timers to finish without falling off-map.
      for (int i = 0; i < 6; i++) {
        playerA.velocity = Vec2(0.0, 0.0);
        playerB.velocity = Vec2(0.0, 0.0);
        worldA.frameDraw(0.22);
        worldB.frameDraw(0.22);
      }

      expect(playerA.inGame(), isTrue);
      expect(playerB.inGame(), isTrue);
      final LocalPlayerSprite playerBOnA =
          worldA.spriteIndex[playerB.networkId] as LocalPlayerSprite;
      playerA.velocity = Vec2(0.0, 0.0);
      playerB.velocity = Vec2(0.0, 0.0);
      playerA.health = 100;
      playerBOnA.health = 50;

      // Sync initial positions and commander health between A and B.
      for (int i = 0; i < 6; i++) {
        playerA.velocity = Vec2(0.0, 0.0);
        playerB.velocity = Vec2(0.0, 0.0);
        worldA.frameDraw(0.03);
        worldB.frameDraw(0.03);
      }

      final WeaponState wsB = playerB.weaponState!;
      final int frogIdx =
          wsB.weapons.indexWhere((Weapon w) => w.mod == Mod.FROG_LASH);
      expect(frogIdx, greaterThanOrEqualTo(0));
      wsB.weapons[frogIdx].unlocked = true;
      wsB.weapons[frogIdx].shotsLeft = 6;
      wsB.selectedWeaponIndex = frogIdx;
      worldA.byteWorld.clearAtRect(
          0, 0, worldA.byteWorld.width, worldA.byteWorld.height);
      worldB.byteWorld.clearAtRect(
          0, 0, worldB.byteWorld.width, worldB.byteWorld.height);
      final Vec2 from = playerB.centerPoint();
      final Vec2 to = playerA.centerPoint();
      playerB.gun.angle = atan2(to.y - from.y, to.x - from.x);

      wsB.fire();
      expect(wsB.weapons[frogIdx].shotsLeft, equals(5));
      bool sawLashOnA = false;
      for (int i = 0; i < 10; i++) {
        worldB.frameDraw(0.03);
        worldA.frameDraw(0.03);
        if (worldA.spriteIndex
            .spriteIds()
            .map((int id) => worldA.spriteIndex[id])
            .whereType<FrogLashSprite>()
            .isNotEmpty) {
          sawLashOnA = true;
        }
      }

      expect(sawLashOnA, isTrue,
          reason: 'FrogLashSprite fired by client B must replicate to commander A');
      expect(playerBOnA.health, equals(75),
          reason: 'Commander A heals client B to 75 HP');
      expect(playerB.health, equals(75),
          reason: 'Client B receives healed health (75) from commander A');
      expect(playerA.health, equals(50),
          reason: 'Player A takes 50 damage from client B Frog Lash');
      expect(Sound.FROG_LASH.url, equals('frog_lash.wav'));
      expect(Sound.FROG_HEAL.url, equals('frog_heal.wav'));
    });

    test('latching onto a projectile records ropeAttachProjectile in DeathScoreReporter', () async {
      final WormWorld world = await createTestWorld('a');
      world.startAsServer('a');
      world.frameDraw(0.6);
      world.frameDraw(0.6);

      // Ensure open 600x400 world so the projectile stays alive in open air.
      world.byteWorld.setWorldImage(
          world.imageIndex().imageFactory.createWithSize(600, 400));
      while (!world.byteWorld.bedrockComputed()) {
        world.byteWorld.bedrockStep();
      }

      final LocalPlayerSprite owner = world.playerSprite!;
      owner.position = Vec2(40.0, 200.0);
      owner.velocity = Vec2(0.0, 0.0);
      owner.gun.angle = 0.0;

      final Vec2 c = owner.centerPoint();
      final WorldDamageProjectile proj = WorldDamageProjectile(
        world,
        c.x + 140.0,
        c.y,
        world.imageIndex().getImageIdByName('cake.png'),
        world.imageIndex(),
      )
        ..size = Vec2(16.0, 16.0)
        ..gravityAffect = 0.0
        ..velocity = Vec2(0.0, 0.0)
        ..ownerId = 'enemy';
      proj.setCenter(Vec2(c.x + 140.0, c.y));
      world.addSprite(proj);

      final FrogLashSprite lash =
          FrogLashSprite.createWithOwner(world, owner, owner.gun);
      world.addSprite(lash);
      for (int i = 0; i < 12; i++) {
        world.frameDraw(0.02);
      }
      expect(proj.centerPoint().x, lessThan(c.x + 130.0));

      final DeathScoreReport? report = world.deathScoreReporter()!.evaluateDeath(
            victimId: owner.info.connectionId,
            killerId: 'enemy',
            killingMod: Mod.SNAIL,
          );
      expect(report, isNotNull);
      expect(report!.tags, contains('Roped Killer Shot'));
      expect(report.score, greaterThanOrEqualTo(
          DeathScoreReporter.ROPE_ON_KILLER_PROJECTILE_POINTS));
    });
  });
}
