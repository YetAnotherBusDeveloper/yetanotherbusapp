import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:taiwanbus_flutter/core/you_bike_approach.dart';

void main() {
  test(
    'includes the New Taipei dock at the Huacheng Bridge city boundary',
    () async {
      final stations = await loadYouBikeApproachStations(
        lat: 25.06899,
        lon: 121.61948,
        radius: 400,
      );
      expect(
        stations.map((station) => station.stationUid),
        containsAll(['TPE500108227', 'NWT500214039']),
      );
      expect(
        stations.map((station) => station.stationUid).toSet(),
        hasLength(stations.length),
      );
    },
    skip: !const bool.fromEnvironment('TEST_LIVE_YOUBIKE'),
  );

  test(
    'finds a rentable bike and a separate return dock near Taipei City Hall',
    () async {
      const startLat = 25.0413;
      const startLon = 121.5652;
      const stopLat = 25.040991;
      const stopLon = 121.565249;
      final approach = await loadYouBikeApproach(
        startLat: startLat,
        startLon: startLon,
        stopLat: stopLat,
        stopLon: stopLon,
      );

      expect(approach, isNotNull);
      final route = approach!;
      expect(route.pickup.stationUid, isNot(route.dropoff.stationUid));
      expect(route.pickup.serviceStatus, 1);
      expect(route.dropoff.serviceStatus, 1);
      expect(route.pickup.availableRent, greaterThan(0));
      expect(route.dropoff.availableReturn, greaterThan(0));
      expect(
        Geolocator.distanceBetween(
          startLat,
          startLon,
          route.pickup.lat,
          route.pickup.lon,
        ),
        lessThanOrEqualTo(300),
      );
      expect(
        Geolocator.distanceBetween(
          route.dropoff.lat,
          route.dropoff.lon,
          stopLat,
          stopLon,
        ),
        lessThanOrEqualTo(300),
      );
      expect(route.travelSeconds, greaterThan(120));
    },
    skip: !const bool.fromEnvironment('TEST_LIVE_YOUBIKE'),
  );
}
