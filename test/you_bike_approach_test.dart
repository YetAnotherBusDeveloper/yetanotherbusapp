import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:taiwanbus_flutter/core/transit_repository.dart';
import 'package:taiwanbus_flutter/core/you_bike_approach.dart';

void main() {
  late List<Map<String, Object?>> stations;
  final client = MockClient((request) async {
    final nearby = request.url.path == '/api/v1/bike/nearby';
    if (!nearby) expect(request.url.path, '/api/v1/bike/stations');
    return http.Response(
      jsonEncode(nearby ? stations : []),
      200,
      headers: {'content-type': 'application/json'},
    );
  });

  Future<YouBikeApproach?> load() => http.runWithClient(() {
    TransitRepository.shared.invalidateCache('bike_nearby_');
    return loadYouBikeApproach(
      startLat: 25.0413,
      startLon: 121.5652,
      stopLat: 25.040991,
      stopLon: 121.565249,
    );
  }, () => client);

  setUp(() {
    final source = DateTime.now().toUtc().subtract(const Duration(minutes: 2));
    stations = [
      for (final i in [0, 1])
        {
          'station_uid': 'station-$i',
          'lat': 25.0413 - i * 0.0003,
          'lon': 121.5652,
          'available_rent': 1 - i,
          'available_return': i,
          'service_status': 1,
          'update_time': source.toIso8601String(),
        },
    ];
  });

  test('normal two-minute YouBike lag is not the bus ETA cutoff', () async {
    final route = await load();
    expect(route?.pickup.stationUid, 'station-0');
    expect(route?.dropoff.stationUid, 'station-1');
  });

  for (final end in [0, 1]) {
    final role = end == 0 ? 'pickup' : 'drop-off';
    test('an open comparison expires with the older $role reading', () async {
      final seen = DateTime.utc(2026, 12, 14, 5, 9, 2);
      final older = '2026-12-14T13:09:02+08:00';
      final newer = seen.add(const Duration(minutes: 1));
      final route = YouBikeApproach(
        pickup: BikeStation.fromJson({
          'update_time': end == 0 ? older : '${newer.millisecondsSinceEpoch}',
        }),
        dropoff: BikeStation.fromJson({
          'update_time': end == 1
              ? older
              : '${newer.millisecondsSinceEpoch ~/ 1000}',
        }),
        travelSeconds: 180,
      );
      final expiry = seen.add(const Duration(minutes: 5));
      expect(route.hasCurrentAvailability(expiry), isTrue);
      expect(
        route.hasCurrentAvailability(expiry.add(const Duration(seconds: 1))),
        isFalse,
      );
    });

    test('no route when $role is out of stock or closed', () async {
      stations[end][end == 0 ? 'available_rent' : 'available_return'] = 0;
      expect(await load(), isNull);
      stations[end][end == 0 ? 'available_rent' : 'available_return'] = 1;
      stations[end]['service_status'] = 0;
      expect(await load(), isNull);
    });

    test('no route when $role availability cannot be verified', () async {
      for (final stamp in [
        '2020-12-01T10:00:00+08:00',
        '',
        'unknown',
        null,
        DateTime.now().toUtc().add(const Duration(hours: 1)).toIso8601String(),
      ]) {
        stations[end]['update_time'] = stamp;
        expect(await load(), isNull, reason: '$role update_time=$stamp');
      }
    });
  }
}
