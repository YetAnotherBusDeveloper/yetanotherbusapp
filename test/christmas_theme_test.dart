import 'dart:convert';

import 'package:dynamic_color/test_utils.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:taiwanbus_flutter/app/bus_app.dart';
import 'package:taiwanbus_flutter/core/app_controller.dart';
import 'package:taiwanbus_flutter/core/christmas_theme.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/screens/personalization_screen.dart';
import 'package:taiwanbus_flutter/widgets/christmas_decorations.dart';
import 'package:taiwanbus_flutter/widgets/startup_transition.dart';

import 'flutter_test_config.dart';
import 'support/ad_test_controller.dart';
import 'support/fake_location.dart';
import 'support/memory_bus_repository.dart';

const _greeting = '聖誕快樂！已自動開啟聖誕主題';
const _snowMessage = '已自動開啟冬季飄雪';
const _off = '關閉';
const _themeSwitch = '聖誕節主題';
const _snowSwitch = '冬季飄雪';

void _setDate(DateTime date) => seasonalClock = () => date;

String _savedSettings([Map<String, Object?> more = const {}]) => jsonEncode({
  'hasCompletedOnboarding': true,
  'showWeatherInAppBar': false,
  'desktopDiscordPresenceEnabled': false,
  'enableAds': false,
  ...more,
});

Future<AppController> _controller() async {
  final controller = await createAdTestController();
  addTearDown(controller.dispose);
  await controller.initializeForFirstFrame();
  return controller;
}

