import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'active_trip.dart';
import 'models.dart';

enum AndroidBackgroundLocationPermissionRequestStatus {
  granted,
  denied,
  openedSettings,
  unavailable,
}

class AndroidDeviceInfo {
  const AndroidDeviceInfo({
    required this.manufacturer,
    required this.brand,
    required this.sdkVersion,
    this.samsungPlatformVersion,
  });

  final String manufacturer;
  final String brand;
  final int sdkVersion;
  final int? samsungPlatformVersion;
}

class TripMonitorStop {
  const TripMonitorStop({
    required this.stopId,
    required this.stopName,
    required this.sequence,
    required this.lat,
    required this.lon,
    this.rawStopId,
    this.liveData,
  });

  factory TripMonitorStop.fromStop(StopInfo stop) {
    final now = DateTime.now();
    final fresh = !isStopRealtimeStale(stop, now: now);
    return TripMonitorStop(
      stopId: stop.stopId,
      rawStopId: stop.rawStopId,
      stopName: stop.stopName,
      sequence: stop.sequence,
      lat: stop.lat,
      lon: stop.lon,
      // What the route screen is showing, for the monitor to show too — and,
      // marked apart from it, what the backend observed and when. The screen
      // counts estimates down between refreshes and keeps the last ones up
      // when a refresh fails; neither is the feed saying anything new, and
      // the monitor reads arrivals and departures only from what the feed
      // said (`observedEta`), once per observation (`observedAtMs`).
      liveData: {
        'eta': effectiveStopEtaSeconds(stop, now: now),
        'observedEta': stop.sec,
        'observedAtMs': stopRealtimeObservedAt(
          stop,
          now: now,
        )?.millisecondsSinceEpoch,
        // A stop merged from the routes of a family: what each of them
        // observed. The soonest estimate above is the badge; these are what
        // the feed said — an estimate, a bus arriving — each with the moment
        // it said it.
        if (stop.routeObservations.isNotEmpty)
          'observations': [
            for (final observation in stop.routeObservations)
              {
                'source': observation.routeId,
                'eta': observation.sec,
                'atMs': observation
                    .observedAt(now: now)
                    ?.millisecondsSinceEpoch,
                'arriving': observation.isArriving,
                'message': observation.msg,
              },
          ],
        'message': stop.msg,
        'buses': [
          if (fresh)
            for (final bus in stop.buses) {'id': bus.id},
        ],
        // Every entry, as the feed has it. Whether a bus is at the stop is
        // for the monitor to judge, and it needs what the feed says for that:
        // `is_arriving`, and the entries that carry no plate — a bus the feed
        // has at the stop without naming it is still a bus at the stop.
        'etas': [
          if (fresh)
            for (final eta in stop.etas)
              {
                'plate': normalizeBusVehicleId(eta.vehicleId) == null
                    ? null
                    : eta.vehicleId,
                'eta': normalizeBusVehicleId(eta.vehicleId) == null
                    ? eta.sec
                    : effectiveStopEtaSecondsForVehicle(
                        stop,
                        eta.vehicleId,
                        now: now,
                      ),
                'observedEta': eta.sec,
                'message': eta.msg,
                'is_arriving': eta.isArriving,
                // Which routes of the family list it: what is said of the
                // bus is as old as their observations.
                if (eta.routeIds.isNotEmpty) 'routes': eta.routeIds,
              },
        ],
      },
    );
  }

  final int stopId;
  final String? rawStopId;
  final String stopName;
  final int sequence;
  final double lat;
  final double lon;
  final Map<String, Object?>? liveData;

  Map<String, Object?> toMap() {
    return {
      'stopId': stopId,
      'rawStopId': rawStopId,
      'stopName': stopName,
      'sequence': sequence,
      'lat': lat,
      'lon': lon,
      if (liveData != null) 'liveData': liveData,
    };
  }
}

class TripMonitorSession {
  const TripMonitorSession({
    required this.providerName,
    required this.routeKey,
    this.routeId,
    this.familyRouteIds = const [],
    required this.routeName,
    required this.pathId,
    required this.pathName,
    required this.appInForeground,
    required this.backgroundLocationAlwaysGranted,
    required this.stops,
    this.initialLatitude,
    this.initialLongitude,
    this.initialLocationTimestampMs,
    this.boardingStopId,
    this.boardingStopName,
    this.destinationStopId,
    this.destinationStopName,
    this.tripSessionId,
  });

  final String providerName;
  final int routeKey;
  final String? routeId;
  final List<String> familyRouteIds;
  final String routeName;
  final int pathId;
  final String pathName;
  final bool appInForeground;
  final bool backgroundLocationAlwaysGranted;
  final List<TripMonitorStop> stops;
  final double? initialLatitude;
  final double? initialLongitude;

  /// When the initial position was measured, in epoch milliseconds. The route
  /// screen's last fix can be minutes old by the time a trip starts, and the
  /// monitor must not mistake where the rider was for where they are.
  final int? initialLocationTimestampMs;
  final int? boardingStopId;
  final String? boardingStopName;
  final int? destinationStopId;
  final String? destinationStopName;

