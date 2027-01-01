import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
// Use the plugin's codecs so the tests exercise the actual SDK calls.
// ignore: implementation_imports
import 'package:google_mobile_ads/src/ad_instance_manager.dart';
// ignore: implementation_imports
import 'package:google_mobile_ads/src/ump/user_messaging_codec.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:taiwanbus_flutter/app/bus_app.dart';
import 'package:taiwanbus_flutter/core/ad_service.dart';
import 'package:taiwanbus_flutter/widgets/ad_banner_widget.dart';

import 'support/ad_test_controller.dart';

void main() {
  const testUnit = 'ca-app-pub-3940256099942544/2435281174';
  const liveUnit = 'ca-app-pub-4517104314307871/3282598714';

  test('App Store and TestFlight releases share the live iOS banner', () {
    String unit(String? store, {bool release = true, bool signed = true}) =>
        AdService.bannerUnitFor(
          TargetPlatform.iOS,
          release: release,
          appStoreBuild: signed,
          installerStore: store,
        );

    for (final store in ['com.apple', 'com.apple.testflight']) {
      expect(unit(store), liveUnit);
      expect(unit(store, signed: false), testUnit);
      expect(unit(store, release: false), testUnit);
    }
    expect(unit('com.apple.simulator'), testUnit);
    expect(unit('unknown'), testUnit);
    expect(unit(null), testUnit);
    expect(
      AdService.bannerUnitFor(
        TargetPlatform.android,
        release: true,
        appStoreBuild: false,
      ),
      'ca-app-pub-4517104314307871/7453350731',
    );
  });

  // Runs first so the shared AdService has no earlier consent state.
  testWidgets('the privacy refresh and a banner share one UMP update', (
    tester,
  ) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final ump = MethodChannel(
      'plugins.flutter.io/google_mobile_ads/ump',
      StandardMethodCodec(UserMessagingCodec()),
    );
    final calls = <String>[];
    final update = Completer<void>();
    messenger.setMockMethodCallHandler(ump, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'ConsentInformation#requestConsentInfoUpdate':
          await update.future;
          return null;
        case 'ConsentInformation#getPrivacyOptionsRequirementStatus':
          return 0;
        case 'ConsentInformation#canRequestAds':
          return false;
        default:
          return null;
      }
    });
    messenger.setMockMethodCallHandler(instanceManager.channel, (call) async {
      calls.add(call.method);
      return null;
    });

    Iterable<String> updates() =>
        calls.where((m) => m == 'ConsentInformation#requestConsentInfoUpdate');

    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      final refresh = AdService.instance.refreshPrivacyOptionsRequirement();
      final init = AdService.instance.initialize();
      await tester.pump();
      // The banner reached UMP while the settings refresh was still pending.
      expect(calls, contains('MobileAds#setSameAppKeyEnabled'));
      expect(updates(), hasLength(1));

      update.complete();
      await tester.pump();
      await refresh;
      await init;
      expect(updates(), hasLength(1));
      expect(
        calls,
        containsAllInOrder([
          'UserMessagingPlatform#loadAndShowConsentFormIfRequired',
          'ConsentInformation#canRequestAds',
        ]),
      );
      expect(calls, isNot(contains('MobileAds#initialize')));
      expect(AdService.instance.privacyOptionsRequired.value, isFalse);
    } finally {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(instanceManager.channel, null);
      messenger.setMockMethodCallHandler(ump, null);
    }
  });

  testWidgets('iOS gates banners on UMP and discards stale ads', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final controller = await createAdTestController();
    addTearDown(controller.dispose);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final ump = MethodChannel(
      'plugins.flutter.io/google_mobile_ads/ump',
      StandardMethodCodec(UserMessagingCodec()),
    );
    final calls = <String>[];
    var allowed = false;
    messenger.setMockMethodCallHandler(ump, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'ConsentInformation#getPrivacyOptionsRequirementStatus':
          return 1;
        case 'ConsentInformation#canRequestAds':
          return allowed;
        default:
          return null;
      }
    });
    final banners = <BannerAd>[];
    messenger.setMockMethodCallHandler(instanceManager.channel, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'MobileAds#setSameAppKeyEnabled':
          expect(call.arguments['isEnabled'], isFalse);
          return null;
        case 'MobileAds#initialize':
          return InitializationStatus({});
        case 'loadBannerAd':
          banners.add(instanceManager.adFor(call.arguments['adId']) as BannerAd);
          return null;
        default:
          return null;
      }
    });

    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      final firstFrame = Completer<void>();
      AdService.instance.deferUntil(firstFrame.future);
      await tester.pumpWidget(
        MaterialApp(
          home: AppControllerScope(
            controller: controller,
            child: const Scaffold(body: AdBannerWidget(isInline: true)),
          ),
        ),
      );
      await tester.pump();
      expect(calls, isEmpty);
      firstFrame.complete();
      await tester.pump();
      await tester.pump();
      expect(calls, contains('ConsentInformation#canRequestAds'));
      expect(calls, isNot(contains('MobileAds#initialize')));
      expect(banners, isEmpty);
      expect(AdService.instance.privacyOptionsRequired.value, isTrue);

      allowed = true;
      expect(await AdService.instance.showPrivacyOptions(), isTrue);
      await tester.pump();
      await tester.pump();
      expect(
        calls,
        containsAllInOrder([
          'UserMessagingPlatform#showPrivacyOptionsForm',
          'MobileAds#setSameAppKeyEnabled',
          'ConsentInformation#requestConsentInfoUpdate',
          'UserMessagingPlatform#loadAndShowConsentFormIfRequired',
          'ConsentInformation#canRequestAds',
          'MobileAds#initialize',
          'loadBannerAd',
        ]),
      );
      expect(banners.single.adUnitId, testUnit);
      expect(banners.single.request.nonPersonalizedAds, isTrue);

      allowed = false;
      expect(await AdService.instance.showPrivacyOptions(), isTrue);
      await tester.pump();
      await tester.pump();
      expect(calls, contains('disposeAd'));
      expect(banners, hasLength(1));
      expect(AdService.instance.isAvailable, isFalse);
    } finally {
      AdService.instance.deferUntil(null);
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(instanceManager.channel, null);
      messenger.setMockMethodCallHandler(ump, null);
    }
  });
}
