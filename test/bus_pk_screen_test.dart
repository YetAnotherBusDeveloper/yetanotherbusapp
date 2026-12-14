import 'dart:async';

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
import 'package:taiwanbus_flutter/screens/favorites_screen.dart';
import 'package:taiwanbus_flutter/widgets/bus_pk_route_picker_sheet.dart';

class _FailingFavoriteStorage extends StorageService {
  bool rejectWrites = false;
  bool rejectKinds = false;

  @override
  Future<void> saveFavoriteGroupKinds(
    Map<String, FavoriteGroupKind> groupKinds,
  ) async {
    if (rejectKinds) throw StateError('kind write failed');
    await super.saveFavoriteGroupKinds(groupKinds);
  }

  @override
  Future<void> saveFavoriteGroups(
    Map<String, List<FavoriteItem>> favoriteGroups, {
    int? modifiedAtMs,
  }) async {
    if (rejectWrites) throw StateError('write failed');
    await super.saveFavoriteGroups(favoriteGroups, modifiedAtMs: modifiedAtMs);
  }
}

class _FakePkRepository extends BusRepository {
  _FakePkRepository(this.detailsByKey)
    : super(client: MockClient((_) async => http.Response('{}', 404)));

  final Map<int, RouteDetailData> detailsByKey;
  final calls = <(int, bool)>[];
  final pending = <int, StreamController<RouteDetailUpdate>>{};

  @override
  Future<List<FavoriteResolvedItem>> resolveFavoriteGroup(
    List<FavoriteStop> references,
  ) async => [
    for (final ref in references)
      FavoriteResolvedItem(
        reference: ref,
        route: detailsByKey[ref.routeKey]!.route,
        stop: detailsByKey[ref.routeKey]!.stopsByPath[ref.pathId]!.singleWhere(
          (stop) => stop.stopId == ref.stopId,
        ),
      ),
  ];

  @override
  Future<BatchLiveStopMap> getBatchLiveStopMaps(List<String> routeIds) async =>
      {};

  @override
  Stream<RouteDetailUpdate> watchRouteDetail(
    int routeKey, {
    required BusProvider provider,
    String? routeIdHint,
    String? routeNameHint,
    bool includeFamily = true,
  }) async* {
    calls.add((routeKey, includeFamily));
    final held = pending[routeKey];
    if (held != null) {
      yield* held.stream;
      return;
    }
    final detail = detailsByKey[routeKey];
    if (detail == null) {
      throw StateError('Unknown route $routeKey');
    }
    // Route B arrives first, exposing any stale family ETA handed to A.
    await Future<void>.delayed(
      Duration(milliseconds: routeKey == 101 ? 100 : 25),
    );
    yield RouteDetailUpdate(detail: detail, phase: RouteDetailPhase.realtime);
  }
}

RouteSummary _route(int key, String name, {String provider = 'TPE'}) {
  return RouteSummary(
    sourceProvider: provider.toLowerCase(),
    hashMd5: '',
    routeKey: key,
    routeId: '$provider$key',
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
  String? rawStopId,
  int? sec,
  List<StopEta> etas = const [],
}) {
  return StopInfo(
    routeKey: routeKey,
    pathId: pathId,
    stopId: stopId,
    rawStopId: rawStopId,
    stopName: name,
    sequence: sequence,
    lat: lat,
    lon: lon,
    sec: sec,
    etas: etas,
  );
}

Future<void> _pumpPk(
  WidgetTester tester,
  _FakePkRepository repository,
  RouteDetailData initialDetailA, {
  StorageService? storage,
}) async {
  const build = AppBuildInfo(
    version: '1.0.0',
    buildNumber: '1',
    gitSha: 'test',
    defaultUpdateChannel: AppUpdateChannel.release,
  );
  final mockClient = MockClient((_) async => http.Response('{}', 404));
  final controller = AppController(
    repository: repository,
    storage: storage ?? StorageService(),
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
          initialRouteB: BusPkRouteTarget.fromSummary(
            repository.detailsByKey[202]!.route,
          ),
          initialPathIdA: 0,
          initialDetailA: initialDetailA,
        ),
      ),
    ),
  );
}

