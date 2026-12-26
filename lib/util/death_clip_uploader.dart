import 'dart:convert';
import 'dart:typed_data';

import 'package:dart2d/util/bot.dart';
import 'package:dart2d/util/firebase_interop.dart';
import 'package:logging/logging.dart' show Logger;

/// Metadata for a verified Top-5 death clip stored at `/deathClips/top5`.
class TopDeathClipEntry {
  final String eventId;
  final int score;
  final String victimUid;
  final String victimName;
  final String label;
  final String downloadUrl;
  final int createdAtMs;

  const TopDeathClipEntry({
    required this.eventId,
    required this.score,
    this.victimUid = '',
    this.victimName = '',
    this.label = '',
    this.downloadUrl = '',
    this.createdAtMs = 0,
  });

  static List<TopDeathClipEntry> parseTop5Json(String? rawJson) {
    if (rawJson == null || rawJson.isEmpty) {
      return const <TopDeathClipEntry>[];
    }
    final Object? decoded = jsonDecode(rawJson);
    if (decoded is! Map) {
      return const <TopDeathClipEntry>[];
    }
    final List<TopDeathClipEntry> entries = <TopDeathClipEntry>[];
    decoded.forEach((Object? key, Object? value) {
      if (key is! String || value is! Map) {
        return;
      }
      final int score = (value['score'] as num?)?.toInt() ?? 0;
      if (score <= 0) {
        return;
      }
      entries.add(TopDeathClipEntry(
        eventId: key,
        score: score,
        victimUid: (value['victimUid'] as String?) ?? '',
        victimName: (value['victimName'] as String?) ?? '',
        label: (value['label'] as String?) ?? '',
        downloadUrl: (value['downloadUrl'] as String?) ?? '',
        createdAtMs: (value['createdAt'] as num?)?.toInt() ?? 0,
      ));
    });
    entries.sort((TopDeathClipEntry a, TopDeathClipEntry b) =>
        b.score.compareTo(a.score));
    if (entries.length > DeathClipUploader.MAX_TOP_CLIPS) {
      return entries.sublist(0, DeathClipUploader.MAX_TOP_CLIPS);
    }
    return entries;
  }
}

/// Backend interface for [DeathClipUploader], replaceable in unit tests.
abstract class DeathClipUploadBackend {
  String? currentUid();
  Future<String?> fetchTop5Json();
  Future<bool> writeConfirmation({
    required String eventId,
    required int score,
    String? victimUid,
    String? victimName,
    String? label,
    int? createdAtMs,
  });
  Future<Map<String, int>> fetchConfirmations(String eventId);
  Future<bool> uploadStagingMp4({
    required String eventId,
    required Uint8List mp4Bytes,
  });
}

class FirebaseDeathClipUploadBackend implements DeathClipUploadBackend {
  @override
  String? currentUid() => FirebaseInterop.currentUid();

  @override
  Future<String?> fetchTop5Json() => FirebaseInterop.fetchTop5DeathClips();

  @override
  Future<bool> writeConfirmation({
    required String eventId,
    required int score,
    String? victimUid,
    String? victimName,
    String? label,
    int? createdAtMs,
  }) =>
      FirebaseInterop.writeDeathClipConfirmation(
        eventId: eventId,
        score: score,
        victimUid: victimUid,
        victimName: victimName,
        label: label,
        createdAtMs: createdAtMs,
      );

  @override
  Future<Map<String, int>> fetchConfirmations(String eventId) =>
      FirebaseInterop.fetchDeathClipConfirmations(eventId);

  @override
  Future<bool> uploadStagingMp4({
    required String eventId,
    required Uint8List mp4Bytes,
  }) =>
      FirebaseInterop.uploadDeathClipStaging(
        eventId: eventId,
        mp4Bytes: mp4Bytes,
      );
}

/// Coordinates 2-client score confirmation and staging MP4 uploads for the
/// global Top-5 death clip leaderboard.
class DeathClipUploader {
  static const int MAX_TOP_CLIPS = 5;
  static const int MIN_CONFIRMATIONS = 2;
  static const int MAX_CLIP_BYTES = 5 * 1024 * 1024;
  static const Duration MATCH_END_RETRY_DELAY = Duration(seconds: 2);

