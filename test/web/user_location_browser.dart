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
    GeolocatorPlatform.instance = _UnqueryableWebLocation(
      GeolocatorPlatform.instance,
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

// Model an unreadable permission without bypassing the plugin's real browser
// position call. The debug JS compiler rejects a missing navigator.permissions
// at plugin registration because package:web declares its getter non-nullable.
class _UnqueryableWebLocation extends GeolocatorPlatform {
  _UnqueryableWebLocation(this.browser);

  final GeolocatorPlatform browser;

  @override
  Future<bool> isLocationServiceEnabled() => browser.isLocationServiceEnabled();

  @override
  Future<LocationPermission> checkPermission() async =>
      LocationPermission.unableToDetermine;

  @override
  Future<Position> getCurrentPosition({LocationSettings? locationSettings}) =>
      browser.getCurrentPosition(locationSettings: locationSettings);
}

void _replaceGetCurrentPosition(JSFunction replacement) {
  final geolocation = _navigator.getProperty<JSObject>('geolocation'.toJS);
  final property = 'getCurrentPosition'.toJS;
  geolocation.setProperty(property, replacement);
  addTearDown(() => geolocation.delete(property));
}
