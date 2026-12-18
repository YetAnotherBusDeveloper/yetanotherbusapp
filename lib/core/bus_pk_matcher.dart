import 'dart:math' as math;

import 'last_bus_message.dart';
import 'models.dart';

enum BusPkStopMatchKind {
  exactStopId,
  exactName,
  baseName,
  nearbyDifferentName,
}

enum BusPkWinner { routeA, routeB, tie, none }

class BusPkSideEta {
  const BusPkSideEta({
    required this.etaSeconds,
    this.statusMessage,
  });

  /// Sorted ascending effective ETA values in seconds for upcoming buses.
  final List<int> etaSeconds;

  /// Fallback status text (e.g. "末班已過", "尚未發車") when no live ETA exists.
  final String? statusMessage;

  int? get soonestSeconds => etaSeconds.isEmpty ? null : etaSeconds.first;

  bool get hasLiveEta => etaSeconds.isNotEmpty;
}

class BusPkCommonStop {
  const BusPkCommonStop({
    required this.stopA,
    required this.stopB,
    required this.matchKind,
    required this.etaA,
    required this.etaB,
    required this.winner,
    this.distanceMeters,
  });

  final StopInfo stopA;
  final StopInfo stopB;
  final BusPkStopMatchKind matchKind;
  final double? distanceMeters;
  final BusPkSideEta etaA;
  final BusPkSideEta etaB;
  final BusPkWinner winner;

  bool get hasDifferentNames =>
      normalizeBusPkStopName(stopA.stopName) !=
      normalizeBusPkStopName(stopB.stopName);
}

class BusPkDirectionPair {
  const BusPkDirectionPair({
    required this.pathIdA,
    required this.pathIdB,
    required this.commonStopCount,
  });

  final int pathIdA;
  final int pathIdB;
  final int commonStopCount;
}

/// Maximum coordinate separation (meters) for matching stops with the same
/// or base-equivalent name. Prevents pairing unrelated same-named stops.
const double kBusPkSameNameMaxDistanceMeters = 150.0;

/// Maximum coordinate separation (meters) for matching co-located stops with
/// different names (e.g. "捷運西門站" vs "西門市場").
const double kBusPkNearbyDifferentNameMaxDistanceMeters = 80.0;

String normalizeBusPkStopName(String value) {
  return value
      .trim()
      .toLowerCase()
      .replaceAll('臺', '台')
      .replaceAll(RegExp(r'[\s\-_・·—]+'), '');
}

String stripBusPkStopNameParenthetical(String value) {
  final stripped = value.replaceAll(
    RegExp(r'[\(（\[【][^\)）\]】]*[\)）\]】]'),
    '',
  );
  return normalizeBusPkStopName(stripped);
}

bool hasValidStopCoordinates(StopInfo stop) {
  if (!stop.lat.isFinite || !stop.lon.isFinite) {
    return false;
  }
  if (stop.lat == 0 && stop.lon == 0) {
    return false;
  }
  return stop.lat >= -90 &&
      stop.lat <= 90 &&
      stop.lon >= -180 &&
      stop.lon <= 180;
}

double busPkDistanceMeters(
  double lat1,
  double lon1,
  double lat2,
  double lon2,
) {
  const earthRadiusMeters = 6378137.0;
  final dLat = (lat2 - lat1) * math.pi / 180;
  final dLon = (lon2 - lon1) * math.pi / 180;
  final a =
      math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(lat1 * math.pi / 180) *
          math.cos(lat2 * math.pi / 180) *
          math.sin(dLon / 2) *
          math.sin(dLon / 2);
  final c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  return earthRadiusMeters * c;
}

