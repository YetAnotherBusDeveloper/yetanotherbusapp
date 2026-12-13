import 'package:flutter/foundation.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'build_profile.dart';

class AdService {
  AdService._();

  static final AdService instance = AdService._();

  static const String bannerAdUnitId = kReleaseMode && !isSuperAlphaBuild
      ? 'ca-app-pub-4517104314307871/7453350731'
      : 'ca-app-pub-3940256099942544/9214589741';

  static bool get isSupported =>
      !isSuperAlphaBuild &&
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android;

  static const String _adToggleLockedKey = 'ad_toggle_locked';

  bool _initialized = false;
  Future<void>? _initFuture;
  Future<void>? _startupReady;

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
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    try {
      await waitUntilReady();
      await MobileAds.instance.initialize();
      _initialized = true;
    } catch (_) {
      // Silently fail – ads are non-critical.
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
