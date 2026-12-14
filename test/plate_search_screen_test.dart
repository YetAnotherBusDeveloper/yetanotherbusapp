import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:taiwanbus_flutter/app/bus_app.dart';
import 'package:taiwanbus_flutter/core/http_error_utils.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/core/plate_search.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/screens/plate_search_screen.dart';

import 'support/ad_test_controller.dart';

CityBusSnapshot _snapshot(
  BusProvider provider,
  String plate, {
  DateTime? updatedAt,
  bool stale = false,
  bool truncated = false,
  int? status,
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
        statusCode: status,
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
  truncated: truncated,
);

Future<void> _pump(
  WidgetTester tester, {
  required List<BusProvider> providers,
  required CitySnapshotLoader load,
  DateTime Function()? now,
}) async {
  final controller = await createAdTestController();
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    MaterialApp(
      builder: (_, child) =>
          AppControllerScope(controller: controller, child: child!),
      locale: const Locale('zh', 'TW'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: PlateSearchScreen(
        providers: providers,
        loadSnapshot: load,
        now: now,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _type(WidgetTester tester, String text) async {
  await tester.enterText(
    find.byKey(const ValueKey('plate-search-field')),
    text,
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('disabling plate search stops the snapshot expiry clock', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final now = DateTime(2026, 1, 1);
    int ticks = 0;
    int loads = 0;
    await _pump(
      tester,
      providers: [BusProvider.tpe],
      load: (provider) async {
        loads++;
        return _snapshot(provider, 'TEST-1234', updatedAt: now);
      },
      now: () {
        ticks++;
        return now;
      },
    );
    await _type(tester, '1234');
    expect(find.text('TEST-1234'), findsOneWidget);
    final controller = AppControllerScope.read(
      tester.element(find.byType(PlateSearchScreen)),
    );
    await controller.updateFeatureEnabled(AppFeature.plateSearch, false);
    await tester.pump();
    final stopped = ticks;
    await tester.pump(const Duration(minutes: 10));
    await controller.updateFeatureEnabled(AppFeature.plateSearch, true);
    await tester.pump();
    expect(ticks, stopped);
    expect(loads, 1);
    expect(find.text('TEST-1234'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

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

  testWidgets('a missing city feed is not evidence that a bus is not running', (
    tester,
  ) async {
    await _pump(
      tester,
      providers: [BusProvider.tpe],
      load: (p) async => throw CityBusFeedUnavailableException(p),
    );
    await _type(tester, 'KKA');
    expect(find.byKey(const ValueKey('plate-search-no-feed')), findsOneWidget);
    expect(find.byKey(const ValueKey('plate-search-empty')), findsNothing);
  });

  testWidgets('shows reported coordinates, direction and non-service status', (
    tester,
  ) async {
    await _pump(
      tester,
      providers: [BusProvider.tpe],
      load: (p) async => _snapshot(p, 'KKA-1234', status: 99),
    );
    await _type(tester, 'ＫＫＡ');
    expect(find.textContaining('去程'), findsOneWidget);
    expect(find.textContaining('25.00000, 121.00000'), findsOneWidget);
    expect(find.textContaining('非營運'), findsOneWidget);
    expect(find.byKey(const ValueKey('plate-search-details')), findsNothing);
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

  testWidgets('a visible report ages without refetching or typing', (
    tester,
  ) async {
    var now = DateTime(2026, 12, 13, 12);
    var requests = 0;
    await _pump(
      tester,
      providers: [BusProvider.tpe],
      now: () => now,
      load: (p) async {
        requests++;
        return _snapshot(
          p,
          'KKA-1234',
          updatedAt: now.subtract(const Duration(minutes: 2, seconds: 59)),
        );
      },
    );

    await _type(tester, 'kka');
    expect(find.byKey(const ValueKey('plate-result-stale')), findsNothing);

    const elapsed = Duration(seconds: 2);
    now = now.add(elapsed);
    await tester.pump(elapsed);
    expect(find.byKey(const ValueKey('plate-result-stale')), findsOneWidget);
    expect(requests, 1);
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

  testWidgets('a truncated city snapshot warns on a negative result', (
    tester,
  ) async {
    await _pump(
      tester,
      providers: [BusProvider.tpe],
      load: (p) async => _snapshot(p, 'KKA-1234', truncated: true),
    );

    await _type(tester, 'ZZZ999');

    expect(find.byKey(const ValueKey('plate-search-empty')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('plate-search-incomplete')),
      findsOneWidget,
    );
  });

  testWidgets('every city failing offers a retry that recovers', (
    tester,
  ) async {
    var online = false;
    await _pump(
      tester,
      providers: [BusProvider.tpe],
      load: (p) async {
        if (!online) throw Exception('offline');
        return _snapshot(p, 'KKA-1234');
      },
    );

    expect(
      find.byKey(const ValueKey('plate-search-load-failed')),
      findsOneWidget,
    );

    online = true;
    await tester.tap(find.text('重試'));
    await tester.pumpAndSettle();
    await _type(tester, 'kka1234');

    expect(
      find.byKey(const ValueKey('plate-search-load-failed')),
      findsNothing,
    );
    expect(find.text('KKA-1234'), findsOneWidget);
  });
}