BusPkSideEta extractBusPkSideEta(StopInfo stop, {DateTime? now}) {
  final clock = now ?? DateTime.now();
  final byVehicle = <String, int>{};
  final anonymousSeconds = <int>{};

  for (final eta in stop.etas) {
    final effective = _effectiveSingleEtaSeconds(
      eta.sec ?? (eta.isArriving ? 0 : null),
      eta.updatedAt ?? stop.t,
      eta.etaReferenceAt ?? stop.etaReferenceAt,
      clock,
    );
    if (effective == null) {
      continue;
    }
    final vehicleKey = normalizeBusVehicleId(eta.vehicleId);
    if (vehicleKey != null) {
      final existing = byVehicle[vehicleKey];
      if (existing == null || effective < existing) {
        byVehicle[vehicleKey] = effective;
      }
    } else {
      anonymousSeconds.add(effective);
    }
  }

  final seconds = <int>[...byVehicle.values, ...anonymousSeconds]..sort();

  if (seconds.isEmpty) {
    final fallback = effectiveStopEtaSeconds(stop, now: clock);
    if (fallback != null) {
      seconds.add(fallback);
    }
  }

  final message = stop.msg?.trim();
  return BusPkSideEta(
    etaSeconds: List.unmodifiable(seconds),
    statusMessage: (message != null && message.isNotEmpty) ? message : null,
  );
}

// A status can also mean "arriving" or "data unavailable". Only an
// explicit non-live status lets a known ETA win without a second ETA.
bool _isExplicitlyNonLive(String? message) {
  if (isLastBusMessage(message)) return true;
  return switch (message?.trim().toLowerCase()) {
    '尚未發車' ||
    '未發車' ||
    '今日未營運' ||
    '交管不停靠' ||
    'not departed' ||
    'last bus departed' => true,
    _ => false,
  };
}

BusPkWinner determineBusPkWinner(BusPkSideEta etaA, BusPkSideEta etaB) {
  final soonestA = etaA.soonestSeconds;
  final soonestB = etaB.soonestSeconds;

  if (soonestA == null && soonestB == null) {
    return BusPkWinner.none;
  }
  if (soonestA != null && soonestB == null) {
    return _isExplicitlyNonLive(etaB.statusMessage)
        ? BusPkWinner.routeA
        : BusPkWinner.none;
  }
  if (soonestA == null && soonestB != null) {
    return _isExplicitlyNonLive(etaA.statusMessage)
        ? BusPkWinner.routeB
        : BusPkWinner.none;
  }

  final clampedA = math.max(0, soonestA!);
  final clampedB = math.max(0, soonestB!);
  if (clampedA < clampedB) {
    return BusPkWinner.routeA;
  }
  if (clampedB < clampedA) {
    return BusPkWinner.routeB;
  }
  return BusPkWinner.tie;
}

