import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/widgets/eta_badge.dart';
import 'package:taiwanbus_flutter/widgets/nearby_catchability_label.dart';

void main() {
  testWidgets('Nearby advice changes before expiry without a refresh', (
    tester,
  ) async {
    final clock = tester.binding.clock;
    final stop = StopInfo(
      routeKey: 1,
      pathId: 0,
      stopId: 10,
      stopName: 'Main Station',
      sequence: 1,
      lon: 121.5,
      lat: 25.0,
      sec: 50,
      t: clock.now().toUtc().toIso8601String(),
    );
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: Scaffold(
          body: Column(
            children: [
              EtaBadge(
                stop: stop,
                alwaysShowSeconds: true,
                countDown: true,
                now: clock.now,
              ),
              NearbyCatchabilityLabel(
                stop: stop,
                distanceMeters: 20,
                locationAccuracyMeters: null,
                now: clock.now,
              ),
            ],
          ),
        ),
      ),
    );

    expect(find.text('50s'), findsOneWidget);
    expect(find.textContaining('Might make it'), findsOneWidget);
    await tester.pump(const Duration(seconds: 30));
    expect(find.text('20s'), findsOneWidget);
    expect(find.textContaining('Might make it'), findsNothing);
    expect(find.textContaining('Likely to miss it'), findsOneWidget);

    await tester.pump(const Duration(seconds: 20));
    expect(find.text('Arriving'), findsOneWidget);
    expect(
      find.text('The bus may already be at or past the stop'),
      findsOneWidget,
    );

    await tester.pump(const Duration(seconds: 41));
    expect(
      find.descendant(
        of: find.byType(NearbyCatchabilityLabel),
        matching: find.byType(Tooltip),
      ),
      findsNothing,
    );
  });
}
