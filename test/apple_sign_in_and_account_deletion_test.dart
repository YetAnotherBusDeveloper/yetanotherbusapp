import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';
import 'package:taiwanbus_flutter/app/bus_app.dart';
import 'package:taiwanbus_flutter/core/account_sync_service.dart';
import 'package:taiwanbus_flutter/core/app_analytics.dart';
import 'package:taiwanbus_flutter/core/app_build_info.dart';
import 'package:taiwanbus_flutter/core/app_controller.dart';
import 'package:taiwanbus_flutter/core/app_launch_service.dart';
import 'package:taiwanbus_flutter/core/app_update_installer.dart';
import 'package:taiwanbus_flutter/core/app_update_service.dart';
import 'package:taiwanbus_flutter/core/auth_service.dart';
import 'package:taiwanbus_flutter/core/auth_token_store.dart';
import 'package:taiwanbus_flutter/core/bus_repository.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/core/storage_service.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/screens/account_screen.dart';

const _credential = AppleSignInCredential(
  identityToken: 'apple-identity-token',
  authorizationCode: 'apple-authorization-code',
  givenName: '小明',
  familyName: '王',
);

http.Response _json(Object body, {int status = 200}) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Future<AuthService> _signedInService({AppleCredentialRequest? apple}) async {
  final service = AuthService(
    supportsAppleSignIn: true,
    appleCredentialRequest: apple,
  );
  await service.completeCallback(
    token: 'yabus-token',
    accountId: '1',
    deviceId: '2',
    role: 'user',
    provider: 'google',
    displayName: 'Google User',
  );
  return service;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AuthTokenStore.token = null;
  });

  group('Sign in with Apple', () {
    test('sends the raw nonce whose hash Apple signed', () async {
      String? signedHash;
      final service = AuthService(
        supportsAppleSignIn: true,
        appleCredentialRequest: ({required hashedNonce}) async {
          signedHash = hashedNonce;
          return _credential;
        },
      );
      late http.Request sent;
      await http.runWithClient(
        () => service.startLogin('apple'),
        () => MockClient((request) async {
          sent = request;
          return _json({
            'token': 'yabus-token',
            'account_id': '1',
            'device_id': '2',
            'role': 'user',
            'provider': 'apple',
            'display_name': '',
          });
        }),
      );

      expect(sent.method, 'POST');
      expect(sent.url.path, '/api/v1/auth/apple-native');
      final body = jsonDecode(sent.body) as Map<String, dynamic>;
      expect(
        sha256.convert(utf8.encode(body['nonce'] as String)).toString(),
        signedHash,
      );
      expect(body['nonce'], isNot(signedHash));
      expect(body['identity_token'], 'apple-identity-token');
      expect(body['authorization_code'], 'apple-authorization-code');
      expect(body['display_name'], '王小明');
      expect(body['device_key'], isNotEmpty);
      expect(service.session?.provider, 'apple');
      // The server had no stored name; the one Apple just shared is used.
      expect(service.session?.displayName, '王小明');
      expect(AuthTokenStore.token, 'yabus-token');
    });

    test('closing the sheet signs nobody in and calls no server', () async {
      final service = AuthService(
        supportsAppleSignIn: true,
        appleCredentialRequest: ({required hashedNonce}) async =>
            throw const AuthCancelledException(),
      );
      var requests = 0;
      await expectLater(
        http.runWithClient(
          () => service.startLogin('apple'),
          () => MockClient((request) async {
            requests++;
            return _json({});
          }),
        ),
        throwsA(isA<AuthCancelledException>()),
      );
      expect(requests, 0);
      expect(service.session, isNull);
    });

    test('is refused where the build does not offer it', () {
      final service = AuthService(supportsAppleSignIn: false);
      expect(() => service.startLogin('apple'), throwsArgumentError);
    });

    test('linking returns the status and merge token', () async {
      final service = await _signedInService(
        apple: ({required hashedNonce}) async => _credential,
      );
      late http.Request sent;
      final result = await http.runWithClient(
        service.linkApple,
        () => MockClient((request) async {
          sent = request;
          return _json({
            'ok': true,
            'status': 'merge_required',
            'provider': 'apple',
            'merge_token': 'merge-token',
          });
        }),
      );
      expect(sent.url.path, '/api/v1/auth/link/apple');
      expect(sent.headers['Authorization'], 'Bearer yabus-token');
      expect(result.status, 'merge_required');
      expect(result.mergeToken, 'merge-token');
    });

    test('names are joined the way they are written', () {
      expect(appleDisplayName('小明', '王'), '王小明');
      expect(appleDisplayName('Ming', 'Wang'), 'Ming Wang');
      expect(appleDisplayName(null, 'Wang'), 'Wang');
      expect(appleDisplayName(' ', null), '');
    });
  });

  group('account deletion', () {
    test('deletes on the server, then forgets the session', () async {
      final service = await _signedInService();
      late http.Request sent;
      await http.runWithClient(
        service.deleteAccount,
        () => MockClient((request) async {
          sent = request;
          return _json({'ok': true});
        }),
      );
      expect(sent.method, 'DELETE');
      expect(sent.url.path, '/api/v1/auth/account');
      expect(sent.headers['Authorization'], 'Bearer yabus-token');
      expect(service.session, isNull);
      expect(AuthTokenStore.token, isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('auth_token'), isNull);
    });

    test('a server error keeps the session so nothing looks deleted', () async {
      final service = await _signedInService();
      await expectLater(
        http.runWithClient(
          service.deleteAccount,
          () => MockClient((request) async => _json({}, status: 500)),
        ),
        throwsException,
      );
      expect(service.session, isNotNull);
    });

    test('an expired sign-in is reported as such', () async {
      final service = await _signedInService();
      await expectLater(
        http.runWithClient(
          service.deleteAccount,
          () => MockClient((request) async => _json({}, status: 401)),
        ),
        throwsA(isA<AuthTokenExpiredException>()),
      );
    });
  });

  group('account screen', () {
    testWidgets('offers Sign in with Apple only where the build supports it', (
      tester,
    ) async {
      for (final supported in [true, false]) {
        final auth = _FakeAuthService(supportsAppleSignIn: supported);
        final controller = await _controller(auth);
        await _pumpAccountScreen(tester, controller);

        final appleButton = find.byType(SignInWithAppleButton);
        expect(appleButton, supported ? findsOneWidget : findsNothing);
        if (supported) {
          expect(find.text('使用 Apple 登入'), findsOneWidget);
          await tester.tap(appleButton);
          await tester.pumpAndSettle();
          expect(auth.loginProviders, ['apple']);
          expect(controller.isAuthenticated, isTrue);
        }
        await _dispose(tester, controller);
      }
    });

    testWidgets('closing the Apple sheet shows no error', (tester) async {
      final auth = _FakeAuthService(supportsAppleSignIn: true)
        ..cancelLogin = true;
      final controller = await _controller(auth);
      await _pumpAccountScreen(tester, controller);

      await tester.tap(find.byType(SignInWithAppleButton));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
      expect(controller.isAuthenticated, isFalse);
      await _dispose(tester, controller);
    });

    testWidgets('deleting the account asks first, then signs out', (
      tester,
    ) async {
      final auth = _FakeAuthService(supportsAppleSignIn: false);
      final controller = await _controller(auth, signedIn: true);
      await _pumpAccountScreen(tester, controller);

      final deleteTile = find.widgetWithText(ListTile, '刪除帳號');
      await tester.scrollUntilVisible(deleteTile, 200);
      await tester.ensureVisible(deleteTile);
      await tester.pumpAndSettle();
      await tester.tap(deleteTile);
      await tester.pumpAndSettle();
      expect(find.text('要刪除帳號嗎？'), findsOneWidget);
      expect(find.textContaining('這台裝置上的本機資料會保留'), findsOneWidget);

      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(auth.deleteCalls, 0);
      expect(controller.isAuthenticated, isTrue);

      await tester.tap(deleteTile);
      await tester.pumpAndSettle();
      await tester.tap(find.text('永久刪除'));
      await tester.pumpAndSettle();
      expect(auth.deleteCalls, 1);
      expect(controller.isAuthenticated, isFalse);
      expect(find.text('帳號已刪除。'), findsOneWidget);
      expect(deleteTile, findsNothing);
      await _dispose(tester, controller);
    });

    testWidgets('a failed deletion keeps the user signed in', (tester) async {
      final auth = _FakeAuthService(supportsAppleSignIn: false)
        ..deleteError = Exception('boom');
      final controller = await _controller(auth, signedIn: true);
      await _pumpAccountScreen(tester, controller);

      final deleteTile = find.widgetWithText(ListTile, '刪除帳號');
      await tester.scrollUntilVisible(deleteTile, 200);
      await tester.ensureVisible(deleteTile);
      await tester.pumpAndSettle();
      await tester.tap(deleteTile);
      await tester.pumpAndSettle();
      await tester.tap(find.text('永久刪除'));
      await tester.pumpAndSettle();
      expect(controller.isAuthenticated, isTrue);
      expect(find.textContaining('無法刪除帳號'), findsOneWidget);
      await _dispose(tester, controller);
    });
  });
}

