import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:taiwanbus_flutter/app/bus_app.dart';
import 'package:taiwanbus_flutter/core/account_sync_service.dart';
import 'package:taiwanbus_flutter/core/app_analytics.dart';
import 'package:taiwanbus_flutter/core/app_build_info.dart';
import 'package:taiwanbus_flutter/core/app_controller.dart';
import 'package:taiwanbus_flutter/core/app_update_installer.dart';
import 'package:taiwanbus_flutter/core/app_update_service.dart';
import 'package:taiwanbus_flutter/core/auth_service.dart';
import 'package:taiwanbus_flutter/core/bus_repository.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/core/storage_service.dart';
import 'package:taiwanbus_flutter/core/transit_repository.dart';
import 'package:taiwanbus_flutter/screens/nearby_screen.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';

const _latitude = 25.0330;
const _longitude = 121.5654;

/// Two stops that share a name and a route, one per direction — the exact
/// shape issue #47 reports.
List<Map<String, Object?>> _nearbyPayload({
  required String outboundPathName,
  required String inboundPathName,
}) {
  return [
    {
      'routeid': 'TPE0001',
      'pathid': 0,
      'stopid': 'STOP-A',
      'stop_name': '市政府',
      'seq': 2,
      'lat': _latitude + 0.0001,
      'lon': _longitude,
      'distance': 20.0,
      'route_name': '307',
      'path_name': outboundPathName,
      'city_code': 'TPE',
    },
    {
      'routeid': 'TPE0001',
      'pathid': 1,
      'stopid': 'STOP-B',
      'stop_name': '市政府',
      'seq': 18,
      'lat': _latitude - 0.0001,
      'lon': _longitude,
      'distance': 30.0,
      'route_name': '307',
      'path_name': inboundPathName,
      'city_code': 'TPE',
    },
  ];
}

Map<String, Object?> _nearbyRow({
  required String routeId,
  required String routeName,
  required String stopId,
  required String stopName,
  required double distance,
}) {
  return {
    'routeid': routeId,
    'pathid': 0,
    'stopid': stopId,
    'stop_name': stopName,
    'seq': 1,
    'lat': _latitude + distance / 111320,
    'lon': _longitude,
    'distance': distance,
    'route_name': routeName,
    'path_name': '往終點站',
    'city_code': 'TPE',
  };
}

Map<String, Object?> _stationPayload({
  required String stationId,
  required String stopName,
  required String representativeStopId,
  required String routePrefix,
  required int routeCount,
}) {
  return {
    'city': 'TPE',
    'station_id': stationId,
    'station_name': stopName,
    'station_name_en': stopName,
    'lat': _latitude,
    'lon': _longitude,
    'sides': [
      {
        'side_id': '$stationId-SIDE',
        'label': 'A',
        'direction': '往終點站',
        'stop_uid': '$stationId-SIDE',
        'stopid': representativeStopId,
        'lat': _latitude + 0.0001,
        'lon': _longitude,
        'routes': [
          for (var index = 0; index < routeCount; index++)
            {
              'routeid': 'TPE$routePrefix${index.toString().padLeft(3, '0')}',
              'route_name': '$routePrefix${index + 1}',
              'route_name_en': '$routePrefix${index + 1}',
              'pathid': 0,
              'path_name': '往終點站',
              'path_name_en': 'Terminus',
              'seq': index + 1,
              'stopid': '$representativeStopId-ROUTE-$index',
              'eta': (index + 1) * 60,
              'message': '',
              'updated_at': 1000,
              'buses': <Object?>[],
              'etas': <Object?>[],
            },
        ],
      },
    ],
  };
}

/// Enough of the platform interface for [NearbyScreen] to reach the repository.
class _FakeGeolocator extends GeolocatorPlatform {
  @override
  Future<bool> isLocationServiceEnabled() async => true;

  @override
  Future<LocationPermission> checkPermission() async =>
      LocationPermission.whileInUse;

  @override
  Future<LocationPermission> requestPermission() async =>
      LocationPermission.whileInUse;

  @override
  Future<Position> getCurrentPosition({
    LocationSettings? locationSettings,
  }) async {
    return Position(
      latitude: _latitude,
      longitude: _longitude,
      timestamp: DateTime.utc(2024),
      accuracy: 1,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
    );
  }
}

