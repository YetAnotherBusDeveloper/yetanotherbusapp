import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/core/account_sync_models.dart';
import 'package:taiwanbus_flutter/core/models.dart';

void main() {
  test(
    'a local stop clear keeps route-open evidence but drops old stop ids',
    () {
      final clearedAt = DateTime(2026, 11, 20, 9).millisecondsSinceEpoch;
      final profile = RouteUsageProfile(
        provider: BusProvider.tpe,
        routeKey: 500,
        pathId: 0,
        routeName: '500',
        totalOpens: 2,
        lastOpenedAtMs: clearedAt + 1,
        selectionTimestampsMs: [clearedAt - 1, clearedAt + 1],
        visits: [
          RouteVisit(atMs: clearedAt - 1, stopId: 7),
          RouteVisit(atMs: clearedAt + 1, stopId: 9),
        ],
      );

      final cleared = profile.clearStopUsageBefore(clearedAt);

      expect(cleared.visits.map((visit) => visit.atMs), [
        clearedAt - 1,
        clearedAt + 1,
      ]);
      expect(cleared.visits.map((visit) => visit.stopId), [null, 9]);
      expect(cleared.selectionTimestampsMs, [clearedAt + 1]);
      expect(cleared.totalOpens, profile.totalOpens);
    },
  );

  test('a local clear drops old destination choice selections', () {
    final clearedAt = DateTime(2026, 11, 20, 9).millisecondsSinceEpoch;
    final profile = DestinationChoiceProfile(
      provider: BusProvider.tpe,
      routeKey: 500,
      departurePathId: 0,
      boardingStopId: 7,
      destinationPathId: 0,
      destinationStopId: 12,
      selectionTimestampsMs: [clearedAt - 1, clearedAt + 1],
    );

    final cleared = profile.clearSelectionsBefore(clearedAt);

    expect(cleared.selectionTimestampsMs, [clearedAt + 1]);
    expect(cleared.destinationStopId, profile.destinationStopId);
  });

  test('search history round trips route stop and destination identity', () {
    const entry = SearchHistoryEntry(
      provider: BusProvider.nwt,
      routeKey: 307,
      routeName: '307',
      routeId: 'NWT307',
      departurePathId: 8,
      departurePathName: '往板橋',
      boardingStopId: 101,
      boardingStopName: '起點',
      destinationPathId: 8,
      destinationStopId: 109,
      destinationStopName: '終點',
      timestampMs: 1234,
    );

    final restored = SearchHistoryEntry.fromJson(entry.toJson());

    expect(restored.departurePathId, 8);
    expect(restored.pathId, 8);
    expect(restored.boardingStopId, 101);
    expect(restored.boardingStopName, '起點');
    expect(restored.destinationPathId, 8);
    expect(restored.destinationStopId, 109);
    expect(restored.destinationStopName, '終點');
  });

  test('search history accepts old path fields and missing v3 fields', () {
    final restored = SearchHistoryEntry.fromJson(const {
      'provider': 'tpe',
      'routeKey': 12,
      'routeName': '12',
      'pathId': 1,
      'pathName': '返程',
      'timestampMs': 99,
    });

    expect(restored.departurePathId, 1);
    expect(restored.departurePathName, '返程');
    expect(restored.boardingStopId, isNull);
    expect(restored.destinationStopId, isNull);
  });

  test(
    'destination choices retain only selections from the last seven days',
    () {
      final now = DateTime.now();
      final profile = DestinationChoiceProfile(
        provider: BusProvider.tpe,
        routeKey: 12,
        departurePathId: 1,
        boardingStopId: 100,
        destinationPathId: 1,
        destinationStopId: 200,
        selectionTimestampsMs: [
          now.subtract(const Duration(days: 8)).millisecondsSinceEpoch,
          now.subtract(const Duration(days: 2)).millisecondsSinceEpoch,
        ],
      ).recordSelection(now);

      expect(profile.selectionCount(now: now), 2);
    },
  );

  test('eta presentation keeps seconds when enabled', () {
    final stop = StopInfo(
      routeKey: 1,
      pathId: 0,
      stopId: 10,
      stopName: 'Main Station',
      sequence: 1,
      lon: 121.5,
      lat: 25.0,
      sec: 125,
    );

    final eta = buildEtaPresentation(stop, alwaysShowSeconds: true);

    expect(eta.text, '2分\n5秒');
  });

  test('eta presentation keeps floor minutes when seconds are hidden', () {
    final stop = StopInfo(
      routeKey: 1,
      pathId: 0,
      stopId: 10,
      stopName: 'Main Station',
      sequence: 1,
      lon: 121.5,
      lat: 25.0,
      sec: 61,
    );

    final eta = buildEtaPresentation(stop, alwaysShowSeconds: false);

    expect(eta.text, '1分');
  });

  test('effective stop eta subtracts elapsed time from realtime timestamp', () {
    final now = DateTime(2026, 6, 9, 8, 0);
    final stop = StopInfo(
      routeKey: 1,
      pathId: 0,
      stopId: 10,
      stopName: 'Main Station',
      sequence: 1,
      lon: 121.5,
      lat: 25.0,
      sec: 90,
      t: now.subtract(const Duration(seconds: 35)).toIso8601String(),
    );

    expect(effectiveStopEtaSeconds(stop, now: now), 55);
  });

  test('stale data keeps raw values but never signals an arrival', () {
    final now = DateTime(2026, 6, 9, 8, 0);
    final stop = StopInfo(
      routeKey: 1,
      pathId: 0,
      stopId: 10,
      stopName: 'Main Station',
      sequence: 1,
      lon: 121.5,
      lat: 25.0,
      sec: 90,
      t: now.subtract(const Duration(minutes: 20)).toIso8601String(),
    );

    expect(stop.sec, 90);
    expect(effectiveStopEtaSeconds(stop, now: now), isNull);
    expect(effectiveStopEtaSeconds(stop.copyWith(sec: 0), now: now), isNull);
    expect(
      buildEtaPresentation(stop, now: now, alwaysShowSeconds: true).text,
      '資料已過期',
    );
  });

  test('server-adjusted ETA uses its calculation time, not source age', () {
    final now = DateTime(2026, 10, 10, 8, 0, 35);
    final stop = StopInfo(
      routeKey: 1,
      pathId: 0,
      stopId: 1,
      stopName: 'Station',
      sequence: 1,
      lon: 121.5,
      lat: 25,
      sec: 85,
      t: now.subtract(const Duration(seconds: 35)).toIso8601String(),
      etaReferenceAt: now.toIso8601String(),
    );
    expect(effectiveStopEtaSeconds(stop, now: now), 85);
    expect(
      effectiveStopEtaSeconds(stop, now: now.add(const Duration(seconds: 10))),
      75,
    );
    expect(
      effectiveStopEtaSeconds(stop, now: now.add(const Duration(seconds: 55))),
      30,
    );
    expect(
      effectiveStopEtaSeconds(stop, now: now.add(const Duration(seconds: 56))),
      isNull,
    );
  });

  test('vehicle eta lookup normalizes plate ids', () {
    final stop = StopInfo(
      routeKey: 1,
      pathId: 0,
      stopId: 10,
      stopName: 'Main Station',
      sequence: 1,
      lon: 121.5,
      lat: 25.0,
      etas: const [
        StopEta(sec: 60, vehicleId: 'EAL-5959'),
        StopEta(sec: 180, vehicleId: 'abc 1234'),
      ],
    );

    expect(stopEtaForVehicle(stop, ' eal-5959 ')?.sec, 60);
    expect(stopEtaForVehicle(stop, 'ABC1234')?.sec, 180);
  });

  test('vehicle eta uses matching bus instead of stop summary', () {
    final now = DateTime(2026, 6, 9, 8, 0);
    final stop = StopInfo(
      routeKey: 1,
      pathId: 0,
      stopId: 10,
      stopName: 'Destination',
      sequence: 1,
      lon: 121.5,
      lat: 25.0,
      sec: 90,
      t: now.subtract(const Duration(seconds: 30)).toIso8601String(),
      etas: const [
        StopEta(sec: 45, msg: '即將進站', vehicleId: 'wrong-bus'),
        StopEta(sec: 300, vehicleId: 'EAL-5959'),
      ],
    );

    expect(effectiveStopEtaSecondsForVehicle(stop, 'EAL-5959', now: now), 270);
    expect(effectiveStopEtaMessageForVehicle(stop, 'EAL-5959'), isNull);
    expect(
      effectiveStopEtaMessageForVehicle(stop, 'wrong-bus', now: now),
      '即將進站',
    );
    expect(
      effectiveStopEtaMessageForVehicle(
        stop,
        'wrong-bus',
        now: now.add(const Duration(minutes: 2)),
      ),
      isNull,
    );
  });

  test('backfill source no longer forces offline severity', () {
    expect(
      busOfflineSeverity(
        source: 'backfill_buses',
        updatedAt: DateTime(2026, 6, 23, 10, 0, 0),
        now: DateTime(2026, 6, 23, 10, 0, 5),
      ),
      0,
    );
  });

  test('synthetic vehicle eta is detected from backfill metadata', () {
    final stop = StopInfo(
      routeKey: 1,
      pathId: 0,
      stopId: 10,
      stopName: 'Main Station',
      sequence: 1,
      lon: 121.5,
      lat: 25.0,
      etas: const [
        StopEta(
          sec: 0,
          vehicleId: 'BBB-0002',
          source: 'backfill_buses',
          estimated: true,
        ),
        StopEta(sec: 60, vehicleId: 'AAA-0001', source: 'tdx'),
      ],
    );

    expect(hasSyntheticVehicleEta(stop, 'BBB-0002'), isTrue);
    expect(hasSyntheticVehicleEta(stop, 'AAA-0001'), isFalse);
  });

  test('fresh native bus stays near zero offline severity', () {
    expect(
      busOfflineSeverity(
        source: 'tdx',
        updatedAt: DateTime(2026, 6, 23, 10, 0, 0),
        now: DateTime(2026, 6, 23, 10, 0, 5),
      ),
      0,
    );
  });

  test('native bus stays non-offline even when timestamp is old', () {
    expect(
      busOfflineSeverity(
        source: 'tdx',
        updatedAt: DateTime(2026, 6, 23, 10, 0, 0),
        now: DateTime(2026, 6, 23, 10, 2, 40),
      ),
      0,
    );
  });

  test('formatEtaBadgeText wraps text by length', () {
    expect(formatEtaBadgeText(''), '');
    expect(formatEtaBadgeText('12:34'), '12:34');
    expect(formatEtaBadgeText('今日停駛'), '今日\n停駛');
    expect(formatEtaBadgeText('末班車已過'), '末班\n車已過');
    expect(formatEtaBadgeText('今日班次已過'), '今日班\n次已過');
  });

  test('distance formatter switches to km over one kilometer', () {
    expect(formatDistance(320), '320m');
    expect(formatDistance(1530), '1.5km');
  });

  test('app settings persist mobile map provider', () {
    final settings = AppSettings.defaults().copyWith(
      mobileMapProvider: MobileMapProvider.osm,
    );

    final restored = AppSettings.fromJson(settings.toJson());

    expect(restored.mobileMapProvider, MobileMapProvider.osm);
  });

  test('app settings persist the app bar weather toggle', () {
    final settings = AppSettings.defaults().copyWith(
      showWeatherInAppBar: false,
    );

    final restored = AppSettings.fromJson(settings.toJson());

    expect(restored.showWeatherInAppBar, isFalse);
    // Settings saved before this feature existed must still load.
    expect(
      AppSettings.fromJson(const <String, dynamic>{}).showWeatherInAppBar,
      isTrue,
    );
  });

  test('android discord presence stays off until the user turns it on', () {
    // Android settings saved so far already hold the desktop toggle as true,
    // although Android never showed it.
    final saved = AppSettings.fromJson(const <String, dynamic>{
      'desktopDiscordPresenceEnabled': true,
    });
    expect(saved.androidDiscordPresenceEnabled, isFalse);
    expect(AppSettings.defaults().androidDiscordPresenceEnabled, isFalse);

    final enabled = AppSettings.defaults().copyWith(
      androidDiscordPresenceEnabled: true,
    );
    expect(
      AppSettings.fromJson(enabled.toJson()).androidDiscordPresenceEnabled,
      isTrue,
    );
  });

  test('app settings persist wear os sync preferences', () {
    final settings = AppSettings.defaults().copyWith(
      wearSyncEnabled: true,
      wearSelectedFavoriteIds: const ['tpe:307:0:1001', 'nwt:920:1:2202'],
    );

    final restored = AppSettings.fromJson(settings.toJson());

    expect(restored.wearSyncEnabled, isTrue);
    expect(restored.wearSelectedFavoriteIds, const [
      'tpe:307:0:1001',
      'nwt:920:1:2202',
    ]);
  });

  test('app settings persist read route alerts', () {
    final settings = AppSettings.defaults().copyWith(
      readRouteAlerts: const [
        ReadRouteAlert(routeId: 'TPE123', alertId: 'alert-a'),
        ReadRouteAlert(routeId: 'TPE123', alertId: 'alert-b'),
      ],
    );

    final restored = AppSettings.fromJson(settings.toJson());

    expect(restored.readRouteAlerts, const [
      ReadRouteAlert(routeId: 'TPE123', alertId: 'alert-a'),
      ReadRouteAlert(routeId: 'TPE123', alertId: 'alert-b'),
    ]);
  });

  test('favorite usage profile prunes entries older than seven days', () {
    final now = DateTime(2026, 4, 10, 18, 10);
    final profile = FavoriteUsageProfile(
      provider: BusProvider.nwt,
      routeKey: 12,
      pathId: 1,
      stopId: 1001,
      selectionTimestampsMs: <int>[
        now.subtract(const Duration(days: 8)).millisecondsSinceEpoch,
        now.subtract(const Duration(days: 2)).millisecondsSinceEpoch,
      ],
    );

    final updated = profile.recordSelection(now);

    expect(updated.totalSelectionsAt(now: now), 2);
    expect(updated.selectionCountAtHour(18, now: now), 2);
  });

  test('legacy favorite json migrates to a boarding item', () {
    final favorite = FavoriteItem.fromJson(const {
      'provider': 'tpe',
      'routeKey': 12,
      'pathId': 1,
      'stopId': 1001,
      'routeName': '12',
      'stopName': '臺北車站',
    });

    expect(favorite, isA<FavoriteStop>());
    expect(favorite.type, FavoriteItemType.boarding);
    expect(favorite.stableKey, 'tpe:12:1:1001');
    expect(favorite.toJson()['type'], 'boarding');
  });

  test('favorite identities are explicit and type aware', () {
    const route = FavoriteRoute(
      provider: BusProvider.tpe,
      routeKey: 12,
      routeId: 'TPE12',
      routeName: '12',
    );
    const station = FavoriteStation(
      provider: BusProvider.tpe,
      stationId: 'TPE-STATION-12',
      stationName: '臺北車站',
    );
    const boarding = FavoriteStop(
      provider: BusProvider.tpe,
      routeKey: 12,
      pathId: 1,
      stopId: 1001,
      rawStopId: 'TPE1001',
    );

    expect(route.stableKey, 'route:tpe:TPE12');
    expect(station.stableKey, 'station:tpe:TPE-STATION-12');
    expect(boarding.stableKey, 'tpe:12:1:1001');
    expect(route.sameAs(station), isFalse);
    expect(station.sameAs(boarding), isFalse);
    expect(boarding.toJson()['rawStopId'], 'TPE1001');
  });

  test(
    'typed favorite groups reject other item types while mixed accepts all',
    () {
      const route = FavoriteRoute(
        provider: BusProvider.tpe,
        routeKey: 12,
        routeId: 'TPE12',
        routeName: '12',
      );
      const station = FavoriteStation(
        provider: BusProvider.tpe,
        stationId: 'TPE-STATION-12',
        stationName: '臺北車站',
      );

      expect(FavoriteGroupKind.route.accepts(route), isTrue);
      expect(FavoriteGroupKind.route.accepts(station), isFalse);
      expect(FavoriteGroupKind.mixed.accepts(route), isTrue);
      expect(FavoriteGroupKind.mixed.accepts(station), isTrue);
      expect(FavoriteGroupKind.fromJson(null), FavoriteGroupKind.boarding);
    },
  );

  test('account sync local state preserves namespace metadata', () {
    final state = AccountSyncLocalState.empty()
        .copyWith(
          syncEnabled: true,
          routeHistorySyncEnabled: true,
          routeHistoryModifiedAtMs: 1716000000100,
          routeHistorySelectionHistoryClearedAtMs: 1716000000200,
          routeHistoryDevicePayload: const {
            'modifiedAtMs': 1716000000100,
            'history': <dynamic>[],
            'routeUsageProfiles': <dynamic>[],
          },
        )
        .copyWithNamespace(
          AccountSyncNamespace.preferences,
          const AccountSyncNamespaceLocalState(
            lastSuccessfulSyncAtMs: 1716000000000,
            lastSyncedLocalModifiedAtMs: 1716000000000,
            lastSyncedServerRevision: 4,
            lastSyncedServerEtag: '"etag"',
            lastSyncedServerUpdatedAt: '2026-05-21T10:00:00Z',
            preservedPayload: {
              'appearance': {'themeMode': 'dark'},
            },
          ),
        );

    final restored = AccountSyncLocalState.fromJson(state.toJson());

    expect(restored.syncEnabled, isTrue);
    expect(restored.routeHistorySyncEnabled, isTrue);
    expect(restored.routeHistoryModifiedAtMs, 1716000000100);
    expect(restored.routeHistorySelectionHistoryClearedAtMs, 1716000000200);
    expect(restored.routeHistoryDevicePayload?['history'], isEmpty);
    expect(restored.preferences.lastSyncedServerRevision, 4);
    expect(
      restored.preferences.preservedPayload?['appearance']['themeMode'],
      'dark',
    );
    expect(AccountSyncLocalState.empty().routeHistorySyncEnabled, isFalse);
    expect(
      AccountSyncLocalState.fromJson(const {
        'route_history_deletion_pending': true,
      }).routeHistoryDeletionPending,
      isTrue,
    );
  });

  test('account sync namespace status detects conflicts', () {
    final status = AccountSyncNamespaceStatus(
      namespace: AccountSyncNamespace.favorites,
      localState: const AccountSyncNamespaceLocalState(
        lastSyncedLocalModifiedAtMs: 100,
        lastSyncedServerRevision: 1,
      ),
      serverDocument: AccountSyncDocument(
        namespace: AccountSyncNamespace.favorites,
        hasData: true,
        schemaVersion: 1,
        revision: 2,
        etag: '"etag"',
        updatedAt: DateTime(2026, 5, 21, 9, 0),
        lastSyncedAt: DateTime(2026, 5, 21, 9, 1),
        lastClientModifiedAt: DateTime(2026, 5, 21, 8, 59),
        payloadSizeBytes: 64,
        payload: const {'groups': {}},
      ),
      localModifiedAt: DateTime.fromMillisecondsSinceEpoch(200),
    );

    expect(status.health, AccountSyncHealth.conflict);
    expect(status.localChanges, isTrue);
    expect(status.cloudChanges, isTrue);
  });
}
