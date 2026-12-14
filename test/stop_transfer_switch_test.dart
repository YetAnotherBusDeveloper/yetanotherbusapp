import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:taiwanbus_flutter/core/app_controller.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/core/transit_repository.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/widgets/stop_transfer_options.dart';

const _stop = StopInfo(
  routeKey: 4030,
  pathId: 0,
  stopId: 21828,
  stopName: '捷運文心森林公園站',
  sequence: 43,
  lat: 24.146328,
  lon: 120.646883,
);

class _Transfers extends Fake with ChangeNotifier implements AppController {
  @override
  AppSettings settings = AppSettings.defaults();
  int calls = 0;
  bool reject = false;

  void bike(bool enabled) {
    settings = settings.copyWith(
      disabledFeatures: {if (!enabled) AppFeature.youBike},
    );
    notifyListeners();
  }

  @override
  Future<List<NearbyStopResult>> getNearbyStops({
    required double latitude,
    required double longitude,
    BusProvider? provider,
    double radiusMeters = 500,
    int limit = 20,
  }) async {
    calls++;
    if (reject) throw StateError('temporary bus failure');
    return [
      NearbyStopResult(
        route: RouteSummary.fromMap({
          'provider': 'txg',
          'route_id': 'TXG73',
          'route_key': 73,
          'route_name': '73',
          'description': '統聯轉運站',
        }),
        stop: _stop,
        distanceMeters: 0,
      ),
    ];
  }
}

void main() {
  testWidgets(
    'YouBike stops independently of bus transfers, with no stale result or spinner',
    (tester) async {
      final controller = _Transfers();
      addTearDown(controller.dispose);
      var requests = 0;
      final pending = Completer<http.Response>();
      final repository = TransitRepository(
        client: MockClient((request) async {
          requests++;
          expect(request.url.path, endsWith('/bike/nearby'));
          return pending.future;
        }),
      );

      Future<void> open() async {
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('zh', 'TW'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: StopTransferOptions(
                key: UniqueKey(),
                controller: controller,
                provider: BusProvider.txg,
                currentRouteId: 'TXG4030',
                stop: _stop,
                transitRepository: repository,
                onRouteSelected: (_) {},
              ),
            ),
          ),
        );
        await tester.pump();
      }

      await open();
      expect(requests, 1);
      controller.bike(false);
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('公車'), findsOneWidget);
      expect(find.textContaining('YouBike'), findsNothing);
      pending.complete(
        http.Response('[{"name":"LateBike","station_uid":"test"}]', 200),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 75));
      expect(find.textContaining('LateBike'), findsNothing);
      controller.reject = true;
      await open();
      final retry = find.byKey(const ValueKey('retry-nearby-bus-transfers'));
      expect(retry, findsOneWidget);
      controller.reject = false;
      await tester.tap(retry);
      await tester.pump();
      expect(retry, findsNothing);
      expect(find.text('公車'), findsOneWidget);
      expect(requests, 1);
      await open();
      expect(controller.calls, 4);
      expect(find.text('公車'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      controller.bike(true);
      await tester.pump();
      expect(requests, 1);
      repository.invalidateCache('bike_');
      await open();
      expect(requests, 2);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
