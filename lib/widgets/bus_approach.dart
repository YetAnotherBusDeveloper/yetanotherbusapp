import 'package:latlong2/latlong.dart' show LatLng;

import '../core/bus_repository.dart';
import '../core/models.dart';
import 'bus_map_geometry.dart';
import 'bus_map_motion.dart' show kBusSnapToRouteThresholdMeters;

/// The way of a route to one of its stops, as far as it does not change.
class StopApproach {
  StopApproach._({
    required this.line,
    required this.stopAt,
    required this.stops,
  });

  final RouteGeometry line;

  /// How many metres along the [line] the stop is.
  final double stopAt;

  /// The same for each stop up to that one, in the order of the route.
  final List<({double at, String name})> stops;

  LatLng get stop => line.pointAtDistance(stopAt);

  /// Where to start showing the way while no bus is on it.
  double get lastStretch => stops.length < 5 ? 0 : stops[stops.length - 5].at;

  /// The last stop a bus has been to when it is [at] metres along the line.
  ({double at, String name})? stopBefore(double at) =>
      stops.where((stop) => stop.at <= at + _reach).lastOrNull;

  static Future<StopApproach> load(
    BusRepository repository, {
    required BusProvider provider,
    required RouteSummary route,
    required StopInfo stop,
  }) async {
    final (points, allStops) = await (
      repository.getRoutePathPoints(route.routeId, pathId: stop.pathId),
      repository.getStopsByRoute(
        route.routeKey,
        provider: provider,
        routeIdHint: route.routeId,
      ),
    ).wait;
    final line = RouteGeometry.fromPoints(points);
    final here = toLatLngIfValid(stop.lat, stop.lon);
    if (line.points.length < 2 || here == null) {
      throw const FormatException('No usable shape for this route.');
    }
    final stopAt = line.project(here).distanceAlongRouteMeters;
    final before =
        allStops.where((other) => other.pathId == stop.pathId).toList()
          ..sort((left, right) => left.sequence.compareTo(right.sequence));
    final index = before.indexWhere((other) => other.stopId == stop.stopId);
    return StopApproach._(
      line: line,
      stopAt: stopAt,
      stops: [
        for (final other in before.take(index + 1))
          if (toLatLngIfValid(other.lat, other.lon) case final place?)
            if (line.project(place).distanceAlongRouteMeters case final at
                when at <= stopAt)
              (at: at, name: other.stopName),
      ]..sort((left, right) => left.at.compareTo(right.at)),
    );
  }

  /// The bus that reaches the stop next, or null if none is known to be on its
  /// way. [vehicleId] is the one that the arrival time belongs to.
  ApproachingBus? nextOf(List<RouteRealtimeBus> buses, {String? vehicleId}) {
    final wanted = normalizeBusVehicleId(vehicleId);
    ApproachingBus? next;
    for (final bus in buses) {
      final place = toLatLngIfValid(bus.lat, bus.lon);
      final age = DateTime.now().difference(bus.updatedAt ?? DateTime.now());
      if (place == null || age > _tooOld) continue;
      final onLine = line.project(place);
      final at = onLine.distanceAlongRouteMeters;
      if (onLine.distanceToRouteMeters > kBusSnapToRouteThresholdMeters ||
          at > stopAt + _reach) {
        continue;
      }
      final found = ApproachingBus._(
        id: bus.id,
        at: at < stopAt ? at : stopAt,
        stopsLeft: stops.where((stop) => stop.at > at + _reach).length,
      );
      if (wanted != null && normalizeBusVehicleId(bus.id) == wanted) {
        return found;
      }
      if (next == null || found.at > next.at) next = found;
    }
    return next;
  }

  /// A bus this close to a stop is at the stop.
  static const _reach = 35.0;

  /// By then it is somewhere else.
  static const _tooOld = Duration(minutes: 5);
}

class ApproachingBus {
  const ApproachingBus._({
    required this.id,
    required this.at,
    required this.stopsLeft,
  });

  final String id;

  /// How many metres along the line of its [StopApproach] it is.
  final double at;

  /// The stops it still has to go, with the one that is waited at.
  final int stopsLeft;
}