  /// New each time the rider sets the trip up on the route screen, by
  /// choosing where to board or get off; null for a trip the screen did not
  /// set up, such as one it is opened on again. A pause the monitor made on
  /// one setting-up does not hold off the next, even to the same stops.
  final String? tripSessionId;

  Map<String, Object?> toMap() {
    return {
      'provider': providerName,
      'routeKey': routeKey,
      'routeId': routeId,
      'familyRouteIds': familyRouteIds,
      'routeName': routeName,
      'pathId': pathId,
      'pathName': pathName,
      'appInForeground': appInForeground,
      'backgroundLocationAlwaysGranted': backgroundLocationAlwaysGranted,
      'initialLatitude': initialLatitude,
      'initialLongitude': initialLongitude,
      'initialLocationTimestampMs': initialLocationTimestampMs,
      'boardingStopId': boardingStopId,
      'boardingStopName': boardingStopName,
      'destinationStopId': destinationStopId,
      'destinationStopName': destinationStopName,
      'tripSessionId': tripSessionId,
      'stops': stops.map((stop) => stop.toMap()).toList(),
    };
  }
}

enum TripMonitorStartStatus {
  /// The monitor is tracking the trip; see [TripMonitorStartOutcome.tripSessionId].
  started,

  /// A pause the rider made on this trip holds it off.
  paused,

  /// Another trip is active and was left as it was.
  activeTrip,

  /// Android would not run the monitor; see [TripMonitorStartOutcome.reason].
  failed,

  /// Nothing was heard back, and nothing tracked shows the trip started.
  unknown,
}

/// What became of a start: not that it was sent, but whether the monitor took
/// up this trip.
@immutable
class TripMonitorStartOutcome {
  const TripMonitorStartOutcome(
    this.status, {
    this.reason,
    this.tripSessionId,
    this.tripKey,
    this.activeTrip,
  });

  static const unknown = TripMonitorStartOutcome(
    TripMonitorStartStatus.unknown,
  );

  final TripMonitorStartStatus status;

  /// For [TripMonitorStartStatus.failed]: `permission_required` or `other`.
  final String? reason;

  /// The setting-up now tracked, for [TripMonitorStartStatus.started].
  final String? tripSessionId;

  /// [ActiveTripInfo.key] of the trip now tracked.
  final String? tripKey;

  /// The trip left alone, for [TripMonitorStartStatus.activeTrip].
  final ActiveTripInfo? activeTrip;

  static TripMonitorStartOutcome fromMap(Map<Object?, Object?>? map) {
    if (map == null) {
      return unknown;
    }
    final status = switch (map['status']) {
      'started' => TripMonitorStartStatus.started,
      'paused' => TripMonitorStartStatus.paused,
      'active_trip' => TripMonitorStartStatus.activeTrip,
      'failed' => TripMonitorStartStatus.failed,
      _ => TripMonitorStartStatus.unknown,
    };
    final activeTrip = map['activeTrip'];
    return TripMonitorStartOutcome(
      status,
      reason: map['reason'] as String?,
      tripSessionId: map['tripSessionId'] as String?,
      tripKey: map['tripKey'] as String?,
      activeTrip: activeTrip is Map
          ? ActiveTripInfo.fromMap(activeTrip.cast<Object?, Object?>())
          : null,
    );
  }
}

class AndroidTripMonitor {
  AndroidTripMonitor._();

  static const _channel = MethodChannel(
    'tw.avianjay.taiwanbus.flutter/trip_monitor',
  );

