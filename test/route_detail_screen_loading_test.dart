import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/scheduler.dart' show SchedulerPhase;
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart'
    show IOSFlutterLocalNotificationsPlugin;
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:taiwanbus_flutter/app/bus_app.dart';
import 'package:taiwanbus_flutter/core/account_sync_service.dart';
import 'package:taiwanbus_flutter/core/android_trip_monitor.dart';
import 'package:taiwanbus_flutter/core/app_analytics.dart';
import 'package:taiwanbus_flutter/core/app_build_info.dart';
import 'package:taiwanbus_flutter/core/app_controller.dart';
import 'package:taiwanbus_flutter/core/app_launch_service.dart';
import 'package:taiwanbus_flutter/core/app_route_observer.dart';
import 'package:taiwanbus_flutter/core/app_update_installer.dart';
import 'package:taiwanbus_flutter/core/route_detail_launch_bridge.dart';
import 'package:taiwanbus_flutter/core/app_update_service.dart';
import 'package:taiwanbus_flutter/core/auth_service.dart';
import 'package:taiwanbus_flutter/core/build_profile.dart';
import 'package:taiwanbus_flutter/core/bus_repository.dart';
import 'package:taiwanbus_flutter/core/eta_accuracy.dart';
import 'package:taiwanbus_flutter/core/live_activity_service.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/core/storage_service.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/screens/bus_pk_screen.dart';
import 'package:taiwanbus_flutter/screens/home_screen.dart';
import 'package:taiwanbus_flutter/screens/route_detail_screen.dart';
import 'package:taiwanbus_flutter/screens/search_screen.dart';
import 'package:taiwanbus_flutter/widgets/eta_accuracy_sheet.dart';
import 'package:taiwanbus_flutter/widgets/eta_badge.dart';
import 'package:taiwanbus_flutter/widgets/route_bus_map_sheet.dart';

import 'mapkit_host.dart';

class _FamilyRequest {
  _FamilyRequest(this.selected);

  final RouteDetailData selected;
  final completer = Completer<RouteDetailData>();
}

class _Repository extends BusRepository {
  _Repository()
    : super(client: MockClient((_) async => http.Response('{}', 404)));

  String searchRouteName = '500';

  @override
  Future<bool> databaseExists(BusProvider provider) async => false;

  @override
  Future<List<RouteSummary>> searchRoutesFromApi(
    String query, {
    required BusProvider provider,
    int limit = 80,
  }) async =>
      provider == BusProvider.tpe ? [_detail(name: searchRouteName).route] : [];

  @override
  Future<List<RouteSummary>> searchRoutesAcrossApi(
    String query, {
    int limit = 120,
  }) async => [_detail(name: searchRouteName).route];

  final topologyRequests = <Completer<RouteDetailData>>[];
  final primaryRequests = <Completer<RouteDetailData>>[];
  final familyRequests = <_FamilyRequest>[];
  RouteDetailData? recentDetail;
  bool partialRealtime = false;
  RouteEtaAccuracy? etaAccuracy;
  List<NearbyStopResult> nearbyStops = const [];
  Completer<List<NearbyStopResult>>? pendingNewTaipei;
  Object? nearbyError;
  final nearbyRequests = <(BusProvider, double, double)>[];

  @override
  Future<List<NearbyStopResult>> fetchNearbyStops({
    required BusProvider provider,
    required double latitude,
    required double longitude,
    double radiusMeters = 500,
    int limit = 20,
  }) async {
    nearbyRequests.add((provider, latitude, longitude));
    if (nearbyError case final error?) throw error;
    if (provider == BusProvider.nwt && pendingNewTaipei != null) {
      return pendingNewTaipei!.future;
    }
    return nearbyStops
        .where(
          (row) => busProviderFromString(row.route.sourceProvider) == provider,
        )
        .toList();
  }

  /// False while the accuracy request fails, as it does offline.
  bool etaAccuracyAnswered = true;

  /// While set, accuracy answers wait for it, as a slow server makes them.
  Completer<void>? etaAccuracyHold;

  /// Every time the page asked. The real repository answers most of these
  /// from what it kept; this one hands out what the test has set, as the real
  /// one does once what it kept is too old.
  final etaAccuracyRequests = <String>[];

  @override
  Future<RouteEtaAccuracyAnswer> fetchRouteEtaAccuracy(String routeId) async {
    etaAccuracyRequests.add(routeId);
    // Settled when asked: a held answer is about the route asked for then.
    final answer = (
      accuracy: etaAccuracyAnswered ? etaAccuracy : null,
      answered: etaAccuracyAnswered,
    );
    await etaAccuracyHold?.future;
    return answer;
  }

  @override
  bool isRouteRealtimePartial(String routeId) => partialRealtime;

  @override
  Future<List<RoutePathPoint>> getRoutePathPoints(
    String routeId, {
    required int pathId,
  }) async => const [
    RoutePathPoint(lat: 25, lon: 121),
    RoutePathPoint(lat: 25.01, lon: 121.01),
  ];

  @override
  Future<List<RouteRealtimeBus>> getRouteRealtimeBuses(
    String routeId, {
    required int pathId,
  }) async => const [];

  @override
  RouteDetailData? getRecentRouteDetail(
    int routeKey, {
    required BusProvider provider,
    String? routeIdHint,
  }) => recentDetail;

  @override
  Future<RouteDetailData> getRouteTopology(
    int routeKey, {
    required BusProvider provider,
    String? routeIdHint,
    String? routeNameHint,
  }) {
    final request = Completer<RouteDetailData>();
    topologyRequests.add(request);
    return request.future;
  }

  @override
  Future<RouteDetailData> getCompleteBusInfo(
    int routeKey, {
    required BusProvider provider,
    String? routeIdHint,
    String? routeNameHint,
  }) {
    final request = Completer<RouteDetailData>();
    primaryRequests.add(request);
    return request.future;
  }

  @override
  Future<RouteDetailData> enrichRouteWithFamily(
    RouteDetailData selected, {
    required BusProvider provider,
  }) {
    final request = _FamilyRequest(selected);
    familyRequests.add(request);
    return request.completer.future;
  }

  void finishPending() {
    for (final request in topologyRequests) {
      if (!request.isCompleted) request.complete(_detail());
    }
    for (final request in primaryRequests) {
      if (!request.isCompleted) request.complete(_detail());
    }
    for (final request in familyRequests) {
      if (!request.completer.isCompleted) {
        request.completer.complete(request.selected);
      }
    }
  }
}

class _NoLocation extends GeolocatorPlatform {
  @override
  Future<bool> isLocationServiceEnabled() async => false;

  @override
  Future<LocationPermission> checkPermission() async =>
      LocationPermission.denied;
}

class _LocationProbe extends _NoLocation {
  _LocationProbe(this.permission);

  final LocationPermission permission;
  int requests = 0;
  int reads = 0;

  @override
  Future<bool> isLocationServiceEnabled() async => true;

  @override
  Future<LocationPermission> checkPermission() async => permission;

  @override
  Future<LocationPermission> requestPermission() async {
    requests++;
    return LocationPermission.denied;
  }

  @override
  Future<Position?> getLastKnownPosition({
    bool forceLocationManager = false,
  }) async {
    reads++;
    return null;
  }
}

class _BackgroundLocation extends _NoLocation {
  @override
  Future<LocationPermission> checkPermission() async =>
      LocationPermission.always;
}

class _AtFirstStop extends _BackgroundLocation {
  @override
  Future<bool> isLocationServiceEnabled() async => true;

  @override
  Future<Position?> getLastKnownPosition({
    bool forceLocationManager = false,
  }) async => Position(
    latitude: 25,
    longitude: 121,
    timestamp: DateTime.now(),
    accuracy: 3,
    altitude: 0,
    altitudeAccuracy: 0,
    heading: 0,
    headingAccuracy: 0,
    speed: 0,
    speedAccuracy: 0,
  );

  @override
  Future<Position> getCurrentPosition({
    LocationSettings? locationSettings,
  }) async => (await getLastKnownPosition())!;

  @override
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) =>
      const Stream.empty();
}

class _IOSLocation extends _BackgroundLocation {
  @override
  Future<bool> isLocationServiceEnabled() async => true;

  @override
  Future<Position?> getLastKnownPosition({
    bool forceLocationManager = false,
  }) async => null;

  @override
  Future<Position> getCurrentPosition({
    LocationSettings? locationSettings,
  }) async => Position(
    latitude: 25,
    longitude: 121,
    timestamp: DateTime.now(),
    accuracy: 5,
    altitude: 0,
    altitudeAccuracy: 0,
    heading: 0,
    headingAccuracy: 0,
    speed: 0,
    speedAccuracy: 0,
  );

  @override
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) =>
      const Stream.empty();
}

class _IOSAccessProbe extends _AtFirstStop {
  LocationPermission access = LocationPermission.always;
  bool enabled = true;
  int requests = 0;
  int backgroundStreams = 0;
  Completer<LocationPermission>? nextAccess;

  @override
  Future<bool> isLocationServiceEnabled() async => enabled;

  @override
  Future<LocationPermission> checkPermission() async {
    final pending = nextAccess;
    nextAccess = null;
    return pending == null ? access : await pending.future;
  }

  @override
  Future<LocationPermission> requestPermission() async {
    requests++;
    return access;
  }

  @override
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) {
    final background =
        locationSettings is AppleSettings &&
        locationSettings.allowBackgroundLocationUpdates;
    final stream = StreamController<Position>(
      onListen: () {
        if (background) backgroundStreams++;
      },
      onCancel: () async {
        if (background) backgroundStreams--;
      },
    );
    addTearDown(stream.close);
    return stream.stream;
  }
}

const _alerts = MethodChannel('dexterous.com/flutter/local_notifications');

void _notificationAccess(WidgetTester tester, bool Function() allowed) {
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(_alerts, (call) async {
    expect(call.method, 'areNotificationsEnabled');
    return allowed();
  });
  addTearDown(() => messenger.setMockMethodCallHandler(_alerts, null));
}

RouteDetailData _detail({
  int? eta,
  String name = '測試路線',
  String? nameEn,
  String? pathName,
  String? pathNameEn,
  DateTime? updatedAt,
  List<String> family = const [],
  bool withBus = false,
  bool spacedStops = false,
  String routeId = 'TPE500',
}) => RouteDetailData(
  route: RouteSummary(
    sourceProvider: 'TPE',
    hashMd5: '',
    routeKey: 500,
    routeId: routeId,
    routeName: name,
    officialRouteName: name,
    description: '',
    category: '',
    sequence: 0,
    rtrip: 0,
    routeNameEn: nameEn,
  ),
  paths: [
    PathInfo(
      routeKey: 500,
      pathId: 0,
      name: pathName ?? '去程',
      nameEn: pathNameEn ?? (nameEn == null ? null : 'Outbound'),
    ),
    PathInfo(
      routeKey: 500,
      pathId: 1,
      name: pathName ?? '返程',
      nameEn: pathNameEn ?? (nameEn == null ? null : 'Inbound'),
    ),
  ],
  stopsByPath: {
    for (final path in [0, 1])
      path: [
        for (var i = 1; i <= 15; i++)
          StopInfo(
            routeKey: 500,
            pathId: path,
            stopId: i,
            stopName: '${path == 0 ? '去程' : '返程'}站$i',
            stopNameEn: nameEn == null
                ? null
                : '${path == 0 ? 'Outbound' : 'Inbound'} Stop $i',
            sequence: i,
            lat: spacedStops ? 25 + (i - 1) * .004 : 25,
            lon: 121,
            sec: eta,
            t: eta == null
                ? null
                : (updatedAt ?? DateTime.now()).toIso8601String(),
            buses: withBus && path == 1 && i == 1
                ? const [
                    BusVehicle(
                      id: 'TEST-001',
                      type: '0',
                      note: '',
                      full: false,
                      carOnStop: false,
                    ),
                  ]
                : const [],
          ),
      ],
  },
  hasLiveData: eta != null,
  familyRouteIds: family,
);

class _IosRide extends _BackgroundLocation {
  final fixes = StreamController<Position>.broadcast();

  Position at(int stop) => Position(
    latitude: 25 + (stop - 1) * .004,
    longitude: 121,
    timestamp: DateTime.now().subtract(Duration(seconds: stop == 1 ? 20 : 0)),
    accuracy: 8,
    altitude: 0,
    altitudeAccuracy: 0,
    heading: 0,
    headingAccuracy: 0,
    speed: 9,
    speedAccuracy: 1,
  );

  @override
  Future<bool> isLocationServiceEnabled() async => true;

  @override
  Future<Position?> getLastKnownPosition({
    bool forceLocationManager = false,
  }) async => null;

  @override
  Future<Position> getCurrentPosition({
    LocationSettings? locationSettings,
  }) async => at(1);

  @override
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) =>
      fixes.stream;
}

class _BoardingRide extends _IosRide {
  _BoardingRide({required this.etaOnly});
  final bool etaOnly;
  final start = DateTime.now().subtract(const Duration(seconds: 46));

  Position fix(int second, double metres, {double speed = 0}) => Position(
    latitude: 25 + 5 * .004 + metres / 111195,
    longitude: 121,
    timestamp: start.add(Duration(seconds: second)),
    accuracy: 8,
    altitude: 0,
    altitudeAccuracy: 0,
    heading: 0,
    headingAccuracy: 0,
    speed: speed,
    speedAccuracy: 1,
  );

  @override
  Future<Position> getCurrentPosition({
    LocationSettings? locationSettings,
  }) async => fix(0, 0);

  @override
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) {
    // The production client replaces its foreground subscription when
    // background permission is enabled. Each subscription has its own lifetime.
    final stream = StreamController<Position>();
    final subscription = fixes.stream.listen(stream.add);
    stream.onCancel = () async {
      unawaited(subscription.cancel());
    };
    addTearDown(stream.close);
    return stream.stream;
  }

  RouteDetailData feed(int second, int? busStop) {
    final detail = _detail(
      name: '73',
      spacedStops: true,
      eta: 420,
      updatedAt: start.add(Duration(seconds: second)),
    );
    BusVehicle bus(String id) =>
        BusVehicle(id: id, type: '0', note: '', full: false, carOnStop: true);
    final stops = detail.stopsByPath[1]!;
    stops[0] = stops[0].copyWith(buses: [bus('TEST-F')]);
    stops[5] = stops[5].copyWith(
      etas: const [StopEta(sec: 420, vehicleId: 'TEST-F')],
    );
    if (busStop != null) {
      stops[busStop - 1] = stops[busStop - 1].copyWith(
        sec: 0,
        // One provider has only an arrival report; the first ETA is F.
        buses: etaOnly && second == 29 ? const [] : [bus('TEST-A')],
        etas: [
          if (etaOnly && second == 29)
            const StopEta(sec: 420, vehicleId: 'TEST-F'),
          const StopEta(sec: 0, vehicleId: 'TEST-A', isArriving: true),
        ],
      );
    }
    stops[8] = stops[8].copyWith(
      etas: [
        const StopEta(sec: 600, vehicleId: 'TEST-F'),
        if (busStop != null) const StopEta(sec: 180, vehicleId: 'TEST-A'),
      ],
    );
    // A vehicle in the other direction cannot establish boarding.
    detail.stopsByPath[0]![6] = detail.stopsByPath[0]![6].copyWith(
      buses: [bus('TEST-A')],
    );
    return detail;
  }
}

RouteEtaAccuracy _accuracy({
  required bool earlyOnPath1,
  int windowDays = 30,
  String routeId = 'TPE500',
}) => RouteEtaAccuracy.tryParse({
  'routeid': routeId,
  'window_days': windowDays,
  'paths': [
    {
      'pathid': 0,
      'arrivals': 9,
      'bands': [
        {
          'min_seconds': 300,
          'max_seconds': 600,
          'arrivals': 9,
          'p10': -400,
          'p50': -200,
          'p90': 0,
        },
      ],
    },
    {
      'pathid': 1,
      'arrivals': 290,
      'bands': [
        {
          'min_seconds': 60,
          'max_seconds': 180,
          'arrivals': 120,
          'p10': -62,
          'p50': -29,
          'p90': 18,
        },
        {
          'min_seconds': 180,
          'max_seconds': 300,
          'arrivals': 90,
          'p10': -66,
          'p50': 0,
          'p90': 62,
        },
        {
          'min_seconds': 300,
          'max_seconds': 600,
          'arrivals': 80,
          'p10': earlyOnPath1 ? -139 : -70,
          'p50': -22,
          'p90': 82,
        },
      ],
    },
  ],
}, routeId: routeId)!;

class _RouteTestStorage extends StorageService {
  VoidCallback? onDestinationSave;

  @override
  Future<void> saveDestinationChoiceProfiles(
    List<DestinationChoiceProfile> profiles,
  ) {
    onDestinationSave?.call();
    return super.saveDestinationChoiceProfiles(profiles);
  }
}

Future<AppController> _controller(_Repository repository) async {
  const build = AppBuildInfo(
    version: '1.0.0',
    buildNumber: '1',
    gitSha: 'test',
    defaultUpdateChannel: AppUpdateChannel.release,
  );
  final client = MockClient((_) async => http.Response('{}', 404));
  final controller = AppController(
    repository: repository,
    storage: _RouteTestStorage(),
    analytics: await AppAnalytics.initialize(),
    buildInfo: build,
    appUpdateService: AppUpdateService(buildInfo: build, client: client),
    appUpdateInstaller: createAppUpdateInstaller(),
    authService: AuthService(),
    accountSyncService: AccountSyncService(client: client),
  );
  await controller.updateDesktopDiscordPresenceEnabled(false);
  // Start with the real first-run defaults: alerts off and no prompt seen.
  await controller.updateKeepScreenAwakeOnRouteDetail(false);
  await controller.updateEnableAds(false);
  return controller;
}

/// Loads the route with the background monitor on and returns what the
/// screen sends it, the trip on screen already among them.
Future<List<Map<Object?, Object?>>> _watchTheTripOnScreen(
  WidgetTester tester,
  _Repository repository, {
  GeolocatorPlatform? location,
  FutureOr<bool> Function(Map<Object?, Object?>)? paused,
  void Function()? onPermissionRequest,
  void Function(bool preservePause)? onStop,
  bool expectSession = true,
  int destination = 8,
}) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.android;
  GeolocatorPlatform.instance = location ?? _BackgroundLocation();
  const channel = MethodChannel('tw.avianjay.taiwanbus.flutter/trip_monitor');
  final sessions = <Map<Object?, Object?>>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
    call,
  ) async {
    if (call.method == 'startOrUpdateTripMonitor') {
      sessions.add((call.arguments as Map)['session'] as Map);
    }
    if (call.method == 'stopTripMonitor') {
      onStop?.call((call.arguments as Map?)?['preservePause'] == true);
    }
    if (call.method == 'isTripMonitorPaused') {
      return paused?.call((call.arguments as Map)['session'] as Map) ?? false;
    }
    if (call.method == 'requestNotificationPermission') {
      onPermissionRequest?.call();
      return false;
    }
    return null;
  });
  addTearDown(() {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      null,
    );
  });
  final controller = AppControllerScope.read(
    tester.element(find.byType(RouteDetailScreen)),
  );
  await controller.updateEnableRouteBackgroundMonitor(true);
  repository.topologyRequests.single.complete(_detail());
  repository.primaryRequests.single.complete(_detail(eta: 300));
  await _frames(tester, 8);
  repository.familyRequests.single.completer.complete(
    repository.familyRequests.single.selected,
  );
  await _frames(tester);
  if (expectSession) {
    expect(sessions.last['boardingStopId'], 3);
    expect(sessions.last['destinationStopId'], destination);
  }
  return sessions;
}

