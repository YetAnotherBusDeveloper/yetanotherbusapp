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
  return (progressValue: currentProgress, progressTotal: journeyPointCount);
}

// A route family's badge can be older or newer than the vehicle it shows.
// Always evaluate each member's data against its own clock.
Iterable<StopInfo> _observationSources(StopInfo stop) =>
    stop.routeObservations.isEmpty
    ? [stop]
    : stop.routeObservations
          .map((report) => report.memberStop)
          .whereType<StopInfo>();

/// Returns whether a bus is actually at or arriving at [stop].
///
/// Unlike checking `stop.etas.any((e) => e.vehicleId != null)` — which matches
/// every downstream stop that merely has an upcoming ETA for that bus — this
/// only counts stops with a live bus present or an imminent/arriving ETA.
bool isLiveActivityBusAtStop(StopInfo stop, {DateTime? now}) =>
    _observationSources(stop).any((source) => _hasArrival(source, now));

bool _hasArrival(StopInfo stop, DateTime? now) {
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
  String? vehicleId, {
  DateTime? now,
}) {
  final normalizedVehicleId = normalizeBusVehicleId(vehicleId);
  if (normalizedVehicleId == null) {
    return null;
  }

  for (var index = stops.length - 1; index >= 0; index--) {
    for (final stop in _observationSources(stops[index])) {
      if (isStopRealtimeStale(stop, now: now)) continue;
      if (stop.buses.any(
        (vehicle) => normalizeBusVehicleId(vehicle.id) == normalizedVehicleId,
      )) {
        return index;
      }
    }
  }

  for (var index = 0; index < stops.length; index++) {
    for (final stop in _observationSources(stops[index])) {
      if (isStopRealtimeStale(stop, now: now)) continue;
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
  }

  return null;
}

/// The first of the [pinned] buses that can still serve [boardingIndex].
///
/// `stopIndex` is null when the bus is only known from its estimate at the
/// boarding stop. A bus that already passed the stop is of no use to a rider
/// waiting there, so it is skipped.
({String vehicleId, int? stopIndex})? findPinnedLiveActivityBus(
  List<StopInfo> stops, {
  required int boardingIndex,
  required Iterable<String> pinned,
  DateTime? now,
}) {
  final boardingStop = stops[boardingIndex];
  for (final candidate in pinned) {
    final vehicleId = normalizeBusVehicleId(candidate);
    if (vehicleId == null) continue;
    final index = findLiveActivityStopIndexForVehicleId(
      stops,
      vehicleId,
      now: now,
    );
    if (index != null
        ? index <= boardingIndex &&
              _variantServes(boardingStop, stops[index], vehicleId)
        : !isStopRealtimeStale(boardingStop, now: now) &&
              stopEtaForVehicle(boardingStop, vehicleId) != null) {
      return (vehicleId: vehicleId, stopIndex: index);
    }
  }
  return null;
}

/// Whether the bus seen at [seenAt] is of a route variant that also stops at
/// [boardingStop]. A merged route shows the buses of all its variants at the
/// stops they share, and an express may skip the rider's.
bool _variantServes(StopInfo boardingStop, StopInfo seenAt, String vehicleId) {
  if (identical(boardingStop, seenAt) ||
      stopEtaForVehicle(boardingStop, vehicleId) != null) {
    return true;
  }
  final variants = {
    for (final report in seenAt.routeObservations)
      if ([
        ...?report.memberStop?.buses.map((bus) => bus.id),
        ...?report.memberStop?.etas.map((eta) => eta.vehicleId),
      ].any((id) => normalizeBusVehicleId(id) == vehicleId))
        report.routeId,
  };
  // Not merged: there is only one variant.
  if (variants.isEmpty) return seenAt.routeObservations.isEmpty;
  return boardingStop.routeObservations.any(
    (report) => variants.contains(report.routeId),
  );
}

/// Picks a vehicle ID for [stop], preferring live vehicles over predictions.
String? resolveLiveActivityVehicleIdForStop(StopInfo stop, {DateTime? now}) {
  final sources = _observationSources(
    stop,
  ).where((source) => !isStopRealtimeStale(source, now: now));
  for (final vehicle in sources.expand((source) => source.buses)) {
    final vehicleId = normalizeBusVehicleId(vehicle.id);
    if (vehicleId != null) {
      return vehicleId;
    }
  }
  for (final eta in sources.expand((source) => source.etas)) {
    final vehicleId = normalizeBusVehicleId(eta.vehicleId);
    if (vehicleId != null) {
      return vehicleId;
    }
  }
  return null;
}

/// An actual vehicle observation, not a plate on the next predicted arrival.
/// A route family can carry differently aged reports at the same stop.
({String id, DateTime at})? liveActivityBoardingVehicle(
  StopInfo stop, {
  String? candidate,
  DateTime? now,
}) {
  final clock = now ?? DateTime.now();
  // A family's display ETA may be older or newer than the bus. Only the
  // original member can time its sightings; never pair the flattened vehicle
  // list with the badge clock, even if no member reports are available.
  final sources = _observationSources(stop);
  ({String id, DateTime at})? first;
  void consider(String? id, StopInfo source) {
    final plate = normalizeBusVehicleId(id);
    if (plate == null || isStopRealtimeStale(source, now: clock)) return;
    // A rejected timestamp (e.g. in the future) is not an absent one.
    // Don't let the calculation clock rescue it as a fresh sighting.
    final at = realtimeSourceTime(
      updatedAt: source.t,
      etaReferenceAt: source.t == null ? source.etaReferenceAt : null,
      now: clock,
    );
    if (at == null || at.isAfter(clock)) return;
    if (first == null || plate == candidate) first = (id: plate, at: at);
  }

  for (final source in sources) {
    for (final bus in source.buses) {
      if (!isBackfillBusSource(bus.source)) consider(bus.id, source);
    }
  }
  if (first != null) return first;
  for (final source in sources) {
    if (isStopRealtimeStale(source, now: clock)) continue;
    for (final eta in source.etas) {
      if (eta.estimated || isBackfillBusSource(eta.source)) continue;
      final message = eta.msg?.trim();
      if (eta.isArriving ||
          (eta.sec != null && eta.sec! <= 0) ||
          message == '進站中' ||
          message == '到站') {
        consider(
          eta.vehicleId,
          source.copyWith(t: eta.updatedAt, etaReferenceAt: eta.etaReferenceAt),
        );
      }
    }
  }
  return first;
}

typedef _LocationFix = ({
  int nearest,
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
  static const Duration _maxWaitingFixAge = Duration(minutes: 5);
  static const Duration _boardingWindowDuration = Duration(minutes: 2);
  static const Duration boardingPromptDelay = Duration(seconds: 45);
  static const Duration _boardingDeclineCooldown = Duration(minutes: 2);
  static int _nextWindow = 0;
  String? _windowId;

  bool boardingWindowOpen = false;
  DateTime? boardingWindowOpenedAt;
  int? boardingWindowAnchorIndex;
  String? boardingWindowCandidateVehicleId;
  DateTime? _boardingDeclinedUntil;
  String? _declinedVehicleId;

  bool rideConfirmed = false;
  String? _ridingVehicleId;
  String? get ridingVehicleId => _ridingVehicleId;
  int? _boardedStopIndex;
  int? get boardedStopIndex => _boardedStopIndex;

  static const double _destinationArrivalRadiusMeters = 80;
  static const double _destinationArrivalMaxAccuracyMeters = 100;
  static const Duration _destinationAutoClearDelay = Duration(seconds: 20);
  static const Duration _destinationWalkAwayClearDelay = Duration(seconds: 10);
  // Allow a 60 s bus refresh plus network and GPS latency between samples,
  // but never carry arrival evidence across a prolonged interruption.
  static const Duration _destinationSampleGap = Duration(minutes: 2);

  int? lastNearestStopIndex;
  int? lastBusIndexNearUser;
  String? _lastBusVehicleIdNearUser;
  DateTime? _lastObservationAt;
  DateTime? _destinationArrivedAt;
  int? _destinationArrivedIndex;
  DateTime? _lastDestinationFixAt;
  _LocationFix? _lastFix;
  _LocationFix? _movementAnchor;
  DateTime? _candidateAt;
  ({DateTime at, _LocationFix? fix})? _departure;
  ({DateTime at, int index})? _advancedBus;

  void reset() {
    _closeBoardingWindow();
    _boardingDeclinedUntil = null;
    _declinedVehicleId = null;
    rideConfirmed = false;
    _ridingVehicleId = null;
    _boardedStopIndex = null;
    lastNearestStopIndex = null;
    lastBusIndexNearUser = null;
    _lastBusVehicleIdNearUser = null;
    _lastObservationAt = null;
    _destinationArrivedAt = null;
    _destinationArrivedIndex = null;
    _lastDestinationFixAt = null;
    _lastFix = null;
    _movementAnchor = null;
  }

  /// Returns whether the rider has arrived at their selected destination stop
  /// and the Live Activity should be cleared automatically.
  ///
  /// Requires a confirmed ride, a valid destination, and a reasonably accurate
  /// fix within 80 m of the destination stop. Waits briefly (20 s dwell at the
  /// stop, or 10 s after walking away) so arrival alerts are not cut short.
  bool shouldAutoClearAtDestination({
    required int nearestIndex,
    required int destinationIndex,
    required double? destinationDistanceMeters,
    double? userHorizontalAccuracyMeters,
    double? userSpeedMetersPerSecond,
    DateTime? userLocationTimestamp,
    void Function()? onVehicleDeparture,
    DateTime? now,
  }) {
    // Leaving the stop along the route may mean the rider missed it.
    // Only interpret walking away while this is still the nearest stop.
    final clock = now ?? DateTime.now();
    final sampleAt = userLocationTimestamp ?? clock;
    if (sampleAt.isAfter(clock) ||
        clock.difference(sampleAt) > _maxFixGap ||
        (_lastDestinationFixAt != null &&
            !sampleAt.isAfter(_lastDestinationFixAt!))) {
      return false;
    }
    if (userHorizontalAccuracyMeters != null &&
        (!userHorizontalAccuracyMeters.isFinite ||
            userHorizontalAccuracyMeters < 0 ||
            userHorizontalAccuracyMeters >
                _destinationArrivalMaxAccuracyMeters)) {
      return false;
    }
    _lastDestinationFixAt = sampleAt;
    // A reliable departure during the notification hold can revoke a
    // qualified end. Walking to a different nearest stop alone cannot.
    final moving =
        userSpeedMetersPerSecond != null &&
        userSpeedMetersPerSecond >= _vehiclePaceSpeedMetersPerSecond;
    if (rideConfirmed &&
        moving &&
        userSpeedMetersPerSecond <= _maxPlausibleBusSpeedMetersPerSecond) {
      onVehicleDeparture?.call();
    }
    if (!rideConfirmed ||
        destinationIndex < 0 ||
        nearestIndex != destinationIndex ||
        moving ||
        (userSpeedMetersPerSecond != null &&
            (!userSpeedMetersPerSecond.isFinite ||
                userSpeedMetersPerSecond < 0))) {
      _destinationArrivedAt = null;
      _destinationArrivedIndex = null;
      return false;
    }
    final arrivedAt = _destinationArrivedAt;
    if (arrivedAt != null &&
        (_destinationArrivedIndex != destinationIndex ||
            sampleAt.difference(arrivedAt) > _destinationSampleGap)) {
      _destinationArrivedAt = null;
      _destinationArrivedIndex = null;
    }
    // Count elapsed time between location samples, not bus polls. A cached
    // sample cannot turn a drive-by into either dwell or a walk-away.
    final atDestination =
        destinationDistanceMeters != null &&
        destinationDistanceMeters <= _destinationArrivalRadiusMeters;
    if (atDestination) {
      _destinationArrivedAt ??= sampleAt;
      _destinationArrivedIndex = destinationIndex;
      return sampleAt.difference(_destinationArrivedAt!) >=
          _destinationAutoClearDelay;
    }
    return _destinationArrivedAt != null &&
        destinationDistanceMeters != null &&
        destinationDistanceMeters > _destinationArrivalRadiusMeters &&
        sampleAt.difference(_destinationArrivedAt!) >=
            _destinationWalkAwayClearDelay;
  }

  bool isBoardingPromptDue({DateTime? now}) {
    if (rideConfirmed ||
        !boardingWindowOpen ||
        boardingWindowOpenedAt == null) {
      return false;
    }
    final clock = now ?? DateTime.now();
    if (_boardingDeclinedUntil != null &&
        clock.isBefore(_boardingDeclinedUntil!)) {
      return false;
    }
    final age = clock.difference(boardingWindowOpenedAt!);
    return age >= boardingPromptDelay && age < _boardingWindowDuration;
  }

  String? boardingPromptId({DateTime? now}) =>
      isBoardingPromptDue(now: now) ? _windowId : null;

  // Both the local notification and the Live Activity button can be tapped
  // long after rendering. Never apply either to a later window or vehicle.
  bool answerBoardingPrompt({
    required String promptId,
    required bool boarded,
    DateTime? now,
  }) {
    if (promptId != boardingPromptId(now: now)) return false;
    if (boarded) {
      confirmManualBoarding(boardingIndex: boardingWindowAnchorIndex!);
    } else {
      declineManualBoarding(now: now);
    }
    return true;
  }

  void confirmManualBoarding({required int boardingIndex, String? vehicleId}) {
    final normalized = normalizeBusVehicleId(vehicleId);
    rideConfirmed = true;
    _boardedStopIndex = boardingWindowAnchorIndex ?? boardingIndex;
    _ridingVehicleId =
        normalized ?? boardingWindowCandidateVehicleId ?? _ridingVehicleId;
    _boardingDeclinedUntil = null;
    _declinedVehicleId = null;
    _closeBoardingWindow();
  }

  void declineManualBoarding({DateTime? now}) {
    final clock = now ?? DateTime.now();
    _declinedVehicleId = boardingWindowCandidateVehicleId;
    _boardingDeclinedUntil = _declinedVehicleId == null
        ? null
        : clock.add(_boardingDeclineCooldown);
    _closeBoardingWindow();
  }

  void _closeBoardingWindow() {
    _windowId = null;
    boardingWindowOpen = false;
    boardingWindowOpenedAt = null;
    boardingWindowAnchorIndex = null;
    boardingWindowCandidateVehicleId = null;
    _candidateAt = null;
    _departure = null;
    _advancedBus = null;
  }

  bool update({
    required int nearestIndex,
    required int boardingIndex,
    required int? busStopsUntilBoarding,
    required bool isBoardingEtaImmediate,
    required double? boardingDistanceMeters,
    required int? busIndexNearUser,
    required String? busVehicleIdNearUser,
    DateTime? busObservedAt,
    double? userSpeedMetersPerSecond,
    double? userLatitude,
    double? userLongitude,
    double? userHorizontalAccuracyMeters,
    DateTime? userLocationTimestamp,
    DateTime? now,
  }) {
    final clock = now ?? DateTime.now();
    final hasLocation = userLatitude != null || userLongitude != null;
    final effectiveSpeed = _resolveEffectiveSpeed(
      nearest: nearestIndex,
      reportedSpeedMetersPerSecond: userSpeedMetersPerSecond,
      latitude: userLatitude,
      longitude: userLongitude,
      horizontalAccuracyMeters: userHorizontalAccuracyMeters,
      locationTimestamp: userLocationTimestamp,
      clock: clock,
    );
    final observedAt = busObservedAt ?? clock;
    final normalizedBusVehicleId =
        observedAt.isAfter(clock) ||
            clock.difference(observedAt) > maxRealtimeStopAge
        ? null
        : normalizeBusVehicleId(busVehicleIdNearUser);
    final busRightNearUser =
        busIndexNearUser != null &&
        (nearestIndex - busIndexNearUser).abs() <= 1;
    final busCanStillReachUser =
        busRightNearUser && busIndexNearUser <= nearestIndex;

    if (rideConfirmed) {
      lastNearestStopIndex = nearestIndex;
      lastBusIndexNearUser = busIndexNearUser;
      if (ridingVehicleId == null &&
          busIndexNearUser == nearestIndex &&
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

    // A refresh can reuse a validated fix for matching a late bus, but it
    // cannot move that fix to another stop, replay speed, or freshen it.
    final fix = _lastFix;
    if (hasLocation &&
        (fix == null ||
            fix.at != (userLocationTimestamp ?? clock) ||
            fix.nearest != nearestIndex ||
            fix.latitude != userLatitude ||
            fix.longitude != userLongitude ||
            fix.accuracy != userHorizontalAccuracyMeters ||
            fix.at.isAfter(clock))) {
      return false;
    }
    // A distance-filtered location stream may be silent while the rider
    // waits. An unchanged, previously validated fix at the boarding stop
    // may match a new live arrival, but is NEVER evidence of movement.
    final waitingFix = hasLocation && clock.difference(fix!.at) > _maxFixGap;
    if (waitingFix &&
        (clock.difference(fix.at) > _maxWaitingFixAge ||
            nearestIndex != boardingIndex ||
            boardingDistanceMeters == null ||
            !boardingDistanceMeters.isFinite ||
            boardingDistanceMeters > _nearBoardingStopRadiusMeters)) {
      return false;
    }

    final userNearBoardingStop =
        (boardingDistanceMeters != null &&
            boardingDistanceMeters <= _nearBoardingStopRadiusMeters) ||
        nearestIndex == boardingIndex;
    final busNearBoardingStop =
        (busStopsUntilBoarding != null && busStopsUntilBoarding <= 1) ||
        isBoardingEtaImmediate;

    // Do not open a GPS-backed window from a prediction that merely
    // counted down to zero, a stale report, or a different bus behind us.
    final canOpen = hasLocation
        ? normalizedBusVehicleId != null && busIndexNearUser == nearestIndex
        : (userNearBoardingStop && busNearBoardingStop) || busCanStillReachUser;
    if (_boardingDeclinedUntil != null) {
      final isDifferentBus =
          normalizedBusVehicleId != null &&
          _declinedVehicleId != null &&
          normalizedBusVehicleId != _declinedVehicleId;
      if (!clock.isBefore(_boardingDeclinedUntil!) || isDifferentBus) {
        _boardingDeclinedUntil = null;
        _declinedVehicleId = null;
      }
    }
    final declinedForThisBus =
        _boardingDeclinedUntil != null &&
        clock.isBefore(_boardingDeclinedUntil!);
    if (canOpen && !declinedForThisBus) {
      final canBindVehicle =
          (!boardingWindowOpen || nearestIndex == boardingWindowAnchorIndex) &&
          busIndexNearUser == nearestIndex &&
          normalizedBusVehicleId != null &&
          _departure == null &&
          (_candidateAt == null || observedAt.isAfter(_candidateAt!));
      if (boardingWindowOpen &&
          canBindVehicle &&
          normalizedBusVehicleId != boardingWindowCandidateVehicleId) {
        _closeBoardingWindow();
      }
      if (!boardingWindowOpen) {
        _windowId = '${clock.microsecondsSinceEpoch}-${++_nextWindow}';
        boardingWindowOpen = true;
        boardingWindowOpenedAt = clock;
        boardingWindowAnchorIndex = nearestIndex;
      }
      if (canBindVehicle) {
        boardingWindowCandidateVehicleId = normalizedBusVehicleId;
        _candidateAt = observedAt;
      }
    }
    if (waitingFix) return false;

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
        !hasLocation &&
        movedForwardFromPrevious &&
        busRightNearUser &&
        busCoMovedForward;

    // A rider may already be sitting still at the next stop by the time
    // that vehicle's report catches up (or vice versa). Join only a bounded
    // departure from this window with a newer sighting of the same vehicle.
    final sampleAt = hasLocation ? fix!.at : clock;
    if (nearestIndex == anchorIndex &&
        movingAtBusPace &&
        candidateVehicleId != null) {
      if (_departure == null ||
          sampleAt.difference(_departure!.at) > _maxFixGap) {
        _departure = (at: sampleAt, fix: hasLocation ? fix : null);
      }
    }
    final departure = _departure;
    final candidateAt = _candidateAt;
    if (departure != null &&
        candidateAt != null &&
        busRightNearUser &&
        normalizedBusVehicleId == candidateVehicleId &&
        observedAt.isAfter(_advancedBus?.at ?? candidateAt)) {
      _advancedBus = (at: observedAt, index: busIndexNearUser);
    } else if (_advancedBus?.index == busIndexNearUser &&
        normalizedBusVehicleId != null &&
        normalizedBusVehicleId != candidateVehicleId &&
        _advancedBus != null &&
        observedAt.isAfter(_advancedBus!.at)) {
      // A newer conflicting sighting invalidates the cached advance. Missing
      // data on the next poll should not bring the previous one back.
      _advancedBus = null;
      _candidateAt = observedAt;
    }
    final advanced = _advancedBus;
    final confirmedAcrossSamples =
        departure != null &&
        sampleAt.isAfter(departure.at) &&
        clock.difference(departure.at) <= _maxFixGap &&
        advanced != null &&
        advanced.index == nearestIndex &&
        clock.difference(advanced.at) <= maxRealtimeStopAge &&
        (busIndexNearUser != nearestIndex ||
            normalizedBusVehicleId == candidateVehicleId) &&
        _clearedDeparture(departure.fix, fix);

    if (boardingWindowOpen &&
        advancedFromAnchor &&
        (movingAtBusPace ||
            reportsDelayedBus ||
            confirmedFromCoMovement ||
            confirmedAcrossSamples)) {
      rideConfirmed = true;
      _boardedStopIndex = boardingWindowAnchorIndex ?? boardingIndex;
      _ridingVehicleId = confirmedFromCoMovement
          ? normalizedBusVehicleId
          : candidateVehicleId ??
                (busIndexNearUser == nearestIndex
                    ? normalizedBusVehicleId
                    : null);
    }

    return rideConfirmed;
  }

  // Do not turn jitter across the midpoint of two stops into a new location.
  bool _clearedDeparture(_LocationFix? departure, _LocationFix? current) {
    if (departure == null || current == null) return departure == current;
    final distance = _haversineMeters(
      departure.latitude,
      departure.longitude,
      current.latitude,
      current.longitude,
    );
    return distance > (departure.accuracy ?? 0) + (current.accuracy ?? 0);
  }

  double? _resolveEffectiveSpeed({
    required int nearest,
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

    if (latitude != null || longitude != null) {
      final sampleAt = locationTimestamp ?? clock;
      if (!accuracyAcceptable ||
          latitude == null ||
          longitude == null ||
          !latitude.isFinite ||
          !longitude.isFinite ||
          latitude.abs() > 90 ||
          longitude.abs() > 180 ||
          sampleAt.isAfter(clock) ||
          clock.difference(sampleAt) > _maxFixGap) {
        return null;
      }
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
        nearest: nearest,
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
      // A high instantaneous speed inside overlapping accuracy circles
      // cannot establish a departure. Keep accumulating fixes as before.
      if (reportedSpeedMetersPerSecond > _maxPlausibleBusSpeedMetersPerSecond ||
          (latitude != null && fallbackSpeed == null)) {
        return null;
      }
      return fallbackSpeed == null
          ? reportedSpeedMetersPerSecond
          : math.min(reportedSpeedMetersPerSecond, fallbackSpeed);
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
