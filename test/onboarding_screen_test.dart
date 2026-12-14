import 'dart:async';

import 'package:dynamic_color/test_utils.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:taiwanbus_flutter/app/bus_app.dart';
import 'package:taiwanbus_flutter/core/app_controller.dart';
import 'package:taiwanbus_flutter/core/app_launch_service.dart';
import 'package:taiwanbus_flutter/core/app_routes.dart';
import 'package:taiwanbus_flutter/core/bus_repository.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/screens/nearby_screen.dart';
import 'package:taiwanbus_flutter/screens/onboarding_screen.dart';
import 'package:taiwanbus_flutter/screens/search_screen.dart';
import 'package:taiwanbus_flutter/widgets/app_dropdown.dart';

import 'support/ad_test_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final geolocator = GeolocatorPlatform.instance;
  late _Location location;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const homeChannel = MethodChannel(
    'tw.avianjay.taiwanbus.flutter/home_integration',
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    DynamicColorTestingUtils.setMockDynamicColors();
    messenger.setMockMethodCallHandler(homeChannel, (_) async => null);
    GeolocatorPlatform.instance = location = _Location();
  });

  tearDown(() {
    GeolocatorPlatform.instance = geolocator;
    messenger.setMockMethodCallHandler(homeChannel, null);
  });

  Future<AppController> openApp(
    WidgetTester tester, {
    AppSettings? settings,
  }) async {
    final controller = await createAdTestController(repository: _NoDatabase());
    addTearDown(controller.dispose);
    // Do not contact the desktop Discord client during a widget test.
    final existing = settings ?? await controller.storage.loadSettings();
    await controller.storage.saveSettings(
      existing.copyWith(desktopDiscordPresenceEnabled: false),
    );
    await controller.initializeForFirstFrame();
    await tester.pumpWidget(
      BusApp(controller: controller, analytics: controller.analytics),
    );
    await tester.pumpAndSettle();
    return controller;
  }

  AppLocalizations labels(WidgetTester tester) =>
      AppLocalizations.of(tester.element(find.byType(OnboardingScreen)));

  Future<void> chooseRegion(WidgetTester tester, BusProvider region) async {
    await tester.tap(find.byType(AppDropdownFormField<BusProvider>));
    await tester.pumpAndSettle();
    final item = find.text(region.label).last;
    await tester.ensureVisible(item);
    await tester.pumpAndSettle();
    await tester.tap(item);
    await tester.pumpAndSettle();
  }

  Future<void> tapWelcomeLocation(WidgetTester tester) async {
    final l10n = labels(tester);
    final locate = find.text(l10n.railUseCurrentLocation);
    expect(locate, findsOneWidget);
    await tester.ensureVisible(locate);
    await tester.pumpAndSettle();
    await tester.tap(locate);
    await tester.pumpAndSettle();
    expect(find.text(l10n.onboardingLocationTitle), findsOneWidget);
  }

  Future<void> acceptWelcomeLocation(WidgetTester tester) async {
    final confirm = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.text(labels(tester).railUseCurrentLocation),
    );
    await tester.tap(confirm);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'welcome location is optional and only stages a region until search',
    (tester) async {
      location.city = BusProvider.txg;
      location.grant = LocationPermission.whileInUse;
      final controller = await openApp(tester);
      final l10n = labels(tester);
      expect(location.requests, 0);
      expect(location.positions, 0);
      expect(find.byType(SearchScreen), findsNothing);
      await tapWelcomeLocation(tester);
      expect(location.requests, 0);
      expect(location.positions, 0);
      await acceptWelcomeLocation(tester);
      expect(location.requests, 1);
      expect(location.positions, 1);
      expect(find.text(BusProvider.txg.label), findsOneWidget);
      expect(
        find.text(l10n.onboardingNearestSuggestion(BusProvider.txg.label)),
        findsOneWidget,
      );
      expect(find.text(l10n.onboardingQuickStart), findsOneWidget);
      expect(find.byType(SearchScreen), findsNothing);
      expect(controller.needsOnboarding, isTrue);
      expect(controller.settings.provider, BusProvider.tpe);
      expect(
        (await controller.storage.loadSettings()).provider,
        BusProvider.tpe,
      );
      expect((controller.repository as _NoDatabase).updateChecks, 0);
      expect(controller.downloadedProviders, isEmpty);
      await tester.tap(find.text(l10n.onboardingQuickStart));
      await tester.pumpAndSettle();
      expect(find.byType(SearchScreen), findsOneWidget);
      expect(controller.searchProviders, [BusProvider.txg, BusProvider.inter]);
      expect(
        (await controller.storage.loadSettings()).provider,
        BusProvider.txg,
      );
      expect(location.requests, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets('welcome location does nothing when consent is canceled', (
    tester,
  ) async {
    await openApp(tester);
    final l10n = labels(tester);
    await tapWelcomeLocation(tester);
    expect(find.textContaining(l10n.busMapYourLocation), findsOneWidget);
    await tester.tap(find.text(l10n.commonCancel));
    await tester.pumpAndSettle();
    expect(location.serviceChecks, 0);
    expect(location.checks, 0);
    expect(location.requests, 0);
    expect(location.positions, 0);
    expect(find.text(l10n.onboardingQuickStart).hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final scenario in [
    'denied',
    'permanent',
    'disabled',
    'failed',
    'stale',
  ]) {
    testWidgets('welcome location: $scenario still permits manual search', (
      tester,
    ) async {
      location.city = BusProvider.txg;
      location.enabled = scenario != 'disabled';
      location.permission = switch (scenario) {
        'permanent' => LocationPermission.deniedForever,
        'failed' || 'stale' => LocationPermission.whileInUse,
        _ => LocationPermission.denied,
      };
      location.failFix = scenario == 'failed';
      location.cached = location.fix();
      if (scenario == 'stale') location.age = const Duration(hours: 1);
      final controller = await openApp(tester);
      final l10n = labels(tester);
      await tapWelcomeLocation(tester);
      await acceptWelcomeLocation(tester);
      expect(location.requests, scenario == 'denied' ? 1 : 0);
      expect(
        location.positions,
        ['failed', 'stale'].contains(scenario) ? 1 : 0,
      );
      expect(
        find.text(switch (scenario) {
          'permanent' || 'denied' => l10n.onboardingLocationPermissionDenied,
          'disabled' => l10n.onboardingLocationServiceDisabled,
          _ => l10n.onboardingLocationUnavailable,
        }),
        findsOneWidget,
      );
      expect(find.text(BusProvider.tpe.label), findsOneWidget);
      expect(controller.needsOnboarding, isTrue);
      await chooseRegion(tester, BusProvider.nwt);
      await tester.tap(find.text(l10n.onboardingQuickStart));
      await tester.pumpAndSettle();
      expect(controller.settings.provider, BusProvider.nwt);
      expect(find.byType(SearchScreen), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('welcome location: a late fix cannot undo a manual selection', (
    tester,
  ) async {
    location.city = BusProvider.txg;
    location.grant = LocationPermission.whileInUse;
    location.pending = Completer<Position>();
    final controller = await openApp(tester);
    final l10n = labels(tester);
    final locate = find.byKey(const ValueKey('welcome-location'));
    final center = tester.getCenter(locate);
    await tester.tapAt(center);
    await tester.tapAt(center);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await acceptWelcomeLocation(tester);
    expect(location.requests, 1);
    expect(location.positions, 1);
    await chooseRegion(tester, BusProvider.nwt);
    location.pending!.complete(location.fix());
    await tester.pumpAndSettle();
    expect(find.text(BusProvider.nwt.label), findsOneWidget);
    expect(
      find.text(l10n.onboardingNearestSuggestion(BusProvider.txg.label)),
      findsNothing,
    );
    expect(location.positions, 1);
    await tester.tap(find.text(l10n.onboardingQuickStart));
    await tester.pumpAndSettle();
    expect(controller.settings.provider, BusProvider.nwt);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'welcome location: quick search cancels a pending permission check',
    (tester) async {
      location.checking = Completer<LocationPermission>();
      final controller = await openApp(tester);
      final l10n = labels(tester);
      await tapWelcomeLocation(tester);
      await acceptWelcomeLocation(tester);
      expect(location.checks, 1);
      await tester.tap(find.text(l10n.onboardingQuickStart));
      await tester.pumpAndSettle();
      expect(find.byType(SearchScreen), findsOneWidget);
      location.checking!.complete(LocationPermission.denied);
      await tester.pumpAndSettle();
      expect(location.requests, 0);
      expect(location.positions, 0);
      expect(controller.settings.provider, BusProvider.tpe);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final legal in [false, true]) {
    testWidgets(
      'welcome location: leaving and returning ignores late GPS (legal: $legal)',
      (tester) async {
        location.city = BusProvider.txg;
        location.permission = LocationPermission.whileInUse;
        location.pending = Completer<Position>();
        final controller = await openApp(tester);
        final l10n = labels(tester);
        await tapWelcomeLocation(tester);
        await acceptWelcomeLocation(tester);
        expect(location.positions, 1);
        final open = find.text(
          legal ? l10n.privacyPolicy : l10n.onboardingStart,
        );
        await tester.ensureVisible(open);
        await tester.pumpAndSettle();
        await tester.tap(open);
        await tester.pumpAndSettle();
        if (legal) {
          await tester.pageBack();
        } else {
          await tester.tap(find.text(l10n.commonBack));
        }
        await tester.pumpAndSettle();
        location.pending!.complete(location.fix());
        await tester.pumpAndSettle();
        expect(find.text(BusProvider.tpe.label), findsOneWidget);
        expect(find.text(l10n.railUseCurrentLocation), findsOneWidget);
        expect(controller.needsOnboarding, isTrue);
        expect(controller.settings.provider, BusProvider.tpe);
        expect(find.byType(SearchScreen), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  for (final allow in [true, false]) {
    testWidgets(
      'welcome location and setup share one OS prompt (allow: $allow)',
      (tester) async {
        location.city = BusProvider.txg;
        if (allow) location.grant = LocationPermission.whileInUse;
        final controller = await openApp(tester);
        final l10n = labels(tester);
        await tapWelcomeLocation(tester);
        await acceptWelcomeLocation(tester);
        await tester.tap(find.text(l10n.onboardingStart));
        await tester.pumpAndSettle();
        await tester.tap(find.text(l10n.onboardingAllowContinue));
        await tester.pumpAndSettle();
        expect(location.requests, 1);
        if (!allow) {
          expect(location.positions, 0);
          expect(
            find.text(l10n.onboardingLocationPermissionDenied),
            findsOneWidget,
          );
          await tester.tap(find.text(l10n.onboardingChooseManually));
          await tester.pumpAndSettle();
        }
        expect(find.text(l10n.onboardingDownloadTitle), findsOneWidget);
        expect(
          controller.settings.provider,
          allow ? BusProvider.txg : BusProvider.tpe,
        );
        expect(controller.downloadedProviders, isEmpty);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'welcome location replay preserves multiple regions and can be overridden',
    (tester) async {
      location.city = BusProvider.txg;
      location.permission = LocationPermission.whileInUse;
      final controller = await openApp(
        tester,
        settings: AppSettings.defaults().copyWith(
          provider: BusProvider.nwt,
          selectedProviders: const [BusProvider.nwt, BusProvider.tao],
          alwaysShowSeconds: true,
        ),
      );
      final l10n = labels(tester);
      await tapWelcomeLocation(tester);
      await acceptWelcomeLocation(tester);
      expect(find.text(BusProvider.txg.label), findsOneWidget);
      expect(controller.settings.provider, BusProvider.nwt);
      await chooseRegion(tester, BusProvider.cha);
      expect(
        find.text(l10n.onboardingNearestSuggestion(BusProvider.txg.label)),
        findsNothing,
      );
      await tester.tap(find.text(l10n.onboardingQuickStart));
      await tester.pumpAndSettle();
      final saved = await controller.storage.loadSettings();
      expect(saved.provider, BusProvider.cha);
      expect(
        saved.selectedProviders,
        containsAll([BusProvider.nwt, BusProvider.tao, BusProvider.cha]),
      );
      expect(saved.selectedProviders, isNot(contains(BusProvider.txg)));
      expect(saved.alwaysShowSeconds, isTrue);
      expect(location.requests, 0);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final locale in [const Locale('zh', 'TW'), const Locale('en')]) {
    testWidgets(
      'welcome location and actions stay reachable at 320 with large text ($locale)',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 568);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        location.city = BusProvider.txg;
        location.permission = LocationPermission.whileInUse;
        await openApp(
          tester,
          settings: AppSettings.defaults().copyWith(
            language: locale,
            interfaceScale: 1.3,
          ),
        );
        final l10n = labels(tester);
        await tapWelcomeLocation(tester);
        await acceptWelcomeLocation(tester);
        expect(find.text(BusProvider.txg.label), findsOneWidget);
        for (final action in [
          l10n.termsOfService,
          l10n.privacyPolicy,
          l10n.onboardingStart,
          l10n.onboardingQuickStart,
        ]) {
          final target = find.text(action);
          await tester.ensureVisible(target);
          await tester.pumpAndSettle();
          expect(target.hitTestable(), findsOneWidget);
        }
        expect(
          tester.takeException(),
          isNull,
          reason: 'before leaving welcome',
        );
        await tester.tap(find.text(l10n.onboardingQuickStart));
        await tester.pumpAndSettle();
        expect(find.byType(SearchScreen), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  }

  testWidgets('one tap opens search, back goes home and relaunch skips setup', (
    tester,
  ) async {
    final controller = await openApp(tester);
    final l10n = labels(tester);
    expect(find.text(BusProvider.tpe.label).hitTestable(), findsOneWidget);
    expect(find.text(l10n.termsOfService).hitTestable(), findsOneWidget);
    expect(find.text(l10n.privacyPolicy).hitTestable(), findsOneWidget);
    expect(find.byType(FilterChip), findsNothing);
    await tester.tap(find.text(l10n.onboardingQuickStart));
    await tester.pumpAndSettle();
    expect(find.byType(SearchScreen), findsOneWidget);
    expect(location.requests, 0);
    expect(controller.downloadedProviders, isEmpty);
    expect((controller.repository as _NoDatabase).updateChecks, 0);
    expect(
      (await controller.storage.loadSettings()).hasCompletedOnboarding,
      isTrue,
    );
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(OnboardingScreen), findsNothing);
    expect(find.text(l10n.homeSearchTitle), findsWidgets);
    expect((controller.repository as _NoDatabase).updateChecks, 1);
    await tester.pumpWidget(const SizedBox.shrink());
    final returning = await openApp(tester);
    expect(returning.needsOnboarding, isFalse);
    expect(find.byType(OnboardingScreen), findsNothing);
    expect(find.byType(SearchScreen), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'choosing a city replaces the initial default before route search',
    (tester) async {
      final controller = await openApp(tester);
      final l10n = labels(tester);
      await chooseRegion(tester, BusProvider.txg);
      await tester.tap(find.text(l10n.onboardingQuickStart));
      await tester.pumpAndSettle();
      expect(find.byType(SearchScreen), findsOneWidget);
      expect(controller.searchProviders, [BusProvider.txg, BusProvider.inter]);
      expect(
        (await controller.storage.loadSettings()).provider,
        BusProvider.txg,
      );
      expect(location.requests, 0);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final scenario in [
    (TargetPlatform.windows, LocationPermission.denied, true, 'location'),
    (TargetPlatform.windows, LocationPermission.deniedForever, true, 'app'),
    (TargetPlatform.windows, LocationPermission.denied, false, 'location'),
    (TargetPlatform.android, LocationPermission.denied, true, 'app'),
    (TargetPlatform.iOS, LocationPermission.denied, true, 'app'),
  ]) {
    final (platform, permission, enabled, expectedSettings) = scenario;
    testWidgets(
      'Nearby opens OS settings after quick search: $platform $permission enabled=$enabled',
      (tester) async {
        location.enabled = enabled;
        location.permission = permission;
        const passive = MethodChannel(
          'tw.avianjay.taiwanbus.flutter/passive_location',
        );
        messenger.setMockMethodCallHandler(passive, (_) async => false);
        addTearDown(() => messenger.setMockMethodCallHandler(passive, null));
        final desktop = platform == TargetPlatform.windows;
        tester.view.physicalSize = desktop
            ? const Size(1400, 900)
            : const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await openApp(tester);
        final l10n = labels(tester);
        await chooseRegion(tester, BusProvider.txg);
        await tester.tap(find.text(l10n.onboardingQuickStart));
        await tester.pumpAndSettle();
        expect(find.byType(SearchScreen), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(location.requests, 0);
        expect(location.positions, 0);
        await tester.tap(find.text(l10n.homeNearbyTitle).hitTestable().first);
        await tester.pumpAndSettle();
        expect(find.byType(NearbyScreen), findsOneWidget);
        final asks = enabled && permission == LocationPermission.denied;
        expect(location.requests, asks ? 1 : 0);
        expect(location.settingsOpened, isEmpty);
        expect(find.text(l10n.commonRetry), findsOneWidget);
        final button = find.descendant(
          of: find.byType(NearbyScreen),
          matching: find.byType(OutlinedButton),
        );
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(location.settingsOpened, [expectedSettings]);
        expect(
          find.text(
            expectedSettings == 'location'
                ? l10n.nearbyLocationSettings
                : l10n.nearbyPermissionSettings,
          ),
          findsOneWidget,
        );
        await tester.tap(find.text(l10n.commonRetry));
        await tester.pumpAndSettle();
        expect(location.requests, asks ? 2 : 0);
        expect(location.settingsOpened, [expectedSettings]);
        expect(location.positions, 0);
        await tester.pumpWidget(const SizedBox.shrink());
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }

  testWidgets('replaying setup preserves saved regions and other preferences', (
    tester,
  ) async {
    final controller = await openApp(
      tester,
      settings: AppSettings.defaults().copyWith(
        provider: BusProvider.nwt,
        selectedProviders: const [BusProvider.nwt, BusProvider.tao],
        alwaysShowSeconds: true,
        themeMode: ThemeMode.dark,
      ),
    );
    final l10n = labels(tester);
    await chooseRegion(tester, BusProvider.txg);
    await tester.tap(find.text(l10n.onboardingQuickStart));
    await tester.pumpAndSettle();
    final saved = await controller.storage.loadSettings();
    expect(saved.provider, BusProvider.txg);
    expect(
      saved.selectedProviders,
      containsAll([BusProvider.nwt, BusProvider.tao, BusProvider.txg]),
    );
    expect(saved.themeMode, ThemeMode.dark);
    expect(saved.alwaysShowSeconds, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('optional location never replaces a manual city', (tester) async {
    location.permission = LocationPermission.whileInUse;
    final controller = await openApp(tester);
    final l10n = labels(tester);
    await chooseRegion(tester, BusProvider.txg);
    await tester.tap(find.text(l10n.onboardingStart));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.onboardingAllowContinue));
    await tester.pumpAndSettle();
    expect(find.text(l10n.onboardingDownloadTitle), findsOneWidget);
    expect(controller.settings.provider, BusProvider.txg);
    expect(controller.selectedProviders, [BusProvider.txg]);
    expect(location.positions, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final disabled in [false, true]) {
    testWidgets(
      'optional location can be skipped if unavailable (service disabled: $disabled)',
      (tester) async {
        location.enabled = !disabled;
        final controller = await openApp(tester);
        final l10n = labels(tester);
        await tester.tap(find.text(l10n.onboardingStart));
        await tester.pumpAndSettle();
        expect(location.requests, 0);
        await tester.tap(find.text(l10n.onboardingAllowContinue));
        await tester.pumpAndSettle();
        expect(location.requests, disabled ? 0 : 1);
        expect(
          find.text(
            disabled
                ? l10n.onboardingLocationServiceDisabled
                : l10n.onboardingLocationPermissionDenied,
          ),
          findsOneWidget,
        );
        await tester.tap(find.text(l10n.onboardingChooseManually));
        await tester.pumpAndSettle();
        await tester.tap(find.text(l10n.commonLater));
        await tester.pumpAndSettle();
        expect(controller.needsOnboarding, isFalse);
        expect(controller.downloadedProviders, isEmpty);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('a pending deep link wins over the quick search shortcut', (
    tester,
  ) async {
    const channel = MethodChannel('tw.avianjay.taiwanbus.flutter/app_launch');
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'takeInitialLaunchAction'
          ? <String, Object>{
              'target': 'internal_location',
              'location': AppRoutes.privacyPolicy,
            }
          : null,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await AppLaunchService.instance.initialize();
    location.permission = LocationPermission.whileInUse;
    location.city = BusProvider.txg;
    final controller = await openApp(tester);
    final l10n = labels(tester);
    await tapWelcomeLocation(tester);
    await acceptWelcomeLocation(tester);
    expect(controller.needsOnboarding, isTrue);
    expect(find.text(BusProvider.txg.label), findsOneWidget);
    await tester.tap(find.text(l10n.onboardingQuickStart));
    await tester.pumpAndSettle();
    expect(find.byType(SearchScreen, skipOffstage: false), findsNothing);
    expect(find.text(l10n.privacyPolicy), findsWidgets);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final screen in const [
    (size: Size(568, 320), language: Locale('en'), scale: 1.0, suggest: false),
    (
      size: Size(844, 340),
      language: Locale('zh', 'TW'),
      scale: 1.3,
      suggest: false,
    ),
    (size: Size(320, 460), language: Locale('en'), scale: 1.3, suggest: false),
    (size: Size(320, 640), language: Locale('en'), scale: 1.3, suggest: true),
  ]) {
    testWidgets('region controls stay reachable at $screen', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = screen.size;
      addTearDown(() {
        tester.view.resetDevicePixelRatio();
        tester.view.resetPhysicalSize();
      });
      if (screen.suggest) location.permission = LocationPermission.whileInUse;
      final controller = await openApp(
        tester,
        settings: AppSettings.defaults().copyWith(
          language: screen.language,
          interfaceScale: screen.scale,
        ),
      );
      final l10n = labels(tester);
      Future<void> tapVisible(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        expect(target.hitTestable(), findsOneWidget);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tapVisible(find.text(l10n.onboardingStart));
      await tapVisible(
        find.text(
          screen.suggest
              ? l10n.onboardingAllowContinue
              : l10n.onboardingChooseManually,
        ),
      );
      await tapVisible(find.widgetWithText(FilterChip, BusProvider.nwt.label));
      expect(controller.selectedProviders, contains(BusProvider.nwt));
      await tapVisible(find.text(l10n.commonLater));
      expect(controller.needsOnboarding, isFalse);
      expect(location.requests, 0);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final locale in const [Locale('zh', 'TW'), Locale('en')]) {
    for (final configuration in const [
      (size: Size(320, 568), scale: 1.0),
      (size: Size(320, 568), scale: 1.3),
      (size: Size(390, 844), scale: 1.3),
    ]) {
      testWidgets(
        'only regions scroll and database actions stay visible in $locale at $configuration',
        (tester) async {
          final controller = await createAdTestController();
          addTearDown(controller.dispose);
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = configuration.size;
          tester.view.padding = FakeViewPadding(top: 24, bottom: 34);
          addTearDown(() {
            tester.view.resetDevicePixelRatio();
            tester.view.resetPhysicalSize();
            tester.view.resetPadding();
          });

          await tester.pumpWidget(
            MaterialApp(
              locale: locale,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(configuration.scale)),
                child: child!,
              ),
              home: AppControllerScope(
                controller: controller,
                child: OnboardingScreen(
                  onQuickStart: controller.completeOnboarding,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final l10n = AppLocalizations.of(
            tester.element(find.byType(OnboardingScreen)),
          );
          expect(
            find.text(l10n.onboardingQuickStart).hitTestable(),
            findsOneWidget,
          );
          expect(find.text(l10n.databaseDefaultRegionLabel), findsOneWidget);
          expect(find.byType(Card), findsNothing);
          await tester.ensureVisible(find.text(l10n.onboardingStart));
          await tester.tap(find.text(l10n.onboardingStart));
          await tester.pumpAndSettle();
          await tester.ensureVisible(find.text(l10n.onboardingChooseManually));
          await tester.tap(find.text(l10n.onboardingChooseManually));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          final download = find.widgetWithText(
            FilledButton,
            l10n.commonDownload,
          );
          final back = find.widgetWithText(OutlinedButton, l10n.commonBack);
          final later = find.widgetWithText(FilledButton, l10n.commonLater);
          final title = find.text(l10n.onboardingDownloadTitle);
          final regions = find.ancestor(
            of: find.byType(FilterChip).first,
            matching: find.byType(SingleChildScrollView),
          );
          expect(regions, findsOneWidget);
          final positions = {
            for (final finder in [download, back, later, title])
              finder: tester.getRect(finder),
          };
          for (final action in [download, back, later]) {
            expect(action.hitTestable(), findsOneWidget);
            expect(
              tester.getRect(action).bottom,
              lessThanOrEqualTo(configuration.size.height - 34),
            );
            expect(
              find.ancestor(
                of: action,
                matching: find.byType(SingleChildScrollView),
              ),
              findsNothing,
            );
          }

          expect(tester.getSize(regions).height, greaterThanOrEqualTo(64));
          await tester.scrollUntilVisible(
            find.text(downloadableBusProviders().last.label),
            200,
            scrollable: find.descendant(
              of: regions,
              matching: find.byType(Scrollable),
            ),
          );
          await tester.pumpAndSettle();
          expect(
            find.text(downloadableBusProviders().last.label).hitTestable(),
            findsOneWidget,
          );
          for (final entry in positions.entries) {
            expect(tester.getRect(entry.key), entry.value);
          }
          expect(tester.takeException(), isNull);

          await tester.tap(later);
          await tester.pumpAndSettle();
          expect(controller.settings.hasCompletedOnboarding, isTrue);
          await tester.pumpWidget(const SizedBox.shrink());
        },
      );
    }
  }
}

class _NoDatabase extends BusRepository {
  int updateChecks = 0;
  @override
  Future<Map<BusProvider, int?>> checkForUpdates({
    Iterable<BusProvider>? providers,
  }) async {
    updateChecks++;
    return const {};
  }

  @override
  Future<bool> databaseExists(BusProvider provider) async => false;

  @override
  Future<void> downloadDatabase(BusProvider provider) async =>
      fail('unexpected download');
}

class _Location extends GeolocatorPlatform {
  bool enabled = true;
  LocationPermission permission = LocationPermission.denied;
  int requests = 0;
  int positions = 0;
  int serviceChecks = 0;
  int checks = 0;
  LocationPermission? grant;
  Completer<Position>? pending;
  Completer<LocationPermission>? checking;
  bool failFix = false;
  Position? cached;
  Duration age = Duration.zero;
  BusProvider city = BusProvider.tpe;
  final settingsOpened = <String>[];

  @override
  Future<bool> openLocationSettings() async {
    settingsOpened.add('location');
    return true;
  }

  @override
  Future<bool> openAppSettings() async {
    settingsOpened.add('app');
    return true;
  }

  @override
  Future<bool> isLocationServiceEnabled() async {
    serviceChecks++;
    return enabled;
  }

  @override
  Future<LocationPermission> checkPermission() async {
    checks++;
    return await checking?.future ?? permission;
  }

  @override
  Future<LocationPermission> requestPermission() async {
    requests++;
    return permission = grant ?? permission;
  }

  @override
  Future<Position?> getLastKnownPosition({
    bool forceLocationManager = false,
  }) async => cached;

  @override
  Future<Position> getCurrentPosition({
    LocationSettings? locationSettings,
  }) async {
    positions++;
    if (failFix) throw StateError('No position');
    return await pending?.future ?? fix();
  }

  Position fix() {
    return Position(
      latitude: city.centerLatitude,
      longitude: city.centerLongitude,
      timestamp: DateTime.now().subtract(age),
      accuracy: 1,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
    );
  }
}
