import 'package:geolocator/geolocator.dart';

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
}) async {
  final straightLineDistance = Geolocator.distanceBetween(
    startLat,
    startLon,
    stopLat,
    stopLon,
  );
  final stations = await TransitRepository.shared.getBikeNearby(
    lat: startLat,
    lon: startLon,
    radius: straightLineDistance.ceil() + _maxStationWalkMeters,
  );

  final pickups = <(BikeStation, double)>[];
  final dropoffs = <(BikeStation, double)>[];
  for (final station in stations) {
    if (station.serviceStatus != 1 ||
        station.stationUid.isEmpty ||
        station.lat == 0 ||
        station.lon == 0) {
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
