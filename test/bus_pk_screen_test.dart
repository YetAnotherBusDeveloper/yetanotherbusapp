import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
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
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/screens/bus_pk_screen.dart';
import 'package:taiwanbus_flutter/widgets/bus_pk_route_picker_sheet.dart';

class _FakePkRepository extends BusRepository {
  _FakePkRepository(this.detailsByKey)
    : super(client: MockClient((_) async => http.Response('{}', 404)));

  final Map<int, RouteDetailData> detailsByKey;

  @override
  Stream<RouteDetailUpdate> watchRouteDetail(
    int routeKey, {
    required BusProvider provider,
    String? routeIdHint,
    String? routeNameHint,
    bool includeFamily = true,
  }) async* {
    final detail = detailsByKey[routeKey];
    if (detail == null) {
      throw StateError('Unknown route $routeKey');
    }
    yield RouteDetailUpdate(detail: detail, phase: RouteDetailPhase.realtime);
  }
}

RouteSummary _route(int key, String name) {
  return RouteSummary(
    sourceProvider: 'tpe',
    hashMd5: '',
    routeKey: key,
    routeId: 'TPE$key',
    routeName: name,
    officialRouteName: name,
    description: '',
    category: '',
    sequence: 0,
    rtrip: 0,
  );
}

StopInfo _stop({
  required int routeKey,
  required int pathId,
  required int stopId,
  required String name,
  required int sequence,
  required double lat,
  required double lon,
  int? sec,
  List<StopEta> etas = const [],
}) {
  return StopInfo(
    routeKey: routeKey,
    pathId: pathId,
    stopId: stopId,
    stopName: name,
    sequence: sequence,
    lat: lat,
    lon: lon,
    sec: sec,
    etas: etas,
  );
}

void main() {
  testWidgets('BusPkScreen displays common stops, multi-bus ETAs, faster indicator, and direction switching', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final detailA = RouteDetailData(
      route: _route(101, '307'),
      paths: const [
        PathInfo(routeKey: 101, pathId: 0, name: '撫遠街'),
        PathInfo(routeKey: 101, pathId: 1, name: '板橋'),
      ],
      stopsByPath: {
        0: [
          _stop(
            routeKey: 101,
            pathId: 0,
            stopId: 1,
            name: '台北車站',
            sequence: 1,
            lat: 25.0462,
            lon: 121.5175,
            etas: const [
              StopEta(sec: 180, vehicleId: 'A1'),
              StopEta(sec: 720, vehicleId: 'A2'),
            ],
          ),
          _stop(
            routeKey: 101,
            pathId: 0,
            stopId: 2,
            name: '捷運西門站',
            sequence: 2,
            lat: 25.0421,
            lon: 121.5081,
            sec: 660,
          ),
        ],
        1: [
          _stop(
            routeKey: 101,
            pathId: 1,
            stopId: 3,
            name: '不重疊站',
            sequence: 1,
            lat: 25.0100,
            lon: 121.4500,
            sec: 300,
          ),
        ],
      },
      hasLiveData: true,
    );

    final detailB = RouteDetailData(
      route: _route(202, '265'),
      paths: const [
        PathInfo(routeKey: 202, pathId: 0, name: '土城'),
        PathInfo(routeKey: 202, pathId: 1, name: '行政院'),
      ],
      stopsByPath: {
        0: [
          _stop(
            routeKey: 202,
            pathId: 0,
            stopId: 10,
            name: '土城站',
            sequence: 1,
            lat: 24.9730,
            lon: 121.4440,
            sec: 180,
          ),
        ],
        1: [
          _stop(
            routeKey: 202,
            pathId: 1,
            stopId: 11,
            name: '台北車站',
            sequence: 1,
            lat: 25.0462,
            lon: 121.5175,
            sec: 420,
          ),
          _stop(
            routeKey: 202,
            pathId: 1,
            stopId: 12,
            name: '捷運西門站',
            sequence: 2,
            lat: 25.0421,
            lon: 121.5081,
            etas: const [
              StopEta(sec: 300, vehicleId: 'B1'),
              StopEta(sec: 1080, vehicleId: 'B2'),
            ],
          ),
        ],
      },
      hasLiveData: true,
    );

    const build = AppBuildInfo(
      version: '1.0.0',
      buildNumber: '1',
      gitSha: 'test',
      defaultUpdateChannel: AppUpdateChannel.release,
    );
    final mockClient = MockClient((_) async => http.Response('{}', 404));
    final controller = AppController(
      repository: _FakePkRepository({101: detailA, 202: detailB}),
      storage: StorageService(),
      analytics: AppAnalytics.deferred(initializer: () async => null),
      buildInfo: build,
      appUpdateService: AppUpdateService(buildInfo: build, client: mockClient),
      appUpdateInstaller: createAppUpdateInstaller(),
      authService: AuthService(),
      accountSyncService: AccountSyncService(client: mockClient),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      AppControllerScope(
        controller: controller,
        child: MaterialApp(
          locale: const Locale('zh', 'TW'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: BusPkScreen(
            initialRouteA: const BusPkRouteTarget(
              provider: BusProvider.tpe,
              routeKey: 101,
              routeId: 'TPE101',
              routeName: '307',
            ),
            initialRouteB: const BusPkRouteTarget(
              provider: BusProvider.tpe,
              routeKey: 202,
              routeId: 'TPE202',
              routeName: '265',
            ),
            initialPathIdA: 0,
            initialDetailA: detailA,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    // Auto-selects Route B's path 1 (行政院) because it shares 2 common stops with Route A path 0.
    expect(find.text('共 2 個共同站點'), findsOneWidget);
    expect(find.text('台北車站'), findsOneWidget);
    expect(find.text('捷運西門站'), findsOneWidget);
    expect(find.text('3分 / 12分'), findsOneWidget);
    expect(find.text('7分'), findsOneWidget);
    expect(find.text('11分'), findsOneWidget);
    expect(find.text('5分 / 18分'), findsOneWidget);
    expect(find.text('較快'), findsNWidgets(2));

    // Switch Route B to path 0 (土城) -> 0 common stops, offers one-tap switch back.
    await tester.tap(find.text('往 土城'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('這個方向沒有共同站點'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('bus-pk-switch-best-direction')),
      findsOneWidget,
    );

    // Tap the switch-to-best-direction button -> restores 2 common stops.
    await tester.tap(
      find.byKey(const ValueKey<String>('bus-pk-switch-best-direction')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('共 2 個共同站點'), findsOneWidget);
    expect(find.text('台北車站'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
