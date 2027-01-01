import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

import 'transit_repository.dart';

/// A location attempt that failed for a reason worth telling the user about.
class LocationFailure implements Exception {
  const LocationFailure(
    this.message, {
    this.deniedForever = false,
    this.permissionDenied = false,
    this.serviceDisabled = false,
  });

  final String message;

  /// The user has to go into system settings; asking again will not help.
  final bool deniedForever;

  /// Location access was denied, including when requesting again is possible.
  final bool permissionDenied;

  /// The device-wide location switch is off, so app permission settings alone
  /// cannot resolve the failure.
  final bool serviceDisabled;

  @override
  String toString() => message;
}

/// Resolves the device's position, throwing [LocationFailure] with a
/// ready-to-show Traditional Chinese message when it cannot.
///
/// This is the same service-check → permission → last-known → current-position
/// sequence that eight screens each hand-roll today (`nearby_screen.dart:58`,
/// `bus_map_screen.dart:636`, `youbike_screen.dart:111`, and friends). New code
/// should call this; migrating the existing eight is separate cleanup.
///
/// On web, getting the position directly lets the browser handle both the
/// permission prompt and the fix. The browser's [timeLimit] applies to the fix
/// after permission is granted, including without the Permissions API.
Future<Position> resolveUserPosition({
  Duration timeLimit = const Duration(seconds: 6),
  LocationAccuracy accuracy = LocationAccuracy.medium,
  @visibleForTesting bool? webOverride,
}) async {
  final isWeb = webOverride ?? kIsWeb;
  if (!await Geolocator.isLocationServiceEnabled()) {
    throw const LocationFailure('定位服務尚未開啟。', serviceDisabled: true);
  }

  var permission = LocationPermission.unableToDetermine;
  try {
    permission = await Geolocator.checkPermission();
  } catch (_) {
    // The browser may expose geolocation without a usable Permissions API.
    // In that case getCurrentPosition still enforces browser permission.
    if (!isWeb) rethrow;
  }
  if (permission == LocationPermission.denied && !isWeb) {
    permission = await Geolocator.requestPermission();
  }
  if (permission == LocationPermission.deniedForever) {
    throw const LocationFailure(
      '沒有取得定位權限。',
      deniedForever: true,
      permissionDenied: true,
    );
  }
  if (permission == LocationPermission.denied && !isWeb) {
    throw const LocationFailure('沒有取得定位權限。', permissionDenied: true);
  }

  final lastKnown = await lastKnownPositionOrNull();

  try {
    final fix = Geolocator.getCurrentPosition(
      locationSettings: timeLimitedLocationSettings(
        accuracy: accuracy,
        timeLimit: timeLimit,
        webOverride: isWeb,
      ),
    );
    return await (isWeb ? fix : fix.timeout(timeLimit));
  } on PermissionDeniedException {
    var forever = false;
    try {
      forever =
          await Geolocator.checkPermission() ==
          LocationPermission.deniedForever;
    } catch (_) {}
    throw LocationFailure(
      '沒有取得定位權限。',
      deniedForever: forever,
      permissionDenied: true,
    );
  } catch (_) {
    if (lastKnown != null) {
      return lastKnown;
    }
    throw const LocationFailure('目前無法取得定位，請稍後再試。');
  }
}

/// The platform's cached fix, or `null` when there is none or it cannot be
/// read.
///
/// geolocator_web 4.1.3 does not implement `getLastKnownPosition` and throws.
/// A flow that awaits it unguarded never reaches its `getCurrentPosition`
/// request on the web, so always read the cached fix through this.
Future<Position?> lastKnownPositionOrNull() async {
  try {
    return await Geolocator.getLastKnownPosition();
  } catch (_) {
    return null;
  }
}

/// [LocationSettings] for a single fix that should give up after [timeLimit].
///
/// Use this instead of building `LocationSettings(timeLimit: ...)` by hand.
/// geolocator_web 4.1.3 forwards `timeLimit.inMicroseconds` to the browser's
/// millisecond `timeout`, so a plain five-second limit makes the browser wait
/// about 83 minutes before giving up. On web the limit is pre-scaled so the
/// browser receives the intended milliseconds; elsewhere it is passed as is.
/// The Chrome regression test checks the value at the browser boundary, so a
/// plugin update that fixes the conversion will fail it and this can go.
LocationSettings timeLimitedLocationSettings({
  required Duration timeLimit,
  LocationAccuracy accuracy = LocationAccuracy.best,
  @visibleForTesting bool? webOverride,
}) {
  final isWeb = webOverride ?? kIsWeb;
  return LocationSettings(
    accuracy: accuracy,
    timeLimit: isWeb
        ? Duration(microseconds: timeLimit.inMilliseconds)
        : timeLimit,
  );
}

/// The device's position when the app may already use it, or null.
///
/// For screens that only become a little better with a position: this never
/// asks for permission, and prefers a recent fix over making the user wait.
Future<Position?> knownUserPosition({
  Duration timeLimit = const Duration(seconds: 3),
}) async {
  try {
    final permission = await Geolocator.checkPermission();
    if (permission != LocationPermission.always &&
        permission != LocationPermission.whileInUse) {
      return null;
    }
    try {
      final lastKnown = await Geolocator.getLastKnownPosition();
      if (lastKnown != null &&
          DateTime.now().difference(lastKnown.timestamp).abs() <
              const Duration(minutes: 10)) {
        return lastKnown;
      }
    } catch (_) {
      // Not available on every platform.
    }
    return await resolveUserPosition(timeLimit: timeLimit);
  } catch (_) {
    return null;
  }
}

/// A station plus how far the user is from it.
class NearestRailStation {
  const NearestRailStation({
    required this.station,
    required this.distanceMeters,
  });

  final RailStation station;
  final double distanceMeters;
}

/// Closest station to the given point, or `null` if none has coordinates.
///
/// Linear scan over roughly 240 TRA (or 12 THSR) stations — cheap enough that
/// an index would be premature. Uses `Geolocator.distanceBetween` rather than
/// adding a fifth great-circle helper to this codebase.
NearestRailStation? nearestRailStation(
  List<RailStation> stations, {
  required double latitude,
  required double longitude,
}) {
  NearestRailStation? best;
  for (final station in stations) {
    if (station.lat == 0 && station.lon == 0) {
      continue;
    }
    final distance = Geolocator.distanceBetween(
      latitude,
      longitude,
      station.lat,
      station.lon,
    );
    if (best == null || distance < best.distanceMeters) {
      best = NearestRailStation(station: station, distanceMeters: distance);
    }
  }
  return best;
}