class _FakeAuthService extends AuthService {
  _FakeAuthService({required super.supportsAppleSignIn});

  AuthSession? _fakeSession;
  final loginProviders = <String>[];
  var cancelLogin = false;
  var deleteCalls = 0;
  Exception? deleteError;

  @override
  AuthSession? get session => _fakeSession;

  @override
  Future<bool> startLogin(String provider) async {
    if (cancelLogin) {
      throw const AuthCancelledException();
    }
    loginProviders.add(provider);
    await completeCallback(
      token: 'yabus-token',
      accountId: 'apple-account',
      deviceId: 'device',
      role: 'user',
      provider: provider,
      displayName: 'Apple User',
    );
    return true;
  }

  @override
  Future<void> completeCallback({
    required String token,
    required String accountId,
    required String deviceId,
    required String role,
    required String provider,
    required String displayName,
  }) async {
    _fakeSession = AuthSession(
      token: token,
      accountId: accountId,
      deviceId: deviceId,
      role: role,
      provider: provider,
      displayName: displayName,
    );
  }

  @override
  Future<AuthAccount> fetchAccount() async => AuthAccount(
    accountId: _fakeSession?.accountId ?? '',
    deviceId: 'device',
    role: 'user',
    device: null,
    identities: const [],
  );

  @override
  Future<void> deleteAccount() async {
    deleteCalls++;
    final error = deleteError;
    if (error != null) {
      throw error;
    }
    _fakeSession = null;
  }

