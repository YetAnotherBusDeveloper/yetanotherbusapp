import 'package:dynamic_color/test_utils.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:taiwanbus_flutter/app/bus_app.dart';
import 'package:taiwanbus_flutter/core/bus_repository.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/screens/onboarding_screen.dart';
import 'package:taiwanbus_flutter/screens/route_detail_screen.dart';
import 'package:taiwanbus_flutter/screens/search_screen.dart';
import 'package:taiwanbus_flutter/widgets/app_dropdown.dart';
import 'package:taiwanbus_flutter/widgets/route_name_badge.dart';
import 'package:taiwanbus_flutter/widgets/route_search_keypad.dart';

import 'support/ad_test_controller.dart';

class _NoLocation extends GeolocatorPlatform {
  int prompts = 0;
  @override
  Future<bool> isLocationServiceEnabled() async => true;
  @override
  Future<LocationPermission> checkPermission() async =>
      LocationPermission.denied;
  @override
  Future<LocationPermission> requestPermission() async {
    prompts++;
    return LocationPermission.denied;
  }
}

class _Routes extends BusRepository {
  _Routes() : super(client: MockClient((_) async => http.Response('[]', 200)));

  final route = RouteSummary.fromMap({
    'provider': 'txg',
    'route_key': 285,
    'route_id': 'TXG285',
    'route_name': '285',
  });

  @override
  Future<bool> databaseExists(BusProvider provider) async => false;

  @override
  Future<Map<BusProvider, int?>> checkForUpdates({
    Iterable<BusProvider>? providers,
  }) async => const {};

  @override
  Future<List<RouteSummary>> searchRoutesFromApi(
    String query, {
    required BusProvider provider,
    int limit = 80,
  }) async => provider == BusProvider.txg && query == '285' ? [route] : [];

  @override
  Future<RouteDetailData> getRouteTopology(
    int routeKey, {
    required BusProvider provider,
    String? routeIdHint,
    String? routeNameHint,
  }) async => RouteDetailData(
    route: route,
    paths: const [PathInfo(routeKey: 285, pathId: 0, name: 'Terminal')],
    stopsByPath: const {
      0: [
        StopInfo(
          routeKey: 285,
          pathId: 0,
          stopId: 1,
          stopName: 'Center',
          sequence: 1,
          lat: 24,
          lon: 121,
          sec: 240,
        ),
      ],
    },
    hasLiveData: true,
  );

  @override
  Future<RouteDetailData> enrichRouteWithFamily(
    RouteDetailData selected, {
    required BusProvider provider,
  }) async => selected;

  @override
  Future<RouteDetailData> getCompleteBusInfo(
    int routeKey, {
    required BusProvider provider,
    String? routeIdHint,
    String? routeNameHint,
  }) => getRouteTopology(routeKey, provider: provider);
}

