import 'dart:math' as math;

import 'package:geolocator/geolocator.dart';

import 'models.dart';

/// Network and fallback-timer spacing. Arrival alerts still run locally on
/// every fix; neither these intervals nor a network response gate them.
class IosTripRefresh {
  const IosTripRefresh({required this.userSeconds, required this.cruising});

  final int userSeconds;
  final bool cruising;

  Duration get minimumGap =>
      Duration(seconds: math.max(userSeconds, cruising ? 30 : 10));

  Duration get timerInterval =>
      Duration(seconds: math.max(userSeconds, cruising ? 30 : 15));

  Duration nextWake(DateTime now, DateTime? lastRequest) {
    if (lastRequest == null || now.isBefore(lastRequest)) return timerInterval;
    final remaining = timerInterval - now.difference(lastRequest);
    return remaining.isNegative ? Duration.zero : remaining;
  }
}

/// Only coast on a known, uneventful stretch of a confirmed ride. Losing the
/// destination, location, or predictions must restore the normal refresh rate.
class IosTripRefreshPolicy {
  DateTime? _stayFastUntil;
  DateTime? _lastFixRequest;

  void reset() {
    _stayFastUntil = null;
    _lastFixRequest = null;
  }

  /// The 10 m filter may suppress fixes at either end of the trip. Sample
  /// more promptly at the destination, but never poll GPS while cruising.
  bool takeFixRefresh({
    required DateTime now,
    required Position? fix,
    required bool rideConfirmed,
    required bool nearDestination,
  }) {
    if (rideConfirmed && !nearDestination) return false;
    final interval = rideConfirmed
        ? const Duration(seconds: 15)
        : const Duration(minutes: 1);
    if (fix == null || now.difference(fix.timestamp) < interval) return false;
    final last = _lastFixRequest;
    if (last != null && now.difference(last) < interval) return false;
    _lastFixRequest = now;
    return true;
  }

  void stayFast(DateTime now) =>
      _stayFastUntil = now.add(const Duration(seconds: 30));

  bool _validPoint(double lat, double lon) =>
      lat.abs() <= 90 && lon.abs() <= 180 && lat != 0 && lon != 0;

  bool canCruise({
    required DateTime now,
    required bool rideConfirmed,
    required bool realtimeAvailable,
    required List<StopInfo> stops,
    required int? nearestStopId,
    required int? previousIndex,
    required int? destinationStopId,
    required String? ridingVehicleId,
    required Position? fix,
    Position? previousFix,
  }) {
    if (!rideConfirmed ||
        !realtimeAvailable ||
        fix == null ||
        !_validPoint(fix.latitude, fix.longitude) ||
        nearestStopId == null ||
        destinationStopId == null) {
      return false;
    }
    final current = stops.indexWhere((s) => s.stopId == nearestStopId);
    final target = stops.indexWhere((s) => s.stopId == destinationStopId);
    if (current < 0 || target < 0) return false;

    // A loop, leap or fast vehicle may cross several stops within one poll.
    // Don't let the very next fix immediately undo this caution.
    if ((previousIndex != null &&
            (current < previousIndex || current > previousIndex + 1)) ||
        fix.speed >= 22 ||
        (previousFix != null && _jumped(previousFix, fix))) {
      stayFast(now);
    }
    if (_stayFastUntil?.isAfter(now) == true ||
        target - current < 5 ||
        !fix.speed.isFinite ||
        fix.speed < 0 ||
        !fix.accuracy.isFinite ||
        fix.accuracy <= 0 ||
        fix.accuracy > 50 ||
        !fix.latitude.isFinite ||
        !fix.longitude.isFinite ||
        fix.timestamp.isAfter(now) ||
        now.difference(fix.timestamp) > const Duration(seconds: 30)) {
      return false;
    }

    final destination = stops[target];
    final prediction = stopEtaForVehicle(destination, ridingVehicleId);
    // A different vehicle's ETA cannot establish that this ride is far away.
    if ((prediction == null && destination.etas.isNotEmpty) ||
        prediction?.isArriving == true ||
        hasSyntheticVehicleEta(destination, ridingVehicleId)) {
      return false;
    }
    final timestamp = stopRealtimeUpdatedAt(
      prediction == null
          ? destination
          : destination.copyWith(
              t: prediction.updatedAt,
              etaReferenceAt: prediction.etaReferenceAt,
            ),
      now: now,
    );
    final eta = effectiveStopEtaSecondsForVehicle(
      destination,
      ridingVehicleId,
      now: now,
    );
    if (timestamp == null ||
        timestamp.isAfter(now) ||
        now.difference(timestamp) >
            maxRealtimeStopAge - const Duration(seconds: 30) ||
        eta == null ||
        eta <= 150 ||
        (effectiveStopEtaMessageForVehicle(
              destination,
              ridingVehicleId,
            )?.trim().isNotEmpty ??
            false)) {
      return false;
    }

    double distance(StopInfo stop) {
      if (!_validPoint(stop.lat, stop.lon)) {
        return double.nan;
      }
      return Geolocator.distanceBetween(
        fix.latitude,
        fix.longitude,
        stop.lat,
        stop.lon,
      );
    }

    // Use straight-line distances too: on a winding route many stops can fit
    // into a tiny area. Leave room before the two-stop and 120 m alert zones.
    final fromRoute = distance(stops[current]);
    if (!fromRoute.isFinite || fromRoute > 500) return false;
    for (var i = target - 2; i <= target; i++) {
      final metres = distance(stops[i]);
      if (!metres.isFinite || metres - fix.accuracy < 1200) return false;
    }
    return true;
  }

  bool _jumped(Position previous, Position current) {
    final dt = current.timestamp.difference(previous.timestamp);
    if (dt.isNegative ||
        !_validPoint(previous.latitude, previous.longitude) ||
        !previous.accuracy.isFinite) {
      return true;
    }
    final metres = Geolocator.distanceBetween(
      previous.latitude,
      previous.longitude,
      current.latitude,
      current.longitude,
    );
    return !metres.isFinite ||
        metres >
            30 * dt.inMilliseconds / 1000 +
                previous.accuracy +
                current.accuracy;
  }
}