  static final Logger _log = Logger('DeathClipUploader');

  final DeathClipUploadBackend _backend;

  List<TopDeathClipEntry> _topClips = const <TopDeathClipEntry>[];
  bool _top5Loaded = false;
  bool _top5FetchInFlight = false;

  final Set<String> _confirmedEventIds = <String>{};
  final Set<String> _uploadedEventIds = <String>{};

  String? _pendingEventId;
  int _pendingScore = 0;
  String _pendingLabel = '';
  String _pendingVictimName = '';
  int _pendingCreatedAtMs = 0;
  bool _uploadInFlight = false;
  bool _matchEndHandled = false;

  DeathClipUploader([DeathClipUploadBackend? backend])
      : _backend = backend ?? FirebaseDeathClipUploadBackend();

  List<TopDeathClipEntry> get topClips => List.unmodifiable(_topClips);
  bool get top5Loaded => _top5Loaded;
  String? get pendingEventId => _pendingEventId;
  int get pendingScore => _pendingScore;

  /// Lowest score currently in the Top-5 gallery, or `0` if fewer than 5 exist.
  int get minTop5Score {
    if (_topClips.length < MAX_TOP_CLIPS) {
      return 0;
    }
    return _topClips.last.score;
  }

  /// Returns `true` if [score] is high enough to enter the Top-5 gallery.
  bool qualifiesForTop5(int score) {
    if (score <= 0) {
      return false;
    }
    if (!_top5Loaded || _topClips.length < MAX_TOP_CLIPS) {
      return true;
    }
    return score > minTop5Score;
  }

  /// Sanitizes match/player identifiers into a deterministic Firebase RTDB key.
  static String buildEventId({
    required String matchSeed,
    required String victimConnectionId,
    required int deathCount,
  }) {
    final String safeSeed =
        matchSeed.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final String safeVictim =
        victimConnectionId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return '${safeSeed}_${safeVictim}_d$deathCount';
  }

  /// Returns `true` when at least [MIN_CONFIRMATIONS] distinct UIDs attested
  /// the exact [expectedScore].
  static bool hasEnoughConfirmations(
    Map<String, int> confirmations,
    int expectedScore,
  ) {
    if (expectedScore <= 0) {
      return false;
    }
    int matchingUids = 0;
    confirmations.forEach((String uid, int score) {
      if (uid.isNotEmpty && score == expectedScore) {
        matchingUids++;
      }
    });
    return matchingUids >= MIN_CONFIRMATIONS;
  }

  /// Fetches `/deathClips/top5` once per match (or when forced).
  Future<void> refreshTop5({bool force = false}) async {
    if (_top5FetchInFlight || (_top5Loaded && !force)) {
      return;
    }
    _top5FetchInFlight = true;
    final String? raw = await _backend.fetchTop5Json();
    _top5FetchInFlight = false;
    if (raw != null) {
      _topClips = TopDeathClipEntry.parseTop5Json(raw);
    }
    _top5Loaded = true;
  }

  /// Records a death score observed by this client (victim or peer).
  ///
  /// - Bots are always ignored (they have no Firebase UID).
  /// - If this client is the victim, saves the nomination so its MP4 can be
  ///   uploaded once 2 distinct UIDs confirm [score].
  /// - Always dispatches this user's own confirmation to RTDB if [score]
  ///   qualifies for Top 5.
  Future<void> onDeathScoreObserved({
    required String matchSeed,
    required String victimConnectionId,
    required String victimName,
    required int deathCount,
    required int score,
    required String label,
    required bool isLocalVictim,
    required int nowMs,
  }) async {
    if (score <= 0 ||
        victimConnectionId.isEmpty ||
        Bot.isLocalBotConnectionId(victimConnectionId)) {
      return;
    }
    if (!qualifiesForTop5(score)) {
      return;
    }
    final String eventId = buildEventId(
      matchSeed: matchSeed,
      victimConnectionId: victimConnectionId,
      deathCount: deathCount,
    );
    if (isLocalVictim && score > _pendingScore) {
      _pendingEventId = eventId;
      _pendingScore = score;
      _pendingLabel = label;
      _pendingVictimName = victimName;
      _pendingCreatedAtMs = nowMs;
    }
    if (!_confirmedEventIds.add(eventId)) {
      return;
    }
    final String? myUid = _backend.currentUid();
    if (myUid == null || myUid.isEmpty) {
      _confirmedEventIds.remove(eventId);
      return;
    }
    final bool ok = await _backend.writeConfirmation(
      eventId: eventId,
      score: score,
      victimUid: isLocalVictim ? myUid : null,
      victimName: isLocalVictim ? victimName : null,
      label: isLocalVictim ? label : null,
      createdAtMs: isLocalVictim ? nowMs : null,
    );
    if (!ok) {
      _confirmedEventIds.remove(eventId);
    }
  }

