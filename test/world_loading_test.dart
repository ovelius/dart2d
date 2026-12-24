library dart2d;

import 'package:clock/clock.dart';
import 'package:dart2d/bindings/annotations.dart';
import 'package:dart2d/net/state_updates.pb.dart';
import 'package:dart2d/phys/vec2.dart';
import 'package:dart2d/sprites/sprites.dart';
import 'package:dart2d/util/util.dart';
import 'package:dart2d/worlds/worlds.dart';
import 'package:test/test.dart';
import 'lib/test_injector.dart';
import 'lib/test_lib.dart';
import 'package:logging/logging.dart' show Logger, Level;
import 'package:dart2d/net/net.dart';


void main() {
  setUpAll(() {
    configureDependencies();
  });
  setUp(() {
    ConnectionWrapper.THROW_SEND_ERRORS_FOR_TEST = true;
    logOutputForTest();
    clearEnvironment();
    logConnectionData = false;
    Logger.root.level = Level.INFO;
  });

  void frameDraws(WormWorld w,[int count = 10]) {
    for (int i = 0; i < count; i++) {
      w.frameDraw(KEY_FRAME_DEFAULT / 5);
    }
  }

  test('Test world staged loading', () async {
    WormWorld w = await createTestWorld("w", signalPeerOpen: false,
          setPlayer:false, setPlayerImage: false, selectMap: false, completeLoader:false, loadImages:
        false, initByteWorld: false);

    // Step through each phase of world loading.
    frameDraws(w);
    Loader loader = getIt<Loader>();

    // Predefined random player name is set automatically by LobbyNavigator.
    expect(loader.currentState(), LoaderState.WEB_RTC_INIT);
    setPlayerName("fake");
    frameDraws(w);
    await signalOpen(w);
    frameDraws(w);

    // Load images.
    FakeImageFactory imageFactory = getIt<ImageFactory>() as FakeImageFactory;
    expect(loader.currentState(), LoaderState.LOADING_SERVER);
    await imageFactory.completeAllImages();
    frameDraws(w);

    // Set player.
    expect(loader.currentState(), LoaderState.PLAYER_SELECT);
    KeyState localKeyState = w.localKeyState;
    // Key down selects it.
    localKeyState.onKeyDown(KeyCodeDart.ENTER);
    frameDraws(w);

    // Select playable sprite.
    expect(loader.currentState(), LoaderState.WORLD_SELECT);
    localKeyState.onKeyDown(KeyCodeDart.ENTER);
    frameDraws(w);

    // Key must go up before we can select again...
    localKeyState.onKeyUp(KeyCodeDart.ENTER);
    localKeyState.onKeyDown(KeyCodeDart.ENTER);
    frameDraws(w);
    expect(loader.currentState(), LoaderState.WORLD_LOADING);
    await imageFactory.completeAllImages();
    frameDraws(w);

    while(loader.currentState() == LoaderState.COMPUTING_BYTE_WORLD) {
      w.frameDraw(0.1);
    }
    // Completed.
    expect(loader.currentState(), LoaderState.LOADED_AS_SERVER);
  });

  test('Test worlds loads together', () async {
    expectWarningContaining("Duplicate handshake received");
    expectWarningContaining("!!Loader tick took");
    expectWarningContaining("Got client enter before loading completed");
    expectWarningContaining("Commander data update for missing");
    expectWarningContaining("Dropping old data");

    WormWorld w = await createTestWorld("w", signalPeerOpen: true,
        setPlayer:true, setPlayerImage: true, selectMap: false, completeLoader:false, loadImages:
        true, initByteWorld: false);
    FakeImageFactory imageFactory1 = getIt<ImageFactory>() as FakeImageFactory;

    // Step through each phase of world loading.
    frameDraws(w);
    Loader loader = getIt<Loader>();

    // Set the name.
    expect(loader.currentState(), LoaderState.WORLD_SELECT);


    WormWorld w2 = await createTestWorld("w2", signalPeerOpen: false,
        setPlayer:true, setPlayerImage: true, selectMap: false, completeLoader:false, loadImages:
        true, initByteWorld: false);
    Loader loader2 = getIt<Loader>();
    FakeImageFactory imageFactory2 = getIt<ImageFactory>() as FakeImageFactory;

    await signalOpen(w2, ["w"]);
    frameDraws(w2);

    expect(loader2.currentState(), LoaderState.WORLD_SELECT);

    loader.lobbyNavigator.setSelectedMapIndexForTest(0);
    loader2.lobbyNavigator.setSelectedMapIndexForTest(0);
    frameDraws(w, 2);
    frameDraws(w2, 2);
    w.localKeyState.onKeyDown(KeyCodeDart.ENTER);
    frameDraws(w, 2);
    frameDraws(w2, 2);
    expect(loader.currentState(), LoaderState.WORLD_LOADING);
    expect(loader2.currentState(), LoaderState.WORLD_LOADING);

    // GameState recognized.
    expect(w2.network().getServerConnection(), isNotNull);

    // Complete all images.
    await imageFactory1.completeAllImages();
    await imageFactory2.completeAllImages();

    frameDraws(w);
    expect(loader.currentState(), LoaderState.LOADED_AS_SERVER);

    // A bit more back and forth.
    for (int i = 0; i < 10; i++) {
      w.frameDraw(KEY_FRAME_DEFAULT / 5);
      w2.frameDraw(KEY_FRAME_DEFAULT / 5);
    }

    expect(loader2.currentState(), LoaderState.LOADING_AS_CLIENT_COMPLETED);
  });


  test('Buffers byteworld data while loading', () async {
    expectWarningContaining("Dropping old data");
    expectWarningContaining("Duplicate handshake received");
    expectWarningContaining("!!Loader tick took");
    WormWorld w = await createTestWorld("w");
    w.startAsServer("w");
    // Step through each phase of world loading.
    frameDraws(w);

    WormWorld w2 = await createTestWorld("w2", signalPeerOpen: false,
        setPlayer:true, setPlayerImage: true, selectMap: false, completeLoader:false, loadImages:
        true, initByteWorld: false);
    Loader loader2 = getIt<Loader>();

    await signalOpen(w2, ["w"]);
    frameDraws(w2, 4);

    expect(loader2.currentState(), LoaderState.LOADING_GAMESTATE);

    // Thing happen while loading.
    w.explosionAt(location: Vec2(1, 1), damage: 0, radius: 2);
    w.fillRectAt(Vec2(2,2), Vec2(1,2), "#00FF00");

    // It got buffered in arrival order in the loader.
    expect(w2.loader.bufferedByteWorldOps, hasLength(2));
    expect(w2.loader.bufferedByteWorldOps[0], isA<ByteWorldDestruction>());
    expect(w2.loader.bufferedByteWorldOps[1], isA<ByteWorldDraw>());
  });

  test('FiveLobbyPlayers_MaxThree_FirstThreeStartGame_RemainingTwoStayInLobbyAndStartOwnGame', () async {
    expectWarningContaining("Duplicate handshake received");
    expectWarningContaining("!!Loader tick took");
    expectWarningContaining("Got client enter before loading completed");
    expectWarningContaining("Dropping old data");
    expectWarningContaining("Received offer from peer that has connection");
    expectWarningContaining("Commander data update for missing sprite");
    expectWarningContaining("Not parsing gamestate from");
    expectWarningContaining("Recieved player sprite not in Gamestate");
    expectWarningContaining("No bound network listener");
    expectWarningContaining("Commander data update for missing sprite");
    expectWarningContaining("didn't find any commanders");
    expectWarningContaining("!!Loader tick took");

    GameState.maxPlayers = 3;
    addTearDown(() => GameState.maxPlayers = GameState.DEFAULT_MAX_PLAYERS);

    // 5 peers ('a'..'e') all connected in the WORLD_SELECT lobby.
    WormWorld worldA = await createTestWorld("a",
        signalPeerOpen: true,
        setPlayer: true,
        setPlayerImage: true,
        selectMap: false,
        completeLoader: false,
        loadImages: true,
        initByteWorld: false);
    FakeImageFactory imageFactoryA = getIt<ImageFactory>() as FakeImageFactory;
    LobbyNavigator selectorA = worldA.loader.lobbyNavigator;

    WormWorld worldB = await createTestWorld("b",
        signalPeerOpen: false,
        setPlayer: true,
        setPlayerImage: true,
        selectMap: false,
        completeLoader: false,
        loadImages: true,
        initByteWorld: false);
    FakeImageFactory imageFactoryB = getIt<ImageFactory>() as FakeImageFactory;

    WormWorld worldC = await createTestWorld("c",
        signalPeerOpen: false,
        setPlayer: true,
        setPlayerImage: true,
        selectMap: false,
        completeLoader: false,
        loadImages: true,
        initByteWorld: false);
    FakeImageFactory imageFactoryC = getIt<ImageFactory>() as FakeImageFactory;

    WormWorld worldD = await createTestWorld("d",
        signalPeerOpen: false,
        setPlayer: true,
        setPlayerImage: true,
        selectMap: false,
        completeLoader: false,
        loadImages: true,
        initByteWorld: false);
    FakeImageFactory imageFactoryD = getIt<ImageFactory>() as FakeImageFactory;
    LobbyNavigator selectorD = worldD.loader.lobbyNavigator;

    WormWorld worldE = await createTestWorld("e",
        signalPeerOpen: false,
        setPlayer: true,
        setPlayerImage: true,
        selectMap: false,
        completeLoader: false,
        loadImages: true,
        initByteWorld: false);
    FakeImageFactory imageFactoryE = getIt<ImageFactory>() as FakeImageFactory;

    await signalOpen(worldB, ["a"]);
    await signalOpen(worldC, ["a", "b"]);
    await signalOpen(worldD, ["a", "b", "c"]);
    await signalOpen(worldE, ["a", "b", "c", "d"]);

    final List<WormWorld> allWorlds = [worldA, worldB, worldC, worldD, worldE];
    for (int i = 0; i < 4; i++) {
      for (final WormWorld w in allWorlds) {
        w.frameDraw(0.05);
      }
    }
    for (final WormWorld w in allWorlds) {
      expect(w.loader.currentState(), equals(LoaderState.WORLD_SELECT));
    }

    // Hold 'd' and 'e' slightly behind so 'b' and 'c' fill the 3-player game first.
    for (final String delayedId in ['d', 'e']) {
      for (final TestConnection conn in testConnections[delayedId] ?? const <TestConnection>[]) {
        conn.buffer = true;
      }
    }

    // 'a', 'b', and 'c' agree on map 0 (3/5 majority) so 'a' can start.
    selectorA.setSelectedMapIndexForTest(0);
    worldB.loader.lobbyNavigator.setSelectedMapIndexForTest(0);
    worldC.loader.lobbyNavigator.setSelectedMapIndexForTest(0);
    for (int i = 0; i < 16; i++) {
      worldA.frameDraw(0.05);
      worldB.frameDraw(0.05);
      worldC.frameDraw(0.05);
    }
    selectorA.maybeSelectPlayerOrMap();
    await imageFactoryA.completeAllImages();
    for (int i = 0; i < 8; i++) {
      worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
      worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
      worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
    }
    await imageFactoryB.completeAllImages();
    await imageFactoryC.completeAllImages();
    for (int i = 0; i < 20; i++) {
      worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
      worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
      worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
    }
    expect(worldA.loaderCompleted(), isTrue);
    expect(worldB.loaderCompleted(), isTrue);
    expect(worldC.loaderCompleted(), isTrue);
    expect(worldA.network().getGameState().playerInfoList(), hasLength(3));

    // Unbuffer 'd' and 'e': they attempt to join 'a', get REJECT_FULL, and stay in WORLD_SELECT!
    for (final String delayedId in ['d', 'e']) {
      for (final TestConnection conn in testConnections[delayedId] ?? const <TestConnection>[]) {
        conn.buffer = false;
      }
    }
    for (int i = 0; i < 15; i++) {
      for (final WormWorld w in allWorlds) {
        w.frameDraw(KEY_FRAME_DEFAULT / 5);
      }
    }

    expect(worldD.loader.currentState(), equals(LoaderState.WORLD_SELECT));
    expect(worldE.loader.currentState(), equals(LoaderState.WORLD_SELECT));
    expect(worldD.network().getGameState().hasCommander(), isFalse);
    expect(worldE.network().getGameState().hasCommander(), isFalse);

    // Now 'd' and 'e' agree on map 5 (2/2) and start their own 2-player game together!
    selectorD.setSelectedMapIndexForTest(5);
    worldE.loader.lobbyNavigator.setSelectedMapIndexForTest(5);
    for (int i = 0; i < 4; i++) {
      worldD.frameDraw(KEY_FRAME_DEFAULT / 5);
      worldE.frameDraw(KEY_FRAME_DEFAULT / 5);
    }
    selectorD.maybeSelectPlayerOrMap();
    await imageFactoryD.completeAllImages();
    for (int i = 0; i < 10; i++) {
      for (final WormWorld w in allWorlds) {
        w.frameDraw(KEY_FRAME_DEFAULT / 5);
      }
    }
    await imageFactoryE.completeAllImages();
    for (int i = 0; i < 25; i++) {
      for (final WormWorld w in allWorlds) {
        w.frameDraw(KEY_FRAME_DEFAULT / 5);
      }
    }

    // Group 1 ('a', 'b', 'c') and Group 2 ('d', 'e') are each playing their own separate game!
    expect(worldA.network().getGameState().playerInfoList(), hasLength(3));
    expect(worldA.network().getGameState().gameStateProto.actingCommanderId, equals('a'));

    expect(worldD.loaderCompleted(), isTrue);
    expect(worldE.loaderCompleted(), isTrue);
    expect(worldD.isCommander, isTrue);
    expect(worldD.network().getGameState().playerInfoList(), hasLength(2));
    expect(worldE.network().getGameState().playerInfoList(), hasLength(2));
    expect(worldD.network().getGameState().gameStateProto.actingCommanderId, equals('d'));
    expect(worldE.network().getGameState().gameStateProto.actingCommanderId, equals('d'));
  });

  test('E2E_FourthPlayerCompletesFullLoaderJoinWithoutFullGameDisconnect', () async {
    expectWarningContaining("Duplicate handshake received");
    expectWarningContaining("!!Loader tick took");
    expectWarningContaining("Dropping old data");
    expectWarningContaining("Received offer from peer that has connection");
    expectWarningContaining("Commander data update for missing sprite");
    expectWarningContaining("Not parsing gamestate from");
    expectWarningContaining("Recieved player sprite not in Gamestate");
    // NOTE: We intentionally do NOT expect "Commander data update for missing"
    // so this test also verifies that warning is silenced while loading!

    WormWorld worldA = await createTestWorld("a");
    worldA.startAsServer("nameA");
    WormWorld worldB = await createTestWorld("b");
    WormWorld worldC = await createTestWorld("c");

    worldB.connectTo("a", "nameB");
    worldC.connectTo("a", "nameC");

    for (int i = 0; i < 8; i++) {
      worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
      worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
      worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
    }

    // 4th player goes through the real staged Loader (including autoConnectToPeers
    // to a, b, and c and multi-frame map/bedrock loading after joining 4/4 GameState).
    WormWorld worldD = await createTestWorld("d",
        signalPeerOpen: false,
        setPlayer: true,
        setPlayerImage: true,
        selectMap: false,
        completeLoader: false,
        loadImages: true,
        initByteWorld: false);
    Loader loaderD = worldD.loader;
    FakeImageFactory imageFactoryD = getIt<ImageFactory>() as FakeImageFactory;

    await signalOpen(worldD, ["a", "b", "c"]);

    // Step through CONNECTING_TO_GAME -> LOADING_GAMESTATE (world image chunks).
    for (int i = 0; i < 15; i++) {
      worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
      worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
      worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
      worldD.frameDraw(KEY_FRAME_DEFAULT / 5);
    }
    expect(loaderD.currentState(), equals(LoaderState.LOADING_GAMESTATE));
    // Must stay connected to commander even though GameState is now 4/4!
    expect(worldD.network().getServerConnection(), isNotNull);
    expect(worldD.network().getServerConnection()!.isClosedConnection(), isFalse);

    // Complete downloaded world image and step through bedrock + entering game.
    await imageFactoryD.completeAllImages();
    for (int i = 0; i < 30; i++) {
      worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
      worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
      worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
      worldD.frameDraw(KEY_FRAME_DEFAULT / 5);
    }

    // 4th player must NOT have closed its commander connection as "Full game connection!".
    expect(loaderD.currentState(), equals(LoaderState.LOADING_AS_CLIENT_COMPLETED));
    expect(worldD.network().getServerConnection(), isNotNull);
    expect(worldD.network().getServerConnection()!.isClosedConnection(), isFalse);
    expect(worldA.network().gameState.playerInfoList(), hasLength(4));
    expect(worldD.network().gameState.playerInfoList(), hasLength(4));

    // Early auto-connections from d to b and c must be promoted to valid game connections.
    expect(worldD.network().peer.connections['b']?.isValidGameConnection(), isTrue);
    expect(worldD.network().peer.connections['c']?.isValidGameConnection(), isTrue);

    // Every world (commander and all 3 non-commanders) must have all 4 player sprites.
    for (WormWorld w in [worldA, worldB, worldC, worldD]) {
      expect(w.spriteIndex[playerId(0)], isA<LocalPlayerSprite>(),
          reason: "World ${w.network().peer.id} missing player 0 sprite");
      expect(w.spriteIndex[playerId(1)], isA<LocalPlayerSprite>(),
          reason: "World ${w.network().peer.id} missing player 1 sprite");
      expect(w.spriteIndex[playerId(2)], isA<LocalPlayerSprite>(),
          reason: "World ${w.network().peer.id} missing player 2 sprite");
      expect(w.spriteIndex[playerId(3)], isA<LocalPlayerSprite>(),
          reason: "World ${w.network().peer.id} missing player 3 sprite");
    }
  });

  test('Map selection tie-breaker within 1s: lowest natural ID wins and rolls back loser + updates bystander', () async {
    expectWarningContaining("Duplicate handshake received");
    expectWarningContaining("!!Loader tick took");
    expectWarningContaining("Got client enter before loading completed");
    expectWarningContaining("Dropping old data");
    expectWarningContaining("Received offer from peer that has connection");
    expectWarningContaining("Commander data update for missing sprite");
    expectWarningContaining("Not parsing gamestate from");
    expectWarningContaining("Recieved player sprite not in Gamestate");

    DateTime now = DateTime.fromMillisecondsSinceEpoch(1700000000000);
    await withClock(Clock(() => now), () async {
      // Create 3 lobby peers ('a' < 'b' < 'c') in WORLD_SELECT.
      WormWorld worldA = await createTestWorld("a",
          signalPeerOpen: true,
          setPlayer: true,
          setPlayerImage: false,
          selectMap: false,
          completeLoader: false,
          loadImages: true,
          initByteWorld: false);
      FakeImageFactory imageFactoryA = getIt<ImageFactory>() as FakeImageFactory;
      LobbyNavigator selectorA = worldA.loader.lobbyNavigator;

      WormWorld worldB = await createTestWorld("b",
          signalPeerOpen: false,
          setPlayer: true,
          setPlayerImage: false,
          selectMap: false,
          completeLoader: false,
          loadImages: true,
          initByteWorld: false);
      FakeImageFactory imageFactoryB = getIt<ImageFactory>() as FakeImageFactory;

      WormWorld worldC = await createTestWorld("c",
          signalPeerOpen: false,
          setPlayer: true,
          setPlayerImage: true,
          selectMap: false,
          completeLoader: false,
          loadImages: true,
          initByteWorld: false);
      FakeImageFactory imageFactoryC = getIt<ImageFactory>() as FakeImageFactory;
      LobbyNavigator selectorC = worldC.loader.lobbyNavigator;

      await signalOpen(worldB, ["a"]);
      await signalOpen(worldC, ["a", "b"]);

      // Let all peers finish initial ping/pong while 'a' & 'b' are still in
      // PLAYER_SELECT and 'c' reaches WORLD_SELECT (1/1 vote).
      for (int i = 0; i < 8; i++) {
        now = now.add(const Duration(milliseconds: 50));
        worldA.frameDraw(0.05);
        worldB.frameDraw(0.05);
        worldC.frameDraw(0.05);
      }
      expect(worldA.loader.currentState(), equals(LoaderState.PLAYER_SELECT));
      expect(worldB.loader.currentState(), equals(LoaderState.PLAYER_SELECT));
      expect(worldC.loader.currentState(), equals(LoaderState.WORLD_SELECT));

      // Buffer 'c' so 'c' (1/1 on Lunar) and 'a'+'b' (2/2 on Villa) can start
      // simultaneously before their WORLD_SELECT votes cross.
      for (TestConnection conn in testConnections['c'] ?? const <TestConnection>[]) {
        conn.buffer = true;
      }

      // Now 'a' and 'b' enter WORLD_SELECT and pick Villa (0); 'c' picks Lunar (5).
      selectorA.maybeSelectPlayerOrMap();
      worldB.loader.lobbyNavigator.maybeSelectPlayerOrMap();
      now = now.add(const Duration(milliseconds: 50));
      worldA.frameDraw(0.05);
      worldB.frameDraw(0.05);
      expect(worldA.loader.currentState(), equals(LoaderState.WORLD_SELECT));
      expect(worldB.loader.currentState(), equals(LoaderState.WORLD_SELECT));

      selectorA.setSelectedMapIndexForTest(0);
      worldB.loader.lobbyNavigator.setSelectedMapIndexForTest(0);
      selectorC.setSelectedMapIndexForTest(5);
      for (int i = 0; i < 12; i++) {
        now = now.add(const Duration(milliseconds: 50));
        worldA.frameDraw(0.05);
        worldB.frameDraw(0.05);
      }

      // t = 0.0s: 'a' selects Villa! Bystander 'b' receives 'a's Villa selection first.
      selectorA.maybeSelectPlayerOrMap();
      final String mapChosenByA = selectorA.selectedWorldName!;
      expect(parseGeneratedMapName(mapChosenByA)!.theme.id, equals(WorldThemeId.villa));

      await imageFactoryA.completeAllImages();
      await imageFactoryB.completeAllImages();
      // Advance 0.35s (< 1.0s tie-break window!): 'a' even completes startAsServer()!
      for (int i = 0; i < 7; i++) {
        now = now.add(const Duration(milliseconds: 50));
        worldA.frameDraw(0.05);
        worldB.frameDraw(0.05);
        worldC.frameDraw(0.05);
      }
      expect(worldA.loaderCompleted(), isTrue);
      expect(worldA.isCommander, isTrue);

      // t = 0.35s (< 1.0s!): 'c' (higher natural ID: 'c' > 'a') selects Lunar!
      selectorC.maybeSelectPlayerOrMap();
      final String mapChosenByC = selectorC.selectedWorldName!;
      expect(parseGeneratedMapName(mapChosenByC)!.theme.id, equals(WorldThemeId.lunar));
      expect(mapChosenByC, isNot(equals(mapChosenByA)));

      // Flush packets so 'a's and 'c's selections cross on the wire!
      for (TestConnection conn in testConnections['c'] ?? const <TestConnection>[]) {
        conn.buffer = false;
        conn.flushBuffer();
      }

      await imageFactoryA.completeAllImages();
      await imageFactoryB.completeAllImages();
      await imageFactoryC.completeAllImages();

      for (int i = 0; i < 6; i++) {
        now = now.add(const Duration(milliseconds: 80));
        worldC.frameDraw(0.08);
        worldA.frameDraw(0.08);
        worldB.frameDraw(0.08);
        await imageFactoryA.completeAllImages();
        await imageFactoryB.completeAllImages();
        await imageFactoryC.completeAllImages();
      }

      for (int i = 0; i < 20; i++) {
        now = now.add(Duration(milliseconds: (KEY_FRAME_DEFAULT / 5 * 1000).round()));
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      // Lowest natural ID 'a' won the tie-break (matching commanderIdOutranks);
      // 'c' rolled back its Lunar selection and joined 'a's Villa game with 'b'!
      expect(worldA.isCommander, isTrue);
      expect(worldC.isCommander, isFalse);
      expect(worldB.isCommander, isFalse);
      expect(worldA.loaderCompleted(), isTrue);
      expect(worldB.loaderCompleted(), isTrue);
      expect(worldC.loaderCompleted(), isTrue);

      for (WormWorld w in [worldA, worldB, worldC]) {
        expect(w.network().getGameState().gameStateProto.actingCommanderId, equals('a'));
        expect(w.network().getGameState().gameStateProto.mapName, equals(mapChosenByA));
        expect(w.gravity.y, isNot(equals(LUNAR_WORLD_GRAVITY)));
        expect(w.network().getGameState().playerInfoList(), hasLength(3));
      }
    });
  });

  test('Map selection tie-breaker does NOT rollback local map after 1 second window expires', () async {
    WormWorld worldA = await createTestWorld("a",
        signalPeerOpen: true,
        setPlayer: true,
        setPlayerImage: true,
        selectMap: false,
        completeLoader: false,
        loadImages: true,
        initByteWorld: false);
    FakeImageFactory imageFactoryA = getIt<ImageFactory>() as FakeImageFactory;
    LobbyNavigator selectorA = worldA.loader.lobbyNavigator;

    WormWorld worldZ = await createTestWorld("z",
        signalPeerOpen: false,
        setPlayer: true,
        setPlayerImage: true,
        selectMap: false,
        completeLoader: false,
        loadImages: true,
        initByteWorld: false);
    await signalOpen(worldZ, ["a"]);

    // Buffer 'a' -> 'z' so 'z' hasn't received 'a's pick yet.
    for (TestConnection conn in testConnections['z'] ?? const <TestConnection>[]) {
      conn.buffer = true;
    }

    selectorA.maybeSelectPlayerOrMap();
    final String mapChosenByA = selectorA.selectedWorldName!;
    await imageFactoryA.completeAllImages();

    // Advance 1.3 seconds (> 1.0s tie-break window) on worldA!
    for (int i = 0; i < 13; i++) {
      worldA.frameDraw(0.1);
    }
    expect(worldA.isCommander, isTrue);

    // Even if higher-ID 'z' sends commanderMapSelected after > 1.0s, 'a' keeps its map!
    final String lateRemoteMap = encodeGeneratedMapName(WorldThemeId.spooky, 4242);
    worldZ.network().peer.connections['a']!.sendSingleUpdate(
        StateUpdate()..commanderMapSelected = lateRemoteMap);

    expect(selectorA.selectedWorldName, equals(mapChosenByA));
    expect(worldA.network().getGameState().gameStateProto.mapName, equals(mapChosenByA));
    expect(worldA.isCommander, isTrue);
  });

  test('Commander change mid-join: graceful transferCommander during LOADING_GAMESTATE elects in-game peer and completes join', () async {
    expectWarningContaining("Duplicate handshake received");
    expectWarningContaining("!!Loader tick took");
    expectWarningContaining("Dropping old data");
    expectWarningContaining("Received offer from peer that has connection");
    expectWarningContaining("Commander data update for missing sprite");
    expectWarningContaining("Not parsing gamestate from");
    expectWarningContaining("Recieved player sprite not in Gamestate");
    expectWarningContaining("from unpinned peer");
    expectWarningContaining("Not parsing gamestate from");
    expectWarningContaining("Recieved player sprite not in Gamestate");

    // Active game with Commander 'b' and in-game Client 'c'.
    // Joiner has ID 'a' ('a' < 'b' < 'c') to also verify a still-loading peer
    // with the lowest ID is NEVER prematurely elected commander over in-game 'c'!
    WormWorld worldB = await createTestWorld("b");
    worldB.startAsServer("nameB");
    WormWorld worldC = await createTestWorld("c");
    worldC.connectTo("b", "nameC");
    worldC.network().getServerConnection()!.sendClientEnter();

    for (int i = 0; i < 12; i++) {
      worldB.frameDraw(0.1);
      worldC.frameDraw(0.1);
    }
    expect(worldC.network().getGameState().playerInfoByConnectionId('c')!.inGame, isTrue);

    // Joiner 'a' starts staged Loader join.
    WormWorld worldA = await createTestWorld("a",
        signalPeerOpen: false,
        setPlayer: true,
        setPlayerImage: true,
        selectMap: false,
        completeLoader: false,
        loadImages: true,
        initByteWorld: false);
    FakeImageFactory imageFactoryA = getIt<ImageFactory>() as FakeImageFactory;

    await signalOpen(worldA, ["b", "c"]);
    for (int i = 0; i < 10; i++) {
      worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
      worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
      worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
    }
    expect(worldA.loader.currentState(), equals(LoaderState.LOADING_GAMESTATE));
    expect(worldA.loaderCompleted(), isFalse);

    // Commander 'b' transfers command right while 'a' is mid-LOADING_GAMESTATE!
    expect(worldB.network().transferCommander("tab backgrounded"), isTrue);
    // Must elect in-game 'c' (NOT still-loading 'a')!
    expect(worldB.network().pendingCommandTransfer(), equals('c'));
    expect(worldC.isCommander, isTrue);

    for (int i = 0; i < 12; i++) {
      worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
      worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
      worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
    }
    await imageFactoryA.completeAllImages();

    for (int i = 0; i < 25; i++) {
      worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
      worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
      worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
    }

    expect(worldA.loader.currentState(), equals(LoaderState.LOADING_AS_CLIENT_COMPLETED));
    expect(worldA.loaderCompleted(), isTrue);
    for (WormWorld w in [worldA, worldB, worldC]) {
      expect(w.network().getGameState().gameStateProto.actingCommanderId, equals('c'));
      expect(w.network().getGameState().playerInfoList(), hasLength(3));
      expect(w.spriteIndex[playerId(0)], isA<LocalPlayerSprite>());
      expect(w.spriteIndex[playerId(1)], isA<LocalPlayerSprite>());
      expect(w.spriteIndex[playerId(2)], isA<LocalPlayerSprite>());
    }
  });

  test('Commander change mid-join: abrupt commander crash during LOADING_ENTERING_GAME and unsynced handshake', () async {
    ConnectionWrapper.THROW_SEND_ERRORS_FOR_TEST = false;
    expectWarningContaining("Duplicate handshake received");
    expectWarningContaining("!!Loader tick took");
    expectWarningContaining("Dropping old data");
    expectWarningContaining("Received offer from peer that has connection");
    expectWarningContaining("Commander data update for missing sprite");
    expectWarningContaining("Not parsing gamestate from");
    expectWarningContaining("Recieved player sprite not in Gamestate");

    // Case 1: Commander 'a' crashes right when joiner 'd' reaches LOADING_ENTERING_GAME.
    WormWorld worldA = await createTestWorld("a");
    worldA.startAsServer("nameA");
    WormWorld worldB = await createTestWorld("b");
    worldB.connectTo("a", "nameB");
    worldB.network().getServerConnection()!.sendClientEnter();

    for (int i = 0; i < 12; i++) {
      worldA.frameDraw(0.1);
      worldB.frameDraw(0.1);
    }

    WormWorld worldD = await createTestWorld("d",
        signalPeerOpen: false,
        setPlayer: true,
        setPlayerImage: true,
        selectMap: false,
        completeLoader: false,
        loadImages: true,
        initByteWorld: false);
    FakeImageFactory imageFactoryD = getIt<ImageFactory>() as FakeImageFactory;
    await signalOpen(worldD, ["a", "b"]);

    for (int i = 0; i < 12; i++) {
      worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
      worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
      worldD.frameDraw(KEY_FRAME_DEFAULT / 5);
    }
    expect(worldD.loader.currentState(), equals(LoaderState.LOADING_GAMESTATE));

    // Buffer 'a's inbound packets so 'd' finishes computing ByteWorld and enters
    // LOADING_ENTERING_GAME (sending clientEnter to 'a') right as 'a' crashes!
    for (TestConnection conn in testConnections['a'] ?? const <TestConnection>[]) {
      conn.buffer = true;
    }
    await imageFactoryD.completeAllImages();
    for (int i = 0; i < 15; i++) {
      worldD.frameDraw(0.05);
    }
    expect(worldD.loader.currentState(), equals(LoaderState.LOADING_ENTERING_GAME));

    // Abruptly crash Commander 'a'!
    for (TestConnection conn in List.of(testConnections['a']!)) {
      conn.signalClose();
    }

    for (int i = 0; i < 20; i++) {
      worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
      worldD.frameDraw(KEY_FRAME_DEFAULT / 5);
    }

    // 'b' became commander and 'd' re-sent clientEnter to 'b' and completed joining!
    expect(worldB.isCommander, isTrue);
    expect(worldD.loader.currentState(), equals(LoaderState.LOADING_AS_CLIENT_COMPLETED));
    expect(worldD.loaderCompleted(), isTrue);
    expect(worldB.network().getGameState().playerInfoList(), hasLength(2));
    expect(worldD.network().getGameState().playerInfoList(), hasLength(2));
    expect(worldB.network().getGameState().playerInfoByConnectionId('d')!.inGame, isTrue);

    // Case 2: Now 'e' starts joining 'b' (with 'd' in game), gets CommanderGameReply
    // from 'b' BEFORE 'b' syncs 'e' to 'd', and 'b' crashes abruptly!
    for (TestConnection conn in testConnections['d'] ?? const <TestConnection>[]) {
      if (conn.getOtherEnd()?.id == 'b') {
        conn.buffer = true;
      }
    }
    WormWorld worldE = await createTestWorld("e",
        signalPeerOpen: false,
        setPlayer: true,
        setPlayerImage: true,
        selectMap: false,
        completeLoader: false,
        loadImages: true,
        initByteWorld: false);
    FakeImageFactory imageFactoryE = getIt<ImageFactory>() as FakeImageFactory;
    await signalOpen(worldE, ["b"]);

    // Step until 'e' gets CommanderGameReply from 'b' (entering LOADING_GAMESTATE),
    // while 'd' still has NO idea 'e' exists!
    for (int i = 0; i < 8; i++) {
      worldB.frameDraw(0.05);
      worldE.frameDraw(0.05);
    }
    expect(worldE.loader.currentState(), equals(LoaderState.LOADING_GAMESTATE));
    expect(worldD.network().getGameState().isInGame('e'), isFalse);

    // Abruptly crash Commander 'b'!
    for (TestConnection conn in List.of(testConnections['b']!)) {
      conn.signalClose();
    }

    for (int i = 0; i < 15; i++) {
      worldD.frameDraw(KEY_FRAME_DEFAULT / 5);
      worldE.frameDraw(KEY_FRAME_DEFAULT / 5);
    }
    await imageFactoryE.completeAllImages();
    for (int i = 0; i < 25; i++) {
      worldD.frameDraw(KEY_FRAME_DEFAULT / 5);
      worldE.frameDraw(KEY_FRAME_DEFAULT / 5);
    }

    // 'd' became commander, 'e' did NOT close 'd' as "multiple commander connections",
    // re-handshook with 'd', downloaded the world from 'd', and entered the game!
    expect(worldD.isCommander, isTrue);
    expect(worldE.loader.currentState(), equals(LoaderState.LOADING_AS_CLIENT_COMPLETED));
    expect(worldE.loaderCompleted(), isTrue);
    expect(worldD.network().getGameState().playerInfoList(), hasLength(2));
    expect(worldE.network().getGameState().playerInfoList(), hasLength(2));
    expect(worldD.network().getGameState().isInGame('e'), isTrue);
    expect(worldE.network().getGameState().gameStateProto.actingCommanderId, equals('d'));
  });

  test('E2E_CreateNewGameFromPlayerSelect_StartsOwnWorldEvenWhenActiveGameExists',
      () async {
    logConnectionData = false;
    WormWorld worldA = await createTestWorld('a');
    worldA.startAsServer('HostA');
    worldA.frameDraw(0.05);

    WormWorld worldB = await createTestWorld(
      'b',
      signalPeerOpen: false,
      setPlayerImage: false,
      selectMap: false,
      completeLoader: false,
      initByteWorld: false,
    );
    await signalOpen(worldB, <String>['a']);
    for (int i = 0; i < 4; i++) {
      worldA.frameDraw(0.05);
      worldB.frameDraw(0.05);
    }

    final LobbyNavigator selectorB = worldB.loader.lobbyNavigator;
    expect(worldB.loader.currentState(), equals(LoaderState.PLAYER_SELECT));
    expect(worldB.network().hasJoinableGame(), isTrue);
    expect(selectorB.playButtonRectForTest, isNotNull);
    expect(selectorB.createNewGameButtonRectForTest, isNotNull);

    // User chooses "CREATE NEW GAME" instead of "PLAY NOW!" -> enters WORLD_SELECT.
    selectorB.createNewGameFromPlayerSelect();
    worldB.frameDraw(0.05);
    expect(worldB.loader.currentState(), equals(LoaderState.WORLD_SELECT));

    // User picks a map in WORLD_SELECT and starts as their own independent commander.
    final FakeImageFactory imageFactoryB =
        getIt<ImageFactory>() as FakeImageFactory;
    selectorB.setSelectedMapIndexForTest(0);
    selectorB.maybeSelectPlayerOrMap();
    await imageFactoryB.completeAllImages();
    for (int i = 0; i < 40 && !worldB.loaderCompleted(); i++) {
      worldB.frameDraw(0.05);
    }
    expect(worldB.loader.currentState(), equals(LoaderState.LOADED_AS_SERVER));
    expect(worldB.loaderCompleted(), isTrue);
    expect(worldB.network().isCommander(), isTrue);
    expect(worldB.network().getGameState().gameStateProto.actingCommanderId,
        equals('b'));
    expect(worldA.network().getGameState().gameStateProto.actingCommanderId,
        equals('a'));
    expect(worldA.network().getGameState().isInGame('b'), isFalse);
  });

  test('Non-commander receiving clientEnter forwards actual GameState so joiner learns new commander', () async {
    expectWarningContaining("Duplicate handshake received");
    expectWarningContaining("!!Loader tick took");
    expectWarningContaining("Not parsing gamestate from");
    expectWarningContaining("Recieved player sprite not in Gamestate");
    expectWarningContaining("Received offer from peer that has connection");
    WormWorld worldA = await createTestWorld('a');
    WormWorld worldB = await createTestWorld('b');
    worldA.startAsServer('nameA');
    worldB.connectTo('a', 'nameB');
    worldB.network().getServerConnection()!.sendClientEnter();
    for (int i = 0; i < 12; i++) {
      worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
      worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
    }

    // Create joiner C pointed at A, then transfer command from A to B while C
    // is not yet connected to B.
    WormWorld worldC = await createTestWorld(
      'c',
      setPlayerImage: true,
      selectMap: false,
      completeLoader: false,
      initByteWorld: false,
    );
    worldC.network().peer.connectTo('a');
    for (int i = 0; i < 4; i++) {
      worldA.frameDraw(0.05);
      worldB.frameDraw(0.05);
      worldC.frameDraw(0.05);
    }
    worldC.network().getGameState().gameStateProto.actingCommanderId = 'a';

    // A steps down to B.
    expect(worldA.network().transferCommander('tab backgrounded'), isTrue);
    for (int i = 0; i < 6; i++) {
      worldA.frameDraw(0.05);
      worldB.frameDraw(0.05);
    }
    expect(worldA.network().isCommander(), isFalse);
    expect(worldB.network().isCommander(), isTrue);

    // C sends stale clientEnter to A; A must forward GameState(actingCommanderId='b').
    final ConnectionWrapper cToA = worldC.network().peer.connections['a']!;
    cToA.sendClientEnter();
    worldA.frameDraw(0.05);
    worldC.frameDraw(0.05);

    expect(worldC.network().getGameState().gameStateProto.actingCommanderId,
        equals('b'));
  });

  test('Non-commander receiving clientConnect forwards actual GameState so joiner redirects to new commander', () async {
    expectWarningContaining("Duplicate handshake received");
    expectWarningContaining("!!Loader tick took");
    expectWarningContaining("Not parsing gamestate from");
    expectWarningContaining("Recieved player sprite not in Gamestate");
    expectWarningContaining("Received offer from peer that has connection");
    WormWorld worldA = await createTestWorld('a');
    WormWorld worldB = await createTestWorld('b');
    worldA.startAsServer('nameA');
    worldB.connectTo('a', 'nameB');
    worldB.network().getServerConnection()!.sendClientEnter();
    for (int i = 0; i < 12; i++) {
      worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
      worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
    }

    WormWorld worldC = await createTestWorld(
      'c',
      setPlayerImage: true,
      selectMap: false,
      completeLoader: false,
      initByteWorld: false,
    );
    final ConnectionWrapper cToA = worldC.network().peer.connectTo('a');
    worldC.network().getGameState().gameStateProto.actingCommanderId = 'a';

    // A transfers command to B.
    expect(worldA.network().transferCommander('tab backgrounded'), isTrue);
    for (int i = 0; i < 6; i++) {
      worldA.frameDraw(0.05);
      worldB.frameDraw(0.05);
    }
    expect(worldA.network().isCommander(), isFalse);

    // C sends clientConnect to A; A must forward GameState(actingCommanderId='b').
    cToA.connectToGame('nameC', 0);
    worldA.frameDraw(0.05);
    worldC.frameDraw(0.05);

    expect(worldC.network().getGameState().gameStateProto.actingCommanderId,
        equals('b'));
  });

  test('connectToAllPeersInGameState resets hasHadConnectionTo and reconnects to actingCommanderId', () async {
    expectWarningContaining("Duplicate handshake received");
    expectWarningContaining("!!Loader tick took");
    WormWorld worldA = await createTestWorld('a');
    WormWorld worldB = await createTestWorld('b');
    worldA.startAsServer('nameA');
    worldB.connectTo('a', 'nameB');
    worldB.network().getServerConnection()!.sendClientEnter();
    for (int i = 0; i < 12; i++) {
      worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
      worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
    }

    // Simulate previous connection from B -> A closing (adds 'a' to _closedConnectionPeers).
    worldB.network().peer.connections['a']!.close('transient drop');
    worldB.network().peer.removeClosedConnection('a');
    worldA.network().peer.connections['b']?.close('transient drop');
    worldA.network().peer.removeClosedConnection('b');
    worldA.network().peer.reconnect();
    worldB.network().peer.reconnect();
    expect(worldB.network().peer.hasConnectionTo('a'), isFalse);
    expect(worldB.network().peer.hasHadConnectionTo('a'), isTrue);

    // Calling connectToAllPeersInGameState resets closed state and reconnects to A.
    worldB.network().gameState.gameStateProto.actingCommanderId = 'a';
    worldB.connectToAllPeersInGameState();
    expect(worldB.network().peer.hasHadConnectionTo('a'), isFalse);
    expect(worldB.network().peer.hasConnectionTo('a'), isTrue);
  });

  test('connectToAllPeersInGameState with third peer requires bridge to reach actingCommanderId', () async {
    expectWarningContaining("Duplicate handshake received");
    expectWarningContaining("!!Loader tick took");
    expectWarningContaining("Received offer from peer that has connection?");
    WormWorld worldA = await createTestWorld('a');
    WormWorld bridgeB = await createTestWorld('b');
    WormWorld clientC = await createTestWorld('c');
    worldA.startAsServer('nameA');
    bridgeB.connectTo('a', 'nameB');
    clientC.connectTo('a', 'nameC');
    for (int i = 0; i < 12; i++) {
      worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
      bridgeB.frameDraw(KEY_FRAME_DEFAULT / 5);
      clientC.frameDraw(KEY_FRAME_DEFAULT / 5);
    }

    // Drop C <-> A while C <-> B remains active (B outranks C so C stays non-commander).
    clientC.network().peer.connections['a']!.close('transient drop');
    clientC.network().peer.removeClosedConnection('a');
    worldA.network().peer.connections['c']?.close('transient drop');
    worldA.network().peer.removeClosedConnection('c');
    clientC.network().peer.reconnect();
    clientC.network().gameState.gameStateProto.actingCommanderId = 'a';

    // When bridge B does NOT report connection to A, C does not retry A.
    clientC.network().gameState.playerInfoByConnectionId('b')!.connectionInfo.clear();
    clientC.connectToAllPeersInGameState();
    expect(clientC.network().peer.hasHadConnectionTo('a'), isTrue);
    expect(clientC.network().peer.hasConnectionTo('a'), isFalse);

    // Once bridge B reports an active connection to A, C resets and reconnects.
    clientC.network().gameState.playerInfoByConnectionId('b')!.connectionInfo.add(
        ConnectionInfoProto()..id = 'a');
    clientC.connectToAllPeersInGameState();
    expect(clientC.network().peer.hasHadConnectionTo('a'), isFalse);
    expect(clientC.network().peer.hasConnectionTo('a'), isTrue);
  });

  test('connectToAllPeersInGameState auto-heals dropped client-to-client connections up to retry cap', () async {
    expectWarningContaining("Duplicate handshake received");
    expectWarningContaining("!!Loader tick took");
    expectWarningContaining("Received offer from peer that has connection?");
    WormWorld worldA = await createTestWorld('a');
    WormWorld clientB = await createTestWorld('b');
    WormWorld clientC = await createTestWorld('c');
    worldA.startAsServer('nameA');
    clientB.connectTo('a', 'nameB');
    clientC.connectTo('a', 'nameC');
    for (int i = 0; i < 12; i++) {
      worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
      clientB.frameDraw(KEY_FRAME_DEFAULT / 5);
      clientC.frameDraw(KEY_FRAME_DEFAULT / 5);
    }
    expect(clientB.network().peer.hasConnectionTo('c'), isTrue);

    // Ensure commander A reports C as connected in B's GameState.
    clientB.network().gameState.playerInfoByConnectionId('a')!.connectionInfo.add(
        ConnectionInfoProto()..id = 'c');

    // Attempt 1 & 2: dropping B <-> C auto-heals via connectToAllPeersInGameState.
    for (int attempt = 0; attempt < 2; attempt++) {
      clientB.network().peer.connections['c']!.close('transient drop');
      clientB.network().peer.removeClosedConnection('c');
      clientC.network().peer.connections['b']?.close('transient drop');
      clientC.network().peer.removeClosedConnection('b');
      expect(clientB.network().peer.hasHadConnectionTo('c'), isTrue);
      expect(clientB.network().peer.hasConnectionTo('c'), isFalse);

      clientB.connectToAllPeersInGameState();
      expect(clientB.network().peer.hasHadConnectionTo('c'), isFalse);
      expect(clientB.network().peer.hasConnectionTo('c'), isTrue);
    }

    // Attempt 3: cap (_MAX_PEER_AUTO_HEAL_ATTEMPTS = 2) stops further retries.
    clientB.network().peer.connections['c']!.close('persistent block');
    clientB.network().peer.removeClosedConnection('c');
    clientC.network().peer.connections['b']?.close('persistent block');
    clientC.network().peer.removeClosedConnection('b');

    clientB.connectToAllPeersInGameState();
    expect(clientB.network().peer.hasHadConnectionTo('c'), isTrue);
    expect(clientB.network().peer.hasConnectionTo('c'), isFalse);
  });

  test('Seed + 300-op modification log transfers on generated world and falls back to PNG past 300 ops', () async {
    final WormWorld worldA = await createTestWorld('sa');
    final String mapKey = encodeGeneratedMapName(WorldThemeId.ocean, 42);
    worldA.startAsServer('nameA');
    worldA.network().gameState.gameStateProto.mapName = mapKey;
    final GeneratedWorldResult generated = WorldGenerator.generateFromMapKey(mapKey)!;
    worldA.byteWorld.setWorldImage(
      worldA.imageIndex().imageFactory.createWithSize(generated.terrainCanvas.width, generated.terrainCanvas.height),
      bedrockCanvas: generated.bedrockCanvas,
    );
    while (!worldA.byteWorld.bedrockComputed()) {
      worldA.byteWorld.bedrockStep();
    }

    // 2 modifications -> within 200-op cap, exports compact seedlog payload.
    worldA.byteWorld.clearAt(Vec2(120, 120), 18);
    worldA.byteWorld.fillRectAt(Vec2(200, 100), Vec2(40, 18), '#aa3311');
    expect(worldA.byteWorld.worldModificationCount, equals(2));
    expect(worldA.byteWorld.hasExceededSeedLogCap, isFalse);

    final String? payload = worldA.byteWorld.exportSeedLogPayload(mapKey);
    expect(payload, isNotNull);
    expect(payload!, startsWith(ByteWorld.SEED_LOG_PREFIX));

    // Replaying on a fresh ByteWorld reproduces the 2 modifications.
    final WormWorld worldB = await createTestWorld('sb');
    worldB.byteWorld.setWorldImage(
      worldB.imageIndex().imageFactory.createWithSize(generated.terrainCanvas.width, generated.terrainCanvas.height),
      bedrockCanvas: generated.bedrockCanvas,
    );
    while (!worldB.byteWorld.bedrockComputed()) {
      worldB.byteWorld.bedrockStep();
    }
    worldB.byteWorld.replaySeedLogOps(<Map<String, Object>>[
      <String, Object>{'t': 'c', 'x': 120.0, 'y': 120.0, 'r': 18.0, 's': true},
      <String, Object>{'t': 'f', 'x': 200.0, 'y': 100.0, 'w': 40.0, 'h': 18.0, 'c': '#aa3311'},
    ]);
    expect(worldB.byteWorld.worldModificationCount, equals(2));

    // F2 debug overlay renders cleanly with Command, Self, and WorldMods.
    worldA.localKeyState.debug = true;
    worldA.drawFpsCounters();

    // Exceeding 300 modifications disables seedlog and falls back to PNG (null).
    for (int i = 0; i < 299; i++) {
      worldA.byteWorld.clearAt(Vec2(100.0 + (i % 10), 100.0), 8);
    }
    expect(worldA.byteWorld.worldModificationCount, equals(301));
    expect(worldA.byteWorld.hasExceededSeedLogCap, isTrue);
    expect(worldA.byteWorld.exportSeedLogPayload(mapKey), isNull);

    // A peer that loaded the world from a PNG snapshot must also serve PNG
    // (never seedlog) even with 0 local modifications.
    worldB.byteWorld.setWorldImage(
      worldB.imageIndex().imageFactory.createWithSize(generated.terrainCanvas.width, generated.terrainCanvas.height),
      bedrockCanvas: generated.bedrockCanvas,
      fromPngSnapshot: true,
    );
    expect(worldB.byteWorld.worldModificationCount, equals(0));
    expect(worldB.byteWorld.hasExceededSeedLogCap, isTrue);
    expect(worldB.byteWorld.exportSeedLogPayload(mapKey), isNull);
  });

  test('Client recovers when commander has stale handshake with missing playerInfo', () async {
    expectWarningContaining("Duplicate handshake received");
    expectWarningContaining("!!Loader tick took");
    final WormWorld commander = await createTestWorld("a");
    commander.startAsServer("a");
    frameDraws(commander);

    final WormWorld client = await createTestWorld(
      "b",
      signalPeerOpen: false,
      setPlayer: true,
      setPlayerImage: true,
      selectMap: false,
      completeLoader: false,
      loadImages: true,
      initByteWorld: false,
    );
    await signalOpen(client, ["a"]);
    frameDraws(client, 4);

    // Put commander's connection to client into stale-valid state before client
    // is in GameState, and ensure client starts un-handshaked.
    final ConnectionWrapper connToClient =
        commander.network().peer.connections["b"]!;
    final ConnectionWrapper connToCommander =
        client.network().peer.connections["a"]!;
    connToClient.setHandshakeReceived();
    connToCommander.resetHandshakeReceived();

    for (int i = 0; i < 12; i++) {
      commander.frameDraw(KEY_FRAME_DEFAULT / 5);
      client.frameDraw(KEY_FRAME_DEFAULT / 5);
    }

    expect(connToCommander.isValidGameConnection(), isTrue);
    expect(client.playerSprite, isNotNull);
    expect(commander.network().getGameState().playerInfoByConnectionId("b"), isNotNull);
  });

  test('Client recovers when commander has existing inGame playerInfo and client lost handshake', () async {
    expectWarningContaining("Duplicate handshake received");
    expectWarningContaining("!!Loader tick took");
    final WormWorld commander = await createTestWorld("a");
    commander.startAsServer("a");
    frameDraws(commander);

    final WormWorld client = await createTestWorld(
      "b",
      signalPeerOpen: false,
      setPlayer: true,
      setPlayerImage: true,
      selectMap: false,
      completeLoader: false,
      loadImages: true,
      initByteWorld: false,
    );
    final FakeImageFactory imageFactory2 =
        getIt<ImageFactory>() as FakeImageFactory;
    await signalOpen(client, ["a"]);
    frameDraws(client, 4);
    await imageFactory2.completeAllImages();
    for (int i = 0; i < 60 && !client.loader.completed(); i++) {
      commander.frameDraw(KEY_FRAME_DEFAULT / 5);
      client.frameDraw(KEY_FRAME_DEFAULT / 5);
    }
    expect(client.loader.completed(), isTrue);

    // Simulate asymmetric rematch reset: commander still has b inGame, while
    // client lost its local sprite + handshake and re-enters CONNECTING_TO_GAME.
    final ConnectionWrapper connToCommander =
        client.network().peer.connections["a"]!;
    client.spriteIndex.clear();
    client.playerSprite = null;
    connToCommander.resetHandshakeReceived();
    connToCommander.connectToGame("PlayerB", 0);

    for (int i = 0; i < 12; i++) {
      commander.frameDraw(KEY_FRAME_DEFAULT / 5);
      client.frameDraw(KEY_FRAME_DEFAULT / 5);
    }

    expect(connToCommander.isValidGameConnection(), isTrue);
    expect(client.playerSprite, isNotNull);
  });

  test('Joining client accepts CommanderGameReply despite stale actingCommanderId and keeps handshake on GameState sync', () async {
    expectWarningContaining("Duplicate handshake received");
    expectWarningContaining("!!Loader tick took");
    expectWarningContaining("Not parsing gamestate from");
    expectWarningContaining("Recieved player sprite not in Gamestate");
    final WormWorld commander = await createTestWorld("a");
    commander.startAsServer("a");
    frameDraws(commander);

    final WormWorld client = await createTestWorld(
      "b",
      signalPeerOpen: false,
      setPlayer: true,
      setPlayerImage: true,
      selectMap: false,
      completeLoader: false,
      loadImages: true,
      initByteWorld: false,
    );
    await signalOpen(client, ["a"]);
    frameDraws(client, 4);

    // Simulate stale actingCommanderId pointing to the joining client while loader is not completed.
    client.network().getGameState().gameStateProto.actingCommanderId = "b";

    final ConnectionWrapper connToCommander =
        client.network().peer.connections["a"]!;
    connToCommander.connectToGame("PlayerB", 0);

    for (int i = 0; i < 12; i++) {
      commander.frameDraw(KEY_FRAME_DEFAULT / 5);
      client.frameDraw(KEY_FRAME_DEFAULT / 5);
    }

    expect(connToCommander.isValidGameConnection(), isTrue);
    expect(client.playerSprite, isNotNull);

    // Incoming GameState where client is already in playerInfo must not wipe handshake
    // even if local playerSprite is temporarily null.
    client.playerSprite = null;
    commander.network().getGameState().markAsUrgent();
    commander.frameDraw(KEY_FRAME_DEFAULT);
    client.frameDraw(KEY_FRAME_DEFAULT);

    expect(connToCommander.isValidGameConnection(), isTrue);
  });

  test('Pre-game HUD messages decay during loading instead of flooding on join', () async {
    final WormWorld world = await createTestWorld(
      'a',
      signalPeerOpen: false,
      setPlayerImage: false,
      selectMap: false,
      completeLoader: false,
      initByteWorld: false,
    );
    expect(world.loader.completed(), isFalse);

    world.hudMessages.display('Connecting to server', 2.0);
    expect(world.hudMessages.messages, hasLength(1));

    // Tick past the message lifetime while still in loader.
    for (int i = 0; i < 5; i++) {
      world.frameDraw(0.5);
    }
    expect(world.hudMessages.messages, isEmpty);
  });

  test('Client entering game without ourPlayerInfo re-sends clientPlayerSpec instead of deadlocking', () async {
    final WormWorld commander = await createTestWorld(
      'a',
      setPlayer: true,
      setPlayerImage: true,
      selectMap: false,
      completeLoader: false,
      loadImages: true,
      initByteWorld: false,
    );
    final FakeImageFactory imageFactoryA =
        getIt<ImageFactory>() as FakeImageFactory;

    final WormWorld client = await createTestWorld(
      'b',
      setPlayer: true,
      setPlayerImage: true,
      selectMap: false,
      completeLoader: false,
      loadImages: true,
      initByteWorld: true,
    );
    final FakeImageFactory imageFactoryB =
        getIt<ImageFactory>() as FakeImageFactory;
    client.network().peer.connectTo('a');
    for (int i = 0; i < 4; i++) {
      commander.frameDraw(0.05);
      client.frameDraw(0.05);
    }

    // Both vote for map 0, commander starts the match.
    commander.loader.lobbyNavigator.setSelectedMapIndexForTest(0);
    client.loader.lobbyNavigator.setSelectedMapIndexForTest(0);
    for (int i = 0; i < 10; i++) {
      commander.frameDraw(0.05);
      client.frameDraw(0.05);
    }
    commander.loader.lobbyNavigator.maybeSelectPlayerOrMap();
    await imageFactoryA.completeAllImages();
    await imageFactoryB.completeAllImages();
    for (int i = 0; i < 40 && !commander.loaderCompleted(); i++) {
      commander.frameDraw(0.05);
      client.frameDraw(0.05);
    }
    expect(commander.loaderCompleted(), isTrue);

    // Advance frames: even if client entered LOADING_ENTERING_GAME while missing
    // from GameState, it re-sends clientPlayerSpec and completes loading.
    for (int i = 0; i < 40 && !client.loaderCompleted(); i++) {
      commander.frameDraw(0.1);
      client.frameDraw(0.1);
    }

    expect(client.loader.currentState(),
        equals(LoaderState.LOADING_AS_CLIENT_COMPLETED));
    expect(client.loaderCompleted(), isTrue);
    expect(commander.network().getGameState().isInGame('b'), isTrue);
  });

  test('Sprite constructed without ImageIndex does not throw LateInitializationError when drawn or added to world', () async {
    final WormWorld world = await createTestWorld('a');
    world.startAsServer('HostA');

    final ctx = getIt<WorldCanvas>().context2D;
    final Sprite sprite = Sprite(Vec2(10, 10), Vec2(16, 16), SpriteType.IMAGE);
    // Drawing before attachImageIndex must not throw LateInitializationError.
    sprite.draw(ctx, false);

    // Adding to world attaches _imageIndex so setImage and draw work cleanly.
    world.addSprite(sprite);
    sprite.setImage(1, 1);
    sprite.draw(ctx, false);
  });
}