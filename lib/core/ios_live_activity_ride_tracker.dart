import 'dart:math' as math;

import 'models.dart';

/// Returns whether a previously user-dismissed Live Activity should be allowed
/// to start again because the user switched routes, directions, or started a
/// new trip/destination session on the same route.
bool shouldResetLiveActivityDismissal({
  required int? activePathId,
  required int? activeRouteKey,
  required String? activeProviderName,
  required String? activeTripSessionId,
  required int pathId,
  required int routeKey,
  required String providerName,
  required String? tripSessionId,
}) {
  return activePathId != pathId ||
      activeRouteKey != routeKey ||
      activeProviderName != providerName ||
      activeTripSessionId != tripSessionId;
}

/// Computes 1-based onboard progress `(progressValue, progressTotal)` from the
/// boarding stop to the destination stop so the progress bar starts near 0%
/// right after boarding instead of reflecting the entire bus route from stop 0.
({int progressValue, int progressTotal}) computeOnboardJourneyProgress({
  required int boardingIndex,
  required int nearestIndex,
  required int destinationIndex,
}) {
  final safeDestination = math.max(destinationIndex, 0);
  final journeyStart = math.min(math.max(boardingIndex, 0), safeDestination);
  final journeyPointCount = math.max(safeDestination - journeyStart + 1, 1);
  final currentProgress = (nearestIndex - journeyStart + 1).clamp(
    1,
    journeyPointCount,
  );
  return (
    progressValue: currentProgress,
    progressTotal: journeyPointCount,
  );
}

/// Returns whether a bus is actually at or arriving at [stop].
///
/// Unlike checking `stop.etas.any((e) => e.vehicleId != null)` — which matches
/// every downstream stop that merely has an upcoming ETA for that bus — this
/// only counts stops with a live bus present or an imminent/arriving ETA.
bool isLiveActivityBusAtStop(StopInfo stop, {DateTime? now}) {
  if (isStopRealtimeStale(stop, now: now)) return false;
  if (stop.buses.isNotEmpty) {
    return true;
  }

  final message = stop.msg?.trim() ?? '';
  if (message.contains('進站') || message.contains('到站')) {
    return true;
  }

  final seconds = effectiveStopEtaSeconds(stop, now: now);
  if (seconds != null && seconds <= 0) {
    return true;
  }

  for (final eta in stop.etas) {
    if (eta.isArriving) {
      return true;
    }
    final etaMsg = eta.msg?.trim() ?? '';
    if (etaMsg.contains('進站') || etaMsg.contains('到站')) {
      return true;
    }
    if (eta.sec != null && eta.sec! <= 0) {
      return true;
    }
  }

  return false;
}

/// Finds the closest bus stop index to [targetIndex], preferring the nearest
/// bus at or behind [targetIndex]. Pass [allowAhead] as false when looking
/// for a bus that can still serve the boarding stop.
int? findClosestLiveActivityBusIndex(
  List<StopInfo> stops,
  int targetIndex, {
  bool allowAhead = true,
  DateTime? now,
}) {
  final busIndexes = <int>[];
  for (var index = 0; index < stops.length; index++) {
    if (isLiveActivityBusAtStop(stops[index], now: now)) {
      busIndexes.add(index);
    }
  }
  if (busIndexes.isEmpty) {
    return null;
  }

  final behindOrAtTarget = busIndexes.where((index) => index <= targetIndex);
  if (behindOrAtTarget.isNotEmpty) {
    return behindOrAtTarget.reduce(math.max);
  }
  return allowAhead ? busIndexes.reduce(math.min) : null;
}

/// Finds the current stop index for [vehicleId].
///
/// Authoritative `stop.buses` entries take priority over `stop.etas`, and
/// `stop.etas` is only used as a fallback when that vehicle is actually
/// arriving at the stop (<= 60s or marked arriving) so distant downstream
/// stops are never mistaken for the bus's current position.
int? findLiveActivityStopIndexForVehicleId(
  List<StopInfo> stops,
  String? vehicleId,
) {
  final normalizedVehicleId = normalizeBusVehicleId(vehicleId);
  if (normalizedVehicleId == null) {
    return null;
  }

  for (var index = stops.length - 1; index >= 0; index--) {
    final stop = stops[index];
    if (isStopRealtimeStale(stop)) continue;
    if (stop.buses.any(
      (vehicle) => normalizeBusVehicleId(vehicle.id) == normalizedVehicleId,
    )) {
      return index;
    }
  }

  for (var index = 0; index < stops.length; index++) {
    final stop = stops[index];
    if (isStopRealtimeStale(stop)) continue;
    final isArrivingHere = stop.etas.any((eta) {
      if (normalizeBusVehicleId(eta.vehicleId) != normalizedVehicleId) {
        return false;
      }
      final etaMsg = eta.msg?.trim() ?? '';
      return eta.isArriving ||
          (eta.sec != null && eta.sec! <= 60) ||
          etaMsg.contains('進站') ||
          etaMsg.contains('到站');
    });
    if (isArrivingHere) {
      return index;
    }
  }

  return null;
}

