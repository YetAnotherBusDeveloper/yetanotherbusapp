import 'dart:async';
import 'dart:convert';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;

import 'api_http.dart';
import 'api_config.dart';
import 'api_user_agent.dart';
import 'app_routes.dart';
import 'firebase_bootstrap.dart';
import 'foreground_web_notification.dart';
import 'remote_trip_service.dart';
import 'startup_permission_service.dart';

class AnnouncementPushService {
  AnnouncementPushService._();

  static final instance = AnnouncementPushService._();

  static const _channelId = 'announcement_push';
  static const _channelName = 'Announcements';
  static const _channelDescription = 'YABus announcement notifications';
  // Must match BusAPI's `android.notification.channel_id` for account pushes
  // (remote trip requests, arrival reminders) so background notifications
  // use a high-importance channel.
  static const _remoteChannelId = 'yabus_remote';
  static const _remoteChannelName = 'Trip requests & arrival reminders';
  static const _remoteChannelDescription =
      'Remote trip tracking requests and arrival reminders';
  static const _remotePayloadPrefix = 'remote:';
  static const _apnsChannel = MethodChannel(
    'tw.avianjay.taiwanbus.flutter/announcement_push',
  );
  static const _apnsEnvironment = String.fromEnvironment(
    'YABUS_APNS_ENVIRONMENT',
    defaultValue: kReleaseMode ? 'production' : 'sandbox',
  );

  final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();
  final StreamController<String> _announcementOpens =
      StreamController<String>.broadcast();
  final StreamController<RemotePushAction> _remoteOpens =
      StreamController<RemotePushAction>.broadcast();
  RemotePushAction? _pendingInitialRemoteAction;
  String? _lastToken;
  Future<void>? _initializationFuture;

  bool _localNotificationsReady = false;
  String? _pendingInitialAnnouncementId;
  String? _webVapidKey;
  String? _registeredApnsToken;

  Stream<String> get announcementOpens => _announcementOpens.stream;

  /// Taps on remote trip request / arrival reminder notifications.
  Stream<RemotePushAction> get remoteOpens => _remoteOpens.stream;

  RemotePushAction? takePendingRemoteAction() {
    final action = _pendingInitialRemoteAction;
    _pendingInitialRemoteAction = null;
    return action;
  }

  @visibleForTesting
  set lastTokenForTesting(String? token) => _lastToken = token;

  /// Binds the current FCM token to the signed-in account (call after
  /// sign-in or when the stored session is restored).
  Future<void> syncAccountPushRegistration() async {
    final token = _lastToken;
    if (token == null) {
      return;
    }
    await RemoteTripService.instance.registerPush(token);
  }

  String? takePendingAnnouncementId() {
    final id = _pendingInitialAnnouncementId;
    _pendingInitialAnnouncementId = null;
    return id;
  }

  Future<void> initialize() {
    return _initializationFuture ??= _initializeInternal();
  }

  Future<void> _initializeInternal() async {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      await _initializeApns();
      return;
    }
    if (!kIsWeb && defaultTargetPlatform != TargetPlatform.android) {
      return;
    }

    final bootstrap = await FirebaseBootstrap.initialize();
    _webVapidKey = bootstrap.webVapidKey;
    if (!bootstrap.firebaseReady || !bootstrap.messagingReady) {
      // A local notification from an earlier process can still launch the
      // Android app. Reading its intent needs neither FCM nor permission.
      if (!kIsWeb) {
        await _openLocalLaunchNotification();
      }
      return;
    }

    if (kIsWeb) {
      final supported = await FirebaseMessaging.instance.isSupported();
      if (!supported) {
        return;
      }
    }

    await _initializeLocalNotifications();

    FirebaseMessaging.onMessage.listen((message) {
      unawaited(_handleForegroundMessage(message));
    });
    FirebaseMessaging.onMessageOpenedApp.listen((message) {
      final remote = RemotePushAction.fromData(message.data);
      if (remote != null) {
        _queueRemoteOpen(remote);
        return;
      }
      _queueAnnouncementOpen(_announcementIdFromMessage(message));
    });
    FirebaseMessaging.instance.onTokenRefresh.listen((token) {
      unawaited(_registerToken(token));
    });

