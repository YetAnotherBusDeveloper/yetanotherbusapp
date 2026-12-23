import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:taiwanbus_flutter/app/bus_app.dart';
import 'package:taiwanbus_flutter/core/app_build_info.dart';
import 'package:taiwanbus_flutter/core/app_controller.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/l10n/localized_labels.dart';
import 'package:taiwanbus_flutter/screens/onboarding_screen.dart';

import 'support/ad_test_controller.dart';
import 'support/fake_gyroscope.dart';
import 'support/fake_location.dart';
import 'support/memory_bus_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const homeChannel = MethodChannel(
    'tw.avianjay.taiwanbus.flutter/home_integration',
  );
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final originalLocation = GeolocatorPlatform.instance;
  late FakeLocation location;
  late AppLocalizations l10n;

  setUp(() {
    fakeGyroscope();
    SharedPreferences.setMockInitialValues({
      'app_settings': jsonEncode({
        // Not the host machine's Discord.
        'desktopDiscordPresenceEnabled': false,
      }),
    });
    messenger.setMockMethodCallHandler(homeChannel, (_) async => null);
    GeolocatorPlatform.instance = location = FakeLocation(
      permission: LocationPermission.denied,
    );
  });
  tearDown(() {
    GeolocatorPlatform.instance = originalLocation;
    messenger.setMockMethodCallHandler(homeChannel, null);
  });

  Future<AppController> open(
    WidgetTester tester, {
    MemoryBusRepository? repository,
    Size size = const Size(390, 844),
    double textScale = 1,
    Locale locale = const Locale('zh', 'TW'),
    bool reduceMotion = false,
  }) async {
    final controller = await createAdTestController(
      repository: repository ?? MemoryBusRepository(downloaded: false),
    );
    await controller.initializeForFirstFrame();
    addTearDown(controller.dispose);
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = size
      ..padding = const FakeViewPadding(top: 24, bottom: 34);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures(reduceMotion: reduceMotion);
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pumpWidget(
      AppControllerScope(
        controller: controller,
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: const OnboardingScreen(),
        ),
      ),
    );
    l10n = AppLocalizations.of(tester.element(find.byType(OnboardingScreen)));
    return controller;
  }

  Finder button(String label) =>
      find.widgetWithText(FilledButton, label).hitTestable();

  /// Runs the clock in steps, with real time for platform channels to answer.
  Future<void> advance(WidgetTester tester, int milliseconds) async {
    for (var passed = 0; passed < milliseconds; passed += 50) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 1)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  for (final locale in const [Locale('zh', 'TW'), Locale('en')]) {
    for (final (size, textScale) in const [
      (Size(320, 568), 1.0),
      (Size(320, 568), 1.3),
      (Size(390, 844), 1.0),
      (Size(390, 844), 2.0),
      (Size(844, 390), 1.0),
      (Size(820, 1180), 1.0),
    ]) {
      testWidgets(
        'the main button never moves in $locale at $size and $textScale',
        (tester) async {
          // With Reduce Motion everything stands still, so this also settles.
          final controller = await open(
            tester,
            size: size,
            textScale: textScale,
            locale: locale,
            reduceMotion: true,
          );
          await tester.pumpAndSettle();
          expect(find.textContaining(l10n.termsOfService), findsOneWidget);
          final place = tester.getRect(button(l10n.onboardingStart));
          expect(place.bottom, lessThanOrEqualTo(size.height - 34));
          Future<void> continueWith(String label) async {
            final now = tester.getRect(button(label));
            expect((now.top, now.bottom), (place.top, place.bottom));
            await tester.tap(button(label));
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
          }

          await continueWith(l10n.onboardingStart);
          expect(find.text(l10n.onboardingCityTitle), findsOneWidget);
          final chooseCity = find.text(l10n.onboardingChooseCity);
          if (AppBuildInfo.isAppStoreBuild) {
            // One neutral button opens the system's question; nothing skips it.
            expect(chooseCity, findsNothing);
            location.answer = LocationPermission.denied;
            await continueWith(l10n.onboardingContinue);
            expect(location.requests, 1);
          } else {
            await tester.ensureVisible(chooseCity);
            await tester.tap(chooseCity);
            await tester.pumpAndSettle();
            expect(location.requests, 0);
          }

          final city = localizedBusProvider(l10n, BusProvider.lie);
          final lastCity = find.widgetWithText(FilterChip, city);
          await tester.ensureVisible(lastCity);
          await tester.tap(lastCity);
          await tester.pumpAndSettle();
          await tester.tap(button(l10n.commonDone));
          await tester.pumpAndSettle();
          // The city that nobody chose is gone.
          expect(controller.selectedProviders, [BusProvider.lie]);

          await continueWith(l10n.onboardingContinueIn(city));
          expect(find.text(l10n.onboardingStopTitle), findsOneWidget);
          expect(controller.isDatabaseReady(BusProvider.lie), isTrue);
          await continueWith(l10n.onboardingLookAround);
          expect(controller.needsOnboarding, isFalse);
        },
      );
    }
  }

  testWidgets('the location finds the city and stops, one of which is saved', (
    tester,
  ) async {
    final repository = MemoryBusRepository(downloaded: false)
      ..addStation('11', '捷運西門站', arrivals: [('307', '撫遠街', 125)])
      ..addStation('12', '中華路北站', arrivals: [('9', '圓環', 300)]);
    final controller = await open(tester, repository: repository);
    await advance(tester, 2500);
    await tester.tap(button(l10n.onboardingStart));
    await advance(tester, 1100);
    expect(location.requests, 0);
    await tester.tap(button(l10n.onboardingContinue));
    await advance(tester, 400);
    expect(location.requests, 1);
    expect(controller.settings.provider, BusProvider.tpe);
    expect(button(l10n.onboardingContinueIn('台北市')), findsOneWidget);

    // It drives on by itself.
    await advance(tester, 2400);
    expect(find.text('捷運西門站').hitTestable(), findsOneWidget);
    expect(button(l10n.onboardingLookAround), findsOneWidget);
    await tester.tap(find.byIcon(Icons.favorite_border_rounded).first);
    await tester.pump();
    // The heart does not wait for the widgets and the watch.
    expect(find.byIcon(Icons.favorite_rounded), findsOneWidget);
    await advance(tester, 600);
    expect(
      controller.favoritesInGroup(controller.favoriteGroupNames.single),
      hasLength(1),
    );
    await tester.tap(button(l10n.commonDone));
    await advance(tester, 400);
    expect(controller.needsOnboarding, isFalse);
  });

  testWidgets('somebody who comes back keeps the other cities', (tester) async {
    SharedPreferences.setMockInitialValues({
      'app_settings': jsonEncode({
        'provider': 'txg',
        'selectedProviders': ['txg', 'khh'],
        'desktopDiscordPresenceEnabled': false,
      }),
    });
    final repository = MemoryBusRepository();
    final controller = await open(tester, repository: repository);
    await advance(tester, 100);
    await tester.tap(button(l10n.onboardingStart));
    await advance(tester, 1100);
    await tester.tap(button(l10n.onboardingContinue));
    await advance(tester, 400);
    expect(controller.settings.provider, BusProvider.tpe);
    expect(
      controller.selectedProviders,
      unorderedEquals([BusProvider.tpe, BusProvider.txg, BusProvider.khh]),
    );
  });

  testWidgets('a city is added when the first launch is repeated', (
    tester,
  ) async {
    location.answer = LocationPermission.denied;
    // Nothing is downloaded, as on the web.
    final controller = await open(tester, reduceMotion: true);
    await controller.updateSelectedProviders([BusProvider.khh]);
    await controller.completeOnboarding();
    await controller.setOnboardingCompleted(false);
    await tester.tap(button(l10n.onboardingStart));
    await tester.pumpAndSettle();
    // App Store builds open the list once the location is refused.
    await tester.tap(
      AppBuildInfo.isAppStoreBuild
          ? button(l10n.onboardingContinue)
          : find.text(l10n.onboardingChooseCity),
    );
    await advance(tester, 200);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilterChip, '台南市'));
    await tester.pumpAndSettle();
    expect(
      controller.selectedProviders,
      unorderedEquals([BusProvider.khh, BusProvider.tnn]),
    );
  });

  testWidgets('closing the list without a choice still offers the location', (
    tester,
  ) async {
    await open(tester, reduceMotion: true);
    await tester.tap(button(l10n.onboardingStart));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.onboardingChooseCity));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(195, 30));
    await tester.pumpAndSettle();
    expect(find.byType(FilterChip), findsNothing);
    await tester.tap(button(l10n.onboardingContinue));
    await advance(tester, 200);
    expect(location.requests, 1);
    await tester.pumpAndSettle();
    // There, the list only comes after the question.
  }, skip: AppBuildInfo.isAppStoreBuild);

  testWidgets('nobody waits for the download, which runs only once', (
    tester,
  ) async {
    final repository = MemoryBusRepository(downloaded: false)
      ..downloadsHeld = Completer();
    final controller = await open(tester, repository: repository);
    await tester.tap(button(l10n.onboardingStart));
    await advance(tester, 1100);
    await tester.tap(button(l10n.onboardingContinue));
    await advance(tester, 2800);
    expect(find.text(l10n.onboardingDownloading(40)), findsOneWidget);

    await tester.tap(button(l10n.onboardingLookAround));
    await advance(tester, 400);
    expect(controller.needsOnboarding, isFalse);
    // What the home screen does next must not start a second one.
    await controller.maybeCheckForDatabaseUpdatesOnLaunch();
    await tester.pumpWidget(const SizedBox.shrink());
    expect(repository.downloads, [BusProvider.tpe]);
    expect(controller.isDatabaseReady(BusProvider.tpe), isFalse);

    repository.downloadsHeld!.complete();
    await advance(tester, 100);
    expect(controller.isDatabaseReady(BusProvider.tpe), isTrue);
    expect(repository.downloads, [BusProvider.tpe]);
  });

  testWidgets('back returns to the stop before', (tester) async {
    await open(tester, reduceMotion: true);
    await tester.tap(button(l10n.onboardingStart));
    await tester.pumpAndSettle();
    expect(button(l10n.onboardingStart), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(button(l10n.onboardingStart), findsOneWidget);

    await tester.tap(button(l10n.onboardingStart));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(l10n.commonBack));
    await tester.pumpAndSettle();
    expect(button(l10n.onboardingStart), findsOneWidget);
  });
}