/// Picks a vehicle ID for [stop], preferring live vehicles over predictions.
String? resolveLiveActivityVehicleIdForStop(StopInfo stop) {
  if (isStopRealtimeStale(stop)) return null;
  for (final vehicle in stop.buses) {
    final vehicleId = normalizeBusVehicleId(vehicle.id);
    if (vehicleId != null) {
      return vehicleId;
    }
  }
  for (final eta in stop.etas) {
    final vehicleId = normalizeBusVehicleId(eta.vehicleId);
    if (vehicleId != null) {
      return vehicleId;
    }
  }
  return null;
}

typedef _LocationFix = ({
  double latitude,
  double longitude,
  double? accuracy,
  DateTime at,
});

/// Stateful boarding & ride tracker for iOS Live Activities.
///
/// Kept free of Flutter/Geolocator widget types so boarding transitions,
/// GPS/feed lag tolerance, and state preservation can be unit-tested directly.
class IosLiveActivityRideTracker {
  static const double _nearBoardingStopRadiusMeters = 180.0;
  static const double _vehiclePaceSpeedMetersPerSecond = 3.5;
  static const double _maxPlausibleBusSpeedMetersPerSecond = 45.0;
  static const double _minFallbackMovementMeters = 30.0;
  static const double _maxFallbackHorizontalAccuracyMeters = 50.0;
  static const double _maxQuietAnchorSeconds = 12.0;
  static const Duration _maxFixGap = Duration(seconds: 60);
  static const Duration _boardingWindowDuration = Duration(minutes: 2);

  bool boardingWindowOpen = false;
  DateTime? boardingWindowOpenedAt;
  int? boardingWindowAnchorIndex;
  String? boardingWindowCandidateVehicleId;

  bool rideConfirmed = false;
  String? _ridingVehicleId;
  String? get ridingVehicleId => _ridingVehicleId;
  int? _boardedStopIndex;
  int? get boardedStopIndex => _boardedStopIndex;

  int? lastNearestStopIndex;
  int? lastBusIndexNearUser;
  String? _lastBusVehicleIdNearUser;
  DateTime? _lastObservationAt;
  _LocationFix? _lastFix;
  _LocationFix? _movementAnchor;

  void reset() {
    _closeBoardingWindow();
    rideConfirmed = false;
    _ridingVehicleId = null;
    _boardedStopIndex = null;
    lastNearestStopIndex = null;
    lastBusIndexNearUser = null;
    _lastBusVehicleIdNearUser = null;
    _lastObservationAt = null;
    _lastFix = null;
    _movementAnchor = null;
  }

  void _closeBoardingWindow() {
    boardingWindowOpen = false;
    boardingWindowOpenedAt = null;
    boardingWindowAnchorIndex = null;
    boardingWindowCandidateVehicleId = null;
  }

