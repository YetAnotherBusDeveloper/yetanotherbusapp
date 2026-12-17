import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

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

      expect(clientId, isNotNull);
      expect(clientId, endsWith('.apps.googleusercontent.com'));
      expect(serverClientId, isNotNull);
      expect(serverClientId, endsWith('.apps.googleusercontent.com'));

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
}
