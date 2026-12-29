import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:taiwanbus_flutter/app/bus_app.dart';
import 'package:taiwanbus_flutter/core/account_sync_service.dart';
import 'package:taiwanbus_flutter/core/app_analytics.dart';
import 'package:taiwanbus_flutter/core/app_build_info.dart';
import 'package:taiwanbus_flutter/core/app_controller.dart';
import 'package:taiwanbus_flutter/core/app_launch_service.dart';
import 'package:taiwanbus_flutter/core/app_route_observer.dart';
import 'package:taiwanbus_flutter/core/app_update_installer.dart';
import 'package:taiwanbus_flutter/core/route_detail_launch_bridge.dart';
import 'package:taiwanbus_flutter/core/app_update_service.dart';
import 'package:taiwanbus_flutter/core/auth_service.dart';
import 'package:taiwanbus_flutter/core/auth_token_store.dart';
import 'package:taiwanbus_flutter/core/bus_repository.dart';
import 'package:taiwanbus_flutter/core/eta_accuracy.dart';
import 'package:taiwanbus_flutter/core/live_activity_service.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/core/remote_trip_service.dart';
import 'package:taiwanbus_flutter/core/storage_service.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/screens/route_detail_navigation.dart';
import 'package:taiwanbus_flutter/screens/route_detail_screen.dart';
import 'package:taiwanbus_flutter/widgets/eta_accuracy_sheet.dart';
import 'package:taiwanbus_flutter/widgets/eta_badge.dart';
import 'package:taiwanbus_flutter/widgets/route_bus_map_sheet.dart';

class _FamilyRequest {
  _FamilyRequest(this.selected);

  final RouteDetailData selected;
  final completer = Completer<RouteDetailData>();
}

class _Repository extends BusRepository {
  _Repository()
    : super(client: MockClient((_) async => http.Response('{}', 404)));