  static bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<T?> _invokeMethod<T>(
    String method, [
    Map<String, Object?>? arguments,
  ]) async {
    if (!_isAndroid) {
      return null;
    }
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } catch (_) {
      // The activity/engine can briefly detach during lifecycle transitions.
      return null;
    }
  }

  static Future<bool> requestNotificationPermission() async {
    if (!_isAndroid) {
      return false;
    }
    return await _invokeMethod<bool>('requestNotificationPermission') ?? false;
  }

  static Future<AndroidBackgroundLocationPermissionRequestStatus>
  requestBackgroundLocationPermission() async {
    if (!_isAndroid) {
      return AndroidBackgroundLocationPermissionRequestStatus.unavailable;
    }
    final status = await _invokeMethod<String>(
      'requestBackgroundLocationPermission',
    );
    return switch (status) {
      'granted' => AndroidBackgroundLocationPermissionRequestStatus.granted,
      'opened_settings' =>
        AndroidBackgroundLocationPermissionRequestStatus.openedSettings,
      'denied' => AndroidBackgroundLocationPermissionRequestStatus.denied,
      _ => AndroidBackgroundLocationPermissionRequestStatus.unavailable,
    };
  }

  static Future<void> startOrUpdate(TripMonitorSession session) async {
    if (!_isAndroid) {
      return;
    }
    await _invokeMethod<void>('startOrUpdateTripMonitor', {
      'session': session.toMap(),
    });
  }

  /// Starts [session] and waits to hear whether the monitor took it up.
  ///
  /// With [guardActiveTrip], another trip being tracked is left alone unless
  /// it is the one [replaceTripKey] names; the check is made by the service
  /// as it takes the start, so two starts arriving together cannot each
  /// replace the other. A start not heard back from is judged by what is
  /// tracked afterwards: started only if it is [session]'s setting-up.
  static Future<TripMonitorStartOutcome> startChecked(
    TripMonitorSession session, {
    bool guardActiveTrip = true,
    String? replaceTripKey,
  }) async {
    if (!_isAndroid) {
      return const TripMonitorStartOutcome(
        TripMonitorStartStatus.failed,
        reason: 'other',
      );
    }
    final outcome = TripMonitorStartOutcome.fromMap(
      await _invokeMethod<Map<Object?, Object?>>('startTripMonitorChecked', {
        'session': session.toMap(),
        'guardActiveTrip': guardActiveTrip,
        'replaceTripKey': replaceTripKey,
      }),
    );
    if (outcome.status != TripMonitorStartStatus.unknown) {
      return outcome;
    }
    final active = await activeTrip();
    if (active != null && _tracksSetup(active, session)) {
      return TripMonitorStartOutcome(
        TripMonitorStartStatus.started,
        tripSessionId: session.tripSessionId,
        tripKey: active.key,
      );
    }
    return outcome;
  }

  static bool _tracksSetup(ActiveTripInfo active, TripMonitorSession session) =>
      session.tripSessionId != null &&
      !active.awaitingDestination &&
      active.tripSessionId == session.tripSessionId &&
      active.providerName == session.providerName &&
      active.routeKey == session.routeKey &&
      active.pathId == session.pathId &&
      active.boardingStopId == session.boardingStopId &&
      active.destinationStopId == session.destinationStopId;

  /// The trip being tracked (or a ride paused on board for a destination);
  /// null when there is none or it cannot be told.
  static Future<ActiveTripInfo?> activeTrip() async {
    if (!_isAndroid) {
      return null;
    }
    return ActiveTripInfo.fromMap(
      await _invokeMethod<Map<Object?, Object?>>('getActiveTrip'),
    );
  }

  static Future<void> setAppInForeground(bool value) async {
    if (!_isAndroid) {
      return;
    }
    await _invokeMethod<void>('setTripMonitorAppInForeground', {
      'appInForeground': value,
    });
  }

  static Future<void> pause(
    TripMonitorSession session, {
    String reason = 'user',
  }) async {
    if (!_isAndroid) {
      return;
    }
    await _invokeMethod<void>('pauseTripMonitor', {
      'session': session.toMap(),
      'reason': reason,
    });
  }

  static Future<void> resume() async {
    if (!_isAndroid) {
      return;
    }
    await _invokeMethod<void>('resumeTripMonitor');
  }

  static Future<bool> isPausedFor(TripMonitorSession session) async {
    if (!_isAndroid) {
      return false;
    }
    return await _invokeMethod<bool>('isTripMonitorPaused', {
          'session': session.toMap(),
        }) ??
        false;
  }

  static Future<void> stop() async {
    if (!_isAndroid) {
      return;
    }
    await _invokeMethod<void>('stopTripMonitor');
  }

  /// Only release the setup acknowledged by a late checked start. Never
  /// fall back to stopping a different setup if the channel is unavailable.
  static Future<void> stopIfCurrent(String? tripKey) async {
    if (tripKey == null || tripKey.isEmpty) return;
    await _invokeMethod<void>('stopTripMonitorIfCurrent', {'tripKey': tripKey});
  }

  /// Stops the trip being tracked if it was set up as one of
  /// [tripSessionIds] ([TripMonitorSession.tripSessionId]); any other is left
  /// alone. Taken in turn with the starts sent before it, so one of those
  /// still on its way is stopped as well.
  static Future<void> release(Iterable<String> tripSessionIds) async {
    final ids = tripSessionIds.toList();
    if (!_isAndroid || ids.isEmpty) {
      return;
    }
    await _invokeMethod<void>('releaseTripMonitor', {'tripSessionIds': ids});
  }

  static Future<AndroidDeviceInfo?> getAndroidDeviceInfo() async {
    if (!_isAndroid) {
      return null;
    }
    final result = await _invokeMethod<Map<Object?, Object?>>(
      'getAndroidDeviceInfo',
    );
    if (result == null) return null;
    return AndroidDeviceInfo(
      manufacturer: result['manufacturer'] as String? ?? '',
      brand: result['brand'] as String? ?? '',
      sdkVersion: result['sdkVersion'] as int? ?? 0,
      samsungPlatformVersion: result['samsungPlatformVersion'] as int?,
    );
  }

  static Future<void> openNotificationChannelSettings() async {
    if (!_isAndroid) {
      return;
    }
    await _invokeMethod<void>('openNotificationChannelSettings');
  }

  static Future<bool> openSamsungLiveNotificationSettings() async {
    if (!_isAndroid) {
      return false;
    }
    return await _invokeMethod<bool>('openSamsungLiveNotificationSettings') ??
        false;
  }
}
