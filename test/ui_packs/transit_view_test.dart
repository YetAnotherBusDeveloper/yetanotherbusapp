import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/ui_packs/pack.dart';
import 'package:taiwanbus_flutter/ui_packs/pack_route.dart';
import 'package:taiwanbus_flutter/ui_packs/pack_theme.dart';
import 'package:taiwanbus_flutter/ui_packs/route_layers.dart';
import 'package:taiwanbus_flutter/ui_packs/transit_view.dart';

import 'fixtures.dart';

void main() {
  const route = {'type': 'field', 'bind': 'route'};
  const stop = {'type': 'field', 'bind': 'stop'};
  const eta = {'type': 'eta'};
  const open = {'type': 'button', 'action': 'open'};
  UiPack packWith(Object item, {List? components}) => UiPack.decode(
    jsonEncode({
      ...document(),
      'components': ?components,
      'surfaces': {
        'route': {'item': item},
      },
    }),
  );
  Future<void> show(
    WidgetTester tester,
    UiPack pack,
    Widget child, {
    double width = 400,
    double scale = 1,
    bool dark = false,
  }) async {
    final theme = pack.theme.resolve(
      dark ? ThemeData.dark() : ThemeData.light(),
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: theme,
        themeAnimationDuration: Duration.zero,
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: SizedBox(
              width: width,
              child: SingleChildScrollView(
                child: RouteLayers(layers: pack.route!.layers, child: child),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  testWidgets(
    'choice only mounts one ETA and changing width or theme never dispatches',
    (tester) async {
      final pack = packWith({
        'type': 'choose',
        'test': 'wide',
        'children': [
          {
            'type': 'row',
            'children': [
              {...eta, 'size': 72},
              stop,
              open,
            ],
          },
          {
            'type': 'column',
            'children': [
              stop,
              {
                'type': 'choose',
                'test': '!dark',
                'children': [
                  eta,
                  {...eta, 'size': 48},
                ],
              },
            ],
          },
        ],
      });
      var opens = 0;
      var builds = 0;
      for (final (width, dark, size) in [
        (300.0, false, 58),
        (300.0, true, 48),
        (640.0, true, 72),
      ]) {
        final seen = builds;
        await show(
          tester,
          pack,
          TransitTile(
            template: pack.route!.item,
            data: TransitBindings(
              route: '12',
              direction: 'Bay',
              stop: 'A',
              command: (action) =>
                  () => opens++,
              eta: (spec) {
                builds++;
                return SizedBox.square(
                  dimension: spec.size.toDouble(),
                  child: Text('ETA ${spec.size}'),
                );
              },
            ),
          ),
          width: width,
          dark: dark,
        );
        expect(builds - seen, 1);
        expect(find.text('ETA $size'), findsOneWidget);
        expect(find.textContaining('ETA'), findsOneWidget);
        expect(opens, 0);
      }
      expect(
        tester.getCenter(find.text('A')).dx,
        greaterThan(tester.getCenter(find.text('ETA 72')).dx),
      );
      await tester.tap(find.byTooltip('Stop actions'));
      await tester.pumpAndSettle();
      expect(opens, 1);
    },
  );

  testWidgets(
    'extreme weights and nested padding fold instead of starving native fields',
    (tester) async {
      final pack = packWith(
        {
          'type': 'row',
          'gap': 20,
          'inset': 20,
          'tone': 'ink',
          'children': [
            {...eta, 'weight': 1, 'size': 76},
            {
              'type': 'column',
              'weight': 6,
              'inset': 20,
              'tone': 'outline',
              'children': [
                {
                  'type': 'wrap',
                  'inset': 20,
                  'children': [
                    {
                      'type': 'row',
                      'gap': 20,
                      'inset': 20,
                      'children': [
                        {...stop, 'style': 'headline'},
                        {...open, 'look': 'filled'},
                      ],
                    },
                  ],
                },
                route,
                route,
                {'type': 'use', 'id': 'ref'},
                {'type': 'use', 'id': 'ref'},
              ],
            },
          ],
        },
        components: [
          {'id': 'ref', 'body': route},
        ],
      );
      for (final width in [200.0, 320.0, 710.0]) {
        await show(
          tester,
          pack,
          TransitTile(
            template: pack.route!.item,
            data: TransitBindings(
              route: 'Line 28',
              direction: 'Harbor',
              stop: 'Long station name • 轉運站',
              command: (_) =>
                  () => fail('build must not dispatch'),
              eta: (spec) => SizedBox.square(
                dimension: spec.size.toDouble(),
                key: const ValueKey('time'),
              ),
            ),
          ),
          width: width,
          scale: 2.4,
        );
        expect(find.text('Line 28'), findsNWidgets(4));
        expect(
          tester.getSize(find.byKey(const ValueKey('time'))),
          const Size.square(76),
        );
        expect(
          tester.getSize(find.textContaining('Long station')).width,
          greaterThan(80),
        );
        expect(find.byType(ErrorWidget), findsNothing);
      }
    },
  );

  testWidgets(
    'a native slot failure is scoped to the mounted template, not an ETA tick',
    (tester) async {
      final pack = packWith({
        'type': 'row',
        'children': [stop, eta],
      });
      var failures = 0;
      Widget tile(bool broken) => TransitTile(
        template: pack.route!.item,
        data: TransitBindings(
          route: '12',
          direction: 'Bay',
          stop: 'A',
          command: (_) => null,
          eta: (_) => broken ? ErrorWidget('fixture') : const Text('due'),
        ),
        onFailure: () => failures++,
      );
      await show(tester, pack, tile(true));
      expect(failures, 1);
      await tester.pump(const Duration(seconds: 10));
      expect(failures, 1);
      await show(tester, pack, tile(false));
      expect(find.text('due'), findsOneWidget);
      expect(failures, 1);
    },
  );

  testWidgets(
    'fleet uses only unexpired reports and sends a single bound gesture',
    (tester) async {
      final pack = example('radar');
      final jumped = <int>[];
      final now = DateTime.now();
      await show(
        tester,
        pack,
        PackFleet(
          loading: false,
          positions: [
            (
              name: 'Old',
              count: 4,
              expires: now.subtract(const Duration(minutes: 2)),
              jump: () => jumped.add(0),
            ),
            (
              name: 'Central',
              count: 1,
              expires: now.add(const Duration(minutes: 2)),
              jump: () => jumped.add(1),
            ),
            (
              name: 'Museum',
              count: 2,
              expires: null,
              jump: () => jumped.add(2),
            ),
          ],
        ),
      );
      expect(find.text('Old'), findsNothing);
      expect(find.text('Central'), findsOneWidget);
      await tester.tap(find.text('Museum'));
      expect(jumped, [2]);
      await show(tester, pack, const PackFleet(loading: false, positions: []));
      expect(find.text('No vehicle positions reported'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
