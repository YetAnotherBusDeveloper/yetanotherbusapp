/// How the ETAs shown for a route compared with when its buses actually
/// arrived, as summarised by the server from the predictions it observed.
///
/// Served by `GET /api/v1/routes/{routeid}/eta-accuracy`:
///
/// ```json
/// {
///   "routeid": "TXG300",
///   "generated_at": 1795611231,
///   "window_days": 30,
///   "paths": [
///     {
///       "pathid": 1,
///       "arrivals": 412,
///       "bands": [
///         {"min_seconds": 60, "max_seconds": 180, "arrivals": 120,
///          "p10": -62, "p50": -29, "p90": 18}
///       ]
///     }
///   ]
/// }
/// ```
///
/// An error is actual arrival minus the arrival the shown ETA implied, in
/// seconds: positive means the bus came later than shown. A band holds the
/// predictions whose shown ETA was in `[min_seconds, max_seconds)`. Its
/// `arrivals` counts arrivals, not predictions: one bus is predicted many
/// times on its way to one stop, and counting each prediction would make a
/// few buses look like a lot of evidence. `pathid` is the same direction id as
/// the realtime endpoint's. A 404, or a 200 with no paths, means no data.
///
/// Every band has both bounds and a path's bands do not overlap. A band that
/// breaks either rule is left out, not guessed at: the server has to close
/// its last band (there is no "20 minutes and up") for it to be shown.
library;

import 'models.dart';

/// Below this many arrivals a band is shown as "not enough data".
const etaAccuracyMinArrivals = 30;

/// The shortest shown ETA a direction-level notice may be based on. Close to
/// the stop the rider is already there; the notice is for deciding when to
/// leave.
const etaAccuracyNoticeMinShownSeconds = 180;

/// A direction gets the "leave early" notice when, in some band, one bus in
/// ten came at least this much earlier than shown.
const etaAccuracyEarlyNoticeSeconds = 120;

/// A direction gets the "usually late" notice when, in some band, the typical
/// bus came at least this much later than shown.
const etaAccuracyLateNoticeSeconds = 120;

class EtaAccuracyBand {
  const EtaAccuracyBand({
    required this.minSeconds,
    required this.maxSeconds,
    required this.arrivals,
    required this.p10,
    required this.p50,
    required this.p90,
  });

  final int minSeconds;
  final int maxSeconds;
  final int arrivals;
  final int p10;
  final int p50;
  final int p90;

  bool get isReliable => arrivals >= etaAccuracyMinArrivals;

  bool contains(int shownSeconds) =>
      shownSeconds >= minSeconds && shownSeconds < maxSeconds;

  static EtaAccuracyBand? tryParse(Object? raw) {
    if (raw is! Map) {
      return null;
    }
    final minSeconds = _int(raw['min_seconds']);
    final maxSeconds = _int(raw['max_seconds']);
    final arrivals = _int(raw['arrivals']);
    final p10 = _int(raw['p10']);
    final p50 = _int(raw['p50']);
    final p90 = _int(raw['p90']);
    if (minSeconds == null ||
        maxSeconds == null ||
        arrivals == null ||
        p10 == null ||
        p50 == null ||
        p90 == null) {
      return null;
    }
    // Percentiles out of order or an empty band cannot be drawn honestly.
    if (minSeconds < 0 ||
        maxSeconds <= minSeconds ||
        arrivals < 0 ||
        p10 > p50 ||
        p50 > p90) {
      return null;
    }
    return EtaAccuracyBand(
      minSeconds: minSeconds,
      maxSeconds: maxSeconds,
      arrivals: arrivals,
      p10: p10,
      p50: p50,
      p90: p90,
    );
  }
}

enum EtaAccuracyNoticeKind { early, late }

/// What the route page tells a rider about a whole direction.
class EtaAccuracyNotice {
  const EtaAccuracyNotice({
    required this.kind,
    required this.minutes,
    required this.band,
  });

  final EtaAccuracyNoticeKind kind;

  /// How much earlier (for [EtaAccuracyNoticeKind.early]) or later the buses
  /// came, in whole minutes.
  final int minutes;

  /// The band the notice is based on.
  final EtaAccuracyBand band;
}

typedef EtaPlanningWindow = ({
  int arrivals,
  int medianSeconds,
  int readySeconds,
});

class PathEtaAccuracy {
  const PathEtaAccuracy({
    required this.pathId,
    required this.arrivals,
    required this.bands,
  });

  final int pathId;
  final int arrivals;

  /// Ordered by [EtaAccuracyBand.minSeconds], none overlapping.
  final List<EtaAccuracyBand> bands;

  bool get hasReliableBand => bands.any((band) => band.isReliable);

  EtaAccuracyBand? bandFor(int shownSeconds) {
    for (final band in bands) {
      if (band.contains(shownSeconds)) {
        return band;
      }
    }
    return null;
  }

