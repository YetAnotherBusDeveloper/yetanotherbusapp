import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:taiwanbus_flutter/app/bus_app.dart';
import 'package:taiwanbus_flutter/core/transit_repository.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/screens/tra_screen.dart';
import 'package:taiwanbus_flutter/widgets/transit_panels.dart';

import 'support/ad_test_controller.dart';

/// Minutes since today's midnight. The screen reads the wall clock, so the
/// trains are placed around it; hours past 23 are valid rail times.
int _nowMinutes() {
  final now = DateTime.now();
  return now.hour * 60 + now.minute;
}

String _clock(int minutes) =>
    '${(minutes ~/ 60).toString().padLeft(2, '0')}:'
    '${(minutes % 60).toString().padLeft(2, '0')}';

/// The same moment as a wall clock shows it, past midnight included.
String _wallClock(int minutes) => _clock(minutes % (24 * 60));

Map<String, Object> _station(String id, String name, String nameEn) => {
  'station_id': id,
  'name': name,
  'name_en': nameEn,
  'station_class': '1',
  // No coordinates, so the map panel draws no network tiles.
  'lat': 0,
  'lon': 0,
};

Map<String, Object> _train(String no, String type, int departure) => {
  'train_no': no,
  'train_type': type,
  'direction': 1,
  'start_station': '基隆',
  'end_station': '彰化',
  'origin_departure': _clock(departure),
  'dest_arrival': _clock(departure + 150),
};

Map<String, Object> _live(String no, int departure, int delay) => {
  'train_no': no,
  'station_id': '1000',
  'scheduled_departure': '${_clock(departure)}:00',
  'delay_minutes': delay,
};

Object _respond(String path, int now) {
  if (path.endsWith('/tra/stations')) {
    return [
      _station('1000', '臺北', 'Taipei'),
      _station('3300', '臺中', 'Taichung'),
    ];
  }
  if (path.endsWith('/tra/alerts')) {
    return [
      {'alert_id': 'delay', 'title': '目前有 69 班列車延誤'},
    ];
  }
  if (path.endsWith('/tra/timetable/od')) {
    return [
      // Just after midnight there is no room for 40 minutes ago.
      _train('111', '區間', max(0, now - 40)),
      _train('105', '自強(推拉式自強號且無自行車車廂)', now + 20),
      _train('2005', '區間快', now + 60),
      _train('161', '自強(3000)(EMU3000 型電車)', now + 90),
      _train('193', '普悠瑪(普悠瑪)', now + 180),
    ];
  }
  if (path.contains('/tra/liveboard/')) {
    return [_live('2005', now + 60, 7), _live('161', now + 90, 0)];
  }
  if (path.contains('/tra/train-positions/')) {
    return [
      {
        'train_no': '2005',
        'train_type': '區間快',
        'starting_station_name': '基隆',
        'ending_station_name': '彰化',
        'delay_minutes': 7,
        'status': 'between_stations',
        'progress': 0.4,
        'current_station_name': '臺北',
        'next_station_name': '萬華',
        'updated_at': '2026-12-23T09:11:30+08:00',
      },
    ];
  }
  return const [];
}

