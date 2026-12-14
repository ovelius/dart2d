import 'package:dart2d/bindings/annotations.dart';
import 'package:dart2d/net/connection.dart';
import 'package:dart2d/net/negotiator.dart';
import 'package:dart2d/net/state_updates.pb.dart';
import 'package:dart2d/phys/vec2.dart';
import 'package:test/test.dart';
import 'package:dart2d/worlds/loader.dart';
import 'package:dart2d/worlds/loader_animation.dart';
import 'package:dart2d/res/imageindex.dart';
import 'package:mockito/mockito.dart';
import 'dart:async';
import 'package:web/web.dart';
import 'lib/test_lib.dart';
import 'lib/test_mocks.mocks.dart';

const double TICK_TIME = 0.01;

void main() {
  late Loader loader;
  late MockImageIndex mockImageIndex;
  late MockNetwork mockNetwork;
  late MockPeerWrapper mockPeerWrapper;
  late MockChunkHelper mockChunkHelper;
  late MockGameState mockGameState;
  late MockPlayerWorldSelector selector;
  late MockByteWorld byteWorld;
  late LocalStorage localStorage;
  late StreamController<int> streamController;
  void tickAndAssertState(LoaderState state) {
    loader.loaderTick(TICK_TIME);
    expect(loader.currentState(), equals(state));
  }

  setUp(() {
    logOutputForTest();
    localStorage = new TestLocalStorage();
    streamController = new StreamController(sync: true);
    mockImageIndex = new MockImageIndex();
    mockNetwork = new MockNetwork();
    mockPeerWrapper = new MockPeerWrapper();
    mockChunkHelper = new MockChunkHelper();
    mockGameState = new MockGameState();
    selector = new MockPlayerWorldSelector();
    byteWorld = new MockByteWorld();
    when(mockNetwork.getPeer()).thenReturn(mockPeerWrapper);
    when(mockNetwork.peer).thenReturn(mockPeerWrapper);
    when(mockNetwork.getGameState()).thenReturn(mockGameState);
    when(mockGameState.gameStateProto).thenReturn(
      GameStateProto()..mapName = "test"
    );
    when(mockNetwork.safeActiveConnections()).thenReturn({});
    when(mockPeerWrapper.getId()).thenReturn('b');
    when(mockChunkHelper.bytesPerSecondSamples())
        .thenAnswer((_) => streamController.stream);
    when(mockImageIndex.playerResourcesLoaded()).thenReturn(false);
    when(selector.worldSelectedAndLoaded()).thenReturn(false);
    loader = new Loader(localStorage, new FakeCanvas(), selector,
        mockImageIndex, mockNetwork, mockChunkHelper, byteWorld);
    // TODO actually test this.
    localStorage['playerSprite'] = 'playerSprite';
    when(mockImageIndex.finishedLoadingImages()).thenReturn(false);
    when(mockPeerWrapper.connectedToServer()).thenReturn(false);
  });
  tearDown(() {
    assertNoLoggedWarnings();
  });
  group('Loader tests', () {
    test('Base state and load from server', () {
      tickAndAssertState(LoaderState.WAITING_FOR_NAME);
      localStorage['playerName'] = "playerA";
      // Wait for init.
      tickAndAssertState(LoaderState.WEB_RTC_INIT);
      when(mockPeerWrapper.connectedToServer()).thenReturn(true);
      when(mockPeerWrapper.hasReceivedActiveIds()).thenReturn(false);
      // Wait for peer data.
      tickAndAssertState(LoaderState.WAITING_FOR_PEER_DATA);
      when(mockPeerWrapper.hasReceivedActiveIds()).thenReturn(true);
      when(mockPeerWrapper.connectionsExhausted()).thenReturn(false);
      when(mockNetwork.hasOpenConnection()).thenReturn(false);
      // Connect to received peers.
      tickAndAssertState(LoaderState.CONNECTING_TO_PEER);
      when(mockPeerWrapper.connectionsExhausted()).thenReturn(true);
      when(mockImageIndex.imagesIndexed()).thenReturn(false);
      // Use server when connections exhausted.
      tickAndAssertState(LoaderState.LOADING_SERVER);
      when(mockImageIndex.finishedLoadingImages()).thenReturn(true);
      when(mockImageIndex.playerResourcesLoaded()).thenReturn(true);
      when(mockImageIndex.imageIsLoaded(1)).thenReturn(false);
      when(mockNetwork.findActiveGameConnection()).thenReturn(true);

      tickAndAssertState(LoaderState.WORLD_SELECT);
      when(selector.selectedWorldName).thenReturn("something");
      when(mockImageIndex.getImageByName("something"))
          .thenReturn(HTMLImageElement());
      tickAndAssertState(LoaderState.WORLD_LOADING);
      when(selector.worldSelectedAndLoaded()).thenReturn(true);
      // Loaded from server, assert we'll start as server.
      tickAndAssertState(LoaderState.COMPUTING_BYTE_WORLD);

      when(byteWorld.byteWorldReady()).thenReturn(true);
      tickAndAssertState(LoaderState.LOADED_AS_SERVER);
      expect(loader.loadedAsServer(), isTrue);
    });

    test('Start loading from client, fallback server', () {
      MockConnectionWrapper connection1 = new MockConnectionWrapper();
      Map<String, ConnectionWrapper> connections = {
        'a': connection1,
      };
      tickAndAssertState(LoaderState.WAITING_FOR_NAME);
      localStorage['playerName'] = "playerA";
      when(mockPeerWrapper.connectedToServer()).thenReturn(true);
      when(mockPeerWrapper.hasReceivedActiveIds()).thenReturn(true);
      when(mockNetwork.hasOpenConnection()).thenReturn(false);
      when(mockPeerWrapper.connectionsExhausted()).thenReturn(false);
      tickAndAssertState(LoaderState.CONNECTING_TO_PEER);
      when(mockNetwork.hasOpenConnection()).thenReturn(true);
      when(mockImageIndex.imagesIndexed()).thenReturn(false);
      when(mockNetwork.safeActiveConnections()).thenReturn(connections);
      tickAndAssertState(LoaderState.LOADING_OTHER_CLIENT);
      // Now drops connection.
      when(mockNetwork.hasOpenConnection()).thenReturn(false);
      // Trying to connect again.
      tickAndAssertState(LoaderState.CONNECTING_TO_PEER);
      // Now screwed, back to loading server.
      when(mockPeerWrapper.connectionsExhausted()).thenReturn(true);
      tickAndAssertState(LoaderState.LOADING_SERVER);
    });

    test('Start loading from client too slow so, fallback to server', () {
      MockConnectionWrapper connection1 = new MockConnectionWrapper();
      Map<String, ConnectionWrapper> connections = {
        'a': connection1,
      };
      tickAndAssertState(LoaderState.WAITING_FOR_NAME);
      localStorage['playerName'] = "playerA";
      when(mockPeerWrapper.connectedToServer()).thenReturn(true);
      when(mockPeerWrapper.hasReceivedActiveIds()).thenReturn(true);
      when(mockNetwork.hasOpenConnection()).thenReturn(false);
      when(mockPeerWrapper.connectionsExhausted()).thenReturn(false);
      tickAndAssertState(LoaderState.CONNECTING_TO_PEER);
      when(mockNetwork.hasOpenConnection()).thenReturn(true);
      when(mockImageIndex.imagesIndexed()).thenReturn(false);
      when(mockNetwork.safeActiveConnections()).thenReturn(connections);
      tickAndAssertState(LoaderState.LOADING_OTHER_CLIENT);

      for (int i = 0; i < SAMPLES_BEFORE_FALLBACK; i++) {
        streamController.add(ACCEPTABLE_TRANSFER_SPEED_BYTES_SECOND - 1);
      }
      // Falling back to using server.
      tickAndAssertState(LoaderState.LOADING_SERVER);
    });

    test('Resends game connect', () {
      MockConnectionWrapper connection1 = new MockConnectionWrapper();
      Map<String, ConnectionWrapper> connections = {
        'a': connection1,
      };
      localStorage['playerName'] = "playerA";
      when(mockPeerWrapper.connectedToServer()).thenReturn(true);
      when(mockPeerWrapper.hasReceivedActiveIds()).thenReturn(true);
      when(mockNetwork.hasOpenConnection()).thenReturn(true);
      when(mockImageIndex.imagesIndexed()).thenReturn(true);
      when(mockNetwork.safeActiveConnections()).thenReturn(connections);
      when(mockImageIndex.finishedLoadingImages()).thenReturn(true);
      when(mockNetwork.findActiveGameConnection()).thenReturn(true);
      when(mockNetwork.getServerConnection()).thenReturn(connection1);
      when(connection1.isValidGameConnection()).thenReturn(false);

      tickAndAssertState(LoaderState.CONNECTING_TO_GAME);

      verify(connection1.connectToGame("playerA", 0));

      loader.loaderTick(CLIENT_CONNECT_RETRY_TIMER + 0.3);

      // Got sent again.
      verify(connection1.connectToGame("playerA", 0));
    });

    test('Base state and load from other client', () {
      MockConnectionWrapper connection1 = new MockConnectionWrapper();
      when(connection1.initialPongReceived()).thenReturn(false);
      Map<String, ConnectionWrapper> connections = {
        'a': connection1,
      };
      tickAndAssertState(LoaderState.WAITING_FOR_NAME);
      localStorage['playerName'] = "playerA";
      when(mockPeerWrapper.connectedToServer()).thenReturn(true);
      when(mockPeerWrapper.hasReceivedActiveIds()).thenReturn(true);
      when(mockNetwork.hasOpenConnection()).thenReturn(false);
      when(mockPeerWrapper.connectionsExhausted()).thenReturn(false);
      tickAndAssertState(LoaderState.CONNECTING_TO_PEER);
      when(mockNetwork.hasOpenConnection()).thenReturn(true);
      when(mockImageIndex.imagesIndexed()).thenReturn(false);
      when(mockNetwork.safeActiveConnections()).thenReturn(connections);
      tickAndAssertState(LoaderState.LOADING_OTHER_CLIENT);
      // We requested data.
      verify(mockChunkHelper.requestNetworkData(connections, TICK_TIME));

      when(mockImageIndex.finishedLoadingImages()).thenReturn(true);
      when(mockImageIndex.imageIsLoaded(ImageIndex.WORLD_IMAGE_INDEX))
          .thenReturn(false);
      when(mockNetwork.findActiveGameConnection()).thenReturn(false);
      tickAndAssertState(LoaderState.FINDING_SERVER);

      when(mockNetwork.findActiveGameConnection()).thenReturn(true);
      when(mockNetwork.getServerConnection()).thenReturn(connection1);
      when(connection1.isValidGameConnection()).thenReturn(false);
      tickAndAssertState(LoaderState.CONNECTING_TO_GAME);

      when(connection1.isValidGameConnection()).thenReturn(true);
      when(mockChunkHelper.getCompleteRatio(ImageIndex.WORLD_IMAGE_INDEX))
          .thenReturn(0.5);
      tickAndAssertState(LoaderState.LOADING_GAMESTATE);

      when(mockImageIndex.imageIsLoaded(ImageIndex.WORLD_IMAGE_INDEX))
          .thenReturn(true);
      when(mockImageIndex.getImageById(ImageIndex.WORLD_IMAGE_INDEX))
          .thenReturn(HTMLImageElement());
      when(mockGameState.playerInfoByConnectionId('b')).thenReturn(null);

      tickAndAssertState(LoaderState.COMPUTING_BYTE_WORLD);
      when(byteWorld.byteWorldReady()).thenReturn(true);

      tickAndAssertState(LoaderState.LOADING_ENTERING_GAME);
      verify(connection1.sendClientEnter());

      PlayerInfoProto info = new PlayerInfoProto()
        ..name = "test";
      when(mockGameState.playerInfoByConnectionId('b')).thenReturn(info);

      tickAndAssertState(LoaderState.LOADING_ENTERING_GAME);

      info.inGame = true;

      tickAndAssertState(LoaderState.LOADING_AS_CLIENT_COMPLETED);

      expect(loader.hasGameState(), isTrue);
    });

    test('Loads from other client and buffers world updates', () {
      MockConnectionWrapper connection1 = new MockConnectionWrapper();
      when(connection1.initialPongReceived()).thenReturn(false);
      Map<String, ConnectionWrapper> connections = {
        'a': connection1,
      };
      tickAndAssertState(LoaderState.WAITING_FOR_NAME);
      localStorage['playerName'] = "playerA";
      when(mockPeerWrapper.connectedToServer()).thenReturn(true);
      when(mockPeerWrapper.hasReceivedActiveIds()).thenReturn(true);
      tickAndAssertState(LoaderState.CONNECTING_TO_PEER);
      when(mockNetwork.hasOpenConnection()).thenReturn(true);
      when(mockImageIndex.imagesIndexed()).thenReturn(true);
      when(mockNetwork.safeActiveConnections()).thenReturn(connections);
      when(mockImageIndex.finishedLoadingImages()).thenReturn(true);
      when(mockImageIndex.imageIsLoaded(ImageIndex.WORLD_IMAGE_INDEX))
          .thenReturn(false);
      when(mockNetwork.findActiveGameConnection()).thenReturn(true);
      when(mockNetwork.getServerConnection()).thenReturn(connection1);
      when(connection1.isValidGameConnection()).thenReturn(false);
      tickAndAssertState(LoaderState.CONNECTING_TO_GAME);

      when(connection1.isValidGameConnection()).thenReturn(true);
      when(mockChunkHelper.getCompleteRatio(ImageIndex.WORLD_IMAGE_INDEX))
          .thenReturn(0.5);
      tickAndAssertState(LoaderState.LOADING_GAMESTATE);

      ByteWorldDraw draw = ByteWorldDraw()
        ..position = Vec2Proto(x: 2, y: 2)
        ..size = Vec2Proto(x: 4, y:6);
      loader.bufferedByteWorldOps.add(draw);
      loader.bufferedByteWorldOps.add(ByteWorldDestruction()
        ..position = Vec2Proto(x: 10, y: 10)
        ..radius = 3);

      when(mockImageIndex.imageIsLoaded(ImageIndex.WORLD_IMAGE_INDEX))
          .thenReturn(true);
      when(mockImageIndex.getImageById(ImageIndex.WORLD_IMAGE_INDEX))
          .thenReturn(HTMLImageElement());
      when(mockGameState.playerInfoByConnectionId('b')).thenReturn(null);

      tickAndAssertState(LoaderState.COMPUTING_BYTE_WORLD);
      when(byteWorld.byteWorldReady()).thenReturn(true);

      tickAndAssertState(LoaderState.LOADING_ENTERING_GAME);

      verify(byteWorld.drawFromNetworkUpdate(draw));
      verify(byteWorld.clearAt(Vec2(10,10), 3));

      expect(loader.bufferedByteWorldOps, hasLength(0));
    });

    test('server disconnect start as server', () {
      MockConnectionWrapper connection1 = new MockConnectionWrapper();
      Map<String, ConnectionWrapper> connections = {
        'a': connection1,
      };
      tickAndAssertState(LoaderState.WAITING_FOR_NAME);
      localStorage['playerName'] = "playerA";

      when(mockNetwork.safeActiveConnections()).thenReturn(connections);
      when(mockNetwork.hasOpenConnection()).thenReturn(true);
      when(mockPeerWrapper.connectedToServer()).thenReturn(true);
      when(mockImageIndex.imagesIndexed()).thenReturn(true);
      when(mockPeerWrapper.hasReceivedActiveIds()).thenReturn(true);
      when(mockNetwork.getServerConnection()).thenReturn(connection1);
      when(mockNetwork.findActiveGameConnection()).thenReturn(true);
      when(connection1.isValidGameConnection()).thenReturn(false);
      when(mockImageIndex.finishedLoadingImages()).thenReturn(true);
      when(connection1.isValidGameConnection()).thenReturn(true);
      when(mockImageIndex.imageIsLoaded(ImageIndex.WORLD_IMAGE_INDEX))
          .thenReturn(true);
      when(mockImageIndex.getImageById(ImageIndex.WORLD_IMAGE_INDEX))
          .thenReturn(HTMLImageElement());
      PlayerInfoProto info = new PlayerInfoProto()
         ..name = "test"
         ..connectionId = 'b';
      when(mockGameState.playerInfoByConnectionId('b')).thenReturn(info);

      tickAndAssertState(LoaderState.COMPUTING_BYTE_WORLD);
      when(byteWorld.byteWorldReady()).thenReturn(true);
      // Last phase of entering a game.
      tickAndAssertState(LoaderState.LOADING_ENTERING_GAME);
      // Connection fail so we fallback to server path.
      when(mockNetwork.getServerConnection()).thenReturn(null);
      tickAndAssertState(LoaderState.WORLD_SELECT);
    });

    test('LoaderAnimation renders pre-image vortex, shark spectacle, and error state', () async {
      FakeCanvas canvas = FakeCanvas();
      LoaderAnimation anim = LoaderAnimation();

      // Phase 1: no images available yet (abyssal vortex + prowling shark fin).
      for (int i = 0; i < 40; i++) {
        anim.tick(0.05, sharkAvailable: false);
        anim.draw(canvas.context2D, canvas.width, canvas.height,
            message: 'Loading resources...', progress: i / 40.0);
      }

      // Phase 2: shark image loaded (transition burst + hero shark + mini-shark swarm + flourish).
      HTMLImageElement shark = HTMLImageElement();
      shark.src = EMPTY_IMAGE_DATA_STRING;
      await shark.onLoad.first;
      for (int i = 0; i < 120; i++) {
        anim.tick(0.06, sharkAvailable: true);
        anim.draw(canvas.context2D, canvas.width, canvas.height,
            message: 'Loading gamestate...', sharkImage: shark, progress: 0.65);
      }

      // Continuous backdrop crossfade mode (used during Player Select & World Select).
      anim.drawBackdrop(canvas.context2D, canvas.width, canvas.height,
          sharkImage: shark, centerpieceAlpha: 0.5);

      // Error state renders cleanly.
      anim.draw(canvas.context2D, canvas.width, canvas.height,
          message: 'ERROR: Connection failed', sharkImage: shark, isError: true);

      // Standalone status banner at custom bottom Y (used below fighters during PLAYER_SELECT).
      anim.drawStatusBanner(canvas.context2D, canvas.width.toDouble(),
          canvas.height.toDouble(), 'Loading images from server 4/20',
          progress: 0.2, bannerY: canvas.height - 48.0);
      anim.drawStatusBanner(canvas.context2D, canvas.width.toDouble(),
          canvas.height.toDouble(), 'Connecting to signaling server...',
          bannerY: canvas.height - 48.0);
      anim.drawStatusBanner(canvas.context2D, canvas.width.toDouble(),
          canvas.height.toDouble(), 'ERROR: Connection failed',
          isError: true, bannerY: canvas.height - 48.0);
    });

    test('Player select pings for games once images finish and honors forceCreateNewGame', () {
      localStorage.remove('playerSprite');
      localStorage['playerName'] = 'playerA';
      localStorage.remove('playerSprite');
      when(mockImageIndex.playerResourcesLoaded()).thenReturn(true);
      when(mockImageIndex.finishedLoadingImages()).thenReturn(false);
      when(selector.forceCreateNewGame).thenReturn(false);

      tickAndAssertState(LoaderState.PLAYER_SELECT);
      verifyNever(mockNetwork.findActiveGameConnection());

      // Once all images finish loading while still in PLAYER_SELECT, game probing starts
      // and keeps stillFindingGame=true until findActiveGameConnection completes.
      when(mockImageIndex.finishedLoadingImages()).thenReturn(true);
      when(mockNetwork.findActiveGameConnection()).thenReturn(false);
      when(mockNetwork.safeActiveConnections()).thenReturn({});
      when(mockPeerWrapper.getLastError()).thenReturn(null);
      when(mockPeerWrapper.connectedToServer()).thenReturn(true);
      when(mockPeerWrapper.hasReceivedActiveIds()).thenReturn(true);
      tickAndAssertState(LoaderState.PLAYER_SELECT);
      verify(mockNetwork.findActiveGameConnection()).called(1);
      verify(selector.stillFindingGame = true).called(2);

      when(mockNetwork.findActiveGameConnection()).thenReturn(true);
      tickAndAssertState(LoaderState.PLAYER_SELECT);
      verify(selector.stillFindingGame = false).called(1);

      // Choosing "Create new game" skips remote game joining and opens WORLD_SELECT.
      localStorage['playerSprite'] = 'lion88.png';
      when(selector.forceCreateNewGame).thenReturn(true);
      when(selector.selectedWorldName).thenReturn(null);
      tickAndAssertState(LoaderState.WORLD_SELECT);
    });

    test('Player select advances background connection and server loading while images are incomplete', () {
      localStorage.remove('playerSprite');
      localStorage['playerName'] = 'playerA';
      localStorage.remove('playerSprite');
      when(mockImageIndex.playerResourcesLoaded()).thenReturn(true);
      when(mockImageIndex.finishedLoadingImages()).thenReturn(false);
      when(mockImageIndex.imagesIndexed()).thenReturn(false);
      when(mockImageIndex.loadedImages).thenReturn({});
      when(mockImageIndex.imagesLoadedString()).thenReturn('0/20');
      when(mockPeerWrapper.connectedToServer()).thenReturn(false);
      when(mockPeerWrapper.getLastError()).thenReturn(null);
      when(mockPeerWrapper.hasReceivedActiveIds()).thenReturn(false);
      when(mockPeerWrapper.connectionsExhausted()).thenReturn(false);
      when(mockNetwork.hasOpenConnection()).thenReturn(false);

      // Still connecting to signaling server while user is already in PLAYER_SELECT.
      tickAndAssertState(LoaderState.PLAYER_SELECT);
      verifyNever(mockImageIndex.loadImagesFromServer());

      // Once signaling/peers finish with no peers to download from, server image
      // loading starts automatically in the background while staying in PLAYER_SELECT.
      when(mockPeerWrapper.connectedToServer()).thenReturn(true);
      when(mockPeerWrapper.hasReceivedActiveIds()).thenReturn(true);
      when(mockPeerWrapper.connectionsExhausted()).thenReturn(true);
      tickAndAssertState(LoaderState.PLAYER_SELECT);
      verify(mockImageIndex.loadImagesFromServer()).called(1);
    });

    test('Cached player images trigger loadCachedImages immediately before signaling finishes', () {
      localStorage['playerName'] = 'testPlayer';
      localStorage.remove('playerSprite');
      when(mockImageIndex.playerResourcesLoaded()).thenReturn(false);
      when(mockImageIndex.finishedLoadingImages()).thenReturn(false);
      when(mockImageIndex.imagesIndexed()).thenReturn(false);
      when(mockImageIndex.loadedImages).thenReturn({});
      when(mockImageIndex.imagesLoadedString()).thenReturn('0/20');
      when(mockPeerWrapper.connectedToServer()).thenReturn(false);
      when(mockPeerWrapper.getLastError()).thenReturn(null);

      // Before player images finish decoding, loadCachedImages() is triggered immediately.
      tickAndAssertState(LoaderState.WEB_RTC_INIT);
      verify(mockImageIndex.loadCachedImages()).called(1);

      // Once cached player images finish decoding, Loader jumps straight to PLAYER_SELECT
      // even though signaling is still not connected.
      when(mockImageIndex.playerResourcesLoaded()).thenReturn(true);
      tickAndAssertState(LoaderState.PLAYER_SELECT);
    });

    test('Missing target game triggers fallbackFromMissingTargetGame and keeps stillFindingGame true while re-probing', () {
      localStorage['playerName'] = 'testPlayer';
      localStorage.remove('playerSprite');
      when(mockImageIndex.playerResourcesLoaded()).thenReturn(true);
      when(mockImageIndex.finishedLoadingImages()).thenReturn(true);
      when(mockPeerWrapper.getLastError()).thenReturn(null);
      when(mockNetwork.findActiveGameConnection()).thenReturn(true);
      when(mockNetwork.fallbackFromMissingTargetGame()).thenReturn(true);

      tickAndAssertState(LoaderState.PLAYER_SELECT);
      verify(mockNetwork.fallbackFromMissingTargetGame()).called(1);
      verify(selector.stillFindingGame = true).called(1);

      // Once re-probe finishes and no target filter remains, buttons can appear.
      when(mockNetwork.fallbackFromMissingTargetGame()).thenReturn(false);
      tickAndAssertState(LoaderState.PLAYER_SELECT);
      verify(selector.stillFindingGame = false).called(1);
    });

    test('Signaling error transitions Loader to ERROR state', () {
      localStorage['playerName'] = 'testPlayer';
      localStorage.remove('playerSprite');
      when(mockImageIndex.playerResourcesLoaded()).thenReturn(false);
      when(mockImageIndex.finishedLoadingImages()).thenReturn(false);
      when(mockImageIndex.imagesIndexed()).thenReturn(false);
      when(mockImageIndex.loadedImages).thenReturn({});
      when(mockImageIndex.imagesLoadedString()).thenReturn('0/20');
      when(mockPeerWrapper.connectedToServer()).thenReturn(false);
      when(mockPeerWrapper.getLastError()).thenReturn(null);

      tickAndAssertState(LoaderState.WEB_RTC_INIT);

      when(mockPeerWrapper.getLastError()).thenReturn(
          'auth/permission-denied-on-the-service: Firebase: Error (auth/permission-denied-on-the-service.)');
      tickAndAssertState(LoaderState.ERROR);
      verify(mockImageIndex.loadImagesFromServer()).called(1);

      // Even with a signaling error, finishing image loading lets the user
      // continue into PLAYER_SELECT with stillFindingGame = false.
      when(mockImageIndex.playerResourcesLoaded()).thenReturn(true);
      when(mockImageIndex.finishedLoadingImages()).thenReturn(true);
      tickAndAssertState(LoaderState.PLAYER_SELECT);
      verify(selector.stillFindingGame = false).called(1);
    });

    test('Create game never reverts to stillFindingGame once shown', () {
      localStorage['playerName'] = 'testPlayer';
      localStorage.remove('playerSprite');
      when(mockImageIndex.playerResourcesLoaded()).thenReturn(true);
      when(mockImageIndex.finishedLoadingImages()).thenReturn(true);
      when(mockPeerWrapper.getLastError()).thenReturn(null);
      when(mockPeerWrapper.connectedToServer()).thenReturn(true);
      when(mockPeerWrapper.hasReceivedActiveIds()).thenReturn(true);
      when(mockNetwork.getServerConnection()).thenReturn(null);
      when(mockNetwork.fallbackFromMissingTargetGame()).thenReturn(false);

      // Initially probing peers -> stillFindingGame = true.
      when(mockNetwork.findActiveGameConnection()).thenReturn(false);
      tickAndAssertState(LoaderState.PLAYER_SELECT);
      verify(selector.stillFindingGame = true).called(1);

      // Probing completes with no server connection -> Create New Game shown.
      when(mockNetwork.findActiveGameConnection()).thenReturn(true);
      tickAndAssertState(LoaderState.PLAYER_SELECT);
      verify(selector.stillFindingGame = false).called(1);

      // Even if findActiveGameConnection later becomes false, stillFindingGame stays false.
      when(mockNetwork.findActiveGameConnection()).thenReturn(false);
      tickAndAssertState(LoaderState.PLAYER_SELECT);
      verify(selector.stillFindingGame = false).called(1);
      verifyNever(selector.stillFindingGame = true);
    });

    test('FINDING_SERVER shows WebRTC/waiting status until a connection is actually open', () {
      localStorage['playerName'] = 'testPlayer';
      when(mockImageIndex.playerResourcesLoaded()).thenReturn(true);
      when(mockImageIndex.finishedLoadingImages()).thenReturn(true);
      when(mockPeerWrapper.getLastError()).thenReturn(null);
      when(mockPeerWrapper.connectedToServer()).thenReturn(true);
      when(mockPeerWrapper.hasReceivedActiveIds()).thenReturn(true);
      when(mockPeerWrapper.connectionsExhausted()).thenReturn(true);
      when(mockNetwork.hasOpenConnection()).thenReturn(false);
      when(mockNetwork.findActiveGameConnection()).thenReturn(false);
      when(mockPeerWrapper.activeIds).thenReturn(['a', 'b']);

      // 0 connections: waiting for peers instead of "Finding game to join... 0/0".
      when(mockPeerWrapper.connections).thenReturn({});
      tickAndAssertState(LoaderState.FINDING_SERVER);
      expect(loader.currentMessage(), equals('Waiting for peers to connect...'));

      // Pending (half-open) connection: show WebRTC ICE status, not "0/1".
      final MockConnectionWrapper pendingConn = MockConnectionWrapper();
      when(pendingConn.isClosedConnection()).thenReturn(false);
      when(pendingConn.closed).thenReturn(false);
      when(pendingConn.isActiveConnection()).thenReturn(false);
      when(pendingConn.iceConnectionState).thenReturn('checking');
      when(pendingConn.usesTurn).thenReturn(false);
      when(pendingConn.isOfferer).thenReturn(true);
      when(pendingConn.negotiator).thenReturn(_TestNegotiator());
      when(mockPeerWrapper.connections).thenReturn({'a': pendingConn});

      tickAndAssertState(LoaderState.FINDING_SERVER);
      expect(loader.currentMessage(), contains('ICE checking P2P tunnels'));
      expect(loader.currentMessage(), isNot(contains('Finding game to join')));

      // Once at least one connection is open, count only open connections.
      final MockConnectionWrapper openConn = MockConnectionWrapper();
      when(openConn.isClosedConnection()).thenReturn(false);
      when(openConn.isActiveConnection()).thenReturn(true);
      when(openConn.initialPongReceived()).thenReturn(false);
      when(mockPeerWrapper.connections)
          .thenReturn({'a': pendingConn, 'c': openConn});

      tickAndAssertState(LoaderState.FINDING_SERVER);
      expect(loader.currentMessage(), equals('Finding game to join... 0/1'));
    });

    test('CONNECTING_TO_GAME times out unresponsive serverConnection and returns to FINDING_SERVER', () {
      final MockConnectionWrapper connection1 = MockConnectionWrapper();
      when(connection1.id).thenReturn('a');
      when(connection1.isValidGameConnection()).thenReturn(false);

      localStorage['playerName'] = 'playerA';
      localStorage.remove('playerSprite');
      localStorage['playerSprite'] = 'duck98.png';
      when(mockPeerWrapper.connectedToServer()).thenReturn(true);
      when(mockPeerWrapper.hasReceivedActiveIds()).thenReturn(true);
      when(mockPeerWrapper.connections).thenReturn({});
      when(mockNetwork.hasOpenConnection()).thenReturn(true);
      when(mockNetwork.safeActiveConnections()).thenReturn({'a': connection1});
      when(mockImageIndex.imagesIndexed()).thenReturn(true);
      when(mockImageIndex.finishedLoadingImages()).thenReturn(true);
      when(mockImageIndex.imageIsLoaded(ImageIndex.WORLD_IMAGE_INDEX))
          .thenReturn(false);
      when(mockNetwork.findActiveGameConnection()).thenReturn(true);
      when(mockNetwork.getServerConnection()).thenReturn(connection1);

      loader.loaderTick(0.01);
      expect(loader.currentState(), equals(LoaderState.CONNECTING_TO_GAME));

      // Still connecting before the timeout threshold.
      loader.loaderTick(Loader.CONNECTING_TO_GAME_TIMEOUT_SECONDS * 0.5);
      expect(loader.currentState(), equals(LoaderState.CONNECTING_TO_GAME));
      verifyNever(connection1.close(any));

      // Exceeding timeout closes the stuck connection and returns to FINDING_SERVER.
      expectWarningContaining('Timed out connecting to game');
      loader.loaderTick(Loader.CONNECTING_TO_GAME_TIMEOUT_SECONDS * 0.6);
      expect(loader.currentState(), equals(LoaderState.FINDING_SERVER));
      verify(connection1.close('Connecting to game timed out')).called(1);
    });

    test('CONNECTING_TO_GAME falls back to PLAYER_SELECT without throwing if playerSprite is missing', () {
      final MockConnectionWrapper connection1 = MockConnectionWrapper();
      when(connection1.id).thenReturn('a');
      when(connection1.isValidGameConnection()).thenReturn(false);

      localStorage['playerName'] = 'playerA';
      localStorage.remove('playerSprite');
      when(mockPeerWrapper.connectedToServer()).thenReturn(true);
      when(mockPeerWrapper.hasReceivedActiveIds()).thenReturn(true);
      when(mockPeerWrapper.connections).thenReturn({});
      when(mockNetwork.hasOpenConnection()).thenReturn(true);
      when(mockNetwork.safeActiveConnections()).thenReturn({'a': connection1});
      when(mockImageIndex.imagesIndexed()).thenReturn(true);
      when(mockImageIndex.playerResourcesLoaded()).thenReturn(false);
      when(mockImageIndex.finishedLoadingImages()).thenReturn(true);
      when(mockImageIndex.imageIsLoaded(ImageIndex.WORLD_IMAGE_INDEX))
          .thenReturn(false);
      when(mockNetwork.findActiveGameConnection()).thenReturn(true);
      when(mockNetwork.getServerConnection()).thenReturn(connection1);

      loader.loaderTick(0.01);

      expect(loader.currentState(), equals(LoaderState.PLAYER_SELECT));
      verifyNever(connection1.connectToGame(any, any));
    });
  });
}

class _TestNegotiator extends Fake implements Negotiator {
  @override
  IceState get iceState => IceState.GATHERING;
}
