import 'dart:math';

import 'package:dart2d/bindings/annotations.dart';
import 'package:dart2d/sprites/sprites.dart';
import 'package:dart2d/worlds/world_util.dart';
import 'package:dart2d/worlds/worlds.dart';
import 'package:test/test.dart';

import 'lib/test_injector.dart';
import 'lib/test_lib.dart';

void _pumpBoth(WormWorld a, WormWorld b, int frames, [double dt = 0.05]) {
  for (int i = 0; i < frames; i++) {
    a.frameDraw(dt);
    b.frameDraw(dt);
  }
}

LocalPlayerSprite _findPlayerSprite(WormWorld world, String peerId) {
  for (final int id in world.spriteIndex.spriteIds()) {
    final Sprite? sprite = world.spriteIndex[id];
    if (sprite is LocalPlayerSprite && sprite.info.connectionId == peerId) {
      return sprite;
    }
  }
  throw StateError('Missing LocalPlayerSprite for $peerId in ${world.network().peer.getId()}');
}

void main() {
  setUpAll(() {
    configureDependencies();
  });

  setUp(() {
    clearEnvironment();
    logOutputForTest();
    logConnectionData = false;
    configParameters['maxFrags'] = <String>['2'];
  });

  tearDown(() {
    configParameters.clear();
  });

  test('FullMultiplayerMatchFlow_ThreeConsecutiveMatches_ResetAndReplayCleanly',
      () async {
    expectWarningContaining('Duplicate handshake received');
    expectWarningContaining('Got client enter before loading completed');
    expectWarningContaining('Dropping old data');
    expectWarningContaining('Commander data update for missing sprite');
    expectWarningContaining('Received data for missing sprite');
    expectWarningContaining('Loader: !!Loader tick took');

    final WormWorld worldA = await createTestWorld(
      'a',
      signalPeerOpen: true,
      setPlayer: false,
      setPlayerImage: false,
      selectMap: false,
      completeLoader: false,
      loadImages: true,
      initByteWorld: false,
    );
    final FakeImageFactory imageFactoryA =
        getIt<ImageFactory>() as FakeImageFactory;

    final WormWorld worldB = await createTestWorld(
      'b',
      signalPeerOpen: false,
      setPlayer: false,
      setPlayerImage: false,
      selectMap: false,
      completeLoader: false,
      loadImages: true,
      initByteWorld: false,
    );
    final FakeImageFactory imageFactoryB =
        getIt<ImageFactory>() as FakeImageFactory;

    await signalOpen(worldB, <String>['a']);
    _pumpBoth(worldA, worldB, 5);

    for (int round = 1; round <= 3; round++) {
      // 1. Both peers start at PLAYER_SELECT with no active joinable game.
      expect(worldA.loader.currentState(), equals(LoaderState.PLAYER_SELECT),
          reason: 'Round $round: worldA should be in PLAYER_SELECT');
      expect(worldB.loader.currentState(), equals(LoaderState.PLAYER_SELECT),
          reason: 'Round $round: worldB should be in PLAYER_SELECT');
      expect(worldA.network().hasJoinableGame(), isFalse);
      expect(worldB.network().hasJoinableGame(), isFalse);

      // 2. Host (worldA) selects player -> WORLD_SELECT.
      setPlayerName('HostA');
      worldA.loader.playerWorldSelector.maybeSelectPlayerOrMap();
      _pumpBoth(worldA, worldB, 2);
      expect(worldA.loader.currentState(), equals(LoaderState.WORLD_SELECT),
          reason: 'Round $round: worldA should enter WORLD_SELECT');

      // 3. Host selects world/map -> WORLD_LOADING -> LOADED_AS_SERVER.
      worldA.loader.playerWorldSelector.setSelectedMapIndexForTest(round % 2);
      worldA.loader.playerWorldSelector.maybeSelectPlayerOrMap();
      await imageFactoryA.completeAllImages();
      for (int i = 0; i < 40 && !worldA.loaderCompleted(); i++) {
        _pumpBoth(worldA, worldB, 1);
      }
      expect(worldA.loader.currentState(), equals(LoaderState.LOADED_AS_SERVER),
          reason: 'Round $round: worldA should finish loading as server');
      expect(worldA.loaderCompleted(), isTrue,
          reason: 'Round $round: worldA.loaderCompleted() should be true');

      // 4. Client (worldB) selects player -> joins worldA's active game.
      setPlayerName('ClientB');
      worldB.loader.playerWorldSelector.maybeSelectPlayerOrMap();
      _pumpBoth(worldA, worldB, 4);
      await imageFactoryB.completeAllImages();
      for (int i = 0; i < 40 && !worldB.loaderCompleted(); i++) {
        _pumpBoth(worldA, worldB, 1);
      }
      expect(worldB.loader.currentState(),
          equals(LoaderState.LOADING_AS_CLIENT_COMPLETED),
          reason: 'Round $round: worldB should finish loading as client');
      expect(worldB.loaderCompleted(), isTrue,
          reason: 'Round $round: worldB.loaderCompleted() should be true');
      expect(worldA.network().getGameState().isInGame('a'), isTrue,
          reason: 'Round $round: a should be in game');
      expect(worldA.network().getGameState().isInGame('b'), isTrue,
          reason: 'Round $round: b should be in game');
      expect(worldA.network().getGameState().hasWinner(), isFalse,
          reason: 'Round $round: no winner yet');

      // 5. Deal lethal damage twice (maxFrags = 2) until player A wins.
      final LocalPlayerSprite playerA = _findPlayerSprite(worldA, 'a');
      final LocalPlayerSprite playerB = _findPlayerSprite(worldA, 'b');

      for (int frag = 1; frag <= 2; frag++) {
        for (int i = 0; i < 150 && !playerB.inGame(); i++) {
          _pumpBoth(worldA, worldB, 1, 0.05);
        }
        expect(playerB.inGame(), isTrue,
            reason: 'Round $round frag $frag: playerB should be in game');
        playerB.takeDamage(
          LocalPlayerSprite.MAX_HEALTH + 100,
          playerA,
          Mod.ZOOKA,
        );
        _pumpBoth(worldA, worldB, 5, 0.05);
      }

      expect(worldA.network().getGameState().hasWinner(), isTrue,
          reason: 'Round $round: worldA should detect winner at 2 frags');
      expect(worldA.network().getGameState().gameStateProto.winnerPlayerId,
          equals('a'));
      expect(worldB.network().getGameState().hasWinner(), isTrue,
          reason: 'Round $round: worldB should receive winner GameState');
      expect(worldB.network().getGameState().gameStateProto.winnerPlayerId,
          equals('a'));

      // 6. Verify win screen stays open until both players press Continue.
      _pumpBoth(worldA, worldB, 5, 0.05);
      expect(worldA.winScreenActive, isTrue);
      expect(worldB.winScreenActive, isTrue);

      final Rectangle<double> btnA =
          winContinueButtonRect(worldA.width().toInt(), worldA.height().toInt());
      worldA.mobileControls.touchDown(
        90,
        (btnA.left + btnA.width * 0.5).round(),
        (btnA.top + btnA.height * 0.5).round(),
      );
      worldA.mobileControls.touchUp(90);

      final Rectangle<double> btnB =
          winContinueButtonRect(worldB.width().toInt(), worldB.height().toInt());
      worldB.mobileControls.touchDown(
        91,
        (btnB.left + btnB.width * 0.5).round(),
        (btnB.top + btnB.height * 0.5).round(),
      );
      worldB.mobileControls.touchUp(91);

      expect(worldA.loader.currentState(), equals(LoaderState.PLAYER_SELECT),
          reason: 'Round $round: worldA should reset to PLAYER_SELECT');
      expect(worldB.loader.currentState(), equals(LoaderState.PLAYER_SELECT),
          reason: 'Round $round: worldB should reset to PLAYER_SELECT');
      expect(worldA.loaderCompleted(), isFalse);
      expect(worldB.loaderCompleted(), isFalse);
      expect(worldA.network().getGameState().hasWinner(), isFalse);
      expect(worldB.network().getGameState().hasWinner(), isFalse);

      // Pump a couple extra frames to verify neither peer re-announces the ended game.
      _pumpBoth(worldA, worldB, 5, 0.05);
      expect(worldA.network().hasJoinableGame(), isFalse);
      expect(worldB.network().hasJoinableGame(), isFalse);
    }
  });
}
