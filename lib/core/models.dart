import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import 'build_profile.dart';
import 'transit_name.dart';

enum BusProvider {
  kee('KEE', '基隆市', 25.1283, 121.7419),
  tpe('TPE', '台北市', 25.0330, 121.5654),
  nwt('NWT', '新北市', 25.0119, 121.4638),
  inter('INT', '公路客運', 23.6978, 120.9605),
  tao('TAO', '桃園市', 24.9937, 121.3010),
  hsz('HSZ', '新竹市', 24.8042, 120.9717),
  hsq('HSQ', '新竹縣', 24.8396, 121.0047),
  mia('MIA', '苗栗縣', 24.5602, 120.8214),
  txg('TXG', '台中市', 24.1477, 120.6736),
  cha('CHA', '彰化縣', 24.0817, 120.5380),
  nan('NAN', '南投縣', 23.9157, 120.6639),
  yun('YUN', '雲林縣', 23.7092, 120.4313),
  cyi('CYI', '嘉義市', 23.4801, 120.4491),
  cyq('CYQ', '嘉義縣', 23.4586, 120.3326),
  tnn('TNN', '台南市', 22.9999, 120.2269),
  khh('KHH', '高雄市', 22.6273, 120.3014),
  pif('PIF', '屏東縣', 22.5519, 120.5487),
  ila('ILA', '宜蘭縣', 24.7570, 121.7532),
  hua('HUA', '花蓮縣', 23.9872, 121.6015),
  ttt('TTT', '台東縣', 22.7583, 121.1444),
  pen('PEN', '澎湖縣', 23.5655, 119.5865),
  kin('KIN', '金門縣', 24.4326, 118.3171),
  lie('LIE', '連江縣', 26.1600, 119.9510);

  const BusProvider(
    this.prefix,
    this.label,
    this.centerLatitude,
    this.centerLongitude,
  );

  final String prefix;
  final String label;
  final double centerLatitude;
  final double centerLongitude;

  String get databaseFileName => 'bus_${name}_v2.sqlite';

  bool get supportsLocalDatabase => this != BusProvider.inter;
}

enum AppColorSource { system, automatic, custom }

AppColorSource appColorSourceFromString(
  String? value, {
  required bool hasSeedColor,
}) {
  if (value == AppColorSource.custom.name && !hasSeedColor) {
    return AppColorSource.system;
  }
  return AppColorSource.values.firstWhere(
    (source) => source.name == value,
    // Existing settings used a null seed color for the system color scheme.
    orElse: () => hasSeedColor ? AppColorSource.custom : AppColorSource.system,
  );
}

List<BusProvider> downloadableBusProviders() => BusProvider.values
    .where((provider) => provider.supportsLocalDatabase)
    .toList(growable: false);

BusProvider busProviderFromString(String value) {
  final normalized = value.trim().toLowerCase();
  switch (normalized) {
    case 'tpe':
      return BusProvider.tpe;
    case 'tcc':
      return BusProvider.txg;
    case 'twn':
      return BusProvider.nwt;
  }

  return BusProvider.values.firstWhere(
    (provider) =>
        provider.name == normalized ||
        provider.prefix.toLowerCase() == normalized,
    orElse: () => BusProvider.tpe,
  );
}

BusProvider nearestBusProvider({
  required double latitude,
  required double longitude,
}) {
  final locationProviders = BusProvider.values
      .where((provider) => provider != BusProvider.inter)
      .toList();

  // Phase 1: Check bounding-box containment.
  final contained = <BusProvider>[];
  for (final provider in locationProviders) {
    final bounds = _providerBounds[provider];
    if (bounds != null &&
        latitude >= bounds.south &&
        latitude <= bounds.north &&
        longitude >= bounds.west &&
        longitude <= bounds.east) {
      contained.add(provider);
    }
  }
  if (contained.length == 1) return contained.first;

  // Phase 2: Ambiguous or no bounding-box match → nearest center.
  final candidates = contained.isNotEmpty ? contained : locationProviders;
  BusProvider best = candidates.first;
  var bestDistance = double.infinity;
  for (final provider in candidates) {
    final distance = _distanceMeters(
      latitude,
      longitude,
      provider.centerLatitude,
      provider.centerLongitude,
    );
    if (distance < bestDistance) {
      best = provider;
      bestDistance = distance;
    }
  }
  return best;
}

class _LatLngBounds {
  const _LatLngBounds(this.south, this.west, this.north, this.east);
  final double south;
  final double west;
  final double north;
  final double east;
}

/// Approximate administrative bounding boxes for cities whose shapes make
/// simple center-point distance unreliable.
const _providerBounds = <BusProvider, _LatLngBounds>{
  BusProvider.kee: _LatLngBounds(25.0878, 121.6396, 25.1940, 121.8090),
  BusProvider.tpe: _LatLngBounds(24.9607, 121.4570, 25.2101, 121.6659),
  BusProvider.nwt: _LatLngBounds(24.6712, 121.2831, 25.2994, 121.9976),
  BusProvider.tao: _LatLngBounds(24.7384, 121.0960, 25.1166, 121.3988),
  BusProvider.hsz: _LatLngBounds(24.7473, 120.9148, 24.8434, 121.0316),
  BusProvider.hsq: _LatLngBounds(24.3879, 120.9240, 24.8790, 121.3405),
  BusProvider.txg: _LatLngBounds(24.0089, 120.4710, 24.4106, 121.0310),
  BusProvider.tnn: _LatLngBounds(22.8563, 120.0390, 23.4390, 120.6530),
  BusProvider.khh: _LatLngBounds(22.4705, 120.1800, 23.4710, 120.8595),
};

ThemeMode themeModeFromString(String value) {
  return ThemeMode.values.firstWhere(
    (mode) => mode.name == value,
    orElse: () => ThemeMode.system,
  );
}

Locale? appLanguageFromString(Object? value) {
  final tag = value?.toString();
  if (tag == null || tag.isEmpty) return null;

  for (final locale in AppLocalizations.supportedLocales) {
    if (locale.toLanguageTag() == tag) return locale;
  }
  return null;
}

double _interfaceScaleFromJson(Object? value) {
  if (value is! num) {
    return AppSettings.defaultInterfaceScale;
  }
  final scale = value.toDouble();
  if (!scale.isFinite) {
    return AppSettings.defaultInterfaceScale;
  }
  return scale
      .clamp(AppSettings.minInterfaceScale, AppSettings.maxInterfaceScale)
      .toDouble();
}

enum MobileMapProvider {
  googleMaps,
  osm;

  String get label => switch (this) {
    MobileMapProvider.googleMaps => 'Google Maps',
    MobileMapProvider.osm => 'OpenStreetMap',
  };
}

MobileMapProvider mobileMapProviderFromString(String value) {
  return MobileMapProvider.values.firstWhere(
    (provider) => provider.name == value,
    orElse: () => MobileMapProvider.googleMaps,
  );
}

int? _colorToJson(Color? color) {
  return color?.toARGB32();
}

Color? _colorFromJson(dynamic value) {
  if (value is int) return Color(value);
  return null;
}

enum AppUpdateChannel {
  developer,
  nightly,
  release;

  String get label => switch (this) {
    AppUpdateChannel.developer => '開發版',
    AppUpdateChannel.nightly => 'Nightly',
    AppUpdateChannel.release => 'Release',
  };

  String get description => switch (this) {
    AppUpdateChannel.developer => '不檢查 app 更新',
    AppUpdateChannel.nightly => '比對最新成功建置的 commit',
    AppUpdateChannel.release => '比對 GitHub 最新發行版',
  };
}

AppUpdateChannel appUpdateChannelFromString(String value) {
  return AppUpdateChannel.values.firstWhere(
    (channel) => channel.name == value,
    orElse: () => _defaultAppUpdateChannel(),
  );
}

AppUpdateChannel _defaultAppUpdateChannel() {
  return appUpdateChannelFromStringConst(
    const String.fromEnvironment('APP_UPDATE_CHANNEL', defaultValue: 'nightly'),
  );
}

AppUpdateChannel appUpdateChannelFromStringConst(String value) {
  if (isSuperAlphaBuild) return AppUpdateChannel.developer;
  return switch (value) {
    'developer' => AppUpdateChannel.developer,
    'release' => AppUpdateChannel.release,
    _ => AppUpdateChannel.nightly,
  };
}

enum AppUpdateCheckMode {
  off,
  notify,
  popup;

  String get label => switch (this) {
    AppUpdateCheckMode.off => '關閉',
    AppUpdateCheckMode.notify => '通知',
    AppUpdateCheckMode.popup => '跳窗',
  };

  String get description => switch (this) {
    AppUpdateCheckMode.off => '只在手動檢查時顯示',
    AppUpdateCheckMode.notify => '啓動後用通知提示',
    AppUpdateCheckMode.popup => '啓動後直接跳出更新視窗',
  };
}

AppUpdateCheckMode _defaultAppUpdateCheckMode() =>
    const bool.fromEnvironment('APP_BUILD_AAB') ||
        _defaultAppUpdateChannel() == AppUpdateChannel.developer
    ? AppUpdateCheckMode.off
    : AppUpdateCheckMode.popup;

AppUpdateCheckMode appUpdateCheckModeFromString(String value) {
  return AppUpdateCheckMode.values.firstWhere(
    (mode) => mode.name == value,
    orElse: () => _defaultAppUpdateChannel() == AppUpdateChannel.developer
        ? AppUpdateCheckMode.off
        : AppUpdateCheckMode.popup,
  );
}

enum DatabaseAutoUpdateMode {
  off,
  checkPopup,
  checkNotify,
  always,
  wifiOnly,
  cellularOnly;

  String get label => switch (this) {
    DatabaseAutoUpdateMode.off => '不檢查',
    DatabaseAutoUpdateMode.checkPopup => '檢查更新並彈窗',
    DatabaseAutoUpdateMode.checkNotify => '檢查更新並提示',
    DatabaseAutoUpdateMode.always => '總是自動更新',
    DatabaseAutoUpdateMode.wifiOnly => '僅 Wi‑Fi 自動更新',
    DatabaseAutoUpdateMode.cellularOnly => '僅行動數據自動更新',
  };

  String get description => switch (this) {
    DatabaseAutoUpdateMode.off => '啓動時不主動檢查資料庫更新。',
    DatabaseAutoUpdateMode.checkPopup => '啓動時檢查更新，若有新版本就彈出提示。',
    DatabaseAutoUpdateMode.checkNotify => '啓動時檢查更新，若有新版本就顯示提示。',
    DatabaseAutoUpdateMode.always => '啓動時有新版本就直接下載並更新。',
    DatabaseAutoUpdateMode.wifiOnly => '僅在 Wi‑Fi 連線時自動更新，其他網路只保留提示。',
    DatabaseAutoUpdateMode.cellularOnly => '僅在行動數據連線時自動更新，其他網路只保留提示。',
  };
}

DatabaseAutoUpdateMode databaseAutoUpdateModeFromString(String value) {
  return DatabaseAutoUpdateMode.values.firstWhere(
    (mode) => mode.name == value,
    orElse: () => DatabaseAutoUpdateMode.wifiOnly,
  );
}

enum DatabaseConnectionKind { wifi, cellular, other, offline, unknown }

class DatabaseStartupCheckResult {
  const DatabaseStartupCheckResult({
    required this.mode,
    required this.updates,
    required this.connectionKind,
  });

  final DatabaseAutoUpdateMode mode;
  final Map<BusProvider, int> updates;
  final DatabaseConnectionKind connectionKind;

  bool get hasUpdates => updates.isNotEmpty;

  bool get shouldShowPopup =>
      hasUpdates && mode == DatabaseAutoUpdateMode.checkPopup;

  bool get shouldShowNotification =>
      hasUpdates && mode == DatabaseAutoUpdateMode.checkNotify;

  bool get shouldAutoDownload => switch (mode) {
    DatabaseAutoUpdateMode.always =>
      hasUpdates && connectionKind != DatabaseConnectionKind.offline,
    DatabaseAutoUpdateMode.wifiOnly =>
      hasUpdates && connectionKind == DatabaseConnectionKind.wifi,
    DatabaseAutoUpdateMode.cellularOnly =>
      hasUpdates && connectionKind == DatabaseConnectionKind.cellular,
    _ => false,
  };

  String? get deferredReason => switch (mode) {
    DatabaseAutoUpdateMode.wifiOnly
        when hasUpdates && connectionKind != DatabaseConnectionKind.wifi =>
      '有資料庫更新，但目前不是 Wi‑Fi，已略過自動更新。',
    DatabaseAutoUpdateMode.cellularOnly
        when hasUpdates && connectionKind != DatabaseConnectionKind.cellular =>
      '有資料庫更新，但目前不是行動數據，已略過自動更新。',
    _ => null,
  };
}

/// Stable, device-local IDs. A missing or unrecognised entry keeps the
/// existing behaviour. Core bus navigation is deliberately not optional.
enum AppFeature {
  metro('metro'),
  thsr('thsr'),
  tra('tra'),
  youBike('youBike'),
  busPk('busPk'),
  plateSearch('plateSearch');

  const AppFeature(this.id);
  final String id;
}

class AppSettings {
  static const minInterfaceScale = 0.8;
  static const maxInterfaceScale = 1.3;
  static const defaultInterfaceScale = 1.0;
  static const _unsetLanguage = Object();

