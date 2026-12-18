import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:taiwanbus_flutter/app/bus_app.dart';
import 'package:taiwanbus_flutter/core/bus_repository.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/screens/bus_pk_screen.dart';
import 'package:taiwanbus_flutter/widgets/bus_pk_route_picker_sheet.dart';

import 'support/ad_test_controller.dart';

RouteDetailData _route(int key, {bool longName = false}) => RouteDetailData(
  route: RouteSummary(
    sourceProvider: 'txg',
    hashMd5: '',
    routeKey: key,
    routeId: 'TXG$key',
    routeName: '$key',
    officialRouteName: '$key',
    description: '',
    category: '',
    sequence: 0,
    rtrip: 0,
  ),
  paths: [
    PathInfo(
      routeKey: key,
      pathId: 0,
      name: longName ? '東門轉運中心經新城至終點站' : '東門',
      nameEn: 'East',
    ),
    PathInfo(routeKey: key, pathId: 1, name: '西門', nameEn: 'West'),
  ],
  stopsByPath: {
    for (final path in [0, 1])
      path: [
        for (var i = 1; i <= 8; i++)
          StopInfo(
            routeKey: key,
            pathId: path,
            stopId: path * 100 + i,
            stopName: 'S$path-$i',
            sequence: i,
            lat: 0,
            lon: 0,
            sec: (key == 285 ? 240 : 480) + path * 60,
          ),
      ],
  },
  hasLiveData: true,
);

class _Routes extends BusRepository {
  _Routes(this.longName)
    : super(client: MockClient((_) async => fail('Unexpected HTTP')));
  final bool longName;
  final requests = <int>[];

  @override
  Stream<RouteDetailUpdate> watchRouteDetail(
    int routeKey, {
    required BusProvider provider,
    String? routeIdHint,
    String? routeNameHint,
    bool includeFamily = true,
  }) async* {
    requests.add(routeKey);
    yield RouteDetailUpdate(
      detail: _route(routeKey, longName: longName),
      phase: RouteDetailPhase.realtime,
    );
  }
}

