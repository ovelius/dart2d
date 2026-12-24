library dart2d;

import 'dart:convert';
import 'dart:math';

import 'package:clock/clock.dart';
import 'package:dart2d/phys/phys.dart';

import 'package:dart2d/bindings/annotations.dart';
import 'package:dart2d/net/state_updates.pb.dart';
import 'package:dart2d/phys/vec2.dart';
import 'package:dart2d/sprites/sprites.dart';
import 'package:dart2d/weapons/weapon_state.dart';
import 'package:test/test.dart';
import 'lib/test_factories.dart';
import 'lib/test_injector.dart';
import 'lib/test_lib.dart';
import 'package:logging/logging.dart' show Logger, Level, LogRecord;
import 'package:dart2d/worlds/world_util.dart';
import 'package:dart2d/worlds/worlds.dart';
import 'package:dart2d/net/net.dart';
import 'package:dart2d/util/util.dart';
import 'package:web/web.dart';

void main() {
  setUpAll((){
    configureDependencies();
    ConnectionWrapper.THROW_SEND_ERRORS_FOR_TEST = true;
    // TODO make this true.
    throwIfLoggingUnexpected = false;
    logConnectionData = true;
  });
  setUp(() {
    logOutputForTest();
    clearEnvironment();
    logConnectionData = false;
    Logger.root.level = Level.INFO;
  });

  group('World 2 world network tests', () {
    test('TestBasicSmokeConnection', () async {
      WormWorld worldA = await createTestWorld("c");
      WormWorld worldB = await createTestWorld("b");
      expect(worldA.network().getPeer().connectedToServer(), isTrue);
      expect(worldB.network().getPeer().connectedToServer(), isTrue);

      // A framedraw will start worldB as server.
      worldB.startAsServer("nameB");
      worldB.frameDraw();
      expect(worldB, hasSpriteWithNetworkId(playerId(0)));
      // Locally controlled player.
      expect(
          worldB,
          controlsMatching(playerId(0))
              .withActiveMethod(PlayerControlMethods.FIRE_KEY)
              .withActiveMethod(PlayerControlMethods.CONTROL_KEYS)
              .withActiveMethod(PlayerControlMethods.RESPAWN)
              .withActiveMethod(PlayerControlMethods.DRAW_HEALTH_BAR)
              .withActiveMethod(PlayerControlMethods.DRAW_WEAPON_HELPER)
              .withActiveMethod(PlayerControlMethods.LISTEN_FOR_WEAPON_SWITCH));

      worldA.connectTo("b", "nameC", true);
      // A framedraw twill start worldA as client.
      worldA.frameDraw();
      // Make worldB add the player to the world.
      worldB.frameDraw(0.1);

      // Simulate a keyframe from A and verify that it is received.
      worldA.frameDraw(KEY_FRAME_DEFAULT + 0.01);
      expect(recentReceviedDataFrom("c").keyFrame, 1);

      worldB.frameDraw(KEY_FRAME_DEFAULT + 0.01);
      expect(recentReceviedDataFrom("b").keyFrame, 1);

      // Run frames again to make sure sprites are added to world.
      worldA.frameDraw(0.01);
      worldB.frameDraw(0.01);

      expect(worldA, hasSpriteWithNetworkId(playerId(0)));
      expect(worldA, hasSpriteWithNetworkId(playerId(1)));
      expect(worldB, hasSpriteWithNetworkId(playerId(0)));
      expect(worldB, hasSpriteWithNetworkId(playerId(1)));

      // Assert server control.
      expect(
          worldB,
          controlsMatching(playerId(0))
              .withActiveMethod(PlayerControlMethods.FIRE_KEY)
              .withActiveMethod(PlayerControlMethods.CONTROL_KEYS)
              .withActiveMethod(PlayerControlMethods.RESPAWN)
              .withActiveMethod(PlayerControlMethods.DRAW_HEALTH_BAR)
              .withActiveMethod(PlayerControlMethods.DRAW_WEAPON_HELPER)
              .withActiveMethod(PlayerControlMethods.LISTEN_FOR_WEAPON_SWITCH));
      // Comander takes control of weapon change and fire of weapon, and respawn
      expect(
          worldB,
          controlsMatching(playerId(1))
              .withActiveMethod(PlayerControlMethods.FIRE_KEY)
              .withActiveMethod(PlayerControlMethods.RESPAWN)
              .withActiveMethod(PlayerControlMethods.SERVER_TO_OWNER_DATA)
              .withActiveMethod(PlayerControlMethods.LISTEN_FOR_WEAPON_SWITCH));

      // Assert client control.
      expect(
          worldA,
          controlsMatching(playerId(1))
              .withActiveMethod(PlayerControlMethods.CONTROL_KEYS)
              // Client also switches weapon.
              .withActiveMethod(PlayerControlMethods.LISTEN_FOR_WEAPON_SWITCH)
              .withActiveMethod(PlayerControlMethods.DRAW_WEAPON_HELPER)
              .withActiveMethod(PlayerControlMethods.DRAW_HEALTH_BAR));
      // Client has no active methods for server.
      // But listens for weapon switch in case of command transfer.
      expect(
          worldA,
          controlsMatching(playerId(0))
              .withActiveMethod(PlayerControlMethods.LISTEN_FOR_WEAPON_SWITCH));

      // Both worlds are in the same gamestate.
      expect(worldB.network().gameState,
          isGameStateOf({playerId(0): "nameB", playerId(1): "nameC"})
            .withCommanderId('b'));
      expect(worldA.network().gameState,
          isGameStateOf({playerId(0): "nameB", playerId(1): "nameC"})
              .withCommanderId('b'));
    });

    test('Connection dies becomes two commanders', () async {
      WormWorld worldA = await createTestWorld("a");
      WormWorld worldB = await createTestWorld("b");
      expect(worldA.network().getPeer().connectedToServer(), isTrue);
      expect(worldB.network().getPeer().connectedToServer(), isTrue);

      // A framedraw will start worldB as server.
      worldA.startAsServer("nameA");
      worldA.frameDraw();
      worldB.connectTo("a", "nameB", true);

      for (int i = 0; i < 10; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 3);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 3);
      }

      expect(
          worldA,
          hasExactSprites([
            hasSpriteWithNetworkId(playerId(0))
                .andNetworkType(NetworkType.LOCAL),
            hasSpriteWithNetworkId(playerId(1))
                .andNetworkType(NetworkType.REMOTE_FORWARD)
                .andOwnerId("b"),
          ]));

      expect(
          worldB,
          hasExactSprites([
            hasSpriteWithNetworkId(playerId(0))
                .andNetworkType(NetworkType.REMOTE)
                .andOwnerId("a"),
            hasSpriteWithNetworkId(playerId(1))
                .andNetworkType(NetworkType.LOCAL),
          ]));

      // Assert server control.
      expect(
          worldA,
          controlsMatching(playerId(0))
              .withActiveControlMethods([PlayerControlMethods.FIRE_KEY, PlayerControlMethods.CONTROL_KEYS,
          PlayerControlMethods.RESPAWN, PlayerControlMethods.DRAW_HEALTH_BAR, PlayerControlMethods.DRAW_WEAPON_HELPER,
          PlayerControlMethods.LISTEN_FOR_WEAPON_SWITCH]));
      // Commander takes control of weapon change and fire of weapon, and respawn
      expect(
          worldA,
          controlsMatching(playerId(1))
              .withActiveControlMethods([PlayerControlMethods.FIRE_KEY,
            PlayerControlMethods.RESPAWN, PlayerControlMethods.SERVER_TO_OWNER_DATA,PlayerControlMethods.LISTEN_FOR_WEAPON_SWITCH]
          ));

      // Assert client control.
      expect(
          worldB,
          controlsMatching(playerId(1))
              .withActiveControlMethods([PlayerControlMethods.CONTROL_KEYS,
          // Client also switches weapon.
              PlayerControlMethods.LISTEN_FOR_WEAPON_SWITCH,
              PlayerControlMethods.DRAW_WEAPON_HELPER,
              PlayerControlMethods.DRAW_HEALTH_BAR]));
      // Client has no active methods for server.
      // But listens for weapon switch in case of command transfer.
      expect(
          worldB,
          controlsMatching(playerId(0))
              .withActiveMethod(PlayerControlMethods.LISTEN_FOR_WEAPON_SWITCH));

      // Both worlds are in the same gamestate.
      expect(worldB.network().gameState,
          isGameStateOf({playerId(0): "nameA", playerId(1): "nameB"})
              .withCommanderId('a'));
      expect(worldA.network().gameState,
          isGameStateOf({playerId(0): "nameA", playerId(1): "nameB"})
              .withCommanderId('a'));

      // Kill connections.
      testConnections['a']!.forEach((e) {
        e.signalClose();
      });

      for (int i = 0; i < 10; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 3);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 3);
      }

      expect(worldA.network().gameState,
          isGameStateOf({playerId(0): "nameA"})
              .withCommanderId('a'));
      expect(worldB.network().gameState,
          isGameStateOf({playerId(1): "nameB"})
              .withCommanderId('b'));


      expect(
          worldA,
          hasExactSprites([
            hasSpriteWithNetworkId(playerId(0))
                .andNetworkType(NetworkType.LOCAL),
          ]));

      expect(
          worldB,
          hasExactSprites([
            hasSpriteWithNetworkId(playerId(1))
                .andNetworkType(NetworkType.LOCAL),
          ]));
      expect(
          worldA,
          controlsMatching(playerId(0))
              .withActiveControlMethods([PlayerControlMethods.FIRE_KEY, PlayerControlMethods.CONTROL_KEYS,
            PlayerControlMethods.RESPAWN, PlayerControlMethods.DRAW_HEALTH_BAR, PlayerControlMethods.DRAW_WEAPON_HELPER,
            PlayerControlMethods.LISTEN_FOR_WEAPON_SWITCH]));
      expect(
          worldB,
          controlsMatching(playerId(1))
              .withActiveControlMethods([PlayerControlMethods.FIRE_KEY, PlayerControlMethods.CONTROL_KEYS,
            PlayerControlMethods.RESPAWN, PlayerControlMethods.DRAW_HEALTH_BAR, PlayerControlMethods.DRAW_WEAPON_HELPER,
            PlayerControlMethods.LISTEN_FOR_WEAPON_SWITCH]));
    });


    test('TestThreeWorlds', () async {
      print("Testing connecting with three players");
      WormWorld worldA = await createTestWorld("a");
      worldA.startAsServer("nameA");
      worldA.frameDraw();

      WormWorld worldB = await createTestWorld("b");
      WormWorld worldC = await createTestWorld("c");

      // b connects to a.
      worldB.connectTo("a", "nameB");
      worldA.frameDraw(0.1);
      expect(
          worldA,
          hasSpriteWithNetworkId(playerId(0))
              .andNetworkType(NetworkType.LOCAL));
      expect(
          worldA,
          hasSpriteWithNetworkId(playerId(1))
              .andNetworkType(NetworkType.REMOTE_FORWARD));
      expect(
          worldA, isGameStateOf({playerId(0): "nameA", playerId(1): "nameB"})
              .withCommanderId('a'));
      worldA.frameDraw(KEY_FRAME_DEFAULT + 0.01);
      // After worldAs keyframe worldB has the entire state of the game.
      worldB.frameDraw(0.1);
      expect(
          worldB,
          hasSpriteWithNetworkId(playerId(0))
              .andNetworkType(NetworkType.REMOTE));
      expect(
          worldB,
          hasSpriteWithNetworkId(playerId(1))
              .andNetworkType(NetworkType.LOCAL));
      expect(
          worldB, isGameStateOf({playerId(0): "nameA", playerId(1): "nameB"})
            .withCommanderId("a"));

      // now c connects to a.
      worldC.connectTo("a", "nameC");
      // run a frame in a to make sure the sprite is processed.
      worldA.frameDraw(0.1);
      worldA.frameDraw(0.1);
      expect(
          worldA,
          hasSpriteWithNetworkId(playerId(0))
              .andNetworkType(NetworkType.LOCAL));
      expect(
          worldA,
          hasSpriteWithNetworkId(playerId(1))
              .andNetworkType(NetworkType.REMOTE_FORWARD));
      expect(
          worldA,
          hasSpriteWithNetworkId(playerId(2))
              .andNetworkType(NetworkType.REMOTE_FORWARD));
      expect(
          worldA,
          isGameStateOf({
            playerId(0): "nameA",
            playerId(1): "nameB",
            playerId(2): "nameC"
          }).withCommanderId("a"));
      // Now C runs a keyframe. This will make a forward the local player sprite in c to b.
      logConnectionData = true;
      worldC.frameDraw(KEY_FRAME_DEFAULT + 0.01);
      worldC.frameDraw(0.1);
      worldB.frameDraw(0.1);
      expect(
          worldB,
          hasSpriteWithNetworkId(playerId(0))
              .andNetworkType(NetworkType.REMOTE));
      expect(
          worldB,
          hasSpriteWithNetworkId(playerId(1))
              .andNetworkType(NetworkType.LOCAL));
      expect(
          worldB,
          hasSpriteWithNetworkId(playerId(2))
              .andNetworkType(NetworkType.REMOTE));
      // Make server a run a keyframe to ensure gamestate if propagated.
      worldA.frameDraw(KEY_FRAME_DEFAULT + 0.01);
      expect(
          worldB,
          isGameStateOf({
            playerId(0): "nameA",
            playerId(1): "nameB",
            playerId(2): "nameC"
          }).withCommanderId("a"));
      // This also sets up CLIENT_TO_CLIENT connections.
      expect(
          worldB, hasSpecifiedConnections(['c', 'a']).isValidGameConnections());
      expect(
          worldC, hasSpecifiedConnections(['b', 'a']).isValidGameConnections());
      // And of course the server to client connections from A.
      expect(
          worldA, hasSpecifiedConnections(['b', 'c']).isValidGameConnections());
      // Make sure a doesn't deliver things in sync to c from b.
      // Run a keyframe in B.
      // TODO(Erik): Make c be smart enough to determine the real source of the sprite.
      // c should disregard the sprite from a since a direct connection exists to b.
      testConnections["a"]![0].buffer = true;
      worldB.frameDraw(KEY_FRAME_DEFAULT + 0.01);
      worldC.frameDraw(
          0.1); // This adds the sprite from the client to client connection.
      expect(
          worldC,
          hasSpriteWithNetworkId(playerId(0))
              .andNetworkType(NetworkType.REMOTE));
      expect(
          worldC,
          hasSpriteWithNetworkId(playerId(1))
              .andNetworkType(NetworkType.REMOTE));
      expect(
          worldC,
          hasSpriteWithNetworkId(playerId(2))
              .andNetworkType(NetworkType.LOCAL));

      testConnections["a"]![0].buffer = false;
      testConnections["a"]![0].flushBuffer();

      worldA.frameDraw(0.01);
      worldB.frameDraw(0.01);
      worldC.frameDraw(0.01);

      // Final GameState should be consitent.
      expect(
          worldA,
          isGameStateOf({
            playerId(0): "nameA",
            playerId(1): "nameB",
            playerId(2): "nameC"
          }).withCommanderId('a'));
      expect(
          worldB,
          isGameStateOf({
            playerId(0): "nameA",
            playerId(1): "nameB",
            playerId(2): "nameC"
          }).withCommanderId('a'));
      expect(
          worldC,
          isGameStateOf({
            playerId(0): "nameA",
            playerId(1): "nameB",
            playerId(2): "nameC"
          }).withCommanderId('a'));

      // Assert sprite control.
      expect(
          worldA,
          controlsMatching(playerId(0))
              .withActiveMethod(PlayerControlMethods.FIRE_KEY)
              .withActiveMethod(PlayerControlMethods.CONTROL_KEYS)
              .withActiveMethod(PlayerControlMethods.RESPAWN)
              .withActiveMethod(PlayerControlMethods.DRAW_HEALTH_BAR)
              .withActiveMethod(PlayerControlMethods.DRAW_WEAPON_HELPER)
              .withActiveMethod(PlayerControlMethods.LISTEN_FOR_WEAPON_SWITCH));
      expect(
          worldA,
          controlsMatching(playerId(1))
              .withActiveMethod(PlayerControlMethods.RESPAWN)
              .withActiveMethod(PlayerControlMethods.FIRE_KEY)
              .withActiveMethod(PlayerControlMethods.SERVER_TO_OWNER_DATA)
              .withActiveMethod(PlayerControlMethods.LISTEN_FOR_WEAPON_SWITCH));
      expect(
          worldA,
          controlsMatching(playerId(2))
              .withActiveMethod(PlayerControlMethods.RESPAWN)
              .withActiveMethod(PlayerControlMethods.FIRE_KEY)
              .withActiveMethod(PlayerControlMethods.SERVER_TO_OWNER_DATA)
              .withActiveMethod(PlayerControlMethods.LISTEN_FOR_WEAPON_SWITCH));

      expect(
          worldB,
          controlsMatching(playerId(0))
              .withActiveMethod(PlayerControlMethods.LISTEN_FOR_WEAPON_SWITCH));
      expect(
          worldB,
          controlsMatching(playerId(1))
              .withActiveMethod(PlayerControlMethods.CONTROL_KEYS)
              .withActiveMethod(PlayerControlMethods.DRAW_HEALTH_BAR)
              .withActiveMethod(PlayerControlMethods.DRAW_WEAPON_HELPER)
              .withActiveMethod(PlayerControlMethods.LISTEN_FOR_WEAPON_SWITCH));
      expect(
          worldB,
          controlsMatching(playerId(2))
              .withActiveMethod(PlayerControlMethods.LISTEN_FOR_WEAPON_SWITCH));

      expect(
          worldC,
          controlsMatching(playerId(0))
              .withActiveMethod(PlayerControlMethods.LISTEN_FOR_WEAPON_SWITCH));
      expect(
          worldC,
          controlsMatching(playerId(1))
              .withActiveMethod(PlayerControlMethods.LISTEN_FOR_WEAPON_SWITCH));
      expect(
          worldC,
          controlsMatching(playerId(2))
              .withActiveMethod(PlayerControlMethods.CONTROL_KEYS)
              .withActiveMethod(PlayerControlMethods.DRAW_HEALTH_BAR)
              .withActiveMethod(PlayerControlMethods.DRAW_WEAPON_HELPER)
              .withActiveMethod(PlayerControlMethods.LISTEN_FOR_WEAPON_SWITCH));
    });

    test('TestThreeWorlds connectsOverCommanderConnection', () async {
      print("Testing connecting with three players");
      WormWorld worldA = await createTestWorld("a");
      worldA.startAsServer("nameA");
      worldA.frameDraw();

      WormWorld worldB = await createTestWorld("b");
      WormWorld worldC = await createTestWorld("c");

      // b connects to a.
      worldC.connectTo("a", "nameC");

      for (int i = 0; i < 3; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      // Disconnect signaling channel of C.
      worldC.network().peer.disconnect();

      /// World B connects.
      worldB.connectTo("a", "nameB");

      for (int i = 0; i < 3; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
      }
      // This also sets up CLIENT_TO_CLIENT connections.
      expect(
          worldB, hasSpecifiedConnections(['c', 'a']).isValidGameConnections());
      expect(
          worldC, hasSpecifiedConnections(['b', 'a']).isValidGameConnections());
      // We could create a client to client connection even with signaling
      // server disconnected.
      expect(
          worldA, hasSpecifiedConnections(['b', 'c']).isValidGameConnections());

      worldA.frameDraw(0.01);
      worldB.frameDraw(0.01);
      worldC.frameDraw(0.01);

      // Final GameState should be consitent.
      expect(
          worldA,
          isGameStateOf({
            playerId(0): "nameA",
            playerId(1): "nameC",
            playerId(2): "nameB"
          }).withCommanderId('a'));
      expect(
          worldB,
          isGameStateOf({
            playerId(0): "nameA",
            playerId(1): "nameC",
            playerId(2): "nameB"
          }).withCommanderId('a'));
      expect(
          worldC,
          isGameStateOf({
            playerId(0): "nameA",
            playerId(1): "nameC",
            playerId(2): "nameB"
          }).withCommanderId('a'));

    });

    test('FourWorldsCommanderDies elects new commander', () async {
      GameState.maxPlayers = 4;
      addTearDown(() => GameState.maxPlayers = GameState.DEFAULT_MAX_PLAYERS);
      logConnectionData = false;
      WormWorld worldA = await createTestWorld("a");
      worldA.startAsServer("nameA");

      WormWorld worldB = await createTestWorld("b");
      WormWorld worldC = await createTestWorld("c");
      WormWorld worldD = await createTestWorld("d");

      worldB.connectTo("a", "nameB");
      worldC.connectTo("a", "nameC");
      worldD.connectTo("a", "nameD");


      for (int i = 0; i < 20; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldD.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      expect(
          worldA,
          controlsMatching(playerId(0))
              .withActiveMethod(PlayerControlMethods.FIRE_KEY)
              .withActiveMethod(PlayerControlMethods.RESPAWN)
              .withActiveMethod(PlayerControlMethods.CONTROL_KEYS)
              .withActiveMethod(PlayerControlMethods.DRAW_HEALTH_BAR)
              .withActiveMethod(PlayerControlMethods.DRAW_WEAPON_HELPER)
              .withActiveMethod(PlayerControlMethods.LISTEN_FOR_WEAPON_SWITCH));

      expect(worldA,
          hasSpecifiedConnections(['b', 'c', 'd']).isValidGameConnections());
      expect(worldB,
          hasSpecifiedConnections(['a', 'c', 'd']).isValidGameConnections());
      expect(worldC,
          hasSpecifiedConnections(['a', 'b', 'd']).isValidGameConnections());
      expect(worldD,
          hasSpecifiedConnections(['a', 'b', 'c']).isValidGameConnections());

      expect(worldA.spriteIndex.count(), equals(4));
      expect(worldB.spriteIndex.count(), equals(4));
      expect(worldC.spriteIndex.count(), equals(4));
      expect(worldD.spriteIndex.count(), equals(4));

      Map<int, String>  gameState = {
        playerId(0): "nameA",
        playerId(1): "nameB",
        playerId(2): "nameC",
        playerId(3): "nameD"
      };
      expect(worldA, isGameStateOf(gameState).withCommanderId('a'));
      expect(worldB, isGameStateOf(gameState).withCommanderId('a'));
      expect(worldC, isGameStateOf(gameState).withCommanderId('a'));
      expect(worldD, isGameStateOf(gameState).withCommanderId('a'));
      expect(worldD.spriteIndex.count(), equals(4));

      // All worlds should be disconnected from the server.
      expect(worldA, isConnectedToServer(false));
      expect(worldB, isConnectedToServer(false));
      expect(worldC, isConnectedToServer(false));
      expect(worldD, isConnectedToServer(false));

      // Now make a drop away.
      testConnections['a']!.forEach((e) {
        e.signalClose();
      });


      for (int i = 0; i < 20; i++) {
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldD.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      expect(
          worldB,
          controlsMatching(playerId(1))
              .withActiveMethod(PlayerControlMethods.FIRE_KEY)
              .withActiveMethod(PlayerControlMethods.RESPAWN)
              .withActiveMethod(PlayerControlMethods.CONTROL_KEYS)
              .withActiveMethod(PlayerControlMethods.DRAW_HEALTH_BAR)
              .withActiveMethod(PlayerControlMethods.DRAW_WEAPON_HELPER)
              .withActiveMethod(PlayerControlMethods.LISTEN_FOR_WEAPON_SWITCH));

      gameState.remove(playerId(0));
      expect(worldB, isGameStateOf(gameState).withCommanderId('b'));
      expect(worldC, isGameStateOf(gameState).withCommanderId('b'));
      expect(worldD, isGameStateOf(gameState).withCommanderId('b'));
      expect(worldB.spriteIndex.count(), equals(3));
      expect(worldC.spriteIndex.count(), equals(3));
      expect(worldD.spriteIndex.count(), equals(3));

      // All worlds should be connected to server again.
      expect(worldB, isConnectedToServer(true));
      expect(worldC, isConnectedToServer(true));
      expect(worldD, isConnectedToServer(true));

      // TODO bring back!
      // expect(worldB.spriteIndex[playerId(1)].frames,
      // equals(PLAYER_TWO_SPRITE_FRAMES));
      // TODO: Check type of playerId(1).

      // Now b is having issues.
      testConnections['b']!.forEach((e) {
        e..signalClose();
      });
      for (int i = 0; i < 18; i++) {
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldD.frameDraw(KEY_FRAME_DEFAULT / 5);
      }
      expect(worldC.spriteIndex.count(), equals(2));
      expect(worldD.spriteIndex.count(), equals(2));

      gameState.remove(playerId(1));
      expect(worldC, isGameStateOf(gameState).withCommanderId('c'));
      expect(worldD, isGameStateOf(gameState).withCommanderId('c'));

      expect(
          worldC,
          controlsMatching(playerId(2))
              .withActiveMethod(PlayerControlMethods.FIRE_KEY)
              .withActiveMethod(PlayerControlMethods.RESPAWN)
              .withActiveMethod(PlayerControlMethods.CONTROL_KEYS)
              .withActiveMethod(PlayerControlMethods.DRAW_HEALTH_BAR)
              .withActiveMethod(PlayerControlMethods.DRAW_WEAPON_HELPER)
              .withActiveMethod(PlayerControlMethods.LISTEN_FOR_WEAPON_SWITCH));

      // Finally C is having issues.
      testConnections['c']!.forEach((e) {
        e.signalClose();
      });
      for (int i = 0; i < 18; i++) {
        worldD.frameDraw(KEY_FRAME_DEFAULT / 5 );
      }
      // WorldD is all alone.
      expect(worldD, hasSpecifiedConnections([]));
      expect(worldD.spriteIndex.count(), equals(1));

      gameState.remove(playerId(2));
      expect(worldD, isGameStateOf(gameState).withCommanderId('d'));

      expect(
          worldD,
          controlsMatching(playerId(3))
              .withActiveMethod(PlayerControlMethods.FIRE_KEY)
              .withActiveMethod(PlayerControlMethods.RESPAWN)
              .withActiveMethod(PlayerControlMethods.CONTROL_KEYS)
              .withActiveMethod(PlayerControlMethods.DRAW_HEALTH_BAR)
              .withActiveMethod(PlayerControlMethods.DRAW_WEAPON_HELPER)
              .withActiveMethod(PlayerControlMethods.LISTEN_FOR_WEAPON_SWITCH));
    });

    test('TestBadCommanderConnection', () async {
      WormWorld worldA = await createTestWorld("a");
      WormWorld worldB = await createTestWorld("b");
      worldB.startAsServer("nameB");
      worldB.frameDraw();
      worldA.connectTo("b", "nameA");
      expect(
          worldB.network().gameState,
          isGameStateOf({playerId(1): "nameA", playerId(0): "nameB"})
              .withCommanderId('b'));

      worldA.frameDraw(KEY_FRAME_DEFAULT + 0.01);
      worldB.frameDraw(KEY_FRAME_DEFAULT + 0.01);

      // Pause B's responses (including background P2P resource replies) while A
      // keeps advancing frames so A observes commander lag.
      testConnections['a']?.forEach((e) => e.buffer = true);
      for (int i = 0; i < 32; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5 + 0.01);
      }

      // B hasn't responded in a long time.
      expect(worldA.network().hasNetworkProblem(), equals(true));

      testConnections['a']?.forEach((e) {
        e.buffer = false;
        e.flushBuffer();
      });
      worldB.frameDraw(KEY_FRAME_DEFAULT + 0.01);
      worldA.frameDraw(KEY_FRAME_DEFAULT + 0.01);

      // B now responded and we're back.
      expect(worldA.network().hasNetworkProblem(), equals(false));

      expect(
          worldB.network().gameState,
          isGameStateOf({playerId(1): "nameA", playerId(0): "nameB"})
              .withCommanderId('b'));
      expect(worldB.spriteIndex.count(), equals(2));

      // Now B is having framerate issues.
      worldB.drawFps().setFpsForTest(2.1);

      worldB.frameDraw(KEY_FRAME_DEFAULT + 0.01);
      expect(worldB.network().slowCommandingFrames(), equals(2));

      while (worldB.network().slowCommandingFrames() > 0) {
        worldB.frameDraw(KEY_FRAME_DEFAULT + 0.01);
      }

      worldA.frameDraw(KEY_FRAME_DEFAULT + 0.01);

      // Commander is now a.
      expect(
          worldB.network().gameState,
          isGameStateOf({playerId(1): "nameA", playerId(0): "nameB"})
              .withCommanderId('a'));
      expect(
          worldB,
          hasExactSprites([
            hasSpriteWithNetworkId(playerId(0))
                .andNetworkType(NetworkType.LOCAL),
            hasSpriteWithNetworkId(playerId(1))
                .andNetworkType(NetworkType.REMOTE)
                .andOwnerId("a"),
          ]));
      expect(
          worldA.network().gameState,
          isGameStateOf({playerId(1): "nameA", playerId(0): "nameB"})
              .withCommanderId('a'));
      expect(
          worldA,
          hasExactSprites([
            hasSpriteWithNetworkId(playerId(0))
                .andNetworkType(NetworkType.REMOTE_FORWARD)
                  .andOwnerId('b'),
            hasSpriteWithNetworkId(playerId(1))
                .andNetworkType(NetworkType.LOCAL),
          ]));

      // Because worldB is only doing 2 Fps!
      expect(worldB.network().getGameState().playerInfoByConnectionId('b')!.fps,
          lessThan(2.2));
      expect(worldA.network().getGameState().playerInfoByConnectionId('b')!.fps,
          lessThan(2.2));

      worldB.drawFps().setFpsForTest(25.0);
      worldA.drawFps().setFpsForTest(25.1);

      for (int i = 0; i < 6; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT /5);
        worldB.frameDraw(KEY_FRAME_DEFAULT /5);
      }

      // Commander is still a.
      expect(
          worldB.network().gameState,
          isGameStateOf({playerId(1): "nameA", playerId(0): "nameB"})
              .withCommanderId('a'));
      expect(
          worldA.network().gameState,
          isGameStateOf({playerId(1): "nameA", playerId(0): "nameB"})
              .withCommanderId('a'));

      // And the FPS increased.
      expect(worldB.network().getGameState().playerInfoByConnectionId('b')!.fps,
          equals(25));
      expect(worldA.network().getGameState().playerInfoByConnectionId('b')!.fps,
          equals(25));

      // But now a is having trouble.
      worldA.drawFps().setFpsForTest(3.1);

      // Pas some time.
      for (int i = 0; i < 12; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT + 0.01, true);
        worldB.frameDraw(KEY_FRAME_DEFAULT + 0.01, true);
      }

      // Commander is now b.
      expect(
          worldB.network().gameState,
          isGameStateOf({playerId(1): "nameA", playerId(0): "nameB"})
              .withCommanderId('b'));
      expect(
          worldA.network().gameState,
          isGameStateOf({playerId(1): "nameA", playerId(0): "nameB"})
              .withCommanderId('b'));
    });

    test('CommanderForwardsSpriteData', () async  {
      ConnectionWrapper.THROW_SEND_ERRORS_FOR_TEST = false;
      WormWorld worldA = await createTestWorld("client1");
      WormWorld worldB = await createTestWorld("commander");
      WormWorld worldC = await createTestWorld("client2");

      TestConnectionFactory connectionFactory = getIt<ConnectionFactory>() as TestConnectionFactory;
      worldB.startAsServer("nameB");
      worldB.frameDraw();
      connectionFactory
          .failConnection('client1', 'client2')
          .failConnection('client2', 'client1');

      worldA.connectTo('commander');
      worldA.network().getServerConnection()!.sendClientEnter();
      worldC.connectTo('commander');
      worldC.network().getServerConnection()!.sendClientEnter();

      for (int i = 0; i < 8; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT /5);
        worldB.frameDraw(KEY_FRAME_DEFAULT/5);
        worldC.frameDraw(KEY_FRAME_DEFAULT/5);
      }

      expect(
          worldB,
          hasExactSprites([
            hasSpriteWithNetworkId(playerId(0))
                .andNetworkType(NetworkType.LOCAL),
            hasSpriteWithNetworkId(playerId(1))
                .andNetworkType(NetworkType.REMOTE_FORWARD),
            hasSpriteWithNetworkId(playerId(2))
                .andNetworkType(NetworkType.REMOTE_FORWARD),
          ]));

      LocalPlayerSprite spriteA = worldA.spriteIndex[playerId(1)] as LocalPlayerSprite;
      expect(spriteA.networkType, NetworkType.LOCAL);
      spriteA.position.x = 33.0;
      spriteA.velocity = Vec2();

      LocalPlayerSprite spriteA2 = worldA.spriteIndex[playerId(1)] as LocalPlayerSprite;
      expect(spriteA2.position.x, 33.0);

      LocalPlayerSprite spriteC = worldC.spriteIndex[playerId(1)] as LocalPlayerSprite;
      logConnectionData = true;
      for (int i = 0; i < 2; i++) {
        print("${spriteA.networkId} -${spriteA.networkType} - ${spriteA.position} - ${spriteA.velocity}");
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      expect(worldB,
          hasSpecifiedConnections(['client1', 'client2'])
              .isValidGameConnections());
      expect(worldA.network().safeActiveConnections().containsKey("client1"), isFalse);
      expect(worldA.network().safeActiveConnections().containsKey("client2"), isFalse);
      expect(worldC.network().safeActiveConnections().containsKey("client1"), isFalse);
      expect(worldC.network().safeActiveConnections().containsKey("client2"), isFalse);

      // C received the data from A through B.
      expect(spriteA.position.x, equals(spriteC.position.x));
    });

    test('SecondaryCommander_OtherJoinsLater', () async {
      WormWorld worldA = await createTestWorld("a");
      WormWorld worldB = await createTestWorld("b");
      worldA.startAsServer("nameA");
      worldB.connectTo("a", "nameB");

      logConnectionData = false;
      for (int i = 0; i < 100; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
      }
      worldB.network().safeActiveConnections().values.first.close("test closure!");

      for (int i = 0; i < 10; i++) {
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      expect(
          worldB.network().gameState,
          isGameStateOf({
            playerId(1): "nameB",
          }).withCommanderId("b"));


      WormWorld worldC = await createTestWorld("c");
      // 20 keyframes later another player joins.
      worldC.connectTo("b", "nameC");
      for (int i = 0; i < 15; i++) {
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5 );
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
      }
      expect(worldB,
          hasSpecifiedConnections(['c']).isValidGameConnections());
      expect(worldC,
          hasSpecifiedConnections(['b']).isValidGameConnections());
      // Should work just fine.
      expect(
          worldB.network().gameState,
          isGameStateOf({
            playerId(1): "nameB",
            playerId(2): "nameC"
          }).withCommanderId("b"));
      // Should work just fine.
      expect(
          worldC.network().gameState,
          isGameStateOf({
            playerId(1): "nameB",
            playerId(2): "nameC"
          }).withCommanderId("b"));
    });


    test('TestThreePlayerOneJoinsLater', () async {
      WormWorld worldA = await createTestWorld("a");
      WormWorld worldB = await createTestWorld("b");
      worldA.startAsServer("nameA");
      worldB.connectTo("a", "nameB");

      logConnectionData = false;
      for (int i = 0; i < 100; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
      }
      expect(worldA.network().gameState.isConnected("b", "a"), isTrue);
      expect(worldA.network().gameState.isConnected("a", "b"), isTrue);
      expect(worldB.network().gameState.isConnected("b", "a"), isTrue);
      expect(worldB.network().gameState.isConnected("a", "b"), isTrue);

      WormWorld worldC = await createTestWorld("c");
      // 20 keyframes later another player joins.
      worldC.connectTo("a", "nameC");
      for (int i = 0; i < 15; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5 );
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
      }
      expect(worldA,
          hasSpecifiedConnections(['b', 'c']).isValidGameConnections());
      expect(worldB,
          hasSpecifiedConnections(['a', 'c']).isValidGameConnections());
      expect(worldC,
          hasSpecifiedConnections(['a', 'b']).isValidGameConnections());
      // Should work just fine.
      expect(
          worldA.network().gameState,
          isGameStateOf({
            playerId(0): "nameA",
            playerId(1): "nameB",
            playerId(2): "nameC"
          }).withCommanderId("a"));

      // Verify Gamestate has mapped connections.
      for (WormWorld w in [worldA, worldB, worldC]) {
        for (WormWorld w2 in [worldA, worldB, worldC]) {
          GameState gameState = w.network().getGameState();
          String id1 = w.network().getPeer().getId();
          String id2 = w2.network().getPeer().getId();
          if (id1 == id2) {
            continue;
          }
          print("verify ${id1} connected to ${id2}");
          expect(gameState.isConnected(id1, id2), isTrue, reason: "$id1 is not connected to $id2!");
        }
      }
    });

    test('ThreeWorlds oneCommanderConnectionDies ElectsNewCommander', () async {
      WormWorld worldA = await createTestWorld("a");
      WormWorld worldB = await createTestWorld("b");
      WormWorld worldC = await createTestWorld("c");
      worldA.startAsServer("nameA");
      worldB.connectTo("a", "nameB");
      worldC.connectTo("a", "nameC");
      worldB.network().getServerConnection()?.sendClientEnter();
      worldC.network().getServerConnection()?.sendClientEnter();

      logConnectionData = false;
      for (int i = 0; i < 10; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
      }
      expect(worldA,
          hasSpecifiedConnections(['b', 'c']).isValidGameConnections());
      expect(worldB,
          hasSpecifiedConnections(['a', 'c']).isValidGameConnections());
      expect(worldC,
          hasSpecifiedConnections(['a', 'b']).isValidGameConnections());

      // Kill 'c's commander connection and prevent direct a <-> c reconnection.
      (getIt<ConnectionFactory>() as TestConnectionFactory)
          .failConnection('c', 'a')
          .failConnection('a', 'c');
      testConnections['a']!.forEach((e) {
         if (e.getOtherEnd()?.id == 'c') {
          e.signalClose();
        }
      });

      for (int i = 0; i < 10; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      //  We manage to save the gameState by converting 'b' to commander.
      expect(worldA, isGameStateOf(
          {playerId(0): "nameA", playerId(1): "nameB", playerId(2):"nameC"}).withCommanderId('b'));
      expect(worldB, isGameStateOf(
          {playerId(0): "nameA", playerId(1): "nameB", playerId(2):"nameC"}).withCommanderId('b'));
      expect(worldC, isGameStateOf(
          {playerId(0): "nameA", playerId(1): "nameB", playerId(2):"nameC"}).withCommanderId('b'));

      expect(
          worldC,
          hasSpriteWithNetworkId(playerId(0))
              .andNetworkType(NetworkType.REMOTE));
      expect(
          worldC,
          hasSpriteWithNetworkId(playerId(1))
              .andNetworkType(NetworkType.REMOTE));
      expect(
          worldC,
          hasSpriteWithNetworkId(playerId(2))
              .andNetworkType(NetworkType.LOCAL));

      expect(
          worldB,
          hasSpriteWithNetworkId(playerId(0))
              .andNetworkType(NetworkType.REMOTE_FORWARD));
      expect(
          worldB,
          hasSpriteWithNetworkId(playerId(1))
              .andNetworkType(NetworkType.LOCAL));
      expect(
          worldB,
          hasSpriteWithNetworkId(playerId(2))
              .andNetworkType(NetworkType.REMOTE_FORWARD));

      expect(
          worldA,
          hasSpriteWithNetworkId(playerId(0))
              .andNetworkType(NetworkType.LOCAL));
      expect(
          worldA,
          hasSpriteWithNetworkId(playerId(1))
              .andNetworkType(NetworkType.REMOTE));
      expect(
          worldA,
          hasSpriteWithNetworkId(playerId(2))
              .andNetworkType(NetworkType.REMOTE));

    });

    test('TestMaxPlayers', () async {
      GameState.maxPlayers = 4;
      addTearDown(() => GameState.maxPlayers = GameState.DEFAULT_MAX_PLAYERS);
      logConnectionData = false;
      WormWorld worldA = await createTestWorld("a");

      worldA.startAsServer("nameA");

      WormWorld worldB = await createTestWorld("b");
      WormWorld worldC = await createTestWorld("c");
      WormWorld worldD = await createTestWorld("d");
      WormWorld worldE = await createTestWorld("e");

      worldB.connectTo("a", "nameB");
      worldC.connectTo("a", "nameC");
      worldD.connectTo("a", "nameD");
      worldA.frameDraw(KEY_FRAME_DEFAULT + 0.01);

      // The 4th player is now in a full (4/4) GameState; calling
      // findActiveGameConnection() during loading must NOT close its own
      // commander connection as "Full game connection!".
      expect(worldD.network().gameState.isAtMaxPlayers(), isTrue);
      expect(worldD.network().findActiveGameConnection(), isTrue);
      expect(worldD.network().getServerConnection()!.isClosedConnection(), isFalse);

      // At max players signaling server is disconnected.
      expect(worldA.network().peer.connectedToServer(), isFalse);
      // Explicitly reconnect.
      worldA.network().peer.reconnect();

      worldE.connectTo("a", "nameE", false);
      logConnectionData = true;
      worldA.frameDraw(KEY_FRAME_DEFAULT + 0.01);

      expect(worldE.network().getServerConnection(), isNotNull);

      worldE.network().getServerConnection()!.connectToGame('nameE', 2);

      expect(recentSentDataTo("e").stateUpdate[0].commanderGameReply,
          CommanderGameReply()
            ..challengeReply = CommanderGameReply_ChallengeReply.REJECT_FULL);

      worldA.frameDraw(KEY_FRAME_DEFAULT + 0.01);
      worldE.frameDraw(KEY_FRAME_DEFAULT + 0.01);

      // Gamestate got reset.
      expect(worldE.network().gameState.playerInfoList(), hasLength(0));
      expect(worldE.network().gameState.gameStateProto.actingCommanderId, isEmpty);

      expect(worldA,
          hasSpecifiedConnections(['b', 'c', 'd']).isValidGameConnections());
    });

    test('TwoConnectionsDropped_findsNewStableGameState', () async {
      ConnectionWrapper.THROW_SEND_ERRORS_FOR_TEST = false;
      logConnectionData = false;
      WormWorld worldA = await createTestWorld("a");
      worldA.startAsServer("nameA");

      WormWorld worldB = await createTestWorld("b");
      WormWorld worldC = await createTestWorld("c");
      WormWorld worldD = await createTestWorld("d");

      worldB.connectTo("a", "nameB");
      worldC.connectTo("a", "nameC");
      worldD.connectTo("a", "nameD");

      for (int i = 0; i < 3; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT);
        worldB.frameDraw(KEY_FRAME_DEFAULT);
        worldC.frameDraw(KEY_FRAME_DEFAULT);
        worldD.frameDraw(KEY_FRAME_DEFAULT);
      }

      testConnections['a']?.forEach((TestConnection c) {c.close();});
      testConnections['b']?.forEach((TestConnection c) {c.close();});

      ConnectionWrapper.THROW_SEND_ERRORS_FOR_TEST = false;

      // During the first < 2 seconds of send failures, connections are not
      // dropped prematurely.
      for (int i = 0; i < 10; i++) {
        worldC.frameDraw(0.1);
        worldD.frameDraw(0.1);
      }
      expect(worldC.network().peer.hasConnectionTo('a'), isTrue);

      // Advance past the 2-second send failure grace period plus re-election.
      for (int i = 0; i < 30; i++) {
        worldC.frameDraw(0.1);
        worldD.frameDraw(0.1);
      }

      // The two worlds still survived, and connected to each other. Yay!
      expect(worldC, isGameStateOf(
          {playerId(2): "nameC", playerId(3): "nameD"}).withCommanderId('c'));
      expect(worldD, isGameStateOf(
          {playerId(2): "nameC", playerId(3): "nameD"}).withCommanderId('c'));
    });

    test('TestMultipleCommanders_keepsOneCommander', () async {
      logConnectionData = false;
      WormWorld worldA = await createTestWorld("a");
      worldA.startAsServer("nameA");
      WormWorld worldB = await createTestWorld("b");
      worldB.startAsServer("nameB");

      WormWorld worldC = await createTestWorld("c");
      worldC.network().peer.connectTo("a");
      worldC.network().peer.connectTo("b");

      expect(worldA, hasSpecifiedConnections(['c']));
      expect(worldB, hasSpecifiedConnections(['c']));
      expect(worldC, hasSpecifiedConnections(['a', 'b']));

      // Poor worldC is confused about who is in charge :(
      expect(worldC, isGameStateOf({}));
      worldA.frameDraw(KEY_FRAME_DEFAULT + 0.1);
      expect(worldC, isGameStateOf({playerId(0): "nameA"}).withCommanderId("a"));
      expect(worldC.network().getServerConnection()!.id, "a");
      worldB.frameDraw(KEY_FRAME_DEFAULT + 0.1);
      expect(worldC.network().getServerConnection()!.id, "b");
      expect(worldC, isGameStateOf({playerId(0): "nameB"}).withCommanderId("b"));

      // Now connect.
      worldC.network().getServerConnection()!.connectToGame("nameC", 2);
      // We got gamestate and all.
      expect(
          worldC, isGameStateOf({playerId(0): "nameB", playerId(1): "nameC"}).withCommanderId("b"));

      // Now A tries to update.
      worldA.frameDraw(KEY_FRAME_DEFAULT + 0.1);
      worldA.frameDraw(KEY_FRAME_DEFAULT + 0.1);
      // We keep our gamestate.
      expect(
          worldC, isGameStateOf({playerId(0): "nameB", playerId(1): "nameC"}).withCommanderId("b"));
      // And we even dropped connection to the other commander.
      worldC.frameDraw();
      expect(worldC, hasSpecifiedConnections(['b']).isValidGameConnections());
    });

    test('TestCloseCommanderToCommanderConnection', () async {
      ConnectionWrapper.THROW_SEND_ERRORS_FOR_TEST = false;
      logConnectionData = false;
      ConnectionWrapper.THROW_SEND_ERRORS_FOR_TEST = false;
      WormWorld worldA = await createTestWorld("a");
      worldA.startAsServer("nameA");
      WormWorld worldB = await createTestWorld("b");
      worldB.startAsServer("nameB");

      worldA.network().peer.connectTo('b');
      expect(worldA, hasSpecifiedConnections(['b']));
      expect(worldB, hasSpecifiedConnections(['a']));

      // logConnectionData = true;
      for (int i = 0; i < 15; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT + 0.1);
        worldB.frameDraw(KEY_FRAME_DEFAULT + 0.1);
      }

      // The connection didn't make sense, so we closed it.
      expect(worldA, hasSpecifiedConnections([]));
      expect(worldB, hasSpecifiedConnections([]));
    });

    test('TransferCommander immediately transfers command on close or background', () async {
      logConnectionData = false;
      WormWorld worldA = await createTestWorld("a");
      WormWorld worldB = await createTestWorld("b");
      WormWorld worldC = await createTestWorld("c");
      worldA.startAsServer("nameA");
      worldB.connectTo("a", "nameB");
      worldC.connectTo("a", "nameC");
      worldB.network().getServerConnection()?.sendClientEnter();
      worldC.network().getServerConnection()?.sendClientEnter();

      for (int i = 0; i < 10; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      expect(worldA.network().isCommander(), isTrue);
      expect(worldB.network().isCommander(), isFalse);
      expect(worldC.network().isCommander(), isFalse);

      // Non-commander closing/backgrounding does not trigger a command transfer.
      expect(worldB.network().transferCommander("tab backgrounded"), isFalse);
      expect(worldA.network().isCommander(), isTrue);

      // Commander tab closing/backgrounding immediately initiates transfer.
      expect(worldA.network().transferCommander("tab backgrounded"), isTrue);
      // Subsequent event firing while transfer is pending is idempotent.
      expect(worldA.network().transferCommander("tab closing"), isFalse);

      String newCommanderId = worldA.network().pendingCommandTransfer()!;
      expect(newCommanderId, anyOf(equals('b'), equals('c')));

      // New commander immediately took over on receiving transferCommand.
      WormWorld newCommander = newCommanderId == 'b' ? worldB : worldC;
      WormWorld otherClient = newCommanderId == 'b' ? worldC : worldB;
      expect(newCommander.network().isCommander(), isTrue);

      // Advance one keyframe on the remaining peers so the other client updates.
      newCommander.frameDraw(KEY_FRAME_DEFAULT);
      otherClient.frameDraw(KEY_FRAME_DEFAULT);

      expect(newCommander.network().gameState.gameStateProto.actingCommanderId,
          equals(newCommanderId));
      expect(otherClient.network().gameState.gameStateProto.actingCommanderId,
          equals(newCommanderId));
    });

    test('Backgrounded commander transfers command after 5s of low timer framerate', () async {
      logConnectionData = false;
      WormWorld worldA = await createTestWorld("a");
      WormWorld worldB = await createTestWorld("b");
      worldA.startAsServer("nameA");
      worldB.connectTo("a", "nameB");

      for (int i = 0; i < 10; i++) {
        worldA.network().recordTimerStep(0.016);
        worldA.frameDraw(0.016);
        worldB.network().recordTimerStep(0.016);
        worldB.frameDraw(0.016);
      }

      expect(worldA.network().isCommander(), isTrue);
      expect(worldB.network().isCommander(), isFalse);

      // Transient slow timer < 5s must reset once healthy timer rate resumes.
      for (int i = 0; i < 3; i++) {
        worldA.network().recordTimerStep(1.0);
        worldA.frameDraw(0.1);
      }
      expect(worldA.network().slowTimerDurationSeconds(), closeTo(3.0, 0.001));
      expect(worldA.network().isCommander(), isTrue);

      for (int i = 0; i < 40; i++) {
        worldA.network().recordTimerStep(0.016);
        worldA.frameDraw(0.016);
      }
      expect(worldA.network().slowTimerDurationSeconds(), equals(0.0));
      expect(worldA.network().isCommander(), isTrue);

      // Even though physics receives clamped 0.1s steps (~10 FPS drawFps),
      // timer running at 1 Hz (1.0s per step) triggers transfer at 5 seconds.
      for (int i = 0; i < 4; i++) {
        worldA.network().recordTimerStep(1.0);
        worldA.frameDraw(0.1);
      }
      expect(worldA.network().slowTimerDurationSeconds(), closeTo(4.0, 0.001));
      expect(worldA.network().isTimerRateTooLowForCommanding(), isFalse);
      expect(worldA.network().isCommander(), isTrue);

      worldA.network().recordTimerStep(1.0);
      worldA.frameDraw(0.1);

      expect(worldA.network().pendingCommandTransfer(), equals('b'));
      expect(worldB.network().isCommander(), isTrue);
    });

    test('Already backgrounded solo commander transfers command as soon as peer joins', () async {
      logConnectionData = false;
      WormWorld worldA = await createTestWorld("a");
      WormWorld worldB = await createTestWorld("b");
      worldA.startAsServer("nameA");
      worldA.frameDraw(0.016);

      // Commander A sits backgrounded at ~1 Hz for 6 seconds before B joins.
      for (int i = 0; i < 6; i++) {
        worldA.network().recordTimerStep(1.0);
        worldA.frameDraw(0.1);
      }
      expect(worldA.network().isTimerRateTooLowForCommanding(), isTrue);
      expect(worldA.network().isCommander(), isTrue);

      // Peer B joins while A is still backgrounded (~1 Hz timer steps).
      worldB.connectTo("a", "nameB");
      worldA.network().recordTimerStep(1.0);
      worldA.frameDraw(0.1);

      expect(worldA.network().pendingCommandTransfer(), equals('b'));
      expect(worldB.network().isCommander(), isTrue);
    });

    test('Joining peer prefers game commander with lowest latency', () async {
      logConnectionData = false;
      WormWorld commanderHigh = await createTestWorld("a");
      WormWorld commanderLow = await createTestWorld("b");
      WormWorld joiner = await createTestWorld("c", completeLoader: false);

      commanderHigh.startAsServer("HighLatencyHost");
      commanderLow.startAsServer("LowLatencyHost");
      commanderHigh.frameDraw(0.01);
      commanderLow.frameDraw(0.01);

      // Connect joiner to both independent commanders in loader state.
      joiner.network().peer.connectTo("a");
      joiner.network().peer.connectTo("b");

      final ConnectionWrapper connHigh = joiner.network().peer.connections["a"]!;
      final ConnectionWrapper connLow = joiner.network().peer.connections["b"]!;
      connHigh.sampleLatency(const Duration(milliseconds: 220));
      connLow.sampleLatency(const Duration(milliseconds: 25));

      // High-latency commander's GameState arrives first, then low-latency arrives:
      // joiner must switch to the lower-latency commander ('b').
      commanderHigh.network().peer.connections["c"]!.sendSingleUpdate(
          StateUpdate()..gameState = commanderHigh.network().gameState.gameStateProto);
      expect(joiner.network().gameState.gameStateProto.actingCommanderId, equals('a'));

      commanderLow.network().peer.connections["c"]!.sendSingleUpdate(
          StateUpdate()..gameState = commanderLow.network().gameState.gameStateProto);
      expect(joiner.network().gameState.gameStateProto.actingCommanderId, equals('b'));

      // If another high-latency commander ('d') arrives later, keep 'b'.
      WormWorld commanderSlower = await createTestWorld("d");
      commanderSlower.startAsServer("SlowerHost");
      commanderSlower.frameDraw(0.01);
      joiner.network().peer.connectTo("d");
      final ConnectionWrapper connSlower = joiner.network().peer.connections["d"]!;
      connSlower.sampleLatency(const Duration(milliseconds: 300));
      commanderSlower.network().peer.connections["c"]!.sendSingleUpdate(
          StateUpdate()..gameState = commanderSlower.network().gameState.gameStateProto);
      expect(joiner.network().gameState.gameStateProto.actingCommanderId, equals('b'));
      expect(connSlower.closed, isFalse);
      expect(
        joiner.network().joinableGames().map((g) => g.commanderId).toList(),
        equals(<String>['a', 'b', 'd']),
      );
    });

    test('Active games browser keeps multiple commanders, honors targetGameUuid, and updates on teardown', () async {
      logConnectionData = false;
      final WormWorld commanderA = await createTestWorld("a");
      final WormWorld commanderB = await createTestWorld("b");
      final WormWorld joiner = await createTestWorld("c", completeLoader: false);

      commanderA.startAsServer("HostA");
      commanderB.startAsServer("HostB");
      commanderA.frameDraw(0.01);
      commanderB.frameDraw(0.01);

      joiner.network().targetGameUuid =
          commanderA.network().gameState.gameStateProto.gameUuid;

      joiner.network().peer.connectTo("b");
      joiner.network().peer.connectTo("a");
      final ConnectionWrapper connA = joiner.network().peer.connections["a"]!;
      final ConnectionWrapper connB = joiner.network().peer.connections["b"]!;
      connA.sampleLatency(const Duration(milliseconds: 180));
      connB.sampleLatency(const Duration(milliseconds: 15));

      // Even though 'b' has lower latency, targetGameUuid keeps 'a' selected
      // while retaining 'b' in joinableGames() in deterministic commanderId order.
      commanderB.network().peer.connections["c"]!.sendSingleUpdate(
          StateUpdate()..gameState = commanderB.network().gameState.gameStateProto);
      commanderA.network().peer.connections["c"]!.sendSingleUpdate(
          StateUpdate()..gameState = commanderA.network().gameState.gameStateProto);
      expect(joiner.network().gameState.gameStateProto.actingCommanderId, equals('a'));
      expect(connB.closed, isFalse);
      expect(
        joiner.network().joinableGames().map((g) => g.commanderId).toList(),
        equals(<String>['a', 'b']),
      );

      // Selecting 'b' from the active games browser switches actingCommanderId.
      expect(joiner.network().selectJoinableGame('b'), isTrue);
      expect(joiner.network().gameState.gameStateProto.actingCommanderId, equals('b'));

      // Tearing down 'b' removes it from joinableGames() and falls back to 'a'.
      connB.close("teardown");
      joiner.network().peer.tickConnections(0.05, []);
      expect(
        joiner.network().joinableGames().map((g) => g.commanderId).toList(),
        equals(<String>['a']),
      );
      expect(joiner.network().findActiveGameConnection(), isTrue);
      expect(joiner.network().gameState.gameStateProto.actingCommanderId, equals('a'));
    });

    test('Non-commander peer disconnects from signaling server after 10s of stable commander and reconnects when becoming commander',
        () async {
      logConnectionData = false;
      WormWorld worldA = await createTestWorld("a");
      WormWorld worldB = await createTestWorld("b");
      worldA.network().disableCommandTransferHeuristicForTest = true;
      worldB.network().disableCommandTransferHeuristicForTest = true;
      worldA.startAsServer("nameA");
      worldB.connectTo("a", "nameB");

      // Sync both worlds into active game; <10s stays connected to signaling server.
      for (int i = 0; i < 10; i++) {
        worldA.frameDraw(0.1);
        worldB.frameDraw(0.1);
      }
      expect(worldA.network().isCommander(), isTrue);
      expect(worldB.network().isCommander(), isFalse);
      expect(worldA.network().peer.connectedToServer(), isTrue);
      expect(worldB.network().peer.connectedToServer(), isTrue);

      // Step past 10 seconds with stable commander: non-commander disconnects from signaling server.
      for (int i = 0; i < 105; i++) {
        worldA.frameDraw(0.1);
        worldB.frameDraw(0.1);
      }
      expect(worldA.network().peer.connectedToServer(), isTrue);
      expect(worldB.network().peer.connectedToServer(), isFalse);

      // If worldB becomes commander (e.g. command transfer) with open slots, it reconnects.
      worldA.network().transferCommander("b");
      worldA.frameDraw(0.1);
      worldB.frameDraw(0.1);
      expect(worldB.network().isCommander(), isTrue);
      expect(worldB.network().peer.connectedToServer(), isTrue);
    });

    test('Listens for newly added peers only when not part of a game', () async {
      logConnectionData = false;
      WormWorld joiner = await createTestWorld(
        "a",
        setPlayerImage: false,
        selectMap: false,
        completeLoader: false,
        initByteWorld: false,
      );
      final TestServerChannel channelA =
          joiner.network().peer.serverChannel as TestServerChannel;
      expect(joiner.network().isPartOfGame(), isFalse);
      expect(channelA.listeningForNewPeers, isTrue);

      // A new commander ('b') arrives on the signaling server after 'a' already read /status/.
      WormWorld commander = await createTestWorld("b");
      commander.startAsServer("nameB");
      commander.frameDraw(0.05);

      channelA.simulatePeerAdded("b");
      // Let stream microtask deliver the peerAdded event and trigger autoConnectToPeers().
      await Future<void>.delayed(Duration.zero);
      expect(joiner.network().peer.connections.containsKey("b"), isTrue);

      // Ping 'b' and discover its active game; once part of a game, listener turns off.
      for (int i = 0; i < 4; i++) {
        commander.frameDraw(0.05);
        joiner.frameDraw(0.05);
      }
      expect(joiner.network().hasJoinableGame(), isTrue);
      expect(joiner.network().isPartOfGame(), isTrue);
      expect(channelA.listeningForNewPeers, isFalse);
    });

    test('Player at PLAYER_SELECT does not connect to other GameState peers until committed to join',
        () async {
      logConnectionData = false;
      WormWorld commander = await createTestWorld("a");
      WormWorld playerB = await createTestWorld("b");
      commander.startAsServer("nameA");
      playerB.connectTo("a", "nameB");
      for (int i = 0; i < 6; i++) {
        commander.frameDraw(0.05);
        playerB.frameDraw(0.05);
      }
      expect(commander.network().getGameState().playerInfoList(), hasLength(2));

      // Joiner 'c' is in PLAYER_SELECT and discovers commander 'a' (whose GameState includes 'b').
      WormWorld joiner = await createTestWorld(
        "c",
        signalPeerOpen: false,
        setPlayerImage: false,
        selectMap: false,
        completeLoader: false,
        initByteWorld: false,
      );
      await signalOpen(joiner, <String>["a"]);
      for (int i = 0; i < 4; i++) {
        commander.frameDraw(0.05);
        joiner.frameDraw(0.05);
      }

      // While in PLAYER_SELECT, joiner must NOT open a neighbour connection to 'b'.
      expect(joiner.network().hasJoinableGame(), isTrue);
      expect(joiner.network().peer.connections.containsKey("b"), isFalse);

      // Choosing PLAY NOW! commits to joining and immediately connects to 'b'.
      joiner.loader.lobbyNavigator.maybeSelectPlayerOrMap();
      expect(joiner.network().peer.connections.containsKey("b"), isTrue);
    });

    test('SpriteId allocation wraps within local range and avoids player collisions', () async {
      logConnectionData = false;
      WormWorld worldA = await createTestWorld("a");
      WormWorld worldB = await createTestWorld("b");
      worldA.startAsServer("nameA");
      worldB.connectTo("a", "nameB");

      for (int i = 0; i < 5; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      // worldB's playerSprite has id 2000; spawning >1000 local sprites must wrap
      // within [2001, 3000) and never collide with 2000 or 3000.
      expect(worldB.playerSprite!.networkId, equals(playerId(1)));
      for (int i = 0; i < 1100; i++) {
        MovingSprite s = MovingSprite.imageBasedSprite(Vec2(), 0, worldB.imageIndex());
        worldB.spriteIndex.addSprite(s);
        worldB.spriteIndex.putPendingSpritesInWorld();
        expect(s.networkId, greaterThan(playerId(1)));
        expect(s.networkId, lessThan(playerId(2)));
        worldB.spriteIndex.removeSprite(s.networkId!);
        worldB.spriteIndex.removePending();
      }

      // getNextUsablePlayerSpriteId must skip IDs already present in GameState
      // even if their sprite is not currently in SpriteIndex.
      worldA.network().gameState.addPlayerInfo(PlayerInfoProto()
        ..connectionId = "ghost"
        ..name = "ghost"
        ..spriteId = playerId(2));
      expect(worldA.network().gameState.getNextUsablePlayerSpriteId(worldA),
          equals(playerId(3)));

      // removeByConnectionId must never mutate worldA's own playerSprite.networkType.
      worldA.network().gameState.addPlayerInfo(PlayerInfoProto()
        ..connectionId = "colliding"
        ..name = "colliding"
        ..spriteId = worldA.playerSprite!.networkId!);
      worldA.network().gameState.removeByConnectionId(worldA, "colliding");
      expect(worldA.playerSprite!.networkType, equals(NetworkType.LOCAL));
    });

    test('GracefulGoodbye_printsPlayerDisconnectedAndRemovesPlayer', () async {
      logConnectionData = false;
      WormWorld worldA = await createTestWorld("a");
      WormWorld worldB = await createTestWorld("b");
      WormWorld worldC = await createTestWorld("c");
      worldA.startAsServer("nameA");
      worldB.connectTo("a", "nameB");
      worldC.connectTo("a", "nameC");
      worldB.network().getServerConnection()?.sendClientEnter();
      worldC.network().getServerConnection()?.sendClientEnter();

      for (int i = 0; i < 10; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      // Client B disconnects gracefully (e.g. closing tab).
      worldB.network().sendGoodbye("tab closing");

      // Both remaining peers immediately receive goodbye and show "<name> disconnected".
      expect(
          worldA.hudMessages.messages.where((m) => m.message == "nameB disconnected").length,
          equals(1));
      expect(
          worldC.hudMessages.messages.where((m) => m.message == "nameB disconnected").length,
          equals(1));

      // Advance a few frames so closed connections and sprites are cleaned up.
      for (int i = 0; i < 5; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      expect(worldA, isGameStateOf({playerId(0): "nameA", playerId(2): "nameC"}).withCommanderId('a'));
      expect(worldC, isGameStateOf({playerId(0): "nameA", playerId(2): "nameC"}).withCommanderId('a'));
      // Commander broadcast must not create a duplicate disconnect banner on C.
      expect(
          worldC.hudMessages.messages.where((m) => m.message == "nameB disconnected").length,
          equals(1));

      // Now Commander A transfers command and sends goodbye.
      worldA.network().transferCommander("tab closing");
      worldA.network().sendGoodbye("tab closing");
      expect(
          worldC.hudMessages.messages.where((m) => m.message == "nameA disconnected").length,
          equals(1));

      for (int i = 0; i < 5; i++) {
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
      }
      expect(worldC, isGameStateOf({playerId(2): "nameC"}).withCommanderId('c'));
      expect(worldC, hasSpecifiedConnections([]));
    });

    test('NonCommanderReceivesPlayerSprite_OverCommanderKeyframeWhenAsymmetric', () async {
      ConnectionWrapper.THROW_SEND_ERRORS_FOR_TEST = false;
      logConnectionData = false;
      WormWorld worldA = await createTestWorld("commander");
      WormWorld worldB = await createTestWorld("client1");
      WormWorld worldC = await createTestWorld("client2");

      TestConnectionFactory connectionFactory =
          getIt<ConnectionFactory>() as TestConnectionFactory;
      worldA.startAsServer("nameA");
      worldA.frameDraw();

      // Block direct client1 <-> client2 connections so sprites must traverse
      // commander.
      connectionFactory
          .failConnection('client1', 'client2')
          .failConnection('client2', 'client1');

      worldB.connectTo('commander', "nameB");
      worldC.connectTo('commander', "nameC");

      // Simulate asymmetric/stale connectionInfo where commander thinks client1
      // is connected to client2, even though client2 has no connection to client1.
      worldA.network().gameState.playerInfoByConnectionId('client1')!
          .connectionInfo.add(ConnectionInfoProto()
            ..id = 'client2'
            ..latencyMillis = 20);

      // Step ONLY commander's keyframes (even without client1 sending updates,
      // e.g. while client1 is still loading) and client2's frameDraw.
      for (int i = 0; i < 6; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 2);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 2);
      }

      // client2 MUST have received client1's LocalPlayerSprite via commander's
      // keyframe despite the one-sided connectionInfo.
      expect(worldC.spriteIndex[playerId(1)], isA<LocalPlayerSprite>());
      // And drawPlayerStats must safely render even if a player sprite is missing.
      worldC.spriteIndex.removeSprite(playerId(1));
      worldC.spriteIndex.removePending();
      expect(worldC.spriteIndex[playerId(1)], isNull);
      expect(() => drawPlayerStats(
          worldC.byteWorld.canvas!.context2D, worldC, 800, 600,
          worldC.spriteIndex, worldC.imageIndex(), false, false),
          returnsNormally);
    });

    test('E2E_TransientSendFailuresSurviveAndRecoverWithinTwoSeconds', () async {
      ConnectionWrapper.THROW_SEND_ERRORS_FOR_TEST = false;
      logConnectionData = false;
      WormWorld worldA = await createTestWorld("a");
      WormWorld worldB = await createTestWorld("b");
      worldA.startAsServer("nameA");
      worldB.connectTo("a", "nameB");

      for (int i = 0; i < 6; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
      }
      expect(worldA, hasSpecifiedConnections(['b']).isValidGameConnections());
      expect(worldB, hasSpecifiedConnections(['a']).isValidGameConnections());

      // Manually trigger transient send errors on b -> a for 1.5 seconds (< 2s).
      // Note: testConnections[remoteId] holds TestConnections pointing TO remoteId.
      final TestConnection connBtoA = testConnections['a']!
          .firstWhere((c) => c.getOtherEnd()?.id == 'b');
      connBtoA.throwOnSend = true;

      for (int i = 0; i < 15; i++) {
        worldB.frameDraw(0.1);
        worldA.frameDraw(0.1);
      }
      // Connection must survive < 2s of send failures.
      expect(worldB.network().peer.hasConnectionTo('a'), isTrue);
      expect(worldB.network().getServerConnection()!.isClosedConnection(), isFalse);

      // Recover transport; movement updates should flow again.
      connBtoA.throwOnSend = false;
      final LocalPlayerSprite spriteB = worldB.spriteIndex[playerId(1)] as LocalPlayerSprite;
      spriteB.position = Vec2(33.0, 22.0);
      spriteB.velocity = Vec2();
      for (int i = 0; i < 6; i++) {
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
      }
      expect(worldA.spriteIndex[playerId(1)]!.position.x, closeTo(33.0, 2.0));

      // Now sustain send errors for > 2 seconds: connection must close cleanly.
      connBtoA.throwOnSend = true;
      for (int i = 0; i < 25; i++) {
        worldB.frameDraw(0.1);
        worldA.frameDraw(0.1);
      }
      expect(worldB.network().peer.hasConnectionTo('a'), isFalse);
    });

    test('E2E_ClientToClientConnectionDroppedMidGame_CommanderFallbackKeepsSpritesSynced', () async {
      ConnectionWrapper.THROW_SEND_ERRORS_FOR_TEST = false;
      logConnectionData = false;
      WormWorld worldA = await createTestWorld("a");
      WormWorld worldB = await createTestWorld("b");
      WormWorld worldC = await createTestWorld("c");
      worldA.startAsServer("nameA");
      worldB.connectTo("a", "nameB");
      worldC.connectTo("a", "nameC");
      worldB.network().getServerConnection()?.sendClientEnter();
      worldC.network().getServerConnection()?.sendClientEnter();

      for (int i = 0;
          i < 60 &&
              (worldB.playerSprite?.inGame() != true ||
                  worldC.playerSprite?.inGame() != true);
          i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
      }
      expect(worldB.playerSprite?.inGame(), isTrue);
      expect(worldC.playerSprite?.inGame(), isTrue);
      expect(worldB, hasSpecifiedConnections(['a', 'c']).isValidGameConnections());
      expect(worldC, hasSpecifiedConnections(['a', 'b']).isValidGameConnections());

      // Manually kill ONLY the direct client-to-client (b <-> c) transport mid-game,
      // and configure the test factory so subsequent auto-heal attempts also fail.
      final TestConnectionFactory connectionFactory =
          getIt<ConnectionFactory>() as TestConnectionFactory;
      connectionFactory
          .failConnection('b', 'c', closeImmediately: true)
          .failConnection('c', 'b', closeImmediately: true);
      for (TestConnection c in testConnections['b']!) {
        if (c.getOtherEnd()?.id == 'c') {
          c.close();
        }
      }

      // Drop b's sprite on c to verify full re-creation via commander fallback.
      worldC.spriteIndex.removeSprite(playerId(1));
      worldC.spriteIndex.removePending();
      expect(worldC.spriteIndex[playerId(1)], isNull);

      final LocalPlayerSprite spriteB = worldB.spriteIndex[playerId(1)] as LocalPlayerSprite;
      spriteB.position = Vec2(41.0, 25.0);
      spriteB.velocity = Vec2();

      // Advance past the 2-second send-failure timeout on b <-> c plus keyframes
      // so ClientStatusData updates and Commander A resumes forwarding b -> c.
      for (int i = 0; i < 35; i++) {
        worldB.frameDraw(0.1);
        worldA.frameDraw(0.1);
        worldC.frameDraw(0.1);
      }

      // Direct b <-> c link is closed, while commander links stay alive.
      expect(worldB.network().peer.hasConnectionTo('c'), isFalse);
      expect(worldC.network().peer.hasConnectionTo('b'), isFalse);
      expect(worldB.network().peer.hasConnectionTo('a'), isTrue);
      expect(worldC.network().peer.hasConnectionTo('a'), isTrue);

      // c must have re-created b's sprite and received its new position via commander A!
      expect(worldC.spriteIndex[playerId(1)], isA<LocalPlayerSprite>());
      expect(worldC.spriteIndex[playerId(1)]!.position.x, closeTo(41.0, 2.0));
    });

    test('E2E_EarlyAutoConnectBeforeJoin_PromotesClientToClientAndTransfersSprites', () async {
      logConnectionData = false;
      WormWorld worldA = await createTestWorld("a");
      WormWorld worldB = await createTestWorld("b");
      WormWorld worldC = await createTestWorld("c");
      worldA.startAsServer("nameA");
      worldB.connectTo("a", "nameB");
      worldB.network().getServerConnection()?.sendClientEnter();

      for (int i = 0; i < 8; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      // Reproduce autoConnectToPeers(): c connects directly to non-commander b
      // BEFORE c has joined a's GameState (neither end marks client-to-client).
      worldC.network().peer.connectTo("b");
      expect(worldB.network().peer.connections['c']!.isValidGameConnection(), isFalse);
      expect(worldC.network().peer.connections['b']!.isValidGameConnection(), isFalse);

      // Now c joins Commander A.
      worldC.connectTo("a", "nameC");
      worldC.network().getServerConnection()?.sendClientEnter();
      for (int i = 0;
          i < 60 &&
              (worldB.playerSprite?.inGame() != true ||
                  worldC.playerSprite?.inGame() != true);
          i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
      }
      expect(worldB.playerSprite?.inGame(), isTrue);
      expect(worldC.playerSprite?.inGame(), isTrue);

      // Both sides of the early b <-> c connection must be promoted to valid
      // game connections and all 3 worlds must have all 3 player sprites.
      expect(worldB.network().peer.connections['c']!.isValidGameConnection(), isTrue);
      expect(worldC.network().peer.connections['b']!.isValidGameConnection(), isTrue);
      for (WormWorld w in [worldA, worldB, worldC]) {
        expect(w.spriteIndex[playerId(0)], isA<LocalPlayerSprite>());
        expect(w.spriteIndex[playerId(1)], isA<LocalPlayerSprite>());
        expect(w.spriteIndex[playerId(2)], isA<LocalPlayerSprite>());
      }
    });

    test('E2E_CommanderMigrationWithMissingSprite_NewCommanderForwardsPlayerSpriteToOtherClients', () async {
      ConnectionWrapper.THROW_SEND_ERRORS_FOR_TEST = false;
      logConnectionData = false;
      WormWorld worldA = await createTestWorld("a");
      WormWorld worldB = await createTestWorld("b");
      WormWorld worldC = await createTestWorld("c");
      WormWorld worldD = await createTestWorld("d");

      TestConnectionFactory connectionFactory =
          getIt<ConnectionFactory>() as TestConnectionFactory;
      // Block direct c <-> d so d's sprite MUST be forwarded through the commander.
      connectionFactory
          .failConnection('c', 'd')
          .failConnection('d', 'c');

      worldA.startAsServer("nameA");
      worldB.connectTo("a", "nameB");
      worldB.network().getServerConnection()!.sendClientEnter();
      worldC.connectTo("a", "nameC");
      worldC.network().getServerConnection()!.sendClientEnter();
      worldD.connectTo("a", "nameD");
      worldD.network().getServerConnection()!.sendClientEnter();

      for (int i = 0; i < 12; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldD.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      // Remove d's sprite from BOTH b (the soon-to-be commander) and c right
      // before commander a dies, reproducing a commander migration where the
      // new commander creates d's sprite via CreateSpriteFromNetwork.
      worldB.spriteIndex.removeSprite(playerId(3));
      worldB.spriteIndex.removePending();
      worldC.spriteIndex.removeSprite(playerId(3));
      worldC.spriteIndex.removePending();
      expect(worldB.spriteIndex[playerId(3)], isNull);
      expect(worldC.spriteIndex[playerId(3)], isNull);

      // Kill Commander A cleanly.
      for (TestConnection conn in List.of(testConnections['a']!)) {
        conn.signalClose();
      }

      for (int i = 0; i < 18; i++) {
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldD.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      // b is elected new commander, recreates d's sprite as REMOTE_FORWARD, and
      // forwards it to c despite c <-> d having no direct link.
      expect(worldB.network().isCommander(), isTrue);
      expect(worldB.spriteIndex[playerId(3)], isA<LocalPlayerSprite>());
      expect(worldB.spriteIndex[playerId(3)]!.networkType, equals(NetworkType.REMOTE_FORWARD));
      expect(worldC.spriteIndex[playerId(3)], isA<LocalPlayerSprite>());

      // Verify drawWinView also handles a missing winner sprite without throwing.
      worldC.network().gameState.gameStateProto.winnerPlayerId = 'd';
      worldC.spriteIndex.removeSprite(playerId(3));
      worldC.spriteIndex.removePending();
      final LocalPlayerSprite playerC = worldC.spriteIndex[playerId(2)] as LocalPlayerSprite;
      playerC.info.inGame = false;
      expect(() => drawWinView(
          worldC.byteWorld.canvas!.context2D, worldC, 800, 600,
          playerC, worldC.spriteIndex, worldC.imageIndex()),
          returnsNormally);
    });

    test('ConvertToCommander_skipsClosedAndInactiveConnections', () async {
      // Strict mode: sending on any closed TestConnection throws immediately.
      ConnectionWrapper.THROW_SEND_ERRORS_FOR_TEST = true;
      logConnectionData = false;
      WormWorld worldA = await createTestWorld("a");
      WormWorld worldB = await createTestWorld("b");
      WormWorld worldC = await createTestWorld("c");
      worldA.startAsServer("nameA");
      worldB.connectTo("a", "nameB");
      worldC.connectTo("a", "nameC");
      worldB.network().getServerConnection()?.sendClientEnter();
      worldC.network().getServerConnection()?.sendClientEnter();

      for (int i = 0; i < 8; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      // Close BOTH commander 'a' and peer 'c' on worldB before ticking so
      // removeClosedConnection('a') passes a connections map to
      // convertToCommander that still contains already-closed 'c'.
      for (TestConnection conn in List.of(testConnections['a']!)) {
        conn.signalClose();
        conn.close();
      }
      for (TestConnection conn in List.of(testConnections['c']!)) {
        conn.signalClose();
        conn.close();
      }

      // Must not attempt sendPing() on closed 'c' or recycle 'c' into GameState.
      expect(() => worldB.frameDraw(KEY_FRAME_DEFAULT / 5), returnsNormally);
      expect(worldB.network().isCommander(), isTrue);
      expect(worldB, isGameStateOf({playerId(1): "nameB"}).withCommanderId('b'));
    });

    test('E2E_PartialMesh_CommanderAllPeersOnlyOneClientPairWorks_FullGameFlow', () async {
      ConnectionWrapper.THROW_SEND_ERRORS_FOR_TEST = false;
      logConnectionData = false;
      WormWorld worldA = await createTestWorld("a");
      WormWorld worldB = await createTestWorld("b");
      WormWorld worldC = await createTestWorld("c");
      WormWorld worldD = await createTestWorld("d");
      final List<WormWorld> allWorlds = [worldA, worldB, worldC, worldD];
      for (WormWorld w in allWorlds) {
        w.network().disableCommandTransferHeuristicForTest = true;
        w.byteWorld.setWorldImage(w.imageIndex().imageFactory.createWithSize(300, 200));
        while (!w.byteWorld.bedrockComputed()) {
          w.byteWorld.bedrockStep();
        }
      }

      // Topology: Commander 'a' connects to all peers ('b', 'c', 'd'), while
      // non-commander peers CANNOT connect to each other EXCEPT 'c' <-> 'd'.
      TestConnectionFactory connectionFactory =
          getIt<ConnectionFactory>() as TestConnectionFactory;
      connectionFactory
          .failConnection('b', 'c')
          .failConnection('c', 'b')
          .failConnection('b', 'd')
          .failConnection('d', 'b');

      worldA.startAsServer("nameA");
      worldB.connectTo("a", "nameB");
      worldB.network().getServerConnection()!.sendClientEnter();
      worldC.connectTo("a", "nameC");
      worldC.network().getServerConnection()!.sendClientEnter();
      worldD.connectTo("a", "nameD");
      worldD.network().getServerConnection()!.sendClientEnter();

      // Step enough frames for initial spawn timers (1.0s) and keyframes to sync.
      for (int i = 0; i < 16; i++) {
        for (WormWorld w in allWorlds) {
          w.frameDraw(0.1);
        }
      }

      // 1) Verify partial-mesh connection topology and 4-player GameState/sprites.
      expect(worldA, hasSpecifiedConnections(['b', 'c', 'd']).isValidGameConnections());
      expect(worldB.network().safeActiveConnections().keys.toSet(), equals({'a'}));
      expect(worldC, hasSpecifiedConnections(['a', 'd']).isValidGameConnections());
      expect(worldD, hasSpecifiedConnections(['a', 'c']).isValidGameConnections());

      final Map<int, String> expectedPlayers = {
        playerId(0): "nameA",
        playerId(1): "nameB",
        playerId(2): "nameC",
        playerId(3): "nameD",
      };
      for (WormWorld w in allWorlds) {
        expect(w, isGameStateOf(expectedPlayers).withCommanderId('a'));
        for (int pid in expectedPlayers.keys) {
          LocalPlayerSprite? ps = w.spriteIndex[pid] as LocalPlayerSprite?;
          expect(ps, isNotNull, reason: "${w} missing sprite $pid");
          expect(ps!.inGame(), isTrue, reason: "${w} sprite $pid not inGame");
        }
        // Confirmed mutual P2P link exists ONLY between c and d among clients.
        GameState gs = w.network().getGameState();
        expect(gs.isConnected('c', 'd') && gs.isConnected('d', 'c'), isTrue);
        expect(gs.isConnected('b', 'c'), isFalse);
        expect(gs.isConnected('b', 'd'), isFalse);
      }

      // 2) Verify movement, grappling hook (Rope), particles, and chat messages
      // from isolated peer 'b' reach 'c' and 'd' via commander 'a', and vice versa.
      final LocalPlayerSprite bOnB = worldB.spriteIndex[playerId(1)] as LocalPlayerSprite;
      bOnB.position = Vec2(28.0, 22.0);
      bOnB.velocity = Vec2.ZERO;
      bOnB.gun.angle = 0.25;
      Rope ropeB = Rope.createWithOwner(worldB, bOnB, -pi / 2, 250.0);
      worldB.addSprite(ropeB);
      Particles jetParticlesB = Particles(
          worldB, bOnB, Vec2(28.0, 22.0), Vec2(0.0, 40.0),
          radius: 6.0, count: 4, lifeTime: 80,
          particleType: ParticleEffects_ParticleType.SODA)
        ..sendToNetwork = true;
      worldB.addSprite(jetParticlesB);
      worldB.displayHudMessageAndSendToNetwork("nameB: hello from isolated peer");

      final LocalPlayerSprite cOnC = worldC.spriteIndex[playerId(2)] as LocalPlayerSprite;
      cOnC.position = Vec2(48.0, 22.0);
      cOnC.velocity = Vec2.ZERO;
      Rope ropeC = Rope.createWithOwner(worldC, cOnC, -pi / 2, 250.0);
      worldC.addSprite(ropeC);

      for (int i = 0; i < 8; i++) {
        for (WormWorld w in allWorlds) {
          w.frameDraw(0.1);
        }
      }

      // Isolated 'b' updates reached 'c' and 'd' through commander 'a'.
      expect(worldC.spriteIndex[ropeB.networkId!], isA<Rope>());
      expect(worldD.spriteIndex[ropeB.networkId!], isA<Rope>());
      expect((worldD.spriteIndex[ropeB.networkId!] as Rope).ownerId, equals('b'));
      expect(
          worldC.hudMessages.messages
              .any((m) => m.message == "nameB: hello from isolated peer"),
          isTrue);
      expect(
          worldD.hudMessages.messages
              .any((m) => m.message == "nameB: hello from isolated peer"),
          isTrue);
      expect(
          worldD.spriteIndex.spriteIds().any((id) => worldD.spriteIndex[id] is Particles),
          isTrue);

      // And 'c's rope reached BOTH direct peer 'd' AND isolated peer 'b'!
      expect(worldD.spriteIndex[ropeC.networkId!], isA<Rope>());
      expect(worldB.spriteIndex[ropeC.networkId!], isA<Rope>());

      // Removing 'b' and 'c' ropes propagates removal and stationary positions sync cleanly.
      worldB.removeSprite(ropeB.networkId!);
      worldC.removeSprite(ropeC.networkId!);
      for (WormWorld w in allWorlds) {
        w.frameDraw(0.05);
      }
      bOnB.gravityAffect = 0.0;
      cOnC.gravityAffect = 0.0;
      bOnB.position = Vec2(32.0, 22.0);
      bOnB.velocity = Vec2.ZERO;
      cOnC.position = Vec2(120.0, 22.0);
      cOnC.velocity = Vec2.ZERO;
      for (int i = 0; i < 8; i++) {
        for (WormWorld w in allWorlds) {
          w.frameDraw(0.1);
        }
      }
      for (WormWorld w in allWorlds) {
        expect(w.spriteIndex[ropeB.networkId!], isNull);
        expect(w.spriteIndex[ropeC.networkId!], isNull);
      }
      expect(worldC.spriteIndex[playerId(1)]!.position.x, closeTo(32.0, 1.0));
      expect(worldD.spriteIndex[playerId(1)]!.position.x, closeTo(32.0, 1.0));
      expect(worldB.spriteIndex[playerId(2)]!.position.x, closeTo(120.0, 1.0));
      expect(worldD.spriteIndex[playerId(2)]!.position.x, closeTo(120.0, 1.0));

      // 3) Combat, terrain destruction, kill, scoreboard, and respawn across partial mesh:
      // Paint a destructible terrain wall at x=48..75, y=30..70, place 'c' right
      // at its front face with 5 HP, and have isolated 'b' at x=2 fire Shotgun into it!
      WeaponState.random = Random(1);
      for (WormWorld w in allWorlds) {
        w.byteWorld.clearAt(Vec2(50, 50), 80.0);
        w.byteWorld.fillRectAt(Vec2(48, 30), Vec2(28, 40), "#8b5a2b");
        for (int pid in expectedPlayers.keys) {
          (w.spriteIndex[pid] as LocalPlayerSprite)
            ..gravityAffect = 0.0
            ..flags |= Sprite.FLAG_NO_GRAVITY;
        }
        // Move bystanders 'a' and 'd' out of the firing lane so they don't intercept pellets.
        (w.spriteIndex[playerId(0)] as LocalPlayerSprite)
          ..position = Vec2(2.0, 5.0)
          ..velocity = Vec2.ZERO
          ..collision = false;
        (w.spriteIndex[playerId(3)] as LocalPlayerSprite)
          ..position = Vec2(55.0, 5.0)
          ..velocity = Vec2.ZERO
          ..collision = false;
        (w.spriteIndex[playerId(1)] as LocalPlayerSprite)
          ..position = Vec2(2.0, 48.0)
          ..velocity = Vec2.ZERO
          ..angle = 0.0
          ..gun.angle = 0.0;
        (w.spriteIndex[playerId(2)] as LocalPlayerSprite)
          ..position = Vec2(58.0, 48.0)
          ..velocity = Vec2.ZERO;
      }
      expect(worldD.byteWorld.isSolid(52, 48), isTrue);

      final LocalPlayerSprite cOnA = worldA.spriteIndex[playerId(2)] as LocalPlayerSprite;
      cOnA.health = 5;
      // Weapon index 0 ("Banana pancake") spawns a BananaCake (50 dmg, radius 50,
      // explodeAfter 4.0s) that transfers to all peers, then explodes and spawns bananas!
      final LocalPlayerSprite bOnA = worldA.spriteIndex[playerId(1)] as LocalPlayerSprite;
      bOnB.weaponState!.selectedWeaponIndex = 0;
      bOnA.weaponState!.selectedWeaponIndex = 0;

      // Sync positions onto commander before firing.
      for (int i = 0; i < 4; i++) {
        for (WormWorld w in allWorlds) {
          w.frameDraw(KEY_FRAME_DEFAULT / 2);
        }
      }

      // Press Fire on isolated client 'b' -> syncs KeyState to 'a' -> 'a' spawns
      // BananaCake -> syncs projectile to 'b', 'c', 'd' -> explodes at (50, 48) ->
      // ByteWorldDestruction + kill syncs to all 4 worlds!
      int fireKey = bOnB.getControls()['Fire']!;
      worldB.localKeyState.onKeyDown(fireKey);
      worldA.frameDraw(0.01);
      worldA.frameDraw(0.01);
      worldB.localKeyState.onKeyUp(fireKey);

      final WorldDamageProjectile cake = worldA.spriteIndex
          .spriteIds()
          .map((id) => worldA.spriteIndex[id])
          .whereType<WorldDamageProjectile>()
          .first;
      // Keep the BananaCake right next to the wall & 'c' while syncing to all clients.
      cake.gravityAffect = 0.0;
      cake.flags |= Sprite.FLAG_NO_GRAVITY;
      cake.velocity = Vec2.ZERO;
      cake.collision = false;
      cake.position = Vec2(50.0, 48.0);
      for (int i = 0; i < 6; i++) {
        for (WormWorld w in allWorlds) {
          w.frameDraw(0.1);
        }
      }
      // All 4 worlds (including isolated 'b' and 'd') received the live projectile!
      for (WormWorld w in allWorlds) {
        expect(w.spriteIndex.hasSprite(cake.networkId!), isTrue,
            reason: "Projectile did not sync to $w");
      }

      // Advance past explodeAfter (4.0s) so BananaCake detonates (radius 50, 50 dmg).
      for (int i = 0; i < 40; i++) {
        for (WormWorld w in allWorlds) {
          w.frameDraw(0.1);
        }
      }

      // Terrain at (52, 48) was destroyed on all 4 worlds (including isolated 'b' & 'd').
      for (WormWorld w in allWorlds) {
        expect(w.byteWorld.isSolid(52, 48), isFalse,
            reason: "ByteWorldDestruction did not sync to $w");
        PlayerInfoProto infoB = w.network().getGameState().playerInfoByConnectionId('b')!;
        PlayerInfoProto infoC = w.network().getGameState().playerInfoByConnectionId('c')!;
        expect(infoB.score, equals(1), reason: "Score for 'b' did not sync to $w");
        expect(infoC.deaths, equals(1), reason: "Death for 'c' did not sync to $w");
        expect(infoC.inGame, isFalse);
        expect(() => drawPlayerStats(
            w.byteWorld.canvas!.context2D, w, 800, 600,
            w.spriteIndex, w.imageIndex(), false, true), returnsNormally);
      }

      // Advance past RESPAWN_TIME (6.0s) and verify 'c' respawns across all 4 worlds.
      for (int i = 0; i < 65; i++) {
        for (WormWorld w in allWorlds) {
          w.frameDraw(0.1);
        }
      }
      for (WormWorld w in allWorlds) {
        PlayerInfoProto infoC = w.network().getGameState().playerInfoByConnectionId('c')!;
        expect(infoC.inGame, isTrue, reason: "'c' did not respawn on $w");
      }
    });

    test('E2E_PartialMesh_GracefulCommanderLeave_ElectsMostConnectedPeer', () async {
      ConnectionWrapper.THROW_SEND_ERRORS_FOR_TEST = false;
      logConnectionData = false;
      WormWorld worldA = await createTestWorld("a");
      WormWorld worldB = await createTestWorld("b");
      WormWorld worldC = await createTestWorld("c");
      WormWorld worldD = await createTestWorld("d");
      final List<WormWorld> allWorlds = [worldA, worldB, worldC, worldD];
      for (WormWorld w in allWorlds) {
        w.network().disableCommandTransferHeuristicForTest = true;
        w.byteWorld.setWorldImage(w.imageIndex().imageFactory.createWithSize(300, 200));
        while (!w.byteWorld.bedrockComputed()) {
          w.byteWorld.bedrockStep();
        }
      }

      // Only 'c' <-> 'd' can connect among clients; 'b' is only connected to 'a'.
      TestConnectionFactory connectionFactory =
          getIt<ConnectionFactory>() as TestConnectionFactory;
      connectionFactory
          .failConnection('b', 'c')
          .failConnection('c', 'b')
          .failConnection('b', 'd')
          .failConnection('d', 'b');

      worldA.startAsServer("nameA");
      worldB.connectTo("a", "nameB");
      worldB.network().getServerConnection()!.sendClientEnter();
      worldC.connectTo("a", "nameC");
      worldC.network().getServerConnection()!.sendClientEnter();
      worldD.connectTo("a", "nameD");
      worldD.network().getServerConnection()!.sendClientEnter();

      for (int i = 0; i < 12; i++) {
        for (WormWorld w in allWorlds) {
          w.frameDraw(0.1);
        }
      }

      // Give isolated 'b' the HIGHEST FPS (60) and lowest alphabetical ID ('b'),
      // while 'c' has 45 FPS and 'd' has 55 FPS.
      // Because 'c' and 'd' have 1 confirmed peer connection ('c'<->'d') vs 'b's 0,
      // commander election MUST ignore 'b' and pick 'd' (most connections, then highest FPS).
      worldB.drawFps().setFpsForTest(60.0);
      worldC.drawFps().setFpsForTest(45.0);
      worldD.drawFps().setFpsForTest(55.0);
      for (int i = 0; i < 12; i++) {
        for (WormWorld w in allWorlds) {
          w.frameDraw(0.1);
        }
      }

      expect(worldA.network().transferCommander("tab closing"), isTrue);
      expect(worldA.network().pendingCommandTransfer(), equals('d'));
      worldA.network().sendGoodbye("tab closing");

      // Deliberately tick worldC BEFORE worldD to verify worldC already knows 'd'
      // took command and does NOT split-brain elect 'c' on seeing 'a's goodbye.
      for (int i = 0; i < 10; i++) {
        worldC.frameDraw(0.1);
        worldD.frameDraw(0.1);
        worldB.frameDraw(0.1);
      }

      // 'c' and 'd' stay in a healthy 2-player game with 'd' as commander!
      expect(worldD.network().isCommander(), isTrue);
      expect(worldC.network().isCommander(), isFalse);
      expect(worldD, isGameStateOf({playerId(2): "nameC", playerId(3): "nameD"}).withCommanderId('d'));
      expect(worldC, isGameStateOf({playerId(2): "nameC", playerId(3): "nameD"}).withCommanderId('d'));
      expect(worldD, hasSpecifiedConnections(['c']).isValidGameConnections());
      expect(worldC, hasSpecifiedConnections(['d']).isValidGameConnections());

      // Isolated 'b' had no path to 'c' or 'd', so it cleanly became solo commander
      // of its own 1-player game and reconnected to the signaling server.
      expect(worldB.network().isCommander(), isTrue);
      expect(worldB, isGameStateOf({playerId(1): "nameB"}).withCommanderId('b'));
      expect(worldB, isConnectedToServer(true));
    });

    test('E2E_PartialMesh_AbruptCommanderDrop_ElectsMostConnectedPeer', () async {
      ConnectionWrapper.THROW_SEND_ERRORS_FOR_TEST = false;
      logConnectionData = false;

      // Sub-case 1: Commander 'a' + isolated 'b' + connected pair 'c' <-> 'd'.
      // When 'a' crashes abruptly, 'c' and 'd' elect 'c' and stay together,
      // while isolated 'b' becomes solo commander.
      WormWorld worldA = await createTestWorld("a");
      WormWorld worldB = await createTestWorld("b");
      WormWorld worldC = await createTestWorld("c");
      WormWorld worldD = await createTestWorld("d");
      TestConnectionFactory connectionFactory =
          getIt<ConnectionFactory>() as TestConnectionFactory;
      connectionFactory
          .failConnection('b', 'c')
          .failConnection('c', 'b')
          .failConnection('b', 'd')
          .failConnection('d', 'b');

      worldA.startAsServer("nameA");
      worldB.connectTo("a", "nameB");
      worldB.network().getServerConnection()!.sendClientEnter();
      worldC.connectTo("a", "nameC");
      worldC.network().getServerConnection()!.sendClientEnter();
      worldD.connectTo("a", "nameD");
      worldD.network().getServerConnection()!.sendClientEnter();

      for (int i = 0; i < 15; i++) {
        worldA.frameDraw(0.1);
        worldB.frameDraw(0.1);
        worldC.frameDraw(0.1);
        worldD.frameDraw(0.1);
      }

      for (TestConnection conn in List.of(testConnections['a']!)) {
        conn.signalClose();
      }
      for (int i = 0; i < 15; i++) {
        worldB.frameDraw(0.1);
        worldC.frameDraw(0.1);
        worldD.frameDraw(0.1);
      }

      expect(worldC, isGameStateOf({playerId(2): "nameC", playerId(3): "nameD"}).withCommanderId('c'));
      expect(worldD, isGameStateOf({playerId(2): "nameC", playerId(3): "nameD"}).withCommanderId('c'));
      expect(worldB, isGameStateOf({playerId(1): "nameB"}).withCommanderId('b'));

      // Sub-case 2: Commander 'a' + clients 'b', 'c', 'd' where 'b' <-> 'c' fails
      // while 'b' <-> 'd' AND 'c' <-> 'd' succeed!
      // Alphabetically 'b' < 'c' < 'd', so pure ID order would pick 'b' and lose 'c',
      // whereas connection-count priority elects 'd' (2 peer connections vs 1),
      // keeping ALL THREE surviving players ('b', 'c', 'd') in the game together!
      clearEnvironment();
      WormWorld hubA = await createTestWorld("a");
      WormWorld peerB = await createTestWorld("b");
      WormWorld peerC = await createTestWorld("c");
      WormWorld hubD = await createTestWorld("d");
      connectionFactory = getIt<ConnectionFactory>() as TestConnectionFactory;
      connectionFactory
          .failConnection('b', 'c')
          .failConnection('c', 'b');

      hubA.startAsServer("nameA");
      peerB.connectTo("a", "nameB");
      peerC.connectTo("a", "nameC");
      hubD.connectTo("a", "nameD");

      for (int i = 0; i < 15; i++) {
        hubA.frameDraw(0.1);
        peerB.frameDraw(0.1);
        peerC.frameDraw(0.1);
        hubD.frameDraw(0.1);
      }
      expect(peerB.network().safeActiveConnections().keys.toSet(), equals({'a', 'd'}));
      expect(peerC, hasSpecifiedConnections(['a', 'd']).isValidGameConnections());
      expect(hubD, hasSpecifiedConnections(['a', 'b', 'c']).isValidGameConnections());

      // Abruptly kill Commander 'a'.
      for (TestConnection conn in List.of(testConnections['a']!)) {
        conn.signalClose();
      }
      for (int i = 0; i < 15; i++) {
        peerB.frameDraw(0.1);
        peerC.frameDraw(0.1);
        hubD.frameDraw(0.1);
      }

      // All 3 peers unanimously elect 'd' (most connections) and stay in the same game!
      final Map<int, String> survivingThree = {
        playerId(1): "nameB",
        playerId(2): "nameC",
        playerId(3): "nameD",
      };
      expect(hubD, isGameStateOf(survivingThree).withCommanderId('d'));
      expect(peerB, isGameStateOf(survivingThree).withCommanderId('d'));
      expect(peerC, isGameStateOf(survivingThree).withCommanderId('d'));

      // Verify new commander 'd' actively forwards 'b' <-> 'c' movement!
      final LocalPlayerSprite bSprite = peerB.spriteIndex[playerId(1)] as LocalPlayerSprite;
      bSprite.position = Vec2(35.0, 33.0);
      bSprite.velocity = Vec2.ZERO;
      for (int i = 0; i < 8; i++) {
        peerB.frameDraw(0.1);
        hubD.frameDraw(0.1);
        peerC.frameDraw(0.1);
      }
      expect(peerC.spriteIndex[playerId(1)]!.position.x, closeTo(35.0, 3.0));
    });

    test('Simultaneous offer collision (glare) resolves via lexicographical ID tie-breaker', () async {
      WormWorld worldA = await createTestWorld("a");
      WormWorld worldB = await createTestWorld("b");

      // Place unopened outbound ConnectionWrappers on both sides (simulating glare
      // before either signaling offer has arrived).
      final ConnectionWrapper pendingOnA = ConnectionWrapper(
        worldA.network(),
        worldA.hudMessages,
        'b',
        PacketListenerBindings(),
        worldA.config(),
        ConnectionFrameHandler(worldA.config()),
        const Clock(),
      );
      final ConnectionWrapper pendingOnB = ConnectionWrapper(
        worldB.network(),
        worldB.hudMessages,
        'a',
        PacketListenerBindings(),
        worldB.config(),
        ConnectionFrameHandler(worldB.config()),
        const Clock(),
      );
      worldA.network().peer.connections['b'] = pendingOnA;
      worldB.network().peer.connections['a'] = pendingOnB;

      final WebRtcDanceProto offerFromB = WebRtcDanceProto()
        ..sdp = "sdp_b_a"
        ..sdpType = "offer"
        ..candidates.add("candidate1");

      // 'a' (smaller ID) keeps its outbound connection and ignores 'b's offer.
      (worldB.network().peer.serverChannel as TestServerChannel).sendData(
        'a',
        WebRtcNegotiationProto_Type.OFFER.value.toString(),
        base64Encode(offerFromB.writeToBuffer()),
      );
      expect(identical(worldA.network().peer.connections['b'], pendingOnA), isTrue);

      // Now let 'a' initiate a real TestConnectionFactory outbound connection to 'b'
      // while 'b' still holds its unopened pendingOnB: 'b' (larger ID) yields
      // pendingOnB, accepts 'a's offer, and completes the handshake!
      worldA.network().peer.connections.remove('b');
      worldA.network().peer.connectTo('b');
      expect(identical(worldB.network().peer.connections['a'], pendingOnB), isFalse);
      expect(worldA.network().peer.hasConnectionTo('b'), isTrue);
      expect(worldB.network().peer.hasConnectionTo('a'), isTrue);
    });

    test('MAX_NETWORK_FRAMERATE caps ConnectionFrameHandler above and below default bounds', () {
      final bool prevDisable = ConnectionFrameHandler.DISABLE_AUTO_ADJUST_FOR_TEST;
      ConnectionFrameHandler.DISABLE_AUTO_ADJUST_FOR_TEST = false;
      try {
        // Configured cap > default MAX_FRAMERATE (20):
        final ConnectionFrameHandler highCap = ConnectionFrameHandler(
          ConfigParams({'max_net_frame': ['30']}),
        );
        expect(highCap.currentFrameRate(), equals(30));
        highCap.reportFrameRates(60.0, 60.0);
        expect(highCap.currentFrameRate(), equals(30));
        highCap.reportFrameRates(10.0, 60.0);
        expect(highCap.currentFrameRate(), equals(ConnectionFrameHandler.MIN_FRAMERATE));

        // Configured cap < default MIN_FRAMERATE (10):
        final ConnectionFrameHandler lowCap = ConnectionFrameHandler(
          ConfigParams({'max_net_frame': ['5']}),
        );
        expect(lowCap.currentFrameRate(), equals(5));
        lowCap.reportFrameRates(60.0, 60.0);
        expect(lowCap.currentFrameRate(), equals(5));
        lowCap.reportFrameRates(10.0, 10.0);
        expect(lowCap.currentFrameRate(), equals(5));
      } finally {
        ConnectionFrameHandler.DISABLE_AUTO_ADJUST_FOR_TEST = prevDisable;
      }
    });

    test('Dead commander player respawns cleanly after command transfer', () async {
      logConnectionData = false;
      WormWorld worldA = await createTestWorld("a");
      WormWorld worldB = await createTestWorld("b");
      worldA.startAsServer("nameA");
      worldB.connectTo("a", "nameB");

      for (int i = 0; i < 12; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
      }
      expect(worldA.playerSprite!.inGame(), isTrue);
      expect(worldB.network().isCommander(), isFalse);

      // Kill commander A's own player before transferring command to B.
      worldA.playerSprite!.takeDamage(
          LocalPlayerSprite.MAX_HEALTH + 100, worldA.playerSprite!, Mod.DROWNING);
      expect(worldA.playerSprite!.inGame(), isFalse);
      expect(worldA.playerSprite!.info.deaths, equals(1));

      // Transfer command from A to B while A's player is dead.
      expect(worldA.network().transferCommander("test"), isTrue);
      for (int i = 0; i < 6; i++) {
        worldA.frameDraw(0.05);
        worldB.frameDraw(0.05);
      }
      expect(worldB.network().isCommander(), isTrue);

      // Tick past RESPAWN_TIME: A's player must respawn on both B and A!
      for (int i = 0; i < 60; i++) {
        worldB.frameDraw(0.1);
        worldA.frameDraw(0.1);
      }
      final LocalPlayerSprite aOnB =
          worldB.spriteIndex[playerId(0)] as LocalPlayerSprite;
      expect(aOnB.inGame(), isTrue);
      expect(worldA.playerSprite!.inGame(), isTrue);
      expect(worldA.playerSprite!.health, equals(LocalPlayerSprite.MAX_HEALTH));
    });

    test('Client local Rope attaches to other in-game players despite remote collision == false', () async {
      logConnectionData = false;
      WormWorld worldA = await createTestWorld("a");
      WormWorld worldB = await createTestWorld("b");
      worldA.startAsServer("nameA");
      worldB.connectTo("a", "nameB");

      for (int i = 0; i < 12; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      // On client B, remote player A has collision == false.
      final LocalPlayerSprite aOnB =
          worldB.spriteIndex[playerId(0)] as LocalPlayerSprite;
      expect(aOnB.inGame(), isTrue);
      expect(aOnB.collision, isFalse);

      // Fire a local Rope from B right onto A's position on client B.
      final Rope rope = Rope.createWithOwner(
        worldB,
        worldB.playerSprite!,
        0.0,
        10.0,
      );
      rope.setCenter(aOnB.centerPoint());
      worldB.addSprite(rope);
      worldB.frameDraw(0.02);

      expect(rope.locked, isTrue);
      expect(identical(rope.lockedOnOther, aOnB), isTrue);
    });

    test('hasNetworkProblem scales 1.5s freeze threshold with connection framerate', () async {
      WormWorld world = await createTestWorld("a");
      final ConnectionWrapper conn20Hz = ConnectionWrapper(
        world.network(),
        world.hudMessages,
        'b',
        PacketListenerBindings(),
        ConfigParams({'max_net_frame': ['20']}),
        ConnectionFrameHandler(ConfigParams({'max_net_frame': ['20']})),
        const Clock(),
      );
      expect(conn20Hz.problematicFramesBehindThreshold(), equals(30));

      final ConnectionWrapper conn10Hz = ConnectionWrapper(
        world.network(),
        world.hudMessages,
        'c',
        PacketListenerBindings(),
        ConfigParams({'max_net_frame': ['10']}),
        ConnectionFrameHandler(ConfigParams({'max_net_frame': ['10']})),
        const Clock(),
      );
      expect(conn10Hz.problematicFramesBehindThreshold(), equals(15));
    });

    test('SnapshotInterpolator interpolates between snapshots, extrapolates up to 500ms with gravity/rotation, and snaps on teleport', () {
      final SnapshotInterpolator interp = SnapshotInterpolator();
      expect(SnapshotInterpolator.MAX_EXTRAPOLATION_SECONDS, equals(0.50));

      // Snapshot 1 at t = 0.00
      expect(interp.push(Vec2(100.0, 200.0), Vec2(200.0, 0.0), 0.2), isTrue);
      expect(interp.renderPosition, isNull);

      // Advance 50ms -> t = 0.05, then push Snapshot 2.
      interp.advance(0.05);
      expect(interp.push(Vec2(110.0, 200.0), Vec2(200.0, 0.0), 0.6), isFalse);

      // At t = 0.05, _interpDelay is ~0.065 -> renderTime = -0.015 (holds at snap 1).
      // Advance 40ms -> t = 0.09 -> renderTime ~ 0.025 (midway between snap 1 & 2).
      interp.advance(0.04);
      expect(interp.renderPosition!.x, greaterThan(100.0));
      expect(interp.renderPosition!.x, lessThan(110.0));
      expect(interp.renderAngle!, greaterThan(0.2));
      expect(interp.renderAngle!, lessThan(0.6));

      // Advance well past latest snapshot (t = 0.35 -> extra ~ 0.235s < 0.50s):
      // switches to kinematic extrapolation with velocity, gravity, and rotationVelocity.
      interp.advance(0.26, gravity: Vec2(0.0, 100.0), rotationVelocity: 2.0);
      expect(interp.renderPosition!.x, greaterThan(110.0));
      expect(interp.renderPosition!.y, greaterThan(200.0));
      // Verify gravity and rotationVelocity contribution when advancing further.
      final double prevX = interp.renderPosition!.x;
      final double prevY = interp.renderPosition!.y;
      final double prevAngle = interp.renderAngle!;
      interp.advance(0.10, gravity: Vec2(0.0, 100.0), rotationVelocity: 2.0);
      expect(interp.renderPosition!.x, greaterThan(prevX));
      expect(interp.renderPosition!.y, greaterThan(prevY));
      expect(interp.renderAngle!, closeTo(prevAngle + 0.20, 0.05));

      // Advancing well beyond 500ms clamps extrapolation at MAX_EXTRAPOLATION_SECONDS.
      interp.advance(1.0, gravity: Vec2(0.0, 100.0), rotationVelocity: 2.0);
      final double clampedX = interp.renderPosition!.x;
      final double clampedY = interp.renderPosition!.y;
      final double clampedAngle = interp.renderAngle!;
      interp.advance(0.5, gravity: Vec2(0.0, 100.0), rotationVelocity: 2.0);
      expect(interp.renderPosition!.x, equals(clampedX));
      expect(interp.renderPosition!.y, equals(clampedY));
      expect(interp.renderAngle!, equals(clampedAngle));

      // Teleport > 180px resets buffer and clears interpolated position.
      expect(interp.push(Vec2(500.0, 500.0), Vec2.ZERO, 0.0), isTrue);
      expect(interp.renderPosition, isNull);
    });

    test('Remote player position and gun angle interpolate smoothly while gun stays centered on player', () async {
      logConnectionData = false;
      WormWorld worldA = await createTestWorld("a");
      WormWorld worldB = await createTestWorld("b");
      worldA.startAsServer("nameA");
      worldB.connectTo("a", "nameB");

      for (int i = 0; i < 12; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      final LocalPlayerSprite aOnB =
          worldB.spriteIndex[playerId(0)] as LocalPlayerSprite;

      // Feed two consecutive snapshots + gun angles (far from warmup pos to reset buffer cleanly).
      aOnB.pushNetworkSnapshot(Vec2(400.0, 100.0), Vec2(200.0, 0.0), 0.0);
      aOnB.gun.pushAngleSnapshot(-0.4);
      worldB.frameDraw(0.05);

      aOnB.pushNetworkSnapshot(Vec2(410.0, 100.0), Vec2(200.0, 0.0), 0.0);
      aOnB.gun.pushAngleSnapshot(0.4);
      worldB.frameDraw(0.09);

      // Authoritative position dead-reckons ahead, while renderPosition & gun angle interpolate.
      expect(aOnB.position.x, greaterThan(410.0));
      expect(aOnB.renderPosition.x, greaterThan(400.0));
      expect(aOnB.renderPosition.x, lessThan(410.0));
      expect(aOnB.gun.interpolatedAngle, isNotNull);
      expect(aOnB.gun.interpolatedAngle!, greaterThan(-0.4));
      expect(aOnB.gun.interpolatedAngle!, lessThan(0.4));

      // Drawing with interpolation keeps PlayerGunSprite centered on the interpolated player.
      final HTMLCanvasElement scratch = HTMLCanvasElement()
        ..width = 200
        ..height = 200;
      aOnB.drawWithInterpolation(scratch.context2D, false);
      expect(aOnB.gun.centerPoint().x, closeTo(aOnB.renderPosition.x + aOnB.size.x / 2, 0.01));
    });

    test('Joining a game that has already been won shows win screen and returns to player select', () async {
      logConnectionData = false;
      WormWorld commander = await createTestWorld("a");
      commander.startAsServer("nameA");
      commander.network().getGameState().gameStateProto.winnerPlayerId = "a";
      commander.frameDraw(0.05);

      WormWorld joiner = await createTestWorld(
        "b",
        setPlayerImage: true,
        selectMap: false,
        completeLoader: false,
        initByteWorld: false,
      );
      final ConnectionWrapper serverConn = joiner.network().peer.connectTo("a");
      joiner.loader.setState(LoaderState.CONNECTING_TO_GAME);
      serverConn.connectToGame("nameB", 0);

      for (int i = 0; i < 4; i++) {
        commander.frameDraw(0.05);
        joiner.frameDraw(0.05);
      }

      // Joiner receives REJECT_ENDED with GameState containing the winner.
      expect(joiner.network().getGameState().hasWinner(), isTrue);
      joiner.frameDraw(0.1);
      expect(joiner.winScreenActive, isTrue);

      // Pressing Continue on the win screen cleanly returns joiner to PLAYER_SELECT.
      joiner.continueFromWinScreen();
      expect(joiner.loader.currentState(), equals(LoaderState.PLAYER_SELECT));
      expect(joiner.playerSprite, isNull);
      expect(joiner.network().getGameState().hasWinner(), isFalse);
    });

    test('Win screen renders cleanly without warning spam when winner leaves mid-scorescreen', () async {
      logConnectionData = false;
      WormWorld worldA = await createTestWorld("a");
      WormWorld worldB = await createTestWorld("b");
      worldA.startAsServer("nameA");
      worldB.connectTo("a", "nameB");

      for (int i = 0; i < 12; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      // A wins on commander A, syncs to B, then A leaves mid-scorescreen.
      worldA.network().getGameState().gameStateProto.winnerPlayerId = "a";
      worldA.network().getGameState().markAsUrgent();
      for (int i = 0; i < 4; i++) {
        worldA.frameDraw(0.05);
        worldB.frameDraw(0.05);
      }
      expect(worldB.network().getGameState().hasWinner(), isTrue);

      // Simulate winner A leaving during the win screen (removed from GameState).
      worldA.network().peer.connections.clear();
      worldB.network().peer.connections.clear();
      worldB
          .network()
          .getGameState()
          .gameStateProto
          .playerInfo
          .removeWhere((p) => p.connectionId == 'a');

      // Tick through several frames (must not log "Winner no longer in game" warning!).
      final List<String> warnings = <String>[];
      final sub = Logger.root.onRecord.listen((LogRecord rec) {
        if (rec.level >= Level.WARNING) {
          warnings.add(rec.message);
        }
      });
      try {
        for (int i = 0; i < 10; i++) {
          worldB.frameDraw(0.1);
        }
      } finally {
        await sub.cancel();
      }
      expect(
        warnings.where((String m) => m.contains('Winner no longer in game')),
        isEmpty,
      );

      // Pressing Continue resets B cleanly to PLAYER_SELECT.
      worldB.continueFromWinScreen();
      expect(worldB.loader.currentState(), equals(LoaderState.PLAYER_SELECT));
      expect(worldB.playerSprite, isNull);
      expect(worldB.network().getGameState().hasWinner(), isFalse);
    });

    test('Joining a full game (REJECT_FULL) returns to WORLD_SELECT without win screen', () async {
      logConnectionData = false;
      WormWorld commander = await createTestWorld("a");
      commander.startAsServer("nameA");
      for (int i = 1; i < GameState.maxPlayers; i++) {
        commander.network().getGameState().addPlayerInfo(
              PlayerInfoProto()
                ..name = "p$i"
                ..connectionId = "p$i"
                ..inGame = true,
            );
      }
      commander.frameDraw(0.05);

      WormWorld joiner = await createTestWorld(
        "b",
        setPlayerImage: true,
        selectMap: false,
        completeLoader: false,
        initByteWorld: false,
      );
      final ConnectionWrapper serverConn = joiner.network().peer.connectTo("a");
      joiner.loader.setState(LoaderState.CONNECTING_TO_GAME);
      serverConn.connectToGame("nameB", 0);

      for (int i = 0; i < 4; i++) {
        commander.frameDraw(0.05);
        joiner.frameDraw(0.05);
      }

      expect(joiner.network().getGameState().hasWinner(), isFalse);
      joiner.frameDraw(0.1);
      expect(joiner.loader.currentState(), equals(LoaderState.WORLD_SELECT));
    });

    test('Commander disconnect during win screen still finishes win screen and resets to PLAYER_SELECT', () async {
      logConnectionData = false;
      WormWorld commander = await createTestWorld("a");
      commander.startAsServer("nameA");
      commander.network().getGameState().gameStateProto.winnerPlayerId = "a";
      commander.frameDraw(0.05);

      WormWorld joiner = await createTestWorld(
        "b",
        setPlayerImage: true,
        selectMap: false,
        completeLoader: false,
        initByteWorld: false,
      );
      final ConnectionWrapper serverConn = joiner.network().peer.connectTo("a");
      joiner.loader.setState(LoaderState.CONNECTING_TO_GAME);
      serverConn.connectToGame("nameB", 0);

      for (int i = 0; i < 4; i++) {
        commander.frameDraw(0.05);
        joiner.frameDraw(0.05);
      }
      expect(joiner.network().getGameState().hasWinner(), isTrue);

      // Force-close commander connection mid-win-screen and verify joiner keeps winner state
      // on the win screen until Continue is pressed, then cleanly returns to PLAYER_SELECT.
      serverConn.close("commander disconnected");
      joiner.network().peer.removeClosedConnection("a");
      expect(joiner.network().getGameState().hasWinner(), isTrue);

      joiner.frameDraw(0.1);
      expect(joiner.winScreenActive, isTrue);
      joiner.continueFromWinScreen();
      expect(joiner.loader.currentState(), equals(LoaderState.PLAYER_SELECT));
      expect(joiner.playerSprite, isNull);
      expect(joiner.network().getGameState().hasWinner(), isFalse);
    });

    test('Killed local player during win screen still resets cleanly to PLAYER_SELECT', () async {
      logConnectionData = false;
      WormWorld worldA = await createTestWorld("a");
      WormWorld worldB = await createTestWorld("b");
      worldA.startAsServer("nameA");
      worldB.connectTo("a", "nameB");

      for (int i = 0; i < 12; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      // Kill local player on B right before/as A wins.
      worldB.playerSprite?.remove = true;
      worldB.playerSprite = null;
      worldA.network().getGameState().gameStateProto.winnerPlayerId = "a";
      worldA.network().getGameState().markAsUrgent();
      for (int i = 0; i < 4; i++) {
        worldA.frameDraw(0.05);
        worldB.frameDraw(0.05);
      }
      expect(worldB.network().getGameState().hasWinner(), isTrue);

      worldB.frameDraw(0.1);
      expect(worldB.winScreenActive, isTrue);
      worldB.continueFromWinScreen();
      expect(worldB.loader.currentState(), equals(LoaderState.PLAYER_SELECT));
      expect(worldB.playerSprite, isNull);
      expect(worldB.network().getGameState().hasWinner(), isFalse);
    });

    test('SnapshotInterpolator handles zero-dt duplicate push without NaN and preserves angle > 2*pi', () {
      final SnapshotInterpolator interp = SnapshotInterpolator();
      interp.push(Vec2(10.0, 20.0), Vec2(100.0, 0.0), 2.5 * pi);
      interp.advance(0.0);
      interp.push(Vec2(20.0, 20.0), Vec2(100.0, 0.0), 2.6 * pi);
      expect(interp.renderPosition?.x.isNaN ?? false, isFalse);
      expect(interp.renderAngle?.isNaN ?? false, isFalse);

      // Advance with normal interval and verify angle > 2*pi is NOT wrapped across 0..2*pi.
      interp.advance(0.06);
      interp.push(Vec2(30.0, 20.0), Vec2(100.0, 0.0), 2.7 * pi);
      interp.advance(0.05);
      expect(interp.renderPosition?.x.isNaN ?? false, isFalse);
      expect(interp.renderAngle, isNotNull);
      expect(interp.renderAngle!, greaterThan(2.4 * pi));
    });

    test('drawPlayerStats renders table with icon headers, deaths, and local player highlight', () async {
      logConnectionData = false;
      WormWorld worldA = await createTestWorld("a");
      WormWorld worldB = await createTestWorld("b");
      worldA.startAsServer("nameA");
      worldB.connectTo("a", "nameB");

      for (int i = 0; i < 12; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      // Give B higher score than A (so A is not row 0), and set deaths on both.
      final PlayerInfoProto? infoA = worldA.network().getGameState().playerInfoByConnectionId("a");
      final PlayerInfoProto? infoB = worldA.network().getGameState().playerInfoByConnectionId("b");
      expect(infoA, isNotNull);
      expect(infoB, isNotNull);
      infoA!.score = 2;
      infoA.deaths = 3;
      infoB!.score = 5;
      infoB.deaths = 1;

      final HTMLCanvasElement scratch = HTMLCanvasElement()
        ..width = 800
        ..height = 600;
      // Normal mode & netIssue mode must both render cleanly.
      drawPlayerStats(scratch.context2D, worldA, 800, 600, worldA.spriteIndex,
          worldA.imageIndex(), false, false);
      drawPlayerStats(scratch.context2D, worldA, 800, 600, worldA.spriteIndex,
          worldA.imageIndex(), true, false);
    });

    test('SlowTurnConnection_notClosedAsNotRespondingBeforeAndOnOpen', () async {
      logConnectionData = false;
      WormWorld worldA = await createTestWorld("a");
      worldA.startAsServer("nameA");

      DateTime now = DateTime(2026, 1, 1, 0, 0, 0);
      final Clock fakeClock = Clock(() => now);
      final ConfigParams turnConfig = ConfigParams({'turn_relay_only': ['true']});
      final ConnectionWrapper conn = ConnectionWrapper(
        worldA.network(),
        worldA.hudMessages,
        'b',
        PacketListenerBindings(),
        turnConfig,
        ConnectionFrameHandler(turnConfig),
        fakeClock,
      );
      // Mock an underlying RTC connection with TURN enabled (6s + 4s = 10s open
      // timeout; advance 9s > 5s LAST_RECEIVE_DATA_CLOSE_DURATION).
      conn.setRtcConnection(RTCPeerConnection());

      // Advance 9 seconds while TURN/ICE is still connecting (within 10s TURN
      // open window, but past the 5s inactivity threshold).
      for (int i = 0; i < 9; i++) {
        now = now.add(const Duration(seconds: 1));
        conn.tick(KEY_FRAME_DEFAULT, []);
        expect(conn.isClosedConnection(), isFalse);
      }

      // When DataChannel finally opens at t=9s, keyframe ticks must NOT
      // immediately drop it as "Not responding".
      conn.open();
      conn.tick(KEY_FRAME_DEFAULT, []);
      expect(conn.isClosedConnection(), isFalse);
      expect(conn.closed, isFalse);
    });

    test('Two-peer stall freezes both sides, reconnects signaling, triggers TURN ICE restart at 2x lag, draws spinner, and resumes if new client joins', () async {
      expectWarningContaining("Duplicate handshake received");
      expectWarningContaining("Received offer from peer that has connection?");
      WormWorld commander = await createTestWorld('a');
      WormWorld client = await createTestWorld('b');
      commander.startAsServer('nameA');
      client.connectTo('a', 'nameB');
      for (int i = 0; i < 12; i++) {
        commander.frameDraw(KEY_FRAME_DEFAULT / 5);
        client.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      // Disconnect client from signaling as happens after 10s of stable play.
      client.network().peer.disconnect();
      expect(client.network().peer.connectedToServer(), isFalse);

      final ConnectionWrapper connToCommander =
          client.network().peer.connections['a']!;
      final ConnectionWrapper connToClient =
          commander.network().peer.connections['b']!;

      // Buffer packets between A and B so neither side receives acks/frames.
      testConnections['a']?.forEach((e) => e.buffer = true);
      testConnections['b']?.forEach((e) => e.buffer = true);

      // Advance both sides' frame counters without exchanging packets for 1.5s -> both freeze.
      final int freezeFrames = connToCommander.problematicFramesBehindThreshold();
      for (int i = 0; i < freezeFrames; i++) {
        client.network().frame(0.10, []);
        commander.network().peer.tickConnections(0.10, []);
      }
      expect(client.network().hasNetworkProblem(), isTrue);
      expect(commander.network().hasNetworkProblem(), isTrue);
      expect(client.network().peer.connectedToServer(), isTrue);
      expect(connToCommander.twoPeerIceRestartAttempted, isFalse);

      // Verify scoreboard with spinner reconnect icon renders cleanly on both sides.
      final HTMLCanvasElement canvas = HTMLCanvasElement()
        ..width = 800
        ..height = 600;
      drawPlayerStats(canvas.context2D, client, 800, 600, client.spriteIndex,
          client.imageIndex(), true, false);
      drawPlayerStats(canvas.context2D, commander, 800, 600,
          commander.spriteIndex, commander.imageIndex(), true, false);

      // Advance past 2 * PROBLEMATIC_LAG_SECONDS (~3s) -> client triggers TURN ICE restart.
      final int restartFrames = connToCommander.twoPeerIceRestartThreshold();
      for (int i = freezeFrames; i <= restartFrames; i++) {
        client.network().frame(0.10, []);
      }
      expect(connToCommander.twoPeerIceRestartAttempted, isTrue);
      expect(connToCommander.usesTurn, isTrue);

      // Signaling activity bumps receive timestamps so connection stays alive.
      connToClient.markSignalingActivity();
      expect(connToClient.lastDataReceived().inMilliseconds, lessThan(500));

      // Unbuffer packets before adding a new client C.
      testConnections['a']?.forEach((e) => e.buffer = false);
      testConnections['b']?.forEach((e) => e.buffer = false);

      // If a new healthy client C joins commander, commander resumes immediately.
      WormWorld clientC = await createTestWorld('c');
      clientC.connectTo('a', 'nameC');
      for (int i = 0; i < 6; i++) {
        commander.frameDraw(KEY_FRAME_DEFAULT / 5);
        clientC.frameDraw(KEY_FRAME_DEFAULT / 5);
      }
      expect(commander.network().hasNetworkProblem(), isFalse);
    });

    test('Two-peer failed ICE restart drops connection and splits into two independent commanders', () async {
      expectWarningContaining("Duplicate handshake received");
      expectWarningContaining("closed due to inactivity");
      expectWarningContaining("not responsive, dropping");
      WormWorld commander = await createTestWorld('a');
      WormWorld client = await createTestWorld('b');
      commander.startAsServer('nameA');
      client.connectTo('a', 'nameB');
      for (int i = 0; i < 12; i++) {
        commander.frameDraw(KEY_FRAME_DEFAULT / 5);
        client.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      expect(commander.network().isCommander(), isTrue);
      expect(client.network().isCommander(), isFalse);

      // Simulate ICE restart failing and connection closing on inactivity/timeout.
      client.network().peer.connections['a']!.close('Not responding');
      client.network().peer.removeClosedConnection('a');
      commander.network().peer.connections['b']?.close('Not responding');
      commander.network().peer.removeClosedConnection('b');

      expect(commander.network().isCommander(), isTrue);
      expect(client.network().isCommander(), isTrue);
    });

    test('ConfigParams.parseUriParams parses #!game=<uuid>&peer=<id> hashbang', () {
      final Map<String, List<String>> params = ConfigParams.parseUriParams(
          Uri.parse('https://example.com/wormworld.html?sandbox=true#!game=g-123&peer=hostA'));
      final ConfigParams cp = ConfigParams(params);
      expect(cp.getString(ConfigParam.GAME), equals('g-123'));
      expect(cp.getString(ConfigParam.PEER), equals('hostA'));
      expect(cp.getBool(ConfigParam.SANDBOX), isTrue);
    });

    test('ConfigParams lookup is case-insensitive for query, hash, and map keys', () {
      final ConfigParams fromUri = ConfigParams(ConfigParams.parseUriParams(
          Uri.parse('https://example.com/wormworld.html?MAXFRAGS=5&AutoBot=TRUE&BoT=Robo#!GaMe=g-9&CONNECTTO=p1')));
      expect(fromUri.getInt(ConfigParam.MAX_FRAGS), equals(5));
      expect(fromUri.getBool(ConfigParam.AUTOBOT), isTrue);
      expect(fromUri.getString(ConfigParam.BOT_ENABLED), equals('Robo'));
      expect(fromUri.getString(ConfigParam.GAME), equals('g-9'));
      expect(fromUri.getStringList(ConfigParam.EXPLICIT_PEERS), equals(<String>['p1']));

      final ConfigParams fromMap = ConfigParams(<String, List<String>>{
        'Max_Net_Frame': <String>['15'],
        'SANDBOX': <String>['true'],
      });
      expect(fromMap.getInt(ConfigParam.MAX_NETWORK_FRAMERATE), equals(15));
      expect(fromMap.getBool(ConfigParam.SANDBOX), isTrue);
    });

    test('URL hash #!game=<uuid>&peer=<commanderId> syncs for all players and updates on commander change', () async {
      final List<String> hostHashes = <String>[];
      final List<String> clientHashes = <String>[];
      final WormWorld host = await createTestWorld('uhost');
      host.network().onGameHashChanged = hostHashes.add;
      final WormWorld client = await createTestWorld('uclient');
      client.network().onGameHashChanged = clientHashes.add;

      host.startAsServer('host');
      final String uuid = host.network().gameState.gameStateProto.gameUuid;
      expect(uuid, isNotEmpty);
      expect(hostHashes.last, equals('#!game=$uuid&peer=uhost'));

      client.connectTo('uhost', 'client');
      for (int i = 0; i < 8; i++) {
        host.frameDraw(KEY_FRAME_DEFAULT / 4);
        client.frameDraw(KEY_FRAME_DEFAULT / 4);
      }
      expect(clientHashes.last, equals('#!game=$uuid&peer=uhost'));

      // When commander changes to uclient, the URL hash updates to peer=uclient.
      client.network().setAsActingCommander();
      expect(clientHashes.last, equals('#!game=$uuid&peer=uclient'));
    });

    test('Join by URL prioritizes peer in autoConnectToPeers and filters by gameUuid', () async {
      final WormWorld otherHost = await createTestWorld('other1');
      otherHost.startAsServer('other');
      final WormWorld targetHost = await createTestWorld('targetB');
      targetHost.startAsServer('target');
      final String targetUuid =
          targetHost.network().gameState.gameStateProto.gameUuid;

      final WormWorld joiner = await createTestWorld(
        'joinerC',
        signalPeerOpen: false,
        setPlayerImage: false,
        selectMap: false,
        completeLoader: false,
        initByteWorld: false,
      );
      joiner.network().targetGameUuid = targetUuid;
      joiner.network().peer.preferredPeerId = 'targetB';
      expect(joiner.network().targetGameUuid, equals(targetUuid));
      expect(joiner.network().peer.preferredPeerId, equals('targetB'));

      // Even though other1 appears first in activeIds, preferredPeerId 'targetB'
      // is connected to first.
      await signalOpen(joiner, <String>['other1', 'targetB']);
      expect(joiner.network().peer.connections.keys.first, equals('targetB'));

      // Mismatched gameUuid from other1 is ignored; matching gameUuid is accepted.
      expect(
          joiner.network().matchesTargetGameUuid(
              otherHost.network().gameState.gameStateProto.gameUuid),
          isFalse);
      expect(joiner.network().matchesTargetGameUuid(targetUuid), isTrue);
    });

    test('Join by URL falls back to migrated commander via gameUuid when URL peer is offline', () async {
      final WormWorld otherHost = await createTestWorld('otherX');
      otherHost.startAsServer('other');
      final WormWorld migratedHost = await createTestWorld('migratedB');
      migratedHost.startAsServer('migrated');
      final String targetUuid =
          migratedHost.network().gameState.gameStateProto.gameUuid;

      final List<String> joinerHashes = <String>[];
      final WormWorld joiner = await createTestWorld(
        'joinerM',
        signalPeerOpen: false,
        setPlayerImage: false,
        selectMap: false,
        completeLoader: false,
        initByteWorld: false,
      );
      joiner.network().onGameHashChanged = joinerHashes.add;
      joiner.network().targetGameUuid = targetUuid;
      joiner.network().peer.preferredPeerId = 'staleCommanderA';

      // staleCommanderA is offline (not in activeIds); otherX and migratedB are online.
      await signalOpen(joiner, <String>['otherX', 'migratedB']);
      for (int i = 0; i < 8; i++) {
        otherHost.frameDraw(KEY_FRAME_DEFAULT / 4);
        migratedHost.frameDraw(KEY_FRAME_DEFAULT / 4);
        joiner.frameDraw(KEY_FRAME_DEFAULT / 4);
      }

      // Joiner ignored otherX's mismatched GameState, found migratedB, and updated URL hash.
      expect(joiner.network().findActiveGameConnection(), isTrue);
      expect(joiner.network().hasJoinableGame(), isTrue);
      expect(joiner.network().getServerConnection()?.id, equals('migratedB'));
      expect(joinerHashes.last, equals('#!game=$targetUuid&peer=migratedB'));
    });

    test('Join by URL resets URL filter and falls back to best ongoing game when target game is not found', () async {
      final WormWorld otherHost = await createTestWorld('otherY');
      otherHost.startAsServer('other');
      final String ongoingUuid =
          otherHost.network().gameState.gameStateProto.gameUuid;

      final List<String> joinerHashes = <String>[];
      final WormWorld joiner = await createTestWorld(
        'joinerG',
        signalPeerOpen: false,
        setPlayerImage: false,
        selectMap: false,
        completeLoader: false,
        initByteWorld: false,
      );
      joiner.network().onGameHashChanged = joinerHashes.add;
      joiner.network().targetGameUuid = 'dead-game-uuid';
      joiner.network().peer.preferredPeerId = 'deadCommander';

      await signalOpen(joiner, <String>['otherY']);
      for (int i = 0; i < 12; i++) {
        otherHost.frameDraw(KEY_FRAME_DEFAULT / 4);
        joiner.frameDraw(KEY_FRAME_DEFAULT / 4);
      }

      // Target game wasn't found -> URL filter was cleared and joiner found ongoing game otherY.
      expect(joiner.network().targetGameUuid, isEmpty);
      expect(joiner.network().peer.preferredPeerId, isNull);
      expect(joiner.network().hasJoinableGame(), isTrue);
      expect(joiner.network().getServerConnection()?.id, equals('otherY'));
      expect(joinerHashes.contains(''), isTrue);
      expect(joinerHashes.last, equals('#!game=$ongoingUuid&peer=otherY'));
    });

    test('E2E_EmojiReaction_BroadcastsHudMessageAndSpriteBubbleWithRateLimit',
        () async {
      logConnectionData = false;
      final WormWorld worldA = await createTestWorld('a');
      worldA.startAsServer('Alice');
      worldA.frameDraw(0.6);
      worldA.frameDraw(0.6);

      final WormWorld worldB = await createTestWorld('b');
      worldB.connectTo('a', 'Bob');
      for (int i = 0; i < 20; i++) {
        worldA.frameDraw(0.05);
        worldB.frameDraw(0.05);
      }

      worldA.sendReactionEmoji('🔥');
      for (int i = 0; i < 4; i++) {
        worldA.frameDraw(0.05);
        worldB.frameDraw(0.05);
      }

      expect(worldB.hudMessages.messages.any((m) => m.message == 'Alice: 🔥'),
          isTrue);
      final int spriteAId =
          worldB.network().gameState.playerInfoByConnectionId('a')!.spriteId;
      final LocalPlayerSprite remoteAliceOnB =
          worldB.spriteIndex[spriteAId] as LocalPlayerSprite;
      expect(remoteAliceOnB.activeEmoji, equals('🔥'));
      expect(remoteAliceOnB.emojiRemaining, greaterThan(0.0));

      // Receiver-side anti-spam rate limit drops a rapid second emoji from the same peer.
      worldA.sendReactionEmoji('💀');
      for (int i = 0; i < 4; i++) {
        worldA.frameDraw(0.05);
        worldB.frameDraw(0.05);
      }
      expect(worldB.hudMessages.messages.any((m) => m.message == 'Alice: 💀'),
          isFalse);
      expect(remoteAliceOnB.activeEmoji, equals('🔥'));
    });

    test(
        'E2E_CommanderForwardsEmojiMessageToDisconnectedPeers_AndDeduplicatesHud',
        () async {
      ConnectionWrapper.THROW_SEND_ERRORS_FOR_TEST = false;
      logConnectionData = false;
      final WormWorld worldA = await createTestWorld('a');
      final WormWorld worldB = await createTestWorld('b');
      final WormWorld worldC = await createTestWorld('c');
      worldA.startAsServer('Alice');
      worldB.connectTo('a', 'Bob');
      worldC.connectTo('a', 'Carol');
      worldB.network().getServerConnection()?.sendClientEnter();
      worldC.network().getServerConnection()?.sendClientEnter();

      for (int i = 0; i < 12; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
      }
      expect(worldB.playerSprite?.inGame(), isTrue);
      expect(worldC.playerSprite?.inGame(), isTrue);

      // Drop direct b <-> c link and prevent re-connect so commander A must forward.
      final TestConnectionFactory connectionFactory =
          getIt<ConnectionFactory>() as TestConnectionFactory;
      connectionFactory
          .failConnection('b', 'c', closeImmediately: true)
          .failConnection('c', 'b', closeImmediately: true);
      for (TestConnection c in testConnections['b']!) {
        if (c.getOtherEnd()?.id == 'c') {
          c.close();
        }
      }
      for (int i = 0; i < 35; i++) {
        worldB.frameDraw(0.1);
        worldA.frameDraw(0.1);
        worldC.frameDraw(0.1);
      }

      // b and c have no direct link; both go through commander a.
      expect(worldB.network().peer.hasConnectionTo('c'), isFalse);
      expect(worldC.network().peer.hasConnectionTo('b'), isFalse);
      expect(worldA.network().isCommander(), isTrue);
      expect(worldC.network().peer.hasConnectionTo('a'), isTrue);
      expect(worldA.network().gameState.isConnected('b', 'c'), isFalse,
          reason: 'Commander A must know b->c dropped');
      expect(worldA.network().gameState.isConnected('c', 'b'), isFalse,
          reason: 'Commander A must know c->b dropped');

      worldB.sendReactionEmoji('🔥');
      for (int i = 0; i < 6; i++) {
        worldB.frameDraw(0.1);
        worldA.frameDraw(0.1);
        worldC.frameDraw(0.1);
      }

      // Commander A and disconnected peer C both receive the HUD message and Bob's sprite bubble.
      expect(worldA.hudMessages.messages.map((m) => m.message).toList(),
          contains('Bob: 🔥'));
      expect(worldC.hudMessages.messages.map((m) => m.message).toList(),
          contains('Bob: 🔥'));

      final int bobSpriteId =
          worldC.network().gameState.playerInfoByConnectionId('b')!.spriteId;
      final LocalPlayerSprite bobOnC =
          worldC.spriteIndex[bobSpriteId] as LocalPlayerSprite;
      expect(bobOnC.activeEmoji, equals('🔥'));
      expect(bobOnC.emojiRemaining, greaterThan(0.0));

      // Duplicate identical HUD messages within the 1s dedupe window are filtered automatically.
      worldC.hudMessages.display('Bob: 🔥');
      expect(
          worldC.hudMessages.messages
              .where((m) => m.message == 'Bob: 🔥')
              .length,
          equals(1));
    });

    test('Split-commander demotion does not immediately oscillate back to commander',
        () async {
      var worldA = await createTestWorld('a');
      var worldB = await createTestWorld('b');
      worldA.network().setAsActingCommander();
      worldB.network().setAsActingCommander();
      final String uuid = worldA.network().gameState.gameStateProto.gameUuid;
      worldB.network().gameState.gameStateProto.gameUuid = uuid;

      final GameStateProto winningState = GameStateProto()
        ..gameUuid = uuid
        ..actingCommanderId = 'a';
      worldB.network().demoteSplitCommanderTo('a', winningState);
      expect(worldB.network().isCommander(), isFalse);

      // Even with no direct connection to 'a', frameDraw must not immediately
      // re-promote 'b' back to commander within the grace period.
      for (int i = 0; i < 5; i++) {
        worldB.frameDraw(0.016);
      }
      expect(worldB.network().isCommander(), isFalse);
      expect(worldB.network().gameState.gameStateProto.actingCommanderId,
          equals('a'));
    });

    test('Split-commander demotion rejoins winning commander as in-game client',
        () async {
      var worldA = await createTestWorld('a', loadImages: true, initByteWorld: true);
      worldA.startAsServer('nameA');
      worldA.loader.setState(LoaderState.LOADED_AS_SERVER);
      var worldB = await createTestWorld('b',
          signalPeerOpen: false, loadImages: true, initByteWorld: true);
      await signalOpen(worldB, <String>[]);
      worldB.startAsServer('nameB');
      worldB.loader.setState(LoaderState.LOADED_AS_SERVER);
      final String uuid = worldA.network().gameState.gameStateProto.gameUuid;
      worldB.network().gameState.gameStateProto.gameUuid = uuid;

      expect(worldA.playerSprite?.networkId, equals(1000));
      expect(worldB.playerSprite?.networkId, equals(1000));

      worldB.network().peer.connectTo('a');
      for (int i = 0; i < 40; i++) {
        worldA.frameDraw(0.05);
        worldB.frameDraw(0.05);
      }

      expect(worldA.network().isCommander(), isTrue);
      expect(worldB.network().isCommander(), isFalse);
      expect(worldB.loader.completed(), isTrue);
      expect(worldB.playerSprite, isNotNull);
      expect(worldB.playerSprite!.networkId,
          isNot(equals(worldA.playerSprite!.networkId)));
      expect(worldA.network().gameState.isInGame('b'), isTrue);
      expect(worldB.network().gameState.isInGame('b'), isTrue);
    });

    /// Verifies that a non-participant (loader not completed / not in GameState)
    /// seeing two competing commanders for the same gameUuid does not relay
    /// GameState between them.
    test('Non-participant client does not relay split-commander GameState',
        () async {
      var worldA = await createTestWorld('a');
      var worldB = await createTestWorld('b');
      var worldC = await createTestWorld(
        'c',
        selectMap: false,
        completeLoader: false,
        initByteWorld: false,
      );
      worldA.network().setAsActingCommander();
      worldB.network().setAsActingCommander();
      final String uuid = worldA.network().gameState.gameStateProto.gameUuid;
      worldB.network().gameState.gameStateProto.gameUuid = uuid;

      // Connect non-participant 'c' to both 'a' and 'b' without joining.
      worldC.network().peer.connectTo('a');
      worldC.network().peer.connectTo('b');
      for (int i = 0; i < 6; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      // Neither 'a' nor 'b' should have been demoted via 'c'.
      expect(worldA.network().isCommander(), isTrue);
      expect(worldB.network().isCommander(), isTrue);
    });

    /// Verifies that a stalled two-peer client waits for signaling to reconnect
    /// (peer.connectedToServer() == true) before calling restartIceWithTurn(),
    /// avoiding dropped ICE_RESTART_OFFERs.
    test('Two-peer ICE restart waits for signaling reconnect before starting',
        () async {
      var worldA = await createTestWorld('a');
      var worldB = await createTestWorld('b');
      worldA.startAsServer('nameA');
      worldB.connectTo('a', 'nameB');
      worldB.network().getServerConnection()?.sendClientEnter();
      for (int i = 0; i < 15; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
      }
      final ConnectionWrapper serverConn = worldB.network().getServerConnection()!;
      expect(serverConn.isValidGameConnection(), isTrue);

      // Disconnect signaling on B and simulate commander stall past 2x threshold.
      worldB.network().peer.disconnect();
      expect(worldB.network().peer.connectedToServer(), isFalse);
      for (int i = 0; i < serverConn.twoPeerIceRestartThreshold(); i++) {
        serverConn.tick(KEY_FRAME_DEFAULT / 5, []);
      }
      worldB.network().frame(KEY_FRAME_DEFAULT / 5, []);

      // Should have triggered reconnect, but NOT started ICE restart yet.
      expect(serverConn.twoPeerIceRestartAttempted, isFalse);
      expect(serverConn.usesTurn, isFalse);

      // Once signaling reconnects, the next frame triggers ICE restart.
      worldB.network().peer.reconnect();
      expect(worldB.network().peer.connectedToServer(), isTrue);
      worldB.network().frame(KEY_FRAME_DEFAULT / 5, []);
      expect(serverConn.twoPeerIceRestartAttempted, isTrue);
      expect(serverConn.usesTurn, isTrue);
    });

    test('Commander publishes PeerGameInfo once without updating on player join',
        () async {
      var worldA = await createTestWorld('a');
      var worldB = await createTestWorld('b');
      final TestServerChannel channelA =
          worldA.network().peer.serverChannel as TestServerChannel;

      worldA.startAsServer('nameA');
      worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
      expect(channelA.lastPublishedGameInfo, isNotNull);
      expect(channelA.lastPublishedGameInfo!.gameId,
          equals(worldA.network().gameState.gameStateProto.gameUuid));
      expect(channelA.lastPublishedGameInfo!.protocolVersion,
          equals(GameState.PROTOCOL_VERSION));
      expect(channelA.gameInfoUpdateCount, equals(1));

      // Player B joins; commander metadata is NOT re-written on player count changes.
      worldB.connectTo('a', 'nameB');
      worldB.network().getServerConnection()?.sendClientEnter();
      for (int i = 0; i < 10; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
      }
      expect(channelA.gameInfoUpdateCount, equals(1));

      // Declaring a winner clears the commander's published game metadata.
      worldA.network().gameState.gameStateProto.winnerPlayerId = 'a';
      worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
      expect(channelA.lastPublishedGameInfo, isNull);
      expect(channelA.gameInfoUpdateCount, equals(2));
    });

    test('autoConnectToPeers prioritizes known game peers and caps at 4',
        () async {
      expect(PeerWrapper.MAX_AUTO_CONNECTIONS, equals(4));
      await createTestWorld('g1');
      await createTestWorld('g2');
      await createTestWorld('p1');
      await createTestWorld('p2');
      await createTestWorld('p3');
      await createTestWorld('p4');
      var worldB = await createTestWorld('b', signalPeerOpen: false);
      final TestServerChannel channelB =
          worldB.network().peer.serverChannel as TestServerChannel;
      worldB.network().targetGameUuid = 'target-uuid';
      channelB.peerGameInfoMap['g1'] = PeerGameInfo(
        gameId: 'other-uuid',
        mapName: 'map1',
        protocolVersion: GameState.PROTOCOL_VERSION,
      );
      channelB.peerGameInfoMap['g2'] = PeerGameInfo(
        gameId: 'target-uuid',
        mapName: 'map2',
        protocolVersion: GameState.PROTOCOL_VERSION,
      );

      await channelB.sendOpenMessage(['p1', 'p2', 'p3', 'g1', 'p4', 'g2']);
      await Future<void>.delayed(Duration.zero);

      final PeerWrapper peerB = worldB.network().peer;
      expect(peerB.connections.length, equals(4));
      expect(peerB.connections.containsKey('g2'), isTrue);
      expect(peerB.connections.containsKey('g1'), isTrue);
      expect(peerB.connections.containsKey('p1'), isTrue);
      expect(peerB.connections.containsKey('p2'), isTrue);
      expect(peerB.connections.containsKey('p3'), isFalse);
      expect(peerB.connections.containsKey('p4'), isFalse);
    });

    test('Multi-peer all-connections-stalled restarts ICE on commander only via signaling',
        () async {
      var worldA = await createTestWorld('a');
      var worldB = await createTestWorld('b');
      var worldC = await createTestWorld('c');
      worldA.startAsServer('nameA');
      worldB.connectTo('a', 'nameB');
      worldB.network().getServerConnection()?.sendClientEnter();
      worldC.connectTo('a', 'nameC');
      worldC.network().getServerConnection()?.sendClientEnter();
      for (int i = 0; i < 20; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      final ConnectionWrapper connBA = worldB.network().peer.connections['a']!;
      final ConnectionWrapper connBC = worldB.network().peer.connections['c']!;
      expect(connBA.isValidGameConnection(), isTrue);
      expect(connBC.isValidGameConnection(), isTrue);

      // Disconnect signaling on B and stall ALL of B's connections (both A and C).
      worldB.network().peer.disconnect();
      for (int i = 0; i < connBA.twoPeerIceRestartThreshold(); i++) {
        connBA.tick(KEY_FRAME_DEFAULT / 5, []);
        connBC.tick(KEY_FRAME_DEFAULT / 5, []);
      }
      worldB.network().frame(KEY_FRAME_DEFAULT / 5, []);
      expect(worldB.network().peer.connectedToServer(), isTrue);
      expect(connBA.twoPeerIceRestartAttempted, isFalse);

      // Next frame restarts ICE on commander 'a' only (not 'c'), even with >1 peer.
      worldB.network().frame(KEY_FRAME_DEFAULT / 5, []);
      expect(connBA.twoPeerIceRestartAttempted, isTrue);
      expect(connBA.usesTurn, isTrue);
      expect(connBC.twoPeerIceRestartAttempted, isFalse);
      expect(connBC.usesTurn, isFalse);
    });

    test('Signaling reconnect failure during stall shows Network failure and continues solo',
        () async {
      expectWarningContaining("Not responding");
      var worldA = await createTestWorld('a');
      var worldB = await createTestWorld('b');
      worldA.startAsServer('nameA');
      worldB.connectTo('a', 'nameB');
      worldB.network().getServerConnection()?.sendClientEnter();
      for (int i = 0; i < 15; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
      }
      final ConnectionWrapper serverConn = worldB.network().getServerConnection()!;
      expect(worldB.network().isCommander(), isFalse);

      // Stall B and simulate signaling error so reconnect cannot succeed.
      worldB.network().peer.disconnect();
      worldB.network().peer.error(null, 'signaling down');
      for (int i = 0; i < serverConn.twoPeerIceRestartThreshold(); i++) {
        serverConn.tick(KEY_FRAME_DEFAULT / 5, []);
      }
      worldB.network().frame(KEY_FRAME_DEFAULT / 5, []);

      expect(worldB.network().isCommander(), isTrue);
      expect(worldB.network().safeActiveConnections(), isEmpty);
      expect(
          worldB.hudMessages.messages
              .any((m) => m.message == 'Network failure'),
          isTrue);
    });

    test('Graceful commander switch during ICE restart clears old commander visual step',
        () async {
      var worldA = await createTestWorld('a');
      var worldB = await createTestWorld('b');
      var worldC = await createTestWorld('c');
      worldA.startAsServer('nameA');
      worldB.connectTo('a', 'nameB');
      worldB.network().getServerConnection()?.sendClientEnter();
      worldC.connectTo('a', 'nameC');
      worldC.network().getServerConnection()?.sendClientEnter();
      for (int i = 0; i < 20; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      final ConnectionWrapper connBA = worldB.network().peer.connections['a']!;
      connBA.setIceRestartVisualStep(2);
      connBA.markTwoPeerIceRestartAttempted();
      worldB.network().frame(KEY_FRAME_DEFAULT / 5, []);
      expect(connBA.iceRestartVisualStep, equals(2));

      // Commander gracefully transfers to 'c'.
      worldB.network().gameState.gameStateProto.actingCommanderId = 'c';
      worldB.network().frame(KEY_FRAME_DEFAULT / 5, []);
      expect(connBA.iceRestartVisualStep, equals(0));
      expect(connBA.twoPeerIceRestartAttempted, isFalse);
    });

    test('Commander prunes kept disconnected player once last bridge peer also drops',
        () async {
      var worldA = await createTestWorld('a');
      var worldB = await createTestWorld('b');
      var worldC = await createTestWorld('c');
      worldA.startAsServer('nameA');
      worldB.connectTo('a', 'nameB');
      worldB.network().getServerConnection()?.sendClientEnter();
      worldC.connectTo('a', 'nameC');
      worldC.network().getServerConnection()?.sendClientEnter();
      for (int i = 0; i < 20; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
      }
      expect(worldA.network().gameState.playerInfoList(), hasLength(3));

      // Drop 'b' on 'a' first: kept in GameState because 'c' still reaches 'b'.
      worldA.network().peer.connections['b']!.close('Not responding', sendGoodbye: false);
      worldA.network().peer.removeClosedConnection('b');
      expect(worldA.network().gameState.isInGame('b'), isTrue);

      // Now drop 'c' (the last bridge peer): 'b' must also be pruned from GameState!
      worldA.network().peer.connections['c']!.close('Not responding', sendGoodbye: false);
      worldA.network().peer.removeClosedConnection('c');
      expect(worldA.network().gameState.isInGame('c'), isFalse);
      expect(worldA.network().gameState.isInGame('b'), isFalse);
      expect(worldA.network().gameState.playerInfoList(), hasLength(1));
    });

    test('Client urgently broadcasts frameLagMillis to working peers when crossing 1.5s threshold',
        () async {
      var worldA = await createTestWorld('a');
      var worldB = await createTestWorld('b');
      var worldC = await createTestWorld('c');
      worldA.startAsServer('nameA');
      worldB.connectTo('a', 'nameB');
      worldB.network().getServerConnection()?.sendClientEnter();
      worldC.connectTo('a', 'nameC');
      worldC.network().getServerConnection()?.sendClientEnter();
      for (int i = 0; i < 20; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      final ConnectionWrapper connBA = worldB.network().peer.connections['a']!;
      // Advance connBA past the 1.5s problematic threshold while B <-> C stays healthy.
      for (int i = 0; i < connBA.problematicFramesBehindThreshold(); i++) {
        connBA.tick(KEY_FRAME_DEFAULT / 5, []);
      }
      expect(connBA.isProblematicFramesBehind(), isTrue);
      expect(connBA.frameLagMillis(), greaterThanOrEqualTo(1500));

      // B's frame immediately broadcasts ClientStatusData to working peer C.
      worldB.network().frame(KEY_FRAME_DEFAULT / 5, []);
      final PlayerInfoProto? bInfoOnC =
          worldC.network().gameState.playerInfoByConnectionId('b');
      expect(bInfoOnC, isNotNull);
      final ConnectionInfoProto aFromBOnC =
          bInfoOnC!.connectionInfo.firstWhere((c) => c.id == 'a');
      expect(aFromBOnC.frameLagMillis, greaterThanOrEqualTo(1500));
    });

    test('Healthy clients both ICE-restart commander when all peers report commander lagging',
        () async {
      var worldA = await createTestWorld('a');
      var worldB = await createTestWorld('b');
      var worldC = await createTestWorld('c');
      worldA.startAsServer('nameA');
      worldB.connectTo('a', 'nameB');
      worldB.network().getServerConnection()?.sendClientEnter();
      worldC.connectTo('a', 'nameC');
      worldC.network().getServerConnection()?.sendClientEnter();
      for (int i = 0; i < 20; i++) {
        worldA.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldB.frameDraw(KEY_FRAME_DEFAULT / 5);
        worldC.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      final ConnectionWrapper connBA = worldB.network().peer.connections['a']!;
      final ConnectionWrapper connCA = worldC.network().peer.connections['a']!;

      // First only B's link to A stalls while C -> A is healthy: B must NOT ICE-restart.
      for (int i = 0; i < connBA.twoPeerIceRestartThreshold(); i++) {
        connBA.tick(KEY_FRAME_DEFAULT / 5, []);
      }
      worldB.network().frame(KEY_FRAME_DEFAULT / 5, []);
      expect(connBA.twoPeerIceRestartAttempted, isFalse);

      // Now C's link to A also stalls (commander A changed network; B <-> C stays healthy).
      for (int i = 0; i < connCA.twoPeerIceRestartThreshold(); i++) {
        connCA.tick(KEY_FRAME_DEFAULT / 5, []);
      }
      // C urgently broadcasts A's lag to B; B sees C also reports A lagging.
      worldC.network().frame(KEY_FRAME_DEFAULT / 5, []);
      worldB.network().frame(KEY_FRAME_DEFAULT / 5, []);

      expect(connBA.twoPeerIceRestartAttempted, isTrue);
      expect(connBA.usesTurn, isTrue);
      expect(connCA.twoPeerIceRestartAttempted, isTrue);
      expect(connCA.usesTurn, isTrue);
    });

    test('findActiveGameConnection prunes zombie connection opened without DataChannel after OPEN_TIMEOUT', () async {
      DateTime now = DateTime(2026, 12, 12, 19, 0, 0);
      final Clock testClock = Clock(() => now);
      final WormWorld world = await createTestWorld('a');
      final Network net = world.network();

      final ConnectionWrapper zombie = ConnectionWrapper(
        net,
        world.hudMessages,
        'b',
        PacketListenerBindings(),
        world.config(),
        ConnectionFrameHandler(world.config()),
        testClock,
      );
      zombie.setRtcConnection(RTCPeerConnection());
      zombie.open(); // ICE connected without readyDataChannel().
      net.peer.connections['b'] = zombie;

      // Before OPEN_TIMEOUT, loader waits for the DataChannel to become ready.
      expect(net.findActiveGameConnection(), isFalse);

      // Past OPEN_TIMEOUT, tickConnections prunes the zombie so search completes.
      now = now
          .add(ConnectionStats.OPEN_TIMEOUT)
          .add(const Duration(milliseconds: 1));
      net.peer.tickConnections(0.05, []);
      expect(net.peer.connections.containsKey('b'), isFalse);
      expect(net.findActiveGameConnection(), isTrue);
    });

    test('Peer caps non-GameState inbound offers at MAX_CONNECTIONS (10) while always allowing GameState peers', () async {
      logConnectionData = false;
      final WormWorld host = await createTestWorld('host');
      host.startAsServer('Host');
      final PeerWrapper peer = host.network().peer;

      // Fill up to MAX_CONNECTIONS (10) with non-GameState connections.
      for (int i = 0; i < PeerWrapper.MAX_CONNECTIONS; i++) {
        final ConnectionWrapper conn = ConnectionWrapper(
          host.network(),
          host.hudMessages,
          'p$i',
          PacketListenerBindings(),
          host.config(),
          ConnectionFrameHandler(host.config()),
          clock,
        );
        conn.setRtcConnection(RTCPeerConnection());
        conn.open();
        peer.connections['p$i'] = conn;
      }
      expect(peer.connections.length, equals(PeerWrapper.MAX_CONNECTIONS));

      final String offerPayload = base64Encode(
        (WebRtcDanceProto()
              ..sdp = 'fake-sdp'
              ..sdpType = 'offer')
            .writeToBuffer(),
      );

      // An 11th non-GameState peer offer is ignored.
      peer.handleServerMessageForTest({
        'src': 'stranger',
        'dst': 'host',
        'type': WebRtcNegotiationProto_Type.OFFER.value.toString(),
        'payload': offerPayload,
      });
      expect(peer.connections.containsKey('stranger'), isFalse);
      expect(peer.connections.length, equals(PeerWrapper.MAX_CONNECTIONS));

      // A peer present in GameState is still accepted even past MAX_CONNECTIONS.
      await createTestWorld('gamePeer');
      host.network().gameState.gameStateProto.playerInfo.add(
        PlayerInfoProto()
          ..connectionId = 'gamePeer'
          ..name = 'GamePeer'
          ..inGame = true,
      );
      host.network().gameState.updateFromMap(host.network().gameState.gameStateProto);

      peer.handleServerMessageForTest({
        'src': 'gamePeer',
        'dst': 'host',
        'type': WebRtcNegotiationProto_Type.OFFER.value.toString(),
        'payload': offerPayload,
      });
      expect(peer.connections.containsKey('gamePeer'), isTrue);
      expect(peer.connections.length, equals(PeerWrapper.MAX_CONNECTIONS + 1));
    });

    test('autoConnectToPeers respects MAX_CONNECTIONS (10) while connectToAllPeersInGameState allows GameState peers past cap', () async {
      logConnectionData = false;
      final WormWorld host = await createTestWorld('host2');
      await createTestWorld('zGamePeer2');
      final PeerWrapper peer = host.network().peer;

      for (int i = 0; i < PeerWrapper.MAX_CONNECTIONS; i++) {
        final ConnectionWrapper conn = ConnectionWrapper(
          host.network(),
          host.hudMessages,
          'p$i',
          PacketListenerBindings(),
          host.config(),
          ConnectionFrameHandler(host.config()),
          clock,
        );
        conn.setRtcConnection(RTCPeerConnection());
        conn.open();
        peer.connections['p$i'] = conn;
      }

      host.network().gameState.gameStateProto.playerInfo.add(
        PlayerInfoProto()
          ..connectionId = 'zGamePeer2'
          ..name = 'GamePeer2'
          ..inGame = true,
      );
      host.network().gameState.updateFromMap(host.network().gameState.gameStateProto);

      peer.autoConnectToPeers();
      expect(peer.connections.length, equals(PeerWrapper.MAX_CONNECTIONS));

      host.connectToAllPeersInGameState();
      expect(peer.connections.containsKey('zGamePeer2'), isTrue);
      expect(peer.connections.length, equals(PeerWrapper.MAX_CONNECTIONS + 1));
    });

    test('Lobby peer ignores ended match GameState with winnerPlayerId after resetToPlayerSelect', () async {
      logConnectionData = false;
      final WormWorld host = await createTestWorld('winHost');
      final WormWorld client = await createTestWorld('winClient', completeLoader: false);
      host.startAsServer('Host');
      host.frameDraw(0.01);
      client.network().peer.connectTo('winHost');

      // Mark match as ended with a winner.
      host.network().gameState.gameStateProto.winnerPlayerId = 'winHost';
      host.network().peer.connections['winClient']!.sendSingleUpdate(
          StateUpdate()..gameState = host.network().gameState.gameStateProto);

      // Client in PLAYER_SELECT must ignore the ended match GameState.
      expect(client.network().gameState.gameStateProto.actingCommanderId, isEmpty);
      expect(client.network().joinableGames(), isEmpty);
      expect(client.network().hasJoinableGame(), isFalse);
    });

    test('noMoreConnectionsAvailable stays true after clearClosedConnections when an unreachable peer never opened', () async {
      logConnectionData = false;
      final WormWorld host = await createTestWorld('liveHost');
      final WormWorld client = await createTestWorld('rejoinClient', completeLoader: false);
      final PeerWrapper peer = client.network().peer;
      final TestServerChannel channel = peer.serverChannel as TestServerChannel;
      final TestConnectionFactory connFactory =
          getIt<ConnectionFactory>() as TestConnectionFactory;
      connFactory.failConnectionsTo['rejoinClient'] = ['ghostPeer'];

      // Connect to liveHost and also add an unreachable peer 'ghostPeer' that never opens.
      channel.simulatePeerAdded('liveHost');
      channel.simulatePeerAdded('ghostPeer');
      await Future<void>.delayed(Duration.zero);
      expect(peer.connections.containsKey('liveHost'), isTrue);
      expect(peer.connections.containsKey('ghostPeer'), isTrue);

      // Simulate ghostPeer closing before ever opening (e.g. OpenTimeout).
      final ConnectionWrapper ghostConn = peer.connections['ghostPeer']!;
      ghostConn.close('Open timeout');
      expect(ghostConn.wasOpen(), isFalse);
      peer.removeClosedConnection('ghostPeer');

      // liveHost is still connected and replied with pong (not a commander yet).
      final ConnectionWrapper liveConn = peer.connections['liveHost']!;
      liveConn.sendPing(true);
      host.frameDraw(0.01);

      // Simulate Continue button clearing _closedConnectionPeers while ghostPeer stays unreachable.
      peer.clearClosedConnections();

      expect(peer.hasUnprobedPeers(), isFalse);
      expect(peer.noMoreConnectionsAvailable(), isTrue);
      expect(client.network().findActiveGameConnection(), isTrue);
    });

    test('clears peer from _unreachablePeerIds once a connection becomes active', () async {
      logConnectionData = false;
      final WormWorld latePeerWorld = await createTestWorld('latePeer');
      final WormWorld client = await createTestWorld('lateClient', completeLoader: false);
      final PeerWrapper peer = client.network().peer;
      final TestServerChannel channel = peer.serverChannel as TestServerChannel;
      final TestConnectionFactory connFactory =
          getIt<ConnectionFactory>() as TestConnectionFactory;
      connFactory.failConnectionsTo['lateClient'] = ['latePeer'];

      // Simulate initial failed open attempt to latePeer -> marked unreachable.
      channel.simulatePeerAdded('latePeer');
      await Future<void>.delayed(Duration.zero);
      final ConnectionWrapper neverOpened = peer.connections['latePeer']!;
      neverOpened.close('Open timeout');
      expect(neverOpened.wasOpen(), isFalse);
      peer.removeClosedConnection('latePeer');
      peer.clearClosedConnections();
      expect(peer.noMoreConnectionsAvailable(), isTrue);

      // Now latePeer connects inbound and becomes active -> clears _unreachablePeerIds.
      connFactory.failConnectionsTo.remove('lateClient');
      latePeerWorld.network().peer.connectTo('lateClient');
      peer.connections['latePeer']!.open();
      expect(peer.connections['latePeer']!.isActiveConnection(), isTrue);
      peer.tickConnections(0.016, []);

      // After closing cleanly and clearing closed connections, latePeer is no longer unreachable.
      peer.connections['latePeer']!.close('Match ended');
      peer.removeClosedConnection('latePeer');
      peer.clearClosedConnections();
      expect(peer.hasUnprobedPeers(), isTrue);
      expect(peer.autoConnectToPeers(), isTrue);
      expect(peer.connections.containsKey('latePeer'), isTrue);
    });

    test('ignores previous sessionStorage peerId after simulated page reload',
        () async {
      await createTestWorld('oldPeer', completeLoader: false);

      // Simulate tab reload: new peer 'newPeer' starts while 'oldPeer' is still
      // lingering in signaling active peers, and sessionStorage holds 'oldPeer'.
      final WormWorld reloaded = await createTestWorld(
        'newPeer',
        signalPeerOpen: false,
        completeLoader: false,
      );
      getIt<SessionStorage>()[PeerWrapper.LAST_PEER_ID_SESSION_KEY] = 'oldPeer';
      await signalOpen(reloaded, <String>['oldPeer']);
      final PeerWrapper reloadedPeer = reloaded.network().peer;
      expect(reloadedPeer.connections.containsKey('oldPeer'), isFalse);
      expect(reloadedPeer.noMoreConnectionsAvailable(), isTrue);

      // Also ignored if 'oldPeer' arrives later via peerAddedStream, while a
      // genuine other peer still connects normally.
      final TestServerChannel channel =
          reloadedPeer.serverChannel as TestServerChannel;
      channel.simulatePeerAdded('oldPeer');
      await Future<void>.delayed(Duration.zero);
      expect(reloadedPeer.connections.containsKey('oldPeer'), isFalse);

      final WormWorld realWorld = await createTestWorld('realPeer',
          signalPeerOpen: false, completeLoader: false);
      await signalOpen(realWorld, <String>[]);
      channel.simulatePeerAdded('realPeer');
      await Future<void>.delayed(Duration.zero);
      expect(reloadedPeer.connections.containsKey('realPeer'), isTrue);
    });

    test('tombstones timed-out outbound connection and resurfaces it on late ANSWER',
        () async {
      logConnectionData = false;
      final WormWorld callerWorld =
          await createTestWorld('caller', completeLoader: false);
      await createTestWorld('slowPeer', completeLoader: false);
      final PeerWrapper caller = callerWorld.network().peer;
      final TestConnectionFactory connFactory =
          getIt<ConnectionFactory>() as TestConnectionFactory;
      final TestServerChannel callerChannel =
          caller.serverChannel as TestServerChannel;

      // Initiate outbound OFFER to 'slowPeer', holding back its delivery first.
      connFactory.failConnectionsTo['caller'] = ['slowPeer'];
      final ConnectionWrapper outbound = caller.connectTo('slowPeer');
      expect(caller.connections.containsKey('slowPeer'), isTrue);
      expect(outbound.awaitingRemoteAnswer, isTrue);

      // Simulate open timeout removal -> tombstoned (not destroyed yet).
      caller.removeClosedConnection('slowPeer');
      expect(caller.connections.containsKey('slowPeer'), isFalse);
      expect(caller.tombstonedCountForTest, equals(1));
      expect(caller.noMoreConnectionsAvailable(), isTrue);

      // Delayed OFFER finally reaches 'slowPeer', whose ANSWER arrives after
      // timeout -> caller resurfaces the exact tombstoned connection and opens!
      connFactory.failConnectionsTo.remove('caller');
      final WebRtcDanceProto delayedOffer = WebRtcDanceProto()
        ..sdp = 'sdp_caller_slowPeer'
        ..sdpType = 'offer'
        ..candidates.add('candidate1');
      callerChannel.sendData(
        'slowPeer',
        WebRtcNegotiationProto_Type.OFFER.value.toString(),
        base64Encode(delayedOffer.writeToBuffer()),
      );
      await Future<void>.delayed(Duration.zero);

      expect(caller.tombstonedCountForTest, equals(0));
      expect(caller.connections['slowPeer'], same(outbound));
      expect(outbound.awaitingRemoteAnswer, isFalse);
      expect(outbound.isActiveConnection(), isTrue);
    });

    test('answerer resets open timeout window when sending delayed ANSWER',
        () async {
      DateTime now = DateTime.fromMillisecondsSinceEpoch(1700000000000);
      await withClock(Clock(() => now), () async {
        final WormWorld answererWorld =
            await createTestWorld('answerer', completeLoader: false);
        final PeerWrapper answerer = answererWorld.network().peer;
        final TestConnectionFactory connFactory =
            getIt<ConnectionFactory>() as TestConnectionFactory;
        connFactory.deferInboundAnswerForTest = true;

        final TestServerChannel offererChannel =
            TestServerChannel.withExplicitId('offerer');
        offererChannel.connectedToServer = true;
        final WebRtcDanceProto offer = WebRtcDanceProto()
          ..sdp = 'sdp_offerer_answerer'
          ..sdpType = 'offer'
          ..candidates.add('candidate1');
        offererChannel.sendData(
          'answerer',
          WebRtcNegotiationProto_Type.OFFER.value.toString(),
          base64Encode(offer.writeToBuffer()),
        );
        await Future<void>.delayed(Duration.zero);

        final ConnectionWrapper inbound = answerer.connections['offerer']!;
        expect(connFactory.deferredInboundNegotiatorForTest, isNotNull);

        // Simulate tab pause / slow ICE gathering past the 6s open timeout.
        now = now.add(const Duration(seconds: 7));
        expect(inbound.isClosedConnection(), isTrue);

        // Sending ANSWER triggers wrapper.markSignalingActivity(), giving a
        // fresh 6s window for ICE/DTLS to finish instead of instant timeout.
        connFactory.deferredInboundNegotiatorForTest!.onIceCandidate(null);
        await Future<void>.delayed(Duration.zero);
        expect(inbound.isClosedConnection(), isFalse);
      });
    });

    test('sendDataWithKeyFramesToAll isolates per-peer GameStateUpdates', () async {
      logConnectionData = false;
      final WormWorld hostWorld = await createTestWorld('hostIso');
      await createTestWorld('peerA');
      await createTestWorld('peerB');
      final PeerWrapper host = hostWorld.network().peer;
      final ConnectionWrapper connA = host.connectTo('peerA');
      final ConnectionWrapper connB = host.connectTo('peerB');
      expect(connA.isActiveConnection(), isTrue);
      expect(connB.isActiveConnection(), isTrue);

      // Put a peer-A-only reliable update into A's buffer.
      final StateUpdate onlyForA = StateUpdate()
        ..dataReceipt = 77701
        ..spriteRemoval = 555;
      connA.reliableHelper().reliableDataBuffer[77701] = onlyForA;

      // Broadcast a keyframe to both A and B.
      final GameStateUpdates broadcast = GameStateUpdates()..keyFrame = 1;
      host.sendDataWithKeyFramesToAll(broadcast);

      // Peer B must NOT inherit Peer A's reliable update!
      expect(connB.reliableHelper().reliableDataBuffer.containsKey(77701), isFalse);
      expect(broadcast.stateUpdate, isEmpty);
    });

    test('clears stuck pendingCommandTransfer on target disconnect and timeout',
        () async {
      DateTime now = DateTime.fromMillisecondsSinceEpoch(1700000000000);
      await withClock(Clock(() => now), () async {
        final WormWorld hostWorld = await createTestWorld('cmdHost');
        await createTestWorld('cmdTarget');
        final Network hostNet = hostWorld.network();
        hostWorld.startAsServer('host');
        hostNet.peer.connectTo('cmdTarget');

        // 1. Disconnecting the transfer target clears _pendingCommandTransfer immediately.
        hostNet.setPendingCommandTransferForTest('cmdTarget');
        expect(hostNet.pendingCommandTransfer(), equals('cmdTarget'));
        hostNet.peer.removeClosedConnection('cmdTarget');
        expect(hostNet.pendingCommandTransfer(), isNull);

        // 2. Unacknowledged transfer clears automatically after COMMAND_TRANSFER_TIMEOUT.
        await createTestWorld('cmdTarget2');
        hostNet.peer.connectTo('cmdTarget2');
        hostNet.setPendingCommandTransferForTest('cmdTarget2');
        now = now.add(Network.COMMAND_TRANSFER_TIMEOUT);
        hostNet.clearPendingCommandTransferIfStaleOrDisconnected();
        expect(hostNet.pendingCommandTransfer(), isNull);
      });
    });

    test('fullFrameSecondsRemaining sends full frames to multiple peers until TTL expires',
        () async {
      final WormWorld hostWorld = await createTestWorld('ffHost');
      hostWorld.startAsServer('host');
      hostWorld.spriteIndex.putPendingSpritesInWorld();

      final LocalPlayerSprite self = hostWorld.playerSprite!;
      self.fullFrameSecondsRemaining = 0.0;
      self.requestFullFrames();
      expect(self.fullFrameSecondsRemaining,
          equals(Sprite.FULL_FRAME_TTL_SECONDS));

      // Multiple peers reading within the TTL window all receive FLAG_FULL_FRAME
      // and serializing does not consume the timer.
      for (int peer = 0; peer < 3; peer++) {
        final SpriteUpdate update = toSpriteUpdate(self, false);
        expect(update.flags & Sprite.FLAG_FULL_FRAME,
            equals(Sprite.FLAG_FULL_FRAME),
            reason: 'Peer $peer must receive full frame during TTL');
      }
      expect(self.fullFrameSecondsRemaining,
          equals(Sprite.FULL_FRAME_TTL_SECONDS));

      // Halfway through the TTL window, full frames are still sent.
      self.tickFullFrameTimer(Sprite.FULL_FRAME_TTL_SECONDS / 2);
      expect(self.fullFrameSecondsRemaining, greaterThan(0.0));
      expect(toSpriteUpdate(self, false).flags & Sprite.FLAG_FULL_FRAME,
          equals(Sprite.FLAG_FULL_FRAME));

      // Once the TTL expires, non-keyframe updates are delta-only again.
      self.tickFullFrameTimer(Sprite.FULL_FRAME_TTL_SECONDS / 2);
      expect(self.fullFrameSecondsRemaining, equals(0.0));
      expect(toSpriteUpdate(self, false).flags & Sprite.FLAG_FULL_FRAME,
          equals(0));
    });

    test('In-game client ignores cross-game GameStates from both commanders and non-commanders and closes stray links',
        () async {
      final WormWorld hostA = await createTestWorld('a');
      final WormWorld clientC = await createTestWorld('c');
      final WormWorld hostB = await createTestWorld('b');
      final WormWorld clientD = await createTestWorld('d');

      hostA.startAsServer('HostA');
      hostB.startAsServer('HostB');

      clientC.connectTo('a', 'ClientC');
      clientC.network().getServerConnection()?.sendClientEnter();
      clientD.connectTo('b', 'ClientD');
      clientD.network().getServerConnection()?.sendClientEnter();

      for (int i = 0; i < 15; i++) {
        hostA.frameDraw(KEY_FRAME_DEFAULT / 5);
        clientC.frameDraw(KEY_FRAME_DEFAULT / 5);
        hostB.frameDraw(KEY_FRAME_DEFAULT / 5);
        clientD.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      final String uuidA = clientC.network().gameState.gameStateProto.gameUuid;
      expect(uuidA, isNotEmpty);
      expect(clientC.network().gameState.gameStateProto.actingCommanderId,
          equals('a'));
      expect(clientC.network().gameState.isInGame('c'), isTrue);

      // Stray connections from match B (both non-commander 'd' and commander 'b').
      clientC.network().peer.connectTo('d');
      clientC.network().peer.connectTo('b');
      for (int i = 0; i < 4; i++) {
        clientC.frameDraw(0.05);
        clientD.frameDraw(0.05);
        hostB.frameDraw(0.05);
      }

      // Send match B's GameState from non-commander 'd' (actingCommanderId = 'b' != 'd').
      clientD.network().peer.connections['c']?.sendSingleUpdate(
            StateUpdate()..gameState = hostB.network().gameState.gameStateProto,
          );
      // Also send match B's GameState from commander 'b'.
      hostB.network().peer.connections['c']?.sendSingleUpdate(
            StateUpdate()..gameState = hostB.network().gameState.gameStateProto,
          );
      clientC.frameDraw(0.05);

      // Client C must remain in match A without flip-flopping and close stray links.
      expect(clientC.network().gameState.gameStateProto.gameUuid, equals(uuidA));
      expect(clientC.network().gameState.gameStateProto.actingCommanderId,
          equals('a'));
      expect(clientC.network().gameState.isInGame('c'), isTrue);
      expect(clientC.network().peer.connections['d']?.isClosedConnection() ?? true,
          isTrue);
      expect(clientC.network().peer.connections['b']?.isClosedConnection() ?? true,
          isTrue);
    });

    test('LateForwardedFullFrame_DoesNotResurrectRemovedSpriteWithinGracePeriod',
        () async {
      WormWorld hostA = await createTestWorld('a');
      WormWorld clientB = await createTestWorld('b');
      hostA.startAsServer('HostA');
      clientB.connectTo('a', 'ClientB');
      clientB.network().getServerConnection()?.sendClientEnter();
      for (int i = 0; i < 6; i++) {
        hostA.frameDraw(KEY_FRAME_DEFAULT / 5);
        clientB.frameDraw(KEY_FRAME_DEFAULT / 5);
      }

      // Host A spawns a projectile/rope-like non-player sprite and sends it to B.
      final int tempSpriteId = 1050;
      final ConnectionWrapper connOnB = clientB.network().getServerConnection()!;
      final SpriteUpdate fullCreate = SpriteUpdate()
        ..spriteId = tempSpriteId
        ..flags = Sprite.FLAG_FULL_FRAME
        ..remoteRepresentation = SpriteConstructor.ROPE_SPRITE.index
        ..spriteType = SpriteType.CUSTOM.index
        ..position = Vec2(100.0, 100.0).toProto()
        ..velocity = Vec2.ZERO.toProto()
        ..size = Vec2(10.0, 10.0).toProto()
        ..angle = 0.0
        ..frames = 1
        ..rotationVelocity = 0.0;

      // Simulate spriteRemoval arriving on B first.
      connOnB.receiveData(PacketWrapper((GameStateUpdates()
            ..lastFrameSeen = 0
            ..stateUpdate.add(StateUpdate()
              ..dataReceipt = 9999
              ..spriteRemoval = tempSpriteId))
          .writeToBuffer()));
      clientB.frameDraw(0.05);
      expect(clientB.spriteIndex[tempSpriteId], isNull);
      expect(clientB.spriteIndex.isRecentlyNetworkRemoved(tempSpriteId), isTrue);

      // Now a delayed frameless REMOTE_FORWARD full-frame create arrives for tempSpriteId.
      // Because it is tombstoned, it must NOT resurrect a ghost sprite!
      connOnB.receiveData(PacketWrapper((GameStateUpdates()
            ..lastFrameSeen = 0
            ..spriteUpdates.add(fullCreate))
          .writeToBuffer()));
      clientB.frameDraw(0.05);
      expect(clientB.spriteIndex[tempSpriteId], isNull);

      // After the 20s grace period expires, the ID is eligible for reuse again.
      final DateTime future =
          DateTime.now().add(SpriteIndex.REMOVAL_TOMBSTONE_GRACE).add(const Duration(seconds: 1));
      expect(
        clientB.spriteIndex.isRecentlyNetworkRemoved(tempSpriteId, now: future),
        isFalse,
      );
    });

    test('removeClosedConnection notifies peer disconnect listeners', () async {
      final WormWorld hostWorld = await createTestWorld('dcHost');
      await createTestWorld('dcPeer');
      final List<String> disconnected = <String>[];
      hostWorld.network().addPeerDisconnectListener(disconnected.add);

      final PeerWrapper host = hostWorld.network().peer;
      host.connectTo('dcPeer');
      host.removeClosedConnection('dcPeer');

      expect(disconnected, equals(<String>['dcPeer']));
    });

    test('_sendNegotiatorPayload serializes passed proto on signaling path',
        () async {
      final WormWorld senderWorld = await createTestWorld('sigSender');
      await createTestWorld('sigReceiver');
      final PeerWrapper sender = senderWorld.network().peer;
      final ConnectionWrapper conn = sender.connectTo('sigReceiver');
      final TestServerChannel senderChannel =
          sender.serverChannel as TestServerChannel;
      senderChannel.sentData.clear();

      final WebRtcDanceProto explicitProto = WebRtcDanceProto()
        ..sdp = 'explicit-restart-sdp'
        ..sdpType = 'offer'
        ..candidates.add('explicit-candidate');
      sender.sendNegotiatorPayloadForTest(
        conn.negotiator,
        explicitProto,
        WebRtcNegotiationProto_Type.ICE_RESTART_OFFER,
      );
      await Future<void>.delayed(Duration.zero);

      final List<Map<String, String>> restartMsgs = senderChannel.sentData
          .where((Map<String, String> d) =>
              d['dst'] == 'sigReceiver' &&
              d['type'] ==
                  WebRtcNegotiationProto_Type.ICE_RESTART_OFFER.value.toString())
          .toList();
      expect(restartMsgs, hasLength(1));
      final WebRtcDanceProto decoded =
          WebRtcDanceProto.fromBuffer(base64Decode(restartMsgs.single['payload']!));
      expect(decoded.sdp, equals('explicit-restart-sdp'));
      expect(decoded.candidates, equals(<String>['explicit-candidate']));
    });

    test('stateBundle pass cache delivers urgent GameState to all peers and reuses local sprite protos',
        () async {
      final WormWorld hostWorld = await createTestWorld('ubHost');
      hostWorld.startAsServer('host');
      hostWorld.spriteIndex.putPendingSpritesInWorld();

      final Network net = hostWorld.network();
      net.gameState.markAsUrgent();

      final GameStateUpdates peer1Bundle = GameStateUpdates();
      final GameStateUpdates peer2Bundle = GameStateUpdates();

      net.beginStateBundlePass();
      net.stateBundle(false, peer1Bundle, recipientId: 'peer1');
      net.stateBundle(false, peer2Bundle, recipientId: 'peer2');
      net.endStateBundlePass();

      // Both peers must receive the urgent GameState update on this single pass.
      expect(peer1Bundle.stateUpdate.any((StateUpdate u) => u.hasGameState()),
          isTrue);
      expect(peer2Bundle.stateUpdate.any((StateUpdate u) => u.hasGameState()),
          isTrue);
      // Local sprite update protos are shared across peers within the pass.
      expect(peer1Bundle.spriteUpdates, isNotEmpty);
      expect(peer2Bundle.spriteUpdates.first,
          same(peer1Bundle.spriteUpdates.first));

      // Urgent flag is cleared after the pass completes.
      final GameStateUpdates nextPassBundle = GameStateUpdates();
      net.beginStateBundlePass();
      net.stateBundle(false, nextPassBundle, recipientId: 'peer1');
      net.endStateBundlePass();
      expect(nextPassBundle.stateUpdate.any((StateUpdate u) => u.hasGameState()),
          isFalse);
    });
  });
}
