import 'dart:math';

import 'package:dart2d/bindings/annotations.dart';
import 'package:dart2d/net/net.dart';
import 'package:dart2d/sprites/sprites.dart';
import 'package:dart2d/worlds/world_util.dart';
import 'package:dart2d/worlds/worlds.dart';
import 'package:test/test.dart';

import 'lib/test_factories.dart';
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
    expectWarningContaining('!!Loader tick took');
    expectWarningContaining('Not parsing gamestate from');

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
      expect(worldA.loaderCompleted(), isTrue);
    expect(worldB.loaderCompleted(), isTrue);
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

  test('StaggeredContinueWithUnreachablePeer_ClientHostsNewMatchAndOldCommanderRejoinsCleanly',
      () async {
    expectWarningContaining('Duplicate handshake received');
    expectWarningContaining('Got client enter before loading completed');
    expectWarningContaining('Dropping old data');
    expectWarningContaining('Commander data update for missing sprite');
    expectWarningContaining('Received data for missing sprite');
    expectWarningContaining('!!Loader tick took');
    expectWarningContaining('Not parsing gamestate from');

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

    final TestConnectionFactory connFactory =
        getIt<ConnectionFactory>() as TestConnectionFactory;
    connFactory.failConnectionsTo['a'] = <String>['ghostPeer'];
    connFactory.failConnectionsTo['b'] = <String>['ghostPeer'];

    await signalOpen(worldB, <String>['a', 'ghostPeer']);
    // Close the never-opened ghostPeer connection so it is marked unreachable.
    final ConnectionWrapper? ghostOnB = worldB.network().peer.connections['ghostPeer'];
    expect(ghostOnB, isNotNull);
    ghostOnB!.close('Open timeout');
    expect(ghostOnB.wasOpen(), isFalse);
    worldB.network().peer.removeClosedConnection('ghostPeer');

    _pumpBoth(worldA, worldB, 5);

    // Round 1: worldA hosts, worldB joins, worldA wins.
    setPlayerName('HostA');
    worldA.loader.playerWorldSelector.maybeSelectPlayerOrMap();
    _pumpBoth(worldA, worldB, 2);
    worldA.loader.playerWorldSelector.setSelectedMapIndexForTest(0);
    worldA.loader.playerWorldSelector.maybeSelectPlayerOrMap();
    await imageFactoryA.completeAllImages();
    for (int i = 0; i < 40 && !worldA.loaderCompleted(); i++) {
      _pumpBoth(worldA, worldB, 1);
    }
    expect(worldA.loader.currentState(), equals(LoaderState.LOADED_AS_SERVER));

    setPlayerName('ClientB');
    worldB.loader.playerWorldSelector.maybeSelectPlayerOrMap();
    _pumpBoth(worldA, worldB, 4);
    await imageFactoryB.completeAllImages();
    for (int i = 0; i < 40 && !worldB.loaderCompleted(); i++) {
      _pumpBoth(worldA, worldB, 1);
    }
    expect(worldB.loader.currentState(),
        equals(LoaderState.LOADING_AS_CLIENT_COMPLETED));

    expect(worldA.loaderCompleted(), isTrue);
    expect(worldB.loaderCompleted(), isTrue);
    final LocalPlayerSprite playerA = _findPlayerSprite(worldA, 'a');
    final LocalPlayerSprite playerB = _findPlayerSprite(worldA, 'b');
    for (int frag = 1; frag <= 2; frag++) {
      for (int i = 0; i < 150 && !playerB.inGame(); i++) {
        _pumpBoth(worldA, worldB, 1, 0.05);
      }
      playerB.takeDamage(LocalPlayerSprite.MAX_HEALTH + 100, playerA, Mod.ZOOKA);
      _pumpBoth(worldA, worldB, 5, 0.05);
    }
    _pumpBoth(worldA, worldB, 5, 0.05);
    expect(worldA.winScreenActive, isTrue);
    expect(worldB.winScreenActive, isTrue);

    // Only worldB presses Continue first while worldA stays on Game Over!
    final Rectangle<double> btnB =
        winContinueButtonRect(worldB.width().toInt(), worldB.height().toInt());
    worldB.mobileControls.touchDown(
      91,
      (btnB.left + btnB.width * 0.5).round(),
      (btnB.top + btnB.height * 0.5).round(),
    );
    worldB.mobileControls.touchUp(91);

    _pumpBoth(worldA, worldB, 10, 0.05);
    expect(worldA.winScreenActive, isTrue);
    expect(worldB.loader.currentState(), equals(LoaderState.PLAYER_SELECT));
    // worldB must NOT get stuck in "Finding game to join..." due to ghostPeer.
    expect(worldB.network().peer.noMoreConnectionsAvailable(), isTrue);
    expect(worldB.network().findActiveGameConnection(), isTrue);
    expect(worldB.loader.playerWorldSelector.stillFindingGame, isFalse);

    // worldB starts hosting Match 2 while worldA is still on Game Over.
    setPlayerName('ClientB');
    worldB.loader.playerWorldSelector.maybeSelectPlayerOrMap();
    _pumpBoth(worldA, worldB, 2);
    expect(worldB.loader.currentState(), equals(LoaderState.WORLD_SELECT));
    worldB.loader.playerWorldSelector.setSelectedMapIndexForTest(1);
    worldB.loader.playerWorldSelector.maybeSelectPlayerOrMap();
    await imageFactoryB.completeAllImages();
    for (int i = 0; i < 40 && !worldB.loaderCompleted(); i++) {
      _pumpBoth(worldA, worldB, 1);
    }
    expect(worldB.loader.currentState(), equals(LoaderState.LOADED_AS_SERVER));

    // Eventually worldA presses Continue and joins worldB's Match 2 cleanly.
    final Rectangle<double> btnA =
        winContinueButtonRect(worldA.width().toInt(), worldA.height().toInt());
    worldA.mobileControls.touchDown(
      90,
      (btnA.left + btnA.width * 0.5).round(),
      (btnA.top + btnA.height * 0.5).round(),
    );
    worldA.mobileControls.touchUp(90);

    _pumpBoth(worldA, worldB, 6, 0.05);
    expect(worldA.loader.currentState(), equals(LoaderState.PLAYER_SELECT));
    expect(worldA.network().hasJoinableGame(), isTrue);

    setPlayerName('HostA');
    worldA.loader.playerWorldSelector.maybeSelectPlayerOrMap();
    _pumpBoth(worldA, worldB, 4);
    await imageFactoryA.completeAllImages();
    for (int i = 0; i < 40 && !worldA.loaderCompleted(); i++) {
      _pumpBoth(worldA, worldB, 1);
    }
    expect(worldA.loader.currentState(),
        equals(LoaderState.LOADING_AS_CLIENT_COMPLETED));
    expect(worldB.network().getGameState().isInGame('a'), isTrue);
    expect(worldB.network().getGameState().isInGame('b'), isTrue);
  });

  test('EndedGameFromHigherIdPeerDoesNotPoisonLowerIdPeerStartingNewMatch',
      () async {
    expectWarningContaining('Duplicate handshake received');
    expectWarningContaining('Got client enter before loading completed');
    expectWarningContaining('Dropping old data');
    expectWarningContaining('Commander data update for missing sprite');
    expectWarningContaining('Received data for missing sprite');
    expectWarningContaining('!!Loader tick took');
    expectWarningContaining('Not parsing gamestate from');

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

    // Round 1: worldB (higher natural ID 'b') hosts, worldA ('a') joins, worldB wins.
    setPlayerName('HostB');
    worldB.loader.playerWorldSelector.maybeSelectPlayerOrMap();
    _pumpBoth(worldA, worldB, 2);
    worldB.loader.playerWorldSelector.setSelectedMapIndexForTest(0);
    worldB.loader.playerWorldSelector.maybeSelectPlayerOrMap();
    await imageFactoryB.completeAllImages();
    for (int i = 0; i < 40 && !worldB.loaderCompleted(); i++) {
      _pumpBoth(worldA, worldB, 1);
    }
    expect(worldB.loader.currentState(), equals(LoaderState.LOADED_AS_SERVER));

    setPlayerName('ClientA');
    worldA.loader.playerWorldSelector.maybeSelectPlayerOrMap();
    _pumpBoth(worldA, worldB, 4);
    await imageFactoryA.completeAllImages();
    for (int i = 0; i < 40 && !worldA.loaderCompleted(); i++) {
      _pumpBoth(worldA, worldB, 1);
    }
    expect(worldA.loader.currentState(),
        equals(LoaderState.LOADING_AS_CLIENT_COMPLETED));

    final LocalPlayerSprite playerB = _findPlayerSprite(worldB, 'b');
    final LocalPlayerSprite playerA = _findPlayerSprite(worldB, 'a');
    for (int frag = 1; frag <= 2; frag++) {
      for (int i = 0; i < 150 && !playerA.inGame(); i++) {
        _pumpBoth(worldA, worldB, 1, 0.05);
      }
      playerA.takeDamage(LocalPlayerSprite.MAX_HEALTH + 100, playerB, Mod.ZOOKA);
      _pumpBoth(worldA, worldB, 5, 0.05);
    }
    _pumpBoth(worldA, worldB, 5, 0.05);
    expect(worldA.winScreenActive, isTrue);
    expect(worldB.winScreenActive, isTrue);

    // Lower-ID worldA presses Continue and starts hosting Match 2 while
    // higher-ID worldB stays on the previous match's win screen.
    final Rectangle<double> btnA =
        winContinueButtonRect(worldA.width().toInt(), worldA.height().toInt());
    worldA.mobileControls.touchDown(
      90,
      (btnA.left + btnA.width * 0.5).round(),
      (btnA.top + btnA.height * 0.5).round(),
    );
    worldA.mobileControls.touchUp(90);

    _pumpBoth(worldA, worldB, 6, 0.05);
    expect(worldA.loader.currentState(), equals(LoaderState.PLAYER_SELECT));

    setPlayerName('HostA');
    worldA.loader.playerWorldSelector.maybeSelectPlayerOrMap();
    _pumpBoth(worldA, worldB, 2);
    expect(worldA.loader.currentState(), equals(LoaderState.WORLD_SELECT));
    worldA.loader.playerWorldSelector.setSelectedMapIndexForTest(1);
    worldA.loader.playerWorldSelector.maybeSelectPlayerOrMap();
    await imageFactoryA.completeAllImages();
    for (int i = 0; i < 40 && !worldA.loaderCompleted(); i++) {
      _pumpBoth(worldA, worldB, 1);
    }
    // Pump extra frames so worldB's ended-match GameState arrives during tie-break window.
    _pumpBoth(worldA, worldB, 10, 0.05);
    expect(worldA.loader.currentState(), equals(LoaderState.LOADED_AS_SERVER));
    expect(worldA.winScreenActive, isFalse);
    expect(worldA.network().getGameState().hasWinner(), isFalse);

    // Eventually worldB presses Continue and joins worldA's Match 2 cleanly.
    final Rectangle<double> btnB =
        winContinueButtonRect(worldB.width().toInt(), worldB.height().toInt());
    worldB.mobileControls.touchDown(
      91,
      (btnB.left + btnB.width * 0.5).round(),
      (btnB.top + btnB.height * 0.5).round(),
    );
    worldB.mobileControls.touchUp(91);

    _pumpBoth(worldA, worldB, 6, 0.05);
    expect(worldB.loader.currentState(), equals(LoaderState.PLAYER_SELECT));
    expect(worldB.network().hasJoinableGame(), isTrue);

    setPlayerName('ClientB');
    worldB.loader.playerWorldSelector.maybeSelectPlayerOrMap();
    _pumpBoth(worldA, worldB, 4);
    await imageFactoryB.completeAllImages();
    for (int i = 0; i < 40 && !worldB.loaderCompleted(); i++) {
      _pumpBoth(worldA, worldB, 1);
    }
    expect(worldB.loader.currentState(),
        equals(LoaderState.LOADING_AS_CLIENT_COMPLETED));
    expect(worldA.network().getGameState().isInGame('a'), isTrue);
    expect(worldA.network().getGameState().isInGame('b'), isTrue);
  });

  test('FullMultiplayerMatchFlow_WinScreenRematch_RestartsSameLevelForBothPeers',
      () async {
    expectWarningContaining('Duplicate handshake received');
    expectWarningContaining('Got client enter before loading completed');
    expectWarningContaining('Dropping old data');
    expectWarningContaining('Commander data update for missing sprite');
    expectWarningContaining('Received data for missing sprite');
    expectWarningContaining('!!Loader tick took');
    expectWarningContaining('Not parsing gamestate from');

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

    setPlayerName('Anna2');
    worldA.loader.playerWorldSelector.maybeSelectPlayerOrMap();
    _pumpBoth(worldA, worldB, 2);
    worldA.loader.playerWorldSelector.setSelectedMapIndexForTest(1);
    worldA.loader.playerWorldSelector.maybeSelectPlayerOrMap();
    await imageFactoryA.completeAllImages();
    for (int i = 0; i < 40 && !worldA.loaderCompleted(); i++) {
      _pumpBoth(worldA, worldB, 1);
    }

    // Use identical player name to verify connectionId-based rematch voting.
    setPlayerName('Anna2');
    worldB.loader.playerWorldSelector.maybeSelectPlayerOrMap();
    _pumpBoth(worldA, worldB, 4);
    await imageFactoryB.completeAllImages();
    for (int i = 0; i < 40 && !worldB.loaderCompleted(); i++) {
      _pumpBoth(worldA, worldB, 1);
    }
    final String originalMapName =
        worldA.network().getGameState().gameStateProto.mapName;

    expect(worldA.loaderCompleted(), isTrue);
    expect(worldB.loaderCompleted(), isTrue);
    final LocalPlayerSprite playerA = _findPlayerSprite(worldA, 'a');
    final LocalPlayerSprite playerB = _findPlayerSprite(worldA, 'b');
    for (int frag = 1; frag <= 2; frag++) {
      for (int i = 0; i < 150 && !playerB.inGame(); i++) {
        _pumpBoth(worldA, worldB, 1, 0.05);
      }
      playerB.takeDamage(LocalPlayerSprite.MAX_HEALTH + 100, playerA, Mod.ZOOKA);
      _pumpBoth(worldA, worldB, 5, 0.05);
    }
    expect(worldA.winScreenActive, isTrue);
    expect(worldB.winScreenActive, isTrue);

    // Client B taps REMATCH first -> commander A sees 1/2, no restart yet.
    final Rectangle<double> rematchB =
        winRematchButtonRect(worldB.width().toInt(), worldB.height().toInt());
    worldB.mobileControls.touchDown(
      95,
      (rematchB.left + rematchB.width * 0.5).round(),
      (rematchB.top + rematchB.height * 0.5).round(),
    );
    worldB.mobileControls.touchUp(95);
    _pumpBoth(worldA, worldB, 6, 0.05);

    expect(worldA.rematchVoterIds, contains('b'));
    expect(worldA.winScreenActive, isTrue);
    expect(worldB.winScreenActive, isTrue);

    // Commander A taps REMATCH -> both peers restart the same level cleanly.
    final Rectangle<double> rematchA =
        winRematchButtonRect(worldA.width().toInt(), worldA.height().toInt());
    worldA.mobileControls.touchDown(
      96,
      (rematchA.left + rematchA.width * 0.5).round(),
      (rematchA.top + rematchA.height * 0.5).round(),
    );
    worldA.mobileControls.touchUp(96);
    _pumpBoth(worldA, worldB, 8, 0.05);

    expect(worldA.winScreenActive, isFalse);
    expect(worldB.winScreenActive, isFalse);
    expect(worldA.network().getGameState().hasWinner(), isFalse);
    expect(worldB.network().getGameState().hasWinner(), isFalse);
    expect(worldA.network().getGameState().gameStateProto.mapName,
        equals(originalMapName));
    expect(worldB.network().getGameState().gameStateProto.mapName,
        equals(originalMapName));
    expect(playerA.info.score, equals(0));
    expect(playerB.info.deaths, equals(0));
    expect(playerB.inGame(), isTrue);
  });

  test(
      'FullMultiplayerMatchFlow_CommanderLeavesWinScreen_RemainingTwoClientsRematch',
      () async {
    expectWarningContaining('Duplicate handshake received');
    expectWarningContaining('Got client enter before loading completed');
    expectWarningContaining('Dropping old data');
    expectWarningContaining('Commander data update for missing sprite');
    expectWarningContaining('Received data for missing sprite');
    expectWarningContaining('!!Loader tick took');
    expectWarningContaining('Not parsing gamestate from');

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

    final WormWorld worldC = await createTestWorld(
      'c',
      signalPeerOpen: false,
      setPlayer: false,
      setPlayerImage: false,
      selectMap: false,
      completeLoader: false,
      loadImages: true,
      initByteWorld: false,
    );
    final FakeImageFactory imageFactoryC =
        getIt<ImageFactory>() as FakeImageFactory;

    await signalOpen(worldB, <String>['a']);
    await signalOpen(worldC, <String>['a', 'b']);
    for (int i = 0; i < 6; i++) {
      worldA.frameDraw(0.05);
      worldB.frameDraw(0.05);
      worldC.frameDraw(0.05);
    }

    setPlayerName('HostA');
    worldA.loader.playerWorldSelector.maybeSelectPlayerOrMap();
    for (int i = 0; i < 2; i++) {
      worldA.frameDraw(0.05);
      worldB.frameDraw(0.05);
      worldC.frameDraw(0.05);
    }
    worldA.loader.playerWorldSelector.setSelectedMapIndexForTest(1);
    worldA.loader.playerWorldSelector.maybeSelectPlayerOrMap();
    await imageFactoryA.completeAllImages();
    for (int i = 0; i < 40 && !worldA.loaderCompleted(); i++) {
      worldA.frameDraw(0.05);
      worldB.frameDraw(0.05);
      worldC.frameDraw(0.05);
    }

    setPlayerName('ClientB');
    worldB.loader.playerWorldSelector.maybeSelectPlayerOrMap();
    for (int i = 0; i < 10; i++) {
      worldA.frameDraw(0.05);
      worldB.frameDraw(0.05);
      worldC.frameDraw(0.05);
    }
    await imageFactoryB.completeAllImages();
    for (int i = 0; i < 200 && !worldB.loaderCompleted(); i++) {
      if (i % 10 == 0) {
        await imageFactoryB.completeAllImages();
      }
      worldA.frameDraw(0.05);
      worldB.frameDraw(0.05);
      worldC.frameDraw(0.05);
    }

    setPlayerName('ClientC');
    worldC.loader.playerWorldSelector.maybeSelectPlayerOrMap();
    for (int i = 0; i < 10; i++) {
      worldA.frameDraw(0.05);
      worldB.frameDraw(0.05);
      worldC.frameDraw(0.05);
    }
    await imageFactoryC.completeAllImages();
    for (int i = 0; i < 200 && !worldC.loaderCompleted(); i++) {
      if (i % 10 == 0) {
        await imageFactoryC.completeAllImages();
      }
      worldA.frameDraw(0.05);
      worldB.frameDraw(0.05);
      worldC.frameDraw(0.05);
    }

    expect(worldA.loaderCompleted(), isTrue);
    expect(worldB.loaderCompleted(), isTrue);
    expect(worldC.loaderCompleted(), isTrue);
    final LocalPlayerSprite playerA = _findPlayerSprite(worldA, 'a');
    final LocalPlayerSprite playerB = _findPlayerSprite(worldA, 'b');
    for (int frag = 1; frag <= 2; frag++) {
      for (int i = 0; i < 150 && !playerB.inGame(); i++) {
        worldA.frameDraw(0.05);
        worldB.frameDraw(0.05);
        worldC.frameDraw(0.05);
      }
      playerB.takeDamage(LocalPlayerSprite.MAX_HEALTH + 100, playerA, Mod.ZOOKA);
      for (int i = 0; i < 15; i++) {
        worldA.frameDraw(0.05);
        worldB.frameDraw(0.05);
        worldC.frameDraw(0.05);
      }
    }
    for (int i = 0;
        i < 60 &&
            (!worldA.winScreenActive ||
                !worldB.winScreenActive ||
                !worldC.winScreenActive);
        i++) {
      worldA.frameDraw(0.05);
      worldB.frameDraw(0.05);
      worldC.frameDraw(0.05);
    }
    expect(worldA.network().getGameState().hasWinner(), isTrue);
    expect(worldB.network().getGameState().hasWinner(), isTrue);
    expect(worldC.network().getGameState().hasWinner(), isTrue);
    expect(worldA.winScreenActive, isTrue);
    expect(worldB.winScreenActive, isTrue);
    expect(worldC.winScreenActive, isTrue);

    // Both clients B and C vote for Rematch while commander A has not voted.
    worldB.requestRematchFromWinScreen();
    worldC.requestRematchFromWinScreen();
    for (int i = 0; i < 6; i++) {
      worldA.frameDraw(0.05);
      worldB.frameDraw(0.05);
      worldC.frameDraw(0.05);
    }
    expect(worldB.winScreenActive, isTrue);
    expect(worldC.winScreenActive, isTrue);

    // Commander A leaves via Continue -> B/C elect a new commander and rematch starts!
    worldA.continueFromWinScreen();
    for (int i = 0; i < 10; i++) {
      worldA.frameDraw(0.05);
      worldB.frameDraw(0.05);
      worldC.frameDraw(0.05);
    }

    expect(worldA.loader.currentState(), equals(LoaderState.PLAYER_SELECT));
    expect(worldB.network().isCommander() || worldC.network().isCommander(),
        isTrue);
    expect(worldB.winScreenActive, isFalse);
    expect(worldC.winScreenActive, isFalse);
    expect(worldB.network().getGameState().hasWinner(), isFalse);
    expect(worldC.network().getGameState().hasWinner(), isFalse);
  });
}
