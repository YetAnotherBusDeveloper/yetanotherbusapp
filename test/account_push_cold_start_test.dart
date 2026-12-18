import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/core/announcement_push_service.dart';
import 'package:taiwanbus_flutter/core/firebase_bootstrap.dart';
import 'package:taiwanbus_flutter/core/remote_trip_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'a local arrival tap survives failed Firebase setup on cold start',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      FlutterLocalNotificationsPlatform.instance =
          AndroidFlutterLocalNotificationsPlugin();
      const channel = MethodChannel(
        'dexterous.com/flutter/local_notifications',
      );
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      addTearDown(() {
        messenger.setMockMethodCallHandler(channel, null);
        debugDefaultTargetPlatformOverride = null;
      });

      const location = '/route/tpe/500?routeId=TPE500&pathId=1&stopId=3';
      const action = RemotePushAction(
        type: arrivalReminderPushType,
        location: location,
      );
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'getNotificationAppLaunchDetails') {
          return {
            'notificationLaunchedApp': true,
            'notificationResponse': {
              'notificationId': 1,
              'notificationResponseType': 0,
              'payload': 'remote:${jsonEncode(action.toPayload())}',
            },
          };
        }
        return null;
      });

      // No platform Firebase handler: this process cannot set up new pushes.
      // A notification posted in an earlier process is still on the device.
      final push = AnnouncementPushService.instance;
      await push.initialize();
      await push.initialize();
      expect((await FirebaseBootstrap.initialize()).messagingReady, isFalse);
      final delivery = push.takePendingRemoteAction();
      expect(delivery?.type, arrivalReminderPushType);
      expect(delivery?.location, location);
      expect(delivery?.requestId, isNull);
      expect(push.takePendingRemoteAction(), isNull);
      expect(calls, ['getNotificationAppLaunchDetails']);
    },
  );
}