  bool update({
    required int nearestIndex,
    required int boardingIndex,
    required int? busStopsUntilBoarding,
    required bool isBoardingEtaImmediate,
    required double? boardingDistanceMeters,
    required int? busIndexNearUser,
    required String? busVehicleIdNearUser,
    double? userSpeedMetersPerSecond,
    double? userLatitude,
    double? userLongitude,
    double? userHorizontalAccuracyMeters,
    DateTime? userLocationTimestamp,
    DateTime? now,
  }) {
    final clock = now ?? DateTime.now();
    final effectiveSpeed = _resolveEffectiveSpeed(
      reportedSpeedMetersPerSecond: userSpeedMetersPerSecond,
      latitude: userLatitude,
      longitude: userLongitude,
      horizontalAccuracyMeters: userHorizontalAccuracyMeters,
      locationTimestamp: userLocationTimestamp,
      clock: clock,
    );
    final normalizedBusVehicleId = normalizeBusVehicleId(busVehicleIdNearUser);
    final busRightNearUser =
        busIndexNearUser != null &&
        (nearestIndex - busIndexNearUser).abs() <= 1;
    final busCanStillReachUser =
        busRightNearUser && busIndexNearUser <= nearestIndex;

    if (rideConfirmed) {
      lastNearestStopIndex = nearestIndex;
      lastBusIndexNearUser = busIndexNearUser;
      if (ridingVehicleId == null &&
          busCanStillReachUser &&
          normalizedBusVehicleId != null) {
        _ridingVehicleId = normalizedBusVehicleId;
      }
      return true;
    }

    final openedAt = boardingWindowOpenedAt;
    if (openedAt != null &&
        clock.difference(openedAt) >= _boardingWindowDuration) {
      _closeBoardingWindow();
    }

    final userNearBoardingStop =
        (boardingDistanceMeters != null &&
            boardingDistanceMeters <= _nearBoardingStopRadiusMeters) ||
        nearestIndex == boardingIndex;
    final busNearBoardingStop =
        (busStopsUntilBoarding != null && busStopsUntilBoarding <= 1) ||
        isBoardingEtaImmediate;

    if ((userNearBoardingStop && busNearBoardingStop) || busCanStillReachUser) {
      if (!boardingWindowOpen) {
        boardingWindowOpen = true;
        boardingWindowOpenedAt = clock;
        boardingWindowAnchorIndex = nearestIndex;
      }
      if (busCanStillReachUser && nearestIndex == boardingWindowAnchorIndex) {
        boardingWindowCandidateVehicleId ??= normalizedBusVehicleId;
      }
    }

    final previousNearest = lastNearestStopIndex;
    final previousBusIndex = lastBusIndexNearUser;
    final previousBusVehicleId = _lastBusVehicleIdNearUser;
    final previousObservationAt = _lastObservationAt;
    lastNearestStopIndex = nearestIndex;
    lastBusIndexNearUser = busIndexNearUser;
    _lastBusVehicleIdNearUser = normalizedBusVehicleId;
    _lastObservationAt = clock;

    final anchorIndex = boardingWindowAnchorIndex;
    final advancedFromAnchor =
        anchorIndex != null && nearestIndex > anchorIndex;
    final movedForwardFromPrevious =
        previousNearest != null && nearestIndex > previousNearest;
    final busCoMovedForward =
        previousObservationAt != null &&
        clock.difference(previousObservationAt) < _boardingWindowDuration &&
        normalizedBusVehicleId != null &&
        normalizedBusVehicleId == previousBusVehicleId &&
        previousBusIndex != null &&
        busIndexNearUser != null &&
        busIndexNearUser > previousBusIndex;
    final movingAtBusPace =
        effectiveSpeed != null &&
        effectiveSpeed >= _vehiclePaceSpeedMetersPerSecond;

    // A known bus can remain one stop behind in the feed while the phone
    // moves ahead. Use this only when no GPS fix was supplied; a fix with
    // rejected or insufficient movement is not evidence that the rider boarded.
    final candidateVehicleId = boardingWindowCandidateVehicleId;
    final reportsDelayedBus =
        effectiveSpeed == null &&
        userLatitude == null &&
        userLongitude == null &&
        busRightNearUser &&
        candidateVehicleId != null &&
        candidateVehicleId == normalizedBusVehicleId;
    final confirmedFromCoMovement =
        movedForwardFromPrevious && busRightNearUser && busCoMovedForward;

    if (boardingWindowOpen &&
        advancedFromAnchor &&
        (movingAtBusPace || reportsDelayedBus || confirmedFromCoMovement)) {
      rideConfirmed = true;
      _boardedStopIndex = boardingWindowAnchorIndex ?? boardingIndex;
      _ridingVehicleId = confirmedFromCoMovement
          ? normalizedBusVehicleId
          : candidateVehicleId ??
                (busCanStillReachUser ? normalizedBusVehicleId : null);
    }

    return rideConfirmed;
  }

