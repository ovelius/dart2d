import 'package:dart2d/net/state_updates.pb.dart';
import 'package:dart2d/sprites/mods.dart';
import 'package:dart2d/util/player_stats_store.dart';
import 'package:test/test.dart';
import 'lib/test_env.dart';

void main() {
  group('LifetimePlayerStats', () {
    test('defaults and summaryBadgeText before any games', () {
      const LifetimePlayerStats empty = LifetimePlayerStats();
      expect(empty.gamesPlayed, equals(0));
      expect(empty.winPercent, equals(0));
      expect(empty.kdRatio, equals(0.0));
      expect(empty.favoriteWeaponName, isNull);
      expect(empty.summaryBadgeText, equals('📊 Stats'));
    });

    test('mergeMatch accumulates stats across matches and maps Mod indices', () {
      final PlayerInfoProto match1 = PlayerInfoProto()
        ..score = 5
        ..deaths = 2
        ..totalDamageDealt = 450
        ..highestDeathScore = 240
        ..killsByMod.add(StatCountProto()
          ..key = Mod.FROG_LASH.index
          ..count = 3)
        ..powerupsPickedUp.add(StatCountProto()
          ..key = 1
          ..count = 2);

      final PlayerInfoProto match2 = PlayerInfoProto()
        ..score = 3
        ..deaths = 2
        ..totalDamageDealt = 300
        ..highestDeathScore = 180
        ..killsByMod.add(StatCountProto()
          ..key = Mod.ZOOKA.index
          ..count = 2)
        ..killsByMod.add(StatCountProto()
          ..key = Mod.FROG_LASH.index
          ..count = 1)
        ..powerupsPickedUp.add(StatCountProto()
          ..key = 1
          ..count = 1);

      LifetimePlayerStats stats = const LifetimePlayerStats();
      stats = stats.mergeMatch(match1, won: true, nowEpochMillis: 1000);
      stats = stats.mergeMatch(match2, won: false, nowEpochMillis: 2000);

      expect(stats.gamesPlayed, equals(2));
      expect(stats.wins, equals(1));
      expect(stats.winPercent, equals(50));
      expect(stats.kills, equals(8));
      expect(stats.deaths, equals(4));
      expect(stats.kdRatio, equals(2.0));
      expect(stats.totalDamageDealt, equals(750));
      expect(stats.highestDeathScore, equals(240));
      expect(stats.totalPowerups, equals(3));
      expect(stats.favoriteWeaponName, equals(Mod.FROG_LASH.displayName));
      expect(stats.summaryBadgeText, equals('🏆 1W · 8K · 2.00 K/D  📊'));
      expect(stats.lastPlayedAt, equals(2000));

      final LifetimePlayerStats roundTrip =
          LifetimePlayerStats.fromJson(stats.toJson());
      expect(roundTrip.toJson(), equals(stats.toJson()));
    });
  });

  group('PlayerStatsStore', () {
    test('persists merged matches in LocalStorage across instances', () {
      final TestLocalStorage storage = TestLocalStorage();
      final PlayerStatsStore store1 = PlayerStatsStore(storage);

      store1.recordMatch(
        PlayerInfoProto()
          ..score = 4
          ..deaths = 1
          ..totalDamageDealt = 510,
        won: true,
      );
      expect(store1.stats.gamesPlayed, equals(1));
      expect(store1.stats.wins, equals(1));

      // Fresh store instance reads the persisted stats back from LocalStorage.
      final PlayerStatsStore store2 = PlayerStatsStore(storage);
      expect(store2.stats.gamesPlayed, equals(1));
      expect(store2.stats.kills, equals(4));
      expect(store2.stats.deaths, equals(1));
      expect(store2.stats.totalDamageDealt, equals(510));
    });
  });
}
