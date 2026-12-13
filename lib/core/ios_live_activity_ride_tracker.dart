import 'dart:math' as math;

import 'models.dart';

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

/// Stateful boarding & ride tracker for iOS Live Activities.
///
/// Kept free of Flutter/Geolocator widget types so boarding transitions,
/// GPS/feed lag tolerance, and state preservation can be unit-tested directly.
class IosLiveActivityRideTracker {
  static const double _nearBoardingStopRadiusMeters = 180.0;
  static const double _vehiclePaceSpeedMetersPerSecond = 3.5;
  static const Duration _boardingWindowDuration = Duration(minutes: 2);

  bool boardingWindowOpen = false;
  DateTime? boardingWindowOpenedAt;
  int? boardingWindowAnchorIndex;
  String? boardingWindowCandidateVehicleId;

  bool rideConfirmed = false;
  String? _ridingVehicleId;
  String? get ridingVehicleId => _ridingVehicleId;

  int? lastNearestStopIndex;
  int? lastBusIndexNearUser;
  String? _lastBusVehicleIdNearUser;
  DateTime? _lastObservationAt;

  void reset() {
    _closeBoardingWindow();
    rideConfirmed = false;
    _ridingVehicleId = null;
    lastNearestStopIndex = null;
    lastBusIndexNearUser = null;
    _lastBusVehicleIdNearUser = null;
    _lastObservationAt = null;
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
    DateTime? now,
  }) {
    final clock = now ?? DateTime.now();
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
        userSpeedMetersPerSecond != null &&
        userSpeedMetersPerSecond >= _vehiclePaceSpeedMetersPerSecond;

    // A known bus can remain one stop behind in the feed while the phone
    // moves ahead. Use this fallback only when the phone has no speed reading.
    final candidateVehicleId = boardingWindowCandidateVehicleId;
    final reportsDelayedBus =
        userSpeedMetersPerSecond == null &&
        busRightNearUser &&
        candidateVehicleId != null &&
        candidateVehicleId == normalizedBusVehicleId;
    final confirmedFromCoMovement =
        movedForwardFromPrevious && busRightNearUser && busCoMovedForward;

    if (boardingWindowOpen &&
        advancedFromAnchor &&
        (movingAtBusPace || reportsDelayedBus || confirmedFromCoMovement)) {
      rideConfirmed = true;
      _ridingVehicleId = confirmedFromCoMovement
          ? normalizedBusVehicleId
          : candidateVehicleId ??
                (busCanStillReachUser ? normalizedBusVehicleId : null);
    }

    return rideConfirmed;
  }
}
