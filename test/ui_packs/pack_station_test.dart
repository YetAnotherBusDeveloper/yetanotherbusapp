import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/ui_packs/pack_station.dart';

import 'fixtures.dart';

void main() {
  Future<void> show(
    WidgetTester tester,
    Widget child, {
    double scale = 1,
  }) async {
    tester.view
      ..physicalSize = const Size(320, 568)
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(tester.view.reset);
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        theme: ThemeData.dark(),
        home: child,
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('overview keeps the right direction pinned and builds lazily', (
    tester,
  ) async {
    var rows = 0;
    await show(
      tester,
      Scaffold(
        body: PackStationBody(
          pack: example('platform'),
          sides: [
            for (final (name, count) in [
              ('North', 7),
              ('Empty', 0),
              ('South', 900),
            ])
              (
                title: name,
                empty: 'No buses at $name',
                count: count,
                row: (context, index) {
                  rows++;
                  return SizedBox(height: 90, child: Text('$name $index'));
                },
              ),
          ],
        ),
      ),
    );
    expect(rows, lessThan(25));
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -280));
    await tester.pumpAndSettle();
    expect(find.text('No buses at Empty'), findsOneWidget);
    expect(tester.getTopLeft(find.text('North')).dy, greaterThan(0));
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -900));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('South')).dy, inInclusiveRange(0, 25));
    expect(rows, lessThan(50));
    expect(tester.takeException(), isNull);
  });

  for (final pack in ['platform', 'paper', 'night-lines', 'radar']) {
    testWidgets('synthetic station, $pack, 200% text, no refresh or ads', (
      tester,
    ) async {
      await show(tester, PackStationPreview(pack: example(pack)), scale: 2);
      expect(find.byType(PackStationTile), findsWidgets);
      expect(find.byType(RefreshIndicator), findsNothing);
      tester.view.physicalSize = const Size(1024, 768);
      await tester.pumpAndSettle();
      if (pack != 'paper') {
        expect(find.byType(CustomScrollView), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });
  }
}