  /// Match only the rider's actual direction and ETA band, never a fallback
  /// headline. The earlier tail is a planning margin, not a better live ETA.
  /// Even when most buses were late, never suggest arriving after the feed.
  EtaPlanningWindow? planningWindow(int? shownSeconds) {
    if (shownSeconds == null || shownSeconds < 60) return null;
    final current = bandFor(shownSeconds);
    if (current == null || !current.isReliable) return null;
    final median = shownSeconds + current.p50;
    if (median <= 0) return null;
    final ready = shownSeconds + current.p10;
    return (
      arrivals: current.arrivals,
      medianSeconds: median,
      readySeconds: ready.clamp(0, shownSeconds),
    );
  }

  /// The band to lead with for a stop now showing [shownSeconds]: the band
  /// that ETA is in when that band has enough data, otherwise the first
  /// reliable band a rider would plan with, otherwise any reliable band.
  EtaAccuracyBand? headlineBand(int? shownSeconds) {
    if (shownSeconds != null) {
      final current = bandFor(shownSeconds);
      if (current != null && current.isReliable) {
        return current;
      }
    }
    final reliable = bands.where((band) => band.isReliable);
    for (final band in reliable) {
      if (band.minSeconds >= etaAccuracyNoticeMinShownSeconds) {
        return band;
      }
    }
    return reliable.isEmpty ? null : reliable.first;
  }

  /// A notice for the whole direction, or null when its ETAs are close enough
  /// that saying something would only add noise. Early buses come first: a
  /// late bus costs a wait, an early one costs the bus.
  EtaAccuracyNotice? notice() {
    final usable = bands.where(
      (band) =>
          band.isReliable &&
          band.minSeconds >= etaAccuracyNoticeMinShownSeconds,
    );
    EtaAccuracyBand? earliest;
    EtaAccuracyBand? latest;
    for (final band in usable) {
      if (earliest == null || band.p10 < earliest.p10) {
        earliest = band;
      }
      if (latest == null || band.p50 > latest.p50) {
        latest = band;
      }
    }
    if (earliest != null && earliest.p10 <= -etaAccuracyEarlyNoticeSeconds) {
      return EtaAccuracyNotice(
        kind: EtaAccuracyNoticeKind.early,
        minutes: (-earliest.p10 / 60).round(),
        band: earliest,
      );
    }
    if (latest != null && latest.p50 >= etaAccuracyLateNoticeSeconds) {
      return EtaAccuracyNotice(
        kind: EtaAccuracyNoticeKind.late,
        minutes: (latest.p50 / 60).round(),
        band: latest,
      );
    }
    return null;
  }

  static PathEtaAccuracy? tryParse(Object? raw) {
    if (raw is! Map) {
      return null;
    }
    final pathId = _int(raw['pathid']);
    if (pathId == null) {
      return null;
    }
    final rawBands = raw['bands'];
    final bands = <EtaAccuracyBand>[
      if (rawBands is List)
        for (final rawBand in rawBands) ?EtaAccuracyBand.tryParse(rawBand),
    ]..sort((a, b) => a.minSeconds.compareTo(b.minSeconds));
    // Overlapping bands would put one shown ETA in two rows.
    final distinct = <EtaAccuracyBand>[];
    for (final band in bands) {
      if (distinct.isEmpty || band.minSeconds >= distinct.last.maxSeconds) {
        distinct.add(band);
      }
    }
    if (distinct.isEmpty) {
      return null;
    }
    return PathEtaAccuracy(
      pathId: pathId,
      arrivals:
          _int(raw['arrivals']) ??
          distinct.fold<int>(0, (sum, band) => sum + band.arrivals),
      bands: List.unmodifiable(distinct),
    );
  }
}

class RouteEtaAccuracy {
  const RouteEtaAccuracy({
    required this.routeId,
    required this.windowDays,
    required this.paths,
    this.generatedAt,
  });

  final String routeId;
  final int windowDays;
  final DateTime? generatedAt;
  final List<PathEtaAccuracy> paths;

  PathEtaAccuracy? pathFor(int pathId) {
    for (final path in paths) {
      if (path.pathId == pathId) {
        return path;
      }
    }
    return null;
  }

  /// The direction's data when it has at least one band worth showing.
  PathEtaAccuracy? reliablePathFor(int pathId) {
    final path = pathFor(pathId);
    return path != null && path.hasReliableBand ? path : null;
  }

  /// Null when the payload holds nothing usable.
  static RouteEtaAccuracy? tryParse(Object? raw, {required String routeId}) {
    if (raw is! Map) {
      return null;
    }
    final rawPaths = raw['paths'];
    final paths = <PathEtaAccuracy>[
      if (rawPaths is List)
        for (final rawPath in rawPaths) ?PathEtaAccuracy.tryParse(rawPath),
    ];
    if (paths.isEmpty) {
      return null;
    }
    final generatedAt = _int(raw['generated_at']);
    return RouteEtaAccuracy(
      routeId: (raw['routeid'] as Object?)?.toString() ?? routeId,
      windowDays: _int(raw['window_days']) ?? 30,
      generatedAt: generatedAt == null || generatedAt <= 0
          ? null
          : DateTime.fromMillisecondsSinceEpoch(
              generatedAt * 1000,
              isUtc: true,
            ).toLocal(),
      paths: List.unmodifiable(paths),
    );
  }
}