    // Before the token is registered, which the permission prompt or a poor
    // network can hold up: a tapped trip request is not to wait for that.
    await _openInitialMessage();
    await _requestPermissionAndSyncToken();
  }

  Future<void> _openInitialMessage() async {
    RemoteMessage? initialMessage;
    try {
      initialMessage = await FirebaseMessaging.instance.getInitialMessage();
    } catch (_) {
      // Opening what launched the app must not keep push from being set up.
    }
    if (initialMessage == null) {
      return;
    }
    final remote = RemotePushAction.fromData(initialMessage.data);
    if (remote != null) {
      _queueRemoteOpen(remote, storeAsPending: true);
    } else {
      _queueAnnouncementOpen(
        _announcementIdFromMessage(initialMessage),
        storeAsPending: true,
      );
    }
  }

  Future<void> _initializeApns() async {
    _apnsChannel.setMethodCallHandler((call) async {
      final value = call.arguments;
      if (value is! String || value.trim().isEmpty) return;
      switch (call.method) {
        case 'onOpen':
          _queueAnnouncementOpen(value, storeAsPending: true);
        case 'onToken':
          // Retry after a failed upload on the next activation, but don't
          // upload the same token every time the app returns to foreground.
          if (_registeredApnsToken == value) return;
          _registeredApnsToken = value;
          final ok = await _registerToken(value, apns: true);
          if (!ok && _registeredApnsToken == value) _registeredApnsToken = null;
      }
    });
    await StartupPermissionService.instance.requestInitialPermissions();
    final initialId = await _apnsChannel.invokeMethod<String>('start');
    _queueAnnouncementOpen(initialId, storeAsPending: true);
  }

  Future<void> _initializeLocalNotifications() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    if (_localNotificationsReady) {
      return;
    }

    const initializationSettings = InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
    );
    await _localNotifications.initialize(
      initializationSettings,
      onDidReceiveNotificationResponse: (response) =>
          _openLocalNotification(response.payload),
    );
    final androidImplementation = _localNotifications
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    await androidImplementation?.createNotificationChannel(
      const AndroidNotificationChannel(
        _channelId,
        _channelName,
        description: _channelDescription,
        importance: Importance.high,
      ),
    );
    await androidImplementation?.createNotificationChannel(
      const AndroidNotificationChannel(
        _remoteChannelId,
        _remoteChannelName,
        description: _remoteChannelDescription,
        importance: Importance.high,
      ),
    );
    _localNotificationsReady = true;
    await _openLocalLaunchNotification();
  }

  Future<void> _openLocalLaunchNotification() async {
    // A tap on one of these notifications that launched the app is not
    // passed to the callback above: it is only told here. Shown while the
    // app was in front (a trip request, an arrival reminder, an
    // announcement), the notification can outlive the app.
    NotificationAppLaunchDetails? launch;
    try {
      launch = await _localNotifications.getNotificationAppLaunchDetails();
    } catch (_) {
      // Opening what launched the app must not keep push from being set up.
    }
    if (launch?.didNotificationLaunchApp ?? false) {
      _openLocalNotification(
        launch?.notificationResponse?.payload,
        storeAsPending: true,
      );
    }
  }

  void _openLocalNotification(String? payload, {bool storeAsPending = false}) {
    final trimmed = (payload ?? '').trim();
    if (trimmed.startsWith(_remotePayloadPrefix)) {
      final remote = _remoteActionFromPayload(trimmed);
      if (remote != null) {
        _queueRemoteOpen(remote, storeAsPending: storeAsPending);
      }
      return;
    }
    _queueAnnouncementOpen(trimmed, storeAsPending: storeAsPending);
  }

  @visibleForTesting
  Future<void> initializeLocalNotificationsForTesting() =>
      _initializeLocalNotifications();

  Future<void> _requestPermissionAndSyncToken() async {
    final settings = await FirebaseMessaging.instance.requestPermission(
      alert: true,
      badge: true,
      sound: true,
      provisional: false,
    );
    if (settings.authorizationStatus == AuthorizationStatus.denied) {
      return;
    }
    if (kIsWeb && (_webVapidKey == null || _webVapidKey!.trim().isEmpty)) {
      return;
    }

    final token = await FirebaseMessaging.instance.getToken(
      vapidKey: kIsWeb ? _webVapidKey : null,
    );
    if (token == null || token.trim().isEmpty) {
      return;
    }
    await _registerToken(token);
  }

  Future<bool> _registerToken(String token, {bool apns = false}) async {
    final normalizedToken = token.trim();
    if (normalizedToken.isEmpty) {
      return false;
    }
    if (!apns) {
      // Known from here on, so that a sign-in finishing while the request
      // below is out can bind it.
      _lastToken = normalizedToken;
    }

    var registered = false;
    try {
      final endpoint = apns ? 'apns-token' : 'fcm-token';
      final response = await http
          .post(
            Uri.parse('${ApiConfig.baseUrl}/api/v1/push/$endpoint'),
            headers: ApiUserAgent.applyTo(apiJsonContentHeaders),
            body: jsonEncode({
              'token': normalizedToken,
              if (apns)
                'environment': _apnsEnvironment
              else
                'platform': kIsWeb ? 'web' : 'android',
            }),
          )
          .timeout(apiRequestTimeout);
      registered = response.statusCode >= 200 && response.statusCode < 300;
    } catch (_) {
      // Anonymous registration is best effort: an FCM token is still bound
      // to the account below.
    }
    // BusAPI sends only announcements through APNs: that token must not be
    // taken for the FCM one an account's trip requests are pushed to. Nor may
    // one replaced meanwhile take its successor's place.
    if (!apns && _lastToken == normalizedToken) {
      await RemoteTripService.instance.registerPush(normalizedToken);
    }
    return registered;
  }

  Future<void> _handleForegroundMessage(RemoteMessage message) async {
    final remote = RemotePushAction.fromData(message.data);
    if (remote != null) {
      await _showRemoteForegroundNotification(message, remote);
      return;
    }
    final announcementId = _announcementIdFromMessage(message);
    if (announcementId == null) {
      return;
    }
    final title = _messageTitle(message);
    final body = _messageBody(message);
    final routePath = AppRoutes.announcementDetailPath(announcementId);

    if (kIsWeb) {
      await showForegroundWebNotification(
        title: title,
        body: body,
        routePath: routePath,
      );
      return;
    }

    if (!_localNotificationsReady) {
      return;
    }
    await _localNotifications.show(
      announcementId.hashCode & 0x7fffffff,
      title,
      body,
      const NotificationDetails(
        android: AndroidNotificationDetails(
          _channelId,
          _channelName,
          channelDescription: _channelDescription,
          importance: Importance.high,
          priority: Priority.high,
        ),
      ),
      payload: announcementId,
    );
  }

  Future<void> _showRemoteForegroundNotification(
    RemoteMessage message,
    RemotePushAction action,
  ) async {
    final title = _messageTitle(message);
    final body = _messageBody(message);
    if (kIsWeb) {
      await showForegroundWebNotification(
        title: title,
        body: body,
        routePath: action.location,
      );
      return;
    }
    if (!_localNotificationsReady) {
      return;
    }
    // A remote trip request only starts tracking after the rider taps it
    // (Android 14+ also requires that user interaction to start the
    // location foreground service).
    await _localNotifications.show(
      (action.requestId ?? action.location).hashCode & 0x7fffffff,
      title,
      body,
      const NotificationDetails(
        android: AndroidNotificationDetails(
          _remoteChannelId,
          _remoteChannelName,
          channelDescription: _remoteChannelDescription,
          importance: Importance.high,
          priority: Priority.high,
        ),
      ),
      payload: '$_remotePayloadPrefix${jsonEncode(action.toPayload())}',
    );
  }

  RemotePushAction? _remoteActionFromPayload(String payload) {
    try {
      final decoded = jsonDecode(
        payload.substring(_remotePayloadPrefix.length),
      );
      if (decoded is! Map) {
        return null;
      }
      return RemotePushAction.fromData(Map<String, dynamic>.from(decoded));
    } catch (_) {
      return null;
    }
  }

  void _queueRemoteOpen(
    RemotePushAction action, {
    bool storeAsPending = false,
  }) {
    if (storeAsPending) {
      _pendingInitialRemoteAction = action;
      if (!_remoteOpens.hasListener) {
        return;
      }
      _pendingInitialRemoteAction = null;
    }
    _remoteOpens.add(action);
  }

  void _queueAnnouncementOpen(
    String? announcementId, {
    bool storeAsPending = false,
  }) {
    final normalizedId = (announcementId ?? '').trim();
    if (normalizedId.isEmpty) {
      return;
    }
    if (storeAsPending) {
      _pendingInitialAnnouncementId = normalizedId;
      if (!_announcementOpens.hasListener) {
        return;
      }
      _pendingInitialAnnouncementId = null;
    }
    _announcementOpens.add(normalizedId);
  }

  String? _announcementIdFromMessage(RemoteMessage message) {
    final announcementId = '${message.data['announcement_id'] ?? ''}'.trim();
    if (announcementId.isEmpty) {
      return null;
    }
    return announcementId;
  }

  String _messageTitle(RemoteMessage message) {
    final title = message.notification?.title?.trim();
    if (title != null && title.isNotEmpty) {
      return title;
    }
    final dataTitle = '${message.data['title'] ?? ''}'.trim();
    return dataTitle.isNotEmpty ? dataTitle : 'YABus';
  }

  String _messageBody(RemoteMessage message) {
    final body = message.notification?.body?.trim();
    if (body != null && body.isNotEmpty) {
      return body;
    }
    final dataBody = '${message.data['content'] ?? message.data['body'] ?? ''}'
        .trim();
    return dataBody;
  }
}
