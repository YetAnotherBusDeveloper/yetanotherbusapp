import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show Locale, WidgetsBinding;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'api_config.dart';
import 'api_http.dart';
import 'api_user_agent.dart';
import 'app_launch_service.dart';
import 'auth_token_store.dart';
import 'remote_trip_service.dart';
import 'startup_permission_service.dart';

enum PushStatus {
  starting,
  waitingForApple,
  registered,
  disabled,
  denied,
  unavailable,
  retrying,
}

/// One writer per installation. Reads current permission before even an FID
/// refresh; old requests must not win a race with opt-out, login or rotation.
/// Nothing in these preferences is part of account sync.
class PushRegistration extends ChangeNotifier {
  static const _newsKey = 'push.announcements';
  static const _accountKey = 'push.account';
  static const _detachKey = 'push.detachPending';
  static const _webKey = 'push.browserInstallation';
  static const _retrySeconds = [1, 3, 10, 30, 90];

  bool _announcements = true;
  bool _account = true;
  bool _tracking = false;
  String _language = 'zh';
  bool _connected = false;
  bool _ask = false;
  bool _dirty = false;
  bool _active = true;
  String? _appleEnvironment;
  String? _vapidKey;
  String? _nextFid;
  String? _lastFid;
  String? _removedFid;
  Completer<String>? _registration;
  bool _signingOut = false;
  String? _installationKey;
  Future<void>? _writes;
  Future<SharedPreferences>? _preferences;
  Timer? _retry;
  int _attempt = 0;
  PushStatus _status = PushStatus.starting;

  PushStatus get status => _status;
  bool get announcements => _announcements;
  bool get account => _account;
  bool get _apple => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
  bool get _wantsPush => _announcements || _account;
  Uri get _uri => Uri.parse('${ApiConfig.baseUrl}/api/v1/push/fcm-token');
  FirebaseMessaging get _messaging => FirebaseMessaging.instance;

  Future<SharedPreferences> loadPreferences() {
    return _preferences ??= SharedPreferences.getInstance().then((prefs) {
      _announcements = prefs.getBool(_newsKey) ?? true;
      _account = prefs.getBool(_accountKey) ?? true;
      notifyListeners();
      return prefs;
    });
  }

  Future<void> update({bool? announcements, bool? account}) async {
    final prefs = await loadPreferences();
    if (announcements != null) {
      _announcements = announcements;
      await prefs.setBool(_newsKey, announcements);
    }
    if (account != null) {
      _account = account;
      await prefs.setBool(_accountKey, account);
      if (!account) await prefs.setBool(_detachKey, true);
    }
    notifyListeners();
    await refresh(ask: announcements == true || account == true);
  }

  /// No FID, APNs token or login credential is persisted here. The native
  /// marker is excluded from OS backup; Web keeps its own origin-local key.
  Future<String> _key(SharedPreferences prefs) async {
    if (_installationKey != null) return _installationKey!;
    if (!kIsWeb) {
      final marker = await AppLaunchService.instance.pushInstallation();
      if (marker == null) throw StateError('No installation storage');
      return _installationKey = sha256
          .convert(utf8.encode('push-v1:$marker'))
          .toString();
    }
    final existing = prefs.getString(_webKey);
    if (existing != null && RegExp(r'^[0-9a-f]{64}$').hasMatch(existing)) {
      return _installationKey = existing;
    }
    final random = Random.secure();
    final key = sha256
        .convert(List.generate(32, (_) => random.nextInt(256)))
        .toString();
    if (!await prefs.setString(_webKey, key)) {
      throw StateError('No browser storage');
    }
    return _installationKey = key;
  }

  Future<void> connect({
    String? environment,
    String? webVapidKey,
    bool ask = true,
  }) {
    _appleEnvironment = environment;
    _vapidKey = webVapidKey;
    _connected = true;
    return refresh(ask: ask);
  }

  void unavailable() => _setStatus(PushStatus.unavailable);

  void configure({required bool tracking, Locale? locale}) {
    final preferred =
        locale ?? WidgetsBinding.instance.platformDispatcher.locale;
    final language = preferred.languageCode == 'zh' ? 'zh' : 'en';
    if (_tracking == tracking && language == _language) return;
    _language = language;
    _tracking = tracking;
    if (_lastFid != null) unawaited(syncAccount());
  }

  void setActive(bool active) {
    _active = active;
    if (!active) _retry?.cancel();
  }

  /// Subscribe before register(): the SDK can emit synchronously, or much
  /// later (including spontaneous rotation outside a registration call).
  void registered(String fid) {
    if (fid.isEmpty) return;
    final waiting = _registration;
    if (waiting != null && !waiting.isCompleted) {
      waiting.complete(fid);
      return;
    }
    // A routine SDK sync can report the same FID after the backend removed
    // an inactive registration. Coalesce only a callback already being
    // handled, not a later refresh of the same installation.
    if (!_wantsPush || (_writes != null && fid == _lastFid)) return;
    _nextFid = fid;
    if (_connected) unawaited(refresh());
  }

  void unregistered(String fid) {
    if (fid.isEmpty || (_lastFid != fid && _nextFid != fid)) return;
    if (_lastFid == fid) _lastFid = null;
    if (_nextFid == fid) _nextFid = null;
    _removedFid = fid;
    if (_connected) unawaited(refresh());
  }

  Future<String> _register() async {
    final waiting = _registration = Completer<String>();
    try {
      await _messaging
          .register(vapidKey: kIsWeb ? _vapidKey : null)
          .timeout(apiRequestTimeout);
      return await waiting.future.timeout(apiRequestTimeout);
    } finally {
      _registration = null;
    }
  }

  Future<void> syncAccount() async {
    if (AuthTokenStore.token == null || !_account) return;
    if (_connected) await refresh();
  }