  const AppSettings({
    this.disabledFeatures = const {},
    required this.provider,
    required this.selectedProviders,
    required this.skipDownloadPromptProviders,
    required this.readRouteAlerts,
    required this.themeMode,
    required this.language,
    required double interfaceScale,
    required this.mobileMapProvider,
    required this.useAmoledDark,
    required this.colorSource,
    required this.seedColor,
    required this.homeBackgroundOpacity,
    required this.pageBackgroundImagePaths,
    required this.pageBackgroundImageOpacities,
    required this.overlayOpacity,
    required this.alwaysShowSeconds,
    required this.enableHapticFeedback,
    required this.enableCompactMode,
    required this.showWeatherInAppBar,
    required this.enableSmartRecommendations,
    required this.enableAutoFavoriteFrequentStops,
    required this.enableSmartRouteNotifications,
    required this.keepScreenAwakeOnRouteDetail,
    required this.enableRouteBackgroundMonitor,
    required this.hasSeenRouteBackgroundMonitorPrompt,
    required this.favoriteWidgetAutoRefreshMinutes,
    required this.busUpdateTime,
    required this.busErrorUpdateTime,
    required this.maxHistory,
    required this.hasCompletedOnboarding,
    required this.databaseAutoUpdateMode,
    required this.appUpdateChannel,
    required this.appUpdateCheckMode,
    required this.desktopDiscordPresenceEnabled,
    required this.androidDiscordPresenceEnabled,
    required this.desktopDiscordShowProvider,
    required this.desktopDiscordShowScreen,
    required this.desktopDiscordShowRouteName,
    required this.wearSyncEnabled,
    required this.wearSelectedFavoriteIds,
    required this.wearSmartSuggestionsEnabled,
    required this.enableAds,
    this.adDensity = 1,
  }) : interfaceScale = interfaceScale != interfaceScale
           ? defaultInterfaceScale
           : interfaceScale < minInterfaceScale
           ? minInterfaceScale
           : interfaceScale > maxInterfaceScale
           ? maxInterfaceScale
           : interfaceScale;

  factory AppSettings.defaults() {
    return AppSettings(
      provider: BusProvider.tpe,
      selectedProviders: const [BusProvider.tpe],
      skipDownloadPromptProviders: const [],
      readRouteAlerts: const [],
      themeMode: ThemeMode.system,
      language: null,
      interfaceScale: defaultInterfaceScale,
      mobileMapProvider: MobileMapProvider.googleMaps,
      useAmoledDark: false,
      colorSource: AppColorSource.system,
      seedColor: null,
      homeBackgroundOpacity: 0.65,
      pageBackgroundImagePaths: const {},
      pageBackgroundImageOpacities: const {},
      overlayOpacity: 0.85,
      alwaysShowSeconds: false,
      enableHapticFeedback: true,
      enableCompactMode: false,
      showWeatherInAppBar: true,
      enableSmartRecommendations: true,
      enableAutoFavoriteFrequentStops: true,
      enableSmartRouteNotifications: false,
      keepScreenAwakeOnRouteDetail: true,
      enableRouteBackgroundMonitor: false,
      hasSeenRouteBackgroundMonitorPrompt: false,
      favoriteWidgetAutoRefreshMinutes: 0,
      busUpdateTime: 10,
      busErrorUpdateTime: 3,
      maxHistory: 10,
      hasCompletedOnboarding: false,
      databaseAutoUpdateMode: DatabaseAutoUpdateMode.wifiOnly,
      appUpdateChannel: _defaultAppUpdateChannel(),
      appUpdateCheckMode: _defaultAppUpdateCheckMode(),
      desktopDiscordPresenceEnabled: true,
      androidDiscordPresenceEnabled: false,
      desktopDiscordShowProvider: false,
      desktopDiscordShowScreen: true,
      desktopDiscordShowRouteName: false,
      wearSyncEnabled: false,
      wearSelectedFavoriteIds: const [],
      wearSmartSuggestionsEnabled: true,
      enableAds: true,
    );
  }

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    final switches = json['featureSwitches'];
    var provider = busProviderFromString(json['provider'] as String? ?? 'tpe');
    final selectedProvidersRaw = json['selectedProviders'];
    final selectedProviders = selectedProvidersRaw is List
        ? selectedProvidersRaw
              .map((item) => busProviderFromString(item.toString()))
              .where((item) => item.supportsLocalDatabase)
              .toSet()
              .toList()
        : <BusProvider>[provider];
    if (!provider.supportsLocalDatabase) {
      provider = selectedProviders.firstWhere(
        (item) => item.supportsLocalDatabase,
        orElse: () => BusProvider.tpe,
      );
    }
    if (!selectedProviders.contains(provider)) {
      selectedProviders.insert(0, provider);
    }

    final skipPromptRaw = json['skipDownloadPromptProviders'];
    final skipPromptProviders = skipPromptRaw is List
        ? skipPromptRaw
              .map((item) => busProviderFromString(item.toString()))
              .where((item) => item.supportsLocalDatabase)
              .toSet()
              .toList()
        : <BusProvider>[];

    return AppSettings(
      disabledFeatures: Set.unmodifiable({
        if (switches is Map)
          for (final feature in AppFeature.values)
            if (switches[feature.id] == false) feature,
      }),
      provider: provider,
      selectedProviders: selectedProviders,
      skipDownloadPromptProviders: skipPromptProviders,
      readRouteAlerts: ((json['read_alerts'] as List?) ?? const [])
          .whereType<Map>()
          .map(
            (entry) => ReadRouteAlert.fromJson(
              entry.map((key, value) => MapEntry(key.toString(), value)),
            ),
          )
          .where(
            (entry) => entry.routeId.isNotEmpty && entry.alertId.isNotEmpty,
          )
          .toList(),
      themeMode: themeModeFromString(json['themeMode'] as String? ?? 'system'),
      language: appLanguageFromString(json['language']),
      interfaceScale: _interfaceScaleFromJson(json['interfaceScale']),
      mobileMapProvider: mobileMapProviderFromString(
        json['mobileMapProvider'] as String? ?? 'googleMaps',
      ),
      useAmoledDark: json['useAmoledDark'] as bool? ?? false,
      colorSource: appColorSourceFromString(
        json['colorSource'] as String?,
        hasSeedColor: _colorFromJson(json['seedColor']) != null,
      ),
      seedColor: _colorFromJson(json['seedColor']),
      homeBackgroundOpacity:
          (json['homeBackgroundOpacity'] as num?)?.toDouble() ?? 0.65,
      pageBackgroundImagePaths:
          (json['pageBackgroundImagePaths'] as Map?)?.map(
            (k, v) => MapEntry(k.toString(), v.toString()),
          ) ??
          const {},
      pageBackgroundImageOpacities:
          (json['pageBackgroundImageOpacities'] as Map?)?.map(
            (k, v) => MapEntry(k.toString(), v is num ? v.toDouble() : 0.25),
          ) ??
          const {},
      overlayOpacity: (json['overlayOpacity'] as num?)?.toDouble() ?? 0.85,
      alwaysShowSeconds: json['alwaysShowSeconds'] as bool? ?? false,
      enableHapticFeedback: json['enableHapticFeedback'] as bool? ?? true,
      enableCompactMode: json['enableCompactMode'] as bool? ?? false,
      showWeatherInAppBar: json['showWeatherInAppBar'] as bool? ?? true,
      enableSmartRecommendations:
          json['enableSmartRecommendations'] as bool? ?? true,
      enableAutoFavoriteFrequentStops:
          json['enableAutoFavoriteFrequentStops'] as bool? ?? true,
      enableSmartRouteNotifications:
          json['enableSmartRouteNotifications'] as bool? ?? false,
      keepScreenAwakeOnRouteDetail:
          json['keepScreenAwakeOnRouteDetail'] as bool? ?? true,
      enableRouteBackgroundMonitor:
          json['enableRouteBackgroundMonitor'] as bool? ?? false,
      hasSeenRouteBackgroundMonitorPrompt:
          json['hasSeenRouteBackgroundMonitorPrompt'] as bool? ?? false,
      favoriteWidgetAutoRefreshMinutes:
          json['favoriteWidgetAutoRefreshMinutes'] as int? ?? 0,
      busUpdateTime: json['busUpdateTime'] as int? ?? 10,
      busErrorUpdateTime: json['busErrorUpdateTime'] as int? ?? 3,
      maxHistory: json['maxHistory'] as int? ?? 10,
      hasCompletedOnboarding: json['hasCompletedOnboarding'] as bool? ?? false,
      databaseAutoUpdateMode: databaseAutoUpdateModeFromString(
        json['databaseAutoUpdateMode'] as String? ?? 'wifiOnly',
      ),
      appUpdateChannel: appUpdateChannelFromString(
        json['appUpdateChannel'] as String? ?? _defaultAppUpdateChannel().name,
      ),
      appUpdateCheckMode: appUpdateCheckModeFromString(
        json['appUpdateCheckMode'] as String? ??
            _defaultAppUpdateCheckMode().name,
      ),
      desktopDiscordPresenceEnabled:
          json['desktopDiscordPresenceEnabled'] as bool? ?? true,
      androidDiscordPresenceEnabled:
          json['androidDiscordPresenceEnabled'] as bool? ?? false,
      desktopDiscordShowProvider:
          json['desktopDiscordShowProvider'] as bool? ?? false,
      desktopDiscordShowScreen:
          json['desktopDiscordShowScreen'] as bool? ?? true,
      desktopDiscordShowRouteName:
          json['desktopDiscordShowRouteName'] as bool? ?? false,
      wearSyncEnabled: json['wearSyncEnabled'] as bool? ?? false,
      wearSelectedFavoriteIds:
          (json['wearSelectedFavoriteIds'] as List?)
              ?.map((item) => item.toString().trim())
              .where((item) => item.isNotEmpty)
              .toSet()
              .toList(growable: false) ??
          const <String>[],
      wearSmartSuggestionsEnabled:
          json['wearSmartSuggestionsEnabled'] as bool? ?? true,
      enableAds: json['enableAds'] as bool? ?? true,
      adDensity: json['adDensity'] is int
          ? (json['adDensity'] as int).clamp(1, 4)
          : 1,
    );
  }

  final BusProvider provider;
  final List<BusProvider> selectedProviders;
  final List<BusProvider> skipDownloadPromptProviders;
  final List<ReadRouteAlert> readRouteAlerts;
  final ThemeMode themeMode;
  final Locale? language;
  final double interfaceScale;
  final MobileMapProvider mobileMapProvider;
  final bool useAmoledDark;
  final AppColorSource colorSource;
  final Color? seedColor;
  final double homeBackgroundOpacity;
  final Map<String, String> pageBackgroundImagePaths;
  final Map<String, double> pageBackgroundImageOpacities;
  final double overlayOpacity;
  final bool alwaysShowSeconds;
  final bool enableHapticFeedback;
  final bool enableCompactMode;
  final bool showWeatherInAppBar;
  final bool enableSmartRecommendations;
  final bool enableAutoFavoriteFrequentStops;
  final bool enableSmartRouteNotifications;
  final bool keepScreenAwakeOnRouteDetail;
  final bool enableRouteBackgroundMonitor;
  final bool hasSeenRouteBackgroundMonitorPrompt;
  final int favoriteWidgetAutoRefreshMinutes;
  final int busUpdateTime;
  final int busErrorUpdateTime;
  final int maxHistory;
  final bool hasCompletedOnboarding;
  final DatabaseAutoUpdateMode databaseAutoUpdateMode;
  final AppUpdateChannel appUpdateChannel;
  final AppUpdateCheckMode appUpdateCheckMode;
  final bool desktopDiscordPresenceEnabled;

  /// Separate from [desktopDiscordPresenceEnabled], which defaults on and is
  /// already saved as true in Android users' settings although they never
  /// saw it. On Android, presence passes what the user is viewing to another
  /// app, so it waits for the user to turn it on.
  final bool androidDiscordPresenceEnabled;
  final bool desktopDiscordShowProvider;
  final bool desktopDiscordShowScreen;
  final bool desktopDiscordShowRouteName;
  final bool wearSyncEnabled;
  final List<String> wearSelectedFavoriteIds;
  final bool wearSmartSuggestionsEnabled;
  final bool enableAds;
  final int adDensity;

  /// Controls visibility and work only. Never grants platform permissions.
  final Set<AppFeature> disabledFeatures;

  bool featureEnabled(AppFeature feature) =>
      !disabledFeatures.contains(feature);

  AppSettings copyWith({
    Set<AppFeature>? disabledFeatures,
    BusProvider? provider,
    List<BusProvider>? selectedProviders,
    List<BusProvider>? skipDownloadPromptProviders,
    List<ReadRouteAlert>? readRouteAlerts,
    ThemeMode? themeMode,
    Object? language = _unsetLanguage,
    double? interfaceScale,
    MobileMapProvider? mobileMapProvider,
    bool? useAmoledDark,
    AppColorSource? colorSource,
    Color? seedColor,
    bool clearSeedColor = false,
    double? homeBackgroundOpacity,
    Map<String, String>? pageBackgroundImagePaths,
    Map<String, double>? pageBackgroundImageOpacities,
    double? overlayOpacity,
    bool? alwaysShowSeconds,
    bool? enableHapticFeedback,
    bool? enableCompactMode,
    bool? showWeatherInAppBar,
    bool? enableSmartRecommendations,
    bool? enableAutoFavoriteFrequentStops,
    bool? enableSmartRouteNotifications,
    bool? keepScreenAwakeOnRouteDetail,
    bool? enableRouteBackgroundMonitor,
    bool? hasSeenRouteBackgroundMonitorPrompt,
    int? favoriteWidgetAutoRefreshMinutes,
    int? busUpdateTime,
    int? busErrorUpdateTime,
    int? maxHistory,
    bool? hasCompletedOnboarding,
    DatabaseAutoUpdateMode? databaseAutoUpdateMode,
    AppUpdateChannel? appUpdateChannel,
    AppUpdateCheckMode? appUpdateCheckMode,
    bool? desktopDiscordPresenceEnabled,
    bool? androidDiscordPresenceEnabled,
    bool? desktopDiscordShowProvider,
    bool? desktopDiscordShowScreen,
    bool? desktopDiscordShowRouteName,
    bool? wearSyncEnabled,
    List<String>? wearSelectedFavoriteIds,
    bool? wearSmartSuggestionsEnabled,
    bool? enableAds,
    int? adDensity,
  }) {
    return AppSettings(
      disabledFeatures: disabledFeatures == null
          ? this.disabledFeatures
          : Set.unmodifiable(disabledFeatures),
      provider: provider ?? this.provider,
      selectedProviders: selectedProviders ?? this.selectedProviders,
      skipDownloadPromptProviders:
          skipDownloadPromptProviders ?? this.skipDownloadPromptProviders,
      readRouteAlerts: readRouteAlerts ?? this.readRouteAlerts,
      themeMode: themeMode ?? this.themeMode,
      language: identical(language, _unsetLanguage)
          ? this.language
          : language as Locale?,
      interfaceScale: interfaceScale ?? this.interfaceScale,
      mobileMapProvider: mobileMapProvider ?? this.mobileMapProvider,
      useAmoledDark: useAmoledDark ?? this.useAmoledDark,
      colorSource: colorSource ?? this.colorSource,
      seedColor: clearSeedColor ? null : (seedColor ?? this.seedColor),
      homeBackgroundOpacity:
          homeBackgroundOpacity ?? this.homeBackgroundOpacity,
      pageBackgroundImagePaths:
          pageBackgroundImagePaths ?? this.pageBackgroundImagePaths,
      pageBackgroundImageOpacities:
          pageBackgroundImageOpacities ?? this.pageBackgroundImageOpacities,
      overlayOpacity: overlayOpacity ?? this.overlayOpacity,
      alwaysShowSeconds: alwaysShowSeconds ?? this.alwaysShowSeconds,
      enableHapticFeedback: enableHapticFeedback ?? this.enableHapticFeedback,
      enableCompactMode: enableCompactMode ?? this.enableCompactMode,
      showWeatherInAppBar: showWeatherInAppBar ?? this.showWeatherInAppBar,
      enableSmartRecommendations:
          enableSmartRecommendations ?? this.enableSmartRecommendations,
      enableAutoFavoriteFrequentStops:
          enableAutoFavoriteFrequentStops ??
          this.enableAutoFavoriteFrequentStops,
      enableSmartRouteNotifications:
          enableSmartRouteNotifications ?? this.enableSmartRouteNotifications,
      keepScreenAwakeOnRouteDetail:
          keepScreenAwakeOnRouteDetail ?? this.keepScreenAwakeOnRouteDetail,
      enableRouteBackgroundMonitor:
          enableRouteBackgroundMonitor ?? this.enableRouteBackgroundMonitor,
      hasSeenRouteBackgroundMonitorPrompt:
          hasSeenRouteBackgroundMonitorPrompt ??
          this.hasSeenRouteBackgroundMonitorPrompt,
      favoriteWidgetAutoRefreshMinutes:
          favoriteWidgetAutoRefreshMinutes ??
          this.favoriteWidgetAutoRefreshMinutes,
      busUpdateTime: busUpdateTime ?? this.busUpdateTime,
      busErrorUpdateTime: busErrorUpdateTime ?? this.busErrorUpdateTime,
      maxHistory: maxHistory ?? this.maxHistory,
      hasCompletedOnboarding:
          hasCompletedOnboarding ?? this.hasCompletedOnboarding,
      databaseAutoUpdateMode:
          databaseAutoUpdateMode ?? this.databaseAutoUpdateMode,
      appUpdateChannel: appUpdateChannel ?? this.appUpdateChannel,
      appUpdateCheckMode: appUpdateCheckMode ?? this.appUpdateCheckMode,
      desktopDiscordPresenceEnabled:
          desktopDiscordPresenceEnabled ?? this.desktopDiscordPresenceEnabled,
      androidDiscordPresenceEnabled:
          androidDiscordPresenceEnabled ?? this.androidDiscordPresenceEnabled,
      desktopDiscordShowProvider:
          desktopDiscordShowProvider ?? this.desktopDiscordShowProvider,
      desktopDiscordShowScreen:
          desktopDiscordShowScreen ?? this.desktopDiscordShowScreen,
      desktopDiscordShowRouteName:
          desktopDiscordShowRouteName ?? this.desktopDiscordShowRouteName,
      wearSyncEnabled: wearSyncEnabled ?? this.wearSyncEnabled,
      wearSelectedFavoriteIds:
          wearSelectedFavoriteIds ?? this.wearSelectedFavoriteIds,
      wearSmartSuggestionsEnabled:
          wearSmartSuggestionsEnabled ?? this.wearSmartSuggestionsEnabled,
      enableAds: enableAds ?? this.enableAds,
      adDensity: (adDensity ?? this.adDensity).clamp(1, 4),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'provider': provider.name,
      if (disabledFeatures.isNotEmpty)
        'featureSwitches': {
          for (final feature in disabledFeatures) feature.id: false,
        },
      'selectedProviders': selectedProviders.map((item) => item.name).toList(),
      'skipDownloadPromptProviders': skipDownloadPromptProviders
          .map((item) => item.name)
          .toList(),
      'read_alerts': readRouteAlerts.map((entry) => entry.toJson()).toList(),
      'themeMode': themeMode.name,
      'language': language?.toLanguageTag(),
      'interfaceScale': interfaceScale,
      'mobileMapProvider': mobileMapProvider.name,
      'useAmoledDark': useAmoledDark,
      'colorSource': colorSource.name,
      'seedColor': _colorToJson(seedColor),
      'homeBackgroundOpacity': homeBackgroundOpacity,
      'pageBackgroundImagePaths': pageBackgroundImagePaths,
      'pageBackgroundImageOpacities': pageBackgroundImageOpacities,
      'overlayOpacity': overlayOpacity,
      'alwaysShowSeconds': alwaysShowSeconds,
      'enableHapticFeedback': enableHapticFeedback,
      'enableCompactMode': enableCompactMode,
      'showWeatherInAppBar': showWeatherInAppBar,
      'enableSmartRecommendations': enableSmartRecommendations,
      'enableAutoFavoriteFrequentStops': enableAutoFavoriteFrequentStops,
      'enableSmartRouteNotifications': enableSmartRouteNotifications,
      'keepScreenAwakeOnRouteDetail': keepScreenAwakeOnRouteDetail,
      'enableRouteBackgroundMonitor': enableRouteBackgroundMonitor,
      'hasSeenRouteBackgroundMonitorPrompt':
          hasSeenRouteBackgroundMonitorPrompt,
      'favoriteWidgetAutoRefreshMinutes': favoriteWidgetAutoRefreshMinutes,
      'busUpdateTime': busUpdateTime,
      'busErrorUpdateTime': busErrorUpdateTime,
      'maxHistory': maxHistory,
      'hasCompletedOnboarding': hasCompletedOnboarding,
      'databaseAutoUpdateMode': databaseAutoUpdateMode.name,
      'appUpdateChannel': appUpdateChannel.name,
      'appUpdateCheckMode': appUpdateCheckMode.name,
      'desktopDiscordPresenceEnabled': desktopDiscordPresenceEnabled,
      'androidDiscordPresenceEnabled': androidDiscordPresenceEnabled,
      'desktopDiscordShowProvider': desktopDiscordShowProvider,
      'desktopDiscordShowScreen': desktopDiscordShowScreen,
      'desktopDiscordShowRouteName': desktopDiscordShowRouteName,
      'wearSyncEnabled': wearSyncEnabled,
      'wearSelectedFavoriteIds': wearSelectedFavoriteIds,
      'wearSmartSuggestionsEnabled': wearSmartSuggestionsEnabled,
      'enableAds': enableAds,
      'adDensity': adDensity,
    };
  }
}

