import 'models.dart';

/// The confidence level of an estimate that the user can reach a stop before
/// the next bus arrives.
enum CatchabilityStatus { likely, possible, unlikely, departed }

class CatchabilityAssessment {
  const CatchabilityAssessment({
    required this.status,
    this.walkingMinutes,
    this.remainingMinutes,
    this.safetyBufferMinutes = 0,
  });

  final CatchabilityStatus status;

  /// Walking time to the stop, rounded up to a whole minute.
  final int? walkingMinutes;

  /// Time left after walking, rounded down so that a partial minute is never
  /// presented as spare time.
  final int? remainingMinutes;
  final int safetyBufferMinutes;
}

/// Estimates whether a person can walk to a nearby stop before a bus arrives,
/// or returns null when there is nothing to estimate from.
///
/// This intentionally uses conservative margins. The nearby-stop distance is a
/// straight-line distance, so [walkingRouteFactor] approximates the extra
/// distance of real streets. [dataDelayBufferMinutes] and the
/// location-accuracy margin cover GPS error, crossings, and realtime delay.
CatchabilityAssessment? estimateCatchability({
  required double distanceMeters,
  required int? etaSeconds,
  double? locationAccuracyMeters,
  double walkingSpeedMetersPerMinute = 75,
  double walkingRouteFactor = 1.35,
  int dataDelayBufferMinutes = 2,
}) {
  if (!distanceMeters.isFinite ||
      distanceMeters < 0 ||
      !walkingSpeedMetersPerMinute.isFinite ||
      walkingSpeedMetersPerMinute <= 0 ||
      !walkingRouteFactor.isFinite ||
      walkingRouteFactor <= 0) {
    return null;
  }

  final walkingSeconds = estimateWalkingSeconds(
    distanceMeters,
    speedMetersPerMinute: walkingSpeedMetersPerMinute,
    routeFactor: walkingRouteFactor,
  );
  return _estimateTravelCatchability(
    travelSeconds: walkingSeconds,
    etaSeconds: etaSeconds,
    locationAccuracyMeters: locationAccuracyMeters,
    dataDelayBufferMinutes: dataDelayBufferMinutes,
    walkingMinutes: walkingSeconds <= 60 ? 1 : (walkingSeconds / 60).ceil(),
  );
}

int estimateWalkingSeconds(
  double distanceMeters, {
  double speedMetersPerMinute = 75,
  double routeFactor = 1.35,
}) => (distanceMeters * routeFactor / speedMetersPerMinute * 60).ceil();

CatchabilityAssessment? _estimateTravelCatchability({
  required int travelSeconds,
  required int? etaSeconds,
  double? locationAccuracyMeters,
  int dataDelayBufferMinutes = 2,
  int? walkingMinutes,
}) {
  if (etaSeconds == null || travelSeconds < 0 || dataDelayBufferMinutes < 0) {
    return null;
  }

  if (etaSeconds <= 0) {
    return const CatchabilityAssessment(status: CatchabilityStatus.departed);
  }

  final accuracy = locationAccuracyMeters;
  final accuracyBuffer = accuracy != null && accuracy.isFinite
      ? accuracy >= 100
            ? 2
            : accuracy >= 50
            ? 1
            : 0
      : 0;
  final safetyBufferMinutes = dataDelayBufferMinutes + accuracyBuffer;
  final remainingSeconds = etaSeconds - travelSeconds;

  final CatchabilityStatus status;
  if (remainingSeconds < 0) {
    status = CatchabilityStatus.unlikely;
  } else if (remainingSeconds <= safetyBufferMinutes * 60) {
    status = CatchabilityStatus.possible;
  } else {
    status = CatchabilityStatus.likely;
  }
  return CatchabilityAssessment(
    status: status,
    walkingMinutes: walkingMinutes,
    remainingMinutes: remainingSeconds >= 0 ? remainingSeconds ~/ 60 : null,
    safetyBufferMinutes: safetyBufferMinutes,
  );
}

/// The catchability of [stop]'s next bus, from the same effective ETA its
/// badge counts down, or null when the badge is not showing a live countdown:
/// no realtime data yet, a status message such as 未發車 or a scheduled time
/// in place of the ETA, or an absent or stale realtime timestamp.
CatchabilityAssessment? estimateStopCatchability(
  StopInfo stop, {
  required double distanceMeters,
  double? locationAccuracyMeters,
  DateTime? now,
}) {
  return estimateCatchability(
    distanceMeters: distanceMeters,
    etaSeconds: _liveCatchabilityEtaSeconds(stop, now: now),
    locationAccuracyMeters: locationAccuracyMeters,
  );
}

CatchabilityAssessment? estimateStopTravelCatchability(
  StopInfo stop, {
  required int travelSeconds,
  double? locationAccuracyMeters,
  DateTime? now,
}) => _estimateTravelCatchability(
  travelSeconds: travelSeconds,
  etaSeconds: _liveCatchabilityEtaSeconds(stop, now: now),
  locationAccuracyMeters: locationAccuracyMeters,
);

int? _liveCatchabilityEtaSeconds(StopInfo stop, {DateTime? now}) {
  if (stop.msg?.trim().isNotEmpty ?? false) return null;
  final clock = now ?? DateTime.now();
  final updatedAt = stopRealtimeUpdatedAt(stop, now: clock);
  if (updatedAt == null || clock.difference(updatedAt) > maxRealtimeStopAge) {
    return null;
  }
  return effectiveStopEtaSeconds(stop, now: clock);
}
