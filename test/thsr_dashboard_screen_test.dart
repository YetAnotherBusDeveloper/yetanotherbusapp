import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:taiwanbus_flutter/app/bus_app.dart';
import 'package:taiwanbus_flutter/core/transit_repository.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/screens/thsr_dashboard_screen.dart';
import 'package:taiwanbus_flutter/widgets/transit_panels.dart';

import 'support/ad_test_controller.dart';

RailStation _station(String id, String name) => RailStation(
  stationId: id,
  name: name,
  nameEn: name,
  stationClass: '',
  lat: 0,
  lon: 0,
);

const _north = ThsrOdTrain(
  trainNo: '0502',
  direction: 1,
  startStation: 'Taichung',
  endStation: 'Nangang',
  originDeparture: '06:05',
  destArrival: '07:09',
);
const _south = ThsrOdTrain(
  trainNo: '0803',
  direction: 0,
  startStation: 'Nangang',
  endStation: 'Zuoying',
  originDeparture: '06:26',
  destArrival: '07:30',
);

class _Timetables extends TransitRepository {
  final queries = <(String, String, String)>[];
  final requests = <Completer<List<ThsrOdTrain>>>[];

  @override
  Future<List<RailStation>> getThsrStations() async => [
    _station('1040', 'Taichung'),
    _station('1030', 'Hsinchu'),
    _station('1000', 'Taipei'),
  ];

  @override
  Future<List<RailAlert>> getThsrAlerts() async => [];

  @override
  Future<List<ThsrSeatInfo>> getThsrSeats(String stationId) async => [];

  @override
  Future<List<ThsrOdTrain>> getThsrOdTimetable({
    required String origin,
    required String dest,
    String date = '',
  }) {
    queries.add((origin, dest, date));
    final request = Completer<List<ThsrOdTrain>>();
    requests.add(request);
    return request.future;
  }
}

