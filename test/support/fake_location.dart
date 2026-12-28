import 'package:geolocator/geolocator.dart';

/// A device at Ximen in Taipei, with location access that tests can change.
class FakeLocation extends GeolocatorPlatform {
  FakeLocation({this.permission = LocationPermission.whileInUse});

  LocationPermission permission;

  /// What the user answers when asked.
  LocationPermission answer = LocationPermission.whileInUse;
  int requests = 0;

  @override
  Future<bool> isLocationServiceEnabled() async => true;

  @override
  Future<LocationPermission> checkPermission() async => permission;

  @override
  Future<LocationPermission> requestPermission() async {
    requests++;
    return permission = answer;
  }

  @override
  Future<Position?> getLastKnownPosition({
    bool forceLocationManager = false,
  }) async => null;

  @override
  Future<Position> getCurrentPosition({
    LocationSettings? locationSettings,
  }) async => Position(
    latitude: 25.0421,
    longitude: 121.5082,
    timestamp: DateTime.now(),
    accuracy: 1,
    altitude: 0,
    altitudeAccuracy: 0,
    heading: 0,
    headingAccuracy: 0,
    speed: 0,
    speedAccuracy: 0,
  );
}