  @override
  Future<void> logout() async {
    _fakeSession = null;
  }
}

Future<AppController> _controller(
  _FakeAuthService auth, {
  bool signedIn = false,
}) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.windows;
  const buildInfo = AppBuildInfo(
    version: '1.0.0',
    buildNumber: '1',
    gitSha: 'test',
    defaultUpdateChannel: AppUpdateChannel.release,
  );
  final controller = AppController(
    repository: BusRepository(),
    storage: StorageService(),
    analytics: await AppAnalytics.initialize(),
    buildInfo: buildInfo,
    appUpdateService: AppUpdateService(buildInfo: buildInfo),
    appUpdateInstaller: createAppUpdateInstaller(),
    authService: auth,
    accountSyncService: AccountSyncService(),
  );
  if (signedIn) {
    await controller.completeAuthCallback(
      const AppLaunchAction(
        target: AppLaunchTarget.authCallback,
        authToken: 'yabus-token',
        authAccountId: 'test-account',
        authDeviceId: 'test-device',
        authRole: 'user',
        authProvider: 'google',
        authDisplayName: 'Test User',
      ),
    );
  }
  return controller;
}

Future<void> _pumpAccountScreen(
  WidgetTester tester,
  AppController controller,
) async {
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('zh', 'TW'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: AppControllerScope(
        controller: controller,
        child: const AccountScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _dispose(WidgetTester tester, AppController controller) async {
  await tester.pumpWidget(const SizedBox.shrink());
  controller.dispose();
  debugDefaultTargetPlatformOverride = null;
}
