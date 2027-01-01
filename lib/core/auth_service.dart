import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';
import 'package:url_launcher/url_launcher.dart';

import 'api_http.dart';
import 'api_config.dart';
import 'api_user_agent.dart';
import 'app_build_info.dart';
import 'auth_token_store.dart';
import 'http_error_utils.dart';
import 'web_auth_callback_stub.dart'
    if (dart.library.html) 'web_auth_callback_web.dart'
    as web_auth;

class AuthSession {
  const AuthSession({
    required this.token,
    required this.accountId,
    required this.deviceId,
    required this.role,
    required this.provider,
    required this.displayName,
  });

  final String token;
  final String accountId;
  final String deviceId;
  final String role;
  final String provider;
  final String displayName;

  bool get isAuthenticated => token.trim().isNotEmpty;
}

class AuthIdentity {
  const AuthIdentity({
    required this.provider,
    required this.providerUserId,
    required this.email,
    required this.displayName,
    required this.avatarUrl,
  });

  final String provider;
  final String providerUserId;
  final String email;
  final String displayName;
  final String avatarUrl;

  String get label {
    final name = displayName.trim();
    if (name.isNotEmpty) {
      return name;
    }
    final address = email.trim();
    if (address.isNotEmpty) {
      return address;
    }
    return provider;
  }

  factory AuthIdentity.fromJson(Map<String, dynamic> json) {
    return AuthIdentity(
      provider: '${json['provider'] ?? ''}',
      providerUserId: '${json['provider_user_id'] ?? ''}',
      email: '${json['email'] ?? ''}',
      displayName: '${json['display_name'] ?? ''}',
      avatarUrl: '${json['avatar_url'] ?? ''}',
    );
  }
}

class AuthDeviceInfo {
  const AuthDeviceInfo({
    required this.deviceKey,
    required this.deviceName,
    required this.createdAt,
    required this.lastSeenAt,
  });

  final String deviceKey;
  final String? deviceName;
  final int? createdAt;
  final int? lastSeenAt;

  factory AuthDeviceInfo.fromJson(Map<String, dynamic> json) {
    return AuthDeviceInfo(
      deviceKey: '${json['device_key'] ?? ''}',
      deviceName: json['device_name']?.toString(),
      createdAt: _jsonInt(json['created_at']),
      lastSeenAt: _jsonInt(json['last_seen_at']),
    );
  }
}

class AuthAccount {
  const AuthAccount({
    required this.accountId,
    required this.deviceId,
    required this.role,
    required this.device,
    required this.identities,
  });

  final String accountId;
  final String deviceId;
  final String role;
  final AuthDeviceInfo? device;
  final List<AuthIdentity> identities;

  bool get hasDiscord =>
      identities.any((identity) => identity.provider == 'discord');
  bool get hasGoogle =>
      identities.any((identity) => identity.provider == 'google');
  bool get hasApple =>
      identities.any((identity) => identity.provider == 'apple');

  String get displayName {
    for (final identity in identities) {
      final label = identity.label.trim();
      if (label.isNotEmpty) {
        return label;
      }
    }
    return accountId;
  }

  factory AuthAccount.fromJson(Map<String, dynamic> json) {
    final rawDevice = json['device'];
    final rawIdentities = json['identities'];
    return AuthAccount(
      accountId: '${json['account_id'] ?? ''}',
      deviceId: '${json['device_id'] ?? ''}',
      role: '${json['role'] ?? 'user'}',
      device: rawDevice is Map
          ? AuthDeviceInfo.fromJson(_stringKeyedMap(rawDevice))
          : null,
      identities: rawIdentities is List
          ? rawIdentities
                .whereType<Map>()
                .map((entry) => AuthIdentity.fromJson(_stringKeyedMap(entry)))
                .toList(growable: false)
          : const [],
    );
  }
}

class AccountMergeIdentity {
  const AccountMergeIdentity({
    required this.provider,
    required this.email,
    required this.displayName,
  });

