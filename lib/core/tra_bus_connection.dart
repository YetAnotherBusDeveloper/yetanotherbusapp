import 'bus_repository.dart';
import 'models.dart';
import 'transit_repository.dart';

const traConnectionLimit = 25;
const traConnectionRadius = 500.0;
const traConnectionLifetime = Duration(seconds: 45);
const _horizon = Duration(hours: 1);
const _taiwanOffset = Duration(hours: 8);

final _clockFormat = RegExp(r'^([01]?\d|2[0-7]):([0-5]\d)(?::([0-5]\d))?$');

/// Taiwan calendar fields carried in UTC, independent of device-local DST.
/// Compare only with [parseTraWallClock], not absolute bus timestamps.
DateTime traWallClock(DateTime instant) => instant.toUtc().add(_taiwanOffset);

/// A service-day clock in the same wall-clock calendar as [traWallClock].
DateTime? parseTraWallClock(String value, DateTime day) {
  final match = _clockFormat.firstMatch(value.trim());
  if (match == null) return null;
  return DateTime.utc(
    day.year,
    day.month,
    day.day,
    int.parse(match[1]!),
    int.parse(match[2]!),
    int.parse(match[3] ?? '0'),
  );
}

/// Timetable clocks have no zone. Keep the transfer arithmetic on the same
/// absolute clock as the bus feed even when the device is abroad.
DateTime? traScheduledArrival(TraOdTrain train, DateTime serviceDate) {
  final departure = parseTraWallClock(train.originDeparture, serviceDate);
  var arrival = parseTraWallClock(train.destArrival, serviceDate);
  if (arrival == null || departure == null) return null;
  if (arrival.isBefore(departure)) {
    arrival = arrival.add(const Duration(days: 1));
  }
  if (!arrival.isAfter(departure) ||
      arrival.difference(departure).inHours >= 24) {
    return null;
  }
  return arrival.subtract(_taiwanOffset);
}

bool canCheckTraConnection(DateTime? scheduled, DateTime now) =>
    scheduled != null && scheduled.difference(now).abs() <= _horizon;

typedef TraArrival = ({DateTime at, int? delayMinutes});

/// Only the receiving station can update the selected train's arrival. A
/// positive delay is evidence, not a promise; BusAPI also emits zero when the
/// upstream delay is missing. No board entry means a timetable scenario only.
/// An entry for the same number but conflicting identity is never used.
TraArrival? traArrivalForConnection({
  required TraOdTrain train,
  required RailStation destination,
  required DateTime scheduled,
  required List<TraLiveBoardEntry> board,
  required DateTime now,
}) {
  if (!canCheckTraConnection(scheduled, now) ||
      train.trainNo.trim().isEmpty ||
      destination.stationId.trim().isEmpty) {
    return null;
  }
  final matches = board.where((entry) => entry.trainNo == train.trainNo);
  int? delay;
  if (matches.isNotEmpty) {
    if (matches.length != 1) return null;
    final entry = matches.single;
    final local = traWallClock(scheduled);
    final clock = parseTraWallClock(entry.scheduledArrival, local);
    if (entry.stationId != destination.stationId ||
        entry.direction != train.direction ||
        entry.endStation.trim().isEmpty ||
        entry.endStation.trim() != train.endStation.trim() ||
        clock == null ||
        clock.hour != local.hour ||
        clock.minute != local.minute ||
        entry.delayMinutes < 0 ||
        entry.delayMinutes > 120) {
      return null;
    }
    if (entry.delayMinutes > 0) delay = entry.delayMinutes;
  }
  final at = scheduled.add(Duration(minutes: delay ?? 0));
  if (at.isBefore(now) || at.difference(now) > _horizon) return null;
  return (at: at, delayMinutes: delay);
}

class TraBusConnection {
  const TraBusConnection({
    required this.item,
    required this.arrival,
    required this.walkMinutes,
    required this.margin,
    required this.followingBus,
  });

  final NearbyStopResult item;
  final DateTime arrival;
  final int walkMinutes;
  final Duration margin;
  final bool followingBus;

  /// Prefer a useful margin over advising a sprint. Among equally practical
  /// options, show the first departure, not the largest wait.
  int get rank => margin.isNegative
      ? 2
      : margin.inMinutes < 2
      ? 1
      : 0;
}

bool isTraConnectionPoint(double lat, double lon) =>
    lat >= 21 && lat <= 26 && lon >= 119 && lon <= 123;

