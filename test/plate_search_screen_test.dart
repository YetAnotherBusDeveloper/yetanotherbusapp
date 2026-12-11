import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/core/plate_search.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/screens/plate_search_screen.dart';

CityBusSnapshot _snapshot(
  BusProvider provider,
  String plate, {
  DateTime? updatedAt,
  bool stale = false,
}) => CityBusSnapshot(
  provider: provider,
  buses: [
    CityBus(
      routeUid: 'uid-r1',
      routeId: 'r1',
      bus: RouteRealtimeBus(
        id: plate,
        routeId: 'r1',
        pathId: 0,
        lat: 25,
        lon: 121,
        updatedAt: updatedAt ?? DateTime.now(),
      ),
    ),
  ],
  routes: const {'r1': CityBusRouteInfo(routeId: 'r1', name: '307')},
  families: const {},
  ttlSeconds: 15,
  updatedAt: DateTime.now(),
  stale: stale,
);

Future<void> _pump(
  WidgetTester tester, {
  required List<BusProvider> providers,
  required CitySnapshotLoader load,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('zh', 'TW'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: PlateSearchScreen(providers: providers, loadSnapshot: load),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _type(WidgetTester tester, String text) async {
  await tester.enterText(find.byKey(const ValueKey('plate-search-field')), text);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows the prompt until something searchable is typed', (
    tester,
  ) async {
    await _pump(
      tester,
      providers: [BusProvider.tpe],
      load: (p) async => _snapshot(p, 'KKA-1234'),
    );

    expect(find.byKey(const ValueKey('plate-search-prompt')), findsOneWidget);

    await _type(tester, ' - ');
    expect(find.byKey(const ValueKey('plate-search-prompt')), findsOneWidget);
  });

  testWidgets('finds a bus by a differently formatted plate', (tester) async {
    await _pump(
      tester,
      providers: [BusProvider.tpe],
      load: (p) async => _snapshot(p, 'KKA-1234'),
    );

    await _type(tester, 'kka 12');

    expect(find.text('KKA-1234'), findsOneWidget);
    expect(find.textContaining('307'), findsOneWidget);
    expect(find.textContaining(BusProvider.tpe.label), findsOneWidget);
    expect(find.byKey(const ValueKey('plate-result-stale')), findsNothing);
  });

  testWidgets('a bus that is not running gets the no-result message', (
    tester,
  ) async {
    await _pump(
      tester,
      providers: [BusProvider.tpe],
      load: (p) async => _snapshot(p, 'KKA-1234'),
    );

    await _type(tester, 'ZZZ999');

    expect(find.byKey(const ValueKey('plate-search-empty')), findsOneWidget);
    expect(find.text('KKA-1234'), findsNothing);
  });

  testWidgets('an old report is labelled as not live', (tester) async {
    await _pump(
      tester,
      providers: [BusProvider.tpe],
      load: (p) async => _snapshot(
        p,
        'KKA-1234',
        updatedAt: DateTime.now().subtract(const Duration(hours: 2)),
      ),
    );

    await _type(tester, 'kka1234');

    expect(find.byKey(const ValueKey('plate-result-stale')), findsOneWidget);
  });

  testWidgets('a city that fails is flagged but the others still search', (
    tester,
  ) async {
    await _pump(
      tester,
      providers: [BusProvider.tpe, BusProvider.nwt],
      load: (p) async {
        if (p == BusProvider.nwt) throw Exception('offline');
        return _snapshot(p, 'KKA-1234');
      },
    );

    await _type(tester, 'kka');

    expect(find.byKey(const ValueKey('plate-search-partial')), findsOneWidget);
    expect(find.text('KKA-1234'), findsOneWidget);
  });

  testWidgets('every city failing offers a retry that recovers', (tester) async {
    var online = false;
    await _pump(
      tester,
      providers: [BusProvider.tpe],
      load: (p) async {
        if (!online) throw Exception('offline');
        return _snapshot(p, 'KKA-1234');
      },
    );

    expect(find.byKey(const ValueKey('plate-search-load-failed')), findsOneWidget);

    online = true;
    await tester.tap(find.text('重試'));
    await tester.pumpAndSettle();
    await _type(tester, 'kka1234');

    expect(find.byKey(const ValueKey('plate-search-load-failed')), findsNothing);
    expect(find.text('KKA-1234'), findsOneWidget);
  });
}