  final String provider;
  final String email;
  final String displayName;

  factory AccountMergeIdentity.fromJson(Map<String, dynamic> json) {
    return AccountMergeIdentity(
      provider: '${json['provider'] ?? ''}',
      email: '${json['email'] ?? ''}',
      displayName: '${json['display_name'] ?? ''}',
    );
  }
}

class AccountMergePreview {
  const AccountMergePreview({
    required this.mergeToken,
    required this.provider,
    required this.expiresAt,
    required this.activeDeviceCount,
    required this.sourceIdentities,
  });

  final String mergeToken;
  final String provider;
  final int? expiresAt;
  final int activeDeviceCount;
  final List<AccountMergeIdentity> sourceIdentities;

  AccountMergePreview copyWithMergeToken(String token) {
    return AccountMergePreview(
      mergeToken: token,
      provider: provider,
      expiresAt: expiresAt,
      activeDeviceCount: activeDeviceCount,
      sourceIdentities: sourceIdentities,
    );
  }

  factory AccountMergePreview.fromJson(Map<String, dynamic> json) {
    final rawIdentities = json['source_identities'];
    return AccountMergePreview(
      mergeToken: '${json['merge_token'] ?? ''}',
      provider: '${json['provider'] ?? ''}',
      expiresAt: _jsonInt(json['expires_at']),
      activeDeviceCount: _jsonInt(json['active_device_count']) ?? 0,
      sourceIdentities: rawIdentities is List
          ? rawIdentities
                .whereType<Map>()
                .map(
                  (entry) =>
                      AccountMergeIdentity.fromJson(_stringKeyedMap(entry)),
                )
                .toList(growable: false)
          : const [],
    );
  }
}

enum AuthLinkOutcome { linked, alreadyLinked, mergeRequired }

class AuthLinkCallbackResult {
  const AuthLinkCallbackResult({
    required this.outcome,
    required this.provider,
    this.mergePreview,
  });

  final AuthLinkOutcome outcome;
  final String provider;
  final AccountMergePreview? mergePreview;
}

/// Thrown when the user closes a native sign-in sheet without signing in.
class AuthCancelledException implements Exception {
  const AuthCancelledException();

  @override
  String toString() => 'AuthCancelledException';
}

/// Android Credential Manager also reports some configuration failures as
/// cancellations. Give neutral feedback rather than assuming user intent.
class GoogleSignInIncompleteException implements Exception {
  const GoogleSignInIncompleteException();
}

/// What the native Sign in with Apple sheet returns, minus the raw nonce.
class AppleSignInCredential {
  const AppleSignInCredential({
    required this.identityToken,
    required this.authorizationCode,
    this.givenName,
    this.familyName,
  });

  final String identityToken;
  final String authorizationCode;

  /// Apple shares the name only the first time someone signs in to the app.
  final String? givenName;
  final String? familyName;

  String get displayName => appleDisplayName(givenName, familyName);
}

/// Shows the Sign in with Apple sheet. [hashedNonce] is the SHA-256 of the
/// nonce the server later checks against the identity token.
typedef AppleCredentialRequest =
    Future<AppleSignInCredential> Function({required String hashedNonce});

/// Joins Apple's name parts the way the name is usually written: family name
/// first without a space for CJK names, given name first otherwise.
String appleDisplayName(String? givenName, String? familyName) {
  final given = givenName?.trim() ?? '';
  final family = familyName?.trim() ?? '';
  if (given.isEmpty || family.isEmpty) {
    return given.isEmpty ? family : given;
  }
  final cjk = RegExp(r'[\u3040-\u30ff\u3400-\u9fff\uac00-\ud7af]');
  return cjk.hasMatch('$family$given') ? '$family$given' : '$given $family';
}

