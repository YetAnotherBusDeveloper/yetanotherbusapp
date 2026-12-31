import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:taiwanbus_flutter/core/announcement_push_service.dart';
import 'package:taiwanbus_flutter/core/push_registration.dart';
import 'package:taiwanbus_flutter/core/trip_monitor_notifications.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('missing iOS Firebase config does not swallow a legacy TestFlight '
      'cold tap or break local boarding actions', () async {
    SharedPreferences.setMockInitialValues({});
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    FlutterLocalNotificationsPlatform.instance =
        IOSFlutterLocalNotificationsPlugin();
    const bridge = MethodChannel(
      'tw.avianjay.taiwanbus.flutter/announcement_push',
    );
    const local = MethodChannel('dexterous.com/flutter/local_notifications');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <String>[];
    var initializations = 0;
    messenger.setMockMethodCallHandler(bridge, (call) async {
      calls.add(call.method);
      return {
        'environment': 'sandbox',
        if (calls.length == 1) 'open': {'announcement_id': 'legacy'},
      };
    });
    messenger.setMockMethodCallHandler(local, (call) async {
      if (call.method == 'initialize') initializations++;
      return false;
    });
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(bridge, null);
      messenger.setMockMethodCallHandler(local, null);
      bridge.setMethodCallHandler(null);
      TripMonitorNotifications.setBoardingActionHandler(null);
    });
    // No firebase_core platform channel or test options in this process.
    final push = AnnouncementPushService.instance;
    await push.initialize();
    expect(push.registration.status, PushStatus.unavailable);
    expect(push.takePendingAnnouncementId(), 'legacy');
    await push.retry();
    expect(push.takePendingAnnouncementId(), isNull);
    expect(calls, ['start', 'start']);
    expect(initializations, 1);
    final answers = <bool>[];
    TripMonitorNotifications.setBoardingActionHandler(
      (value, _) => answers.add(value),
    );
    for (final action in [
      TripMonitorNotifications.boardingActionBoarded,
      TripMonitorNotifications.boardingActionNotBoarded,
      'yabus_trip_review',
    ]) {
      TripMonitorNotifications.handleNotificationResponseForTesting(
        NotificationResponse(
          notificationResponseType:
              NotificationResponseType.selectedNotificationAction,
          actionId: action,
          payload: 'local-prompt',
        ),
      );
    }
    expect(answers, [true, false]);
  });
}
