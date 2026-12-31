import 'dart:convert';
import 'dart:io';

import 'package:dynamic_color/test_utils.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:taiwanbus_flutter/app/bus_app.dart';
import 'package:taiwanbus_flutter/core/app_controller.dart';
import 'package:taiwanbus_flutter/core/app_route_observer.dart';
import 'package:taiwanbus_flutter/core/app_routes.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/screens/home_favorites_view.dart';
import 'package:taiwanbus_flutter/screens/main_transit_shell.dart';
import 'package:taiwanbus_flutter/screens/metro_dashboard_screen.dart';
import 'package:taiwanbus_flutter/screens/route_detail_screen.dart';
import 'package:taiwanbus_flutter/screens/search_screen.dart';
import 'package:taiwanbus_flutter/ui_packs/pack.dart';
import 'package:taiwanbus_flutter/ui_packs/pack_editor.dart';
import 'package:taiwanbus_flutter/ui_packs/pack_home.dart';
import 'package:taiwanbus_flutter/ui_packs/pack_library.dart';
import 'package:taiwanbus_flutter/ui_packs/pack_sample.dart';
import 'package:taiwanbus_flutter/ui_packs/pack_search.dart';
import 'package:taiwanbus_flutter/ui_packs/pack_station.dart';
import 'package:taiwanbus_flutter/ui_packs/pack_studio.dart';
import 'package:taiwanbus_flutter/ui_packs/pack_view.dart';
import 'package:taiwanbus_flutter/ui_packs/route_sample.dart';
import 'package:taiwanbus_flutter/ui_packs/transit_editor.dart';
import 'package:taiwanbus_flutter/ui_packs/transit_view.dart';
import 'package:taiwanbus_flutter/widgets/eta_badge.dart';
import 'package:taiwanbus_flutter/widgets/transit_drawer.dart';
import 'package:taiwanbus_flutter/widgets/transit_navigation.dart';

import '../support/ad_test_controller.dart';
import '../support/fake_location.dart';
import '../support/memory_bus_repository.dart';
import 'fixtures.dart';

class _NoLocation extends FakeLocation {
  int checks = 0;

  @override
  Future<bool> isLocationServiceEnabled() async {
    checks++;
    return false;
  }
}

class _Pushes extends NavigatorObserver {
  Route<dynamic>? last;
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    last = route;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final originalPlatform = GeolocatorPlatform.instance;
  const zh = Locale('zh', 'TW');
  final l10n = lookupAppLocalizations(zh);
  late _NoLocation location;
  late MemoryBusRepository repository;
  late AppController controller;
  late _Pushes pushes;
  const native = MethodChannel(
    'tw.avianjay.taiwanbus.flutter/home_integration',
  );
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final prefs = {
    'app_settings': jsonEncode({
      'hasCompletedOnboarding': true,
      'homeLayout': 'classic',
      'enableSmartRecommendations': false,
      'showWeatherInAppBar': false,
      'desktopDiscordPresenceEnabled': false,
      'enableAds': false,
    }),
    'favorite_groups': jsonEncode({
      '通勤': [
        for (final (key, name) in [(1, '204'), (2, '678')])
          {
            'type': 'boarding',
            'provider': 'tpe',
            'routeKey': key,
            'pathId': 0,
            'stopId': 1,
            'routeId': 'TPE$key',
            'routeName': name,
            'stopName': '測試上車站',
            'destinationPathId': 0,
            'destinationStopId': 15,
          },
      ],
    }),
  };

  setUp(() {
    // Cached string futures belong to the previous FakeAsync test zone.
    rootBundle.clear();
    pushes = _Pushes();
    SharedPreferences.setMockInitialValues(prefs);
    GeolocatorPlatform.instance = location = _NoLocation();
    messenger.setMockMethodCallHandler(native, (_) async => null);
    repository = MemoryBusRepository()
      ..addRoute(1, '204', '西站', '測試上車站', sec: 185)
      ..addRoute(2, '678', '東站', '測試上車站', sec: 375);
  });

  tearDown(() {
    GeolocatorPlatform.instance = originalPlatform;
    messenger.setMockMethodCallHandler(native, null);
  });