class SearchHistoryEntry {
  const SearchHistoryEntry({
    required this.provider,
    required this.routeKey,
    required this.routeName,
    this.routeId,
    int? departurePathId,
    String? departurePathName,
    int? pathId,
    String? pathName,
    this.boardingStopId,
    this.boardingStopName,
    this.destinationPathId,
    this.destinationStopId,
    this.destinationStopName,
    required this.timestampMs,
    int? visitPathId,
    this.visitRevision = 0,
    this.visitEditedAtMs = 0,
  }) : visitPathId = visitRevision == 0
           ? departurePathId ?? pathId
           : visitPathId,
       departurePathId = departurePathId ?? pathId,
       departurePathName = departurePathName ?? pathName;

  factory SearchHistoryEntry.fromJson(Map<String, dynamic> json) {
    final revision = json['visitRevision'];
    final origin = json['visitPathId'];
    final editedAt = json['visitEditedAtMs'];
    final revised =
        revision is int &&
        revision > 0 &&
        json.containsKey('visitPathId') &&
        (origin == null || origin is int);
    return SearchHistoryEntry(
      visitRevision: revised ? revision : 0,
      visitEditedAtMs: revised && editedAt is int && editedAt > 0
          ? editedAt
          : 0,
      visitPathId: revised ? origin as int? : null,
      provider: busProviderFromString(json['provider'] as String? ?? 'tpe'),
      routeKey: (json['routeKey'] as num?)?.toInt() ?? 0,
      routeName: json['routeName'] as String? ?? '',
      routeId: (json['routeId'] as String?)?.trim().isNotEmpty == true
          ? (json['routeId'] as String).trim()
          : null,
      departurePathId:
          (json['departurePathId'] as num?)?.toInt() ??
          (json['pathId'] as num?)?.toInt(),
      departurePathName:
          (json['departurePathName'] as String?)?.trim().isNotEmpty == true
          ? (json['departurePathName'] as String).trim()
          : (json['pathName'] as String?)?.trim().isNotEmpty == true
          ? (json['pathName'] as String).trim()
          : null,
      boardingStopId: (json['boardingStopId'] as num?)?.toInt(),
      boardingStopName:
          (json['boardingStopName'] as String?)?.trim().isNotEmpty == true
          ? (json['boardingStopName'] as String).trim()
          : null,
      destinationPathId: (json['destinationPathId'] as num?)?.toInt(),
      destinationStopId: (json['destinationStopId'] as num?)?.toInt(),
      destinationStopName:
          (json['destinationStopName'] as String?)?.trim().isNotEmpty == true
          ? (json['destinationStopName'] as String).trim()
          : null,
      timestampMs: (json['timestampMs'] as num?)?.toInt() ?? 0,
    );
  }

  final BusProvider provider;
  final int routeKey;
  final String routeName;
  final String? routeId;
  final int? departurePathId;
  final String? departurePathName;
  final int? boardingStopId;
  final String? boardingStopName;
  final int? destinationPathId;
  final int? destinationStopId;
  final String? destinationStopName;
  final int timestampMs;

  // Synced edits refer to the original visit, even after several direction
  // changes. Confirmation time breaks sibling ties, never reorders searches.
  final int? visitPathId;
  final int visitRevision;
  final int visitEditedAtMs;
  (BusProvider, int, int?, int) get visitKey =>
      (provider, routeKey, visitPathId, timestampMs);

  int? get pathId => departurePathId;
  String? get pathName => departurePathName;

  Map<String, dynamic> toJson() {
    return {
      'provider': provider.name,
      'routeKey': routeKey,
      'routeName': routeName,
      if (routeId != null) 'routeId': routeId,
      if (departurePathId != null) ...{
        'departurePathId': departurePathId,
        'pathId': departurePathId,
      },
      if (departurePathName != null) ...{
        'departurePathName': departurePathName,
        'pathName': departurePathName,
      },
      if (boardingStopId != null) 'boardingStopId': boardingStopId,
      if (boardingStopName != null) 'boardingStopName': boardingStopName,
      if (destinationPathId != null) 'destinationPathId': destinationPathId,
      if (destinationStopId != null) 'destinationStopId': destinationStopId,
      if (destinationStopName != null)
        'destinationStopName': destinationStopName,
      'timestampMs': timestampMs,
      if (visitRevision > 0) ...{
        'visitPathId': visitPathId,
        'visitRevision': visitRevision,
        if (visitEditedAtMs > 0) 'visitEditedAtMs': visitEditedAtMs,
      },
    };
  }
}

class DestinationChoiceProfile {
  static const Duration selectionHistoryRetention = Duration(days: 7);

  const DestinationChoiceProfile({
    required this.provider,
    required this.routeKey,
    required this.departurePathId,
    required this.boardingStopId,
    required this.destinationPathId,
    required this.destinationStopId,
    this.destinationStopName,
    this.selectionTimestampsMs = const <int>[],
  });

  factory DestinationChoiceProfile.fromJson(Map<String, dynamic> json) {
    return DestinationChoiceProfile(
      provider: busProviderFromString(json['provider'] as String? ?? 'tpe'),
      routeKey: (json['routeKey'] as num?)?.toInt() ?? 0,
      departurePathId:
          (json['departurePathId'] as num?)?.toInt() ??
          (json['pathId'] as num?)?.toInt() ??
          -1,
      boardingStopId: (json['boardingStopId'] as num?)?.toInt() ?? 0,
      destinationPathId: (json['destinationPathId'] as num?)?.toInt() ?? -1,
      destinationStopId: (json['destinationStopId'] as num?)?.toInt() ?? 0,
      destinationStopName:
          (json['destinationStopName'] as String?)?.trim().isNotEmpty == true
          ? (json['destinationStopName'] as String).trim()
          : null,
      selectionTimestampsMs: _decodeDestinationChoiceTimestamps(
        json['selectionTimestampsMs'],
      ),
    );
  }

  final BusProvider provider;
  final int routeKey;
  final int departurePathId;
  final int boardingStopId;
  final int destinationPathId;
  final int destinationStopId;
  final String? destinationStopName;
  final List<int> selectionTimestampsMs;

  List<int> selectionTimestampsWithin({DateTime? now}) {
    final cutoffMs = (now ?? DateTime.now())
        .subtract(selectionHistoryRetention)
        .millisecondsSinceEpoch;
    return selectionTimestampsMs.where((value) => value >= cutoffMs).toList()
      ..sort();
  }

  int selectionCount({DateTime? now}) =>
      selectionTimestampsWithin(now: now).length;

  int lastSelectedAtMs({DateTime? now}) {
    final timestamps = selectionTimestampsWithin(now: now);
    return timestamps.isEmpty ? 0 : timestamps.last;
  }

  DestinationChoiceProfile recordSelection(
    DateTime selectedAt, {
    String? destinationStopName,
  }) {
    return DestinationChoiceProfile(
      provider: provider,
      routeKey: routeKey,
      departurePathId: departurePathId,
      boardingStopId: boardingStopId,
      destinationPathId: destinationPathId,
      destinationStopId: destinationStopId,
      destinationStopName: destinationStopName?.trim().isNotEmpty == true
          ? destinationStopName!.trim()
          : this.destinationStopName,
      selectionTimestampsMs: <int>[
        ...selectionTimestampsWithin(now: selectedAt),
        selectedAt.millisecondsSinceEpoch,
      ]..sort(),
    );
  }

