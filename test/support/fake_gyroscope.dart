import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// A phone that lies still. Without this the welcome asks a sensor that does
/// not exist in tests.
void fakeGyroscope() {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const base = 'dev.fluttercommunity.plus/sensors';
  messenger
    ..setMockMethodCallHandler(
      const MethodChannel('$base/method'),
      (_) async => null,
    )
    ..setMockStreamHandler(
      const EventChannel('$base/gyroscope'),
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
}
