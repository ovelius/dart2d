import 'dart:typed_data';

import 'package:dart2d/util/death_clip_uploader.dart';
import 'package:test/test.dart';

class _FakeDeathClipUploadBackend implements DeathClipUploadBackend {
  String? uid = 'uid_a';
  String? top5Json;
  final Map<String, Map<String, int>> confirmationsByEvent =
      <String, Map<String, int>>{};
  final List<({String eventId, int score, String? victimUid})> writeCalls =
      <({String eventId, int score, String? victimUid})>[];
  final List<({String eventId, int bytes})> uploadCalls =
      <({String eventId, int bytes})>[];
  int fetchConfirmationsCount = 0;
  bool writeSucceeds = true;
  bool uploadSucceeds = true;
  void Function(int callNumber)? onFetchConfirmations;

  @override
  String? currentUid() => uid;

  @override
  Future<String?> fetchTop5Json() async => top5Json;

  @override
  Future<bool> writeConfirmation({
    required String eventId,
    required int score,
    String? victimUid,
    String? victimName,
    String? label,
    int? createdAtMs,
  }) async {
    writeCalls.add((eventId: eventId, score: score, victimUid: victimUid));
    if (!writeSucceeds || uid == null) {
      return false;
    }
    confirmationsByEvent
        .putIfAbsent(eventId, () => <String, int>{})[uid!] = score;
    return true;
  }

  @override
  Future<Map<String, int>> fetchConfirmations(String eventId) async {
    fetchConfirmationsCount++;
    onFetchConfirmations?.call(fetchConfirmationsCount);
    return Map<String, int>.from(
        confirmationsByEvent[eventId] ?? const <String, int>{});
  }

  @override
  Future<bool> uploadStagingMp4({
    required String eventId,
    required Uint8List mp4Bytes,
  }) async {
    uploadCalls.add((eventId: eventId, bytes: mp4Bytes.length));
    return uploadSucceeds;
  }
}

