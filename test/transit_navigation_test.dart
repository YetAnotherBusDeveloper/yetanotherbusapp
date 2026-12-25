import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:taiwanbus_flutter/app/app_theme.dart';
import 'package:taiwanbus_flutter/app/bus_app.dart';
import 'package:taiwanbus_flutter/core/account_sync_service.dart';
import 'package:taiwanbus_flutter/core/app_analytics.dart';
import 'package:taiwanbus_flutter/core/app_build_info.dart';
import 'package:taiwanbus_flutter/core/app_controller.dart';
import 'package:taiwanbus_flutter/core/app_update_installer.dart';
import 'package:taiwanbus_flutter/core/app_update_service.dart';
import 'package:taiwanbus_flutter/core/auth_service.dart';
import 'package:taiwanbus_flutter/core/bus_repository.dart';
import 'package:taiwanbus_flutter/core/json_theme.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/core/storage_service.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/widgets/background_image_wrapper.dart';
import 'package:taiwanbus_flutter/screens/main_transit_shell.dart';
import 'package:taiwanbus_flutter/screens/metro_dashboard_screen.dart';
import 'package:taiwanbus_flutter/widgets/transit_drawer.dart';

/// The front page as a list, which has the floating bar.
final _list = ThemeData(
  extensions: const [AppLook(ThemeLook(layout: HomeLayout.list))],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppController controller;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    controller = await _buildController();
  });
  tearDown(() => controller.dispose());

  test('transit destinations use the canonical navigation order', () {
    expect(
      kTransitModeDestinations.map((destination) => destination.mode),
      orderedEquals(const [
        TransitMode.bus,
        TransitMode.metro,
        TransitMode.thsr,
        TransitMode.tra,
        TransitMode.youbike,
      ]),
    );
  });

  testWidgets('mobile navigation floats on the scrollable page', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 500);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await _saveRoutes(8);

    await tester.pumpWidget(
      MaterialApp(
        theme: _list,
        locale: const Locale('zh', 'TW'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(390, 500),
            padding: EdgeInsets.only(top: 32, bottom: 24),
            viewPadding: EdgeInsets.only(top: 32, bottom: 24),
          ),
          child: AppControllerScope(
            controller: controller,
            child: const MainTransitShell(),
          ),
        ),
      ),
    );
    await _pumpHomeData(tester);

    final navigation = find.byType(NavigationBar);
    expect(navigation, findsOneWidget);
    expect(tester.getSize(navigation).height, 64);
    expect(tester.getBottomLeft(navigation), const Offset(14, 488));
    expect(
      find.ancestor(of: navigation, matching: find.byType(Scrollable)),
      findsNothing,
    );

    final navigationTop = tester.getTopLeft(navigation);
    final pageScrollView = find.byWidgetPredicate(
      (widget) => widget is ListView && widget.scrollDirection == Axis.vertical,
    );
    expect(tester.getBottomLeft(pageScrollView).dy, 500);
    final scrollable = tester.state<ScrollableState>(
      find.descendant(of: pageScrollView, matching: find.byType(Scrollable)),
    );
    final initialScrollOffset = scrollable.position.pixels;
    await tester.drag(pageScrollView, const Offset(0, -300));
    await tester.pump();
    expect(scrollable.position.pixels, greaterThan(initialScrollOffset));
    expect(tester.getTopLeft(navigation), navigationTop);
    // The last row can be scrolled out from under the bar.
    await tester.drag(pageScrollView, const Offset(0, -900));
    await tester.pump(const Duration(seconds: 1));
    expect(
      tester.getRect(find.text('路線 7')).bottom,
      lessThan(navigationTop.dy),
    );

    await tester.tap(find.text('捷運'));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(tester.getTopLeft(find.byType(NavigationBar)), navigationTop);
  });

  testWidgets('mode pages fade in place without sliding', (tester) async {
    tester.view.physicalSize = const Size(390, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: _list,
        locale: const Locale('zh', 'TW'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AppControllerScope(
          controller: controller,
          child: const MainTransitShell(),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.text('高鐵'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
    expect(_modeOpacity(tester, TransitMode.thsr), inExclusiveRange(0, 1));
    expect(
      tester.getTopLeft(find.byKey(const ValueKey(TransitMode.thsr))),
      Offset.zero,
    );

    await tester.pump(const Duration(milliseconds: 250));
    await tester.tap(find.text('捷運'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
    expect(_modeOpacity(tester, TransitMode.metro), inExclusiveRange(0, 1));
    expect(
      tester.getTopLeft(find.byKey(const ValueKey(TransitMode.metro))),
      Offset.zero,
    );
    await tester.pump(const Duration(milliseconds: 250));
    expect(_modeOpacity(tester, TransitMode.metro), 1);
  });

  testWidgets('switching builds only the pages it is about', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: _list,
        locale: const Locale('zh', 'TW'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AppControllerScope(
          controller: controller,
          child: const MainTransitShell(),
        ),
      ),
    );
    Future<void> open(String name) async {
      await tester.tap(find.text(name));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    await open('捷運');
    await open('高鐵');
    Widget page(Type type) =>
        tester.widget(find.byType(type, skipOffstage: false));
    final metro = page(MetroScreen);
    await open('公車');
    expect(page(MetroScreen), same(metro));
  });

  for (final layout in [
    (
      name: 'no system insets',
      size: const Size(390, 600),
      padding: EdgeInsets.zero,
    ),
    (
      name: 'Android status and gesture bars',
      size: const Size(390, 600),
      padding: const EdgeInsets.only(top: 32, bottom: 24),
    ),
    (
      name: 'portrait display cutout',
      size: const Size(390, 600),
      padding: const EdgeInsets.only(top: 59, bottom: 34),
    ),
    (
      name: 'landscape display cutout',
      size: const Size(844, 390),
      padding: const EdgeInsets.fromLTRB(44, 0, 24, 21),
    ),
  ]) {
    testWidgets('all transit modes keep a 64dp bar with ${layout.name}', (
      tester,
    ) async {
      tester.view.physicalSize = layout.size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          theme: _list,
          locale: const Locale('zh', 'TW'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: MediaQuery(
            data: MediaQueryData(
              size: layout.size,
              padding: layout.padding,
              viewPadding: layout.padding,
            ),
            child: AppControllerScope(
              controller: controller,
              child: const MainTransitShell(),
            ),
          ),
        ),
      );
      await tester.pump();

      final navigation = find.byType(NavigationBar);
      const labels = ['公車', '捷運', '高鐵', '台鐵', 'YouBike'];
      for (var index = 0; index < kTransitModeDestinations.length; index++) {
        await tester.tap(
          find.descendant(of: navigation, matching: find.text(labels[index])),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        expect(navigation, findsOneWidget);
        expect(tester.widget<NavigationBar>(navigation).selectedIndex, index);
        expect(
          tester.getRect(navigation),
          Rect.fromLTWH(
            layout.padding.left + 14,
            layout.size.height - max(10, layout.padding.bottom - 12) - 64,
            layout.size.width - layout.padding.horizontal - 28,
            64,
          ),
        );
        final page = find.byType(Scaffold);
        expect(page, findsOneWidget);
        // Only the bicycle map, the last page, ends above the bar.
        expect(
          tester.getBottomLeft(page).dy,
          index < 4
              ? layout.size.height
              : tester.getTopLeft(navigation).dy - 10,
        );
        expect(
          MediaQuery.paddingOf(tester.element(page)).top,
          layout.padding.top,
        );
        expect(
          MediaQuery.paddingOf(tester.element(page)).bottom,
          index < 4 ? layout.size.height - tester.getTopLeft(navigation).dy : 0,
        );

        final surface = find
            .ancestor(of: navigation, matching: find.byType(Material))
            .first;
        expect(tester.getRect(surface), tester.getRect(navigation));
        expect(tester.widget<Material>(surface).shape, isA<StadiumBorder>());
        for (final type in [ListView, Card, BackgroundImageWrapper]) {
          expect(
            find.ancestor(of: navigation, matching: find.byType(type)),
            findsNothing,
          );
        }
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}

double _modeOpacity(WidgetTester tester, TransitMode mode) {
  final layer = find.descendant(
    of: find.byKey(ValueKey<TransitMode>(mode)),
    matching: find.byType(FadeTransition),
  );
  return tester.widget<FadeTransition>(layer.first).opacity.value;
}

/// Saved routes need no live times, so the list is complete without a network.
Future<void> _saveRoutes(int count) async {
  final preferences = await SharedPreferences.getInstance();
  await preferences.setString(
    'favorite_groups',
    jsonEncode({
      '收藏': [
        for (var index = 0; index < count; index++)
          {
            'type': 'route',
            'provider': 'tpe',
            'routeKey': index + 1,
            'routeId': 'TPE$index',
            'routeName': '路線 $index',
            'routeDescription': '往 終點 $index',
          },
      ],
    }),
  );
}

/// The home screen reads its favorites after the first frame.
Future<void> _pumpHomeData(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<AppController> _buildController() async {
  const buildInfo = AppBuildInfo(
    version: '1.0.0',
    buildNumber: '1',
    gitSha: 'test',
    defaultUpdateChannel: AppUpdateChannel.release,
  );
  final client = MockClient((_) async => http.Response('{}', 200));
  final controller = AppController(
    repository: BusRepository(client: client),
    storage: StorageService(),
    analytics: await AppAnalytics.initialize(),
    buildInfo: buildInfo,
    appUpdateService: AppUpdateService(buildInfo: buildInfo, client: client),
    appUpdateInstaller: createAppUpdateInstaller(),
    authService: AuthService(),
    accountSyncService: AccountSyncService(client: client),
  );
  await controller.updateDesktopDiscordPresenceEnabled(false);
  return controller;
}