  Future<void> beforeLogout() async {
    if (AuthTokenStore.token == null) return;
    _signingOut = true;
    try {
      // If offline, finish detaching by installation key on next activation,
      // even after the login token has been erased locally.
      final prefs = await loadPreferences();
      await prefs.setBool(_detachKey, true);
      if (await RemoteTripService.instance.unregisterPush() &&
          _writes == null) {
        await prefs.remove(_detachKey);
      }
    } catch (_) {
      // Logout and server-side session revocation must continue.
    }
  }

  void afterLogout() => _signingOut = false;

  Future<void> refresh({bool ask = false, bool retry = false}) {
    _retry?.cancel();
    if (!retry) _attempt = 0;
    _ask |= ask;
    _dirty = true;
    return _writes ??= _drain();
  }

  Future<void> _drain() async {
    try {
      while (_dirty) {
        _dirty = false;
        final prompt = _ask;
        _ask = false;
        final refreshed = _nextFid;
        _nextFid = null;
        try {
          await _sync(prompt, refreshed);
        } catch (_) {
          // Native and HTTP exceptions can contain credentials or tokens.
          _schedule(PushStatus.retrying);
        }
      }
    } finally {
      _writes = null;
    }
  }

  Future<void> _remove(
    String key, {
    required bool accountOnly,
    String? fid,
  }) async {
    final response = await http
        .delete(
          _uri,
          headers: {...apiJsonContentHeaders, 'User-Agent': ApiUserAgent.value},
          body: jsonEncode({
            'installation_key': key,
            'account_only': accountOnly,
            'fid': ?fid,
          }),
        )
        .timeout(apiRequestTimeout);
    if (response.statusCode != 200) throw StateError('Removal pending');
  }

  Future<void> _sync(bool prompt, String? refreshed) async {
    final prefs = await loadPreferences();
    final key = await _key(prefs);
    final removed = _removedFid;
    if (removed != null) {
      await _remove(key, accountOnly: false, fid: removed);
      if (_removedFid == removed) _removedFid = null;
    }
    if (prefs.getBool(_detachKey) == true) {
      await _remove(key, accountOnly: true);
      await prefs.remove(_detachKey);
    }
    if (!_connected) {
      unavailable();
      return;
    }
    if (prompt && _apple && _wantsPush) {
      await StartupPermissionService.instance.requestInitialPermissions();
    }
    final settings = prompt && !_apple && _wantsPush
        ? await _messaging.requestPermission()
        : await _messaging.getNotificationSettings().timeout(apiRequestTimeout);
    if (_wantsPush &&
        settings.authorizationStatus == AuthorizationStatus.notDetermined) {
      // Not yet asked is not a refusal. In particular, do not register an
      // FID or unsubscribe a legacy installation during onboarding.
      _setStatus(PushStatus.starting);
      return;
    }
    final allowed =
        settings.authorizationStatus == AuthorizationStatus.authorized ||
        settings.authorizationStatus == AuthorizationStatus.provisional;
    if (!_wantsPush || !allowed) {
      _lastFid = null;
      _nextFid = null;
      if (!kIsWeb) await _messaging.setAutoInitEnabled(false);
      await _remove(key, accountOnly: false);
      if (!_apple || (await _messaging.getAPNSToken())?.isNotEmpty == true) {
        await _messaging.unregister().timeout(apiRequestTimeout);
      }
      _setStatus(_wantsPush ? PushStatus.denied : PushStatus.disabled);
      return;
    }
    String? apns;
    if (_apple) {
      apns = await _messaging.getAPNSToken();
      if (apns == null || apns.isEmpty) {
        _schedule(PushStatus.waitingForApple);
        return;
      }
      if (_appleEnvironment == null) {
        unavailable();
        return;
      }
    }
    if (!kIsWeb && !_messaging.isAutoInitEnabled) {
      await _messaging.setAutoInitEnabled(true);
    }
    final fid = refreshed ?? await _register();
    if (_dirty) return;
    _lastFid = fid;
    final session = AuthTokenStore.token;
    final response = await http
        .post(
          _uri,
          headers: ApiUserAgent.applyTo(apiJsonContentHeaders),
          body: jsonEncode({
            'fid': fid,
            'platform': kIsWeb
                ? 'web'
                : defaultTargetPlatform.name.toLowerCase(),
            'installation_key': key,
            'enabled': _announcements,
            if (_apple) ...{
              // Match pre-FCM subscriptions without sending the raw APNs token.
              'apns_digest': sha256
                  .convert(utf8.encode(apns!.toLowerCase()))
                  .toString(),
              'environment': _appleEnvironment,
            },
          }),
        )
        .timeout(apiRequestTimeout);
    if (_dirty) return;
    if (response.statusCode != 200) {
      _schedule(PushStatus.retrying);
      return;
    }
    if (session != null &&
        session == AuthTokenStore.token &&
        !_signingOut &&
        _account) {
      final bound = await RemoteTripService.instance.registerPush(
        fid,
        installationKey: key,
        trackingEnabled: _tracking,
        language: _language,
      );
      if (!bound) {
        _schedule(PushStatus.retrying);
        return;
      }
    }
    _setStatus(PushStatus.registered);
  }

  void _setStatus(PushStatus value) {
    if (value == _status) return;
    _status = value;
    notifyListeners();
  }

  void _schedule(PushStatus value) {
    _setStatus(value);
    if (_dirty || !_active || _attempt >= _retrySeconds.length) return;
    _retry?.cancel();
    _retry = Timer(Duration(seconds: _retrySeconds[_attempt++]), () {
      unawaited(refresh(retry: true));
    });
  }

  @override
  void dispose() {
    _retry?.cancel();
    super.dispose();
  }
}
