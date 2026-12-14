import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:taiwanbus_flutter/core/account_sync_models.dart';
import 'package:taiwanbus_flutter/core/account_sync_service.dart';
import 'package:taiwanbus_flutter/core/api_user_agent.dart';
import 'package:taiwanbus_flutter/core/auth_service.dart';
import 'package:taiwanbus_flutter/core/auth_token_store.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/widgets/platform_map_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const alpha = bool.fromEnvironment('YABUS_SUPER_ALPHA');
  setUp(() {
    SharedPreferences.setMockInitialValues({'auth_token': 'test-token'});
    AuthTokenStore.token = 'cached-token';
  });
  tearDown(() => AuthTokenStore.token = null);

  test(
    'Super Alpha never restores account credentials; normal builds do',
    () async {
      final auth = AuthService();
      await auth.initialize();
      expect(auth.session?.token, alpha ? isNull : 'test-token');
      final headers = ApiUserAgent.applyTo({});
      expect(
        headers.keys.any((k) => k.toLowerCase() == 'authorization'),
        !alpha,
      );
      expect(
        (await SharedPreferences.getInstance()).getString('auth_token'),
        'test-token',
      );
    },
  );

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    test('Super Alpha isolates map SDK selection on $platform', () {
      final previous = debugDefaultTargetPlatformOverride;
      addTearDown(() => debugDefaultTargetPlatformOverride = previous);
      debugDefaultTargetPlatformOverride = platform;
      final saved = AppSettings.fromJson({
        'mobileMapProvider': 'googleMaps',
        'featureSwitches': {
          for (final feature in AppFeature.values) feature.id: false,
        },
      });
      expect(saved.disabledFeatures, AppFeature.values.toSet());
      expect(saved.mobileMapProvider, MobileMapProvider.googleMaps);
      expect(
        useAppleBusMapFor(saved.mobileMapProvider),
        alpha && platform == TargetPlatform.iOS,
      );
      expect(useAppleBusMapFor(MobileMapProvider.osm), isFalse);
      expect(supportsGoogleMapsProvider, !alpha);
      expect(useGoogleMapsProviderFor(saved.mobileMapProvider), !alpha);
      final enabled = saved.copyWith(disabledFeatures: const {});
      expect(useGoogleMapsProviderFor(enabled.mobileMapProvider), !alpha);
      expect(
        useAppleBusMapFor(enabled.mobileMapProvider),
        alpha && platform == TargetPlatform.iOS,
      );
    });
  }

  if (!alpha) return;

  test(
    'Super Alpha rejects browser login, native login and OAuth callbacks',
    () async {
      final auth = AuthService();
      await auth.initialize();
      for (final provider in ['discord', 'google']) {
        await expectLater(auth.startLogin(provider), throwsStateError);
        await expectLater(auth.startProviderLink(provider), throwsStateError);
      }
      await expectLater(
        auth.completeCallback(
          token: 'synthetic-token',
          accountId: 'test',
          deviceId: 'test',
          role: 'test',
          provider: 'discord',
          displayName: 'test',
        ),
        throwsStateError,
      );
      expect(auth.session, isNull);
      await auth.logout();
      expect(
        (await SharedPreferences.getInstance()).getString('auth_token'),
        'test-token',
      );
    },
  );

  test(
    'Super Alpha blocks cloud reads and writes before the HTTP client',
    () async {
      var calls = 0;
      final sync = AccountSyncService(
        client: MockClient((_) async {
          calls++;
          return http.Response('{}', 200);
        }),
      );
      await expectLater(sync.fetchSummary(), throwsStateError);
      await expectLater(
        sync.fetchDocument(AccountSyncNamespace.favorites),
        throwsStateError,
      );
      await expectLater(
        sync.upsertDocument(
          namespace: AccountSyncNamespace.preferences,
          payload: const {},
          clientModifiedAt: DateTime.utc(2026),
          schemaVersion: 1,
        ),
        throwsStateError,
      );
      expect(calls, 0);
    },
  );
}
