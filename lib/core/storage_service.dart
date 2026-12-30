import 'dart:convert';

import 'announcement_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'account_sync_models.dart';
import 'app_launch_service.dart';
import 'models.dart';

class StorageService {
  static const _schemaVersionKey = 'storage_schema_version';
  static const _currentSchemaVersion = 3;
  static const _settingsKey = 'app_settings';
  static const _historyKey = 'search_history';
  static const _favoritesKey = 'favorite_groups';
  static const _favoriteGroupKindsKey = 'favorite_group_kinds';
  static const _routeUsageProfilesKey = 'route_usage_profiles';
  static const _favoriteUsageProfilesKey = 'favorite_usage_profiles';
  static const _stopVisitProfilesKey = 'stop_visit_profiles';
  static const _destinationChoiceProfilesKey = 'destination_choice_profiles';
  static const _smartRoutePlanKey = 'smart_route_plan';
  static const _announcementLocalStateKey = 'announcement_local_state';
  static const _settingsLastModifiedAtKey = 'app_settings_last_modified_at_ms';
  static const _favoritesLastModifiedAtKey =
      'favorite_groups_last_modified_at_ms';
  static const _accountSyncStateKeyPrefix = 'account_sync_state';
  static const _railOdSelectionKeyPrefix = 'rail_od_selection';
  static const _homeFavoriteGroupKey = 'home_favorite_group';
  static const _homeAutoUpdateKey = 'home_auto_update';
  static const _backgroundColorCacheKey = 'background_color_cache';

  Future<void> migrateLegacyApiDataIfNeeded() async {
    final prefs = await SharedPreferences.getInstance();
    final currentVersion = prefs.getInt(_schemaVersionKey) ?? 0;
    if (currentVersion >= _currentSchemaVersion) {
      return;
    }

    // `tracked_buses` was legacy API cache data. The remaining values are
    // user-owned settings and must survive schema upgrades.
    if (currentVersion < 3) {
      await prefs.remove('tracked_buses');
    }
    await prefs.setInt(_schemaVersionKey, _currentSchemaVersion);
  }

