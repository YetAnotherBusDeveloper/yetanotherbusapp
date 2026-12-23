import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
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

  double top(WidgetTester tester, String favorite) =>
      tester.getTopLeft(find.byKey(ValueKey('home-favorite-$favorite'))).dy;

  testWidgets('shows live times at once, with the usual bus first', (
    tester,
  ) async {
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

    expect(find.text('2分'), findsOneWidget);
    expect(find.text('9分'), findsOneWidget);
    expect(find.text('12分'), findsOneWidget);
    expect(find.text('往 撫遠街'), findsOneWidget);
    expect(find.text('669'), findsOneWidget);
    expect(find.text('往 臺大醫院'), findsOneWidget);
    // Said once for each place, not in every row.
    expect(find.text('捷運西門站'), findsOneWidget);
    expect(find.text('常搭'), findsOneWidget);
    // Lifted to the top, not listed twice; the others keep their order.
    expect(top(tester, 'tpe:1:0:1'), lessThan(top(tester, 'tpe:2:0:1')));
    expect(
      top(tester, 'tpe:2:0:1'),
      lessThan(top(tester, 'station:tpe:station-10')),
    );
    await close(tester);
  });

  testWidgets('a usual bus from outside the group is updated in one request', (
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

    expect(find.text('常搭'), findsOneWidget);
    expect(repository.liveRouteIds.last, unorderedEquals(['TPE1', 'TPE2']));
    await close(tester);
  });

  testWidgets('the usual bus goes where the open group goes', (tester) async {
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
    expect(find.text('常搭'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('home-favorite-tpe:1:0:1')));
    final page = (pushes.last! as MaterialPageRoute<void>).builder(
      tester.element(find.byType(HomeFavoritesView)),
    );
    expect((page as RouteDetailScreen).initialDestinationStopId, 9);
    // Gone before the page is ever built.
    await close(tester);
  });

  testWidgets('a tap shows a bus on the map, and another one opens its route', (
    tester,
  ) async {
    final pushes = _Pushes();
    await pumpHome(
      tester,
      _repository(),
      favorites: {
        '通勤': [_stop(2, '234', '捷運西門站'), _stop(1, '307', '捷運西門站')],
      },
      observer: pushes,
    );
    final home = pushes.last;
    final slow = find.byKey(const ValueKey('home-favorite-tpe:2:0:1'));
    final soon = find.byKey(const ValueKey('home-favorite-tpe:1:0:1'));
    SemanticsNode row(Finder finder) => tester.getSemantics(
      find.descendant(of: finder, matching: find.byType(InkWell)),
    );
    // The bus that comes first is the one to look at.
    expect(row(soon), isSemantics(isSelected: true));
    expect(row(slow), isSemantics(isSelected: false));

    await tester.tap(slow);
    await tester.pump(const Duration(milliseconds: 300));
    expect(row(slow), isSemantics(isSelected: true));
    expect(row(soon), isSemantics(isSelected: false));
    expect(pushes.last, same(home));

    await tester.tap(slow);
    final page = (pushes.last! as MaterialPageRoute<void>).builder(
      tester.element(find.byType(HomeFavoritesView)),
    );
    expect((page as RouteDetailScreen).routeKey, 2);
    // Gone before the page is ever built.
    await close(tester);
  });

  testWidgets('empty groups can still be managed', (tester) async {
    await pumpHome(tester, _repository(), favorites: {'通勤': []});
    await tester.tap(find.byIcon(Icons.edit_outlined));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 80));
    }
    expect(find.byType(FavoritesScreen), findsOneWidget);
    await close(tester);

    // Somebody new has nothing to manage.
    await pumpHome(tester, _repository());
    expect(find.byIcon(Icons.edit_outlined), findsNothing);
    await close(tester);
  });

  testWidgets('groups are buttons, and the last one opens next time', (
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

    await tester.tap(find.text('回家'));
    for (var i = 0; i < 4; i++) {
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
    expect(find.text('自動更新中'), findsOneWidget);
    final requests = repository.liveRequests;

    repository.offline = true;
    await tester.pump(const Duration(seconds: 11));
    await tester.pump(const Duration(milliseconds: 50));
    expect(repository.liveRequests, greaterThan(requests));
    expect(find.text('9分'), findsOneWidget);
    expect(find.text('即時資訊更新失敗'), findsOneWidget);
    expect(find.text('自動更新中'), findsOneWidget);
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
    final requests = repository.liveRequests;
    expect(requests, greaterThan(1));

    await tester.tap(find.text('自動更新中'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('自動更新已關閉'), findsOneWidget);
    // Old times stop running down, so their age is shown.
    expect(find.textContaining('上次更新'), findsOneWidget);
    expect(
      tester.getSemantics(find.text('自動更新已關閉')),
      isSemantics(isToggled: false),
    );
    await tester.pump(const Duration(seconds: 60));
    expect(repository.liveRequests, requests);

    // Pulling down still updates.
    await tester.fling(find.text('往 板橋'), const Offset(0, 400), 1000);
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
    expect(
      find.byKey(const ValueKey('home-favorite-station:tpe:station-11')),
      findsOneWidget,
    );
    expect(find.text('臺北車站'), findsNothing);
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