  /// Keeps the choice itself but forgets selections made at or before a local
  /// history clear. An empty result is no longer a learned choice.
  DestinationChoiceProfile clearSelectionsBefore(int clearedAtMs) {
    return DestinationChoiceProfile(
      provider: provider,
      routeKey: routeKey,
      departurePathId: departurePathId,
      boardingStopId: boardingStopId,
      destinationPathId: destinationPathId,
      destinationStopId: destinationStopId,
      destinationStopName: destinationStopName,
      selectionTimestampsMs: [
        for (final timestamp in selectionTimestampsMs)
          if (timestamp > clearedAtMs) timestamp,
      ],
    );
  }

  Map<String, dynamic> toJson() => {
    'provider': provider.name,
    'routeKey': routeKey,
    'departurePathId': departurePathId,
    'boardingStopId': boardingStopId,
    'destinationPathId': destinationPathId,
    'destinationStopId': destinationStopId,
    if (destinationStopName != null) 'destinationStopName': destinationStopName,
    'selectionTimestampsMs': selectionTimestampsWithin(),
  };
}

List<int> _decodeDestinationChoiceTimestamps(Object? value) {
  if (value is! List) return const <int>[];
  final cutoffMs = DateTime.now()
      .subtract(DestinationChoiceProfile.selectionHistoryRetention)
      .millisecondsSinceEpoch;
  return value
      .whereType<num>()
      .map((item) => item.toInt())
      .where((item) => item >= cutoffMs)
      .toList()
    ..sort();
}

enum FavoriteItemType { route, station, boarding }

enum FavoriteGroupKind {
  route,
  station,
  boarding,
  mixed;

  factory FavoriteGroupKind.fromJson(Object? value) {
    return FavoriteGroupKind.values.firstWhere(
      (kind) => kind.name == value?.toString(),
      orElse: () => FavoriteGroupKind.boarding,
    );
  }

  bool accepts(FavoriteItem item) => acceptsType(item.type);

  bool acceptsType(FavoriteItemType itemType) =>
      this == FavoriteGroupKind.mixed || name == itemType.name;

  String get label => switch (this) {
    // Display text only. The enum *names* are persisted and synced to the
    // server (see _FAVORITE_GROUP_KINDS server-side), so they must not follow
    // any relabelling here.
    FavoriteGroupKind.route => '路線',
    FavoriteGroupKind.station => '整站',
    FavoriteGroupKind.boarding => '站牌',
    FavoriteGroupKind.mixed => '綜合',
  };
}

abstract class FavoriteItem {
  const FavoriteItem();

  factory FavoriteItem.fromJson(Map<String, dynamic> json) {
    return switch (json['type']?.toString()) {
      'route' => FavoriteRoute.fromJson(json),
      'station' => FavoriteStation.fromJson(json),
      _ => FavoriteStop.fromJson(json),
    };
  }

  FavoriteItemType get type;
  BusProvider get provider;
  String get stableKey;
  Map<String, dynamic> toJson();
  bool sameAs(FavoriteItem other);
}

class FavoriteRoute extends FavoriteItem {
  const FavoriteRoute({
    required this.provider,
    required this.routeKey,
    required this.routeId,
    required this.routeName,
    this.routeDescription,
  });

  factory FavoriteRoute.fromJson(Map<String, dynamic> json) {
    return FavoriteRoute(
      provider: busProviderFromString(json['provider'] as String? ?? 'tpe'),
      routeKey: (json['routeKey'] as num?)?.toInt() ?? 0,
      routeId: (json['routeId'] as String? ?? '').trim(),
      routeName: (json['routeName'] as String? ?? '').trim(),
      routeDescription:
          (json['routeDescription'] as String?)?.trim().isNotEmpty == true
          ? (json['routeDescription'] as String).trim()
          : null,
    );
  }

  @override
  final BusProvider provider;
  final int routeKey;
  final String routeId;
  final String routeName;
  final String? routeDescription;

  @override
  FavoriteItemType get type => FavoriteItemType.route;

  @override
  String get stableKey => 'route:${provider.name}:$routeId';

  @override
  Map<String, dynamic> toJson() => {
    'type': type.name,
    'provider': provider.name,
    'routeKey': routeKey,
    'routeId': routeId,
    'routeName': routeName,
    if (routeDescription != null) 'routeDescription': routeDescription,
  };

  @override
  bool sameAs(FavoriteItem other) =>
      other is FavoriteRoute &&
      provider == other.provider &&
      routeId == other.routeId;
}

class FavoriteStation extends FavoriteItem {
  const FavoriteStation({
    required this.provider,
    required this.stationId,
    required this.stationName,
  });

  factory FavoriteStation.fromJson(Map<String, dynamic> json) {
    return FavoriteStation(
      provider: busProviderFromString(json['provider'] as String? ?? 'tpe'),
      stationId: (json['stationId'] as String? ?? '').trim(),
      stationName: (json['stationName'] as String? ?? '').trim(),
    );
  }

  @override
  final BusProvider provider;
  final String stationId;
  final String stationName;

  @override
  FavoriteItemType get type => FavoriteItemType.station;

  @override
  String get stableKey => 'station:${provider.name}:$stationId';

  @override
  Map<String, dynamic> toJson() => {
    'type': type.name,
    'provider': provider.name,
    'stationId': stationId,
    'stationName': stationName,
  };

  @override
  bool sameAs(FavoriteItem other) =>
      other is FavoriteStation &&
      provider == other.provider &&
      stationId == other.stationId;
}

class FavoriteStop extends FavoriteItem {
  const FavoriteStop({
    required this.provider,
    required this.routeKey,
    required this.pathId,
    required this.stopId,
    this.routeId,
    this.routeName,
    this.stopName,
    this.rawStopId,
    this.destinationPathId,
    this.destinationStopId,
    this.destinationStopName,
  });

  factory FavoriteStop.fromJson(Map<String, dynamic> json) {
    return FavoriteStop(
      provider: busProviderFromString(json['provider'] as String? ?? 'tpe'),
      routeKey: (json['routeKey'] as num?)?.toInt() ?? 0,
      pathId: (json['pathId'] as num?)?.toInt() ?? 0,
      stopId: (json['stopId'] as num?)?.toInt() ?? 0,
      routeId: (json['routeId'] as String?)?.trim().isNotEmpty == true
          ? (json['routeId'] as String).trim()
          : null,
      routeName: json['routeName'] as String?,
      stopName: json['stopName'] as String?,
      rawStopId: (json['rawStopId'] as String?)?.trim().isNotEmpty == true
          ? (json['rawStopId'] as String).trim()
          : null,
      destinationPathId: (json['destinationPathId'] as num?)?.toInt(),
      destinationStopId: (json['destinationStopId'] as num?)?.toInt(),
      destinationStopName:
          (json['destinationStopName'] as String?)?.trim().isNotEmpty == true
          ? (json['destinationStopName'] as String).trim()
          : null,
    );
  }

  @override
  final BusProvider provider;
  final int routeKey;
  final int pathId;
  final int stopId;
  final String? routeId;
  final String? routeName;
  final String? stopName;
  final String? rawStopId;
  final int? destinationPathId;
  final int? destinationStopId;
  final String? destinationStopName;

  @override
  FavoriteItemType get type => FavoriteItemType.boarding;

  @override
  String get stableKey => '${provider.name}:$routeKey:$pathId:$stopId';

  @override
  Map<String, dynamic> toJson() {
    return {
      'type': type.name,
      'provider': provider.name,
      'routeKey': routeKey,
      'pathId': pathId,
      'stopId': stopId,
      if (routeId != null) 'routeId': routeId,
      if (routeName != null) 'routeName': routeName,
      if (stopName != null) 'stopName': stopName,
      if (rawStopId != null) 'rawStopId': rawStopId,
      if (destinationPathId != null) 'destinationPathId': destinationPathId,
      if (destinationStopId != null) 'destinationStopId': destinationStopId,
      if (destinationStopName != null)
        'destinationStopName': destinationStopName,
    };
  }

  @override
  bool sameAs(FavoriteItem other) {
    return other is FavoriteStop &&
        provider == other.provider &&
        routeKey == other.routeKey &&
        pathId == other.pathId &&
        stopId == other.stopId;
  }
}

class FavoriteUsageProfile {
  static const Duration selectionHistoryRetention = Duration(days: 7);

  const FavoriteUsageProfile({
    required this.provider,
    required this.routeKey,
    required this.pathId,
    required this.stopId,
    this.selectionTimestampsMs = const <int>[],
  });

  factory FavoriteUsageProfile.fromJson(Map<String, dynamic> json) {
    return FavoriteUsageProfile(
      provider: busProviderFromString(json['provider'] as String? ?? 'tpe'),
      routeKey: (json['routeKey'] as num?)?.toInt() ?? 0,
      pathId: (json['pathId'] as num?)?.toInt() ?? 0,
      stopId: (json['stopId'] as num?)?.toInt() ?? 0,
      selectionTimestampsMs: _decodeRecentSelectionTimestamps(
        json['selectionTimestampsMs'],
      ),
    );
  }

  final BusProvider provider;
  final int routeKey;
  final int pathId;
  final int stopId;
  final List<int> selectionTimestampsMs;

  Map<String, dynamic> toJson() {
    return {
      'provider': provider.name,
      'routeKey': routeKey,
      'pathId': pathId,
      'stopId': stopId,
      'selectionTimestampsMs': selectionTimestampsWithin(),
    };
  }

  int totalSelectionsAt({DateTime? now}) =>
      selectionTimestampsWithin(now: now).length;

  int lastSelectedAtMsAt({DateTime? now}) {
    final timestamps = selectionTimestampsWithin(now: now);
    return timestamps.isEmpty ? 0 : timestamps.last;
  }

  int selectionCountAtHour(int hour, {DateTime? now}) {
    var count = 0;
    for (final timestamp in selectionTimestampsWithin(now: now)) {
      if (DateTime.fromMillisecondsSinceEpoch(timestamp).hour == hour) {
        count += 1;
      }
    }
    return count;
  }

  List<int> selectionTimestampsWithin({DateTime? now}) {
    if (selectionTimestampsMs.isEmpty) {
      return const <int>[];
    }
    final referenceTime = now ?? DateTime.now();
    final cutoffMs = referenceTime
        .subtract(selectionHistoryRetention)
        .millisecondsSinceEpoch;
    final pruned =
        selectionTimestampsMs
            .where((timestamp) => timestamp >= cutoffMs)
            .toList()
          ..sort();
    return pruned;
  }

  FavoriteUsageProfile recordSelection(DateTime selectedAt) {
    final nextSelectionTimestamps = <int>[
      ...selectionTimestampsWithin(now: selectedAt),
      selectedAt.millisecondsSinceEpoch,
    ]..sort();
    return FavoriteUsageProfile(
      provider: provider,
      routeKey: routeKey,
      pathId: pathId,
      stopId: stopId,
      selectionTimestampsMs: nextSelectionTimestamps,
    );
  }

  bool matchesRoute(RouteUsageProfile profile) {
    return provider == profile.provider &&
        routeKey == profile.routeKey &&
        pathId == profile.pathId;
  }

  bool matchesFavorite(FavoriteStop favorite) {
    return provider == favorite.provider &&
        routeKey == favorite.routeKey &&
        pathId == favorite.pathId &&
        stopId == favorite.stopId;
  }

  static List<int> _decodeRecentSelectionTimestamps(Object? rawTimestamps) {
    if (rawTimestamps is! List) {
      return const <int>[];
    }
    final cutoffMs = DateTime.now()
        .subtract(selectionHistoryRetention)
        .millisecondsSinceEpoch;
    final timestamps =
        rawTimestamps
            .whereType<num>()
            .map((value) => value.toInt())
            .where((timestamp) => timestamp >= cutoffMs)
            .toList()
          ..sort();
    return timestamps;
  }
}

/// One visit to a route page, kept with its time so a habit can be told apart
/// from a burst: the hourly counters on [RouteUsageProfile] cannot say which
/// day, or which weekday, an open happened on.
class RouteVisit {
  const RouteVisit({required this.atMs, this.stopId});

  final int atMs;

  /// The stop the rider was looking at, when the screen knew one. Lets the
  /// usual boarding stop be learned without asking for the device's location.
  final int? stopId;

  static RouteVisit? fromJson(Object? raw) {
    if (raw is! Map) {
      return null;
    }
    final atMs = (raw['t'] as num?)?.toInt() ?? 0;
    if (atMs <= 0) {
      return null;
    }
    final stopId = (raw['s'] as num?)?.toInt();
    return RouteVisit(
      atMs: atMs,
      stopId: stopId != null && stopId > 0 ? stopId : null,
    );
  }

  Map<String, dynamic> toJson() => {'t': atMs, if (stopId != null) 's': stopId};
}

class RouteUsageProfile {
  static const Duration selectionHistoryRetention = Duration(days: 7);

  /// How far back visits are remembered. Long enough to hold eight samples of
  /// a once-a-week trip, short enough that last semester's timetable is gone.
  static const Duration visitHistoryRetention = Duration(days: 56);

  /// Opens closer together than this are one visit: reopening a page while
  /// waiting for a late bus is not several trips.
  static const Duration visitMergeWindow = Duration(minutes: 20);

  static const int maxVisits = 240;

  const RouteUsageProfile({
    required this.provider,
    required this.routeKey,
    this.pathId,
    required this.routeName,
    required this.totalOpens,
    required this.lastOpenedAtMs,
    int totalSelections = 0,
    int lastSelectedAtMs = 0,
    this.hourlyOpens = const <int, int>{},
    Map<int, int> hourlySelections = const <int, int>{},
    this.selectionTimestampsMs = const <int>[],
    this.visits = const <RouteVisit>[],
    this.legacyAsOfMs,
  }) : _legacyTotalSelections = totalSelections,
       _legacyLastSelectedAtMs = lastSelectedAtMs,
       _legacyHourlySelections = hourlySelections;

