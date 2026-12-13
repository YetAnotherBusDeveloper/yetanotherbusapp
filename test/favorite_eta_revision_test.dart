import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:taiwanbus_flutter/app/bus_app.dart';
import 'package:taiwanbus_flutter/core/account_sync_service.dart';
import 'package:taiwanbus_flutter/core/app_analytics.dart';
import 'package:taiwanbus_flutter/core/app_build_info.dart';
import 'package:taiwanbus_flutter/core/app_controller.dart';
import 'package:taiwanbus_flutter/core/app_update_installer.dart';
import 'package:taiwanbus_flutter/core/app_update_service.dart';
import 'package:taiwanbus_flutter/core/auth_service.dart';
import 'package:taiwanbus_flutter/core/bus_repository.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/core/storage_service.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/screens/favorites_screen.dart';

class _FavoriteRepository extends BusRepository {
  _FavoriteRepository()
    : super(client: MockClient((_) async => http.Response('{}', 404)));
  int calls = 0;

  @override
  Future<List<FavoriteResolvedItem>> resolveFavoriteGroup(
    List<FavoriteStop> references,
  ) async => [
    for (final item in references)
      FavoriteResolvedItem(
        reference: item,
        route: RouteSummary.fromMap(const {
          'route_key': 100,
          'route_name': '307',
          'route_id': 'TPE-100',
        }),
        stop: const StopInfo(
          routeKey: 100,
          pathId: 0,
          stopId: 1,
          stopName: '測試站',
          sequence: 1,
          lat: 25,
          lon: 121,
        ),
      ),
  ];

  @override
  Future<BatchLiveStopMap> getBatchLiveStopMaps(List<String> routeIds) async {
    calls++;
    final now = DateTime.now()
        .subtract(Duration(seconds: calls == 1 ? 20 : 0))
        .toIso8601String();
    final eta = calls == 1 ? 450 : 300;
    return {
      'TPE-100': {
        '0:1': LiveStopPayload(
          sec: eta,
          msg: null,
          t: now,
          etaReferenceAt: now,
          buses: const [],
          etas: [StopEta(vehicleId: 'KKA-1234', sec: eta)],
        ),
      },
    };
  }
}

void main() {
  testWidgets(
    'a changed prediction appears in Favorites without another lookup',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      try {
        final repo = _FavoriteRepository();
        final controller = await _buildController(repo);
        await controller.addFavoriteGroup('Test');
        await controller.addFavoriteItem(
          const FavoriteStop(
            provider: BusProvider.tpe,
            routeKey: 100,
            pathId: 0,
            stopId: 1,
            routeId: 'TPE-100',
            routeName: '307',
            stopName: '測試站',
          ),
          groupName: 'Test',
        );
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('zh', 'TW'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: AppControllerScope(
              controller: controller,
              child: const FavoritesScreen(initialGroupName: 'Test'),
            ),
          ),
        );
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(repo.calls, 1);
        expect(find.textContaining('比上次'), findsNothing);
        await tester.pump(
          Duration(seconds: controller.settings.busUpdateTime + 1),
        );
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(repo.calls, 2);
        expect(find.textContaining('比上次提早約 2 分'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );
}

Future<AppController> _buildController(BusRepository repository) async {
  const buildInfo = AppBuildInfo(
    version: '1.0.0',
    buildNumber: '1',
    gitSha: 'test',
    defaultUpdateChannel: AppUpdateChannel.release,
  );
  final client = MockClient((_) async => http.Response('{}', 200));
  final controller = AppController(
    repository: repository,
    storage: StorageService(),
    analytics: await AppAnalytics.initialize(),
    buildInfo: buildInfo,
    appUpdateService: AppUpdateService(buildInfo: buildInfo, client: client),
    appUpdateInstaller: createAppUpdateInstaller(),
    authService: AuthService(),
    accountSyncService: AccountSyncService(client: client),
  );
  addTearDown(controller.dispose);
  return controller;
}
