import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:taiwanbus_flutter/core/user_location.dart';

class _HangingCurrentPosition extends GeolocatorPlatform {
  _HangingCurrentPosition(this.lastKnown, {this.serviceEnabled = true});

  final Position? lastKnown;
  final bool serviceEnabled;

  @override
  Future<bool> isLocationServiceEnabled() async => serviceEnabled;

  @override
  Future<LocationPermission> checkPermission() async =>
      LocationPermission.whileInUse;

  @override
  Future<Position?> getLastKnownPosition({
    bool forceLocationManager = false,
  }) async => lastKnown;

  @override
  Future<Position> getCurrentPosition({LocationSettings? locationSettings}) =>
      Completer<Position>().future;
}

class _DeniedPosition extends _HangingCurrentPosition {
  _DeniedPosition(this.permission) : super(null);

  final LocationPermission permission;

  @override
  Future<LocationPermission> checkPermission() async => permission;

  @override
  Future<LocationPermission> requestPermission() async => permission;

  @override
  Future<Position> getCurrentPosition({LocationSettings? locationSettings}) {
    throw StateError('Must not request a position without permission');
  }
}

/// Browser first visit: permission reads as `denied` (prompt) and
/// `requestPermission()` would block on a fix, so it must not be called.
class _WebPrompt extends _HangingCurrentPosition {
  _WebPrompt(this.result, {this.afterwards = LocationPermission.denied})
    : super(null);

  final Future<Position> Function() result;

  /// What `checkPermission()` reports once the prompt has been answered.
  final LocationPermission afterwards;
  bool answered = false;

  @override
  Future<LocationPermission> checkPermission() async =>
      answered ? afterwards : LocationPermission.denied;

  @override
  Future<LocationPermission> requestPermission() =>
      throw StateError('Web must not call requestPermission');

  @override
  Future<Position> getCurrentPosition({LocationSettings? locationSettings}) =>
      result();
}

/// geolocator_web 4.1.3: no cached fix API, but a current fix works.
class _NoLastKnown extends _HangingCurrentPosition {
  _NoLastKnown(this.fix) : super(null);

  final Position fix;

  @override
  Future<Position?> getLastKnownPosition({
    bool forceLocationManager = false,
  }) => throw UnsupportedError('getLastKnownPosition is not supported');

  @override
  Future<Position> getCurrentPosition({LocationSettings? locationSettings}) async =>
      fix;
}

Position _position() => Position(
  latitude: 25.033,
  longitude: 121.5654,
  timestamp: DateTime(2026, 9, 21),
  altitude: 0,
  altitudeAccuracy: 0,
  accuracy: 20,
  heading: 0,
  headingAccuracy: 0,
  speed: 0,
  speedAccuracy: 0,
);

