import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:taiwanbus_flutter/app/bus_app.dart';
import 'package:taiwanbus_flutter/core/bus_repository.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/screens/bus_pk_screen.dart';
import 'package:taiwanbus_flutter/screens/route_detail_screen.dart';

import 'support/ad_test_controller.dart';

RouteDetailData _route(int key) => RouteDetailData(
  route: RouteSummary.fromMap({
    'provider': 'tpe',
    'route_key': key,
    'route_id': 'TPE$key',
    'route_name': '$key',
  }),
  paths: [PathInfo(routeKey: key, pathId: 0, name: 'Terminus')],
  stopsByPath: {
    0: [
      StopInfo(
        routeKey: key,
        pathId: 0,
        stopId: 1,
        stopName: 'Center',
        sequence: 1,
        lat: 25,
        lon: 121,
        sec: key,
      ),
    ],
  },
  hasLiveData: true,
);

class _Routes extends BusRepository {
  _Routes() : super(client: MockClient((_) async => http.Response('[]', 200)));

  @override
  Future<bool> databaseExists(BusProvider provider) async => false;

  @override
  Future<List<RouteSummary>> searchRoutesFromApi(
    String query, {
    required BusProvider provider,
    int limit = 80,
  }) async =>
      provider == BusProvider.tpe && query == '20' ? [_route(202).route] : [];

  @override
  Future<List<RouteSummary>> searchRoutesAcrossApi(
    String query, {
    int limit = 120,
  }) => searchRoutesFromApi(query, provider: BusProvider.tpe);

  @override
  Future<RouteDetailData> getCompleteBusInfo(
    int routeKey, {
    required BusProvider provider,
    String? routeIdHint,
    String? routeNameHint,
  }) async => _route(routeKey);

  @override
  Stream<RouteDetailUpdate> watchRouteDetail(
    int routeKey, {
    required BusProvider provider,
    String? routeIdHint,
    String? routeNameHint,
    bool includeFamily = true,
  }) async* {
    yield RouteDetailUpdate(
      detail: _route(routeKey),
      phase: RouteDetailPhase.realtime,
    );
  }
}

// A route screen can keep refreshing while a modal animates.
Future<void> _frames(WidgetTester tester) async {
  for (var frame = 0; frame < 8; frame++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  for (final locale in const [Locale('en'), Locale('zh'), Locale('zh', 'TW')]) {
    testWidgets(
      'compare arrival times from route detail in $locale',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final controller = await createAdTestController(repository: _Routes());
        addTearDown(controller.dispose);
        await controller.updateEnableRouteBackgroundMonitor(false);
        await controller.updateDesktopDiscordPresenceEnabled(false);
        await controller.updateEnableAds(false);
        await controller.updateKeepScreenAwakeOnRouteDetail(false);
        final en = locale.languageCode == 'en';
        await tester.pumpWidget(
          AppControllerScope(
            controller: controller,
            child: MaterialApp(
              locale: locale,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: RouteDetailScreen(
                routeKey: 101,
                provider: BusProvider.tpe,
                routeIdHint: 'TPE101',
                initialTopologyFuture: Future.value(_route(101)),
                suppressAutoDestinationSelection: true,
              ),
            ),
          ),
        );
        await _frames(tester);
        final button = find.byKey(const ValueKey('route-detail-pk-button'));
        expect(button, findsOneWidget);
        final action = tester.getSemantics(button);
        // Both the compact icon and text button must explain the action.
        expect([
          action.tooltip,
          action.label,
        ], contains(en ? 'Compare routes' : '比較路線'));
        await tester.tap(button);
        await _frames(tester);
        expect(
          find.text(en ? 'Choose a route to compare' : '選擇要比較的路線'),
          findsOneWidget,
        );
        expect(
          find.text(en ? 'Enter a route number or name' : '輸入路線編號或名稱'),
          findsOneWidget,
        );
        expect(
          find.text(
            en
                ? 'Search for another route to compare arrival times at shared stops.'
                : '搜尋另一條路線，比較共同站點的到站時間。',
          ),
          findsOneWidget,
        );

        await tester.enterText(
          find.byKey(const ValueKey('bus-pk-picker-search-field')),
          '20',
        );
        await _frames(tester);
        await tester.tap(find.text('202').last);
        await _frames(tester);
        expect(find.byType(BusPkScreen), findsOneWidget);
        expect(
          find.widgetWithText(AppBar, en ? 'Compare routes' : '路線比較'),
          findsOneWidget,
        );
        expect(find.text(en ? '1 common stop' : '共 1 個共同站點'), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );
  }
}
