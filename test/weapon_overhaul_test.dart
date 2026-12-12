import 'dart:math';

import 'package:clock/clock.dart';

import 'package:dart2d/bindings/annotations.dart';
import 'package:dart2d/net/net.dart';
import 'package:dart2d/net/state_updates.pb.dart';
import 'package:dart2d/phys/phys.dart';
import 'package:dart2d/phys/vec2.dart';
import 'package:dart2d/res/sounds.dart';
import 'package:dart2d/sprites/sprites.dart';
import 'package:dart2d/util/util.dart';
import 'package:dart2d/weapons/abstractweapon.dart';
import 'package:dart2d/weapons/weapon_state.dart';
import 'package:dart2d/worlds/powerup_manager.dart';
import 'package:dart2d/worlds/world_util.dart';
import 'package:dart2d/worlds/worm_world.dart';
import 'package:test/test.dart';
import 'package:web/web.dart';

import 'lib/test_factories.dart';
import 'lib/test_injector.dart';
import 'lib/test_lib.dart';

void main() {
  setUpAll(() {
    configureDependencies();
  });

  setUp(() {
    logOutputForTest();
    configParameters.clear();
    clearEnvironment();
  });

  tearDown(() {
    configParameters.clear();
    clearEnvironment();
  });

  group('Weapon overhaul: starter loadout, mystery roulette, balance, and sandbox mode', () {
    test('Default loadout restricts selection to 4 starter weapons and applies Snailgun & Turbo Mole balance', () async {
      final WormWorld world = await createTestWorld('a');
      world.startAsServer('a');
      world.frameDraw(0.6);
      world.frameDraw(0.6);

      final LocalPlayerSprite player =
          world.spriteIndex[playerId(0)] as LocalPlayerSprite;
      final WeaponState ws = player.weaponState!;

      // 1. Only Brick builder, Shotgun, Dart gun, and Zooka are selectable by default.
      final List<String> starterNames = ws
          .availableWeaponIndices()
          .map((int i) => ws.weapons[i].name)
          .toList();
      expect(
        starterNames,
        unorderedEquals(<String>[
          'Brick builder',
          'Chicken shooter',
          'Dart gun',
          'Zooka',
        ]),
      );

      // Cycling nextWeapon / prevWeapon never lands on a locked mystery weapon.
      final Set<String> visitedNext = <String>{};
      for (int i = 0; i < 12; i++) {
        ws.nextWeapon();
        visitedNext.add(ws.selectedWeaponName);
        expect(ws.getSelectedWeapon().isMysteryWeapon, isFalse);
      }
      expect(visitedNext, hasLength(4));

      final Set<String> visitedPrev = <String>{};
      for (int i = 0; i < 12; i++) {
        ws.prevWeapon();
        visitedPrev.add(ws.selectedWeaponName);
        expect(ws.getSelectedWeapon().isMysteryWeapon, isFalse);
      }
      expect(visitedPrev, hasLength(4));

      // Radial wheel selector only picks from the 4 starter weapons.
      for (int a = 0; a < 16; a++) {
        final double angle = (pi * 2 / 16) * a;
        ws.weaponStateSelector(
            Point<int>((cos(angle) * 120).round(), (sin(angle) * 120).round()));
        expect(ws.getSelectedWeapon().isMysteryWeapon, isFalse);
      }

      // 2. Balance checks:
      // - Snailgun: magazine lowered (4 -> 3) and half fire rate (fireDelay 0.3 -> 0.6).
      final Weapon snailgun =
          ws.weapons.firstWhere((Weapon w) => w.name == 'Snailgun');
      expect(snailgun.isMysteryWeapon, isTrue);
      expect(snailgun.shotsPerClip, equals(3));
      expect(snailgun.fireDelay, closeTo(0.6, 1e-6));

      // - Turbo Mole: magazine doubled (2 -> 4).
      final Weapon mole =
          ws.weapons.firstWhere((Weapon w) => w.name == 'Turbo Mole');
      expect(mole.isMysteryWeapon, isTrue);
      expect(mole.shotsPerClip, equals(4));
    });

    test('Mystery powerup spins Mario Kart roulette with sounds, grants one-time magazine, and disappears when empty', () async {
      final WormWorld world = await createTestWorld('a');
      world.byteWorld
          .setWorldImage(world.imageIndex().imageFactory.createWithSize(800, 500));
      while (!world.byteWorld.bedrockComputed()) {
        world.byteWorld.bedrockStep();
      }
      final Sounds sounds = getIt<Sounds>();
      final FakeSoundFactory soundFactory =
          getIt<SoundFactory>() as FakeSoundFactory;
      sounds.preloadSounds();
      await soundFactory.loadAllAudio();
      soundFactory.resetPlayedSounds();

      world.startAsServer('a');
      world.frameDraw(0.6);
      world.frameDraw(0.6);

      final LocalPlayerSprite player =
          world.spriteIndex[playerId(0)] as LocalPlayerSprite;
      final WeaponState ws = player.weaponState!;
      final FakeCanvas canvas = FakeCanvas();

      // Remember starter weapon ("Dart gun") before picking up mystery box.
      final int dartIdx =
          ws.weapons.indexWhere((Weapon w) => w.name == 'Dart gun');
      ws.selectedWeaponIndex = dartIdx;
      ws.nextWeapon();
      ws.prevWeapon();
      expect(ws.selectedWeaponIndex, equals(dartIdx));

      // Collide with PowerUpType.POWERUP -> starts roulette spin!
      final Powerup mysteryBox =
          Powerup(Vec2.copy(player.position), PowerUpType.POWERUP, world.imageIndex());
      mysteryBox.collide(player, null, null);
      expect(mysteryBox.remove, isTrue);
      expect(ws.isRouletteSpinning, isTrue);
      expect(ws.isRouletteRevealing, isFalse);

      final int wonIdx = ws.rouletteTargetWeaponIndex;
      expect(wonIdx, greaterThanOrEqualTo(0));
      final Weapon wonWeapon = ws.weapons[wonIdx];
      expect(wonWeapon.isMysteryWeapon, isTrue);
      // Not unlocked yet while wheel is still spinning!
      expect(wonWeapon.unlocked, isFalse);

      // Step through the spin (1.85s total) and verify HUD rendering + tick sounds.
      final Set<int> displayedDuringSpin = <int>{};
      for (int i = 0; i < 18; i++) {
        ws.think(0.10);
        if (ws.isRouletteSpinning) {
          displayedDuringSpin.add(ws.rouletteDisplayWeaponIndex);
        }
        ws.drawWeaponHelper(canvas.context2D, const Point<int>(700, 80), true);
        await Future<void>.delayed(const Duration(milliseconds: 15));
      }
      expect(displayedDuringSpin.length, greaterThan(3),
          reason: 'Roulette should visibly cycle across multiple mystery weapons');
      expect(soundFactory.getTotalPlayOuts(Sound.ROULETTE_TICK), greaterThan(5),
          reason: 'Roulette should play ticking sounds as slots cycle');

      // Finish the final 0.15s -> lands on winner, plays Sound.ROULETTE_WIN, unlocks & equips!
      ws.think(0.15);
      await Future<void>.delayed(const Duration(milliseconds: 25));
      expect(ws.isRouletteSpinning, isFalse);
      expect(ws.isRouletteRevealing, isTrue);
      expect(soundFactory.getTotalPlayOuts(Sound.ROULETTE_WIN), equals(1));
      expect(wonWeapon.unlocked, isTrue);
      expect(wonWeapon.shotsLeft, equals(wonWeapon.shotsPerClip));
      expect(ws.selectedWeaponIndex, equals(wonIdx));
      expect(ws.availableWeaponIndices(), contains(wonIdx));
      expect(ws.availableWeaponIndices(), hasLength(5));

      // Draw winner reveal celebration banner cleanly.
      ws.drawWeaponHelper(canvas.context2D, const Point<int>(700, 80), true);

      // Drain the entire one-time magazine -> weapon must NOT reload; it disappears
      // immediately and switches back to the starter weapon (Dart gun)!
      final int totalClip = wonWeapon.shotsPerClip;
      for (int shot = 0; shot < totalClip; shot++) {
        wonWeapon.untilNextFire = 0.0;
        ws.fire();
      }
      expect(wonWeapon.shotsLeft, equals(0));
      expect(wonWeapon.unlocked, isFalse);
      expect(wonWeapon.reloading(), isFalse);
      expect(ws.isWeaponAvailable(wonIdx), isFalse);
      expect(ws.availableWeaponIndices(), hasLength(4));
      expect(ws.selectedWeaponIndex, equals(dartIdx),
          reason: 'Depleting one-time mystery magazine should revert to starter weapon');

      // Advancing 20 seconds never reloads or restores the depleted mystery weapon.
      ws.think(20.0);
      expect(wonWeapon.unlocked, isFalse);
      expect(wonWeapon.shotsLeft, equals(0));
      expect(ws.availableWeaponIndices(), hasLength(4));
    });

    test('URL parameter sandbox removes mystery powerups and unlocks all weapons permanently with normal reloads', () async {
      configParameters['sandbox'] = <String>[''];
      final WormWorld world = await createTestWorld('a');
      world.byteWorld
          .setWorldImage(world.imageIndex().imageFactory.createWithSize(800, 500));
      while (!world.byteWorld.bedrockComputed()) {
        world.byteWorld.bedrockStep();
      }
      world.startAsServer('a');
      world.frameDraw(0.6);
      world.frameDraw(0.6);

      expect(world.config().getBool(ConfigParam.SANDBOX), isTrue);
      final PowerupManager pm = world.powerupManager()!;
      expect(pm.mysteryPowerupEnabled, isFalse);
      expect(pm.spawnableTypes, isNot(contains(PowerUpType.POWERUP)));

      // Spawn many random powerups -> PowerUpType.POWERUP never appears in sandbox mode.
      for (int i = 0; i < 30; i++) {
        pm.reset();
        for (int j = 0; j < PowerupManager.MAX_POWERUPS; j++) {
          pm.addNewRandomPowerup();
        }
        for (final Powerup p in pm.activePowerups) {
          expect(p.type, isNot(equals(PowerUpType.POWERUP)));
        }
      }

      // All 14 weapons are selectable at all times in sandbox mode, and mystery
      // weapons reload normally instead of disappearing after one clip!
      final LocalPlayerSprite player =
          world.spriteIndex[playerId(0)] as LocalPlayerSprite;
      final WeaponState ws = player.weaponState!;
      expect(ws.isSandboxMode, isTrue);
      expect(ws.availableWeaponIndices(), hasLength(ws.weapons.length));

      final int snailIdx =
          ws.weapons.indexWhere((Weapon w) => w.name == 'Snailgun');
      ws.selectedWeaponIndex = snailIdx;
      final Weapon snailgun = ws.weapons[snailIdx];
      for (int i = 0; i < snailgun.shotsPerClip; i++) {
        snailgun.untilNextFire = 0.0;
        ws.fire();
      }
      expect(snailgun.shotsLeft, equals(0));
      expect(snailgun.reloading(), isTrue,
          reason: 'In sandbox mode, mystery weapons should reload instead of disappearing');
      expect(ws.selectedWeaponIndex, equals(snailIdx));
      expect(ws.isWeaponAvailable(snailIdx), isTrue);

      ws.think(snailgun.reloadTime + 0.2);
      expect(snailgun.reloading(), isFalse);
      expect(snailgun.shotsLeft, equals(snailgun.shotsPerClip));
    });

    test('Sandbox mode is stored on GameState and preserved across commander switches', () async {
      throwIfLoggingUnexpected = false;
      configParameters['sandbox'] = <String>[''];
      final WormWorld worldA = await createTestWorld('a');
      worldA.network().disableCommandTransferHeuristicForTest = true;
      worldA.drawFps().setFpsForTest(60.0);
      expect(worldA.config().getBool(ConfigParam.SANDBOX), isTrue);
      worldA.startAsServer('nameA');
      expect(worldA.network().getGameState().gameStateProto.sandboxMode, isTrue);

      configParameters.clear();
      final WormWorld worldB = await createTestWorld('b');
      worldB.network().disableCommandTransferHeuristicForTest = true;
      worldB.drawFps().setFpsForTest(60.0);
      expect(worldB.config().getBool(ConfigParam.SANDBOX), isFalse);

      worldA.frameDraw(0.1);

      worldB.connectTo('a', 'nameB');
      worldB.network().getServerConnection()!.sendClientEnter();

      for (int i = 0; i < 12; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT);
        worldB.frameDraw(KEY_FRAME_DEFAULT);
        worldA.drawFps().setFpsForTest(60.0);
        worldB.drawFps().setFpsForTest(60.0);
      }

      // Client B (without local ?sandbox param) inherits sandboxMode from GameState.
      expect(worldB.network().getGameState().gameStateProto.sandboxMode, isTrue);
      expect(worldB.powerupManager()!.mysteryPowerupEnabled, isFalse);
      expect(worldB.playerSprite!.weaponState!.isSandboxMode, isTrue);

      // Disconnect commander A so B takes over as commander and verify sandboxMode stays active.
      worldA.network().peer.connections['b']!.close('commander left');
      worldB.frameDraw(KEY_FRAME_DEFAULT);
      expect(worldB.network().isCommander(), isTrue);
      expect(worldB.network().getGameState().gameStateProto.sandboxMode, isTrue);
      expect(worldB.powerupManager()!.mysteryPowerupEnabled, isFalse);
      expect(worldB.playerSprite!.weaponState!.isSandboxMode, isTrue);
    });

    test('Multiplayer client picking up mystery powerup syncs roulette spin, unlocked magazine, and depletion', () async {
      throwIfLoggingUnexpected = false;
      final WormWorld worldA = await createTestWorld('a');
      final WormWorld worldB = await createTestWorld('b');
      worldA.network().disableCommandTransferHeuristicForTest = true;
      worldB.network().disableCommandTransferHeuristicForTest = true;
      worldA.drawFps().setFpsForTest(60.0);
      worldB.drawFps().setFpsForTest(60.0);

      worldA.startAsServer('nameA');
      worldA.frameDraw(0.1);
      worldB.connectTo('a', 'nameB');
      worldB.network().getServerConnection()!.sendClientEnter();

      for (int i = 0; i < 12; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT);
        worldB.frameDraw(KEY_FRAME_DEFAULT);
        worldA.drawFps().setFpsForTest(60.0);
        worldB.drawFps().setFpsForTest(60.0);
      }

      for (final WormWorld w in <WormWorld>[worldA, worldB]) {
        w.byteWorld.setWorldImage(w.imageIndex().imageFactory.createWithSize(600, 400));
        while (!w.byteWorld.bedrockComputed()) {
          w.byteWorld.bedrockStep();
        }
        w.byteWorld.fillRectAt(Vec2(0.0, 320.0), Vec2(600.0, 80.0), '#444444');
      }

      final LocalPlayerSprite playerBOnA =
          worldA.spriteIndex[playerId(1)] as LocalPlayerSprite;
      final LocalPlayerSprite playerBOnB =
          worldB.spriteIndex[playerId(1)] as LocalPlayerSprite;
      expect(playerBOnB.weaponState!.availableWeaponIndices(), hasLength(4));

      // Force a deterministic 1-shot mystery weapon ("Cat litter box") on commander A
      // when Client B picks up PowerUpType.POWERUP, and verify sync to Client B!
      final int litterIdx = playerBOnA.weaponState!.weapons
          .indexWhere((Weapon w) => w.name == 'Cat litter box');
      playerBOnA.weaponState!.triggerMysteryRoulette(forcedWeaponIndex: litterIdx);
      expect(playerBOnA.weaponState!.isRouletteSpinning, isTrue);

      // Step short 60ms network frames (~0.24s < 1.85s): Client B starts spinning toward the exact same target!
      for (int i = 0; i < 4; i++) {
        worldA.frameDraw(0.06);
        worldB.frameDraw(0.06);
        worldA.drawFps().setFpsForTest(60.0);
        worldB.drawFps().setFpsForTest(60.0);
      }
      expect(playerBOnB.weaponState!.rouletteTargetWeaponIndex, equals(litterIdx));
      expect(playerBOnB.weaponState!.isRouletteSpinning, isTrue);

      // Advance past ROULETTE_SPIN_DURATION (1.85s) on both worlds -> unlocks & equips on both!
      for (int i = 0; i < 36; i++) {
        worldA.frameDraw(0.06);
        worldB.frameDraw(0.06);
        worldA.drawFps().setFpsForTest(60.0);
        worldB.drawFps().setFpsForTest(60.0);
      }
      expect(playerBOnA.weaponState!.isWeaponAvailable(litterIdx), isTrue);
      expect(playerBOnB.weaponState!.isWeaponAvailable(litterIdx), isTrue);
      expect(playerBOnB.weaponState!.selectedWeaponIndex, equals(litterIdx));

      // Client B presses Fire -> spends the 1-shot magazine on commander A and syncs
      // depletion back to Client B so the weapon disappears on both peers!
      worldB.localKeyState.onKeyDown(KeyCodeDart.F);
      for (int i = 0; i < 6; i++) {
        worldB.frameDraw(KEY_FRAME_DEFAULT);
        worldA.frameDraw(KEY_FRAME_DEFAULT);
        worldA.drawFps().setFpsForTest(60.0);
        worldB.drawFps().setFpsForTest(60.0);
      }
      worldB.localKeyState.onKeyUp(KeyCodeDart.F);

      expect(playerBOnA.weaponState!.isWeaponAvailable(litterIdx), isFalse);
      expect(playerBOnB.weaponState!.isWeaponAvailable(litterIdx), isFalse);
      expect(playerBOnB.weaponState!.availableWeaponIndices(), hasLength(4));
      expect(playerBOnB.weaponState!.getSelectedWeapon().isMysteryWeapon, isFalse);
    });

    test('When mystery powerups are enabled, at least half of active and spawned powerups are mystery powerups', () async {
      final WormWorld world = await createTestWorld('a');
      world.byteWorld
          .setWorldImage(world.imageIndex().imageFactory.createWithSize(800, 500));
      while (!world.byteWorld.bedrockComputed()) {
        world.byteWorld.bedrockStep();
      }
      final PowerupManager pm = world.powerupManager()!;
      expect(pm.mysteryPowerupEnabled, isTrue);

      int totalSpawned = 0;
      int totalMystery = 0;
      int totalNonMystery = 0;

      // Verify across 50 full-cap batches that EVERY batch at 2 and 4 active powerups
      // has >= 50% mystery powerups, while other powerups still spawn too!
      for (int trial = 0; trial < 50; trial++) {
        pm.reset();
        pm.addNewRandomPowerup();
        pm.addNewRandomPowerup();
        final int mysteryAtTwo = pm.activePowerups
            .where((Powerup p) => p.type == PowerUpType.POWERUP)
            .length;
        expect(mysteryAtTwo, greaterThanOrEqualTo(1),
            reason: 'At least half (1 of 2) active powerups must be mystery powerups');

        pm.addNewRandomPowerup();
        pm.addNewRandomPowerup();
        expect(pm.activePowerups, hasLength(4));
        final int mysteryAtFour = pm.activePowerups
            .where((Powerup p) => p.type == PowerUpType.POWERUP)
            .length;
        expect(mysteryAtFour, greaterThanOrEqualTo(2),
            reason: 'At least half (2 of 4) active powerups must be mystery powerups');

        totalSpawned += 4;
        totalMystery += mysteryAtFour;
        totalNonMystery += (4 - mysteryAtFour);
      }

      expect(totalMystery, greaterThanOrEqualTo(totalSpawned ~/ 2));
      expect(totalNonMystery, greaterThan(0),
          reason: 'Health, shield, and jetpack powerups should still spawn alongside mystery boxes');
    });

    test('Superbingo probability scales by deficit and last place player gets full health on mystery pickup unless tied', () async {
      // 1. Verify Superbingo probability curve (1% for leader -> 80% at 50% behind).
      final BingoProbabilities leader = WeaponState.computeBingoProbabilitiesFor(
        playerScore: 6,
        leaderScore: 6,
        maxFrags: 10,
      );
      expect(leader.superBingo, closeTo(0.01, 1e-6));

      final BingoProbabilities quarterBehind =
          WeaponState.computeBingoProbabilitiesFor(
        playerScore: 4,
        leaderScore: 6,
        maxFrags: 8, // 2/8 = 25% behind
      );
      expect(quarterBehind.superBingo, greaterThan(leader.superBingo));
      expect(quarterBehind.superBingo, lessThan(0.80));

      final BingoProbabilities halfBehind =
          WeaponState.computeBingoProbabilitiesFor(
        playerScore: 2,
        leaderScore: 7,
        maxFrags: 10, // 5/10 = 50% behind -> 80% Superbingo!
      );
      expect(halfBehind.superBingo, closeTo(0.80, 1e-6));

      // 2. Verify solo / tied players do NOT get full health, while strict last place DOES.
      final WormWorld soloWorld = await createTestWorld('solo');
      soloWorld.startAsServer('solo');
      soloWorld.frameDraw(0.6);
      soloWorld.frameDraw(0.6);
      final LocalPlayerSprite soloPlayer =
          soloWorld.spriteIndex[playerId(0)] as LocalPlayerSprite;
      soloPlayer.health = 35;
      expect(soloPlayer.weaponState!.isStrictlyLastPlace(), isFalse);
      soloPlayer.weaponState!.triggerMysteryRoulette(bingoRollOverride: 0.99);
      expect(soloPlayer.health, equals(35));

      final WormWorld worldA = await createTestWorld('la');
      final WormWorld worldB = await createTestWorld('lb');
      worldA.network().disableCommandTransferHeuristicForTest = true;
      worldB.network().disableCommandTransferHeuristicForTest = true;
      worldA.startAsServer('nameA');
      worldA.frameDraw(0.1);
      worldB.connectTo('la', 'nameB');
      worldB.network().getServerConnection()!.sendClientEnter();
      for (int i = 0; i < 8; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT);
        worldB.frameDraw(KEY_FRAME_DEFAULT);
      }

      final LocalPlayerSprite playerBOnA =
          worldA.spriteIndex[playerId(1)] as LocalPlayerSprite;

      // Tied game [4, 4] -> not strictly last place -> no full-health restore!
      worldA.network().getGameState().playerInfoByConnectionId('la')!.score = 4;
      worldA.network().getGameState().playerInfoByConnectionId('lb')!.score = 4;
      playerBOnA.health = 40;
      playerBOnA.shieldPoints = 0;
      expect(playerBOnA.weaponState!.isStrictlyLastPlace(), isFalse);
      playerBOnA.weaponState!.triggerMysteryRoulette(bingoRollOverride: 0.99);
      expect(playerBOnA.health, equals(40));

      // Strictly last place ([4, 2]) -> picking up mystery restores full health immediately (without shield)!
      worldA.network().getGameState().playerInfoByConnectionId('lb')!.score = 2;
      playerBOnA.health = 35;
      playerBOnA.shieldPoints = 0;
      expect(playerBOnA.weaponState!.isStrictlyLastPlace(), isTrue);
      playerBOnA.weaponState!.triggerMysteryRoulette(bingoRollOverride: 0.99);
      expect(playerBOnA.weaponState!.rouletteBingoTier, equals(BingoTier.none));
      expect(playerBOnA.health, equals(LocalPlayerSprite.MAX_HEALTH));
      expect(playerBOnA.shieldPoints, equals(0),
          reason: 'Last-place mercy heal restores full health only, not shield');
      final FakeCanvas canvas = FakeCanvas();
      playerBOnA.weaponState!
          .drawWeaponHelper(canvas.context2D, const Point<int>(700, 80), true);
      playerBOnA.draw(canvas.context2D, false);
    });

    test('Trailing player 50% behind leader rolls Superbingo (80% chance) and syncs full shield + full health + jackpot aura over network', () async {
      throwIfLoggingUnexpected = false;
      final WormWorld worldA = await createTestWorld('a');
      final WormWorld worldB = await createTestWorld('b');
      worldA.network().disableCommandTransferHeuristicForTest = true;
      worldB.network().disableCommandTransferHeuristicForTest = true;
      worldA.drawFps().setFpsForTest(60.0);
      worldB.drawFps().setFpsForTest(60.0);

      worldA.startAsServer('nameA');
      worldA.frameDraw(0.1);
      worldB.connectTo('a', 'nameB');
      worldB.network().getServerConnection()!.sendClientEnter();

      for (int i = 0; i < 12; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT);
        worldB.frameDraw(KEY_FRAME_DEFAULT);
        worldA.drawFps().setFpsForTest(60.0);
        worldB.drawFps().setFpsForTest(60.0);
      }

      for (final WormWorld w in <WormWorld>[worldA, worldB]) {
        w.byteWorld.setWorldImage(w.imageIndex().imageFactory.createWithSize(600, 400));
        while (!w.byteWorld.bedrockComputed()) {
          w.byteWorld.bedrockStep();
        }
        w.byteWorld.fillRectAt(Vec2(0.0, 320.0), Vec2(600.0, 80.0), '#444444');
      }

      // Leader A has 7 frags, trailing player B has 2 frags (5/10 = 50% of maxFrags behind!).
      worldA.network().getGameState().playerInfoByConnectionId('a')!.score = 7;
      worldA.network().getGameState().playerInfoByConnectionId('b')!.score = 2;
      worldA.network().getGameState().markAsUrgent();

      final LocalPlayerSprite playerAOnA =
          worldA.spriteIndex[playerId(0)] as LocalPlayerSprite;
      final LocalPlayerSprite playerBOnA =
          worldA.spriteIndex[playerId(1)] as LocalPlayerSprite;
      final LocalPlayerSprite playerBOnB =
          worldB.spriteIndex[playerId(1)] as LocalPlayerSprite;

      playerBOnA.health = 28;
      playerBOnA.shieldPoints = 0;

      // Leader A only has 1% Superbingo, whereas trailing B (50% behind) has 80% Superbingo!
      expect(playerAOnA.weaponState!.currentBingoProbabilities().superBingo,
          closeTo(0.01, 1e-6));
      expect(playerBOnA.weaponState!.currentBingoProbabilities().superBingo,
          closeTo(0.80, 1e-6));

      // A roll of 0.65 gives Leader A nothing, but gives trailing Client B a SUPERBINGO!
      expect(playerAOnA.weaponState!.rollBingoTier(0.65), equals(BingoTier.none));
      playerBOnA.weaponState!.triggerMysteryRoulette(bingoRollOverride: 0.65);
      expect(playerBOnA.weaponState!.rouletteBingoTier, equals(BingoTier.superBingo));

      // Step frames past the 1.85s spin -> Superbingo lands on both commander A and client B!
      final FakeCanvas canvas = FakeCanvas();
      for (int i = 0; i < 40; i++) {
        worldA.frameDraw(0.06);
        worldB.frameDraw(0.06);
        worldA.drawFps().setFpsForTest(60.0);
        worldB.drawFps().setFpsForTest(60.0);
      }

      expect(playerBOnA.health, equals(LocalPlayerSprite.MAX_HEALTH));
      expect(playerBOnA.shieldPoints, equals(LocalPlayerSprite.MAX_SHIELD));
      expect(playerBOnB.weaponState!.rouletteBingoTier, equals(BingoTier.superBingo));
      expect(playerBOnB.health, equals(LocalPlayerSprite.MAX_HEALTH));
      expect(playerBOnB.shieldPoints, equals(LocalPlayerSprite.MAX_SHIELD));
      expect(playerBOnB.bingoEffectTier, equals(2));

      // Render both HUD showcase and world-space Superbingo aura cleanly.
      playerBOnB.weaponState!
          .drawWeaponHelper(canvas.context2D, const Point<int>(700, 80), true);
      playerBOnB.draw(canvas.context2D, false);
      playerBOnA.draw(canvas.context2D, false);
    });

    test('E2E: Client colliding with live Mystery Powerup transfers exact spinner target over network into WeaponState without local random desync', () async {
      throwIfLoggingUnexpected = false;
      // Deliberately use an unseeded / advancing Random: if Client B ever rolled
      // its own local roulette on collision, its random target would diverge from Commander A!
      WeaponState.random = Random(2026);
      WorldDamageProjectile.random = Random(2026);
      final WormWorld worldA = await createTestWorld('a');
      final WormWorld worldB = await createTestWorld('b');
      final WormWorld worldC = await createTestWorld('c');
      for (final WormWorld w in <WormWorld>[worldA, worldB, worldC]) {
        w.network().disableCommandTransferHeuristicForTest = true;
        w.drawFps().setFpsForTest(60.0);
        w.byteWorld.setWorldImage(w.imageIndex().imageFactory.createWithSize(700, 400));
        while (!w.byteWorld.bedrockComputed()) {
          w.byteWorld.bedrockStep();
        }
        w.byteWorld.fillRectAt(Vec2(0.0, 320.0), Vec2(700.0, 80.0), '#444444');
      }

      worldA.startAsServer('nameA');
      worldA.frameDraw(0.1);
      worldB.connectTo('a', 'nameB');
      worldB.network().getServerConnection()!.sendClientEnter();
      worldC.connectTo('a', 'nameC');
      worldC.network().getServerConnection()!.sendClientEnter();

      for (int i = 0; i < 12; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT);
        worldB.frameDraw(KEY_FRAME_DEFAULT);
        worldC.frameDraw(KEY_FRAME_DEFAULT);
        for (final WormWorld w in <WormWorld>[worldA, worldB, worldC]) {
          w.drawFps().setFpsForTest(60.0);
        }
      }

      final LocalPlayerSprite playerAOnA =
          worldA.spriteIndex[playerId(0)] as LocalPlayerSprite;
      final LocalPlayerSprite playerBOnA =
          worldA.spriteIndex[playerId(1)] as LocalPlayerSprite;
      final LocalPlayerSprite playerBOnB =
          worldB.spriteIndex[playerId(1)] as LocalPlayerSprite;
      final LocalPlayerSprite playerBOnC =
          worldC.spriteIndex[playerId(1)] as LocalPlayerSprite;
      final LocalPlayerSprite playerCOnC =
          worldC.spriteIndex[playerId(2)] as LocalPlayerSprite;

      // Park A and C away from the pickup zone; place Client B well clear (> 56px) of the mystery box at x = 292.
      playerAOnA.setCenter(Vec2(60.0, 298.0));
      playerAOnA.velocity = Vec2.ZERO;
      playerCOnC.setCenter(Vec2(620.0, 298.0));
      playerCOnC.velocity = Vec2.ZERO;
      playerBOnB.setCenter(Vec2(200.0, 298.0));
      playerBOnB.velocity = Vec2.ZERO;
      playerBOnA.setCenter(Vec2(200.0, 298.0));
      playerBOnA.velocity = Vec2.ZERO;

      // Clear any background auto-spawned powerups and pause automatic spawns so only
      // our explicit test mystery boxes exist during the 3-round verification loop.
      worldA.powerupManager()!.reset();
      worldA.powerupManager()!.setNextPowerForTest(9999.0);
      for (int i = 0; i < 3; i++) {
        worldB.frameDraw(KEY_FRAME_DEFAULT);
        worldC.frameDraw(KEY_FRAME_DEFAULT);
        worldA.frameDraw(KEY_FRAME_DEFAULT);
        worldA.powerupManager()!.setNextPowerForTest(9999.0);
      }

      // Run multiple consecutive real pickups to prove nonce progression and zero desyncs!
      for (int round = 0; round < 3; round++) {
        worldA.powerupManager()!.setNextPowerForTest(9999.0);
        final int prevNonce = playerBOnA.weaponState!.rouletteNonce;
        // Spawn a real PowerUpType.POWERUP sprite on Commander A right in front of Client B
        // and sync it to Client B and Client C BEFORE Client B touches it!
        final Powerup mysteryBox = Powerup(
          Vec2(292.0, 320.0 - Powerup.SIZE_OFFSET.y),
          PowerUpType.POWERUP,
          worldA.imageIndex(),
        )
          ..velocity = Vec2.ZERO
          ..flags = Sprite.FLAG_NO_GRAVITY;
        worldA.addSprite(mysteryBox);
        worldA.powerupManager()!.trackPowerup(mysteryBox);

        for (int i = 0; i < 3; i++) {
          worldA.powerupManager()!.setNextPowerForTest(9999.0);
          worldA.frameDraw(KEY_FRAME_DEFAULT / 2);
          worldB.frameDraw(KEY_FRAME_DEFAULT / 2);
          worldC.frameDraw(KEY_FRAME_DEFAULT / 2);
        }
        final int boxId = mysteryBox.networkId!;
        expect(worldB.spriteIndex[boxId], isA<Powerup>(),
            reason: 'Mystery powerup must exist as a REMOTE sprite on Client B before pickup');

        // Walk Client B right onto the live Powerup on Client B FIRST before Commander A ticks!
        playerBOnB.setCenter(Vec2(305.0, 298.0));
        worldB.frameDraw(0.04);
        expect(playerBOnB.weaponState!.isRouletteSpinning, isFalse,
            reason: 'Client B must NOT locally roll its own random spinner before Commander A confirms pickup');
        expect(worldB.spriteIndex.hasSprite(boxId), isTrue,
            reason: 'Client B must wait for authoritative Commander removal of the powerup');

        // Advance Random on Client B's VM between frames so any accidental local roll would pick a different weapon,
        // then step Client B -> Commander A -> Client B so Commander A resolves the real collision!
        for (int i = 0; i < 6 && !playerBOnA.weaponState!.isRouletteSpinning; i++) {
          worldA.powerupManager()!.setNextPowerForTest(9999.0);
          worldB.frameDraw(0.05);
          worldA.frameDraw(0.05);
        }
        expect(playerBOnA.weaponState!.isRouletteSpinning, isTrue,
            reason: 'Commander A must start mystery roulette when Client B collides with Powerup');
        final int commanderTargetIdx =
            playerBOnA.weaponState!.rouletteTargetWeaponIndex;
        final String expectedWeaponName =
            playerBOnA.weaponState!.weapons[commanderTargetIdx].name;
        final int expectedNonce = playerBOnA.weaponState!.rouletteNonce;
        expect(expectedNonce, equals(prevNonce + 1));

        // Step network frames mid-spin (~0.30s in): verify spinner transferred to Client B & Client C
        // with the EXACT same target weapon and nonce!
        final FakeCanvas hudCanvas = FakeCanvas();
        for (int i = 0; i < 6; i++) {
          worldA.powerupManager()!.setNextPowerForTest(9999.0);
          worldA.frameDraw(0.05);
          worldB.frameDraw(0.05);
          worldC.frameDraw(0.05);
          playerBOnB.weaponState!
              .drawWeaponHelper(hudCanvas.context2D, const Point<int>(620, 80), true);
        }
        expect(worldB.spriteIndex.hasSprite(boxId), isFalse,
            reason: 'Picked-up powerup must be removed on Client B');
        expect(playerBOnB.weaponState!.isRouletteSpinning, isTrue);
        expect(playerBOnB.weaponState!.rouletteNonce, equals(expectedNonce));
        expect(playerBOnB.weaponState!.rouletteTargetWeaponIndex,
            equals(commanderTargetIdx),
            reason: 'Client B spinner target must match Commander A target ($expectedWeaponName)');
        expect(playerBOnC.weaponState!.rouletteTargetWeaponIndex,
            equals(commanderTargetIdx));

        // Step through the end of the 1.85s spin with interleaved Client -> Commander updates
        // (verifying stale pre-reveal client packets never overwrite Commander's newly won weapon!).
        for (int i = 0; i < 36; i++) {
          worldA.powerupManager()!.setNextPowerForTest(9999.0);
          worldB.frameDraw(0.05);
          worldA.frameDraw(0.05);
          worldC.frameDraw(0.05);
          playerBOnB.weaponState!
              .drawWeaponHelper(hudCanvas.context2D, const Point<int>(620, 80), true);
        }

        expect(playerBOnB.weaponState!.isRouletteSpinning, isFalse);
        expect(playerBOnB.weaponState!.completedRouletteNonce, equals(expectedNonce));
        expect(playerBOnB.weaponState!.selectedWeaponIndex, equals(commanderTargetIdx),
            reason: 'Client B must equip the exact weapon shown by the spinner ($expectedWeaponName)');
        expect(playerBOnA.weaponState!.selectedWeaponIndex, equals(commanderTargetIdx),
            reason: 'Commander A must keep the exact same weapon selected for Client B ($expectedWeaponName)');
        expect(playerBOnB.weaponState!.selectedWeaponName, equals(expectedWeaponName));
        expect(playerBOnB.weaponState!.isWeaponAvailable(commanderTargetIdx), isTrue);

        // Verify ONLY the won mystery weapon (plus 4 starters = 5 total) is available on Client B!
        final List<int> unlockedMysteryOnClient = playerBOnB.weaponState!
            .availableWeaponIndices()
            .where((int idx) => playerBOnB.weaponState!.weapons[idx].isMysteryWeapon)
            .toList();
        expect(unlockedMysteryOnClient, equals(<int>[commanderTargetIdx]));

        // Drain the won mystery weapon by firing from Client B so the next round starts clean!
        final Weapon wonOnA = playerBOnA.weaponState!.weapons[commanderTargetIdx];
        final int clip = wonOnA.shotsPerClip;
        for (int shot = 0; shot < clip; shot++) {
          worldA.powerupManager()!.setNextPowerForTest(9999.0);
          wonOnA.untilNextFire = 0.0;
          playerBOnB.weaponState!.weapons[commanderTargetIdx].untilNextFire = 0.0;
          worldB.localKeyState.onKeyDown(KeyCodeDart.F);
          worldA.frameDraw(0.03);
          worldB.frameDraw(0.03);
          worldB.localKeyState.onKeyUp(KeyCodeDart.F);
          worldA.frameDraw(0.03);
          worldB.frameDraw(0.03);
        }
        // Sync depletion back to Client B.
        for (int i = 0; i < 4; i++) {
          worldA.powerupManager()!.setNextPowerForTest(9999.0);
          worldA.frameDraw(0.06);
          worldB.frameDraw(0.06);
        }
        expect(playerBOnB.weaponState!.isWeaponAvailable(commanderTargetIdx), isFalse);
        // Ensure Client B starts next round alive and clear of x=292 (avoiding random respawns onto the box).
        for (final WormWorld w in <WormWorld>[worldA, worldB, worldC]) {
          for (final int sid in w.spriteIndex.spriteIds().toList()) {
            if (w.spriteIndex[sid] is WorldDamageProjectile) {
              w.removeSprite(sid);
            }
          }
        }
        playerBOnA.health = LocalPlayerSprite.MAX_HEALTH;
        playerBOnA.info.inGame = true;
        playerBOnA.collision = true;
        playerBOnA.spawnIn = 0.0;
        playerBOnB.health = LocalPlayerSprite.MAX_HEALTH;
        playerBOnB.info.inGame = true;
        playerBOnB.collision = true;
        playerBOnB.spawnIn = 0.0;
        playerBOnB.setCenter(Vec2(200.0, 298.0));
        playerBOnB.velocity = Vec2.ZERO;
        playerBOnA.setCenter(Vec2(200.0, 298.0));
        playerBOnA.velocity = Vec2.ZERO;
        for (int i = 0; i < 2; i++) {
          worldA.powerupManager()!.setNextPowerForTest(9999.0);
          worldB.frameDraw(KEY_FRAME_DEFAULT / 2);
          worldA.frameDraw(KEY_FRAME_DEFAULT / 2);
        }
      }
    });

    test('E2E: Powerup never triggers spin when player is not inGame or after game has ended', () async {
      throwIfLoggingUnexpected = false;
      configParameters['maxFrags'] = <String>['2'];
      final WormWorld worldA = await createTestWorld('a');
      final WormWorld worldB = await createTestWorld('b');
      worldA.network().disableCommandTransferHeuristicForTest = true;
      worldB.network().disableCommandTransferHeuristicForTest = true;
      worldA.drawFps().setFpsForTest(60.0);
      worldB.drawFps().setFpsForTest(60.0);

      worldA.startAsServer('nameA');
      worldA.frameDraw(0.1);
      worldB.connectTo('a', 'nameB');
      worldB.network().getServerConnection()!.sendClientEnter();

      for (int i = 0; i < 10; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT);
        worldB.frameDraw(KEY_FRAME_DEFAULT);
        worldA.drawFps().setFpsForTest(60.0);
        worldB.drawFps().setFpsForTest(60.0);
      }

      for (final WormWorld w in <WormWorld>[worldA, worldB]) {
        w.byteWorld.setWorldImage(w.imageIndex().imageFactory.createWithSize(600, 400));
        while (!w.byteWorld.bedrockComputed()) {
          w.byteWorld.bedrockStep();
        }
        w.byteWorld.fillRectAt(Vec2(0.0, 320.0), Vec2(600.0, 80.0), '#444444');
      }

      final LocalPlayerSprite playerAOnA =
          worldA.spriteIndex[playerId(0)] as LocalPlayerSprite;
      final LocalPlayerSprite playerBOnA =
          worldA.spriteIndex[playerId(1)] as LocalPlayerSprite;
      final LocalPlayerSprite playerBOnB =
          worldB.spriteIndex[playerId(1)] as LocalPlayerSprite;

      playerAOnA.setCenter(Vec2(120.0, 298.0));
      playerBOnA.setCenter(Vec2(340.0, 298.0));
      playerBOnB.setCenter(Vec2(340.0, 298.0));

      // 1. Kill Client B (so B is dead / respawning: inGame() == false) while B had an active spin!
      playerBOnA.weaponState!.triggerMysteryRoulette();
      expect(playerBOnA.weaponState!.isRouletteSpinning, isTrue);
      playerBOnA.takeDamage(500, playerAOnA, Mod.ZOOKA);
      expect(playerBOnA.inGame(), isFalse);

      // Spawn a mystery powerup directly on top of dead Client B!
      final Powerup boxOnDeadPlayer = Powerup(
        Vec2(340.0 - 18.0, 298.0 - 18.0),
        PowerUpType.POWERUP,
        worldA.imageIndex(),
      )
        ..velocity = Vec2.ZERO
        ..flags = Sprite.FLAG_NO_GRAVITY;
      worldA.addSprite(boxOnDeadPlayer);

      for (int i = 0; i < 6; i++) {
        worldA.frameDraw(0.06);
        worldB.frameDraw(0.06);
      }
      expect(boxOnDeadPlayer.remove, isFalse,
          reason: 'Dead/respawning player must NOT collide with or consume powerups');
      expect(playerBOnA.weaponState!.isRouletteActive, isFalse,
          reason: 'Active spin must cancel when player is no longer inGame');
      expect(playerBOnB.weaponState!.isRouletteActive, isFalse,
          reason: 'Client B must NOT show roulette spinner while dead/out of game');

      // Respawn Client B cleanly.
      for (int i = 0; i < 30 && !playerBOnA.inGame(); i++) {
        worldA.frameDraw(0.20);
        worldB.frameDraw(0.20);
        worldA.drawFps().setFpsForTest(60.0);
        worldB.drawFps().setFpsForTest(60.0);
      }
      expect(playerBOnA.inGame(), isTrue);

      // 2. End the match (A reaches maxfrags = 2 -> winnerPlayerId is set, all players inGame = false)!
      playerAOnA.weaponState!.triggerMysteryRoulette();
      expect(playerAOnA.weaponState!.isRouletteSpinning, isTrue);
      playerBOnA.takeDamage(500, playerAOnA, Mod.ZOOKA);
      expect(worldA.network().getGameState().hasWinner(), isTrue);

      // Drop mystery powerups directly onto BOTH Commander A and Client B during the game-over win screen!
      final Powerup postGameBoxA = Powerup(
        Vec2.copy(playerAOnA.position),
        PowerUpType.POWERUP,
        worldA.imageIndex(),
      )
        ..velocity = Vec2.ZERO
        ..flags = Sprite.FLAG_NO_GRAVITY;
      final Powerup postGameBoxB = Powerup(
        Vec2.copy(playerBOnA.position),
        PowerUpType.POWERUP,
        worldA.imageIndex(),
      )
        ..velocity = Vec2.ZERO
        ..flags = Sprite.FLAG_NO_GRAVITY;
      worldA.addSprite(postGameBoxA);
      worldA.addSprite(postGameBoxB);

      for (int i = 0; i < 8; i++) {
        worldA.frameDraw(0.08);
        worldB.frameDraw(0.08);
        worldA.drawFps().setFpsForTest(60.0);
        worldB.drawFps().setFpsForTest(60.0);
      }

      expect(postGameBoxA.remove, isFalse,
          reason: 'Powerup must NOT collide with commander after game has ended');
      expect(postGameBoxB.remove, isFalse,
          reason: 'Powerup must NOT collide with client after game has ended');
      expect(playerAOnA.weaponState!.isRouletteActive, isFalse,
          reason: 'Commander roulette must be inactive after game has ended');
      expect(playerBOnA.weaponState!.isRouletteActive, isFalse);
      expect(playerBOnB.weaponState!.isRouletteActive, isFalse,
          reason: 'Client roulette must be inactive after game has ended');
    });

    test('E2E: Moving client firing Spiky Hedgehog and Pigeon Strike never self-collides and summons full airstrike for client', () async {
      throwIfLoggingUnexpected = false;
      final WormWorld worldA = await createTestWorld('a');
      final WormWorld worldB = await createTestWorld('b');
      worldA.network().disableCommandTransferHeuristicForTest = true;
      worldB.network().disableCommandTransferHeuristicForTest = true;
      worldA.drawFps().setFpsForTest(60.0);
      worldB.drawFps().setFpsForTest(60.0);

      worldA.startAsServer('nameA');
      worldA.frameDraw(0.1);
      worldB.connectTo('a', 'nameB');
      worldB.network().getServerConnection()!.sendClientEnter();

      for (int i = 0; i < 12; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT);
        worldB.frameDraw(KEY_FRAME_DEFAULT);
        worldA.drawFps().setFpsForTest(60.0);
        worldB.drawFps().setFpsForTest(60.0);
      }

      for (final WormWorld w in <WormWorld>[worldA, worldB]) {
        w.byteWorld.setWorldImage(w.imageIndex().imageFactory.createWithSize(800, 400));
        while (!w.byteWorld.bedrockComputed()) {
          w.byteWorld.bedrockStep();
        }
        // Solid floor + a walkable 3px step along Client B's running path!
        w.byteWorld.fillRectAt(Vec2(0.0, 320.0), Vec2(800.0, 80.0), '#444444');
        w.byteWorld.fillRectAt(Vec2(150.0, 317.0), Vec2(120.0, 3.0), '#444444');
      }

      final LocalPlayerSprite playerAOnA =
          worldA.spriteIndex[playerId(0)] as LocalPlayerSprite;
      final LocalPlayerSprite playerBOnA =
          worldA.spriteIndex[playerId(1)] as LocalPlayerSprite;
      final LocalPlayerSprite playerBOnB =
          worldB.spriteIndex[playerId(1)] as LocalPlayerSprite;

      // Park Enemy A far right (x = 720, outside 92px mine proximity) during Part 1,
      // and place Client B on the left at x = 110.
      playerAOnA.setCenter(Vec2(720.0, 298.0));
      playerAOnA.velocity = Vec2.ZERO;
      playerBOnB.setCenter(Vec2(110.0, 298.0));
      playerBOnB.velocity = Vec2.ZERO;
      playerBOnA.setCenter(Vec2(110.0, 298.0));
      playerBOnA.velocity = Vec2.ZERO;

      for (int i = 0; i < 3; i++) {
        worldB.frameDraw(0.05);
        worldA.frameDraw(0.05);
      }

      // PART 1: Award Spiky Hedgehog to Client B via mystery roulette and fire BOTH mines
      // while actively running forward (D held) and holding Fire (F held across depletion)!
      final int hedgehogIdx = playerBOnA.weaponState!.weapons
          .indexWhere((Weapon w) => w.name == 'Spiky Hedgehog');
      playerBOnA.weaponState!.triggerMysteryRoulette(
        forcedWeaponIndex: hedgehogIdx,
        forcedBingoTier: BingoTier.none,
      );
      for (int i = 0; i < 40; i++) {
        worldA.frameDraw(0.05);
        worldB.frameDraw(0.05);
      }
      expect(playerBOnB.weaponState!.selectedWeaponIndex, equals(hedgehogIdx));
      expect(playerBOnA.weaponState!.selectedWeaponIndex, equals(hedgehogIdx));

      // Aim slightly upward-right while running right at full speed and holding Fire!
      playerBOnB.gun.angle = -0.22;
      worldB.localKeyState.onKeyDown(KeyCodeDart.D);
      for (int i = 0; i < 4; i++) {
        worldB.frameDraw(0.03);
        worldA.frameDraw(0.03);
      }
      expect(playerBOnB.velocity.x, greaterThan(60.0));

      // Hold Fire across multiple frames for Shot #1, then advance past fireDelay (0.9s)
      // and hold Fire across multiple frames for Shot #2 (depleting Spiky Hedgehog while Fire stays down!).
      worldB.localKeyState.onKeyDown(KeyCodeDart.F);
      for (int i = 0; i < 5; i++) {
        worldB.frameDraw(0.03);
        worldA.frameDraw(0.03);
      }
      worldB.localKeyState.onKeyUp(KeyCodeDart.F);

      for (int i = 0; i < 16; i++) {
        worldB.frameDraw(0.06);
        worldA.frameDraw(0.06);
      }

      // Fire Shot #2 while STILL running forward and keeping Fire held for 6 frames after depletion!
      worldB.localKeyState.onKeyDown(KeyCodeDart.F);
      for (int i = 0; i < 6; i++) {
        worldB.frameDraw(0.03);
        worldA.frameDraw(0.03);
      }
      worldB.localKeyState.onKeyUp(KeyCodeDart.F);
      worldB.localKeyState.onKeyUp(KeyCodeDart.D);

      // Verify Client B took ZERO self-damage and BOTH HedgehogMines survived intact and synced to Client B!
      expect(playerBOnA.health, equals(LocalPlayerSprite.MAX_HEALTH),
          reason: 'Moving client firing Spiky Hedgehog must NOT self-collide or take self-damage');
      final List<HedgehogMine> minesOnA = worldA.spriteIndex
          .spriteIds()
          .map((int id) => worldA.spriteIndex[id])
          .whereType<HedgehogMine>()
          .toList();
      expect(minesOnA, hasLength(2),
          reason: 'Both HedgehogMines fired while moving must survive without instant self-detonation');

      for (int i = 0; i < 3; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 2);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 2);
      }
      final List<HedgehogMine> minesOnB = worldB.spriteIndex
          .spriteIds()
          .map((int id) => worldB.spriteIndex[id])
          .whereType<HedgehogMine>()
          .toList();
      expect(minesOnB, hasLength(2),
          reason: 'Both client-owned HedgehogMines must sync cleanly to Client B');

      // Clean up mines before Part 2 so Enemy A isn't blown up by the mines first.
      for (final HedgehogMine m in minesOnA) {
        m.remove = true;
      }
      for (int i = 0; i < 3; i++) {
        worldA.frameDraw(0.05);
        worldB.frameDraw(0.05);
      }

      // PART 2: Award Pigeon Strike (1-shot magazine!) to Client B, move & aim toward Enemy A,
      // and hold Fire across multiple frames (exact client WebRTC key-hold pattern!).
      playerBOnB.setCenter(Vec2(140.0, 295.0));
      playerBOnB.velocity = Vec2.ZERO;
      playerBOnA.setCenter(Vec2(140.0, 295.0));
      playerBOnA.velocity = Vec2.ZERO;
      playerAOnA.setCenter(Vec2(650.0, 298.0));
      playerAOnA.velocity = Vec2.ZERO;
      final int initialHealthA = playerAOnA.health;

      final int pigeonIdx = playerBOnA.weaponState!.weapons
          .indexWhere((Weapon w) => w.name == 'Pigeon Strike');
      playerBOnA.weaponState!.triggerMysteryRoulette(
        forcedWeaponIndex: pigeonIdx,
        forcedBingoTier: BingoTier.none,
      );
      for (int i = 0; i < 40; i++) {
        worldA.frameDraw(0.05);
        worldB.frameDraw(0.05);
      }
      expect(playerBOnB.weaponState!.selectedWeaponIndex, equals(pigeonIdx));

      // Move forward while aiming an arc toward Enemy A at x = 410 and hold Fire for 6 frames!
      playerBOnB.gun.angle = -0.52;
      worldB.localKeyState.onKeyDown(KeyCodeDart.D);
      worldB.frameDraw(0.03);
      worldA.frameDraw(0.03);

      worldB.localKeyState.onKeyDown(KeyCodeDart.F);
      for (int i = 0; i < 6; i++) {
        worldB.frameDraw(0.03);
        worldA.frameDraw(0.03);
      }
      worldB.localKeyState.onKeyUp(KeyCodeDart.F);
      worldB.localKeyState.onKeyUp(KeyCodeDart.D);

      // Verify PigeonStrikeFlare spawned on Commander A for Client B and was NOT sniped by a follow-up dart!
      final List<PigeonStrikeFlare> flaresOnA = worldA.spriteIndex
          .spriteIds()
          .map((int id) => worldA.spriteIndex[id])
          .whereType<PigeonStrikeFlare>()
          .toList();
      expect(flaresOnA, hasLength(1),
          reason: 'Client B firing Pigeon Strike must spawn an intact PigeonStrikeFlare');
      final PigeonStrikeFlare flareA = flaresOnA.single;
      expect(flareA.owner?.networkId, equals(playerBOnA.networkId));
      expect(flareA.remove, isFalse);

      // Step until the flare lands near Enemy A, becomes strikeConfirmed on BOTH Commander A & Client B,
      // summons 5 BomberPigeons, and drops bombs onto Enemy A!
      final FakeCanvas clientCanvas = FakeCanvas();
      bool sawLandedMarkerOnClient = false;
      bool sawConfirmedMarkerOnClient = false;
      bool sawPigeonsOnClient = false;
      bool sawBombsOnClient = false;

      for (int i = 0; i < 110; i++) {
        worldA.frameDraw(0.06);
        worldB.frameDraw(0.06);
        worldA.drawFps().setFpsForTest(60.0);
        worldB.drawFps().setFpsForTest(60.0);

        final PigeonStrikeFlare? flareB =
            worldB.spriteIndex[flareA.networkId!] as PigeonStrikeFlare?;
        if (flareB != null) {
          flareB.draw(clientCanvas.context2D, false);
          if (flareB.landed && !flareB.strikeConfirmed) {
            sawLandedMarkerOnClient = true;
          }
          if (flareB.strikeConfirmed) {
            sawConfirmedMarkerOnClient = true;
          }
        }
        for (final int id in worldB.spriteIndex.spriteIds()) {
          final Sprite? s = worldB.spriteIndex[id];
          if (s is BomberPigeonProjectile) {
            sawPigeonsOnClient = true;
          } else if (s is PigeonDroppingBomb) {
            sawBombsOnClient = true;
          }
        }
      }

      expect(sawLandedMarkerOnClient, isTrue,
          reason: 'Client B must see landed PigeonStrikeFlare marker arming on ground');
      expect(sawConfirmedMarkerOnClient, isTrue,
          reason: 'Client B must see confirmed INCOMING! PigeonStrikeFlare beacon');
      expect(sawPigeonsOnClient, isTrue,
          reason: 'Client B must receive BomberPigeon squadron summoned by its flare');
      expect(sawBombsOnClient, isTrue,
          reason: 'Client B must receive PigeonDroppingBombs dropped by its squadron');
      expect(playerAOnA.health, lessThan(initialHealthA),
          reason: 'Client B Pigeon Strike must deal airstrike bomb damage to Enemy A');
    });

    test('Carrying 4 special weapons blocks mystery pickup with denied message except full health or superbingo', () async {
      logConnectionData = false;
      final WormWorld worldA = await createTestWorld("a");
      worldA.startAsServer("PlayerA");
      worldA.frameDraw(0.05);

      final LocalPlayerSprite playerA = worldA.playerSprite!;
      playerA.info.inGame = true;
      final leaderInfo = PlayerInfoProto()
        ..connectionId = 'b'
        ..name = 'PlayerB'
        ..score = 0;
      worldA.network().gameState.addPlayerInfo(leaderInfo);
      final WeaponState ws = playerA.weaponState!;
      final List<int> mystery = ws.mysteryWeaponIndices();
      expect(mystery.length, greaterThanOrEqualTo(5));

      // Grant 4 special weapons.
      for (int i = 0; i < 4; i++) {
        final Weapon w = ws.weapons[mystery[i]];
        w.unlocked = true;
        w.shotsLeft = w.shotsPerClip;
      }
      expect(ws.carriedSpecialWeaponCount(), equals(4));
      expect(ws.hasFullSpecialWeaponSlots(), isTrue);

      // While not eligible for last-place full health and not rolling superbingo,
      // colliding with a mystery powerup leaves it in world and shows "weapon slots full" on the player sprite (not system HUD).
      worldA.hudMessages.messages.clear();
      expect(playerA.inGame(), isTrue);
      expect(playerA.drawWeaponHelpers(), isTrue);
      playerA.info.score = 5;
      final Powerup deniedBox = Powerup(
        Vec2.copy(playerA.position),
        PowerUpType.POWERUP,
        worldA.imageIndex(),
      );
      deniedBox.collide(playerA, null, null);
      deniedBox.collide(playerA, null, null);
      expect(deniedBox.remove, isFalse);
      expect(ws.isRouletteActive, isFalse);
      expect(ws.carriedSpecialWeaponCount(), equals(4));
      expect(playerA.weaponSlotsFullMessageRemaining, greaterThan(0.0));
      expect(
          worldA.hudMessages.messages
              .where((m) => m.message == 'weapon slots full'),
          isEmpty);

      // Exception 1: Strictly last-place player below max health gets full health (no 5th weapon).
      playerA.info.score = 0;
      leaderInfo.score = 4;
      playerA.health = 25;
      final Powerup healthBox = Powerup(
        Vec2.copy(playerA.position),
        PowerUpType.POWERUP,
        worldA.imageIndex(),
      );
      healthBox.collide(playerA, null, null);
      expect(healthBox.remove, isTrue);
      expect(playerA.health, equals(LocalPlayerSprite.MAX_HEALTH));
      expect(ws.isRouletteActive, isFalse);
      expect(ws.carriedSpecialWeaponCount(), equals(4));

      // Exception 2: Rolling superbingo while at 4 special weapons grants superbingo bonus (no 5th weapon).
      playerA.health = 40;
      expect(ws.tryConsumeMysteryPowerupWhenFull(bingoRollOverride: 0.0), isTrue);
      expect(playerA.health, equals(LocalPlayerSprite.MAX_HEALTH));
      expect(playerA.shieldPoints, equals(LocalPlayerSprite.MAX_SHIELD));
      expect(ws.isRouletteActive, isFalse);
      expect(ws.carriedSpecialWeaponCount(), equals(4));

      // Depleting 1 special weapon frees a slot so mystery pickup works again.
      ws.weapons[mystery[0]].shotsLeft = 0;
      ws.weapons[mystery[0]].unlocked = false;
      expect(ws.carriedSpecialWeaponCount(), equals(3));
      expect(ws.hasFullSpecialWeaponSlots(), isFalse);

      final Powerup allowedBox = Powerup(
        Vec2.copy(playerA.position),
        PowerUpType.POWERUP,
        worldA.imageIndex(),
      );
      allowedBox.collide(playerA, null, null);
      expect(allowedBox.remove, isTrue);
      expect(ws.isRouletteSpinning, isTrue);
    });

    test('Mega Shark mystery probability increases with score deficit up to 50% at 4+ behind', () async {
      logConnectionData = false;
      final WormWorld worldA = await createTestWorld("a");
      worldA.startAsServer("PlayerA");
      worldA.frameDraw(0.05);

      final LocalPlayerSprite playerA = worldA.playerSprite!;
      playerA.info.inGame = true;
      final WeaponState ws = playerA.weaponState!;
      final leaderInfo = PlayerInfoProto()
        ..connectionId = 'b'
        ..name = 'LeaderB'
        ..score = 0;
      worldA.network().gameState.addPlayerInfo(leaderInfo);

      playerA.info.score = 0;
      leaderInfo.score = 0;
      final double prob0 = ws.currentSharkProbability();

      leaderInfo.score = 1;
      final double prob1 = ws.currentSharkProbability();

      leaderInfo.score = 2;
      final double prob2 = ws.currentSharkProbability();

      leaderInfo.score = 3;
      final double prob3 = ws.currentSharkProbability();

      leaderInfo.score = 4;
      final double prob4 = ws.currentSharkProbability();

      leaderInfo.score = 7;
      final double prob7 = ws.currentSharkProbability();

      expect(prob0, lessThan(0.10));
      expect(prob1, greaterThan(prob0));
      expect(prob2, greaterThan(prob1));
      expect(prob3, greaterThan(prob2));
      expect(prob4, closeTo(0.50, 0.001));
      expect(prob7, closeTo(0.50, 0.001));

      // Non-mystery powerup pickup shows _NAMES floating notice; mystery powerup never says "Random".
      final Powerup jetpackBox = Powerup(
        Vec2.copy(playerA.position),
        PowerUpType.JETPACK,
        worldA.imageIndex(),
      );
      jetpackBox.collide(playerA, null, null);
      expect(jetpackBox.remove, isTrue);
      expect(playerA.floatingNoticeText, equals("Fizzy Bubbletech"));
      expect(playerA.floatingNoticeRemaining, greaterThan(0.0));

      final Powerup mysteryBox = Powerup(
        Vec2.copy(playerA.position),
        PowerUpType.POWERUP,
        worldA.imageIndex(),
      );
      mysteryBox.collide(playerA, null, null);
      expect(mysteryBox.remove, isTrue);
      expect(playerA.floatingNoticeText, isNot(equals("Random")));
    });

    test('Starter weapons stay in fixed leading slots and Q/E switch prev/next', () async {
      final WormWorld world = await createTestWorld('fix1');
      world.startAsServer('name1');
      final LocalPlayerSprite player = world.playerSprite!;
      final WeaponState ws = player.weaponState!;

      expect(player.getControls()['Prev weapon'], equals(KeyCodeDart.Q));
      expect(player.getControls()['Next weapon'], equals(KeyCodeDart.E));

      final List<int> starterOrder = ws.availableWeaponIndices();
      expect(starterOrder.length, equals(4));
      for (final int idx in starterOrder) {
        expect(ws.weapons[idx].isMysteryWeapon, isFalse);
      }

      // Unlocking an earlier-indexed mystery weapon (e.g. Jellybean Jet) must
      // append it after the 4 fixed starter slots rather than shifting Zooka.
      final int jellyIdx =
          ws.weapons.indexWhere((Weapon w) => w.name == 'Jellybean Jet');
      expect(jellyIdx, greaterThanOrEqualTo(0));
      ws.weapons[jellyIdx].unlocked = true;
      ws.weapons[jellyIdx].shotsLeft = 5;

      final List<int> withMystery = ws.availableWeaponIndices();
      expect(withMystery.sublist(0, 4), equals(starterOrder));
      expect(withMystery.sublist(4), equals(<int>[jellyIdx]));
    });

    test('Picking up a new powerup weapon does not auto-switch if a powerup weapon is already selected', () async {
      final WormWorld world = await createTestWorld('auto1');
      world.startAsServer('name1');
      world.frameDraw(0.6);
      world.frameDraw(0.6);
      final WeaponState ws = world.playerSprite!.weaponState!;

      final int snakeIdx =
          ws.weapons.indexWhere((Weapon w) => w.name == 'Snake pit');
      final int snailIdx =
          ws.weapons.indexWhere((Weapon w) => w.name == 'Snailgun');
      expect(snakeIdx, greaterThanOrEqualTo(0));
      expect(snailIdx, greaterThanOrEqualTo(0));

      // Regular weapon selected -> roulette auto-switches to won powerup weapon.
      expect(ws.weapons[ws.selectedWeaponIndex].isMysteryWeapon, isFalse);
      ws.triggerMysteryRoulette(forcedWeaponIndex: snakeIdx);
      for (int i = 0; i < 12; i++) {
        ws.think(0.2);
      }
      expect(ws.selectedWeaponIndex, equals(snakeIdx));

      // Powerup weapon already selected -> winning another powerup keeps current selection.
      ws.triggerMysteryRoulette(forcedWeaponIndex: snailIdx);
      for (int i = 0; i < 12; i++) {
        ws.think(0.2);
      }
      expect(ws.weapons[snailIdx].unlocked, isTrue);
      expect(ws.selectedWeaponIndex, equals(snakeIdx));
    });

    test('isLeadingByAtLeast returns true only when leading by 2+ points and renders crown cleanly', () async {
      final WormWorld worldA = await createTestWorld('cr1');
      final WormWorld worldB = await createTestWorld('cr2');
      worldA.startAsServer('leader');
      worldB.connectTo('cr1', 'runner');
      for (int i = 0; i < 8; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 4);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 4);
      }

      final GameState gs = worldA.network().gameState;
      final PlayerInfoProto pA = gs.playerInfoByConnectionId('cr1')!;
      final PlayerInfoProto pB = gs.playerInfoByConnectionId('cr2')!;

      // Tied at 0 -> no crown.
      expect(gs.isLeadingByAtLeast('cr1', 2), isFalse);
      expect(gs.isLeadingByAtLeast('cr2', 2), isFalse);

      // Lead by 1 -> no crown.
      pA.score = 1;
      pB.score = 0;
      expect(gs.isLeadingByAtLeast('cr1', 2), isFalse);

      // Lead by 2 -> crown on cr1 only; renders cleanly on avatar and scoreboard.
      pA.score = 2;
      expect(gs.isLeadingByAtLeast('cr1', 2), isTrue);
      expect(gs.isLeadingByAtLeast('cr2', 2), isFalse);
      worldA.frameDraw(0.05);
      final HTMLCanvasElement scratch = HTMLCanvasElement()
        ..width = 800
        ..height = 600;
      drawPlayerStats(
          scratch.context2D, worldA, 800, 600, worldA.spriteIndex, worldA.imageIndex(), false, false);
    });

    test('BlueBottle Popper unlocks from mystery powerup with 2 shots and renders icon', () async {
      final WormWorld world = await createTestWorld('bb1');
      world.startAsServer('name1');
      world.frameDraw(0.6);
      world.frameDraw(0.6);
      final WeaponState ws = world.playerSprite!.weaponState!;

      final int bbIdx =
          ws.weapons.indexWhere((Weapon w) => w.name == 'BlueBottle Popper');
      expect(bbIdx, greaterThanOrEqualTo(0));
      final Weapon bb = ws.weapons[bbIdx];
      expect(bb.isMysteryWeapon, isTrue);
      expect(bb.shotsPerClip, equals(2));
      expect(bb.iconIndex, equals(WeaponState.BLUEBOTTLE_ICON_INDEX));

      ws.triggerMysteryRoulette(forcedWeaponIndex: bbIdx);
      for (int i = 0; i < 12; i++) {
        ws.think(0.2);
      }
      expect(bb.unlocked, isTrue);
      expect(bb.shotsLeft, equals(2));

      final HTMLCanvasElement scratch = HTMLCanvasElement()
        ..width = 128
        ..height = 128;
      WeaponState.drawWeaponIconAt(
          scratch.context2D, world.imageIndex(), WeaponState.BLUEBOTTLE_ICON_INDEX, 0, 0);
    });

    test('BluebottleProjectile moves fast, slows to float, and bounces off walls without exploding', () async {
      final WormWorld world = await createTestWorld('bb2');
      world.startAsServer('name1');
      world.frameDraw(0.6);
      world.frameDraw(0.6);
      final LocalPlayerSprite owner = world.playerSprite!;
      owner.gun.angle = 0.0;

      final BluebottleProjectile bb =
          BluebottleProjectile.createWithOwner(world, owner, owner.gun);
      world.addSprite(bb);
      expect(bb.velocity.x, closeTo(BluebottleProjectile.INITIAL_SPEED, 1.0));
      expect(bb.gravityAffect, equals(0.0));
      expect(bb.explodeAfter, equals(BluebottleProjectile.MAX_LIFETIME_SECONDS));

      // Decelerates over time down to gentle floating drift speed.
      for (int i = 0; i < 25; i++) {
        bb.frame(0.1, i);
      }
      expect(bb.velocity.sum(),
          closeTo(BluebottleProjectile.FLOAT_DRIFT_SPEED, 1.5));
      expect(bb.velocity.y, closeTo(0.0, 0.001));
      expect(bb.remove, isFalse);

      // Wall collision bounces velocity back without exploding.
      final double vxBefore = bb.velocity.x;
      expect(vxBefore, greaterThan(0.0));
      bb.collide(null, world.byteWorld, MovingSprite.DIR_RIGHT);
      expect(bb.velocity.x, closeTo(-vxBefore * bb.bounche, 0.01));
      expect(bb.remove, isFalse);
    });

    test('Any player can shoot BluebottleProjectile to explode in jellyfish water splash damage', () async {
      final WormWorld worldA = await createTestWorld('bb3a');
      worldA.startAsServer('owner');
      for (int i = 0; i < 40; i++) {
        worldA.frameDraw(0.05);
      }

      final LocalPlayerSprite owner = worldA.playerSprite!;
      final BluebottleProjectile bb =
          BluebottleProjectile.createWithOwner(worldA, owner, owner.gun);
      bb.position = new Vec2(200.0, 200.0);
      bb.velocity = new Vec2(10.0, 0.0);
      worldA.addSprite(bb);

      // Owner's own projectile (and any other player's) can hit it via friendlyFireCanHit.
      final WorldDamageProjectile ownerBullet =
          new WorldDamageProjectile(worldA, 200.0, 200.0, 0, worldA.imageIndex())
            ..owner = owner;
      expect(ownerBullet.shouldDamageTarget(bb), isTrue);
      expect(bb.takesDamage(Mod.DARTGUN), isTrue);

      // Place a player within splash radius and detonate via takeDamage.
      owner.setCenter(bb.centerPoint().add(new Vec2(12.0, 0.0)));
      final int healthBefore = owner.health;

      final HTMLCanvasElement scratch = HTMLCanvasElement()
        ..width = 400
        ..height = 400;
      bb.draw(scratch.context2D, false);

      bb.takeDamage(1, owner, Mod.DARTGUN);
      worldA.frameDraw(0.02);

      expect(bb.remove, isTrue);
      expect(owner.health, lessThan(healthBefore));
      expect(owner.health, equals(healthBefore - BluebottleProjectile.WATER_DAMAGE));
      final List<Sprite> spawned = worldA.spriteIndex
          .spriteIds()
          .map((int id) => worldA.spriteIndex[id]!)
          .toList();
      final List<BluebottleWaterDroplet> droplets =
          spawned.whereType<BluebottleWaterDroplet>().toList();
      final List<BluebottleWaterSplashWave> waves =
          spawned.whereType<BluebottleWaterSplashWave>().toList();
      expect(droplets.length, equals(BluebottleProjectile.DROPLET_COUNT));
      expect(waves.length, equals(1));

      // Verify splash wave and droplets render cleanly without errors.
      waves.first.draw(scratch.context2D, false);
      droplets.first.draw(scratch.context2D, false);
    });

    test('BluebottleProjectile ignores owner contact and swells angry before exploding on enemy contact', () async {
      final WormWorld worldA = await createTestWorld('bb4a');
      final WormWorld worldB = await createTestWorld('bb4b');
      worldA.startAsServer('owner');
      worldB.connectTo('bb4a', 'enemy');
      worldB.network().getServerConnection()?.sendClientEnter();
      for (int i = 0; i < 20; i++) {
        worldA.frameDraw(0.05);
        worldB.frameDraw(0.05);
      }

      final LocalPlayerSprite owner = worldA.playerSprite!;
      final LocalPlayerSprite enemy =
          worldA.spriteIndex[worldB.playerSprite!.networkId!] as LocalPlayerSprite;
      final BluebottleProjectile bb =
          BluebottleProjectile.createWithOwner(worldA, owner, owner.gun);
      bb.position = new Vec2(250.0, 200.0);
      worldA.addSprite(bb);

      // Owner contact does not trigger.
      bb.collide(owner, null, null);
      expect(bb.triggered, isFalse);
      expect(bb.remove, isFalse);

      // Non-friendly player contact triggers angry swell-up fuse.
      enemy.setCenter(bb.centerPoint().add(new Vec2(10.0, 0.0)));
      bb.collide(enemy, null, null);
      expect(bb.triggered, isTrue);
      expect(bb.remove, isFalse);

      // Mid-fuse: swells up and renders angry eyes cleanly.
      bb.frame(BluebottleProjectile.TRIGGER_FUSE * 0.5, 1);
      expect(bb.activationProgress, greaterThan(0.4));
      expect(bb.remove, isFalse);
      final HTMLCanvasElement scratch = HTMLCanvasElement()
        ..width = 400
        ..height = 400;
      bb.draw(scratch.context2D, false);

      // Completing the fuse detonates.
      bb.frame(BluebottleProjectile.TRIGGER_FUSE * 0.6, 2);
      expect(bb.remove, isTrue);
    });

    test('Global explosion damage falloff deals at least 1/3 damage at half radius', () async {
      final WormWorld world = await createTestWorld('fall1');
      world.startAsServer('name1');
      world.frameDraw(0.6);
      final LocalPlayerSprite target = world.playerSprite!;
      const double radius = 120.0;
      const int maxDamage = 60;

      // Center hit -> full damage.
      target.setCenter(new Vec2(200.0, 200.0));
      expect(
          velocityForSingleSprite(target, new Vec2(200.0, 200.0), radius, maxDamage),
          equals(maxDamage));

      // Halfway to edge (distance from surface == radius / 2) -> >= 1/3 damage.
      final double halfOffset = radius / 2.0 + target.getRadius();
      final int halfDamage = velocityForSingleSprite(
          target, new Vec2(200.0 + halfOffset, 200.0), radius, maxDamage);
      expect(halfDamage, greaterThanOrEqualTo((maxDamage / 3).ceil()));

      // Outside radius -> 0 damage.
      final double outsideOffset = radius + target.getRadius() + 5.0;
      expect(
          velocityForSingleSprite(
              target, new Vec2(200.0 + outsideOffset, 200.0), radius, maxDamage),
          equals(0));
    });

    test('Positional audio uses centerPoint, smooth rolloff, stereo pan, and camera fallback', () async {
      final WormWorld world = await createTestWorld('pos1');
      world.startAsServer('name1');
      world.frameDraw(0.6);
      final LocalPlayerSprite player = world.playerSprite!;
      final Vec2 listener = player.centerPoint();

      // Within full-volume core -> volume 1.0, centered pan 0.0.
      final near = world.positionalAudioParams(listener.add(new Vec2(50.0, 0.0)));
      expect(near.volume, equals(1.0));
      expect(near.pan, greaterThan(0.0));

      // Left vs right stereo panning.
      final left = world.positionalAudioParams(listener.add(new Vec2(-400.0, 0.0)));
      final right = world.positionalAudioParams(listener.add(new Vec2(400.0, 0.0)));
      expect(left.pan, lessThan(0.0));
      expect(right.pan, greaterThan(0.0));
      expect(left.volume, greaterThan(0.4));

      // Beyond max hearing radius -> 0.0 volume.
      final far = world.positionalAudioParams(
          listener.add(new Vec2(WormWorld.SOUND_MAX_HEARING_RADIUS + 50.0, 0.0)));
      expect(far.volume, equals(0.0));

      // Dead / spectating fallback (playerSprite == null) still hears from camera center.
      world.playerSprite = null;
      final spectatorNear = world.positionalAudioParams(listener);
      expect(spectatorNear.volume, greaterThan(0.0));
    });

    test('Local player damage triggers damped camera shake instead of white flash', () async {
      final WormWorld world = await createTestWorld('shake1');
      world.startAsServer('name1');
      for (int i = 0; i < 40; i++) {
        world.frameDraw(0.05);
      }
      final LocalPlayerSprite player = world.playerSprite!;
      expect(world.cameraShakeTrauma, equals(0.0));
      expect(world.currentCameraShakeOffset(), equals(Vec2.ZERO));

      // Taking damage adds camera shake trauma and decays smoothly to zero.
      player.takeDamage(30, player, Mod.ZOOKA);
      expect(world.cameraShakeTrauma, greaterThan(0.2));
      expect(world.currentCameraShakeOffset().sum(), greaterThan(0.0));

      for (int i = 0; i < 30; i++) {
        world.frameDraw(0.05);
      }
      expect(world.cameraShakeTrauma, equals(0.0));
      expect(world.currentCameraShakeOffset(), equals(Vec2.ZERO));
    });

    test('Remote client projectile fast-forwards by clamped one-way delay on fire', () async {
      final WormWorld worldA = await createTestWorld('ffa');
      final WormWorld worldB = await createTestWorld('ffb');
      worldA.startAsServer('commander');
      worldB.connectTo('ffa', 'client');
      worldB.network().getServerConnection()?.sendClientEnter();
      for (int i = 0; i < 20; i++) {
        worldA.frameDraw(0.05);
        worldB.frameDraw(0.05);
      }

      final LocalPlayerSprite commanderPlayer = worldA.playerSprite!;
      final LocalPlayerSprite remotePlayer =
          worldA.spriteIndex[worldB.playerSprite!.networkId!] as LocalPlayerSprite;
      final ConnectionWrapper connB = worldA.network().peer.connections['ffb']!;

      // Clear terrain and move commanderPlayer out of the firing line so the
      // dart flies freely across the 88px test map during fast-forward.
      worldA.byteWorld.clearAt(
          new Vec2(worldA.byteWorld.width * 0.5, worldA.byteWorld.height * 0.5),
          worldA.byteWorld.width.toDouble());
      commanderPlayer.position = new Vec2(0.0, 0.0);
      commanderPlayer.velocity = new Vec2(0.0, 0.0);
      remotePlayer.position = new Vec2(0.0, 40.0);
      remotePlayer.velocity = new Vec2(0.0, 0.0);
      remotePlayer.angle = 0.0;
      remotePlayer.gun.angle = 0.0;
      worldA.frameDraw(0.001);
      remotePlayer.position = new Vec2(0.0, 40.0);
      remotePlayer.gun.angle = 0.0;
      remotePlayer.gun.position = remotePlayer.centerPoint();

      // Commander has 0ms fast-forward.
      expect(worldA.fastForwardSecondsForPlayer(commanderPlayer), equals(0.0));

      // First sample 8ms RTT -> 4ms one-way (< 5ms threshold) -> 0ms fast-forward.
      connB.sampleLatency(const Duration(milliseconds: 8));
      expect(worldA.fastForwardSecondsForPlayer(remotePlayer), equals(0.0));

      // Fire with 0ms fast-forward and record baseline spawn position.
      final WeaponState ws = remotePlayer.weaponState!;
      ws.selectedWeaponIndex =
          ws.weapons.indexWhere((Weapon w) => w.name == 'Dart gun');
      final int baselineStart = worldA.spriteIndex.waitingSpriteCount;
      ws.fire();
      final List<Sprite> baselineSpawned =
          worldA.spriteIndex.waitingSpritesFrom(baselineStart);
      expect(baselineSpawned, hasLength(1));
      final double baselineX = baselineSpawned.first.position.x;
      worldA.spriteIndex.removeWaitingSprite(baselineSpawned.first);

      // Push EMA up to ~80ms RTT -> ~40ms one-way delay (stays within 88px map).
      for (int i = 0; i < 25; i++) {
        connB.sampleLatency(const Duration(milliseconds: 80));
      }
      final double ff40 = worldA.fastForwardSecondsForPlayer(remotePlayer);
      expect(ff40, closeTo(0.04, 0.002));

      ws.getSelectedWeapon().untilNextFire = 0.0;
      final int ffStart = worldA.spriteIndex.waitingSpriteCount;
      ws.fire();
      final List<DartProjectile> ffSpawned = worldA.spriteIndex
          .waitingSpritesFrom(ffStart)
          .whereType<DartProjectile>()
          .toList();
      expect(ffSpawned, hasLength(1));
      expect(ffSpawned.first.position.x, greaterThan(baselineX + 10.0));

      // High RTT (500ms -> 250ms one-way) is clamped to 100ms max.
      for (int i = 0; i < 30; i++) {
        connB.sampleLatency(const Duration(milliseconds: 500));
      }
      expect(worldA.fastForwardSecondsForPlayer(remotePlayer),
          equals(WormWorld.MAX_PROJECTILE_FAST_FORWARD_MILLIS / 1000.0));
    });

    test('Projectile fast-forward checks collision at spawn point before advancing', () async {
      final WormWorld worldA = await createTestWorld('ffca');
      final WormWorld worldB = await createTestWorld('ffcb');
      worldA.startAsServer('commander');
      worldB.connectTo('ffca', 'client');
      worldB.network().getServerConnection()?.sendClientEnter();
      for (int i = 0; i < 20; i++) {
        worldA.frameDraw(0.05);
        worldB.frameDraw(0.05);
      }

      final LocalPlayerSprite commanderPlayer = worldA.playerSprite!;
      final LocalPlayerSprite remotePlayer =
          worldA.spriteIndex[worldB.playerSprite!.networkId!] as LocalPlayerSprite;
      final ConnectionWrapper connB = worldA.network().peer.connections['ffcb']!;
      for (int i = 0; i < 20; i++) {
        connB.sampleLatency(const Duration(milliseconds: 160));
      }

      // Clear terrain and position commanderPlayer directly at the dart spawn point
      // (owner.size.sum() / 2 in front of owner.centerPoint()).
      worldA.byteWorld.clearAt(
          new Vec2(worldA.byteWorld.width * 0.5, worldA.byteWorld.height * 0.5),
          worldA.byteWorld.width.toDouble());
      remotePlayer.position = new Vec2(10.0, 40.0);
      remotePlayer.velocity = new Vec2(0.0, 0.0);
      remotePlayer.angle = 0.0;
      remotePlayer.gun.angle = 0.0;
      final Vec2 dartSpawnCenter = remotePlayer
          .centerPoint()
          .add(new Vec2(remotePlayer.size.sum() / 2, 0.0));
      commanderPlayer.setCenter(dartSpawnCenter);
      commanderPlayer.velocity = new Vec2(0.0, 0.0);
      // Sync spatial grid with updated positions.
      worldA.frameDraw(0.001);
      remotePlayer.position = new Vec2(10.0, 40.0);
      remotePlayer.gun.angle = 0.0;
      commanderPlayer.setCenter(remotePlayer
          .centerPoint()
          .add(new Vec2(remotePlayer.size.sum() / 2, 0.0)));

      final int healthBefore = commanderPlayer.health;
      final WeaponState ws = remotePlayer.weaponState!;
      ws.selectedWeaponIndex =
          ws.weapons.indexWhere((Weapon w) => w.name == 'Dart gun');
      final int startIdx = worldA.spriteIndex.waitingSpriteCount;
      ws.fire();

      // Should hit commanderPlayer at the spawn point rather than tunneling past.
      expect(commanderPlayer.health, lessThan(healthBefore));
      expect(
        worldA.spriteIndex.waitingSpritesFrom(startIdx).whereType<DartProjectile>(),
        isEmpty,
      );
    });

    test('MovementType skips interpolation for ballistic projectiles and keeps SnapshotInterpolator monotonic', () async {
      final WormWorld world = await createTestWorld('interp1');
      world.startAsServer('host');
      world.frameDraw(0.05);

      // Predictable ballistic projectile skips SnapshotInterpolator completely.
      final DartProjectile dart = DartProjectile(
        world,
        10.0,
        20.0,
        world.imageIndex().getImageIdByName('dart.png'),
        world.imageIndex(),
      );
      dart.networkType = NetworkType.REMOTE;
      expect(dart.movementType, equals(MovementType.BALLISTIC));
      expect(dart.usesNetworkInterpolation, isFalse);

      dart.pushNetworkSnapshot(Vec2(10.0, 20.0), Vec2(400.0, 0.0), 0.0);
      expect(dart.hasNetworkSnapshots, isFalse);
      dart.frame(0.02, 1);
      expect(dart.renderPosition.x, closeTo(18.0, 1e-6));
      expect(dart.renderPosition.x, equals(dart.position.x));

      final HTMLCanvasElement scratch = HTMLCanvasElement()
        ..width = 400
        ..height = 400;
      // Ballistic drawWithInterpolation uses simulated position directly.
      dart.drawWithInterpolation(scratch.context2D, false);
      expect(dart.position.x, closeTo(18.0, 1e-6));

      // Bouncing / dynamic sprites use SnapshotInterpolator with monotonic renderTime.
      final BananaCake cake = BananaCake(
        world,
        0.0,
        0.0,
        world.imageIndex().getImageIdByName('cake.png'),
        world.imageIndex(),
      );
      expect(cake.movementType, equals(MovementType.BOUNCING));
      expect(cake.usesNetworkInterpolation, isTrue);
      cake.networkType = NetworkType.REMOTE;
      cake.pushNetworkSnapshot(Vec2(0.0, 0.0), Vec2(100.0, 0.0), 0.0);
      cake.frame(0.025, 1);
      cake.pushNetworkSnapshot(Vec2(5.0, 0.0), Vec2(100.0, 0.0), 0.0);
      cake.frame(0.02, 1);
      final double cakeAuthX = cake.position.x;
      cake.drawWithInterpolation(scratch.context2D, false);
      // Authoritative position is preserved after drawWithInterpolation.
      expect(cake.position.x, equals(cakeAuthX));

      final SnapshotInterpolator interp = SnapshotInterpolator();
      interp.push(Vec2(0.0, 0.0), Vec2(100.0, 0.0), 0.0);
      // 1-snapshot hold: renderPosition stays at S0 instead of jumping ahead and snapping back.
      interp.advance(0.025);
      final double x1 = interp.renderPosition!.x;
      expect(x1, equals(0.0));
      interp.advance(0.025);
      expect(interp.renderPosition!.x, equals(0.0));

      // 2nd snapshot arrives: renderPosition never moves backward.
      interp.push(Vec2(5.0, 0.0), Vec2(100.0, 0.0), 0.0);
      double prevX = x1;
      for (int i = 0; i < 6; i++) {
        interp.advance(0.02);
        expect(interp.renderPosition!.x, greaterThanOrEqualTo(prevX));
        prevX = interp.renderPosition!.x;
      }

      // Late 3rd snapshot increases _interpDelay: renderPosition still moves monotonically forward.
      interp.push(Vec2(17.0, 0.0), Vec2(100.0, 0.0), 0.0);
      for (int i = 0; i < 4; i++) {
        interp.advance(0.02);
        expect(interp.renderPosition!.x, greaterThanOrEqualTo(prevX));
        prevX = interp.renderPosition!.x;
      }

      // Teleport jump (> 180px) resets interpolation history and snaps to new position.
      final bool snapped = interp.push(Vec2(300.0, 0.0), Vec2(0.0, 0.0), 0.0);
      expect(snapped, isTrue);
      expect(interp.renderPosition, isNull);
      interp.advance(0.02);
      expect(interp.renderPosition!.x, equals(300.0));
    });

    test('CreateSpriteFromNetwork uses sprite position for spawn_sound instead of (0, 0)', () async {
      final WormWorld world = await createTestWorld('sndpos');
      final Sounds sounds = getIt<Sounds>();

      world.startAsServer('host');
      world.frameDraw(0.05);
      final ConnectionWrapper conn = ConnectionWrapper(
        world.network(),
        world.hudMessages,
        'remote',
        world.packetListenerBindings,
        ConfigParams({}),
        ConnectionFrameHandler(ConfigParams({})),
        Clock(),
      );

      final int before = sounds.getPlayCountForTest(Sound.DARTGUN);

      // Listener at (2000, 2000): far from (0, 0), right next to (2020, 2000).
      world.playerSprite!.position = Vec2(2000.0, 2000.0);
      final SpriteUpdate nearUpdate = SpriteUpdate()
        ..position = Vec2(2020.0, 2000.0).toProto()
        ..size = Vec2(20.0, 6.0).toProto()
        ..spawnSound = Sound.DARTGUN.index;
      world.spriteIndex.CreateSpriteFromNetwork(
          world, 5001, SpriteConstructor.DART, conn, nearUpdate);
      expect(sounds.getPlayCountForTest(Sound.DARTGUN), equals(before + 1));

      // Listener at (0, 0): far from (2020, 2000) -> spawn_sound must stay silent.
      world.playerSprite!.position = Vec2(0.0, 0.0);
      final SpriteUpdate farUpdate = SpriteUpdate()
        ..position = Vec2(2020.0, 2000.0).toProto()
        ..size = Vec2(20.0, 6.0).toProto()
        ..spawnSound = Sound.DARTGUN.index;
      world.spriteIndex.CreateSpriteFromNetwork(
          world, 5002, SpriteConstructor.DART, conn, farUpdate);
      expect(sounds.getPlayCountForTest(Sound.DARTGUN), equals(before + 1));
    });

    test('Rope drawLayer renders after attached target even when target has higher networkId', () async {
      final WormWorld world = await createTestWorld('ropelayer');
      world.startAsServer('host');
      world.frameDraw(0.05);

      final List<String> drawOrder = <String>[];
      final _OrderRecordingSprite target =
          _OrderRecordingSprite(Vec2(100.0, 100.0), Vec2(40.0, 40.0), drawOrder)
            ..networkId = 9000
            ..networkType = NetworkType.LOCAL_ONLY;
      final _OrderRecordingRope rope =
          _OrderRecordingRope(world, world.playerSprite!, drawOrder)
            ..networkId = 50
            ..networkType = NetworkType.LOCAL_ONLY
            ..locked = true
            ..lockedOnOther = target;

      expect(target.drawLayer, equals(DrawLayer.WORLD));
      expect(rope.drawLayer, equals(DrawLayer.OVERLAY));

      world.addSprite(rope);
      world.addSprite(target);
      world.frameDraw(0.01);

      expect(drawOrder, equals(<String>['target', 'rope']));
    });

    test('Mystery roulette excludes last 3 rolled weapons in a sliding window',
        () async {
      final WormWorld world = await createTestWorld('mwin');
      world.startAsServer('host');
      for (int i = 0; i < 40 && !world.playerSprite!.inGame(); i++) {
        world.frameDraw(0.05);
      }
      expect(world.playerSprite!.inGame(), isTrue);

      final WeaponState ws = world.playerSprite!.weaponState!;
      final List<int> mystery = ws.mysteryWeaponIndices();
      expect(mystery.length, greaterThanOrEqualTo(4));

      // Seed history with A, B, C and keep slots available by depleting each.
      final int a = mystery[0];
      final int b = mystery[1];
      final int c = mystery[2];
      for (final int forced in <int>[a, b, c]) {
        final int picked = ws.triggerMysteryRoulette(
          forcedWeaponIndex: forced,
          forcedBingoTier: BingoTier.none,
        );
        expect(picked, equals(forced));
        ws.cancelMysteryRoulette();
        ws.weapons[picked].shotsLeft = 0;
        ws.weapons[picked].unlocked = false;
      }
      expect(ws.recentMysteryWeaponIndices(), equals(<int>[a, b, c]));

      // Next 30 rolls must never repeat any of the previous 3 rolled weapons.
      for (int i = 0; i < 30; i++) {
        final List<int> previousWindow =
            List<int>.from(ws.recentMysteryWeaponIndices());
        expect(previousWindow, hasLength(3));
        final int picked = ws.triggerMysteryRoulette(
          forcedBingoTier: BingoTier.none,
        );
        expect(picked, greaterThanOrEqualTo(0));
        expect(previousWindow.contains(picked), isFalse,
            reason:
                'Roll $i picked $picked which is in previous 3: $previousWindow');
        expect(
          ws.recentMysteryWeaponIndices(),
          equals(<int>[previousWindow[1], previousWindow[2], picked]),
        );
        ws.cancelMysteryRoulette();
        ws.weapons[picked].shotsLeft = 0;
        ws.weapons[picked].unlocked = false;
      }
    });

    test('Mystery roulette recent 3 history survives commander switch via GameState',
        () async {
      expectWarningContaining('Duplicate handshake received');
      expectWarningContaining('Dropping old data');
      expectWarningContaining('Commander data update for missing sprite');
      expectWarningContaining('No bound network listener');

      final WormWorld worldA = await createTestWorld('cmda');
      worldA.startAsServer('HostA');
      worldA.frameDraw(0.05);

      final WormWorld worldB = await createTestWorld(
        'cmdb',
        signalPeerOpen: false,
        setPlayerImage: true,
        selectMap: false,
        completeLoader: false,
        initByteWorld: false,
      );
      final FakeImageFactory imageFactoryB =
          getIt<ImageFactory>() as FakeImageFactory;
      await signalOpen(worldB, <String>['cmda']);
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

      final LocalPlayerSprite playerBOnA = worldA.spriteIndex
          .spriteIds()
          .map((int id) => worldA.spriteIndex[id])
          .whereType<LocalPlayerSprite>()
          .firstWhere((LocalPlayerSprite p) => p.info.connectionId == 'cmdb');
      final WeaponState wsOnA = playerBOnA.weaponState!;
      final List<int> mystery = wsOnA.mysteryWeaponIndices();
      final List<int> seeded = <int>[mystery[0], mystery[1], mystery[2]];

      for (final int forced in seeded) {
        wsOnA.triggerMysteryRoulette(
          forcedWeaponIndex: forced,
          forcedBingoTier: BingoTier.none,
        );
        wsOnA.cancelMysteryRoulette();
        wsOnA.weapons[forced].shotsLeft = 0;
        wsOnA.weapons[forced].unlocked = false;
      }

      // Sync GameState from commander A to client B.
      for (int i = 0; i < 10; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 2);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 2);
      }

      expect(
        worldB.network().getGameState().playerInfoByConnectionId('cmdb')!
            .recentMysteryWeapons,
        equals(seeded),
      );
      expect(
        worldB.playerSprite!.weaponState!.recentMysteryWeaponIndices(),
        equals(seeded),
      );

      // Disconnect commander A so client B takes over as commander.
      worldB.network().peer.connections['cmda']!.close('commander left');
      for (int i = 0; i < 5; i++) {
        worldB.frameDraw(0.05);
      }
      expect(worldB.network().isCommander(), isTrue);

      final WeaponState wsOnB = worldB.playerSprite!.weaponState!;
      expect(wsOnB.recentMysteryWeaponIndices(), equals(seeded));

      final int nextPick = wsOnB.triggerMysteryRoulette(
        forcedBingoTier: BingoTier.none,
      );
      expect(seeded.contains(nextPick), isFalse,
          reason:
              'New commander must respect prior 3-weapon history $seeded');
      expect(
        wsOnB.recentMysteryWeaponIndices(),
        equals(<int>[seeded[1], seeded[2], nextPick]),
      );
    });
  });
}

class _OrderRecordingSprite extends MovingSprite {
  final List<String> drawOrder;
  _OrderRecordingSprite(Vec2 pos, Vec2 size, this.drawOrder)
      : super(pos, size, SpriteType.RECT);

  @override
  draw(CanvasRenderingContext2D context, bool debug) {
    drawOrder.add('target');
  }
}

class _OrderRecordingRope extends Rope {
  final List<String> drawOrder;
  _OrderRecordingRope(WormWorld world, LocalPlayerSprite owner, this.drawOrder)
      : super.createWithOwner(world, owner, 0.0, 0.0);

  @override
  draw(CanvasRenderingContext2D context, bool debug) {
    drawOrder.add('rope');
    super.draw(context, debug);
  }
}
