import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'android_trip_monitor.dart';
import 'platform_notification_service.dart';

class TripMonitorNotifications {
  TripMonitorNotifications._();

  static final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  static bool _initialized = false;
  static Future<void>? _initialization;

  static Future<void> initialize() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) {
      return Future.value();
    }
    return _initialization ??= _initializeIOS();
  }

  static Future<void> _initializeIOS() async {
    const settings = InitializationSettings(
      // Even dismissing a route can initialize the plugin to cancel an alert.
      // Only an explicit requestPermission() may show the system prompt.
      iOS: DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      ),
    );
    try {
      _initialized = await _plugin.initialize(settings) ?? false;
    } on MissingPluginException {
      _initialized = false;
    } on PlatformException {
      _initialized = false;
    }
  }

  /// The synced reminder preference says nothing about this device's grant.
  /// Checking access must not initialize callbacks or display a system prompt.
  /// A detached channel is unknown, not evidence of a revoked grant.
  static Future<bool?> androidNotificationsEnabled() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
    try {
      return await AndroidFlutterLocalNotificationsPlugin()
          .areNotificationsEnabled();
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// Live Activity and background location are independent of permission
  /// to post a local alert. This check never displays a system prompt.
  static Future<bool?> iosNotificationsEnabled() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return null;
    try {
      final permissions = await IOSFlutterLocalNotificationsPlugin()
          .checkPermissions();
      return permissions?.isEnabled;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  static Future<bool> requestPermission() async {
    if (kIsWeb) {
      return platformNotifications.requestPermission();
    }

    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return AndroidTripMonitor.requestNotificationPermission();
      case TargetPlatform.iOS:
        await initialize();
        if (!_initialized) return false;
        final implementation = _plugin
            .resolvePlatformSpecificImplementation<
              IOSFlutterLocalNotificationsPlugin
            >();
        try {
          return await implementation?.requestPermissions(
                alert: true,
                badge: true,
                sound: true,
              ) ??
              false;
        } on MissingPluginException {
          return false;
        } on PlatformException {
          return false;
        }
      default:
        return platformNotifications.requestPermission();
    }
  }

  /// True only if the platform accepted the request, not proof of delivery.
  static Future<bool> showBoardingCheckPrompt({
    required String routeName,
    required String boardingStopName,
    String? destinationStopName,
  }) async {
    final body = destinationStopName == null || destinationStopName.trim().isEmpty
        ? '$boardingStopName 的公車已經到了，你有上車嗎？'
        : '$boardingStopName 的公車已經到了，你有上車嗎？已上車的話會繼續提醒你前往 $destinationStopName。';

    if (kIsWeb) {
      await platformNotifications.show(
        id: 6201,
        title: '$routeName 上車確認',
        body: body,
      );
      return true;
    }

    if (defaultTargetPlatform == TargetPlatform.iOS) {
      if (await iosNotificationsEnabled() != true) return false;
      await initialize();
      if (!_initialized) {
        return false;
      }
      try {
        await _plugin.show(
          6201,
          '$routeName 上車確認',
          body,
          const NotificationDetails(
            iOS: DarwinNotificationDetails(
              presentAlert: true,
              presentBadge: true,
              presentSound: true,
              interruptionLevel: InterruptionLevel.timeSensitive,
            ),
          ),
        );
      } on MissingPluginException {
        return false;
      } on PlatformException {
        return false;
      }
      return true;
    }

    // Desktop (Windows / Linux / macOS) — use platform notification service.
    if (defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.macOS) {
      await platformNotifications.show(
        id: 6201,
        title: '$routeName 上車確認',
        body: body,
      );
      return true;
    }
    return false;
  }

  static Future<void> cancelBoardingCheckPrompt() async {
    if (kIsWeb) {
      await platformNotifications.cancel(6201);
      return;
    }

    if (defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.macOS) {
      await platformNotifications.cancel(6201);
      return;
    }

    // Android's native trip service owns its alerts. It does not show a
    // Flutter boarding notification, so it has nothing to cancel here.
    if (defaultTargetPlatform != TargetPlatform.iOS) return;
    await initialize();
    if (!_initialized) {
      return;
    }
    try {
      await _plugin.cancel(6201);
    } on MissingPluginException {
      return;
    } on PlatformException {
      return;
    }
  }
}
