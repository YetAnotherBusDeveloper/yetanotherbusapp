import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:taiwanbus_flutter/app/bus_app.dart';
import 'package:taiwanbus_flutter/core/app_controller.dart';
import 'package:taiwanbus_flutter/core/app_route_observer.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/screens/favorites_screen.dart';
import 'package:taiwanbus_flutter/screens/home_favorites_view.dart';
import 'package:taiwanbus_flutter/screens/route_detail_screen.dart';

import 'support/ad_test_controller.dart';
import 'support/fake_location.dart';
import 'support/memory_bus_repository.dart';

Map<String, Object> _stop(int key, String route, String name) => {
  'type': 'boarding',
  'provider': 'tpe',
  'routeKey': key,
  'pathId': 0,
  'stopId': 1,
  'routeId': 'TPE$key',
  'routeName': route,
  'stopName': name,
};

/// The same boarding stop with the stop to get off at.
Map<String, Object> _trip(int key, String route, String name, int to) => {
  ..._stop(key, route, name),
  'destinationPathId': 0,
  'destinationStopId': to,
};

Map<String, Object> _station(String id, String name) => {
  'type': 'station',
  'provider': 'tpe',
  'stationId': 'station-$id',
  'stationName': name,
};

/// Route 307 opened at its stop around this time on each of the last days.
String _usual307() {
  final now = DateTime.now().millisecondsSinceEpoch;
  return jsonEncode([
    {
      'provider': 'tpe',
      'routeKey': 1,
      'pathId': 0,
      'routeName': '307',
      'totalOpens': 10,
      'lastOpenedAtMs': now - Duration.millisecondsPerDay,
      'visits': [
        for (var day = 1; day <= 10; day++)
          {'t': now - day * Duration.millisecondsPerDay, 's': 1},
      ],
    },
  ]);
}

MemoryBusRepository _repository() => MemoryBusRepository()
  ..addRoute(1, '307', '撫遠街', '捷運西門站', sec: 130)
  ..addRoute(2, '234', '板橋', '捷運西門站', sec: 570)
  ..addStation('10', '臺北車站', arrivals: [('669', '臺大醫院', 750)])
  ..addStation(
    '11',
    '捷運西門站',
    arrivals: [('234', '板橋', 570), ('307', '撫遠街', 130)],
  );

class _Pushes extends NavigatorObserver {
  Route<dynamic>? last;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      last = route;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const homeChannel = MethodChannel(
    'tw.avianjay.taiwanbus.flutter/home_integration',
  );
  late GeolocatorPlatform originalLocation;
  late FakeLocation location;

  setUp(() {
    originalLocation = GeolocatorPlatform.instance;
    GeolocatorPlatform.instance = location = FakeLocation();
    messenger.setMockMethodCallHandler(homeChannel, (_) async => null);
  });
  tearDown(() {
    GeolocatorPlatform.instance = originalLocation;
    messenger.setMockMethodCallHandler(homeChannel, null);
  });

