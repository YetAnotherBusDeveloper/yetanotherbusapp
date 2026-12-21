import 'package:geolocator/geolocator.dart';

import 'models.dart' show realtimeSourceTime;
import 'transit_repository.dart';

class YouBikeApproach {
  const YouBikeApproach({
    required this.pickup,
    required this.dropoff,
    required this.travelSeconds,
  });

  final BikeStation pickup;
  final BikeStation dropoff;
  final int travelSeconds;

  DateTime? availabilityExpiresAt(DateTime now) {
    final pickupAt = _availabilityUpdatedAt(pickup, now);
    final dropoffAt = _availabilityUpdatedAt(dropoff, now);
    if (pickupAt == null || dropoffAt == null) return null;
    return (pickupAt.isBefore(dropoffAt) ? pickupAt : dropoffAt).add(
      _maxAvailabilityAge,
    );
  }

  bool hasCurrentAvailability(DateTime now) {
    final expiry = availabilityExpiresAt(now);
    return expiry != null && !now.isAfter(expiry);
  }
}

// The bike feed can already be two minutes old when fetched. Allow for
// that lag, but never treat a cached or undated count as indefinitely live.
const _maxAvailabilityAge = Duration(minutes: 5);

DateTime? _availabilityUpdatedAt(BikeStation station, DateTime now) =>
    realtimeSourceTime(updatedAt: station.updateTime, now: now);

// Conservative latitude ranges keep the city-scoped queries bounded while
// allowing overlapping service areas near a border.
const _bikeCityLatitudes = {
  'Taipei': (24.94, 25.24),
  'NewTaipei': (24.64, 25.32),
  'Taoyuan': (24.55, 25.17),
  'Hsinchu': (24.70, 24.89),
  'HsinchuCounty': (24.35, 24.96),
  'Taichung': (23.99, 24.48),
  'Chiayi': (23.40, 23.57),
  'Tainan': (22.86, 23.48),
  'Kaohsiung': (22.44, 23.50),
  'PingtungCounty': (21.86, 22.97),
};

Future<List<BikeStation>> loadYouBikeApproachStations({
  required double lat,
  required double lon,
  required int radius,
  TransitRepository? repository,
}) async {
  final repo = repository ?? TransitRepository.shared;
  final latitudeMargin = radius / 110000;
  final cities = _bikeCityLatitudes.entries.where((entry) {
    final (south, north) = entry.value;
    return lat + latitudeMargin >= south && lat - latitudeMargin <= north;
  });
  final results = await Future.wait([
    repo
        .getBikeNearby(lat: lat, lon: lon, radius: radius)
        .then<List<BikeStation>?>((rows) => rows, onError: (Object _) => null),
    for (final city in cities)
      repo
          .getBikeStations(city: city.key, lat: lat, lon: lon, radius: radius)
          .then<List<BikeStation>?>(
            (rows) => rows,
            onError: (Object _) => null,
          ),
  ]);
  if (results.every((result) => result == null)) {
    throw StateError('Could not load YouBike stations');
  }
  final now = DateTime.now();
  final stations = <String, BikeStation>{};
  for (final result in results) {
    for (final station in result ?? const <BikeStation>[]) {
      if (station.stationUid.isEmpty) continue;
      final existing = stations[station.stationUid];
      final timestamp = _availabilityUpdatedAt(station, now);
      final previous = existing == null
          ? null
          : _availabilityUpdatedAt(existing, now);
      if (existing == null ||
          (timestamp != null &&
              (previous == null || timestamp.isAfter(previous)))) {
        stations[station.stationUid] = station;
      }
    }
  }
  return stations.values.toList();
}

const _maxStationWalkMeters = 300;
const _walkingMetersPerMinute = 75;
const _cyclingMetersPerMinute = 200;
const _routeFactor = 1.35;
const _rentAndReturnMinutes = 2;

Future<YouBikeApproach?> loadYouBikeApproach({
  required double startLat,
  required double startLon,
  required double stopLat,
  required double stopLon,
  TransitRepository? repository,
}) async {
  final straightLineDistance = Geolocator.distanceBetween(
    startLat,
    startLon,
    stopLat,
    stopLon,
  );
  final stations = await loadYouBikeApproachStations(
    lat: startLat,
    lon: startLon,
    radius: straightLineDistance.ceil() + _maxStationWalkMeters,
    repository: repository,
  );

  final now = DateTime.now();
  final pickups = <(BikeStation, double)>[];
  final dropoffs = <(BikeStation, double)>[];
  for (final station in stations) {
    final updated = _availabilityUpdatedAt(station, now);
    if (station.serviceStatus != 1 ||
        station.stationUid.isEmpty ||
        station.lat == 0 ||
        station.lon == 0 ||
        updated == null ||
        now.difference(updated) > _maxAvailabilityAge) {
      continue;
    }
    if (station.availableRent > 0) {
      final walk = Geolocator.distanceBetween(
        startLat,
        startLon,
        station.lat,
        station.lon,
      );
      if (walk <= _maxStationWalkMeters) pickups.add((station, walk));
    }
    if (station.availableReturn > 0) {
      final walk = Geolocator.distanceBetween(
        station.lat,
        station.lon,
        stopLat,
        stopLon,
      );
      if (walk <= _maxStationWalkMeters) dropoffs.add((station, walk));
    }
  }

  YouBikeApproach? best;
  var bestMinutes = double.infinity;
  for (final (pickup, walkToBike) in pickups) {
    for (final (dropoff, walkToStop) in dropoffs) {
      if (pickup.stationUid == dropoff.stationUid) continue;
      final ride = Geolocator.distanceBetween(
        pickup.lat,
        pickup.lon,
        dropoff.lat,
        dropoff.lon,
      );
      final minutes =
          _routeFactor *
              ((walkToBike + walkToStop) / _walkingMetersPerMinute +
                  ride / _cyclingMetersPerMinute) +
          _rentAndReturnMinutes;
      if (minutes < bestMinutes) {
        bestMinutes = minutes;
        best = YouBikeApproach(
          pickup: pickup,
          dropoff: dropoff,
          travelSeconds: (minutes * 60).ceil(),
        );
      }
    }
  }
  return best;
}