  double? _resolveEffectiveSpeed({
    required double? reportedSpeedMetersPerSecond,
    required double? latitude,
    required double? longitude,
    required double? horizontalAccuracyMeters,
    required DateTime? locationTimestamp,
    required DateTime clock,
  }) {
    double? fallbackSpeed;
    final accuracyAcceptable =
        horizontalAccuracyMeters == null ||
        (horizontalAccuracyMeters.isFinite &&
            horizontalAccuracyMeters >= 0 &&
            horizontalAccuracyMeters <= _maxFallbackHorizontalAccuracyMeters);

    if (latitude != null && longitude != null && accuracyAcceptable) {
      final sampleAt = locationTimestamp ?? clock;
      final last = _lastFix;
      if (last != null &&
          (!sampleAt.isAfter(last.at) ||
              (locationTimestamp == null &&
                  last.latitude == latitude &&
                  last.longitude == longitude))) {
        // Replaying cached coordinates must not replay their reported speed.
        return null;
      }

      // A single jump can look plausible when averaged over a long track.
      // Ignore it without replacing either of the last trustworthy samples.
      final gap = last == null ? null : sampleAt.difference(last.at);
      if (last != null && gap != null && gap <= _maxFixGap) {
        final segment = _haversineMeters(
          last.latitude,
          last.longitude,
          latitude,
          longitude,
        );
        final uncertainty =
            (last.accuracy ?? 0.0) + (horizontalAccuracyMeters ?? 0.0);
        final maxTravel =
            _maxPlausibleBusSpeedMetersPerSecond * gap.inMilliseconds / 1000;
        if (segment > maxTravel + uncertainty &&
            segment >= _minFallbackMovementMeters) {
          return null;
        }
      }

      final fix = (
        latitude: latitude,
        longitude: longitude,
        accuracy: horizontalAccuracyMeters,
        at: sampleAt,
      );
      _lastFix = fix;
      final anchor = _movementAnchor;
      // Expire a gap between fresh fixes, not the entire continuous track:
      // at 4 m/s with two 20 m accuracy radii we need at least 80 seconds.
      if (anchor == null ||
          gap == null ||
          gap > _maxFixGap ||
          sampleAt.difference(anchor.at) >= _boardingWindowDuration) {
        _movementAnchor = fix;
      } else {
        final dtSec = sampleAt.difference(anchor.at).inMilliseconds / 1000.0;
        if (dtSec >= 2.0) {
          final dist = _haversineMeters(
            anchor.latitude,
            anchor.longitude,
            latitude,
            longitude,
          );
          final uncertaintyMeters =
              (horizontalAccuracyMeters ?? 0.0) + (anchor.accuracy ?? 0.0);
          final requiredDistance = math.max(
            _minFallbackMovementMeters,
            uncertaintyMeters,
          );
          final observedSpeed = dist / dtSec;
          final implausible =
              observedSpeed > _maxPlausibleBusSpeedMetersPerSecond;
          if (dist >= requiredDistance && !implausible) {
            fallbackSpeed = math.max(0.0, dist - uncertaintyMeters) / dtSec;
          }
          // Refresh quiet anchors so waiting does not dilute a departure.
          if ((fallbackSpeed ?? 0) >= _vehiclePaceSpeedMetersPerSecond ||
              (dist >= requiredDistance && implausible) ||
              (dtSec >= _maxQuietAnchorSeconds &&
                  observedSpeed < _vehiclePaceSpeedMetersPerSecond)) {
            _movementAnchor = fix;
          }
        }
      }
    }

    if (reportedSpeedMetersPerSecond != null &&
        reportedSpeedMetersPerSecond >= 0) {
      return reportedSpeedMetersPerSecond;
    }
    return fallbackSpeed;
  }

  static double _haversineMeters(
    double lat1,
    double lon1,
    double lat2,
    double lon2,
  ) {
    const earthRadiusMeters = 6371000.0;
    final dLat = (lat2 - lat1) * math.pi / 180.0;
    final dLon = (lon2 - lon1) * math.pi / 180.0;
    final sinHalfLat = math.sin(dLat / 2.0);
    final sinHalfLon = math.sin(dLon / 2.0);
    final a =
        sinHalfLat * sinHalfLat +
        math.cos(lat1 * math.pi / 180.0) *
            math.cos(lat2 * math.pi / 180.0) *
            sinHalfLon *
            sinHalfLon;
    final c = 2.0 * math.atan2(math.sqrt(a), math.sqrt(1.0 - a));
    return earthRadiusMeters * c;
  }
}