  Future<AppController> pumpHome(
    WidgetTester tester,
    MemoryBusRepository repository, {
    Map<String, List<Map<String, Object>>> favorites = const {},
    String? usage,
    Map<String, Object> preferences = const {},
    NavigatorObserver? observer,
  }) async {
    SharedPreferences.setMockInitialValues({
      'favorite_groups': jsonEncode(favorites),
      'favorite_group_kinds': jsonEncode({
        for (final group in favorites.keys) group: 'mixed',
      }),
      'route_usage_profiles': ?usage,
      ...preferences,
    });
    final controller = await createAdTestController(repository: repository);
    await controller.initializeForFirstFrame();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      AppControllerScope(
        controller: controller,
        child: MaterialApp(
          locale: const Locale('zh', 'TW'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          navigatorObservers: [appRouteObserver, ?observer],
          home: const Scaffold(body: HomeFavoritesView()),
        ),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    return controller;
  }

  Future<void> close(WidgetTester tester) =>
      tester.pumpWidget(const SizedBox.shrink());

  Finder row(String favorite) =>
      find.byKey(ValueKey('home-favorite-$favorite'));

  Finder within(String favorite, String text) => find.descendant(
    of: row(favorite),
    matching: find.text(text, findRichText: true),
  );

  Future<void> openTab(WidgetTester tester, String name) async {
    await tester.tap(find.text(name));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> openMore(WidgetTester tester, String action) async {
    await tester.tap(find.byIcon(Icons.more_horiz_rounded));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 80));
    }
    await tester.tap(find.text(action));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 80));
    }
  }

  testWidgets('shows the saved stops with live times at once', (tester) async {
    await pumpHome(
      tester,
      _repository(),
      favorites: {
        '通勤': [
          _stop(2, '234', '捷運西門站'),
          _station('10', '臺北車站'),
          _stop(1, '307', '捷運西門站'),
        ],
      },
      usage: _usual307(),
    );

    final (slow, station, soon) = (
      'tpe:2:0:1',
      'station:tpe:station-10',
      'tpe:1:0:1',
    );
    for (final (favorite, time, bus, place) in [
      (slow, '9分', '234 往 板橋', '捷運西門站'),
      (station, '12分', '669 往 臺大醫院', '臺北車站'),
      (soon, '2分', '307 往 撫遠街', '捷運西門站'),
    ]) {
      expect(within(favorite, time), findsOneWidget);
      expect(within(favorite, bus), findsOneWidget);
      expect(within(favorite, place), findsOneWidget);
    }
    // In the order they were saved, one below the other, time first.
    expect(tester.getRect(row(slow)).bottom, tester.getRect(row(station)).top);
    expect(tester.getRect(row(station)).bottom, tester.getRect(row(soon)).top);
    expect(
      tester.getRect(within(slow, '9分')).right,
      lessThan(tester.getRect(within(slow, '捷運西門站')).left),
    );
    await close(tester);
  });

  testWidgets('the usual bus is in the first tab, above the stops around', (
    tester,
  ) async {
    final repository = _repository();
    await pumpHome(
      tester,
      repository,
      favorites: {
        '回家': [_stop(2, '234', '捷運西門站')],
      },
      usage: _usual307(),
    );
    // The app opens with what was saved, and asks only about that.
    expect(row('tpe:1:0:1'), findsNothing);
    expect(repository.liveRouteIds.last, ['TPE2']);

    await openTab(tester, '推薦');
    expect(within('tpe:1:0:1', '2分'), findsOneWidget);
    expect(repository.liveRouteIds.last, ['TPE1']);
    expect(
      tester.getRect(row('tpe:1:0:1')).bottom,
      lessThan(tester.getRect(find.text('臺北車站')).top),
    );
    await close(tester);

    // Looking around does not change what the app opens with.
    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getString('home_favorite_group'), isNull);
  });

  testWidgets('the usual bus goes where the last open group goes', (
    tester,
  ) async {
    final pushes = _Pushes();
    await pumpHome(
      tester,
      _repository(),
      favorites: {
        '上班': [_trip(1, '307', '捷運西門站', 7)],
        '回家': [_trip(1, '307', '捷運西門站', 9)],
      },
      usage: _usual307(),
      preferences: {'home_favorite_group': '回家'},
      observer: pushes,
    );
    await openTab(tester, '推薦');
    await tester.tap(row('tpe:1:0:1'));
    final page = (pushes.last! as MaterialPageRoute<void>).builder(
      tester.element(find.byType(HomeFavoritesView)),
    );
    expect((page as RouteDetailScreen).initialDestinationStopId, 9);
    // Gone before the page is ever built.
    await close(tester);
  });

  testWidgets('a tap opens the route', (tester) async {
    final pushes = _Pushes();
    await pumpHome(
      tester,
      _repository(),
      favorites: {
        '通勤': [_stop(2, '234', '捷運西門站'), _stop(1, '307', '捷運西門站')],
      },
      observer: pushes,
    );
    await tester.tap(row('tpe:2:0:1'));
    final page = (pushes.last! as MaterialPageRoute<void>).builder(
      tester.element(find.byType(HomeFavoritesView)),
    );
    expect((page as RouteDetailScreen).routeKey, 2);
    // Gone before the page is ever built.
    await close(tester);
  });

  testWidgets('the list gets at least twice the room of the header', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(393, 852)
      ..devicePixelRatio = 1
      ..padding = const FakeViewPadding(top: 59, bottom: 34);
    addTearDown(tester.view.reset);
    await pumpHome(
      tester,
      _repository(),
      favorites: {
        '通勤': [_stop(2, '234', '捷運西門站')],
      },
    );
    final list = tester.getRect(find.byType(TabBarView));
    expect(list.height, greaterThanOrEqualTo(list.top * 2));
    expect(tester.getRect(row('tpe:2:0:1')).top, list.top);
    await close(tester);
  });

  testWidgets('large text fits', (tester) async {
    tester.view
      ..physicalSize = const Size(320, 568)
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await pumpHome(
      tester,
      _repository(),
      favorites: {
        '通勤': [_stop(2, '234', '捷運西門站'), _station('10', '臺北車站')],
      },
    );
    expect(tester.takeException(), isNull);
    await openTab(tester, '推薦');
    expect(tester.takeException(), isNull);
    await close(tester);
  });

  testWidgets('empty groups can still be managed', (tester) async {
    await pumpHome(tester, _repository(), favorites: {'通勤': []});
    expect(find.text('通勤'), findsNothing);
    await openMore(tester, '管理最愛');
    expect(find.byType(FavoritesScreen), findsOneWidget);
    await close(tester);
  });

  testWidgets('the menu has everything else', (tester) async {
    await pumpHome(tester, _repository());
    await tester.tap(find.byIcon(Icons.menu_rounded));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 80));
    }
    for (final name in ['附近站牌', '公車地圖', '公告', '資料庫與下載', '設定']) {
      expect(find.text(name).hitTestable(), findsOneWidget);
    }
    await close(tester);
  });

  testWidgets('groups are tabs, and the last one opens next time', (
    tester,
  ) async {
    final favorites = {
      '通勤': [_stop(1, '307', '捷運西門站')],
      '空的': <Map<String, Object>>[],
      '回家': [_stop(2, '234', '捷運西門站')],
    };
    await pumpHome(tester, _repository(), favorites: favorites);
    expect(find.text('空的'), findsNothing);
    expect(find.text('2分'), findsOneWidget);

    // Swiping goes to the next one, like a tap on it.
    await tester.fling(find.byType(TabBarView), const Offset(-300, 0), 1200);
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 80));
    }
    expect(find.text('2分'), findsNothing);
    expect(find.text('9分'), findsOneWidget);
    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getString('home_favorite_group'), '回家');
    await close(tester);

    await pumpHome(
      tester,
      _repository(),
      favorites: favorites,
      preferences: {'home_favorite_group': '回家'},
    );
    expect(find.text('9分'), findsOneWidget);
    await close(tester);
  });

  testWidgets('keeps the last times and says so when an update fails', (
    tester,
  ) async {
    final repository = _repository();
    await pumpHome(
      tester,
      repository,
      favorites: {
        '通勤': [_stop(2, '234', '捷運西門站')],
      },
    );
    final requests = repository.liveRequests;

    repository.offline = true;
    await tester.pump(const Duration(seconds: 11));
    await tester.pump(const Duration(milliseconds: 50));
    expect(repository.liveRequests, greaterThan(requests));
    expect(find.text('9分'), findsOneWidget);
    expect(find.text('即時資訊更新失敗'), findsOneWidget);
    await close(tester);
  });

  testWidgets('updates by itself only while the switch is on', (tester) async {
    final repository = _repository();
    await pumpHome(
      tester,
      repository,
      favorites: {
        '通勤': [_stop(2, '234', '捷運西門站')],
      },
    );
    await tester.pump(const Duration(seconds: 11));
    await tester.pump(const Duration(milliseconds: 50));
    expect(repository.liveRequests, greaterThan(1));

    await openMore(tester, '自動更新');
    final requests = repository.liveRequests;
    // Old times stop running down, so their age is shown.
    expect(find.textContaining('上次更新'), findsOneWidget);
    await tester.pump(const Duration(seconds: 60));
    expect(repository.liveRequests, requests);

    // Pulling down still updates.
    await tester.fling(row('tpe:2:0:1'), const Offset(0, 400), 1000);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 400));
    }
    expect(repository.liveRequests, requests + 1);
    await close(tester);

    // The choice is kept for the next time.
    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getBool('home_auto_update'), isFalse);
    final later = _repository();
    await pumpHome(
      tester,
      later,
      favorites: {
        '通勤': [_stop(2, '234', '捷運西門站')],
      },
      preferences: {'home_auto_update': false},
    );
    // Opening the screen always asks once.
    expect(find.text('9分'), findsOneWidget);
    expect(later.liveRequests, 1);
    await tester.pump(const Duration(seconds: 60));
    expect(later.liveRequests, 1);
    await close(tester);
  });

  testWidgets('asks for no times while another page covers it', (tester) async {
    final repository = _repository();
    await pumpHome(
      tester,
      repository,
      favorites: {
        '通勤': [_stop(2, '234', '捷運西門站')],
      },
    );
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.push(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final requests = repository.liveRequests;
    await tester.pump(const Duration(seconds: 40));
    expect(repository.liveRequests, requests);

    navigator.pop();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(repository.liveRequests, greaterThan(requests));
    await close(tester);
  });

  testWidgets('with nothing saved, a heart saves a stop around you', (
    tester,
  ) async {
    final controller = await pumpHome(tester, _repository());

    expect(find.text('臺北車站'), findsOneWidget);
    expect(find.text('捷運西門站'), findsOneWidget);
    // The next bus of each route, soonest first.
    expect(
      tester.getTopLeft(find.text('307')).dx,
      lessThan(tester.getTopLeft(find.text('234')).dx),
    );

    await tester.tap(find.byIcon(Icons.favorite_border_rounded).last);
    for (var i = 0; i < 8; i++) {
      // Saving also calls platform channels, which answer in real time.
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 60));
    }
    expect(controller.favoriteGroupNames, ['收藏']);
    expect(
      controller.favoritesInGroup('收藏').single.stableKey,
      'station:tpe:station-11',
    );
    // The other one can still be saved, and the saved one has its own tab.
    expect(find.text('臺北車站'), findsOneWidget);
    await openTab(tester, '收藏');
    expect(within('station:tpe:station-11', '2分'), findsOneWidget);
    await close(tester);
  });

  testWidgets('at night a saved stop does not hide the ones around it', (
    tester,
  ) async {
    await pumpHome(
      tester,
      MemoryBusRepository()
        ..addStation('10', '臺北車站', arrivals: [('669', '臺大醫院', null)])
        ..addStation('11', '捷運西門站', arrivals: [('234', '板橋', null)]),
      favorites: {
        '通勤': [_station('11', '捷運西門站')],
      },
    );
    await openTab(tester, '推薦');
    expect(find.text('臺北車站'), findsOneWidget);
    expect(find.text('捷運西門站'), findsOneWidget);
    // Said once for all of them.
    expect(find.text('目前沒有即將抵達班次'), findsOneWidget);
    await close(tester);
  });

  testWidgets('asks for the location only when the button is tapped', (
    tester,
  ) async {
    location.permission = LocationPermission.denied;
    await pumpHome(tester, _repository());
    expect(location.requests, 0);
    expect(find.text('臺北車站'), findsNothing);

    await tester.tap(find.text('找附近的站牌'));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    expect(location.requests, 1);
    expect(find.text('臺北車站'), findsOneWidget);
    await close(tester);
  });
}