/// What asking the server for a route's accuracy came to. Not `answered`
/// means the request failed: that says nothing about the route, and asking
/// again later is worthwhile. Answered without an `accuracy` means the server
/// has no data for the route.
typedef RouteEtaAccuracyAnswer = ({RouteEtaAccuracy? accuracy, bool answered});

/// The ETA in seconds that [routeId] itself shows for [stop] now, or null
/// when it shows a message, nothing, a bus at the stop, or data too old to
/// count down.
///
/// A stop shared by a route family shows the soonest estimate of them all,
/// which may be another route's bus. Accuracy is per route, so only what
/// [routeId] observed counts there.
int? etaAccuracyShownSeconds(
  StopInfo stop, {
  required String routeId,
  DateTime? now,
}) {
  var own = stop;
  if (stop.routeObservations.isNotEmpty) {
    StopRouteObservation? observation;
    for (final candidate in stop.routeObservations) {
      if (candidate.routeId == routeId) {
        observation = candidate;
        break;
      }
    }
    if (observation == null ||
        observation.isArriving ||
        observation.carOnStop) {
      return null;
    }
    own = StopInfo(
      routeKey: stop.routeKey,
      pathId: stop.pathId,
      stopId: stop.stopId,
      stopName: stop.stopName,
      sequence: stop.sequence,
      lon: stop.lon,
      lat: stop.lat,
      sec: observation.sec,
      msg: observation.msg,
      t: observation.updatedAt,
      etaReferenceAt: observation.etaReferenceAt,
      etaReferenceIsReceipt: observation.etaReferenceIsReceipt,
      etaSnapshot: observation.etaSnapshot,
    );
  }
  final clock = now ?? DateTime.now();
  final observed = stopRealtimeObservedAt(own, now: clock, requireSource: true);
  if (own.msg?.trim().isNotEmpty == true ||
      own.buses.any((bus) => bus.carOnStop) ||
      observed == null ||
      clock.difference(observed) > maxRealtimeStopAge ||
      isStopRealtimeStale(own, now: clock) ||
      stop.etas.any(
        (eta) =>
            (eta.routeIds.isEmpty || eta.routeIds.contains(routeId)) &&
            (eta.isArriving ||
                (eta.sec == own.sec &&
                    (eta.estimated ||
                        eta.msg?.trim().isNotEmpty == true ||
                        isBackfillBusSource(eta.source)))),
      )) {
    return null;
  }
  final seconds = effectiveStopEtaSeconds(own, now: clock);
  return seconds != null && seconds > 0 ? seconds : null;
}

/// A movement in the prediction for the same bus, not the ordinary countdown.
/// This deliberately needs no historical dataset, storage or additional API
/// calls. The caller scopes consecutive observations to one route and stop.
int? etaRevisionMinutes(StopInfo previous, StopInfo current, {DateTime? now}) {
  final clock = now ?? DateTime.now();
  if (previous.routeKey != current.routeKey ||
      previous.pathId != current.pathId ||
      previous.stopId != current.stopId) {
    return null;
  }

  ({String plate, String source, DateTime updated, DateTime arrival})? read(
    StopInfo stop,
  ) {
    final seconds = stop.sec;
    if (seconds == null ||
        seconds <= 0 ||
        stop.msg?.trim().isNotEmpty == true ||
        stop.routeObservations.isNotEmpty ||
        stop.buses.any((bus) => bus.carOnStop) ||
        stop.etas.any((eta) => eta.isArriving) ||
        stop.t == null ||
        isStopRealtimeStale(stop, now: clock)) {
      return null;
    }
    final updated = StopRouteObservation(
      routeId: '',
      updatedAt: stop.t,
    ).observedAt(now: clock);
    final observed = stopRealtimeObservedAt(stop, now: clock);
    if (updated == null ||
        observed == null ||
        clock.difference(observed) > maxRealtimeStopAge) {
      return null;
    }
    final matching = stop.etas.where((eta) => eta.sec == seconds);
    if (matching.length != 1) return null;
    final eta = matching.single;
    final plate = normalizeBusVehicleId(eta.vehicleId);
    if (plate == null ||
        eta.estimated ||
        eta.msg?.trim().isNotEmpty == true ||
        isBackfillBusSource(eta.source)) {
      return null;
    }
    final arrival = observed.add(Duration(seconds: seconds));
    if (!arrival.isAfter(clock)) return null;
    return (
      plate: plate,
      source: eta.source,
      updated: updated,
      arrival: arrival,
    );
  }

  final before = read(previous);
  final after = read(current);
  if (before == null ||
      after == null ||
      after.plate != before.plate ||
      after.source != before.source ||
      !after.updated.isAfter(before.updated)) {
    return null;
  }
  final delta = after.arrival.difference(before.arrival).inSeconds;
  return delta.abs() < 120 ? null : (delta / 60).round();
}

int? _int(Object? value) {
  if (value is int) {
    return value;
  }
  if (value is num && value.isFinite) {
    return value.round();
  }
  if (value is String) {
    return num.tryParse(value.trim())?.round();
  }
  return null;
}