Future<void> _frames(WidgetTester tester, [int count = 5]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _pickTripStop(
  WidgetTester tester,
  String label,
  String name, {
  Finder? within,
}) async {
  final action = find.text(label);
  await tester.tap(
    within == null ? action : find.descendant(of: within, matching: action),
  );
  await _frames(tester);
  final row = find.descendant(
    of: find.byType(BottomSheet),
    matching: find.widgetWithText(ListTile, name),
  );
  await tester.ensureVisible(row);
  await tester.tap(row);
  await _frames(tester, 8);
}

Future<void> _resumeRoute(WidgetTester tester) async {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
  await tester.pump();
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await _frames(tester);
}

Future<
  ({AppController controller, List<String> activities, List<String> calls})
>
_watchIOSTrip(
  WidgetTester tester,
  _Repository repository,
  _IOSAccessProbe location,
  FutureOr<bool> Function() alertsEnabled,
) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
  GeolocatorPlatform.instance = location;
  IOSFlutterLocalNotificationsPlugin.registerWith();
  final messenger = tester.binding.defaultBinaryMessenger;
  final calls = <String>[];
  messenger.setMockMethodCallHandler(_alerts, (call) async {
    calls.add(call.method);
    if (call.method == 'checkPermissions') {
      final granted = await alertsEnabled();
      return {'isEnabled': granted, 'isAlertEnabled': granted};
    }
    return call.method == 'initialize' ? true : null;
  });
  const activity = MethodChannel('tw.avianjay.taiwanbus.flutter/live_activity');
  final activities = <String>[];
  messenger.setMockMethodCallHandler(activity, (call) async {
    activities.add(call.method);
    return call.method == 'startLiveActivity' ? 'test-activity' : true;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(activity, null));
  final controller = AppControllerScope.read(
    tester.element(find.byType(RouteDetailScreen)),
  );
  await controller.updateEnableRouteBackgroundMonitor(true);
  repository.topologyRequests.single.complete(_detail());
  repository.primaryRequests.single.complete(_detail(eta: 300));
  await _frames(tester, 8);
  final family = repository.familyRequests.single;
  family.completer.complete(family.selected);
  await _frames(tester);
  expect(activities, contains('startLiveActivity'));
  expect(location.backgroundStreams, 1);
  return (controller: controller, activities: activities, calls: calls);
}

void _screenTest(
  String name,
  Future<void> Function(WidgetTester, _Repository) body, {
  Locale locale = const Locale('zh', 'TW'),
  int initialFrameCount = 5,
  RouteDetailData? Function()? recentDetail,
  RouteDetailData? Function()? initialTopology,
  int? initialStopId,
  int? initialDestinationStopId,
  bool fromSearch = false,
  Widget? home,
  RouteEtaAccuracy? Function()? etaAccuracy,
}) {
  testWidgets(name, (tester) async {
    SharedPreferences.setMockInitialValues({});
    _notificationAccess(tester, () => true);
    final previousLocation = GeolocatorPlatform.instance;
    GeolocatorPlatform.instance = _NoLocation();
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final repository = _Repository();
    repository.recentDetail = recentDetail?.call();
    repository.etaAccuracy = etaAccuracy?.call();
    final controller = await _controller(repository);
    try {
      await tester.pumpWidget(
        AppControllerScope(
          controller: controller,
          child: MaterialApp(
            locale: locale,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            navigatorObservers: [appRouteObserver],
            home:
                home ??
                RouteDetailScreen(
                  routeKey: 500,
                  provider: BusProvider.tpe,
                  routeIdHint: 'TPE500',
                  routeNameHint: '標題提示',
                  initialPathId: 1,
                  initialStopId: initialStopId,
                  initialDestinationPathId: initialDestinationStopId == null
                      ? null
                      : 1,
                  initialDestinationStopId: initialDestinationStopId,
                  initialTopologyFuture: initialTopology == null
                      ? null
                      : Future<RouteDetailData?>.value(initialTopology()),
                  suppressAutoDestinationSelection: !fromSearch,
                  updateSearchHistoryOnDestinationChange: fromSearch,
                ),
          ),
        ),
      );
      await _frames(tester, initialFrameCount);
      await body(tester, repository);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      repository.finishPending();
      await _frames(tester);
      controller.dispose();
      GeolocatorPlatform.instance = previousLocation;
      debugDefaultTargetPlatformOverride = null;
    }
  });
}

void iosBoardingReplay({
  required bool busFirst,
  bool etaOnly = false,
  bool firstRun = false,
}) {
  _screenTest(
    'home 73 boards at the first supported event, bus first=$busFirst, ETA only=$etaOnly, first use=$firstRun',
    (tester, repository) async {
      tester.view.physicalSize = const Size(480, 1350);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final ride = _BoardingRide(etaOnly: etaOnly);
      GeolocatorPlatform.instance = ride;
      addTearDown(ride.fixes.close);
      if (isSuperAlphaBuild) MapKitHost(tester);
      IOSFlutterLocalNotificationsPlugin.registerWith();
      final messenger = tester.binding.defaultBinaryMessenger;
      var prompted = false;
      messenger.setMockMethodCallHandler(_alerts, (call) async {
        if (call.method == 'requestPermissions') prompted = true;
        if (call.method == 'checkPermissions') {
          return {'isEnabled': true, 'isAlertEnabled': true};
        }
        return true;
      });
      const activity = MethodChannel(
        'tw.avianjay.taiwanbus.flutter/live_activity',
      );
      final payloads = <Map<Object?, Object?>>[];
      var eventSecond = 0;
      int? firstBoardedSecond;
      messenger.setMockMethodCallHandler(activity, (call) async {
        if (call.method == 'startLiveActivity' ||
            call.method == 'updateLiveActivity') {
          payloads.add(call.arguments as Map);
          if (payloads.last['modeLabel'] == '已上車') {
            firstBoardedSecond ??= eventSecond;
          }
        }
        return call.method == 'startLiveActivity' ? 'ride-73' : true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(activity, null));
      final l10n = AppLocalizations.of(tester.element(find.byType(HomeScreen)));
      repository.searchRouteName = '73';
      await tester.tap(find.text(l10n.homeSearchTitle).hitTestable().first);
      await _frames(tester);
      await tester.tap(find.text('7'));
      await tester.pump();
      await tester.tap(find.text('3'));
      await _frames(tester);
      await tester.tap(find.byType(ListTile));
      await _frames(tester);

      Future<void> feed(int second, int? busStop) async {
        eventSecond = second;
        final request = repository.primaryRequests.last;
        expect(request.isCompleted, isFalse);
        request.complete(ride.feed(second, busStop));
        await _frames(tester);
        final family = repository.familyRequests.last;
        if (!family.completer.isCompleted) {
          family.completer.complete(family.selected);
        }
        await _frames(tester);
      }

      repository.topologyRequests.single.complete(
        _detail(name: '73', spacedStops: true),
      );
      await feed(0, 6);
      await tester.tap(find.text('返程'));
      await _frames(tester);
      await _pickTripStop(tester, '上車站：返程站6', '返程站6');
      await _pickTripStop(tester, '選下車站', '返程站9');
      if (!firstRun) {
        // Returning user: the reminder preference is already enabled.
        final controller = AppControllerScope.read(
          tester.element(find.byType(RouteDetailScreen)),
        );
        await controller.updateEnableRouteBackgroundMonitor(true);
      } else {
        await tester.tap(find.byTooltip('開啟背景乘車提醒'));
        await _frames(tester);
        await tester.tap(find.text(l10n.commonEnable));
      }
      await _frames(tester, 8);
      if (!repository.primaryRequests.last.isCompleted) await feed(0, 6);
      expect(prompted, firstRun);
      expect(ride.fixes.hasListener, isTrue);
      expect(payloads.last['modeLabel'], '等待上車');
      expect(payloads.last['displayStopId'], 6);
      expect(payloads.last['vehicleId'], 'TEST-A');

      await tester.tap(find.byTooltip('公車地圖'));
      await _frames(tester, 8);
      expect(find.byType(RouteBusMapSheet), findsOneWidget);
      final before = payloads.length;
      eventSecond = 10;
      ride.fixes.add(ride.fix(10, 160, speed: 16));
      await tester.pump();
      // An already-subscribed fix isn't a reason to publish or poll again.
      expect(payloads, hasLength(before));
      final requestsBefore = repository.primaryRequests.length;
      eventSecond = 16;
      ride.fixes.add(ride.fix(16, 180));
      await tester.pump();
      expect(payloads, hasLength(before));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      try {
        await tester.pump(const Duration(seconds: 16));
        await feed(18, null);
        expect(payloads.last['vehicleId'], 'TEST-F');
        expect(payloads.last['modeLabel'], '等待上車');
        expect(payloads.last['displayStopId'], 6);
        expect(payloads.last['statusText'], contains('5 站'));
        expect(payloads.last['etaSeconds'], inInclusiveRange(370, 420));

        Future<void> arrive() async {
          eventSecond = 30;
          ride.fixes.add(ride.fix(30, 230, speed: busFirst ? -1 : 0));
          await tester.pump();
        }

        await tester.pump(const Duration(seconds: 16));
        if (busFirst) {
          await feed(29, 7);
          expect(payloads.last['modeLabel'], '等待上車');
          await arrive();
        } else {
          await arrive();
          expect(payloads.last['modeLabel'], '等待上車');
          await feed(32, 7);
        }
        expect(repository.primaryRequests, hasLength(requestsBefore + 2));
        final atEvidence = payloads.last;
        // A repeat of the same fix must not be the event that boards us.
        eventSecond = busFirst ? 31 : 33;
        ride.fixes.add(ride.fix(30, 230));
        await tester.pump();
        // This later, fast fix can also convince the old detector. Keep it
        // to distinguish a delayed confirmation from a permanent failure.
        eventSecond = 46;
        ride.fixes.add(ride.fix(46, 690, speed: 15));
        await tester.pump();
        expect(payloads.last['modeLabel'], '已上車');
        expect(firstBoardedSecond, busFirst ? 30 : 32);
        expect(atEvidence['modeLabel'], '已上車');
        expect(atEvidence['ownerActivityId'], 'ride-73');
        expect(atEvidence['vehicleId'], 'TEST-A');
        expect(atEvidence['displayStopId'], 9);
        expect(atEvidence['displayStopName'], '返程站9');
        expect(atEvidence['statusText'], contains('2 站'));
        expect(atEvidence['progressValue'], 2);
        expect(atEvidence['progressTotal'], 4);
        expect(atEvidence['etaSeconds'], inInclusiveRange(130, 180));
        expect(payloads.last['statusText'], contains('1 站'));
        expect(payloads.map((p) => p['alertKind']).nonNulls, [
          'destination_imminent',
          'destination_arriving',
        ]);
      } finally {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
      }
      await feed(18, null);
      await tester.binding.handlePopRoute();
      await _frames(tester, 8);
      expect(find.byType(RouteBusMapSheet), findsNothing);
      expect(payloads.last['modeLabel'], '已上車');
      expect(payloads.last['displayStopId'], 9);
      expect(payloads.last['vehicleId'], 'TEST-A');
      expect(payloads.last['etaSeconds'], isNull);
    },
    home: const HomeScreen(),
  );
}

void main() {
  for (final scenario in [
    (width: 320.0, scale: 1.0, locale: const Locale('zh', 'TW')),
    (width: 360.0, scale: 1.0, locale: const Locale('en')),
    (width: 390.0, scale: 1.0, locale: const Locale('zh', 'TW')),
    (width: 320.0, scale: 1.6, locale: const Locale('en')),
    (width: 360.0, scale: 2.0, locale: const Locale('zh', 'TW')),
  ]) {
    _screenTest(
      'route comparison entry is labelled and usable at $scenario',
      (tester, repository) async {
        tester.view.physicalSize = Size(scenario.width, 720);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = scenario.scale;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        GeolocatorPlatform.instance = _AtFirstStop();
        const trip = MethodChannel(
          'tw.avianjay.taiwanbus.flutter/trip_monitor',
        );
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(
          trip,
          (call) async => call.method == 'isTripMonitorPaused' ? false : null,
        );
        addTearDown(() => messenger.setMockMethodCallHandler(trip, null));
        final navigator = tester.state<NavigatorState>(find.byType(Navigator));
        final controller = AppControllerScope.read(navigator.context);
        await controller.updateEnableRouteBackgroundMonitor(true);
        await controller.addFavoriteItem(
          const FavoriteRoute(
            provider: BusProvider.tpe,
            routeKey: 702,
            routeId: 'TPE702',
            routeName: '702',
          ),
          groupName: 'routes',
        );
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        unawaited(
          navigator.push<void>(
            MaterialPageRoute(
              builder: (_) => const RouteDetailScreen(
                routeKey: 500,
                provider: BusProvider.tpe,
                routeIdHint: 'TPE500',
                initialPathId: 1,
                suppressAutoDestinationSelection: true,
              ),
            ),
          ),
        );
        await _frames(tester);
        final detail = _detail(
          eta: 300,
          name: scenario.scale > 1 ? '285 直達車經過長名稱測試站' : '285',
          nameEn: scenario.scale > 1
              ? '285 Express via a long station name'
              : null,
        );
        repository.topologyRequests.single.complete(detail);
        repository.primaryRequests.single.complete(detail);
        await _frames(tester, 8);
        final family = repository.familyRequests.single;
        family.completer.complete(family.selected);
        await _frames(tester);
        final l10n = AppLocalizations.of(
          tester.element(find.byType(RouteDetailScreen)),
        );
        final button = find.byKey(const ValueKey('route-detail-pk-button'));
        final label = find.descendant(
          of: button,
          matching: find.text(l10n.busPkTitle),
        );
        expect(label, findsOneWidget);
        expect(find.bySemanticsLabel(l10n.busPkButtonTooltip), findsOneWidget);
        expect(find.byType(BackButton), findsOneWidget);
        if (scenario.scale == 1) {
          final title = find.descendant(
            of: find.byType(AppBar),
            matching: find.text('285'),
          );
          expect(
            tester.renderObject<RenderParagraph>(title).didExceedMaxLines,
            isFalse,
          );
        }
        for (final action in [
          button,
          for (final tooltip in [
            l10n.routeMapTitle,
            l10n.routeDetailJumpToNearestStop,
            l10n.routeDetailBackgroundDrawerTitle,
            l10n.routeDetailScheduleTooltip,
          ])
            find
                .ancestor(
                  of: find.byTooltip(tooltip),
                  matching: find.byType(IconButton),
                )
                .first,
        ]) {
          expect(action.hitTestable(), findsOneWidget);
          expect(tester.getSize(action).shortestSide, greaterThanOrEqualTo(48));
        }
        final tabs = find.byType(Tab);
        expect(tabs, findsNWidgets(2));
        expect(
          tester.getRect(button).overlaps(tester.getRect(find.byType(TabBar))),
          isFalse,
        );
        final visibleLabels = find
            .text(l10n.busPkButtonTooltip)
            .evaluate()
            .length;
        final hold = await tester.startGesture(tester.getCenter(button));
        await tester.pump(const Duration(milliseconds: 800));
        expect(
          find.text(l10n.busPkButtonTooltip),
          findsNWidgets(visibleLabels),
        );
        await hold.cancel();
        await _frames(tester);
        expect(find.byType(BottomSheet), findsNothing);
        await tester.tap(tabs.first);
        await _frames(tester);
        expect(tester.widget<TabBar>(find.byType(TabBar)).controller!.index, 0);
        expect(tester.takeException(), isNull);

        if (scenario.width != 390) return;
        Focus.of(tester.element(label)).requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await _frames(tester);
        expect(find.text(l10n.busPkPickerTitle), findsOneWidget);
        navigator.pop();
        await _frames(tester);
        expect(find.byType(BusPkScreen), findsNothing);
        expect(button, findsOneWidget);
        await tester.tap(button);
        await _frames(tester);
        await tester.tap(find.text('702').last);
        await _frames(tester);
        final screen = tester.widget<BusPkScreen>(find.byType(BusPkScreen));
        expect(screen.initialRouteA.routeId, 'TPE500');
        expect(screen.initialRouteB.routeId, 'TPE702');
        expect(screen.initialPathIdA, 0);
        expect(tester.takeException(), isNull);
      },
      locale: scenario.locale,
      home: const SizedBox.shrink(),
    );
  }

  iosBoardingReplay(busFirst: false);
  iosBoardingReplay(busFirst: true);
  iosBoardingReplay(busFirst: true, etaOnly: true);

  _screenTest(
    'iOS teardown ends only its own activity while notification cancel stalls',
    (tester, repository) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final location = _IOSAccessProbe();
      GeolocatorPlatform.instance = location;
      IOSFlutterLocalNotificationsPlugin.registerWith();
      const activity = MethodChannel(
        'tw.avianjay.taiwanbus.flutter/live_activity',
      );
      final messenger = tester.binding.defaultBinaryMessenger;
      final release = Completer<void>();
      var stall = false;
      var starts = 0;
      final ends = <Object?>[];
      messenger.setMockMethodCallHandler(_alerts, (call) async {
        if (call.method == 'checkPermissions') {
          return {'isEnabled': true, 'isAlertEnabled': true};
        }
        if (call.method == 'cancel' && stall) await release.future;
        return call.method == 'initialize' ? true : null;
      });
      messenger.setMockMethodCallHandler(activity, (call) async {
        switch (call.method) {
          case 'startLiveActivity':
            return 'trip-${++starts}';
          case 'updateLiveActivity':
            return true;
          case 'endLiveActivity':
            ends.add(call.arguments);
            // Even a late end reply must not reset the replacement owner.
            if (stall) await release.future;
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(activity, null));
      final controller = AppControllerScope.read(
        tester.element(find.byType(RouteDetailScreen)),
      );
      await controller.updateEnableRouteBackgroundMonitor(true);
      repository.topologyRequests.single.complete(_detail());
      repository.primaryRequests.single.complete(_detail(eta: 300));
      await _frames(tester, 8);
      final family = repository.familyRequests.single;
      family.completer.complete(family.selected);
      await _frames(tester);
      final first = LiveActivityService.activeActivityId;
      expect(first, isNotNull);
      stall = true;
      location.access = LocationPermission.denied;
      await _resumeRoute(tester);
      expect(release.isCompleted, isFalse);
      expect(ends, [
        {'ownerActivityId': first},
      ]);
      expect(LiveActivityService.activeActivityId, isNull);

      // The same route gets a fresh owner before the old cancellation returns.
      location.access = LocationPermission.always;
      await _resumeRoute(tester);
      final next = LiveActivityService.activeActivityId;
      expect(next, isNotNull);
      expect(next, isNot(first));
      stall = false;
      release.complete();
      await _frames(tester);
      expect(LiveActivityService.activeActivityId, next);
      expect(ends, hasLength(1));

      // A late cleanup must not have erased the screen's new owner either.
      await tester.pumpWidget(const SizedBox.shrink());
      await _frames(tester);
      expect(ends, [
        {'ownerActivityId': first},
        {'ownerActivityId': next},
      ]);
      expect(LiveActivityService.activeActivityId, isNull);
    },
    initialStopId: 3,
    initialDestinationStopId: 8,
  );

  _screenTest(
    'PK disabled with the route picker open cannot replace route detail',
    (tester, repository) async {
      final controller = AppControllerScope.read(
        tester.element(find.byType(RouteDetailScreen)),
      );
      repository.topologyRequests.single.complete(_detail());
      repository.primaryRequests.single.complete(_detail(eta: 300));
      await _frames(tester, 8);
      final button = find.byKey(const ValueKey('route-detail-pk-button'));
      await tester.tap(button);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byType(BottomSheet), findsOneWidget);
      await controller.updateFeatureEnabled(AppFeature.busPk, false);
      await _frames(tester);
      expect(find.byType(BottomSheet), findsNothing);
      expect(button, findsNothing);
      expect(find.byType(RouteDetailScreen), findsOneWidget);
      await controller.updateFeatureEnabled(AppFeature.busPk, true);
      await _frames(tester);
      expect(button, findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final scenario in [
    'closed',
    'replaced',
    'failed',
    'empty',
    'missing ID',
    'global stop',
  ]) {
    _screenTest(
      'Live Activity reply after route disposal: $scenario',
      (tester, repository) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        GeolocatorPlatform.instance = _IOSLocation();
        const channel = MethodChannel(
          'tw.avianjay.taiwanbus.flutter/live_activity',
        );
        final pending = Completer<String?>();
        var starts = 0;
        final ends = <Object?>[];
        final messenger = tester.binding.defaultBinaryMessenger;
        const alerts = MethodChannel(
          'dexterous.com/flutter/local_notifications',
        );
        IOSFlutterLocalNotificationsPlugin.registerWith();
        messenger.setMockMethodCallHandler(alerts, (call) async {
          if (call.method == 'checkPermissions') {
            return {'isEnabled': false, 'isAlertEnabled': false};
          }
          return call.method == 'initialize' ? true : null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(alerts, null));
        messenger.setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'startLiveActivity':
              if (call.arguments['routeName'] == 'B') return 'B';
              final number = ++starts;
              final id = await pending.future;
              return id == null ? null : '$id-$number';
            case 'updateLiveActivity':
              return true;
            case 'endLiveActivity':
              ends.add(call.arguments);
          }
          return null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

        final controller = AppControllerScope.read(
          tester.element(find.byType(RouteDetailScreen)),
        );
        await controller.updateEnableRouteBackgroundMonitor(true);
        repository.topologyRequests.single.complete(_detail());
        repository.primaryRequests.single.complete(_detail(eta: 300));
        await _frames(tester, 8);
        expect(starts, greaterThan(0));

        // Dispose the route before iOS has sent back its activity ID.
        await tester.pumpWidget(const SizedBox.shrink());
        final replaced = ['replaced', 'failed', 'empty'].contains(scenario);
        if (scenario == 'global stop') {
          await LiveActivityService.endLiveActivity();
        }
        if (replaced) {
          expect(
            await LiveActivityService.startLiveActivity(
              routeName: 'B',
              pathName: 'Outbound',
              routeKey: 2,
              provider: 'txg',
              pathId: 0,
              state: const LiveActivityDisplayState(stopId: 2, stopName: 'B'),
            ),
            isTrue,
          );
        }
        if (scenario == 'failed') {
          pending.completeError(PlatformException(code: 'startFailed'));
        } else {
          final missing = scenario == 'empty' || scenario == 'missing ID';
          pending.complete(missing ? null : 'A');
        }
        await _frames(tester);
        try {
          expect(LiveActivityService.activeActivityId, replaced ? 'B' : null);
          expect(ends, [
            if (scenario == 'global stop') null,
            // The initial topology and ETA may each trigger their own start.
            if (scenario == 'closed')
              for (var i = 1; i <= starts; i++) {'ownerActivityId': 'A-$i'},
          ]);
        } finally {
          await LiveActivityService.endLiveActivity();
        }
      },
      initialStopId: 1,
      initialDestinationStopId: 8,
    );
  }

  for (final scenario in ['paused', 'revoked', 'restored', 'replaced']) {
    _screenTest(
      'mounted route rejects a late Live Activity start: $scenario',
      (tester, repository) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        final location = _IOSAccessProbe();
        GeolocatorPlatform.instance = location;
        IOSFlutterLocalNotificationsPlugin.registerWith();
        const activity = MethodChannel(
          'tw.avianjay.taiwanbus.flutter/live_activity',
        );
        final messenger = tester.binding.defaultBinaryMessenger;
        final starts = <Completer<String>>[];
        final ends = <Object?>[];
        messenger.setMockMethodCallHandler(_alerts, (call) async {
          if (call.method == 'checkPermissions') {
            return {'isEnabled': true, 'isAlertEnabled': true};
          }
          return call.method == 'initialize' ? true : null;
        });
        messenger.setMockMethodCallHandler(activity, (call) async {
          if (call.method == 'startLiveActivity') {
            final reply = Completer<String>();
            starts.add(reply);
            return reply.future;
          }
          if (call.method == 'endLiveActivity') ends.add(call.arguments);
          return true;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(activity, null));
        final controller = AppControllerScope.read(
          tester.element(find.byType(RouteDetailScreen)),
        );
        await controller.updateEnableRouteBackgroundMonitor(true);
        repository.topologyRequests.single.complete(_detail());
        repository.primaryRequests.single.complete(_detail(eta: 300));
        await _frames(tester, 8);
        final family = repository.familyRequests.single;
        family.completer.complete(family.selected);
        await _frames(tester);
        expect(starts, isNotEmpty);
        if (scenario == 'paused') {
          await tester.tap(find.byTooltip('背景乘車提醒'));
          await _frames(tester);
          await tester.tap(find.text('暫時停止背景乘車提醒'));
          await _frames(tester);
        } else {
          location.access = LocationPermission.denied;
          await _resumeRoute(tester);
        }
        expect(find.byType(RouteDetailScreen), findsOneWidget);
        expect(location.backgroundStreams, 0);
        final oldCount = starts.length;
        final restore = scenario == 'restored' || scenario == 'replaced';
        if (restore) {
          location.access = LocationPermission.always;
          await _resumeRoute(tester);
          expect(starts.length, greaterThan(oldCount));
        }
        Future<void> finishReplacement() async {
          for (var i = oldCount; i < starts.length; i++) {
            starts[i].complete('B-$i');
            await _frames(tester);
          }
        }

        final newerFirst = scenario == 'replaced';
        if (newerFirst) await finishReplacement();
        for (var i = 0; i < oldCount; i++) {
          starts[i].complete('A-$i');
          await _frames(tester);
          expect(
            LiveActivityService.activeActivityId,
            newerFirst ? 'B-${starts.length - 1}' : null,
          );
        }
        if (restore && !newerFirst) await finishReplacement();
        expect(ends, [
          if (!newerFirst)
            for (var i = 0; i < oldCount; i++) {'ownerActivityId': 'A-$i'},
        ]);
        expect(
          LiveActivityService.activeActivityId,
          restore ? 'B-${starts.length - 1}' : null,
        );
      },
      initialStopId: 3,
      initialDestinationStopId: 8,
    );
  }

  _screenTest(
    'iOS confirmed ride coasts but alerts even while a poll is in flight',
    (tester, repository) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final ride = _IosRide();
      GeolocatorPlatform.instance = ride;
      addTearDown(ride.fixes.close);
      IOSFlutterLocalNotificationsPlugin.registerWith();
      const activity = MethodChannel(
        'tw.avianjay.taiwanbus.flutter/live_activity',
      );
      const notifications = MethodChannel(
        'dexterous.com/flutter/local_notifications',
      );
      final messenger = tester.binding.defaultBinaryMessenger;
      final updates = <Map<Object?, Object?>>[];
      var cancellations = 0;
      messenger.setMockMethodCallHandler(notifications, (call) async {
        if (call.method == 'cancel') cancellations++;
        if (call.method == 'checkPermissions') {
          return {'isEnabled': true, 'isAlertEnabled': true};
        }
        return call.method == 'initialize' ? true : null;
      });
      messenger.setMockMethodCallHandler(activity, (call) async {
        if (call.method == 'startLiveActivity') return 'ride';
        if (call.method == 'updateLiveActivity') {
          updates.add(call.arguments as Map);
          return true;
        }
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(activity, null);
        messenger.setMockMethodCallHandler(notifications, null);
      });
      final controller = AppControllerScope.read(
        tester.element(find.byType(RouteDetailScreen)),
      );
      await controller.updateEnableRouteBackgroundMonitor(true);
      Future<void> answerPoll() async {
        repository.primaryRequests.last.complete(
          _detail(eta: 600, withBus: true, spacedStops: true),
        );
        await _frames(tester);
        final family = repository.familyRequests.last;
        family.completer.complete(family.selected);
        await _frames(tester);
      }

      repository.topologyRequests.single.complete(_detail(spacedStops: true));
      await answerPoll();
      expect(ride.fixes.hasListener, isTrue);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      try {
        ride.fixes.add(ride.at(2));
        await tester.pump();
        expect(repository.primaryRequests, hasLength(2));
        await answerPoll();
        expect(updates.last['displayStopId'], 12);
        final published = updates.length;
        final cancelled = cancellations;
        for (var i = 0; i < 10; i++) {
          ride.fixes.add(ride.at(2));
          await tester.pump();
        }
        await tester.pump(const Duration(seconds: 16));
        expect(updates, hasLength(published));
        expect(cancellations, cancelled);
        expect(repository.primaryRequests, hasLength(2));
        await tester.pump(const Duration(seconds: 15));
        expect(repository.primaryRequests, hasLength(3));

        for (final stop in [10, 11, 11]) {
          ride.fixes.add(ride.at(stop));
          await tester.pump();
        }
        expect(updates.skip(published).map((m) => m['alertKind']).nonNulls, [
          'destination_imminent',
          'destination_arriving',
        ]);
        expect(cancellations, cancelled);
        await tester.pump(const Duration(minutes: 1));
        expect(repository.primaryRequests, hasLength(3));
        await answerPoll();
        // The near-stop interval is back to 15 s, not 30 s.
        await tester.pump(const Duration(seconds: 16));
        expect(repository.primaryRequests, hasLength(4));
      } finally {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
      }

      // Completing a stale background fetch must not overwrite the screen.
      final published = updates.length;
      repository.primaryRequests[3].complete(_detail(eta: 5));
      await tester.pump();
      final family = repository.familyRequests.last;
      family.completer.complete(family.selected);
      await _frames(tester);
      expect(updates, hasLength(published));
    },
    initialStopId: 1,
    initialDestinationStopId: 12,
  );

  test('learned destination requires matching path and a later stop', () {
    final stops = _detail().stopsByPath[0]!;
    final matching = DestinationChoiceProfile(
      provider: BusProvider.tpe,
      routeKey: 500,
      departurePathId: 0,
      boardingStopId: 3,
      destinationPathId: 0,
      destinationStopId: 8,
    );

    expect(
      resolveLearnedDestinationStop(
        pathStops: stops,
        pathId: 0,
        boardingStopId: 3,
        choice: matching,
      )?.stopId,
      8,
    );
    expect(
      resolveLearnedDestinationStop(
        pathStops: stops,
        pathId: 1,
        boardingStopId: 3,
        choice: matching,
      ),
      isNull,
    );
    expect(
      resolveLearnedDestinationStop(
        pathStops: stops,
        pathId: 0,
        boardingStopId: 9,
        choice: matching,
      ),
      isNull,
    );
    final earlier = DestinationChoiceProfile(
      provider: BusProvider.tpe,
      routeKey: 500,
      departurePathId: 0,
      boardingStopId: 8,
      destinationPathId: 0,
      destinationStopId: 3,
    );
    expect(
      resolveLearnedDestinationStop(
        pathStops: stops,
        pathId: 0,
        boardingStopId: 8,
        choice: earlier,
      ),
      isNull,
    );
  });

  test('explicit request and manual clear suppress learned destination', () {
    final stops = _detail().stopsByPath[0]!;
    final choice = DestinationChoiceProfile(
      provider: BusProvider.tpe,
      routeKey: 500,
      departurePathId: 0,
      boardingStopId: 3,
      destinationPathId: 0,
      destinationStopId: 8,
    );

    expect(
      resolveLearnedDestinationStop(
        pathStops: stops,
        pathId: 0,
        boardingStopId: 3,
        choice: choice,
        hasExplicitDestinationRequest: true,
      ),
      isNull,
    );
    expect(
      resolveLearnedDestinationStop(
        pathStops: stops,
        pathId: 0,
        boardingStopId: 3,
        choice: choice,
        manualDestinationClearInSession: true,
      ),
      isNull,
    );
  });

  test('a visit is remembered at the stop the rider chose, if any', () {
    int? stopFor({
      int? picked,
      int? opened,
      int? nearest = 9,
      double? nearestDistance = 50,
    }) => usageStopIdFor(
      pickedStopId: picked,
      openedStopId: opened,
      nearestStopId: nearest,
      nearestDistanceMeters: nearestDistance,
    );

    // Opened on stop 3, then stop 7 picked before the visit was counted: 7
    // is what the rider said.
    expect(stopFor(picked: 7, opened: 3), 7);
    // A pick that is also the nearest stop is still a pick, however far.
    expect(stopFor(picked: 9, nearestDistance: 5000), 9);
    // A new launch action replaces an earlier manual pick, so the new
    // opened stop is used rather than the stale picked source.
    expect(stopFor(picked: null, opened: 3), 3);
    // After "use my current location" clears the manual source, the old
    // opened stop is no longer passed in and the nearby candidate wins.
    expect(stopFor(opened: null, nearestDistance: 400), 9);
    expect(stopFor(nearestDistance: 401), isNull);
    expect(stopFor(nearestDistance: null), isNull);
  });

  _screenTest('shows Chinese route, path, and stop names without overflow', (
    tester,
    repository,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    repository.topologyRequests.single.complete(
      _detail(nameEn: 'Test Route With A Long English Name'),
    );
    await _frames(tester);

    expect(find.text('測試路線'), findsOneWidget);
    expect(
      find.text('Test Route With A Long English Name / 測試路線'),
      findsNothing,
    );
    expect(find.text('返程'), findsOneWidget);
    expect(find.text('Inbound / 返程'), findsNothing);
    expect(find.text('返程站1'), findsOneWidget);
    expect(find.text('Inbound Stop 1\n返程站1'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  _screenTest(
    'long path names stay within narrow direction tabs',
    (tester, repository) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      repository.topologyRequests.single.complete(
        _detail(
          pathName: '新民高中（健行路）往超長目的地方向與另一個站牌',
          pathNameEn:
              'Shin-min Senior High School (Jianxing Road) Long Direction Name',
        ),
      );
      await _frames(tester);

      final tabBarRect = tester.getRect(find.byType(TabBar));
      for (final tab in find.byType(Tab).evaluate()) {
        final rect = tester.getRect(find.byWidget(tab.widget));
        expect(rect.left, greaterThanOrEqualTo(tabBarRect.left));
        expect(rect.right, lessThanOrEqualTo(tabBarRect.right));
      }
      final englishLabel = tester.widget<Text>(
        find
            .text(
              'Shin-min Senior High School (Jianxing Road) Long Direction Name',
            )
            .first,
      );
      expect(englishLabel.overflow, TextOverflow.ellipsis);
      final chineseLabel = tester.widget<Text>(
        find.text('新民高中（健行路）往超長目的地方向與另一個站牌').first,
      );
      expect(chineseLabel.overflow, TextOverflow.ellipsis);
      expect(tester.takeException(), isNull);
    },
    locale: const Locale('en'),
  );

  _screenTest(
    'localizes route detail in English at narrow width',
    (tester, repository) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      repository.topologyRequests.single.complete(
        _detail(nameEn: 'Test Route With A Long English Name'),
      );
      await _frames(tester);

      expect(
        find.text('Test Route With A Long English Name / 測試路線'),
        findsOneWidget,
      );
      expect(find.text('返程'), findsOneWidget);
      expect(find.text('Inbound'), findsOneWidget);
      expect(find.text('返程站1'), findsOneWidget);
      expect(find.text('Inbound Stop 1'), findsOneWidget);
      expect(find.byTooltip('Bus map'), findsOneWidget);
      expect(find.text('Get off at…'), findsOneWidget);
      expect(find.text('Get on at…'), findsOneWidget);
      final appBarTitle = tester.widget<Text>(
        find.text('Test Route With A Long English Name / 測試路線'),
      );
      expect(appBarTitle.maxLines, 1);
      expect(appBarTitle.softWrap, isFalse);
      expect(appBarTitle.overflow, TextOverflow.ellipsis);
      expect(
        tester.widget<AppBar>(find.byType(AppBar)).actionsPadding,
        const EdgeInsetsDirectional.only(end: 12),
      );
      expect(tester.takeException(), isNull);
    },
    locale: const Locale('en'),
  );

  _screenTest('keeps stop status controls aligned to the trailing edge', (
    tester,
    repository,
  ) async {
    tester.view.physicalSize = const Size(466, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    repository.topologyRequests.single.complete(_detail(withBus: true));
    await _frames(tester, 10);

    final tile = find.byKey(const ValueKey('route-detail-stop-1-1'));
    final status = find.byKey(
      const ValueKey('route-detail-trailing-status-1-1'),
    );
    expect(tile, findsOneWidget);
    expect(status, findsOneWidget);
    final tileRect = tester.getRect(tile);
    final statusRect = tester.getRect(status);
    expect(statusRect.right, closeTo(tileRect.right - 8, 0.1));
  });

  _screenTest('fades in route stops immediately once data is ready', (
    tester,
    repository,
  ) async {
    expect(repository.primaryRequests, hasLength(1));
    expect(find.byType(ListView), findsNothing);

    repository.topologyRequests.single.complete(_detail());
    await tester.pump();
    await tester.pump();

    final stopsFade = find.byKey(const ValueKey('route-stops-fade'));
    expect(stopsFade, findsOneWidget);
    expect(tester.widget<FadeTransition>(stopsFade).opacity.value, 0);

    await tester.pump(const Duration(milliseconds: 110));
    expect(
      tester.widget<FadeTransition>(stopsFade).opacity.value,
      greaterThan(0),
    );
    expect(tester.widget<FadeTransition>(stopsFade).opacity.value, lessThan(1));

    repository.primaryRequests.single.complete(_detail(eta: 120));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.widget<FadeTransition>(stopsFade).opacity.value, 1);
  }, initialFrameCount: 1);

  _screenTest('caps the initial reveal wait at 500ms', (
    tester,
    repository,
  ) async {
    await tester.pump(const Duration(milliseconds: 500));
    repository.topologyRequests.single.complete(_detail());
    await tester.pump();
    await tester.pump();

    final stopsFade = find.byKey(const ValueKey('route-stops-fade'));
    expect(stopsFade, findsOneWidget);
    expect(tester.widget<FadeTransition>(stopsFade).opacity.value, 1);
  });

  _screenTest(
    'shows a prefetched ETA while the new realtime request is pending',
    (tester, repository) async {
      expect(repository.primaryRequests, hasLength(1));
      expect(find.text('2分'), findsWidgets);
      expect(find.text('載入中'), findsNothing);

      repository.primaryRequests.single.complete(_detail(eta: 60));
      await _frames(tester, 8);
      expect(find.text('1分'), findsWidgets);
    },
    initialTopology: () => _detail(eta: 120, updatedAt: DateTime.now()),
  );

  _screenTest('times the stops from page open once they have faded in', (
    tester,
    repository,
  ) async {
    final lines = <String>[];
    final previousDebugPrint = debugPrint;
    debugPrint = (message, {wrapWidth}) {
      if (message?.startsWith('[route-load]') ?? false) lines.add(message!);
    };
    try {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      repository.topologyRequests.single.complete(_detail());
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 110));
      expect(lines, isEmpty, reason: 'the stops are still fading in');

      await tester.pump(const Duration(milliseconds: 250));
      final stops = RegExp(
        r'^\[route-load\] TPE500 stops: (\d+) ms$',
      ).firstMatch(lines.single);
      expect(stops, isNotNull);
      expect(int.parse(stops!.group(1)!), greaterThanOrEqualTo(40));
    } finally {
      debugPrint = previousDebugPrint;
    }
  }, initialFrameCount: 1);

  _screenTest(
    'times a prefetched ETA when it is shown, apart from the fresh one',
    (tester, repository) async {
      final lines = <String>[];
      final previousDebugPrint = debugPrint;
      debugPrint = (message, {wrapWidth}) {
        if (message?.startsWith('[route-load]') ?? false) lines.add(message!);
      };
      try {
        await _frames(tester, 8);
        expect(lines.map((line) => line.split(':').first), [
          '[route-load] TPE500 stops',
          '[route-load] TPE500 prefetchedEta',
        ]);

        repository.primaryRequests.single.complete(_detail(eta: 60));
        await _frames(tester, 8);
        expect(lines, hasLength(3));
        expect(lines.last, startsWith('[route-load] TPE500 eta: '));
      } finally {
        debugPrint = previousDebugPrint;
      }
    },
    initialFrameCount: 0,
    initialTopology: () => _detail(eta: 120, updatedAt: DateTime.now()),
  );

  for (final cached in [false, true]) {
    final phase = cached ? 'cachedEta' : 'prefetchedEta';
    for (final response in ['pending', 'failed', 'stale', 'eta']) {
      _screenTest(
        'times $phase only if still visible after reveal ($response)',
        (tester, repository) async {
          final lines = <String>[];
          final previousDebugPrint = debugPrint;
          debugPrint = (message, {wrapWidth}) {
            if (message?.startsWith('[route-load]') ?? false) {
              lines.add(message!);
            }
          };
          try {
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 110));
            final fade = find.byKey(const ValueKey('route-stops-fade'));
            final opacity = tester.widget<FadeTransition>(fade).opacity;
            expect(opacity.value, lessThan(1));
            expect(lines, isEmpty);

            if (response != 'pending') {
              repository.primaryRequests.single.complete(
                response == 'stale'
                    ? _detail(
                        eta: 60,
                        updatedAt: DateTime.now().subtract(
                          const Duration(seconds: 91),
                        ),
                      )
                    : _detail(eta: response == 'eta' ? 60 : null),
              );
            }
            await tester.pump();
            await _frames(tester, 8);
            final marks = lines.map((line) => line.split(':').first);
            expect(
              marks,
              unorderedEquals([
                '[route-load] TPE500 stops',
                // A failure before the first visible frame invalidates the
                // preview. Never claim a live ETA milestone for a stale label.
                if (response == 'pending')
                  '[route-load] TPE500 $phase'
                else if (response == 'eta')
                  '[route-load] TPE500 eta'
                else
                  '[route-load] TPE500 failed',
              ]),
            );
            final visible = switch (response) {
              'pending' => '2分',
              'failed' || 'stale' => '資料已過期',
              _ => '1分',
            };
            expect(find.text(visible), findsWidgets);
          } finally {
            debugPrint = previousDebugPrint;
          }
        },
        initialFrameCount: 0,
        recentDetail: cached ? () => _detail(eta: 120) : null,
        initialTopology: cached ? null : () => _detail(eta: 120),
      );
    }
  }

  _screenTest(
    'reopened stops are timed before the pending refresh and only after paint',
    (tester, repository) async {
      final lines = <String>[];
      final phases = <SchedulerPhase>[];
      final oldPrint = debugPrint;
      debugPrint = (line, {wrapWidth}) {
        if (line?.startsWith('[route-load]') ?? false) {
          lines.add(line!);
          phases.add(tester.binding.schedulerPhase);
        }
      };
      try {
        await _frames(tester, 6);
        expect(repository.primaryRequests.single.isCompleted, isFalse);
        expect(find.text('2分'), findsWidgets);
        expect(lines.where((s) => s.contains(' stops:')), hasLength(1));
        expect(phases, everyElement(SchedulerPhase.postFrameCallbacks));
        repository.primaryRequests.single.completeError(StateError('offline'));
        await _frames(tester);
        expect(lines.where((s) => s.contains(' stops:')), hasLength(1));
        expect(lines.where((s) => s.contains(' failed:')), hasLength(1));
        expect(lines.where((s) => s.contains(' eta:')), isEmpty);
      } finally {
        debugPrint = oldPrint;
      }
    },
    initialFrameCount: 0,
    recentDetail: () => _detail(eta: 120),
  );

  _screenTest(
    'reopened preview keeps its source but never charges this page for old network work',
    (tester, repository) async {
      final lines = <String>[];
      final oldPrint = debugPrint;
      debugPrint = (line, {wrapWidth}) {
        if (line?.startsWith('[route-load]') ?? false) lines.add(line!);
      };
      try {
        await _frames(tester, 6);
        final preview = lines.singleWhere((s) => s.contains(' cachedEta:'));
        expect(preview, contains('batch API 481 ms via cache, started at -'));
        repository.primaryRequests.single.complete(
          _detail(eta: 60).withRealtimeFetch(
            RealtimeFetch(
              source: RealtimeFetchSource.route,
              delivery: RealtimeFetchDelivery.shared,
              startedAt: DateTime.now(),
              duration: const Duration(milliseconds: 95),
            ),
          ),
        );
        await _frames(tester);
        final fresh = lines.singleWhere((s) => s.contains(' eta:'));
        expect(fresh, contains('route API 95 ms via shared'));
        expect(fresh, isNot(contains('481 ms via')));
        expect(find.text('1分'), findsWidgets);
      } finally {
        debugPrint = oldPrint;
      }
    },
    initialFrameCount: 0,
    recentDetail: () => _detail(eta: 120).withRealtimeFetch(
      RealtimeFetch(
        source: RealtimeFetchSource.batch,
        delivery: RealtimeFetchDelivery.network,
        startedAt: DateTime.now().subtract(const Duration(seconds: 3)),
        duration: const Duration(milliseconds: 481),
      ),
    ),
  );

  _screenTest(
    'a stale primary snapshot is not timed as a newly visible ETA',
    (tester, repository) async {
      final lines = <String>[];
      final oldPrint = debugPrint;
      debugPrint = (line, {wrapWidth}) {
        if (line?.startsWith('[route-load]') ?? false) lines.add(line!);
      };
      try {
        repository.topologyRequests.single.complete(_detail());
        repository.primaryRequests.single.complete(
          _detail(
            eta: 120,
            updatedAt: DateTime.now().subtract(const Duration(minutes: 5)),
          ),
        );
        await _frames(tester, 8);
        expect(lines.where((s) => s.contains(' stops:')), hasLength(1));
        expect(lines.where((s) => s.contains(' eta:')), isEmpty);
        expect(lines.where((s) => s.contains(' failed:')), hasLength(1));
      } finally {
        debugPrint = oldPrint;
      }
    },
    initialFrameCount: 0,
  );

  for (final retry in [true, false]) {
    _screenTest(
      retry
          ? 'an explicit retry times only the newly visible response'
          : 'a superseded request cannot donate its API duration to a new ETA',
      (tester, repository) async {
        final lines = <String>[];
        final oldPrint = debugPrint;
        debugPrint = (line, {wrapWidth}) {
          if (line?.startsWith('[route-load]') ?? false) lines.add(line!);
        };
        RouteDetailData snapshot(int seconds, int duration) =>
            _detail(eta: seconds).withRealtimeFetch(
              RealtimeFetch(
                source: RealtimeFetchSource.route,
                delivery: RealtimeFetchDelivery.network,
                startedAt: DateTime.now(),
                duration: Duration(milliseconds: duration),
              ),
            );
        try {
          final first = repository.primaryRequests.single;
          if (retry) {
            repository.topologyRequests.single.completeError(
              StateError('offline'),
            );
            first.completeError(StateError('offline'));
            await _frames(tester);
            final l10n = AppLocalizations.of(
              tester.element(find.byType(RouteDetailScreen)),
            );
            await tester.tap(find.text(l10n.commonReload));
            await _frames(tester);
            expect(repository.topologyRequests, hasLength(2));
            repository.topologyRequests.last.complete(_detail());
          } else {
            repository.topologyRequests.single.complete(_detail());
            await _frames(tester);
            await _resumeRoute(tester);
            first.complete(snapshot(120, 527));
          }
          expect(repository.primaryRequests, hasLength(2));
          await _frames(tester);
          expect(lines.where((s) => s.contains(' eta:')), isEmpty);
          expect(
            lines.where((s) => s.contains(' failed:')),
            hasLength(retry ? 1 : 0),
          );
          repository.primaryRequests.last.complete(snapshot(60, 43));
          await _frames(tester);
          expect(
            lines.singleWhere((s) => s.contains(' eta:')),
            contains('route API 43 ms via network'),
          );
          expect(lines.where((s) => s.contains('527 ms via')), isEmpty);
          expect(lines.where((s) => s.contains(' stops:')), hasLength(1));
          expect(repository.primaryRequests, hasLength(2));
          expect(find.text('1分'), findsWidgets);
        } finally {
          debugPrint = oldPrint;
        }
      },
      initialFrameCount: 0,
    );
  }

  _screenTest(
    'reopening a route shows its recent ETA before topology or realtime loads',
    (tester, repository) async {
      expect(repository.topologyRequests, isEmpty);
      expect(repository.primaryRequests, hasLength(1));
      expect(find.text('2分'), findsWidgets);
      expect(find.text('載入中'), findsNothing);

      repository.primaryRequests.single.complete(_detail());
      await _frames(tester, 8);
      expect(find.text('資料已過期'), findsWidgets);
      expect(find.text('2分'), findsNothing);
    },
    recentDetail: () => _detail(eta: 120, updatedAt: DateTime.now()),
  );

  _screenTest('partial ETA is refreshed promptly for the full bus snapshot', (
    tester,
    repository,
  ) async {
    repository.partialRealtime = true;
    repository.topologyRequests.single.complete(_detail());
    repository.primaryRequests.single.complete(_detail(eta: 120));
    await _frames(tester, 8);
    expect(repository.primaryRequests, hasLength(1));

    for (var index = 0; index < 4; index++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(repository.primaryRequests, hasLength(2));
  });

  _screenTest(
    'a delayed Live Activity start keeps its original trip identity',
    (tester, repository) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      GeolocatorPlatform.instance = _IOSLocation();
      const channel = MethodChannel(
        'tw.avianjay.taiwanbus.flutter/live_activity',
      );
      final pendingStart = Completer<String>();
      var originalStarts = 0;
      var replacementStarts = 0;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'startLiveActivity') {
          if (!pendingStart.isCompleted) {
            originalStarts++;
            return pendingStart.future;
          }
          replacementStarts++;
          return 'replacement';
        }
        if (call.method == 'updateLiveActivity') return true;
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final controller = AppControllerScope.read(
        tester.element(find.byType(RouteDetailScreen)),
      );
      await controller.updateEnableRouteBackgroundMonitor(true);
      repository.topologyRequests.single.complete(_detail());
      repository.primaryRequests.single.complete(_detail(eta: 300));
      await _frames(tester, 8);
      expect(originalStarts, greaterThan(0));

      // Complete the first native start after the destination changed the
      // session, while the new choice is still being saved.
      (controller.storage as _RouteTestStorage).onDestinationSave = () {
        pendingStart.complete('original');
      };
      await tester.tap(find.byTooltip('背景乘車提醒'));
      await _frames(tester);
      await _pickTripStop(tester, '選下車站', '返程站5', within: find.byType(Drawer));
      expect(pendingStart.isCompleted, isTrue);
      expect(replacementStarts, 1);
    },
    initialStopId: 1,
  );

  _screenTest(
    'an update rejected after a route replacement is not a user dismissal',
    (tester, repository) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      GeolocatorPlatform.instance = _IOSLocation();
      const channel = MethodChannel(
        'tw.avianjay.taiwanbus.flutter/live_activity',
      );
      final messenger = tester.binding.defaultBinaryMessenger;
      final startB = Completer<String>();
      final lateUpdate = Completer<bool>();
      var routeStarts = 0;
      var pendingUpdates = 0;
      var replacing = false;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'startLiveActivity') {
          if ((call.arguments as Map)['routeName'] == 'B') {
            return startB.future;
          }
          return 'A-${++routeStarts}';
        }
        if (call.method == 'updateLiveActivity') {
          if (replacing) {
            pendingUpdates++;
            return lateUpdate.future;
          }
          return true;
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final controller = AppControllerScope.read(
        tester.element(find.byType(RouteDetailScreen)),
      );
      await controller.updateEnableRouteBackgroundMonitor(true);
      repository.topologyRequests.single.complete(_detail());
      repository.primaryRequests.single.complete(_detail(eta: 300));
      await _frames(tester, 8);
      final initialStarts = routeStarts;
      expect(initialStarts, greaterThan(0));

      // Another owner starts while A still has its final update to deliver.
      replacing = true;
      final other = LiveActivityService.startLiveActivity(
        routeName: 'B',
        pathName: 'Outbound',
        routeKey: 2,
        provider: 'txg',
        pathId: 0,
        state: const LiveActivityDisplayState(stopId: 2, stopName: 'B'),
      );
      final family = repository.familyRequests.single;
      family.completer.complete(family.selected);
      await _frames(tester);
      expect(pendingUpdates, greaterThan(0));
      startB.complete('B');
      expect(await other, isTrue);
      lateUpdate.complete(false);
      await _frames(tester);
      expect(LiveActivityService.activeActivityId, 'B');

      replacing = false;
      await LiveActivityService.endLiveActivity(ownerActivityId: 'B');
      await _resumeRoute(tester);
      repository.primaryRequests.last.complete(_detail(eta: 240));
      await _frames(tester, 8);
      expect(routeStarts, greaterThan(initialStarts));
    },
    initialStopId: 1,
    initialDestinationStopId: 8,
  );

  _screenTest(
    'clearing and refreshing a dismissed trip cannot revive its activity',
    (tester, repository) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      GeolocatorPlatform.instance = _IOSLocation();
      const channel = MethodChannel(
        'tw.avianjay.taiwanbus.flutter/live_activity',
      );
      final messenger = tester.binding.defaultBinaryMessenger;
      var starts = 0;
      var dismissed = false;
      var missingUpdates = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'startLiveActivity') {
          starts++;
          return 'activity-$starts';
        }
        if (call.method == 'updateLiveActivity') {
          if (dismissed) missingUpdates++;
          return !dismissed;
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final controller = AppControllerScope.read(
        tester.element(find.byType(RouteDetailScreen)),
      );
      await controller.updateEnableRouteBackgroundMonitor(true);
      repository.topologyRequests.single.complete(_detail());
      repository.primaryRequests.single.complete(_detail(eta: 300));
      await _frames(tester, 8);
      final initialStarts = starts;
      expect(initialStarts, greaterThan(0));

      // The next platform update reports that the rider dismissed the card.
      dismissed = true;
      final family = repository.familyRequests.single;
      family.completer.complete(family.selected);
      await _frames(tester);
      expect(missingUpdates, greaterThan(0));
      await tester.tap(find.byTooltip('背景乘車提醒'));
      await _frames(tester);
      await tester.tap(
        find.descendant(of: find.byType(Drawer), matching: find.text('清除下車站')),
      );
      await _frames(tester);
      expect(starts, initialStarts);

      await _resumeRoute(tester);
      expect(repository.primaryRequests, hasLength(2));
      repository.primaryRequests.last.complete(_detail(eta: 240));
      await _frames(tester, 8);
      expect(starts, initialStarts);

      // An explicit new destination does start a new trip on the same route.
      dismissed = false;
      await tester.tap(find.byTooltip('背景乘車提醒'));
      await _frames(tester);
      await _pickTripStop(tester, '選下車站', '返程站5', within: find.byType(Drawer));
      expect(starts, initialStarts + 1);
    },
    initialStopId: 1,
    initialDestinationStopId: 8,
  );

  Future<List<MethodCall>> startIosMapTrip(
    WidgetTester tester,
    _Repository repository,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    GeolocatorPlatform.instance = _IOSLocation();
    const channel = MethodChannel(
      'tw.avianjay.taiwanbus.flutter/live_activity',
    );
    final calls = <MethodCall>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    IOSFlutterLocalNotificationsPlugin.registerWith();
    messenger.setMockMethodCallHandler(_alerts, (call) async {
      if (call.method == 'checkPermissions') {
        return {'isEnabled': false, 'isAlertEnabled': false};
      }
      return call.method == 'initialize' ? true : null;
    });
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'startLiveActivity') return 'route-500-activity';
      if (call.method == 'updateLiveActivity') return true;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final controller = AppControllerScope.read(
      tester.element(find.byType(RouteDetailScreen)),
    );
    await controller.updateEnableRouteBackgroundMonitor(true);
    repository.partialRealtime = true;
    repository.topologyRequests.single.complete(_detail());
    repository.primaryRequests.single.complete(_detail(eta: 120));
    await _frames(tester, 8);
    repository.familyRequests.single.completer.complete(
      repository.familyRequests.single.selected,
    );
    await _frames(tester);
    return calls;
  }

  _screenTest('own topmost bus map keeps its Live Activity ETA updating', (
    tester,
    repository,
  ) async {
    final calls = await startIosMapTrip(tester, repository);
    final startCount = calls
        .where((call) => call.method == 'startLiveActivity')
        .length;
    expect(startCount, greaterThan(0));

    await tester.tap(find.byTooltip('公車地圖'));
    await _frames(tester, 8);
    expect(find.byType(RouteBusMapSheet), findsOneWidget);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(repository.primaryRequests, hasLength(2));
    repository.primaryRequests.last.complete(_detail(eta: 60));
    await _frames(tester, 8);
    expect(
      calls.where((call) => call.method == 'updateLiveActivity').last.arguments,
      containsPair('etaSeconds', 60),
    );
    expect(
      calls.where((call) => call.method == 'startLiveActivity'),
      hasLength(startCount),
    );
  });

  for (final surface in ['route', 'own map', 'covered map']) {
    _screenTest('iOS fallback without a GPS fix: $surface', (
      tester,
      repository,
    ) async {
      final calls = await startIosMapTrip(tester, repository);
      if (surface != 'route') {
        await tester.tap(find.byTooltip('公車地圖'));
        await _frames(tester, 8);
        expect(find.byType(RouteBusMapSheet), findsOneWidget);
      }
      if (surface == 'covered map') {
        final context = tester.element(find.byType(RouteBusMapSheet));
        unawaited(
          Navigator.of(context).push<void>(
            MaterialPageRoute<void>(builder: (_) => const Scaffold()),
          ),
        );
        await _frames(tester, 8);
      }

      expect(repository.primaryRequests, hasLength(1));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      try {
        // _IOSLocation has an empty position stream. The fallback is the
        // only way to refresh, and only the topmost owner may run it.
        await tester.pump(const Duration(seconds: 14));
        expect(repository.primaryRequests, hasLength(1));
        await tester.pump(const Duration(seconds: 2));
        final mayPoll = surface != 'covered map';
        expect(repository.primaryRequests, hasLength(mayPoll ? 2 : 1));
        await tester.pump(const Duration(seconds: 31));
        expect(repository.primaryRequests, hasLength(mayPoll ? 2 : 1));
        if (mayPoll) {
          repository.primaryRequests.last.complete(_detail(eta: 60));
          await tester.pump();
          final family = repository.familyRequests.last;
          family.completer.complete(family.selected);
          await tester.pump();
          final updates = calls.where((c) => c.method == 'updateLiveActivity');
          expect(updates.last.arguments, containsPair('etaSeconds', 60));
        }
        expect(
          calls.where((c) => c.method == 'startLiveActivity'),
          hasLength(1),
        );
      } finally {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
      }
    });
  }

  _screenTest('map sheet keeps route and family ETA refreshing while open', (
    tester,
    repository,
  ) async {
    repository.partialRealtime = true;
    repository.topologyRequests.single.complete(_detail());
    repository.primaryRequests.single.complete(_detail(eta: 120));
    await _frames(tester, 8);
    repository.familyRequests.single.completer.complete(
      _detail(eta: 120, family: ['TPE500', 'TPE501']),
    );
    await _frames(tester);

    await tester.tap(find.byTooltip('公車地圖'));
    await _frames(tester, 8);
    final map = find.byType(RouteBusMapSheet);
    expect(map, findsOneWidget);
    StopInfo mapStop() => tester
        .widget<RouteBusMapSheet>(map)
        .liveStopsByPathListenable!
        .value[1]!
        .first;
    expect(mapStop().sec, 120);

    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(repository.primaryRequests, hasLength(2));
    repository.primaryRequests.last.complete(_detail(eta: 600));
    await _frames(tester, 8);
    expect(repository.familyRequests, hasLength(2));
    expect(mapStop().sec, 120);

    repository.familyRequests.last.completer.complete(
      _detail(eta: 60, family: ['TPE500', 'TPE501']),
    );
    await _frames(tester, 8);
    expect(mapStop().sec, 60);
    expect(
      tester
          .widgetList<EtaBadge>(
            find.descendant(of: map, matching: find.byType(EtaBadge)),
          )
          .any((badge) => badge.stop.sec == 60),
      isTrue,
    );

    await _resumeRoute(tester);
    expect(repository.primaryRequests, hasLength(3));
    repository.primaryRequests.last.complete(_detail(eta: 90));
    await _frames(tester, 8);
    repository.familyRequests.last.completer.complete(
      _detail(eta: 90, family: ['TPE500', 'TPE501']),
    );
    await _frames(tester, 8);
    expect(mapStop().sec, 90);
    await tester.binding.handlePopRoute();
    await _frames(tester);
    expect(repository.primaryRequests, hasLength(3));
  });

  _screenTest(
    'shows topology and loading ETA before realtime, then preserves scroll',
    (tester, repository) async {
      expect(find.text('標題提示'), findsOneWidget);
      expect(find.text('正在準備 標題提示 的站牌資訊'), findsNothing);
      expect(repository.topologyRequests, hasLength(1));
      expect(repository.primaryRequests, hasLength(1));

      repository.topologyRequests.single.complete(_detail());
      await _frames(tester);
      expect(find.text('返程站1'), findsOneWidget);
      expect(find.text('載入中'), findsWidgets);
      expect(find.byTooltip('公車地圖'), findsOneWidget);
      await tester.tap(find.text('去程'));
      await _frames(tester);
      expect(find.text('去程站1'), findsOneWidget);

      repository.primaryRequests.single.complete(_detail(eta: 120));
      await _frames(tester, 8);
      expect(find.text('載入中'), findsNothing);
      expect(find.byTooltip('公車地圖'), findsOneWidget);
      expect(find.text('正在載入同路線班次'), findsOneWidget);
      expect(repository.familyRequests, hasLength(1));

      final list = find.byType(ListView).first;
      await tester.drag(list, const Offset(0, -250));
      await _frames(tester);
      final positions = tester
          .stateList<ScrollableState>(find.byType(Scrollable))
          .map((state) => state.position.pixels)
          .toList();
      repository.familyRequests.single.completer.complete(
        _detail(eta: 60, family: ['TPE500', 'TPE501']),
      );
      await _frames(tester);
      expect(
        tester
            .stateList<ScrollableState>(find.byType(Scrollable))
            .map((state) => state.position.pixels)
            .toList(),
        positions,
      );
    },
  );

  _screenTest(
    'refresh keeps family arrivals until the merged update is ready',
    (tester, repository) async {
      repository.topologyRequests.single.complete(_detail());
      repository.primaryRequests.single.complete(_detail(eta: 300));
      await _frames(tester, 8);
      repository.familyRequests.single.completer.complete(
        _detail(eta: 120, family: ['TPE500', 'TPE501'], withBus: true),
      );
      await _frames(tester);

      final controller = AppControllerScope.read(
        tester.element(find.byType(RouteDetailScreen)),
      );
      for (var i = 0; i <= controller.settings.busUpdateTime; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(repository.primaryRequests, hasLength(2));
      repository.primaryRequests.last.complete(_detail(eta: 600));
      await _frames(tester, 8);

      expect(repository.familyRequests, hasLength(2));
      expect(
        repository.familyRequests.last.selected.stopsByPath[1]!.first.sec,
        600,
      );
      var stop = tester.widgetList<EtaBadge>(find.byType(EtaBadge)).first.stop;
      expect(stop.sec, 120);
      expect(stop.buses.map((bus) => bus.id), ['TEST-001']);
      expect(find.text('正在載入同路線班次'), findsNothing);

      repository.familyRequests.last.completer.complete(
        _detail(eta: 240, family: ['TPE500', 'TPE501']),
      );
      await _frames(tester);
      stop = tester.widgetList<EtaBadge>(find.byType(EtaBadge)).first.stop;
      expect(stop.sec, 240);
      expect(stop.buses, isEmpty);
    },
  );

  _screenTest('late family refresh cannot replace a newer snapshot', (
    tester,
    repository,
  ) async {
    repository.topologyRequests.single.complete(_detail());
    repository.primaryRequests.single.complete(_detail(eta: 300));
    await _frames(tester, 8);
    repository.familyRequests.single.completer.complete(
      _detail(eta: 120, family: ['TPE500', 'TPE501']),
    );
    await _frames(tester);

    await _resumeRoute(tester);
    repository.primaryRequests.last.complete(_detail(eta: 600));
    await _frames(tester, 8);
    final oldFamily = repository.familyRequests.last;

    await _resumeRoute(tester);
    repository.primaryRequests.last.complete(_detail(eta: 900));
    await _frames(tester, 8);
    repository.familyRequests.last.completer.complete(
      _detail(eta: 240, family: ['TPE500', 'TPE501']),
    );
    await _frames(tester);
    oldFamily.completer.complete(_detail(eta: 10, name: '過期結果'));
    await _frames(tester);
    expect(
      tester.widgetList<EtaBadge>(find.byType(EtaBadge)).first.stop.sec,
      240,
    );
    expect(find.text('過期結果'), findsNothing);
  });

  _screenTest('family result immediately updates the Android trip monitor', (
    tester,
    repository,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    GeolocatorPlatform.instance = _BackgroundLocation();
    const channel = MethodChannel('tw.avianjay.taiwanbus.flutter/trip_monitor');
    final sessions = <Map<Object?, Object?>>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'startOrUpdateTripMonitor') {
        sessions.add((call.arguments as Map)['session'] as Map);
      }
      if (call.method == 'isTripMonitorPaused') return false;
      return null;
    });
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      );
    });
    final controller = AppControllerScope.read(
      tester.element(find.byType(RouteDetailScreen)),
    );
    await controller.updateEnableRouteBackgroundMonitor(true);
    repository.topologyRequests.single.complete(_detail());
    repository.primaryRequests.single.complete(_detail(eta: 300));
    await _frames(tester, 8);
    expect(sessions, isNotEmpty);

    repository.familyRequests.single.completer.complete(
      _detail(eta: 120, family: ['TPE500', 'TPE501'], withBus: true),
    );
    await _frames(tester);
    expect(repository.primaryRequests, hasLength(1));
    expect(sessions.last['familyRouteIds'], ['TPE500', 'TPE501']);
    var live =
        ((sessions.last['stops'] as List).first as Map)['liveData'] as Map;
    expect(live['eta'], 120);
    expect(live['buses'], [
      {'id': 'TEST-001'},
    ]);

    await _resumeRoute(tester);
    repository.primaryRequests.last.complete(_detail(eta: 600));
    await _frames(tester, 8);
    repository.familyRequests.last.completer.complete(
      _detail(eta: 60, family: ['TPE500', 'TPE501']),
    );
    await _frames(tester);
    live = ((sessions.last['stops'] as List).first as Map)['liveData'] as Map;
    expect(live['eta'], 60);
    expect(live['buses'], isEmpty);
  });

  _screenTest('choosing a stop does not start alerts or ask for location', (
    tester,
    repository,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final location = _LocationProbe(LocationPermission.denied);
    GeolocatorPlatform.instance = location;
    final controller = AppControllerScope.read(
      tester.element(find.byType(RouteDetailScreen)),
    );
    repository.topologyRequests.single.complete(_detail());
    repository.primaryRequests.single.complete(_detail(eta: 300));
    await _frames(tester, 8);
    expect(find.byType(AlertDialog), findsNothing);
    expect(location.requests, 0);

    await tester.tap(find.text('選下車站'));
    await _frames(tester);
    expect(find.textContaining('快到時提醒你'), findsOneWidget);
    Finder row(String name) => find.descendant(
      of: find.byType(BottomSheet),
      matching: find.widgetWithText(ListTile, name),
    );
    expect(tester.widget<ListTile>(row('返程站3')).enabled, isFalse);
    await tester.tap(row('返程站4'));
    await _frames(tester, 8);
    expect(find.text('上車站：返程站3'), findsOneWidget);
    expect(find.text('下車站：返程站4'), findsOneWidget);
    expect(controller.settings.enableRouteBackgroundMonitor, isFalse);
    expect(location.requests, 0);
    expect(location.reads, 0);

    await tester.tap(find.byTooltip('開啟背景乘車提醒'));
    await _frames(tester);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(location.requests, 0);
    await tester.tap(
      find.text(
        AppLocalizations.of(
          tester.element(find.byType(AlertDialog)),
        ).commonNotNow,
      ),
    );
    await _frames(tester);
    expect(controller.settings.enableRouteBackgroundMonitor, isFalse);
    expect(find.text('下車站：返程站4'), findsOneWidget);
    expect(location.requests, 0);
  }, initialStopId: 3);

  _screenTest(
    'Windows riders can inspect, change and clear stops on a narrow screen',
    (tester, repository) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      repository.topologyRequests.single.complete(_detail());
      repository.primaryRequests.single.complete(_detail(eta: 300));
      await _frames(tester, 8);
      expect(find.byTooltip('開啟背景乘車提醒'), findsNothing);
      expect(find.text('上車站：返程站1'), findsOneWidget);
      await tester.tap(find.text('下車站：返程站3'));
      await _frames(tester);
      Finder row(String name) => find.descendant(
        of: find.byType(BottomSheet),
        matching: find.widgetWithText(ListTile, name),
      );
      expect(
        tester.getSemantics(row('返程站3')),
        isSemantics(isSelected: true, hasTapAction: true),
      );
      expect(
        tester.getSemantics(row('返程站1')),
        isSemantics(isEnabled: false, hasTapAction: false),
      );
      expect(find.textContaining('快到時提醒你'), findsNothing);
      await tester.tap(row('返程站2'));
      await _frames(tester, 8);
      await tester.tap(find.text('上車站：返程站1'));
      await _frames(tester);
      expect(tester.widget<ListTile>(row('返程站2')).enabled, isFalse);
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await _frames(tester);
      expect(find.text('下車站：返程站2'), findsOneWidget);
      tester.platformDispatcher.textScaleFactorTestValue = 1.8;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await _frames(tester);
      expect(
        tester.getSemantics(find.text('下車站：返程站2')),
        isSemantics(isButton: true, hasTapAction: true),
      );
      await tester.tap(find.text('下車站：返程站2'));
      await _frames(tester);
      await tester.tap(find.byTooltip('清除下車站'));
      await _frames(tester);
      expect(find.text('選下車站'), findsOneWidget);
      expect(find.text('上車站：返程站1'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    initialStopId: 1,
    initialDestinationStopId: 3,
  );

  for (final (notify, locate) in [
    (false, false),
    (true, false),
    (true, true),
  ]) {
    _screenTest(
      'trip opt-in asks once: notifications $notify, location $locate',
      (tester, repository) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        final location = _LocationProbe(LocationPermission.denied);
        GeolocatorPlatform.instance = locate ? _BackgroundLocation() : location;
        final controller = AppControllerScope.read(
          tester.element(find.byType(RouteDetailScreen)),
        );
        const channel = MethodChannel(
          'tw.avianjay.taiwanbus.flutter/trip_monitor',
        );
        final messenger = tester.binding.defaultBinaryMessenger;
        var notifications = 0;
        final sessions = <Map<Object?, Object?>>[];
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'requestNotificationPermission') {
            notifications++;
            return notify;
          }
          if (call.method == 'startOrUpdateTripMonitor') {
            sessions.add((call.arguments as Map)['session'] as Map);
          }
          if (call.method == 'isTripMonitorPaused') return false;
          return null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        repository.topologyRequests.single.complete(_detail());
        repository.primaryRequests.single.complete(_detail(eta: 300));
        await _frames(tester, 8);
        expect(notifications, 0);
        expect(sessions, isEmpty);
        await tester.tap(find.byTooltip('開啟背景乘車提醒'));
        await _frames(tester);
        final l10n = AppLocalizations.of(
          tester.element(find.byType(AlertDialog)),
        );
        await tester.tap(find.text(l10n.commonEnable));
        await _frames(tester, 8);
        expect(notifications, 1);
        expect(location.requests, notify && !locate ? 1 : 0);
        expect(
          controller.settings.enableRouteBackgroundMonitor,
          notify && locate,
        );
        expect(find.byType(AlertDialog), findsNothing);
        if (notify && locate) {
          expect(sessions.last['pathId'], 1);
          expect(sessions.last['boardingStopId'], 3);
          expect(sessions.last['destinationStopId'], 8);
        } else {
          expect(sessions, isEmpty);
          expect(
            find.text(
              notify
                  ? l10n.routeDetailLocationPermissionRequired
                  : l10n.routeDetailBackgroundNotificationPermission,
            ),
            findsOneWidget,
          );
        }
      },
      initialStopId: 3,
      initialDestinationStopId: 8,
    );
  }

  _screenTest('the map waits for a recenter tap before asking for location', (
    tester,
    repository,
  ) async {
    final location = _LocationProbe(LocationPermission.denied);
    GeolocatorPlatform.instance = location;
    repository.topologyRequests.single.complete(_detail());
    repository.primaryRequests.single.complete(_detail(eta: 120));
    await _frames(tester, 8);
    await tester.tap(find.byTooltip('公車地圖'));
    await _frames(tester, 8);
    expect(location.requests, 0);
    await tester.tap(find.byTooltip('回到你的位置'));
    await _frames(tester, 8);
    expect(location.requests, 1);
    expect(location.reads, 0);
  });

  _screenTest('an unknown permission never triggers a passive position read', (
    tester,
    repository,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final location = _LocationProbe(LocationPermission.unableToDetermine);
    GeolocatorPlatform.instance = location;
    repository.topologyRequests.single.complete(_detail());
    repository.primaryRequests.single.complete(_detail(eta: 120));
    await _frames(tester, 8);
    await tester.tap(find.byTooltip('公車地圖'));
    await _frames(tester, 8);
    expect(location.requests, 0);
    expect(location.reads, 0);
  });

  for (final pause in [true, false]) {
    _screenTest(
      pause
          ? 'iOS resume after a manual pause respects revoked Always access'
          : 'iOS late background response cannot revive a revoked trip',
      (tester, repository) async {
        final location = _IOSAccessProbe();
        final (:controller, :activities, :calls) = await _watchIOSTrip(
          tester,
          repository,
          location,
          () => true,
        );

        Future<void> openDrawer() async {
          await tester.tap(find.byTooltip('背景乘車提醒'));
          await _frames(tester);
        }

        if (pause) {
          await openDrawer();
          await tester.tap(find.text('暫時停止背景乘車提醒'));
          await _frames(tester);
        }
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump(const Duration(seconds: 31));
        if (pause) {
          expect(repository.primaryRequests, hasLength(1));
        } else {
          expect(repository.primaryRequests, hasLength(2));
          repository.primaryRequests.last.complete(_detail(eta: 600));
          await tester.pump();
          expect(repository.familyRequests, hasLength(2));
        }
        location.access = LocationPermission.denied;
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await _frames(tester);
        activities.clear();
        if (pause) {
          await openDrawer();
          await tester.tap(find.text('恢復背景乘車提醒'));
          await _frames(tester);
        } else {
          final pending = repository.familyRequests[1];
          expect(repository.primaryRequests, hasLength(3));
          repository.primaryRequests.last.complete(_detail(eta: 60));
          await _frames(tester);
          final current = repository.familyRequests.last;
          expect(current, isNot(same(pending)));
          current.completer.complete(current.selected);
          await _frames(tester);
          expect(find.text('1分'), findsWidgets);
          pending.completer.complete(pending.selected);
          await _frames(tester);
          expect(find.text('1分'), findsWidgets);
          expect(find.text('10分'), findsNothing);
        }
        expect(activities, isNot(contains('startLiveActivity')));
        expect(activities, isNot(contains('updateLiveActivity')));
        expect(location.backgroundStreams, 0);
        expect(find.text('已恢復背景乘車提醒'), findsNothing);
        await openDrawer();
        final repair = find.widgetWithText(ListTile, '檢查提醒權限');
        expect(repair, findsOneWidget);
        if (pause) {
          // Restoring access alone is not consent to undo a manual pause.
          location.access = LocationPermission.always;
          await _resumeRoute(tester);
          expect(repair, findsNothing);
          expect(location.backgroundStreams, 0);
          expect(activities, isNot(contains('startLiveActivity')));
          expect(activities, isNot(contains('updateLiveActivity')));
          final delayed = Completer<LocationPermission>();
          location.nextAccess = delayed;
          await tester.tap(find.text('恢復背景乘車提醒'));
          await _frames(tester);
          expect(location.nextAccess, isNull);
          await _resumeRoute(tester);
          delayed.complete(LocationPermission.always);
          await _frames(tester);
          expect(location.backgroundStreams, 0);
          await openDrawer();
          await tester.tap(find.text('恢復背景乘車提醒'));
          await _frames(tester);
          expect(location.backgroundStreams, 1);
          expect(
            activities.last,
            anyOf('startLiveActivity', 'updateLiveActivity'),
          );
        }
        expect(controller.settings.enableRouteBackgroundMonitor, isTrue);
        expect(location.requests, 0);
        expect(calls, isNot(contains('requestPermissions')));
        expect(calls, isNot(contains('show')));
      },
      initialStopId: 3,
      initialDestinationStopId: 8,
    );
  }

  _screenTest(
    'iOS always location keeps Live Activity separate from disabled local alerts',
    (tester, repository) async {
      final location = _IOSAccessProbe();
      var enabled = false;
      Completer<bool>? pendingAlert;
      final (:controller, :activities, :calls) = await _watchIOSTrip(
        tester,
        repository,
        location,
        () {
          final held = pendingAlert;
          pendingAlert = null;
          return held?.future ?? enabled;
        },
      );
      await tester.tap(find.byTooltip('背景乘車提醒'));
      await _frames(tester);
      final repair = find.text('檢查提醒權限');
      expect(repair, findsOneWidget);
      expect(calls, contains('checkPermissions'));

      enabled = true;
      await _resumeRoute(tester);
      expect(repair, findsNothing);
      final oldAlert = Completer<bool>();
      pendingAlert = oldAlert;
      await _resumeRoute(tester);
      expect(pendingAlert, isNull);
      enabled = false;
      await _resumeRoute(tester);
      oldAlert.complete(true);
      await _frames(tester);
      expect(repair, findsOneWidget);
      expect(calls, isNot(contains('requestPermissions')));
      expect(calls, isNot(contains('show')));
      expect(activities, isNot(contains('endLiveActivity')));
      expect(controller.settings.enableRouteBackgroundMonitor, isTrue);

      enabled = true;
      await _resumeRoute(tester);
      for (final loss in ['denied', 'foreground only', 'service off']) {
        expect(location.backgroundStreams, 1);
        activities.clear();
        final old = Completer<LocationPermission>();
        location.nextAccess = old;
        await _resumeRoute(tester);
        expect(location.nextAccess, isNull);
        // Settings can revoke background location without touching alerts.
        if (loss == 'service off') {
          location.enabled = false;
        } else {
          location.access = loss == 'denied'
              ? LocationPermission.denied
              : LocationPermission.whileInUse;
        }
        await _resumeRoute(tester);
        expect(repair, findsOneWidget);
        expect(location.backgroundStreams, 0);
        expect(controller.settings.enableRouteBackgroundMonitor, isTrue);

        // A slow, older read must not overwrite the newer decision.
        old.complete(LocationPermission.always);
        await _frames(tester);
        expect(repair, findsOneWidget);
        expect(location.backgroundStreams, 0);
        expect(activities, isNot(contains('startLiveActivity')));
        expect(activities, isNot(contains('updateLiveActivity')));

        location.enabled = true;
        location.access = LocationPermission.always;
        await _resumeRoute(tester);
        expect(repair, findsNothing);
        expect(location.backgroundStreams, 1);
        expect(
          activities.last,
          anyOf('startLiveActivity', 'updateLiveActivity'),
        );
        expect(location.requests, 0);
        expect(calls, isNot(contains('requestPermissions')));
        expect(calls, isNot(contains('show')));
      }
    },
    initialStopId: 3,
    initialDestinationStopId: 8,
  );

  _screenTest(
    'synced alerts check local notification access on open and resume without prompting',
    (tester, repository) async {
      var allowed = false;
      var detached = false;
      var prompts = 0;
      var stops = 0;
      _notificationAccess(tester, () {
        if (detached) throw PlatformException(code: 'unavailable');
        return allowed;
      });
      final sessions = await _watchTheTripOnScreen(
        tester,
        repository,
        expectSession: false,
        onPermissionRequest: () => prompts++,
        onStop: (_) => stops++,
      );
      expect(sessions, isEmpty);
      expect(stops, 0);
      Future<void> checkDrawer({required bool needsPermission}) async {
        await tester.tap(find.byTooltip('背景乘車提醒'));
        await _frames(tester);
        expect(
          find.text('檢查提醒權限'),
          needsPermission ? findsOneWidget : findsNothing,
        );
        tester.state<NavigatorState>(find.byType(Navigator)).pop();
        await _frames(tester);
      }

      await checkDrawer(needsPermission: true);
      allowed = true;
      await _resumeRoute(tester);
      expect(sessions, isNotEmpty);
      await checkDrawer(needsPermission: false);

      // Losing the channel temporarily does not mean the grant was revoked.
      detached = true;
      await _resumeRoute(tester);
      expect(stops, 0);
      detached = false;

      allowed = false;
      final sent = sessions.length;
      await _resumeRoute(tester);
      expect(sessions, hasLength(sent));
      expect(stops, 1);
      await checkDrawer(needsPermission: true);
      await _resumeRoute(tester);
      expect(stops, 1);
      expect(prompts, 0);
    },
    initialStopId: 3,
    initialDestinationStopId: 8,
  );

  _screenTest(
    'an older Android grant cannot restart reminders after a newer denial',
    (tester, repository) async {
      var stops = 0;
      var prompts = 0;
      final sessions = await _watchTheTripOnScreen(
        tester,
        repository,
        onPermissionRequest: () => prompts++,
        onStop: (_) => stops++,
      );
      final old = Completer<bool>();
      var checks = 0;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_alerts, (
        call,
      ) async {
        if (call.method == 'areNotificationsEnabled') {
          checks++;
          if (checks == 1) return await old.future;
          return false;
        }
        if (call.method == 'requestNotificationsPermission') prompts++;
        return null;
      });
      final sent = sessions.length;
      await _resumeRoute(tester);
      expect(checks, 1);
      await _resumeRoute(tester);
      expect(stops, 1);
      old.complete(true);
      await _frames(tester);
      await tester.tap(find.byTooltip('背景乘車提醒'));
      await _frames(tester);
      expect(find.text('檢查提醒權限'), findsOneWidget);
      expect(sessions, hasLength(sent));
      expect(stops, 1);
      expect(prompts, 0);
    },
    initialStopId: 3,
    initialDestinationStopId: 8,
  );

  _screenTest(
    'revoking location stops an active monitor without requesting permissions',
    (tester, repository) async {
      var prompts = 0;
      var stops = 0;
      final sessions = await _watchTheTripOnScreen(
        tester,
        repository,
        onPermissionRequest: () => prompts++,
        onStop: (_) => stops++,
      );
      final sent = sessions.length;
      final denied = _LocationProbe(LocationPermission.denied);
      GeolocatorPlatform.instance = denied;
      await _resumeRoute(tester);
      expect(stops, 1);
      expect(sessions, hasLength(sent));
      expect(denied.requests, 0);
      expect(prompts, 0);
    },
    initialStopId: 3,
    initialDestinationStopId: 8,
  );

  for (final paused in [true, false]) {
    _screenTest(
      'revoking access leaves ${paused ? "a paused trip" : "another route"} alone',
      (tester, repository) async {
        var stops = 0;
        var allowed = true;
        _notificationAccess(tester, () => allowed);
        final sessions = await _watchTheTripOnScreen(
          tester,
          repository,
          paused: (_) => paused,
          onStop: (_) => stops++,
        );
        if (!paused) {
          await tester.tap(find.text('下車站：返程站8'));
          await _frames(tester);
          await AndroidTripMonitor.startOrUpdate(
            const TripMonitorSession(
              providerName: 'txg',
              routeKey: 200,
              routeName: '200',
              pathId: 1,
              pathName: '去程',
              appInForeground: true,
              backgroundLocationAlwaysGranted: true,
              stops: [],
            ),
          );
        }
        final sent = sessions.length;
        allowed = false;
        await _resumeRoute(tester);
        if (!paused) {
          Navigator.of(tester.element(find.byType(BottomSheet))).pop();
          await _frames(tester);
        }
        expect(stops, 0);
        expect(sessions, hasLength(sent));
      },
      initialStopId: 3,
      initialDestinationStopId: 8,
    );
  }

  _screenTest(
    'revoking alerts behind the map stops only the active monitor without a prompt',
    (tester, repository) async {
      var allowed = true;
      var stops = 0;
      var prompts = 0;
      _notificationAccess(tester, () => allowed);
      final sessions = await _watchTheTripOnScreen(
        tester,
        repository,
        onStop: (_) => stops++,
        onPermissionRequest: () => prompts++,
      );
      await tester.tap(find.byTooltip('公車地圖'));
      await _frames(tester, 8);
      final map = find.byType(RouteBusMapSheet);
      expect(map, findsOneWidget);
      final sent = sessions.length;
      allowed = false;
      await _resumeRoute(tester);
      expect(stops, 1);
      expect(sessions, hasLength(sent));
      Navigator.of(tester.element(map)).pop();
      await _frames(tester);
      expect(stops, 1);
      expect(sessions, hasLength(sent));
      await tester.tap(find.byTooltip('背景乘車提醒'));
      await _frames(tester);
      expect(find.text('檢查提醒權限'), findsOneWidget);
      expect(prompts, 0);
    },
    initialStopId: 3,
    initialDestinationStopId: 8,
  );

  _screenTest(
    'revocation preserves a native arrival pause before the screen sees it',
    (tester, repository) async {
      var allowed = true;
      var savedPause = false;
      var awaitingPause = false;
      var stops = 0;
      final pauseReply = Completer<bool>();
      _notificationAccess(tester, () => allowed);
      final sessions = await _watchTheTripOnScreen(
        tester,
        repository,
        paused: (_) {
          if (!savedPause) return false;
          awaitingPause = true;
          return pauseReply.future;
        },
        onStop: (preservePause) {
          stops++;
          if (!preservePause) savedPause = false;
        },
      );
      await tester.tap(find.byTooltip('公車地圖'));
      await _frames(tester, 8);
      final map = find.byType(RouteBusMapSheet);
      expect(map, findsOneWidget);
      final sent = sessions.length;
      // Arrival is recorded by Android, not the covered route screen.
      savedPause = true;
      allowed = false;
      await _resumeRoute(tester);
      expect(awaitingPause, isTrue);
      expect(stops, 1);
      pauseReply.complete(savedPause);
      await _frames(tester);
      expect(savedPause, isTrue);
      allowed = true;
      Navigator.of(tester.element(map)).pop();
      await _frames(tester);
      expect(sessions, hasLength(sent));
    },
    initialStopId: 3,
    initialDestinationStopId: 8,
  );

  _screenTest(
    'granting alerts behind the picker does not start tracking until uncovered',
    (tester, repository) async {
      var allowed = false;
      var prompts = 0;
      _notificationAccess(tester, () => allowed);
      final sessions = await _watchTheTripOnScreen(
        tester,
        repository,
        expectSession: false,
        onPermissionRequest: () => prompts++,
      );
      await tester.tap(find.text('下車站：返程站8'));
      await _frames(tester);
      allowed = true;
      await _resumeRoute(tester);
      expect(sessions, isEmpty);
      Navigator.of(tester.element(find.byType(BottomSheet))).pop();
      await _frames(tester);
      expect(sessions, isNotEmpty);
      expect(prompts, 0);
    },
    initialStopId: 3,
    initialDestinationStopId: 8,
  );

  for (final paused in [false, true]) {
    _screenTest(
      'reselecting the same drop-off never relearns it (paused: $paused)',
      (tester, repository) async {
        final sessions = await _watchTheTripOnScreen(
          tester,
          repository,
          destination: 4,
          paused: (session) => paused && session['tripSessionId'] == null,
        );
        final controller = AppControllerScope.read(
          tester.element(find.byType(RouteDetailScreen)),
        );
        Future<void> select(int stopId) async {
          await tester.tap(find.text('下車站：返程站4'));
          await _frames(tester);
          final row = find.descendant(
            of: find.byType(BottomSheet),
            matching: find.widgetWithText(ListTile, '返程站$stopId'),
          );
          await tester.ensureVisible(row);
          await tester.tap(row);
          await _frames(tester, 8);
        }

        final sent = sessions.length;
        await select(4);
        expect(controller.destinationChoiceProfiles, isEmpty);
        expect(sessions.last['destinationStopId'], 4);
        if (paused) {
          expect(sessions.length, greaterThan(sent));
          expect(sessions.last['tripSessionId'], isNotNull);
        } else {
          expect(sessions.last['tripSessionId'], isNull);
        }
        await select(5);
        final learned = controller.destinationChoiceProfiles.single;
        expect(learned.destinationStopId, 5);
        expect(learned.selectionTimestampsMs, hasLength(1));
      },
      initialStopId: 3,
      initialDestinationStopId: 4,
    );
  }

  _screenTest(
    'confirming a learned drop-off completes a recent search exactly once',
    (tester, repository) async {
      final controller = AppControllerScope.read(
        tester.element(find.byType(RouteDetailScreen)),
      );
      for (var i = 1; i <= 3; i++) {
        await controller.recordDestinationChoice(
          provider: BusProvider.tpe,
          routeKey: 500,
          departurePathId: 1,
          boardingStopId: 1,
          destinationPathId: 1,
          destinationStopId: 4,
          destinationStopName: '返程站4',
          selectedAt: DateTime.now().subtract(Duration(days: i)),
        );
      }
      await controller.addHistoryEntry(
        _detail().route,
        provider: BusProvider.tpe,
        pathId: 1,
      );
      final original = controller.history.single;
      final sessions = await _watchTheTripOnScreen(
        tester,
        repository,
        location: _AtFirstStop(),
        expectSession: false,
      );
      expect(sessions.last['destinationStopId'], 4);
      expect(controller.history.single.destinationStopId, isNull);
      Future<void> confirm() async {
        await tester.tap(find.text('下車站：返程站4'));
        await _frames(tester);
        final row = find.descendant(
          of: find.byType(BottomSheet),
          matching: find.widgetWithText(ListTile, '返程站4'),
        );
        await tester.ensureVisible(row);
        await tester.tap(row);
        await _frames(tester, 8);
      }

      await confirm();
      final confirmed = controller.history.single;
      expect(confirmed.boardingStopId, 1);
      expect(confirmed.destinationPathId, 1);
      expect(confirmed.destinationStopId, 4);
      expect(confirmed.timestampMs, original.timestampMs);
      await confirm();
      expect(controller.history.single, same(confirmed));
      expect(
        controller.destinationChoiceProfiles.single.selectionTimestampsMs,
        hasLength(3),
      );
      expect(sessions.last['tripSessionId'], isNull);
    },
    fromSearch: true,
  );

  _screenTest(
    'home search reopens the confirmed drop-off after switching direction',
    (tester, repository) async {
      final l10n = AppLocalizations.of(tester.element(find.byType(HomeScreen)));
      await tester.tap(find.text(l10n.homeSearchTitle).hitTestable().first);
      await _frames(tester);
      final controller = AppControllerScope.read(
        tester.element(find.byType(SearchScreen)),
      );
      for (var i = 1; i <= 3; i++) {
        await controller.recordDestinationChoice(
          provider: BusProvider.tpe,
          routeKey: 500,
          departurePathId: 1,
          boardingStopId: 1,
          destinationPathId: 1,
          destinationStopId: 4,
          destinationStopName: '返程站4',
          selectedAt: DateTime.now().subtract(Duration(days: i)),
        );
      }

      await tester.enterText(find.byType(TextField), '500');
      await _frames(tester);
      await tester.tap(find.byType(ListTile));
      await _frames(tester);
      repository.topologyRequests.single.complete(_detail(name: '500'));
      repository.primaryRequests.single.complete(
        _detail(name: '500', eta: 120),
      );
      await _frames(tester, 8);
      final original = controller.history.single;
      expect(original.pathId, 0);
      expect(original.destinationStopId, isNull);
      await tester.tap(find.text('返程'));
      await _frames(tester);

      await _pickTripStop(tester, '選上車站', '返程站1');
      expect(controller.history.single.destinationStopId, isNull);
      await _pickTripStop(tester, '下車站：返程站4', '返程站4');
      final confirmed = controller.history.single;
      expect(confirmed.pathId, 1);
      expect(confirmed.pathName, '返程');
      expect(confirmed.boardingStopId, 1);
      expect(confirmed.destinationPathId, 1);
      expect(confirmed.destinationStopId, 4);
      expect(confirmed.timestampMs, original.timestampMs);
      expect(
        controller.destinationChoiceProfiles.single.selectionTimestampsMs,
        hasLength(3),
      );

      await tester.binding.handlePopRoute();
      await _frames(tester);
      await tester.enterText(find.byType(TextField), '');
      await _frames(tester);
      await tester.tap(find.byIcon(Icons.history_rounded));
      await _frames(tester);
      final reopened = tester.widget<RouteDetailScreen>(
        find.byType(RouteDetailScreen),
      );
      expect(reopened.initialPathId, 1);
      expect(reopened.initialStopId, 1);
      expect(reopened.initialDestinationPathId, 1);
      expect(reopened.initialDestinationStopId, 4);
    },
    home: const HomeScreen(),
  );

  _screenTest(
    'a newer reverse search does not block editing the original trip',
    (tester, repository) async {
      final controller = AppControllerScope.read(
        tester.element(find.byType(SearchScreen)),
      );
      for (final path in [0, 1]) {
        await controller.addHistoryEntry(
          _detail(name: '500').route,
          provider: BusProvider.tpe,
          pathId: path,
        );
      }
      await _frames(tester);
      final newer = controller.history.first;
      final original = controller.history.last;
      await tester.tap(find.byIcon(Icons.history_rounded).last);
      await _frames(tester);
      repository.topologyRequests.single.complete(_detail(name: '500'));
      repository.primaryRequests.single.complete(
        _detail(name: '500', eta: 120),
      );
      await _frames(tester, 8);

      await tester.tap(find.text('返程'));
      await _frames(tester);
      await _pickTripStop(tester, '選上車站', '返程站1');
      await _pickTripStop(tester, '選下車站', '返程站4');
      expect(controller.history, [newer, original]);

      await tester.tap(find.text('去程'));
      await _frames(tester);
      await _pickTripStop(tester, '下車站：去程站4', '去程站5');
      expect(controller.history.first, same(newer));
      expect(controller.history.last.timestampMs, original.timestampMs);
      expect(controller.history.last.pathId, 0);
      expect(controller.history.last.destinationStopId, 5);
      expect(
        (await controller.storage.loadHistory()).last.destinationStopId,
        5,
      );
    },
    home: const SearchScreen(),
  );

  _screenTest(
    'clearing manual boarding never reuses the nearest drop-off as boarding',
    (tester, repository) async {
      final sessions = await _watchTheTripOnScreen(
        tester,
        repository,
        location: _AtFirstStop(),
        destination: 1,
      );
      expect(sessions.last['initialLatitude'], 25);
      await tester.tap(find.text('上車站：返程站3'));
      await _frames(tester);
      await tester.tap(find.byTooltip('清除手動上車站'));
      await _frames(tester, 8);
      expect(find.text('上車站：返程站1'), findsNothing);
      expect(find.text('選上車站'), findsOneWidget);
      expect(find.text('下車站：返程站1'), findsOneWidget);
      expect(sessions.last['boardingStopId'], isNull);
      expect(sessions.last['destinationStopId'], 1);
    },
    initialStopId: 3,
    initialDestinationStopId: 1,
  );

  _screenTest(
    'a launch with identical stops preserves only the requested drop-off',
    (tester, repository) async {
      final sessions = await _watchTheTripOnScreen(
        tester,
        repository,
        expectSession: false,
      );
      expect(find.text('選上車站'), findsOneWidget);
      expect(find.text('下車站：返程站3'), findsOneWidget);
      expect(sessions.last['boardingStopId'], isNull);
      expect(sessions.last['destinationStopId'], 3);
    },
    initialStopId: 3,
    initialDestinationStopId: 3,
  );

  _screenTest('choosing a destination restarts a monitor paused without one', (
    tester,
    repository,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    GeolocatorPlatform.instance = _BackgroundLocation();
    const channel = MethodChannel('tw.avianjay.taiwanbus.flutter/trip_monitor');
    final sessions = <Map<Object?, Object?>>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      final session = (call.arguments as Map?)?['session'] as Map?;
      if (call.method == 'startOrUpdateTripMonitor') sessions.add(session!);
      // The service paused the trip that had no destination, as it does once
      // it has detected boarding and asked where the rider gets off.
      if (call.method == 'isTripMonitorPaused') {
        return session!['destinationStopId'] == null;
      }
      return null;
    });
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      );
    });
    final controller = AppControllerScope.read(
      tester.element(find.byType(RouteDetailScreen)),
    );
    await controller.updateEnableRouteBackgroundMonitor(true);
    repository.topologyRequests.single.complete(_detail());
    repository.primaryRequests.single.complete(_detail(eta: 300));
    await _frames(tester, 8);
    repository.familyRequests.single.completer.complete(
      repository.familyRequests.single.selected,
    );
    await _frames(tester);
    expect(sessions, isNotEmpty);
    final sentWhilePaused = sessions.length;

    await tester.tap(find.byTooltip('背景乘車提醒'));
    await _frames(tester);
    await tester.tap(
      find.descendant(of: find.byType(Drawer), matching: find.text('選下車站')),
    );
    await _frames(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('返程站5'),
      ),
    );
    await _frames(tester, 8);

    expect(sessions.length, greaterThan(sentWhilePaused));
    expect(sessions.last['destinationStopId'], 5);
  });

  _screenTest(
    'a visit is remembered at the boarding stop picked, not the one opened on',
    (tester, repository) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      GeolocatorPlatform.instance = _BackgroundLocation();
      const channel = MethodChannel(
        'tw.avianjay.taiwanbus.flutter/trip_monitor',
      );
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (call) async => call.method == 'isTripMonitorPaused' ? false : null,
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        );
      });
      final controller = AppControllerScope.read(
        tester.element(find.byType(RouteDetailScreen)),
      );
      await controller.updateEnableRouteBackgroundMonitor(true);
      repository.topologyRequests.single.complete(_detail());
      repository.primaryRequests.single.complete(_detail(eta: 300));
      await _frames(tester, 8);
      repository.familyRequests.single.completer.complete(
        repository.familyRequests.single.selected,
      );
      await _frames(tester);

      // Opened on stop 3; stop 5 chosen before the visit is counted.
      await tester.tap(find.byTooltip('背景乘車提醒'));
      await _frames(tester);
      await tester.tap(find.text('變更上車站'));
      await _frames(tester);
      await tester.tap(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text('返程站5'),
        ),
      );
      await _frames(tester, 8);
      await tester.pump(const Duration(seconds: 10));
      await _frames(tester, 8);

      final visit = controller.routeUsageProfiles.single.visits.single;
      expect(visit.stopId, 5);
    },
    initialStopId: 3,
  );

  _screenTest(
    'returning to the current location does not restore the opened stop',
    (tester, repository) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      GeolocatorPlatform.instance = _BackgroundLocation();
      const channel = MethodChannel(
        'tw.avianjay.taiwanbus.flutter/trip_monitor',
      );
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (call) async => call.method == 'isTripMonitorPaused' ? false : null,
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        );
      });
      final controller = AppControllerScope.read(
        tester.element(find.byType(RouteDetailScreen)),
      );
      await controller.updateEnableRouteBackgroundMonitor(true);
      repository.topologyRequests.single.complete(_detail());
      repository.primaryRequests.single.complete(_detail(eta: 300));
      await _frames(tester, 8);
      repository.familyRequests.single.completer.complete(
        repository.familyRequests.single.selected,
      );
      await _frames(tester);

      await tester.tap(find.byTooltip('背景乘車提醒'));
      await _frames(tester);
      await tester.tap(find.text('變更上車站'));
      await _frames(tester);
      await tester.tap(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text('返程站5'),
        ),
      );
      await _frames(tester, 8);

      await tester.tap(find.byTooltip('背景乘車提醒'));
      await _frames(tester);
      await tester.tap(find.text('清除手動上車站'));
      await _frames(tester, 8);
      await tester.pump(const Duration(seconds: 10));
      await _frames(tester, 8);

      final visit = controller.routeUsageProfiles.single.visits.single;
      expect(visit.stopId, isNull);
    },
    initialStopId: 3,
  );

  _screenTest('a boarding-only launch replaces an earlier manual choice', (
    tester,
    repository,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    GeolocatorPlatform.instance = _BackgroundLocation();
    const channel = MethodChannel('tw.avianjay.taiwanbus.flutter/trip_monitor');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'isTripMonitorPaused' ? false : null,
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      );
    });
    final controller = AppControllerScope.read(
      tester.element(find.byType(RouteDetailScreen)),
    );
    await controller.updateEnableRouteBackgroundMonitor(true);
    repository.topologyRequests.single.complete(_detail());
    repository.primaryRequests.single.complete(_detail(eta: 300));
    await _frames(tester, 8);
    repository.familyRequests.single.completer.complete(
      repository.familyRequests.single.selected,
    );
    await _frames(tester);

    await tester.tap(find.byTooltip('背景乘車提醒'));
    await _frames(tester);
    await tester.tap(find.text('變更上車站'));
    await _frames(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('返程站5'),
      ),
    );
    await _frames(tester, 8);

    expect(
      await RouteDetailLaunchBridge.instance.tryHandle(
        const AppLaunchAction(
          target: AppLaunchTarget.routeDetail,
          provider: BusProvider.tpe,
          routeKey: 500,
          pathId: 1,
          stopId: 3,
        ),
      ),
      isTrue,
    );
    await _frames(tester, 8);
    await tester.pump(const Duration(seconds: 10));
    await _frames(tester, 8);

    final visit = controller.routeUsageProfiles.single.visits.single;
    expect(visit.stopId, 3);
  }, initialStopId: 3);

  _screenTest(
    "a tap on the trip's own notification leaves the trip as it is",
    (tester, repository) async {
      final sessions = await _watchTheTripOnScreen(tester, repository);
      final sentBeforeTap = sessions.length;

      // What the trip's notifications open the route with: its boarding stop
      // and its destination, each in its own place.
      expect(
        await RouteDetailLaunchBridge.instance.tryHandle(
          const AppLaunchAction(
            target: AppLaunchTarget.routeDetail,
            provider: BusProvider.tpe,
            routeKey: 500,
            pathId: 1,
            stopId: 3,
            destinationPathId: 1,
            destinationStopId: 8,
          ),
        ),
        isTrue,
      );
      await _frames(tester, 8);

      expect(
        sessions.skip(sentBeforeTap),
        isEmpty,
        reason: 'the trip is the one being watched; nothing to start over',
      );
      await tester.tap(find.byTooltip('背景乘車提醒'));
      await _frames(tester);
      expect(find.text('目前站點：返程站3'), findsOneWidget);
      expect(find.text('目前站點：返程站8'), findsOneWidget);
    },
    initialStopId: 3,
    initialDestinationStopId: 8,
  );

  _screenTest(
    "a tap on the trip's own notification still brings its stop into view",
    (tester, repository) async {
      final sessions = await _watchTheTripOnScreen(tester, repository);
      final sentBeforeTap = sessions.length;
      final stop = find.text('返程站3').hitTestable();
      expect(stop, findsOneWidget);
      await tester.drag(find.byType(Scrollable).last, const Offset(0, -2000));
      await _frames(tester);
      expect(stop, findsNothing);

      expect(
        await RouteDetailLaunchBridge.instance.tryHandle(
          const AppLaunchAction(
            target: AppLaunchTarget.routeDetail,
            provider: BusProvider.tpe,
            routeKey: 500,
            pathId: 1,
            stopId: 3,
            destinationPathId: 1,
            destinationStopId: 8,
          ),
        ),
        isTrue,
      );
      await _frames(tester, 8);

      expect(stop, findsOneWidget);
      expect(sessions.skip(sentBeforeTap), isEmpty);
    },
    initialStopId: 3,
    initialDestinationStopId: 8,
  );

  _screenTest(
    'a launch naming the destination in the other direction switches to it',
    (tester, repository) async {
      final sessions = await _watchTheTripOnScreen(tester, repository);
      final sentBeforeTap = sessions.length;

      // A route favorite names only its destination. Stop 8 is called at in
      // both directions; this one is the outbound one. Switching direction
      // waits for frames, so the launch is awaited once they have run.
      final handled = RouteDetailLaunchBridge.instance.tryHandle(
        const AppLaunchAction(
          target: AppLaunchTarget.routeDetail,
          provider: BusProvider.tpe,
          routeKey: 500,
          destinationPathId: 0,
          destinationStopId: 8,
        ),
      );
      await _frames(tester, 12);
      expect(await handled, isTrue);
      await _frames(tester);

      expect(sessions.skip(sentBeforeTap), isNotEmpty);
      expect(sessions.last['pathId'], 0);
      expect(sessions.last['destinationStopId'], 8);
    },
    initialStopId: 3,
    initialDestinationStopId: 8,
  );

  _screenTest('a new refresh rejects late family results', (
    tester,
    repository,
  ) async {
    repository.topologyRequests.single.complete(_detail());
    repository.primaryRequests.single.complete(_detail(eta: 120));
    await _frames(tester, 8);
    expect(repository.familyRequests, hasLength(1));

    await _resumeRoute(tester);
    expect(repository.primaryRequests, hasLength(2));
    repository.familyRequests.first.completer.complete(
      _detail(eta: 10, name: '過期結果'),
    );
    repository.primaryRequests.last.complete(_detail(eta: 90));
    await _frames(tester, 8);
    expect(repository.familyRequests, hasLength(2));
    repository.familyRequests.last.completer.complete(
      repository.familyRequests.last.selected,
    );
    await _frames(tester);
    expect(find.text('過期結果'), findsNothing);
    expect(find.byTooltip('公車地圖'), findsOneWidget);
  });

  _screenTest(
    'failed realtime keeps the last known values even when older than 90 seconds',
    (tester, repository) async {
      final recent = DateTime.now().subtract(const Duration(seconds: 30));
      repository.topologyRequests.single.complete(_detail());
      repository.primaryRequests.single.complete(
        _detail(eta: 120, updatedAt: recent),
      );
      await _frames(tester, 8);
      repository.familyRequests.single.completer.complete(
        repository.familyRequests.single.selected,
      );
      await _frames(tester);

      await _resumeRoute(tester);
      repository.primaryRequests.last.complete(_detail());
      await _frames(tester, 8);
      var latestFamily = repository.familyRequests.last;
      latestFamily.completer.complete(latestFamily.selected);
      await _frames(tester);
      var stop = tester.widgetList<EtaBadge>(find.byType(EtaBadge)).first.stop;
      expect(stop.sec, 120);
      expect(stop.t, recent.toIso8601String());
      // A refresh failure is not a new observation, even under 90 seconds.
      expect(isStopRealtimeStale(stop), isTrue);
      expect(find.text('資料已過期'), findsWidgets);

      final stale = DateTime.now().subtract(const Duration(seconds: 91));
      await _resumeRoute(tester);
      repository.primaryRequests.last.complete(
        _detail(eta: 120, updatedAt: stale),
      );
      await _frames(tester, 8);
      latestFamily = repository.familyRequests.last;
      latestFamily.completer.complete(latestFamily.selected);
      await _frames(tester);

      await _resumeRoute(tester);
      repository.primaryRequests.last.complete(_detail());
      await _frames(tester, 8);
      latestFamily = repository.familyRequests.last;
      latestFamily.completer.complete(latestFamily.selected);
      await _frames(tester);
      stop = tester.widgetList<EtaBadge>(find.byType(EtaBadge)).first.stop;
      expect(stop.sec, 120);
      expect(stop.t, stale.toIso8601String());
    },
  );

  _screenTest(
    'Taipei 652 transfers to the colocated New Taipei Blue 1 direction',
    (tester, repository) async {
      final detail = _detail(routeId: 'TPE108440', name: '652', pathName: '新莊');
      const stop = StopInfo(
        routeKey: 500,
        pathId: 1,
        stopId: 23155,
        rawStopId: '23155',
        stopName: '臺北車站(忠孝)',
        sequence: 29,
        lat: 25.0474098159326,
        lon: 121.513985270577,
      );
      detail.stopsByPath[1]![0] = stop;
      NearbyStopResult blueOne({required bool opposite}) {
        final path = opposite ? 0 : 1;
        final id = opposite ? 171624 : 171626;
        return NearbyStopResult(
          route: RouteSummary.fromMap({
            'provider': 'nwt',
            'route_id': 'NWT158507',
            'route_key': 158507,
            'route_name': '藍1',
            'description': opposite ? '臺北車站' : '蘆洲',
          }),
          stop: StopInfo(
            routeKey: 158507,
            pathId: path,
            stopId: id,
            rawStopId: id.toString(),
            stopName: stop.stopName,
            sequence: opposite ? 34 : 2,
            lat: opposite ? 25.0465635496954 : stop.lat,
            lon: opposite ? 121.515689438859 : stop.lon,
          ),
          distanceMeters: opposite ? 195.99 : 0,
        );
      }

      repository.nearbyStops = [
        NearbyStopResult(route: detail.route, stop: stop, distanceMeters: 0),
        blueOne(opposite: true),
        blueOne(opposite: false),
      ];
      repository.topologyRequests.single.complete(detail);
      await _frames(tester, 10);
      repository.primaryRequests.single.complete(detail);
      await _frames(tester);
      expect(repository.nearbyRequests, isEmpty);
      await tester.tap(find.byKey(const ValueKey('route-detail-stop-1-23155')));
      await _frames(tester);
      expect(find.text('往 蘆洲'), findsOneWidget);
      expect(find.text('往 臺北車站'), findsNothing);
      expect(repository.nearbyRequests, [
        (BusProvider.tpe, stop.lat, stop.lon),
        (BusProvider.nwt, stop.lat, stop.lon),
      ]);
      final target = find.text('藍1');
      await tester.ensureVisible(target);
      await tester.tap(target);
      await _frames(tester);
      final route = tester.widget<RouteDetailScreen>(
        find.byType(RouteDetailScreen),
      );
      expect(route.provider, BusProvider.nwt);
      expect(route.routeIdHint, 'NWT158507');
      expect(route.initialPathId, 1);
      expect(route.initialStopId, 171626);
      expect(route.suppressAutoDestinationSelection, isTrue);
    },
  );

  _screenTest(
    'stop dialog can retry failed bus transfers instead of showing no routes',
    (tester, repository) async {
      final detail = _detail();
      repository.nearbyError = TimeoutException('test bus API failure');
      repository.topologyRequests.single.complete(detail);
      await _frames(tester, 10);
      repository.primaryRequests.single.complete(detail);
      await _frames(tester);

      await tester.tap(find.byKey(const ValueKey('route-detail-stop-1-1')));
      await _frames(tester);
      final retry = find.byKey(const ValueKey('retry-nearby-bus-transfers'));
      final l10n = AppLocalizations.of(tester.element(retry));
      expect(retry, findsOneWidget);
      expect(find.text(l10n.errorTimeout), findsOneWidget);
      expect(find.text(l10n.transferEmpty), findsNothing);
      expect(repository.nearbyRequests.map((r) => r.$1), [
        BusProvider.tpe,
        BusProvider.nwt,
      ]);

      repository.nearbyError = null;
      await tester.ensureVisible(retry);
      await tester.tap(retry);
      await _frames(tester);
      expect(retry, findsNothing);
      expect(find.text(l10n.errorTimeout), findsNothing);
      expect(repository.nearbyRequests.map((r) => r.$1), [
        BusProvider.tpe,
        BusProvider.nwt,
        BusProvider.tpe,
        BusProvider.nwt,
      ]);
    },
  );

  _screenTest(
    'shows transfers in the stop dialog and opens the selected route and stop',
    (tester, repository) async {
      repository.pendingNewTaipei = Completer<List<NearbyStopResult>>();
      final detail = _detail();
      final stop = detail.stopsByPath[1]!.first;
      repository.nearbyStops = [
        NearbyStopResult(route: detail.route, stop: stop, distanceMeters: 0),
        const NearbyStopResult(
          route: RouteSummary(
            sourceProvider: 'TPE',
            hashMd5: '',
            routeKey: 617,
            routeId: 'TPE617',
            routeName: '617',
            officialRouteName: '617',
            description: '新莊',
            category: '',
            sequence: 0,
            rtrip: 0,
          ),
          stop: StopInfo(
            routeKey: 617,
            pathId: 0,
            stopId: 42,
            stopName: '附近站牌',
            sequence: 2,
            lat: 25.001,
            lon: 121,
          ),
          distanceMeters: 111,
        ),
      ];
      repository.topologyRequests.single.complete(detail);
      await _frames(tester, 10);
      repository.primaryRequests.single.complete(detail);
      await _frames(tester);

      expect(repository.nearbyRequests, isEmpty);
      await tester.tap(find.byKey(const ValueKey('route-detail-stop-1-1')));
      await _frames(tester);

      final dialog = find.byType(SimpleDialog);
      Finder inDialog(Finder child) =>
          find.descendant(of: dialog, matching: child);
      expect(repository.nearbyRequests, [
        (BusProvider.tpe, stop.lat, stop.lon),
        (BusProvider.nwt, stop.lat, stop.lon),
      ]);
      expect(inDialog(find.text('附近轉乘方式')), findsOneWidget);
      expect(inDialog(find.text('附近站牌')), findsOneWidget);
      expect(inDialog(find.textContaining('111')), findsOneWidget);
      expect(inDialog(find.text('往 新莊')), findsOneWidget);
      expect(inDialog(find.text(detail.route.routeName)), findsNothing);

      final transfer = inDialog(find.text('617'));
      expect(transfer, findsOneWidget);
      repository.pendingNewTaipei!.completeError(
        TimeoutException('New Taipei'),
      );
      await _frames(tester);
      expect(transfer, findsOneWidget);
      final retry = find.byKey(const ValueKey('retry-nearby-bus-transfers'));
      expect(retry, findsOneWidget);
      final l10n = AppLocalizations.of(tester.element(retry));
      expect(find.textContaining(l10n.regionNewTaipei), findsOneWidget);
      expect(find.text(l10n.transferEmpty), findsNothing);

      // While the second city is still loading, keep the first result usable
      // and do not start a second copy of a successful lookup.
      repository.pendingNewTaipei = Completer<List<NearbyStopResult>>();
      await tester.ensureVisible(retry);
      await tester.tap(retry);
      await _frames(tester);
      expect(transfer, findsOneWidget);
      expect(retry, findsNothing);
      expect(repository.nearbyRequests.map((r) => r.$1), [
        BusProvider.tpe,
        BusProvider.nwt,
        BusProvider.nwt,
      ]);
      repository.pendingNewTaipei!.complete([
        NearbyStopResult(
          route: RouteSummary.fromMap({
            'provider': 'nwt',
            'route_id': 'NWT158507',
            'route_key': 158507,
            'route_name': '藍1',
            'description': '蘆洲',
          }),
          stop: repository.nearbyStops.last.stop,
          distanceMeters: 111,
        ),
      ]);
      await _frames(tester);
      expect(transfer, findsOneWidget);
      expect(inDialog(find.text('藍1')), findsOneWidget);
      expect(retry, findsNothing);
      expect(find.textContaining(l10n.errorTimeout), findsNothing);
      await tester.ensureVisible(transfer);
      await tester.tap(transfer);
      await _frames(tester);

      expect(dialog, findsNothing);
      final route = tester.widget<RouteDetailScreen>(
        find.byType(RouteDetailScreen),
      );
      expect(route.routeKey, 617);
      expect(route.routeIdHint, 'TPE617');
      expect(route.initialPathId, 0);
      expect(route.initialStopId, 42);
    },
  );

  _screenTest(
    'undated legacy ETA shows the badge but never offers a live plan',
    (tester, repository) async {
      final detail = (await tester.runAsync(() async {
        sqfliteFfiInit();
        databaseFactory = databaseFactoryFfi;
        final timestamp = DateTime.now().subtract(const Duration(seconds: 30));
        final snapshots = [
          <String, Object?>{},
          {'updated_at': timestamp.toIso8601String()},
          {'eta_reference_at': timestamp.toIso8601String()},
          {'updated_at': 'invalid'},
          {'updated_at': 8640000000000001},
          {
            'updated_at': timestamp
                .add(const Duration(minutes: 5))
                .toIso8601String(),
          },
          {
            'updated_at': timestamp
                .subtract(const Duration(minutes: 5))
                .toIso8601String(),
          },
        ];
        final api = BusRepository(
          client: MockClient((request) async {
            final live = request.url.path.endsWith('/realtime');
            if (!live && !request.url.path.endsWith('/stops')) {
              return http.Response('not found', 404);
            }
            return http.Response(
              jsonEncode({
                'routeid': 'TPE500',
                'name': '500',
                'paths': [
                  {
                    'pathid': 1,
                    'name': 'Inbound',
                    'stops': [
                      for (final (index, snapshot) in snapshots.indexed)
                        {
                          'stopid': index + 1,
                          'seq': index + 1,
                          'name': 'Stop $index',
                          if (live) ...{'eta': 400, ...snapshot},
                        },
                    ],
                  },
                ],
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }),
        );
        return api.getCompleteBusInfo(
          500,
          provider: BusProvider.tpe,
          routeIdHint: 'TPE500',
        );
      }))!;
      final stops = detail.stopsByPath[1]!;
      final received = DateTime.parse(stops[1].etaReferenceAt!);
      final clock = received.add(const Duration(seconds: 10));
      expect(stops.first.sec, 400);
      // A real source time validates legacy ETAs without double-ageing them.
      expect(effectiveStopEtaSeconds(stops[1], now: clock), 390);
      expect(
        etaAccuracyShownSeconds(stops[1], routeId: 'TPE500', now: clock),
        390,
      );
      final reference = DateTime.parse(stops[2].etaReferenceAt!);
      expect(
        etaAccuracyShownSeconds(
          stops[2],
          routeId: 'TPE500',
          now: reference.add(const Duration(seconds: 40)),
        ),
        360,
      );
      for (final invalid in stops.skip(3)) {
        expect(
          etaAccuracyShownSeconds(invalid, routeId: 'TPE500', now: clock),
          isNull,
        );
      }

      repository.topologyRequests.single.complete(_detail());
      await _frames(tester, 10);
      repository.primaryRequests.single.complete(detail);
      await _frames(tester);
      final badge = tester.widgetList<EtaBadge>(find.byType(EtaBadge)).first;
      expect(badge.stop.sec, 400);
      await tester.tap(find.byKey(const ValueKey('route-detail-stop-1-1')));
      await _frames(tester);
      await tester.tap(find.text('預估準不準'));
      await _frames(tester);
      expect(find.byType(EtaAccuracySheet), findsOneWidget);
      expect(find.byKey(const ValueKey('eta-planning-median')), findsNothing);
      expect(find.text('App 顯示 3–5 分時'), findsOneWidget);
    },
    etaAccuracy: () => _accuracy(earlyOnPath1: true),
  );

  _screenTest(
    'offers ETA accuracy on a stop and warns where buses come early',
    (tester, repository) async {
      repository.topologyRequests.single.complete(_detail(eta: 400));
      await _frames(tester, 10);
      repository.primaryRequests.single.complete(_detail(eta: 400));
      await _frames(tester);

      // Each refresh asks the repository, which is what keeps the answer.
      expect(repository.etaAccuracyRequests, ['TPE500', 'TPE500']);
      final notice = find.byKey(const ValueKey('eta-accuracy-notice-1'));
      expect(notice, findsOneWidget);
      expect(find.text('這個方向的車有時比預估早 2 分到，建議提早到站'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('route-detail-stop-1-1')));
      await _frames(tester);
      await tester.tap(find.text('預估準不準'));
      await _frames(tester);

      final sheet = find.byType(EtaAccuracySheet);
      expect(sheet, findsOneWidget);
      expect(
        find.descendant(of: sheet, matching: find.text('返程站1')),
        findsOneWidget,
      );
      expect(find.text('測試路線・往 返程・預估準不準'), findsOneWidget);
      expect(find.text('App 顯示 5–10 分時（現在 6 分）'), findsOneWidget);
      expect(find.text('實際早 2 分～晚 1 分到'), findsOneWidget);
      expect(find.byKey(const ValueKey('eta-planning-median')), findsOneWidget);
      expect(find.textContaining('4 分鐘內到站'), findsOneWidget);

      Navigator.of(tester.element(sheet)).pop();
      await _frames(tester);
      expect(sheet, findsNothing);

      // The notice opens the same sheet for the direction, with no stop's
      // countdown to lead with.
      await tester.tap(notice);
      await _frames(tester);
      expect(sheet, findsOneWidget);
      expect(
        find.descendant(of: sheet, matching: find.text('往 返程')),
        findsOneWidget,
      );
      expect(find.text('測試路線・預估準不準'), findsOneWidget);
      expect(find.text('App 顯示 3–5 分時'), findsOneWidget);
      expect(find.byKey(const ValueKey('eta-planning-median')), findsNothing);
      expect(tester.takeException(), isNull);

      // The warning belongs to its direction only.
      Navigator.of(tester.element(sheet)).pop();
      await _frames(tester);
      await tester.tap(find.text('去程'));
      await _frames(tester, 10);
      expect(find.text('去程站1'), findsOneWidget);
      expect(find.byType(EtaAccuracyNoticeCard), findsNothing);
    },
    etaAccuracy: () => _accuracy(earlyOnPath1: true),
  );

  _screenTest(
    'an open stop sheet ages its countdown, then keeps only the history',
    (tester, repository) async {
      repository.topologyRequests.single.complete(_detail(eta: 400));
      await _frames(tester, 10);
      repository.primaryRequests.single.complete(_detail(eta: 400));
      await _frames(tester);
      await tester.tap(find.byKey(const ValueKey('route-detail-stop-1-1')));
      await _frames(tester);
      await tester.tap(find.text('預估準不準'));
      await _frames(tester);
      expect(find.textContaining('現在 6 分'), findsOneWidget);
      expect(find.textContaining('4 分鐘內到站'), findsOneWidget);
      final requests = repository.etaAccuracyRequests.length;
      final liveRequests = repository.primaryRequests.length;

      // A modal suspends route refreshes, not the passage of time.
      await tester.pump(const Duration(minutes: 1));
      await tester.pump();
      expect(find.textContaining('現在 5 分'), findsOneWidget);
      // The plan explicitly references the estimate at opening.
      expect(find.textContaining('4 分鐘內到站'), findsOneWidget);

      await tester.pump(const Duration(seconds: 31));
      await tester.pump();
      expect(find.byKey(const ValueKey('eta-planning-median')), findsNothing);
      expect(find.textContaining('分鐘內到站'), findsNothing);
      expect(find.textContaining('現在 '), findsNothing);
      expect(find.text('依過去 30 天、290 次到站紀錄統計。實際仍以現場為準。'), findsOneWidget);
      expect(repository.etaAccuracyRequests, hasLength(requests));
      expect(repository.primaryRequests, hasLength(liveRequests));
    },
    etaAccuracy: () => _accuracy(earlyOnPath1: true),
  );

  for (final (name, eta, age) in [
    ('the stop sheet never gives an older feed a fresh 90 seconds', 400, 80),
    ('the stop sheet does not borrow a different historical band', 305, 0),
    ('the stop sheet retires the plan under a minute', 65, 0),
  ]) {
    _screenTest(name, (tester, repository) async {
      final live = _detail(
        eta: eta,
        updatedAt: DateTime.now().subtract(Duration(seconds: age)),
      );
      repository.topologyRequests.single.complete(live);
      repository.primaryRequests.single.complete(live);
      await _frames(tester, 10);
      await tester.tap(find.byKey(const ValueKey('route-detail-stop-1-1')));
      await _frames(tester);
      await tester.tap(find.text('預估準不準'));
      await _frames(tester);
      expect(find.byKey(const ValueKey('eta-planning-median')), findsOneWidget);

      await tester.pump(const Duration(seconds: 11));
      await tester.pump();
      expect(find.byKey(const ValueKey('eta-planning-median')), findsNothing);
      expect(find.textContaining('現在 '), findsNothing);
      expect(find.byType(EtaAccuracySheet), findsOneWidget);
    }, etaAccuracy: () => _accuracy(earlyOnPath1: true));
  }

  _screenTest(
    'ETA accuracy stays out of the way without a notice or enough data',
    (tester, repository) async {
      repository.topologyRequests.single.complete(_detail(eta: 400));
      await _frames(tester, 10);

      // Accurate direction: the entry is there, the notice is not.
      expect(find.byType(EtaAccuracyNoticeCard), findsNothing);
      await tester.tap(find.byKey(const ValueKey('route-detail-stop-1-1')));
      await _frames(tester);
      expect(find.text('本站發車/到站時刻'), findsOneWidget);
      expect(find.text('預估準不準'), findsOneWidget);
      Navigator.of(tester.element(find.byType(SimpleDialog))).pop();
      await _frames(tester);

      // The other direction has too few arrivals to say anything.
      await tester.tap(find.text('去程'));
      await _frames(tester, 10);
      expect(find.byType(EtaAccuracyNoticeCard), findsNothing);
      await tester.tap(find.byKey(const ValueKey('route-detail-stop-0-1')));
      await _frames(tester);
      expect(find.text('本站發車/到站時刻'), findsOneWidget);
      expect(find.text('預估準不準'), findsNothing);
    },
    etaAccuracy: () => _accuracy(earlyOnPath1: false),
  );

  _screenTest(
    'ETA accuracy of one route never stands in for another',
    (tester, repository) async {
      repository.topologyRequests.single.complete(_detail(eta: 400));
      await _frames(tester, 10);
      expect(find.byType(EtaAccuracyNoticeCard), findsOneWidget);

      // The live answer names another route, which has no accuracy data and
      // whose answer is slow to come.
      final hold = repository.etaAccuracyHold = Completer<void>();
      repository.etaAccuracy = null;
      repository.primaryRequests.single.complete(
        _detail(eta: 400, routeId: 'TPE501'),
      );
      await _frames(tester);

      // The first route's figures are gone before it does.
      expect(repository.etaAccuracyRequests, ['TPE500', 'TPE501']);
      expect(find.byType(EtaAccuracyNoticeCard), findsNothing);
      await tester.tap(find.byKey(const ValueKey('route-detail-stop-1-1')));
      await _frames(tester);
      expect(find.text('本站發車/到站時刻'), findsOneWidget);
      expect(find.text('預估準不準'), findsNothing);

      hold.complete();
      await _frames(tester);
      expect(find.text('預估準不準'), findsNothing);
    },
    etaAccuracy: () => _accuracy(earlyOnPath1: true),
  );

  _screenTest(
    'never applies the wrong route returned for this request',
    (tester, repository) async {
      repository.topologyRequests.single.complete(
        _detail(eta: 400, routeId: 'TPE501'),
      );
      await _frames(tester, 10);
      expect(repository.etaAccuracyRequests, ['TPE501']);
      expect(find.byType(EtaAccuracyNoticeCard), findsNothing);
      await tester.tap(find.byKey(const ValueKey('route-detail-stop-1-1')));
      await _frames(tester);
      expect(find.text('本站發車/到站時刻'), findsOneWidget);
      expect(find.text('預估準不準'), findsNothing);
    },
    etaAccuracy: () => _accuracy(earlyOnPath1: true),
  );

  _screenTest('a route without ETA accuracy shows no trace of it', (
    tester,
    repository,
  ) async {
    repository.topologyRequests.single.complete(_detail(eta: 400));
    await _frames(tester, 10);

    expect(repository.etaAccuracyRequests, ['TPE500']);
    expect(find.byType(EtaAccuracyNoticeCard), findsNothing);
    await tester.tap(find.byKey(const ValueKey('route-detail-stop-1-1')));
    await _frames(tester);
    expect(find.text('本站發車/到站時刻'), findsOneWidget);
    expect(find.text('預估準不準'), findsNothing);
  });

  _screenTest(
    'ETA accuracy that could not be fetched is asked for again a minute on',
    (tester, repository) async {
      repository.etaAccuracyAnswered = false;
      repository.topologyRequests.single.complete(_detail(eta: 400));
      await _frames(tester, 10);
      repository.primaryRequests.single.complete(_detail(eta: 400));
      await _frames(tester);
      expect(repository.etaAccuracyRequests, ['TPE500']);
      expect(find.byType(EtaAccuracyNoticeCard), findsNothing);

      // The server is back, but a refresh this soon leaves it alone.
      repository.etaAccuracyAnswered = true;
      await _resumeRoute(tester);
      repository.primaryRequests.last.complete(_detail(eta: 400));
      await _frames(tester);
      expect(repository.etaAccuracyRequests, ['TPE500']);
      expect(find.byType(EtaAccuracyNoticeCard), findsNothing);

      await tester.pump(const Duration(minutes: 1));
      await _resumeRoute(tester);
      repository.primaryRequests.last.complete(_detail(eta: 400));
      await _frames(tester);
      expect(repository.etaAccuracyRequests, ['TPE500', 'TPE500']);
      expect(
        find.byKey(const ValueKey('eta-accuracy-notice-1')),
        findsOneWidget,
      );
    },
    etaAccuracy: () => _accuracy(earlyOnPath1: true),
  );

  _screenTest(
    'ETA accuracy that could not be fetched shows no trace of it',
    (tester, repository) async {
      repository.etaAccuracyAnswered = false;
      repository.topologyRequests.single.complete(_detail(eta: 400));
      await _frames(tester, 10);

      expect(repository.etaAccuracyRequests, ['TPE500']);
      expect(find.byType(EtaAccuracyNoticeCard), findsNothing);
      await tester.tap(find.byKey(const ValueKey('route-detail-stop-1-1')));
      await _frames(tester);
      expect(find.text('本站發車/到站時刻'), findsOneWidget);
      expect(find.text('預估準不準'), findsNothing);
      // The page closes here with the wait for another try still running.
    },
    etaAccuracy: () => _accuracy(earlyOnPath1: true),
  );

  _screenTest(
    'a failed ETA accuracy request for one route leaves the next one alone',
    (tester, repository) async {
      repository.etaAccuracyAnswered = false;
      repository.topologyRequests.single.complete(_detail(eta: 400));
      await _frames(tester, 10);
      expect(repository.etaAccuracyRequests, ['TPE500']);

      // The live answer names another route, whose request goes through.
      repository.etaAccuracy = _accuracy(earlyOnPath1: true, routeId: 'TPE501');
      repository.etaAccuracyAnswered = true;
      repository.primaryRequests.single.complete(
        _detail(eta: 400, routeId: 'TPE501'),
      );
      await _frames(tester);
      expect(repository.etaAccuracyRequests, ['TPE500', 'TPE501']);
      expect(find.byType(EtaAccuracyNoticeCard), findsOneWidget);

      // The first route's wait would still be running. It is not this
      // route's: a refresh goes to the repository as any other does.
      await _resumeRoute(tester);
      repository.primaryRequests.last.complete(
        _detail(eta: 400, routeId: 'TPE501'),
      );
      await _frames(tester);
      expect(repository.etaAccuracyRequests, ['TPE500', 'TPE501', 'TPE501']);
      expect(find.byType(EtaAccuracyNoticeCard), findsOneWidget);
    },
    etaAccuracy: () => _accuracy(earlyOnPath1: true),
  );

  _screenTest(
    'ETA accuracy is asked for again while the route itself cannot refresh',
    (tester, repository) async {
      repository.etaAccuracyAnswered = false;
      repository.topologyRequests.single.complete(_detail(eta: 400));
      await _frames(tester, 10);
      repository.primaryRequests.single.completeError(Exception('offline'));
      await _frames(tester);
      expect(find.text('返程站1'), findsOneWidget);
      expect(repository.etaAccuracyRequests, ['TPE500']);

      // The accuracy endpoint is back. The route's own request is not, and
      // the wait is the same for a refresh that failed.
      repository.etaAccuracyAnswered = true;
      await _resumeRoute(tester);
      repository.primaryRequests.last.completeError(Exception('offline'));
      await _frames(tester);
      expect(repository.etaAccuracyRequests, ['TPE500']);

      await tester.pump(const Duration(minutes: 1));
      await _resumeRoute(tester);
      repository.primaryRequests.last.completeError(Exception('offline'));
      await _frames(tester);
      expect(repository.etaAccuracyRequests, ['TPE500', 'TPE500']);
      expect(
        find.byKey(const ValueKey('eta-accuracy-notice-1')),
        findsOneWidget,
      );
    },
    etaAccuracy: () => _accuracy(earlyOnPath1: true),
  );

  _screenTest(
    'a reopened route whose refresh fails still gets its ETA accuracy',
    (tester, repository) async {
      // Stops come from the last visit, so nothing has asked yet.
      expect(repository.topologyRequests, isEmpty);
      expect(repository.etaAccuracyRequests, isEmpty);

      repository.primaryRequests.single.completeError(Exception('offline'));
      await _frames(tester);
      expect(repository.etaAccuracyRequests, ['TPE500']);
      expect(
        find.byKey(const ValueKey('eta-accuracy-notice-1')),
        findsOneWidget,
      );
    },
    recentDetail: () => _detail(eta: 400, updatedAt: DateTime.now()),
    etaAccuracy: () => _accuracy(earlyOnPath1: true),
  );

  _screenTest(
    'a slow ETA accuracy answer is waited for, not asked for again',
    (tester, repository) async {
      final hold = repository.etaAccuracyHold = Completer<void>();
      repository.topologyRequests.single.complete(_detail(eta: 400));
      await _frames(tester, 10);
      repository.primaryRequests.single.complete(_detail(eta: 400));
      await _frames(tester);
      await _resumeRoute(tester);
      repository.primaryRequests.last.complete(_detail(eta: 400));
      await _frames(tester);
      expect(repository.etaAccuracyRequests, ['TPE500']);
      expect(find.byType(EtaAccuracyNoticeCard), findsNothing);

      hold.complete();
      await _frames(tester);
      expect(
        find.byKey(const ValueKey('eta-accuracy-notice-1')),
        findsOneWidget,
      );
    },
    etaAccuracy: () => _accuracy(earlyOnPath1: true),
  );

  _screenTest(
    'newer ETA accuracy replaces the figures shown, and "no data" ends them',
    (tester, repository) async {
      Future<void> refresh() async {
        await _resumeRoute(tester);
        repository.primaryRequests.last.complete(_detail(eta: 400));
        await _frames(tester);
      }

      Future<bool> stopOffersAccuracy() async {
        await tester.tap(find.byKey(const ValueKey('route-detail-stop-1-1')));
        await _frames(tester);
        expect(find.text('本站發車/到站時刻'), findsOneWidget);
        final offered = find.text('預估準不準').evaluate().isNotEmpty;
        Navigator.of(tester.element(find.byType(SimpleDialog))).pop();
        await _frames(tester);
        return offered;
      }

      repository.topologyRequests.single.complete(_detail(eta: 400));
      await _frames(tester, 10);
      repository.primaryRequests.single.complete(_detail(eta: 400));
      await _frames(tester);
      expect(find.byType(EtaAccuracyNoticeCard), findsOneWidget);

      // What the repository kept has grown too old, and by the server's new
      // figures this direction's buses no longer come early.
      repository.etaAccuracy = _accuracy(earlyOnPath1: false);
      await refresh();
      expect(find.byType(EtaAccuracyNoticeCard), findsNothing);
      expect(await stopOffersAccuracy(), isTrue);

      // Later still the server has nothing on the route.
      repository.etaAccuracy = null;
      await refresh();
      expect(find.byType(EtaAccuracyNoticeCard), findsNothing);
      expect(await stopOffersAccuracy(), isFalse);
    },
    etaAccuracy: () => _accuracy(earlyOnPath1: true),
  );

  _screenTest(
    'ETA accuracy shown stays while asking again fails',
    (tester, repository) async {
      repository.topologyRequests.single.complete(_detail(eta: 400));
      await _frames(tester, 10);
      expect(repository.etaAccuracyRequests, ['TPE500']);
      expect(find.byType(EtaAccuracyNoticeCard), findsOneWidget);

      // What the repository kept has grown too old and the server is down.
      repository.etaAccuracyAnswered = false;
      repository.primaryRequests.single.complete(_detail(eta: 400));
      await _frames(tester);
      expect(repository.etaAccuracyRequests, ['TPE500', 'TPE500']);
      expect(find.byType(EtaAccuracyNoticeCard), findsOneWidget);

      // A failure with figures on the page waits a minute like any other.
      await _resumeRoute(tester);
      repository.primaryRequests.last.complete(_detail(eta: 400));
      await _frames(tester);
      expect(repository.etaAccuracyRequests, ['TPE500', 'TPE500']);
      expect(find.byType(EtaAccuracyNoticeCard), findsOneWidget);
    },
    etaAccuracy: () => _accuracy(earlyOnPath1: true),
  );

  _screenTest(
    'an ETA accuracy answer that arrives after the route changed is dropped',
    (tester, repository) async {
      final hold = repository.etaAccuracyHold = Completer<void>();
      repository.topologyRequests.single.complete(_detail(eta: 400));
      await _frames(tester, 10);
      expect(repository.etaAccuracyRequests, ['TPE500']);

      // The live answer names another route, which has no accuracy data.
      repository.etaAccuracyHold = null;
      repository.etaAccuracy = null;
      repository.primaryRequests.single.complete(
        _detail(eta: 400, routeId: 'TPE501'),
      );
      await _frames(tester);
      expect(repository.etaAccuracyRequests, ['TPE500', 'TPE501']);

      hold.complete();
      await _frames(tester);
      expect(find.byType(EtaAccuracyNoticeCard), findsNothing);
      await tester.tap(find.byKey(const ValueKey('route-detail-stop-1-1')));
      await _frames(tester);
      expect(find.text('本站發車/到站時刻'), findsOneWidget);
      expect(find.text('預估準不準'), findsNothing);
    },
    etaAccuracy: () => _accuracy(earlyOnPath1: true),
  );

  _screenTest('a route without ETA accuracy gets it once there is some', (
    tester,
    repository,
  ) async {
    repository.topologyRequests.single.complete(_detail(eta: 400));
    await _frames(tester, 10);
    repository.primaryRequests.single.complete(_detail(eta: 400));
    await _frames(tester);
    expect(find.byType(EtaAccuracyNoticeCard), findsNothing);

    // "No data" is an answer and sets off no wait. The repository keeps it
    // for hours; here that time has passed and the server has figures.
    repository.etaAccuracy = _accuracy(earlyOnPath1: true);
    await _resumeRoute(tester);
    repository.primaryRequests.last.complete(_detail(eta: 400));
    await _frames(tester);
    expect(repository.etaAccuracyRequests, ['TPE500', 'TPE500', 'TPE500']);
    expect(find.byKey(const ValueKey('eta-accuracy-notice-1')), findsOneWidget);
  });

  _screenTest(
    'a stop menu opens the ETA accuracy it offered, whatever arrives meanwhile',
    (tester, repository) async {
      final sheet = find.byType(EtaAccuracySheet);

      // Opens the stop's menu, lets the answer being waited for land with
      // the menu open, then takes the option.
      Future<void> openAcrossAnswer(Completer<void> hold) async {
        await tester.tap(find.byKey(const ValueKey('route-detail-stop-1-1')));
        await _frames(tester);
        expect(find.text('預估準不準'), findsOneWidget);
        hold.complete();
        await _frames(tester);
        await tester.tap(find.text('預估準不準'));
        await _frames(tester);
      }

      repository.topologyRequests.single.complete(_detail(eta: 400));
      await _frames(tester, 10);
      expect(find.byType(EtaAccuracyNoticeCard), findsOneWidget);

      // What the repository kept has grown too old. The server's new figures
      // cover a week, and by them this direction's buses do not come early.
      var hold = repository.etaAccuracyHold = Completer<void>();
      repository.etaAccuracy = _accuracy(earlyOnPath1: false, windowDays: 7);
      repository.primaryRequests.single.complete(_detail(eta: 400));
      await _frames(tester);
      await openAcrossAnswer(hold);

      // The page took the new figures; the sheet is all of the old ones.
      expect(find.byType(EtaAccuracyNoticeCard), findsNothing);
      expect(sheet, findsOneWidget);
      expect(find.text('實際早 2 分～晚 1 分到'), findsOneWidget);
      expect(find.text('依過去 30 天、290 次到站紀錄統計。實際仍以現場為準。'), findsOneWidget);
      Navigator.of(tester.element(sheet)).pop();
      await _frames(tester);

      // Next the server has nothing on the route, and says so with the menu
      // open. The option still opens the figures it was offered with.
      hold = repository.etaAccuracyHold = Completer<void>();
      repository.etaAccuracy = null;
      await _resumeRoute(tester);
      repository.primaryRequests.last.complete(_detail(eta: 400));
      await _frames(tester);
      await openAcrossAnswer(hold);

      expect(sheet, findsOneWidget);
      expect(find.text('實際早 1 分～晚 1 分到'), findsOneWidget);
      expect(find.text('依過去 7 天、290 次到站紀錄統計。實際仍以現場為準。'), findsOneWidget);
      Navigator.of(tester.element(sheet)).pop();
      await _frames(tester);

      // That was the menu's doing: the page itself offers nothing now.
      await tester.tap(find.byKey(const ValueKey('route-detail-stop-1-1')));
      await _frames(tester);
      expect(find.text('本站發車/到站時刻'), findsOneWidget);
      expect(find.text('預估準不準'), findsNothing);
    },
    etaAccuracy: () => _accuracy(earlyOnPath1: true),
  );

  _screenTest('leaving before the first response ignores late updates', (
    tester,
    repository,
  ) async {
    final topology = repository.topologyRequests.single;
    final primary = repository.primaryRequests.single;
    await tester.pumpWidget(const SizedBox.shrink());
    topology.complete(_detail());
    primary.complete(_detail(eta: 60));
    await _frames(tester);
    expect(tester.takeException(), isNull);
    expect(repository.topologyRequests, hasLength(1));
    expect(repository.primaryRequests, hasLength(1));
  });
}