Future<AppleSignInCredential> _requestAppleCredentialFromSystem({
  required String hashedNonce,
}) async {
  final AuthorizationCredentialAppleID credential;
  try {
    credential = await SignInWithApple.getAppleIDCredential(
      scopes: const [
        AppleIDAuthorizationScopes.email,
        AppleIDAuthorizationScopes.fullName,
      ],
      nonce: hashedNonce,
    );
  } on SignInWithAppleAuthorizationException catch (error) {
    if (error.code == AuthorizationErrorCode.canceled) {
      throw const AuthCancelledException();
    }
    rethrow;
  }
  final identityToken = credential.identityToken?.trim() ?? '';
  if (identityToken.isEmpty) {
    throw Exception('Sign in with Apple did not return an identity token.');
  }
  return AppleSignInCredential(
    identityToken: identityToken,
    authorizationCode: credential.authorizationCode,
    givenName: credential.givenName,
    familyName: credential.familyName,
  );
}

class AuthService {
  AuthService({
    AppleCredentialRequest? appleCredentialRequest,
    bool? supportsAppleSignIn,
  }) : _appleCredentialRequest =
           appleCredentialRequest ?? _requestAppleCredentialFromSystem,
       _supportsAppleSignIn =
           supportsAppleSignIn ?? _defaultSupportsAppleSignIn;

  /// Native Sign in with Apple is offered in the App Store build on iOS, where App
  /// Review requires it next to Google and Discord (guideline 4.8). Sideloaded
  /// builds are re-signed under another bundle id, which the server rejects.
  static bool get _defaultSupportsAppleSignIn =>
      AppBuildInfo.isAppStoreBuild &&
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.iOS;

  final AppleCredentialRequest _appleCredentialRequest;
  bool _supportsAppleSignIn;
  bool get supportsAppleSignIn => _supportsAppleSignIn;

  /// Older servers may only support the native iOS flow. Don't block session
  /// restoration or the other sign-in options on this optional capability.
  Future<void> refreshAppleWebSupport() async {
    if (!kIsWeb) return;
    try {
      final response = await http
          .get(Uri.parse('${ApiConfig.baseUrl}/api/v1/auth/apple-web-config'))
          .timeout(apiRequestTimeout);
      final config = response.statusCode == 200
          ? apiDecodeJsonResponse(response)
          : null;
      _supportsAppleSignIn = config is Map && config['enabled'] == true;
    } catch (_) {
      _supportsAppleSignIn = false;
    }
  }

  static const _deviceKeyKey = 'auth_device_key';
  static const _tokenKey = 'auth_token';
  static const _accountIdKey = 'auth_account_id';
  static const _deviceIdKey = 'auth_device_id';
  static const _roleKey = 'auth_role';
  static const _providerKey = 'auth_provider';
  static const _displayNameKey = 'auth_display_name';

  AuthSession? _session;
  Future<void>? _googleSignInInitializeFuture;
  bool _googleSignInInitialized = false;

  AuthSession? get session => _session;

  Future<void> initialize() async {
    final prefs = await SharedPreferences.getInstance();
    await _ensureDeviceKey(prefs);
    final token = prefs.getString(_tokenKey)?.trim();
    if (token == null || token.isEmpty) {
      AuthTokenStore.token = null;
      _session = null;
      return;
    }

    AuthTokenStore.token = token;
    _session = AuthSession(
      token: token,
      accountId: prefs.getString(_accountIdKey) ?? '',
      deviceId: prefs.getString(_deviceIdKey) ?? '',
      role: prefs.getString(_roleKey) ?? 'user',
      provider: prefs.getString(_providerKey) ?? '',
      displayName: prefs.getString(_displayNameKey) ?? '',
    );
  }

  Future<bool> startLogin(String provider) async {
    final normalizedProvider = provider.trim().toLowerCase();
    if (normalizedProvider == 'apple' && supportsAppleSignIn) {
      if (kIsWeb) return _startBrowserLogin(normalizedProvider);
      await _startNativeAppleLogin();
      return true;
    }
    if (normalizedProvider != 'discord' && normalizedProvider != 'google') {
      throw ArgumentError('Unsupported auth provider: $provider');
    }
    if (normalizedProvider == 'google' && _supportsNativeGoogleSignIn) {
      await _startNativeGoogleLogin();
      return true;
    }

    return _startBrowserLogin(normalizedProvider);
  }

