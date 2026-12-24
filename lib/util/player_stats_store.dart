import 'dart:convert';
import 'package:dart2d/bindings/annotations.dart';
import 'package:dart2d/net/state_updates.pb.dart';
import 'package:dart2d/sprites/mods.dart';
import 'package:dart2d/util/firebase_interop.dart';
import 'package:logging/logging.dart' show Logger;
import 'package:web/web.dart';
import 'dart:js_interop';

/// Aggregated lifetime stats for the current player, persisted per anonymous
/// Firebase UID at `/users/<uid>/stats` with a `localStorage` fallback.
class LifetimePlayerStats {
  final int gamesPlayed;
  final int wins;
  final int kills;
  final int deaths;
  final int totalDamageDealt;
  final int highestDeathScore;
  final Map<String, int> killsByMod;
  final Map<String, int> powerupsByType;
  final int lastPlayedAt;

  const LifetimePlayerStats({
    this.gamesPlayed = 0,
    this.wins = 0,
    this.kills = 0,
    this.deaths = 0,
    this.totalDamageDealt = 0,
    this.highestDeathScore = 0,
    this.killsByMod = const <String, int>{},
    this.powerupsByType = const <String, int>{},
    this.lastPlayedAt = 0,
  });

  factory LifetimePlayerStats.fromJson(Map<String, dynamic> json) {
    Map<String, int> readIntMap(dynamic raw) {
      if (raw is! Map) {
        return const <String, int>{};
      }
      final Map<String, int> out = <String, int>{};
      raw.forEach((dynamic k, dynamic v) {
        if (k is String && v is num) {
          out[k] = v.toInt();
        }
      });
      return out;
    }

    return LifetimePlayerStats(
      gamesPlayed: (json['gamesPlayed'] as num?)?.toInt() ?? 0,
      wins: (json['wins'] as num?)?.toInt() ?? 0,
      kills: (json['kills'] as num?)?.toInt() ?? 0,
      deaths: (json['deaths'] as num?)?.toInt() ?? 0,
      totalDamageDealt: (json['totalDamageDealt'] as num?)?.toInt() ?? 0,
      highestDeathScore: (json['highestDeathScore'] as num?)?.toInt() ?? 0,
      killsByMod: readIntMap(json['killsByMod']),
      powerupsByType: readIntMap(json['powerupsByType']),
      lastPlayedAt: (json['lastPlayedAt'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'gamesPlayed': gamesPlayed,
        'wins': wins,
        'kills': kills,
        'deaths': deaths,
        'totalDamageDealt': totalDamageDealt,
        'highestDeathScore': highestDeathScore,
        'killsByMod': killsByMod,
        'powerupsByType': powerupsByType,
        'lastPlayedAt': lastPlayedAt,
      };

  /// Merges the results of one finished match into this lifetime total.
  LifetimePlayerStats mergeMatch(
    PlayerInfoProto matchInfo, {
    required bool won,
    int? nowEpochMillis,
  }) {
    final Map<String, int> nextKillsByMod = Map<String, int>.from(killsByMod);
    for (final StatCountProto entry in matchInfo.killsByMod) {
      if (entry.count <= 0) {
        continue;
      }
      final String modKey = entry.key >= 0 && entry.key < Mod.values.length
          ? Mod.values[entry.key].name
          : '${entry.key}';
      nextKillsByMod[modKey] = (nextKillsByMod[modKey] ?? 0) + entry.count;
    }
    final Map<String, int> nextPowerups = Map<String, int>.from(powerupsByType);
    for (final StatCountProto entry in matchInfo.powerupsPickedUp) {
      if (entry.count <= 0) {
        continue;
      }
      final String key = '${entry.key}';
      nextPowerups[key] = (nextPowerups[key] ?? 0) + entry.count;
    }
    final int matchDeathScore =
        matchInfo.hasHighestDeathScore() ? matchInfo.highestDeathScore : 0;
    return LifetimePlayerStats(
      gamesPlayed: gamesPlayed + 1,
      wins: wins + (won ? 1 : 0),
      kills: kills + (matchInfo.score > 0 ? matchInfo.score : 0),
      deaths: deaths + (matchInfo.deaths > 0 ? matchInfo.deaths : 0),
      totalDamageDealt: totalDamageDealt +
          (matchInfo.totalDamageDealt > 0 ? matchInfo.totalDamageDealt : 0),
      highestDeathScore:
          matchDeathScore > highestDeathScore ? matchDeathScore : highestDeathScore,
      killsByMod: nextKillsByMod,
      powerupsByType: nextPowerups,
      lastPlayedAt: nowEpochMillis ?? DateTime.now().millisecondsSinceEpoch,
    );
  }

  int get totalPowerups =>
      powerupsByType.values.fold(0, (int sum, int c) => sum + c);

  String? get favoriteWeaponName {
    String? bestKey;
    int bestCount = 0;
    killsByMod.forEach((String k, int c) {
      if (c > bestCount) {
        bestCount = c;
        bestKey = k;
      }
    });
    if (bestKey == null) {
      return null;
    }
    for (final Mod m in Mod.values) {
      if (m.name == bestKey) {
        return m.displayName;
      }
    }
    return bestKey;
  }

  double get kdRatio => deaths <= 0 ? kills.toDouble() : kills / deaths;

  int get winPercent =>
      gamesPlayed <= 0 ? 0 : ((wins * 100) / gamesPlayed).round();

  /// Compact one-line summary shown on the standalone fighter-select pill.
  String get summaryBadgeText => gamesPlayed <= 0
      ? '📊 Stats'
      : '🏆 ${wins}W · ${kills}K · ${kdRatio.toStringAsFixed(2)} K/D  📊';
}

/// Persists and displays [LifetimePlayerStats] for the signed-in Firebase
/// anonymous user, with `localStorage` fallback when offline or unauthenticated.
class PlayerStatsStore {
  static const String LOCAL_STORAGE_KEY = 'lifetimeStats';
  static final Logger _log = Logger('PlayerStatsStore');

  final LocalStorage _localStorage;
  LifetimePlayerStats _cached = const LifetimePlayerStats();
  bool _loadedFromLocal = false;
  bool _modalBound = false;
  HTMLDivElement? _modalOverlay;
  HTMLDivElement? _modalBody;

  PlayerStatsStore(this._localStorage);

  LifetimePlayerStats get stats {
    _ensureLocalLoaded();
    return _cached;
  }

  void _ensureLocalLoaded() {
    if (_loadedFromLocal) {
      return;
    }
    _loadedFromLocal = true;
    final String? raw = _localStorage[LOCAL_STORAGE_KEY];
    if (raw == null || raw.isEmpty) {
      return;
    }
    final dynamic decoded = jsonDecode(raw);
    if (decoded is Map<String, dynamic>) {
      _cached = LifetimePlayerStats.fromJson(decoded);
    }
  }

  void _persistLocal(LifetimePlayerStats next) {
    _cached = next;
    _loadedFromLocal = true;
    _localStorage[LOCAL_STORAGE_KEY] = jsonEncode(next.toJson());
  }

  /// Refreshes stats from Firebase RTDB (if available), calling [onUpdated]
  /// when remote data supersedes the local cache.
  void refreshFromRemote({void Function(LifetimePlayerStats)? onUpdated}) {
    _ensureLocalLoaded();
    FirebaseInterop.loadUserStats().then((String? jsonStr) {
      if (jsonStr == null || jsonStr.isEmpty) {
        return;
      }
      final dynamic decoded = jsonDecode(jsonStr);
      if (decoded is Map<String, dynamic>) {
        final LifetimePlayerStats remote =
            LifetimePlayerStats.fromJson(decoded);
        if (remote.gamesPlayed >= _cached.gamesPlayed &&
            remote.lastPlayedAt >= _cached.lastPlayedAt) {
          _persistLocal(remote);
          onUpdated?.call(remote);
        }
      }
    });
  }

  /// Merges the completed match into lifetime stats and saves locally + remotely.
  void recordMatch(PlayerInfoProto selfInfo, {required bool won}) {
    _ensureLocalLoaded();
    final LifetimePlayerStats next = _cached.mergeMatch(selfInfo, won: won);
    _persistLocal(next);
    FirebaseInterop.saveUserStats(jsonEncode(next.toJson()));
    _log.info(
        'Saved lifetime stats (games=${next.gamesPlayed}, wins=${next.wins}, kills=${next.kills}).');
  }

  void _ensureModalBound() {
    if (_modalBound) {
      return;
    }
    _modalBound = true;
    final Element? overlay = document.querySelector('#player-stats-modal');
    final Element? body = document.querySelector('#player-stats-body');
    final Element? closeBtn = document.querySelector('#player-stats-close');
    if (overlay is! HTMLDivElement ||
        body is! HTMLDivElement ||
        closeBtn is! HTMLButtonElement) {
      return;
    }
    _modalOverlay = overlay;
    _modalBody = body;
    closeBtn.onClick.listen((_) => closeModal());
    overlay.onClick.listen((MouseEvent ev) {
      if (ev.target == overlay) {
        closeModal();
      }
    });
    window.addEventListener(
      'keydown',
      ((KeyboardEvent ev) {
        if (ev.key == 'Escape' && _modalOverlay?.style.display == 'flex') {
          closeModal();
        }
      }).toJS,
    );
  }

  void _renderModalBody(LifetimePlayerStats s) {
    final HTMLDivElement? body = _modalBody;
    if (body == null) {
      return;
    }
    final String favWeapon = s.favoriteWeaponName ?? '—';
    final List<(String, String)> rows = <(String, String)>[
      ('Games Played', '${s.gamesPlayed}'),
      ('Wins', '${s.wins} (${s.winPercent}%)'),
      ('Kills / Deaths', '${s.kills} / ${s.deaths} (K/D ${s.kdRatio.toStringAsFixed(2)})'),
      ('Total Damage', '${s.totalDamageDealt}'),
      ('Best Death Score', s.highestDeathScore > 0 ? '${s.highestDeathScore}' : '—'),
      ('Favorite Weapon', favWeapon),
      ('Powerups Picked Up', '${s.totalPowerups}'),
    ];
    while (body.firstChild != null) {
      body.removeChild(body.firstChild!);
    }
    for (final (String label, String value) in rows) {
      final HTMLDivElement row = HTMLDivElement()
        ..className = 'player-stats-row';
      final HTMLSpanElement l = HTMLSpanElement()
        ..className = 'player-stats-label'
        ..textContent = label;
      final HTMLSpanElement v = HTMLSpanElement()
        ..className = 'player-stats-value'
        ..textContent = value;
      row.appendChild(l);
      row.appendChild(v);
      body.appendChild(row);
    }
  }

  void showModal() {
    _ensureModalBound();
    _ensureLocalLoaded();
    _renderModalBody(_cached);
    _modalOverlay?.style.display = 'flex';
    refreshFromRemote(onUpdated: _renderModalBody);
  }

  void closeModal() {
    _modalOverlay?.style.display = 'none';
  }
}
