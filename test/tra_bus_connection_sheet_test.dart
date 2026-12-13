import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:taiwanbus_flutter/app/bus_app.dart';
import 'package:taiwanbus_flutter/core/bus_repository.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/core/transit_repository.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/screens/tra_screen.dart';
import 'package:taiwanbus_flutter/widgets/tra_bus_connection_sheet.dart';

import 'support/ad_test_controller.dart';

class _Observer extends NavigatorObserver {
  Route<dynamic>? last;
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    last = route;
  }
}

class _Buses extends BusRepository {
  _Buses({required super.client});
  final queries = <(BusProvider, double, double, double, int)>[];

  @override
  Future<List<NearbyStopResult>> fetchNearbyStops({
    required BusProvider provider,
    required double latitude,
    required double longitude,
    double radiusMeters = 500,
    int limit = 20,
  }) async {
    queries.add((provider, latitude, longitude, radiusMeters, limit));
    if (provider == BusProvider.tnn) {
      return [
        NearbyStopResult(
          route: RouteSummary.fromMap({
            'route_id': 'TNN150932',
            'route_key': 932,
            'provider': 'tnn',
            'route_name': '黃9',
            'sequence': 1,
            'description': '新營',
          }),
          stop: const StopInfo(
            routeKey: 932,
            pathId: 1,
            stopId: 8563,
            stopName: '南靖火車站',
            sequence: 6,
            lat: 23.41372,
            lon: 120.38596,
          ),
          distanceMeters: 66.95,
        ),
      ];
    }
    if (provider != BusProvider.txg) return [];
    return [
      for (final path in [0, 1])
        NearbyStopResult(
          route: RouteSummary.fromMap({
            'route_id': 'TXG101',
            'route_key': 101,
            'provider': 'txg',
            'route_name': '101',
            'sequence': path,
            'description': path == 1 ? '公共資訊圖書館' : '高鐵臺中站',
          }),
          stop: StopInfo(
            routeKey: 101,
            pathId: path,
            stopId: 88,
            stopName: '臺中車站（民族路）',
            sequence: 4,
            lat: 24.136,
            lon: 120.686,
          ),
          distanceMeters: 120,
        ),
    ];
  }
}

class _Case {
  _Case({this.destination = '3300', this.tightFirst = false});
  final String destination;
  final bool tightFirst;
  final odDates = <String?>[];
  String departure = '09:01';
  String arrival = '09:05';
  String? boardDeparture;
  String boardStation = '1000';
  int boardDirection = 1;
  bool originBoard = true;
  DateTime now = DateTime.utc(2026, 12, 13, 1);
  final observer = _Observer();
  final paths = <String>[];
  late final client = MockClient(_handle);
  late final buses = _Buses(client: client);
  late final rail = TransitRepository(client: client);
  bool boardDown = false;
  bool wrongTerminal = false;
  bool expired = false;
  bool batchDown = false;
  Completer<void>? hold;