  factory RouteUsageProfile.fromJson(Map<String, dynamic> json) {
    final rawHourlyOpens = json['hourlyOpens'];
    final hourlyOpens = <int, int>{};
    if (rawHourlyOpens is Map) {
      rawHourlyOpens.forEach((key, value) {
        final hour = int.tryParse(key.toString());
        final count = (value as num?)?.toInt();
        if (hour != null &&
            hour >= 0 &&
            hour < 24 &&
            count != null &&
            count > 0) {
          hourlyOpens[hour] = count;
        }
      });
    }

    final lastOpenedAtMs = (json['lastOpenedAtMs'] as num?)?.toInt() ?? 0;
    final rawVisits = json['visits'];
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final List<RouteVisit> visits;
    int? legacyAsOfMs;
    if (rawVisits is List) {
      visits = normalizeVisits(
        rawVisits.map(RouteVisit.fromJson).whereType<RouteVisit>(),
        nowMs: nowMs,
      );
      final storedLegacyAsOfMs = (json['legacyAsOfMs'] as num?)?.toInt() ?? 0;
      legacyAsOfMs = storedLegacyAsOfMs > 0 ? storedLegacyAsOfMs : null;
    } else {
      // Written before visits were kept. The last open is the one visit whose
      // time is known, and it also dates the hourly counters: everything in
      // them happened no later than that.
      visits = normalizeVisits([
        if (lastOpenedAtMs > 0) RouteVisit(atMs: lastOpenedAtMs),
      ], nowMs: nowMs);
      legacyAsOfMs = lastOpenedAtMs > 0 && hourlyOpens.isNotEmpty
          ? lastOpenedAtMs
          : null;
    }

    return RouteUsageProfile(
      provider: busProviderFromString(json['provider'] as String? ?? 'tpe'),
      routeKey: (json['routeKey'] as num?)?.toInt() ?? 0,
      pathId: (json['pathId'] as num?)?.toInt(),
      routeName: json['routeName'] as String? ?? '',
      totalOpens: (json['totalOpens'] as num?)?.toInt() ?? 0,
      lastOpenedAtMs: lastOpenedAtMs,
      hourlyOpens: hourlyOpens,
      selectionTimestampsMs: _decodeRecentSelectionTimestamps(
        json['selectionTimestampsMs'],
      ),
      visits: visits,
      legacyAsOfMs: legacyAsOfMs,
    );
  }

  final BusProvider provider;
  final int routeKey;
  final int? pathId;
  final String routeName;
  final int totalOpens;
  final int lastOpenedAtMs;
  final Map<int, int> hourlyOpens;
  final List<int> selectionTimestampsMs;

  /// Recent visits, oldest first, one per [visitMergeWindow].
  final List<RouteVisit> visits;

  /// Set only on profiles that predate [visits]: the moment up to which
  /// [hourlyOpens] is the sole record of when the route was used. Null means
  /// every open this profile has seen is also in [visits], so the undated
  /// counters add nothing.
  final int? legacyAsOfMs;
  final int _legacyTotalSelections;
  final int _legacyLastSelectedAtMs;
  final Map<int, int> _legacyHourlySelections;

  int get totalSelections => totalSelectionsAt();
  int get lastSelectedAtMs => lastSelectedAtMsAt();
  Map<int, int> get hourlySelections => hourlySelectionsAt();

  Map<String, dynamic> toJson() {
    final prunedSelectionTimestamps = selectionTimestampsWithin();
    return {
      'provider': provider.name,
      'routeKey': routeKey,
      if (pathId != null) 'pathId': pathId,
      'routeName': routeName,
      'totalOpens': totalOpens,
      'lastOpenedAtMs': lastOpenedAtMs,
      'totalSelections': prunedSelectionTimestamps.length,
      'lastSelectedAtMs': prunedSelectionTimestamps.isEmpty
          ? 0
          : prunedSelectionTimestamps.last,
      'hourlyOpens': hourlyOpens.map(
        (key, value) => MapEntry(key.toString(), value),
      ),
      'hourlySelections': hourlySelectionsAt().map(
        (key, value) => MapEntry(key.toString(), value),
      ),
      'selectionTimestampsMs': prunedSelectionTimestamps,
      // Always written, even when empty: its presence is what tells a reader
      // this profile no longer needs seeding from the legacy counters.
      'visits': visitsWithin().map((visit) => visit.toJson()).toList(),
      if (legacyAsOfMs != null) 'legacyAsOfMs': legacyAsOfMs,
    };
  }

  List<RouteVisit> visitsWithin({DateTime? now}) {
    if (visits.isEmpty) {
      return const <RouteVisit>[];
    }
    return normalizeVisits(
      visits,
      nowMs: (now ?? DateTime.now()).millisecondsSinceEpoch,
    );
  }

  /// Drops visits older than [visitHistoryRetention], orders the rest, and
  /// folds any that fall inside one [visitMergeWindow] into the first of them.
  static List<RouteVisit> normalizeVisits(
    Iterable<RouteVisit> visits, {
    required int nowMs,
  }) {
    final cutoffMs = nowMs - visitHistoryRetention.inMilliseconds;
    final sorted = visits.where((visit) => visit.atMs >= cutoffMs).toList()
      ..sort((left, right) => left.atMs.compareTo(right.atMs));
    final merged = <RouteVisit>[];
    for (final visit in sorted) {
      if (merged.isNotEmpty &&
          visit.atMs - merged.last.atMs < visitMergeWindow.inMilliseconds) {
        // Same visit. Keep its first moment, but take the stop from whichever
        // open knew it: a list tap names the stop before the page has loaded.
        if (merged.last.stopId == null && visit.stopId != null) {
          merged[merged.length - 1] = RouteVisit(
            atMs: merged.last.atMs,
            stopId: visit.stopId,
          );
        }
        continue;
      }
      merged.add(visit);
    }
    if (merged.length > maxVisits) {
      merged.removeRange(0, merged.length - maxVisits);
    }
    return merged;
  }

  int countAtHour(int hour) => hourlyOpens[hour] ?? 0;
  int selectionCountAtHour(int hour, {DateTime? now}) =>
      hourlySelectionsAt(now: now)[hour] ?? 0;
  int combinedCountAtHour(int hour, {DateTime? now}) =>
      countAtHour(hour) + selectionCountAtHour(hour, now: now);
  int totalSelectionsAt({DateTime? now}) {
    if (selectionTimestampsMs.isEmpty) {
      return _legacyTotalSelections;
    }
    return selectionTimestampsWithin(now: now).length;
  }

  int lastSelectedAtMsAt({DateTime? now}) {
    if (selectionTimestampsMs.isEmpty) {
      return _legacyLastSelectedAtMs;
    }
    final timestamps = selectionTimestampsWithin(now: now);
    return timestamps.isEmpty ? 0 : timestamps.last;
  }

  Map<int, int> hourlySelectionsAt({DateTime? now}) {
    if (selectionTimestampsMs.isEmpty) {
      return _legacyHourlySelections;
    }
    final counts = <int, int>{};
    for (final timestamp in selectionTimestampsWithin(now: now)) {
      final hour = DateTime.fromMillisecondsSinceEpoch(timestamp).hour;
      counts[hour] = (counts[hour] ?? 0) + 1;
    }
    return counts;
  }

  List<int> selectionTimestampsWithin({DateTime? now}) {
    if (selectionTimestampsMs.isEmpty) {
      return const <int>[];
    }
    final referenceTime = now ?? DateTime.now();
    final cutoffMs = referenceTime
        .subtract(selectionHistoryRetention)
        .millisecondsSinceEpoch;
    final pruned =
        selectionTimestampsMs
            .where((timestamp) => timestamp >= cutoffMs)
            .toList()
          ..sort();
    return pruned;
  }

  int get totalInteractions => totalOpens + totalSelections;
  int get latestInteractionAtMs =>
      lastOpenedAtMs > lastSelectedAtMs ? lastOpenedAtMs : lastSelectedAtMs;

  int preferredHourAt({DateTime? now}) {
    var bestHour = 0;
    var bestCount = -1;
    for (var hour = 0; hour < 24; hour++) {
      final count = combinedCountAtHour(hour, now: now);
      if (count > bestCount) {
        bestHour = hour;
        bestCount = count;
      }
    }
    return bestHour;
  }

  int get preferredHour => preferredHourAt();

  RouteUsageProfile recordOpen(
    DateTime openedAt, {
    String? routeName,
    int? stopId,
  }) {
    final hour = openedAt.hour;
    final nextHourlyOpens = <int, int>{...hourlyOpens};
    nextHourlyOpens[hour] = (nextHourlyOpens[hour] ?? 0) + 1;
    return RouteUsageProfile(
      provider: provider,
      routeKey: routeKey,
      pathId: pathId,
      routeName: routeName?.trim().isNotEmpty == true
          ? routeName!.trim()
          : this.routeName,
      totalOpens: totalOpens + 1,
      lastOpenedAtMs: openedAt.millisecondsSinceEpoch,
      hourlyOpens: nextHourlyOpens,
      selectionTimestampsMs: selectionTimestampsMs,
      visits: normalizeVisits([
        ...visits,
        RouteVisit(
          atMs: openedAt.millisecondsSinceEpoch,
          stopId: stopId != null && stopId > 0 ? stopId : null,
        ),
      ], nowMs: openedAt.millisecondsSinceEpoch),
      legacyAsOfMs: legacyAsOfMs,
    );
  }

  RouteUsageProfile recordSelection(DateTime selectedAt, {String? routeName}) {
    final nextSelectionTimestamps = <int>[
      ...selectionTimestampsWithin(now: selectedAt),
      selectedAt.millisecondsSinceEpoch,
    ]..sort();
    return RouteUsageProfile(
      provider: provider,
      routeKey: routeKey,
      pathId: pathId,
      routeName: routeName?.trim().isNotEmpty == true
          ? routeName!.trim()
          : this.routeName,
      totalOpens: totalOpens,
      lastOpenedAtMs: lastOpenedAtMs,
      hourlyOpens: hourlyOpens,
      selectionTimestampsMs: nextSelectionTimestamps,
      visits: visits,
      legacyAsOfMs: legacyAsOfMs,
    );
  }

  /// Forgets the taps, and which stop each visit was at: clearing selection
  /// history promises to clear stop usage too. When each visit was is kept,
  /// along with the open counts it stands for.
  RouteUsageProfile clearSelections() {
    return RouteUsageProfile(
      provider: provider,
      routeKey: routeKey,
      pathId: pathId,
      routeName: routeName,
      totalOpens: totalOpens,
      lastOpenedAtMs: lastOpenedAtMs,
      hourlyOpens: hourlyOpens,
      visits: [for (final visit in visits) RouteVisit(atMs: visit.atMs)],
      legacyAsOfMs: legacyAsOfMs,
    );
  }

  /// Removes selection and stop knowledge from data that existed when the
  /// rider cleared selection history, while retaining the visits themselves
  /// as route-open evidence. Data made afterwards still belongs to the new
  /// history.
  RouteUsageProfile clearStopUsageBefore(int clearedAtMs) {
    return RouteUsageProfile(
      provider: provider,
      routeKey: routeKey,
      pathId: pathId,
      routeName: routeName,
      totalOpens: totalOpens,
      lastOpenedAtMs: lastOpenedAtMs,
      hourlyOpens: hourlyOpens,
      selectionTimestampsMs: [
        for (final timestamp in selectionTimestampsMs)
          if (timestamp > clearedAtMs) timestamp,
      ],
      visits: [
        for (final visit in visits)
          RouteVisit(
            atMs: visit.atMs,
            stopId: visit.atMs > clearedAtMs ? visit.stopId : null,
          ),
      ],
      legacyAsOfMs: legacyAsOfMs,
    );
  }

  RouteUsageProfile pruneSelectionHistory({DateTime? now}) {
    return RouteUsageProfile(
      provider: provider,
      routeKey: routeKey,
      pathId: pathId,
      routeName: routeName,
      totalOpens: totalOpens,
      lastOpenedAtMs: lastOpenedAtMs,
      hourlyOpens: hourlyOpens,
      selectionTimestampsMs: selectionTimestampsWithin(now: now),
      visits: visits,
      legacyAsOfMs: legacyAsOfMs,
    );
  }

  static List<int> _decodeRecentSelectionTimestamps(Object? rawTimestamps) {
    if (rawTimestamps is! List) {
      return const <int>[];
    }
    final cutoffMs = DateTime.now()
        .subtract(selectionHistoryRetention)
        .millisecondsSinceEpoch;
    final timestamps =
        rawTimestamps
            .whereType<num>()
            .map((value) => value.toInt())
            .where((timestamp) => timestamp >= cutoffMs)
            .toList()
          ..sort();
    return timestamps;
  }
}

class SmartRouteSuggestion {
  const SmartRouteSuggestion({
    required this.profile,
    required this.score,
    required this.reason,
    this.detail,
    this.nearestStop,
    this.nearestPath,
    this.distanceMeters,
    this.favorite,
    this.favoriteStop,
    this.favoritePath,
    this.learnedStop,
  });

  final RouteUsageProfile profile;
  final double score;
  final String reason;
  final RouteDetailData? detail;
  final StopInfo? nearestStop;
  final PathInfo? nearestPath;

  /// Distance to the stop that is shown when it is not a favorite: the
  /// [learnedStop] if there is one, otherwise the [nearestStop].
  final double? distanceMeters;
  final FavoriteStop? favorite;
  final StopInfo? favoriteStop;
  final PathInfo? favoritePath;

  /// The stop this route is usually opened at around this time. Only set when
  /// it should be shown ahead of [nearestStop] — that is, when the rider is
  /// not already standing at some other stop of the route.
  final StopInfo? learnedStop;

  StopInfo? get recommendedStop => favoriteStop ?? learnedStop ?? nearestStop;
  PathInfo? get recommendedPath => favoritePath ?? nearestPath;
}

class RouteSummary {
  const RouteSummary({
    required this.sourceProvider,
    required this.hashMd5,
    required this.routeKey,
    required this.routeId,
    required this.routeName,
    required this.officialRouteName,
    required this.description,
    required this.category,
    required this.sequence,
    required this.rtrip,
    this.usesRouteIdAsName = false,
    this.routeNameEn,
    this.pathNameEn,
  });

