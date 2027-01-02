import 'dart:async';
import 'dart:convert';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'app_routes.dart';
import 'firebase_bootstrap.dart';
import 'foreground_web_notification.dart';
import 'remote_trip_service.dart';
import 'push_registration.dart';
import 'trip_monitor_notifications.dart';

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
  final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();
  final StreamController<String> _announcementOpens =
      StreamController<String>.broadcast();
  final StreamController<RemotePushAction> _remoteOpens =
      StreamController<RemotePushAction>.broadcast();
  RemotePushAction? _pendingInitialRemoteAction;
  final registration = PushRegistration();
  Future<void>? _initializationFuture;

  bool _localNotificationsReady = false;
  String? _pendingInitialAnnouncementId;
  bool _listenersReady = false;
  bool _initialized = false;
  bool _launchRead = false;
  final Map<String, DateTime> _recentOpens = {};
  final Map<String, DateTime> _recentForeground = {};

  Stream<String> get announcementOpens => _announcementOpens.stream;

  /// Taps on remote trip request / arrival reminder notifications.
  Stream<RemotePushAction> get remoteOpens => _remoteOpens.stream;

  RemotePushAction? takePendingRemoteAction() {
    final action = _pendingInitialRemoteAction;
    _pendingInitialRemoteAction = null;
    return action;
  }

  /// Binds the current FCM registration to the signed-in account (call after
  /// sign-in or when the stored session is restored).
  Future<void> syncAccountPushRegistration() => registration.syncAccount();

  String? takePendingAnnouncementId() {
    final id = _pendingInitialAnnouncementId;
    _pendingInitialAnnouncementId = null;
    return id;
  }

  bool get _apple => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  Future<void> initialize({Locale? locale, bool ask = true}) {
    return _initializationFuture ??= _initializeInternal(locale, ask)
        .catchError((Object _) {
          registration.unavailable();
        })
        .whenComplete(() {
          if (!_initialized) _initializationFuture = null;
        });
  }

  Future<void> retry({Locale? locale, bool ask = false}) async {
    if (!_initialized) {
      await initialize(locale: locale, ask: ask);
    } else {
      await registration.refresh(ask: ask);
    }
  }

  bool _started = false;
  void activeChanged(bool active, {Locale? locale}) {
    registration.setActive(active);
    // Do not introduce an extra first-launch permission prompt.
    if (active && _started) unawaited(retry(locale: locale));
  }

  Future<void> _initializeInternal(Locale? locale, bool ask) async {
    if (!kIsWeb && !RemoteTripService.supportsForegroundTrips) return;
    _started = true;
    String? environment;
    if (_apple) {
      // UIScene may have connected before the engine or Firebase existed.
      // Only responses are replayed. A received alert never starts tracking.
      _apnsChannel.setMethodCallHandler((call) async {
        if (call.method == 'onOpen') _openNative(call.arguments);
        if (call.method == 'onApnsReady' && _initialized) {
          unawaited(registration.refresh());
        }
      });
      final initial = await _apnsChannel.invokeMethod<Object?>('start');
      if (initial is Map) {
        _openNative(initial['open']);
        final value = initial['environment'];
        if (value == 'sandbox' || value == 'production') {
          environment = value as String;
        }
      } else {
        _openNative(initial);
      }
      await TripMonitorNotifications.initializeIOS(locale: locale);
    } else if (!kIsWeb) {
      // Local Android notifications outlive the process and Firebase setup.
      await _openLocalLaunchNotification();
    }
    await registration.loadPreferences();
    final bootstrap = await FirebaseBootstrap.initialize();
    if (!bootstrap.firebaseReady ||
        !bootstrap.messagingReady ||
        (kIsWeb && !await FirebaseMessaging.instance.isSupported())) {
      registration.unavailable();
      return;
    }
    final messaging = FirebaseMessaging.instance;
    if (!_apple && !kIsWeb) {
      try {
        await _initializeLocalNotifications();
      } catch (_) {
        // Failure to create a local foreground channel must not block
        // remote notification launches or permission synchronization.
      }
    }
    if (!_listenersReady) {
      _listenersReady = true;
      FirebaseMessaging.onMessage.listen((message) {
        if (!_apple) {
          unawaited(
            _handleForegroundMessage(message).catchError((Object _) {}),
          );
        }
      });
      FirebaseMessaging.onMessageOpenedApp.listen(
        (message) => _openData(message.data),
      );
      messaging.onRegistered.listen(
        registration.registered,
        onError: (Object _) {
          unawaited(registration.refresh());
        },
      );
      messaging.onUnregistered.listen(
        registration.unregistered,
        onError: (Object _) {
          unawaited(registration.refresh());
        },
      );
    }
    try {
      final initial = await messaging.getInitialMessage().timeout(
        const Duration(seconds: 5),
      );
      if (initial != null) _openData(initial.data);
    } catch (_) {
      // A failed initial read must not disable future opens.
    }
    if (_apple) {
      await messaging.setForegroundNotificationPresentationOptions(
        alert: true,
        sound: true,
      );
      await _apnsChannel.invokeMethod<void>('register');
    }
    _initialized = true;
    await registration.connect(
      environment: environment,
      webVapidKey: bootstrap.webVapidKey,
      ask: ask,
    );
  }

  void _openNative(Object? payload) {
    if (payload is String) {
      _openData({'announcement_id': payload});
    } else if (payload is Map) {
      _openData(Map<String, dynamic>.from(payload));
    }
  }

  // UIScene, the delegate and FlutterFire may describe the same interaction.
  // Bound the suppression window so verification failures remain retryable.
  bool _duplicate(Map<String, DateTime> seen, Map<String, dynamic> data) {
    final now = DateTime.now();
    seen.removeWhere(
      (_, at) => now.difference(at) > const Duration(seconds: 8),
    );
    final key = jsonEncode([
      data['announcement_id'],
      data['request_id'],
      data['share_id'],
      data['reminder_id'],
      data['fired_at'],
      data['link'],
    ]);
    if (seen.containsKey(key)) return true;
    if (seen.length >= 64) seen.remove(seen.keys.first);
    seen[key] = now;
    return false;
  }

  void _openData(Map<String, dynamic> data) {
    if (pushExpired(data) || _duplicate(_recentOpens, data)) return;
    final remote = RemotePushAction.fromData(data);
    if (remote != null) {
      _queueRemoteOpen(remote, storeAsPending: true);
    } else if (data['announcement_id'] is String) {
      _queueAnnouncementOpen(
        data['announcement_id'] as String,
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
    if (_launchRead) return;
    _launchRead = true;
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

  Future<void> _handleForegroundMessage(RemoteMessage message) async {
    if (pushExpired(message.data) ||
        _duplicate(_recentForeground, message.data)) {
      return;
    }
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
        onOpen: () => _openData(message.data),
        expiresAt: message.data['expires_at']?.toString(),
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
        onOpen: () => _openData(message.data),
        expiresAt: action.expiresAt,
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
      (action.requestId ?? action.shareId ?? action.location).hashCode &
          0x7fffffff,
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