Future<AppController> _buildController(http.Client client) async {
  const buildInfo = AppBuildInfo(
    version: '1.0.0',
    buildNumber: '1',
    gitSha: 'test',
    defaultUpdateChannel: AppUpdateChannel.release,
  );
  return AppController(
    repository: BusRepository(client: client),
    storage: StorageService(),
    analytics: await AppAnalytics.initialize(),
    buildInfo: buildInfo,
    appUpdateService: AppUpdateService(buildInfo: buildInfo, client: client),
    appUpdateInstaller: createAppUpdateInstaller(),
    authService: AuthService(),
    accountSyncService: AccountSyncService(client: client),
  );
}

Future<void> _pumpNearbyScreen(
  WidgetTester tester, {
  required String outboundPathName,
  required String inboundPathName,
  List<Map<String, Object?>>? nearbyPayload,
  Map<String, Map<String, Object?>> stationPayloads = const {},
  Map<String, int> stationStatuses = const {},
  List<Uri>? requestedUris,
}) async {
  final client = MockClient((request) async {
    requestedUris?.add(request.url);
    if (request.url.path.endsWith('/stops/nearby')) {
      return http.Response(
        jsonEncode(
          nearbyPayload ??
              _nearbyPayload(
                outboundPathName: outboundPathName,
                inboundPathName: inboundPathName,
              ),
        ),
        200,
        headers: {'content-type': 'application/json'},
      );
    }
    if (request.url.path.endsWith('/stations/resolve')) {
      final stopId = request.url.queryParameters['stopid'] ?? '';
      final status = stationStatuses[stopId];
      if (status != null) {
        return http.Response('{}', status);
      }
      final payload = stationPayloads[stopId];
      if (payload != null) {
        return http.Response(
          jsonEncode(payload),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 404);
    }
    // Realtime is irrelevant here; 404 keeps the ETA badges empty.
    return http.Response('{}', 404);
  });

  final controller = await _buildController(client);
  addTearDown(controller.dispose);

  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('zh', 'TW'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: AppControllerScope(
        controller: controller,
        child: const NearbyScreen(),
      ),
    ),
  );

  // pumpAndSettle is useless here: the loading spinner animates forever while
  // the repository does real filesystem work (probing for the city database
  // before falling back to the API), and pumpAndSettle only advances the fake
  // clock — it burns through its timeout in real milliseconds. runAsync gives
  // that I/O actual wall-clock time to finish.
  for (var attempt = 0; attempt < 10; attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
    if (find.byType(Card).evaluate().isNotEmpty) {
      return;
    }
  }
  fail('Nearby results never rendered.');
}