/// Finds common stops between two directed stop lists using tiered matching:
/// 1. Exact `rawStopId` within the same provider
/// 2. Exact normalized name (+ coordinate proximity across providers, or when available)
/// 3. Base name without parentheticals + coordinate proximity
/// 4. Close coordinate proximity (co-located stops with different names)
List<BusPkCommonStop> matchCommonStops(
  List<StopInfo> stopsA,
  List<StopInfo> stopsB, {
  DateTime? now,
  bool sameStopIdNamespace = true,
  double sameNameMaxDistanceMeters = kBusPkSameNameMaxDistanceMeters,
  double nearbyDifferentNameMaxDistanceMeters =
      kBusPkNearbyDifferentNameMaxDistanceMeters,
}) {
  if (stopsA.isEmpty || stopsB.isEmpty) {
    return const <BusPkCommonStop>[];
  }

  final candidates = <_StopPairCandidate>[];

  for (var i = 0; i < stopsA.length; i++) {
    final a = stopsA[i];
    final rawIdA = a.rawStopId?.trim() ?? '';
    final normA = normalizeBusPkStopName(a.stopName);
    final baseA = stripBusPkStopNameParenthetical(a.stopName);
    final hasCoordsA = hasValidStopCoordinates(a);

    for (var j = 0; j < stopsB.length; j++) {
      final b = stopsB[j];
      final rawIdB = b.rawStopId?.trim() ?? '';
      final hasCoordsB = hasValidStopCoordinates(b);
      final distance = (hasCoordsA && hasCoordsB)
          ? busPkDistanceMeters(a.lat, a.lon, b.lat, b.lon)
          : null;

      if (sameStopIdNamespace && rawIdA.isNotEmpty && rawIdA == rawIdB) {
        candidates.add(
          _StopPairCandidate(
            indexA: i,
            indexB: j,
            matchKind: BusPkStopMatchKind.exactStopId,
            distanceMeters: distance,
          ),
        );
        continue;
      }

      final normB = normalizeBusPkStopName(b.stopName);
      if (normA.isNotEmpty && normA == normB) {
        if (distance == null
            ? sameStopIdNamespace
            : distance <= sameNameMaxDistanceMeters) {
          candidates.add(
            _StopPairCandidate(
              indexA: i,
              indexB: j,
              matchKind: BusPkStopMatchKind.exactName,
              distanceMeters: distance,
            ),
          );
          continue;
        }
      }

      final baseB = stripBusPkStopNameParenthetical(b.stopName);
      if (baseA.length >= 2 &&
          baseA == baseB &&
          distance != null &&
          distance <= sameNameMaxDistanceMeters) {
        candidates.add(
          _StopPairCandidate(
            indexA: i,
            indexB: j,
            matchKind: BusPkStopMatchKind.baseName,
            distanceMeters: distance,
          ),
        );
        continue;
      }

      if (distance != null &&
          distance <= nearbyDifferentNameMaxDistanceMeters) {
        candidates.add(
          _StopPairCandidate(
            indexA: i,
            indexB: j,
            matchKind: BusPkStopMatchKind.nearbyDifferentName,
            distanceMeters: distance,
          ),
        );
      }
    }
  }

  candidates.sort((left, right) {
    final tierCompare = left.matchKind.index.compareTo(right.matchKind.index);
    if (tierCompare != 0) {
      return tierCompare;
    }
    final distLeft = left.distanceMeters ?? double.infinity;
    final distRight = right.distanceMeters ?? double.infinity;
    final distCompare = distLeft.compareTo(distRight);
    if (distCompare != 0) {
      return distCompare;
    }
    final indexACompare = left.indexA.compareTo(right.indexA);
    if (indexACompare != 0) {
      return indexACompare;
    }
    return left.indexB.compareTo(right.indexB);
  });

  final usedA = <int>{};
  final usedB = <int>{};
  final matched = <BusPkCommonStop>[];

  for (final candidate in candidates) {
    if (usedA.contains(candidate.indexA) || usedB.contains(candidate.indexB)) {
      continue;
    }
    usedA.add(candidate.indexA);
    usedB.add(candidate.indexB);

    final stopA = stopsA[candidate.indexA];
    final stopB = stopsB[candidate.indexB];
    final etaA = extractBusPkSideEta(stopA, now: now);
    final etaB = extractBusPkSideEta(stopB, now: now);
    matched.add(
      BusPkCommonStop(
        stopA: stopA,
        stopB: stopB,
        matchKind: candidate.matchKind,
        distanceMeters: candidate.distanceMeters,
        etaA: etaA,
        etaB: etaB,
        winner: determineBusPkWinner(etaA, etaB),
      ),
    );
  }

  matched.sort((left, right) {
    final seqA = left.stopA.sequence.compareTo(right.stopA.sequence);
    if (seqA != 0) {
      return seqA;
    }
    return left.stopB.sequence.compareTo(right.stopB.sequence);
  });

  return List.unmodifiable(matched);
}

// Opposite directions can overlap by name and distance all along the same
// road. On equal counts, prefer shared poles over nearby ones; the matcher
// only awards exact IDs inside the same provider. Keep input order on a tie.
bool _hasBetterOverlap(
  List<BusPkCommonStop> candidate,
  List<BusPkCommonStop> current,
) {
  if (candidate.length != current.length) {
    return candidate.length > current.length;
  }
  int samePoles(List<BusPkCommonStop> matches) => matches
      .where((stop) => stop.matchKind == BusPkStopMatchKind.exactStopId)
      .length;
  return samePoles(candidate) > samePoles(current);
}

