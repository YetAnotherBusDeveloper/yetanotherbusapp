import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:taiwanbus_flutter/app/bus_app.dart';
import 'package:taiwanbus_flutter/core/app_controller.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/core/transit_repository.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/screens/main_transit_shell.dart';
import 'package:taiwanbus_flutter/widgets/rail_station_picker.dart';
import 'package:taiwanbus_flutter/widgets/transit_panels.dart';

import 'support/ad_test_controller.dart';

class _PendingPermission extends GeolocatorPlatform {
  int checks = 0;
  int prompts = 0;
  final waiting = Completer<LocationPermission>();

  @override
  Future<bool> isLocationServiceEnabled() async => true;

  @override
  Future<LocationPermission> checkPermission() {
    checks++;
    return waiting.future;
  }

  @override
  Future<LocationPermission> requestPermission() async {
    prompts++;
    return LocationPermission.denied;
  }
}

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
  group('optional dashboards', () {
    late Future<http.Response> Function(http.Request) respond;
    setUpAll(() {
      // The real dashboards share one client. Count requests past disposal,
      // including delayed work that a UI-only assertion would not catch.
      http.runWithClient(
        () => TransitRepository.shared,
        () => MockClient((request) => respond(request)),
      );
    });

    Future<AppController> launch(WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = await createAdTestController();
      addTearDown(controller.dispose);
      await controller.updateDesktopDiscordPresenceEnabled(false);
      await controller.updateEnableSmartRecommendations(false);
      await controller.updateShowWeatherInAppBar(false);
      await controller.storage.saveRailOdSelection(
        'tra',
        origin: 'A',
        dest: 'B',
      );
      await tester.pumpWidget(
        AppControllerScope(
          controller: controller,
          child: MaterialApp(
            locale: const Locale('zh', 'TW'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const MainTransitShell(),
          ),
        ),
      );
      await tester.pump();
      return controller;
    }

    Future<void> enter(WidgetTester tester, String title) async {
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text(title),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    for (final (feature, label, entry, next) in [
      (AppFeature.metro, '捷運', '/metro/systems', '/metro/TRTC/lines'),
      (AppFeature.thsr, '高鐵', '/thsr/stations', '/thsr/seats/A'),
      (AppFeature.tra, '台鐵', '/tra/stations', '/tra/liveboard/A'),
    ]) {
      testWidgets('$label drops old HTTP responses and stops polling', (
        tester,
      ) async {
        final first = Completer<http.Response>();
        final paths = <String>[];
        final rows = feature == AppFeature.metro
            ? '[{"system":"TRTC","name":"Metro"}]'
            : '[{"station_id":"A","name":"First"},{"station_id":"B","name":"Last"}]';
        int calls(String path) =>
            paths.where((value) => value.endsWith(path)).length;
        respond = (request) async {
          final path = request.url.path;
          paths.add(path);
          if (path.endsWith(entry)) {
            if (calls(entry) == 1) return first.future;
            return http.Response(rows, 200);
          }
          return http.Response('[]', 200);
        };
        final controller = await launch(tester);
        expect(paths, isEmpty);
        await enter(tester, label);
        expect(calls(entry), 1);
        await controller.updateFeatureEnabled(feature, false);
        await tester.pump();
        final before = paths.length;
        await controller.updateFeatureEnabled(feature, true);
        await tester.pump();
        expect(paths.length, before);
        // A fresh visit must not subscribe to the previous pending response.
        await enter(tester, label);
        await tester.pump();
        expect(calls(entry), 2);
        expect(calls(next), 1, reason: '$paths');
        await controller.updateFeatureEnabled(feature, false);
        await tester.pump();
        final stopped = paths.length;
        first.complete(http.Response(rows, 200));
        await tester.pump();
        await tester.pump(const Duration(seconds: 75));
        expect(paths.length, stopped);
        expect(tester.takeException(), isNull);
        expect(
          (await controller.storage.loadRailOdSelection('tra')).origin,
          'A',
        );
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }

    testWidgets(
      'YouBike does not prompt or poll after a pending location check is cancelled',
      (tester) async {
        final previous = GeolocatorPlatform.instance;
        addTearDown(() => GeolocatorPlatform.instance = previous);
        final location = _PendingPermission();
        GeolocatorPlatform.instance = location;
        final paths = <String>[];
        respond = (request) async {
          paths.add(request.url.path);
          return http.Response('[]', 200);
        };
        final controller = await launch(tester);
        final initial = location.checks;
        await enter(tester, 'YouBike');
        expect(location.checks, initial + 1);
        await controller.updateFeatureEnabled(AppFeature.youBike, false);
        await tester.pump();
        location.waiting.complete(LocationPermission.denied);
        await tester.pump();
        await tester.pump(const Duration(seconds: 75));
        expect(location.prompts, 0);
        expect(find.byType(SnackBar), findsNothing);
        await controller.updateFeatureEnabled(AppFeature.youBike, true);
        await tester.pump();
        expect(location.checks, initial + 1);
        expect(paths.where((path) => path.contains('/bike/')), isEmpty);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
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

      expect(find.text('營運公告'), findsOneWidget);
      expect(find.text('• 一'), findsOneWidget);
      expect(find.text('• 三'), findsOneWidget);
      expect(find.text('• 四'), findsNothing);
    });

    testWidgets('stays legible in dark mode', (tester) async {
      // The two private copies this replaced hard-coded orange.shade900 on
      // orange.shade50, which is near-invisible on the AMOLED dark surfaces.
      await _pump(
        tester,
        RailAlertCard(alerts: [alert('延誤')]),
        brightness: Brightness.dark,
      );

      final title = tester.widget<Text>(find.text('營運公告'));
      final lightness = HSLColor.fromColor(title.style!.color!).lightness;
      expect(lightness, greaterThan(0.5));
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

  group('TransitPanelButton', () {
    testWidgets('keeps a long label on one line', (tester) async {
      await _pump(
        tester,
        SizedBox(
          width: 140,
          child: TransitPanelButton(
            icon: Icons.arrow_forward_rounded,
            label: 'To Taipei Nangang Exhibition Center',
            selected: true,
            onPressed: () {},
          ),
        ),
      );

      final label = tester.widget<Text>(
        find.text('To Taipei Nangang Exhibition Center'),
      );
      expect(label.maxLines, 1);
      expect(label.overflow, TextOverflow.ellipsis);
      expect(tester.takeException(), isNull);
    });
  });
}
