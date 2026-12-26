import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:taiwanbus_flutter/app/bus_app.dart';
import 'package:taiwanbus_flutter/core/app_controller.dart';
import 'package:taiwanbus_flutter/core/app_route_observer.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/screens/bus_map_screen.dart';
import 'package:taiwanbus_flutter/screens/favorites_screen.dart';
import 'package:taiwanbus_flutter/screens/home_favorites_view.dart';
import 'package:taiwanbus_flutter/screens/home_screen.dart';
import 'package:taiwanbus_flutter/screens/main_transit_shell.dart';
import 'package:taiwanbus_flutter/screens/nearby_screen.dart';
import 'package:taiwanbus_flutter/screens/search_screen.dart';

import 'support/ad_test_controller.dart';
import 'support/fake_location.dart';
import 'support/memory_bus_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final originalLocation = GeolocatorPlatform.instance;
  const phone = Size(390, 844);
  const zh = Locale('zh', 'TW');
  final l10n = lookupAppLocalizations(zh);
  final notice = find.text(l10n.homeLayoutNoticeTitle);
  final favorites = find.byType(HomeFavoritesView);
  late MemoryBusRepository repository;

  setUp(() {
    repository = MemoryBusRepository()
      ..addRoute(1, '307', '撫遠街', '捷運西門站', sec: 130);
    GeolocatorPlatform.instance = FakeLocation(
      permission: LocationPermission.deniedForever,
    );
    // The settings an updated app actually receives, before the layout key
    // existed. Having favorites is not what identifies a returning user.
    SharedPreferences.setMockInitialValues({
      'app_settings': jsonEncode({
        'hasCompletedOnboarding': true,
        'enableSmartRecommendations': false,
        'showWeatherInAppBar': false,
        'desktopDiscordPresenceEnabled': false,
        'enableAds': false,
      }),
      'favorite_groups': jsonEncode({
        '通勤': [
          {
            'type': 'boarding',
            'provider': 'tpe',
            'routeKey': 1,
            'pathId': 0,
            'stopId': 1,
            'routeId': 'TPE1',
            'routeName': '307',
            'stopName': '捷運西門站',
          },
        ],
      }),
    });
  });
  tearDown(() => GeolocatorPlatform.instance = originalLocation);

  Future<AppController> load() async {
    final controller = await createAdTestController(repository: repository);
    addTearDown(controller.dispose);
    await controller.initializeForFirstFrame();
    return controller;
  }

  Future<void> showHome(
    WidgetTester tester,
    AppController controller, {
    Size size = phone,
    Locale locale = zh,
    bool covered = false,
  }) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = size;
    addTearDown(tester.view.reset);
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
    await tester.pumpWidget(
      AppControllerScope(
        controller: controller,
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          navigatorObservers: [appRouteObserver],
          initialRoute: covered ? '/other' : '/',
          routes: {'/other': (_) => const Scaffold(body: Text('Other'))},
          home: const MainTransitShell(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  test('only pre-existing installations have a pending choice', () {
    expect(AppSettings.defaults().homeLayout, HomeLayout.favorites);
    for (final json in [
      <String, dynamic>{},
      {'hasCompletedOnboarding': false},
      {'hasCompletedOnboarding': true, 'homeLayout': 'unknown'},
    ]) {
      expect(AppSettings.fromJson(json).homeLayout, HomeLayout.favorites);
    }
    for (final json in [
      {'hasCompletedOnboarding': true},
      {'hasCompletedOnboarding': false, 'repeatsOnboarding': true},
    ]) {
      final pending = AppSettings.fromJson(json);
      expect(pending.homeLayout, isNull);
      final changed = pending.copyWith(enableCompactMode: true);
      expect(AppSettings.fromJson(changed.toJson()).homeLayout, isNull);
    }
  });

  testWidgets('finishing setup on a new install never triggers the notice', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final controller = await load();
    await controller.updateDesktopDiscordPresenceEnabled(false);
    await controller.completeOnboarding();
    await controller.updateShowWeatherInAppBar(false);
    await showHome(tester, controller);
    expect(notice, findsNothing);
    expect(favorites, findsOneWidget);
    expect((await load()).settings.homeLayout, HomeLayout.favorites);
  });

  testWidgets('one tap restores the centered cards and stops live polling', (
    tester,
  ) async {
    final controller = await load();
    await showHome(tester, controller);
    expect(notice, findsOneWidget);
    expect(find.text(l10n.searchTitle), findsOneWidget);
    expect(find.text('2分'), findsOneWidget);
    expect(find.byType(Dialog), findsNothing);
    final requests = repository.liveRequests;
    await tester.tap(find.text(l10n.homeLayoutUseClassic));
    await tester.pumpAndSettle();
    expect(favorites, findsNothing);
    expect(notice, findsNothing);
    expect(find.byType(NavigationBar), findsOneWidget);
    final cards = [
      for (final title in ['搜尋路線', '我的最愛', '附近站牌', '全公車地圖'])
        tester.getRect(find.widgetWithText(Card, title)),
    ];
    for (var i = 1; i < cards.length; i++) {
      expect(cards[i].top - cards[i - 1].bottom, 8);
    }
    final view = find.byType(SingleChildScrollView);
    expect(
      (cards.first.top + cards.last.bottom) / 2,
      closeTo(tester.getCenter(view).dy, 0.01),
    );
    expect(find.text(l10n.homeSearchDescription), findsOneWidget);
    await tester.pump(const Duration(seconds: 30));
    expect(repository.liveRequests, requests);

    final restarted = await load();
    expect(restarted.settings.homeLayout, HomeLayout.classic);
    expect(restarted.settingsLastModifiedAt, isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await showHome(tester, restarted);
    expect(favorites, findsNothing);
    expect(find.text(l10n.homeFavoritesTitle), findsOneWidget);
    await restarted.updateEnableCompactMode(true);
    await tester.pumpAndSettle();
    expect(find.text(l10n.homeSearchDescription), findsNothing);
    expect(find.text(l10n.homeSearchTitle), findsOneWidget);
  });

  testWidgets('all four classic shortcuts still open their original pages', (
    tester,
  ) async {
    final controller = await load();
    await controller.updateHomeLayout(HomeLayout.classic);
    await showHome(tester, controller);
    expect(repository.liveRequests, 0);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    for (final (title, page) in [
      (l10n.homeSearchTitle, SearchScreen),
      (l10n.homeFavoritesTitle, FavoritesScreen),
      (l10n.homeNearbyTitle, NearbyScreen),
      (l10n.homeBusMapTitle, BusMapScreen),
    ]) {
      await tester.tap(find.text(title));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(page), findsOneWidget);
      navigator.pop();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('keep new, then switch both ways from Appearance', (
    tester,
  ) async {
    final controller = await load();
    await showHome(tester, controller);
    await tester.tap(find.text(l10n.homeLayoutKeepNew));
    await tester.pumpAndSettle();
    expect(notice, findsNothing);
    expect(favorites, findsOneWidget);
    expect((await load()).settings.homeLayout, HomeLayout.favorites);

    for (final classic in [true, false]) {
      await tester.tap(find.byTooltip(l10n.commonSettings));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.appearanceSectionTitle));
      await tester.pumpAndSettle();
      final tile = find.widgetWithText(SwitchListTile, l10n.classicHomeTitle);
      await tester.ensureVisible(tile);
      expect(tester.widget<SwitchListTile>(tile).value, !classic);
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(tile).value, classic);
      for (var i = 0; i < 2; i++) {
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(favorites, classic ? findsNothing : findsOneWidget);
      expect(notice, findsNothing);
      expect(
        (await controller.storage.loadSettings()).homeLayout,
        classic ? HomeLayout.classic : HomeLayout.favorites,
      );
    }
    expect(find.text('2分'), findsOneWidget);
    expect(controller.favoritesInGroup('通勤').single.stableKey, 'tpe:1:0:1');
  });

  testWidgets('a deep link does not use up the notice; ignoring it does', (
    tester,
  ) async {
    final controller = await load();
    await showHome(tester, controller, covered: true);
    expect(find.text('Other'), findsOneWidget);
    expect(controller.settings.homeLayout, isNull);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(notice, findsOneWidget);
    expect(controller.settings.homeLayout, HomeLayout.favorites);
    await tester.pumpWidget(const SizedBox.shrink());
    final restarted = await load();
    expect(restarted.settingsLastModifiedAt, isNull);
    await showHome(tester, restarted);
    expect(notice, findsNothing);
    expect(favorites, findsOneWidget);
  });

  testWidgets('the wide home neither changes nor consumes the notice', (
    tester,
  ) async {
    const wide = Size(1440, 960);
    final controller = await load();
    await showHome(tester, controller, size: wide);
    expect(find.text(l10n.homeOverviewTitle), findsOneWidget);
    expect(notice, findsNothing);
    expect(controller.settings.homeLayout, isNull);
    tester.view.physicalSize = phone;
    await tester.pumpAndSettle();
    expect(notice, findsOneWidget);
    await tester.tap(find.text(l10n.homeLayoutUseClassic));
    await tester.pumpAndSettle();
    tester.view.physicalSize = wide;
    await tester.pumpAndSettle();
    expect(find.text(l10n.homeOverviewTitle), findsOneWidget);
    expect(find.byType(NavigationRail), findsOneWidget);
  });

  testWidgets('both actions stay reachable on a small phone with large text', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.8;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    const en = Locale('en');
    final labels = lookupAppLocalizations(en);
    final controller = await load();
    await showHome(tester, controller, size: const Size(320, 568), locale: en);
    expect(find.text(labels.homeLayoutNoticeTitle), findsOneWidget);
    final classic = find.text(labels.homeLayoutUseClassic);
    for (final action in [find.text(labels.homeLayoutKeepNew), classic]) {
      await Scrollable.ensureVisible(tester.element(action), alignment: .5);
      await tester.pumpAndSettle();
      expect(action.hitTestable(), findsOneWidget);
    }
    await tester.tap(classic);
    await tester.pumpAndSettle();
    expect(find.text(labels.homeSearchTitle), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
