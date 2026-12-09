import 'package:dart2d/bindings/annotations.dart';
import 'package:dart2d/sprites/sprites.dart';
import 'package:dart2d/util/util.dart';
import 'package:dart2d/worlds/worm_world.dart';
import 'package:test/test.dart';

import 'lib/test_env.dart';
import 'lib/test_factories.dart';
import 'lib/test_injector.dart';
import 'lib/test_lib.dart';

class _RecordedEvent {
  final String action;
  final String? category;
  final int? count;
  final String? label;

  _RecordedEvent(this.action, this.category, this.count, this.label);
}

class _RecordingGaReporter extends GaReporter {
  final List<_RecordedEvent> events = <_RecordedEvent>[];

  @override
  reportEvent(String action, [String? category, int? count, String? label]) {
    events.add(_RecordedEvent(action, category, count, label));
  }
}

void main() {
  setUpAll(() {
    configureDependencies();
    throwIfLoggingUnexpected = false;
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

  group('GaReporter', () {
    test('reportError formats, truncates to 100 chars, deduplicates, and caps per session', () {
      final _RecordingGaReporter ga = _RecordingGaReporter();
      final StackTrace stack = StackTrace.fromString(
        '#0      WormWorld.frame (package:dart2d/worlds/worm_world.dart:123:5)\n'
        '#1      main (web/wormworld.dart:24:3)',
      );

      final String longErr = 'Bad state: ' + ('x' * 150);
      ga.reportError('WormWorld', longErr, stackTrace: stack, fatal: true);
      // Duplicate error is ignored.
      ga.reportError('WormWorld', longErr, stackTrace: stack, fatal: true);

      expect(ga.events, hasLength(1));
      final _RecordedEvent ev = ga.events.first;
      expect(ev.action, equals('exception'));
      expect(ev.category, equals('fatal'));
      expect(ev.count, equals(1));
      expect(ev.label, isNotNull);
      expect(ev.label!.length, equals(GaReporter.MAX_ERROR_DESCRIPTION_CHARS));
      expect(ev.label!, startsWith('WormWorld: Bad state: '));

      // Distinct errors up to MAX_ERRORS_PER_SESSION are recorded, then capped.
      for (int i = 0; i < GaReporter.MAX_ERRORS_PER_SESSION + 5; i++) {
        ga.reportError('Net', 'err_$i', fatal: false);
      }
      expect(ga.events, hasLength(GaReporter.MAX_ERRORS_PER_SESSION));
      expect(ga.events[1].category, equals('error'));
      expect(ga.events[1].count, equals(0));
      expect(ga.events[1].label, equals('Net: err_0'));
    });

    test('network, connection, and lobby events use GA4 action/label structure without noisy connect spam', () async {
      final WormWorld worldA = await createTestWorld('gaa');
      final WormWorld worldB = await createTestWorld('gab');
      FakeGaReporter.recordedEvents.clear();

      // reportNetworkEvent puts the event name in action and "Network" in category.
      worldA.network().reportNetworkEvent('two_commander_connection');
      expect(
        FakeGaReporter.recordedEvents.any((e) =>
            e.action == 'two_commander_connection' && e.category == 'Network'),
        isTrue,
      );

      // Connect and drop connection.
      worldA.startAsServer('host');
      worldB.connectTo('gaa', 'client');
      for (int i = 0; i < 15; i++) {
        worldA.frameDraw(0.02);
        worldB.frameDraw(0.02);
      }

      // Noisy connection_created / connection_received are no longer emitted.
      expect(
        FakeGaReporter.recordedEvents.where((e) =>
            e.action == 'connection_created' ||
            e.action == 'connection_received'),
        isEmpty,
      );

      // Closing an open connection reports closed_after_open with context label.
      final conn = worldA.network().peer.connections['gab']!;
      conn.close('test drop');
      worldA.network().peer.removeClosedConnection('gab');
      expect(
        FakeGaReporter.recordedEvents.any((e) =>
            e.action == 'closed_after_open' &&
            e.category == 'Connection' &&
            (e.label?.contains('turn=') ?? false)),
        isTrue,
      );
    });

    test('weapon_kill and weapon_self_kill report Mod name for weapon balance tracking', () async {
      final WormWorld worldA = await createTestWorld('balA');
      final WormWorld worldB = await createTestWorld('balB');
      worldA.startAsServer('host');
      worldB.connectTo('balA', 'client');
      for (int i = 0; i < 15; i++) {
        worldA.frameDraw(0.02);
        worldB.frameDraw(0.02);
      }

      final LocalPlayerSprite host = worldA.playerSprite!;
      final LocalPlayerSprite client =
          worldA.spriteIndex[worldB.playerSprite!.networkId!] as LocalPlayerSprite;
      FakeGaReporter.recordedEvents.clear();

      // Enemy kill -> weapon_kill with Mod.ZOOKA.
      client.takeDamage(client.health + 50, host, Mod.ZOOKA);
      expect(
        FakeGaReporter.recordedEvents.any((e) =>
            e.action == 'weapon_kill' &&
            e.category == 'Balance' &&
            e.count == 1 &&
            e.label == Mod.ZOOKA.name),
        isTrue,
      );

      // Self-kill -> weapon_self_kill with Mod.BANANA.
      host.takeDamage(host.health + 50, host, Mod.BANANA);
      expect(
        FakeGaReporter.recordedEvents.any((e) =>
            e.action == 'weapon_self_kill' &&
            e.category == 'Balance' &&
            e.count == 1 &&
            e.label == Mod.BANANA.name),
        isTrue,
      );
    });

    test('isDebugLocation detects localhost and port 8080', () {
      expect(isDebugLocation('localhost', ''), isTrue);
      expect(isDebugLocation('LocalHost', '80'), isTrue);
      expect(isDebugLocation('192.168.1.42', '8080'), isTrue);
      expect(isDebugLocation('wormworld.org', '8080'), isTrue);

      expect(isDebugLocation('wormworld.org', ''), isFalse);
      expect(isDebugLocation('wormworld.org', '443'), isFalse);
      expect(isDebugLocation('192.168.1.42', '443'), isFalse);
    });
  });
}
