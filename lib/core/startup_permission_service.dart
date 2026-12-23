import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_build_info.dart';

class StartupPermissionService {
  StartupPermissionService._();

  static final instance = StartupPermissionService._();

  static const _photosPromptAttemptedKey =
      'startup_permissions.photos_prompt_attempted';
  static const _notificationsPromptAttemptedKey =
      'startup_permissions.notifications_prompt_attempted';

  Future<void>? _inProgress;
  Future<void>? _readyToAsk;

  /// Holds the questions back until the first screen stands still.
  void deferUntil(Future<void>? readiness) => _readyToAsk = readiness;

  // The launch UI and APNs registration must wait for the same prompt.
  Future<void> requestInitialPermissions() {
    return _inProgress ??= _requestInitialPermissions();
  }

  Future<void> _requestInitialPermissions() async {
    if (kIsWeb || !Platform.isIOS) {
      return;
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      // App Review rejects a photo library prompt at launch that is unrelated
      // to what the user is doing (5.1.1). Choosing a background image goes
      // through the system photo picker, which needs no permission, so App
      // Store builds skip this prompt.
      if (!AppBuildInfo.isAppStoreBuild) {
        final requestedPhotos = await _requestIfNeeded(
          prefs: prefs,
          preferenceKey: _photosPromptAttemptedKey,
          permission: Permission.photos,
          isSatisfied: _photosPermissionSatisfied,
        );
        if (requestedPhotos) {
          await Future<void>.delayed(const Duration(milliseconds: 350));
        }
      }
      await _requestIfNeeded(
        prefs: prefs,
        preferenceKey: _notificationsPromptAttemptedKey,
        permission: Permission.notification,
        isSatisfied: _notificationPermissionSatisfied,
      );
    } finally {
      _inProgress = null;
    }
  }

  Future<bool> _requestIfNeeded({
    required SharedPreferences prefs,
    required String preferenceKey,
    required Permission permission,
    required bool Function(PermissionStatus status) isSatisfied,
  }) async {
    if (prefs.getBool(preferenceKey) == true) {
      return false;
    }

    PermissionStatus status;
    try {
      status = await permission.status;
    } on PlatformException {
      return false;
    }

    if (isSatisfied(status) ||
        status.isPermanentlyDenied ||
        status.isRestricted) {
      await prefs.setBool(preferenceKey, true);
      return false;
    }

    if (!status.isDenied) {
      return false;
    }

    try {
      await _readyToAsk;
      await permission.request();
      await prefs.setBool(preferenceKey, true);
      return true;
    } on PlatformException {
      return false;
    }
  }

  bool _photosPermissionSatisfied(PermissionStatus status) {
    return status.isGranted || status.isLimited;
  }

  bool _notificationPermissionSatisfied(PermissionStatus status) {
    return status.isGranted || status.isProvisional;
  }
}
