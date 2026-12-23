import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:taiwanbus_flutter/app/bus_app.dart';
import 'package:taiwanbus_flutter/core/app_controller.dart';
import 'package:taiwanbus_flutter/core/transit_repository.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/screens/thsr_dashboard_screen.dart';
import 'package:taiwanbus_flutter/widgets/transit_panels.dart';

import 'support/ad_test_controller.dart';

// The shared repository keeps the first client it is given, so every test reads
// its trains from here.
var _trains = <Map<String, Object>>[];

final _client = MockClient((request) async {
  final path = request.url.path;
  final Object body = path.endsWith('/thsr/stations')
      ? [
          {'station_id': '0990', 'name': '南港', 'name_en': 'Nangang'},
        ]
      : path.contains('/thsr/seats/')
      ? _trains
      : const [];
  return http.Response.bytes(utf8.encode(jsonEncode(body)), 200);
});

/// Hours past 23 mean after midnight, so such a train never counts as departed
/// whenever the test runs.
Map<String, Object> _train(
  String trainNo,
  String departure, {
  List<(String, String, String)> stops = const [('左營', 'O', 'O')],
}) => {
  'train_no': trainNo,
  'departure_time': departure,
  'destination': stops.last.$1,
  'seat_info': [
    for (final (name, standard, business) in stops)
      {
        'station_id': name,
        'station_name': name,
        'standard_seat': standard,
        'business_seat': business,
      },
  ],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppController controller;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    controller = await createAdTestController();
  });
  tearDown(() => controller.dispose());

  Future<void> pumpScreen(
    WidgetTester tester,
    List<Map<String, Object>> trains, {
    double textScale = 1,
  }) async {
    _trains = trains;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(375, 812);
    addTearDown(tester.view.reset);
    await http.runWithClient(() async {
      TransitRepository.shared.invalidateCache('thsr_');
      await tester.pumpWidget(
        AppControllerScope(
          controller: controller,
          child: MaterialApp(
            locale: const Locale('zh', 'TW'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(textScale)),
              child: child!,
            ),
            home: const ThsrScreen(isActive: true, showAdBanner: false),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }, () => _client);
    // Unmounting stops the screen's refresh timers.
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
  }

  List<(String?, String, TransitTone)> pills(WidgetTester tester) => tester
      .widgetList<TransitStatusPill>(find.byType(TransitStatusPill))
      .map((pill) => (pill.label, pill.text, pill.tone))
      .toList();

  testWidgets('seat codes are mapped and unknown values are never green', (
    tester,
  ) async {
    await pumpScreen(tester, [
      _train('0801', '24:10', stops: const [('左營', 'X', 'l')]),
      _train('0803', '25:10', stops: const [('左營', 'o', '')]),
      _train('0805', '26:10', stops: const [('左營', 'x', '?')]),
    ]);

    expect(pills(tester), const [
      ('標準車', '已售完', TransitTone.negative),
      ('商務車', '座位有限', TransitTone.warning),
      ('標準車', '有座位', TransitTone.positive),
      ('商務車', '未提供', TransitTone.neutral),
      ('標準車', '已售完', TransitTone.negative),
      ('商務車', '?', TransitTone.neutral),
    ]);
  });

  testWidgets('a row summarises the ride to the destination', (tester) async {
    await pumpScreen(tester, [
      _train(
        '0801',
        '24:10',
        stops: const [('台北', 'O', 'O'), ('左營', 'X', 'L')],
      ),
    ]);

    expect(find.text('往 左營'), findsOneWidget);
    expect(pills(tester), const [
      ('標準車', '已售完', TransitTone.negative),
      ('商務車', '座位有限', TransitTone.warning),
    ]);
  });

  testWidgets('trains are listed by departure time', (tester) async {
    await pumpScreen(tester, [
      _train('0805', '26:00'),
      _train('0801', '24:10'),
      _train('0803', '25:05'),
    ]);

    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(top('24:10'), lessThan(top('25:05')));
    expect(top('25:05'), lessThan(top('26:00')));
  });

  testWidgets('departed trains stay behind the disclosure', (tester) async {
    await pumpScreen(tester, [
      _train('0801', '00:00'),
      _train('0803', '24:10'),
    ]);
    expect(find.text('00:00'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('thsr-seats-past-toggle')));
    await tester.pumpAndSettle();

    expect(
      tester.getTopLeft(find.text('00:00')).dy,
      lessThan(tester.getTopLeft(find.text('24:10')).dy),
    );
    expect(find.text('已開出'), findsOneWidget);
  });

  testWidgets('the time column holds at twice the text size', (tester) async {
    await pumpScreen(tester, [
      _train('1241', '24:10'),
      _train('805', '25:10'),
    ], textScale: 2);

    final number = tester.renderObject<RenderParagraph>(find.text('1241'));
    final lines = number
        .getBoxesForSelection(
          const TextSelection(baseOffset: 0, extentOffset: 4),
        )
        .map((box) => box.top)
        .toSet();
    expect(lines, hasLength(1));

    final destinations = find.text('往 左營');
    expect(
      tester.getTopLeft(destinations.first).dx,
      tester.getTopLeft(destinations.last).dx,
    );

    await tester.tap(find.text('24:10'));
    await tester.pumpAndSettle();

    // Two characters on one line are wider than they are tall.
    final stop = tester.getSize(find.text('左營'));
    expect(stop.width, greaterThan(stop.height));
  });

  testWidgets('tapping a row shows every stop', (tester) async {
    await pumpScreen(tester, [
      _train(
        '0801',
        '24:10',
        stops: const [('台北', 'O', 'O'), ('台中', 'L', 'O'), ('左營', 'X', 'O')],
      ),
    ]);
    Finder row({required bool expanded}) => find.byWidgetPredicate(
      (widget) => widget is Semantics && widget.properties.expanded == expanded,
    );
    expect(row(expanded: false), findsOneWidget);
    expect(find.text('台中'), findsNothing);

    await tester.tap(find.text('24:10'));
    await tester.pumpAndSettle();

    expect(row(expanded: true), findsOneWidget);
    for (final stop in ['台北', '台中', '左營']) {
      expect(find.text(stop), findsOneWidget);
    }
    expect(find.text('座位有限'), findsOneWidget);

    await tester.tap(find.text('24:10'));
    await tester.pumpAndSettle();
    expect(find.text('台中'), findsNothing);
  });
}