void main() {
  for (final permission in [
    LocationPermission.denied,
    LocationPermission.deniedForever,
  ]) {
    test('reports $permission as a permission failure', () async {
      final original = GeolocatorPlatform.instance;
      GeolocatorPlatform.instance = _DeniedPosition(permission);
      addTearDown(() => GeolocatorPlatform.instance = original);

      await expectLater(
        resolveUserPosition(),
        throwsA(
          isA<LocationFailure>()
              .having(
                (error) => error.permissionDenied,
                'permissionDenied',
                true,
              )
              .having(
                (error) => error.deniedForever,
                'deniedForever',
                permission == LocationPermission.deniedForever,
              ),
        ),
      );
    });
  }

  test('reports when the device location service is switched off', () async {
    final original = GeolocatorPlatform.instance;
    GeolocatorPlatform.instance = _HangingCurrentPosition(
      null,
      serviceEnabled: false,
    );
    addTearDown(() => GeolocatorPlatform.instance = original);

    await expectLater(
      resolveUserPosition(),
      throwsA(
        isA<LocationFailure>()
            .having((failure) => failure.message, 'message', '定位服務尚未開啟。')
            .having(
              (failure) => failure.serviceDisabled,
              'serviceDisabled',
              isTrue,
            ),
      ),
    );
  });

  test('a hanging current fix falls back to the last known position', () async {
    final original = GeolocatorPlatform.instance;
    final lastKnown = _position();
    GeolocatorPlatform.instance = _HangingCurrentPosition(lastKnown);
    addTearDown(() => GeolocatorPlatform.instance = original);

    final position = await resolveUserPosition(
      timeLimit: const Duration(milliseconds: 10),
    );

    expect(position, same(lastKnown));
  });

  test(
    'a hanging current fix fails after the limit without a fallback',
    () async {
      final original = GeolocatorPlatform.instance;
      GeolocatorPlatform.instance = _HangingCurrentPosition(null);
      addTearDown(() => GeolocatorPlatform.instance = original);

      await expectLater(
        resolveUserPosition(timeLimit: const Duration(milliseconds: 10)),
        throwsA(
          isA<LocationFailure>().having(
            (failure) => failure.message,
            'message',
            '目前無法取得定位，請稍後再試。',
          ),
        ),
      );
    },
  );

  group('web first visit', () {
    for (final (after, forever) in [
      (LocationPermission.deniedForever, true),
      (LocationPermission.denied, false),
    ]) {
      test('a refused prompt reports the settled state ($after)', () async {
        final original = GeolocatorPlatform.instance;
        late _WebPrompt platform;
        platform = _WebPrompt(() {
          platform.answered = true;
          throw const PermissionDeniedException('denied');
        }, afterwards: after);
        GeolocatorPlatform.instance = platform;
        addTearDown(() => GeolocatorPlatform.instance = original);

        await expectLater(
          resolveUserPosition(webOverride: true),
          throwsA(
            isA<LocationFailure>()
                .having((f) => f.permissionDenied, 'permissionDenied', true)
                .having((f) => f.deniedForever, 'deniedForever', forever),
          ),
        );
      });
    }
  });

  group('timeLimitedLocationSettings', () {
    test('passes the limit through unchanged off the web', () {
      final settings = timeLimitedLocationSettings(
        accuracy: LocationAccuracy.medium,
        timeLimit: const Duration(seconds: 5),
        webOverride: false,
      );
      expect(settings.accuracy, LocationAccuracy.medium);
      expect(settings.timeLimit, const Duration(seconds: 5));
    });

    test('scales the limit so the browser gets milliseconds', () {
      final settings = timeLimitedLocationSettings(
        accuracy: LocationAccuracy.low,
        timeLimit: const Duration(seconds: 5),
        webOverride: true,
      );
      expect(settings.accuracy, LocationAccuracy.low);
      // geolocator_web reads inMicroseconds as the browser's millisecond
      // timeout, so 5 s must arrive as 5000.
      expect(settings.timeLimit!.inMicroseconds, 5000);
    });
  });

  group('lastKnownPositionOrNull', () {
    test('returns the cached fix when the platform has one', () async {
      final original = GeolocatorPlatform.instance;
      final cached = _position();
      GeolocatorPlatform.instance = _HangingCurrentPosition(cached);
      addTearDown(() => GeolocatorPlatform.instance = original);

      expect(await lastKnownPositionOrNull(), same(cached));
    });

    test('returns null when the platform cannot read a cached fix', () async {
      final original = GeolocatorPlatform.instance;
      GeolocatorPlatform.instance = _NoLastKnown(_position());
      addTearDown(() => GeolocatorPlatform.instance = original);

      expect(await lastKnownPositionOrNull(), isNull);
    });

    test('an unsupported cached fix still lets the current fix through', () async {
      final original = GeolocatorPlatform.instance;
      final fix = _position();
      GeolocatorPlatform.instance = _NoLastKnown(fix);
      addTearDown(() => GeolocatorPlatform.instance = original);

      expect(await resolveUserPosition(), same(fix));
    });
  });
}