  bool get _supportsNativeGoogleSignIn {
    if (kIsWeb) {
      return false;
    }
    return defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
  }

  Future<void> _startNativeGoogleLogin() async {
    await _ensureGoogleSignInInitialized();
    if (!GoogleSignIn.instance.supportsAuthenticate()) {
      return _startBrowserGoogleLoginFallback();
    }

    final prefs = await SharedPreferences.getInstance();
    final deviceKey = await _ensureDeviceKey(prefs);
    final GoogleSignInAccount account;
    try {
      account = await GoogleSignIn.instance.authenticate(
        scopeHint: const ['openid', 'email', 'profile'],
      );
    } on GoogleSignInException catch (error) {
      if (error.code == GoogleSignInExceptionCode.canceled) {
        if (defaultTargetPlatform == TargetPlatform.android) {
          throw const GoogleSignInIncompleteException();
        }
        throw const AuthCancelledException();
      }
      rethrow;
    }
    final idToken = account.authentication.idToken?.trim();
    if (idToken == null || idToken.isEmpty) {
      throw Exception('Google Sign-In did not return an ID token.');
    }

    final uri = Uri.parse('${ApiConfig.baseUrl}/api/v1/auth/google-native');
    final response = await http.post(
      uri,
      headers: ApiUserAgent.applyTo(apiJsonContentHeaders),
      body: jsonEncode({
        'id_token': idToken,
        'device_key': deviceKey,
        'device_name': _buildDeviceName(),
      }),
    );
    if (response.statusCode != 200) {
      throw Exception(
        _authErrorMessage(response, 'Google native login failed'),
      );
    }

    final decoded = apiDecodeJsonResponse(response);
    if (decoded is! Map) {
      throw const FormatException(
        'Native login response was not a JSON object.',
      );
    }
    final payload = _stringKeyedMap(decoded);
    await completeCallback(
      token: '${payload['token'] ?? ''}',
      accountId: '${payload['account_id'] ?? ''}',
      deviceId: '${payload['device_id'] ?? ''}',
      role: '${payload['role'] ?? 'user'}',
      provider: '${payload['provider'] ?? 'google'}',
      displayName: '${payload['display_name'] ?? account.displayName ?? ''}',
    );
  }

  Future<void> _startNativeAppleLogin() async {
    final prefs = await SharedPreferences.getInstance();
    final deviceKey = await _ensureDeviceKey(prefs);
    final credential = await _requestAppleCredential();
    final response = await http.post(
      Uri.parse('${ApiConfig.baseUrl}/api/v1/auth/apple-native'),
      headers: ApiUserAgent.applyTo(apiJsonContentHeaders),
      body: jsonEncode({
        ...credential.body,
        'device_key': deviceKey,
        'device_name': _buildDeviceName(),
      }),
    );
    if (response.statusCode != 200) {
      throw Exception(_authErrorMessage(response, 'Sign in with Apple failed'));
    }

    final decoded = apiDecodeJsonResponse(response);
    if (decoded is! Map) {
      throw const FormatException(
        'Native login response was not a JSON object.',
      );
    }
    final payload = _stringKeyedMap(decoded);
    final displayName = '${payload['display_name'] ?? ''}'.trim();
    await completeCallback(
      token: '${payload['token'] ?? ''}',
      accountId: '${payload['account_id'] ?? ''}',
      deviceId: '${payload['device_id'] ?? ''}',
      role: '${payload['role'] ?? 'user'}',
      provider: '${payload['provider'] ?? 'apple'}',
      displayName: displayName.isEmpty
          ? credential.credential.displayName
          : displayName,
    );
  }

