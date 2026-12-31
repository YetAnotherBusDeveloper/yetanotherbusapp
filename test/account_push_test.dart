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
import 'package:taiwanbus_flutter/core/account_sync_service.dart';
import 'package:taiwanbus_flutter/core/announcement_push_service.dart';
import 'package:taiwanbus_flutter/core/app_analytics.dart';
import 'package:taiwanbus_flutter/core/app_build_info.dart';
import 'package:taiwanbus_flutter/core/app_controller.dart';
import 'package:taiwanbus_flutter/core/app_update_installer.dart';
import 'package:taiwanbus_flutter/core/app_update_service.dart';
import 'package:taiwanbus_flutter/core/auth_service.dart';
import 'package:taiwanbus_flutter/core/auth_token_store.dart';
import 'package:taiwanbus_flutter/core/bus_repository.dart';
import 'package:taiwanbus_flutter/core/firebase_bootstrap.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/core/remote_trip_service.dart';
import 'package:taiwanbus_flutter/core/storage_service.dart';
import 'package:taiwanbus_flutter/core/trip_monitor_notifications.dart';

/// Google sign-in as the native SDK does it on Android: the session is
/// there when [startLogin] returns, with no browser callback to follow.
class _NativeGoogleSignIn extends AuthService {
  AuthSession? _signedIn;

  @override
  AuthSession? get session => _signedIn;

  @override
  Future<void> initialize() async {}

  @override
  Future<bool> startLogin(String provider) async {
    AuthTokenStore.token = 'account-token';
    _signedIn = const AuthSession(
      token: 'account-token',
      accountId: 'account-1',
      deviceId: 'device-1',
      role: 'user',
      provider: 'google',
      displayName: 'Rider',
    );
    return true;
  }

  @override
  Future<AuthAccount> fetchAccount() async => throw StateError('offline');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'PR #136 change request: a native Google sign-in binds the FCM registration '
    'to the account',
    () async {
      SharedPreferences.setMockInitialValues({});
      // Built as on the desktop so analytics does not wait for Firebase.
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      final pushRegistrations = <Map<String, dynamic>>[];
      RemoteTripService.instance.clientOverride = MockClient((request) async {
        if (request.url.path == '/api/v1/account/devices/current/push') {
          pushRegistrations.add(
            jsonDecode(request.body) as Map<String, dynamic>,
          );
        }
        return http.Response('{}', 200);
      });
      setupFirebaseCoreMocks();
      final registration = AnnouncementPushService.instance.registration;
      const messaging = MethodChannel('plugins.flutter.io/firebase_messaging');
      const launch = MethodChannel('tw.avianjay.taiwanbus.flutter/app_launch');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        launch,
        (call) async => '12345678-1234-1234-1234-123456789abc',
      );
      messenger.setMockMethodCallHandler(messaging, (call) async {
        if (call.method == 'Messaging#register') {
          registration.registered('test-fid');
          return {};
        }
        if (call.method == 'Messaging#setAutoInitEnabled') {
          return {'isAutoInitEnabled': true};
        }
        return {'authorizationStatus': 1};
      });
      addTearDown(() {
        RemoteTripService.instance.clientOverride = null;
        messenger.setMockMethodCallHandler(messaging, null);
        messenger.setMockMethodCallHandler(launch, null);
        registration.setActive(false);
        AuthTokenStore.token = null;
        debugDefaultTargetPlatformOverride = null;
      });
      const build = AppBuildInfo(
        version: '1.0.0',
        buildNumber: '1',
        gitSha: 'test',
        defaultUpdateChannel: AppUpdateChannel.release,
      );
      final offline = MockClient((_) async => http.Response('{}', 404));
      final controller = AppController(
        repository: BusRepository(client: offline),
        storage: StorageService(),
        analytics: await AppAnalytics.initialize(),
        buildInfo: build,
        appUpdateService: AppUpdateService(buildInfo: build, client: offline),
        appUpdateInstaller: createAppUpdateInstaller(),
        authService: _NativeGoogleSignIn(),
        accountSyncService: AccountSyncService(client: offline),
      );
      addTearDown(controller.dispose);

