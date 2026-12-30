import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/ui_packs/pack.dart';
import 'package:taiwanbus_flutter/ui_packs/pack_sample.dart';
import 'package:taiwanbus_flutter/ui_packs/pack_search.dart';
import 'package:taiwanbus_flutter/ui_packs/pack_station.dart';
import 'package:taiwanbus_flutter/ui_packs/route_sample.dart';

/// A data-only contribution automatically joins this matrix. Use real preview
/// islands, not a mock Text in place of ETA, and visit pages hidden behind taps.
void main() {
  final files = Directory('assets/ui_packs').listSync(followLinks: false)
    ..sort((a, b) => a.path.compareTo(b.path));
  for (final file in files) {
    if (file is! File || !file.path.endsWith('.json')) {
      throw StateError('Expected a flat directory of regular JSON files');
    }
    final pack = UiPack.decode(file.readAsStringSync());
    for (final locale in const [Locale('zh', 'TW'), Locale('en')]) {
      for (final (size, scale, dark, empty) in const [
        (Size(320, 568), 2.0, true, false),
        (Size(390, 844), 1.0, false, true),
        (Size(1280, 800), 1.0, false, false),
      ]) {
        testWidgets('${pack.id} / $locale / $size, all pages and surfaces', (
          tester,
        ) async {
          tester.view
            ..physicalSize = size
            ..devicePixelRatio = 1;
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.view.reset);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
          Future<void> paint(Widget child) async {
            await tester.pumpWidget(
              MaterialApp(
                locale: locale,
                localizationsDelegates: AppLocalizations.localizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                theme: dark ? ThemeData.dark() : ThemeData.light(),
                home: child,
              ),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            expect(find.byType(ErrorWidget), findsNothing);
          }

          Future<void> inspect(PackPage page, int? minute) async {
            final frames = <bool>[];
            await paint(
              Scaffold(
                body: PackSample(
                  key: ValueKey((page.id, minute)),
                  pack: pack,
                  pageId: page.id,
                  previewMinute: minute,
                  empty: empty,
                  open: (_) => fail('Rendering cannot start an action'),
                  onFrame: frames.add,
                ),
              ),
            );
            expect(frames, isNotEmpty, reason: page.id);
            expect(frames, everyElement(isTrue));
            expect(
              find.text(lookupAppLocalizations(locale).packEmpty),
              findsNothing,
              reason: page.id,
            );

            // Advance through lazy rows without relying on a particular count
            // of gestures. Cap the scan to keep a bad submission from hanging CI.
            final position = tester
                .state<ScrollableState>(find.byType(Scrollable).first)
                .position;
            for (var step = 0; step < 160 && position.extentAfter > 0; step++) {
              position.jumpTo(
                (position.pixels + position.viewportDimension * .8)
                    .clamp(0, position.maxScrollExtent)
                    .toDouble(),
              );
              await tester.pumpAndSettle();
              expect(tester.takeException(), isNull);
            }
            expect(position.extentAfter, 0, reason: page.id);
          }

          for (final page in pack.pages) {
            for (final minute in <int?>[
              if (pack.timeChanges.isEmpty) null else ...pack.timeChanges,
            ]) {
              await inspect(page, minute);
            }
          }
          if (pack.search != null) await paint(PackSearchPreview(pack: pack));
          if (pack.station != null) await paint(PackStationPreview(pack: pack));
          if (pack.route != null) {
            for (final ride in SampleRide.values) {
              await paint(
                PackRoutePreview(
                  key: ValueKey(ride),
                  pack: pack,
                  initial: ride,
                  onFailure: () =>
                      fail('Failed route subtree: ${pack.id}, $ride'),
                ),
              );
              // Walk the entire local display state space with one gesture
              // per transition (at most 7 changes). Catch layouts the pack
              // hides by default, without loading live services.
              if (ride == SampleRide.waiting) {
                final layers = pack.route!.layers;
                for (var n = 1; n < (1 << layers.length); n++) {
                  final bit = (n & -n).bitLength - 1;
                  await tester.tap(find.byKey(const ValueKey('route-layers')));
                  await tester.pumpAndSettle();
                  final choice = find.byKey(
                    ValueKey('route-layer-${layers[bit].key}'),
                  );
                  await tester.ensureVisible(choice);
                  await tester.pumpAndSettle();
                  await tester.tap(choice);
                  await tester.pumpAndSettle();
                  expect(tester.takeException(), isNull);
                  expect(find.byType(ErrorWidget), findsNothing);
                }
              }
            }
          }
        });
      }
    }
  }
}
