import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'models.dart';
import 'route_family.dart';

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

  factory TripMonitorStop.fromStop(StopInfo selected, {DateTime? at}) {
    final now = at ?? DateTime.now();
    final stop = _liveAtHandoff(selected, now);
    final fresh = !isStopRealtimeStale(stop, now: now);
    // ETA calculation time identifies observations for the detector. Keep
    // source age separately, so handing off the same stop cannot renew it.
    int? sourceMillis(String? value) =>
        realtimeSourceTime(updatedAt: value, now: now)?.millisecondsSinceEpoch;
    return TripMonitorStop(
      stopId: selected.stopId,
      rawStopId: selected.rawStopId,
      stopName: selected.stopName,
      sequence: selected.sequence,
      lat: selected.lat,
      lon: selected.lon,
      // What the route screen is showing, for the monitor to show too — and,
      // marked apart from it, what the backend observed and when. The screen
      // counts estimates down between refreshes and keeps the last ones up
      // when a refresh fails; neither is the feed saying anything new, and
      // the monitor reads arrivals and departures only from what the feed
      // said (`observedEta`), once per observation (`observedAtMs`).
      liveData: {
        'eta': effectiveStopEtaSeconds(stop, now: now),
        'observedEta': fresh ? stop.sec : null,
        if (fresh) 'updatedAtMs': ?sourceMillis(stop.t),
        // A newer timestamp with no ETA is a departure on Android. A stale
        // snapshot is not evidence that a previously arriving bus left.
        'observedAtMs': fresh
            ? stopRealtimeObservedAt(stop, now: now)?.millisecondsSinceEpoch
            : null,
        // A stop merged from the routes of a family: what each of them
        // observed. The soonest estimate above is the badge; these are what
        // the feed said — an estimate, a bus arriving — each with the moment
        // it said it.
        if (stop.routeObservations.isNotEmpty)
          'observations': [
            for (final observation in stop.routeObservations)
              if (!observation.isStaleAt(now))
                {
                  'source': observation.routeId,
                  'updatedAtMs': ?sourceMillis(observation.updatedAt),
                  'eta': observation.sec,
                  'displayEta': ?observation.displaySecondsAt(now),
                  'atMs': observation
                      .observedAt(now: now)
                      ?.millisecondsSinceEpoch,
                  'arriving': observation.isArriving,
                  'message': observation.msg,
                },
          ],
        'message': fresh ? stop.msg : null,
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

  // Android receives only fresh observations. If one expired since the
  // screen merged them, Android cannot see the old winner or know to pick
  // another one. Re-merge the matched reports at the same handoff instant,
  // without carrying over a bus (or its clock) from the expired route.
  static StopInfo _liveAtHandoff(StopInfo selected, DateTime now) {
    final reports = selected.routeObservations;
    if (selected.etaSnapshot.state != EtaSnapshotState.normal ||
        !reports.any(
          (report) => report.memberStop != null && report.isStaleAt(now),
        )) {
      return selected;
    }
    final current = [
      for (final report in reports)
        if (report.memberStop != null &&
            report.routeId.trim().isNotEmpty &&
            !report.isStaleAt(now) &&
            report.observedAt(now: now) != null &&
            // As in Android's forDisplay: -1 on its own can mean no service.
            (report.sec == null ||
                report.sec! >= 0 ||
                (report.sec == -1 && report.isArriving)))
          report,
    ];
    if (current.isEmpty) {
      return selected.copyWith(etaSnapshot: selected.etaSnapshot.asStale());
    }
    return mergeRouteFamilyStopLiveData(
      current.first.memberStop!,
      [for (final report in current.skip(1)) report.memberStop!],
      baseRouteId: current.first.routeId,
      sharedRouteIds: [for (final report in current.skip(1)) report.routeId],
      at: now,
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

  // A prior screen may finish checking its permissions after another route
  // has taken over the one Android service. Keep the token, never the screen.
  static Object? _owner;

  static Future<void> startOrUpdate(
    TripMonitorSession session, {
    Object? owner,
  }) async {
    if (!_isAndroid) {
      return;
    }
    _owner = owner;
    await _invokeMethod<void>('startOrUpdateTripMonitor', {
      'session': session.toMap(),
    });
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

  /// An explicit app-wide opt-out omits [owner] and stops any route.
  static Future<void> stop({Object? owner, bool preservePause = false}) async {
    if (!_isAndroid || (owner != null && !identical(_owner, owner))) {
      return;
    }
    _owner = null;
    await _invokeMethod<void>('stopTripMonitor', {
      'preservePause': preservePause,
    });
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
