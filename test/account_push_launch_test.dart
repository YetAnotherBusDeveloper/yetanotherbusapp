import 'dart:async';
import 'dart:convert';

// The stand-in Firebase ships for tests like this one.
// ignore: depend_on_referenced_packages
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:taiwanbus_flutter/core/announcement_push_service.dart';
import 'package:taiwanbus_flutter/core/auth_token_store.dart';
import 'package:taiwanbus_flutter/core/remote_trip_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('PR #136: open before permissions; serialize account binding with '
      'rotation so an older registration cannot win', () async {
    const messaging = MethodChannel('plugins.flutter.io/firebase_messaging');
    const local = MethodChannel('dexterous.com/flutter/local_notifications');
    const launch = MethodChannel('tw.avianjay.taiwanbus.flutter/app_launch');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    setupFirebaseCoreMocks();
    SharedPreferences.setMockInitialValues({});
    messenger.setMockMethodCallHandler(
      launch,
      (call) async => '12345678-1234-1234-1234-123456789abc',
    );
    FlutterLocalNotificationsPlatform.instance =
        AndroidFlutterLocalNotificationsPlugin();
    messenger.setMockMethodCallHandler(
      local,
      (call) async => call.method == 'initialize' ? true : null,
    );
    final permissionAnswered = Completer<void>();
    var current = 'fcm-1';
    messenger.setMockMethodCallHandler(messaging, (call) async {
      switch (call.method) {
        case 'Messaging#getInitialMessage':
          return {
            'data': {
              'type': remoteTripRequestPushType,
              'link': '/route/tpe/500?routeId=TPE500&pathId=1&stopId=3',
              'request_id': 'tr_1',
            },
          };
        case 'Messaging#requestPermission':
          await permissionAnswered.future;
          return {'authorizationStatus': 1};
        case 'Messaging#getNotificationSettings':
          return {'authorizationStatus': 1};
        case 'Messaging#setAutoInitEnabled':
          return {'isAutoInitEnabled': true};
        case 'Messaging#register':
          await messenger.handlePlatformMessage(
            messaging.name,
            messaging.codec.encodeMethodCall(
              MethodCall('Messaging#onRegistered', current),
            ),
            null,
          );
          return {};
      }
      return null;
    });

    AuthTokenStore.token = 'account-token';
    final bound = <Object?>[];
    RemoteTripService.instance.clientOverride = MockClient((request) async {
      expect(request.url.path, '/api/v1/account/devices/current/push');
      bound.add((jsonDecode(request.body) as Map)['fid']);
      return http.Response('{}', 200);
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(messaging, null);
      messenger.setMockMethodCallHandler(local, null);
      messenger.setMockMethodCallHandler(launch, null);
      RemoteTripService.instance.clientOverride = null;
      AuthTokenStore.token = null;
      debugDefaultTargetPlatformOverride = null;
    });

    // The registration of each FID for announcements.
    final registrations = <Object?, Completer<http.Response>>{};
    await http.runWithClient(
      () async {
        final push = AnnouncementPushService.instance;
        final ready = push.initialize();
        await pumpEventQueue();
        // The rider has not even answered the notification prompt.
        expect(push.takePendingRemoteAction()?.requestId, 'tr_1');
        expect(bound, isEmpty);

        permissionAnswered.complete();
        await pumpEventQueue();
        expect(registrations.keys, ['fcm-1']);
        final login = push.syncAccountPushRegistration();
        expect(bound, isEmpty);

        current = 'fcm-2';
        await messenger.handlePlatformMessage(
          messaging.name,
          messaging.codec.encodeMethodCall(
            const MethodCall('Messaging#onRegistered', 'fcm-2'),
          ),
          null,
        );
        await pumpEventQueue();
        expect(registrations.keys, ['fcm-1']);
        registrations['fcm-1']!.complete(http.Response('{}', 200));
        await pumpEventQueue();
        expect(registrations.keys, ['fcm-1', 'fcm-2']);
        // The old response cannot rebind an account after rotation.
        expect(bound, isEmpty);
        registrations['fcm-2']!.complete(http.Response('{}', 200));
        await ready;
        await login;
        expect(bound, ['fcm-2']);
      },
      () => MockClient((request) {
        expect(request.url.path, '/api/v1/push/fcm-token');
        final answer = Completer<http.Response>();
        registrations[(jsonDecode(request.body) as Map)['fid']] = answer;
        return answer.future;
      }),
    );
  });
}
