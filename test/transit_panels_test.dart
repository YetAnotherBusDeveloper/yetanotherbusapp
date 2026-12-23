import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/core/transit_repository.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/widgets/rail_station_picker.dart';
import 'package:taiwanbus_flutter/widgets/transit_panels.dart';

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  Brightness? brightness,
}) {
  return tester.pumpWidget(
    MaterialApp(
      locale: const Locale('zh', 'TW'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF0B7285),
          brightness: brightness ?? Brightness.light,
        ),
      ),
      home: Scaffold(body: Center(child: child)),
    ),
  );
}

void main() {
  group('RailTripTile', () {
    for (final (width, textScale) in const [
      (320.0, 1.0),
      (320.0, 1.5),
      (320.0, 2.0),
      (390.0, 1.0),
      (390.0, 1.5),
      (700.0, 1.5),
    ]) {
      testWidgets('shows both times at $width px and ${textScale}x text', (
        tester,
      ) async {
        await _pump(
          tester,
          MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
            child: SizedBox(
              width: width,
              child: const RailTripTile(
                departure: '08:10',
                arrival: '10:40',
                duration: '2 hrs 30 min',
                service: 'Tze-Chiang 123',
                detail: 'to Hualien',
              ),
            ),
          ),
        );
        final tile = tester.getRect(find.byType(RailTripTile));
        for (final text in ['08:10', '2 hrs 30 min', '10:40']) {
          final rect = tester.getRect(find.text(text));
          expect(rect.left, greaterThanOrEqualTo(tile.left + 16));
          expect(rect.right, lessThanOrEqualTo(tile.right - 16));
        }
      });
    }
  });

  group('PastTrainsDisclosure', () {
    testWidgets('labels itself by state and reports taps', (tester) async {
      var toggles = 0;
      await _pump(
        tester,
        PastTrainsDisclosure(
          count: 43,
          expanded: false,
          onToggle: () => toggles++,
        ),
      );

      expect(find.text('顯示已開出的 43 班'), findsOneWidget);
      expect(find.byIcon(Icons.chevron_right_rounded), findsOneWidget);

      await tester.tap(find.byType(PastTrainsDisclosure));
      await tester.pump();
      expect(toggles, 1);
    });

    testWidgets('flips its label and chevron when expanded', (tester) async {
      await _pump(
        tester,
        PastTrainsDisclosure(count: 43, expanded: true, onToggle: () {}),
      );

      expect(find.text('收合已開出的 43 班'), findsOneWidget);
      expect(find.byIcon(Icons.expand_more_rounded), findsOneWidget);
    });
  });

  group('RailStationField', () {
    const station = RailStation(
      stationId: '1000',
      name: '臺北',
      nameEn: 'Taipei',
      stationClass: '',
      lat: 0,
      lon: 0,
    );

    testWidgets('shows the placeholder when nothing is chosen', (tester) async {
      await _pump(
        tester,
        const RailStationField(
          label: '出發站',
          station: null,
          placeholder: '選擇出發站',
          onTap: null,
        ),
      );

      expect(find.text('選擇出發站'), findsOneWidget);
      expect(find.text('出發站'), findsOneWidget);
    });

    testWidgets('shows the chosen station and fires onTap', (tester) async {
      var taps = 0;
      await _pump(
        tester,
        RailStationField(
          label: '出發站',
          station: station,
          placeholder: '選擇出發站',
          onTap: () => taps++,
        ),
      );

      expect(find.text('臺北'), findsOneWidget);
      await tester.tap(find.byType(RailStationField));
      await tester.pump();
      expect(taps, 1);
    });
  });

  group('RailAlertCard', () {
    RailAlert alert(String title) => RailAlert(
      alertId: title,
      title: title,
      description: '',
      status: 0,
      publishTime: '',
      startTime: '',
      endTime: '',
    );

    testWidgets('caps how many alerts it lists', (tester) async {
      await _pump(
        tester,
        RailAlertCard(alerts: [alert('一'), alert('二'), alert('三'), alert('四')]),
      );

      expect(find.bySemanticsLabel(RegExp('營運公告')), findsOneWidget);
      expect(find.text('一'), findsOneWidget);
      expect(find.text('二'), findsOneWidget);
      expect(find.text('三'), findsOneWidget);
      expect(find.text('四'), findsNothing);
    });

    testWidgets('stays legible in dark mode', (tester) async {
      // The two private copies this replaced hard-coded orange.shade900 on
      // orange.shade50, which is near-invisible on the AMOLED dark surfaces.
      await _pump(
        tester,
        RailAlertCard(alerts: [alert('延誤')]),
        brightness: Brightness.dark,
      );

      final title = tester.widget<Text>(find.text('延誤'));
      final lightness = HSLColor.fromColor(title.style!.color!).lightness;
      expect(lightness, greaterThan(0.5));
      final icon = tester.widget<Icon>(
        find.byIcon(Icons.warning_amber_rounded),
      );
      expect(icon.color, title.style!.color);
    });
  });

  group('TransitEmptyPanel', () {
    testWidgets('renders an optional action', (tester) async {
      await _pump(
        tester,
        TransitEmptyPanel(
          icon: Icons.train_rounded,
          label: '選好出發站和到達站。',
          action: FilledButton(onPressed: () {}, child: const Text('用目前位置')),
        ),
      );

      expect(find.text('選好出發站和到達站。'), findsOneWidget);
      expect(find.text('用目前位置'), findsOneWidget);
    });

    testWidgets('omits the action slot when none is given', (tester) async {
      await _pump(
        tester,
        const TransitEmptyPanel(icon: Icons.train_rounded, label: '沒有資料'),
      );

      expect(find.byType(FilledButton), findsNothing);
    });
  });

  group('TransitSegmentedControl', () {
    const segments = [
      TransitSegment(value: 0, label: '班次', icon: Icons.schedule_rounded),
      TransitSegment(value: 1, label: '座位', icon: Icons.event_seat_rounded),
      TransitSegment(value: 2, label: '車站地圖', icon: Icons.map_rounded),
    ];

    testWidgets('reports the value of the tapped segment', (tester) async {
      final chosen = <int>[];
      await _pump(
        tester,
        TransitSegmentedControl<int>(
          segments: segments,
          selected: 0,
          onChanged: chosen.add,
        ),
      );

      await tester.tap(find.text('車站地圖'));
      await tester.tap(find.text('座位'));
      expect(chosen, [2, 1]);
    });

    testWidgets('exposes the selected segment to accessibility', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await _pump(
        tester,
        TransitSegmentedControl<int>(
          segments: segments,
          selected: 1,
          onChanged: (_) {},
        ),
      );

      for (final segment in segments) {
        expect(
          tester.getSemantics(find.text(segment.label)),
          isSemantics(
            label: segment.label,
            isButton: true,
            isSelected: segment.value == 1,
          ),
        );
      }
      semantics.dispose();
    });

    testWidgets('fits three segments at large text on a narrow phone', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(375, 812);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await _pump(
        tester,
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: TransitSegmentedControl<int>(
            segments: segments,
            selected: 2,
            onChanged: (_) {},
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      final control = tester.getRect(find.byType(TransitSegmentedControl<int>));
      for (final segment in segments) {
        final label = tester.getRect(find.text(segment.label));
        expect(label.left, greaterThanOrEqualTo(control.left));
        expect(label.right, lessThanOrEqualTo(control.right));
      }
    });
  });

  group('TransitStatusPill', () {
    double contrast(Color a, Color b) {
      final first = a.computeLuminance() + 0.05;
      final second = b.computeLuminance() + 0.05;
      return first > second ? first / second : second / first;
    }

    for (final brightness in Brightness.values) {
      for (final tone in TransitTone.values) {
        testWidgets('${tone.name} text is readable in ${brightness.name}', (
          tester,
        ) async {
          await _pump(
            tester,
            TransitStatusPill(text: '準點', tone: tone),
            brightness: brightness,
          );

          final pill = find.byType(TransitStatusPill);
          final box = tester.widget<Container>(
            find.descendant(of: pill, matching: find.byType(Container)),
          );
          final text = tester.widget<Text>(
            find.descendant(of: pill, matching: find.byType(Text)),
          );
          final background = Color.alphaBlend(
            (box.decoration! as BoxDecoration).color!,
            Theme.of(tester.element(pill)).colorScheme.surface,
          );
          expect(
            contrast(text.style!.color!, background),
            greaterThanOrEqualTo(4.5),
          );
        });
      }
    }
  });
}
