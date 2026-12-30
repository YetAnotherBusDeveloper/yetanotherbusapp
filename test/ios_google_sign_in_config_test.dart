import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/core/api_config.dart';
import 'package:taiwanbus_flutter/core/auth_service.dart';

void main() {
  test(
    'iOS Info.plist configures GIDClientID, GIDServerClientID, and matching URL scheme',
    () {
      final plistFile = File('ios/YABus/Info.plist');
      expect(plistFile.existsSync(), isTrue);

      final content = plistFile.readAsStringSync();

      String? readStringValue(String keyName) {
        final match = RegExp(
          '<key>${RegExp.escape(keyName)}</key>\\s*<string>([^<]+)</string>',
        ).firstMatch(content);
        return match?.group(1)?.trim();
      }

      final clientId = readStringValue('GIDClientID');
      final serverClientId = readStringValue('GIDServerClientID');

      expect(clientId, ApiConfig.defaultGoogleIosClientId);
      expect(serverClientId, ApiConfig.defaultGoogleWebClientId);

      final reversedClientId = clientId!.split('.').reversed.join('.');
      final urlSchemesMatch = RegExp(
        r'<key>CFBundleURLSchemes</key>\s*<array>(.*?)</array>',
        dotAll: true,
      ).firstMatch(content);
      expect(urlSchemesMatch, isNotNull);

      final urlSchemes = RegExp(r'<string>([^<]+)</string>')
          .allMatches(urlSchemesMatch!.group(1)!)
          .map((match) => match.group(1)!.trim())
          .toSet();

      expect(urlSchemes, contains(reversedClientId));
    },
  );

  group('AuthService.resolveGoogleSignInInitParams', () {
    test('leaves iOS params null when no overrides are set', () {
      final params = AuthService.resolveGoogleSignInInitParams(
        isWeb: false,
        platform: TargetPlatform.iOS,
        iosClientIdOverride: '',
        webClientIdOverride: '   ',
      );

      expect(params.clientId, isNull);
      expect(params.serverClientId, isNull);
    });

    test('pairs web-only override with default iOS client ID on iOS', () {
      const stagingWebClientId =
          '1234567890-stagingweb.apps.googleusercontent.com';
      final params = AuthService.resolveGoogleSignInInitParams(
        isWeb: false,
        platform: TargetPlatform.iOS,
        iosClientIdOverride: '',
        webClientIdOverride: stagingWebClientId,
      );

      expect(params.clientId, ApiConfig.defaultGoogleIosClientId);
      expect(params.serverClientId, stagingWebClientId);
    });

    test('pairs iOS-only override with default web client ID on iOS', () {
      const customIosClientId =
          '1234567890-customios.apps.googleusercontent.com';
      final params = AuthService.resolveGoogleSignInInitParams(
        isWeb: false,
        platform: TargetPlatform.iOS,
        iosClientIdOverride: customIosClientId,
        webClientIdOverride: '',
      );

      expect(params.clientId, customIosClientId);
      expect(params.serverClientId, ApiConfig.defaultGoogleWebClientId);
    });

    test('uses both overrides when both are supplied on iOS', () {
      const customIosClientId =
          '1234567890-customios.apps.googleusercontent.com';
      const customWebClientId =
          '1234567890-customweb.apps.googleusercontent.com';
      final params = AuthService.resolveGoogleSignInInitParams(
        isWeb: false,
        platform: TargetPlatform.iOS,
        iosClientIdOverride: customIosClientId,
        webClientIdOverride: customWebClientId,
      );

      expect(params.clientId, customIosClientId);
      expect(params.serverClientId, customWebClientId);
    });

    test('falls back to the default web client ID on Android', () {
      for (final blank in ['', '   ']) {
        final params = AuthService.resolveGoogleSignInInitParams(
          isWeb: false,
          platform: TargetPlatform.android,
          iosClientIdOverride: 'ignored-ios-id',
          webClientIdOverride: blank,
        );

        expect(params.clientId, isNull);
        expect(params.serverClientId, ApiConfig.defaultGoogleWebClientId);
      }
    });

    test('adds no default on the web, even in an Android browser', () {
      final params = AuthService.resolveGoogleSignInInitParams(
        isWeb: true,
        platform: TargetPlatform.android,
        iosClientIdOverride: '',
        webClientIdOverride: '',
      );

      expect(params.clientId, isNull);
      expect(params.serverClientId, isNull);
    });

    test('passes only web client ID override on non-iOS platforms', () {
      const customWebClientId =
          '1234567890-customweb.apps.googleusercontent.com';
      final androidParams = AuthService.resolveGoogleSignInInitParams(
        isWeb: false,
        platform: TargetPlatform.android,
        iosClientIdOverride: 'ignored-ios-id',
        webClientIdOverride: customWebClientId,
      );

      expect(androidParams.clientId, isNull);
      expect(androidParams.serverClientId, customWebClientId);
    });
  });
}