void main() {
  final star = find.byIcon(Icons.star_border_rounded);
  Finder option(String key) => find.byKey(ValueKey('bus-pk-option-$key'));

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

    final repository = _FakePkRepository({101: detailA, 202: detailB});
    await _pumpPk(tester, repository, detailA);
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

  Future<_FakePkRepository> selectOppositePoles(
    WidgetTester tester, {
    bool seeded = false,
  }) async {
    SharedPreferences.setMockInitialValues({
      if (seeded) 'favorite_groups': '{"通學":[]}',
    });
    RouteDetailData side(int key, String name) => RouteDetailData(
      route: _route(key, name),
      paths: [
        PathInfo(routeKey: key, pathId: 0, name: '$name 去程'),
        PathInfo(routeKey: key, pathId: 1, name: '$name 返程'),
      ],
      stopsByPath: {
        for (final path in [0, 1])
          path: [
            StopInfo(
              routeKey: key,
              pathId: path,
              stopId: path + 1,
              rawStopId: 'pole-$path',
              stopName: '共同站',
              sequence: 1,
              lat: 25.0462 + path * 0.0002,
              lon: 121.5175,
              sec: key == 101
                  ? 240
                  : path == 0
                  ? 120
                  : 420,
            ),
          ],
      },
      hasLiveData: true,
    );
    final left = side(101, '307');
    final repository = _FakePkRepository({101: left, 202: side(202, '265')});
    await _pumpPk(tester, repository, left);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('2分'), findsOneWidget);

    Future<void> choose(String column, int index) async {
      final chips = find.descendant(
        of: find.byKey(ValueKey<String>('bus-pk-header-$column')),
        matching: find.byType(ChoiceChip),
      );
      await tester.tap(chips.at(index));
      await tester.pump(const Duration(milliseconds: 200));
    }

    await choose('a', 1);
    expect(find.text('共 1 個共同站點'), findsOneWidget);
    expect(find.text('7分'), findsOneWidget);
    expect(find.text('2分'), findsNothing);
    await choose('b', 0);
    await tester.tap(find.byKey(const ValueKey<String>('bus-pk-refresh')));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('2分'), findsOneWidget);
    expect(find.text('7分'), findsNothing);

    return repository;
  }

  testWidgets(
    'disabling PK drops both streams, the countdown and the open picker',
    (tester) async {
      final repository = await selectOppositePoles(tester, seeded: true);
      final context = tester.element(find.byType(BusPkScreen));
      final controller = AppControllerScope.read(context);
      expect(controller.favoriteGroups.keys, contains('通學'));
      for (final key in [101, 202]) {
        final stream = StreamController<RouteDetailUpdate>();
        repository.pending[key] = stream;
      }
      await tester.tap(find.byKey(const ValueKey('bus-pk-refresh')));
      await tester.pump();
      expect(
        repository.pending.values.every((stream) => stream.hasListener),
        isTrue,
      );
      final calls = repository.calls.length;
      bool? returnedNull;
      unawaited(
        showBusPkRoutePickerSheet(context).then((value) {
          returnedNull = value == null;
        }),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(TextField), findsOneWidget);
      await tester.enterText(find.byType(TextField), '73');
      await controller.updateFeatureEnabled(AppFeature.busPk, false);
      await tester.pump();
      await tester.pump();
      expect(returnedNull, isTrue);
      expect(
        repository.pending.values.any((stream) => stream.hasListener),
        isFalse,
      );
      expect(find.byType(TextField), findsNothing);
      expect(find.byKey(const ValueKey('bus-pk-refresh')), findsNothing);
      for (final entry in repository.pending.entries) {
        entry.value.add(
          RouteDetailUpdate(
            detail: repository.detailsByKey[entry.key]!,
            phase: RouteDetailPhase.realtime,
          ),
        );
        unawaited(entry.value.close());
      }
      await tester.pump(const Duration(seconds: 75));
      await controller.updateFeatureEnabled(AppFeature.busPk, true);
      await tester.pump();
      expect(repository.calls.length, calls);
      expect(controller.favoriteGroups.keys, contains('通學'));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('equal overlap follows the same pole until a manual choice', (
    tester,
  ) async {
    await selectOppositePoles(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('PK favorites preserve manually selected opposite poles after '
      'swap and reselect', (tester) async {
    final repository = await selectOppositePoles(tester);
    // Both directions say 共同站. Swap and reselect the manually chosen
    // route, then save the actual pole from each column, not the other side.
    final controller = AppControllerScope.read(
      tester.element(find.byType(BusPkScreen)),
    );
    await controller.addFavoriteGroup('通學');
    await controller.addHistoryEntry(
      repository.detailsByKey[202]!.route,
      provider: BusProvider.tpe,
    );
    await tester.tap(find.byKey(const ValueKey('bus-pk-swap-routes')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('bus-pk-header-a')),
        matching: find.byType(IconButton),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find
          .descendant(of: find.byType(BottomSheet), matching: find.text('265'))
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(star);
    await tester.pumpAndSettle();
    await tester.tap(option('tpe:202:0:1'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.star_half_rounded));
    await tester.pumpAndSettle();
    await tester.tap(option('tpe:101:1:2'));
    await tester.pumpAndSettle();
    final items = (await StorageService().loadFavoriteGroups())['通學']!
        .cast<FavoriteStop>();
    expect(items.map((f) => (f.routeId, f.pathId, f.rawStopId)), [
      ('TPE202', 0, 'pole-0'),
      ('TPE101', 1, 'pole-1'),
    ]);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('family handover is never displayed as selected-route ETA', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    RouteDetailData detail(
      int key,
      String name,
      int seconds, {
      List<String> familyIds = const [],
    }) => RouteDetailData(
      route: _route(key, name),
      paths: [PathInfo(routeKey: key, pathId: 0, name: name)],
      stopsByPath: {
        0: [
          _stop(
            routeKey: key,
            pathId: 0,
            stopId: 1,
            name: '共同站',
            sequence: 1,
            lat: 25.0462,
            lon: 121.5175,
            sec: seconds,
          ),
        ],
      },
      hasLiveData: true,
      familyRouteIds: familyIds,
    );

    final repository = _FakePkRepository({
      101: detail(101, '307', 420),
      202: detail(202, '265', 240),
    });
    await _pumpPk(
      tester,
      repository,
      detail(101, '307', 60, familyIds: ['TPE101', 'TPE101A']),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('載入路線資料中...'), findsOneWidget);
    expect(find.text('1分'), findsNothing);
    expect(find.text('較快'), findsNothing);
    await tester.pump(const Duration(milliseconds: 200));

    expect(repository.calls, [(101, false), (202, false)]);
    expect(find.text('7分'), findsOneWidget);
    expect(find.text('4分'), findsOneWidget);
    expect(find.text('1分'), findsNothing);
    expect(find.text('較快'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  Future<_FakePkRepository> pumpSwapFixture(
    WidgetTester tester, {
    StorageService? storage,
  }) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    StopInfo stop(int key, int path, int id, String name, double lat) => _stop(
      routeKey: key,
      pathId: path,
      stopId: id,
      name: name,
      sequence: id,
      lat: lat,
      lon: 121.5175,
      sec: 180,
    );
    final detailA = RouteDetailData(
      route: _route(101, '307'),
      paths: const [
        PathInfo(routeKey: 101, pathId: 0, name: '原左方向'),
        PathInfo(routeKey: 101, pathId: 1, name: '原左最佳方向'),
      ],
      stopsByPath: {
        0: [stop(101, 0, 1, '第一站', 25.0462)],
        1: [stop(101, 1, 1, '第一站', 25.0462), stop(101, 1, 2, '第二站', 25.0562)],
      },
      hasLiveData: true,
    );
    final detailB = RouteDetailData(
      route: _route(202, '265'),
      paths: const [
        PathInfo(routeKey: 202, pathId: 0, name: '原右其他方向'),
        PathInfo(routeKey: 202, pathId: 1, name: '原右方向'),
      ],
      stopsByPath: {
        0: [stop(202, 0, 2, '第二站', 25.0562)],
        1: [stop(202, 1, 1, '第一站', 25.0462), stop(202, 1, 2, '第二站', 25.0562)],
      },
      hasLiveData: true,
    );

    final detailC = RouteDetailData(
      route: _route(303, '藍1'),
      paths: const [PathInfo(routeKey: 303, pathId: 0, name: '替換方向')],
      stopsByPath: {
        0: [stop(303, 0, 2, '第二站', 25.0562)],
      },
      hasLiveData: true,
    );
    final repository = _FakePkRepository({
      101: detailA,
      202: detailB,
      303: detailC,
    });
    await _pumpPk(tester, repository, detailA, storage: storage);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('第一站'), findsOneWidget);
    expect(find.text('第二站'), findsNothing);
    return repository;
  }

  testWidgets('PK adds exactly the displayed nearby pole, survives reload '
      'and can be removed independently in Favorites', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    tester.platformDispatcher.textScaleFactorTestValue = 1.25;
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });
    RouteDetailData detail(int key, int path, String provider, String stop) =>
        RouteDetailData(
          route: _route(key, '307', provider: provider),
          paths: [PathInfo(routeKey: key, pathId: path, name: '方向$key')],
          stopsByPath: {
            path: [
              _stop(
                routeKey: key,
                pathId: path,
                stopId: 42,
                rawStopId: '$provider-00042',
                name: stop,
                sequence: 1,
                lat: 25.0462 + path * 0.0001,
                lon: 121.5175,
                sec: key == 101 ? 60 : 300,
              ),
            ],
          },
          hasLiveData: true,
        );
    final left = detail(101, 0, 'TPE', '轉運站');
    final right = detail(202, 1, 'NWT', '捷運站');
    final repository = _FakePkRepository({101: left, 202: right});
    await _pumpPk(tester, repository, left);
    await tester.pump(const Duration(milliseconds: 200));
    final controller = AppControllerScope.read(
      tester.element(find.byType(BusPkScreen)),
    );
    final storage = StorageService();
    expect(await storage.loadFavoriteGroupsLastModifiedAtMs(), isNull);
    await controller.addFavoriteGroup('上學');
    expect(find.text('1分'), findsOneWidget);
    expect(find.text('5分'), findsOneWidget);
    expect(find.text('較快'), findsOneWidget);
    expect(star, findsOneWidget);
    expect(
      tester
          .getSize(find.widgetWithIcon(IconButton, Icons.star_border_rounded))
          .height,
      greaterThanOrEqualTo(48),
    );
    await tester.tap(star);
    await tester.pumpAndSettle();
    const a = 'tpe:101:0:42';
    const b = 'nwt:202:1:42';
    expect(
      find.descendant(of: option(b), matching: find.textContaining('往 方向202')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: option(b), matching: find.textContaining('新北市')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: option(b), matching: find.textContaining('捷運站')),
      findsOneWidget,
    );
    await tester.tap(option(b));
    await tester.pumpAndSettle();
    final saved =
        (await storage.loadFavoriteGroups())['上學']!.single as FavoriteStop;
    expect(saved.stableKey, b);
    expect(saved.routeId, 'NWT202');
    expect(saved.routeName, '307');
    expect(saved.stopName, '捷運站');
    expect(saved.rawStopId, 'NWT-00042');
    expect(saved.destinationStopId, isNull);
    expect(find.byIcon(Icons.star_half_rounded), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('bus-pk-swap-routes')));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.star_half_rounded));
    await tester.pumpAndSettle();
    expect(tester.widget<ListTile>(option(b)).enabled, isFalse);
    expect(
      tester.getTopLeft(option(b)).dy,
      lessThan(tester.getTopLeft(option(a)).dy),
    );
    await tester.tap(option(a));
    await tester.pumpAndSettle();
    expect(controller.favoritesInGroup('上學').map((item) => item.stableKey), [
      b,
      a,
    ]);
    expect(find.byIcon(Icons.star_rounded), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Reopen from storage through the real Favorites list and swipe only B.
    await tester.pumpWidget(const SizedBox.shrink());
    await _pumpPk(tester, repository, left);
    final reloaded = AppControllerScope.read(
      tester.element(find.byType(BusPkScreen)),
    );
    expect(reloaded, isNot(same(controller)));
    await tester.pumpWidget(
      AppControllerScope(
        controller: reloaded,
        child: const MaterialApp(
          locale: Locale('zh', 'TW'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: FavoritesScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('favorite-$a')), findsOneWidget);
    final favoriteB = find.byKey(const ValueKey('favorite-$b'));
    expect(favoriteB, findsOneWidget);
    for (final (key, pole) in [(a, '轉運站'), (b, '捷運站')]) {
      final tile = tester.widget<ListTile>(
        find.descendant(
          of: find.byKey(ValueKey('favorite-$key')),
          matching: find.byType(ListTile),
        ),
      );
      final title = (tile.title! as RichText).text.toPlainText();
      expect(title, allOf(startsWith('307 '), endsWith(pole)));
    }
    await tester.drag(favoriteB, const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect((await storage.loadFavoriteGroups())['上學']!.single.stableKey, a);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('PK group chooser cancels cleanly, filters group types, and '
      'undo only rolls back the new direction', (tester) async {
    await pumpSwapFixture(tester);
    final controller = AppControllerScope.read(
      tester.element(find.byType(BusPkScreen)),
    );
    await controller.addFavoriteGroup('路線組', kind: FavoriteGroupKind.route);
    await controller.addFavoriteGroup('上班');
    await controller.addFavoriteGroup('回家', kind: FavoriteGroupKind.mixed);
    const opposite = FavoriteStop(
      provider: BusProvider.tpe,
      routeKey: 101,
      pathId: 1,
      stopId: 1,
      destinationStopId: 2,
    );
    await controller.addFavoriteStop(opposite, groupName: '回家');
    await tester.pumpAndSettle();
    Future<void> chooseA() async {
      await tester.tap(star);
      await tester.pumpAndSettle();
      await tester.tap(option('tpe:101:0:1'));
      await tester.pumpAndSettle();
    }

    await chooseA();
    expect(find.text('選擇最愛群組'), findsOneWidget);
    expect(find.text('路線組'), findsNothing);
    expect(find.text('新增群組'), findsOneWidget);
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    expect(controller.favoritesInGroup('回家'), [opposite]);
    await chooseA();
    await tester.tap(find.text('回家'));
    await tester.pumpAndSettle();
    expect(controller.favoritesInGroup('回家').last.stableKey, 'tpe:101:0:1');
    expect(controller.favoritesInGroup('上班'), isEmpty);
    await tester.tap(find.text('復原'));
    await tester.pumpAndSettle();
    expect(controller.favoritesInGroup('回家'), [opposite]);
    expect(
      (await StorageService().loadFavoriteGroups())['回家']!.single.toJson(),
      opposite.toJson(),
    );
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets(
    'first PK favorite creates a compatible group only after confirmation',
    (tester) async {
      await pumpSwapFixture(tester);
      final storage = StorageService();
      await tester.tap(star);
      await tester.pumpAndSettle();
      await tester.tap(option('tpe:202:1:1'));
      await tester.pumpAndSettle();
      expect(await storage.loadFavoriteGroups(), isEmpty);
      expect(find.text('新增群組'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '放學');
      await tester.tap(find.widgetWithText(FilledButton, '新增'));
      await tester.pumpAndSettle();
      expect(
        (await storage.loadFavoriteGroups())['放學']!.single.stableKey,
        'tpe:202:1:1',
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('PK ignores repeated taps and cancellation leaves no favorite', (
    tester,
  ) async {
    await pumpSwapFixture(tester);
    final controller = AppControllerScope.read(
      tester.element(find.byType(BusPkScreen)),
    );
    await controller.addFavoriteGroup('回家');
    final starPosition = tester.getCenter(star);
    await tester.tapAt(starPosition);
    await tester.tapAt(starPosition);
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect((await StorageService().loadFavoriteGroups())['回家'], isEmpty);
    await tester.tap(star);
    await tester.pumpAndSettle();
    final optionPosition = tester.getCenter(option('tpe:101:0:1'));
    await tester.tapAt(optionPosition);
    await tester.tapAt(optionPosition);
    await tester.pumpAndSettle();
    expect(find.byType(BusPkScreen), findsOneWidget);
    expect(
      (await StorageService().loadFavoriteGroups())['回家']!.single.stableKey,
      'tpe:101:0:1',
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('PK storage failures do not leave ghost stars or lose the '
      'saved stop on failed undo', (tester) async {
    final storage = _FailingFavoriteStorage();
    await pumpSwapFixture(tester, storage: storage);
    final controller = AppControllerScope.read(
      tester.element(find.byType(BusPkScreen)),
    );
    storage.rejectKinds = true;
    await tester.tap(star);
    await tester.pumpAndSettle();
    await tester.tap(option('tpe:101:0:1'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '回家');
    await tester.tap(find.widgetWithText(FilledButton, '新增'));
    await tester.pumpAndSettle();
    expect(find.text('發生錯誤，請稍後再試。'), findsOneWidget);
    expect(controller.favoriteGroupNames, isEmpty);
    expect(controller.favoriteGroupKinds, isEmpty);
    expect(await storage.loadFavoriteGroups(), isEmpty);
    ScaffoldMessenger.of(tester.element(find.byType(BusPkScreen)))
        .removeCurrentSnackBar();
    storage.rejectKinds = false;
    storage.rejectWrites = true;
    await expectLater(controller.addFavoriteGroup('回家'), throwsStateError);
    expect(controller.favoriteGroupNames, isEmpty);
    expect(await storage.loadFavoriteGroups(), isEmpty);
    storage.rejectWrites = false;
    await controller.addFavoriteGroup('回家');
    // Ordinary save/undo must not rewrite the group's type.
    storage.rejectKinds = true;

    Future<void> addStop() async {
      await tester.tap(star);
      await tester.pumpAndSettle();
      await tester.tap(option('tpe:101:0:1'));
      await tester.pumpAndSettle();
    }

    storage.rejectWrites = true;
    await addStop();
    expect(find.text('發生錯誤，請稍後再試。'), findsOneWidget);
    expect(find.text('復原'), findsNothing);
    expect((await storage.loadFavoriteGroups())['回家'], isEmpty);
    expect(controller.favoritesInGroup('回家'), isEmpty);
    expect(star, findsOneWidget);

    storage.rejectWrites = false;
    await addStop();
    expect(find.byIcon(Icons.star_half_rounded), findsOneWidget);
    storage.rejectWrites = true;
    await tester.tap(find.text('復原'));
    await tester.pumpAndSettle();
    expect(find.text('發生錯誤，請稍後再試。'), findsOneWidget);
    expect(controller.favoritesInGroup('回家').single.stableKey, 'tpe:101:0:1');
    expect(
      (await storage.loadFavoriteGroups())['回家']!.single.stableKey,
      'tpe:101:0:1',
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('a PK sheet keeps its displayed stop when the next refresh '
      'changes the matching direction', (tester) async {
    final repository = await pumpSwapFixture(tester);
    final controller = AppControllerScope.read(
      tester.element(find.byType(BusPkScreen)),
    );
    await controller.addFavoriteGroup('回家');
    await tester.tap(star);
    await tester.pumpAndSettle();
    final detail = repository.detailsByKey[202]!;
    repository.detailsByKey[202] = RouteDetailData(
      route: detail.route,
      paths: [detail.paths.first],
      stopsByPath: {0: detail.stopsByPath[0]!},
      hasLiveData: true,
    );
    final seconds = controller.settings.busUpdateTime.clamp(3, 120);
    await tester.pump(Duration(seconds: seconds));
    await tester.pump(const Duration(milliseconds: 200));
    expect(repository.calls.length, greaterThanOrEqualTo(4));
    await tester.tap(option('tpe:202:1:1'));
    await tester.pumpAndSettle();
    expect(controller.favoritesInGroup('回家').single.stableKey, 'tpe:202:1:1');
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets(
    'PK respects the shared favorite limit without replacing any item',
    (tester) async {
      await pumpSwapFixture(tester);
      final controller = AppControllerScope.read(
        tester.element(find.byType(BusPkScreen)),
      );
      for (var i = 1; i <= 25; i++) {
        await controller.addFavoriteStop(
          FavoriteStop(
            provider: BusProvider.nwt,
            routeKey: 101,
            pathId: 0,
            stopId: i,
          ),
          groupName: '回家',
        );
      }
      await tester.pumpAndSettle();
      final before = controller.favoritesInGroup('回家');
      await tester.tap(star);
      await tester.pumpAndSettle();
      await tester.tap(option('tpe:101:0:1'));
      await tester.pumpAndSettle();
      expect(find.textContaining('已達上限 25 項'), findsOneWidget);
      expect(controller.favoritesInGroup('回家'), before);
      expect(find.text('復原'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('swap during refresh preserves directions and column data', (
    tester,
  ) async {
    final repository = await pumpSwapFixture(tester);
    await tester.tap(find.byKey(const ValueKey<String>('bus-pk-refresh')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('bus-pk-swap-routes')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(repository.calls.skip(4), [(202, false), (101, false)]);
    expect(
      tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '往 原左方向'))
          .selected,
      isTrue,
    );
    expect(
      tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '往 原右方向'))
          .selected,
      isTrue,
    );
    expect(find.text('第一站'), findsOneWidget);
    expect(find.text('第二站'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('left direction edits release a swap pin but not a manual one', (
    tester,
  ) async {
    await pumpSwapFixture(tester);
    await tester.tap(find.byKey(const ValueKey<String>('bus-pk-swap-routes')));
    await tester.pump();
    expect(find.text('第一站'), findsOneWidget);
    expect(find.text('第二站'), findsNothing);

    // Only the other right direction overlaps the new left direction.
    await tester.tap(find.text('往 原右其他方向'));
    await tester.pump();
    expect(find.text('第二站'), findsOneWidget);
    expect(find.text('第一站'), findsNothing);

    // An explicit right choice, unlike a swap, survives a left-side edit.
    await tester.tap(find.text('往 原左方向'));
    await tester.pump();
    await tester.tap(find.text('往 原右方向'));
    await tester.pump();
    expect(find.text('第一站'), findsOneWidget);
    expect(find.text('第二站'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('reselecting either route keeps swapped directions and data', (
    tester,
  ) async {
    final repository = await pumpSwapFixture(tester);
    final controller = AppControllerScope.read(
      tester.element(find.byType(BusPkScreen)),
    );
    for (final key in [101, 202]) {
      await controller.addHistoryEntry(
        repository.detailsByKey[key]!.route,
        provider: BusProvider.tpe,
      );
    }
    await tester.tap(find.byKey(const ValueKey<String>('bus-pk-swap-routes')));
    await tester.pump();

    for (final (column, route) in [('a', '265'), ('b', '307')]) {
      await tester.tap(
        find.descendant(
          of: find.byKey(ValueKey<String>('bus-pk-header-$column')),
          matching: find.byType(IconButton),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text(route),
        ).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('第一站'), findsOneWidget);
      expect(find.text('第二站'), findsNothing);
      expect(repository.calls, [(101, false), (202, false)]);
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('replacing the left route after a swap rematches the right', (
    tester,
  ) async {
    final repository = await pumpSwapFixture(tester);
    await tester.tap(find.byKey(const ValueKey<String>('bus-pk-swap-routes')));
    await tester.pump();
    expect(repository.calls, [(101, false), (202, false)]);
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey<String>('bus-pk-header-a')),
        matching: find.byType(IconButton),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    Navigator.of(tester.element(find.byType(BottomSheet))).pop(
      BusPkRouteTarget.fromSummary(repository.detailsByKey[303]!.route),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(repository.calls.last, (303, false));
    expect(find.text('第二站'), findsOneWidget);
    expect(find.text('第一站'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
