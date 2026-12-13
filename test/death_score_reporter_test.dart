import 'dart:typed_data';

import 'package:dart2d/net/helpers.dart';
import 'package:dart2d/net/state_updates.pb.dart';
import 'package:dart2d/sprites/sprites.dart';
import 'package:dart2d/util/util.dart';
import 'package:dart2d/worlds/world_util.dart';
import 'package:dart2d/worlds/worm_world.dart';
import 'package:mockito/mockito.dart';
import 'package:test/test.dart';
import 'package:web/web.dart';

import 'lib/test_factories.dart';
import 'lib/test_injector.dart';
import 'lib/test_lib.dart';
import 'lib/test_mocks.mocks.dart';

void main() {
  setUpAll(() {
    configureDependencies();
  });

  group('DeathScoreReporter', () {
    late MockNetwork mockNetwork;
    late DeathScoreReporter reporter;

    setUp(() {
      clearEnvironment();
      mockNetwork = MockNetwork();
      when(mockNetwork.isCommander()).thenReturn(true);
      reporter = DeathScoreReporter(mockNetwork);
    });

    tearDown(() {
      clearEnvironment();
    });

    test('No-ops when not commander', () {
      when(mockNetwork.isCommander()).thenReturn(false);
      reporter.tick(0.5);
      reporter.recordDamage(
        victimId: 'p1',
        sourceId: 'p2',
        mod: Mod.ZOOKA,
        damage: 40,
      );
      expect(reporter.recentEvents(), isEmpty);
      expect(
        reporter.evaluateDeath(
          victimId: 'p1',
          killerId: 'p2',
          killingMod: Mod.ZOOKA,
          killingDamage: 40,
        ),
        isNull,
      );
    });

    test('4-second circular buffer expires old events', () {
      reporter.recordDamage(
        victimId: 'p1',
        sourceId: 'p2',
        mod: Mod.SNAIL,
        damage: 15,
        wasAirborne: true,
      );
      expect(reporter.recentEvents().length, equals(1));

      // Advance past 4.0s window -> old event is excluded from replay.
      reporter.tick(4.1);
      final DeathScoreReport? report = reporter.evaluateDeath(
        victimId: 'p1',
        killerId: 'p3',
        killingMod: Mod.ZOOKA,
        killingDamage: 30,
      );
      expect(report, isNotNull);
      expect(report!.stepCount, equals(1));
      expect(report.tags, isNot(contains('Mid-Air')));
      expect(report.formatDeathBanner(), equals('Death score ${report.score}'));
    });

    test('Rope attached to killer projectile scores high with Roped Killer Shot', () {
      reporter.recordRopeAttachProjectile(
        ownerId: 'p1',
        projectileOwnerId: 'p2',
        detail: 'ZookaProjectile',
      );
      reporter.tick(0.5);
      reporter.recordDamage(
        victimId: 'p1',
        sourceId: 'p2',
        mod: Mod.ZOOKA,
        damage: 60,
        wasAirborne: true,
        speed: 400.0,
      );
      final DeathScoreReport? report = reporter.evaluateDeath(
        victimId: 'p1',
        killerId: 'p2',
        killingMod: Mod.ZOOKA,
        killingDamage: 60,
      );
      expect(report, isNotNull);
      expect(report!.tags, contains('Roped Killer Shot'));
      expect(report.tags, contains('Mid-Air'));
      expect(report.tags, contains('High-Speed'));
      expect(report.stepCount, greaterThanOrEqualTo(3));
      expect(report.score, greaterThanOrEqualTo(DeathScoreReporter.HILARIOUS_SCORE_THRESHOLD));
    });

    test('Near-death powerup clutch followed by revenge kill triggers Clutch Revenge', () {
      // Attacker (p1) puts defender (p2) into near-death.
      reporter.recordDamage(
        victimId: 'p2',
        sourceId: 'p1',
        mod: Mod.ZOOKA,
        damage: 85,
      );
      reporter.recordNearDeath(
        victimId: 'p2',
        sourceId: 'p1',
        mod: Mod.ZOOKA,
      );
      reporter.tick(0.6);
      // Defender grabs a health/mystery powerup just in time.
      reporter.recordPowerupPickup(
        victimId: 'p2',
        powerupName: 'HEALTH',
        wasNearDeath: true,
      );
      reporter.tick(0.8);
      // Defender revenge-kills p1!
      reporter.recordDamage(
        victimId: 'p1',
        sourceId: 'p2',
        mod: Mod.BANANA,
        damage: 100,
      );
      final DeathScoreReport? report = reporter.evaluateDeath(
        victimId: 'p1',
        killerId: 'p2',
        killingMod: Mod.BANANA,
        killingDamage: 100,
      );
      expect(report, isNotNull);
      expect(report!.tags, contains('Clutch Revenge'));
    });

    test('Chaos event when 3+ players take damage in 3 seconds', () {
      reporter.recordDamage(
        victimId: 'p1',
        sourceId: 'p2',
        mod: Mod.BANANA,
        damage: 35,
      );
      reporter.recordDamage(
        victimId: 'p2',
        sourceId: 'p2',
        mod: Mod.BANANA,
        damage: 35,
        isSelfDamage: true,
      );
      reporter.recordDamage(
        victimId: 'p3',
        sourceId: 'p2',
        mod: Mod.BANANA,
        damage: 50,
      );
      final DeathScoreReport? report = reporter.evaluateDeath(
        victimId: 'p3',
        killerId: 'p2',
        killingMod: Mod.BANANA,
        killingDamage: 50,
      );
      expect(report, isNotNull);
      expect(report!.tags, contains('Total Chaos'));
      expect(report.formatDeathBanner(), startsWith('Death score ${report.score}: '));
    });

    test('Death score syncs to client and renders in drawDeathOverlay', () async {
      final WormWorld world = await createTestWorld('a');
      world.startAsServer('Alice');
      world.frameDraw(0.2);

      final LocalPlayerSprite victim = world.playerSprite!;
      victim.takeDamage(120, victim, Mod.LAVA);
      expect(victim.deathScoreText, isNotNull);
      expect(victim.deathScoreText, startsWith('Death score '));
      expect(
        world.deathScoreReporter()!.lastReportFor(victim.info.connectionId)!.tags,
        contains('LAVA'),
      );

      // Round-trip through getCommanderToOwnerData -> commanderToOwnerData.
      final ExtraSpriteData ownerData = victim.getCommanderToOwnerData();
      victim.spawnIn = LocalPlayerSprite.RESPAWN_TIME - 2.0;
      final FakeCanvas canvas = FakeCanvas();
      drawKilledView(
        canvas.context2D,
        world,
        800,
        600,
        victim,
        world.spriteIndex,
        world.imageIndex(),
      );
      expect(ownerData.extraString.length, greaterThanOrEqualTo(4));
      expect(ownerData.extraString[3], equals(victim.deathScoreText));
    });

    test('Shooting/boosting a shark before it kills you triggers Turbo Shark Backfire', () {
      reporter.recordSharkBoosted(
        boosterId: 'p1',
        speed: 260.0,
        sharkId: 77,
      );
      reporter.tick(0.7);
      reporter.recordDamage(
        victimId: 'p1',
        sourceId: 'p2',
        mod: Mod.SHARK,
        damage: 70,
      );
      final DeathScoreReport? report = reporter.evaluateDeath(
        victimId: 'p1',
        killerId: 'p2',
        killingMod: Mod.SHARK,
        killingDamage: 70,
      );
      expect(report, isNotNull);
      expect(report!.tags, contains('Turbo Shark Backfire'));
      expect(report.score, greaterThanOrEqualTo(DeathScoreReporter.HILARIOUS_SCORE_THRESHOLD));
      expect(
        DEATH_SCORE_TAUNTS['Turbo Shark Backfire'],
        contains(report.highlight),
      );
      expect(
        report.formatDeathBanner(),
        equals('Death score ${report.score}: ${report.highlight}'),
      );
    });

    test('Famous Last Words, Spawn Speedrun, Icarus, Posthumous, Floor Removed, and Double Ambush score cleanly', () {
      reporter.recordSpawn(playerId: 'p1');
      reporter.tick(0.4);
      reporter.recordEmojiTaunt(playerId: 'p1', emoji: '😂');
      reporter.tick(0.3);
      reporter.recordDamage(
        victimId: 'p1',
        sourceId: 'p2',
        mod: Mod.BEEHIVE,
        damage: 25,
        wasAirborne: true,
      );
      reporter.tick(0.3);
      reporter.recordFlightFuelEmpty(playerId: 'p1', detail: 'jetpack');
      reporter.tick(0.3);
      reporter.recordDamage(
        victimId: 'p1',
        sourceId: 'p2',
        mod: Mod.LAVA,
        damage: 80,
      );

      final DeathScoreReport? report = reporter.evaluateDeath(
        victimId: 'p1',
        killerId: 'p2',
        killingMod: Mod.LAVA,
        killingDamage: 80,
        killerDead: true,
      );
      expect(report, isNotNull);
      expect(report!.tags, containsAll(<String>[
        'Famous Last Words',
        'Spawn Speedrun',
        'Icarus',
        'From Beyond',
        'Floor Removed',
        'Double Ambush',
      ]));
      expect(report.score, greaterThanOrEqualTo(DeathScoreReporter.LEGENDARY_SCORE_THRESHOLD));
    });

    test('PlayerInfoProto tracks highestDeathScore across deaths and renders in match summary table', () async {
      final WormWorld world = await createTestWorld('a');
      world.startAsServer('Alice');
      world.frameDraw(0.2);

      final LocalPlayerSprite victim = world.playerSprite!;
      victim.takeDamage(120, victim, Mod.LAVA);
      final int firstScore = victim.info.highestDeathScore;
      expect(firstScore, greaterThan(0));

      // A lower death score must not overwrite the higher record.
      victim.info.recordDeathScore(firstScore - 10);
      expect(victim.info.highestDeathScore, equals(firstScore));

      // A higher death score updates the record and round-trips via protobuf.
      victim.info.recordDeathScore(firstScore + 250);
      expect(victim.info.highestDeathScore, equals(firstScore + 250));
      final PlayerInfoProto decoded =
          PlayerInfoProto.fromBuffer(victim.info.writeToBuffer());
      expect(decoded.highestDeathScore, equals(firstScore + 250));

      final FakeCanvas canvas = FakeCanvas();
      drawPlayerStats(
        canvas.context2D,
        world,
        800,
        600,
        world.spriteIndex,
        world.imageIndex(),
        false,
        false,
        showMatchSummary: true,
      );
    });
  });

  group('DeathClipRecorder', () {
    test('No-ops when WebCodecs backend is unsupported', () {
      final _FakeDeathClipBackend backend = _FakeDeathClipBackend(supported: false);
      final DeathClipRecorder recorder = DeathClipRecorder(backend);
      final HTMLCanvasElement canvas = FakeCanvas().context2D.canvas;

      recorder.maybeCaptureFrame(0.05, canvas, QualityTier.high);
      expect(backend.capturedFrames, equals(0));
      expect(recorder.onLocalDeathScore(500, 'Death score 500'), isFalse);
      expect(recorder.showOnMatchEnd(), isFalse);
    });

    test('Captures at 24 FPS, pauses at QualityTier.low, snapshots highest score, and resets', () {
      final _FakeDeathClipBackend backend = _FakeDeathClipBackend(supported: true);
      final DeathClipRecorder recorder = DeathClipRecorder(backend);
      final HTMLCanvasElement canvas = FakeCanvas().context2D.canvas;

      // Sub-interval frame does not trigger yet; second brings total >= 1/24s.
      recorder.maybeCaptureFrame(0.02, canvas, QualityTier.high);
      expect(backend.capturedFrames, equals(0));
      recorder.maybeCaptureFrame(0.025, canvas, QualityTier.high);
      expect(backend.capturedFrames, equals(1));

      // QualityTier.low skips capture.
      recorder.maybeCaptureFrame(0.10, canvas, QualityTier.low);
      expect(backend.capturedFrames, equals(1));

      // Snapshots highest death score after 1s post-death capture window.
      expect(recorder.onLocalDeathScore(250, 'Death score 250'), isTrue);
      expect(recorder.bestCapturedScore, equals(250));
      expect(recorder.hasPendingPostDeathCapture, isTrue);
      expect(recorder.buffer.hasBestClip(), isFalse);
      expect(recorder.onLocalDeathScore(180, 'Death score 180'), isFalse);
      expect(recorder.bestCapturedScore, equals(250));

      // Capturing for 0.5s still keeps post-death recording active.
      recorder.maybeCaptureFrame(0.5, canvas, QualityTier.high);
      expect(recorder.hasPendingPostDeathCapture, isTrue);
      expect(recorder.buffer.hasBestClip(), isFalse);

      // Crossing 1.0s post-death finalizes the snapshot.
      recorder.maybeCaptureFrame(0.6, canvas, QualityTier.high);
      expect(recorder.hasPendingPostDeathCapture, isFalse);
      expect(recorder.buffer.hasBestClip(), isTrue);

      // Higher score supersedes and can flush immediately on match end.
      expect(
        recorder.onLocalDeathScore(600, 'Death score 600: Mach 5 faceplant!'),
        isTrue,
      );
      expect(recorder.bestCapturedScore, equals(600));
      expect(recorder.hasPendingPostDeathCapture, isTrue);

      // Match end flushes pending snapshot and displays overlay once.
      expect(recorder.showOnMatchEnd(), isTrue);
      expect(recorder.hasPendingPostDeathCapture, isFalse);
      expect(recorder.showOnMatchEnd(), isFalse);
      expect(backend.overlayShownCount, equals(1));

      // Reset clears for next match.
      recorder.resetForNewMatch();
      expect(recorder.bestCapturedScore, equals(0));
      expect(recorder.overlayShownForMatch, isFalse);
      expect(backend.resetCount, equals(1));
    });

    test('parseScoreFromBanner extracts score cleanly', () {
      expect(DeathClipRecorder.parseScoreFromBanner('Death score 200'), equals(200));
      expect(
        DeathClipRecorder.parseScoreFromBanner(
            'Death score 800: Good job attaching your rope to that projectile!'),
        equals(800),
      );
      expect(DeathClipRecorder.parseScoreFromBanner('invalid'), isNull);
    });
  });
}

class _FakeDeathClipBackend implements DeathClipBackend {
  final bool supported;
  int capturedFrames = 0;
  EncodedChunkCallback? _onChunk;
  int overlayShownCount = 0;
  int resetCount = 0;

  _FakeDeathClipBackend({required this.supported});

  @override
  void init(EncodedChunkCallback onChunk) {
    _onChunk = onChunk;
  }

  @override
  bool isSupported() => supported;

  @override
  void captureFrame(HTMLCanvasElement canvas) {
    capturedFrames++;
    _onChunk?.call(
      Uint8List.fromList(<int>[1, 0x42, 0, 0x1e]),
      Uint8List.fromList(<int>[0, 0, 0, 2, 0x65, 1]),
      true,
      capturedFrames * 41667,
      41667,
    );
  }

  @override
  bool showReplayOverlay(Uint8List mp4Bytes, int score, String label) {
    overlayShownCount++;
    return true;
  }

  @override
  void hideReplayOverlay() {}

  @override
  void reset() {
    resetCount++;
  }
}