Future<void> _pumpUntilFound(WidgetTester tester, Finder finder) async {
  for (var attempt = 0; attempt < 20; attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
    if (finder.evaluate().isNotEmpty) {
      return;
    }
  }
  fail('Expected nearby content never rendered.');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  // No city database on disk, so fetchNearbyStops throws
  // DatabaseNotReadyException and falls through to the API path the MockClient
  // below serves.
  databaseFactory = databaseFactoryFfi;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    GeolocatorPlatform.instance = _FakeGeolocator();
  });

  testWidgets('nearby rows show the destination of each direction', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await _pumpNearbyScreen(
        tester,
        outboundPathName: '往撫遠街',
        inboundPathName: '往捷運松山站',
      );

      // One card for the shared stop name, split into two physical sides.
      expect(find.text('市政府'), findsOneWidget);
      expect(find.text('307'), findsNWidgets(2));

      expect(find.text('台北市'), findsNWidgets(2));
      expect(find.text('往撫遠街'), findsOneWidget);
      expect(find.text('往捷運松山站'), findsOneWidget);
      // Direction and distance appear once in each side header, not per route.
      expect(find.text('20m'), findsOneWidget);
      expect(find.text('30m'), findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('routes sharing a physical side share its header', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await _pumpNearbyScreen(
        tester,
        outboundPathName: '',
        inboundPathName: '',
        nearbyPayload: [
          _nearbyRow(
            routeId: 'TPEA001',
            routeName: '307',
            stopId: 'SIDE-A',
            stopName: '市政府',
            distance: 20,
          ),
          _nearbyRow(
            routeId: 'TPEA002',
            routeName: '262',
            stopId: 'SIDE-A',
            stopName: '市政府',
            distance: 21,
          ),
          {
            ..._nearbyRow(
              routeId: 'TPEB001',
              routeName: '藍7',
              stopId: 'SIDE-B',
              stopName: '市政府',
              distance: 30,
            ),
            'pathid': 1,
            'path_name': '往另一端',
          },
        ],
      );

      expect(find.byType(Card), findsOneWidget);
      expect(find.text('往終點站'), findsOneWidget);
      expect(find.text('20m'), findsOneWidget);
      expect(find.text('21m'), findsNothing);
      expect(find.text('往另一端'), findsOneWidget);
      expect(find.text('30m'), findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('nearby rows fall back to 去程/返程 without a path name', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await _pumpNearbyScreen(
        tester,
        outboundPathName: '',
        inboundPathName: 'Unknown',
      );

      expect(find.text('307'), findsNWidgets(2));
      expect(find.text('台北市'), findsNWidgets(2));
      expect(find.text('去程'), findsOneWidget);
      expect(find.text('返程'), findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('circular route repeating one destination still disambiguates', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await _pumpNearbyScreen(
        tester,
        outboundPathName: '往捷運麟光新村站',
        inboundPathName: '往捷運麟光新村站',
      );

      expect(find.text('台北市'), findsNWidgets(2));
      expect(find.text('往捷運麟光新村站（去程）'), findsOneWidget);
      expect(find.text('往捷運麟光新村站（返程）'), findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    }
  });

  Future<void> compareWhileLoading(
    WidgetTester tester, {
    required bool sameStop,
    bool aliasedStop = false,
    bool verifyExpiry = false,
  }) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final stationResponse = Completer<http.Response>();
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/stops/nearby')) {
        return http.Response(
          jsonEncode([
            _nearbyRow(
              routeId: 'TPEA001',
              routeName: '307',
              stopId: 'A-SEED',
              stopName: '第一站',
              distance: 20,
            ),
          ]),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path.endsWith('/stations/resolve')) {
        return stationResponse.future;
      }
      if (request.url.path.contains('/batchroutes/')) {
        return http.Response(
          jsonEncode({
            'routes': {
              'TPEA001': {
                'paths': [
                  {
                    'pathid': 0,
                    'stops': [
                      {
                        'stopid': 'A-SEED',
                        'eta': 630,
                        'message': '',
                        'updated_at': DateTime.now()
                            .subtract(const Duration(seconds: 15))
                            .toIso8601String(),
                        'buses': <Object?>[],
                        'etas': <Object?>[],
                      },
                    ],
                  },
                ],
              },
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 404);
    });
    final controller = await _buildController(client);
    addTearDown(controller.dispose);
    var bikeLoads = 0;
    final bikeRepository = TransitRepository(
      client: MockClient((request) async {
        final nearby = request.url.path.endsWith('/bike/nearby');
        if (nearby) bikeLoads++;
        final updateTime = DateTime.now().toUtc().subtract(
          verifyExpiry && bikeLoads == 1
              ? const Duration(minutes: 4, seconds: 54)
              : Duration.zero,
        );
        return http.Response(
          jsonEncode([
            if (nearby) ...[
              {
                'station_uid': 'old-bike',
                'name': 'Old pickup',
                'lat': _latitude,
                'lon': _longitude,
                'available_rent': 1,
                'available_rent_general': 1,
                'service_status': 1,
                'update_time': '2020-01-01T12:00:00+08:00',
              },
              for (final i in [0, 1])
                {
                  'station_uid': 'bike-$i',
                  'name': 'Bike $i',
                  'lat': _latitude + (i == 0 ? -0.0001 : 0.0001),
                  'lon': _longitude,
                  'available_rent': 1 - i,
                  'available_rent_general': 1 - i,
                  'available_return': i,
                  'service_status': 1,
                  'update_time': updateTime.toIso8601String(),
                },
            ],
          ]),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );

    try {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('zh', 'TW'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AppControllerScope(
            controller: controller,
            child: NearbyScreen(bikeRepository: bikeRepository),
          ),
        ),
      );
      await _pumpUntilFound(tester, find.textContaining('預估來得及'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(stationResponse.isCompleted, isFalse);
      expect(find.text('第一站'), findsOneWidget);
      expect(find.text('10分'), findsOneWidget);
      await tester.tap(find.byTooltip('比較步行與 YouBike'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      final dialog = find.byType(AlertDialog);
      Finder advice(String text) =>
          find.descendant(of: dialog, matching: find.textContaining(text));
      expect(advice('預估來得及'), findsNWidgets(2));
      expect(advice('步行或騎 YouBike 前往'), findsOneWidget);

      final station = _stationPayload(
        stationId: 'STATION-A',
        stopName: '第一站',
        representativeStopId: 'A-SEED',
        routePrefix: 'A',
        routeCount: 1,
      );
      final side = (station['sides'] as List).single as Map;
      final route = (side['routes'] as List).single as Map;
      route['routeid'] = 'TPEA001';
      route['stopid'] = aliasedStop
          ? 'A-EXPANDED'
          : sameStop
          ? 'A-SEED'
          : 'OTHER-PLATFORM';
      if (aliasedStop) side['lat'] = _latitude + 20 / 111320;
      route['eta'] = 0;
      route['updated_at'] = DateTime.now().toIso8601String();
      stationResponse.complete(
        http.Response(
          jsonEncode(station),
          200,
          headers: {'content-type': 'application/json'},
        ),
      );
      await _pumpUntilFound(tester, find.text('A1'));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('公車可能已進站或離站'), findsOneWidget);
      expect(
        advice('公車可能已進站或離站'),
        sameStop || aliasedStop ? findsNWidgets(2) : findsNothing,
      );
      expect(advice('預估來得及'), findsNothing);
      expect(advice('Old pickup'), findsNothing);
      expect(advice('借車: Bike 0'), findsOneWidget);
      if (verifyExpiry) {
        await tester.pump(const Duration(seconds: 7));
        expect(advice('YouBike 借還車資料已過期，稍後將重新查詢。'), findsOneWidget);
        expect(advice('借車: Bike 0'), findsNothing);
        bikeRepository.invalidateCache('bike_nearby_');
        await tester.pump(const Duration(minutes: 1));
        await tester.pump();
        expect(bikeLoads, 2);
        expect(advice('YouBike 借還車資料已過期，稍後將重新查詢。'), findsNothing);
        expect(advice('借車: Bike 0'), findsOneWidget);
        await tester.tap(find.text('關閉'));
        await tester.pumpAndSettle();
        await tester.pump(const Duration(minutes: 1));
        expect(bikeLoads, 2);
      }
    } finally {
      if (!stationResponse.isCompleted) {
        stationResponse.complete(http.Response('{}', 404));
      }
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    }
  }

  testWidgets(
    'seed ETAs render before station completion and the open comparison updates',
    (tester) => compareWhileLoading(tester, sameStop: true),
  );
  testWidgets(
    'an open comparison cannot borrow another platform’s ETA',
    (tester) => compareWhileLoading(tester, sameStop: false),
  );
  testWidgets(
    'an open comparison follows a replacement ID for the same physical stop',
    (tester) => compareWhileLoading(tester, sameStop: false, aliasedStop: true),
  );
  testWidgets(
    'a localized comparison hides expired counts and refreshes until closed',
    (tester) => compareWhileLoading(tester, sameStop: true, verifyExpiry: true),
  );
  test(
    'approach dialog and catchability strings resolve in supported locales',
    () {
      final en = lookupAppLocalizations(const Locale('en'));
      expect(en.nearbyApproachTitle, 'Walk or take YouBike');
      expect(en.nearbyApproachMinutes(3), 'About 3 min');
      expect(en.nearbyCatchLikely(2), 'Likely in time, about 2 min to spare');
      for (final locale in [const Locale('zh'), const Locale('zh', 'TW')]) {
        final localized = lookupAppLocalizations(locale);
        expect(localized.nearbyApproachTitle, '步行或騎 YouBike 前往');
        expect(localized.nearbyApproachMinutes(3), '約 3 分鐘');
        expect(localized.nearbyApproachPickup('臺北車站'), '借車: 臺北車站');
        expect(localized.nearbyApproachUnlikely, '可能來不及，建議搭乘下一班');
        expect(localized.nearbyCatchLikely(2), contains('2 分鐘'));
      }
    },
  );

  testWidgets('completes every route in each stop group selected by 20 seeds', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final requestedUris = <Uri>[];
    final nearbyPayload = <Map<String, Object?>>[
      for (var index = 0; index < 18; index++)
        _nearbyRow(
          routeId: 'TPEA${index.toString().padLeft(3, '0')}',
          routeName: 'seed-A${index + 1}',
          stopId: 'A-SEED-$index',
          stopName: '第一站',
          distance: 10 + index.toDouble(),
        ),
      for (var index = 0; index < 2; index++)
        _nearbyRow(
          routeId: 'TPEB${index.toString().padLeft(3, '0')}',
          routeName: 'seed-B${index + 1}',
          stopId: 'B-SEED-$index',
          stopName: '第二站',
          distance: 100 + index.toDouble(),
        ),
    ];

    try {
      await _pumpNearbyScreen(
        tester,
        outboundPathName: '',
        inboundPathName: '',
        nearbyPayload: nearbyPayload,
        stationPayloads: {
          'A-SEED-0': _stationPayload(
            stationId: 'STATION-A',
            stopName: '第一站',
            representativeStopId: 'A-SEED-0',
            routePrefix: 'A',
            routeCount: 18,
          ),
          'B-SEED-0': _stationPayload(
            stationId: 'STATION-B',
            stopName: '第二站',
            representativeStopId: 'B-SEED-0',
            routePrefix: 'B',
            routeCount: 5,
          ),
        },
        requestedUris: requestedUris,
      );
      await _pumpUntilFound(tester, find.text('A18'));
      expect(find.text('第一站'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('第二站'), 500);
      await tester.pump();

      expect(find.text('第二站'), findsOneWidget);
      expect(find.text('B1'), findsOneWidget);
      expect(find.text('B5'), findsOneWidget);
      expect(find.text('seed-B1'), findsNothing);

      final nearbyRequest = requestedUris.singleWhere(
        (uri) => uri.path.endsWith('/stops/nearby'),
      );
      expect(nearbyRequest.queryParameters['limit'], '20');
      final resolvedStopIds = requestedUris
          .where((uri) => uri.path.endsWith('/stations/resolve'))
          .map((uri) => uri.queryParameters['stopid'])
          .toSet();
      expect(resolvedStopIds, {'A-SEED-0', 'B-SEED-0'});
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('keeps seed routes when one station expansion fails', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final requestedUris = <Uri>[];
    try {
      await _pumpNearbyScreen(
        tester,
        outboundPathName: '',
        inboundPathName: '',
        nearbyPayload: [
          _nearbyRow(
            routeId: 'TPEA001',
            routeName: 'seed-A1',
            stopId: 'A-SEED',
            stopName: '第一站',
            distance: 10,
          ),
          _nearbyRow(
            routeId: 'TPEB001',
            routeName: 'seed-B1',
            stopId: 'B-SEED',
            stopName: '第二站',
            distance: 20,
          ),
          _nearbyRow(
            routeId: 'TPEC001',
            routeName: 'seed-C1',
            stopId: 'C-SEED',
            stopName: '第三站',
            distance: 30,
          ),
        ],
        stationPayloads: {
          'C-SEED': _stationPayload(
            stationId: 'STATION-C',
            stopName: '另一個站名',
            representativeStopId: 'C-SEED',
            routePrefix: 'C',
            routeCount: 3,
          ),
        },
        stationStatuses: const {'B-SEED': 500},
        requestedUris: requestedUris,
      );

      for (var attempt = 0; attempt < 10; attempt++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump();
        if (requestedUris.any(
          (uri) =>
              uri.path.endsWith('/stations/resolve') &&
              uri.queryParameters['stopid'] == 'B-SEED',
        )) {
          break;
        }
      }

      expect(find.text('第一站'), findsOneWidget);
      expect(find.text('第二站'), findsOneWidget);
      expect(find.text('第三站'), findsOneWidget);
      expect(find.text('seed-A1'), findsOneWidget);
      expect(find.text('seed-B1'), findsOneWidget);
      expect(find.text('seed-C1'), findsOneWidget);
      expect(find.text('C3'), findsNothing);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
