import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/core/ios_widget_integration.dart';
import 'package:taiwanbus_flutter/core/models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('tw.avianjay.taiwanbus.flutter/ios_widgets');

  test('sends groups with their order for the Apple Watch app', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    MethodCall? sent;
    messenger.setMockMethodCallHandler(channel, (call) async {
      sent = call;
      return null;
    });
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(channel, null);
    });

    await IOSWidgetIntegration.syncFavoriteGroups({
      '通勤': const [
        FavoriteStation(
          provider: BusProvider.tpe,
          stationId: 'TPE1895',
          stationName: '臺北車站',
        ),
      ],
      '回家': const [],
    });

    expect(sent?.method, 'syncFavoriteGroups');
    final arguments = sent!.arguments as Map;
    expect(arguments['order'], ['通勤', '回家']);
    expect((jsonDecode(arguments['json'] as String) as Map).keys, [
      '通勤',
      '回家',
    ]);
  });
}