void main() {
  for (final locale in const [Locale('zh', 'TW'), Locale('en')]) {
    for (final screen in const [
      (size: Size(320, 480), scale: 1.3, inset: false),
      (size: Size(320, 480), scale: 1.3, inset: true),
      (size: Size(320, 568), scale: 1.3, inset: true),
      (size: Size(390, 844), scale: 1.0, inset: true),
    ]) {
      testWidgets(
        'quick search → route → back in $locale at $screen',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = screen.size;
          if (screen.inset) {
            tester.view.padding = tester.view.viewPadding =
                const FakeViewPadding(top: 24, bottom: 20);
          }
          final previous = GeolocatorPlatform.instance;
          final location = _NoLocation();
          GeolocatorPlatform.instance = location;
          const home = MethodChannel(
            'tw.avianjay.taiwanbus.flutter/home_integration',
          );
          final messenger = tester.binding.defaultBinaryMessenger;
          messenger.setMockMethodCallHandler(home, (_) async => null);
          addTearDown(() {
            tester.view.reset();
            GeolocatorPlatform.instance = previous;
            messenger.setMockMethodCallHandler(home, null);
          });
          SharedPreferences.setMockInitialValues({});
          DynamicColorTestingUtils.setMockDynamicColors();
          final controller = await createAdTestController(
            repository: _Routes(),
          );
          addTearDown(controller.dispose);
          await controller.storage.saveSettings(
            AppSettings.defaults().copyWith(
              language: locale,
              interfaceScale: screen.scale,
              desktopDiscordPresenceEnabled: false,
              enableAds: false,
              hasSeenRouteBackgroundMonitorPrompt: true,
            ),
          );
          await controller.initializeForFirstFrame();
          await tester.pumpWidget(
            BusApp(controller: controller, analytics: controller.analytics),
          );
          await tester.pumpAndSettle();
          final l10n = AppLocalizations.of(
            tester.element(find.byType(OnboardingScreen)),
          );
          Future<void> tapVisible(Finder finder) async {
            await tester.ensureVisible(finder);
            await tester.pumpAndSettle();
            expect(finder.hitTestable(), findsOneWidget);
            await tester.tap(finder);
            await tester.pumpAndSettle();
          }

          await tapVisible(find.byType(AppDropdownFormField<BusProvider>));
          await tapVisible(find.text(BusProvider.txg.label).last);
          await tapVisible(find.text(l10n.onboardingQuickStart));
          expect(tester.takeException(), isNull);
          expect(find.byType(SearchScreen), findsOneWidget);
          expect(controller.settings.provider, BusProvider.txg);
          expect(location.prompts, 0);
          expect(find.byType(RouteSearchKeypad), findsOneWidget);

          Finder key(String name) => find.byKey(ValueKey(name));
          for (final label in [l10n.searchTitle, l10n.searchHint]) {
            expect(
              tester
                  .renderObject<RenderParagraph>(find.text(label))
                  .didExceedMaxLines,
              isFalse,
            );
          }
          final textKey = key('route-keypad-text');
          if (screen.size.width == 320) {
            // Use a real vertical swipe, not just programmatic ensureVisible.
            await tester.dragFrom(
              Offset(screen.size.width / 2, screen.size.height - 46),
              const Offset(0, -350),
            );
            await tester.pumpAndSettle();
          }
          expect(textKey.hitTestable(), findsOneWidget);
          await tester.tap(textKey);
          await tester.pumpAndSettle();
          final field = find.byType(TextField);
          expect(tester.widget<TextField>(field).readOnly, isFalse);
          tester.view.viewInsets = const FakeViewPadding(bottom: 200);
          await tester.enterText(field, '285');
          await tester.pump(const Duration(milliseconds: 500));
          await tester.pumpAndSettle();
          expect(find.byType(RouteNameBadge).hitTestable(), findsOneWidget);
          await tapVisible(key('clear-search-query'));
          await tapVisible(key('show-route-keypad'));
          tester.view.resetViewInsets();
          await tester.pumpAndSettle();
          expect(tester.widget<TextField>(field).readOnly, isTrue);
          for (final digit in ['2', '8', '5']) {
            final button = key('route-keypad-digit-$digit');
            await tester.ensureVisible(button);
            await tester.pump();
            expect(button.hitTestable(), findsOneWidget);
            await tester.tap(button);
            await tester.pump();
          }
          await tester.pump(const Duration(milliseconds: 500));
          await tester.pumpAndSettle();
          expect(tester.widget<TextField>(field).controller!.text, '285');
          final badge = find.byType(RouteNameBadge);
          expect(badge.hitTestable(), findsOneWidget);
          await tester.tap(badge);
          for (var i = 0; i < 8; i++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
          expect(find.byType(RouteDetailScreen), findsOneWidget);
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(badge.hitTestable(), findsOneWidget);
          await tapVisible(key('route-keypad-collapse'));
          expect(find.byType(RouteSearchKeypad), findsNothing);
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(find.byType(SearchScreen), findsNothing);
          expect(find.text(l10n.homeSearchTitle), findsWidgets);
          expect(location.prompts, 0);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        },
        variant: TargetPlatformVariant.only(TargetPlatform.android),
      );
    }
  }
}
