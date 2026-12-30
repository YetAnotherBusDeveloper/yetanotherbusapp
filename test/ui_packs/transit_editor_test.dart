import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/ui_packs/pack.dart';
import 'package:taiwanbus_flutter/ui_packs/route_sample.dart';
import 'package:taiwanbus_flutter/ui_packs/transit_draft.dart';
import 'package:taiwanbus_flutter/ui_packs/transit_editor.dart';
import 'package:taiwanbus_flutter/ui_packs/transit_view.dart';
import 'package:taiwanbus_flutter/widgets/eta_badge.dart';

import 'fixtures.dart';

void main() {
  const row = TransitScope.stop;
  const header = TransitScope.header;
  const arrival = TransitScope.arrival;
  UiPack enable(UiPack pack, TransitScope scope) =>
      (TransitDraft(pack, scope)..enable()).finish();

  test(
    'gesture changes never strand a menu and remain within the compact format',
    () {
      for (final scope in [row, arrival]) {
        var pack = enable(fixture(), scope);
        for (final tap in [ItemTap.expand, ItemTap.open, ItemTap.expand]) {
          pack = (TransitDraft(pack, scope)..setTap(tap)).finish();
          final tree = TransitDraft(pack, scope).template!;
          expect(tree.tap, tap);
          expect(tree.expandable, isTrue);
          expect(tree.actions, contains(TransitAction.open));
        }
        if (scope == arrival) expect(pack.station, isNotNull);
      }
    },
  );

  test(
    'move between containers prunes only the empty parent, not transit fields',
    () {
      final initial = enable(fixture(), row);
      final draft = TransitDraft(initial, row);
      draft.wrap([1], PieceKind.column);
      draft.wrap([0], PieceKind.wrap);
      draft.move([1, 0], [0]);
      expect(draft.paths, [
        [],
        [0],
        [0, 0],
        [0, 1],
      ]);
      expect(draft.at([0, 1])['bind'], 'stop');
      final after = draft.finish();
      expect(after.route!.item.nodeCount, 4);
      expect(TransitDraft.canMove([0], [0, 1]), isFalse);
      expect(TransitDraft.canMove([1, 0], [2]), isTrue);
      expect(TransitDraft.canMove([], [0]), isFalse);
      expect(TransitDraft(initial, row).paths, [
        [],
        [0],
        [1],
      ]);
      expect(
        () => (TransitDraft(after, row)..remove([0, 1])).finish(),
        throwsA(isA<PackFormatException>()),
      );
    },
  );

  test(
    'editing one shared definition updates both hosts; detaching and deletion preserve the other',
    () {
      var pack = enable(enable(fixture(), row), arrival);
      pack = (TransitDraft(pack, row)..extract([0], 'clock')).finish();
      pack = (TransitDraft(
        pack,
        arrival,
      )..replace([0], TransitDraft.use('clock'))).finish();
      final draft = TransitDraft(pack, row, component: 'clock');
      draft.at([])['size'] = 72;
      pack = draft.finish();
      for (final scope in [row, arrival]) {
        final edited = TransitDraft(pack, scope);
        final tree = edited.template!.root as PieceGroup;
        final time = (tree.children[0] as PieceUse).body as PieceEta;
        expect(time.size, 72);
        final address = edited.addressOf(time)!;
        expect(address.component, 'clock');
        expect(address.trail, isEmpty);
        expect(edited.addressOf(tree.children[1])!.trail, [1]);
        expect(edited.addressOf(example('ticket').arrival!.root), isNull);
      }
      final own = TransitDraft(pack, arrival)..detach([0]);
      own.at([0])['size'] = 50;
      pack = own.finish();
      expect(TransitDraft(pack, row).names, ['clock']);
      expect(TransitDraft(pack, row, component: 'clock').at([])['size'], 72);
      pack = (TransitDraft(pack, row)..disable()).finish();
      expect(pack.route, isNull);
      expect(pack.arrival, isNotNull);
      expect(pack.draft().containsKey('components'), isFalse);
      expect(TransitDraft(pack, arrival).at([0])['size'], 50);
    },
  );

  test(
    'new cycle or deletion of mandatory field cannot modify the snapshot',
    () {
      final pack = example('radar');
      final source = pack.source;
      final component = TransitDraft(pack, row, component: 'name');
      component.replace([], TransitDraft.use('name'));
      expect(
        component.finish,
        throwsA(
          isA<PackFormatException>().having(
            (e) => e.issue,
            'cycle',
            PackIssue.reference,
          ),
        ),
      );
      expect(pack.source, source);
      final variant = (TransitDraft(pack, row)..disable()).finish();
      expect(variant.arrival, isNotNull);
      expect(variant.route, isNull);
      expect(variant.station, isNotNull);
      expect(
        (TransitDraft(
          variant,
          arrival,
        )..disable()).finish().draft().containsKey('components'),
        isFalse,
      );
    },
  );

  Finder key(String value) => find.byKey(ValueKey(value));
  Future<void> tap(WidgetTester tester, String value) async {
    final target = key(value);
    expect(target, findsOneWidget, reason: value);
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  UiPack? result;
  Future<void> show(
    WidgetTester tester,
    UiPack pack, {
    Size size = const Size(412, 880),
    double scale = 1,
    Locale locale = const Locale('en'),
  }) async {
    result = null;
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              key: const ValueKey('launch'),
              onPressed: () async {
                final draft = await Navigator.of(context).push<PieceJson>(
                  MaterialPageRoute(
                    builder: (_) => TransitEditor(initial: pack),
                  ),
                );
                if (draft != null) result = UiPack.decode(jsonEncode(draft));
              },
              child: const Text('Go'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tap(tester, 'launch');
  }

  testWidgets(
    'tap a field on the canvas, style it, move it, share it, undo and save',
    (tester) async {
      await show(tester, fixture());
      await tap(tester, 'tree-start');
      expect(find.byType(TransitTile), findsOneWidget);
      await tester.tapAt(tester.getCenter(find.byType(EtaBadge)));
      await tester.pumpAndSettle();
      await tap(tester, 'piece-times-ring');
      await tap(tester, 'piece-apply');
      expect(
        tester.widget<EtaBadge>(find.byType(EtaBadge)).style!.times,
        DepartureTimeStyle.ring,
      );
      await tap(tester, 'piece-more-0');
      await tap(tester, 'piece-tool-down');
      await tap(tester, 'tree-undo');
      await tap(tester, 'tree-redo');
      await tap(tester, 'piece-more-1');
      await tap(tester, 'piece-tool-extract');
      await tester.enterText(key('piece-id'), 'ticker');
      await tester.pumpAndSettle();
      await tap(tester, 'piece-apply');
      await tester.tapAt(tester.getCenter(find.byType(EtaBadge)));
      await tester.pumpAndSettle();
      await tap(tester, 'piece-times-plain');
      await tap(tester, 'piece-apply');
      await tap(tester, 'tree-root');
      await tap(tester, 'tree-layout');
      await tap(tester, 'piece-directions-bottom');
      await tap(tester, 'piece-tap-expand');
      await tap(tester, 'piece-apply');
      await tap(tester, 'tree-test');
      await tester.tap(find.byType(EtaBadge));
      await tester.pumpAndSettle();
      expect(find.text('Favorite stop'), findsOneWidget);
      await tap(tester, 'tree-test');
      // Switching back to edit mode must not hide the revealed controls.
      expect(find.text('Favorite stop'), findsOneWidget);
      await tester.tapAt(tester.getCenter(find.text('Favorite stop')));
      await tester.pumpAndSettle();
      expect(key('piece-action-favorite'), findsOneWidget);
      await tap(tester, 'piece-apply');
      await tap(tester, 'tree-full');
      expect(find.byType(PackRoutePreview), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tap(tester, 'tree-done');
      expect(result!.route!.directions, DirectionStrip.bottom);
      expect(result!.route!.item.tap, ItemTap.expand);
      expect(
        TransitDraft(result!, row, component: 'ticker').root!['times'],
        'plain',
      );
      expect(TransitDraft(result!, row).at([0, 0])['bind'], 'stop');
    },
  );

  testWidgets(
    'build a fleet header, edit a condition, and link a station without writing JSON',
    (tester) async {
      await show(
        tester,
        fixture(),
        size: const Size(1160, 900),
        locale: const Locale('zh', 'TW'),
      );
      await tap(tester, 'tree-scope-header');
      await tap(tester, 'tree-start');
      await tap(tester, 'piece-add-root');
      await tap(tester, 'piece-tool-fleet');
      await tap(tester, 'piece-when-loading');
      await tester.tap(find.text('反向顯示'));
      await tester.pumpAndSettle();
      await tap(tester, 'piece-apply');
      expect(key('route-pack-fleet'), findsOneWidget);
      await tap(tester, 'tree-state');
      await tester.tap(key('tree-case-loading'));
      await tester.pumpAndSettle();
      expect(key('route-pack-fleet'), findsNothing);
      await tap(tester, 'tree-scope-arrival');
      await tap(tester, 'tree-start');
      await tap(tester, 'tree-done');
      expect(result!.route!.header!.hasFleet, isTrue);
      expect(TransitDraft(result!, header).at([2])['when'], '!loading');
      expect(result!.station, isNotNull);
      expect(result!.arrival, isNotNull);
    },
  );

  testWidgets(
    'author can branch a whole stop, change just one time badge, audition and keep one branch',
    (tester) async {
      await show(tester, fixture(), size: const Size(1140, 900));
      await tap(tester, 'tree-start');
      await tap(tester, 'piece-more-root');
      await tap(tester, 'piece-tool-branch');
      await tap(tester, 'piece-tool-dark');
      await tap(tester, 'piece-0-0');
      await tap(tester, 'piece-times-ring');
      await tap(tester, 'piece-apply');
      expect(
        tester.widget<EtaBadge>(find.byType(EtaBadge)).style!.times,
        DepartureTimeStyle.filled,
      );
      await tester.tap(find.byIcon(Icons.dark_mode_outlined));
      await tester.pumpAndSettle();
      expect(
        tester.widget<EtaBadge>(find.byType(EtaBadge)).style!.times,
        DepartureTimeStyle.ring,
      );
      await tap(tester, 'piece-more-root');
      await tap(tester, 'piece-tool-yes');
      await tap(tester, 'tree-done');
      expect(result!.route!.item.tests, isEmpty);
      expect(TransitDraft(result!, row).at([0])['times'], 'ring');
    },
  );

  testWidgets(
    'create a shared display switch, inspect its other side and prune the last use',
    (tester) async {
      await show(tester, fixture(), size: const Size(1080, 890));
      await tap(tester, 'tree-start');
      await tap(tester, 'piece-more-root');
      await tap(tester, 'piece-tool-branch');
      await tap(tester, 'piece-tool-new-layer');
      await tester.enterText(key('piece-id'), 'Express');
      await tester.pumpAndSettle();
      await tap(tester, 'piece-apply');
      expect(
        find.descendant(
          of: key('piece-root'),
          matching: find.textContaining('Express'),
        ),
        findsOneWidget,
      );
      await tap(tester, 'piece-0-0');
      await tap(tester, 'piece-times-plain');
      await tap(tester, 'piece-apply');
      expect(
        tester.widget<EtaBadge>(find.byType(EtaBadge)).style!.times,
        DepartureTimeStyle.plain,
      );
      await tap(tester, 'route-layers');
      expect(find.text('Express'), findsOneWidget);
      await tap(tester, 'route-layer-view-1');
      expect(
        tester.widget<EtaBadge>(find.byType(EtaBadge)).style!.times,
        DepartureTimeStyle.filled,
      );
      await tap(tester, 'tree-layout');
      await tester.enterText(key('layer-label-view-1'), 'Reading mode');
      await tap(tester, 'layer-initial-view-1');
      await tap(tester, 'piece-apply');
      expect(
        find.descendant(
          of: key('piece-root'),
          matching: find.textContaining('Reading mode'),
        ),
        findsOneWidget,
      );
      await tap(tester, 'piece-more-root');
      await tap(tester, 'piece-tool-no');
      expect(key('route-layers'), findsNothing);
      await tap(tester, 'tree-undo');
      await tap(tester, 'tree-done');
      expect(result!.route!.layers.single.label.en, 'Reading mode');
      expect(result!.route!.layers.single.initial, isFalse);
    },
  );

  testWidgets(
    'invalid deletion leaves working preview and history; Back discards changes',
    (tester) async {
      await show(tester, fixture());
      await tap(tester, 'tree-start');
      await tap(tester, 'piece-more-0');
      await tap(tester, 'piece-tool-delete');
      expect(find.text('That change cannot be applied'), findsOneWidget);
      await tester.tap(find.byType(TextButton).last);
      await tester.pumpAndSettle();
      expect(find.byType(EtaBadge), findsOneWidget);
      await tap(tester, 'tree-undo');
      expect(key('tree-start'), findsOneWidget);
      await tap(tester, 'tree-redo');
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      expect(result, isNull);
      expect(key('launch'), findsOneWidget);
    },
  );

  testWidgets(
    'replace a required arrival ETA with a shared route ETA in one visual edit',
    (tester) async {
      await show(tester, fixture(), size: const Size(1080, 900));
      await tap(tester, 'tree-start');
      await tap(tester, 'piece-more-0');
      await tap(tester, 'piece-tool-extract');
      await tap(tester, 'piece-apply');
      await tap(tester, 'tree-scope-arrival');
      await tap(tester, 'tree-start');
      await tap(tester, 'piece-more-0');
      await tap(tester, 'piece-tool-reuse');
      await tap(tester, 'piece-tool-part-1');
      await tester.tapAt(tester.getCenter(find.byType(EtaBadge)));
      await tester.pumpAndSettle();
      await tap(tester, 'piece-times-ring');
      await tap(tester, 'piece-apply');
      await tap(tester, 'tree-scope-stop');
      expect(
        tester.widget<EtaBadge>(find.byType(EtaBadge)).style!.times,
        DepartureTimeStyle.ring,
      );
      await tap(tester, 'piece-1');
      await tap(tester, 'piece-align-end');
      await tap(tester, 'piece-bold-true');
      await tap(tester, 'piece-apply');
      await tap(tester, 'tree-done');
      final field =
          (result!.route!.item.root as PieceGroup).children[1] as PieceField;
      expect(field.align, PieceAlign.end);
      expect(field.bold, isTrue);
      expect(TransitDraft(result!, arrival).at([0])['id'], 'part-1');
      expect(TransitDraft(result!, row).at([0])['id'], 'part-1');
    },
  );

  testWidgets(
    'a phone author can inspect wide-only branches without changing the document',
    (tester) async {
      await show(tester, example('radar'));
      expect(find.byTooltip('Favorite stop'), findsNothing);
      await tap(tester, 'tree-state');
      await tap(tester, 'tree-width-680');
      expect(find.byTooltip('Favorite stop'), findsOneWidget);
      await tap(tester, 'tree-state');
      await tap(tester, 'tree-width-320');
      expect(find.byTooltip('Favorite stop'), findsNothing);
      await tap(tester, 'tree-done');
      expect(result!.digest, example('radar').digest);
    },
  );

  testWidgets(
    'large type, small phone and landscape keep editor controls reachable',
    (tester) async {
      await show(
        tester,
        example('ticket'),
        size: const Size(320, 568),
        scale: 2,
      );
      await tap(tester, 'tree-layout');
      await tap(tester, 'piece-apply');
      tester.view.physicalSize = const Size(640, 320);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tap(tester, 'tree-done');
      expect(result!.digest, example('ticket').digest);
    },
  );
}