  Finder key(String value) => find.byKey(ValueKey(value));
  Future<void> tap(WidgetTester tester, Finder target) async {
    if (target.evaluate().isEmpty) {
      // Lazy lists do not build what a rider has yet to scroll to.
      await tester.scrollUntilVisible(
        target,
        200,
        scrollable: find
            .byWidgetPredicate(
              (widget) =>
                  widget is Scrollable &&
                  widget.axisDirection == AxisDirection.down,
            )
            .first,
      );
    }
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<void> pump(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    Locale locale = zh,
    bool studio = false,
    String? release,
    bool includeLocal = false,
    String? selected,
    double scale = 1,
  }) async {
    // Keep the controller and its serialized futures in the widget test zone.
    controller = await createAdTestController(repository: repository);
    addTearDown(controller.dispose);
    await controller.initializeForFirstFrame();
    if (includeLocal) {
      await controller.uiPacks.install(fixture(), PackOrigin.local);
    }
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
    if (selected != null) {
      final library = controller.uiPacks;
      final entry = await library.install(
        example(selected),
        PackOrigin.catalog,
      );
      await library.activate(entry);
    }
    await tester.pumpWidget(
      AppControllerScope(
        controller: controller,
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          navigatorObservers: [appRouteObserver, pushes],
          routes: {AppRoutes.search: (_) => const SearchScreen()},
          home: studio
              ? PackStudioScreen(release: release)
              : const MainTransitShell(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openStudio(WidgetTester tester) async {
    await tap(tester, find.byTooltip(l10n.commonSettings));
    await tap(tester, find.text(l10n.appearanceSectionTitle));
    await tap(tester, key('open-pack-studio'));
    expect(find.byType(PackStudioScreen), findsOneWidget);
  }

  testWidgets(
    'a cold start opens the exact bundled preview, not a live screen',
    (tester) async {
      final release = example('night-lines').digest;
      tester.platformDispatcher.defaultRouteNameTestValue = AppRoutes.packPath(
        release,
      );
      addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
      DynamicColorTestingUtils.setMockDynamicColors();
      controller = await createAdTestController(repository: repository);
      addTearDown(controller.dispose);
      await controller.initializeForFirstFrame();
      await tester.pumpWidget(
        BusApp(controller: controller, analytics: controller.analytics),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<PackSample>(find.byType(PackSample)).pack.digest,
        release,
      );
      expect(controller.uiPacks.installed, isEmpty);
      expect(controller.uiPacks.active, isNull);
      expect(repository.liveRequests, 0);
      expect(location.requests + location.checks, 0);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(PackStudioScreen), findsNothing);
      expect(find.byType(MainTransitShell), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('missing and local releases cannot impersonate the catalog', (
    tester,
  ) async {
    await pump(
      tester,
      studio: true,
      includeLocal: true,
      release: fixture().digest,
    );
    expect(find.text(l10n.packReleaseMissing), findsOneWidget);
    expect(key('pack-primary'), findsNothing);
    expect(controller.uiPacks.active, isNull);
    await tap(tester, key('pack-card-local-community.rider'));
    await tap(tester, key('pack-tools'));
    expect(find.text(l10n.packCopyLink), findsNothing);
    expect(find.text(l10n.packCopy), findsOneWidget);
    expect(controller.uiPacks.installed, hasLength(1));
  });

  testWidgets(
    'sharing a catalog reference does not include a document or state',
    (tester) async {
      await pump(tester, studio: true);
      final contents = <String>[];
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          contents.add((call.arguments as Map)['text'] as String);
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await tap(tester, key('pack-card-catalog-yabus.paper'));
      final preview = pushes.last!.settings.name;
      await tap(tester, key('pack-tools'));
      await tap(tester, find.text(l10n.packCopyLink));
      final link = Uri.parse(contents.single);
      expect(link.scheme, 'https');
      expect(link.host, AppRoutes.webHost);
      expect(link.queryParameters, {'release': example('paper').digest});
      expect(parseAppRoute(contents.single).location, preview);
      expect(controller.uiPacks.installed, isEmpty);
      expect(repository.liveRequests, 0);
    },
  );

  testWidgets('the creator guide copies only the public, valid example', (
    tester,
  ) async {
    await pump(tester, studio: true, includeLocal: true);
    final contents = <String>[];
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        contents.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tap(tester, find.byTooltip(l10n.packGuide));
    expect(contents, isEmpty);
    await tap(tester, find.text(l10n.packCopyBrief));
    final copied = contents.single;
    expect(
      copied,
      await rootBundle.loadString('docs/ui-packs/author-brief.md'),
    );
    expect(copied, isNot(contains('測試上車站')));
    expect(copied, isNot(contains('community.rider')));
    final sample = RegExp(r'```json\s*([\s\S]+?)```').firstMatch(copied);
    expect(UiPack.decode(sample!.group(1)!).id, 'rider.quick');
    expect(controller.favoritesReady, isFalse);
    expect(location.requests + location.checks, 0);
    expect(repository.liveRequests, 0);
  });

  testWidgets('filter by data use, then preview on a narrow large-text phone', (
    tester,
  ) async {
    const locale = Locale('en');
    final en = lookupAppLocalizations(locale);
    await pump(
      tester,
      studio: true,
      size: const Size(320, 568),
      locale: locale,
      scale: 1.8,
    );
    await tap(tester, find.byTooltip(en.packFilter));
    await tap(tester, find.text(en.packIndependent));
    final ramble = key('pack-card-catalog-yabus.ramble');
    await tester.scrollUntilVisible(
      ramble,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(key('pack-card-catalog-yabus.platform'), findsNothing);
    await tap(tester, ramble);
    expect(find.byType(PackSample), findsOneWidget);
    await tap(tester, key('pack-primary'));
    expect(find.text(en.packReview), findsOneWidget);
    await tap(tester, find.text(en.commonCancel));
    expect(controller.uiPacks.installed, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a small editor keeps validation and input above the keyboard', (
    tester,
  ) async {
    await pump(
      tester,
      studio: true,
      size: const Size(320, 568),
      locale: const Locale('en'),
      scale: 1.8,
    );
    await tap(tester, key('pack-import'));
    final json = key('pack-json');
    await tester.showKeyboard(json);
    tester.view.viewInsets = const FakeViewPadding(bottom: 290);
    await tester.enterText(json, '{"schema":');
    await tester.pump(const Duration(milliseconds: 280));
    await tester.pumpAndSettle();
    expect(tester.getSize(json).height, greaterThan(40));
    expect(tester.getBottomLeft(json).dy, lessThanOrEqualTo(568 - 290));
    await tap(tester, key('pack-editor-preview'));
    expect(find.byType(PackEditorScreen), findsOneWidget);
    expect(controller.uiPacks.installed, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'landscape preview keeps controls and sample usable with large text',
    (tester) async {
      await pump(
        tester,
        studio: true,
        release: example('shifts').digest,
        size: const Size(640, 320),
        locale: const Locale('en'),
        scale: 2,
      );
      expect(
        tester.getSize(find.byType(PackSample)).height,
        greaterThanOrEqualTo(84),
      );
      expect(key('pack-primary').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a retired catalog version stays removable but has no preview link',
    (tester) async {
      await pump(tester, studio: true);
      final retired = await controller.uiPacks.install(
        fixture(),
        PackOrigin.catalog,
      );
      await tester.pumpAndSettle();
      expect(find.textContaining(l10n.packPreviouslyBundled), findsOneWidget);
      await tap(tester, key('pack-card-catalog-community.rider'));
      await tap(tester, key('pack-tools'));
      expect(find.text(l10n.packCopyLink), findsNothing);
      await tap(tester, find.text(l10n.packRemove));
      await tap(tester, find.widgetWithText(FilledButton, l10n.packRemove));
      expect(controller.uiPacks.installed, isNot(contains(retired)));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Appearance → offline preview → opt in → live groups → restart → original',
    (tester) async {
      await pump(tester);
      expect(find.text(l10n.homeFavoritesTitle), findsOneWidget);
      await openStudio(tester);
      await tap(tester, key('pack-card-catalog-yabus.platform'));
      expect(find.text(l10n.packSample), findsWidgets);
      expect(find.textContaining('測試上車站', findRichText: true), findsNothing);
      expect(find.byType(HomeFavoritesView), findsNothing);
      expect(controller.favoritesReady, isFalse);
      expect(repository.liveRequests, 0);
      expect(location.requests + location.checks, 0);
      await tap(tester, find.byTooltip(l10n.packPreviewSearch));
      expect(find.byType(PackSearchTile), findsNWidgets(2));
      expect(find.byType(TextField), findsNothing);
      expect(controller.routeHistoryReady, isFalse);
      expect(controller.favoritesReady, isFalse);
      expect(repository.liveRequests, 0);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tap(tester, find.byTooltip(l10n.packPreviewStation));
      expect(find.byType(PackStationBody), findsOneWidget);
      expect(find.byType(RefreshIndicator), findsNothing);
      expect(find.byType(PackStationTile), findsWidgets);
      await tap(tester, find.byType(PackStationTile).first);
      expect(find.byType(PackStationPreview), findsOneWidget);
      expect(location.requests + location.checks, 0);
      expect(repository.liveRequests, 0);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tap(tester, find.text(l10n.homeNearbyTitle));
      expect(location.requests + location.checks, 0);
      expect(controller.uiPacks.active, isNull);
      await tap(tester, key('pack-primary'));
      expect(find.text(l10n.packAccessLive), findsOneWidget);
      expect(controller.uiPacks.installed, isEmpty);
      await tap(tester, key('pack-confirm'));
      expect(find.byType(PackStudioScreen), findsNothing);
      expect(find.byType(PackHome), findsOneWidget);
      expect(find.text('3分'), findsOneWidget);
      expect(find.text('6分'), findsOneWidget);
      expect(repository.liveRouteIds, [
        ['TPE1', 'TPE2'],
      ]);
      expect(location.requests + location.checks, 0);
      expect(controller.uiPacks.active!.pack.id, 'yabus.platform');
      final preferences = await SharedPreferences.getInstance();
      expect(preferences.getString('app_settings'), prefs['app_settings']);
      expect(
        preferences.getString('favorite_groups'),
        prefs['favorite_groups'],
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await pump(tester);
      expect(find.byType(PackHome), findsOneWidget);
      await tap(tester, key('pack-restore'));
      expect(find.byType(PackHome), findsNothing);
      expect(find.text(l10n.homeFavoritesTitle), findsOneWidget);
      expect(controller.settings.homeLayout, HomeLayout.classic);
      expect(controller.uiPacks.installed, hasLength(1));
      final before = repository.liveRequests;
      await tester.pump(const Duration(seconds: 30));
      expect(repository.liveRequests, before);
    },
  );

  testWidgets(
    'unrelated mode pages survive fades, pack updates and restoration',
    (tester) async {
      await pump(tester, selected: 'ramble');
      final navigation = find.byType(NavigationBar);
      Future<void> select(String label) async {
        await tester.tap(
          find.descendant(of: navigation, matching: find.text(label)),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
      }

      MetroScreen metro() => tester.widget<MetroScreen>(
        find.byType(MetroScreen, skipOffstage: false),
      );
      await select(l10n.transitMetro);
      await select(l10n.transitThsr);
      final hidden = metro();
      expect(hidden.isActive, isFalse);
      await select(l10n.transitBus);
      expect(metro(), same(hidden));
      final version = controller.uiPacks.active!.pack.version + 1;
      await controller.uiPacks.install(
        example('ramble', version: version),
        PackOrigin.catalog,
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<PackHome>(find.byType(PackHome)).entry.pack.version,
        version,
      );
      expect(metro(), same(hidden));
      await tap(tester, key('pack-restore'));
      expect(metro(), same(hidden));
      await select(l10n.transitMetro);
      expect(metro().isActive, isTrue);
    },
  );

  testWidgets(
    'visible rows are limited without a second live service; saved destination survives',
    (tester) async {
      await pump(tester, selected: 'focus');
      expect(repository.liveRouteIds, [
        ['TPE1', 'TPE2'],
      ]);
      expect(find.text('3分'), findsOneWidget);
      expect(find.text('6分'), findsNothing);
      await tester.tap(find.text('3分'));
      // Inspect the real route without starting the platform trip monitor.
      final detail =
          (pushes.last! as MaterialPageRoute<void>).builder(
                tester.element(find.byType(HomeFavoritesView)),
              )
              as RouteDetailScreen;
      expect(detail.routeKey, 1);
      expect(detail.initialPathId, 0);
      expect(detail.initialStopId, 1);
      expect(detail.initialDestinationStopId, 15);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final name in ['radar', 'ticket']) {
    testWidgets(
      '$name rearranges the same two live arrivals and keeps the saved trip',
      (tester) async {
        await pump(tester, selected: name, size: const Size(420, 950));
        expect(repository.liveRouteIds, [
          ['TPE1', 'TPE2'],
        ]);
        expect(location.checks + location.requests, 0);
        expect(find.byType(TransitTile), findsNWidgets(2));
        final first = find.byType(TransitTile).first;
        final badge = find.descendant(
          of: first,
          matching: find.byType(EtaBadge),
        );
        final title = find.descendant(of: first, matching: find.text('204'));
        final etaX = tester.getCenter(badge).dx;
        final nameX = tester.getCenter(title).dx;
        expect(etaX, name == 'radar' ? greaterThan(nameX) : lessThan(nameX));
        expect(find.text('3分'), findsOneWidget);
        expect(find.text('6分'), findsOneWidget);
        await tester.ensureVisible(first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('3分'));
        final screen =
            (pushes.last! as MaterialPageRoute<void>).builder(
                  tester.element(find.byType(HomeFavoritesView)),
                )
                as RouteDetailScreen;
        expect(screen.routeKey, 1);
        expect(screen.initialPathId, 0);
        expect(screen.initialStopId, 1);
        expect(screen.initialDestinationStopId, 15);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'a route review can play journeys, change direction and inspect actions offline',
    (tester) async {
      final radar = example('radar');
      await pump(
        tester,
        studio: true,
        release: radar.digest,
        size: const Size(390, 844),
      );
      await tap(tester, key('pack-preview-route'));
      expect(find.byType(PackRoutePreview), findsOneWidget);
      expect(find.byType(RouteDetailScreen), findsNothing);
      expect(key('route-pack-fleet'), findsOneWidget);
      await tap(tester, key('route-sample-status'));
      await tap(tester, key('route-sample-quiet'));
      expect(find.text(l10n.packNoVehicles), findsOneWidget);
      await tap(tester, key('route-pack-picker'));
      await tap(tester, key('route-pack-path-1'));
      expect(key('route-sample-stop-1-0'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tap(tester, find.byTooltip(l10n.packDetails));
      expect(find.text(l10n.packRouteHint), findsOneWidget);
      expect(find.text(l10n.packArrivalHint), findsOneWidget);
      expect(find.text(l10n.packRouteChanges), findsOneWidget);
      expect(repository.liveRequests, 0);
      expect(location.checks + location.requests, 0);
      expect(controller.uiPacks.active, isNull);
      expect(controller.uiPacks.installed, isEmpty);
    },
  );

  testWidgets(
    'ticket rehearses setting, jumping to and clearing a sample stop with no real effects',
    (tester) async {
      final ticket = example('ticket');
      await pump(tester, studio: true, release: ticket.digest);
      await tap(tester, key('pack-preview-route'));
      final row = key('route-sample-stop-0-1');
      Finder inside(Finder target) =>
          find.descendant(of: row, matching: target);
      Finder time() => inside(find.byType(EtaBadge));
      await tap(tester, time());
      expect(tester.widget<EtaBadge>(time()).size, 60);
      await tap(tester, inside(find.text(l10n.stopActionSetDestination)));
      expect(tester.widget<EtaBadge>(time()).size, 66);
      expect(inside(find.text(l10n.packExitHere)), findsOneWidget);
      expect(find.textContaining(l10n.packSampleRiding), findsOneWidget);
      await tap(tester, find.text(l10n.packJumpDestination));
      expect(time().hitTestable(), findsOneWidget);
      await tap(
        tester,
        inside(find.text(l10n.routeDetailClearDestinationAlert)),
      );
      expect(tester.widget<EtaBadge>(time()).size, 60);
      expect(inside(find.text(l10n.packExitHere)), findsNothing);
      expect(find.textContaining(l10n.packSampleWaiting), findsOneWidget);
      await tap(tester, key('route-sample-status'));
      await tap(tester, key('route-sample-disabled'));
      expect(inside(find.text(l10n.stopActionSetDestination)), findsNothing);
      await tap(tester, inside(find.text(l10n.routeDetailFavoriteStop)));
      expect(find.byType(RouteDetailScreen), findsNothing);
      expect(repository.liveRequests, 0);
      expect(location.checks + location.requests, 0);
      expect(controller.uiPacks.active, isNull);
      expect(controller.uiPacks.installed, isEmpty);
    },
  );

  testWidgets(
    'create, compose, undo in the parent, inspect JSON, preview and install the exact layout',
    (tester) async {
      await pump(tester, studio: true, size: const Size(420, 900));
      await tap(tester, key('pack-create'));
      await tap(tester, key('pack-components'));
      expect(find.byType(TransitEditor), findsOneWidget);
      await tap(tester, key('tree-start'));
      await tap(tester, key('tree-layout'));
      await tap(tester, key('piece-directions-bottom'));
      await tap(tester, key('piece-apply'));
      await tap(tester, key('tree-done'));
      await tester.drag(find.byType(ListView).first, const Offset(0, 3000));
      await tester.pumpAndSettle();
      await tap(tester, key('pack-undo'));
      await tap(tester, key('pack-editor-preview'));
      expect(key('pack-preview-route'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tap(tester, key('pack-redo'));
      await tap(tester, key('pack-editor-switch'));
      final text = tester
          .widget<TextField>(find.byType(TextField).last)
          .controller!
          .text;
      final pack = UiPack.decode(text);
      expect(pack.route!.directions, DirectionStrip.bottom);
      await tap(tester, key('pack-editor-preview'));
      await tap(tester, key('pack-preview-route'));
      expect(find.byType(PackRoutePreview), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tap(tester, key('pack-primary'));
      await tap(tester, key('pack-install-only'));
      expect(controller.uiPacks.active, isNull);
      expect(controller.uiPacks.installed.single.pack.digest, pack.digest);
      expect(repository.liveRequests, 0);
    },
  );

  testWidgets('express pins two modes and keeps every other mode reachable', (
    tester,
  ) async {
    await pump(tester, selected: 'focus');
    expect(find.byType(NavigationBar), findsNothing);
    expect(key('express-bus'), findsOneWidget);
    expect(key('express-metro'), findsOneWidget);
    expect(find.text(l10n.packMoreModes), findsOneWidget);
    await tap(tester, key('express-menu'));
    expect(find.byType(PopupMenuItem<TransitMode>), findsNWidgets(5));
    await tester.tap(find.text(l10n.transitThsr));
    await tester.pumpAndSettle();
    TransitMode mode() => tester
        .widget<TransitNavigation>(find.byType(TransitNavigation))
        .selected;
    expect(mode(), TransitMode.thsr);
    expect(
      find.descendant(
        of: key('express-menu'),
        matching: find.text(l10n.transitThsr),
      ),
      findsOneWidget,
    );
    expect(find.byType(PackHome), findsNothing);
    await tap(tester, key('express-metro'));
    expect(mode(), TransitMode.metro);
    await tap(tester, key('express-bus'));
    expect(mode(), TransitMode.bus);
    await tap(tester, key('pack-restore'));
    expect(key('express-menu'), findsNothing);
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(mode(), TransitMode.bus);
  });

  testWidgets('the desktop rail moves sides without moving the selected mode', (
    tester,
  ) async {
    await pump(tester, size: const Size(1410, 800), selected: 'focus');
    final rail = find.byType(NavigationRail);
    expect(tester.getCenter(rail).dx, greaterThan(705));
    await tap(
      tester,
      find.descendant(of: rail, matching: find.text(l10n.transitMetro)),
    );
    final metro = tester.state(find.byType(MetroScreen));
    await controller.uiPacks.useOriginal();
    await tester.pumpAndSettle();
    expect(tester.getCenter(rail).dx, lessThan(705));
    expect(tester.state(find.byType(MetroScreen)), same(metro));
    expect(tester.widget<NavigationRail>(rail).selectedIndex, 1);
  });

  testWidgets(
    'hide the whole home toolbar without restarting live arrivals or losing the chosen page',
    (tester) async {
      await pump(tester, selected: 'platform');
      final home = find.byType(PackView);
      final state = tester.state(home);
      final arrivals = tester.state(find.byType(HomeFavoritesView));
      final activation = controller.uiPacks.activation!;
      final before = tester.getTopLeft(home).dy;
      final height = tester.getSize(key('pack-home-toolbar')).height;
      expect(height, greaterThan(0));
      expect(key('pack-toolbar-show'), findsNothing);
      expect(find.byTooltip(l10n.packHideToolbar), findsOneWidget);
      await tap(tester, key('pack-toolbar-hide'));
      expect(key('pack-home-toolbar'), findsNothing);
      expect(key('pack-restore'), findsNothing);
      expect(find.byTooltip(l10n.packShortcuts), findsNothing);
      expect(find.byTooltip(l10n.packShowToolbar), findsOneWidget);
      expect(tester.getTopLeft(home).dy, closeTo(before - height, .5));
      expect(
        tester.getSize(key('pack-toolbar-show')).width,
        greaterThanOrEqualTo(48),
      );
      await tap(tester, key('pack-toolbar-show'));
      expect(tester.getTopLeft(home).dy, closeTo(before, .5));
      expect(tester.state(home), same(state));
      expect(tester.state(find.byType(HomeFavoritesView)), same(arrivals));
      expect(controller.uiPacks.activation, same(activation));
      expect(repository.liveRequests, 1);
      await tap(tester, find.text('轉乘'));
      await tap(tester, key('pack-toolbar-hide'));
      expect(find.text('下一段搭什麼？'), findsOneWidget);
      await tap(tester, key('pack-toolbar-show'));
      expect(find.text('下一段搭什麼？'), findsOneWidget);
      expect(repository.liveRequests, 1);
      await tap(tester, key('pack-restore'));
      expect(key('pack-toolbar-show'), findsNothing);
      expect(key('pack-toolbar-hide'), findsNothing);
      expect(find.text(l10n.homeFavoritesTitle), findsOneWidget);
    },
  );

  testWidgets(
    'hidden toolbar survives restart, Studio can reveal it without changing the pack or preferences',
    (tester) async {
      await pump(tester, selected: 'layers');
      await tap(tester, key('pack-toolbar-hide'));
      final digest = controller.uiPacks.active!.pack.digest;
      await tester.pumpWidget(const SizedBox.shrink());
      await pump(tester);
      expect(key('pack-home-toolbar'), findsNothing);
      expect(key('pack-toolbar-show').hitTestable(), findsOneWidget);
      await openStudio(tester);
      final toggle = key('pack-toolbar-setting');
      expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
      await tap(tester, toggle);
      expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
      expect(controller.uiPacks.active!.pack.digest, digest);
      for (var i = 0; i < 4 && !tester.any(find.byType(PackHome)); i++) {
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }
      expect(key('pack-restore').hitTestable(), findsOneWidget);
      final preferences = await SharedPreferences.getInstance();
      expect(preferences.getString('app_settings'), prefs['app_settings']);
      expect(
        preferences.getString('favorite_groups'),
        prefs['favorite_groups'],
      );
      expect(repository.liveRequests, 0);
    },
  );

  testWidgets(
    'reloading a direct Studio link after hiding the toolbar does not lose the active pack',
    (tester) async {
      await pump(tester, selected: 'layers');
      final preferences = await SharedPreferences.getInstance();
      const selection = 'ui_packs.v1.active';
      final confirmed = preferences.getString(selection)!;
      expect(confirmed, isNot(startsWith('!')));
      DynamicColorTestingUtils.setMockDynamicColors();
      addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);

      Future<void> launch(String route) async {
        await tester.pumpWidget(const SizedBox.shrink());
        tester.platformDispatcher.defaultRouteNameTestValue = route;
        controller = await createAdTestController(repository: repository);
        addTearDown(controller.dispose);
        await controller.initializeForFirstFrame(initialRoute: route);
        await tester.pumpWidget(
          BusApp(controller: controller, analytics: controller.analytics),
        );
        await tester.pumpAndSettle();
        expect(controller.uiPacks.selection?.pack.id, 'yabus.layers');
        expect(controller.uiPacks.activation, isNull);
        expect(controller.uiPacks.recovered, isFalse);
      }

      await launch(AppRoutes.uiPacks);
      await tap(tester, key('pack-toolbar-setting'));
      expect(controller.uiPacks.homeToolbarHidden, isTrue);
      expect(preferences.getString(selection), confirmed);

      // The rider refreshes a bookmark or closes the tab without ever
      // visiting the home screen. A preview is not proof of a home frame.
      await launch(AppRoutes.packPath(example('ticket').digest));
      expect(find.byType(PackSample), findsOneWidget);
      expect(preferences.getString(selection), confirmed);
      await launch(AppRoutes.uiPacks);
      expect(
        tester.widget<SwitchListTile>(key('pack-toolbar-setting')).value,
        isFalse,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(key('pack-toolbar-show').hitTestable(), findsOneWidget);
      expect(controller.uiPacks.active?.pack.id, 'yabus.layers');
      expect(preferences.getString(selection), confirmed);
      await tap(tester, key('pack-toolbar-show'));
      expect(key('pack-restore').hitTestable(), findsOneWidget);
      expect(repository.liveRequests, 0);
    },
  );

  testWidgets(
    'the native reveal button survives narrow, large text, and desktop layouts',
    (tester) async {
      await pump(
        tester,
        selected: 'layers',
        size: const Size(320, 610),
        scale: 2,
        locale: const Locale('en'),
      );
      await tap(tester, key('pack-toolbar-hide'));
      for (final size in const [
        Size(320, 610),
        Size(1350, 830),
        Size(390, 780),
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(
          find.byTooltip('Show home pack toolbar').hitTestable(),
          findsOneWidget,
        );
        expect(key('pack-home-toolbar'), findsNothing);
        expect(tester.takeException(), isNull);
      }
      await tap(tester, key('pack-toolbar-show'));
      expect(key('pack-restore').hitTestable(), findsOneWidget);
    },
  );

  testWidgets(
    'resize across both breakpoints without restarting the ETA island',
    (tester) async {
      await pump(tester, selected: 'platform', size: const Size(600, 850));
      expect(repository.liveRequests, 1);
      final home = tester.state(find.byType(PackView));
      final arrivals = tester.state(find.byType(HomeFavoritesView));
      for (final width in [980.0, 1440.0, 880.0, 390.0, 1300.0]) {
        tester.view.physicalSize = Size(width, 850);
        await tester.pumpAndSettle();
        expect(tester.state(find.byType(PackView)), same(home));
        expect(tester.state(find.byType(HomeFavoritesView)), same(arrivals));
        expect(repository.liveRequests, 1);
        final time = tester.getTopLeft(find.text('3分'));
        final title = tester.getTopLeft(find.text(l10n.homeFavoritesTitle));
        if (width >= 840) {
          expect(time.dx, greaterThan(width * .55));
          expect(find.byType(SliverCrossAxisGroup), findsOneWidget);
        } else {
          expect(time.dy, greaterThan(title.dy));
          expect(find.byType(SliverCrossAxisGroup), findsNothing);
        }
        expect(tester.takeException(), isNull);
      }
      await tap(tester, find.text('轉乘'));
      tester.view.physicalSize = const Size(390, 850);
      await tester.pumpAndSettle();
      expect(find.text('下一段搭什麼？'), findsOneWidget);
      expect(find.byType(HomeFavoritesView), findsNothing);
    },
  );

  testWidgets(
    'express preview never mounts another mode or asks for location',
    (tester) async {
      await pump(
        tester,
        studio: true,
        release: example('focus').digest,
        size: const Size(320, 568),
        scale: 1.8,
      );
      expect(key('express-menu'), findsOneWidget);
      await tap(tester, key('express-menu'));
      await tap(tester, find.text(l10n.transitYouBike));
      expect(
        tester
            .widget<TransitNavigation>(find.byType(TransitNavigation))
            .selected,
        TransitMode.bus,
      );
      expect(controller.uiPacks.installed, isEmpty);
      expect(location.requests + location.checks, 0);
      expect(repository.liveRequests, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'visibility and tab changes stop polling; native search remains native',
    (tester) async {
      await pump(tester, selected: 'platform');
      expect(repository.liveRequests, 1);
      await tap(tester, find.text('轉乘'));
      expect(find.byType(HomeFavoritesView), findsNothing);
      await tester.pump(const Duration(seconds: 70));
      expect(repository.liveRequests, 1);
      await tap(tester, find.text('到站看板'));
      expect(repository.liveRequests, 2);
      await tap(tester, find.text(l10n.homeSearchTitle));
      expect(find.byType(SearchScreen), findsOneWidget);
      await tester.pump(const Duration(seconds: 70));
      expect(repository.liveRequests, 2);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(repository.liveRequests, 3);
    },
  );

  for (final size in const [Size(390, 844), Size(1420, 900)]) {
    testWidgets(
      'pack navigation reorders modes without removing them at $size',
      (tester) async {
        await pump(tester, size: size, selected: 'ramble');
        final mobile = size.width < 1100;
        final bar = find.byType(mobile ? NavigationBar : NavigationRail);
        Finder mode(String name) =>
            find.descendant(of: bar, matching: find.text(name));
        final bike = tester.getCenter(mode(l10n.transitYouBike).first);
        final metro = tester.getCenter(mode(l10n.transitMetro).first);
        expect(mobile ? bike.dx < metro.dx : bike.dy < metro.dy, isTrue);
        await tap(tester, find.text('搭火車或捷運'));
        await tap(
          tester,
          find.descendant(
            of: find.byType(PackView),
            matching: find.text(l10n.transitMetro),
          ),
        );
        expect(find.byType(PackView), findsNothing);
        expect(
          mobile
              ? tester.widget<NavigationBar>(bar).selectedIndex
              : tester.widget<NavigationRail>(bar).selectedIndex,
          2,
        );
        await tap(tester, mode(l10n.transitBus).first);
        expect(find.text('沿著軌道走'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('今天想去哪？'), findsOneWidget);
        await tap(tester, key('pack-restore'));
        expect(find.byType(PackView), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'recover a #178 draft explicitly, preview both modes, and preserve the archive',
    (tester) async {
      const previous = r'''{
        "name":"夜車",
        "vars":{"accent":"#654"},
        "colors":{"primary":"$accent"},
        "home":{"layout":"list","times":"ring"}
      }''';
      SharedPreferences.setMockInitialValues({
        ...prefs,
        'app_settings': jsonEncode({
          ...jsonDecode(prefs['app_settings']!) as Map,
          'themeSource': previous,
          'ownThemes': [previous],
        }),
      });
      await pump(tester, studio: true);
      expect(controller.uiPacks.installed, isEmpty);
      expect(controller.uiPacks.active, isNull);
      await tap(tester, key('pack-prior-themes'));
      await tap(tester, find.text('1 · 夜車'));
      expect(find.text(l10n.packConverted), findsOneWidget);
      expect(key('pack-editor-live'), findsOneWidget);
      expect(controller.favoritesReady, isFalse);
      await tap(tester, key('pack-editor-preview'));
      await tap(tester, key('pack-preview-brightness'));
      expect(
        Theme.of(
          tester.element(find.byType(HomeDepartureRow).first),
        ).brightness,
        Brightness.dark,
      );
      await tap(tester, key('pack-primary'));
      expect(find.text(l10n.packConversionNote), findsOneWidget);
      await tap(tester, key('pack-install-only'));
      final pack = controller.uiPacks.installed.single.pack;
      expect(pack.name.zh, '夜車');
      expect(
        pack.pages.single.blocks.whereType<PackDepartures>().single.times,
        DepartureTimeStyle.ring,
      );
      expect(await controller.storage.loadPriorThemeSources(), [previous]);
      expect(controller.settings.homeLayout, HomeLayout.classic);
      expect(controller.uiPacks.active, isNull);
      expect(repository.liveRequests, 0);
      expect(location.requests + location.checks, 0);
    },
  );

  testWidgets(
    'a broken first paste cannot overwrite the last valid preview or saved install',
    (tester) async {
      await pump(
        tester,
        studio: true,
        includeLocal: true,
        size: const Size(1280, 850),
      );
      final original = controller.uiPacks.installed.single;
      await tap(tester, key('pack-card-local-community.rider'));
      await tap(tester, key('pack-tools'));
      await tap(tester, find.text(l10n.packEdit));
      await tap(tester, key('pack-editor-switch'));
      final live = key('pack-editor-live');
      final before = tester.widget<PackSample>(live).pack;
      await tester.enterText(key('pack-json'), '{\n"name":\n}');
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.textContaining(l10n.packErrorLine(3)), findsOneWidget);
      expect(tester.widget<PackSample>(live).pack, same(before));
      await tap(tester, key('pack-editor-preview'));
      expect(key('pack-primary'), findsNothing);
      expect(controller.uiPacks.installed.single, same(original));
      await tester.enterText(key('pack-json'), '{"colors":{"primry":"#123"}}');
      await tester.pump(const Duration(milliseconds: 250));
      expect(
        find.textContaining(l10n.packSuggestion('primary')),
        findsOneWidget,
      );
      await tester.enterText(
        key('pack-json'),
        '```json\n${fixture(version: 2).source}\n```',
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(tester.widget<PackSample>(live).pack.version, 2);
      expect(find.text(l10n.packCleaned), findsOneWidget);
      await tester.enterText(key('pack-json'), 'x' * (UiPack.maxBytes + 1));
      await tester.pump();
      expect(
        tester.widget<IconButton>(key('pack-editor-preview')).onPressed,
        isNull,
      );
      expect(controller.uiPacks.installed.single, same(original));
    },
  );

  testWidgets(
    'invalid import stays in editor; a valid local copy can be installed without activation and uninstalled',
    (tester) async {
      await pump(tester, studio: true);
      await tap(tester, key('pack-import'));
      await tester.enterText(key('pack-json'), '{"schema":1,"onLoad":"no"}');
      await tap(tester, key('pack-editor-preview'));
      expect(find.textContaining(l10n.packUnknownField), findsOneWidget);
      expect(controller.uiPacks.installed, isEmpty);
      await tester.enterText(key('pack-json'), example('focus').source);
      await tap(tester, key('pack-editor-preview'));
      await tap(tester, key('pack-primary'));
      expect(find.text(l10n.packUnverified), findsOneWidget);
      await tap(tester, key('pack-install-only'));
      expect(controller.uiPacks.active, isNull);
      expect(controller.uiPacks.installed.single.origin, PackOrigin.local);
      expect(find.byType(PackEditorScreen), findsNothing);
      await tap(tester, key('pack-card-local-yabus.focus'));
      await tap(tester, key('pack-tools'));
      await tap(tester, find.text(l10n.packRemove));
      await tap(tester, find.widgetWithText(FilledButton, l10n.packRemove));
      expect(controller.uiPacks.installed, isEmpty);
      expect(key('pack-card-catalog-yabus.focus'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'compose a second page, transit order and conditional shortcut without writing code',
    (tester) async {
      await pump(tester, studio: true, size: const Size(430, 940));
      await tap(tester, key('pack-create'));
      await tap(tester, key('pack-flow'));
      await tap(tester, key('pack-flow-stack'));
      await tap(tester, key('pack-add-page'));
      await tester.enterText(key('pack-page-name'), '轉乘小站');
      await tap(tester, key('pack-save-page'));
      await tap(tester, key('move-up-mode-metro'));
      await tap(tester, key('pack-express'));
      await tap(tester, key('pack-end-rail'));
      await tap(tester, key('pack-save-flow'));
      expect(find.text('轉乘小站'), findsOneWidget);
      await tap(tester, key('pack-editor-add'));
      await tap(tester, find.text(l10n.packSwitch));
      await tester.enterText(key('pack-block-label'), '顯示工具');
      await tap(tester, key('pack-block-save'));
      await tap(tester, key('pack-block-0'));
      await tap(tester, find.text(l10n.packVisibility));
      await tap(tester, find.text('顯示工具 · 開'));
      await tap(tester, key('pack-block-save'));
      await tap(tester, key('pack-editor-preview'));
      final pack = tester.widget<PackView>(find.byType(PackView)).pack;
      expect(pack.modes.first, 'metro');
      expect(pack.transit?.mobile, PackMobileNavigation.express);
      expect(pack.transit?.rail, PackRailSide.end);
      expect(pack.navigation, PackNavigation.stack);
      expect(pack.pages.last.blocks.first.when!.flag, 'switch-1');
      await tap(tester, find.text('轉乘小站'));
      expect(find.text(l10n.homeSearchTitle), findsNothing);
      await tap(tester, find.text('顯示工具'));
      expect(find.text(l10n.homeSearchTitle), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('顯示工具'), findsNothing);
      expect(controller.uiPacks.installed, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('visual surface switches preserve independent templates', (
    tester,
  ) async {
    await pump(tester, studio: true);
    await tap(tester, key('pack-create'));
    await tester.scrollUntilVisible(
      key('pack-split'),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tap(tester, key('pack-split'));
    await tap(tester, key('pack-split-up'));
    Future<void> change(String surface) async {
      final target = key('pack-editor-$surface');
      await tester.scrollUntilVisible(
        target,
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tap(tester, target);
    }

    await change('search');
    await change('station');
    await tap(tester, find.text(l10n.packPlain));
    await tap(tester, key('pack-editor-search'));
    await tap(tester, key('pack-editor-switch'));
    final source = tester.widget<TextField>(key('pack-json')).controller!.text;
    final pack = UiPack.decode(source);
    expect(pack.pages.first.splitAfter, 1);
    expect(pack.search, isNull);
    expect(pack.station!.sides, PackStationSides.overview);
    expect(pack.station!.times, DepartureTimeStyle.plain);
    await tap(tester, key('pack-editor-switch'));
    await change('search');
    await tap(tester, key('pack-editor-preview'));
    final preview = tester.widget<PackSample>(find.byType(PackSample));
    expect(preview.pack.station, pack.station);
    expect(preview.pack.search!.input, PackInputPosition.bottom);
  });

  testWidgets(
    'jump between shifts in preview without changing data or user choices',
    (tester) async {
      final pack = example('shifts');
      await pump(tester, studio: true, release: pack.digest);
      await tap(tester, key('pack-time-330'));
      expect(find.textContaining('早安'), findsOneWidget);
      await tap(tester, find.text('其他工具'));
      final view = tester.state(find.byType(PackView));
      await tap(tester, key('pack-time-600'));
      await tester.drag(find.byType(PackView), const Offset(0, 600));
      await tester.pumpAndSettle();
      expect(find.textContaining('出去走走'), findsOneWidget);
      expect(find.textContaining('下班回家'), findsNothing);
      expect(
        tester.getCenter(find.text(l10n.homeNearbyTitle)).dy,
        lessThan(tester.getCenter(find.byType(HomeDepartureRow).first).dy),
      );
      await tap(tester, key('pack-time-1020'));
      expect(find.textContaining('下班回家'), findsOneWidget);
      expect(tester.state(find.byType(PackView)), same(view));
      await tester.scrollUntilVisible(
        find.text('其他工具'),
        200,
        scrollable: find
            .descendant(
              of: find.byType(PackView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isTrue,
      );
      await tap(tester, key('pack-primary'));
      expect(find.text(l10n.packTimedHint), findsOneWidget);
      await tap(tester, key('pack-install-only'));
      expect(controller.uiPacks.installed.single.pack.source, pack.source);
      expect(controller.uiPacks.active, isNull);
      expect(repository.liveRequests, 0);
      expect(location.requests + location.checks, 0);
      expect(controller.favoritesReady, isFalse);
    },
  );

  testWidgets('the visual time picker writes a negatable typed condition', (
    tester,
  ) async {
    await pump(tester, studio: true);
    await tap(tester, key('pack-create'));
    await tap(tester, key('pack-block-0'));
    await tap(tester, key('pack-visibility'));
    await tap(tester, key('pack-pick-window'));
    final ok = MaterialLocalizations.of(
      tester.element(find.byType(TimePickerDialog)),
    ).okButtonLabel;
    expect(find.text(l10n.packTimeStart), findsOneWidget);
    await tap(tester, find.text(ok));
    expect(find.text(l10n.packTimeEnd), findsOneWidget);
    await tap(tester, find.text(ok));
    await tap(tester, key('pack-invert-window'));
    await tap(tester, key('pack-block-save'));
    await tap(tester, key('pack-editor-preview'));
    final pack = tester.widget<PackSample>(find.byType(PackSample)).pack;
    final condition = pack.pages.single.blocks.first.when!;
    expect(condition.window!.wireName, 'time:07:00-10:00');
    expect(condition.inverted, isTrue);
    expect(pack.timeChanges, [420, 600]);
  });

  testWidgets(
    'edit a panel, reorder its children, undo and redo without JSON',
    (tester) async {
      await pump(tester, studio: true, size: const Size(960, 1050));
      await tap(tester, key('pack-create'));
      await tester.enterText(key('pack-editor-name'), '視覺版面');
      await tap(tester, key('pack-undo'));
      expect(find.text(l10n.packNewName), findsOneWidget);
      await tap(tester, key('pack-redo'));
      expect(find.text('視覺版面'), findsOneWidget);
      await tap(tester, key('pack-editor-add'));
      await tap(tester, find.text(l10n.packPanel));
      await tester.enterText(key('pack-block-label'), '車站大廳');
      await tap(tester, key('pack-block-save'));
      await tap(tester, key('pack-panel-3'));
      await tap(tester, key('pack-panel-add-3'));
      expect(find.byType(SimpleDialog), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(SimpleDialog),
          matching: find.text(l10n.packPanel),
        ),
        findsNothing,
      );
      await tap(tester, find.text(l10n.packRegions));
      await tap(tester, key('pack-up-3-2'));
      await tap(tester, key('pack-editor-preview'));
      final pack = tester.widget<PackSample>(find.byType(PackSample)).pack;
      final panel = pack.pages.first.blocks.last as PackPanel;
      expect((panel.blocks[0] as PackLabel).text!.zh, '車站大廳');
      expect((panel.blocks[1] as PackLabel).binding, PackBinding.regions);
      expect((panel.blocks[2] as PackLabel).binding, PackBinding.clock);
      expect(controller.uiPacks.installed, isEmpty);
    },
  );

  testWidgets(
    'visual reorder and actions round trip to JSON, preview and install',
    (tester) async {
      await pump(tester, studio: true);
      await tap(tester, key('pack-create'));
      await tester.enterText(key('pack-editor-name'), '新介面');
      await tap(tester, find.byTooltip('#A93F20'));
      await tap(tester, find.byTooltip(l10n.packDown).first);
      await tap(tester, key('pack-block-0'));
      await tap(tester, find.text(l10n.packRows));
      await tap(tester, find.text(l10n.transitThsr));
      await tap(tester, find.text(l10n.packActionOrder));
      await tap(tester, key('pack-order-up-thsr'));
      await tap(tester, find.text(l10n.commonDone));
      await tap(tester, key('pack-editor-add'));
      await tap(tester, find.text(l10n.packCount));
      await tester.scrollUntilVisible(
        key('pack-editor-search'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tap(tester, key('pack-editor-search'));
      await tap(tester, find.text(l10n.packFieldOrder));
      await tap(tester, key('pack-order-up-route'));
      await tap(tester, key('pack-editor-switch'));
      final raw = tester.widget<TextField>(key('pack-json')).controller!.text;
      final changed = UiPack.decode(raw);
      expect(changed.name.zh, '新介面');
      expect(changed.theme.seed, 0xffa93f20);
      expect(changed.search?.input, PackInputPosition.bottom);
      expect(changed.search?.fields.first, PackResultField.route);
      final actions = changed.pages.first.blocks.first as PackActions;
      expect(actions.layout, PackLayout.rows);
      expect(actions.items[1].action, PackAction.thsr);
      expect(
        (changed.pages.first.blocks.last as PackLabel).binding,
        PackBinding.favorites,
      );
      await tap(tester, key('pack-editor-switch'));
      await tap(tester, key('pack-editor-preview'));
      expect(
        find.descendant(
          of: find.byType(PackView),
          matching: find.text(l10n.transitThsr),
        ),
        findsOneWidget,
      );
      await tap(tester, key('pack-primary'));
      await tap(tester, key('pack-install-only'));
      expect(controller.uiPacks.installed.single.pack.source, changed.source);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a real first-preview install can opt in to a catalog update and roll back',
    (tester) async {
      // This file is the exact approved document from the ff22d27 Android build.
      final v1 = UiPack.decode(
        File('test/fixtures/ui_pack_ramble_v1.json').readAsStringSync(),
      );
      final current = example('ramble');
      await pump(tester, studio: true, size: const Size(1024, 1024));
      final library = controller.uiPacks;
      final installed = await library.install(v1, PackOrigin.catalog);
      await library.activate(installed);
      await library.acknowledge(library.activation!);
      await tester.pumpAndSettle();
      expect(library.active!.pack.digest, v1.digest);
      expect(find.text(l10n.packUpdateAvailable), findsOneWidget);
      await tap(tester, find.text(l10n.packUpdateAvailable));
      expect(
        tester.widget<PackSample>(find.byType(PackSample)).pack.digest,
        current.digest,
      );
      await tap(tester, key('pack-primary'));
      expect(find.textContaining('v1 → v${current.version}'), findsOneWidget);
      expect(key('pack-install-only'), findsNothing);
      await tap(tester, key('pack-confirm'));
      expect(library.active!.pack.digest, current.digest);
      expect(library.active!.previous().digest, v1.digest);
      await tap(tester, key('pack-card-catalog-yabus.ramble'));
      await tap(tester, key('pack-tools'));
      await tap(tester, find.text(l10n.packRollBack));
      await tap(tester, key('pack-primary'));
      await tap(tester, key('pack-confirm'));
      expect(library.active!.pack.digest, v1.digest);
      expect(library.active!.canRollBack, isFalse);
      expect(find.text(l10n.packUpdateAvailable), findsOneWidget);
    },
  );

  testWidgets('local edit, explicit update and previous version preview', (
    tester,
  ) async {
    await pump(tester, studio: true, includeLocal: true);
    final library = controller.uiPacks;
    const card = 'pack-card-local-community.rider';
    await tap(tester, key(card));
    await tap(tester, key('pack-tools'));
    await tap(tester, find.text(l10n.packEdit));
    await tester.enterText(key('pack-editor-name'), '本機新版');
    await tap(tester, key('pack-editor-preview'));
    await tap(tester, key('pack-primary'));
    expect(find.textContaining('v1 → v2'), findsOneWidget);
    await tap(tester, key('pack-install-only'));
    expect(library.installed.single.pack.version, 2);
    await tap(tester, key(card));
    await tap(tester, key('pack-tools'));
    await tap(tester, find.text(l10n.packRollBack));
    expect(find.text('🚌 Rider'), findsOneWidget);
    await tap(tester, key('pack-primary'));
    await tap(tester, key('pack-confirm'));
    expect(library.installed.single.pack.source, fixture().source);
    expect(library.active, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'review highlights a renamed author and new conditional capabilities',
    (tester) async {
      await pump(tester, studio: true, includeLocal: true);
      final next = document(
        version: 2,
        blocks: [
          {'type': 'text', 'bind': 'regions.count'},
          {
            'type': 'actions',
            'items': ['search', 'nearby'],
            'when': 'wide',
          },
          {'type': 'departures', 'when': 'dark'},
        ],
      )..['author'] = 'B';
      await tap(tester, key('pack-import'));
      await tester.enterText(key('pack-json'), jsonEncode(next));
      await tap(tester, key('pack-editor-preview'));
      await tap(tester, key('pack-primary'));
      expect(find.text(l10n.packAuthorChanged('A')), findsOneWidget);
      expect(find.text(l10n.packNewAccess), findsOneWidget);
      expect(find.text(l10n.packNewShortcuts), findsOneWidget);
      expect(find.text(l10n.packRegionAccess), findsOneWidget);
      expect(find.text(l10n.packLocationBoundary), findsOneWidget);
      await tap(tester, find.text(l10n.commonCancel));
      expect(controller.uiPacks.installed.single.pack.version, 1);
      expect(controller.uiPacks.active, isNull);
      expect(location.requests + location.checks, 0);
      expect(repository.liveRequests, 0);
    },
  );
}
