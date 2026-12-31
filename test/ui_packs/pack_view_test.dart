import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/ui_packs/pack.dart';
import 'package:taiwanbus_flutter/ui_packs/pack_view.dart';
import 'package:taiwanbus_flutter/widgets/app_content_transition.dart';

import 'fixtures.dart';

void main() {
  Future<void> show(
    WidgetTester tester,
    UiPack pack, {
    Size size = const Size(390, 844),
    Locale locale = const Locale('en'),
    bool dark = false,
    bool reduced = false,
    double scale = 1,
    int? count = 3,
    ValueChanged<PackAction>? onOpen,
    ValueChanged<bool>? onFrame,
    Widget Function(PackDepartures)? departures,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: dark ? ThemeData.dark() : ThemeData.light(),
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(
              size: size,
              textScaler: TextScaler.linear(scale),
              disableAnimations: reduced,
            ),
            child: PackView(
              pack: pack,
              open: onOpen ?? (_) {},
              onFrame: onFrame,
              data: (favorites: count, regions: 5),
              departures:
                  departures ?? (block) => Text('arrivals/${block.limit}'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String text) async {
    final target = find.text(text);
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets('local flag and cyclic stack use bounded, system-aware history', (
    tester,
  ) async {
    final opened = <PackAction>[];
    final frames = <bool>[];
    await show(
      tester,
      UiPack.decode(
        File('test/fixtures/ui_pack_ramble_v1.json').readAsStringSync(),
      ),
      onOpen: opened.add,
      onFrame: frames.add,
    );
    expect(find.text('YouBike'), findsNothing);
    await tap(tester, 'Show bike connections');
    await tap(tester, 'YouBike');
    expect(opened, [PackAction.youbike]);
    await tap(tester, 'By bus');
    await tap(tester, 'Search routes');
    expect(opened.last, PackAction.search);
    await tap(tester, 'By rail');
    expect(find.text('Follow the tracks'), findsOneWidget);
    await tap(tester, 'By bus');
    expect(find.text('Find a route'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Where to?'), findsOneWidget);
    expect(find.text('YouBike'), findsOneWidget);
    expect(frames.length, greaterThan(3));
    expect(frames.every((healthy) => healthy), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'tabs, bound values, gestures and motion are evaluated natively',
    (tester) async {
      final opened = <PackAction>[];
      final draft = example('platform').draft();
      (draft['pages'][0]['blocks'] as List).add({
        'type': 'text',
        'bind': 'favorites.count',
      });
      await show(
        tester,
        UiPack.decode(jsonEncode(draft)),
        onOpen: opened.add,
        reduced: true,
      );
      expect(find.text('3 favorites'), findsOneWidget);
      expect(find.text('arrivals/6'), findsOneWidget);
      expect(find.byType(AppContentTransition), findsNothing);
      await tap(tester, 'Connections');
      expect(find.text('arrivals/6'), findsNothing);
      expect(find.text('What is next?'), findsOneWidget);
      await tap(tester, 'Metro');
      expect(opened, [PackAction.metro]);
      await tap(tester, 'Departures');
      expect(find.text('arrivals/6'), findsOneWidget);
    },
  );

  testWidgets(
    'unknown, empty and populated favorites are distinct; no state leaks across packs',
    (tester) async {
      final focus = example('focus');
      await show(tester, focus, count: null);
      expect(find.text('Find a bus'), findsNothing);
      await show(tester, focus, count: 0);
      expect(find.text('Find a bus'), findsOneWidget);
      await show(tester, focus);
      expect(find.text('Find a bus'), findsNothing);
      expect(find.text('arrivals/1'), findsOneWidget);
      await tap(tester, 'More options');
      expect(find.text('YouBike'), findsOneWidget);
      expect(find.byType(AppContentTransition), findsNothing);
      await show(tester, example('focus', version: 3));
      expect(find.text('YouBike'), findsNothing);
    },
  );

  testWidgets(
    'the host is notified of child build failure without global hooks',
    (tester) async {
      final frames = <bool>[];
      final original = FlutterError.onError;
      await show(
        tester,
        example('focus'),
        onFrame: frames.add,
        departures: (_) => ErrorWidget('test-only unavailable native island'),
      );
      expect(frames, [false]);
      expect(identical(FlutterError.onError, original), isTrue);
    },
  );

  testWidgets('changing width can expose a new branch that needs recovery', (
    tester,
  ) async {
    final pack = UiPack.decode(
      jsonEncode(
        document(
          blocks: [
            {'type': 'departures', 'when': 'wide'},
            {'type': 'text', 'text': 'Normal'},
          ],
        ),
      ),
    );
    final frames = <bool>[];
    await show(
      tester,
      pack,
      onFrame: frames.add,
      departures: (_) => ErrorWidget('unavailable native island'),
    );
    expect(frames, [true]);
    await show(
      tester,
      pack,
      size: const Size(960, 700),
      onFrame: frames.add,
      departures: (_) => ErrorWidget('unavailable native island'),
    );
    expect(frames.last, isFalse);
  });

  testWidgets(
    'supports conditional content with plain text, no expression interpreter',
    (tester) async {
      final pack = UiPack.decode(
        jsonEncode(
          document(
            blocks: [
              {'type': 'text', 'text': 'wide', 'when': 'wide'},
              {'type': 'text', 'text': 'narrow', 'when': '!wide'},
              {'type': 'text', 'text': 'night', 'when': 'dark'},
              {'type': 'text', 'text': r'${location.latitude}'},
              {'type': 'text', 'bind': 'regions.count'},
            ],
          ),
        ),
      );
      await show(tester, pack, dark: true, size: const Size(1120, 720));
      expect(find.text('wide'), findsOneWidget);
      expect(find.text('narrow'), findsNothing);
      expect(find.text('night'), findsOneWidget);
      expect(find.text(r'${location.latitude}'), findsOneWidget);
      expect(find.text('5 regions selected'), findsOneWidget);
      await show(tester, pack);
      expect(find.text('wide'), findsNothing);
      expect(find.text('narrow'), findsOneWidget);
      expect(find.text('night'), findsNothing);
    },
  );
}
