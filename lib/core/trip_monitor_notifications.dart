import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show Locale, WidgetsBinding;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../l10n/app_localizations.dart';
import 'android_trip_monitor.dart';
import 'boarding_action_port.dart';
import 'platform_notification_service.dart';

typedef BoardingActionHandler = void Function(bool boarded, String promptId);

@pragma('vm:entry-point')
void onBackgroundBoardingNotificationResponse(NotificationResponse response) {
  final boarded = TripMonitorNotifications.parseBoardingActionId(
    response.actionId,
  );
  final promptId = response.payload;
  if (boarded == null || promptId == null || promptId.isEmpty) {
    return;
  }
  postBoardingActionToMainIsolate(boarded, promptId);
}

class TripMonitorNotifications {
  TripMonitorNotifications._();

  static const int boardingCheckNotificationId = 6201;
  static const String boardingCheckCategoryId = 'yabus_boarding_check';
  static const String boardingActionBoarded = 'yabus_boarding_boarded';
  static const String boardingActionNotBoarded = 'yabus_boarding_not_boarded';

  static final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  static bool _initialized = false;
  static Future<void>? _initialization;
  static BoardingActionHandler? _boardingActionHandler;
  static ({bool boarded, String promptId})? _pendingBoardingAction;

  static bool? parseBoardingActionId(String? actionId) {
    switch (actionId) {
      case boardingActionBoarded:
        return true;
      case boardingActionNotBoarded:
        return false;
      default:
        return null;
    }
  }

  static void setBoardingActionHandler(BoardingActionHandler? handler) {
    _boardingActionHandler = handler;
    if (handler != null) {
      ensureBoardingActionPortRegistered(dispatchBoardingAction);
      final pending = _pendingBoardingAction;
      if (pending != null) {
        _pendingBoardingAction = null;
        handler(pending.boarded, pending.promptId);
      }
    }
  }

  @visibleForTesting
  static void dispatchBoardingAction(bool boarded, String promptId) {
    final handler = _boardingActionHandler;
    if (handler != null) {
      handler(boarded, promptId);
    } else {
      _pendingBoardingAction = (boarded: boarded, promptId: promptId);
    }
  }

  @visibleForTesting
  static void handleNotificationResponseForTesting(
    NotificationResponse response,
  ) => _handleNotificationResponse(response);

  static void _handleNotificationResponse(NotificationResponse response) {
    final boarded = parseBoardingActionId(response.actionId);
    final promptId = response.payload;
    if (boarded == null || promptId == null || promptId.isEmpty) {
      return;
    }
    dispatchBoardingAction(boarded, promptId);
  }

  static Future<void> initializeIOS({Locale? locale}) {
    // A permission request or boarding prompt can race the FCM bootstrap.
    // Share only the in-flight work. Never retain a completed Future tied
    // to a previous callback zone, e.g. while ending a Live Activity.
    if (_initialized) return Future<void>.value();
    return _initialization ??= _initializeIOS(locale).whenComplete(() {
      _initialization = null;
    });
  }