  final topologyRequests = <Completer<RouteDetailData>>[];
  final primaryRequests = <Completer<RouteDetailData>>[];
  final familyRequests = <_FamilyRequest>[];
  RouteDetailData? recentDetail;
  bool partialRealtime = false;
  RouteEtaAccuracy? etaAccuracy;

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

class _BackgroundLocation extends _NoLocation {
  @override
  Future<LocationPermission> checkPermission() async =>
      LocationPermission.always;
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
  String routeId = 'TPE500',
  bool outboundStops = true,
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
        for (var i = 1; i <= (path == 0 && !outboundStops ? 0 : 15); i++)
          StopInfo(
            routeKey: 500,
            pathId: path,
            stopId: i,
            stopName: '${path == 0 ? '去程' : '返程'}站$i',
            stopNameEn: nameEn == null
                ? null
                : '${path == 0 ? 'Outbound' : 'Inbound'} Stop $i',
            sequence: i,
            lat: 25,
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

RouteEtaAccuracy _accuracy({required bool earlyOnPath1, int windowDays = 30}) =>
    RouteEtaAccuracy.tryParse({
      'routeid': 'TPE500',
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
    }, routeId: 'TPE500')!;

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
    storage: StorageService(),
    analytics: await AppAnalytics.initialize(),
    buildInfo: build,
    appUpdateService: AppUpdateService(buildInfo: build, client: client),
    appUpdateInstaller: createAppUpdateInstaller(),
    authService: AuthService(),
    accountSyncService: AccountSyncService(client: client),
  );
  await controller.updateDesktopDiscordPresenceEnabled(false);
  await controller.updateEnableRouteBackgroundMonitor(false);
  await controller.updateKeepScreenAwakeOnRouteDetail(false);
  await controller.updateEnableAds(false);
  return controller;
}

/// Loads the route with the background monitor on and returns what the
/// screen sends it, the trip on screen already among them.
Future<List<Map<Object?, Object?>>> _watchTheTripOnScreen(
  WidgetTester tester,
  _Repository repository,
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
  repository.familyRequests.single.completer.complete(
    repository.familyRequests.single.selected,
  );
  await _frames(tester);
  expect(sessions.last['boardingStopId'], 3);
  expect(sessions.last['destinationStopId'], 8);
  return sessions;
}

Future<void> _frames(WidgetTester tester, [int count = 5]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _resumeRoute(WidgetTester tester) async {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
  await tester.pump();
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await _frames(tester);
}

void _screenTest(
  String name,
  Future<void> Function(WidgetTester, _Repository) body, {
  Locale locale = const Locale('zh', 'TW'),
  int initialFrameCount = 5,
  TargetPlatform platform = TargetPlatform.windows,
  RouteDetailData? Function()? recentDetail,
  RouteDetailData? Function()? initialTopology,
  int? initialStopId,
  int? initialDestinationStopId,
  RouteEtaAccuracy? Function()? etaAccuracy,
}) {
  testWidgets(name, (tester) async {
    SharedPreferences.setMockInitialValues({});
    final previousLocation = GeolocatorPlatform.instance;
    GeolocatorPlatform.instance = _NoLocation();
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final repository = _Repository();
    repository.recentDetail = recentDetail?.call();
    repository.etaAccuracy = etaAccuracy?.call();
    final controller = await _controller(repository);
    debugDefaultTargetPlatformOverride = platform;
    try {
      await tester.pumpWidget(
        AppControllerScope(
          controller: controller,
          child: MaterialApp(
            locale: locale,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            navigatorObservers: [appRouteObserver],
            home: RouteDetailScreen(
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
              suppressAutoDestinationSelection: true,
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

class _LiveActivityLocation extends _BackgroundLocation {
  final _positions = StreamController<Position>.broadcast();

  bool get isFollowed => _positions.hasListener;

  @override
  Future<bool> isLocationServiceEnabled() async => true;

  @override
  Future<Position?> getLastKnownPosition({
    bool forceLocationManager = false,
  }) async => null;

  @override
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) =>
      _positions.stream;
}

/// The page under the route screen. Being told that it is back on top is what
/// makes a route page there pick its refreshes up again.
class _PageUnderneath extends StatefulWidget {
  const _PageUnderneath({required this.onBackOnTop});

  final VoidCallback onBackOnTop;

  @override
  State<_PageUnderneath> createState() => _PageUnderneathState();
}

class _PageUnderneathState extends State<_PageUnderneath> with RouteAware {
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    appRouteObserver.subscribe(this, ModalRoute.of(context)!);
  }

  @override
  void dispose() {
    appRouteObserver.unsubscribe(this);
    super.dispose();
  }

  @override
  void didPopNext() => widget.onBackOnTop();

  @override
  Widget build(BuildContext context) => const Scaffold(body: Text('首頁'));
}

/// A route screen opened from a remote request or arrival reminder, with
/// BusAPI, the Android monitor and the iOS Live Activity channel faked.
class _RemoteTripScreen {
  final monitorCalls = <String>[];
  final checkedStarts = <Map<Object?, Object?>>[];
  final replacementKeys = <Object?>[];
  final releasedKeys = <Object?>[];

  /// What the screen let go of, each time: the settings-up it had sent.
  final releases = <List<Object?>>[];
  final normalStarts = <Map<Object?, Object?>>[];
  bool anotherTripTookOver = false;

  /// The service never says what became of a checked start.
  bool startUnanswered = false;
  Completer<void>? checkedReply;
  final reports = <String>[];
  final activityStart = Completer<String>();
  int activityStarts = 0;
  final endedActivities = <Object?>[];

  /// How often the page underneath was told that it is back on top.
  int timesBackOnTop = 0;

  /// Answers the check made just before the start; held until completed.
  final rechecks = <Completer<http.Response>>[];

  static http.Response json(Object body, int code) => http.Response(
    jsonEncode(body),
    code,
    headers: {'content-type': 'application/json'},
  );

  static http.Response opened({int boardStop = 3}) => json({
    'request_id': 'tr_1',
    'status': 'opened',
    'routeid': 'TPE500',
    'route_name': '測試路線',
    'board_stop': {'stopid': '$boardStop', 'name': '返程站$boardStop'},
    'dest_stop': {'stopid': '8', 'name': '返程站8'},
    'app_link':
        '/route/tpe/500?routeId=TPE500&pathId=1&stopId=$boardStop&destinationPathId=1&destinationStopId=8',
  }, 200);
}

void _remoteTripTest(
  String name,
  Future<void> Function(WidgetTester, _Repository, _RemoteTripScreen) body, {
  int boardStop = 3,
  bool reminder = false,
  bool sameTripActive = false,
  bool ios = false,
  bool outboundStops = true,
}) {
  testWidgets(name, (tester) async {
    // Signed in, so that BusAPI can be asked about the request.
    SharedPreferences.setMockInitialValues({'auth_token': 'device-token'});
    final previousLocation = GeolocatorPlatform.instance;
    GeolocatorPlatform.instance = ios
        ? _LiveActivityLocation()
        : _BackgroundLocation();
    // Built as on the desktop so analytics does not wait for Firebase.
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final repository = _Repository();
    final controller = await _controller(repository);
    debugDefaultTargetPlatformOverride = ios
        ? TargetPlatform.iOS
        : TargetPlatform.android;
    final fake = _RemoteTripScreen();
    const live = MethodChannel('tw.avianjay.taiwanbus.flutter/live_activity');
    const notifications = MethodChannel(
      'dexterous.com/flutter/local_notifications',
    );
    if (ios) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(live, (
        call,
      ) async {
        if (call.method == 'startLiveActivity') {
          fake.activityStarts++;
          if (fake.activityStarts == 1) return fake.activityStart.future;
          return 'rider-activity';
        }
        if (call.method == 'updateLiveActivity') return true;
        if (call.method == 'endLiveActivity') {
          fake.endedActivities.add(
            (call.arguments as Map?)?['ownerActivityId'],
          );
        }
        return null;
      });
      // Starting an activity takes down a boarding question left from before.
      FlutterLocalNotificationsPlatform.instance =
          IOSFlutterLocalNotificationsPlugin();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        notifications,
        (call) async => call.method == 'initialize' ? true : null,
      );
    }
    const channel = MethodChannel('tw.avianjay.taiwanbus.flutter/trip_monitor');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      fake.monitorCalls.add(call.method);
      if (call.method == 'startOrUpdateTripMonitor') {
        fake.normalStarts.add((call.arguments as Map)['session'] as Map);
      }
      if (call.method == 'getActiveTrip' && sameTripActive) {
        return {
          'key': 'trip:17',
          'provider': 'tpe',
          'routeKey': 500,
          'routeId': 'TPE500',
          'pathId': 1,
          'boardingStopId': boardStop,
          'destinationStopId': 8,
          'tripSessionId': 'original',
          'hasBoarded': true,
        };
      }
      if (call.method == 'startTripMonitorChecked') {
        final session = (call.arguments as Map)['session'] as Map;
        fake.checkedStarts.add(session);
        fake.replacementKeys.add((call.arguments as Map)['replaceTripKey']);
        if (fake.anotherTripTookOver) return {'status': 'active_trip'};
        if (fake.startUnanswered) return null;
        await fake.checkedReply?.future;
        return {
          'status': 'started',
          'tripSessionId': session['tripSessionId'],
          'tripKey': 'trip:${fake.checkedStarts.length}',
        };
      }
      if (call.method == 'stopTripMonitorIfCurrent') {
        fake.releasedKeys.add((call.arguments as Map)['tripKey']);
      }
      if (call.method == 'releaseTripMonitor') {
        fake.releases.add((call.arguments as Map)['tripSessionIds'] as List);
      }
      if (call.method == 'isTripMonitorPaused') return false;
      return null;
    });
    AuthTokenStore.token = 'device-token';
    RemoteTripService.instance.clientOverride = MockClient((request) {
      final status = (jsonDecode(request.body) as Map)['status'];
      if (status == 'opened') {
        final answer = Completer<http.Response>();
        fake.rechecks.add(answer);
        return answer.future;
      }
      fake.reports.add(
        '$status/${(jsonDecode(request.body) as Map)['reason']}',
      );
      return Future.value(_RemoteTripScreen.json({'status': status}, 200));
    });
    final verified = VerifiedRemoteTrip.fromServer(
      jsonDecode(_RemoteTripScreen.opened(boardStop: boardStop).body)
          as Map<String, dynamic>,
      requestId: 'tr_1',
    )!;
    await controller.updateEnableRouteBackgroundMonitor(true);
    final navigatorKey = GlobalKey<NavigatorState>();
    try {
      await tester.pumpWidget(
        AppControllerScope(
          controller: controller,
          child: MaterialApp(
            navigatorKey: navigatorKey,
            locale: const Locale('zh', 'TW'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            navigatorObservers: [appRouteObserver],
            home: _PageUnderneath(onBackOnTop: () => fake.timesBackOnTop++),
          ),
        ),
      );
      unawaited(
        navigatorKey.currentState!.push(
          reminder
              ? buildArrivalReminderRoute(
                  '/route/tpe/500?routeId=TPE500&pathId=1&stopId=$boardStop',
                )!
              : MaterialPageRoute<void>(
                  builder: (_) => RouteDetailScreen(
                    routeKey: 500,
                    provider: BusProvider.tpe,
                    routeIdHint: 'TPE500',
                    initialPathId: 1,
                    initialStopId: boardStop,
                    initialDestinationPathId: 1,
                    initialDestinationStopId: 8,
                    suppressAutoDestinationSelection: true,
                    remoteTrip: RemoteTripLaunch(trip: verified),
                  ),
                ),
        ),
      );
      await _frames(tester);
      repository.topologyRequests.single.complete(
        _detail(outboundStops: outboundStops),
      );
      repository.primaryRequests.single.complete(
        _detail(eta: 300, outboundStops: outboundStops),
      );
      await _frames(tester, 8);
      repository.familyRequests.single.completer.complete(
        repository.familyRequests.single.selected,
      );
      await _frames(tester);
      expect(fake.checkedStarts, isEmpty);
      await body(tester, repository, fake);
    } finally {
      for (final recheck in fake.rechecks) {
        if (!recheck.isCompleted) {
          recheck.complete(_RemoteTripScreen.json({}, 503));
        }
      }
      await tester.pumpWidget(const SizedBox.shrink());
      repository.finishPending();
      await _frames(tester);
      controller.dispose();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      );
      if (ios) {
        for (final mocked in [live, notifications]) {
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            mocked,
            null,
          );
        }
      }
      AuthTokenStore.token = null;
      RemoteTripService.instance.clientOverride = null;
      GeolocatorPlatform.instance = previousLocation;
      debugDefaultTargetPlatformOverride = null;
    }
  });
}

/// Changes the boarding stop from the trip drawer, as a rider can while the
/// request is being started.
Future<void> _checkViewOnlyDrawer(
  WidgetTester tester,
  String destinationAction,
) async {
  await tester.tap(find.byTooltip('背景乘車提醒'));
  await _frames(tester);
  expect(find.text('變更上車站'), findsOneWidget);
  expect(find.text(destinationAction), findsOneWidget);
  expect(find.text('暫時停止背景乘車提醒'), findsNothing);
  expect(find.text('恢復背景乘車提醒'), findsNothing);
  Navigator.of(tester.element(find.byType(RouteDetailScreen))).pop();
  await _frames(tester, 8);
}

Future<void> _riderChangesBoardingStop(WidgetTester tester) async {
  await tester.tap(find.byTooltip('背景乘車提醒'));
  await _frames(tester);
  await tester.tap(find.text('變更上車站'));
  await _frames(tester);
  await tester.tap(
    find.descendant(of: find.byType(BottomSheet), matching: find.text('返程站5')),
  );
  await _frames(tester, 8);
}

void main() {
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

  _screenTest(
    'reopening a route shows its recent ETA before topology or realtime loads',
    (tester, repository) async {
      expect(repository.topologyRequests, isEmpty);
      expect(repository.primaryRequests, hasLength(1));
      expect(find.text('2分'), findsWidgets);
      expect(find.text('載入中'), findsNothing);

      repository.primaryRequests.single.complete(_detail());
      await _frames(tester, 8);
      expect(find.text('2分'), findsWidgets);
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

  _screenTest('refresh keeps family arrivals until the merged update is ready', (
    tester,
    repository,
  ) async {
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
  });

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
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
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
    var live = ((sessions.last['stops'] as List).first as Map)['liveData'] as Map;
    expect(live['eta'], 120);
    expect(live['buses'], [{'id': 'TEST-001'}]);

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
    await tester.tap(find.text('設定下車提醒'));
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

  _screenTest(
    'a boarding-only launch replaces an earlier manual choice',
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
    },
    initialStopId: 3,
  );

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
      await tester.drag(
        find.byType(Scrollable).last,
        const Offset(0, -2000),
      );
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
    'iOS keeps the direction notice in view while scrolling until dismissed',
    (tester, repository) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      repository.topologyRequests.single.complete(_detail(eta: 400));
      repository.primaryRequests.single.complete(_detail(eta: 400));
      await _frames(tester, 10);
      final notice = find.byKey(const ValueKey('eta-accuracy-notice-1'));
      final first = find.byKey(const ValueKey('route-detail-stop-1-1'));
      final y = tester.getCenter(notice).dy;
      expect(y, greaterThan(tester.getBottomLeft(first).dy));
      await tester.tap(first);
      await _frames(tester);
      expect(find.widgetWithText(SimpleDialogOption, '收藏此站牌'), findsOneWidget);
      expect(find.widgetWithText(SimpleDialogOption, '收藏整站'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await _frames(tester);
      await tester.drag(first, const Offset(0, -500));
      await _frames(tester);
      expect(tester.getCenter(notice).dy, y);
      await tester.tap(find.byIcon(Icons.close_rounded));
      await _frames(tester);
      expect(notice, findsNothing);
    },
    platform: TargetPlatform.iOS,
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
      expect(find.text('這個方向有時會提早 2 分到站'), findsOneWidget);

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

  group('PR #136 change request: starting a remote trip on the route screen', () {
    _remoteTripTest(
      'an arrival reminder does not start or stop tracking when viewed and closed',
      reminder: true,
      (tester, repository, fake) async {
        expect(find.byType(RouteDetailScreen), findsOneWidget);
        expect(fake.rechecks, isEmpty);
        Navigator.of(tester.element(find.byType(RouteDetailScreen))).pop();
        await _frames(tester, 8);
        expect(find.byType(RouteDetailScreen), findsNothing);
        expect(fake.monitorCalls, isNot(contains('startOrUpdateTripMonitor')));
        expect(fake.monitorCalls, isNot(contains('stopTripMonitor')));
        expect(fake.reports, isEmpty);
      },
    );

    _remoteTripTest(
      'an arrival reminder can become a trip after an explicit stop choice',
      reminder: true,
      (tester, repository, fake) async {
        await _checkViewOnlyDrawer(tester, '設定下車提醒');
        expect(fake.monitorCalls, isNot(contains('startOrUpdateTripMonitor')));
        await _riderChangesBoardingStop(tester);
        expect(fake.monitorCalls, contains('startOrUpdateTripMonitor'));
        expect(fake.reports, isEmpty);
        await tester.tap(find.byTooltip('背景乘車提醒'));
        await _frames(tester);
        expect(find.text('暫時停止背景乘車提醒'), findsOneWidget);
      },
    );

    _remoteTripTest(
      'a request already tracked leaves the existing monitor intact on Back',
      sameTripActive: true,
      (tester, repository, fake) async {
        fake.rechecks.single.complete(_RemoteTripScreen.opened());
        await _frames(tester);
        expect(fake.reports, ['started/null']);
        await _checkViewOnlyDrawer(tester, '清除下車提醒');
        Navigator.of(tester.element(find.byType(RouteDetailScreen))).pop();
        await _frames(tester, 8);
        expect(find.byType(RouteDetailScreen), findsNothing);
        expect(fake.checkedStarts, isEmpty);
        expect(fake.monitorCalls, isNot(contains('startOrUpdateTripMonitor')));
        expect(fake.monitorCalls, isNot(contains('stopTripMonitor')));
      },
    );

    _remoteTripTest(
      'an Android checked start cannot confirm a trip edited while awaiting its reply',
      (tester, repository, fake) async {
        fake.checkedReply = Completer<void>();
        fake.rechecks.single.complete(_RemoteTripScreen.opened());
        await _frames(tester);
        final requested = fake.checkedStarts.single;
        expect(requested['boardingStopId'], 3);
        await _riderChangesBoardingStop(tester);
        expect(fake.reports, isEmpty);
        fake.checkedReply!.complete();
        await _frames(tester, 8);
        expect(fake.reports, ['declined/user_declined']);
        expect(fake.replacementKeys, [null, 'trip:1']);
        expect(fake.checkedStarts.last['boardingStopId'], 5);
        expect(
          fake.checkedStarts.last['tripSessionId'],
          isNot(requested['tripSessionId']),
        );
        for (final update in fake.normalStarts) {
          expect(update['boardingStopId'], 5);
          expect(
            update['tripSessionId'],
            fake.checkedStarts.last['tripSessionId'],
          );
        }
      },
    );

    _remoteTripTest(
      'a rider edit cannot replace a newer trip that took over while Android replied',
      (tester, repository, fake) async {
        fake.checkedReply = Completer<void>();
        fake.rechecks.single.complete(_RemoteTripScreen.opened());
        await _frames(tester);
        expect(fake.checkedStarts, hasLength(1));
        await _riderChangesBoardingStop(tester);
        fake.anotherTripTookOver = true;
        fake.checkedReply!.complete();
        await _frames(tester, 8);
        expect(fake.reports, ['declined/active_trip']);
        expect(fake.replacementKeys, [null, 'trip:1']);
        expect(fake.releasedKeys, isEmpty);
        expect(fake.normalStarts, isEmpty);
        expect(fake.monitorCalls, isNot(contains('stopTripMonitor')));
      },
    );

    _remoteTripTest(
      'clearing a destination while Android starts releases only the acknowledged setup',
      (tester, repository, fake) async {
        fake.checkedReply = Completer<void>();
        fake.rechecks.single.complete(_RemoteTripScreen.opened());
        await _frames(tester);
        expect(fake.checkedStarts, hasLength(1));
        await tester.tap(find.byTooltip('背景乘車提醒'));
        await _frames(tester);
        await tester.tap(find.text('清除下車提醒'));
        await _frames(tester, 8);
        fake.checkedReply!.complete();
        await _frames(tester, 8);
        expect(fake.reports, ['declined/user_declined']);
        expect(fake.releasedKeys, ['trip:1']);
        expect(fake.checkedStarts, hasLength(1));
        expect(fake.monitorCalls, isNot(contains('stopTripMonitor')));
      },
    );

    _remoteTripTest(
      'Back during Android start does not issue an unconditional stop',
      (tester, repository, fake) async {
        fake.checkedReply = Completer<void>();
        fake.rechecks.single.complete(_RemoteTripScreen.opened());
        await _frames(tester);
        expect(fake.checkedStarts, hasLength(1));
        Navigator.of(tester.element(find.byType(RouteDetailScreen))).pop();
        await _frames(tester, 8);
        expect(find.byType(RouteDetailScreen), findsNothing);
        fake.checkedReply!.complete();
        await _frames(tester, 8);
        expect(fake.reports, ['declined/user_declined']);
        expect(fake.releasedKeys, ['trip:1']);
        expect(fake.monitorCalls, isNot(contains('stopTripMonitor')));
      },
    );

    for (final changed in [false, true]) {
      _remoteTripTest(
        'Back releases the trips this screen set up, and only those (changed: $changed)',
        (tester, repository, fake) async {
          fake.rechecks.single.complete(_RemoteTripScreen.opened());
          await _frames(tester);
          expect(fake.reports, ['started/null']);
          if (changed) {
            await _riderChangesBoardingStop(tester);
            expect(fake.normalStarts.last['boardingStopId'], 5);
          }
          expect(fake.releases, isEmpty);
          Navigator.of(tester.element(find.byType(RouteDetailScreen))).pop();
          await _frames(tester, 8);
          // The change can still be on its way to the service, which then
          // tracks the request's trip until it gets there: both are named.
          final setUp = {
            fake.checkedStarts.single['tripSessionId'],
            if (changed) fake.normalStarts.last['tripSessionId'],
          };
          expect(setUp, hasLength(changed ? 2 : 1));
          expect(fake.releases.single, unorderedEquals(setUp));
          expect(fake.monitorCalls, isNot(contains('stopTripMonitor')));
        },
      );
    }

    _remoteTripTest(
      'Back releases the trip from a direction that has no stops to show',
      outboundStops: false,
      (tester, repository, fake) async {
        fake.rechecks.single.complete(_RemoteTripScreen.opened());
        await _frames(tester);
        expect(fake.reports, ['started/null']);
        await tester.tap(find.widgetWithText(Tab, '去程'));
        await _frames(tester, 8);
        expect(fake.normalStarts.where((sent) => sent['pathId'] == 0), isEmpty);
        Navigator.of(tester.element(find.byType(RouteDetailScreen))).pop();
        await _frames(tester, 8);
        expect(fake.releases, [
          [fake.checkedStarts.single['tripSessionId']],
        ]);
      },
    );

    _remoteTripTest(
      'a start never heard back from is not left to run after it was given up',
      (tester, repository, fake) async {
        fake.startUnanswered = true;
        fake.rechecks.single.complete(_RemoteTripScreen.opened());
        await _frames(tester);
        expect(fake.reports, ['failed/other']);
        expect(fake.releases, [
          [fake.checkedStarts.single['tripSessionId']],
        ]);
        expect(fake.monitorCalls, isNot(contains('stopTripMonitor')));
      },
    );

    _remoteTripTest(
      'a trip confirmed while a page covers the screen starts once it is back',
      (tester, repository, fake) async {
        final navigator = Navigator.of(
          tester.element(find.byType(RouteDetailScreen)),
        );
        unawaited(
          navigator.push(
            MaterialPageRoute<void>(
              builder: (_) => const Scaffold(body: Text('另一頁')),
            ),
          ),
        );
        await _frames(tester, 8);
        fake.rechecks.single.complete(_RemoteTripScreen.opened());
        await _frames(tester);
        expect(fake.checkedStarts, isEmpty);
        expect(fake.reports, isEmpty);

        navigator.pop();
        await _frames(tester, 8);
        expect(fake.rechecks, hasLength(2), reason: 'it may have closed since');
        fake.rechecks.last.complete(_RemoteTripScreen.opened());
        await _frames(tester);
        expect(fake.checkedStarts, hasLength(1));
        expect(fake.reports, ['started/null']);
      },
    );

    _remoteTripTest(
      'a trip confirmed while the app is in the background starts once it is back',
      (tester, repository, fake) async {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        fake.rechecks.single.complete(_RemoteTripScreen.opened());
        await _frames(tester);
        expect(fake.checkedStarts, isEmpty);
        expect(fake.reports, isEmpty);

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await _frames(tester);
        expect(fake.rechecks, hasLength(2), reason: 'it may have closed since');
        fake.rechecks.last.complete(_RemoteTripScreen.opened());
        await _frames(tester);
        expect(fake.checkedStarts, hasLength(1));
        expect(fake.reports, ['started/null']);
      },
    );

    for (final drawerOpen in [false, true]) {
      _remoteTripTest(
        'a request that closed hands back to the page underneath (drawer open: $drawerOpen)',
        (tester, repository, fake) async {
          if (drawerOpen) {
            await tester.tap(find.byTooltip('背景乘車提醒'));
            await _frames(tester);
          }
          expect(fake.timesBackOnTop, 0);
          fake.rechecks.single.complete(
            _RemoteTripScreen.json({'code': 'trip_request_closed'}, 409),
          );
          await _frames(tester, 8);
          expect(find.byType(RouteDetailScreen), findsNothing);
          expect(fake.timesBackOnTop, 1);
          expect(fake.reports, isEmpty);
        },
      );
    }

    _remoteTripTest(
      'an iOS start that spans a stop change is not reported for the old trip',
      ios: true,
      (tester, repository, fake) async {
        fake.rechecks.single.complete(_RemoteTripScreen.opened());
        await _frames(tester);
        expect(fake.activityStarts, greaterThanOrEqualTo(1));
        expect(fake.reports, isEmpty);
        await _riderChangesBoardingStop(tester);
        fake.activityStart.complete('request-activity');
        await _frames(tester);
        expect(fake.reports, ['declined/user_declined']);
        expect(LiveActivityService.activeActivityId, 'rider-activity');
      },
    );

    _remoteTripTest(
      'an iOS start the rider turned away from leaves no Live Activity behind',
      ios: true,
      (tester, repository, fake) async {
        fake.rechecks.single.complete(_RemoteTripScreen.opened());
        await _frames(tester);
        expect(fake.activityStarts, 1);
        // The other direction is not a trip set up in its place: nothing
        // would update an activity left showing it.
        await tester.tap(find.widgetWithText(Tab, '去程'));
        await _frames(tester, 8);
        fake.activityStart.complete('request-activity');
        await _frames(tester, 8);
        expect(fake.reports, ['declined/user_declined']);
        expect(LiveActivityService.isActive, isFalse);
        expect(fake.endedActivities, contains('rider-activity'));
      },
    );

    _remoteTripTest(
      'an iOS page without a trip does not follow the rider in the background',
      ios: true,
      (tester, repository, fake) async {
        final location = GeolocatorPlatform.instance as _LiveActivityLocation;
        await tester.tap(find.widgetWithText(Tab, '去程'));
        await _frames(tester, 8);
        fake.rechecks.single.complete(_RemoteTripScreen.opened());
        await _frames(tester);
        expect(fake.reports, ['declined/user_declined']);
        expect(fake.activityStarts, 0);
        expect(location.isFollowed, isTrue);

        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        expect(location.isFollowed, isFalse);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await _frames(tester);
        expect(location.isFollowed, isTrue);
      },
    );

    _remoteTripTest(
      'a request BusAPI cannot confirm now does not start, and can be tried again',
      (tester, repository, fake) async {
        // The stops are applied and the start asks BusAPI once more.
        expect(fake.rechecks, hasLength(1));
        fake.rechecks.single.complete(_RemoteTripScreen.json({}, 503));
        await _frames(tester);

        expect(fake.checkedStarts, isEmpty);
        expect(fake.reports, isEmpty, reason: 'nothing is known to report');
        expect(
          find.text('無法向伺服器確認這個乘車追蹤要求（可能沒有網路或尚未登入），所以沒有開始追蹤。'),
          findsOneWidget,
        );

        await tester.tap(find.text('重試'));
        await _frames(tester);
        expect(fake.rechecks, hasLength(2));
        fake.rechecks.last.complete(_RemoteTripScreen.opened());
        await _frames(tester);

        expect(fake.checkedStarts.single['boardingStopId'], 3);
        expect(fake.checkedStarts.single['destinationStopId'], 8);
        expect(fake.reports, ['started/null']);
      },
    );

    _remoteTripTest(
      'the retry offered goes when coming back to the app tries again by itself',
      (tester, repository, fake) async {
        fake.rechecks.single.complete(_RemoteTripScreen.json({}, 503));
        await _frames(tester);
        expect(find.text('重試'), findsOneWidget);

        await _resumeRoute(tester);
        expect(fake.rechecks, hasLength(2));
        await _frames(tester, 8);
        expect(find.text('重試'), findsNothing);

        fake.rechecks.last.complete(_RemoteTripScreen.opened());
        await _frames(tester);
        expect(fake.reports, ['started/null']);
      },
    );

    _remoteTripTest(
      'stops the rider changes while BusAPI is asked are not started as the request',
      (tester, repository, fake) async {
        await _riderChangesBoardingStop(tester);
        expect(fake.checkedStarts, isEmpty);

        fake.rechecks.single.complete(_RemoteTripScreen.opened());
        await _frames(tester);

        expect(
          fake.checkedStarts,
          isEmpty,
          reason: 'the stops on screen are not the ones confirmed',
        );
        expect(fake.reports, ['declined/user_declined']);
      },
    );

    _remoteTripTest(
      'clearing the destination during verification declines an available trip',
      (tester, repository, fake) async {
        await tester.tap(find.byTooltip('背景乘車提醒'));
        await _frames(tester);
        await tester.tap(find.text('清除下車提醒'));
        await _frames(tester, 8);

        fake.rechecks.single.complete(_RemoteTripScreen.opened());
        await _frames(tester);

        expect(fake.checkedStarts, isEmpty);
        expect(fake.monitorCalls, isNot(contains('startOrUpdateTripMonitor')));
        expect(fake.reports, ['declined/user_declined']);
      },
    );

    _remoteTripTest(
      'closing without having started leaves the trip being tracked alone',
      (tester, repository, fake) async {
        // The rider chooses a stop while the request is checked; nothing is
        // sent to the monitor for it, which may be tracking another trip.
        await _riderChangesBoardingStop(tester);
        fake.monitorCalls.clear();

        fake.rechecks.single.complete(
          _RemoteTripScreen.json({'code': 'trip_request_closed'}, 409),
        );
        await _frames(tester, 8);

        expect(find.byType(RouteDetailScreen), findsNothing);
        expect(fake.monitorCalls, isNot(contains('stopTripMonitor')));
        expect(fake.monitorCalls, isNot(contains('startOrUpdateTripMonitor')));
      },
    );

    _remoteTripTest(
      'a request for a boarding stop the route does not have is not started',
      boardStop: 99,
      (tester, repository, fake) async {
        expect(fake.rechecks, isEmpty);
        expect(fake.checkedStarts, isEmpty);
        expect(fake.reports, ['failed/route_unavailable']);
      },
    );
  });
}