Future<_Routes> _open(
  WidgetTester tester,
  Locale locale,
  double width,
  double scale, {
  bool longName = false,
}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 640);
  tester.view.padding = const FakeViewPadding(top: 24, bottom: 20);
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final routes = _Routes(longName);
  final controller = await createAdTestController(repository: routes);
  addTearDown(controller.dispose);

  // Push rather than mounting the results as home: the back button consumes
  // part of the title's width on the real comparison screen.
  await tester.pumpWidget(
    AppControllerScope(
      controller: controller,
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  tester
      .state<NavigatorState>(find.byType(Navigator))
      .push(
        MaterialPageRoute<void>(
          builder: (_) => BusPkScreen(
            initialRouteA: BusPkRouteTarget.fromSummary(_route(285).route),
            initialRouteB: BusPkRouteTarget.fromSummary(_route(286).route),
          ),
        ),
      );
  await tester.pumpAndSettle();
  return routes;
}

Finder _header(String side) => find.byKey(ValueKey('bus-pk-header-$side'));
Finder _inside(Finder parent, Finder child) =>
    find.descendant(of: parent, matching: child);

void _readable(WidgetTester tester, Finder label, Finder container) {
  final paragraph = tester.renderObject<RenderParagraph>(label);
  expect(
    paragraph.didExceedMaxLines,
    isFalse,
    reason: paragraph.text.toPlainText(),
  );
  final bounds = tester.getRect(container);
  final text = tester.getRect(label);
  expect(bounds.intersect(text), text);
}

void main() {
  testWidgets(
    'A long destination can be read in full without selecting another path',
    (tester) async {
      await _open(tester, const Locale('zh', 'TW'), 320, 1.6, longName: true);
      const name = '往 東門轉運中心經新城至終點站';
      final chip = _inside(_header('a'), find.widgetWithText(ChoiceChip, name));
      await tester.longPress(chip);
      await tester.pumpAndSettle();
      final tooltip = find.byWidgetPredicate(
        (widget) =>
            widget is RichText &&
            widget.text.toPlainText() == name &&
            widget.maxLines == null,
      );
      _readable(tester, tooltip, find.byType(Overlay).first);
      expect(tester.widget<ChoiceChip>(chip).selected, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  for (final english in [false, true]) {
    final locale = english ? const Locale('en') : const Locale('zh', 'TW');
    for (final width in [320.0, 360.0]) {
      for (final scale in [1.0, english ? 1.3 : 1.6]) {
        testWidgets(
          'Comparison labels and controls at $locale $width × $scale',
          (tester) async {
            final routes = await _open(tester, locale, width, scale);
            final strings = AppLocalizations.of(
              tester.element(find.byType(BusPkScreen)),
            );
            final title = find.text(strings.busPkTitle);
            final east = english ? 'East' : '往 東門';
            final west = english ? 'West' : '往 西門';
            final swap = find.byKey(const ValueKey('bus-pk-swap-routes'));
            final refresh = find.byKey(const ValueKey('bus-pk-refresh'));
            expect(find.text('S0-1'), findsOneWidget);
            _readable(tester, title, find.byType(AppBar));
            expect(
              tester.getRect(title).left,
              greaterThanOrEqualTo(
                tester.getRect(find.byType(BackButton)).right,
              ),
            );
            expect(
              tester.getRect(title).right,
              lessThanOrEqualTo(tester.getRect(swap).left),
            );
            for (final side in ['a', 'b']) {
              final header = _header(side);
              for (final label in [east, west]) {
                final chip = _inside(
                  header,
                  find.widgetWithText(ChoiceChip, label),
                );
                _readable(tester, _inside(chip, find.text(label)), chip);
                expect(tester.widget<ChoiceChip>(chip).selected, label == east);
                expect(
                  tester.getSize(chip).shortestSide,
                  greaterThanOrEqualTo(kMinInteractiveDimension),
                );
              }
              final change = _inside(header, find.byIcon(Icons.edit_rounded));
              expect(change.hitTestable(), findsOneWidget);
              expect(
                tester
                    .getSize(_inside(header, find.byType(IconButton)))
                    .shortestSide,
                greaterThanOrEqualTo(kMinInteractiveDimension),
              );
            }
            await tester.tap(_inside(_header('a'), find.text(west)));
            await tester.pumpAndSettle();
            expect(find.text('S1-1'), findsOneWidget);
            expect(find.text(strings.etaMinutes(5)), findsWidgets);
            expect(find.text(strings.etaMinutes(9)), findsWidgets);
            await tester.tap(swap);
            await tester.pumpAndSettle();
            expect(_inside(_header('a'), find.text('286')), findsOneWidget);
            expect(_inside(_header('b'), find.text('285')), findsOneWidget);
            await tester.tap(refresh);
            await tester.pumpAndSettle();
            expect(routes.requests, [285, 286, 286, 285]);
            final selected = find.widgetWithText(ChoiceChip, west);
            expect(selected, findsNWidgets(2));
            for (final chip in tester.widgetList<ChoiceChip>(selected)) {
              expect(chip.selected, isTrue);
            }
            await tester.scrollUntilVisible(find.text('S1-8'), 170);
            await tester.pumpAndSettle();
            expect(find.text('S1-8').hitTestable(), findsOneWidget);
            // Manually pin the other side opposite to the first. Its recovery
            // action must still be reachable above the refresh countdown.
            await tester.tap(_inside(_header('b'), find.text(east)));
            await tester.pumpAndSettle();
            expect(find.text(strings.busPkNoCommonStopsTitle), findsOneWidget);
            final recover = find.byKey(
              const ValueKey('bus-pk-switch-best-direction'),
            );
            await tester.ensureVisible(recover);
            await tester.pumpAndSettle();
            expect(recover.hitTestable(), findsOneWidget);
            await tester.tap(recover);
            await tester.pumpAndSettle();
            expect(find.text(strings.busPkCommonStopsCount(8)), findsOneWidget);
            await tester.tap(find.byType(BackButton));
            await tester.pumpAndSettle();
            expect(find.byType(BusPkScreen), findsNothing);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }
}