void main() {
  group('DeathClipUploader', () {
    test('buildEventId sanitizes identifiers deterministically', () {
      final String id = DeathClipUploader.buildEventId(
        matchSeed: 'match:1/2',
        victimConnectionId: 'peer.a@b',
        deathCount: 3,
      );
      expect(id, equals('match_1_2_peer_a_b_d3'));
    });

    test('Top-5 gating allows <5 clips and requires strictly beating #5',
        () async {
      final _FakeDeathClipUploadBackend backend = _FakeDeathClipUploadBackend()
        ..top5Json = '''
        {
          "c1": {"score": 500, "victimName": "A"},
          "c2": {"score": 400, "victimName": "B"},
          "c3": {"score": 300, "victimName": "C"},
          "c4": {"score": 250, "victimName": "D"},
          "c5": {"score": 200, "victimName": "E"}
        }
        ''';
      final DeathClipUploader uploader = DeathClipUploader(backend);
      await uploader.refreshTop5();

      expect(uploader.topClips.length, equals(5));
      expect(uploader.minTop5Score, equals(200));
      expect(uploader.qualifiesForTop5(200), isFalse);
      expect(uploader.qualifiesForTop5(199), isFalse);
      expect(uploader.qualifiesForTop5(201), isTrue);

      await uploader.onDeathScoreObserved(
        matchSeed: 'g1',
        victimConnectionId: 'a',
        victimName: 'Alice',
        deathCount: 1,
        score: 200,
        label: 'Death score 200',
        isLocalVictim: true,
        nowMs: 1000,
      );
      expect(backend.writeCalls, isEmpty);
      expect(uploader.pendingEventId, isNull);
    });

    test('ignores local bots completely', () async {
      final _FakeDeathClipUploadBackend backend = _FakeDeathClipUploadBackend();
      final DeathClipUploader uploader = DeathClipUploader(backend);

      await uploader.onDeathScoreObserved(
        matchSeed: 'g1',
        victimConnectionId: 'bot:1',
        victimName: 'Bot',
        deathCount: 1,
        score: 900,
        label: 'Death score 900',
        isLocalVictim: false,
        nowMs: 1000,
      );

      expect(backend.writeCalls, isEmpty);
      expect(uploader.pendingEventId, isNull);
    });

    test('does not upload with only 1 confirmation or mismatched scores',
        () async {
      final _FakeDeathClipUploadBackend backend = _FakeDeathClipUploadBackend();
      final DeathClipUploader uploader = DeathClipUploader(backend);

      await uploader.onDeathScoreObserved(
        matchSeed: 'g1',
        victimConnectionId: 'a',
        victimName: 'Alice',
        deathCount: 1,
        score: 600,
        label: 'Death score 600',
        isLocalVictim: true,
        nowMs: 1000,
      );

      // Single confirmation (victim only) -> no upload.
      final bool firstAttempt = await uploader.onMatchEnded(
        hasLocalClip: true,
        localClipScore: 600,
        getLocalMp4: () => Uint8List.fromList(<int>[1, 2, 3, 4]),
        retryDelay: Duration.zero,
      );
      expect(firstAttempt, isFalse);
      expect(backend.uploadCalls, isEmpty);

      // Second UID with mismatched score -> still no upload.
      uploader.resetForNewMatch();
      backend.confirmationsByEvent['g1_a_d2'] = <String, int>{
        'uid_a': 600,
        'uid_b': 550,
      };
      await uploader.onDeathScoreObserved(
        matchSeed: 'g1',
        victimConnectionId: 'a',
        victimName: 'Alice',
        deathCount: 2,
        score: 600,
        label: 'Death score 600',
        isLocalVictim: true,
        nowMs: 2000,
      );
      final bool mismatchAttempt = await uploader.onMatchEnded(
        hasLocalClip: true,
        localClipScore: 600,
        getLocalMp4: () => Uint8List.fromList(<int>[1, 2, 3, 4]),
        retryDelay: Duration.zero,
      );
      expect(mismatchAttempt, isFalse);
      expect(backend.uploadCalls, isEmpty);
    });

    test('uploads MP4 once 2 distinct UIDs confirm matching score', () async {
      final _FakeDeathClipUploadBackend backend = _FakeDeathClipUploadBackend();
      final DeathClipUploader uploader = DeathClipUploader(backend);
      final String eventId = DeathClipUploader.buildEventId(
        matchSeed: 'g1',
        victimConnectionId: 'a',
        deathCount: 1,
      );

      // Peer confirms first with matching score.
      backend.confirmationsByEvent[eventId] = <String, int>{'uid_b': 750};

      await uploader.onDeathScoreObserved(
        matchSeed: 'g1',
        victimConnectionId: 'a',
        victimName: 'Alice',
        deathCount: 1,
        score: 750,
        label: 'Death score 750',
        isLocalVictim: true,
        nowMs: 1000,
      );

      final bool uploaded = await uploader.onMatchEnded(
        hasLocalClip: true,
        localClipScore: 750,
        getLocalMp4: () => Uint8List.fromList(<int>[0, 1, 2, 3, 4]),
        retryDelay: Duration.zero,
      );
      expect(uploaded, isTrue);
      expect(backend.uploadCalls.length, equals(1));
      expect(backend.uploadCalls.first.eventId, equals(eventId));
      expect(backend.uploadCalls.first.bytes, equals(5));

      // Calling onMatchEnded a second time is a no-op.
      final bool second = await uploader.onMatchEnded(
        hasLocalClip: true,
        localClipScore: 750,
        getLocalMp4: () => Uint8List.fromList(<int>[0, 1, 2, 3, 4]),
        retryDelay: Duration.zero,
      );
      expect(second, isFalse);
      expect(backend.uploadCalls.length, equals(1));
    });

    test('rejects clips exceeding MAX_CLIP_BYTES before uploading', () async {
      final _FakeDeathClipUploadBackend backend = _FakeDeathClipUploadBackend();
      final DeathClipUploader uploader = DeathClipUploader(backend);
      backend.confirmationsByEvent['g1_a_d1'] = <String, int>{'uid_b': 750};

      await uploader.onDeathScoreObserved(
        matchSeed: 'g1',
        victimConnectionId: 'a',
        victimName: 'Alice',
        deathCount: 1,
        score: 750,
        label: 'Death score 750',
        isLocalVictim: true,
        nowMs: 1000,
      );

      final bool uploaded = await uploader.onMatchEnded(
        hasLocalClip: true,
        localClipScore: 750,
        getLocalMp4: () => Uint8List(DeathClipUploader.MAX_CLIP_BYTES + 1),
        retryDelay: Duration.zero,
      );
      expect(uploaded, isFalse);
      expect(backend.uploadCalls, isEmpty);
    });

    test('onMatchEnded retries once when peer confirmation arrives late',
        () async {
      final _FakeDeathClipUploadBackend backend = _FakeDeathClipUploadBackend();
      final DeathClipUploader uploader = DeathClipUploader(backend);
      final String eventId = DeathClipUploader.buildEventId(
        matchSeed: 'g1',
        victimConnectionId: 'a',
        deathCount: 1,
      );

      await uploader.onDeathScoreObserved(
        matchSeed: 'g1',
        victimConnectionId: 'a',
        victimName: 'Alice',
        deathCount: 1,
        score: 820,
        label: 'Death score 820',
        isLocalVictim: true,
        nowMs: 1000,
      );

      backend.onFetchConfirmations = (int callNumber) {
        if (callNumber == 2) {
          backend.confirmationsByEvent[eventId]!['uid_b'] = 820;
        }
      };

      final bool uploaded = await uploader.onMatchEnded(
        hasLocalClip: true,
        localClipScore: 820,
        getLocalMp4: () => Uint8List.fromList(<int>[9, 8, 7]),
        retryDelay: const Duration(milliseconds: 1),
      );
      expect(uploaded, isTrue);
      expect(backend.fetchConfirmationsCount, equals(2));
      expect(backend.uploadCalls.length, equals(1));
    });
  });
}
