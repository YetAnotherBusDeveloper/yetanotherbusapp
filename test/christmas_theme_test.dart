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
import 'package:taiwanbus_flutter/widgets/christmas_theme_prompt.dart';

import 'flutter_test_config.dart';
import 'support/ad_test_controller.dart';
import 'support/fake_location.dart';
import 'support/memory_bus_repository.dart';

const _accept = '好啊，換！';
const _decline = '先不用';
const _switchTitle = '聖誕節主題';

void _setDate(DateTime date) => seasonalClock = () => date;

String _savedSettings([Map<String, Object?> more = const {}]) => jsonEncode({
  'hasCompletedOnboarding': true,
  'showWeatherInAppBar': false,
  'desktopDiscordPresenceEnabled': false,
  'enableAds': false,
  ...more,
});

Map<String, Object?> _storedSettings(SharedPreferences preferences) =>
    jsonDecode(preferences.getString('app_settings')!) as Map<String, Object?>;

Widget _host(AppController controller, Widget child) => AppControllerScope(
  controller: controller,
  child: MaterialApp(
    locale: const Locale('zh'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: child,
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({'app_settings': _savedSettings()});
  });
  tearDown(() => seasonalClock = midsummer);

  group('season', () {
    final fresh = AppSettings.defaults();
    final on2026 = fresh.copyWith(
      christmasThemeYear: 2026,
      christmasPromptYear: 2026,
    );
    final declined2026 = fresh.copyWith(christmasPromptYear: 2026);

    test('the prompt runs from the 1st to Christmas Day', () {
      expect(ChristmasTheme.shouldPrompt(fresh, DateTime(2026, 11, 30)), false);
      expect(ChristmasTheme.shouldPrompt(fresh, DateTime(2026, 12, 1)), true);
      expect(
        ChristmasTheme.shouldPrompt(fresh, DateTime(2026, 12, 25, 23, 59)),
        true,
      );
      expect(ChristmasTheme.shouldPrompt(fresh, DateTime(2026, 12, 26)), false);
    });

    test('nobody is asked twice in a year, and everybody again the next', () {
      final christmasEve = DateTime(2026, 12, 24);
      expect(ChristmasTheme.shouldPrompt(declined2026, christmasEve), false);
      expect(ChristmasTheme.shouldPrompt(on2026, christmasEve), false);
      expect(
        ChristmasTheme.shouldPrompt(declined2026, DateTime(2027, 12, 1)),
        true,
      );
      expect(ChristmasTheme.shouldPrompt(on2026, DateTime(2027, 12, 1)), true);
    });

    test('the theme lasts the December it was switched on in', () {
      expect(ChristmasTheme.isActive(on2026, DateTime(2026, 12, 1)), true);
      expect(
        ChristmasTheme.isActive(on2026, DateTime(2026, 12, 31, 23, 59)),
        true,
      );
      expect(ChristmasTheme.isActive(on2026, DateTime(2027, 1, 1)), false);
      // A clock set back must not bring it out in the middle of the year.
      expect(ChristmasTheme.isActive(on2026, DateTime(2026, 11, 30)), false);
      expect(ChristmasTheme.isActive(on2026, DateTime(2027, 12, 1)), false);
      expect(ChristmasTheme.isActive(fresh, DateTime(2026, 12, 25)), false);
    });

    test('only the 25th is Christmas Day', () {
      expect(ChristmasTheme.isChristmasDay(DateTime(2026, 12, 24)), false);
      expect(ChristmasTheme.isChristmasDay(DateTime(2026, 12, 25)), true);
      expect(ChristmasTheme.isChristmasDay(DateTime(2026, 11, 25)), false);
    });

    test('settings saved before the theme existed read as never asked', () {
      final old = AppSettings.fromJson(const {'hasCompletedOnboarding': true});
      expect(old.christmasThemeYear, 0);
      expect(old.christmasPromptYear, 0);

      final restored = AppSettings.fromJson(on2026.toJson());
      expect(restored.christmasThemeYear, 2026);
      expect(restored.christmasPromptYear, 2026);
    });
  });

  group('controller', () {
    test('switching on repaints the app and is saved on the device', () async {
      _setDate(DateTime(2026, 12, 23));
      final controller = await createAdTestController();
      addTearDown(controller.dispose);
      await controller.initializeForFirstFrame();
      expect(controller.shouldOfferChristmasTheme, true);
      final revision = controller.rootRevision.value;

      await controller.updateChristmasThemeEnabled(true, fromPrompt: true);

      expect(controller.christmasThemeActive, true);
      expect(controller.shouldOfferChristmasTheme, false);
      expect(controller.rootRevision.value, revision + 1);
      final preferences = await SharedPreferences.getInstance();
      expect(_storedSettings(preferences)['christmasThemeYear'], 2026);

      await controller.updateChristmasThemeEnabled(false);

      expect(controller.christmasThemeActive, false);
      expect(controller.shouldOfferChristmasTheme, false);
      expect(controller.rootRevision.value, revision + 2);
      expect(_storedSettings(preferences)['christmasThemeYear'], 0);
      expect(_storedSettings(preferences)['christmasPromptYear'], 2026);
    });

    test('does not ask during onboarding', () async {
      SharedPreferences.setMockInitialValues({});
      _setDate(DateTime(2026, 12, 23));
      final controller = await createAdTestController();
      addTearDown(controller.dispose);
      await controller.initializeForFirstFrame();

      expect(controller.needsOnboarding, true);
      expect(controller.shouldOfferChristmasTheme, false);
    });

    test('coming back on a new day catches up with the calendar', () async {
      SharedPreferences.setMockInitialValues({
        'app_settings': _savedSettings({
          'christmasThemeYear': 2026,
          'christmasPromptYear': 2026,
        }),
      });
      _setDate(DateTime(2026, 12, 31, 23));
      final controller = await createAdTestController();
      addTearDown(controller.dispose);
      await controller.initializeForFirstFrame();
      expect(controller.christmasThemeActive, true);
      var notified = 0;
      controller.addListener(() => notified++);
      final revision = controller.rootRevision.value;

      controller.refreshSeasonalTheme();
      expect(notified, 0, reason: 'still the same day');

      _setDate(DateTime(2027, 1, 1, 0, 5));
      controller.refreshSeasonalTheme();

      expect(notified, 1);
      expect(controller.christmasThemeActive, false);
      expect(controller.rootRevision.value, revision + 1);
    });

    test('a day that changes nothing for the theme still notifies', () async {
      _setDate(DateTime(2026, 12, 25, 23));
      final controller = await createAdTestController();
      addTearDown(controller.dispose);
      await controller.initializeForFirstFrame();
      expect(controller.shouldOfferChristmasTheme, true);
      var notified = 0;
      controller.addListener(() => notified++);

      _setDate(DateTime(2026, 12, 26, 8));
      controller.refreshSeasonalTheme();

      // The card has to hear that its time is up.
      expect(notified, 1);
      expect(controller.shouldOfferChristmasTheme, false);
    });
  });

  group('prompt', () {
    Future<AppController> pumpPrompt(WidgetTester tester) async {
      final controller = await createAdTestController();
      addTearDown(controller.dispose);
      await controller.initializeForFirstFrame();
      await tester.pumpWidget(
        _host(
          controller,
          const Scaffold(
            body: Column(children: [ChristmasThemePrompt(), Text('below')]),
          ),
        ),
      );
      await tester.pump();
      return controller;
    }

    testWidgets('takes no room outside its window', (tester) async {
      await pumpPrompt(tester);

      expect(find.text(_accept), findsNothing);
      expect(tester.getTopLeft(find.text('below')).dy, 0);
    });

    testWidgets('accepting switches the theme on and says how to undo', (
      tester,
    ) async {
      _setDate(DateTime(2026, 12, 23));
      final controller = await pumpPrompt(tester);
      expect(find.text('一年一度的聖誕節又快到啦 🎄'), findsOneWidget);

      await tester.tap(find.text(_accept));
      await tester.pumpAndSettle();

      expect(controller.christmasThemeActive, true);
      expect(find.text(_accept), findsNothing);
      expect(find.text('換上聖誕主題啦！可到「設定 › 個人化」關掉'), findsOneWidget);
    });

    testWidgets('declining leaves the theme off and does not ask again', (
      tester,
    ) async {
      _setDate(DateTime(2026, 12, 23));
      final controller = await pumpPrompt(tester);

      await tester.tap(find.text(_decline));
      await tester.pumpAndSettle();

      expect(controller.christmasThemeActive, false);
      expect(controller.settings.christmasPromptYear, 2026);
      expect(find.text(_decline), findsNothing);
      expect(find.text('沒問題！想換再來「設定 › 個人化」開啟就好'), findsOneWidget);
    });

    testWidgets('has its own greeting on Christmas Day', (tester) async {
      _setDate(DateTime(2026, 12, 25, 9));
      await pumpPrompt(tester);

      expect(find.text('今天是聖誕節啦，聖誕快樂！🎄'), findsOneWidget);
    });
  });

  group('personalization', () {
    Future<AppController> pumpScreen(WidgetTester tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(400, 2400);
      addTearDown(tester.view.reset);
      final controller = await createAdTestController();
      addTearDown(controller.dispose);
      await controller.initializeForFirstFrame();
      await tester.pumpWidget(_host(controller, const PersonalizationScreen()));
      await tester.pump();
      return controller;
    }

    testWidgets('offers the switch all December, past the prompt', (
      tester,
    ) async {
      _setDate(DateTime(2026, 12, 30));
      final controller = await pumpScreen(tester);

      await tester.tap(find.text(_switchTitle));
      await tester.pump();

      expect(controller.christmasThemeActive, true);
      expect(find.text('聖誕節主題開著，改配色先不會生效，關掉就恢復'), findsOneWidget);

      await tester.tap(find.text(_switchTitle));
      await tester.pump();

      expect(controller.christmasThemeActive, false);
      expect(find.text('聖誕節主題開著，改配色先不會生效，關掉就恢復'), findsNothing);
    });

    testWidgets('has no switch the rest of the year', (tester) async {
      await pumpScreen(tester);

      expect(find.text(_switchTitle), findsNothing);
    });
  });

  group('app', () {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const homeChannel = MethodChannel(
      'tw.avianjay.taiwanbus.flutter/home_integration',
    );
    final originalLocation = GeolocatorPlatform.instance;

    setUp(() {
      DynamicColorTestingUtils.setMockDynamicColors();
      GeolocatorPlatform.instance = FakeLocation();
      messenger.setMockMethodCallHandler(homeChannel, (_) async => null);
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

    testWidgets('wears the theme while it is on and gives the colour back', (
      tester,
    ) async {
      const chosen = Color(0xFF7B1FA2);
      SharedPreferences.setMockInitialValues({
        'app_settings': _savedSettings({
          'colorSource': 'custom',
          'seedColor': chosen.toARGB32(),
        }),
      });
      _setDate(DateTime(2026, 12, 23, 18));
      tester.platformDispatcher
        ..localesTestValue = const [Locale('zh', 'TW')]
        ..platformBrightnessTestValue = Brightness.light;
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      final controller = await createAdTestController(
        repository: MemoryBusRepository(),
      );
      await controller.initializeForFirstFrame();
      expect(controller.settings.seedColor, chosen);
      final own = ColorScheme.fromSeed(seedColor: chosen).primary;
      final christmas = ChristmasTheme.colorScheme(Brightness.light).primary;
      expect(own, isNot(christmas));

      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        await tester.pumpWidget(
          BusApp(controller: controller, analytics: controller.analytics),
        );
        await settle(tester);
        expect(schemeOf(tester).primary, own);
        expect(find.byType(ChristmasSnowfall), findsNothing);

        await tester.tap(find.text(_accept));
        await settle(tester);

        expect(schemeOf(tester).primary, christmas);
        expect(find.byType(ChristmasSnowfall), findsOneWidget);
        expect(controller.settings.seedColor, chosen);

        await controller.updateChristmasThemeEnabled(false);
        await settle(tester);

        expect(schemeOf(tester).primary, own);
        expect(find.byType(ChristmasSnowfall), findsNothing);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 30));
      } finally {
        debugDefaultTargetPlatformOverride = null;
        controller.dispose();
      }
    });
  });
}