  /// Called once when the match ends. Checks if the local player's best
  /// qualifying death has received ≥2 matching confirmations and uploads its
  /// MP4 to `staging/` (with one short delayed retry in case the final kill
  /// is still propagating).
  Future<bool> onMatchEnded({
    required bool hasLocalClip,
    required int localClipScore,
    required Uint8List? Function() getLocalMp4,
    Duration retryDelay = MATCH_END_RETRY_DELAY,
  }) async {
    if (_matchEndHandled) {
      return false;
    }
    _matchEndHandled = true;
    final String? eventId = _pendingEventId;
    if (eventId == null ||
        _uploadedEventIds.contains(eventId) ||
        !hasLocalClip ||
        localClipScore < _pendingScore) {
      return false;
    }
    final bool uploaded =
        await _tryUploadConfirmedClip(eventId, _pendingScore, getLocalMp4);
    if (uploaded ||
        _pendingEventId != eventId ||
        _uploadedEventIds.contains(eventId) ||
        retryDelay <= Duration.zero) {
      return uploaded;
    }
    await Future<void>.delayed(retryDelay);
    if (_pendingEventId != eventId || _uploadedEventIds.contains(eventId)) {
      return false;
    }
    return _tryUploadConfirmedClip(eventId, _pendingScore, getLocalMp4);
  }

  Future<bool> _tryUploadConfirmedClip(
    String eventId,
    int score,
    Uint8List? Function() getLocalMp4,
  ) async {
    if (_uploadInFlight || _uploadedEventIds.contains(eventId)) {
      return false;
    }
    if (!qualifiesForTop5(score)) {
      _pendingEventId = null;
      return false;
    }
    _uploadInFlight = true;
    final String? myUid = _backend.currentUid();
    if (myUid != null && !_confirmedEventIds.contains(eventId)) {
      final bool confirmed = await _backend.writeConfirmation(
        eventId: eventId,
        score: score,
        victimUid: myUid,
        victimName: _pendingVictimName,
        label: _pendingLabel,
        createdAtMs: _pendingCreatedAtMs,
      );
      if (confirmed) {
        _confirmedEventIds.add(eventId);
      }
    }
    final Map<String, int> confirmations =
        await _backend.fetchConfirmations(eventId);
    if (!hasEnoughConfirmations(confirmations, score)) {
      _uploadInFlight = false;
      return false;
    }
    final Uint8List? mp4Bytes = getLocalMp4();
    if (mp4Bytes == null || mp4Bytes.isEmpty) {
      _uploadInFlight = false;
      return false;
    }
    if (mp4Bytes.length > MAX_CLIP_BYTES) {
      _log.warning(
          'Skipping death clip upload for $eventId: ${mp4Bytes.length} bytes exceeds cap $MAX_CLIP_BYTES.');
      _uploadedEventIds.add(eventId);
      _pendingEventId = null;
      _uploadInFlight = false;
      return false;
    }
    final bool uploaded = await _backend.uploadStagingMp4(
      eventId: eventId,
      mp4Bytes: mp4Bytes,
    );
    _uploadInFlight = false;
    if (uploaded) {
      _uploadedEventIds.add(eventId);
      _pendingEventId = null;
      _log.info('Uploaded confirmed death clip staging/$eventId.mp4 (score=$score).');
    }
    return uploaded;
  }

  void resetForNewMatch() {
    _confirmedEventIds.clear();
    _uploadedEventIds.clear();
    _pendingEventId = null;
    _pendingScore = 0;
    _pendingLabel = '';
    _pendingVictimName = '';
    _pendingCreatedAtMs = 0;
    _uploadInFlight = false;
    _matchEndHandled = false;
  }
}