/// The default test font draws every glyph one em wide, which makes clock
/// times far wider than on a phone. Roboto ships with the SDK; Chinese still
/// falls back to the square test font, which matches its real width.
Future<void> _loadRoboto() async {
  final root = Platform.environment['FLUTTER_ROOT'];
  if (root == null) return;
  final loader = FontLoader('Roboto');
  for (final weight in ['Regular', 'Medium', 'Bold']) {
    final file = File(
      '$root/bin/cache/artifacts/material_fonts/Roboto-$weight.ttf',
    );
    loader.addFont(file.readAsBytes().then(ByteData.sublistView));
  }
  await loader.load();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late int now;
  // TransitRepository.shared keeps the first client it is built with, so one
  // client serves every test in this file.
  final client = MockClient(
    (request) async => http.Response.bytes(
      utf8.encode(jsonEncode(_respond(request.url.path, now))),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    ),
  );

  setUpAll(_loadRoboto);

  Future<void> openScreen(WidgetTester tester, {double textScale = 1}) async {
    now = _nowMinutes();
    SharedPreferences.setMockInitialValues({
      'rail_od_selection_tra': jsonEncode({'origin': '1000', 'dest': '3300'}),
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(375, 812);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final controller = await createAdTestController();
    addTearDown(controller.dispose);

    await http.runWithClient(() async {
      TransitRepository.shared.invalidateCache('tra_');
      await tester.pumpWidget(
        AppControllerScope(
          controller: controller,
          child: MaterialApp(
            locale: const Locale('zh', 'TW'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            theme: ThemeData(
              colorScheme: ColorScheme.fromSeed(
                seedColor: const Color(0xFF0B7285),
                brightness: Brightness.dark,
              ),
            ),
            home: const TraScreen(isActive: true, showAdBanner: false),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }, () => client);
  }

  /// Unmounts the screen so its refresh timers do not outlive the test.
  Future<void> closeScreen(WidgetTester tester) =>
      tester.pumpWidget(const SizedBox.shrink());

  Finder inTrain(String trainNo, Finder matching) => find.descendant(
    of: find.byKey(ValueKey('tra-train-$trainNo')),
    matching: matching,
  );

  testWidgets('lists the trains as rows of one card', (tester) async {
    await openScreen(tester);

    expect(find.byType(TransitListCard), findsOneWidget);
    expect(find.byType(RailTripTile), findsNWidgets(4));
    expect(find.text('還有 4 班可搭'), findsOneWidget);
    expect(inTrain('2005', find.textContaining('區間快 2005')), findsOneWidget);
    expect(inTrain('105', find.textContaining('自強 105')), findsOneWidget);
    expect(inTrain('161', find.textContaining('自強(3000) 161')), findsOneWidget);

    await tester.ensureVisible(find.byKey(const ValueKey('tra-past-toggle')));
    await tester.tap(find.byKey(const ValueKey('tra-past-toggle')));
    await tester.pumpAndSettle();

    expect(find.byType(TransitListCard), findsOneWidget);
    expect(find.byType(RailTripTile), findsNWidgets(5));
    expect(tester.takeException(), isNull);
    await closeScreen(tester);
  });

  testWidgets('shows each status only when the data supports it', (
    tester,
  ) async {
    await openScreen(tester);

    expect(inTrain('2005', find.textContaining('晚 7 分')), findsOneWidget);
    expect(
      inTrain('2005', find.textContaining('${_wallClock(now + 67)} 發車')),
      findsOneWidget,
    );
    expect(inTrain('161', find.textContaining('準點')), findsOneWidget);
    expect(inTrain('105', find.textContaining('分後')), findsOneWidget);
    // A far-future train the live board has not mentioned claims nothing: its
    // only pill is the one naming the service.
    expect(inTrain('193', find.byType(TransitStatusPill)), findsOneWidget);
    await closeScreen(tester);
  });

  testWidgets('keeps the blocks and the station fields aligned', (
    tester,
  ) async {
    await openScreen(tester);

    final origin = tester.getRect(
      find.byKey(const ValueKey('tra-origin-selector')),
    );
    final dest = tester.getRect(
      find.byKey(const ValueKey('tra-dest-selector')),
    );
    final date = tester.getRect(find.byKey(const ValueKey('tra-date')));
    expect(dest.left, origin.left);
    expect(dest.right, origin.right);
    expect(date.left, origin.left);

    final picker = tester.getRect(find.byType(RailRoutePicker));
    for (final block in [
      find.byType(RailAlertCard),
      find.byWidgetPredicate((widget) => widget is TransitSegmentedControl),
      find.byType(TransitListCard),
    ]) {
      final rect = tester.getRect(block);
      expect(rect.left, picker.left);
      expect(rect.right, picker.right);
    }
    await closeScreen(tester);
  });

  testWidgets('opens the tapped train on the map panel', (tester) async {
    await openScreen(tester);

    await tester.ensureVisible(find.byKey(const ValueKey('tra-train-2005')));
    await tester.tap(find.byKey(const ValueKey('tra-train-2005')));
    await tester.pumpAndSettle();

    expect(find.text('區間快 2005'), findsOneWidget);
    expect(find.textContaining('晚 7 分'), findsOneWidget);
    expect(find.textContaining('T09:11'), findsNothing);
    expect(find.text('看班次'), findsNothing);
    expect(tester.takeException(), isNull);
    await closeScreen(tester);
  });

  for (final scale in [1.0, 1.235, 2.0]) {
    testWidgets('lays out in dark mode at text scale $scale', (tester) async {
      await openScreen(tester, textScale: scale);
      expect(tester.takeException(), isNull);

      await tester.ensureVisible(find.byKey(const ValueKey('tra-past-toggle')));
      await tester.tap(find.byKey(const ValueKey('tra-past-toggle')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('tra-train-193')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(const ValueKey('tra-train-193')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await closeScreen(tester);
    });
  }
}