List<NearbyStopResult> traConnectionStops(
  Iterable<NearbyStopResult> nearby,
  BusProvider provider,
) {
  final seen = <(String, int, int)>{};
  return nearby
      .where((item) {
        final route = item.route;
        final stop = item.stop;
        return route.routeId.trim().isNotEmpty &&
            route.sourceProvider == provider.name &&
            route.routeKey == stop.routeKey &&
            route.sequence == stop.pathId &&
            isTraConnectionPoint(stop.lat, stop.lon) &&
            item.distanceMeters >= 0 &&
            item.distanceMeters <= traConnectionRadius &&
            seen.add((route.routeId, stop.pathId, stop.stopId));
      })
      .take(traConnectionLimit)
      .toList();
}

/// Compare the exact route / direction / stop in a single live batch with the
/// time a passenger could plausibly reach that platform. No device location
/// or network routing service is involved: 3 minutes to exit, then 1 m/s,
/// rounding the walk up to whole minutes. Distances are straight-line only.
List<TraBusConnection> traBusConnections({
  required DateTime trainArrival,
  required List<NearbyStopResult> stops,
  required BatchLiveStopMap live,
  required DateTime now,
}) {
  final results = <TraBusConnection>[];
  for (final item in stops) {
    final stop = item.stop;
    final data = live[item.route.routeId]?['${stop.pathId}:${stop.stopId}'];
    if (data == null ||
        data.etaSnapshot.state != EtaSnapshotState.normal ||
        data.msg?.trim().isNotEmpty == true) {
      continue;
    }
    // The repository may substitute *receipt time* for etaReferenceAt on
    // older servers; that is not proof that the upstream data is fresh.
    final updated = StopRouteObservation(
      routeId: item.route.routeId,
      updatedAt: data.t,
    ).observedAt(now: now);
    final observed = StopRouteObservation(
      routeId: item.route.routeId,
      etaReferenceAt: data.etaReferenceAt ?? data.t,
    ).observedAt(now: now);
    if (updated == null ||
        observed == null ||
        now.difference(updated) > maxRealtimeStopAge ||
        now.difference(observed) > maxRealtimeStopAge) {
      continue;
    }
    final first = data.sec;
    if (first == null || first < 0) continue;
    final seconds = <int>{};
    final primary = data.etas.where((e) => e.sec == first);
    if (first > 0 &&
        !data.buses.any((bus) => bus.carOnStop) &&
        (data.etas.isEmpty || primary.isNotEmpty) &&
        !primary.any((e) => !_usable(e)) &&
        !data.etas.any((e) => e.isArriving && e.sec == null)) {
      seconds.add(first);
    }
    // A bus already at the stop may have no countdown in its arriving
    // record and still appear again with a positive ETA in the same feed.
    final firstIds = {
      for (final eta in data.etas)
        if (eta.sec == first || eta.isArriving)
          normalizeBusVehicleId(eta.vehicleId),
      for (final bus in data.buses)
        if (bus.carOnStop) normalizeBusVehicleId(bus.id),
    };
    for (final eta in data.etas) {
      final sec = eta.sec;
      final id = normalizeBusVehicleId(eta.vehicleId);
      if (sec != null &&
          sec > first &&
          _usable(eta) &&
          id != null &&
          !firstIds.contains(id)) {
        seconds.add(sec);
      }
    }
    final walk = 3 + (item.distanceMeters / 60).ceil();
    final ready = (trainArrival.isBefore(now) ? now : trainArrival).add(
      Duration(minutes: walk),
    );
    // Apply the same preference within a platform as across platforms.
    // A very tight first connection must not hide a safer following bus.
    TraBusConnection? best;
    for (final sec in seconds) {
      if (sec > _horizon.inSeconds) continue;
      final arrival = observed.add(Duration(seconds: sec));
      if (!arrival.isAfter(now)) continue;
      final candidate = TraBusConnection(
        item: item,
        arrival: arrival,
        walkMinutes: walk,
        margin: arrival.difference(ready),
        followingBus: sec > first,
      );
      if (best == null || _compareConnections(candidate, best) < 0) {
        best = candidate;
      }
    }
    if (best != null) results.add(best);
  }
  return results..sort(_compareConnections);
}

int _compareConnections(TraBusConnection a, TraBusConnection b) {
  final byRank = a.rank.compareTo(b.rank);
  return byRank != 0 ? byRank : a.arrival.compareTo(b.arrival);
}

bool _usable(StopEta eta) =>
    !eta.estimated &&
    !eta.isArriving &&
    !isBackfillBusSource(eta.source) &&
    eta.msg?.trim().isNotEmpty != true;