  static Future<void> _initializeIOS(Locale? locale) async {
    ensureBoardingActionPortRegistered(dispatchBoardingAction);

    final preferred =
        locale ?? WidgetsBinding.instance.platformDispatcher.locale;
    final l10n = lookupAppLocalizations(
      AppLocalizations.delegate.isSupported(preferred)
          ? preferred
          : const Locale('en'),
    );
    final settings = InitializationSettings(
      iOS: DarwinInitializationSettings(
        // One owner for ALL iOS categories. Initializing the plugin again
        // would replace both the category set and the boarding callbacks.
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
        notificationCategories: <DarwinNotificationCategory>[
          DarwinNotificationCategory(
            boardingCheckCategoryId,
            actions: <DarwinNotificationAction>[
              DarwinNotificationAction.plain(
                boardingActionBoarded,
                l10n.pushBoarded,
              ),
              DarwinNotificationAction.plain(
                boardingActionNotBoarded,
                l10n.pushNotBoarded,
              ),
            ],
          ),
          DarwinNotificationCategory(
            'yabus_trip_request',
            actions: [
              DarwinNotificationAction.plain(
                'yabus_trip_review',
                l10n.pushReviewTrip,
                options: {
                  DarwinNotificationActionOption.foreground,
                  DarwinNotificationActionOption.authenticationRequired,
                },
              ),
            ],
          ),
        ],
      ),
    );
    try {
      // On Darwin 19.x the result is the permission answer, not setup
      // success: it returns false when all request*Permission flags are off.
      await _plugin.initialize(
        settings,
        onDidReceiveNotificationResponse: _handleNotificationResponse,
        onDidReceiveBackgroundNotificationResponse:
            onBackgroundBoardingNotificationResponse,
      );
      _initialized = true;
    } on MissingPluginException {
      _initialized = false;
    } on PlatformException {
      _initialized = false;
    }
  }

  static Future<bool> requestPermission() async {
    if (kIsWeb) {
      return platformNotifications.requestPermission();
    }

    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        // Android trip notifications and permission already use the native
        // service. Its permission check must not replace the app-wide local
        // notification callback installed by AnnouncementPushService.
        return AndroidTripMonitor.requestNotificationPermission();
      case TargetPlatform.iOS:
        await initializeIOS();
        if (!_initialized) {
          return false;
        }
        final implementation = _plugin
            .resolvePlatformSpecificImplementation<
              IOSFlutterLocalNotificationsPlugin
            >();
        return await implementation?.requestPermissions(
              alert: true,
              badge: true,
              sound: true,
            ) ??
            false;
      default:
        return platformNotifications.requestPermission();
    }
  }

  static Future<void> showBoardingCheckPrompt({
    required String routeName,
    required String boardingStopName,
    String? destinationStopName,
    String? promptId,
  }) async {
    final body =
        destinationStopName == null || destinationStopName.trim().isEmpty
        ? '$boardingStopName 的公車已經到了，你有上車嗎？'
        : '$boardingStopName 的公車已經到了，你有上車嗎？已上車的話會繼續提醒你前往 $destinationStopName。';

    if (kIsWeb) {
      await platformNotifications.show(
        id: boardingCheckNotificationId,
        title: '$routeName 上車確認',
        body: body,
      );
      return;
    }

    if (defaultTargetPlatform == TargetPlatform.iOS) {
      if (promptId == null || promptId.isEmpty) return;
      await initializeIOS();
      if (!_initialized) {
        return;
      }
      try {
        await _plugin.show(
          boardingCheckNotificationId,
          '$routeName 上車確認',
          body,
          const NotificationDetails(
            iOS: DarwinNotificationDetails(
              presentAlert: true,
              presentBadge: true,
              presentSound: true,
              interruptionLevel: InterruptionLevel.timeSensitive,
              categoryIdentifier: boardingCheckCategoryId,
            ),
          ),
          payload: promptId,
        );
      } on MissingPluginException {
        return;
      } on PlatformException {
        return;
      }
      return;
    }

    // Desktop (Windows / Linux / macOS) — use platform notification service.
    if (defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.macOS) {
      await platformNotifications.show(
        id: boardingCheckNotificationId,
        title: '$routeName 上車確認',
        body: body,
      );
      return;
    }
  }

  static Future<void> cancelBoardingCheckPrompt() async {
    if (kIsWeb) {
      await platformNotifications.cancel(boardingCheckNotificationId);
      return;
    }

    if (defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.macOS) {
      await platformNotifications.cancel(boardingCheckNotificationId);
      return;
    }

    if (defaultTargetPlatform != TargetPlatform.iOS) {
      return;
    }

    await initializeIOS();
    if (!_initialized) {
      return;
    }
    try {
      await _plugin.cancel(boardingCheckNotificationId);
    } on MissingPluginException {
      return;
    } on PlatformException {
      return;
    }
  }
}