Widget _host(AppController controller, Widget child) => AppControllerScope(
  controller: controller,
  child: MaterialApp(
    locale: const Locale('zh', 'TW'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: child,
  ),
);

const _page = Scaffold(
  body: Stack(
    fit: StackFit.expand,
    children: [
      Align(alignment: Alignment.topLeft, child: Text('content')),
      WinterEffects(),
    ],
  ),
  bottomNavigationBar: SizedBox(height: 64, child: Text('navigation')),
);

Future<void> _showNotice(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({'app_settings': _savedSettings()});
  });
  tearDown(() => seasonalClock = midsummer);

  group('calendar', () {
    final settings = AppSettings.defaults().copyWith(
      hasCompletedOnboarding: true,
    );

    test('colours end December 25, snow ends January 31', () {
      for (final (date, colors, snow) in [
        (DateTime(2026, 11, 30, 23, 59), false, false),
        (DateTime(2026, 12, 1), true, true),
        (DateTime(2026, 12, 25, 23, 59, 59), true, true),
        (DateTime(2026, 12, 26), false, true),
        (DateTime(2026, 12, 31, 23, 59), false, true),
        (DateTime(2027, 1, 1), false, true),
        (DateTime(2027, 1, 31, 23, 59, 59), false, true),
        (DateTime(2027, 2, 1), false, false),
      ]) {
        expect(
          ChristmasTheme.isActive(settings, date),
          colors,
          reason: '$date',
        );
        expect(
          ChristmasTheme.isSnowActive(settings, date),
          snow,
          reason: '$date',
        );
      }
    });

    test(
      'an answer to the previous opt-in card is respected for that winter',
      () {
        for (final accepted in [false, true]) {
          final previous = AppSettings.fromJson({
            'hasCompletedOnboarding': true,
            'christmasPromptYear': 2026,
            'christmasThemeYear': accepted ? 2026 : 0,
          });
          final restored = AppSettings.fromJson(previous.toJson());
          expect(restored.winterNoticeYear, 2026);
          expect(
            ChristmasTheme.isActive(restored, DateTime(2026, 12, 20)),
            accepted,
          );
          expect(
            ChristmasTheme.isSnowActive(restored, DateTime(2027, 1)),
            accepted,
          );
          expect(ChristmasTheme.isActive(restored, DateTime(2027, 12)), true);
        }
      },
    );
  });

  group('controller', () {
    test(
      'waits for onboarding; effects are ready on the first home frame',
      () async {
        SharedPreferences.setMockInitialValues({});
        _setDate(DateTime(2026, 12, 20));
        final controller = await _controller();
        expect(controller.christmasThemeActive, false);
        expect(controller.winterSnowActive, false);
        expect(controller.shouldShowWinterNotice, false);

        await controller.completeOnboarding();
        expect(controller.christmasThemeActive, true);
        expect(controller.winterSnowActive, true);
        expect(controller.shouldShowWinterNotice, true);
      },
    );

    test(
      'keeps the independent choices across restarts and the new year',
      () async {
        _setDate(DateTime(2026, 12, 1));
        final controller = await _controller();
        final revision = controller.rootRevision.value;
        await controller.updateWinterSnowEnabled(false);
        expect(controller.rootRevision.value, revision);
        expect(controller.christmasThemeActive, true);
        expect(controller.winterSnowActive, false);
        expect(controller.shouldShowWinterNotice, false);

        final reopened = await _controller();
        expect(reopened.christmasThemeActive, true);
        expect(reopened.winterSnowActive, false);
        _setDate(DateTime(2027, 1, 1));
        reopened.refreshSeasonalTheme();
        expect(reopened.winterSnowActive, false);
        expect(reopened.shouldShowWinterNotice, false);
        await reopened.updateWinterSnowEnabled(true);
        expect(reopened.winterSnowActive, true);
        expect(reopened.settings.winterNoticeYear, 2026);
        expect(reopened.settingsLastModifiedAt, isNull);

        _setDate(DateTime(2027, 12, 1));
        reopened.refreshSeasonalTheme();
        expect(reopened.winterSnowActive, true);
        expect(reopened.christmasThemeActive, true);
        expect(reopened.shouldShowWinterNotice, true);
      },
    );

    test('returning after Christmas restores colours but keeps snow', () async {
      _setDate(DateTime(2026, 12, 25, 23));
      final controller = await _controller();
      final revision = controller.rootRevision.value;
      var notified = 0;
      controller.addListener(() => notified++);
      controller.refreshSeasonalTheme();
      expect(notified, 0);

      _setDate(DateTime(2026, 12, 26));
      controller.refreshSeasonalTheme();
      expect(notified, 1);
      expect(controller.rootRevision.value, revision + 1);
      expect(controller.christmasThemeActive, false);
      expect(controller.winterSnowActive, true);
      _setDate(DateTime(2027, 2, 1));
      controller.refreshSeasonalTheme();
      expect(notified, 2);
      expect(controller.winterSnowActive, false);
      expect(controller.shouldShowWinterNotice, false);
    });
  });

  group('floating notice', () {
    testWidgets(
      'does not move the page or repeat after timeout, rebuild or restart',
      (tester) async {
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(360, 760);
        addTearDown(tester.view.reset);
        _setDate(DateTime(2026, 11, 30));
        final controller = await _controller();
        await tester.pumpWidget(_host(controller, _page));
        final content = tester.getRect(find.text('content'));
        final navigation = tester.getRect(find.text('navigation'));
        expect(find.byType(SnackBar), findsNothing);
        expect(find.byType(ChristmasSnowfall), findsNothing);

        _setDate(DateTime(2026, 12, 1));
        controller.refreshSeasonalTheme();
        await tester.pump();
        await _showNotice(tester);
        expect(find.text(_greeting), findsOneWidget);
        expect(find.text(_off), findsOneWidget);
        expect(find.byType(ChristmasSnowfall), findsOneWidget);
        expect(tester.getRect(find.text('content')), content);
        expect(tester.getRect(find.text('navigation')), navigation);
        expect(
          tester.getBottomLeft(find.text(_greeting)).dy,
          lessThan(navigation.top),
        );
        expect(tester.getTopLeft(find.text(_greeting)).dy, greaterThan(500));
        final bar = tester.widget<SnackBar>(find.byType(SnackBar));
        expect(bar.behavior, SnackBarBehavior.floating);
        expect(bar.persist, false);
        expect(controller.settings.winterNoticeYear, 2026);

        controller.notifyListeners();
        await tester.pump();
        await tester.pump(bar.duration);
        await _showNotice(tester);
        expect(find.byType(SnackBar), findsNothing);
        expect(controller.christmasThemeActive, true);
        expect(controller.winterSnowActive, true);

        final reopened = await _controller();
        expect(reopened.shouldShowWinterNotice, false);
        expect(reopened.settingsLastModifiedAt, isNull);
        _setDate(DateTime(2027, 1, 1));
        await tester.pumpWidget(_host(reopened, _page));
        await _showNotice(tester);
        expect(find.byType(SnackBar), findsNothing);
        expect(find.byType(ChristmasSnowfall), findsOneWidget);
      },
    );

    testWidgets(
      '關閉 restores the normal UI and remembers the opt-out through January',
      (tester) async {
        _setDate(DateTime(2026, 12, 25));
        final controller = await _controller();
        await tester.pumpWidget(_host(controller, _page));
        await _showNotice(tester);
        expect(find.text(_greeting), findsOneWidget);
        await tester.tap(find.text(_off));
        await tester.pumpAndSettle();
        expect(find.byType(SnackBar), findsNothing);
        expect(find.byType(ChristmasSnowfall), findsNothing);
        expect(controller.christmasThemeActive, false);
        expect(controller.winterSnowActive, false);

        final reopened = await _controller();
        expect(reopened.christmasThemeActive, false);
        expect(reopened.shouldShowWinterNotice, false);
        _setDate(DateTime(2027, 1, 31));
        expect(reopened.winterSnowActive, false);
        expect(reopened.shouldShowWinterNotice, false);
        _setDate(DateTime(2027, 12, 1));
        expect(reopened.christmasThemeActive, true);
        expect(reopened.winterSnowActive, true);
        expect(reopened.shouldShowWinterNotice, true);
      },
    );

    testWidgets('a late update only announces snow, with the same off action', (
      tester,
    ) async {
      _setDate(DateTime(2026, 12, 26));
      final controller = await _controller();
      await tester.pumpWidget(_host(controller, _page));
      await _showNotice(tester);
      expect(find.text(_greeting), findsNothing);
      expect(find.text(_snowMessage), findsOneWidget);
      expect(controller.christmasThemeActive, false);
      expect(controller.winterSnowActive, true);
      await tester.tap(find.text(_off));
      await tester.pumpAndSettle();
      expect(find.byType(ChristmasSnowfall), findsNothing);
      expect(controller.settings.christmasThemeOffYear, 0);
      expect(controller.settings.winterSnowOffYear, 2026);
    });

    testWidgets('does not replace an existing message or queue duplicates', (
      tester,
    ) async {
      final controller = await _controller();
      await tester.pumpWidget(_host(controller, _page));
      final messenger = ScaffoldMessenger.of(
        tester.element(find.text('content')),
      );
      final existing = messenger.showSnackBar(
        const SnackBar(content: Text('existing'), persist: true),
      );
      await tester.pumpAndSettle();
      _setDate(DateTime(2026, 12, 24));
      controller.refreshSeasonalTheme();
      await tester.pump();
      controller.notifyListeners();
      await _showNotice(tester);
      expect(find.text('existing'), findsOneWidget);
      expect(find.text(_greeting), findsNothing);

      existing.close();
      await _showNotice(tester);
      await _showNotice(tester);
      expect(find.text(_greeting), findsOneWidget);
      await tester.tap(find.text(_off));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('waits for the home route to be visible after a deep link', (
      tester,
    ) async {
      _setDate(DateTime(2026, 11, 30));
      final controller = await _controller();
      await tester.pumpWidget(_host(controller, _page));
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('another page')),
        ),
      );
      await tester.pumpAndSettle();
      _setDate(DateTime(2026, 12, 1));
      controller.refreshSeasonalTheme();
      await _showNotice(tester);
      expect(controller.shouldShowWinterNotice, true);
      expect(find.text(_greeting), findsNothing);

      navigator.pop();
      await tester.pump();
      // The outgoing and incoming Scaffolds share a SnackBar during a Hero
      // flight. Check after the outgoing page has actually left the tree.
      await tester.pump(const Duration(milliseconds: 500));
      await _showNotice(tester);
      expect(find.text('another page'), findsNothing);
      expect(find.text(_greeting), findsOneWidget);
      expect(controller.shouldShowWinterNotice, false);
      await tester.pump(const Duration(seconds: 7));
      await _showNotice(tester);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('keeps the off action available with accessible navigation', (
      tester,
    ) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(320, 568);
      addTearDown(tester.view.reset);
      tester.platformDispatcher
        ..textScaleFactorTestValue = 2
        ..accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
          accessibleNavigation: true,
        );
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      _setDate(DateTime(2027, 1, 15));
      final controller = await _controller();
      await tester.pumpWidget(_host(controller, _page));
      await _showNotice(tester);
      await tester.pump(const Duration(seconds: 10));
      expect(find.text(_snowMessage), findsOneWidget);
      expect(tester.widget<SnackBar>(find.byType(SnackBar)).persist, true);
      await tester.tap(find.text(_off));
      await tester.pumpAndSettle();
      expect(controller.winterSnowActive, false);
      expect(controller.settings.winterSnowOffYear, 2026);
    });
  });

  group('personalization', () {
    Future<AppController> pumpScreen(WidgetTester tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(400, 2400);
      addTearDown(tester.view.reset);
      final controller = await _controller();
      await tester.pumpWidget(_host(controller, const PersonalizationScreen()));
      await tester.pump();
      return controller;
    }

    testWidgets('colours and snow have independent switches', (tester) async {
      _setDate(DateTime(2026, 12, 22));
      final controller = await pumpScreen(tester);
      const override = '關閉聖誕主題後，就會套用你選的配色。';
      expect(find.text(override), findsOneWidget);
      await tester.tap(find.text(_themeSwitch));
      await tester.pump();
      expect(controller.christmasThemeActive, false);
      expect(controller.winterSnowActive, true);
      expect(find.text(override), findsNothing);

      await tester.tap(find.text(_snowSwitch));
      await tester.pump();
      expect(controller.winterSnowActive, false);
      await tester.tap(find.text(_themeSwitch));
      await tester.pump();
      expect(controller.christmasThemeActive, true);
      expect(controller.winterSnowActive, false);
      expect(controller.shouldShowWinterNotice, false);
    });

    testWidgets('only snow after Christmas and neither in February', (
      tester,
    ) async {
      _setDate(DateTime(2026, 12, 26));
      final controller = await pumpScreen(tester);
      expect(find.text(_themeSwitch), findsNothing);
      expect(find.text(_snowSwitch), findsOneWidget);
      _setDate(DateTime(2027, 1, 31));
      controller.refreshSeasonalTheme();
      await tester.pump();
      expect(find.text(_themeSwitch), findsNothing);
      expect(find.text(_snowSwitch), findsOneWidget);
      _setDate(DateTime(2027, 2, 1));
      controller.refreshSeasonalTheme();
      await tester.pump();
      expect(find.text(_themeSwitch), findsNothing);
      expect(find.text(_snowSwitch), findsNothing);
    });
  });

  group('app', () {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const homeChannel = MethodChannel(
      'tw.avianjay.taiwanbus.flutter/home_integration',
    );
    final originalLocation = GeolocatorPlatform.instance;
    const chosen = Color(0xFF7B1FA2);
    final own = ColorScheme.fromSeed(seedColor: chosen).primary;
    final christmas = ChristmasTheme.colorScheme(Brightness.light).primary;

    setUp(() {
      DynamicColorTestingUtils.setMockDynamicColors();
      GeolocatorPlatform.instance = FakeLocation();
      messenger.setMockMethodCallHandler(homeChannel, (_) async => null);
      SharedPreferences.setMockInitialValues({
        'app_settings': _savedSettings({
          'colorSource': 'custom',
          'seedColor': chosen.toARGB32(),
        }),
      });
    });
    tearDown(() {
      GeolocatorPlatform.instance = originalLocation;
      messenger.setMockMethodCallHandler(homeChannel, null);
    });

    Future<void> settle(WidgetTester tester) async {
      for (var passed = 0; passed < 2600; passed += 100) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 1)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    ColorScheme schemeOf(WidgetTester tester) =>
        Theme.of(tester.element(find.byType(Scaffold).first)).colorScheme;

    Future<void> withApp(
      WidgetTester tester,
      Future<void> Function(AppController) check, {
      required Size size,
      StartupAnimation? startup,
    }) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = size;
      addTearDown(tester.view.reset);
      tester.platformDispatcher
        ..localesTestValue = const [Locale('zh', 'TW')]
        ..platformBrightnessTestValue = Brightness.light;
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      final controller = await createAdTestController(
        repository: MemoryBusRepository(),
      );
      await controller.initializeForFirstFrame();
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        await tester.pumpWidget(
          BusApp(
            controller: controller,
            analytics: controller.analytics,
            startup: startup,
          ),
        );
        await check(controller);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 30));
        debugDefaultTargetPlatformOverride = null;
        controller.dispose();
      }
    }

    testWidgets(
      'mobile starts in theme, waits for entrance, then one tap restores the chosen colour',
      (tester) async {
        _setDate(DateTime(2026, 12, 23, 18));
        await withApp(
          tester,
          (controller) async {
            expect(find.text(_greeting), findsNothing);
            await settle(tester);
            expect(schemeOf(tester).primary, christmas);
            expect(find.byType(ChristmasSnowfall), findsOneWidget);
            expect(find.text(_greeting), findsOneWidget);
            expect(
              tester.getBottomLeft(find.text(_greeting)).dy,
              lessThan(tester.getTopLeft(find.byType(NavigationBar)).dy),
            );
            await tester.tap(find.text(_off));
            await settle(tester);
            expect(schemeOf(tester).primary, own);
            expect(controller.settings.seedColor, chosen);
            expect(find.byType(ChristmasSnowfall), findsNothing);
            expect(find.text(_greeting), findsNothing);
          },
          size: const Size(390, 844),
          startup: StartupAnimation(),
        );
      },
    );

    testWidgets('desktop left open through midnight drops only the colours', (
      tester,
    ) async {
      _setDate(DateTime(2026, 12, 25, 23, 59, 50));
      await withApp(tester, (controller) async {
        await settle(tester);
        expect(schemeOf(tester).primary, christmas);
        expect(find.text(_greeting), findsOneWidget);
        _setDate(DateTime(2026, 12, 26));
        await tester.pump(const Duration(seconds: 8));
        await settle(tester);
        expect(schemeOf(tester).primary, own);
        expect(find.byType(ChristmasSnowfall), findsOneWidget);
        expect(find.byType(SnackBar), findsNothing);
        expect(controller.settings.seedColor, chosen);
      }, size: const Size(1440, 950));
    });
  });
}
