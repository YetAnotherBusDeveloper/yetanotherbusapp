import 'dart:async';
import 'dart:convert';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;

import 'api_http.dart';
import 'api_config.dart';
import 'api_user_agent.dart';
import 'app_routes.dart';
import 'firebase_bootstrap.dart';
import 'foreground_web_notification.dart';

enum AnnouncementPushStatus { unavailable, needsPermission, enabled, retry }

/// Entering the app and refreshing a token must never open a permission
/// dialog. On Web even getToken() can prompt, so check authorization first.
class AnnouncementPushRegistration
    extends ValueNotifier<AnnouncementPushStatus> {
  AnnouncementPushRegistration({
    required this.checkPermission,
    required this.requestPermission,
    required this.getToken,
    required this.registerToken,
  }) : super(AnnouncementPushStatus.unavailable);

  final Future<AuthorizationStatus> Function() checkPermission;
  final Future<void> Function() requestPermission;
  final Future<String?> Function() getToken;
  final Future<bool> Function(String) registerToken;
  Future<void> _sync = Future.value();
  String? _registeredToken;
  bool _requesting = false;

  // Serialize startup, resume and token refresh so a late startup result
  // cannot overwrite a token that was refreshed while it was in flight.
  Future<void> reconcile({String? refreshedToken}) {
    return _sync = _sync.then((_) async {
      try {
        final status = await checkPermission();
        if (status != AuthorizationStatus.authorized &&
            status != AuthorizationStatus.provisional) {
          _registeredToken = null;
          value = AnnouncementPushStatus.needsPermission;
          return;
        }
        final token = (refreshedToken ?? await getToken())?.trim();
        if (token == null ||
            token.isEmpty ||
            (token != _registeredToken && !await registerToken(token))) {
          value = AnnouncementPushStatus.retry;
          return;
        }
        _registeredToken = token;
        value = AnnouncementPushStatus.enabled;
      } catch (_) {
        value = AnnouncementPushStatus.retry;
      }
    });
  }

  /// Called only from the announcement bell's confirmation button.
  Future<void> enable() async {
    if (_requesting ||
        value == AnnouncementPushStatus.unavailable ||
        value == AnnouncementPushStatus.enabled) {
      return;
    }
    _requesting = true;
    try {
      if (value == AnnouncementPushStatus.needsPermission) {
        // Keep the request in the user gesture, before any network work.
        await requestPermission();
      }
      await reconcile();
    } catch (_) {
      value = AnnouncementPushStatus.retry;
    } finally {
      _requesting = false;
    }
  }
}

class AnnouncementPushService {
  AnnouncementPushService._();

  static final instance = AnnouncementPushService._();

  static const _channelId = 'announcement_push';
  static const _channelName = 'Announcements';
  static const _channelDescription = 'YABus announcement notifications';

  final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();
  final StreamController<String> _announcementOpens =
      StreamController<String>.broadcast();
  Future<void>? _initializationFuture;

  bool _localNotificationsReady = false;
  String? _pendingInitialAnnouncementId;
  late final registration = AnnouncementPushRegistration(
    checkPermission: () async {
      final settings = await FirebaseMessaging.instance
          .getNotificationSettings();
      return settings.authorizationStatus;
    },
    requestPermission: () async {
      await FirebaseMessaging.instance.requestPermission();
    },
    getToken: () => FirebaseMessaging.instance.getToken(vapidKey: _webVapidKey),
    registerToken: _registerToken,
  );
  String? _webVapidKey;

  void refreshAuthorization() {
    if (registration.value != AnnouncementPushStatus.unavailable) {
      unawaited(registration.reconcile());
    }
  }

  Stream<String> get announcementOpens => _announcementOpens.stream;

  String? takePendingAnnouncementId() {
    final id = _pendingInitialAnnouncementId;
    _pendingInitialAnnouncementId = null;
    return id;
  }

  Future<void> initialize() {
    return _initializationFuture ??= _initializeInternal();
  }

  Future<void> _initializeInternal() async {
    if (!kIsWeb && defaultTargetPlatform != TargetPlatform.android) {
      return;
    }

    final bootstrap = await FirebaseBootstrap.initialize();
    _webVapidKey = bootstrap.webVapidKey;
    if (!bootstrap.firebaseReady || !bootstrap.messagingReady) {
      return;
    }

    if (kIsWeb) {
      if (_webVapidKey == null || _webVapidKey!.trim().isEmpty) return;
      final supported = await FirebaseMessaging.instance.isSupported();
      if (!supported) {
        return;
      }
    }

    // Processing a notification tap must not wait for a registration POST.
    unawaited(registration.reconcile());
    await _initializeLocalNotifications();

    FirebaseMessaging.onMessage.listen((message) {
      unawaited(_handleForegroundMessage(message));
    });
    FirebaseMessaging.onMessageOpenedApp.listen((message) {
      _queueAnnouncementOpen(_announcementIdFromMessage(message));
    });
    FirebaseMessaging.instance.onTokenRefresh.listen((token) {
      unawaited(registration.reconcile(refreshedToken: token));
    });

    final initialMessage = await FirebaseMessaging.instance.getInitialMessage();
    if (initialMessage != null) {
      _queueAnnouncementOpen(
        _announcementIdFromMessage(initialMessage),
        storeAsPending: true,
      );
    }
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
      onDidReceiveNotificationResponse: (response) {
        _queueAnnouncementOpen((response.payload ?? '').trim());
      },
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
    _localNotificationsReady = true;
  }

  Future<bool> _registerToken(String token) async {
    final response = await http
        .post(
          Uri.parse('${ApiConfig.baseUrl}/api/v1/push/fcm-token'),
          headers: ApiUserAgent.applyTo(apiJsonContentHeaders),
          body: jsonEncode({
            'token': token,
            'platform': kIsWeb ? 'web' : 'android',
          }),
        )
        .timeout(const Duration(seconds: 10));
    return response.statusCode >= 200 && response.statusCode < 300;
  }

  Future<void> _handleForegroundMessage(RemoteMessage message) async {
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
    final dataBody = '${message.data['content'] ?? ''}'.trim();
    return dataBody;
  }
}
