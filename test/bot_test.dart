import 'package:dart2d/net/state_updates.pb.dart';
import 'package:dart2d/phys/vec2.dart';
import 'package:dart2d/sprites/sprites.dart';
import 'package:dart2d/util/util.dart';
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

  LocalPlayerSprite spawnPlayerInWorld(
    WormWorld world, {
    required String connectionId,
    required int spriteId,
    required Vec2 position,
  }) {
    final PlayerInfoProto info = PlayerInfoProto()
      ..connectionId = connectionId
      ..name = 'player_$connectionId'
      ..spriteId = spriteId
      ..inGame = true;
    world.network().gameState.addPlayerInfo(info);
    if (world.network().getGameState().getKeyStateFor(connectionId) == null) {
      world.network().getGameState().updateWithLocalKeyState(
          connectionId, KeyState());
    }

    final LocalPlayerSprite sprite = LocalPlayerSprite(
      world,
      world.imageIndex(),
      null,
      info,
      position,
      0,
    )..networkId = spriteId;
    world.spriteIndex[spriteId] = sprite;
    return sprite;
  }

  group('Bot', () {
    test('targets nearest opponent, walks toward them, and releases keys when no target exists', () async {
      final WormWorld world = await createTestWorld('a');
      world.startAsServer('a');
      world.frameDraw(0.6);
      world.frameDraw(0.6);

      final LocalPlayerSprite self = world.playerSprite!;
      self.position = Vec2(100, 100);

      final Bot bot = getIt<Bot>();

      // No opponent yet -> fire/aim keys stay released while bot explores.
      bot.tick(0.016);
      expect(world.localKeyState.keysDown.containsKey(KeyCodeDart.F), isFalse);
      expect(
        world.localKeyState.keysDown.containsKey(KeyCodeDart.D) ||
            world.localKeyState.keysDown.containsKey(KeyCodeDart.A),
        isTrue,
      );

      // Add an opponent to the right -> bot walks right (D) and fires (F).
      final LocalPlayerSprite enemy = spawnPlayerInWorld(
        world,
        connectionId: 'b',
        spriteId: 2000,
        position: Vec2(260, 100),
      );

      bot.tick(0.016);
      expect(world.localKeyState.keysDown.containsKey(KeyCodeDart.D), isTrue);
      expect(world.localKeyState.keysDown.containsKey(KeyCodeDart.A), isFalse);
      expect(world.localKeyState.keysDown.containsKey(KeyCodeDart.F), isTrue);

      // Opponent dies/leaves -> bot stops firing.
      enemy.remove = true;
      bot.tick(0.016);
      expect(world.localKeyState.keysDown.containsKey(KeyCodeDart.F), isFalse);
    });

    test('re-acquires new player sprite across multiple games without locking up', () async {
      final WormWorld world = await createTestWorld('a');
      world.startAsServer('a');
      world.frameDraw(0.6);
      world.frameDraw(0.6);

      final Bot bot = getIt<Bot>();
      final SelfPlayerInfoProvider selfInfoProvider =
          getIt<SelfPlayerInfoProvider>();

      // Game 1: self at (100, 100), enemy1 at (260, 100) -> walks right (D).
      final LocalPlayerSprite game1Self = world.playerSprite!;
      game1Self.position = Vec2(100, 100);
      spawnPlayerInWorld(
        world,
        connectionId: 'b',
        spriteId: 2000,
        position: Vec2(260, 100),
      );
      bot.tick(0.016);
      expect(world.localKeyState.keysDown.containsKey(KeyCodeDart.D), isTrue);
      expect(world.localKeyState.keysDown.containsKey(KeyCodeDart.F), isTrue);

      // Transition between games: old sprite removed and player is out of game.
      game1Self.remove = true;
      selfInfoProvider.getSelfInfo()!.inGame = false;
      world.network().gameState.gameStateProto.playerInfo.removeWhere(
        (PlayerInfoProto p) => p.connectionId == 'b',
      );
      bot.tick(0.016);
      expect(world.localKeyState.keysDown.containsKey(KeyCodeDart.D), isFalse);
      expect(world.localKeyState.keysDown.containsKey(KeyCodeDart.F), isFalse);

      // Game 2: new self sprite at (300, 100), enemy2 to the left at (120, 100).
      final PlayerInfoProto selfGame2Info = selfInfoProvider.getSelfInfo()!
        ..spriteId = 3000
        ..inGame = true;
      final LocalPlayerSprite game2Self = LocalPlayerSprite(
        world,
        world.imageIndex(),
        null,
        selfGame2Info,
        Vec2(300, 100),
        0,
      )..networkId = 3000;
      world.spriteIndex[3000] = game2Self;
      spawnPlayerInWorld(
        world,
        connectionId: 'c',
        spriteId: 4000,
        position: Vec2(120, 100),
      );
      expect(identical(game1Self, game2Self), isFalse);

      bot.tick(0.016);
      expect(world.localKeyState.keysDown.containsKey(KeyCodeDart.A), isTrue);
      expect(world.localKeyState.keysDown.containsKey(KeyCodeDart.D), isFalse);
      // Gun starts pointing right (0.0) while enemy2 is left -> aims first, then fires once aligned.
      expect(world.localKeyState.keysDown.containsKey(KeyCodeDart.F), isFalse);
      game2Self.gun.angle = 3.141592653589793;
      bot.tick(0.016);
      expect(world.localKeyState.keysDown.containsKey(KeyCodeDart.F), isTrue);
    });

    test('jumps only when stuck in place, not while moving right/down', () async {
      final WormWorld world = await createTestWorld('a');
      world.startAsServer('a');
      world.frameDraw(0.6);
      world.frameDraw(0.6);

      final LocalPlayerSprite self = world.playerSprite!;
      self.position = Vec2(100, 100);
      spawnPlayerInWorld(
        world,
        connectionId: 'b',
        spriteId: 2000,
        position: Vec2(500, 100),
      );

      final Bot bot = getIt<Bot>();

      // Moving right by +12px per tick should never trigger jump (W).
      for (int i = 0; i < 12; i++) {
        self.position.x += 12;
        bot.tick(0.016);
        expect(world.localKeyState.keysDown.containsKey(KeyCodeDart.W), isFalse);
      }

      // Standing still for > 7 ticks triggers jump (W).
      for (int i = 0; i < 9; i++) {
        bot.tick(0.016);
      }
      expect(world.localKeyState.keysDown.containsKey(KeyCodeDart.W), isTrue);

      // Moving > 10px again releases jump (W).
      self.position.x += 20;
      bot.tick(0.016);
      expect(world.localKeyState.keysDown.containsKey(KeyCodeDart.W), isFalse);
    });

    test('limits vision range and adapts difficulty to score difference', () async {
      final WormWorld world = await createTestWorld('a');
      world.startAsServer('a');
      world.frameDraw(0.6);
      world.frameDraw(0.6);

      final LocalPlayerSprite self = world.playerSprite!;
      self.position = Vec2(100, 100);
      final LocalPlayerSprite farEnemy = spawnPlayerInWorld(
        world,
        connectionId: 'b',
        spriteId: 2000,
        position: Vec2(1400, 100),
      );
      final PlayerInfoProto selfInfo = getIt<SelfPlayerInfoProvider>().getSelfInfo()!;
      final PlayerInfoProto enemyInfo =
          world.network().getGameState().playerInfoByConnectionId('b')!;

      final Bot bot = getIt<Bot>();
      expect(bot.computeDifficulty(), equals(0.5));

      // Opponent at 1300px away is beyond sight range -> bot does not fire.
      bot.tick(0.016);
      expect(world.localKeyState.keysDown.containsKey(KeyCodeDart.F), isFalse);

      // Bot far ahead (+4) -> difficulty drops to 0.0 (shorter 500px sight).
      selfInfo.score = 6;
      enemyInfo.score = 2;
      expect(bot.computeDifficulty(), equals(0.0));
      farEnemy.position = Vec2(750, 100); // 650px away: outside 500px sight.
      bot.tick(0.016);
      expect(world.localKeyState.keysDown.containsKey(KeyCodeDart.F), isFalse);

      // Bot far behind (-4) -> difficulty rises to 1.0 (850px sight, true aim).
      selfInfo.score = 1;
      enemyInfo.score = 5;
      expect(bot.computeDifficulty(), equals(1.0));
      bot.tick(0.016);
      expect(world.localKeyState.keysDown.containsKey(KeyCodeDart.F), isTrue);
    });

    test('seeks useful nearby powerups and prefers mystery weapons', () async {
      final WormWorld world = await createTestWorld('a');
      world.startAsServer('a');
      world.frameDraw(0.6);
      world.frameDraw(0.6);

      final LocalPlayerSprite self = world.playerSprite!;
      self.position = Vec2(400, 100);
      self.health = LocalPlayerSprite.MAX_HEALTH;

      // Full-health HEALTH powerup to the left is ignored; POWERUP to the right is sought.
      final Powerup fullHealth =
          Powerup(Vec2(260, 100), PowerUpType.HEALTH, world.imageIndex())
            ..networkId = 5000;
      final Powerup mysteryBox =
          Powerup(Vec2(560, 100), PowerUpType.POWERUP, world.imageIndex())
            ..networkId = 5001;
      world.spriteIndex[5000] = fullHealth;
      world.spriteIndex[5001] = mysteryBox;

      final Bot bot = getIt<Bot>();
      bot.tick(0.016);
      expect(world.localKeyState.keysDown.containsKey(KeyCodeDart.D), isTrue);
      expect(world.localKeyState.keysDown.containsKey(KeyCodeDart.A), isFalse);

      // Once holding an unlocked mystery weapon, bot keeps it across weapon-change ticks.
      final int mysteryIdx =
          self.weaponState!.weapons.indexWhere((w) => w.isMysteryWeapon);
      self.weaponState!.weapons[mysteryIdx].unlocked = true;
      self.weaponState!.weapons[mysteryIdx].shotsLeft = 3;
      self.weaponState!.selectedWeaponIndex = mysteryIdx;

      for (int i = 0; i < 10; i++) {
        bot.tick(0.5);
      }
      expect(self.weaponState!.selectedWeaponIndex, equals(mysteryIdx));
    });

    test('abandons unreachable powerup when stuck in place and switches tactics', () async {
      final WormWorld world = await createTestWorld('a');
      world.startAsServer('a');
      world.frameDraw(0.6);
      world.frameDraw(0.6);

      final LocalPlayerSprite self = world.playerSprite!;
      self.position = Vec2(200, 100);
      spawnPlayerInWorld(
        world,
        connectionId: 'b',
        spriteId: 2000,
        position: Vec2(50, 100),
      );
      final Powerup unreachableBox =
          Powerup(Vec2(400, 100), PowerUpType.POWERUP, world.imageIndex())
            ..networkId = 5001;
      world.spriteIndex[5001] = unreachableBox;

      final Bot bot = getIt<Bot>();
      bot.tick(0.1);
      expect(world.localKeyState.keysDown.containsKey(KeyCodeDart.D), isTrue);
      expect(world.localKeyState.keysDown.containsKey(KeyCodeDart.A), isFalse);

      // Remain stuck in roughly the same position past POWERUP_STUCK_SECONDS.
      for (int i = 0; i < 10; i++) {
        bot.tick(0.1);
      }
      // Bot gives up on the powerup to the right and switches to the enemy on the left.
      expect(world.localKeyState.keysDown.containsKey(KeyCodeDart.A), isTrue);
      expect(world.localKeyState.keysDown.containsKey(KeyCodeDart.D), isFalse);
    });

    test('creates horizontal distance when directly above a visible target', () async {
      final WormWorld world = await createTestWorld('a');
      world.startAsServer('a');
      world.frameDraw(0.6);
      world.frameDraw(0.6);

      final LocalPlayerSprite self = world.playerSprite!;
      self.position = Vec2(300, 100);
      final LocalPlayerSprite enemy = spawnPlayerInWorld(
        world,
        connectionId: 'b',
        spriteId: 2000,
        position: Vec2(290, 220),
      );

      final Bot bot = getIt<Bot>();
      bot.tick(0.016);
      // Self is slightly right of enemy and directly above -> strafe right (D) away from enemy.x.
      expect(world.localKeyState.keysDown.containsKey(KeyCodeDart.D), isTrue);
      expect(world.localKeyState.keysDown.containsKey(KeyCodeDart.A), isFalse);

      // Enemy far below beyond sight range -> bot does not see or target it.
      enemy.position = Vec2(290, 1500);
      bot.tick(0.016);
      expect(world.localKeyState.keysDown.containsKey(KeyCodeDart.F), isFalse);
    });

    test('reacts at point-blank range and scales reaction with score difficulty', () async {
      final WormWorld world = await createTestWorld('a');
      world.startAsServer('a');
      world.frameDraw(0.6);
      world.frameDraw(0.6);

      final LocalPlayerSprite self = world.playerSprite!;
      self.position = Vec2(200, 100);
      final LocalPlayerSprite enemy = spawnPlayerInWorld(
        world,
        connectionId: 'b',
        spriteId: 2000,
        position: Vec2(300, 100), // 100px away.
      );
      final PlayerInfoProto selfInfo =
          getIt<SelfPlayerInfoProvider>().getSelfInfo()!;
      final PlayerInfoProto enemyInfo =
          world.network().getGameState().playerInfoByConnectionId('b')!;

      final Bot bot = getIt<Bot>();

      // Far ahead (difficulty = 0.0, closeRange = 55px) -> 100px is not point-blank; walks right.
      selfInfo.score = 6;
      enemyInfo.score = 2;
      bot.tick(0.016);
      expect(world.localKeyState.keysDown.containsKey(KeyCodeDart.D), isTrue);
      expect(world.localKeyState.keysDown.containsKey(KeyCodeDart.W), isFalse);

      // Far behind (difficulty = 1.0, closeRange = 130px) -> 100px triggers evade + jump.
      selfInfo.score = 1;
      enemyInfo.score = 5;
      bot.tick(0.016);
      expect(world.localKeyState.keysDown.containsKey(KeyCodeDart.A), isTrue);
      expect(world.localKeyState.keysDown.containsKey(KeyCodeDart.W), isTrue);

      // True point-blank (45px) triggers evasion even when ahead.
      selfInfo.score = 6;
      enemyInfo.score = 2;
      enemy.position = Vec2(245, 100);
      bot.tick(0.016);
      expect(world.localKeyState.keysDown.containsKey(KeyCodeDart.A), isTrue);
    });

    test('in-process local bot spawns, ticks independently, resists pruning, and leaves when outsider joins', () async {
      expectWarningContaining('Duplicate handshake received');
      final WormWorld hostWorld = await createTestWorld('a');
      hostWorld.startAsServer('Host');
      hostWorld.frameDraw(0.6);

      // Commander spawns a local bot.
      expect(hostWorld.spawnLocalBot(name: 'PracticeBot'), isTrue);
      expect(hostWorld.hasLocalBot, isTrue);
      expect(hostWorld.localBotName, equals('PracticeBot'));
      // Cannot spawn a second local bot while one is active.
      expect(hostWorld.spawnLocalBot(name: 'SecondBot'), isFalse);

      hostWorld.frameDraw(0.05);
      final GameState gs = hostWorld.network().getGameState();
      final PlayerInfoProto? botInfo = gs.playerInfoByConnectionId('bot:1');
      expect(botInfo, isNotNull);
      expect(Bot.isLocalBotConnectionId(botInfo!.connectionId), isTrue);
      expect(gs.playerInfoList(), hasLength(2));

      // Pruning unreachable peers must NOT remove the commander's local bot.
      hostWorld.network().pruneUnreachableDisconnectedPlayers();
      expect(gs.playerInfoByConnectionId('bot:1'), isNotNull);

      // Bot uses its own isolated KeyState, not the human player's localKeyState.
      expect(gs.getKeyStateFor('bot:1'), isNotNull);
      expect(gs.getKeyStateFor('bot:1'), isNot(same(hostWorld.localKeyState)));

      // When a real outsider connects via clientPlayerSpec, the local bot leaves automatically.
      final WormWorld outsider = await createTestWorld('b');
      outsider.connectTo('a', 'RealPlayer');
      for (int i = 0; i < 10; i++) {
        hostWorld.frameDraw(0.1);
        outsider.frameDraw(0.1);
      }

      expect(hostWorld.hasLocalBot, isFalse);
      expect(gs.playerInfoByConnectionId('bot:1'), isNull);
      expect(gs.playerInfoByConnectionId('b'), isNotNull);
    });
  });
}
