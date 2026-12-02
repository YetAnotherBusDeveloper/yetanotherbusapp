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

@JS('Object.defineProperty')
external void _defineProperty(JSObject object, JSString name, JSObject options);

void main() {
  setUp(() async {
    final previousPlatform = GeolocatorPlatform.instance;
    // Old Safari provides geolocation but has no Permissions API.
    _defineProperty(
      _navigator,
      'permissions'.toJS,
      {'configurable': true}.jsify() as JSObject,
    );
    addTearDown(() {
      _navigator.delete('permissions'.toJS);
      GeolocatorPlatform.instance = previousPlatform;
    });

    GeolocatorPlugin.registerWith(webPluginRegistrar);
    expect(
      await GeolocatorPlatform.instance.checkPermission(),
      LocationPermission.unableToDetermine,
    );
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
    'uses the normal acquisition timeout without the Permissions API',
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
}

void _replaceGetCurrentPosition(JSFunction replacement) {
  final geolocation = _navigator.getProperty<JSObject>('geolocation'.toJS);
  final property = 'getCurrentPosition'.toJS;
  geolocation.setProperty(property, replacement);
  addTearDown(() => geolocation.delete(property));
}
