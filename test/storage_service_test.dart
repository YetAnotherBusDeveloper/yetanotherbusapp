import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:taiwanbus_flutter/core/storage_service.dart';

import 'package:taiwanbus_flutter/core/models.dart';

void main() {
  test(
    'missing and invalid per-device switches preserve other choices',
    () async {
      SharedPreferences.setMockInitialValues({});
      for (final raw in [
        null,
        42,
        ['metro'],
        {'metro': 'false', 'unknown': false},
      ]) {
        final settings = AppSettings.fromJson({
          'featureSwitches': raw,
          'maxHistory': 17,
        });
        expect(settings.maxHistory, 17);
        expect(settings.disabledFeatures, isEmpty);
      }
      final settings = AppSettings.fromJson({
        'maxHistory': 8,
        'featureSwitches': {
          'metro': false,
          'youBike': false,
          'tra': 0,
          'thsr': null,
        },
      });
      final stored = StorageService();
      await stored.saveSettings(
        settings.copyWith(enableCompactMode: true),
        modifiedAtMs: 120,
      );
      final loaded = await stored.loadSettings();
      expect(loaded.disabledFeatures, {AppFeature.metro, AppFeature.youBike});
      expect(loaded.maxHistory, 8);
      expect(loaded.enableCompactMode, isTrue);
      expect(loaded.enableRouteBackgroundMonitor, isFalse);
      expect(loaded.enableSmartRouteNotifications, isFalse);
      expect(await stored.loadSettingsLastModifiedAtMs(), 120);
    },
  );

  test('legacy migration removes only obsolete API cache data', () async {
    SharedPreferences.setMockInitialValues({
      'app_settings': '{"themeMode":"dark"}',
      'search_history': '[{"routeKey":100}]',
      'favorite_groups': '{"Home":[]}',
      'route_usage_profiles': '{"100":1}',
      'favorite_usage_profiles': '{"Home":1}',
      'tracked_buses': '["legacy-cache"]',
    });
    final storage = StorageService();

    await storage.migrateLegacyApiDataIfNeeded();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('app_settings'), '{"themeMode":"dark"}');
    expect(prefs.getString('search_history'), '[{"routeKey":100}]');
    expect(prefs.getString('favorite_groups'), '{"Home":[]}');
    expect(prefs.getString('route_usage_profiles'), '{"100":1}');
    expect(prefs.getString('favorite_usage_profiles'), '{"Home":1}');
    expect(prefs.containsKey('tracked_buses'), isFalse);
    expect(prefs.getInt('storage_schema_version'), 3);
  });
}
