import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/core/transfer_options.dart';

void main() {
  test('only Taipei and New Taipei include a second transfer provider', () {
    expect(transferProviders(BusProvider.tpe), [
      BusProvider.tpe,
      BusProvider.nwt,
    ]);
    expect(transferProviders(BusProvider.nwt), [
      BusProvider.nwt,
      BusProvider.tpe,
    ]);
    for (final provider in BusProvider.values) {
      if (provider == BusProvider.tpe || provider == BusProvider.nwt) continue;
      expect(transferProviders(provider), [provider]);
    }
  });

  NearbyStopResult nearby({
    required String routeName,
    required String stopName,
    required double lat,
    required double lon,
    required double distanceMeters,
  }) {
    return NearbyStopResult(
      route: RouteSummary(
        sourceProvider: 'txg',
        hashMd5: '',
        routeKey: routeName.hashCode,
        routeId: routeName,
        routeName: routeName,
        officialRouteName: '',
        description: '',
        category: '',
        sequence: 0,
        rtrip: 0,
      ),
      stop: StopInfo(
        routeKey: routeName.hashCode,
        pathId: 0,
        stopId: routeName.hashCode,
        stopName: stopName,
        sequence: 1,
        lat: lat,
        lon: lon,
      ),
      distanceMeters: distanceMeters,
    );
  }

  test('folds Taipei spelling but keeps the opposite platform separate', () {
    final groups = groupNearbyTransferStops([
      nearby(
        routeName: '652',
        stopName: '臺北車站(忠孝)',
        lat: 25.0474098159326,
        lon: 121.513985270577,
        distanceMeters: 0,
      ),
      nearby(
        routeName: '藍1',
        stopName: '台北車站 (忠孝)',
        lat: 25.0474098159326,
        lon: 121.513985270577,
        distanceMeters: 0,
      ),
      nearby(
        routeName: '藍1',
        stopName: '臺北車站(忠孝)',
        lat: 25.0465635496954,
        lon: 121.515689438859,
        distanceMeters: 195.99,
      ),
    ]);
    expect(groups, hasLength(2));
    expect(groups.first.routes, hasLength(2));
    expect(groups.last.routes, hasLength(1));
    expect(groups.last.distanceMeters, 195.99);
  });

  test('groups routes at the same nearby transfer stop', () {
    final groups = groupNearbyTransferStops(<NearbyStopResult>[
      nearby(
        routeName: '500',
        stopName: '捷運南屯站',
        lat: 24.12341,
        lon: 120.54321,
        distanceMeters: 37,
      ),
      nearby(
        routeName: '73',
        stopName: '捷運南屯站',
        lat: 24.12344,
        lon: 120.54324,
        distanceMeters: 39,
      ),
      nearby(
        routeName: '99',
        stopName: '文心森林公園',
        lat: 24.124,
        lon: 120.544,
        distanceMeters: 210,
      ),
    ]);

    expect(groups, hasLength(2));
    expect(groups.first.stopName, '捷運南屯站');
    expect(groups.first.distanceMeters, 37);
    expect(groups.first.routes.map((result) => result.route.routeName), [
      '500',
      '73',
    ]);
  });
}
