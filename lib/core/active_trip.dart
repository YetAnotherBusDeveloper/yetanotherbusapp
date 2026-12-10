import 'package:flutter/foundation.dart';

import 'android_trip_monitor.dart';
import 'live_activity_service.dart';

/// The trip this device is tracking now — the one starting another would
/// replace. On Android it is the trip monitor's (or a ride paused on board
/// only to ask where to get off); on iOS, the route the Live Activity shows.
@immutable
class ActiveTripInfo {
  const ActiveTripInfo({
    required this.key,
    required this.providerName,
    required this.routeKey,
    required this.pathId,
    this.routeId,
    this.routeName,
    this.pathName,
    this.boardingStopId,
    this.boardingStopName,
    this.destinationStopId,
    this.destinationStopName,
    this.tripSessionId,
    this.hasBoarded = false,
    this.awaitingDestination = false,
  });

  /// Names this very trip. A start may replace it only by naming it, so a
  /// rider who agreed to give up one trip never loses another that took its
  /// place meanwhile.
  final String key;
  final String providerName;
  final int routeKey;
  final int pathId;
  final String? routeId;
  final String? routeName;
  final String? pathName;
  final int? boardingStopId;
  final String? boardingStopName;
  final int? destinationStopId;
  final String? destinationStopName;

  /// The setting-up of the trip on the route screen; see
  /// [TripMonitorSession.tripSessionId].
  final String? tripSessionId;
  final bool hasBoarded;

  /// Paused on board to ask where to get off; choosing a stop resumes it.
  final bool awaitingDestination;

  static ActiveTripInfo? fromMap(Map<Object?, Object?>? map) {
    if (map == null) {
      return null;
    }
    final key = map['key'];
    final provider = map['provider'];
    final routeKey = map['routeKey'];
    final pathId = map['pathId'];
    if (key is! String ||
        key.isEmpty ||
        provider is! String ||
        routeKey is! int ||
        pathId is! int) {
      return null;
    }
    String? text(Object? value) {
      final trimmed = value is String ? value.trim() : '';
      return trimmed.isEmpty ? null : trimmed;
    }

    return ActiveTripInfo(
      key: key,
      providerName: provider,
      routeKey: routeKey,
      pathId: pathId,
      routeId: text(map['routeId']),
      routeName: text(map['routeName']),
      pathName: text(map['pathName']),
      boardingStopId: map['boardingStopId'] as int?,
      boardingStopName: text(map['boardingStopName']),
      destinationStopId: map['destinationStopId'] as int?,
      destinationStopName: text(map['destinationStopName']),
      tripSessionId: text(map['tripSessionId']),
      hasBoarded: map['hasBoarded'] == true,
      awaitingDestination: map['awaitingDestination'] == true,
    );
  }
}

/// Asks the platform which trip is being tracked; null when none is.
Future<ActiveTripInfo?> currentActiveTrip() async {
  if (kIsWeb) {
    return null;
  }
  switch (defaultTargetPlatform) {
    case TargetPlatform.android:
      return AndroidTripMonitor.activeTrip();
    case TargetPlatform.iOS:
      final activityId = LiveActivityService.activeActivityId;
      if (activityId == null) {
        return null;
      }
      final route = LiveActivityService.activeRoute;
      return ActiveTripInfo(
        key: 'live:$activityId',
        providerName: route?.provider ?? '',
        routeKey: route?.routeKey ?? 0,
        pathId: route?.pathId ?? -1,
        routeName: route?.routeName,
        pathName: route?.pathName,
      );
    default:
      return null;
  }
}
