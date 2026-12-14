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
  bool Function()? stillNeeded,
  @visibleForTesting bool? webOverride,
}) async {
  // A dashboard may have been removed while a platform call was pending.
  // Do not advance a cancelled request to a permission prompt or GPS fix.
  void checkActive() {
    if (stillNeeded?.call() == false) {
      throw StateError('Location request superseded');
    }
  }

  checkActive();
  final isWeb = webOverride ?? kIsWeb;
  if (!await Geolocator.isLocationServiceEnabled()) {
    throw const LocationFailure('定位服務尚未開啟。', serviceDisabled: true);
  }

  checkActive();
  var permission = LocationPermission.unableToDetermine;
  try {
    permission = await Geolocator.checkPermission();
  } catch (_) {
    // The browser may expose geolocation without a usable Permissions API.
    // In that case getCurrentPosition still enforces browser permission.
    if (!isWeb) rethrow;
  }
  checkActive();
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

  checkActive();
  Position? lastKnown;
  try {
    lastKnown = await Geolocator.getLastKnownPosition();
  } catch (_) {
    lastKnown = null;
  }

  checkActive();
  try {
    final fix = Geolocator.getCurrentPosition(
      locationSettings: LocationSettings(
        accuracy: accuracy,
        // geolocator_web 4.1.3 forwards inMicroseconds to the browser's
        // millisecond timeout. The Chrome regression test checks this option
        // at the browser boundary so a plugin update can remove the workaround.
        timeLimit: isWeb
            ? Duration(microseconds: timeLimit.inMilliseconds)
            : timeLimit,
      ),
    );
    return await (isWeb ? fix : fix.timeout(timeLimit));
  } on PermissionDeniedException {
    checkActive();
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
