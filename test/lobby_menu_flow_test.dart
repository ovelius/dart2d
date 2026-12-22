import 'dart:math';

import 'package:clock/clock.dart';
import 'package:dart2d/bindings/annotations.dart';
import 'package:dart2d/net/net.dart';
import 'package:dart2d/net/state_updates.pb.dart';
import 'package:dart2d/phys/vec2.dart';
import 'package:dart2d/res/sounds.dart';
import 'package:dart2d/sprites/sprites.dart';
import 'package:dart2d/util/util.dart';
import 'package:dart2d/weapons/weapon_state.dart';
import 'package:dart2d/worlds/loader.dart';
import 'package:dart2d/worlds/lobby_navigator.dart';
import 'package:dart2d/worlds/world_util.dart';
import 'package:dart2d/worlds/worm_world.dart';
import 'package:test/test.dart';
import 'package:web/web.dart';

import 'lib/test_injector.dart';
import 'lib/test_lib.dart';

void main() {
  setUpAll(() {
    configureDependencies();
  });

  setUp(() {
    logOutputForTest();
    clearEnvironment();
    testTouchSupported = true;
  });

  tearDown(() {
    clearEnvironment();
  });

  group('Lobby menu navigation and voting flows', () {
    test('PlayerSelect_PredefinesRandomNameAndSyncsNameBoxOverlay', () async {
      final String generated = generateRandomPlayerName(Random(42));
      expect(generated, isNotEmpty);
      expect(generated.contains(' '), isTrue);

      final HTMLDivElement overlay = HTMLDivElement()
        ..id = 'player-name-overlay'
        ..style.display = 'none';
      final HTMLInputElement nameInput = HTMLInputElement()
        ..id = 'player-name-input';
      final HTMLButtonElement randomBtn = HTMLButtonElement()
        ..id = 'player-name-random';
      overlay.append(nameInput);
      overlay.append(randomBtn);
      document.body!.append(overlay);
      addTearDown(() => overlay.remove());

      final WormWorld world = await createTestWorld(
        'n',
        setPlayerImage: false,
        selectMap: false,
        completeLoader: false,
      );
      final storage = getIt<LocalStorage>();
      storage.remove('playerName');
      storage.remove('playerSprite');

      final LobbyNavigator selector = LobbyNavigator(
        getIt(),
        world.network(),
        getIt(),
        world.imageIndex(),
        getIt(),
        getIt(),
        storage,
        world.localKeyState,
        getIt(),
      );

      expect(storage.containsKey('playerName'), isTrue);
      expect(storage['playerName'], isNotEmpty);
      expect(nameInput.value, equals(storage['playerName']));

      selector.frame(0.05);
      expect(overlay.style.display, equals('flex'));

      nameInput.value = 'Captain Shark';
      nameInput.dispatchEvent(Event('input'));
      expect(storage['playerName'], equals('Captain Shark'));

      randomBtn.click();
      expect(nameInput.value, isNotEmpty);
      expect(nameInput.value, isNot(equals('Captain Shark')));
      expect(storage['playerName'], equals(nameInput.value));

      nameInput.value = 'Custom Hero';
      selector.createNewGameFromPlayerSelect();
      expect(storage['playerName'], equals('Custom Hero'));
      expect(selector.playerSelected(), isTrue);
      expect(overlay.style.display, equals('none'));
    });

    test('DebugButton_InCenterLeft_TogglesF2DebugOnAndOff', () async {
      final WormWorld world = await createTestWorld('a');
      world.startAsServer('a');
      world.frameDraw(0.6);
      world.frameDraw(0.6);

      final MobileControls controls = getIt<MobileControls>();
      final Point<int> dbg = controls.buttonLocation(MobileControls.DEBUG_BUTTON);
      expect(dbg.x, lessThan(controls.width * 0.2));
      expect(dbg.y, closeTo(controls.height / 2, 2.0));
      expect(world.localKeyState.debug, isFalse);

      // Hidden/disabled when sandbox is off.
      controls.touchDown(9, dbg.x, dbg.y);
      controls.touchUp(9);
      expect(world.localKeyState.debug, isFalse);

      // Enabled when sandbox parameter is active.
      configParameters['sandbox'] = <String>['true'];
      addTearDown(() => configParameters.remove('sandbox'));
      final WormWorld sandboxWorld = await createTestWorld('b');
      sandboxWorld.startAsServer('b');
      sandboxWorld.frameDraw(0.6);
      sandboxWorld.frameDraw(0.6);

      final MobileControls sandboxControls = getIt<MobileControls>();
      final Point<int> sandboxDbg =
          sandboxControls.buttonLocation(MobileControls.DEBUG_BUTTON);
      sandboxControls.touchDown(10, sandboxDbg.x, sandboxDbg.y);
      sandboxControls.touchUp(10);
      expect(sandboxWorld.localKeyState.debug, isTrue);

      sandboxControls.touchDown(11, sandboxDbg.x, sandboxDbg.y);
      sandboxControls.touchUp(11);
      expect(sandboxWorld.localKeyState.debug, isFalse);
    });

    test('PlayerSelect_PingsAfterImagesLoad_ShowsPlayWithPlayersAndCreateNewGame',
        () async {
      expectWarningContaining('!!Loader tick took');
      final WormWorld peerHost = await createTestWorld(
        'a',
        completeLoader: false,
        initByteWorld: false,
      );
      final WormWorld joiner = await createTestWorld(
        'c',
        signalPeerOpen: false,
        setPlayerImage: false,
        selectMap: false,
        completeLoader: false,
        initByteWorld: false,
      );
      final LobbyNavigator selector = joiner.loader.lobbyNavigator;
      final double canvasCenterX = getIt<WorldCanvas>().width * 0.5;
      final MobileControls joinerControls = getIt<MobileControls>();

      // Before signaling/peers finish probing, CREATE NEW GAME and PLAY NOW! are hidden
      // while the loader probes for a game below the fighter grid.
      joiner.frameDraw(0.05);
      expect(joiner.loader.currentState(), equals(LoaderState.PLAYER_SELECT));
      expect(selector.isPlayerConfirmEnabledForTest, isFalse);
      expect(selector.playButtonRectForTest, isNull);
      expect(selector.createNewGameButtonRectForTest, isNull);
      expect(selector.playerSelected(), isFalse);

      // Connect to peer 'a' (not a commander): once probing completes with no game,
      // CREATE NEW GAME is centered and PLAY NOW! remains hidden.
      await signalOpen(joiner, <String>['a']);
      for (int i = 0; i < 4; i++) {
        peerHost.frameDraw(0.05);
        joiner.frameDraw(0.05);
      }
      expect(selector.isPlayerConfirmEnabledForTest, isFalse);
      expect(selector.playButtonRectForTest, isNull);
      expect(selector.playerConfirmSubtitleForTest, isNull);
      expect(selector.createNewGameSubtitleForTest, isNull);
      final Rectangle<double> soloCreateRect =
          selector.createNewGameButtonRectForTest!;
      expect(soloCreateRect.left + soloCreateRect.width * 0.5,
          closeTo(canvasCenterX, 1.0));

      // Once commander 'b' hosts an active game, PLAY NOW! is centered & larger while
      // CREATE NEW GAME becomes a smaller side option with "Coward!".
      final WormWorld commander = await createTestWorld('b');
      commander.startAsServer('b');
      commander.frameDraw(0.05);
      joiner.network().peer.connectTo('b');
      for (int i = 0; i < 4; i++) {
        commander.frameDraw(0.05);
        joiner.frameDraw(0.05);
      }
      expect(joiner.network().hasJoinableGame(), isTrue);
      expect(selector.isPlayerConfirmEnabledForTest, isTrue);
      expect(selector.playerConfirmLabelForTest, equals('PLAY NOW!'));
      expect(selector.playerConfirmSubtitleForTest, equals('with b'));
      expect(selector.createNewGameSubtitleForTest, equals('Coward!'));
      final Rectangle<double> playRect = selector.playButtonRectForTest!;
      final Rectangle<double> sideCreateRect =
          selector.createNewGameButtonRectForTest!;
      expect(playRect.left + playRect.width * 0.5,
          closeTo(canvasCenterX, 1.0));
      expect(sideCreateRect.left, greaterThan(playRect.right));
      expect(sideCreateRect.width, lessThan(playRect.width));
      expect(sideCreateRect.height, lessThan(playRect.height));

      // Choosing CREATE NEW GAME even when a game is found enters WORLD_SELECT as a new host.
      selector.createNewGameFromPlayerSelect();
      expect(selector.playerSelected(), isTrue);
      expect(selector.forceCreateNewGame, isTrue);
      joiner.frameDraw(0.05);
      expect(joiner.loader.currentState(), equals(LoaderState.WORLD_SELECT));

      // Top-left back arrow button is visible in WORLD_SELECT and returns to PLAYER_SELECT.
      final Rectangle<double>? backRect = selector.backButtonRectForTest;
      expect(backRect, isNotNull);
      expect(backRect!.left, lessThan(40.0));
      expect(backRect.top, lessThan(40.0));
      joinerControls.touchDown(
        0,
        (backRect.left + backRect.width * 0.5).round(),
        (backRect.top + backRect.height * 0.5).round(),
      );
      joinerControls.touchUp(0);
      expect(selector.playerSelected(), isFalse);
      expect(selector.forceCreateNewGame, isFalse);
      joiner.frameDraw(0.05);
      expect(joiner.loader.currentState(), equals(LoaderState.PLAYER_SELECT));
      expect(selector.backButtonRectForTest, isNull);
      // Ongoing game option must still be available after going back!
      expect(joiner.network().hasJoinableGame(), isTrue);
      expect(selector.playButtonRectForTest, isNotNull);
      expect(selector.playerConfirmSubtitleForTest, equals('with b'));

      // Browser back (popstate) from WORLD_SELECT also returns to PLAYER_SELECT.
      selector.createNewGameFromPlayerSelect();
      joiner.frameDraw(0.05);
      expect(joiner.loader.currentState(), equals(LoaderState.WORLD_SELECT));
      selector.handleBrowserBackForTest();
      expect(selector.playerSelected(), isFalse);
      joiner.frameDraw(0.05);
      expect(joiner.loader.currentState(), equals(LoaderState.PLAYER_SELECT));

      // Selecting Create New Game and picking a map must mint a brand-new gameUuid
      // so peers in the old game cannot trigger split-commander demotion.
      final String discoveredGameUuid =
          joiner.network().getGameState().gameStateProto.gameUuid;
      expect(discoveredGameUuid, isNotEmpty);
      selector.createNewGameFromPlayerSelect();
      joiner.frameDraw(0.05);
      expect(joiner.loader.currentState(), equals(LoaderState.WORLD_SELECT));
      selector.setSelectedMapIndexForTest(1);
      selector.maybeSelectPlayerOrMap();
      expect(joiner.network().isCommander(), isTrue);
      expect(joiner.network().getGameState().gameStateProto.gameUuid,
          isNot(equals(discoveredGameUuid)));
    });

    test('PlayerSelect_HidesStartJoinButtonsWhileImagesStillLoading_AndRevealsOnFinish',
        () async {
      final WormWorld joiner = await createTestWorld(
        'd',
        signalPeerOpen: false,
        setPlayerImage: false,
        selectMap: false,
        completeLoader: false,
        initByteWorld: false,
      );
      final LobbyNavigator selector = joiner.loader.lobbyNavigator;
      final images = joiner.imageIndex();

      // Simulate a non-player image still loading while player sprites are ready.
      final int removedId = images.loadedImages.keys.last;
      final savedImg = images.loadedImages.remove(removedId)!;
      expect(images.playerResourcesLoaded(), isTrue);
      expect(images.finishedLoadingImages(), isFalse);

      joiner.frameDraw(0.05);
      expect(joiner.loader.currentState(), equals(LoaderState.PLAYER_SELECT));
      expect(selector.playButtonRectForTest, isNull);
      expect(selector.createNewGameButtonRectForTest, isNull);

      // Confirming before images finish loading does not advance out of PLAYER_SELECT.
      selector.maybeSelectPlayerOrMap();
      expect(selector.playerSelected(), isFalse);

      // Once all images finish loading and signaling confirms no peers/games exist,
      // action buttons appear.
      images.loadedImages[removedId] = savedImg;
      expect(images.finishedLoadingImages(), isTrue);
      await signalOpen(joiner, <String>[]);
      joiner.frameDraw(0.05);
      expect(selector.createNewGameButtonRectForTest, isNotNull);
    });

    test('PlayerSelect hides Create New Game while a peer handshake is still opening', () async {
      final WormWorld host = await createTestWorld('openHost');
      host.startAsServer('host');

      final WormWorld joiner = await createTestWorld(
        'openJoiner',
        signalPeerOpen: false,
        setPlayerImage: false,
        selectMap: false,
        completeLoader: false,
        initByteWorld: false,
      );
      final LobbyNavigator selector = joiner.loader.lobbyNavigator;
      await signalOpen(joiner, <String>['openHost']);
      // Before openHost responds with GameState or pong, CREATE NEW GAME must stay
      // hidden (stillFindingGame=true) so it does not flash before PLAY NOW!.
      joiner.frameDraw(0.01);
      expect(selector.stillFindingGame, isTrue);
      expect(selector.createNewGameButtonRectForTest, isNull);
    });

    test('Desktop (non-touch) renders mute button in game and toggles sound on click', () async {
      final WormWorld world = await createTestWorld('desk1');
      world.startAsServer('desktopPlayer');
      for (int i = 0; i < 6; i++) {
        world.frameDraw(0.2);
      }

      final MobileControls controls = getIt<MobileControls>();
      controls.setTouchSupported(false);
      expect(controls.isTouchSupported, isFalse);

      // Should draw the mute button cleanly without throwing.
      controls.draw(0.016);

      final Point<int> soundPos =
          controls.buttonLocation(MobileControls.SOUND_BUTTON);
      expect(controls.sounds.soundEnabled, isTrue);
      expect(controls.handleSoundButtonClick(soundPos.x, soundPos.y), isTrue);
      expect(controls.sounds.soundEnabled, isFalse);
      expect(controls.handleSoundButtonClick(soundPos.x, soundPos.y), isTrue);
      expect(controls.sounds.soundEnabled, isTrue);

      final Point<int> scorePos =
          controls.buttonLocation(MobileControls.SCORE_BUTTON);
      expect(world.hudMessages.shouldDrawTable(), isFalse);
      expect(controls.handleSoundButtonClick(scorePos.x, scorePos.y), isTrue);
      expect(world.hudMessages.shouldDrawTable(), isTrue);
      expect(controls.handleSoundButtonClick(scorePos.x, scorePos.y), isTrue);
      expect(world.hudMessages.shouldDrawTable(), isFalse);

      expect(controls.handleSoundButtonClick(0, 0), isFalse);
      expect(controls.isTouchSupported, isFalse);
    });

    test('LobbyNavigator places ACTIVE GAMES left of PLAY NOW! and updates live on commander teardown', () async {
      final WormWorld hostA = await createTestWorld('hostA');
      final WormWorld hostB = await createTestWorld('hostB');
      hostA.startAsServer('Alice');
      hostB.startAsServer('Bob');
      hostA.frameDraw(0.01);
      hostB.frameDraw(0.01);

      final WormWorld joiner = await createTestWorld(
        'joiner1',
        setPlayerImage: false,
        selectMap: false,
        completeLoader: false,
        initByteWorld: false,
      );
      joiner.network().peer.connectTo('hostA');
      joiner.network().peer.connectTo('hostB');
      joiner.network().peer.connections['hostA']!
          .sampleLatency(const Duration(milliseconds: 20));
      joiner.network().peer.connections['hostB']!
          .sampleLatency(const Duration(milliseconds: 60));

      hostA.network().peer.connections['joiner1']!.sendSingleUpdate(
          StateUpdate()..gameState = hostA.network().gameState.gameStateProto);
      hostB.network().peer.connections['joiner1']!.sendSingleUpdate(
          StateUpdate()..gameState = hostB.network().gameState.gameStateProto);

      final LobbyNavigator selector = joiner.loader.lobbyNavigator;
      joiner.frameDraw(0.05);

      final Rectangle<double> playBtn = selector.playButtonRectForTest!;
      final Rectangle<double> createBtn = selector.createNewGameButtonRectForTest!;
      final Rectangle<double> activeBtn = selector.activeGamesButtonRectForTest!;
      expect(activeBtn.right, lessThanOrEqualTo(playBtn.left));
      expect(playBtn.right, lessThanOrEqualTo(createBtn.left));

      // Open the Active Games browser and verify back button + 2 game cards.
      selector.openActiveGamesFromPlayerSelect();
      joiner.frameDraw(0.05);
      expect(selector.browsingActiveGames, isTrue);
      expect(selector.backButtonRectForTest, isNotNull);
      expect(selector.activeGameCardRectsForTest?.length, equals(2));

      // Tear down hostA's connection -> list updates live to 1 game card.
      joiner.network().peer.connections['hostA']!.close('teardown');
      joiner.frameDraw(0.05);
      expect(selector.activeGameCardRectsForTest?.length, equals(1));

      // Selecting the remaining card exits browser and selects hostB.
      selector.selectActiveGameByIndex(0);
      expect(selector.browsingActiveGames, isFalse);
      expect(joiner.network().gameState.gameStateProto.actingCommanderId,
          equals('hostB'));
    });

    test('Quick mobile taps between 10 FPS frames still trigger Rope and Fire', () async {
      final WormWorld world = await createTestWorld('lowfps1');
      world.startAsServer('tapPlayer');
      for (int i = 0; i < 6; i++) {
        world.frameDraw(0.2);
      }

      final MobileControls controls = getIt<MobileControls>();
      controls.setTouchSupported(true);
      controls.draw(0.1);

      final LocalPlayerSprite player = world.playerSprite!;
      final WeaponState weaponState = player.weaponState!;
      final int shotsBefore = weaponState.getSelectedWeapon().shotsLeft;

      // Tap Rope (touchDown + immediate touchUp before any frameDraw runs).
      final Point<int> ropePos =
          controls.buttonLocation(MobileControls.ROPE_BUTTON);
      controls.touchDown(10, ropePos.x, ropePos.y);
      controls.touchUp(10);

      // Tap Fire (touchDown + immediate touchUp before any frameDraw runs).
      final Point<int> firePos =
          controls.buttonLocation(MobileControls.FIRE_BUTTON);
      controls.touchDown(11, firePos.x, firePos.y);
      controls.touchUp(11);

      // Advance a single 10 FPS frame (0.1s). Both Rope and Fire must trigger.
      world.frameDraw(0.1);

      expect(player.rope, isNotNull,
          reason: 'Quick Rope tap between 10 FPS frames must still fire rope');
      expect(weaponState.getSelectedWeapon().shotsLeft, lessThan(shotsBefore),
          reason: 'Quick Fire tap between 10 FPS frames must still fire');

      // Latch must be consumed after the frame so a second 10 FPS frame does
      // not keep firing without a new touch.
      final int shotsAfterFirstFrame = weaponState.getSelectedWeapon().shotsLeft;
      world.frameDraw(0.1);
      expect(weaponState.getSelectedWeapon().shotsLeft,
          equals(shotsAfterFirstFrame));
    });

    test('Emoji picker, send, action-button close, local HUD+bubble, and cooldown',
        () async {
      final WormWorld worldA = await createTestWorld('a');
      worldA.startAsServer('Alice');
      worldA.frameDraw(0.6);
      worldA.frameDraw(0.6);

      final MobileControls controlsA = worldA.mobileControls;
      controlsA.setTouchSupported(true);
      controlsA.draw(0.016);

      // 1. Tapping picker opens the emoji wheel; tapping FIRE closes it.
      final Point<int> pickerPos =
          controlsA.buttonLocation(MobileControls.EMOJI_PICKER_BUTTON);
      expect(controlsA.emojiWheelOpen, isFalse);
      controlsA.touchDown(20, pickerPos.x, pickerPos.y);
      controlsA.touchUp(20);
      expect(controlsA.emojiWheelOpen, isTrue);

      final Point<int> firePos =
          controlsA.buttonLocation(MobileControls.FIRE_BUTTON);
      controlsA.touchDown(21, firePos.x, firePos.y);
      controlsA.touchUp(21);
      expect(controlsA.emojiWheelOpen, isFalse);

      // 2. Re-open picker, pick 🔥 (index 1), then tap SEND.
      controlsA.touchDown(20, pickerPos.x, pickerPos.y);
      controlsA.touchUp(20);
      expect(controlsA.emojiWheelOpen, isTrue);
      final Point<int> fireEmojiPos = controlsA.emojiWheelItemPosition(1);
      controlsA.touchDown(20, fireEmojiPos.x, fireEmojiPos.y);
      controlsA.touchUp(20);
      expect(controlsA.emojiWheelOpen, isFalse);
      expect(controlsA.selectedEmoji, equals(REACTION_EMOJIS[1]));

      final Point<int> sendPos =
          controlsA.buttonLocation(MobileControls.EMOJI_SEND_BUTTON);
      controlsA.touchDown(22, sendPos.x, sendPos.y);
      controlsA.touchUp(22);

      // Local HUD + sprite speech bubble must show 🔥.
      expect(worldA.playerSprite!.activeEmoji, equals(REACTION_EMOJIS[1]));
      expect(worldA.playerSprite!.emojiRemaining, greaterThan(0.0));
      expect(worldA.hudMessages.messages.any((m) => m.message == 'Alice: 🔥'),
          isTrue);

      // Draw speech bubble on canvas cleanly, then let timer expire.
      worldA.playerSprite!.draw(FakeCanvas().context2D, false);
      worldA.frameDraw(3.0);
      expect(worldA.playerSprite!.activeEmoji, isNull);

      // 3. Sender cooldown blocks immediate second tap.
      expect(controlsA.emojiCooldownFraction(), greaterThan(0.0));
      controlsA.touchDown(23, sendPos.x, sendPos.y);
      controlsA.touchUp(23);
      expect(
          worldA.hudMessages.messages
              .where((m) => m.message == 'Alice: 🔥')
              .length,
          equals(1));
    });

    test('Emoji picker supports drag-to-select from picker button', () async {
      final WormWorld worldA = await createTestWorld('a');
      worldA.startAsServer('Alice');
      worldA.frameDraw(0.6);
      worldA.frameDraw(0.6);

      final MobileControls controlsA = worldA.mobileControls;
      controlsA.setTouchSupported(true);
      controlsA.draw(0.016);

      final Point<int> pickerPos =
          controlsA.buttonLocation(MobileControls.EMOJI_PICKER_BUTTON);
      final Point<int> targetEmojiPos = controlsA.emojiWheelItemPosition(5);

      // Press picker button, drag onto index 5, verify hover, then release to select.
      controlsA.touchDown(30, pickerPos.x, pickerPos.y);
      expect(controlsA.emojiWheelOpen, isTrue);
      controlsA.touchMove(30, targetEmojiPos.x, targetEmojiPos.y);
      expect(controlsA.emojiWheelOpen, isTrue);
      expect(controlsA.emojiPickerDragHoveredIdx, equals(5));
      controlsA.draw(0.016);
      controlsA.touchUp(30);
      expect(controlsA.emojiWheelOpen, isFalse);
      expect(controlsA.selectedEmoji, equals(REACTION_EMOJIS[5]));
      expect(controlsA.emojiPickerDragHoveredIdx, isNull);

      // Drag onto a cell, then drag outside before release -> cancels & closes.
      final Point<int> otherEmojiPos = controlsA.emojiWheelItemPosition(2);
      controlsA.touchDown(31, pickerPos.x, pickerPos.y);
      controlsA.touchMove(31, otherEmojiPos.x, otherEmojiPos.y);
      expect(controlsA.emojiPickerDragHoveredIdx, equals(2));
      controlsA.touchMove(31, 0, 0);
      expect(controlsA.emojiPickerDragHoveredIdx, isNull);
      controlsA.touchUp(31);
      expect(controlsA.emojiWheelOpen, isFalse);
      expect(controlsA.selectedEmoji, equals(REACTION_EMOJIS[5]));
    });

    test('In-game chat bar submit displays speech bubble locally and on remote clients', () async {
      logConnectionData = false;
      throwIfLoggingUnexpected = false;
      addTearDown(() => throwIfLoggingUnexpected = true);
      final WormWorld worldA = await createTestWorld('a');
      final WormWorld worldB = await createTestWorld('b');
      worldA.startAsServer('Alice');
      worldB.connectTo('a', 'Bob');
      for (int i = 0; i < 12; i++) {
        worldA.frameDraw(0.1);
        worldB.frameDraw(0.1);
      }

      // Submit chat from Alice via MobileControls.submitChat.
      expect(worldA.mobileControls.submitChat('  hello world!  '), isTrue);
      // Cooldown blocks immediate second submit.
      expect(worldA.mobileControls.submitChat('spam'), isFalse);

      expect(worldA.playerSprite!.activeChatText, equals('hello world!'));
      expect(worldA.playerSprite!.emojiRemaining, greaterThan(0.0));
      expect(
        worldA.hudMessages.messages.any((m) => m.message == 'Alice: hello world!'),
        isTrue,
      );

      // Pump network so Bob receives the userMessage and displays Alice's speech bubble.
      for (int i = 0; i < 12; i++) {
        worldA.frameDraw(0.1);
        worldB.frameDraw(0.1);
      }
      final int aliceSpriteId = worldA.playerSprite!.networkId!;
      final LocalPlayerSprite aliceOnB =
          worldB.spriteIndex[aliceSpriteId]! as LocalPlayerSprite;
      expect(aliceOnB.activeChatText, equals('hello world!'));
      expect(aliceOnB.emojiRemaining, greaterThan(0.0));
      expect(
        worldB.hudMessages.messages.any((m) => m.message == 'Alice: hello world!'),
        isTrue,
      );

      // Draw Bob's view of Alice's speech bubble cleanly.
      final FakeCanvas canvas = FakeCanvas();
      aliceOnB.draw(canvas.context2D, false);

      // System notices without a matching player name must not trigger chat bubbles.
      worldB.network().sendMessage('System: not a player');
      for (int i = 0; i < 4; i++) {
        worldA.frameDraw(0.1);
        worldB.frameDraw(0.1);
      }
      expect(worldA.playerSprite!.activeChatText, equals('hello world!'));
    });

    test('Holding upper-right network status pill shows details on mobile and release hides it', () async {
      final WormWorld worldA = await createTestWorld('a');
      worldA.startAsServer('Alice');
      worldA.frameDraw(0.6);

      HudMessages.resetPillInteractionState();
      final FakeCanvas canvas = FakeCanvas();
      HudMessages.drawNetworkStatusPill(
        canvas.context2D,
        worldA.network(),
        800.0,
      );
      final Rectangle<double>? pillRect = HudMessages.lastPillRect;
      expect(pillRect, isNotNull);
      expect(HudMessages.isPillDetailsVisible, isFalse);

      // Pressing/holding the pill shows details; releasing hides them.
      final Point<double> pillCenter = Point<double>(
        pillRect!.left + pillRect.width * 0.5,
        pillRect.top + pillRect.height * 0.5,
      );
      expect(HudMessages.handlePillTouchDown(99, pillCenter), isTrue);
      expect(HudMessages.isPillDetailsVisible, isTrue);
      HudMessages.drawNetworkStatusPill(
        canvas.context2D,
        worldA.network(),
        800.0,
      );

      HudMessages.handlePillTouchUp(99);
      expect(HudMessages.isPillDetailsVisible, isFalse);

      // Touching elsewhere does not activate the pill.
      expect(HudMessages.handlePillTouchDown(100, const Point<double>(10, 10)),
          isFalse);
      expect(HudMessages.isPillDetailsVisible, isFalse);
    });

    test('Win screen stays open without timer until Continue button is pressed', () async {
      final WormWorld worldA = await createTestWorld('a');
      worldA.startAsServer('Alice');
      worldA.frameDraw(0.2);

      // Declare Alice winner -> match ends.
      final PlayerInfoProto winnerInfo = worldA.playerSprite!.info;
      winnerInfo.score = worldA.config().getInt(ConfigParam.MAX_FRAGS);
      worldA.checkWinner(winnerInfo);
      expect(worldA.network().getGameState().hasWinner(), isTrue);

      // Advancing for 20+ seconds must NOT auto-exit the win screen.
      for (int i = 0; i < 25; i++) {
        worldA.frameDraw(1.0);
      }
      expect(worldA.winScreenActive, isTrue);
      expect(worldA.network().getGameState().hasWinner(), isTrue);

      // Tapping outside Continue button keeps win screen open.
      worldA.mobileControls.touchDown(50, 10, 10);
      worldA.mobileControls.touchUp(50);
      expect(worldA.winScreenActive, isTrue);

      // Tapping Continue button exits win screen and resets to PLAYER_SELECT.
      final Rectangle<double> btn =
          winContinueButtonRect(worldA.width().toInt(), worldA.height().toInt());
      worldA.mobileControls.touchDown(
        51,
        (btn.left + btn.width * 0.5).round(),
        (btn.top + btn.height * 0.5).round(),
      );
      worldA.mobileControls.touchUp(51);
      expect(worldA.winScreenActive, isFalse);
      expect(worldA.network().getGameState().hasWinner(), isFalse);
      expect(worldA.loader.currentState(), equals(LoaderState.PLAYER_SELECT));
    });

    test('Multiplayer win screen Continue removes leaving client from commander and returns cleanly to player select', () async {
      logConnectionData = false;
      throwIfLoggingUnexpected = false;
      addTearDown(() => throwIfLoggingUnexpected = true);

      final WormWorld worldA = await createTestWorld('a');
      final WormWorld worldB = await createTestWorld('b');
      worldA.startAsServer('Alice');
      worldB.connectTo('a', 'Bob');
      for (int i = 0; i < 12; i++) {
        worldA.frameDraw(0.1);
        worldB.frameDraw(0.1);
      }
      expect(worldA.network().gameState.playerInfoByConnectionId('b'), isNotNull);

      // Declare Alice winner -> both worlds enter the win screen.
      final PlayerInfoProto winnerInfo = worldA.playerSprite!.info;
      winnerInfo.score = worldA.config().getInt(ConfigParam.MAX_FRAGS);
      worldA.checkWinner(winnerInfo);
      for (int i = 0; i < 4; i++) {
        worldA.frameDraw(0.1);
        worldB.frameDraw(0.1);
      }
      expect(worldA.winScreenActive, isTrue);
      expect(worldB.winScreenActive, isTrue);

      // Simulate signaling server disconnect after 10s of stable commander.
      worldB.network().peer.disconnect();
      expect(worldB.network().peer.connectedToServer(), isFalse);

      // Client Bob presses Continue first -> leaves cleanly, reconnects to signaling,
      // and is removed from Alice's gameState.
      final Rectangle<double> btnB =
          winContinueButtonRect(worldB.width().toInt(), worldB.height().toInt());
      worldB.mobileControls.touchDown(
        60,
        (btnB.left + btnB.width * 0.5).round(),
        (btnB.top + btnB.height * 0.5).round(),
      );
      worldB.mobileControls.touchUp(60);
      expect(worldB.network().peer.connectedToServer(), isTrue);
      for (int i = 0; i < 4; i++) {
        worldA.frameDraw(0.1);
        worldB.frameDraw(0.1);
      }
      expect(worldB.winScreenActive, isFalse);
      expect(worldB.loader.currentState(), equals(LoaderState.PLAYER_SELECT));
      expect(worldA.winScreenActive, isTrue);
      expect(worldA.network().gameState.playerInfoByConnectionId('b'), isNull);

      // Commander Alice presses Continue -> returns cleanly to PLAYER_SELECT.
      final Rectangle<double> btnA =
          winContinueButtonRect(worldA.width().toInt(), worldA.height().toInt());
      worldA.mobileControls.touchDown(
        61,
        (btnA.left + btnA.width * 0.5).round(),
        (btnA.top + btnA.height * 0.5).round(),
      );
      worldA.mobileControls.touchUp(61);
      expect(worldA.winScreenActive, isFalse);
      expect(worldA.loader.currentState(), equals(LoaderState.PLAYER_SELECT));
    });

    test('Bot automatically continues from win screen when peer presses Continue',
        () async {
      logConnectionData = false;
      throwIfLoggingUnexpected = false;
      addTearDown(() => throwIfLoggingUnexpected = true);

      final WormWorld worldA = await createTestWorld('a');
      configParameters = {'bot': ['BotB']};
      addTearDown(() => configParameters = {});
      final WormWorld botB = await createTestWorld('b');
      configParameters = {};
      worldA.startAsServer('Alice');
      botB.connectTo('a', 'BotB');

      for (int i = 0; i < 12; i++) {
        worldA.frameDraw(0.1);
        botB.frameDraw(0.1);
      }

      // End the match so both peers show the win screen.
      final PlayerInfoProto winnerInfo = worldA.playerSprite!.info;
      winnerInfo.score = worldA.config().getInt(ConfigParam.MAX_FRAGS);
      worldA.checkWinner(winnerInfo);
      for (int i = 0; i < 4; i++) {
        worldA.frameDraw(0.1);
        botB.frameDraw(0.1);
      }
      expect(worldA.winScreenActive, isTrue);
      expect(botB.winScreenActive, isTrue);

      // Human player A presses Continue -> botB receives leaveEndedMatch and
      // automatically leaves the win screen too.
      final Rectangle<double> btnA =
          winContinueButtonRect(worldA.width().toInt(), worldA.height().toInt());
      worldA.mobileControls.touchDown(
        62,
        (btnA.left + btnA.width * 0.5).round(),
        (btnA.top + btnA.height * 0.5).round(),
      );
      worldA.mobileControls.touchUp(62);
      expect(worldA.winScreenActive, isFalse);
      expect(botB.winScreenActive, isFalse);
      expect(botB.loader.currentState(), equals(LoaderState.PLAYER_SELECT));
    });

    test('Autobot auto-continues from win screen and selects a random world',
        () async {
      expectWarningContaining('!!Loader tick took');
      configParameters = {'bot': ['AutoBot'], 'autobot': ['true']};
      addTearDown(() => configParameters = {});
      final WormWorld bot = await createTestWorld('a');
      configParameters = {};
      bot.startAsServer('AutoBot');

      // End the match so the autobot enters the win screen.
      final PlayerInfoProto winnerInfo = bot.playerSprite!.info;
      winnerInfo.score = bot.config().getInt(ConfigParam.MAX_FRAGS);
      bot.checkWinner(winnerInfo);
      bot.frameDraw(0.1);
      expect(bot.winScreenActive, isTrue);

      // Advancing past AUTOBOT_WIN_CONTINUE_DELAY_SECONDS auto-presses Continue
      // and transitions through world selection into a new world.
      for (int i = 0; i < 20; i++) {
        bot.frameDraw(0.1);
      }
      expect(bot.winScreenActive, isFalse);
      expect(bot.loader.lobbyNavigator.selectedWorldName, isNotNull);
    });

    test('clearAllKeys releases stuck scoreboard modifier keys and latches',
        () async {
      final WormWorld world = await createTestWorld('a');
      world.startAsServer('Tester');

      world.localKeyState.onKeyDown(KeyCodeDart.ALT);
      world.localKeyState.onKeyDown(KeyCodeDart.SHIFT);
      expect(world.hudMessages.shouldDrawTable(), isTrue);
      expect(world.localKeyState.keyDownOrLatched(KeyCodeDart.SHIFT), isTrue);

      world.localKeyState.clearAllKeys();
      expect(world.hudMessages.shouldDrawTable(), isFalse);
      expect(world.localKeyState.keyIsDown(KeyCodeDart.ALT), isFalse);
      expect(world.localKeyState.keyDownOrLatched(KeyCodeDart.SHIFT), isFalse);
    });

    test('WorldSelect majority voting blocks drop-in until majority agrees',
        () async {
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
      await signalOpen(worldB, <String>['a']);
      for (int i = 0; i < 4; i++) {
        worldA.frameDraw(0.05);
        worldB.frameDraw(0.05);
      }

      // Only A is in WORLD_SELECT while B is still in PLAYER_SELECT -> B does not count.
      worldA.loader.lobbyNavigator.maybeSelectPlayerOrMap();
      for (int i = 0; i < 6; i++) {
        worldA.frameDraw(0.05);
        worldB.frameDraw(0.05);
      }
      expect(worldA.loader.lobbyNavigator.selectedWorldVoteStatus().total,
          equals(1));
      expect(
          worldA.loader.lobbyNavigator
              .selectedWorldVoteStatus()
              .hasMajority,
          isTrue);

      // Now B also enters WORLD_SELECT and picks a different map.
      worldB.loader.lobbyNavigator.maybeSelectPlayerOrMap();
      worldA.loader.lobbyNavigator.setSelectedMapIndexForTest(0);
      worldB.loader.lobbyNavigator.setSelectedMapIndexForTest(1);
      for (int i = 0; i < 10; i++) {
        worldA.frameDraw(0.05);
        worldB.frameDraw(0.05);
      }

      final statusSplit =
          worldA.loader.lobbyNavigator.selectedWorldVoteStatus();
      expect(statusSplit.total, equals(2));
      expect(statusSplit.votes, equals(1));
      expect(statusSplit.needed, equals(2));
      expect(statusSplit.hasMajority, isFalse);

      // Clicking Drop In without majority must not select/start the world.
      worldA.loader.lobbyNavigator.maybeSelectPlayerOrMap();
      expect(worldA.loader.lobbyNavigator.selectedWorldName, isNull);

      // Peer B switches to map 0 -> 2/2 majority reached -> Drop In succeeds.
      worldB.loader.lobbyNavigator.setSelectedMapIndexForTest(0);
      for (int i = 0; i < 10; i++) {
        worldA.frameDraw(0.05);
        worldB.frameDraw(0.05);
      }

      final statusAgreed =
          worldA.loader.lobbyNavigator.selectedWorldVoteStatus();
      expect(statusAgreed.votes, equals(2));
      expect(statusAgreed.hasMajority, isTrue);

      worldA.loader.lobbyNavigator.maybeSelectPlayerOrMap();
      expect(worldA.loader.lobbyNavigator.selectedWorldName, isNotNull);
    });

    test('WorldSelect keeps separate votes for peers with the same playerName',
        () async {
      final storage = getIt<LocalStorage>();
      storage['playerName'] = 'Anna2';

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
      await signalOpen(worldB, <String>['a']);
      await signalOpen(worldC, <String>['a', 'b']);
      for (int i = 0; i < 4; i++) {
        worldA.frameDraw(0.05);
        worldB.frameDraw(0.05);
        worldC.frameDraw(0.05);
      }

      // All three enter WORLD_SELECT with the exact same playerName ('Anna2').
      worldA.loader.lobbyNavigator.maybeSelectPlayerOrMap();
      worldB.loader.lobbyNavigator.maybeSelectPlayerOrMap();
      worldC.loader.lobbyNavigator.maybeSelectPlayerOrMap();
      worldA.loader.lobbyNavigator.setSelectedMapIndexForTest(0);
      worldB.loader.lobbyNavigator.setSelectedMapIndexForTest(0);
      worldC.loader.lobbyNavigator.setSelectedMapIndexForTest(1);
      for (int i = 0; i < 10; i++) {
        worldA.frameDraw(0.05);
        worldB.frameDraw(0.05);
        worldC.frameDraw(0.05);
      }

      final statusMap0 =
          worldA.loader.lobbyNavigator.selectedWorldVoteStatus();
      expect(statusMap0.total, equals(3));
      expect(statusMap0.votes, equals(2));
      expect(statusMap0.needed, equals(2));
      expect(statusMap0.hasMajority, isTrue);

      // Switching A to map 2 leaves B on 0 and C on 1 without colliding.
      worldA.loader.lobbyNavigator.setSelectedMapIndexForTest(2);
      final statusMap2 =
          worldA.loader.lobbyNavigator.selectedWorldVoteStatus();
      expect(statusMap2.total, equals(3));
      expect(statusMap2.votes, equals(1));
      expect(statusMap2.hasMajority, isFalse);
    });

    test('WorldSelect drops peer vote on Back and after 1500ms stale timeout',
        () async {
      DateTime fakeNow = DateTime(2026, 1, 1, 12, 0, 0);
      await withClock(Clock(() => fakeNow), () async {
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
        await signalOpen(worldB, <String>['a']);
        for (int i = 0; i < 4; i++) {
          fakeNow = fakeNow.add(const Duration(milliseconds: 50));
          worldA.frameDraw(0.05);
          worldB.frameDraw(0.05);
        }

        worldA.loader.lobbyNavigator.maybeSelectPlayerOrMap();
        worldB.loader.lobbyNavigator.maybeSelectPlayerOrMap();
        worldA.loader.lobbyNavigator.setSelectedMapIndexForTest(0);
        worldB.loader.lobbyNavigator.setSelectedMapIndexForTest(1);
        for (int i = 0; i < 10; i++) {
          fakeNow = fakeNow.add(const Duration(milliseconds: 50));
          worldA.frameDraw(0.05);
          worldB.frameDraw(0.05);
        }
        expect(worldA.loader.lobbyNavigator.selectedWorldVoteStatus().total,
            equals(2));
        expect(
            worldA.loader.lobbyNavigator
                .selectedWorldVoteStatus()
                .hasMajority,
            isFalse);

        // Peer B presses Back -> immediately removed from world-select votes.
        worldB.loader.lobbyNavigator.goBackToPlayerSelect();
        for (int i = 0; i < 6; i++) {
          fakeNow = fakeNow.add(const Duration(milliseconds: 50));
          worldB.frameDraw(0.05);
          worldA.frameDraw(0.05);
        }
        expect(worldA.loader.lobbyNavigator.selectedWorldVoteStatus().total,
            equals(1));
        expect(
            worldA.loader.lobbyNavigator
                .selectedWorldVoteStatus()
                .hasMajority,
            isTrue);

        // Peer B re-enters WORLD_SELECT on map 1, then stops heartbeating.
        worldB.loader.lobbyNavigator.maybeSelectPlayerOrMap();
        worldB.loader.lobbyNavigator.setSelectedMapIndexForTest(1);
        for (int i = 0; i < 6; i++) {
          fakeNow = fakeNow.add(const Duration(milliseconds: 50));
          worldB.frameDraw(0.05);
          worldA.frameDraw(0.05);
        }
        expect(worldA.loader.lobbyNavigator.selectedWorldVoteStatus().total,
            equals(2));

        fakeNow = fakeNow.add(const Duration(milliseconds: 1600));
        expect(worldA.loader.lobbyNavigator.selectedWorldVoteStatus().total,
            equals(1));
        expect(
            worldA.loader.lobbyNavigator
                .selectedWorldVoteStatus()
                .hasMajority,
            isTrue);
      });
    });

    test('WorldSelect 3-player majority blocks at 1/3 and allows drop-in at 2/3',
        () async {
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
      await signalOpen(worldB, <String>['a']);
      await signalOpen(worldC, <String>['a', 'b']);
      for (int i = 0; i < 4; i++) {
        worldA.frameDraw(0.05);
        worldB.frameDraw(0.05);
        worldC.frameDraw(0.05);
      }

      worldA.loader.lobbyNavigator.maybeSelectPlayerOrMap();
      worldB.loader.lobbyNavigator.maybeSelectPlayerOrMap();
      worldC.loader.lobbyNavigator.maybeSelectPlayerOrMap();
      worldA.loader.lobbyNavigator.setSelectedMapIndexForTest(0);
      worldB.loader.lobbyNavigator.setSelectedMapIndexForTest(1);
      worldC.loader.lobbyNavigator.setSelectedMapIndexForTest(2);
      for (int i = 0; i < 10; i++) {
        worldA.frameDraw(0.05);
        worldB.frameDraw(0.05);
        worldC.frameDraw(0.05);
      }

      final status1of3 =
          worldA.loader.lobbyNavigator.selectedWorldVoteStatus();
      expect(status1of3.total, equals(3));
      expect(status1of3.votes, equals(1));
      expect(status1of3.needed, equals(2));
      expect(status1of3.hasMajority, isFalse);

      worldA.loader.lobbyNavigator.maybeSelectPlayerOrMap();
      expect(worldA.loader.lobbyNavigator.selectedWorldName, isNull);

      // B agrees on map 0 -> 2/3 majority reached -> Drop In succeeds.
      worldB.loader.lobbyNavigator.setSelectedMapIndexForTest(0);
      for (int i = 0; i < 10; i++) {
        worldA.frameDraw(0.05);
        worldB.frameDraw(0.05);
        worldC.frameDraw(0.05);
      }

      final status2of3 =
          worldA.loader.lobbyNavigator.selectedWorldVoteStatus();
      expect(status2of3.total, equals(3));
      expect(status2of3.votes, equals(2));
      expect(status2of3.needed, equals(2));
      expect(status2of3.hasMajority, isTrue);

      worldA.loader.lobbyNavigator.maybeSelectPlayerOrMap();
      expect(worldA.loader.lobbyNavigator.selectedWorldName, isNotNull);
    });

    test('Bot automatically votes for the majority selected world', () async {
      expectWarningContaining('!!Loader tick took');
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

      configParameters['bot'] = <String>['Anna2'];
      addTearDown(() => configParameters.remove('bot'));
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
      await signalOpen(worldB, <String>['a']);
      for (int i = 0; i < 4; i++) {
        worldA.frameDraw(0.05);
        worldB.frameDraw(0.05);
      }

      // Human A enters WORLD_SELECT and selects map 3; bot B automatically matches.
      worldA.loader.lobbyNavigator.maybeSelectPlayerOrMap();
      worldA.loader.lobbyNavigator.setSelectedMapIndexForTest(3);
      for (int i = 0; i < 12; i++) {
        worldA.frameDraw(0.05);
        worldB.frameDraw(0.05);
      }

      final statusMap3 =
          worldA.loader.lobbyNavigator.selectedWorldVoteStatus();
      expect(statusMap3.total, equals(2));
      expect(statusMap3.votes, equals(2));
      expect(statusMap3.hasMajority, isTrue);

      // Human A switches to map 5 -> bot B follows automatically.
      worldA.loader.lobbyNavigator.setSelectedMapIndexForTest(5);
      for (int i = 0; i < 12; i++) {
        worldA.frameDraw(0.05);
        worldB.frameDraw(0.05);
      }

      final statusMap5 =
          worldA.loader.lobbyNavigator.selectedWorldVoteStatus();
      expect(statusMap5.total, equals(2));
      expect(statusMap5.votes, equals(2));
      expect(statusMap5.hasMajority, isTrue);

      worldA.loader.lobbyNavigator.maybeSelectPlayerOrMap();
      expect(worldA.loader.lobbyNavigator.selectedWorldName, isNotNull);
    });

    test('findActiveGameConnection keeps WORLD_SELECT peers when unprobed peer has no active game', () async {
      final WormWorld worldB = await createTestWorld(
        'b',
        signalPeerOpen: true,
        setPlayer: true,
        setPlayerImage: true,
        selectMap: false,
        completeLoader: false,
        loadImages: true,
        initByteWorld: false,
      );
      final WormWorld worldC = await createTestWorld(
        'c',
        signalPeerOpen: false,
        setPlayer: true,
        setPlayerImage: true,
        selectMap: false,
        completeLoader: false,
        loadImages: true,
        initByteWorld: false,
      );
      final WormWorld worldD = await createTestWorld(
        'd',
        signalPeerOpen: false,
        setPlayer: true,
        setPlayerImage: true,
        selectMap: false,
        completeLoader: false,
        loadImages: true,
        initByteWorld: false,
      );
      final WormWorld worldE = await createTestWorld(
        'e',
        signalPeerOpen: false,
        setPlayer: true,
        setPlayerImage: true,
        selectMap: false,
        completeLoader: false,
        loadImages: true,
        initByteWorld: false,
      );
      await signalOpen(worldC, <String>['b']);
      await signalOpen(worldD, <String>['b', 'c']);
      await signalOpen(worldE, <String>['b', 'c', 'd']);

      final WormWorld worldA = await createTestWorld(
        'a',
        signalPeerOpen: false,
        setPlayer: true,
        setPlayerImage: false,
        selectMap: false,
        completeLoader: false,
        loadImages: true,
        initByteWorld: false,
      );
      // Include a 5th unprobed non-game peer 'z' alongside the 4 WORLD_SELECT peers.
      await signalOpen(worldA, <String>['b', 'c', 'd', 'e', 'z']);
      expect(worldA.network().peer.hasMaxAutoConnections(), isTrue);
      expect(worldA.network().peer.hasUnprobedPeers(), isTrue);
      expect(worldA.network().peer.hasUnprobedGamePeer(), isFalse);

      for (int i = 0; i < 12; i++) {
        worldB.frameDraw(0.05);
        worldC.frameDraw(0.05);
        worldD.frameDraw(0.05);
        worldE.frameDraw(0.05);
        worldA.frameDraw(0.05);
      }

      // All 4 WORLD_SELECT peers must stay connected to 'a'.
      expect(worldA.network().safeActiveConnections().keys,
          containsAll(<String>['b', 'c', 'd', 'e']));
    });

    test('PeerGameInfo JSON round-trip and autoConnect skips full lobbies',
        () async {
      final PeerGameInfo info = PeerGameInfo(
        gameId: 'lobby-123',
        mapName: '',
        protocolVersion: GameState.PROTOCOL_VERSION,
        playerCount: 4,
        inLobby: true,
      );
      final Map<String, dynamic> json = info.toJson();
      final PeerGameInfo? decoded = PeerGameInfo.fromJson(json);
      expect(decoded, isNotNull);
      expect(decoded!.gameId, equals('lobby-123'));
      expect(decoded.playerCount, equals(4));
      expect(decoded.inLobby, isTrue);

      final PeerGameInfo? legacyDecoded =
          PeerGameInfo.fromJson(<String, dynamic>{
        'gameId': 'legacy-1',
        'mapName': 'map1',
        'protocolVersion': GameState.PROTOCOL_VERSION,
      });
      expect(legacyDecoded, isNotNull);
      expect(legacyDecoded!.playerCount, equals(1));
      expect(legacyDecoded.inLobby, isFalse);

      await createTestWorld('fullLobby');
      await createTestWorld('openLobby');
      await createTestWorld('activeGame');
      final WormWorld joiner = await createTestWorld(
        'joinerSkip',
        signalPeerOpen: false,
        setPlayer: false,
        setPlayerImage: false,
        selectMap: false,
        completeLoader: false,
        initByteWorld: false,
      );
      final TestServerChannel channel =
          joiner.network().peer.serverChannel as TestServerChannel;
      channel.peerGameInfoMap['fullLobby'] = PeerGameInfo(
        gameId: 'u-full',
        mapName: '',
        protocolVersion: GameState.PROTOCOL_VERSION,
        playerCount: GameState.maxPlayers,
        inLobby: true,
      );
      channel.peerGameInfoMap['openLobby'] = PeerGameInfo(
        gameId: 'u-open',
        mapName: '',
        protocolVersion: GameState.PROTOCOL_VERSION,
        playerCount: 2,
        inLobby: true,
      );
      channel.peerGameInfoMap['activeGame'] = PeerGameInfo(
        gameId: 'u-active',
        mapName: 'gen:volcano:1',
        protocolVersion: GameState.PROTOCOL_VERSION,
        playerCount: 2,
        inLobby: false,
      );

      await channel.sendOpenMessage(<String>['fullLobby', 'openLobby', 'activeGame']);
      await Future<void>.delayed(Duration.zero);

      final PeerWrapper peer = joiner.network().peer;
      expect(peer.connections.containsKey('fullLobby'), isFalse);
      expect(peer.connections.containsKey('activeGame'), isTrue);
      expect(peer.connections.containsKey('openLobby'), isTrue);
    });

    test('Simultaneous Lobby Commanders resolve via commanderIdOutranks and CREATE GAME stays isolated',
        () async {
      final WormWorld worldA = await createTestWorld(
        'a',
        signalPeerOpen: false,
        setPlayer: true,
        setPlayerImage: true,
        selectMap: false,
        completeLoader: false,
        loadImages: true,
        initByteWorld: false,
      );
      final WormWorld worldB = await createTestWorld(
        'b',
        signalPeerOpen: false,
        setPlayer: true,
        setPlayerImage: true,
        selectMap: false,
        completeLoader: false,
        loadImages: true,
        initByteWorld: false,
      );

      // Both enter WORLD_SELECT independently -> both start as Lobby Commander.
      await signalOpen(worldA, <String>[]);
      await signalOpen(worldB, <String>[]);
      for (int i = 0; i < 4; i++) {
        worldA.frameDraw(0.05);
        worldB.frameDraw(0.05);
      }
      expect(worldA.loader.lobbyNavigator.isLobbyCommander, isTrue);
      expect(worldB.loader.lobbyNavigator.isLobbyCommander, isTrue);

      // Now connect B -> A and advance frames.
      worldB.network().peer.connectTo('a');
      for (int i = 0; i < 12; i++) {
        worldA.frameDraw(0.05);
        worldB.frameDraw(0.05);
      }

      // 'a' outranks 'b', so both converge on 'a' as Lobby Commander and share lobbyUuid.
      expect(commanderIdOutranks('a', 'b'), isTrue);
      expect(worldA.loader.lobbyNavigator.lobbyCommanderId, equals('a'));
      expect(worldB.loader.lobbyNavigator.lobbyCommanderId, equals('a'));
      expect(worldB.loader.lobbyNavigator.lobbyUuid,
          equals(worldA.loader.lobbyNavigator.lobbyUuid));
      expect(worldA.loader.lobbyNavigator.lobbyMemberIds,
          containsAll(<String>['a', 'b']));

      // Peer C clicks CREATE GAME while a fresh host H is a joinable host -> C stays isolated.
      final WormWorld worldHost = await createTestWorld('h');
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
      worldHost.startAsServer('HostH');
      await signalOpen(worldC, <String>[]);
      worldC.network().peer.connectTo('h');
      for (int i = 0; i < 4; i++) {
        worldHost.frameDraw(0.05);
        worldC.frameDraw(0.05);
      }
      worldC.loader.lobbyNavigator.createNewGameFromPlayerSelect();
      for (int i = 0; i < 6; i++) {
        worldC.frameDraw(0.05);
      }
      expect(worldC.loader.lobbyNavigator.forceCreateNewGame, isTrue);
      expect(worldC.loader.lobbyNavigator.isLobbyCommander, isTrue);
      expect(worldC.loader.lobbyNavigator.lobbyCommanderId, equals('c'));
    });

    test('In-lobby mesh relays signaling over Lobby Commander and fails over when commander leaves',
        () async {
      final WormWorld worldA = await createTestWorld(
        'a',
        signalPeerOpen: false,
        setPlayer: true,
        setPlayerImage: true,
        selectMap: false,
        completeLoader: false,
        loadImages: true,
        initByteWorld: false,
      );
      final WormWorld worldB = await createTestWorld(
        'b',
        signalPeerOpen: false,
        setPlayer: true,
        setPlayerImage: true,
        selectMap: false,
        completeLoader: false,
        loadImages: true,
        initByteWorld: false,
      );
      final WormWorld worldC = await createTestWorld(
        'c',
        signalPeerOpen: false,
        setPlayer: true,
        setPlayerImage: true,
        selectMap: false,
        completeLoader: false,
        loadImages: true,
        initByteWorld: false,
      );

      // B and C connect only to Lobby Commander A, then go offline from Firebase signaling!
      await signalOpen(worldA, <String>[]);
      await signalOpen(worldB, <String>[]);
      await signalOpen(worldC, <String>[]);
      worldB.network().peer.connectTo('a');
      worldC.network().peer.connectTo('a');
      (worldB.network().peer.serverChannel as TestServerChannel).disconnect();
      (worldC.network().peer.serverChannel as TestServerChannel).disconnect();

      for (int i = 0; i < 16; i++) {
        worldA.frameDraw(0.05);
        worldB.frameDraw(0.05);
        worldC.frameDraw(0.05);
      }

      // B and C must have completed the WebRTC mesh to each other via Lobby Commander A!
      expect(worldB.network().peer.connections.containsKey('c'), isTrue);
      expect(worldC.network().peer.connections.containsKey('b'), isTrue);
      expect(worldB.loader.lobbyNavigator.lobbyMemberIds,
          containsAll(<String>['a', 'b', 'c']));

      // Lobby Commander A presses Back -> B and C fail over to elect 'b' as Lobby Commander.
      worldA.loader.lobbyNavigator.goBackToPlayerSelect();
      for (int i = 0; i < 8; i++) {
        worldA.frameDraw(0.05);
        worldB.frameDraw(0.05);
        worldC.frameDraw(0.05);
      }

      expect(worldA.loader.lobbyNavigator.playerSelected(), isFalse);
      expect(worldB.loader.lobbyNavigator.lobbyCommanderId, equals('b'));
      expect(worldC.loader.lobbyNavigator.lobbyCommanderId, equals('b'));
      expect(worldB.loader.lobbyNavigator.isLobbyCommander, isTrue);
    });

    test('Full game flow: steady stream fills maxPlayers lobby, votes map into active match, and overflow forms second lobby',
        () async {
      expectWarningContaining('Duplicate handshake received');
      expectWarningContaining('!!Loader tick took');
      final int cap = GameState.maxPlayers;
      final List<WormWorld> worlds = <WormWorld>[];
      final List<FakeImageFactory> imageFactories = <FakeImageFactory>[];
      final List<String> ids = <String>[];
      for (int i = 0; i < cap + 1; i++) {
        final String id = 'p${i + 1}';
        ids.add(id);
        final WormWorld w = await createTestWorld(
          id,
          signalPeerOpen: false,
          setPlayer: true,
          setPlayerImage: true,
          selectMap: false,
          completeLoader: false,
          loadImages: true,
          initByteWorld: false,
        );
        worlds.add(w);
        imageFactories.add(getIt<ImageFactory>() as FakeImageFactory);
      }

      // Steady arrival: first `cap` peers enter WORLD_SELECT and discover each other.
      for (int i = 0; i < cap; i++) {
        await signalOpen(worlds[i], ids.sublist(0, i));
        for (int f = 0; f < 10; f++) {
          for (int k = 0; k <= i; k++) {
            worlds[k].frameDraw(0.05);
          }
        }
      }

      // First `cap` peers form one full lobby led by Lobby Commander 'p1'.
      final WormWorld lobbyCommander = worlds[0];
      expect(lobbyCommander.loader.lobbyNavigator.isLobbyCommander, isTrue);
      expect(lobbyCommander.loader.lobbyNavigator.lobbyMemberIds.length,
          equals(cap));
      final TestServerChannel commanderChannel =
          lobbyCommander.network().peer.serverChannel as TestServerChannel;
      expect(commanderChannel.lastPublishedGameInfo?.inLobby, isTrue);
      expect(commanderChannel.lastPublishedGameInfo?.playerCount, equals(cap));

      // Overflow peer (cap + 1) arrives with full lobby advertised in signaling:
      // it must skip dialing the full lobby and become Lobby Commander of a 2nd lobby.
      final WormWorld overflow = worlds[cap];
      final TestServerChannel overflowChannel =
          overflow.network().peer.serverChannel as TestServerChannel;
      overflowChannel.peerGameInfoMap['p1'] = PeerGameInfo(
        gameId: lobbyCommander.loader.lobbyNavigator.lobbyUuid,
        mapName: '',
        protocolVersion: GameState.PROTOCOL_VERSION,
        playerCount: cap,
        inLobby: true,
      );
      await signalOpen(overflow, <String>['p1']);
      for (int f = 0; f < 6; f++) {
        overflow.frameDraw(0.05);
      }
      expect(overflow.network().peer.connections.containsKey('p1'), isFalse);
      expect(overflow.loader.lobbyNavigator.isLobbyCommander, isTrue);
      expect(overflow.loader.lobbyNavigator.lobbyCommanderId,
          equals('p${cap + 1}'));

      // First `cap` peers vote for map 0 and Lobby Commander clicks DROP IN -> full active match!
      for (int i = 0; i < cap; i++) {
        worlds[i].loader.lobbyNavigator.setSelectedMapIndexForTest(0);
      }
      for (int f = 0; f < 10; f++) {
        for (int i = 0; i < cap; i++) {
          worlds[i].frameDraw(0.05);
        }
      }
      expect(lobbyCommander.loader.lobbyNavigator.selectedWorldVoteStatus().hasMajority,
          isTrue);

      lobbyCommander.loader.lobbyNavigator.maybeSelectPlayerOrMap();
      for (int f = 0; f < 80; f++) {
        if (f == 0) {
          await imageFactories[0].completeAllImages();
        } else if (f == 2 || f == 4) {
          for (int i = 1; i < cap; i++) {
            await imageFactories[i].completeAllImages();
          }
        }
        for (int i = 0; i < cap; i++) {
          worlds[i].frameDraw(0.05);
        }
        if (worlds.take(cap).every((w) => w.loader.completed())) {
          break;
        }
      }

      expect(lobbyCommander.loader.completed(), isTrue);
      expect(lobbyCommander.network().gameState.gameStateProto.playerInfo.length,
          equals(cap));
      for (int i = 1; i < cap; i++) {
        expect(worlds[i].loader.completed(), isTrue,
            reason:
                'p${i + 1} loader state was ${worlds[i].loader.currentState()}');
      }
    });

    test('Unexpected Lobby Commander connection drop fails over to next commander and updates PeerGameInfo',
        () async {
      final WormWorld worldA = await createTestWorld(
        'a',
        signalPeerOpen: false,
        setPlayer: true,
        setPlayerImage: true,
        selectMap: false,
        completeLoader: false,
        loadImages: true,
        initByteWorld: false,
      );
      final WormWorld worldB = await createTestWorld(
        'b',
        signalPeerOpen: false,
        setPlayer: true,
        setPlayerImage: true,
        selectMap: false,
        completeLoader: false,
        loadImages: true,
        initByteWorld: false,
      );
      final WormWorld worldC = await createTestWorld(
        'c',
        signalPeerOpen: false,
        setPlayer: true,
        setPlayerImage: true,
        selectMap: false,
        completeLoader: false,
        loadImages: true,
        initByteWorld: false,
      );

      await signalOpen(worldA, <String>[]);
      await signalOpen(worldB, <String>['a']);
      await signalOpen(worldC, <String>['a', 'b']);
      for (int i = 0; i < 12; i++) {
        worldA.frameDraw(0.05);
        worldB.frameDraw(0.05);
        worldC.frameDraw(0.05);
      }
      expect(worldB.loader.lobbyNavigator.lobbyCommanderId, equals('a'));
      expect(worldC.loader.lobbyNavigator.lobbyCommanderId, equals('a'));

      // Abruptly close Lobby Commander 'a' connections without sending worldSelectedIndex = -1.
      worldB.network().peer.connections['a']?.close('Abrupt commander drop');
      worldC.network().peer.connections['a']?.close('Abrupt commander drop');
      for (int i = 0; i < 8; i++) {
        worldB.frameDraw(0.05);
        worldC.frameDraw(0.05);
      }

      expect(worldB.loader.lobbyNavigator.lobbyCommanderId, equals('b'));
      expect(worldC.loader.lobbyNavigator.lobbyCommanderId, equals('b'));
      expect(worldB.loader.lobbyNavigator.isLobbyCommander, isTrue);
      final TestServerChannel channelB =
          worldB.network().peer.serverChannel as TestServerChannel;
      expect(channelB.lastPublishedGameInfo?.inLobby, isTrue);
      expect(channelB.lastPublishedGameInfo?.playerCount, equals(2));
    });

    test('Lobby mesh connection triggers ICE restart over Lobby Commander relay while signaling is offline',
        () async {
      final WormWorld worldA = await createTestWorld(
        'a',
        signalPeerOpen: false,
        setPlayer: true,
        setPlayerImage: true,
        selectMap: false,
        completeLoader: false,
        loadImages: true,
        initByteWorld: false,
      );
      final WormWorld worldB = await createTestWorld(
        'b',
        signalPeerOpen: false,
        setPlayer: true,
        setPlayerImage: true,
        selectMap: false,
        completeLoader: false,
        loadImages: true,
        initByteWorld: false,
      );
      final WormWorld worldC = await createTestWorld(
        'c',
        signalPeerOpen: false,
        setPlayer: true,
        setPlayerImage: true,
        selectMap: false,
        completeLoader: false,
        loadImages: true,
        initByteWorld: false,
      );

      await signalOpen(worldA, <String>[]);
      await signalOpen(worldB, <String>[]);
      await signalOpen(worldC, <String>[]);
      worldB.network().peer.connectTo('a');
      worldC.network().peer.connectTo('a');
      (worldB.network().peer.serverChannel as TestServerChannel).disconnect();
      (worldC.network().peer.serverChannel as TestServerChannel).disconnect();

      for (int i = 0; i < 16; i++) {
        worldA.frameDraw(0.05);
        worldB.frameDraw(0.05);
        worldC.frameDraw(0.05);
      }

      final ConnectionWrapper connBC = worldB.network().peer.connections['c']!;
      expect(connBC.usesTurn, isFalse);

      // Trigger ICE restart on b -> c in WORLD_SELECT with signaling offline;
      // ICE_RESTART_OFFER / ICE_RESTART_ANSWER must route via Lobby Commander 'a'.
      connBC.restartIceWithTurn();
      for (int i = 0; i < 6; i++) {
        worldA.frameDraw(0.05);
        worldB.frameDraw(0.05);
        worldC.frameDraw(0.05);
      }

      expect(connBC.usesTurn, isTrue);
      expect(connBC.isActiveConnection(), isTrue);
    });
  });
}