  factory RouteSummary.fromMap(Map<String, Object?> map) {
    return RouteSummary(
      sourceProvider: map['provider'] as String? ?? '',
      hashMd5: map['hash_md5'] as String? ?? '',
      routeKey: (map['route_key'] as num?)?.toInt() ?? 0,
      routeId: map['route_id']?.toString() ?? '',
      routeName: map['route_name'] as String? ?? '',
      officialRouteName: map['official_route_name'] as String? ?? '',
      description: map['description'] as String? ?? '',
      category: map['category'] as String? ?? '',
      sequence: (map['sequence'] as num?)?.toInt() ?? 0,
      rtrip: (map['rtrip'] as num?)?.toInt() ?? 0,
      routeNameEn:
          normalizeTransitNamePart(map['route_name_en']) ??
          normalizeTransitNamePart(map['official_route_name']),
      pathNameEn: normalizeTransitNamePart(map['path_name_en']),
    );
  }

  final String sourceProvider;
  final String hashMd5;
  final int routeKey;
  final String routeId;
  final String routeName;
  final bool usesRouteIdAsName;
  final String officialRouteName;
  final String? routeNameEn;
  final String? pathNameEn;
  final String description;
  final String category;
  final int sequence;
  final int rtrip;

  /// Only names supplied by the provider participate in partial name matches.
  String get searchableRouteName {
    final name = routeName.trim();
    return usesRouteIdAsName || name.isEmpty ? officialRouteName.trim() : name;
  }

  TransitName get transitName =>
      TransitName(zh: routeName, en: routeNameEn, stableId: routeId);

  TransitName get transitPathName => TransitName(
    zh: description,
    en: pathNameEn,
    stableId: '$routeId:$sequence',
  );
}

class PathInfo {
  const PathInfo({
    required this.routeKey,
    required this.pathId,
    required this.name,
    this.nameEn,
  });

  factory PathInfo.fromMap(Map<String, Object?> map) {
    return PathInfo(
      routeKey: (map['route_key'] as num?)?.toInt() ?? 0,
      pathId: (map['path_id'] as num?)?.toInt() ?? 0,
      name: map['path_name'] as String? ?? '',
      nameEn: normalizeTransitNamePart(map['path_name_en']),
    );
  }

  final int routeKey;
  final int pathId;
  final String name;
  final String? nameEn;

  TransitName get transitName =>
      TransitName(zh: name, en: nameEn, stableId: '$routeKey:$pathId');
}

class RoutePathPoint {
  const RoutePathPoint({required this.lat, required this.lon});

  final double lat;
  final double lon;
}

class RouteRealtimeBus {
  const RouteRealtimeBus({
    required this.id,
    required this.routeId,
    required this.pathId,
    required this.lat,
    required this.lon,
    this.speedKph,
    this.azimuth,
    this.statusCode,
    this.updatedAt,
  });

  final String id;
  final String routeId;
  final int? pathId;
  final double lat;
  final double lon;
  final double? speedKph;
  final double? azimuth;
  final int? statusCode;
  final DateTime? updatedAt;
}

/// One vehicle in a whole-city snapshot.
///
/// [routeId] is null when the feed could not pin the bus to a single route:
/// some RouteUIDs cover a trunk plus its 區間 variants and nothing in a
/// position report says which one a bus is running. The bus is still shown and
/// still filterable; [routeUid] plus the snapshot's family entry supply the
/// name, the line to draw, and where 路線詳情 should go.
class CityBus {
  const CityBus({required this.bus, required this.routeUid, this.routeId});

  final RouteRealtimeBus bus;
  final String routeUid;
  final String? routeId;

  /// Everything the map treats as "the same route".
  String get groupKey => routeId ?? 'uid:$routeUid';

  /// Identity across refreshes. Qualified by route on purpose: one plate can
  /// appear under two routes in the same snapshot.
  String get stateKey => '$groupKey|${bus.id}';
}

/// A route the snapshot resolved exactly.
class CityBusRouteInfo {
  const CityBusRouteInfo({
    required this.routeId,
    required this.name,
    this.routeUid,
    this.nameEn,
  });

  final String routeId;
  final String name;
  final String? routeUid;
  final String? nameEn;

  TransitName get transitName =>
      TransitName(zh: name, en: nameEn, stableId: routeId);
}

/// A RouteUID whose buses could not be pinned to one variant.
///
/// [geometryRouteId] and [stopsRouteId] differ because the row that owns the
/// shape is often a leftover with no stops and no name.
class CityBusFamily {
  const CityBusFamily({
    required this.routeUid,
    required this.name,
    required this.routeIds,
    this.stopsRouteId,
    this.geometryRouteId,
    this.nameEn,
  });

  final String routeUid;
  final String name;
  final String? nameEn;
  final List<String> routeIds;
  final String? stopsRouteId;
  final String? geometryRouteId;

  /// True when the server had no readable name for any family member.
  bool get isBareCode => name == routeUid;

  TransitName get transitName =>
      TransitName(zh: name, en: nameEn, stableId: routeUid);
}

/// Every live bus in one city at one moment.
class CityBusSnapshot {
  const CityBusSnapshot({
    required this.provider,
    required this.buses,
    required this.routes,
    required this.families,
    required this.ttlSeconds,
    this.updatedAt,
    this.stale = false,
    this.truncated = false,
  });

  final BusProvider provider;
  final List<CityBus> buses;
  final Map<String, CityBusRouteInfo> routes;
  final Map<String, CityBusFamily> families;
  final int ttlSeconds;
  final DateTime? updatedAt;

  /// Served from cache after the upstream failed; positions may have aged.
  final bool stale;

  /// The upstream returned suspiciously few vehicles, so some may be missing.
  final bool truncated;

  String displayNameFor(CityBus bus) {
    final routeId = bus.routeId;
    if (routeId != null) {
      return routes[routeId]?.name ?? routeId;
    }
    return families[bus.routeUid]?.name ?? bus.routeUid;
  }

  TransitName transitNameFor(CityBus bus) {
    final routeId = bus.routeId;
    if (routeId != null) {
      return routes[routeId]?.transitName ??
          TransitName(zh: null, en: null, stableId: routeId);
    }
    return families[bus.routeUid]?.transitName ??
        TransitName(zh: null, en: null, stableId: bus.routeUid);
  }

  /// The route to open in 路線詳情 and load stops from, if there is one.
  String? detailRouteIdFor(CityBus bus) =>
      bus.routeId ?? families[bus.routeUid]?.stopsRouteId;

  /// The route to draw the line from, which may be a stop-less shape row.
  String? geometryRouteIdFor(CityBus bus) =>
      bus.routeId ?? families[bus.routeUid]?.geometryRouteId;

  /// True when this bus is only known at family level.
  bool isAmbiguous(CityBus bus) => bus.routeId == null;

  /// How many buses share a route with [bus] in this snapshot.
  int siblingCountFor(CityBus bus) =>
      buses.where((other) => other.groupKey == bus.groupKey).length;
}

class BusStatusDescriptor {
  const BusStatusDescriptor({
    required this.code,
    required this.label,
    required this.color,
  });

  final int? code;
  final String label;
  final Color color;
}

BusStatusDescriptor describeBusStatus(int? statusCode) {
  return switch (statusCode) {
    0 => const BusStatusDescriptor(
      code: 0,
      label: '正常',
      color: Color(0xFF2E7D32),
    ),
    1 => const BusStatusDescriptor(
      code: 1,
      label: '車禍',
      color: Color(0xFFC62828),
    ),
    2 => const BusStatusDescriptor(
      code: 2,
      label: '故障',
      color: Color(0xFFEF6C00),
    ),
    3 => const BusStatusDescriptor(
      code: 3,
      label: '塞車',
      color: Color(0xFFAD7B00),
    ),
    4 => const BusStatusDescriptor(
      code: 4,
      label: '緊急求援',
      color: Color(0xFFD81B60),
    ),
    5 => const BusStatusDescriptor(
      code: 5,
      label: '加油',
      color: Color(0xFF1565C0),
    ),
    90 => const BusStatusDescriptor(
      code: 90,
      label: '不明',
      color: Color(0xFF6D4C41),
    ),
    91 => const BusStatusDescriptor(
      code: 91,
      label: '去回不明',
      color: Color(0xFF455A64),
    ),
    98 => const BusStatusDescriptor(
      code: 98,
      label: '偏移路線',
      color: Color(0xFF8E24AA),
    ),
    99 => const BusStatusDescriptor(
      code: 99,
      label: '非營運狀態',
      color: Color(0xFF616161),
    ),
    100 => const BusStatusDescriptor(
      code: 100,
      label: '客滿',
      color: Color(0xFFE64A19),
    ),
    101 => const BusStatusDescriptor(
      code: 101,
      label: '包車出租',
      color: Color(0xFF00897B),
    ),
    255 || null => const BusStatusDescriptor(
      code: null,
      label: '未知',
      color: Color(0xFF78909C),
    ),
    _ => BusStatusDescriptor(
      code: statusCode,
      label: '未知($statusCode)',
      color: const Color(0xFF78909C),
    ),
  };
}

const String tdxBusDataSource = 'tdx';
const String backfillBusesDataSource = 'backfill_buses';

bool isBackfillBusSource(String? source) {
  return source?.trim().toLowerCase() == backfillBusesDataSource;
}

double busOfflineSeverity({
  String? source,
  DateTime? updatedAt,
  DateTime? now,
}) {
  return 0.0;
}

class BusVehicle {
  const BusVehicle({
    required this.id,
    required this.type,
    required this.note,
    required this.full,
    required this.carOnStop,
    this.electric = false,
    this.source = 'tdx',
  });

  final String id;
  final String type;
  final String note;
  final bool full;
  final bool carOnStop;
  final bool electric;
  final String source;
}

class StopEta {
  const StopEta({
    this.sec,
    this.msg,
    this.vehicleId,
    this.source = 'tdx',
    this.attribution,
    this.estimated = false,
    this.isArriving = false,
    this.etaReferenceAt,
    this.updatedAt,
    this.routeIds = const [],
  });

  final int? sec;
  final String? msg;
  final String? vehicleId;

  /// On a stop merged from the routes of a family: the routes that list this
  /// vehicle, more than one where they list it alike. What is said of the bus
  /// is as old as their observations.
  final List<String> routeIds;

  /// The feed flags this vehicle as arriving at the stop. Being listed for a
  /// stop is not that: every bus heading for it is listed, however far off.
  final bool isArriving;
  final String source;
  final String? attribution;
  final bool estimated;
  final String? etaReferenceAt;
  final String? updatedAt;
}

/// What one route of a family observed of a stop the family shares: its
/// estimate, whether it had a bus arriving, and the moment the backend worked
/// that out for.
///
/// A merged stop shows the soonest estimate of them all. That is a badge, not
/// an observation: the routes are observed at different moments, and one
/// route's estimate says nothing of another's bus.
class StopRouteObservation {
  const StopRouteObservation({
    required this.routeId,
    this.memberStop,
    this.sec,
    this.msg,
    this.isArriving = false,
    this.carOnStop = false,
    this.etaReferenceAt,
    this.etaReferenceIsReceipt = false,
    this.etaSnapshot = const EtaSnapshot(),
    this.updatedAt,
  });

  final String routeId;
  final int? sec;
  final String? msg;

  /// The original report, before a family merge combines vehicles and their
  /// clocks. Kept locally so a late handoff can drop an expired member even
  /// when it was the first of two routes reporting the same plate.
  final StopInfo? memberStop;

  /// That route's feed flags a vehicle as arriving at the stop.
  final bool isArriving;

  /// A vehicle on this route (not a sibling) is at the stop.
  final bool carOnStop;
  final String? etaReferenceAt;
  final bool etaReferenceIsReceipt;
  final EtaSnapshot etaSnapshot;
  final String? updatedAt;

  bool isStaleAt(DateTime now) =>
      etaSnapshot.state != EtaSnapshotState.normal ||
      _hasExpired(updatedAt, etaReferenceAt, now);

  /// Keep the screen countdown separate from the unmodified detector sample.
  int? displaySecondsAt(DateTime now) =>
      _effectiveEtaSeconds(sec, updatedAt, etaReferenceAt, now);

  /// As [stopRealtimeObservedAt] is for a stop.
  DateTime? observedAt({DateTime? now}) {
    final clock = now ?? DateTime.now();
    if (etaReferenceIsReceipt) {
      return _parseStopRealtimeUpdatedAt(updatedAt, clock);
    }
    return _parseStopRealtimeUpdatedAt(etaReferenceAt, clock) ??
        _parseStopRealtimeUpdatedAt(updatedAt, clock);
  }
}

enum EtaSnapshotState { normal, stale, untimed }

/// Provenance of the badge value, not of every vehicle serving this stop.
/// A route family may have several reports from different sources.
class EtaSnapshot {
  const EtaSnapshot({this.report, this.state = EtaSnapshotState.normal});

  final StopEta? report;
  final EtaSnapshotState state;

  EtaSnapshot asStale() =>
      EtaSnapshot(report: report, state: EtaSnapshotState.stale);
}

class StopInfo {
  const StopInfo({
    required this.routeKey,
    required this.pathId,
    required this.stopId,
    required this.stopName,
    required this.sequence,
    required this.lon,
    required this.lat,
    this.rawStopId,
    this.stopNameEn,
    this.sec,
    this.msg,
    this.t,
    this.etaReferenceAt,
    this.etaReferenceIsReceipt = false,
    this.etaSnapshot = const EtaSnapshot(),
    this.buses = const [],
    this.etas = const [],
    this.routeObservations = const [],
  });

  factory StopInfo.fromMap(Map<String, Object?> map) {
    return StopInfo(
      routeKey: (map['route_key'] as num?)?.toInt() ?? 0,
      pathId: (map['path_id'] as num?)?.toInt() ?? 0,
      stopId: (map['stop_id'] as num?)?.toInt() ?? 0,
      stopName: map['stop_name'] as String? ?? '',
      stopNameEn: normalizeTransitNamePart(map['stop_name_en']),
      sequence: (map['sequence'] as num?)?.toInt() ?? 0,
      lon: (map['lon'] as num?)?.toDouble() ?? 0,
      lat: (map['lat'] as num?)?.toDouble() ?? 0,
    );
  }