      // The native Google login itself is on Android, not the desktop.
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await FirebaseBootstrap.initialize();
      await http.runWithClient(() async {
        await registration.connect();
        expect(pushRegistrations, isEmpty);
        await controller.startAuthLogin('google');
        await pumpEventQueue();
      }, () => MockClient((_) async => http.Response('{}', 200)));

      expect(pushRegistrations, hasLength(1));
      expect(pushRegistrations.single['fid'], 'test-fid');
      expect(pushRegistrations.single['platform'], 'android');
    },
  );

  test('PR #136 change request: a trip request notification that launched '
      'the app is opened', () async {
    const channel = MethodChannel('dexterous.com/flutter/local_notifications');
    final request = RemotePushAction.fromData({
      'type': remoteTripRequestPushType,
      'link': '/route/tpe/500?routeId=TPE500&pathId=1&stopId=3',
      'request_id': 'tr_1',
    })!;
    final asked = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          asked.add(call.method);
          if (call.method == 'initialize') return true;
          if (call.method == 'getNotificationAppLaunchDetails') {
            // The app was started by tapping the notification shown while
            // it was in front, then closed.
            return {
              'notificationLaunchedApp': true,
              'notificationResponse': {
                'notificationId': 1,
                'notificationResponseType': 0,
                'payload': 'remote:${jsonEncode(request.toPayload())}',
              },
            };
          }
          return null;
        });
    FlutterLocalNotificationsPlatform.instance =
        AndroidFlutterLocalNotificationsPlugin();
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      debugDefaultTargetPlatformOverride = null;
    });

    await AnnouncementPushService.instance
        .initializeLocalNotificationsForTesting();

    expect(asked, contains('getNotificationAppLaunchDetails'));
    final opened = AnnouncementPushService.instance.takePendingRemoteAction();
    expect(opened?.isTripRequest, isTrue);
    expect(opened?.requestId, 'tr_1');
    expect(opened?.location, request.location);
  });

  test(
    'Android push taps still reach the app after trip permission and cancel',
    () async {
      const local = MethodChannel('dexterous.com/flutter/local_notifications');
      const native = MethodChannel(
        'tw.avianjay.taiwanbus.flutter/trip_monitor',
      );
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final localCalls = <String>[];
      messenger.setMockMethodCallHandler(local, (call) async {
        localCalls.add(call.method);
        if (call.method == 'initialize') return true;
        return null;
      });
      messenger.setMockMethodCallHandler(native, (call) async {
        expect(call.method, 'requestNotificationPermission');
        return true;
      });
      FlutterLocalNotificationsPlatform.instance =
          AndroidFlutterLocalNotificationsPlugin();
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() {
        messenger.setMockMethodCallHandler(local, null);
        messenger.setMockMethodCallHandler(native, null);
        debugDefaultTargetPlatformOverride = null;
      });

      // Exercise the real plugin singleton and the Android -> Dart response,
      // not just a count of platform method calls.
      String? tapped;
      await FlutterLocalNotificationsPlugin().initialize(
        const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        ),
        onDidReceiveNotificationResponse: (response) =>
            tapped = response.payload,
      );
      localCalls.clear();
      expect(await TripMonitorNotifications.requestPermission(), isTrue);
      await TripMonitorNotifications.cancelBoardingCheckPrompt();
      const payload = 'remote:{"type":"arrival_reminder"}';
      await messenger.handlePlatformMessage(
        local.name,
        local.codec.encodeMethodCall(
          const MethodCall('didReceiveNotificationResponse', {
            'notificationId': 17,
            'notificationResponseType': 0,
            'payload': payload,
          }),
        ),
        (_) {},
      );
      expect(tapped, payload);
      expect(localCalls, isEmpty);
    },
  );
}