Future<_Timetables> _open(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  final controller = await createAdTestController();
  await controller.initializeForFirstFrame();
  final repo = _Timetables();
  tester.view.physicalSize = const Size(800, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pumpWidget(
    AppControllerScope(
      controller: controller,
      child: MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: ThsrScreen(
          isActive: false,
          showAdBanner: false,
          repository: repo,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return repo;
}

Future<void> _search(WidgetTester tester) async {
  await tester.tap(find.text('Search trains'));
  await tester.pump();
}

Future<void> _reveal(WidgetTester tester, String train) async {
  await tester.pumpAndSettle();
  // This keeps the test independent of the local clock.
  if (find.text(train).evaluate().isEmpty) {
    await tester.tap(find.byKey(const ValueKey('thsr-past-toggle')));
    await tester.pumpAndSettle();
  }
  expect(find.text(train), findsOneWidget);
}

Future<void> _pick(WidgetTester tester, String field, String name) async {
  await tester.tap(find.byKey(ValueKey('thsr-$field-selector')));
  await tester.pumpAndSettle();
  await tester.enterText(
    find.byKey(const ValueKey('rail-picker-search')),
    name,
  );
  await tester.pump(const Duration(milliseconds: 250));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('rail-picker-confirm')));
  await tester.pumpAndSettle();
}

void main() {
  const stale = 'Update failed; showing the previous data';

  testWidgets(
    'same-query failure labels retained trains until a fresh result',
    (tester) async {
      final repo = await _open(tester);
      await _search(tester);
      repo.requests.single.complete([_north]);
      await _reveal(tester, _north.trainNo);

      await _search(tester);
      expect(repo.queries.last, repo.queries.first);
      expect(find.text('Searching...'), findsOneWidget);
      repo.requests.last.completeError(Exception('offline'));
      await tester.pumpAndSettle();
      expect(find.text(stale), findsOneWidget);
      expect(find.text(_north.trainNo), findsOneWidget);
      expect(find.text('No train search yet'), findsNothing);

      await tester.tap(find.text('Try again'));
      await tester.pump();
      expect(repo.queries.last, repo.queries.first);
      repo.requests.last.complete([]);
      await tester.pumpAndSettle();
      expect(find.text(stale), findsNothing);
      expect(find.text(_north.trainNo), findsNothing);
      expect(find.byType(TransitErrorState), findsNothing);
      expect(
        find.text('No trains found for these stations on this date.'),
        findsOneWidget,
      );

      await _search(tester);
      repo.requests.last.completeError(Exception('offline'));
      await tester.pumpAndSettle();
      expect(find.byType(TransitErrorState), findsOneWidget);
      expect(find.text(stale), findsNothing);
      expect(
        find.text('No trains found for these stations on this date.'),
        findsNothing,
      );
    },
  );

  testWidgets('a failed reverse search cannot reuse earlier retained trains', (
    tester,
  ) async {
    final repo = await _open(tester);
    await _search(tester);
    repo.requests.single.complete([_north]);
    await _reveal(tester, _north.trainNo);
    await _search(tester);
    repo.requests.last.completeError(Exception('offline'));
    await tester.pumpAndSettle();
    expect(find.text(stale), findsOneWidget);

    await tester.tap(find.byIcon(Icons.swap_vert_rounded));
    await tester.pumpAndSettle();
    expect(find.text(stale), findsNothing);
    expect(find.text(_north.trainNo), findsNothing);
    await _search(tester);
    repo.requests.last.completeError(Exception('offline'));
    await tester.pumpAndSettle();
    expect(find.byType(TransitErrorState), findsOneWidget);
    expect(find.text(stale), findsNothing);
    expect(find.text(_north.trainNo), findsNothing);
    expect(find.byKey(const ValueKey('thsr-past-toggle')), findsNothing);
  });

  testWidgets('swapping clears the previous direction without auto-searching', (
    tester,
  ) async {
    final repo = await _open(tester);
    await _search(tester);
    repo.requests.single.complete([_north]);
    await _reveal(tester, _north.trainNo);

    await tester.tap(find.byIcon(Icons.swap_vert_rounded));
    await tester.pumpAndSettle();
    expect(find.text(_north.trainNo), findsNothing);
    expect(find.text('No train search yet'), findsOneWidget);
    expect(repo.queries, hasLength(1));

    await _search(tester);
    expect(repo.queries.last, ('1000', '1040', repo.queries.first.$3));
    repo.requests.last.complete([_south]);
    await _reveal(tester, _south.trainNo);
  });

  testWidgets('a late reply cannot refill an edited pair before another tap', (
    tester,
  ) async {
    final repo = await _open(tester);
    await _search(tester);
    await tester.tap(find.byIcon(Icons.swap_vert_rounded));
    await tester.pump();
    repo.requests.single.complete([_north]);
    await tester.pumpAndSettle();

    expect(find.text('No train search yet'), findsOneWidget);
    expect(find.byKey(const ValueKey('thsr-past-toggle')), findsNothing);
    expect(find.text(_north.trainNo), findsNothing);
    expect(repo.queries, hasLength(1));
  });

  testWidgets(
    'an obsolete response cannot finish a new search or restore old rows',
    (tester) async {
      final repo = await _open(tester);
      await _search(tester);
      await tester.tap(find.byIcon(Icons.swap_vert_rounded));
      await tester.pump();
      await _search(tester);
      expect(repo.requests, hasLength(2));

      repo.requests.first.complete([_north]);
      await tester.pump();
      expect(find.text('Searching...'), findsOneWidget);
      expect(find.text('No train search yet'), findsNothing);
      expect(find.text(_north.trainNo), findsNothing);
      repo.requests.last.complete([_south]);
      await _reveal(tester, _south.trainNo);
    },
  );

  testWidgets('a late failure cannot replace a completed reverse search', (
    tester,
  ) async {
    final repo = await _open(tester);
    await _search(tester);
    await tester.tap(find.byIcon(Icons.swap_vert_rounded));
    await tester.pump();
    await _search(tester);
    expect(repo.requests, hasLength(2));
    repo.requests.last.complete([_south]);
    await _reveal(tester, _south.trainNo);
    repo.requests.first.completeError(Exception('late error'));
    await tester.pumpAndSettle();
    expect(find.byType(TransitErrorState), findsNothing);
    expect(find.text(_south.trainNo), findsOneWidget);
  });

  testWidgets(
    'confirming the same station preserves rows; either station change clears them',
    (tester) async {
      final repo = await _open(tester);
      await _search(tester);
      repo.requests.single.complete([_north]);
      await _reveal(tester, _north.trainNo);
      await _pick(tester, 'origin', 'Taichung');
      expect(find.text(_north.trainNo), findsOneWidget);

      await _pick(tester, 'origin', 'Hsinchu');
      expect(find.text('No train search yet'), findsOneWidget);
      await _search(tester);
      expect(repo.queries.last.$1, '1030');
      repo.requests.last.complete([_north]);
      await _reveal(tester, _north.trainNo);
      await _pick(tester, 'dest', 'Taichung');
      expect(find.text('No train search yet'), findsOneWidget);
    },
  );

  testWidgets(
    'changing date clears the old timetable and sends the picked day',
    (tester) async {
      final repo = await _open(tester);
      await _search(tester);
      repo.requests.single.complete([_north]);
      await _reveal(tester, _north.trainNo);
      final today = DateTime.parse(repo.queries.single.$3);
      final chosen = today.day == 1
          ? DateTime(today.year, today.month, 2)
          : DateTime(today.year, today.month, today.day - 1);
      await tester.tap(find.byIcon(Icons.calendar_today_rounded));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(CalendarDatePicker),
          matching: find.text(chosen.day.toString()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.text(_north.trainNo), findsNothing);
      expect(find.text('No train search yet'), findsOneWidget);
      await _search(tester);
      expect(repo.queries.last.$3, chosen.toIso8601String().substring(0, 10));
      repo.requests.last.complete([]);
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'errors and successful empty replies are not the initial prompt',
    (tester) async {
      final repo = await _open(tester);
      expect(find.text('No train search yet'), findsOneWidget);
      await _search(tester);
      expect(find.text('Searching...'), findsOneWidget);
      repo.requests.single.completeError(Exception('offline'));
      await tester.pumpAndSettle();
      expect(find.byType(TransitErrorState), findsOneWidget);
      expect(find.text('No train search yet'), findsNothing);
      await tester.tap(find.text('Try again'));
      await tester.pump();
      repo.requests.last.complete([]);
      await tester.pumpAndSettle();
      expect(find.byType(TransitErrorState), findsNothing);
      expect(
        find.text('No trains found for these stations on this date.'),
        findsOneWidget,
      );
      expect(find.text('No train search yet'), findsNothing);
    },
  );
}
