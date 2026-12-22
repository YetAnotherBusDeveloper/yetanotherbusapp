// Run with flutter test --platform chrome test/web/user_location_browser.dart.
import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_web_plugins/flutter_web_plugins.dart';
import 'package:geolocator_web/geolocator_web.dart';
import 'package:taiwanbus_flutter/core/user_location.dart';

@JS('navigator')
external JSObject get _navigator;

void main() {
  setUp(() {
    final previousPlatform = GeolocatorPlatform.instance;
    addTearDown(() => GeolocatorPlatform.instance = previousPlatform);
    GeolocatorPlugin.registerWith(webPluginRegistrar);

    // Keep the Permissions object available for debug JS plugin registration,
    // but simulate a browser where the permission cannot be queried.
    final permissions = _navigator.getProperty<JSObject>('permissions'.toJS);
    final query = 'query'.toJS;
    JSPromise<JSAny?> rejectQuery(JSObject descriptor) =>
        Future<JSAny?>.error(StateError('Permission unavailable')).toJS;
    permissions.setProperty(query, rejectQuery.toJS);
    addTearDown(() => permissions.delete(query));
  });

  test('allows a prompt to outlast the position timeout', () async {
    const limit = Duration(milliseconds: 20);
    final pendingPrompt = Completer<int>();
    final answerPrompt = Completer<void>();
    _replaceGetCurrentPosition(
      (JSFunction success, JSFunction error, JSObject options) {
        pendingPrompt.complete(
          options.getProperty<JSNumber>('timeout'.toJS).toDartInt,
        );
        unawaited(
          answerPrompt.future.then((_) {
            success.callAsFunction(
              null,
              {
                'timestamp': 1000,
                'coords': {
                  'latitude': 25.033,
                  'longitude': 121.5654,
                  'accuracy': 20.0,
                },
              }.jsify(),
            );
          }),
        );
      }.toJS,
    );

    final result = resolveUserPosition(timeLimit: limit);
    final check = expectLater(
      result,
      completion(
        isA<Position>().having((fix) => fix.latitude, 'latitude', 25.033),
      ),
    );
    final timeout = await pendingPrompt.future;
    await Future<void>.delayed(limit * 3);
    answerPrompt.complete();
    await check;
    expect(timeout, 20);
  });

  test(
    'uses the normal acquisition timeout when permission cannot be queried',
    () async {
      int? timeout;
      _replaceGetCurrentPosition(
        (JSFunction success, JSFunction error, JSObject options) {
          timeout = options.getProperty<JSNumber>('timeout'.toJS).toDartInt;
          error.callAsFunction(
            null,
            {'code': 3, 'message': 'Position acquisition timed out'}.jsify(),
          );
        }.toJS,
      );

      await expectLater(
        resolveUserPosition(),
        throwsA(
          isA<LocationFailure>()
              .having(
                (failure) => failure.permissionDenied,
                'permissionDenied',
                false,
              )
              .having(
                (failure) => failure.message,
                'message',
                '目前無法取得定位，請稍後再試。',
              ),
        ),
      );
      expect(timeout, 6000);
    },
  );

  test(
    'a hand-built fix request gives the browser its intended timeout',
    () async {
      int? timeout;
      _replaceGetCurrentPosition(
        (JSFunction success, JSFunction error, JSObject options) {
          timeout = options.getProperty<JSNumber>('timeout'.toJS).toDartInt;
          error.callAsFunction(
            null,
            {'code': 3, 'message': 'Position acquisition timed out'}.jsify(),
          );
        }.toJS,
      );

      // The screens that do not go through resolveUserPosition (home, search,
      // onboarding, route detail, weather) build their settings with this.
      await expectLater(
        GeolocatorPlatform.instance.getCurrentPosition(
          locationSettings: timeLimitedLocationSettings(
            accuracy: LocationAccuracy.medium,
            timeLimit: const Duration(seconds: 5),
          ),
        ),
        throwsA(anything),
      );
      expect(timeout, 5000);
    },
  );

  test('the plugin has no cached fix, and reading it does not throw', () async {
    // Onboarding, route detail and the route bus map read the cached fix
    // before asking for a current one. If this ever throws on the web, those
    // flows stop before they request a position.
    // geolocator_web throws synchronously, before any Future exists.
    expect(
      () => GeolocatorPlatform.instance.getLastKnownPosition(),
      throwsUnsupportedError,
    );
    expect(await lastKnownPositionOrNull(), isNull);
  });
}

void _replaceGetCurrentPosition(JSFunction replacement) {
  final geolocation = _navigator.getProperty<JSObject>('geolocation'.toJS);
  final property = 'getCurrentPosition'.toJS;
  geolocation.setProperty(property, replacement);
  addTearDown(() => geolocation.delete(property));
}
