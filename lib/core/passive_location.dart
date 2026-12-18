import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';

const _windowsLocationChannel = MethodChannel(
  'tw.avianjay.taiwanbus.flutter/passive_location',
);

/// Whether a passive feature can read a fix without asking the user.
/// Never cache this decision: access can change in system settings.
Future<bool> hasPassiveLocationAccess() async {
  try {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
      // geolocator_windows 0.2.5 maps even checkPermission to RequestAccessAsync.
      return await _windowsLocationChannel.invokeMethod<bool>('checkAccess') ==
          true;
    }
    final permission = await Geolocator.checkPermission();
    return permission == LocationPermission.whileInUse ||
        permission == LocationPermission.always;
  } catch (_) {
    // A missing runner channel or browser Permissions API is not consent.
    return false;
  }
}
