import 'dart:async';
import 'dart:convert';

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
import 'package:taiwanbus_flutter/core/push_registration.dart';
import 'package:taiwanbus_flutter/core/remote_trip_service.dart';
import 'package:taiwanbus_flutter/core/trip_monitor_notifications.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('iOS: cold and warm taps, permission, APNs readiness, migration, '
      'rotation, consent and offline logout', () async {
    const native = MethodChannel(
      'tw.avianjay.taiwanbus.flutter/announcement_push',
    );
    const launch = MethodChannel('tw.avianjay.taiwanbus.flutter/app_launch');
    const messaging = MethodChannel('plugins.flutter.io/firebase_messaging');
    const local = MethodChannel('dexterous.com/flutter/local_notifications');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    FlutterLocalNotificationsPlatform.instance =
        IOSFlutterLocalNotificationsPlugin();
    setupFirebaseCoreMocks();
    SharedPreferences.setMockInitialValues({});
    final push = AnnouncementPushService.instance;
    final registration = push.registration;
    registration.configure(tracking: true);
    AuthTokenStore.token = 'synthetic-login';
    final subscriptions = <StreamSubscription>[];
    addTearDown(() async {
      registration.setActive(false);
      for (final channel in [native, launch, messaging, local]) {
        messenger.setMockMethodCallHandler(channel, null);
      }
      for (final subscription in subscriptions) {
        await subscription.cancel();
      }
      native.setMethodCallHandler(null);
      RemoteTripService.instance.clientOverride = null;
      AuthTokenStore.token = null;
      debugDefaultTargetPlatformOverride = null;
    });
    const trip = {
      'type': 'trip_request',
      'request_id': 'trip_test',
      'link': '/route/tpe/123?routeId=TPE123&stopId=42',
    };
    const arrival = {
      'type': 'arrival_reminder',
      'reminder_id': 'arrival_1',
      'link': '/route/tpe/123?routeId=TPE123&stopId=43',
    };
    String? apns;
    var fcm = 'first-fcm';
    var permission = -1;
    final calls = <String>[];
    final localCalls = <MethodCall>[];
    messenger.setMockMethodCallHandler(launch, (call) async {
      expect(call.method, 'pushInstallation');
      return '12345678-1234-1234-1234-123456789abc';
    });
    messenger.setMockMethodCallHandler(native, (call) async {
      if (call.method == 'start') {
        return {'environment': 'production', 'open': trip};
      }
      expect(call.method, 'register');
      return null;
    });
    messenger.setMockMethodCallHandler(local, (call) async {
      localCalls.add(call);
      // Darwin returns false when initialization did not ask permission.
      return call.method == 'initialize' ? false : null;
    });
    messenger.setMockMethodCallHandler(messaging, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'Messaging#getInitialMessage':
          return {'data': trip};
        case 'Messaging#getNotificationSettings':
          return {'authorizationStatus': permission};
        case 'Messaging#getAPNSToken':
          return {'token': apns};
        case 'Messaging#register':
          await messenger.handlePlatformMessage(
            messaging.name,
            messaging.codec.encodeMethodCall(
              MethodCall('Messaging#onRegistered', fcm),
            ),
            null,
          );
          return {};
        case 'Messaging#setAutoInitEnabled':
          return {'isAutoInitEnabled': call.arguments['enabled']};
        case 'Messaging#unregister':
          return {};
      }
      return null;
    });
    Future<void> receive(
      MethodChannel channel,
      String name,
      Object? value,
    ) async {
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall(name, value)),
        null,
      );
      await pumpEventQueue();
    }

    final bound = <Map>[];
    var offline = false;
    RemoteTripService.instance.clientOverride = MockClient((request) async {
      expect(request.url.path, '/api/v1/account/devices/current/push');
      if (offline) throw http.ClientException('offline');
      if (request.method == 'PUT') bound.add(jsonDecode(request.body) as Map);
      return http.Response('{}', 200);
    });
    final uploads = <Map>[];
    final removals = <Map>[];
    await http.runWithClient(
      () async {
        await push.initialize(ask: false);
        expect(push.takePendingRemoteAction()?.requestId, 'trip_test');
        expect(push.takePendingRemoteAction(), isNull);
        expect(registration.status, PushStatus.starting);
        expect(calls, isNot(contains('Messaging#unregister')));
        expect(calls, isNot(contains('Messaging#register')));
        expect(removals, isEmpty);
        permission = 1;
        await push.retry();
        expect(registration.status, PushStatus.waitingForApple);
        expect(calls, isNot(contains('Messaging#getToken')));
        expect(calls, isNot(contains('Messaging#register')));
        expect(calls, isNot(contains('Messaging#requestPermission')));
        expect(uploads, isEmpty);
        final announcements = <String>[];
        final opens = <RemotePushAction>[];
        subscriptions.add(push.remoteOpens.listen(opens.add));
        subscriptions.add(push.announcementOpens.listen(announcements.add));
        await receive(messaging, 'Messaging#onMessageOpenedApp', {
          'data': trip,
        });
        expect(opens, isEmpty);
        await receive(messaging, 'Messaging#onMessage', {'data': arrival});
        expect(opens, isEmpty, reason: 'Receipt alone is not consent');
        await receive(messaging, 'Messaging#onMessageOpenedApp', {
          'data': arrival,
        });
        await receive(native, 'onOpen', arrival);
        expect(opens.single.location, contains('stopId=43'));
        await receive(native, 'onOpen', {'announcement_id': 'legacy'});
        await receive(messaging, 'Messaging#onMessageOpenedApp', {
          'data': {'announcement_id': 'fcm'},
        });
        expect(announcements, ['legacy', 'fcm']);
        expect(localCalls.where((call) => call.method == 'show'), isEmpty);
        await TripMonitorNotifications.initializeIOS();
        final init = localCalls.singleWhere(
          (call) => call.method == 'initialize',
        );
        final categories = '${init.arguments}';
        expect(
          categories,
          contains(TripMonitorNotifications.boardingCheckCategoryId),
        );
        expect(
          categories,
          contains(TripMonitorNotifications.boardingActionBoarded),
        );
        expect(
          categories,
          contains(TripMonitorNotifications.boardingActionNotBoarded),
        );
        expect(categories, contains('yabus_trip_review'));
        apns = 'ab' * 32;
        await receive(native, 'onApnsReady', null);
        expect(registration.status, PushStatus.retrying);
        expect(bound, isEmpty, reason: 'Do not claim a failed registration');
        await push.retry();
        expect(registration.status, PushStatus.registered);
        expect(uploads.last['environment'], 'production');
        expect(uploads.last.containsKey('apns_token'), isFalse);
        expect(uploads.last['apns_digest'], hasLength(64));
        expect(uploads.last['apns_digest'], isNot(apns));
        expect(bound.single['fid'], fcm);
        expect(bound.single.containsKey('token'), isFalse);
        expect(bound.single['platform'], 'ios');
        expect(bound.single['capabilities']['trip_tracking'], 'confirm');
        expect(
          bound.single['installation_key'],
          uploads.last['installation_key'],
        );
        expect(bound.single.containsKey('apns_token'), isFalse);
        final priorUploads = uploads.length;
        await receive(messaging, 'Messaging#onRegistered', fcm);
        expect(uploads, hasLength(priorUploads + 1));
        expect(
          bound,
          hasLength(2),
          reason: 'Repair a stale server registration',
        );
        fcm = 'second-fcm';
        await receive(messaging, 'Messaging#onRegistered', fcm);
        expect(uploads.last['fid'], fcm);
        expect(bound.last['fid'], fcm);
        await receive(messaging, 'Messaging#onUnregistered', 'first-fcm');
        expect(removals, isEmpty);
        fcm = 'third-fcm';
        await receive(messaging, 'Messaging#onUnregistered', 'second-fcm');
        expect(removals.single['fid'], 'second-fcm');
        expect(bound.last['fid'], fcm);
        expect(
          uploads.first['installation_key'],
          uploads.last['installation_key'],
        );
        await registration.update(announcements: false);
        expect(uploads.last['enabled'], isFalse);
        await registration.update(account: false);
        expect(registration.status, PushStatus.disabled);
        expect(removals.last['account_only'], isFalse);
        expect(calls, contains('Messaging#unregister'));
        permission = 0;
        await registration.update(account: true);
        expect(registration.status, PushStatus.denied);
        final count = uploads.length;
        await receive(
          messaging,
          'Messaging#onRegistered',
          'ignored-when-denied',
        );
        expect(uploads.length, count);
        permission = 2; // provisional
        await push.retry();
        expect(registration.status, PushStatus.registered);
        offline = true;
        await registration.beforeLogout();
        AuthTokenStore.token = null;
        offline = false;
        final previous = bound.length;
        await push.retry();
        expect(removals.last['account_only'], isTrue);
        expect(bound.length, previous);
      },
      () => MockClient((request) async {
        expect(request.url.path, '/api/v1/push/fcm-token');
        final body = jsonDecode(request.body) as Map;
        if (request.method == 'DELETE') {
          removals.add(body);
        } else {
          uploads.add(body);
          if (uploads.length == 1) return http.Response('{}', 503);
        }
        return http.Response('{}', 200);
      }),
    );
  });
}