/// Finds the direction of [detailB] with the highest number of common stops
/// against [pathIdA] in [detailA]. Returns null if [detailB] has no paths.
int? bestMatchingPathIdForRouteB({
  required RouteDetailData detailA,
  required int pathIdA,
  required RouteDetailData detailB,
  bool sameStopIdNamespace = true,
}) {
  if (detailB.paths.isEmpty) {
    return null;
  }
  final stopsA = detailA.stopsByPath[pathIdA] ?? const <StopInfo>[];
  var bestPathId = detailB.paths.first.pathId;
  var bestStops = const <BusPkCommonStop>[];

  for (final pathB in detailB.paths) {
    final stopsB = detailB.stopsByPath[pathB.pathId] ?? const <StopInfo>[];
    final matches = matchCommonStops(
      stopsA,
      stopsB,
      sameStopIdNamespace: sameStopIdNamespace,
    );
    if (_hasBetterOverlap(matches, bestStops)) {
      bestStops = matches;
      bestPathId = pathB.pathId;
    }
  }
  return bestPathId;
}

/// Finds the direction pair `(pathIdA, pathIdB)` across all paths of both
/// routes that yields the most common stops.
BusPkDirectionPair? findBestCommonDirectionPair(
  RouteDetailData detailA,
  RouteDetailData detailB, {
  bool sameStopIdNamespace = true,
}) {
  BusPkDirectionPair? best;
  var bestStops = const <BusPkCommonStop>[];
  for (final pathA in detailA.paths) {
    final stopsA = detailA.stopsByPath[pathA.pathId] ?? const <StopInfo>[];
    for (final pathB in detailB.paths) {
      final stopsB = detailB.stopsByPath[pathB.pathId] ?? const <StopInfo>[];
      final matches = matchCommonStops(
        stopsA,
        stopsB,
        sameStopIdNamespace: sameStopIdNamespace,
      );
      if (_hasBetterOverlap(matches, bestStops)) {
        bestStops = matches;
        best = BusPkDirectionPair(
          pathIdA: pathA.pathId,
          pathIdB: pathB.pathId,
          commonStopCount: matches.length,
        );
      }
    }
  }
  return best;
}

class _StopPairCandidate {
  const _StopPairCandidate({
    required this.indexA,
    required this.indexB,
    required this.matchKind,
    this.distanceMeters,
  });

  final int indexA;
  final int indexB;
  final BusPkStopMatchKind matchKind;
  final double? distanceMeters;
}

int? _effectiveSingleEtaSeconds(
  int? seconds,
  String? updatedAtText,
  String? referenceAtText,
  DateTime now,
) {
  if (seconds == null || seconds <= 0) {
    return seconds;
  }
  final updatedAt =
      _parseTimestamp(referenceAtText, now) ??
      _parseTimestamp(updatedAtText, now);
  if (updatedAt == null) {
    return seconds;
  }
  final elapsedSeconds = now.difference(updatedAt).inSeconds;
  if (elapsedSeconds <= 0) {
    return seconds;
  }
  final effectiveElapsed = math.min(
    elapsedSeconds,
    maxRealtimeStopAge.inSeconds,
  );
  return math.max(0, seconds - effectiveElapsed);
}

DateTime? _parseTimestamp(String? value, DateTime now) {
  final text = value?.trim();
  if (text == null || text.isEmpty) {
    return null;
  }
  final numericValue = int.tryParse(text);
  DateTime? parsed;
  if (numericValue != null) {
    if (numericValue > 1000000000000) {
      parsed = DateTime.fromMillisecondsSinceEpoch(
        numericValue,
        isUtc: true,
      ).toLocal();
    } else if (numericValue > 1000000000) {
      parsed = DateTime.fromMillisecondsSinceEpoch(
        numericValue * 1000,
        isUtc: true,
      ).toLocal();
    }
  }
  parsed ??= DateTime.tryParse(text)?.toLocal();
  if (parsed == null || parsed.isAfter(now.add(const Duration(seconds: 15)))) {
    return null;
  }
  return parsed;
}