  final int routeKey;
  final int pathId;
  final int stopId;
  final String stopName;
  final String? stopNameEn;
  final int sequence;
  final double lon;
  final double lat;

  /// The original TDX stop ID string (e.g. "306232"), when available. Unlike
  /// [stopId] — which is a hashed int used for compositing/deduplication — this
  /// preserves the value the backend needs for the stop passby endpoint. Null
  /// for sources that do not carry it, including legacy persisted favorites.
  final String? rawStopId;

  final int? sec;
  final String? msg;
  final String? t;

  /// Time against which [sec] was calculated, distinct from source time [t].
  final String? etaReferenceAt;

  /// A local countdown anchor for legacy responses, not a feed timestamp.
  final bool etaReferenceIsReceipt;
  final EtaSnapshot etaSnapshot;
  final List<BusVehicle> buses;
  final List<StopEta> etas;

  /// For a stop merged from the routes of a family: what each of them
  /// observed. Empty for a stop of one route, whose own fields say it.
  final List<StopRouteObservation> routeObservations;

  TransitName get transitName => TransitName(
    zh: stopName,
    en: stopNameEn,
    stableId: rawStopId ?? stopId.toString(),
  );

  StopInfo copyWith({
    int? sec,
    String? msg,
    String? t,
    String? etaReferenceAt,
    bool? etaReferenceIsReceipt,
    EtaSnapshot? etaSnapshot,
    List<BusVehicle>? buses,
    List<StopEta>? etas,
    List<StopRouteObservation>? routeObservations,
  }) {
    return StopInfo(
      routeKey: routeKey,
      pathId: pathId,
      stopId: stopId,
      stopName: stopName,
      sequence: sequence,
      lon: lon,
      lat: lat,
      rawStopId: rawStopId,
      stopNameEn: stopNameEn,
      sec: sec ?? this.sec,
      msg: msg ?? this.msg,
      t: t ?? this.t,
      etaReferenceAt: etaReferenceAt ?? this.etaReferenceAt,
      etaReferenceIsReceipt:
          etaReferenceIsReceipt ?? this.etaReferenceIsReceipt,
      etaSnapshot: etaSnapshot ?? this.etaSnapshot,
      buses: buses ?? this.buses,
      etas: etas ?? this.etas,
      routeObservations: routeObservations ?? this.routeObservations,
    );
  }
}

enum RouteDetailPhase { stops, realtime, family }

/// A progressively loaded route. Only the stops phase is waiting for the
/// selected route's realtime request; supplementary family failures are local.
class RouteDetailUpdate {
  const RouteDetailUpdate({
    required this.detail,
    required this.phase,
    this.familyUnavailable = false,
  });

  final RouteDetailData detail;
  final RouteDetailPhase phase;
  final bool familyUnavailable;
  bool get isLoadingLive => phase == RouteDetailPhase.stops;
}

/// The HTTP request a realtime snapshot came from.
enum RealtimeFetchSource {
  /// The single-route realtime endpoint.
  route,

  /// The multi-route batch endpoint.
  batch,
}

/// How the caller received a realtime snapshot.
enum RealtimeFetchDelivery {
  /// The caller started the request and waited for it.
  network,

  /// The caller joined a request someone else had already started.
  shared,

  /// The snapshot was already cached, so the caller did not wait at all.
  cache,
}

/// Where the realtime data in a [RouteDetailData] came from and how long
/// its request took, so load timings compare against the right request.
class RealtimeFetch {
  const RealtimeFetch({
    required this.source,
    required this.delivery,
    required this.startedAt,
    required this.duration,
  });

  final RealtimeFetchSource source;
  final RealtimeFetchDelivery delivery;

  /// When the underlying HTTP request started.
  final DateTime startedAt;

  /// How long the request took, including decoding its body.
  final Duration duration;

  RealtimeFetch via(RealtimeFetchDelivery delivery) => RealtimeFetch(
    source: source,
    delivery: delivery,
    startedAt: startedAt,
    duration: duration,
  );
}

class RouteDetailData {
  const RouteDetailData({
    required this.route,
    required this.paths,
    required this.stopsByPath,
    required this.hasLiveData,
    this.familyRouteIds = const [],
    this.realtimeFetch,
  });

  final RouteSummary route;
  final List<PathInfo> paths;
  final Map<int, List<StopInfo>> stopsByPath;
  final bool hasLiveData;
  final List<String> familyRouteIds;

  /// The request behind this route's own realtime data; null when it has
  /// none or it was supplied from elsewhere.
  final RealtimeFetch? realtimeFetch;

  RouteDetailData withRealtimeFetch(RealtimeFetch? realtimeFetch) =>
      RouteDetailData(
        route: route,
        paths: paths,
        stopsByPath: stopsByPath,
        hasLiveData: hasLiveData,
        familyRouteIds: familyRouteIds,
        realtimeFetch: realtimeFetch,
      );
}

/// Whether a previous route detail can supply an ETA while a fresh request runs.
/// Do not present a partial old snapshot as current when one of its ETA stops
/// has already exceeded the realtime age limit.
bool hasFreshRouteEta(RouteDetailData detail, {DateTime? now}) {
  final clock = now ?? DateTime.now();
  var hasEta = false;
  for (final stops in detail.stopsByPath.values) {
    for (final stop in stops) {
      if (stop.sec == null && (stop.msg?.trim().isNotEmpty != true)) continue;
      final updatedAt = stopRealtimeUpdatedAt(stop, now: clock);
      if (updatedAt == null || isStopRealtimeStale(stop, now: clock)) {
        return false;
      }
      hasEta = true;
    }
  }
  return hasEta;
}

class StopRouteSearchResult {
  const StopRouteSearchResult({
    required this.route,
    required this.matchedStop,
    this.nearestStop,
    this.nearestDistanceMeters,
  });

  final RouteSummary route;
  final StopInfo matchedStop;
  final StopInfo? nearestStop;
  final double? nearestDistanceMeters;

  StopRouteSearchResult copyWith({
    RouteSummary? route,
    StopInfo? matchedStop,
    StopInfo? nearestStop,
    double? nearestDistanceMeters,
    bool clearNearestStop = false,
    bool clearNearestDistanceMeters = false,
  }) {
    return StopRouteSearchResult(
      route: route ?? this.route,
      matchedStop: matchedStop ?? this.matchedStop,
      nearestStop: clearNearestStop ? null : (nearestStop ?? this.nearestStop),
      nearestDistanceMeters: clearNearestDistanceMeters
          ? null
          : (nearestDistanceMeters ?? this.nearestDistanceMeters),
    );
  }
}

class StationPassbyData {
  const StationPassbyData({
    required this.provider,
    required this.stationId,
    required this.stationName,
    required this.lat,
    required this.lon,
    required this.sides,
    this.stationNameEn,
  });

  final BusProvider provider;
  final String stationId;
  final String stationName;
  final String? stationNameEn;
  final double lat;
  final double lon;
  final List<StationSideData> sides;

  TransitName get transitName =>
      TransitName(zh: stationName, en: stationNameEn, stableId: stationId);

  Iterable<StationRouteArrival> get routes =>
      sides.expand((side) => side.routes);

  StationRouteArrival? get nextArrival {
    StationRouteArrival? best;
    for (final arrival in routes) {
      final seconds = effectiveStopEtaSeconds(arrival.result.matchedStop);
      if (seconds == null || seconds < 0) {
        continue;
      }
      final bestSeconds = best == null
          ? null
          : effectiveStopEtaSeconds(best.result.matchedStop);
      if (bestSeconds == null || seconds < bestSeconds) {
        best = arrival;
      }
    }
    return best;
  }
}

class StationSideData {
  const StationSideData({
    required this.sideId,
    required this.label,
    required this.stopUid,
    required this.rawStopId,
    required this.lat,
    required this.lon,
    required this.routes,
    this.direction,
  });

  final String sideId;
  final String label;
  final String? direction;
  final String stopUid;
  final String rawStopId;
  final double lat;
  final double lon;
  final List<StationRouteArrival> routes;
}

class StationRouteArrival {
  const StationRouteArrival({required this.sideLabel, required this.result});

  final String sideLabel;
  final StopRouteSearchResult result;
}

class NearbyStopResult {
  const NearbyStopResult({
    required this.route,
    required this.stop,
    required this.distanceMeters,
  });

  final RouteSummary route;
  final StopInfo stop;
  final double distanceMeters;
}

class FavoriteResolvedItem {
  const FavoriteResolvedItem({
    required this.reference,
    required this.route,
    required this.stop,
  });

  final FavoriteStop reference;
  final RouteSummary route;
  final StopInfo stop;
}

class EtaPresentation {
  const EtaPresentation({
    required this.text,
    required this.backgroundColor,
    required this.foregroundColor,
  });

  final String text;
  final Color backgroundColor;
  final Color foregroundColor;
}

String formatEtaBadgeText(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty || trimmed.contains('\n')) {
    return trimmed;
  }

  if (trimmed.contains(':')) {
    return trimmed;
  }

  if (trimmed.length == 4) {
    return '${trimmed.substring(0, 2)}\n${trimmed.substring(2)}';
  }

  if (trimmed.length == 5) {
    return '${trimmed.substring(0, 2)}\n${trimmed.substring(2)}';
  }

  if (trimmed.length == 6) {
    return '${trimmed.substring(0, 3)}\n${trimmed.substring(3)}';
  }

  return trimmed;
}

DateTime? _parseStopRealtimeUpdatedAt(String? value, DateTime now) {
  final text = value?.trim();
  if (text == null || text.isEmpty) {
    return null;
  }

  final numericValue = int.tryParse(text);
  DateTime? parsed;
  if (numericValue != null) {
    // Reject out-of-range epoch values rather than throwing during parsing.
    if (numericValue > 8640000000000000) return null;
    if (numericValue > 1000000000000) {
      parsed = DateTime.fromMillisecondsSinceEpoch(
        numericValue,
        isUtc: true,
      ).toLocal();
    } else if (numericValue > 1000000000) {
      parsed = DateTime.fromMillisecondsSinceEpoch(
        numericValue * 1000,
        isUtc: true,
      ).toLocal();
    }
  }

  parsed ??= DateTime.tryParse(text)?.toLocal();
  if (parsed == null || parsed.isAfter(now.add(const Duration(seconds: 15)))) {
    return null;
  }
  return parsed;
}

String? normalizeBusVehicleId(String? vehicleId) {
  final cleaned = vehicleId?.trim().replaceAll(' ', '') ?? '';
  if (cleaned.isEmpty) {
    return null;
  }
  return cleaned.toUpperCase();
}

StopEta? stopEtaForVehicle(StopInfo stop, String? vehicleId) {
  final normalizedVehicleId = normalizeBusVehicleId(vehicleId);
  if (normalizedVehicleId == null) {
    return null;
  }

  for (final eta in stop.etas) {
    if (normalizeBusVehicleId(eta.vehicleId) == normalizedVehicleId) {
      return eta;
    }
  }
  return null;
}

bool hasSyntheticVehicleEta(StopInfo stop, String? vehicleId) {
  final eta = stopEtaForVehicle(stop, vehicleId);
  if (eta == null) {
    return false;
  }
  return eta.estimated || isBackfillBusSource(eta.source);
}

const maxRealtimeStopAge = Duration(seconds: 90);

/// Prefer the source observation over the ETA calculation time, both for
/// a station result and for an incoming route snapshot.
DateTime? realtimeSourceTime({
  String? updatedAt,
  String? etaReferenceAt,
  DateTime? now,
}) {
  final clock = now ?? DateTime.now();
  return _parseStopRealtimeUpdatedAt(updatedAt, clock) ??
      _parseStopRealtimeUpdatedAt(etaReferenceAt, clock);
}

DateTime? stopRealtimeUpdatedAt(StopInfo stop, {DateTime? now}) =>
    realtimeSourceTime(
      updatedAt: stop.t,
      etaReferenceAt: stop.etaReferenceAt,
      now: now,
    );

/// When the backend made the observation [stop]'s live data is from: the
/// moment its estimates were worked out for, else the source's own timestamp.
///
/// A stop keeps its last live data while realtime is unavailable, and a
/// placeholder has none, so this — not the moment the data is looked at —
/// is what tells a new observation from the old one shown again.
///
/// With [requireSource], a local receipt alone cannot establish freshness.
DateTime? stopRealtimeObservedAt(
  StopInfo stop, {
  DateTime? now,
  bool requireSource = false,
}) {
  final clock = now ?? DateTime.now();
  // Receiving the same legacy snapshot again is not a new observation.
  if (stop.etaReferenceIsReceipt && (requireSource || stop.t != null)) {
    return _parseStopRealtimeUpdatedAt(stop.t, clock);
  }
  return _parseStopRealtimeUpdatedAt(stop.etaReferenceAt, clock) ??
      _parseStopRealtimeUpdatedAt(stop.t, clock);
}

bool isStopRealtimeStale(StopInfo stop, {DateTime? now}) {
  // A failed refresh can make even a seconds-old response unfit for advice.
  if (stop.etaSnapshot.state != EtaSnapshotState.normal) return true;
  final clock = now ?? DateTime.now();
  return _hasExpired(stop.t, stop.etaReferenceAt, clock);
}

bool _hasExpired(String? source, String? reference, DateTime now) {
  final cutoff = now.subtract(maxRealtimeStopAge);
  return _parseStopRealtimeUpdatedAt(source, now)?.isBefore(cutoff) == true ||
      _parseStopRealtimeUpdatedAt(reference, now)?.isBefore(cutoff) == true;
}

int? _effectiveEtaSeconds(
  int? seconds,
  String? updatedAtText,
  String? referenceAtText,
  DateTime now,
) {
  if (_hasExpired(updatedAtText, referenceAtText, now)) return null;
  if (seconds == null || seconds <= 0) {
    return seconds;
  }

  final updatedAt =
      _parseStopRealtimeUpdatedAt(referenceAtText, now) ??
      _parseStopRealtimeUpdatedAt(updatedAtText, now);
  if (updatedAt == null) {
    return seconds;
  }

  final elapsedSeconds = now.difference(updatedAt).inSeconds;
  if (elapsedSeconds <= 0) {
    return seconds;
  }

  return math.max(0, seconds - elapsedSeconds);
}

