// Run with flutter test --platform chrome test/apple_sign_in_browser.dart.
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_web_plugins/flutter_web_plugins.dart';
import 'package:http/browser_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:taiwanbus_flutter/core/api_config.dart';
import 'package:taiwanbus_flutter/core/auth_service.dart';
import 'package:taiwanbus_flutter/core/auth_token_store.dart';
import 'package:taiwanbus_flutter/core/web_auth_callback_web.dart';
import 'package:url_launcher_web/url_launcher_web.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AuthTokenStore.token = null;
  });

  test('disabled and older servers do not offer Apple', () async {
    for (final status in [200, 404, 503]) {
      final service = AuthService();
      await http.runWithClient(
        service.refreshAppleWebSupport,
        () =>
            MockClient((_) async => http.Response('{"enabled":false}', status)),
      );
      expect(service.supportsAppleSignIn, isFalse);
      await expectLater(service.startLogin('apple'), throwsArgumentError);
      await expectLater(
        service.startProviderLink('apple'),
        throwsArgumentError,
      );
    }
  });

  test('Apple opens browser OAuth in this tab, not the native sheet', () async {
    UrlLauncherPlugin.registerWith(webPluginRegistrar);
    final service = AuthService(
      appleCredentialRequest: ({required hashedNonce}) async =>
          fail('Native Apple sign-in was requested on the web'),
    );
    await http.runWithClient(
      service.refreshAppleWebSupport,
      () => MockClient((request) async {
        expect(request.url.path, '/api/v1/auth/apple-web-config');
        return http.Response('{"enabled":true}', 200);
      }),
    );
    expect(service.supportsAppleSignIn, isTrue);

    final open = 'open'.toJS;
    final original = globalContext.getProperty<JSFunction>(open);
    addTearDown(() => globalContext.setProperty(open, original));
    late Uri target;
    late String window;
    globalContext.setProperty(
      open,
      ((JSString url, JSString name, JSString options) {
        target = Uri.parse(url.toDart);
        window = name.toDart;
      }).toJS,
    );
    expect(await service.startLogin('apple'), isTrue);
    expect(window, '_self');
    expect(target.path, '/api/v1/auth/apple-start');
    expect(target.queryParameters['platform'], 'web');
    expect(target.queryParameters['redirect'], ApiConfig.webAuthRedirectUri);
    expect(target.queryParameters['device_key'], isNotEmpty);
    expect(service.session, isNull);
  });

  test(
    'linking uses the bearer session and accepts the binding cookie',
    () async {
      final client = BrowserClient();
      addTearDown(client.close);
      enableAppleLinkCookies(client);
      expect(client.withCredentials, isTrue);
      final service = AuthService(supportsAppleSignIn: true);
      AuthTokenStore.token = 'test-session';
      const target = 'https://appleid.apple.com/auth/authorize';
      final url = await http.runWithClient(
        () => service.startProviderLink('apple'),
        () => MockClient((request) async {
          expect(request.url.path, '/api/v1/auth/link/apple-start');
          expect(request.method, 'POST');
          expect(request.headers['Authorization'], 'Bearer test-session');
          expect(jsonDecode(request.body), {
            'platform': 'web',
            'redirect': ApiConfig.webAuthRedirectUri,
          });
          return http.Response(jsonEncode({'authorization_url': target}), 200);
        }),
      );
      expect(url, target);
    },
  );
}