  Future<http.Response> _handle(http.Request request) async {
    final path = request.url.path;
    paths.add(path);
    http.Response json(Object data) => http.Response.bytes(
      utf8.encode(jsonEncode(data)),
      200,
      headers: {'content-type': 'application/json'},
    );
    if (path.endsWith('/tra/stations')) {
      return json([
        {'station_id': '1000', 'name': '臺北', 'lat': 25.04, 'lon': 121.5},
        {'station_id': '1010', 'name': '萬華', 'lat': 25.03339, 'lon': 121.49996},
        {'station_id': '1070', 'name': '鶯歌', 'lat': 24.95455, 'lon': 121.35517},
        {'station_id': '4090', 'name': '水上', 'lat': 23.43398, 'lon': 120.39971},
        {'station_id': '4100', 'name': '南靖', 'lat': 23.41344, 'lon': 120.38654},
        {
          'station_id': '3300',
          'name': '臺中',
          'name_en': 'Taichung',
          'lat': 24.136,
          'lon': 120.685,
        },
      ]);
    }
    if (path.endsWith('/tra/timetable/od')) {
      odDates.add(request.url.queryParameters['date']);
      return json([
        {
          'train_no': '123',
          'direction': 1,
          'end_station': '高雄',
          'train_type': '自強',
          'origin_departure': departure,
          'dest_arrival': arrival,
        },
        {
          'train_no': '789',
          'direction': 1,
          'end_station': '高雄',
          'train_type': '自強',
          'origin_departure': '19:10',
          'dest_arrival': '20:40',
        },
      ]);
    }
    if (path.endsWith('/liveboard/1000')) {
      if (!originBoard) return json([]);
      return json([
        {
          'station_id': boardStation,
          'train_no': '123',
          'direction': boardDirection,
          'scheduled_departure': boardDeparture ?? '$departure:00',
          'delay_minutes': 9,
          'end_station': '高雄',
        },
      ]);
    }
    if (path.endsWith('/liveboard/$destination')) {
      await hold?.future;
      if (boardDown) return http.Response('offline', 503);
      return json([
        {
          'station_id': destination,
          'train_no': '123',
          'direction': 1,
          'end_station': wrongTerminal ? '臺南' : '高雄',
          'scheduled_arrival': arrival.length == 5 ? '$arrival:00' : arrival,
          'delay_minutes': 3,
        },
      ]);
    }
    if (path.contains('/batchroutes/')) {
      if (batchDown) return http.Response('unavailable', 503);
      final source = now.subtract(Duration(seconds: expired ? 91 : 0));
      final yellow9 = path.endsWith('/TNN150932/realtime');
      return json({
        'routes': {
          (yellow9 ? 'TNN150932' : 'TXG101'): {
            'paths': [
              for (final pathId in [if (!yellow9) 0, 1])
                {
                  'pathid': pathId,
                  'stops': [
                    {
                      'stopid': yellow9 ? '8563' : '88',
                      'eta': pathId == 1 ? (tightFirst ? 840 : 960) : 720,
                      if (tightFirst && pathId == 1)
                        'etas': [
                          {'eta': 840, 'plate': 'CAA-0001'},
                          {'eta': 960, 'plate': 'CAA-0002'},
                        ],
                      'updated_at': source.toIso8601String(),
                      'eta_reference_at': now.toIso8601String(),
                    },
                  ],
                },
            ],
          },
        },
      });
    }
    return json([]);
  }