  /// Links the Apple ID to the signed-in account. Returns the server's link
  /// status (`linked`, `already_linked` or `merge_required`) and, for the
  /// last one, the token to preview and confirm the merge.
  Future<({String status, String mergeToken})> linkApple() async {
    final token = _session?.token ?? AuthTokenStore.token;
    if (token == null || token.trim().isEmpty) {
      throw StateError('Authentication required.');
    }
    final credential = await _requestAppleCredential();
    final response = await http.post(
      Uri.parse('${ApiConfig.baseUrl}/api/v1/auth/link/apple'),
      headers: ApiUserAgent.applyTo(apiJsonContentHeaders),
      body: jsonEncode(credential.body),
    );
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw const AuthTokenExpiredException();
    }
    if (response.statusCode != 200) {
      throw Exception(_authErrorMessage(response, 'Could not link Apple ID'));
    }
    final decoded = apiDecodeJsonResponse(response);
    if (decoded is! Map) {
      throw const FormatException('Link response was not a JSON object.');
    }
    final payload = _stringKeyedMap(decoded);
    return (
      status: '${payload['status'] ?? ''}'.trim(),
      mergeToken: '${payload['merge_token'] ?? ''}'.trim(),
    );
  }

  Future<({AppleSignInCredential credential, Map<String, String> body})>
  _requestAppleCredential() async {
    final rawNonce = generateNonce();
    final credential = await _appleCredentialRequest(
      hashedNonce: sha256.convert(utf8.encode(rawNonce)).toString(),
    );
    return (
      credential: credential,
      body: {
        'identity_token': credential.identityToken,
        'nonce': rawNonce,
        'authorization_code': credential.authorizationCode,
        'display_name': credential.displayName,
      },
    );
  }

  Future<void> _startBrowserGoogleLoginFallback() async {
    final opened = await _startBrowserLogin('google');
    if (!opened) {
      throw Exception('Could not open Google login page.');
    }
  }

  Future<bool> _startBrowserLogin(String provider) async {
    final prefs = await SharedPreferences.getInstance();
    final deviceKey = await _ensureDeviceKey(prefs);
    final platform = kIsWeb ? 'web' : 'app';
    final redirectUri = kIsWeb
        ? ApiConfig.webAuthRedirectUri
        : ApiConfig.appAuthRedirectUri;
    final uri = Uri.parse('${ApiConfig.baseUrl}/api/v1/auth/$provider-start')
        .replace(
          queryParameters: {
            'platform': platform,
            'redirect': redirectUri,
            'device_key': deviceKey,
          },
        );

    return launchUrl(
      uri,
      mode: LaunchMode.externalApplication,
      webOnlyWindowName: kIsWeb ? '_self' : null,
    );
  }

  @visibleForTesting
  static ({String? clientId, String? serverClientId})
  resolveGoogleSignInInitParams({
    required bool isWeb,
    required TargetPlatform platform,
    required String iosClientIdOverride,
    required String webClientIdOverride,
  }) {
    String? emptyToNull(String value) {
      final cleaned = value.trim();
      return cleaned.isEmpty ? null : cleaned;
    }

    final webOverride = emptyToNull(webClientIdOverride);
    if (!isWeb && platform == TargetPlatform.android) {
      // Credential Manager refuses to sign in without a server client ID, and
      // google-services.json has no OAuth client to fall back on.
      return (
        clientId: null,
        serverClientId: webOverride ?? ApiConfig.defaultGoogleWebClientId,
      );
    }
    if (isWeb || platform != TargetPlatform.iOS) {
      return (clientId: null, serverClientId: webOverride);
    }

    final iosOverride = emptyToNull(iosClientIdOverride);
    if (iosOverride == null && webOverride == null) {
      return (clientId: null, serverClientId: null);
    }

    // google_sign_in_ios ignores serverClientId when clientId is null, and
    // drops Info.plist's GIDServerClientID when only clientId is supplied.
    // Pass the effective pair together whenever either override is set.
    return (
      clientId: iosOverride ?? ApiConfig.defaultGoogleIosClientId,
      serverClientId: webOverride ?? ApiConfig.defaultGoogleWebClientId,
    );
  }

  Future<void> _ensureGoogleSignInInitialized() {
    if (_googleSignInInitializeFuture != null) {
      return _googleSignInInitializeFuture!;
    }

    final params = resolveGoogleSignInInitParams(
      isWeb: kIsWeb,
      platform: defaultTargetPlatform,
      iosClientIdOverride: ApiConfig.googleIosClientId,
      webClientIdOverride: ApiConfig.googleWebClientId,
    );
    _googleSignInInitializeFuture = GoogleSignIn.instance
        .initialize(
          clientId: params.clientId,
          serverClientId: params.serverClientId,
        )
        .then((_) {
          _googleSignInInitialized = true;
        });
    return _googleSignInInitializeFuture!;
  }

  Future<String> startProviderLink(String provider) async {
    final normalizedProvider = provider.trim().toLowerCase();
    final appleWeb =
        kIsWeb && normalizedProvider == 'apple' && supportsAppleSignIn;
    if (!appleWeb &&
        normalizedProvider != 'discord' &&
        normalizedProvider != 'google') {
      throw ArgumentError('Unsupported auth provider: $provider');
    }
    final token = _session?.token ?? AuthTokenStore.token;
    if (token == null || token.trim().isEmpty) {
      throw StateError('Authentication required.');
    }

    final platform = kIsWeb ? 'web' : 'app';
    final redirectUri = kIsWeb
        ? ApiConfig.webAuthRedirectUri
        : ApiConfig.appAuthRedirectUri;
    final uri = Uri.parse(
      '${ApiConfig.baseUrl}/api/v1/auth/link/$normalizedProvider-start',
    );
    final client = http.Client();
    final http.Response response;
    try {
      if (appleWeb) web_auth.enableAppleLinkCookies(client);
      response = await client.post(
        uri,
        headers: ApiUserAgent.applyTo(apiJsonContentHeaders),
        body: jsonEncode({'platform': platform, 'redirect': redirectUri}),
      );
    } finally {
      client.close();
    }
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw const AuthTokenExpiredException();
    }
    if (response.statusCode != 200) {
      throw Exception(
        _authErrorMessage(response, 'Could not start provider linking'),
      );
    }

    final decoded = apiDecodeJsonResponse(response);
    if (decoded is! Map) {
      throw const FormatException('Link start response was not a JSON object.');
    }
    final authorizationUrl =
        '${_stringKeyedMap(decoded)['authorization_url'] ?? ''}'.trim();
    if (authorizationUrl.isEmpty) {
      throw const FormatException(
        'Link start response did not include an authorization URL.',
      );
    }
    return authorizationUrl;
  }

  Future<AccountMergePreview> fetchPendingAccountMerge(
    String mergeToken,
  ) async {
    final token = _session?.token ?? AuthTokenStore.token;
    if (token == null || token.trim().isEmpty) {
      throw StateError('Authentication required.');
    }
    final cleanedToken = mergeToken.trim();
    if (cleanedToken.isEmpty) {
      throw ArgumentError('Missing merge token.');
    }

    final uri = Uri.parse(
      '${ApiConfig.baseUrl}/api/v1/auth/link/pending'
      '?merge_token=${Uri.encodeQueryComponent(cleanedToken)}',
    );
    final response = await http.get(
      uri,
      headers: ApiUserAgent.applyTo(apiJsonHeaders),
    );
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw const AuthTokenExpiredException();
    }
    if (response.statusCode != 200) {
      throw Exception(
        httpStatusMessage(
          response.statusCode,
          'Could not load merge preview (${response.statusCode}).',
        ),
      );
    }

    final decoded = apiDecodeJsonResponse(response);
    if (decoded is! Map) {
      throw const FormatException(
        'Merge preview response was not a JSON object.',
      );
    }
    return AccountMergePreview.fromJson(
      _stringKeyedMap(decoded),
    ).copyWithMergeToken(cleanedToken);
  }

  Future<void> confirmAccountMerge(String mergeToken) async {
    final token = _session?.token ?? AuthTokenStore.token;
    if (token == null || token.trim().isEmpty) {
      throw StateError('Authentication required.');
    }
    final cleanedToken = mergeToken.trim();
    if (cleanedToken.isEmpty) {
      throw ArgumentError('Missing merge token.');
    }

    final uri = Uri.parse('${ApiConfig.baseUrl}/api/v1/auth/link/confirm');
    final response = await http.post(
      uri,
      headers: ApiUserAgent.applyTo(apiJsonContentHeaders),
      body: jsonEncode({'merge_token': cleanedToken}),
    );
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw const AuthTokenExpiredException();
    }
    if (response.statusCode != 200) {
      throw Exception(
        httpStatusMessage(
          response.statusCode,
          'Could not confirm account merge (${response.statusCode}).',
        ),
      );
    }
  }

  Future<void> completeCallback({
    required String token,
    required String accountId,
    required String deviceId,
    required String role,
    required String provider,
    required String displayName,
  }) async {
    final cleanedToken = token.trim();
    if (cleanedToken.isEmpty) {
      throw ArgumentError('Missing auth token.');
    }

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_tokenKey, cleanedToken);
    await prefs.setString(_accountIdKey, accountId);
    await prefs.setString(_deviceIdKey, deviceId);
    await prefs.setString(_roleKey, role.isEmpty ? 'user' : role);
    await prefs.setString(_providerKey, provider);
    await prefs.setString(_displayNameKey, displayName);

    AuthTokenStore.token = cleanedToken;
    _session = AuthSession(
      token: cleanedToken,
      accountId: accountId,
      deviceId: deviceId,
      role: role.isEmpty ? 'user' : role,
      provider: provider,
      displayName: displayName,
    );
  }

  Future<AuthAccount> fetchAccount() async {
    final token = _session?.token ?? AuthTokenStore.token;
    if (token == null || token.trim().isEmpty) {
      throw StateError('Authentication required.');
    }

    final uri = Uri.parse('${ApiConfig.baseUrl}/api/v1/auth/me');
    final response = await http.get(
      uri,
      headers: ApiUserAgent.applyTo(apiJsonHeaders),
    );
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw const AuthTokenExpiredException();
    }
    if (response.statusCode != 200) {
      throw Exception(
        httpStatusMessage(
          response.statusCode,
          'Could not load account (${response.statusCode}).',
        ),
      );
    }

    final decoded = apiDecodeJsonResponse(response);
    if (decoded is! Map) {
      throw const FormatException('Account response was not a JSON object.');
    }
    return AuthAccount.fromJson(_stringKeyedMap(decoded));
  }

  Future<void> logout() async {
    final token = _session?.token ?? AuthTokenStore.token;
    if (token != null && token.isNotEmpty) {
      try {
        final uri = Uri.parse('${ApiConfig.baseUrl}/api/v1/auth/logout');
        await http.post(uri, headers: ApiUserAgent.applyTo(apiJsonHeaders));
      } catch (_) {
        // Local logout should still succeed if the network is unavailable.
      }
    }
    await _clearLocalSession();
  }

  /// Permanently deletes the account on the server, then signs out locally.
  Future<void> deleteAccount() async {
    final token = _session?.token ?? AuthTokenStore.token;
    if (token == null || token.trim().isEmpty) {
      throw StateError('Authentication required.');
    }
    final response = await http.delete(
      Uri.parse('${ApiConfig.baseUrl}/api/v1/auth/account'),
      headers: ApiUserAgent.applyTo(apiJsonHeaders),
    );
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw const AuthTokenExpiredException();
    }
    if (response.statusCode != 200) {
      throw Exception(
        _authErrorMessage(response, 'Could not delete the account'),
      );
    }
    await _clearLocalSession();
  }

  Future<void> _clearLocalSession() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_tokenKey);
    await prefs.remove(_accountIdKey);
    await prefs.remove(_deviceIdKey);
    await prefs.remove(_roleKey);
    await prefs.remove(_providerKey);
    await prefs.remove(_displayNameKey);
    if (_googleSignInInitialized) {
      try {
        await GoogleSignIn.instance.signOut();
      } catch (_) {
        // Google Sign-In state is best-effort; YABus token logout already won.
      }
    }
    AuthTokenStore.token = null;
    _session = null;
  }

  Future<String> _ensureDeviceKey(SharedPreferences prefs) async {
    final existing = prefs.getString(_deviceKeyKey)?.trim();
    if (existing != null && existing.isNotEmpty) {
      return existing;
    }
    final deviceKey = _uuidV4();
    await prefs.setString(_deviceKeyKey, deviceKey);
    return deviceKey;
  }

  static String _buildDeviceName() {
    if (kIsWeb) {
      return 'Web (App)';
    }
    try {
      final os = Platform.operatingSystem.toLowerCase();
      final version = Platform.operatingSystemVersion;

      if (os == 'android') {
        final match = RegExp(r'(\d+)').firstMatch(version);
        final major = match?.group(1) ?? '';
        return major.isNotEmpty ? 'Android $major (App)' : 'Android (App)';
      }

      if (os == 'ios') {
        final match = RegExp(r'(\d+)').firstMatch(version);
        final major = match?.group(1) ?? '';
        // Detect iPad via the version string or model hint
        final isIpad =
            version.toLowerCase().contains('ipad') ||
            Platform.environment.containsKey('SIMULATOR_DEVICE_NAME') &&
                (Platform.environment['SIMULATOR_DEVICE_NAME'] ?? '')
                    .toLowerCase()
                    .contains('ipad');
        // On real devices, iPads running iPadOS report screen size > 1024
        // but the most reliable check is the OS version string.
        // UIDevice detection is handled in the native plugin; here we
        // check the version string that Dart exposes.
        final versionLower = version.toLowerCase();
        final effectiveIsIpad = isIpad || versionLower.contains('ipad');
        final osLabel = effectiveIsIpad ? 'iPadOS' : 'iOS';
        return major.isNotEmpty ? '$osLabel $major (App)' : '$osLabel (App)';
      }

      if (os == 'macos') return 'macOS (App)';
      if (os == 'windows') return 'Windows (App)';
      if (os == 'linux') return 'Linux (App)';

      return '${os[0].toUpperCase()}${os.substring(1)} (App)';
    } catch (_) {
      return 'App';
    }
  }

  String _uuidV4() {
    final random = math.Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    String hex(int value) => value.toRadixString(16).padLeft(2, '0');
    final chars = bytes.map(hex).join();
    return [
      chars.substring(0, 8),
      chars.substring(8, 12),
      chars.substring(12, 16),
      chars.substring(16, 20),
      chars.substring(20),
    ].join('-');
  }

  static Map<String, String> authPayloadFromFragment(String fragment) {
    if (fragment.trim().isEmpty) {
      return const {};
    }
    try {
      return Uri.splitQueryString(fragment);
    } catch (_) {
      return const {};
    }
  }

  static Map<String, String> authPayloadFromJson(String raw) {
    if (raw.trim().isEmpty) {
      return const {};
    }
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      return const {};
    }
    return decoded.map((key, value) => MapEntry('$key', '$value'));
  }
}

Map<String, dynamic> _stringKeyedMap(Map<dynamic, dynamic> source) {
  return source.map((key, value) => MapEntry('$key', value));
}

int? _jsonInt(Object? value) {
  if (value == null) {
    return null;
  }
  if (value is int) {
    return value;
  }
  if (value is num) {
    return value.toInt();
  }
  return int.tryParse('$value');
}

String _authErrorMessage(http.Response response, String fallback) {
  return httpErrorMessage(response, '$fallback (${response.statusCode}).');
}
