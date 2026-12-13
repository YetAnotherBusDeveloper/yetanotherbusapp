import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:taiwanbus_flutter/app/bus_app.dart';
import 'package:taiwanbus_flutter/core/app_controller.dart';
import 'package:taiwanbus_flutter/core/build_profile.dart';
import 'package:taiwanbus_flutter/core/bus_repository.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/widgets/route_bus_map_sheet.dart';

import 'mapkit_host.dart';

const _wenxin = StopInfo(
  routeKey: 365,
  pathId: 0,
  stopId: 24129,
  stopName: '捷運文心森林公園站(文心路)',
  sequence: 1,
  lat: 24.146328,
  lon: 120.646883,
  sec: 120,
);
const _returnStop = StopInfo(
  routeKey: 365,
  pathId: 1,
  stopId: 24201,
  stopName: '捷運文心森林公園站(向上路)',
  sequence: 2,
  lat: 24.14681,
  lon: 120.647395,
  sec: 180,
);

class _NoLocation extends GeolocatorPlatform {
  @override
  Future<LocationPermission> checkPermission() async =>
      LocationPermission.denied;
  @override
  Future<LocationPermission> requestPermission() =>
      throw StateError('unexpected permission');
}

class _Feed extends Fake implements BusRepository {
  @override
  Future<List<RoutePathPoint>> getRoutePathPoints(
    String routeId, {
    required int pathId,
  }) async {
    final stops = pathId == 0 ? [_wenxin, _returnStop] : [_returnStop, _wenxin];
    return [
      for (final stop in stops) RoutePathPoint(lat: stop.lat, lon: stop.lon),
    ];
  }

  @override
  Future<List<RouteRealtimeBus>> getRouteRealtimeBuses(
    String routeId, {
    required int pathId,
  }) async {
    final point = pathId == 0 ? _wenxin : _returnStop;
    return [
      RouteRealtimeBus(
        id: 'TEST-365',
        routeId: routeId,
        pathId: pathId,
        lat: point.lat,
        lon: point.lon,
        azimuth: pathId == 0 ? 45 : 225,
      ),
    ];
  }
}

class _Controller extends Fake with ChangeNotifier implements AppController {
  @override
  final repository = _Feed();
  @override
  final settings = AppSettings.defaults();
}

void main() {
  testWidgets(
    'MapKit 365 keeps direction, stop ETA, follow, pan and lifecycle isolated',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final old = GeolocatorPlatform.instance;
      GeolocatorPlatform.instance = _NoLocation();
      final host = MapKitHost(tester);
      final controller = _Controller();
      final path = ValueNotifier<int?>(0);
      final stops = ValueNotifier({
        0: [_wenxin],
        1: [_returnStop],
      });
      Future<void> frames([int count = 8]) async {
        for (var i = 0; i < count; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 40));
        }
      }

      try {
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('zh', 'TW'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: AppControllerScope(
              controller: controller,
              child: Scaffold(
                body: RouteBusMapSheet(
                  routeKey: 365,
                  provider: BusProvider.txg,
                  routeId: 'TXG365',
                  routeName: '365',
                  paths: const [
                    PathInfo(routeKey: 365, pathId: 0, name: '國安社區(宜寧中學)'),
                    PathInfo(routeKey: 365, pathId: 1, name: '高鐵臺中站'),
                  ],
                  stopsByPath: stops.value,
                  liveStopsByPathListenable: stops,
                  alwaysShowSeconds: false,
                  selectedPathIdListenable: path,
                  refreshIntervalSeconds: 30,
                ),
              ),
            ),
          ),
        );
        await frames(15);
        const bus = 'bus:TXG365:TEST-365';
        const stop = 'stop:24129';
        expect(find.byType(UiKitView), findsOneWidget);
        expect(host.channels, hasLength(1));
        expect(host.lines, hasLength(2));
        expect(host.lines.last['points'][0], _wenxin.lat);
        expect(host.markers[stop]!['lon'], _wenxin.lon);
        expect(host.markers[bus]!['heading'], isNotNull);
        expect(host.commands.any((c) => c.method == 'fit'), isTrue);
        await host.event('marker', stop);
        await frames();
        expect(find.text(_wenxin.stopName), findsOneWidget);
        final eta = host.markers[stop]!['subtitle'];
        stops.value = {
          ...stops.value,
          0: [_wenxin.copyWith(sec: 360)],
        };
        await frames();
        expect(host.markers[stop]!['subtitle'], isNot(eta));
        expect(host.markers[stop]!['z'], 3);
        expect(find.text(_wenxin.stopName), findsOneWidget);
        await host.event('marker', bus);
        await frames();
        expect(find.text('TEST-365'), findsOneWidget);
        expect(host.markers[bus]!['z'], 5);
        expect(host.moves.last.arguments['lat'], closeTo(_wenxin.lat, 0.00001));
        final prior = host.moves.length;
        const camera = {
          'lat': 24.14,
          'lon': 120.64,
          'zoom': 16.0,
          'heading': 90.0,
        };
        await host.event('camera', camera);
        await frames();
        expect(host.moves.length, greaterThan(prior));
        await tester.tap(find.byKey(const ValueKey('map-compass')));
        expect(host.commands.any((c) => c.method == 'north'), isTrue);
        await host.event('gesture');
        await host.event('camera', camera);
        final afterPan = host.moves.length;
        await frames(14);
        expect(host.moves, hasLength(afterPan));
        expect(host.markers[bus]!['z'], 5);
        path.value = 1;
        await frames(12);
        expect(host.channels, hasLength(2));
        expect(host.lines.last['points'][0], _returnStop.lat);
        expect(host.markers.containsKey(stop), isFalse);
        expect(host.markers['stop:24201']!['lon'], _returnStop.lon);
        expect(host.markers[bus]!['z'], 2);
        expect(host.markers[bus]!['lat'], closeTo(_returnStop.lat, 0.00001));
        expect(find.text('TEST-365'), findsNothing);
        await host.event('marker', 'stop:24201');
        await frames();
        expect(find.text(_returnStop.stopName), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        controller.dispose();
        path.dispose();
        stops.dispose();
        debugDefaultTargetPlatformOverride = null;
        GeolocatorPlatform.instance = old;
      }
    },
    skip: !isSuperAlphaBuild,
  );
}
