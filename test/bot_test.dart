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

      // No opponent yet -> keys remain released.
      bot.tick(0.016);
      expect(world.localKeyState.keysDown.containsKey(KeyCodeDart.F), isFalse);
      expect(world.localKeyState.keysDown.containsKey(KeyCodeDart.D), isFalse);
      expect(world.localKeyState.keysDown.containsKey(KeyCodeDart.A), isFalse);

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

      // Opponent dies/leaves -> bot releases combat and movement keys.
      enemy.remove = true;
      bot.tick(0.016);
      expect(world.localKeyState.keysDown.containsKey(KeyCodeDart.F), isFalse);
      expect(world.localKeyState.keysDown.containsKey(KeyCodeDart.D), isFalse);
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
  });
}
