import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_build_info.dart';

class AdService {
  AdService._();

  static final AdService instance = AdService._();

  static bool get isSupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  static String get bannerAdUnitId => bannerUnitFor(
    defaultTargetPlatform,
    release: kReleaseMode,
    appStoreBuild: AppBuildInfo.isAppStoreBuild,
    installerStore: instance._installerStore,
  );

  @visibleForTesting
  static String bannerUnitFor(
    TargetPlatform platform, {
    required bool release,
    required bool appStoreBuild,
    String? installerStore,
  }) {
    switch (platform) {
      case TargetPlatform.android:
        return release
            ? 'ca-app-pub-4517104314307871/7453350731'
            : 'ca-app-pub-3940256099942544/9214589741';
      case TargetPlatform.iOS:
        // TestFlight and the App Store share the same signed binary.
        final isAppleDistribution =
            installerStore == 'com.apple' ||
            installerStore == 'com.apple.testflight';
        return release && appStoreBuild && isAppleDistribution
            ? 'ca-app-pub-4517104314307871/3282598714'
            : 'ca-app-pub-3940256099942544/2435281174';
      default:
        throw UnsupportedError('No banner ad unit for $platform');
    }
  }

  static const String _adToggleLockedKey = 'ad_toggle_locked';

  bool _initialized = false;
  Future<void>? _initFuture;
  Future<void>? _startupReady;
  String? _installerStore;
  Future<bool>? _consentInfoUpdate;
  Future<void>? _privacyOptionsRefresh;
  final _privacyOptionsRequired = ValueNotifier(false);
  final _bannerRevision = ValueNotifier(0);

  ValueListenable<bool> get privacyOptionsRequired => _privacyOptionsRequired;
  ValueListenable<int> get bannerRevision => _bannerRevision;

  /// Set before mounting any banner. All initialization paths share this gate.
  void deferUntil(Future<void>? readiness) {
    _startupReady = readiness;
  }

  Future<void> waitUntilReady() => _startupReady ?? Future<void>.value();

  /// Whether the ad SDK is initialized and the platform supports ads.
  bool get isAvailable => _initialized && isSupported;

  Future<void> initialize() {
    if (_initialized || !isSupported) return Future<void>.value();
    _initFuture ??= _initializeInternal();
    return _initFuture!;
  }

  Future<void> _initializeInternal() async {
    try {
      await waitUntilReady();
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        await MobileAds.instance.setSameAppKeyEnabled(false);
        if (!await _prepareIosConsent()) {
          // A new slot can retry if this launch started offline.
          _initFuture = null;
          return;
        }
        if (kReleaseMode && AppBuildInfo.isAppStoreBuild) {
          _installerStore = (await PackageInfo.fromPlatform()).installerStore;
        }
      }
      await MobileAds.instance.initialize();
      _initialized = true;
    } catch (_) {
      // Silently fail – ads are non-critical.
      if (defaultTargetPlatform == TargetPlatform.iOS) _initFuture = null;
    }
  }

  Future<bool> _prepareIosConsent() async {
    if (await _updateConsentInfo()) {
      await ConsentForm.loadAndShowConsentFormIfRequired((_) {});
    }
    // A failed update can still leave a valid decision from a prior session.
    await _syncPrivacyOptionsRequirement();
    return ConsentInformation.instance.canRequestAds();
  }

  /// Banners and the settings entry share one in-flight UMP update.
  Future<bool> _updateConsentInfo() {
    final pending = _consentInfoUpdate;
    if (pending != null) return pending;
    final updated = Completer<bool>();
    ConsentInformation.instance.requestConsentInfoUpdate(
      ConsentRequestParameters(),
      () => updated.complete(true),
      (_) => updated.complete(false),
    );
    return _consentInfoUpdate = updated.future.whenComplete(
      () => _consentInfoUpdate = null,
    );
  }

  Future<void> _syncPrivacyOptionsRequirement() async {
    _privacyOptionsRequired.value =
        await ConsentInformation.instance
            .getPrivacyOptionsRequirementStatus() ==
        PrivacyOptionsRequirementStatus.required;
  }

  /// Keeps the privacy entry reachable when ads are off and no banner runs UMP.
  /// Only updates consent info; consent forms still wait for a banner slot.
  Future<void> refreshPrivacyOptionsRequirement() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) {
      return Future<void>.value();
    }
    return _privacyOptionsRefresh ??= _refreshPrivacyOptionsRequirement();
  }

  Future<void> _refreshPrivacyOptionsRequirement() async {
    try {
      await waitUntilReady();
      // The status is only meaningful after a successful update this launch.
      if (await _updateConsentInfo()) {
        await _syncPrivacyOptionsRequirement();
        return;
      }
    } catch (_) {
      // Keep the last known entry state.
    }
    _privacyOptionsRefresh = null;
  }

  Future<bool> showPrivacyOptions() async {
    if (!_privacyOptionsRequired.value) return false;
    try {
      await _initFuture;
      var success = false;
      await ConsentForm.showPrivacyOptionsForm((error) {
        success = error == null;
      });
      if (!success) return false;
      // Discard ads loaded under the previous choice. Only mounted, enabled
      // slots will trigger a fresh consent check and another ad request.
      _initialized = false;
      _initFuture = null;
      _bannerRevision.value++;
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Returns `true` if the ad toggle has been permanently locked.
  Future<bool> isAdToggleLocked() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_adToggleLockedKey) ?? false;
  }

  /// Permanently lock the ad toggle. Can only be reset by reinstalling the app.
  Future<void> lockAdToggle() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_adToggleLockedKey, true);
  }
}