  Future<void> showRows(WidgetTester tester, {bool english = false}) async {
    SharedPreferences.setMockInitialValues({});
    final controller = await createAdTestController(repository: buses);
    addTearDown(controller.dispose);
    await controller.storage.saveRailOdSelection(
      'tra',
      origin: '1000',
      dest: destination,
    );
    tester.view.physicalSize = const Size(320, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        locale: english ? const Locale('en') : const Locale('zh', 'TW'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        navigatorObservers: [observer],
        builder: (_, child) =>
            AppControllerScope(controller: controller, child: child!),
        home: TraScreen(
          isActive: true,
          showAdBanner: false,
          repository: rail,
          clock: () => now,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester, {bool english = false}) async {
    await showRows(tester, english: english);
    final action = find.byKey(const ValueKey('tra-bus-123'));
    if (action.evaluate().isEmpty &&
        find.byKey(const ValueKey('tra-past-toggle')).evaluate().isNotEmpty) {
      await tester.tap(find.byKey(const ValueKey('tra-past-toggle')));
      await tester.pumpAndSettle();
    }
    expect(action, findsOneWidget);
    expect(find.byKey(const ValueKey('tra-bus-789')), findsNothing);
    expect(paths.where((p) => p.endsWith('/liveboard/$destination')), isEmpty);
    expect(buses.queries, isEmpty);
    await tester.ensureVisible(action);
    await tester.pumpAndSettle();
    await tester.tap(action);
    if (hold == null) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }
    expect(find.byType(TraBusConnectionSheet), findsOneWidget);
  }
}

void main() {
  testWidgets(
    'a minute-only departure keeps its live delay and exact transfer seconds',
    (tester) async {
      final data = _Case()
        ..now = DateTime.utc(2026, 12, 13, 1, 4)
        ..boardDeparture = '09:01:30'
        ..arrival = '09:10:50';
      await data.showRows(tester);
      // At 09:04 the 09:01 train is late, not a collapsed past service.
      expect(find.byKey(const ValueKey('tra-past-toggle')), findsNothing);
      expect(find.text('晚 9 分'), findsOneWidget);
      expect(find.text('09:10 發車'), findsOneWidget);
      final action = find.byKey(const ValueKey('tra-bus-123'));
      await tester.ensureVisible(action);
      await tester.pumpAndSettle();
      await tester.tap(action);
      await tester.pumpAndSettle();
      // Arrival 09:10:50 + 3 min at the destination + 5 min walk leaves
      // only 70 seconds before 09:20. Never round up to a comfortable transfer.
      final bus = find.byKey(const ValueKey('tra-bus-TXG101-1-88'));
      expect(
        find.descendant(
          of: bus,
          matching: find.textContaining('公車約 09:20 到站 · 時間很趕'),
        ),
        findsOneWidget,
      );
      await tester.ensureVisible(bus);
      await tester.pumpAndSettle();
      await tester.tap(bus);
      await tester.idle();
      final route = Uri.parse(data.observer.last!.settings.name!);
      expect(route.pathSegments, containsAllInOrder(['route', 'txg', '101']));
      expect(route.queryParameters, {
        'routeId': 'TXG101',
        'pathId': '1',
        'stopId': '88',
      });
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final (departure, board, station, direction) in [
    ('09:01', '09:02:00', '1000', 1),
    ('09:01', '09:01:60', '1000', 1),
    ('09:01', '09:01:00', '3300', 1),
    ('09:01', '09:01:00', '1000', 0),
    ('00:01', '24:01:30', '1000', 1),
  ]) {
    testWidgets(
      'reject a mismatched board for $departure ($board, $station, $direction)',
      (tester) async {
        final data = _Case()
          ..now = departure == '00:01'
              ? DateTime.utc(2026, 12, 12, 16, 4)
              : DateTime.utc(2026, 12, 13, 1, 4)
          ..departure = departure
          ..boardDeparture = board
          ..boardStation = station
          ..boardDirection = direction;
        await data.showRows(tester);
        expect(find.byKey(const ValueKey('tra-past-toggle')), findsOneWidget);
        expect(find.byKey(const ValueKey('tra-train-123')), findsNothing);
        expect(find.text('晚 9 分'), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'TRA OD to station board to one live batch to exact bus platform',
    (tester) async {
      final data = _Case();
      await data.open(tester);
      expect(
        data.paths.where((p) => p.endsWith('/liveboard/3300')),
        hasLength(1),
      );
      expect(data.buses.queries, [
        (BusProvider.txg, 24.136, 120.685, 500.0, 25),
      ]);
      expect(data.paths.where((p) => p.contains('/batchroutes/')), [
        '/api/v1/batchroutes/TXG101/realtime',
      ]);
      expect(find.textContaining('下車站看板顯示晚 3 分，推估 09:08'), findsOneWidget);
      expect(find.textContaining('公車約 09:16 到站'), findsOneWidget);
      expect(find.textContaining('可能還有約 3 分鐘餘裕'), findsOneWidget);
      expect(find.textContaining('這班可能趕不上'), findsOneWidget);
      final choice = find.byKey(const ValueKey('tra-bus-TXG101-1-88'));
      final missed = find.byKey(const ValueKey('tra-bus-TXG101-0-88'));
      expect(
        tester.getTopLeft(choice).dy,
        lessThan(tester.getTopLeft(missed).dy),
      );
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(choice);
      await tester.pumpAndSettle();
      // Verify the actual navigation arguments, not the next screen's
      // unrelated platform services (notifications, desktop presence).
      await tester.tap(choice);
      await tester.idle();
      final location = Uri.parse(data.observer.last!.settings.name!);
      expect(
        location.pathSegments,
        containsAllInOrder(['route', 'txg', '101']),
      );
      expect(location.queryParameters, {
        'routeId': 'TXG101',
        'pathId': '1',
        'stopId': '88',
      });
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final (id, city) in [
    ('1010', BusProvider.tpe),
    ('1070', BusProvider.nwt),
    ('4090', BusProvider.cyq),
  ]) {
    testWidgets('TRA $id only looks up the station municipality', (
      tester,
    ) async {
      final data = _Case(destination: id);
      await data.open(tester);
      expect(data.buses.queries.single.$1, city);
      expect(
        data.paths.where((p) => p.endsWith('/liveboard/$id')),
        hasLength(1),
      );
      expect(data.paths.where((p) => p.contains('/batchroutes/')), isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
  testWidgets('Nanjing uses only Tainan and opens the Yellow 9 platform', (
    tester,
  ) async {
    final data = _Case(destination: '4100');
    await data.open(tester);
    expect(data.buses.queries, [
      (BusProvider.tnn, 23.41344, 120.38654, 500.0, 25),
    ]);
    expect(data.paths.where((p) => p.contains('/batchroutes/')), [
      '/api/v1/batchroutes/TNN150932/realtime',
    ]);
    expect(find.textContaining('黃9 · 往 新營'), findsOneWidget);
    expect(find.textContaining('南靖火車站'), findsOneWidget);
    expect(find.textContaining('公車約 09:16 到站'), findsOneWidget);
    final bus = find.byKey(const ValueKey('tra-bus-TNN150932-1-8563'));
    await tester.ensureVisible(bus);
    await tester.pumpAndSettle();
    await tester.tap(bus);
    await tester.idle();
    final route = Uri.parse(data.observer.last!.settings.name!);
    expect(route.pathSegments, containsAllInOrder(['route', 'tnn', '932']));
    expect(route.queryParameters, {
      'routeId': 'TNN150932',
      'pathId': '1',
      'stopId': '8563',
    });
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('TRA shows the safer following bus at the same platform', (
    tester,
  ) async {
    final data = _Case(tightFirst: true);
    await data.open(tester);
    expect(find.textContaining('後續班次約 09:16 到站'), findsOneWidget);
    expect(find.textContaining('可能還有約 3 分鐘餘裕'), findsOneWidget);
    expect(find.textContaining('公車約 09:14 到站'), findsNothing);
    expect(data.paths.where((p) => p.contains('/batchroutes/')), hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Taipei service date, countdown, and picker agree at midnight', (
    tester,
  ) async {
    // The device is still on Dec 12. Taiwan is already Dec 13 at 00:01.
    final data = _Case()
      ..now = DateTime.utc(2026, 12, 12, 16, 1)
      ..departure = '00:02'
      ..arrival = '00:05'
      ..originBoard = false;
    await data.open(tester);
    expect(data.odDates, ['2026-12-13']);
    expect(
      data.paths.where((p) => p.endsWith('/liveboard/1000')),
      hasLength(1),
    );
    expect(find.textContaining('下車站看板顯示晚 3 分，推估 00:08'), findsOneWidget);
    await tester.tap(find.byTooltip('關閉'));
    await tester.pumpAndSettle();
    expect(find.text('1 分後'), findsOneWidget);
    expect(find.byKey(const ValueKey('tra-past-toggle')), findsNothing);

    data.now = data.now.add(const Duration(minutes: 2));
    await tester.pump(const Duration(seconds: 31));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('tra-past-toggle')), findsOneWidget);
    final button = find.byKey(const ValueKey('tra-date'));
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    final picker = tester.widget<DatePickerDialog>(
      find.byType(DatePickerDialog),
    );
    expect(picker.initialDate, DateTime(2026, 12, 13));
    expect(picker.currentDate, DateTime(2026, 12, 13));
    expect(picker.firstDate, DateTime(2026, 12, 12));
    expect(picker.lastDate, DateTime(2026, 12, 27));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'no arrival board means a labelled timetable comparison; expires without polling',
    (tester) async {
      final data = _Case()..boardDown = true;
      await data.open(tester);
      expect(find.textContaining('若列車依表定 09:05'), findsOneWidget);
      expect(find.textContaining('約 6 分鐘餘裕'), findsOneWidget);
      data.now = data.now.add(const Duration(seconds: 46));
      await tester.pump(const Duration(seconds: 46));
      expect(find.textContaining('預估時間已過期'), findsOneWidget);
      expect(find.textContaining('餘裕'), findsNothing);
      expect(
        data.paths.where((p) => p.endsWith('/liveboard/3300')),
        hasLength(1),
      );
      expect(data.buses.queries, hasLength(1));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('wrong train destination never leads to nearby or bus requests', (
    tester,
  ) async {
    final data = _Case()..wrongTerminal = true;
    await data.open(tester);
    expect(find.textContaining('無法核對'), findsOneWidget);
    expect(data.buses.queries, isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'fresh receipt cannot revive old bus data; English UI stays narrow',
    (tester) async {
      final data = _Case()..expired = true;
      await data.open(tester, english: true);
      expect(find.textContaining('No usable bus estimates'), findsOneWidget);
      expect(find.textContaining('min to spare'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('no per-route retry storm after a failed batch', (tester) async {
    final data = _Case()..batchDown = true;
    await data.open(tester);
    expect(find.textContaining('附近暫無可比對'), findsOneWidget);
    expect(data.paths.where((p) => p.contains('/realtime')), hasLength(1));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'closing while checking the train cancels the remaining lookups',
    (tester) async {
      final data = _Case()..hold = Completer<void>();
      await data.open(tester);
      await tester.tap(find.byTooltip('關閉'));
      await tester.pumpAndSettle();
      data.hold!.complete();
      await tester.pump();
      await tester.pump();
      expect(data.buses.queries, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
