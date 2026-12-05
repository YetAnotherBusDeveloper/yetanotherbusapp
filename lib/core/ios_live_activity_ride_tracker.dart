import 'dart:math' as math;

import 'models.dart';

/// Returns whether a bus is actually at or arriving at [stop].
///
/// Unlike checking `stop.etas.any((e) => e.vehicleId != null)` — which matches
/// every downstream stop that merely has an upcoming ETA for that bus — this
/// only counts stops with a live bus present or an imminent/arriving ETA.
bool isLiveActivityBusAtStop(StopInfo stop, {DateTime? now}) {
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
/// bus at or behind [targetIndex] and falling back to the earliest bus ahead.
int? findClosestLiveActivityBusIndex(
  List<StopInfo> stops,
  int targetIndex, {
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
  return busIndexes.reduce(math.min);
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
    if (stop.buses.any(
      (vehicle) => normalizeBusVehicleId(vehicle.id) == normalizedVehicleId,
    )) {
      return index;
    }
  }

  for (var index = 0; index < stops.length; index++) {
    final stop = stops[index];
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

/// Picks a vehicle ID for [stop], preferring [preferredVehicleId] if present.
String? resolveLiveActivityVehicleIdForStop(
  StopInfo stop, {
  String? preferredVehicleId,
}) {
  final preferred = normalizeBusVehicleId(preferredVehicleId);
  if (preferred != null &&
      (stop.buses.any(
            (vehicle) => normalizeBusVehicleId(vehicle.id) == preferred,
          ) ||
          stop.etas.any(
            (eta) => normalizeBusVehicleId(eta.vehicleId) == preferred,
          ))) {
    return preferred;
  }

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

  bool boardingWindowOpen = false;
  DateTime? boardingWindowOpenedAt;
  int? boardingWindowAnchorIndex;
  String? boardingWindowCandidateVehicleId;

  bool rideConfirmed = false;
  String? ridingVehicleId;

  int? lastNearestStopIndex;
  int? lastBusIndexNearUser;

  void reset() {
    boardingWindowOpen = false;
    boardingWindowOpenedAt = null;
    boardingWindowAnchorIndex = null;
    boardingWindowCandidateVehicleId = null;
    rideConfirmed = false;
    ridingVehicleId = null;
    lastNearestStopIndex = null;
    lastBusIndexNearUser = null;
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

    if (rideConfirmed) {
      lastNearestStopIndex = nearestIndex;
      lastBusIndexNearUser = busIndexNearUser;
      if (ridingVehicleId == null &&
          busRightNearUser &&
          normalizedBusVehicleId != null) {
        ridingVehicleId = normalizedBusVehicleId;
      }
      return true;
    }

    final userNearBoardingStop =
        (boardingDistanceMeters != null &&
            boardingDistanceMeters <= _nearBoardingStopRadiusMeters) ||
        nearestIndex == boardingIndex;
    final busNearBoardingStop =
        (busStopsUntilBoarding != null && busStopsUntilBoarding <= 1) ||
        isBoardingEtaImmediate;

    if ((userNearBoardingStop && busNearBoardingStop) || busRightNearUser) {
      if (!boardingWindowOpen) {
        boardingWindowOpen = true;
        boardingWindowOpenedAt = clock;
        boardingWindowAnchorIndex = nearestIndex;
      } else {
        boardingWindowAnchorIndex ??= nearestIndex;
      }
      if (busRightNearUser && normalizedBusVehicleId != null) {
        boardingWindowCandidateVehicleId = normalizedBusVehicleId;
      }
    }

    final previousNearest = lastNearestStopIndex;
    final previousBusIndex = lastBusIndexNearUser;
    lastNearestStopIndex = nearestIndex;
    lastBusIndexNearUser = busIndexNearUser;

    final anchorIndex = boardingWindowAnchorIndex;
    final stopsAdvancedFromAnchor = anchorIndex == null
        ? 0
        : nearestIndex - anchorIndex;
    final advancedFromAnchor = stopsAdvancedFromAnchor >= 1;
    final movedForwardFromPrevious =
        previousNearest != null && nearestIndex > previousNearest;
    final busWithinTwoStopsOfUser =
        busIndexNearUser != null &&
        (nearestIndex - busIndexNearUser).abs() <= 2;
    final busCoMovedForward =
        previousBusIndex != null &&
        busIndexNearUser != null &&
        busIndexNearUser > previousBusIndex &&
        busWithinTwoStopsOfUser;
    final movingAtBusPace =
        userSpeedMetersPerSecond != null &&
        userSpeedMetersPerSecond >= _vehiclePaceSpeedMetersPerSecond;

    final confirmedFromWindow =
        boardingWindowOpen &&
        advancedFromAnchor &&
        (busWithinTwoStopsOfUser ||
            movingAtBusPace ||
            stopsAdvancedFromAnchor >= 2);
    final confirmedFromCoMovement =
        movedForwardFromPrevious &&
        busRightNearUser &&
        (busCoMovedForward || movingAtBusPace);

    if (confirmedFromWindow || confirmedFromCoMovement) {
      rideConfirmed = true;
      ridingVehicleId =
          normalizedBusVehicleId ?? boardingWindowCandidateVehicleId;
    }

    return rideConfirmed;
  }
}
