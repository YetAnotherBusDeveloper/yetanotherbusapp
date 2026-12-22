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

/// Location uncertainty at or beyond which no catchability advice is given.
///
/// This matches the Nearby search radius: with that much uncertainty the rider
/// could be anywhere in the searched area, so any walking estimate is a guess.
const maxCatchabilityLocationAccuracyMeters = 500.0;

/// Estimates whether a person can walk to a nearby stop before a bus arrives,
/// or returns null when there is nothing to estimate from.
///
/// This intentionally uses conservative margins. The nearby-stop distance is a
/// straight-line distance, so [walkingRouteFactor] approximates the extra
/// distance of real streets. [dataDelayBufferMinutes] covers crossings and
/// realtime delay. Location uncertainty of 50 m or more is converted into the
/// extra walk it could hide, using the same speed and route factor, and no
/// estimate is given at [maxCatchabilityLocationAccuracyMeters] or beyond, or
/// when the reported accuracy is not a positive, finite radius. Pass null only
/// when the distance does not come from a fix at all.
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
      etaSeconds == null ||
      !walkingSpeedMetersPerMinute.isFinite ||
      walkingSpeedMetersPerMinute <= 0 ||
      !walkingRouteFactor.isFinite ||
      walkingRouteFactor <= 0 ||
      dataDelayBufferMinutes < 0) {
    return null;
  }

  if (etaSeconds <= 0) {
    return const CatchabilityAssessment(status: CatchabilityStatus.departed);
  }

  final accuracy = locationAccuracyMeters;
  // A reported accuracy that is not a positive, finite radius means the
  // platform could not measure it: geolocator gives 0.0 when Android has no
  // accuracy and passes iOS's negative "invalid" value through. Treat that as
  // unknown rather than perfect, and give no advice.
  if (accuracy != null &&
      (!accuracy.isFinite ||
          accuracy <= 0 ||
          accuracy >= maxCatchabilityLocationAccuracyMeters)) {
    return null;
  }
  final accuracyBuffer = accuracy != null && accuracy >= 50
      ? (accuracy * walkingRouteFactor / walkingSpeedMetersPerMinute).ceil()
      : 0;
  final safetyBufferMinutes = dataDelayBufferMinutes + accuracyBuffer;
  final walkingSeconds =
      (distanceMeters * walkingRouteFactor / walkingSpeedMetersPerMinute * 60)
          .ceil();
  final remainingSeconds = etaSeconds - walkingSeconds;
  final walkingMinutes = walkingSeconds <= 60
      ? 1
      : (walkingSeconds / 60).ceil();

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
  if (stop.msg?.trim().isNotEmpty ?? false) {
    return null;
  }
  final clock = now ?? DateTime.now();
  final updatedAt = stopRealtimeUpdatedAt(stop, now: clock);
  if (updatedAt == null || clock.difference(updatedAt) > maxRealtimeStopAge) {
    return null;
  }
  return estimateCatchability(
    distanceMeters: distanceMeters,
    etaSeconds: effectiveStopEtaSeconds(stop, now: clock),
    locationAccuracyMeters: locationAccuracyMeters,
  );
}