  Future<AppSettings> loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_settingsKey);
    if (raw == null || raw.isEmpty) {
      return AppSettings.defaults();
    }

    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return AppSettings.fromJson(decoded);
    } catch (_) {
      return AppSettings.defaults();
    }
  }

  Future<void> saveSettings(AppSettings settings, {int? modifiedAtMs}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_settingsKey, _encodeSettings(prefs, settings));
    await prefs.setInt(
      _settingsLastModifiedAtKey,
      modifiedAtMs ?? DateTime.now().millisecondsSinceEpoch,
    );
  }

  /// Save device-only settings and repairs without advancing the sync timestamp.
  Future<void> saveLocalSettings(AppSettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_settingsKey, _encodeSettings(prefs, settings));
  }

  // Preserve drafts from installations of PR #178 during *any* settings
  // rewrite. They stay out of AppSettings, sync payloads and startup rendering.
  Map<String, dynamic> _themeDrafts(SharedPreferences prefs) {
    final raw = prefs.getString(_settingsKey);
    if (raw == null ||
        (!raw.contains('"themeSource"') && !raw.contains('"ownThemes"'))) {
      return const {};
    }
    try {
      final old = jsonDecode(raw) as Map<String, dynamic>;
      return {
        for (final key in const ['themeSource', 'ownThemes'])
          if (old.containsKey(key)) key: old[key],
      };
    } catch (_) {
      return const {};
    }
  }

  String _encodeSettings(SharedPreferences prefs, AppSettings settings) =>
      jsonEncode({...settings.toJson(), ..._themeDrafts(prefs)});

  /// An opt-in rescue path only. Do not silently apply even the active theme.
  Future<List<String>> loadPriorThemeSources() async {
    final old = _themeDrafts(await SharedPreferences.getInstance());
    final sources = <String>{
      if (old['themeSource'] case final String active) active,
      if (old['ownThemes'] case final List<dynamic> saved)
        ...saved.whereType<String>().take(30),
    };
    return sources.where((s) => s.trim().isNotEmpty).toList();
  }

  Future<int?> loadBackgroundColorCache(String? path) async {
    if (path == null) return null;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_backgroundColorCacheKey);
    if (raw == null) return null;
    try {
      final cached = jsonDecode(raw) as Map<String, dynamic>;
      return cached['path'] == path ? cached['color'] as int? : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> saveBackgroundColorCache(String path, int color) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _backgroundColorCacheKey,
      jsonEncode({'path': path, 'color': color}),
    );
  }

  /// Last origin/destination station pair a rail dashboard was left on.
  ///
  /// Keyed by [system] ('tra', 'thsr') so each dashboard remembers its own.
  /// Only station ids are stored; the caller resolves them against the live
  /// station list and ignores ids that no longer exist.
  Future<({String? origin, String? dest})> loadRailOdSelection(
    String system,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('${_railOdSelectionKeyPrefix}_$system');
    if (raw == null || raw.isEmpty) {
      return (origin: null, dest: null);
    }
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final origin = decoded['origin'] as String?;
      final dest = decoded['dest'] as String?;
      return (
        origin: (origin?.isEmpty ?? true) ? null : origin,
        dest: (dest?.isEmpty ?? true) ? null : dest,
      );
    } catch (_) {
      return (origin: null, dest: null);
    }
  }

  /// The favorites group last opened on the home screen. It stays on this
  /// device: which group is handy depends on where the phone is used.
  Future<String?> loadHomeFavoriteGroup() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_homeFavoriteGroupKey);
  }

  Future<void> saveHomeFavoriteGroup(String groupName) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_homeFavoriteGroupKey, groupName);
  }

  /// Whether the home screen keeps updating its times by itself.
  Future<bool> loadHomeAutoUpdate() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_homeAutoUpdateKey) ?? true;
  }

  Future<void> saveHomeAutoUpdate(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_homeAutoUpdateKey, enabled);
  }

  Future<void> saveRailOdSelection(
    String system, {
    String? origin,
    String? dest,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      '${_railOdSelectionKeyPrefix}_$system',
      jsonEncode({'origin': origin ?? '', 'dest': dest ?? ''}),
    );
  }

  Future<List<SearchHistoryEntry>> loadHistory() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_historyKey);
    if (raw == null || raw.isEmpty) {
      return const [];
    }

    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded
          .whereType<Map>()
          .map(
            (entry) => SearchHistoryEntry.fromJson(
              entry.map((key, value) => MapEntry(key.toString(), value)),
            ),
          )
          .where((entry) => entry.routeKey > 0)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveHistory(List<SearchHistoryEntry> history) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _historyKey,
      jsonEncode(history.map((entry) => entry.toJson()).toList()),
    );
  }

  Future<Map<String, List<FavoriteItem>>> loadFavoriteGroups() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_favoritesKey);
    if (raw == null || raw.isEmpty) {
      return {};
    }

    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return decoded.map(
        (key, value) => MapEntry(
          key,
          (value as List<dynamic>)
              .whereType<Map>()
              .map(
                (item) => FavoriteItem.fromJson(
                  item.map(
                    (itemKey, itemValue) =>
                        MapEntry(itemKey.toString(), itemValue),
                  ),
                ),
              )
              .where(_isValidFavoriteItem)
              .toList(),
        ),
      );
    } catch (_) {
      return {};
    }
  }

  Future<void> saveFavoriteGroups(
    Map<String, List<FavoriteItem>> favoriteGroups, {
    int? modifiedAtMs,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final payload = favoriteGroups.map(
      (key, value) =>
          MapEntry(key, value.map((item) => item.toJson()).toList()),
    );
    await prefs.setString(_favoritesKey, jsonEncode(payload));
    await prefs.setInt(
      _favoritesLastModifiedAtKey,
      modifiedAtMs ?? DateTime.now().millisecondsSinceEpoch,
    );
  }

  Future<Map<String, FavoriteGroupKind>> loadFavoriteGroupKinds(
    Iterable<String> groupNames,
  ) async {
    final names = groupNames.toSet();
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_favoriteGroupKindsKey);
    Map<String, dynamic> decoded = const {};
    if (raw != null && raw.isNotEmpty) {
      try {
        decoded = jsonDecode(raw) as Map<String, dynamic>;
      } catch (_) {
        decoded = const {};
      }
    }
    return {
      for (final name in names) name: FavoriteGroupKind.fromJson(decoded[name]),
    };
  }

  Future<void> saveFavoriteGroupKinds(
    Map<String, FavoriteGroupKind> groupKinds,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _favoriteGroupKindsKey,
      jsonEncode(groupKinds.map((key, value) => MapEntry(key, value.name))),
    );
  }

  Future<List<RouteUsageProfile>> loadRouteUsageProfiles() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_routeUsageProfilesKey);
    if (raw == null || raw.isEmpty) {
      return const [];
    }

    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded
          .whereType<Map>()
          .map(
            (entry) => RouteUsageProfile.fromJson(
              entry.map((key, value) => MapEntry(key.toString(), value)),
            ),
          )
          .where((entry) => entry.routeKey > 0)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveRouteUsageProfiles(List<RouteUsageProfile> profiles) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _routeUsageProfilesKey,
      jsonEncode(profiles.map((entry) => entry.toJson()).toList()),
    );
  }

  Future<List<FavoriteUsageProfile>> loadFavoriteUsageProfiles() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_favoriteUsageProfilesKey);
    if (raw == null || raw.isEmpty) {
      return const [];
    }

    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded
          .whereType<Map>()
          .map(
            (entry) => FavoriteUsageProfile.fromJson(
              entry.map((key, value) => MapEntry(key.toString(), value)),
            ),
          )
          .where(
            (entry) =>
                entry.routeKey > 0 && entry.pathId >= 0 && entry.stopId > 0,
          )
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveFavoriteUsageProfiles(
    List<FavoriteUsageProfile> profiles,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _favoriteUsageProfilesKey,
      jsonEncode(profiles.map((entry) => entry.toJson()).toList()),
    );
  }

  /// Tracks recent per-stop visit counts (regardless of favorite status),
  /// used to decide when a stop crosses the threshold for auto-favoriting.
  Future<List<FavoriteUsageProfile>> loadStopVisitProfiles() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_stopVisitProfilesKey);
    if (raw == null || raw.isEmpty) {
      return const [];
    }

    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded
          .whereType<Map>()
          .map(
            (entry) => FavoriteUsageProfile.fromJson(
              entry.map((key, value) => MapEntry(key.toString(), value)),
            ),
          )
          .where(
            (entry) =>
                entry.routeKey > 0 && entry.pathId >= 0 && entry.stopId > 0,
          )
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveStopVisitProfiles(
    List<FavoriteUsageProfile> profiles,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _stopVisitProfilesKey,
      jsonEncode(profiles.map((entry) => entry.toJson()).toList()),
    );
  }

  /// The reminder plan is read by the Android background worker straight out
  /// of the preferences file, under this key with the plugin's `flutter.`
  /// prefix. Renaming it means renaming it there as well.
  Future<void> saveSmartRoutePlan(Map<String, dynamic> plan) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_smartRoutePlanKey, jsonEncode(plan));
  }

  Future<void> clearSmartRoutePlan() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_smartRoutePlanKey);
  }

  Future<List<DestinationChoiceProfile>> loadDestinationChoiceProfiles() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_destinationChoiceProfilesKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded
          .whereType<Map>()
          .map(
            (entry) => DestinationChoiceProfile.fromJson(
              entry.map((key, value) => MapEntry(key.toString(), value)),
            ),
          )
          .where(
            (entry) =>
                entry.routeKey > 0 &&
                entry.departurePathId >= 0 &&
                entry.boardingStopId > 0 &&
                entry.destinationPathId >= 0 &&
                entry.destinationStopId > 0,
          )
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveDestinationChoiceProfiles(
    List<DestinationChoiceProfile> profiles,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _destinationChoiceProfilesKey,
      jsonEncode(profiles.map((entry) => entry.toJson()).toList()),
    );
  }

  Future<AnnouncementLocalState> loadAnnouncementLocalState() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_announcementLocalStateKey);
    if (raw == null || raw.isEmpty) {
      return AnnouncementLocalState.empty();
    }

    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return AnnouncementLocalState.fromJson(decoded);
    } catch (_) {
      return AnnouncementLocalState.empty();
    }
  }

  Future<void> saveAnnouncementLocalState(AnnouncementLocalState state) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _announcementLocalStateKey,
      jsonEncode(state.toJson()),
    );
  }

  Future<int?> loadSettingsLastModifiedAtMs() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_settingsLastModifiedAtKey);
  }

  Future<int?> loadFavoriteGroupsLastModifiedAtMs() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_favoritesLastModifiedAtKey);
  }

  Future<AccountSyncLocalState> loadAccountSyncLocalState(
    String accountId,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_accountSyncStateKey(accountId));
    if (raw == null || raw.isEmpty) {
      return AccountSyncLocalState.empty();
    }

    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return AccountSyncLocalState.fromJson(
        decoded,
        currentInstallation: decoded['foreground_trip_installation'] is String
            ? await AppLaunchService.instance.foregroundTripInstallation()
            : null,
      );
    } catch (_) {
      return AccountSyncLocalState.empty();
    }
  }

  Future<void> saveAccountSyncLocalState(
    String accountId,
    AccountSyncLocalState state,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _accountSyncStateKey(accountId),
      jsonEncode(state.toJson()),
    );
  }

  Future<void> clearAccountSyncLocalState(String accountId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_accountSyncStateKey(accountId));
  }

  String _accountSyncStateKey(String accountId) {
    return '$_accountSyncStateKeyPrefix:${accountId.trim()}';
  }
}

bool _isValidFavoriteItem(FavoriteItem item) => switch (item) {
  FavoriteRoute(:final routeKey, :final routeId, :final routeName) =>
    routeKey > 0 && routeId.isNotEmpty && routeName.isNotEmpty,
  FavoriteStation(:final stationId, :final stationName) =>
    stationId.isNotEmpty && stationName.isNotEmpty,
  FavoriteStop(:final routeKey, :final stopId) => routeKey > 0 && stopId > 0,
  _ => false,
};