int? effectiveStopEtaSeconds(StopInfo stop, {DateTime? now}) {
  if (stop.etaSnapshot.state != EtaSnapshotState.normal) return null;
  return _effectiveEtaSeconds(
    stop.sec,
    stop.t,
    stop.etaReferenceAt,
    now ?? DateTime.now(),
  );
}

int? effectiveStopEtaSecondsForVehicle(
  StopInfo stop,
  String? vehicleId, {
  DateTime? now,
}) {
  if (stop.etaSnapshot.state != EtaSnapshotState.normal) return null;
  final eta = stopEtaForVehicle(stop, vehicleId);
  if (eta == null) {
    return effectiveStopEtaSeconds(stop, now: now);
  }
  return effectiveStopEtaSecondsForReport(stop, eta, now: now);
}

/// Count down this specific report, not the first one with the same plate.
/// One feed can supply both an estimate and a live observation for a bus.
int? effectiveStopEtaSecondsForReport(
  StopInfo stop,
  StopEta eta, {
  DateTime? now,
  bool includeArrivals = false,
}) {
  if (stop.etaSnapshot.state != EtaSnapshotState.normal) return null;
  return _effectiveEtaSeconds(
    eta.sec ?? (includeArrivals && eta.isArriving ? 0 : null),
    eta.updatedAt ?? stop.t,
    eta.etaReferenceAt ?? stop.etaReferenceAt,
    now ?? DateTime.now(),
  );
}

String? effectiveStopEtaMessageForVehicle(
  StopInfo stop,
  String? vehicleId, {
  DateTime? now,
}) {
  final clock = now ?? DateTime.now();
  if (isStopRealtimeStale(stop, now: clock)) return null;
  final eta = stopEtaForVehicle(stop, vehicleId);
  if (eta != null && _hasExpired(eta.updatedAt, eta.etaReferenceAt, clock)) {
    return null;
  }
  final etaMessage = eta?.msg?.trim();
  if (etaMessage != null && etaMessage.isNotEmpty) {
    return etaMessage;
  }
  return stop.msg;
}

EtaPresentation buildEtaPresentation(
  StopInfo stop, {
  DateTime? now,
  required bool alwaysShowSeconds,
  String staleText = '資料已過期',
  String untimedText = '時間不明',
  Brightness brightness = Brightness.light,
  ColorScheme? colorScheme,
  String arrivingText = '進站中',
  String Function(int seconds)? secondsText,
  String Function(int minutes)? minutesText,
  String Function(int minutes, int seconds)? minutesSecondsText,
}) {
  final isDark = brightness == Brightness.dark;
  final cs = colorScheme;
  if (isStopRealtimeStale(stop, now: now)) {
    return EtaPresentation(
      text: stop.etaSnapshot.state == EtaSnapshotState.untimed
          ? untimedText
          : staleText,
      backgroundColor: cs?.surfaceContainerHighest ?? const Color(0xFF364152),
      foregroundColor: cs?.onSurfaceVariant ?? const Color(0xFFD8E2F1),
    );
  }
  final message = stop.msg?.trim() ?? '';
  if (message.isNotEmpty) {
    return EtaPresentation(
      text: formatEtaBadgeText(message),
      backgroundColor:
          cs?.primaryContainer ??
          (isDark ? const Color(0xFF16383D) : Colors.teal.shade50),
      foregroundColor:
          cs?.onPrimaryContainer ??
          (isDark ? const Color(0xFFBEECEF) : Colors.teal.shade900),
    );
  }

  final seconds = effectiveStopEtaSeconds(stop, now: now);
  if (seconds == null) {
    return EtaPresentation(
      text: '--',
      backgroundColor: cs?.surfaceContainerHighest ?? const Color(0xFF364152),
      foregroundColor: cs?.onSurfaceVariant ?? const Color(0xFFD8E2F1),
    );
  }

  if (seconds <= 0) {
    return EtaPresentation(
      text: arrivingText,
      backgroundColor: const Color(0xFF8B1A1A),
      foregroundColor: Colors.white,
    );
  }

  if (seconds < 60) {
    return EtaPresentation(
      text: secondsText?.call(seconds) ?? '$seconds秒',
      backgroundColor: Colors.red.shade600,
      foregroundColor: Colors.white,
    );
  }

  final minutes = seconds ~/ 60;
  final leftoverSeconds = seconds % 60;
  final urgent = minutes < 3;

  return EtaPresentation(
    text: alwaysShowSeconds
        ? minutesSecondsText?.call(minutes, leftoverSeconds) ??
              '$minutes分\n$leftoverSeconds秒'
        : minutesText?.call(minutes) ?? '$minutes分',
    backgroundColor: urgent
        ? Colors.orange.shade700
        : cs?.primaryContainer ??
              (isDark ? const Color(0xFF233A41) : const Color(0xFFE2F4F1)),
    foregroundColor: urgent
        ? Colors.white
        : (cs?.onPrimaryContainer ??
              (isDark ? const Color(0xFFD7F1F3) : const Color(0xFF0D4E57))),
  );
}

bool hasRealtimeStopData(StopInfo stop) {
  return stop.sec != null ||
      (stop.msg?.trim().isNotEmpty ?? false) ||
      (stop.t?.trim().isNotEmpty ?? false) ||
      stop.buses.isNotEmpty ||
      stop.etas.isNotEmpty;
}

String formatDistance(double meters) {
  if (meters < 1000) {
    return '${meters.round()}m';
  }

  return '${(meters / 1000).toStringAsFixed(1)}km';
}

double _distanceMeters(double lat1, double lon1, double lat2, double lon2) {
  const earthRadiusKm = 6378.137;
  final dLat = _degreesToRadians(lat2 - lat1);
  final dLon = _degreesToRadians(lon2 - lon1);
  final a =
      math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(_degreesToRadians(lat1)) *
          math.cos(_degreesToRadians(lat2)) *
          math.sin(dLon / 2) *
          math.sin(dLon / 2);
  final c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  return earthRadiusKm * c * 1000;
}

double _degreesToRadians(double degree) => degree * math.pi / 180;

class RouteAlert {
  const RouteAlert({
    required this.alertId,
    required this.title,
    required this.description,
    required this.status,
    required this.cause,
    required this.effect,
    required this.direction,
    required this.scope,
    required this.stopIds,
    required this.startTime,
    required this.endTime,
    required this.publishTime,
    required this.updatedTime,
    this.source,
    this.sourceUrl,
  });

  factory RouteAlert.fromJson(Map<String, dynamic> json) {
    final rawSource = json['source'];
    final source = rawSource is Map
        ? _firstString(rawSource, const ['name', 'title', 'label'])
        : _firstString(json, const ['source', 'source_name', 'provider']);
    final sourceUrl = rawSource is Map
        ? _firstString(rawSource, const ['url', 'uri', 'link'])
        : _firstString(json, const [
                'source_url',
                'official_url',
                'info_url',
                'url',
              ]) ??
              (source != null && Uri.tryParse(source)?.hasScheme == true
                  ? source
                  : null);
    return RouteAlert(
      alertId: json['alert_id']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      description: json['description']?.toString() ?? '',
      status: _intValue(json['status']),
      cause: _intValue(json['cause']),
      effect: _intValue(json['effect']),
      direction: _intValue(json['direction']),
      scope: _scopeString(json['scope']),
      stopIds:
          (json['stop_ids'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const <String>[],
      startTime: _intValue(json['start_time']),
      endTime: _intValue(json['end_time']),
      publishTime: _intValue(json['publish_time']),
      updatedTime: _intValue(json['updated_time']),
      source: source,
      sourceUrl: sourceUrl,
    );
  }

  static String? _firstString(Map<dynamic, dynamic> json, List<String> keys) {
    for (final key in keys) {
      final value = json[key]?.toString().trim();
      if (value != null && value.isNotEmpty) {
        return value;
      }
    }
    return null;
  }

  static int? _intValue(Object? value) {
    if (value is num) {
      return value.toInt();
    }
    return int.tryParse(value?.toString().trim() ?? '');
  }

  static String? _scopeString(Object? value) {
    if (value is List) {
      final values = value
          .map((item) => item.toString().trim())
          .where((item) => item.isNotEmpty)
          .toList();
      return values.isEmpty ? null : values.join('、');
    }
    final text = value?.toString().trim();
    return text == null || text.isEmpty ? null : text;
  }

  final String alertId;
  final String title;
  final String description;
  final int? status;
  final int? cause;
  final int? effect;
  final int? direction;
  final String? scope;
  final List<String> stopIds;
  final int? startTime;
  final int? endTime;
  final int? publishTime;
  final int? updatedTime;
  final String? source;
  final String? sourceUrl;

  String get statusText => switch (status) {
    0 => '全部營運停止',
    1 => '全部營運正常',
    2 => '有異常狀況',
    _ => '未知',
  };

  Color get statusColor => switch (status) {
    0 => const Color(0xFFD32F2F),
    1 => const Color(0xFF388E3C),
    2 => const Color(0xFFF57C00),
    _ => const Color(0xFF757575),
  };

  String get causeText => switch (cause) {
    1 => '事故',
    2 => '維護檢修',
    3 => '技術問題',
    4 => '施工',
    5 => '醫療緊急狀況',
    6 => '氣候',
    7 => '示威遊行',
    8 => '政治活動/維安',
    9 => '假日/節慶',
    10 => '罷工',
    11 => '活動',
    254 => '其他',
    _ => '',
  };

  String get effectText => switch (effect) {
    1 => '車輛改道/站牌不停靠',
    2 => '班次增加',
    3 => '班次減少',
    4 => '班次取消',
    5 => '班次改變',
    6 => '站點異動',
    7 => '重大延遲',
    254 => '其他影響',
    _ => '',
  };

  bool get isNegative =>
      status == 0 ||
      status == 2 ||
      effect == 1 ||
      effect == 3 ||
      effect == 4 ||
      effect == 7;
}

class ReadRouteAlert {
  const ReadRouteAlert({required this.routeId, required this.alertId});

  factory ReadRouteAlert.fromJson(Map<String, dynamic> json) {
    return ReadRouteAlert(
      routeId: json['routeid']?.toString().trim() ?? '',
      alertId: json['alertid']?.toString().trim() ?? '',
    );
  }

  final String routeId;
  final String alertId;

  Map<String, dynamic> toJson() {
    return {'routeid': routeId, 'alertid': alertId};
  }

  @override
  bool operator ==(Object other) {
    return other is ReadRouteAlert &&
        other.routeId == routeId &&
        other.alertId == alertId;
  }

  @override
  int get hashCode => Object.hash(routeId, alertId);
}

class RouteOperator {
  final String operatorId;
  final String name;
  final String? nameEn;
  final String? code;
  final String? phone;
  final String? email;
  final String? url;

  const RouteOperator({
    required this.operatorId,
    required this.name,
    this.nameEn,
    this.code,
    this.phone,
    this.email,
    this.url,
  });

  factory RouteOperator.fromJson(Map<String, dynamic> json) => RouteOperator(
    operatorId: json['operator_id'] as String? ?? '',
    name: json['name'] as String? ?? '',
    nameEn: json['name_en'] as String?,
    code: json['code'] as String?,
    phone: json['phone'] as String?,
    email: json['email'] as String?,
    url: json['url'] as String?,
  );
}

class RouteScheduleEntry {
  final String subrouteUid;
  final int direction;
  final String kind; // 'frequency' or 'timetable'
  final int seq;
  final Map<String, dynamic> serviceDays;
  final Map<String, dynamic> payload;

  const RouteScheduleEntry({
    required this.subrouteUid,
    required this.direction,
    required this.kind,
    required this.seq,
    required this.serviceDays,
    required this.payload,
  });

  factory RouteScheduleEntry.fromJson(Map<String, dynamic> json) =>
      RouteScheduleEntry(
        subrouteUid: json['subroute_uid'] as String? ?? '',
        direction: json['direction'] as int? ?? 0,
        kind: json['kind'] as String? ?? '',
        seq: json['seq'] as int? ?? 0,
        serviceDays: json['service_days'] as Map<String, dynamic>? ?? {},
        payload: json['payload'] as Map<String, dynamic>? ?? {},
      );

  bool get isFrequency => kind == 'frequency';

  String get serviceDaysSummary {
    final days = <String>[];
    if (serviceDays['mon'] == 1) days.add('一');
    if (serviceDays['tue'] == 1) days.add('二');
    if (serviceDays['wed'] == 1) days.add('三');
    if (serviceDays['thu'] == 1) days.add('四');
    if (serviceDays['fri'] == 1) days.add('五');
    if (serviceDays['sat'] == 1) days.add('六');
    if (serviceDays['sun'] == 1) days.add('日');
    if (serviceDays['holiday'] == 1) days.add('假');
    if (days.isEmpty) return '無';
    return days.join('、');
  }

  String get displayText {
    if (isFrequency) {
      final start = payload['start'] ?? '';
      final end = payload['end'] ?? '';
      final minH = payload['min_headway'];
      final maxH = payload['max_headway'];
      if (minH == maxH) {
        return '$start - $end 每$minH分';
      }
      return '$start - $end 每$minH-$maxH分';
    }
    final tripId = payload['trip_id'] ?? '';
    final stops = payload['stop_times'] as List<dynamic>? ?? [];
    if (stops.isNotEmpty) {
      final first = stops.first as Map<String, dynamic>;
      return '${first['departure'] ?? ''} (班次$tripId)';
    }
    return '班次$tripId';
  }
}

/// A Taichung city-bus departure that is present in the base timetable but
/// absent from the selected day's timetable.
class CancelledDeparture {
  const CancelledDeparture({
    required this.direction,
    required this.departureTime,
  });

  /// Taichung city-bus direction: 1 for outbound and 2 for return.
  final int direction;

  /// The scheduled time at the route's origin, normalized to HH:MM.
  final String departureTime;
}
