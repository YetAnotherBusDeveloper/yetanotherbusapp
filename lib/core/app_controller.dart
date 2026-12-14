import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:geolocator/geolocator.dart';
import 'package:url_launcher/url_launcher.dart';

import 'android_home_integration.dart';
import 'announcement_models.dart';
import 'announcement_reaction_service.dart';
import 'announcement_service.dart';
import 'account_sync_models.dart';
import 'account_sync_service.dart';
import 'android_trip_monitor.dart';
import 'app_analytics.dart';
import 'app_build_info.dart';
import 'app_launch_service.dart';
import 'app_update_installer.dart';
import 'app_update_service.dart';
import 'auth_service.dart';
import 'auth_token_store.dart';
import 'background_image_store.dart';
import 'build_profile.dart';
import 'bus_repository.dart';
import 'desktop_discord_presence_service.dart';
import 'friendly_error.dart';
import 'haptic_feedback_service.dart';
import 'ios_widget_integration.dart';
import 'live_activity_service.dart';
import 'models.dart';
import 'smart_route_plan.dart';
import 'smart_route_service.dart';
import 'storage_service.dart';
import 'transit_repository.dart';
import 'wear_os_integration.dart';

/// Thrown when the total number of favorite items across all groups
/// has reached the maximum allowed limit.
class FavoriteGroupFullException implements Exception {
  final String groupName;
  final int maxStops;
  FavoriteGroupFullException(this.groupName, this.maxStops);

  @override
  String toString() =>
      'FavoriteGroupFullException: already have $maxStops favorite items total';
}

class FavoriteGroupTypeMismatchException implements Exception {
  const FavoriteGroupTypeMismatchException(this.groupName, this.itemType);

  final String groupName;
  final FavoriteItemType itemType;

  @override
  String toString() => '群組「$groupName」不接受 ${itemType.name} 收藏。';
}

enum AppLocalData {
  account,
  favorites,
  routeHistory,
  smartUsage,
  announcements,
}

class AppController extends ChangeNotifier {
  AppController({
    required this.repository,
    required this.storage,
    required this.analytics,
    required this.buildInfo,
    required this.appUpdateService,
    required this.appUpdateInstaller,
    required this.authService,
    required this.accountSyncService,
    AnnouncementService? announcementService,
    AnnouncementReactionService? announcementReactionService,
    BackgroundImageStore? backgroundImageStore,
  }) : announcementService = announcementService ?? AnnouncementService(),
       announcementReactionService =
           announcementReactionService ?? AnnouncementReactionService(),
       _backgroundImageStore = backgroundImageStore ?? BackgroundImageStore() {
    _lastRootSettings = _RootSettings.from(_settings);
  }

  static const defaultFavoriteGroupName = '收藏';
  static const autoFavoriteGroupName = '常用';
  static const _autoFavoriteStopVisitThreshold = 3;
  static const _autoDestinationChoiceThreshold = 3;
  static const Duration _accountSyncDebounce = Duration(seconds: 3);
  static const Duration _foregroundAccountSyncCooldown = Duration(minutes: 1);

  final BusRepository repository;
  final StorageService storage;
  final AppAnalytics analytics;
  final AppBuildInfo buildInfo;
  final AppUpdateService appUpdateService;
  final AppUpdateInstaller appUpdateInstaller;
  final AuthService authService;
  final AccountSyncService accountSyncService;
  final AnnouncementService announcementService;
  final AnnouncementReactionService announcementReactionService;
  final BackgroundImageStore _backgroundImageStore;
  Future<void> _backgroundImageOperation = Future<void>.value();
  Future<void> _favoriteEdit = Future<void>.value();

  AppSettings _settings = AppSettings.defaults();
  Future<void>? _settingsWrite;
  final _pendingFeatures = <AppFeature, Object>{};
  final _failedFeatures = <AppFeature, bool>{};
  AuthSession? _authSession;
  AuthAccount? _authAccount;
  AccountSyncLocalState _accountSyncLocalState = AccountSyncLocalState.empty();
  AccountSyncSummary? _accountSyncSummary;
  AnnouncementLocalState _announcementLocalState =
      AnnouncementLocalState.empty();
  List<AppAnnouncement> _announcements = const [];
  List<SearchHistoryEntry> _history = const [];
  Map<String, List<FavoriteItem>> _favoriteGroups = const {};
  Map<String, FavoriteGroupKind> _favoriteGroupKinds = const {};
  List<RouteUsageProfile> _routeUsageProfiles = const [];
  List<FavoriteUsageProfile> _favoriteUsageProfiles = const [];
  List<FavoriteUsageProfile> _stopVisitProfiles = const [];
  List<DestinationChoiceProfile> _destinationChoiceProfiles = const [];
  int? _selectionHistoryClearedAtMs;
  int? _settingsLastModifiedAtMs;
  int? _favoriteGroupsLastModifiedAtMs;
  bool _initialized = false;
  Map<BusProvider, bool> _databaseReadyByProvider = {
    for (final provider in BusProvider.values) provider: false,
  };
  bool _checkingDatabase = false;
  bool _downloadingDatabase = false;
  bool _checkingAppUpdate = false;
  bool _authBusy = false;
  bool _authAccountLoading = false;
  bool _accountSyncBusy = false;
  bool _announcementsLoading = false;
  bool _startupAppUpdateChecked = false;
  bool _startupDatabaseUpdateChecked = false;
  AppUpdateCheckResult? _lastAppUpdateResult;
  Map<BusProvider, int> _pendingDatabaseUpdates = const {};
  String? _announcementsError;
  String? _accountSyncError;
  Timer? _scheduledAccountSyncTimer;
  int? _lastForegroundAccountSyncAtMs;
  String? _lastWearSmartSignature;
  int _lastWearSmartPushAtMs = 0;
  StreamSubscription<Map<String, Object?>>? _wearEventSubscription;
  final ValueNotifier<int> _rootRevision = ValueNotifier<int>(0);
  late _RootSettings _lastRootSettings;
  bool _postFrameInitializationStarted = false;
  bool _disposed = false;
  Future<void>? _bootstrapFuture;
  Future<void>? _backgroundNormalizationFuture;
  final Set<AppLocalData> _readyLocalData = {};
  final Map<AppLocalData, Future<void>> _localDataLoads = {};
  final Map<AppLocalData, Object> _localDataErrors = {};
  bool _pendingChangeDrivenAccountSync = false;
  int _recommendationRevision = 0;
  String? _cachedSmartRouteSignature;

  /// Route ids already looked up for the reminder plan, by provider and
  /// route key. They do not change, so one lookup per route is enough.
  final Map<String, String> _smartRouteIds = <String, String>{};

  /// The reminder plan being rebuilt, if one is, and whether what it is
  /// built from has changed since that rebuild began.
  Future<void>? _smartRoutePlanSync;
  bool _smartRoutePlanStale = false;
  Object? _lastRecommendationRoutes;
  Object? _lastRecommendationFavorites;
  Object? _lastRecommendationUsage;
  final Map<BusProvider, Future<void>> _databaseStateLoads = {};
  final Set<BusProvider> _knownDatabaseStates = {};

  bool get favoritesReady => isLocalDataReady(AppLocalData.favorites);
  bool get routeHistoryReady => isLocalDataReady(AppLocalData.routeHistory);
  bool get accountReady => isLocalDataReady(AppLocalData.account);
  bool get recommendationDataReady =>
      favoritesReady &&
      routeHistoryReady &&
      isLocalDataReady(AppLocalData.smartUsage);
  int get recommendationRevision => _recommendationRevision;
  bool isLocalDataReady(AppLocalData domain) =>
      _readyLocalData.contains(domain);
  Object? localDataError(AppLocalData domain) => _localDataErrors[domain];
  bool isDatabaseStateKnown(BusProvider provider) =>
      _knownDatabaseStates.contains(provider);

  AppSettings get settings => _settings;
  ValueListenable<int> get rootRevision => _rootRevision;
  AuthSession? get authSession => _authSession;
  AuthAccount? get authAccount => _authAccount;
  AccountSyncSummary? get accountSyncSummary => _accountSyncSummary;
  bool get isAuthenticated => _authSession?.isAuthenticated ?? false;
  List<AppAnnouncement> get announcements => List.unmodifiable(_announcements);
  List<SearchHistoryEntry> get history => List.unmodifiable(_history);
  Map<String, List<FavoriteItem>> get favoriteGroups =>
      Map.unmodifiable(_favoriteGroups);
  Map<String, FavoriteGroupKind> get favoriteGroupKinds =>
      Map.unmodifiable(_favoriteGroupKinds);
  FavoriteGroupKind favoriteGroupKind(String groupName) =>
      _favoriteGroupKinds[groupName] ?? FavoriteGroupKind.boarding;
  List<String> get favoriteGroupNames => _favoriteGroups.keys.toList();
  List<RouteUsageProfile> get routeUsageProfiles =>
      List.unmodifiable(_routeUsageProfiles);
  List<DestinationChoiceProfile> get destinationChoiceProfiles =>
      List.unmodifiable(_destinationChoiceProfiles);
  int get recordedRouteSelections => _routeUsageProfiles.fold(
    0,
    (total, entry) => total + entry.totalSelections,
  );
  String get smartRouteSignature =>
      _cachedSmartRouteSignature ??= _routeUsageProfiles
          .map(
            (entry) =>
                '${entry.provider.name}:'
                '${entry.routeKey}:'
                '${entry.pathId}:'
                '${entry.totalOpens}:'
                '${entry.lastOpenedAtMs}:'
                '${entry.totalSelections}:'
                '${entry.lastSelectedAtMs}',
          )
          .followedBy(
            _favoriteUsageProfiles.map(
              (entry) =>
                  '${entry.provider.name}:'
                  '${entry.routeKey}:'
                  '${entry.pathId}:'
                  '${entry.stopId}:'
                  '${entry.totalSelectionsAt()}:'
                  '${entry.lastSelectedAtMsAt()}',
            ),
          )
          .followedBy(
            _favoriteGroups.entries.expand(
              (entry) => entry.value.map(
                (favorite) => '${entry.key}:${jsonEncode(favorite.toJson())}',
              ),
            ),
          )
          .join('|');
  bool get initialized => _initialized;
  bool get databaseReady => isDatabaseReady(_settings.provider);
  List<BusProvider> get selectedProviders =>
      List.unmodifiable(_settings.selectedProviders);
  List<BusProvider> get downloadedProviders => downloadableBusProviders()
      .where((provider) => _databaseReadyByProvider[provider] ?? false)
      .toList();
  List<BusProvider> get searchProviders {
    if (kIsWeb) {
      return List.unmodifiable(BusProvider.values);
    }
    final ordered = <BusProvider>[];
    final currentProvider = _settings.provider.supportsLocalDatabase
        ? _settings.provider
        : null;
    if (currentProvider != null) {
      ordered.add(currentProvider);
    }
    ordered.add(BusProvider.inter);
    for (final provider in _settings.selectedProviders) {
      if (!provider.supportsLocalDatabase || provider == currentProvider) {
        continue;
      }
      ordered.add(provider);
    }
    return List.unmodifiable(ordered);
  }

  bool get checkingDatabase => _checkingDatabase;
  bool get downloadingDatabase => _downloadingDatabase;
  bool get needsOnboarding => !_settings.hasCompletedOnboarding;
  bool get checkingAppUpdate => _checkingAppUpdate;
  bool get authBusy => _authBusy;
  bool get authAccountLoading => _authAccountLoading;
  bool get accountSyncBusy => _accountSyncBusy;
  bool get announcementsLoading => _announcementsLoading;
  AppUpdateCheckResult? get lastAppUpdateResult => _lastAppUpdateResult;
  Map<BusProvider, int> get pendingDatabaseUpdates =>
      Map.unmodifiable(_pendingDatabaseUpdates);
  bool get hasPendingDatabaseUpdates => _pendingDatabaseUpdates.isNotEmpty;
  String? get announcementsError => _announcementsError;
  String? get accountSyncError => _accountSyncError;
  bool get accountSyncEnabled => _accountSyncLocalState.syncEnabled == true;
  bool get routeHistorySyncEnabled =>
      _accountSyncLocalState.routeHistorySyncEnabled;
  bool get routeHistoryDeletionPending =>
      _accountSyncLocalState.routeHistoryDeletionPending;
  bool get shouldPromptToEnableAccountSync =>
      accountReady &&
      isAuthenticated &&
      _accountSyncLocalState.syncEnabled == null;
  DateTime? get settingsLastModifiedAt =>
      _dateTimeFromMs(_settingsLastModifiedAtMs);
  DateTime? get favoriteGroupsLastModifiedAt =>
      _dateTimeFromMs(_favoriteGroupsLastModifiedAtMs);
  DateTime? get lastAccountSyncAt {
    final timestamps = <int>[
      if (_accountSyncLocalState.favorites.lastSuccessfulSyncAtMs != null)
        _accountSyncLocalState.favorites.lastSuccessfulSyncAtMs!,
      if (_accountSyncLocalState.preferences.lastSuccessfulSyncAtMs != null)
        _accountSyncLocalState.preferences.lastSuccessfulSyncAtMs!,
    ];
    if (timestamps.isEmpty) {
      return null;
    }
    timestamps.sort();
    return DateTime.fromMillisecondsSinceEpoch(timestamps.last);
  }

  bool get hasUnreadAnnouncements => _announcements.any(
    (announcement) => announcementService.shouldShowRedDot(
      announcement,
      _announcementLocalState,
    ),
  );

  bool isDatabaseReady(BusProvider provider) {
    return _databaseReadyByProvider[provider] ?? false;
  }

  Future<Set<String>> routeNamesForDownloadedProviders() async {
    final routeNames = await Future.wait(
      downloadedProviders.map(
        (provider) => repository.routeNames(provider: provider),
      ),
    );
    return routeNames.expand((names) => names).toSet();
  }

  Future<bool> isRouteMetadataDatabaseReady() {
    return repository.routeMetadataDatabaseExists();
  }

  bool shouldAskDownloadPrompt(BusProvider provider) {
    if (!provider.supportsLocalDatabase) {
      return false;
    }
    return !_settings.skipDownloadPromptProviders.contains(provider);
  }

  /// Only authoritative appearance and entry decisions belong before runApp.
  Future<void> initializeForFirstFrame() => _bootstrapFuture ??=
      _loadBootstrap().catchError((Object error, StackTrace stack) {
        // A temporary platform read failure must not poison every retry.
        _bootstrapFuture = null;
        Error.throwWithStackTrace(error, stack);
      });

  Future<void> _loadBootstrap() async {
    _settings = await storage.loadSettings();
    AppHaptics.setEnabled(_settings.enableHapticFeedback);
    _settingsLastModifiedAtMs = await storage.loadSettingsLastModifiedAtMs();
    if (_disposed) return;
    _initialized = true;
    notifyListeners();
  }

  /// Eager initialization remains available for callers that need all data.
  Future<void> initialize() async {
    await initializeForFirstFrame();
    await ensureLocalDataReady();
    await _normalizeBackgroundSettings();
  }

  Future<void> ensureLocalDataReady({bool yieldBetweenBundles = false}) async {
    // Yield between bundles so decoding does not monopolize the UI isolate.
    for (final domain in AppLocalData.values) {
      await ensureLocalData(domain);
      if (yieldBetweenBundles) await Future<void>.delayed(Duration.zero);
    }
  }

  Future<void> ensureFavoritesReady() =>
      ensureLocalData(AppLocalData.favorites);
  Future<void> ensureRouteHistoryReady() =>
      ensureLocalData(AppLocalData.routeHistory);
  Future<void> ensureAccountReady() => ensureLocalData(AppLocalData.account);
  Future<void> ensureRecommendationDataReady() async {
    await ensureFavoritesReady();
    await ensureRouteHistoryReady();
    await ensureLocalData(AppLocalData.smartUsage);
  }

  Future<void> ensureLocalData(AppLocalData domain) {
    if (_disposed) {
      return Future<void>.error(StateError('AppController disposed'));
    }
    if (isLocalDataReady(domain)) return Future<void>.value();
    final pending = _localDataLoads[domain];
    if (pending != null) return pending;
    _localDataErrors.remove(domain);
    final load = _loadLocalData(domain);
    _localDataLoads[domain] = load;
    unawaited(
      load.then<void>(
        (_) {
          _localDataLoads.remove(domain);
        },
        onError: (Object error, StackTrace stackTrace) {
          _localDataLoads.remove(domain);
          _localDataErrors[domain] = error;
          notifyListeners();
        },
      ),
    );
    return load;
  }

  Future<void> _loadLocalData(AppLocalData domain) async {
    await initializeForFirstFrame();
    if (_disposed) throw StateError('AppController disposed');
    switch (domain) {
      case AppLocalData.account:
        await authService.initialize();
        _authSession = authService.session;
        await _loadAccountSyncLocalState();
      case AppLocalData.favorites:
        final groups = await storage.loadFavoriteGroups();
        final (kinds, modifiedAt) = await (
          storage.loadFavoriteGroupKinds(groups.keys),
          storage.loadFavoriteGroupsLastModifiedAtMs(),
        ).wait;
        _favoriteGroups = groups;
        _favoriteGroupKinds = kinds;
        _favoriteGroupsLastModifiedAtMs = modifiedAt;
      case AppLocalData.routeHistory:
        await ensureAccountReady();
        final history = await storage.loadHistory();
        final routes = await storage.loadRouteUsageProfiles();
        final destinations = await storage.loadDestinationChoiceProfiles();
        _selectionHistoryClearedAtMs =
            _accountSyncLocalState.routeHistorySelectionHistoryClearedAtMs;
        _history = history;
        _routeUsageProfiles = routes;
        _destinationChoiceProfiles = destinations;
        await _applySelectionHistoryClearToLoadedData();
      case AppLocalData.smartUsage:
        final favorites = await storage.loadFavoriteUsageProfiles();
        final visits = await storage.loadStopVisitProfiles();
        _favoriteUsageProfiles = favorites;
        _stopVisitProfiles = visits;
      case AppLocalData.announcements:
        _announcementLocalState = await storage.loadAnnouncementLocalState();
    }
    if (_disposed) throw StateError('AppController disposed');
    _readyLocalData.add(domain);
    notifyListeners();
    if (domain == AppLocalData.account && _pendingChangeDrivenAccountSync) {
      _pendingChangeDrivenAccountSync = false;
      _scheduleChangeDrivenAccountSync();
    }
  }

  Future<void> _normalizeBackgroundSettings() =>
      _backgroundNormalizationFuture ??= _runBackgroundImageOperation(() async {
        while (!_disposed) {
          final paths = Map<String, String>.from(
            _settings.pageBackgroundImagePaths,
          );
          final normalized = await _backgroundImageStore.normalizeSettingsPaths(
            paths,
            cleanup: false,
          );
          // Remote settings may change paths while files are being imported.
          if (!mapEquals(paths, _settings.pageBackgroundImagePaths)) continue;
          final opacities = Map<String, double>.from(
            _settings.pageBackgroundImageOpacities,
          )..removeWhere((key, _) => !normalized.containsKey(key));
          if (!mapEquals(paths, normalized) ||
              !mapEquals(opacities, _settings.pageBackgroundImageOpacities)) {
            _settings = _settings.copyWith(
              pageBackgroundImagePaths: normalized,
              pageBackgroundImageOpacities: opacities,
            );
            // Housekeeping is not a user change and must not trigger cloud sync.
            await _writeSettings(
              () => storage.saveNormalizedSettings(_settings),
            );
            notifyListeners();
          }
          return;
        }
      });

  Future<void> initializeAfterFirstFrame() async {
    if (!_initialized || _postFrameInitializationStarted) {
      return;
    }
    _postFrameInitializationStarted = true;
    await Future<void>.delayed(Duration.zero);
    // Database discovery and maintenance must not wait for Wear/network work.
    unawaited(_runNonCriticalStartupTask(refreshDatabaseState));
    unawaited(
      _runNonCriticalStartupTask(() async {
        await storage.migrateLegacyApiDataIfNeeded();
        await _normalizeBackgroundSettings();
        await _runBackgroundImageOperation(
          () => _backgroundImageStore.cleanupUnusedImages(
            _settings.pageBackgroundImagePaths.values,
          ),
        );
      }),
    );
    await _runNonCriticalStartupTask(
      () => ensureLocalDataReady(yieldBetweenBundles: true),
    );
    if (_disposed || _readyLocalData.length != AppLocalData.values.length) {
      return;
    }
    await _runNonCriticalStartupTask(
      () => AndroidHomeIntegration.updateFavoriteWidgetAutoRefreshMinutes(
        _settings.favoriteWidgetAutoRefreshMinutes,
      ),
    );
    await _runNonCriticalStartupTask(
      () => IOSWidgetIntegration.syncFavoriteGroups(
        _favoriteGroups,
        waitForBridge: true,
      ),
    );
    await _runNonCriticalStartupTask(
      () => _normalizeWearSelectedFavoriteIds(scheduleSync: false),
    );
    await _runNonCriticalStartupTask(
      () => _syncWearOsSnapshot(requestRefresh: false),
    );
    _attachWearOsEventStream();
    await _runNonCriticalStartupTask(_syncSmartRouteNotifications);
    await _runNonCriticalStartupTask(
      () => desktopDiscordPresenceService.refresh(settings: _settings),
    );
    await _validatePersistedAuthSession();

    if (accountSyncEnabled ||
        _accountSyncLocalState.routeHistoryDeletionPending) {
      scheduleForegroundAccountSync(force: true);
    }
  }

  Future<void> _runNonCriticalStartupTask(Future<void> Function() task) async {
    try {
      await task();
    } catch (_) {
      // Background integrations must not delay or break the first frame.
    }
  }

  Future<void> _validatePersistedAuthSession() async {
    await ensureAccountReady();
    final session = _authSession;
    if (session == null) {
      return;
    }
    try {
      final account = await authService.fetchAccount();
      if (_disposed || _authSession != session) return;
      _authAccount = account;
    } on AuthTokenExpiredException {
      if (_disposed || _authSession != session) return;
      await _forceLocalLogout();
    } catch (_) {
      if (_disposed || _authSession != session) return;
      // Network errors are non-fatal; keep the session for now.
      _authAccount = null;
    }
    notifyListeners();
  }

  Future<bool> startAuthLogin(String provider) async {
    await ensureAccountReady();
    if (_authBusy) {
      return false;
    }
    _authBusy = true;
    notifyListeners();
    try {
      final opened = await authService.startLogin(provider);
      if (authService.session != _authSession) {
        _authSession = authService.session;
        if (_authSession != null) {
          await _loadAccountSyncLocalState();
          try {
            _authAccount = await authService.fetchAccount();
          } on AuthTokenExpiredException {
            await _forceLocalLogout();
          } catch (_) {
            _authAccount = null;
          }
          if (accountSyncEnabled ||
              _accountSyncLocalState.routeHistoryDeletionPending) {
            scheduleForegroundAccountSync(force: true);
          }
        } else {
          _clearAccountSyncSessionData();
        }
      }
      return opened;
    } finally {
      _authBusy = false;
      notifyListeners();
    }
  }

  Future<void> completeAuthCallback(AppLaunchAction action) async {
    await ensureAccountReady();
    if (action.authError?.isNotEmpty == true) {
      throw Exception(action.authError);
    }
    final token = action.authToken;
    if (token == null || token.isEmpty) {
      throw Exception('Auth callback did not include a token.');
    }
    await authService.completeCallback(
      token: token,
      accountId: action.authAccountId ?? '',
      deviceId: action.authDeviceId ?? '',
      role: action.authRole ?? 'user',
      provider: action.authProvider ?? '',
      displayName: action.authDisplayName ?? '',
    );
    _authSession = authService.session;
    await _loadAccountSyncLocalState();
    try {
      _authAccount = await authService.fetchAccount();
    } on AuthTokenExpiredException {
      await _forceLocalLogout();
    } catch (_) {
      _authAccount = null;
    }
    if (accountSyncEnabled ||
        _accountSyncLocalState.routeHistoryDeletionPending) {
      scheduleForegroundAccountSync(force: true);
    }
    notifyListeners();
  }

  Future<void> refreshAuthAccount() async {
    await ensureAccountReady();
    final session = _authSession;
    if (_authSession == null) {
      _authAccount = null;
      notifyListeners();
      return;
    }
    if (_authAccountLoading) {
      return;
    }

    _authAccountLoading = true;
    notifyListeners();
    try {
      final account = await authService.fetchAccount();
      if (_disposed || _authSession != session) return;
      _authAccount = account;
    } on AuthTokenExpiredException {
      if (_disposed || _authSession != session) return;
      _authAccountLoading = false;
      await _forceLocalLogout();
      return;
    } finally {
      _authAccountLoading = false;
      notifyListeners();
    }
  }

  Future<bool> startAuthLink(String provider) async {
    await ensureAccountReady();
    if (_authBusy || _authSession == null) {
      return false;
    }
    _authBusy = true;
    notifyListeners();
    try {
      final authorizationUrl = await authService.startProviderLink(provider);
      return launchUrl(
        Uri.parse(authorizationUrl),
        mode: LaunchMode.externalApplication,
        webOnlyWindowName: kIsWeb ? '_self' : null,
      );
    } finally {
      _authBusy = false;
      notifyListeners();
    }
  }

  Future<AuthLinkCallbackResult> completeAuthLinkCallback(
    AppLaunchAction action,
  ) async {
    await ensureAccountReady();
    if (action.authError?.isNotEmpty == true) {
      throw Exception(action.authError);
    }
    final status = (action.authLinkStatus ?? '').trim().toLowerCase();
    final provider = (action.authProvider ?? '').trim();
    switch (status) {
      case 'linked':
      case 'already_linked':
        await _reloadAuthAccount();
        return AuthLinkCallbackResult(
          outcome: status == 'linked'
              ? AuthLinkOutcome.linked
              : AuthLinkOutcome.alreadyLinked,
          provider: provider,
        );
      case 'merge_required':
        final mergeToken = (action.authMergeToken ?? '').trim();
        if (mergeToken.isEmpty) {
          throw Exception('連結回調缺少合併憑證。');
        }
        final preview = await authService.fetchPendingAccountMerge(mergeToken);
        return AuthLinkCallbackResult(
          outcome: AuthLinkOutcome.mergeRequired,
          provider: provider,
          mergePreview: preview,
        );
      default:
        throw Exception('未知的連結狀態。');
    }
  }

  Future<void> confirmPendingAccountMerge(String mergeToken) async {
    await ensureAccountReady();
    if (_authBusy) {
      return;
    }
    _authBusy = true;
    notifyListeners();
    try {
      await authService.confirmAccountMerge(mergeToken);
      await _reloadAuthAccount();
    } on AuthTokenExpiredException {
      await _forceLocalLogout();
    } finally {
      _authBusy = false;
      notifyListeners();
    }
  }

  Future<void> _reloadAuthAccount() async {
    final session = _authSession;
    try {
      final account = await authService.fetchAccount();
      if (_disposed || _authSession != session) return;
      _authAccount = account;
    } on AuthTokenExpiredException {
      if (_disposed || _authSession != session) return;
      await _forceLocalLogout();
    } catch (_) {
      if (_disposed || _authSession != session) return;
      _authAccount = null;
    }
  }

  Future<void> logoutAuth() async {
    await ensureAccountReady();
    await ensureRouteHistoryReady();
    if (_authBusy) {
      return;
    }
    _authBusy = true;
    notifyListeners();
    try {
      await authService.logout();
      await _restoreDeviceLocalRouteHistory();
      _authSession = null;
      _authAccount = null;
      _cancelScheduledAccountSync();
      _clearAccountSyncSessionData();
    } finally {
      _authBusy = false;
      notifyListeners();
    }
  }

  /// Silently clears the local auth state without contacting the server.
  /// Used when the server has already rejected the token (401/403), so
  /// there is no point in calling the server logout endpoint.
  Future<void> _forceLocalLogout() async {
    await ensureRouteHistoryReady();
    await authService.logout();
    await _restoreDeviceLocalRouteHistory();
    _authSession = null;
    _authAccount = null;
    _cancelScheduledAccountSync();
    _clearAccountSyncSessionData();
    notifyListeners();
  }

  // Normal edits, local switches, image normalization and remote restores
  // share one preferences record. Read its current value inside the queue.
  Future<T> _writeSettings<T>(Future<T> Function() write) async {
    final previous = _settingsWrite;
    final done = Completer<void>();
    _settingsWrite = done.future;
    try {
      if (previous != null) await previous;
      return await write();
    } finally {
      if (identical(_settingsWrite, done.future)) _settingsWrite = null;
      done.complete();
    }
  }

  bool savingFeature(AppFeature feature) =>
      _pendingFeatures.containsKey(feature);
  bool? failedFeatureValue(AppFeature feature) => _failedFeatures[feature];

  Future<bool> updateFeatureEnabled(AppFeature feature, bool enabled) async {
    if (_disposed) return false;
    final request = Object();
    _pendingFeatures[feature] = request;
    _failedFeatures.remove(feature);
    notifyListeners();
    final saved = await _writeSettings(() async {
      if (_disposed) return false;
      if (_settings.featureEnabled(feature) == enabled) return true;
      final disabled = {..._settings.disabledFeatures};
      if (enabled) {
        disabled.remove(feature);
      } else {
        disabled.add(feature);
      }
      try {
        await storage.saveNormalizedSettings(
          _settings.copyWith(disabledFeatures: disabled),
        );
      } catch (_) {
        return false;
      }
      // A setting unrelated to this edit may have changed while saving.
      _settings = _settings.copyWith(disabledFeatures: disabled);
      if (!enabled) {
        final prefix = switch (feature) {
          AppFeature.metro => 'metro_',
          AppFeature.thsr => 'thsr_',
          AppFeature.tra => 'tra_',
          AppFeature.youBike => 'bike_',
          AppFeature.busPk || AppFeature.plateSearch => null,
        };
        if (prefix != null) TransitRepository.shared.invalidateCache(prefix);
      }
      return true;
    });
    if (_pendingFeatures[feature] == request) {
      _pendingFeatures.remove(feature);
      if (!saved) _failedFeatures[feature] = enabled;
    }
    if (!_disposed) notifyListeners();
    return saved;
  }

  Future<void> _persistSettings({
    int? modifiedAtMs,
    bool scheduleSync = true,
  }) async {
    final effectiveModifiedAtMs =
        modifiedAtMs ?? DateTime.now().millisecondsSinceEpoch;
    await _writeSettings(
      () =>
          storage.saveSettings(_settings, modifiedAtMs: effectiveModifiedAtMs),
    );
    AppHaptics.setEnabled(_settings.enableHapticFeedback);
    _settingsLastModifiedAtMs = effectiveModifiedAtMs;
    if (scheduleSync) {
      _scheduleChangeDrivenAccountSync();
    }
  }

  // Serialize read/modify/write, not just the host calls: a stop saved during
  // restore must see the restored kinds, and a rejected edit must never become
  // the starting point of a later one. Widget refreshes stay outside the lock.
  Future<T> _editFavorites<T>(Future<T> Function() edit) {
    final result = _favoriteEdit.then((_) async {
      await ensureFavoritesReady();
      final before = _favoriteGroups;
      final value = await edit();
      return (value, changed: !identical(before, _favoriteGroups));
    });
    _favoriteEdit = result.then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {},
    );
    return result.then<T>((outcome) async {
      if (outcome.changed) {
        await _refreshSmartRoutePlan();
        await IOSWidgetIntegration.syncFavoriteGroups(_favoriteGroups);
        await AndroidHomeIntegration.refreshFavoriteWidgets();
        await _syncWearOsSnapshot(requestRefresh: false);
      }
      return outcome.$1;
    });
  }

  Future<void> _persistFavoriteGroups({
    required Map<String, List<FavoriteItem>> nextGroups,
    Map<String, FavoriteGroupKind>? nextKinds,
    int? modifiedAtMs,
    bool scheduleSync = true,
  }) async {
    final stamp =
        modifiedAtMs ??
        math.max(
          DateTime.now().millisecondsSinceEpoch,
          (_favoriteGroupsLastModifiedAtMs ?? 0) + 1,
        );
    // Stage new group types first, but retain removed types until the group
    // list commits. A restart between writes must not reclassify survivors.
    final stagedKinds = nextKinds == null
        ? _favoriteGroupKinds
        : {..._favoriteGroupKinds, ...nextKinds};
    final stagedChanges = !mapEquals(stagedKinds, _favoriteGroupKinds);
    if (stagedChanges) await storage.saveFavoriteGroupKinds(stagedKinds);
    try {
      await storage.saveFavoriteGroups(nextGroups, modifiedAtMs: stamp);
    } catch (_) {
      if (stagedChanges) {
        await storage.saveFavoriteGroupKinds(_favoriteGroupKinds);
      }
      rethrow;
    }
    if (nextKinds != null && stagedKinds.length != nextKinds.length) {
      try {
        await storage.saveFavoriteGroupKinds(nextKinds);
      } catch (_) {
        // The loader ignores orphan types; a failed cleanup must not report
        // a committed deletion as failed. Reusing a name writes its new type.
      }
    }
    // Do not expose optimistic stars or mark an uncommitted edit as synced.
    _favoriteGroups = nextGroups;
    if (nextKinds != null) _favoriteGroupKinds = nextKinds;
    _favoriteGroupsLastModifiedAtMs = stamp;
    if (scheduleSync) _scheduleChangeDrivenAccountSync();
  }

  Future<void> _loadAccountSyncLocalState() async {
    final accountId = _authSession?.accountId.trim() ?? '';
    if (accountId.isEmpty) {
      _accountSyncLocalState = AccountSyncLocalState.empty();
      _selectionHistoryClearedAtMs = null;
      _accountSyncSummary = null;
      _accountSyncError = null;
      return;
    }
    _accountSyncLocalState = await storage.loadAccountSyncLocalState(accountId);
    _selectionHistoryClearedAtMs =
        _accountSyncLocalState.routeHistorySelectionHistoryClearedAtMs;
    _accountSyncSummary = null;
    _accountSyncError = null;
    if (routeHistoryReady) {
      await _applySelectionHistoryClearToLoadedData();
    }
  }

  Future<void> _saveAccountSyncLocalState() async {
    final accountId = _authSession?.accountId.trim() ?? '';
    if (accountId.isEmpty) {
      return;
    }
    await storage.saveAccountSyncLocalState(accountId, _accountSyncLocalState);
  }

  void _clearAccountSyncSessionData() {
    _accountSyncLocalState = AccountSyncLocalState.empty();
    _selectionHistoryClearedAtMs = null;
    _accountSyncSummary = null;
    _accountSyncError = null;
  }

  Future<void> _applySelectionHistoryClearToLoadedData() async {
    final clearedAtMs = _selectionHistoryClearedAtMs;
    if (clearedAtMs == null) {
      return;
    }
    _routeUsageProfiles = _routeUsageProfiles
        .map((profile) => profile.clearStopUsageBefore(clearedAtMs))
        .toList(growable: false);
    _destinationChoiceProfiles = _destinationChoiceProfiles
        .map((profile) => profile.clearSelectionsBefore(clearedAtMs))
        .where((profile) => profile.selectionTimestampsMs.isNotEmpty)
        .toList(growable: false);
    await storage.saveRouteUsageProfiles(_routeUsageProfiles);
    await storage.saveDestinationChoiceProfiles(_destinationChoiceProfiles);
  }

  Future<void> _restoreDeviceLocalRouteHistory() async {
    final payload = _accountSyncLocalState.routeHistoryDevicePayload;
    if (payload == null) {
      return;
    }
    final payloadClearedAtMs = _selectionHistoryClearMarkerFromPayload(payload);
    int? clearedAtMs = _selectionHistoryClearedAtMs;
    if (payloadClearedAtMs != null &&
        (clearedAtMs == null || payloadClearedAtMs > clearedAtMs)) {
      clearedAtMs = payloadClearedAtMs;
      _selectionHistoryClearedAtMs = clearedAtMs;
      _accountSyncLocalState = _accountSyncLocalState.copyWith(
        routeHistorySelectionHistoryClearedAtMs: clearedAtMs,
      );
      await _saveAccountSyncLocalState();
    }
    _history = _historyFromRouteHistoryDevice(
      payload,
    ).take(_settings.maxHistory).toList(growable: false);
    _routeUsageProfiles =
        _profilesFromRouteHistoryDevice(payload)
            .map(
              (profile) => clearedAtMs == null
                  ? profile
                  : profile.clearStopUsageBefore(clearedAtMs),
            )
            .toList()
          ..sort(_compareRouteUsageProfiles);
    _destinationChoiceProfiles =
        _destinationChoicesFromRouteHistoryDevice(payload)
            .map(
              (profile) => clearedAtMs == null
                  ? profile
                  : profile.clearSelectionsBefore(clearedAtMs),
            )
            .where(
              (profile) =>
                  clearedAtMs == null ||
                  profile.selectionTimestampsMs.isNotEmpty,
            )
            .toList();
    await storage.saveHistory(_history);
    await storage.saveRouteUsageProfiles(_routeUsageProfiles);
    await storage.saveDestinationChoiceProfiles(_destinationChoiceProfiles);
    // The plan was made from the merged history, other devices' routes and
    // all. Those are not this device's to be reminded of any more.
    await _refreshSmartRoutePlan();
  }

  Future<void> setAccountSyncEnabled(
    bool enabled, {
    bool syncNow = true,
  }) async {
    await ensureAccountReady();
    _accountSyncLocalState = _accountSyncLocalState.copyWith(
      syncEnabled: enabled,
    );
    await _saveAccountSyncLocalState();
    notifyListeners();
    if (!enabled) {
      _cancelScheduledAccountSync();
      if (_accountSyncLocalState.routeHistoryDeletionPending &&
          isAuthenticated) {
        _scheduleAccountSync(delay: Duration.zero);
      }
      return;
    }
    if (syncNow) {
      await syncAllAccountData();
    } else {
      scheduleForegroundAccountSync(force: true);
    }
  }

  Future<void> setRouteHistorySyncEnabled(bool enabled) async {
    await ensureAccountReady();
    await ensureRouteHistoryReady();
    if (isAuthenticated && (_authSession?.deviceId.trim().isEmpty ?? true)) {
      throw StateError('這個登入工作階段缺少裝置識別碼，無法更新路線紀錄同步。');
    }
    _cancelScheduledAccountSync();
    final nowMs = math.max(
      DateTime.now().millisecondsSinceEpoch,
      (_accountSyncLocalState.routeHistoryModifiedAtMs ?? 0) + 1,
    );
    _accountSyncLocalState = _accountSyncLocalState.copyWith(
      routeHistorySyncEnabled: enabled,
      routeHistoryDeletionPending: !enabled && isAuthenticated,
      routeHistoryModifiedAtMs: nowMs,
      routeHistoryDevicePayload:
          enabled && _accountSyncLocalState.routeHistoryDevicePayload == null
          ? _buildRouteHistoryDevicePayload(
              history: _history,
              profiles: _routeUsageProfiles,
              destinationChoices: _destinationChoiceProfiles,
              modifiedAtMs: nowMs,
            )
          : _accountSyncLocalState.routeHistoryDevicePayload,
    );
    await _saveAccountSyncLocalState();
    notifyListeners();
    try {
      if (enabled && accountSyncEnabled && isAuthenticated) {
        await syncAllAccountData();
      } else if (!enabled && isAuthenticated) {
        await _runAccountSyncOperation(() async {
          await _refreshAccountSyncStatusCore();
          await _syncPreferencesPreservingRemoteRouteHistory();
        });
      }
    } catch (_) {
      if (!enabled && isAuthenticated) {
        _scheduleAccountSync(delay: _accountSyncDebounce);
      }
      rethrow;
    }
  }

  void scheduleForegroundAccountSync({bool force = false}) {
    if ((!accountSyncEnabled &&
            !_accountSyncLocalState.routeHistoryDeletionPending) ||
        !isAuthenticated) {
      return;
    }
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (!force &&
        _lastForegroundAccountSyncAtMs != null &&
        nowMs - _lastForegroundAccountSyncAtMs! <
            _foregroundAccountSyncCooldown.inMilliseconds) {
      return;
    }
    _lastForegroundAccountSyncAtMs = nowMs;
    _scheduleAccountSync(delay: Duration.zero);
  }

  void _scheduleChangeDrivenAccountSync() {
    if (!accountReady) {
      _pendingChangeDrivenAccountSync = true;
      return;
    }
    if (!accountSyncEnabled || !isAuthenticated) {
      return;
    }
    _scheduleAccountSync(delay: _accountSyncDebounce);
  }

  void _scheduleAccountSync({required Duration delay}) {
    _scheduledAccountSyncTimer?.cancel();
    _scheduledAccountSyncTimer = Timer(delay, () {
      _scheduledAccountSyncTimer = null;
      unawaited(_runScheduledAccountSync());
    });
  }

  void _cancelScheduledAccountSync() {
    _scheduledAccountSyncTimer?.cancel();
    _scheduledAccountSyncTimer = null;
  }

  Future<void> _runScheduledAccountSync() async {
    if ((!accountSyncEnabled &&
            !_accountSyncLocalState.routeHistoryDeletionPending) ||
        !isAuthenticated) {
      return;
    }
    if (_accountSyncBusy) {
      _scheduleAccountSync(delay: _accountSyncDebounce);
      return;
    }
    try {
      if (_accountSyncLocalState.routeHistoryDeletionPending) {
        await _runAccountSyncOperation(() async {
          await _refreshAccountSyncStatusCore();
          await _syncPreferencesPreservingRemoteRouteHistory();
        });
      } else {
        await syncAllAccountData();
      }
    } catch (_) {
      // Keep the last sync error on the controller, but avoid interrupting
      // the user with an automatic-sync exception.
      if (_accountSyncLocalState.routeHistoryDeletionPending &&
          isAuthenticated) {
        _scheduleAccountSync(delay: const Duration(seconds: 30));
      }
    }
  }

  AccountSyncNamespaceStatus accountSyncStatusFor(
    AccountSyncNamespace namespace,
  ) {
    return AccountSyncNamespaceStatus(
      namespace: namespace,
      localState: _accountSyncLocalState.stateFor(namespace),
      serverDocument: _accountSyncSummary?.documents[namespace],
      localModifiedAt: switch (namespace) {
        AccountSyncNamespace.favorites => favoriteGroupsLastModifiedAt,
        AccountSyncNamespace.preferences => _dateTimeFromMs(
          _localModifiedAtMsForNamespace(namespace),
        ),
      },
    );
  }

  Future<void> refreshAccountSyncStatus() async {
    await ensureAccountReady();
    if (_authSession == null) {
      _clearAccountSyncSessionData();
      notifyListeners();
      return Future.value();
    }
    return _runAccountSyncOperation(() async {
      await _refreshAccountSyncStatusCore();
    });
  }

  Future<void> syncAccountNamespace(
    AccountSyncNamespace namespace, {
    AccountSyncConflictPolicy conflictPolicy = AccountSyncConflictPolicy.abort,
  }) {
    return _runAccountSyncOperation(() async {
      _cancelScheduledAccountSync();
      await _syncAccountNamespaceCore(
        namespace,
        conflictPolicy: conflictPolicy,
      );
    });
  }

  Future<void> restoreAccountNamespace(AccountSyncNamespace namespace) {
    return _runAccountSyncOperation(() async {
      _cancelScheduledAccountSync();
      await _restoreAccountNamespaceCore(namespace);
    });
  }

  Future<void> syncAllAccountData({
    AccountSyncConflictPolicy conflictPolicy = AccountSyncConflictPolicy.abort,
  }) {
    return _runAccountSyncOperation(() async {
      _cancelScheduledAccountSync();
      await _refreshAccountSyncStatusCore();
      await _syncFavoritesWithSmartStrategy(
        preferredConflictPolicy: conflictPolicy,
      );
      await _syncPreferencesWithSmartStrategy();
    });
  }

  Future<void> restoreAllAccountData() {
    return _runAccountSyncOperation(() async {
      _cancelScheduledAccountSync();
      await _restoreAccountNamespaceCore(AccountSyncNamespace.favorites);
      await _restoreAccountNamespaceCore(AccountSyncNamespace.preferences);
    });
  }

  Future<void> _refreshAccountSyncStatusCore() async {
    final summary = await accountSyncService.fetchSummary();
    _accountSyncSummary = summary;
    _accountSyncError = null;
  }

  Future<void> _syncFavoritesWithSmartStrategy({
    required AccountSyncConflictPolicy preferredConflictPolicy,
  }) async {
    await _favoriteEdit;
    final namespace = AccountSyncNamespace.favorites;
    final status = accountSyncStatusFor(namespace);
    final hasLocalFavoriteGroups = _favoriteGroups.isNotEmpty;
    final effectiveConflictPolicy =
        preferredConflictPolicy == AccountSyncConflictPolicy.abort
        ? AccountSyncConflictPolicy.merge
        : preferredConflictPolicy;

    if (!hasLocalFavoriteGroups && status.hasCloudData) {
      await _restoreAccountNamespaceCore(namespace);
      return;
    }
    if (!status.hasCloudData) {
      if (hasLocalFavoriteGroups || status.localChanges) {
        await _syncAccountNamespaceCore(
          namespace,
          conflictPolicy: effectiveConflictPolicy,
        );
      }
      return;
    }
    if (status.cloudChanges && !status.localChanges) {
      await _restoreAccountNamespaceCore(namespace);
      return;
    }
    if (status.localChanges || !status.hasEverSynced) {
      await _syncAccountNamespaceCore(
        namespace,
        conflictPolicy: effectiveConflictPolicy,
      );
    }
  }

  Future<void> _syncPreferencesWithSmartStrategy() async {
    final namespace = AccountSyncNamespace.preferences;
    final status = accountSyncStatusFor(namespace);

    if (status.hasCloudData && !status.hasEverSynced && !status.localChanges) {
      await _restoreAccountNamespaceCore(namespace);
      return;
    }
    if (status.cloudChanges && !status.localChanges) {
      await _restoreAccountNamespaceCore(namespace);
      return;
    }
    if (!status.hasCloudData || status.localChanges || !status.hasEverSynced) {
      await _syncPreferencesPreservingRemoteRouteHistory();
    }
  }

  Future<void> _syncPreferencesPreservingRemoteRouteHistory() async {
    const namespace = AccountSyncNamespace.preferences;
    AccountSyncDocument? latestServerDocument;
    AccountSyncConflictException? latestConflict;
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        await _syncAccountNamespaceCore(
          namespace,
          conflictPolicy: AccountSyncConflictPolicy.abort,
          baseDocument: latestServerDocument,
        );
        return;
      } on AccountSyncConflictException catch (conflict) {
        latestConflict = conflict;
        latestServerDocument = conflict.serverDocument;
        if (latestServerDocument == null) {
          rethrow;
        }
        _accountSyncSummary =
            (_accountSyncSummary ??
                    const AccountSyncSummary(serverTime: null, documents: {}))
                .copyWithDocument(latestServerDocument);
      }
    }
    throw latestConflict!;
  }

  Future<void> _syncAccountNamespaceCore(
    AccountSyncNamespace namespace, {
    required AccountSyncConflictPolicy conflictPolicy,
    AccountSyncDocument? baseDocument,
  }) async {
    final session = _authSession;
    if (session == null || !session.isAuthenticated) {
      throw const AuthTokenExpiredException('登入後才能同步帳號資料。');
    }

    final localState = _accountSyncLocalState.stateFor(namespace);
    final localModifiedAtMs =
        _localModifiedAtMsForNamespace(namespace) ??
        DateTime.now().millisecondsSinceEpoch;
    final routeHistoryModifiedAtMsAtStart =
        namespace == AccountSyncNamespace.preferences
        ? _accountSyncLocalState.routeHistoryModifiedAtMs
        : null;
    final favoritesAtRequest = _favoriteGroups;
    final result = await accountSyncService.upsertDocument(
      namespace: namespace,
      payload: _buildSyncPayload(namespace),
      clientModifiedAt: DateTime.fromMillisecondsSinceEpoch(localModifiedAtMs),
      schemaVersion: namespace.schemaVersion,
      conflictPolicy: conflictPolicy,
      baseRevision:
          baseDocument?.revision ?? localState.lastSyncedServerRevision,
      baseEtag: baseDocument?.etag ?? localState.lastSyncedServerEtag,
    );

    final document = result.document;
    if (document != null) {
      await _applyRemoteDocument(
        namespace,
        document,
        favoritesAtRequest: favoritesAtRequest,
        syncedLocalModifiedAtMs: localModifiedAtMs,
        routeHistoryModifiedAtMsAtRequest: routeHistoryModifiedAtMsAtStart,
      );
      return;
    }

    await _refreshAccountSyncStatusCore();
  }

  Future<void> _restoreAccountNamespaceCore(
    AccountSyncNamespace namespace,
  ) async {
    final session = _authSession;
    if (session == null || !session.isAuthenticated) {
      throw const AuthTokenExpiredException('登入後才能同步帳號資料。');
    }

    final favoritesAtRequest = _favoriteGroups;
    final document = await accountSyncService.fetchDocument(namespace);
    if (!document.hasData || document.payload == null) {
      throw Exception('${namespace.label} 尚未有可用的雲端備份。');
    }

    await _applyRemoteDocument(
      namespace,
      document,
      favoritesAtRequest: favoritesAtRequest,
    );
  }

  Future<void> _applyRemoteDocument(
    AccountSyncNamespace namespace,
    AccountSyncDocument document, {
    required Map<String, List<FavoriteItem>> favoritesAtRequest,
    int? syncedLocalModifiedAtMs,
    int? routeHistoryModifiedAtMsAtRequest,
  }) async {
    final updatedAtMs =
        document.updatedAt?.millisecondsSinceEpoch ??
        DateTime.now().millisecondsSinceEpoch;

    switch (namespace) {
      case AccountSyncNamespace.favorites:
        await _editFavorites(() {
          // The network request is not part of the local write queue. Never
          // replace a newer committed edit with a delayed response.
          if (!identical(favoritesAtRequest, _favoriteGroups)) {
            _scheduleChangeDrivenAccountSync();
            throw StateError('同步期間我的最愛已變更，請重試。');
          }
          final groups = _favoriteGroupsFromSyncPayload(document.payload);
          return _persistFavoriteGroups(
            nextGroups: groups,
            nextKinds: _favoriteGroupKindsFromSyncPayload(
              document.payload,
              groups.keys,
            ),
            modifiedAtMs: syncedLocalModifiedAtMs ?? updatedAtMs,
            scheduleSync: false,
          );
        });
      case AccountSyncNamespace.preferences:
        _settings = _settingsFromSyncPayload(document.payload);
        await _persistSettings(
          modifiedAtMs: syncedLocalModifiedAtMs ?? updatedAtMs,
          scheduleSync: false,
        );
        if (routeHistorySyncEnabled) {
          final currentRouteHistoryModifiedAtMs =
              _accountSyncLocalState.routeHistoryModifiedAtMs;
          final hasNewerRouteHistory =
              syncedLocalModifiedAtMs != null &&
              currentRouteHistoryModifiedAtMs != null &&
              currentRouteHistoryModifiedAtMs >
                  (routeHistoryModifiedAtMsAtRequest ?? 0);
          await _applyRouteHistorySyncPayload(
            document.payload,
            ownDevicePayloadOverride: hasNewerRouteHistory
                ? _accountSyncLocalState.routeHistoryDevicePayload
                : null,
          );
          if (hasNewerRouteHistory) {
            _scheduleChangeDrivenAccountSync();
          }
        }
        await _applySettingsSideEffects();
    }

    if (namespace == AccountSyncNamespace.preferences &&
        syncedLocalModifiedAtMs != null &&
        !routeHistorySyncEnabled) {
      _accountSyncLocalState = _accountSyncLocalState.copyWith(
        routeHistoryDeletionPending: false,
      );
    }

    final previous = _accountSyncLocalState.stateFor(namespace);
    _accountSyncLocalState = _accountSyncLocalState.copyWithNamespace(
      namespace,
      previous.copyWith(
        lastSuccessfulSyncAtMs:
            document.lastSyncedAt?.millisecondsSinceEpoch ??
            DateTime.now().millisecondsSinceEpoch,
        lastSyncedLocalModifiedAtMs: syncedLocalModifiedAtMs ?? updatedAtMs,
        lastSyncedServerRevision: document.revision,
        lastSyncedServerEtag: document.etag,
        lastSyncedServerUpdatedAt: document.updatedAt
            ?.toUtc()
            .toIso8601String(),
        preservedPayload: namespace == AccountSyncNamespace.preferences
            ? document.payload
            : null,
        clearPreservedPayload: namespace == AccountSyncNamespace.favorites,
      ),
    );
    await _saveAccountSyncLocalState();
    _accountSyncSummary =
        (_accountSyncSummary ??
                const AccountSyncSummary(serverTime: null, documents: {}))
            .copyWithDocument(document);
    _accountSyncError = null;
  }

  Future<void> _applySettingsSideEffects() async {
    await AndroidHomeIntegration.updateFavoriteWidgetAutoRefreshMinutes(
      _settings.favoriteWidgetAutoRefreshMinutes,
    );
    // Not allowed to fail the rest: applying a synced document still has its
    // bookkeeping to do after this.
    await _refreshSmartRoutePlan(evenIfDisabled: true);
    await desktopDiscordPresenceService.refresh(settings: _settings);
    await _syncWearOsSnapshot(requestRefresh: false);
  }

  List<String> _availableWearFavoriteIds() {
    final seen = <String>{};
    final ids = <String>[];
    for (final favorites in _favoriteGroups.values) {
      for (final favorite in favorites) {
        if (seen.add(favorite.stableKey)) {
          ids.add(favorite.stableKey);
        }
      }
    }
    return ids;
  }

  Future<void> _normalizeWearSelectedFavoriteIds({
    bool selectAllIfEmpty = false,
    bool scheduleSync = true,
  }) async {
    await ensureFavoritesReady();
    final availableIds = _availableWearFavoriteIds();
    final availableSet = availableIds.toSet();
    var nextIds = _settings.wearSelectedFavoriteIds
        .where(availableSet.contains)
        .toSet()
        .toList(growable: false);
    if (selectAllIfEmpty && nextIds.isEmpty && availableIds.isNotEmpty) {
      nextIds = availableIds;
    }
    if (listEquals(nextIds, _settings.wearSelectedFavoriteIds)) {
      return;
    }

    _settings = _settings.copyWith(wearSelectedFavoriteIds: nextIds);
    await _persistSettings(scheduleSync: scheduleSync);
  }

  List<_WearFavoriteSelection> _selectedWearFavorites() {
    if (!_settings.wearSyncEnabled) {
      return const <_WearFavoriteSelection>[];
    }

    final selectedIds = _settings.wearSelectedFavoriteIds.toSet();
    if (selectedIds.isEmpty) {
      return const <_WearFavoriteSelection>[];
    }

    final result = <_WearFavoriteSelection>[];
    for (final entry in _favoriteGroups.entries) {
      for (final favorite in entry.value) {
        if (!selectedIds.contains(favorite.stableKey)) {
          continue;
        }
        result.add(
          _WearFavoriteSelection(groupName: entry.key, favorite: favorite),
        );
      }
    }
    return result;
  }

  Future<List<Map<String, dynamic>>> _buildWearFavoritePayload() async {
    final selectedFavorites = _selectedWearFavorites();
    if (selectedFavorites.isEmpty) {
      return const <Map<String, dynamic>>[];
    }

    final needsMetadata = selectedFavorites
        .map((entry) => entry.favorite)
        .whereType<FavoriteStop>()
        .where(
          (favorite) =>
              favorite.routeId?.trim().isNotEmpty != true ||
              favorite.routeName?.trim().isNotEmpty != true ||
              favorite.stopName?.trim().isNotEmpty != true,
        )
        .toList(growable: false);

    final resolvedByKey = <String, FavoriteResolvedItem>{};
    if (needsMetadata.isNotEmpty) {
      try {
        final resolvedItems = await repository.resolveFavoriteGroup(
          needsMetadata,
        );
        for (final item in resolvedItems) {
          resolvedByKey[item.reference.stableKey] = item;
        }
      } catch (_) {
        // Keep syncing any favorites that already have enough metadata.
      }
    }

    final payload = <Map<String, dynamic>>[];
    for (final selection in selectedFavorites) {
      final favorite = selection.favorite;
      if (favorite is FavoriteRoute || favorite is FavoriteStation) {
        payload.add({
          'id': favorite.stableKey,
          'groupName': selection.groupName,
          ...favorite.toJson(),
        });
        continue;
      }
      if (favorite is! FavoriteStop) {
        continue;
      }
      final resolved = resolvedByKey[favorite.stableKey];
      final routeId = favorite.routeId?.trim().isNotEmpty == true
          ? favorite.routeId!.trim()
          : (resolved?.route.routeId.trim() ?? '');
      if (routeId.isEmpty) {
        continue;
      }

      final routeName = favorite.routeName?.trim().isNotEmpty == true
          ? favorite.routeName!.trim()
          : resolved?.route.routeName;
      final stopName = favorite.stopName?.trim().isNotEmpty == true
          ? favorite.stopName!.trim()
          : resolved?.stop.stopName;

      payload.add({
        'id': favorite.stableKey,
        'groupName': selection.groupName,
        ...favorite.toJson(),
        'routeId': routeId,
        if (routeName != null && routeName.isNotEmpty) 'routeName': routeName,
        if (stopName != null && stopName.isNotEmpty) 'stopName': stopName,
      });
    }

    return payload;
  }

  Future<WearOsSyncStatus> syncWearOsNow({bool requestRefresh = true}) async {
    await _syncWearOsSnapshot(requestRefresh: requestRefresh);
    return WearOsIntegration.getStatus();
  }

  void _attachWearOsEventStream() {
    _wearEventSubscription?.cancel();
    _wearEventSubscription = WearOsIntegration.events.listen(
      _handleWearOsEvent,
      onError: (_) {},
    );
  }

  Future<void> _handleWearOsEvent(Map<String, Object?> event) async {
    final kind = event['kind']?.toString();
    final payloadJson = event['payloadJson']?.toString();
    if (kind == null || payloadJson == null || payloadJson.isEmpty) {
      return;
    }
    switch (kind) {
      case 'add_favorite':
        try {
          final decoded = jsonDecode(payloadJson) as Map<String, dynamic>;
          await _handleWearAddFavoriteRequest(decoded);
        } catch (_) {
          // Ignore malformed payloads.
        }
        return;
    }
  }

  Future<void> _handleWearAddFavoriteRequest(
    Map<String, dynamic> payload,
  ) async {
    final provider = busProviderFromString(
      payload['provider']?.toString() ?? _settings.provider.name,
    );
    final pathId = (payload['pathId'] as num?)?.toInt() ?? 0;
    final stopId = (payload['stopId'] as num?)?.toInt() ?? 0;
    final routeIdRaw = payload['routeId']?.toString().trim() ?? '';
    final routeName = payload['routeName']?.toString();
    final stopName = payload['stopName']?.toString();
    if (routeIdRaw.isEmpty || stopId == 0) {
      return;
    }

    // Derive routeKey from numeric portion of routeId; if absent, the Wear OS
    // bridge already hashed the string above. `addFavoriteStop` ->
    // `resolveFavoriteGroup` will backfill any missing route metadata.
    final providedKey = (payload['routeKey'] as num?)?.toInt() ?? 0;
    var routeKey = providedKey;
    if (routeKey == 0) {
      final digits = RegExp(r'\d+').firstMatch(routeIdRaw)?.group(0);
      routeKey = int.tryParse(digits ?? '') ?? routeIdRaw.hashCode;
    }

    final favorite = FavoriteStop(
      provider: provider,
      routeKey: routeKey,
      pathId: pathId,
      stopId: stopId,
      routeId: routeIdRaw,
      routeName: routeName,
      stopName: stopName,
    );
    await addFavoriteStop(favorite);
  }

  Future<void> _syncWearOsSnapshot({bool requestRefresh = false}) async {
    await ensureFavoritesReady();
    if (_settings.wearSyncEnabled && _settings.wearSmartSuggestionsEnabled) {
      await ensureRecommendationDataReady();
    }
    await _normalizeWearSelectedFavoriteIds();
    final favorites = await _buildWearFavoritePayload();

    Map<String, dynamic>? smartSuggestionPayload;
    List<Map<String, dynamic>>? usageProfilesPayload;
    if (_settings.wearSyncEnabled && _settings.wearSmartSuggestionsEnabled) {
      usageProfilesPayload = _buildWearUsageProfilesPayload();
      smartSuggestionPayload = await _buildWearSmartSuggestionPayload();
    } else if (!_settings.wearSyncEnabled) {
      // When sync is disabled, also clear any leftover suggestion / profiles
      // by sending empty payloads via syncAll.
      usageProfilesPayload = const <Map<String, dynamic>>[];
      smartSuggestionPayload = null;
    }

    await WearOsIntegration.syncAll(
      syncEnabled: _settings.wearSyncEnabled,
      selectedFavoriteIds: _settings.wearSelectedFavoriteIds,
      favorites: favorites,
      smartSuggestion: smartSuggestionPayload,
      usageProfiles: usageProfilesPayload,
      requestRefresh: requestRefresh,
    );
  }

  List<Map<String, dynamic>> _buildWearUsageProfilesPayload() {
    final providerProfiles =
        _routeUsageProfiles
            .where((entry) => entry.provider == _settings.provider)
            .toList()
          ..sort((a, b) => b.totalOpens.compareTo(a.totalOpens));
    final limited = providerProfiles.take(40);
    return limited
        .map(
          (profile) => {
            'provider': profile.provider.name,
            'routeKey': profile.routeKey,
            if (profile.pathId != null) 'pathId': profile.pathId,
            'routeName': profile.routeName,
            'totalOpens': profile.totalOpens,
            'lastOpenedAtMs': profile.lastOpenedAtMs,
            'hourlyOpens': profile.hourlyOpens.map(
              (key, value) => MapEntry(key.toString(), value),
            ),
            'recentSelectionMs': profile.selectionTimestampsWithin(),
          },
        )
        .toList(growable: false);
  }

  Future<Map<String, dynamic>?> _buildWearSmartSuggestionPayload() async {
    if (!_settings.enableSmartRecommendations) {
      return null;
    }
    SmartRouteSuggestion? suggestion;
    try {
      suggestion = await getSmartRouteSuggestion();
    } catch (_) {
      suggestion = null;
    }
    if (suggestion == null) {
      return null;
    }

    final detail = suggestion.detail;
    final routeId = detail?.route.routeId.trim().isNotEmpty == true
        ? detail!.route.routeId.trim()
        : '';
    if (routeId.isEmpty) {
      return null;
    }

    final stop = suggestion.recommendedStop;
    final path = suggestion.recommendedPath;
    return <String, dynamic>{
      'routeId': routeId,
      'routeName': suggestion.profile.routeName.isNotEmpty
          ? suggestion.profile.routeName
          : (detail?.route.routeName ?? routeId),
      'provider': suggestion.profile.provider.name,
      if (path != null) ...{'pathId': path.pathId, 'pathName': path.name},
      if (stop != null) ...{'stopId': stop.stopId, 'stopName': stop.stopName},
      'reason': suggestion.reason,
      if (suggestion.distanceMeters != null)
        'distanceMeters': suggestion.distanceMeters,
    };
  }

  Future<void> _runAccountSyncOperation(Future<void> Function() action) async {
    await ensureLocalDataReady();
    if (_accountSyncBusy) {
      throw StateError('同步進行中，請稍後再試。');
    }

    _accountSyncBusy = true;
    _accountSyncError = null;
    notifyListeners();
    try {
      await action();
    } on AuthTokenExpiredException {
      _accountSyncError = null;
      await _forceLocalLogout();
      rethrow;
    } catch (error) {
      if (error is! AccountSyncConflictException) {
        _accountSyncError = friendlyErrorMessage(error);
      }
      rethrow;
    } finally {
      _accountSyncBusy = false;
      notifyListeners();
    }
  }

  Future<void> ensureAnnouncementsLoaded() async {
    if (_announcementsLoading ||
        _announcements.isNotEmpty ||
        _announcementsError != null) {
      return;
    }
    await refreshAnnouncements(force: true);
  }

  Future<void> refreshAnnouncements({bool force = false}) async {
    await ensureLocalData(AppLocalData.announcements);
    await ensureAccountReady();
    if (_announcementsLoading) {
      return;
    }
    if (!force && _announcements.isNotEmpty) {
      return;
    }

    _announcementsLoading = true;
    if (force || _announcements.isEmpty) {
      _announcementsError = null;
    }
    notifyListeners();
    try {
      _announcements = await announcementService.fetchAnnouncements(
        buildInfo: buildInfo,
      );
      _announcementsError = null;
    } catch (error) {
      _announcementsError = friendlyErrorMessage(error);
    } finally {
      _announcementsLoading = false;
      notifyListeners();
    }
  }

  AppAnnouncement? findAnnouncementById(String announcementId) {
    final normalized = announcementId.trim();
    for (final announcement in _announcements) {
      if (announcement.id == normalized) {
        return announcement;
      }
    }
    return null;
  }

  /// Toggles [emoji] on an announcement for the signed-in user.
  ///
  /// Returns `false` (without any network call) when the user is not logged in,
  /// so the UI can prompt them to sign in. The change is applied optimistically
  /// and rolled back if the request fails.
  Future<bool> toggleAnnouncementReaction(
    String announcementId,
    String emoji,
  ) async {
    await ensureAccountReady();
    if (!isAuthenticated) {
      return false;
    }
    final normalizedEmoji = emoji.trim();
    final index = _announcements.indexWhere(
      (announcement) => announcement.id == announcementId,
    );
    if (normalizedEmoji.isEmpty || index < 0) {
      return true;
    }

    final original = _announcements[index];
    _replaceAnnouncement(index, _optimisticToggle(original, normalizedEmoji));
    notifyListeners();

    try {
      final result = await announcementReactionService.toggleReaction(
        announcementId,
        normalizedEmoji,
      );
      // Re-locate: a concurrent refresh may have replaced the list.
      final currentIndex = _announcements.indexWhere(
        (announcement) => announcement.id == announcementId,
      );
      if (currentIndex >= 0) {
        _replaceAnnouncement(
          currentIndex,
          _announcements[currentIndex].copyWith(
            reactions: result.reactions,
            myReactions: result.myReactions,
          ),
        );
        notifyListeners();
      }
      return true;
    } on AuthTokenExpiredException {
      _rollbackAnnouncement(announcementId, original);
      await _forceLocalLogout();
      return false;
    } catch (_) {
      // Surface transient failures via the caller (a SnackBar), not the
      // page-level error banner. The optimistic change is rolled back.
      _rollbackAnnouncement(announcementId, original);
      rethrow;
    }
  }

  AppAnnouncement _optimisticToggle(
    AppAnnouncement announcement,
    String emoji,
  ) {
    final myReactions = Set<String>.from(announcement.myReactions);
    final reactions = List<AnnouncementReaction>.from(announcement.reactions);
    final existingIndex = reactions.indexWhere(
      (reaction) => reaction.emoji == emoji,
    );

    if (myReactions.remove(emoji)) {
      if (existingIndex >= 0) {
        final nextCount = reactions[existingIndex].count - 1;
        if (nextCount <= 0) {
          reactions.removeAt(existingIndex);
        } else {
          reactions[existingIndex] = AnnouncementReaction(
            emoji: emoji,
            count: nextCount,
          );
        }
      }
    } else {
      myReactions.add(emoji);
      if (existingIndex >= 0) {
        reactions[existingIndex] = AnnouncementReaction(
          emoji: emoji,
          count: reactions[existingIndex].count + 1,
        );
      } else {
        reactions.add(AnnouncementReaction(emoji: emoji, count: 1));
      }
    }

    return announcement.copyWith(
      reactions: reactions,
      myReactions: myReactions,
    );
  }

  void _replaceAnnouncement(int index, AppAnnouncement announcement) {
    final next = List<AppAnnouncement>.from(_announcements);
    next[index] = announcement;
    _announcements = next;
  }

  void _rollbackAnnouncement(String announcementId, AppAnnouncement original) {
    final index = _announcements.indexWhere(
      (announcement) => announcement.id == announcementId,
    );
    if (index >= 0) {
      _replaceAnnouncement(index, original);
      notifyListeners();
    }
  }

  AppAnnouncement? nextPendingAnnouncementPopup({
    Set<String> sessionDeferredIds = const <String>{},
  }) {
    final pending = announcementService.pendingPopups(
      _announcements,
      _announcementLocalState,
      sessionDeferredIds: sessionDeferredIds,
    );
    return pending.isEmpty ? null : pending.first;
  }

  Future<void> markAnnouncementListViewed() async {
    await ensureLocalData(AppLocalData.announcements);
    final nextState = announcementService.markListViewed(
      _announcementLocalState,
      _announcements,
    );
    await _updateAnnouncementLocalState(nextState);
  }

  Future<void> markAnnouncementPopupShown(AppAnnouncement announcement) async {
    await ensureLocalData(AppLocalData.announcements);
    final nextState = announcementService.markPopupShown(
      _announcementLocalState,
      announcement,
    );
    await _updateAnnouncementLocalState(nextState);
  }

  Future<void> dismissAnnouncementPopup(AppAnnouncement announcement) async {
    await ensureLocalData(AppLocalData.announcements);
    final nextState = announcementService.dismissPopup(
      _announcementLocalState,
      announcement,
    );
    await _updateAnnouncementLocalState(nextState);
  }

  Future<void> _updateAnnouncementLocalState(
    AnnouncementLocalState nextState,
  ) async {
    if (identical(nextState, _announcementLocalState)) {
      return;
    }
    _announcementLocalState = nextState;
    await storage.saveAnnouncementLocalState(nextState);
    notifyListeners();
  }

  Future<void> refreshDatabaseState() async {
    _checkingDatabase = true;
    notifyListeners();
    try {
      await ensureProviderDatabaseState(_settings.provider, force: true);
      await Future.wait(
        BusProvider.values
            .where((provider) => provider != _settings.provider)
            .map(
              (provider) => ensureProviderDatabaseState(provider, force: true),
            ),
      );
    } finally {
      _checkingDatabase = false;
      notifyListeners();
    }
  }

  Future<void> ensureProviderDatabaseState(
    BusProvider provider, {
    bool force = false,
  }) {
    final pending = _databaseStateLoads[provider];
    if (pending != null) return pending;
    if (!force && _knownDatabaseStates.contains(provider)) {
      return Future<void>.value();
    }
    final load = () async {
      final exists = await repository.databaseExists(provider);
      if (_disposed) return;
      _databaseReadyByProvider[provider] = exists;
      _knownDatabaseStates.add(provider);
      if (provider == _settings.provider) notifyListeners();
    }();
    _databaseStateLoads[provider] = load;
    unawaited(
      load.then<void>(
        (_) => _databaseStateLoads.remove(provider),
        onError: (Object error, StackTrace stackTrace) {
          _databaseStateLoads.remove(provider);
        },
      ),
    );
    return load;
  }

  Future<void> updateProvider(BusProvider provider) async {
    if (!provider.supportsLocalDatabase) {
      provider = BusProvider.tpe;
    }
    final selected = _settings.selectedProviders.toSet();
    selected.add(provider);
    _settings = _settings.copyWith(
      provider: provider,
      selectedProviders: selected.toList(),
    );
    await _persistSettings();
    await analytics.logProviderChanged(
      provider: provider,
      selectedCount: _settings.selectedProviders.length,
    );
    await desktopDiscordPresenceService.refresh(settings: _settings);
    notifyListeners();
    await refreshDatabaseState();
  }

  Future<void> updateSelectedProviders(List<BusProvider> providers) async {
    final normalized = providers
        .where((provider) => provider.supportsLocalDatabase)
        .toSet()
        .toList();
    if (normalized.isEmpty) {
      normalized.add(_settings.provider);
    }

    var provider = _settings.provider;
    if (!normalized.contains(provider)) {
      provider = normalized.first;
    }

    _settings = _settings.copyWith(
      provider: provider,
      selectedProviders: normalized,
    );
    await _persistSettings();
    await analytics.logSelectedProvidersChanged(
      currentProvider: provider,
      selectedCount: normalized.length,
    );
    await desktopDiscordPresenceService.refresh(settings: _settings);
    notifyListeners();
    await refreshDatabaseState();
  }

  Future<void> toggleSelectedProvider(BusProvider provider, bool value) async {
    if (!provider.supportsLocalDatabase) {
      return;
    }
    final next = _settings.selectedProviders.toSet();
    if (value) {
      next.add(provider);
    } else {
      next.remove(provider);
    }

    if (next.isEmpty) {
      next.add(_settings.provider);
    }

    await updateSelectedProviders(next.toList());
  }

  Future<void> setSkipDownloadPrompt(BusProvider provider, bool skip) async {
    if (!provider.supportsLocalDatabase) {
      return;
    }
    final next = _settings.skipDownloadPromptProviders.toSet();
    if (skip) {
      next.add(provider);
    } else {
      next.remove(provider);
    }
    _settings = _settings.copyWith(skipDownloadPromptProviders: next.toList());
    await _persistSettings();
    notifyListeners();
  }

  Future<void> updateThemeMode(ThemeMode themeMode) async {
    _settings = _settings.copyWith(themeMode: themeMode);
    await _persistSettings();
    await analytics.logThemeModeChanged(themeMode);
    notifyListeners();
  }

  Future<void> updateLanguage(Locale? language) async {
    if (_settings.language == language) return;
    _settings = _settings.copyWith(language: language);
    notifyListeners();
    await _persistSettings(scheduleSync: false);
  }

  Future<void> updateInterfaceScale(double scale) async {
    final next = _settings.copyWith(interfaceScale: scale);
    if (_settings.interfaceScale == next.interfaceScale) return;
    _settings = next;
    notifyListeners();
    await _persistSettings(scheduleSync: false);
  }

  Future<void> updateMobileMapProvider(MobileMapProvider provider) async {
    _settings = _settings.copyWith(mobileMapProvider: provider);
    await _persistSettings();
    notifyListeners();
  }

  Future<void> updateWearSyncEnabled(bool value) async {
    final selectedIds = value && _settings.wearSelectedFavoriteIds.isEmpty
        ? _availableWearFavoriteIds()
        : _settings.wearSelectedFavoriteIds;
    _settings = _settings.copyWith(
      wearSyncEnabled: value,
      wearSelectedFavoriteIds: selectedIds,
    );
    await _persistSettings();
    await _syncWearOsSnapshot(requestRefresh: false);
    notifyListeners();
  }

  Future<void> updateWearSelectedFavoriteIds(List<String> ids) async {
    final availableSet = _availableWearFavoriteIds().toSet();
    final normalized = ids
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty && availableSet.contains(item))
        .toSet()
        .toList(growable: false);
    _settings = _settings.copyWith(wearSelectedFavoriteIds: normalized);
    await _persistSettings();
    await _syncWearOsSnapshot(requestRefresh: false);
    notifyListeners();
  }

  Future<void> updateWearSmartSuggestionsEnabled(bool value) async {
    if (_settings.wearSmartSuggestionsEnabled == value) {
      return;
    }
    _settings = _settings.copyWith(wearSmartSuggestionsEnabled: value);
    await _persistSettings();
    await _syncWearOsSnapshot(requestRefresh: false);
    notifyListeners();
  }

  Future<void> updateUseAmoledDark(bool value) async {
    _settings = _settings.copyWith(useAmoledDark: value);
    await _persistSettings();
    await analytics.logAmoledPreferenceChanged(value);
    notifyListeners();
  }

  Future<void> updateSeedColor(Color? color) async {
    if (color != null) {
      _settings = _settings.copyWith(
        colorSource: AppColorSource.custom,
        seedColor: color,
      );
    } else {
      _settings = _settings.copyWith(
        colorSource: AppColorSource.system,
        clearSeedColor: true,
      );
    }
    await _persistSettings();
    await analytics.logSeedColorChanged(usesCustomColor: color != null);
    notifyListeners();
  }

  Future<void> updateColorSource(AppColorSource source) async {
    _settings = _settings.copyWith(
      colorSource: source,
      clearSeedColor: source != AppColorSource.custom,
    );
    await _persistSettings();
    await analytics.logSeedColorChanged(
      usesCustomColor: source == AppColorSource.custom,
    );
    notifyListeners();
  }

  Future<void> updateHomeBackgroundOpacity(double value) async {
    _settings = _settings.copyWith(homeBackgroundOpacity: value);
    await _persistSettings();
    notifyListeners();
  }

  Future<void> updatePageBackgroundImagePath(
    String pageKey,
    String? path,
  ) async {
    final updated = Map<String, String>.from(
      _settings.pageBackgroundImagePaths,
    );
    final updatedOpacities = Map<String, double>.from(
      _settings.pageBackgroundImageOpacities,
    );
    final hasPath = path != null && path.trim().isNotEmpty;
    if (hasPath) {
      updated[pageKey] = path;
    } else {
      updated.remove(pageKey);
      updatedOpacities.remove(pageKey);
    }
    await _saveBackgroundImageSettings(
      paths: updated,
      opacities: updatedOpacities,
    );
    await analytics.logPageBackgroundChanged(
      pageKey: pageKey,
      hasImage: hasPath,
    );
    notifyListeners();
  }

  Future<void> updatePageBackgroundImageOpacity(
    String pageKey,
    double opacity,
  ) async {
    final updated = Map<String, double>.from(
      _settings.pageBackgroundImageOpacities,
    );
    updated[pageKey] = opacity;
    _settings = _settings.copyWith(pageBackgroundImageOpacities: updated);
    await _persistSettings();
    notifyListeners();
  }

  Future<void> updateAllPageBackgroundImageOpacity(double opacity) async {
    if (_settings.pageBackgroundImagePaths.isEmpty) {
      return;
    }

    final updated = Map<String, double>.from(
      _settings.pageBackgroundImageOpacities,
    );
    for (final key in _settings.pageBackgroundImagePaths.keys) {
      updated[key] = opacity;
    }
    _settings = _settings.copyWith(pageBackgroundImageOpacities: updated);
    await _persistSettings();
    notifyListeners();
  }

  Future<void> applyBackgroundImageToAllPages(
    String path,
    double opacity,
  ) async {
    final allKeys = _allPageKeys;
    final existingPaths = Map<String, String>.from(
      _settings.pageBackgroundImagePaths,
    );
    final existingOpacities = Map<String, double>.from(
      _settings.pageBackgroundImageOpacities,
    );
    for (final key in allKeys) {
      existingPaths[key] = path;
      existingOpacities[key] = opacity;
    }
    await _saveBackgroundImageSettings(
      paths: existingPaths,
      opacities: existingOpacities,
    );
    await analytics.logBackgroundImagesApplied(pageCount: allKeys.length);
    notifyListeners();
  }

  Future<void> clearAllBackgroundImages() async {
    await _saveBackgroundImageSettings(paths: const {}, opacities: const {});
    await analytics.logBackgroundImagesCleared();
    notifyListeners();
  }

  static const _allPageKeys = [
    'bus',
    'route_detail',
    'search',
    'favorites',
    'nearby',
    'settings',
  ];

  Future<void> _runBackgroundImageOperation(Future<void> Function() operation) {
    final result = _backgroundImageOperation.then((_) => operation());
    // A failed operation must not poison subsequent background changes.
    _backgroundImageOperation = result.then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {},
    );
    return result;
  }

  Future<void> _saveBackgroundImageSettings({
    required Map<String, String> paths,
    required Map<String, double> opacities,
  }) => _runBackgroundImageOperation(() async {
    final normalizedPaths = await _backgroundImageStore.normalizeSettingsPaths(
      paths,
    );
    final normalizedOpacities = Map<String, double>.from(opacities)
      ..removeWhere((key, _) => !normalizedPaths.containsKey(key));
    _settings = _settings.copyWith(
      pageBackgroundImagePaths: normalizedPaths,
      pageBackgroundImageOpacities: normalizedOpacities,
    );
    await _persistSettings();
  });

  Future<void> updateOverlayOpacity(double value) async {
    _settings = _settings.copyWith(overlayOpacity: value);
    await _persistSettings();
    notifyListeners();
  }

  Future<void> updateAlwaysShowSeconds(bool value) async {
    _settings = _settings.copyWith(alwaysShowSeconds: value);
    await _persistSettings();
    notifyListeners();
  }

  Future<void> updateEnableHapticFeedback(bool value) async {
    _settings = _settings.copyWith(enableHapticFeedback: value);
    await _persistSettings();
    notifyListeners();
  }

  Future<void> updateEnableCompactMode(bool value) async {
    _settings = _settings.copyWith(enableCompactMode: value);
    await _persistSettings();
    notifyListeners();
  }

  Future<void> updateShowWeatherInAppBar(bool value) async {
    _settings = _settings.copyWith(showWeatherInAppBar: value);
    await _persistSettings();
    notifyListeners();
  }

  Future<void> updateEnableSmartRecommendations(bool value) async {
    _settings = _settings.copyWith(enableSmartRecommendations: value);
    await _persistSettings();
    notifyListeners();
  }

  Future<void> updateEnableAutoFavoriteFrequentStops(bool value) async {
    _settings = _settings.copyWith(enableAutoFavoriteFrequentStops: value);
    await _persistSettings();
    notifyListeners();
  }

  Future<void> updateEnableSmartRouteNotifications(bool value) async {
    _settings = _settings.copyWith(enableSmartRouteNotifications: value);
    await _persistSettings();
    await _syncSmartRouteNotifications();
    notifyListeners();
  }

  /// Works out when a reminder is worth sending and hands that to the
  /// platform, which only has to follow it.
  ///
  /// Called whenever something the plan is built from changes. Rebuilds run
  /// one at a time, and one that finds its inputs changed while it was
  /// waiting writes nothing: the rebuild queued behind it will. Otherwise a
  /// rebuild started before the rider cleared their history could finish
  /// after the clearing and write the old plan back.
  ///
  /// The returned future completes once a rebuild that started after this
  /// call has finished.
  Future<void> _syncSmartRouteNotifications() {
    _smartRoutePlanStale = true;
    // Started as a microtask so the drain is recorded before any of it runs:
    // a drain that somehow finished at once would otherwise clear the field
    // before it was set, and leave every later call waiting on a finished
    // drain instead of starting a rebuild.
    return _smartRoutePlanSync ??= Future<void>.microtask(
      _drainSmartRoutePlanSyncs,
    );
  }

  Future<void> _drainSmartRoutePlanSyncs() async {
    try {
      while (true) {
        _smartRoutePlanStale = false;
        try {
          await _syncSmartRouteNotificationsOnce();
        } catch (_) {
          // A rebuild that has been overtaken does not get the last word,
          // failure included: the one after it may well succeed.
          if (!_smartRoutePlanStale) rethrow;
        }
        if (!_smartRoutePlanStale) return;
      }
    } finally {
      // Cleared in the same step as the last check of the flag, so no call
      // can join a drain that has already decided to stop.
      _smartRoutePlanSync = null;
    }
  }

  /// Rebuilds the reminder plan after a change made for some other reason —
  /// favourites, a database, logging out, synced settings. That change has
  /// already happened and is not to be reported as failed because the plan
  /// could not follow it; a rebuild that fails leaves no plan rather than an
  /// outdated one.
  ///
  /// With reminders off there is no plan to keep up to date, unless the
  /// change may be the one that turned them off: [evenIfDisabled].
  Future<void> _refreshSmartRoutePlan({bool evenIfDisabled = false}) async {
    if (!evenIfDisabled && !_settings.enableSmartRouteNotifications) {
      return;
    }
    try {
      await _syncSmartRouteNotifications();
    } catch (_) {
      // See above.
    }
  }

  /// The plan is written before the scheduler is told anything, because the
  /// scheduler decides whether to run at all by looking for one.
  Future<void> _syncSmartRouteNotificationsOnce() async {
    final enabled = _settings.enableSmartRouteNotifications;
    if (AndroidHomeIntegration.supportsSmartRouteNotifications) {
      try {
        if (enabled) {
          await ensureRecommendationDataReady();
          final now = DateTime.now();
          await _resolveSmartRouteIds(now);
          final reminders = await _loadSmartRouteReminders();
          if (_smartRoutePlanStale) {
            return;
          }
          // Read only now, after the last wait, so the plan is of what is
          // current rather than of what was when this rebuild began.
          final plan = SmartRoutePlanner.build(
            profiles: _routeUsageProfiles,
            routeIdOf: (profile) => _smartRouteIds[_smartRouteIdKey(profile)],
            reminders: reminders,
            favoriteProfiles: _favoriteUsageProfiles,
            favorites: _favoriteGroups.values
                .expand((group) => group)
                .whereType<FavoriteStop>(),
            now: now,
          );
          await storage.saveSmartRoutePlan(plan.toJson());
        } else {
          await storage.clearSmartRoutePlan();
        }
      } catch (_) {
        // A plan that could not be brought up to date is one about routes,
        // stops or a history that may no longer be the rider's. None at all
        // is the safer thing to leave behind.
        try {
          await storage.clearSmartRoutePlan();
          await AndroidHomeIntegration.syncSmartRouteNotifications(enabled);
        } catch (_) {
          // The error worth reporting is the first one.
        }
        rethrow;
      }
    }
    if (_smartRoutePlanStale) {
      return;
    }
    await AndroidHomeIntegration.syncSmartRouteNotifications(enabled);
  }

  /// The reminders the background check has shown, for anything that reads
  /// a habit; see [SmartRouteReminder]. None where there is no such check.
  Future<List<SmartRouteReminder>> _loadSmartRouteReminders() async =>
      SmartRouteReminder.parseLog(
        await AndroidHomeIntegration.loadSmartRouteReminderLog(),
      );

  static String _smartRouteIdKey(RouteUsageProfile profile) =>
      '${profile.provider.name}:${profile.routeKey}';

  /// Looks up the route ids the plan will need. Only the route key is kept
  /// with the usage history, and the background worker cannot reverse it.
  ///
  /// A route that cannot be found is asked about again next time rather than
  /// remembered as missing: its database may simply not be downloaded yet.
  Future<void> _resolveSmartRouteIds(DateTime now) async {
    final wanted = <BusProvider, Set<int>>{};
    for (final profile in _routeUsageProfiles) {
      if (!_smartRouteIds.containsKey(_smartRouteIdKey(profile)) &&
          SmartRoutePlanner.isCandidate(profile, now)) {
        (wanted[profile.provider] ??= <int>{}).add(profile.routeKey);
      }
    }
    for (final entry in wanted.entries) {
      try {
        final routeIds = await repository.routeIdsForRouteKeys(
          entry.key,
          entry.value,
        );
        routeIds.forEach((routeKey, routeId) {
          _smartRouteIds['${entry.key.name}:$routeKey'] = routeId;
        });
      } catch (_) {
        // No database for that provider right now; its routes are left out
        // of this plan and tried again with the next one.
      }
    }
  }

  Future<void> updateKeepScreenAwakeOnRouteDetail(bool value) async {
    _settings = _settings.copyWith(keepScreenAwakeOnRouteDetail: value);
    await _persistSettings();
    notifyListeners();
  }

  Future<void> updateEnableRouteBackgroundMonitor(
    bool value, {
    bool markPromptSeen = true,
  }) async {
    _settings = _settings.copyWith(
      enableRouteBackgroundMonitor: value,
      hasSeenRouteBackgroundMonitorPrompt:
          markPromptSeen || _settings.hasSeenRouteBackgroundMonitorPrompt,
    );
    await _persistSettings();
    if (!value) {
      await AndroidTripMonitor.stop();
      await LiveActivityService.endLiveActivity();
    }
    notifyListeners();
  }

  Future<void> updateFavoriteWidgetAutoRefreshMinutes(int value) async {
    _settings = _settings.copyWith(favoriteWidgetAutoRefreshMinutes: value);
    await _persistSettings();
    await AndroidHomeIntegration.updateFavoriteWidgetAutoRefreshMinutes(value);
    notifyListeners();
  }

  Future<void> updateBusUpdateTime(int value) async {
    _settings = _settings.copyWith(busUpdateTime: value);
    await _persistSettings();
    notifyListeners();
  }

  Future<void> updateBusErrorUpdateTime(int value) async {
    _settings = _settings.copyWith(busErrorUpdateTime: value);
    await _persistSettings();
    notifyListeners();
  }

  Future<void> updateMaxHistory(int value) async {
    await ensureRouteHistoryReady();
    _settings = _settings.copyWith(maxHistory: value);
    _history = _history.take(value).toList();
    if (value == 0) {
      await ensureAccountReady();
      await _updateRouteHistoryDevicePayload(history: const []);
    }
    await _persistSettings();
    await storage.saveHistory(_history);
    notifyListeners();
  }

  Future<void> updateAppUpdateChannel(AppUpdateChannel value) async {
    _settings = _settings.copyWith(appUpdateChannel: value);
    await _persistSettings();
    notifyListeners();
  }

  Future<void> updateAppUpdateCheckMode(AppUpdateCheckMode value) async {
    _settings = _settings.copyWith(appUpdateCheckMode: value);
    await _persistSettings();
    notifyListeners();
  }

  Future<void> updateDatabaseAutoUpdateMode(
    DatabaseAutoUpdateMode value,
  ) async {
    _settings = _settings.copyWith(databaseAutoUpdateMode: value);
    await _persistSettings();
    notifyListeners();
  }

  Future<void> updateDesktopDiscordPresenceEnabled(bool value) async {
    _settings = _settings.copyWith(desktopDiscordPresenceEnabled: value);
    await _persistSettings();
    notifyListeners();
    await desktopDiscordPresenceService.refresh(settings: _settings);
  }

  Future<void> updateAndroidDiscordPresenceEnabled(bool value) async {
    _settings = _settings.copyWith(androidDiscordPresenceEnabled: value);
    await _persistSettings();
    notifyListeners();
    await desktopDiscordPresenceService.refresh(settings: _settings);
  }

  Future<void> updateDesktopDiscordShowProvider(bool value) async {
    _settings = _settings.copyWith(desktopDiscordShowProvider: value);
    await _persistSettings();
    notifyListeners();
    await desktopDiscordPresenceService.refresh(settings: _settings);
  }

  Future<void> updateDesktopDiscordShowScreen(bool value) async {
    _settings = _settings.copyWith(desktopDiscordShowScreen: value);
    await _persistSettings();
    notifyListeners();
    await desktopDiscordPresenceService.refresh(settings: _settings);
  }

  Future<void> updateDesktopDiscordShowRouteName(bool value) async {
    _settings = _settings.copyWith(desktopDiscordShowRouteName: value);
    await _persistSettings();
    notifyListeners();
    await desktopDiscordPresenceService.refresh(settings: _settings);
  }

  Future<void> completeOnboarding() async {
    _settings = _settings.copyWith(hasCompletedOnboarding: true);
    await _persistSettings();
    notifyListeners();
  }

  Future<void> setOnboardingCompleted(bool value) async {
    _settings = _settings.copyWith(hasCompletedOnboarding: value);
    await _persistSettings();
    notifyListeners();
  }

  Future<void> updateEnableAds(bool value) async {
    _settings = _settings.copyWith(enableAds: value);
    await _persistSettings();
    notifyListeners();
  }

  Future<void> updateAdDensity(int value) async {
    _settings = _settings.copyWith(adDensity: value);
    await _persistSettings();
    notifyListeners();
  }

  Future<void> downloadCurrentProviderDatabase() async {
    return downloadProviderDatabase(_settings.provider);
  }

  Future<void> downloadProviderDatabase(BusProvider provider) async {
    await downloadProviderDatabases([provider]);
  }

  Future<void> deleteProviderDatabase(BusProvider provider) async {
    await repository.deleteProviderDatabase(provider);
    _databaseReadyByProvider = {..._databaseReadyByProvider, provider: false};
    _pendingDatabaseUpdates = {
      for (final entry in _pendingDatabaseUpdates.entries)
        if (entry.key != provider) entry.key: entry.value,
    };

    final selected = _settings.selectedProviders.toSet();
    selected.remove(provider);
    if (selected.isEmpty) {
      selected.add(
        _settings.provider == provider ? BusProvider.tpe : _settings.provider,
      );
    }

    var active = _settings.provider;
    if (active == provider || !selected.contains(active)) {
      active = selected.first;
    }

    _settings = _settings.copyWith(
      provider: active,
      selectedProviders: selected.toList(),
    );
    await _persistSettings();
    notifyListeners();
  }

  Future<Map<BusProvider, int?>> checkDatabaseUpdates({
    Iterable<BusProvider>? providers,
  }) async {
    final targetProviders = (providers ?? _settings.selectedProviders)
        .where((provider) => provider.supportsLocalDatabase)
        .toList();
    final updates = await repository.checkForUpdates(
      providers: targetProviders,
    );
    final nextPending = {..._pendingDatabaseUpdates};
    for (final provider in targetProviders) {
      final version = updates[provider];
      if (version == null) {
        nextPending.remove(provider);
      } else {
        nextPending[provider] = version;
      }
    }
    _pendingDatabaseUpdates = nextPending;
    notifyListeners();
    return updates;
  }

  Future<AppUpdateCheckResult> checkForAppUpdate({
    AppUpdateChannel? channel,
  }) async {
    if (kIsWeb) {
      // Web updates ship via deployment (service worker + WebUpdateChecker),
      // not GitHub releases – don't query the GitHub API.
      return const AppUpdateCheckResult(
        status: AppUpdateStatus.unavailable,
        message: '網頁版由部署自動更新。',
      );
    }
    if (AppBuildInfo.isAabBuild) {
      return const AppUpdateCheckResult(
        status: AppUpdateStatus.unavailable,
        message: 'Google Play 版本由商店自動更新。',
      );
    }
    if (_checkingAppUpdate) {
      return _lastAppUpdateResult ??
          const AppUpdateCheckResult(
            status: AppUpdateStatus.unavailable,
            message: '正在檢查 App 更新，請稍後再試。',
          );
    }

    _checkingAppUpdate = true;
    notifyListeners();
    try {
      final result = await appUpdateService.checkForUpdates(
        channel ?? _settings.appUpdateChannel,
      );
      _lastAppUpdateResult = result;
      await analytics.logAppUpdateChecked(
        channel: (channel ?? _settings.appUpdateChannel).name,
        status: result.status.name,
      );
      return result;
    } finally {
      _checkingAppUpdate = false;
      notifyListeners();
    }
  }

  Future<AppUpdateCheckResult?> maybeCheckForAppUpdateOnLaunch() async {
    if (isSuperAlphaBuild || kIsWeb || AppBuildInfo.isAabBuild) {
      return null;
    }
    if (_startupAppUpdateChecked ||
        _settings.appUpdateCheckMode == AppUpdateCheckMode.off) {
      return null;
    }
    _startupAppUpdateChecked = true;
    return checkForAppUpdate();
  }

  Future<DatabaseStartupCheckResult?>
  maybeCheckForDatabaseUpdatesOnLaunch() async {
    if (_startupDatabaseUpdateChecked || kIsWeb) {
      return null;
    }
    _startupDatabaseUpdateChecked = true;

    final updates = await checkDatabaseUpdates();
    final availableUpdates = <BusProvider, int>{};
    for (final entry in updates.entries) {
      final version = entry.value;
      if (version != null) {
        availableUpdates[entry.key] = version;
      }
    }

    final connectionKind = await _resolveDatabaseConnectionKind();
    // Desktop platforms always auto-download database updates regardless of
    // the saved mode, since they typically have stable Wi-Fi/Ethernet and
    // Connectivity detection may not work reliably on desktop.
    final isDesktop =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.linux ||
            defaultTargetPlatform == TargetPlatform.macOS);
    return DatabaseStartupCheckResult(
      mode: isDesktop
          ? DatabaseAutoUpdateMode.always
          : _settings.databaseAutoUpdateMode,
      updates: availableUpdates,
      connectionKind: connectionKind,
    );
  }

  Future<AppUpdateInstallResult> installAppUpdate(
    AppUpdateInfo update, {
    AppUpdateInstallProgressCallback? onProgress,
  }) {
    return appUpdateInstaller.installUpdate(update, onProgress: onProgress);
  }

  Future<int?> currentProviderLocalVersion() {
    return repository.getLocalVersion(_settings.provider);
  }

  Future<int?> localVersionForProvider(BusProvider provider) {
    return repository.getLocalVersion(provider);
  }

  Future<void> downloadSelectedProviderDatabases() async {
    await downloadProviderDatabases(_settings.selectedProviders);
  }

  Future<void> downloadProviderDatabases(
    Iterable<BusProvider> providers,
  ) async {
    final targets = providers
        .where((provider) => provider.supportsLocalDatabase)
        .toSet()
        .toList();
    if (targets.isEmpty) {
      return;
    }
    _downloadingDatabase = true;
    notifyListeners();
    var downloadedAny = false;
    try {
      for (final provider in targets) {
        await repository.downloadDatabase(provider);
        downloadedAny = true;
        _databaseReadyByProvider = {
          ..._databaseReadyByProvider,
          provider: true,
        };
        _pendingDatabaseUpdates = {
          for (final entry in _pendingDatabaseUpdates.entries)
            if (entry.key != provider) entry.key: entry.value,
        };
      }
      await analytics.logDatabasesDownloaded(
        providerCount: targets.length,
        includesCurrentProvider: targets.contains(_settings.provider),
      );
    } finally {
      _downloadingDatabase = false;
      notifyListeners();
      if (downloadedAny) {
        // Routes that could not be named without the database were left out
        // of the reminder plan. Nothing else would put them back before the
        // app is next used, which for a reminder may be too late.
        await _refreshSmartRoutePlan();
      }
    }
  }

  Future<void> updateSelectedProviderDatabasesIfNeeded() async {
    final updates = await checkDatabaseUpdates();
    final targets = updates.entries
        .where((entry) => entry.value != null)
        .map((entry) => entry.key)
        .toList();
    if (targets.isEmpty) {
      return;
    }
    await downloadProviderDatabases(targets);
  }

  Future<List<RouteSummary>> searchRoutes(
    String query, {
    BusProvider? provider,
  }) async {
    final targetProvider = provider ?? _settings.provider;
    await ensureProviderDatabaseState(targetProvider);
    if (isDatabaseReady(targetProvider)) {
      return repository.searchRoutes(query, provider: targetProvider);
    }
    return repository.searchRoutesFromApi(query, provider: targetProvider);
  }

  Future<List<RouteSummary>> searchRoutesAcrossSelected(String query) async {
    if (kIsWeb) {
      try {
        return await repository.searchRoutesAcrossApi(query);
      } catch (_) {
        // Fall back to per-provider API search until the global route search
        // endpoint is available everywhere.
      }
    }

    final results = <RouteSummary>[];
    for (final provider in searchProviders) {
      await ensureProviderDatabaseState(provider);
      if (isDatabaseReady(provider)) {
        results.addAll(
          await repository.searchRoutes(query, provider: provider),
        );
      } else {
        results.addAll(
          await repository.searchRoutesFromApi(query, provider: provider),
        );
      }
    }

    return results;
  }

  Future<List<StopRouteSearchResult>> searchRoutesByStopAcrossSelected(
    String query,
  ) async {
    if (kIsWeb) return searchRoutesByStopFromApi(query);
    final results = <StopRouteSearchResult>[];
    final remoteProviders = <BusProvider>[];
    for (final provider in searchProviders) {
      await ensureProviderDatabaseState(provider);
      if (!isDatabaseReady(provider)) {
        remoteProviders.add(provider);
        continue;
      }
      results.addAll(
        await repository.searchRoutesByStopName(query, provider: provider),
      );
    }
    if (remoteProviders.isNotEmpty) {
      results.addAll(
        await searchRoutesByStopFromApi(query, providers: remoteProviders),
      );
    }
    return results;
  }

  /// Finds every route that serves a stop name regardless of which city
  /// manages the route. Cities whose local database is ready are searched
  /// locally; the rest (and the whole lookup on web) go through the API, so a
  /// route from a neighbouring city is listed even when that city's data was
  /// never downloaded. The [current] provider is searched first and its errors
  /// propagate; failures for other cities are skipped.
  Future<List<StopRouteSearchResult>> searchRoutesByStopAcrossAllProviders(
    String query, {
    required BusProvider current,
  }) async {
    if (kIsWeb) return searchRoutesByStopFromApi(query);
    final results = <StopRouteSearchResult>[
      ...await repository.searchRoutesByStopName(query, provider: current),
    ];
    final remoteProviders = <BusProvider>[];
    for (final provider in BusProvider.values) {
      if (provider == current) continue;
      if (!provider.supportsLocalDatabase) {
        // Intercity has no local database; it is only reachable via the API.
        remoteProviders.add(provider);
        continue;
      }
      try {
        await ensureProviderDatabaseState(provider);
        if (!isDatabaseReady(provider)) {
          remoteProviders.add(provider);
          continue;
        }
        results.addAll(
          await repository.searchRoutesByStopName(query, provider: provider),
        );
      } catch (error) {
        debugPrint('Stop route lookup skipped for ${provider.name}: $error');
      }
    }
    if (remoteProviders.isNotEmpty) {
      try {
        results.addAll(
          await searchRoutesByStopFromApi(query, providers: remoteProviders),
        );
      } catch (error) {
        debugPrint('Stop route API lookup error: $error');
      }
    }
    return results;
  }

  Future<List<StopRouteSearchResult>> searchRoutesByStopFromApi(
    String query, {
    Iterable<BusProvider>? providers,
  }) => repository.searchRoutesByStopFromApi(query, providers: providers);

  Future<List<StopRouteSearchResult>> searchRoutesByStop(
    String query, {
    required BusProvider provider,
  }) {
    return repository.searchRoutesByStopName(query, provider: provider);
  }

  Future<List<RouteSummary>> searchRoutesViaApi(
    String query, {
    required BusProvider provider,
  }) {
    return repository.searchRoutesFromApi(query, provider: provider);
  }

  Stream<RouteDetailUpdate> watchRouteDetail(
    int routeKey, {
    BusProvider? provider,
    String? routeIdHint,
    String? routeNameHint,
    bool includeFamily = true,
  }) => repository.watchRouteDetail(
    routeKey,
    provider: provider ?? _settings.provider,
    routeIdHint: routeIdHint,
    routeNameHint: routeNameHint,
    includeFamily: includeFamily,
  );

  Future<RouteDetailData> getRouteDetail(
    int routeKey, {
    BusProvider? provider,
    String? routeIdHint,
    String? routeNameHint,
  }) {
    return repository.getCompleteRouteFamilyBusInfo(
      routeKey,
      provider: provider ?? _settings.provider,
      routeIdHint: routeIdHint,
      routeNameHint: routeNameHint,
    );
  }

  Future<RouteDetailData> getPrimaryRouteDetail(
    int routeKey, {
    BusProvider? provider,
    String? routeIdHint,
    String? routeNameHint,
  }) {
    return repository.getCompleteBusInfo(
      routeKey,
      provider: provider ?? _settings.provider,
      routeIdHint: routeIdHint,
      routeNameHint: routeNameHint,
    );
  }

  Future<RouteDetailData> getRouteTopology(
    int routeKey, {
    BusProvider? provider,
    String? routeIdHint,
    String? routeNameHint,
  }) {
    return repository.getRouteTopology(
      routeKey,
      provider: provider ?? _settings.provider,
      routeIdHint: routeIdHint,
      routeNameHint: routeNameHint,
    );
  }

  Future<RouteDetailData> enrichRouteWithFamily(
    RouteDetailData selected, {
    required BusProvider provider,
  }) {
    return repository.enrichRouteWithFamily(selected, provider: provider);
  }

  Future<List<StopInfo>> getStopsByRoute(
    int routeKey, {
    required BusProvider provider,
    String? routeIdHint,
  }) {
    return repository.getStopsByRoute(
      routeKey,
      provider: provider,
      routeIdHint: routeIdHint,
    );
  }

  Future<List<RouteAlert>> getRouteAlerts(String routeId) {
    return repository.fetchRouteAlerts(routeId);
  }

  Set<String> readRouteAlertIdsForRoute(String routeId) {
    final normalizedRouteId = routeId.trim();
    if (normalizedRouteId.isEmpty) {
      return const <String>{};
    }
    return _settings.readRouteAlerts
        .where((entry) => entry.routeId == normalizedRouteId)
        .map((entry) => entry.alertId)
        .toSet();
  }

  Future<void> syncReadRouteAlertsForRoute(
    String routeId, {
    required Iterable<String> activeAlertIds,
    Iterable<String> markAsReadAlertIds = const <String>[],
  }) async {
    final normalizedRouteId = routeId.trim();
    if (normalizedRouteId.isEmpty) {
      return;
    }

    final activeIds = activeAlertIds
        .map((alertId) => alertId.trim())
        .where((alertId) => alertId.isNotEmpty)
        .toSet();
    final readIdsToAdd = markAsReadAlertIds
        .map((alertId) => alertId.trim())
        .where((alertId) => alertId.isNotEmpty && activeIds.contains(alertId))
        .toSet();

    final nextReadRouteAlerts = <ReadRouteAlert>[];
    final seenAlertIdsForRoute = <String>{};

    for (final entry in _settings.readRouteAlerts) {
      if (entry.routeId != normalizedRouteId) {
        nextReadRouteAlerts.add(entry);
        continue;
      }
      if (activeIds.contains(entry.alertId) &&
          seenAlertIdsForRoute.add(entry.alertId)) {
        nextReadRouteAlerts.add(entry);
      }
    }

    for (final alertId in readIdsToAdd) {
      if (seenAlertIdsForRoute.add(alertId)) {
        nextReadRouteAlerts.add(
          ReadRouteAlert(routeId: normalizedRouteId, alertId: alertId),
        );
      }
    }

    if (listEquals(_settings.readRouteAlerts, nextReadRouteAlerts)) {
      return;
    }

    _settings = _settings.copyWith(readRouteAlerts: nextReadRouteAlerts);
    await _persistSettings();
    notifyListeners();
  }

  Future<List<NearbyStopResult>> getNearbyStops({
    required double latitude,
    required double longitude,
    BusProvider? provider,
    double radiusMeters = 500,
    int limit = 20,
  }) async {
    final targetProvider =
        provider ??
        nearestBusProvider(latitude: latitude, longitude: longitude);
    return repository.fetchNearbyStops(
      provider: targetProvider,
      latitude: latitude,
      longitude: longitude,
      radiusMeters: radiusMeters,
      limit: limit,
    );
  }

  Future<List<NearbyStopResult>> completeNearbyStopGroups({
    required double latitude,
    required double longitude,
    required List<NearbyStopResult> seedResults,
    BusProvider? provider,
    double radiusMeters = 500,
  }) async {
    final targetProvider =
        provider ??
        nearestBusProvider(latitude: latitude, longitude: longitude);
    return repository.completeNearbyStopGroups(
      provider: targetProvider,
      latitude: latitude,
      longitude: longitude,
      seedResults: seedResults,
      radiusMeters: radiusMeters,
    );
  }

  Future<SearchHistoryEntry?> addHistoryEntry(
    RouteSummary route, {
    required BusProvider provider,
    int? pathId,
    String? pathName,
    int? boardingStopId,
    String? boardingStopName,
    int? destinationPathId,
    int? destinationStopId,
    String? destinationStopName,
  }) async {
    await ensureRouteHistoryReady();
    await ensureAccountReady();
    _history = _history
        .where(
          (entry) =>
              !(entry.provider == provider &&
                  entry.routeKey == route.routeKey &&
                  (entry.pathId == pathId ||
                      (pathId != null && entry.pathId == null))),
        )
        .toList();
    _history.insert(
      0,
      SearchHistoryEntry(
        provider: provider,
        routeKey: route.routeKey,
        routeName: route.routeName,
        routeId: route.routeId,
        pathId: pathId,
        pathName: pathName?.trim().isNotEmpty == true
            ? pathName!.trim()
            : route.description.trim().isNotEmpty
            ? route.description.trim()
            : null,
        boardingStopId: boardingStopId,
        boardingStopName: boardingStopName?.trim().isNotEmpty == true
            ? boardingStopName!.trim()
            : null,
        destinationPathId: destinationPathId,
        destinationStopId: destinationStopId,
        destinationStopName: destinationStopName?.trim().isNotEmpty == true
            ? destinationStopName!.trim()
            : null,
        timestampMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    _history = _history.take(_settings.maxHistory).toList();
    final entry = _history.firstOrNull;
    await storage.saveHistory(_history);
    if (entry != null && _history.contains(entry)) {
      await _recordSyncedHistoryEntry(entry);
    }
    notifyListeners();
    return entry;
  }

  Future<SearchHistoryEntry?> updateLatestHistoryDestination({
    required BusProvider provider,
    required int routeKey,
    required int departurePathId,
    String? departurePathName,
    FutureOr<SearchHistoryEntry?>? openedEntry,
    required int boardingStopId,
    required String boardingStopName,
    required int destinationPathId,
    required int destinationStopId,
    required String destinationStopName,
  }) async {
    final opened = await openedEntry;
    if (openedEntry != null && opened == null) return null;
    await ensureRouteHistoryReady();
    await ensureAccountReady();
    bool sameRoute(SearchHistoryEntry entry) =>
        entry.provider == provider && entry.routeKey == routeKey;
    bool sameDirection(SearchHistoryEntry entry) =>
        sameRoute(entry) && entry.departurePathId == departurePathId;

    // Only the opened visit can move to a different direction. Sync may have
    // recreated it, but a cleared or replaced visit must never be recreated.
    var index = opened == null
        ? _history.indexWhere(
            (entry) =>
                sameDirection(entry) && entry.boardingStopId == boardingStopId,
          )
        : _history.indexWhere(
            (entry) =>
                identical(entry, opened) ||
                (routeHistorySyncEnabled &&
                    entry.visitKey == opened.visitKey &&
                    _compareVisitEdits(entry, opened) == 0),
          );
    if (opened == null && index == -1) {
      index = _history.indexWhere(
        (entry) => sameDirection(entry) && entry.boardingStopId == null,
      );
    }
    if (index == -1 || !sameRoute(_history[index])) return null;
    final previous = _history[index];
    // A newer search protects its direction, not the rest of this visit.
    // Keep the original handle in the route screen's chain of pending edits.
    if (_history.take(index).any(sameDirection)) return previous;

    final updated = SearchHistoryEntry(
      provider: previous.provider,
      routeKey: previous.routeKey,
      routeName: previous.routeName,
      routeId: previous.routeId,
      departurePathId: departurePathId,
      departurePathName:
          departurePathName ??
          (previous.pathId == departurePathId ? previous.pathName : null),
      boardingStopId: boardingStopId,
      boardingStopName: boardingStopName,
      destinationPathId: destinationPathId,
      destinationStopId: destinationStopId,
      destinationStopName: destinationStopName,
      timestampMs: previous.timestampMs,
      visitPathId: previous.visitPathId,
      visitRevision: _tracksDeviceRouteHistory ? previous.visitRevision + 1 : 0,
      visitEditedAtMs: _tracksDeviceRouteHistory
          ? DateTime.now().millisecondsSinceEpoch
          : 0,
    );
    _history = [
      for (final entry in _history)
        if (identical(entry, previous))
          updated
        else if (!sameDirection(entry))
          entry,
    ];
    await storage.saveHistory(_history);
    if (_history.contains(updated)) {
      await _recordSyncedHistoryEntry(updated);
    }
    notifyListeners();
    return updated;
  }

  Future<void> recordDestinationChoice({
    required BusProvider provider,
    required int routeKey,
    required int departurePathId,
    required int boardingStopId,
    required int destinationPathId,
    required int destinationStopId,
    required String destinationStopName,
    DateTime? selectedAt,
  }) async {
    final timestamp = selectedAt ?? DateTime.now();
    await ensureRouteHistoryReady();
    await ensureAccountReady();
    _destinationChoiceProfiles = _buildUpdatedDestinationChoiceProfiles(
      source: _destinationChoiceProfiles,
      provider: provider,
      routeKey: routeKey,
      departurePathId: departurePathId,
      boardingStopId: boardingStopId,
      destinationPathId: destinationPathId,
      destinationStopId: destinationStopId,
      destinationStopName: destinationStopName,
      timestamp: timestamp,
    );
    await storage.saveDestinationChoiceProfiles(_destinationChoiceProfiles);
    await _recordSyncedDestinationChoice(
      provider: provider,
      routeKey: routeKey,
      departurePathId: departurePathId,
      boardingStopId: boardingStopId,
      destinationPathId: destinationPathId,
      destinationStopId: destinationStopId,
      destinationStopName: destinationStopName,
      timestamp: timestamp,
    );
  }

  List<DestinationChoiceProfile> _buildUpdatedDestinationChoiceProfiles({
    required List<DestinationChoiceProfile> source,
    required BusProvider provider,
    required int routeKey,
    required int departurePathId,
    required int boardingStopId,
    required int destinationPathId,
    required int destinationStopId,
    required String destinationStopName,
    required DateTime timestamp,
  }) {
    var found = false;
    final next = <DestinationChoiceProfile>[];
    for (final profile in source) {
      if (profile.provider == provider &&
          profile.routeKey == routeKey &&
          profile.departurePathId == departurePathId &&
          profile.boardingStopId == boardingStopId &&
          profile.destinationPathId == destinationPathId &&
          profile.destinationStopId == destinationStopId) {
        next.add(
          profile.recordSelection(
            timestamp,
            destinationStopName: destinationStopName,
          ),
        );
        found = true;
      } else {
        next.add(profile);
      }
    }
    if (!found) {
      next.add(
        DestinationChoiceProfile(
          provider: provider,
          routeKey: routeKey,
          departurePathId: departurePathId,
          boardingStopId: boardingStopId,
          destinationPathId: destinationPathId,
          destinationStopId: destinationStopId,
          destinationStopName: destinationStopName.trim(),
          selectionTimestampsMs: [timestamp.millisecondsSinceEpoch],
        ),
      );
    }
    return next;
  }

  DestinationChoiceProfile? learnedDestinationChoice({
    required BusProvider provider,
    required int routeKey,
    required int departurePathId,
    required int boardingStopId,
    DateTime? now,
  }) {
    final referenceTime = now ?? DateTime.now();
    DestinationChoiceProfile? best;
    for (final profile in _destinationChoiceProfiles) {
      if (profile.provider != provider ||
          profile.routeKey != routeKey ||
          profile.departurePathId != departurePathId ||
          profile.boardingStopId != boardingStopId ||
          profile.selectionCount(now: referenceTime) <
              _autoDestinationChoiceThreshold) {
        continue;
      }
      if (best == null ||
          profile.lastSelectedAtMs(now: referenceTime) >
              best.lastSelectedAtMs(now: referenceTime)) {
        best = profile;
      }
    }
    return best;
  }

  Future<void> clearHistory() async {
    await ensureRouteHistoryReady();
    await ensureAccountReady();
    _history = [];
    await storage.saveHistory(_history);
    await _updateRouteHistoryDevicePayload(history: const []);
    notifyListeners();
  }

  Future<void> clearRouteUsageProfiles() async {
    await ensureRouteHistoryReady();
    await ensureLocalData(AppLocalData.smartUsage);
    await ensureAccountReady();
    _routeUsageProfiles = const [];
    _favoriteUsageProfiles = const [];
    _stopVisitProfiles = const [];
    _destinationChoiceProfiles = const [];
    // Each step removes part of what was learned, so each is tried whatever
    // becomes of the others; the first failure is reported once all have
    // been. The reminder log goes before the plan is rebuilt, so the new
    // plan is not made from it.
    final failures = <(Object, StackTrace)>[];
    Future<void> attempt(Future<void> Function() step) async {
      try {
        await step();
      } catch (error, stackTrace) {
        failures.add((error, stackTrace));
      }
    }

    await attempt(() => storage.saveRouteUsageProfiles(const []));
    await attempt(() => storage.saveFavoriteUsageProfiles(const []));
    await attempt(() => storage.saveStopVisitProfiles(const []));
    await attempt(() => storage.saveDestinationChoiceProfiles(const []));
    await attempt(
      () => _updateRouteHistoryDevicePayload(
        profiles: const [],
        destinationChoices: const [],
      ),
    );
    // Which routes a reminder went out for, and when, was learned too.
    await attempt(AndroidHomeIntegration.forgetSmartRouteReminders);
    await attempt(_syncSmartRouteNotifications);
    unawaited(_pushSmartSuggestionToWearOsIfNeeded());
    notifyListeners();
    if (failures.isNotEmpty) {
      Error.throwWithStackTrace(failures.first.$1, failures.first.$2);
    }
  }

  Future<void> clearRouteSelectionHistory() async {
    await ensureRouteHistoryReady();
    await ensureLocalData(AppLocalData.smartUsage);
    await ensureAccountReady();
    _routeUsageProfiles =
        _routeUsageProfiles
            .map((profile) => profile.clearSelections())
            .where((profile) => profile.totalInteractions > 0)
            .toList()
          ..sort(_compareRouteUsageProfiles);
    _favoriteUsageProfiles = const [];
    _stopVisitProfiles = const [];
    _destinationChoiceProfiles = const [];
    final clearedAtMs = math.max(
      DateTime.now().millisecondsSinceEpoch,
      (_selectionHistoryClearedAtMs ?? 0) + 1,
    );
    _selectionHistoryClearedAtMs = clearedAtMs;
    _accountSyncLocalState = _accountSyncLocalState.copyWith(
      routeHistorySelectionHistoryClearedAtMs: clearedAtMs,
    );
    await _saveAccountSyncLocalState();
    await _persistSmartRouteProfiles();
    await storage.saveDestinationChoiceProfiles(const []);
    final deviceProfiles = _profilesFromRouteHistoryDevice(
      _accountSyncLocalState.routeHistoryDevicePayload,
    ).map((profile) => profile.clearSelections()).toList(growable: false);
    await _updateRouteHistoryDevicePayload(
      profiles: deviceProfiles,
      destinationChoices: const [],
      selectionHistoryClearedAtMs: clearedAtMs,
    );
  }

  Future<FavoriteStop?> recordRouteSelection({
    required BusProvider provider,
    required int routeKey,
    required String routeName,
    FavoriteStop? favorite,
    DateTime? selectedAt,
    String source = 'unknown',
    int? pathId,
    int? stopId,
    String? stopName,
  }) async {
    final timestamp = selectedAt ?? DateTime.now();
    await ensureRouteHistoryReady();
    await ensureLocalData(AppLocalData.smartUsage);
    await ensureFavoritesReady();
    await ensureAccountReady();
    _routeUsageProfiles = _buildUpdatedRouteUsageProfiles(
      provider: provider,
      routeKey: routeKey,
      pathId: pathId,
      record: (profile) =>
          profile.recordSelection(timestamp, routeName: routeName),
      create: () => RouteUsageProfile(
        provider: provider,
        routeKey: routeKey,
        pathId: pathId,
        routeName: routeName.trim(),
        totalOpens: 0,
        lastOpenedAtMs: 0,
        selectionTimestampsMs: <int>[timestamp.millisecondsSinceEpoch],
      ),
    );
    final selectedFavorite =
        favorite != null &&
            favorite.provider == provider &&
            favorite.routeKey == routeKey
        ? favorite
        : null;
    if (selectedFavorite != null) {
      _favoriteUsageProfiles = _buildUpdatedFavoriteUsageProfiles(
        selectedFavorite,
        timestamp,
      );
    }

    FavoriteStop? autoFavorited;
    if (pathId != null && stopId != null) {
      autoFavorited = await _recordStopVisitAndMaybeAutoFavorite(
        provider: provider,
        routeKey: routeKey,
        routeName: routeName,
        pathId: pathId,
        stopId: stopId,
        stopName: stopName,
        timestamp: timestamp,
      );
    }

    await _persistSmartRouteProfiles(
      favoriteUsageChanged: selectedFavorite != null,
      stopVisitsChanged: pathId != null && stopId != null,
    );
    await _recordSyncedRouteUsage(
      provider: provider,
      routeKey: routeKey,
      routeName: routeName,
      timestamp: timestamp,
      selection: true,
      pathId: pathId,
    );
    await analytics.logRouteSelected(
      provider: provider,
      routeKey: routeKey,
      source: source,
    );
    return autoFavorited;
  }

  /// Records a visit to a specific stop (regardless of favorite status) and,
  /// if [enableAutoFavoriteFrequentStops] is on and the stop isn't already
  /// favorited, promotes it into the [autoFavoriteGroupName] group once it's
  /// been visited [_autoFavoriteStopVisitThreshold] times recently.
  Future<FavoriteStop?> _recordStopVisitAndMaybeAutoFavorite({
    required BusProvider provider,
    required int routeKey,
    required String routeName,
    required int pathId,
    required int stopId,
    required String? stopName,
    required DateTime timestamp,
  }) async {
    FavoriteUsageProfile? updatedProfile;
    final next = <FavoriteUsageProfile>[];
    var found = false;
    for (final profile in _stopVisitProfiles) {
      if (profile.provider == provider &&
          profile.routeKey == routeKey &&
          profile.pathId == pathId &&
          profile.stopId == stopId) {
        updatedProfile = profile.recordSelection(timestamp);
        next.add(updatedProfile);
        found = true;
      } else {
        next.add(profile);
      }
    }
    if (!found) {
      updatedProfile = FavoriteUsageProfile(
        provider: provider,
        routeKey: routeKey,
        pathId: pathId,
        stopId: stopId,
        selectionTimestampsMs: <int>[timestamp.millisecondsSinceEpoch],
      );
      next.add(updatedProfile);
    }
    _stopVisitProfiles = next;

    if (!_settings.enableAutoFavoriteFrequentStops || updatedProfile == null) {
      return null;
    }
    if (updatedProfile.totalSelectionsAt() < _autoFavoriteStopVisitThreshold) {
      return null;
    }
    final alreadyFavorited = _favoriteGroups.values.any(
      (group) => group.any(
        (item) =>
            item is FavoriteStop &&
            item.provider == provider &&
            item.routeKey == routeKey &&
            item.pathId == pathId &&
            item.stopId == stopId,
      ),
    );
    if (alreadyFavorited) {
      return null;
    }

    try {
      await addFavoriteStop(
        FavoriteStop(
          provider: provider,
          routeKey: routeKey,
          pathId: pathId,
          stopId: stopId,
          routeName: routeName.trim(),
          stopName: stopName?.trim().isNotEmpty == true
              ? stopName!.trim()
              : null,
        ),
        groupName: autoFavoriteGroupName,
      );
    } on FavoriteGroupFullException {
      return null;
    }
    return _favoriteGroups[autoFavoriteGroupName]
        ?.whereType<FavoriteStop>()
        .firstWhere(
          (item) =>
              item.provider == provider &&
              item.routeKey == routeKey &&
              item.pathId == pathId &&
              item.stopId == stopId,
        );
  }

  /// Records that a route page was open long enough to count as a use.
  ///
  /// [stopId] is the stop the rider was looking at, if the page knew one. It
  /// is what lets a reminder watch the right stop without the device's
  /// location.
  Future<void> recordRouteVisit(
    RouteSummary route, {
    required BusProvider provider,
    DateTime? openedAt,
    int? pathId,
    int? stopId,
  }) async {
    final timestamp = openedAt ?? DateTime.now();
    await ensureRouteHistoryReady();
    await ensureAccountReady();
    _routeUsageProfiles = _buildUpdatedRouteUsageProfiles(
      provider: provider,
      routeKey: route.routeKey,
      pathId: pathId,
      record: (profile) => profile.recordOpen(
        timestamp,
        routeName: route.routeName,
        stopId: stopId,
      ),
      create: () => _newlyOpenedRouteProfile(
        provider: provider,
        routeKey: route.routeKey,
        pathId: pathId,
        routeName: route.routeName,
        timestamp: timestamp,
        stopId: stopId,
      ),
    );
    await _persistSmartRouteProfiles(
      favoriteUsageChanged: false,
      stopVisitsChanged: false,
    );
    await _recordSyncedRouteUsage(
      provider: provider,
      routeKey: route.routeKey,
      routeName: route.routeName,
      timestamp: timestamp,
      selection: false,
      pathId: pathId,
      stopId: stopId,
    );
    await analytics.logRouteVisit(provider: provider, routeKey: route.routeKey);
  }

  RouteUsageProfile _newlyOpenedRouteProfile({
    required BusProvider provider,
    required int routeKey,
    required int? pathId,
    required String routeName,
    required DateTime timestamp,
    required int? stopId,
  }) {
    return RouteUsageProfile(
      provider: provider,
      routeKey: routeKey,
      pathId: pathId,
      routeName: routeName,
      totalOpens: 0,
      lastOpenedAtMs: 0,
    ).recordOpen(timestamp, stopId: stopId);
  }

  List<RouteUsageProfile> _buildUpdatedRouteUsageProfiles({
    required BusProvider provider,
    required int routeKey,
    required int? pathId,
    required RouteUsageProfile Function(RouteUsageProfile profile) record,
    required RouteUsageProfile Function() create,
    List<RouteUsageProfile>? source,
  }) {
    final next = <RouteUsageProfile>[];
    var found = false;

    for (final profile in source ?? _routeUsageProfiles) {
      if (profile.provider == provider &&
          profile.routeKey == routeKey &&
          profile.pathId == pathId) {
        next.add(record(profile));
        found = true;
      } else {
        next.add(profile);
      }
    }

    if (!found) {
      next.add(create());
    }

    next.sort(_compareRouteUsageProfiles);
    return next;
  }

  List<FavoriteUsageProfile> _buildUpdatedFavoriteUsageProfiles(
    FavoriteStop favorite,
    DateTime timestamp,
  ) {
    final next = <FavoriteUsageProfile>[];
    var found = false;

    for (final profile in _favoriteUsageProfiles) {
      if (profile.matchesFavorite(favorite)) {
        next.add(profile.recordSelection(timestamp));
        found = true;
      } else {
        next.add(profile);
      }
    }

    if (!found) {
      next.add(
        FavoriteUsageProfile(
          provider: favorite.provider,
          routeKey: favorite.routeKey,
          pathId: favorite.pathId,
          stopId: favorite.stopId,
          selectionTimestampsMs: <int>[timestamp.millisecondsSinceEpoch],
        ),
      );
    }

    next.sort(_compareFavoriteUsageProfiles);
    return next;
  }

  int _compareRouteUsageProfiles(
    RouteUsageProfile left,
    RouteUsageProfile right,
  ) {
    final interactionCompare = right.totalInteractions.compareTo(
      left.totalInteractions,
    );
    if (interactionCompare != 0) {
      return interactionCompare;
    }

    final latestCompare = right.latestInteractionAtMs.compareTo(
      left.latestInteractionAtMs,
    );
    if (latestCompare != 0) {
      return latestCompare;
    }

    return right.totalOpens.compareTo(left.totalOpens);
  }

  int _compareFavoriteUsageProfiles(
    FavoriteUsageProfile left,
    FavoriteUsageProfile right,
  ) {
    final totalCompare = right.totalSelectionsAt().compareTo(
      left.totalSelectionsAt(),
    );
    if (totalCompare != 0) {
      return totalCompare;
    }

    return right.lastSelectedAtMsAt().compareTo(left.lastSelectedAtMsAt());
  }

  Future<void> _persistSmartRouteProfiles({
    bool favoriteUsageChanged = true,
    bool stopVisitsChanged = true,
  }) async {
    await storage.saveRouteUsageProfiles(_routeUsageProfiles);
    if (favoriteUsageChanged) {
      await storage.saveFavoriteUsageProfiles(_favoriteUsageProfiles);
    }
    if (stopVisitsChanged) {
      await storage.saveStopVisitProfiles(_stopVisitProfiles);
    }
    await _refreshSmartRoutePlan();
    unawaited(_pushSmartSuggestionToWearOsIfNeeded());
    notifyListeners();
  }

  /// Pushes the latest smart suggestion + usage profiles to the watch.
  /// Debounces to once every 5 minutes when the smart-route signature hasn't
  /// changed, so we don't burn battery on identical payloads.
  Future<void> _pushSmartSuggestionToWearOsIfNeeded() async {
    if (!_settings.wearSyncEnabled || !_settings.wearSmartSuggestionsEnabled) {
      return;
    }
    await ensureRecommendationDataReady();
    final signature = smartRouteSignature;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final signatureUnchanged = _lastWearSmartSignature == signature;
    final tooSoon =
        nowMs - _lastWearSmartPushAtMs <
        const Duration(minutes: 5).inMilliseconds;
    if (signatureUnchanged && tooSoon) {
      return;
    }
    _lastWearSmartSignature = signature;
    _lastWearSmartPushAtMs = nowMs;
    try {
      final usage = _buildWearUsageProfilesPayload();
      final suggestion = await _buildWearSmartSuggestionPayload();
      await WearOsIntegration.syncUsageProfiles(usage);
      await WearOsIntegration.syncSmartSuggestion(suggestion);
    } catch (_) {
      // Reset signature so we retry next time something changes.
      _lastWearSmartSignature = null;
    }
  }

  Future<SmartRouteSuggestion?> getSmartRouteSuggestion({
    DateTime? now,
    Position? position,
  }) async {
    await ensureRecommendationDataReady();
    await ensureProviderDatabaseState(_settings.provider);
    if (!_settings.enableSmartRecommendations ||
        !isDatabaseReady(_settings.provider) ||
        _routeUsageProfiles.isEmpty) {
      return null;
    }

    return SmartRouteService.loadSuggestion(
      repository: repository,
      profiles: _routeUsageProfiles.where(
        (entry) => entry.provider == _settings.provider,
      ),
      favoriteProfiles: _favoriteUsageProfiles.where(
        (entry) => entry.provider == _settings.provider,
      ),
      favorites: _favoriteGroups.values
          .expand((group) => group)
          .whereType<FavoriteStop>()
          .where((favorite) => favorite.provider == _settings.provider),
      reminders: await _loadSmartRouteReminders(),
      now: now ?? DateTime.now(),
      position: position,
    );
  }

  Future<List<SmartRouteSuggestion>> getSmartRouteSuggestions({
    DateTime? now,
    Position? position,
    int limit = 3,
  }) async {
    await ensureRecommendationDataReady();
    await ensureProviderDatabaseState(_settings.provider);
    if (!_settings.enableSmartRecommendations ||
        !isDatabaseReady(_settings.provider) ||
        _routeUsageProfiles.isEmpty) {
      return const [];
    }

    return SmartRouteService.loadSuggestions(
      repository: repository,
      profiles: _routeUsageProfiles.where(
        (entry) => entry.provider == _settings.provider,
      ),
      favoriteProfiles: _favoriteUsageProfiles.where(
        (entry) => entry.provider == _settings.provider,
      ),
      favorites: _favoriteGroups.values
          .expand((group) => group)
          .whereType<FavoriteStop>()
          .where((favorite) => favorite.provider == _settings.provider),
      reminders: await _loadSmartRouteReminders(),
      now: now ?? DateTime.now(),
      position: position,
      limit: limit,
    );
  }

  Future<void> addFavoriteGroup(
    String name, {
    FavoriteGroupKind kind = FavoriteGroupKind.boarding,
  }) => _editFavorites(() async {
    final trimmed = name.trim();
    if (trimmed.isEmpty || _favoriteGroups.containsKey(trimmed)) {
      return;
    }

    await _persistFavoriteGroups(
      nextGroups: {..._favoriteGroups, trimmed: <FavoriteItem>[]},
      nextKinds: {..._favoriteGroupKinds, trimmed: kind},
    );
    await analytics.logFavoriteGroupCreated(groupCount: _favoriteGroups.length);
    notifyListeners();
  });

  Future<void> deleteFavoriteGroup(String name) => _editFavorites(() async {
    await _persistFavoriteGroups(
      nextGroups: {..._favoriteGroups}..remove(name),
      nextKinds: {..._favoriteGroupKinds}..remove(name),
    );
    await analytics.logFavoriteGroupDeleted(groupCount: _favoriteGroups.length);
    notifyListeners();
  });

  Future<String> addFavoriteStop(FavoriteStop favorite, {String? groupName}) =>
      addFavoriteItem(favorite, groupName: groupName);

  List<String> compatibleFavoriteGroupNames(FavoriteItemType itemType) {
    return _favoriteGroups.keys
        .where((name) => favoriteGroupKind(name).acceptsType(itemType))
        .toList(growable: false);
  }

  Future<String> addFavoriteItem(
    FavoriteItem favorite, {
    String? groupName,
  }) => _editFavorites(() async {
    var targetGroup = groupName?.trim() ?? '';
    if (targetGroup.isEmpty) {
      final compatible = _favoriteGroups.keys.where(
        (name) => favoriteGroupKind(name).accepts(favorite),
      );
      if (compatible.isNotEmpty) {
        targetGroup = compatible.first;
      } else if (favorite is FavoriteStop) {
        targetGroup = defaultFavoriteGroupName;
      } else {
        throw StateError('沒有相容的${favorite.type.name}收藏群組。');
      }
    }

    final newGroup = !_favoriteGroups.containsKey(targetGroup);
    if (!newGroup && !favoriteGroupKind(targetGroup).accepts(favorite)) {
      throw FavoriteGroupTypeMismatchException(targetGroup, favorite.type);
    }

    // Enforce maximum 25 items across all groups (matches account sync limit
    // and account-sync server setting).
    const maxFavoritesTotal = 25;
    final currentTotal = _favoriteGroups.values.fold<int>(
      0,
      (sum, list) => sum + list.length,
    );
    final alreadyExists =
        _favoriteGroups[targetGroup]?.any((item) => item.sameAs(favorite)) ??
        false;
    if (!alreadyExists && currentTotal >= maxFavoritesTotal) {
      throw FavoriteGroupFullException(targetGroup, maxFavoritesTotal);
    }

    final next = <String, List<FavoriteItem>>{
      for (final entry in _favoriteGroups.entries)
        entry.key: List<FavoriteItem>.from(entry.value),
    };
    next.putIfAbsent(targetGroup, () => <FavoriteItem>[]);
    final existingIndex = next[targetGroup]!.indexWhere(
      (item) => item.sameAs(favorite),
    );
    final replacedExisting = existingIndex != -1;
    if (existingIndex == -1) {
      next[targetGroup]!.add(favorite);
    } else {
      final existing = next[targetGroup]![existingIndex];
      next[targetGroup]![existingIndex] = _mergeFavoriteItem(
        existing,
        favorite,
      );
    }

    await _persistFavoriteGroups(
      nextGroups: next,
      nextKinds: newGroup
          ? {
              ..._favoriteGroupKinds,
              targetGroup: _groupKindForItemType(favorite.type),
            }
          : null,
    );
    final savedFavorite = next[targetGroup]!.firstWhere(
      (item) => item.sameAs(favorite),
      orElse: () => favorite,
    );
    if (favorite is FavoriteStop && savedFavorite is FavoriteStop) {
      await analytics.logFavoriteStopSaved(
        provider: favorite.provider,
        routeKey: favorite.routeKey,
        replacedExisting: replacedExisting,
        hasDestination: savedFavorite.destinationStopId != null,
      );
    }
    notifyListeners();
    return targetGroup;
  });

  Future<bool> updateFavoriteDestination(
    String groupName,
    FavoriteStop favorite, {
    int? destinationPathId,
    int? destinationStopId,
    String? destinationStopName,
  }) => _editFavorites(() async {
    final currentGroup = _favoriteGroups[groupName];
    if (currentGroup == null || currentGroup.isEmpty) {
      return false;
    }

    final normalizedDestinationStopId =
        destinationStopId != null && destinationStopId > 0
        ? destinationStopId
        : null;
    final normalizedDestinationPathId = normalizedDestinationStopId == null
        ? null
        : (destinationPathId ?? favorite.pathId);
    final normalizedDestinationStopName = normalizedDestinationStopId == null
        ? null
        : (destinationStopName?.trim().isNotEmpty == true
              ? destinationStopName!.trim()
              : null);

    var found = false;
    var didChange = false;
    final updatedGroup = currentGroup.map((item) {
      if (item is! FavoriteStop || !item.sameAs(favorite)) {
        return item;
      }

      found = true;
      if (item.destinationPathId == normalizedDestinationPathId &&
          item.destinationStopId == normalizedDestinationStopId &&
          item.destinationStopName == normalizedDestinationStopName) {
        return item;
      }

      didChange = true;
      return FavoriteStop(
        provider: item.provider,
        routeKey: item.routeKey,
        pathId: item.pathId,
        stopId: item.stopId,
        routeId: item.routeId,
        routeName: item.routeName,
        stopName: item.stopName,
        rawStopId: item.rawStopId,
        destinationPathId: normalizedDestinationPathId,
        destinationStopId: normalizedDestinationStopId,
        destinationStopName: normalizedDestinationStopName,
      );
    }).toList();

    if (!found || !didChange) {
      return false;
    }

    await _persistFavoriteGroups(
      nextGroups: {..._favoriteGroups, groupName: updatedGroup},
    );
    notifyListeners();
    return true;
  });

  Future<void> removeFavoriteStop(String groupName, FavoriteStop favorite) =>
      removeFavoriteItem(groupName, favorite);

  Future<void> removeFavoriteItem(String groupName, FavoriteItem favorite) =>
      _editFavorites(() async {
        final next = <String, List<FavoriteItem>>{
          for (final entry in _favoriteGroups.entries)
            entry.key: List<FavoriteItem>.from(entry.value),
        };
        next[groupName]?.removeWhere((item) => item.sameAs(favorite));
        await _persistFavoriteGroups(nextGroups: next);
        if (favorite is FavoriteStop) {
          await analytics.logFavoriteStopRemoved(
            provider: favorite.provider,
            routeKey: favorite.routeKey,
            hadDestination: favorite.destinationStopId != null,
          );
        }
        notifyListeners();
      });

  /// Moves the favorite at [oldIndex] so that it ends up at [newIndex].
  ///
  /// Both indices refer to the group's list after the move, matching
  /// [ReorderableListView.onReorderItem].
  Future<void> reorderFavoriteItem(
    String groupName,
    int oldIndex,
    int newIndex,
  ) => _editFavorites(() async {
    final current = _favoriteGroups[groupName];
    if (current == null || oldIndex < 0 || oldIndex >= current.length) {
      return;
    }
    final targetIndex = newIndex.clamp(0, current.length - 1);
    if (targetIndex == oldIndex) {
      return;
    }

    final updatedGroup = List<FavoriteItem>.from(current);
    updatedGroup.insert(targetIndex, updatedGroup.removeAt(oldIndex));
    await _persistFavoriteGroups(
      nextGroups: {..._favoriteGroups, groupName: updatedGroup},
    );
    notifyListeners();
  });

  List<FavoriteItem> favoritesInGroup(String groupName) {
    return List.unmodifiable(_favoriteGroups[groupName] ?? const []);
  }

  Future<List<FavoriteResolvedItem>> resolveFavoriteGroup(
    String groupName,
  ) async {
    await ensureFavoritesReady();
    final items = await repository.resolveFavoriteGroup(
      favoritesInGroup(groupName).whereType<FavoriteStop>().toList(),
    );
    await _persistFavoriteMetadata(groupName, items);
    return items;
  }

  Future<void> _persistFavoriteMetadata(
    String groupName,
    List<FavoriteResolvedItem> items,
  ) => _editFavorites(() async {
    final current = _favoriteGroups[groupName];
    if (current == null || current.isEmpty || items.isEmpty) {
      return;
    }

    final resolvedByKey = <String, FavoriteResolvedItem>{
      for (final item in items)
        '${item.reference.provider.name}:'
                '${item.reference.routeKey}:'
                '${item.reference.pathId}:'
                '${item.reference.stopId}':
            item,
    };

    var didChange = false;
    final updatedGroup = current.map((favorite) {
      if (favorite is! FavoriteStop) {
        return favorite;
      }
      final resolved =
          resolvedByKey['${favorite.provider.name}:'
              '${favorite.routeKey}:'
              '${favorite.pathId}:'
              '${favorite.stopId}'];
      if (resolved == null) {
        return favorite;
      }

      final nextRouteName = favorite.routeName?.trim().isNotEmpty == true
          ? favorite.routeName
          : resolved.route.routeName;
      final nextStopName = favorite.stopName?.trim().isNotEmpty == true
          ? favorite.stopName
          : resolved.stop.stopName;
      final nextRouteId = favorite.routeId?.trim().isNotEmpty == true
          ? favorite.routeId
          : (resolved.route.routeId.trim().isNotEmpty
                ? resolved.route.routeId
                : null);

      if (nextRouteName == favorite.routeName &&
          nextStopName == favorite.stopName &&
          nextRouteId == favorite.routeId) {
        return favorite;
      }

      didChange = true;
      return FavoriteStop(
        provider: favorite.provider,
        routeKey: favorite.routeKey,
        pathId: favorite.pathId,
        stopId: favorite.stopId,
        routeId: nextRouteId,
        routeName: nextRouteName,
        stopName: nextStopName,
        rawStopId: favorite.rawStopId,
        destinationPathId: favorite.destinationPathId,
        destinationStopId: favorite.destinationStopId,
        destinationStopName: favorite.destinationStopName,
      );
    }).toList();

    if (!didChange) {
      return;
    }

    await _persistFavoriteGroups(
      nextGroups: {..._favoriteGroups, groupName: updatedGroup},
    );
  });

  int? _localModifiedAtMsForNamespace(AccountSyncNamespace namespace) {
    return switch (namespace) {
      AccountSyncNamespace.favorites => _favoriteGroupsLastModifiedAtMs,
      AccountSyncNamespace.preferences => _latestModifiedAtMs(
        _settingsLastModifiedAtMs,
        _accountSyncLocalState.routeHistoryModifiedAtMs,
      ),
    };
  }

  Map<String, dynamic> _buildSyncPayload(AccountSyncNamespace namespace) {
    return switch (namespace) {
      AccountSyncNamespace.favorites => {
        'groupKinds': _favoriteGroups.map(
          (key, _) => MapEntry(key, favoriteGroupKind(key).name),
        ),
        'groups': _favoriteGroups.map(
          (key, value) => MapEntry(
            key,
            value.map((item) => item.toJson()).toList(growable: false),
          ),
        ),
      },
      AccountSyncNamespace.preferences => _buildPreferencesSyncPayload(),
    };
  }

  Map<String, dynamic> _buildPreferencesSyncPayload() {
    final payload = _mergeJsonMaps(
      _accountSyncLocalState.preferences.preservedPayload ?? const {},
      _preferencesSyncPayloadFromSettings(_settings),
    );
    final deviceId = _authSession?.deviceId.trim() ?? '';
    if (deviceId.isEmpty) {
      if (routeHistorySyncEnabled ||
          _accountSyncLocalState.routeHistoryDeletionPending) {
        throw StateError('登入工作階段缺少裝置識別碼，無法同步路線紀錄。');
      }
      return payload;
    }
    final source =
        _accountSyncSummary
            ?.documents[AccountSyncNamespace.preferences]
            ?.payload ??
        _accountSyncLocalState.preferences.preservedPayload;
    final routeHistory = _stringMap(source?['routeHistory']);
    final routeHistoryVersion = (routeHistory?['version'] as num?)?.toInt();
    if (routeHistory != null &&
        routeHistoryVersion != 1 &&
        routeHistoryVersion != 2 &&
        routeHistoryVersion != 3) {
      throw StateError('雲端路線紀錄版本較新，請更新 App 後再同步。');
    }
    final devices = _stringMap(routeHistory?['devices']) ?? <String, dynamic>{};
    if (routeHistorySyncEnabled) {
      devices[deviceId] =
          _accountSyncLocalState.routeHistoryDevicePayload ??
          _buildRouteHistoryDevicePayload(
            history: _history,
            profiles: _routeUsageProfiles,
            destinationChoices: _destinationChoiceProfiles,
          );
    } else {
      devices.remove(deviceId);
    }
    if (devices.isEmpty) {
      payload.remove('routeHistory');
    } else {
      payload['routeHistory'] = {'version': 3, 'devices': devices};
    }
    return payload;
  }

  Map<String, dynamic> _buildRouteHistoryDevicePayload({
    required List<SearchHistoryEntry> history,
    required List<RouteUsageProfile> profiles,
    required List<DestinationChoiceProfile> destinationChoices,
    List<String> supersededVisits = const [],
    int? modifiedAtMs,
    int? selectionHistoryClearedAtMs,
  }) {
    final effectiveSelectionHistoryClearedAtMs =
        selectionHistoryClearedAtMs ?? _selectionHistoryClearedAtMs;
    final payload = <String, dynamic>{
      'modifiedAtMs': modifiedAtMs ?? DateTime.now().millisecondsSinceEpoch,
      'history': history.map((entry) => entry.toJson()).toList(growable: false),
      if (supersededVisits.isNotEmpty) 'supersededVisits': supersededVisits,
      'routeUsageProfiles': profiles
          .map((profile) => profile.toJson())
          .toList(growable: false),
      'destinationChoiceProfiles': destinationChoices
          .map((profile) => profile.toJson())
          .toList(growable: false),
    };
    if (effectiveSelectionHistoryClearedAtMs case final clearedAtMs?) {
      payload['selectionHistoryClearedAtMs'] = clearedAtMs;
    }
    return payload;
  }

  List<SearchHistoryEntry> _historyFromRouteHistoryDevice(Object? value) {
    final payload = _stringMap(value);
    final raw = payload?['history'];
    if (raw is! List) return const [];
    final entries = <SearchHistoryEntry>[];
    for (final item in raw.whereType<Map>().take(200)) {
      try {
        final entry = SearchHistoryEntry.fromJson(
          item.map((key, value) => MapEntry(key.toString(), value)),
        );
        if (entry.routeKey > 0 && entry.timestampMs > 0) {
          entries.add(entry);
        }
      } catch (_) {
        // Ignore one malformed device entry without discarding valid history.
      }
    }
    return entries;
  }

  int? _selectionHistoryClearMarkerFromPayload(Object? value) {
    final payload = _stringMap(value);
    final clearedAtMs = (payload?['selectionHistoryClearedAtMs'] as num?)
        ?.toInt();
    return clearedAtMs != null && clearedAtMs > 0 ? clearedAtMs : null;
  }

  List<RouteUsageProfile> _profilesFromRouteHistoryDevice(Object? value) {
    final payload = _stringMap(value);
    final raw = payload?['routeUsageProfiles'];
    if (raw is! List) return const [];
    final profiles = <RouteUsageProfile>[];
    for (final item in raw.whereType<Map>().take(1000)) {
      try {
        final profile = RouteUsageProfile.fromJson(
          item.map((key, value) => MapEntry(key.toString(), value)),
        );
        if (profile.routeKey > 0) {
          profiles.add(profile);
        }
      } catch (_) {
        // Skip malformed profiles independently from the preferences document.
      }
    }
    return profiles;
  }

  List<DestinationChoiceProfile> _destinationChoicesFromRouteHistoryDevice(
    Object? value,
  ) {
    final payload = _stringMap(value);
    final raw = payload?['destinationChoiceProfiles'];
    if (raw is! List) return const [];
    final profiles = <DestinationChoiceProfile>[];
    for (final item in raw.whereType<Map>().take(1000)) {
      try {
        final profile = DestinationChoiceProfile.fromJson(
          item.map((key, value) => MapEntry(key.toString(), value)),
        );
        if (profile.routeKey > 0 &&
            profile.departurePathId >= 0 &&
            profile.boardingStopId > 0 &&
            profile.destinationPathId >= 0 &&
            profile.destinationStopId > 0) {
          profiles.add(profile);
        }
      } catch (_) {
        // Skip malformed destination choices independently.
      }
    }
    return profiles;
  }

  // A fresh search can displace a moved visit from this device's bucket.
  // While another bucket still contains its older version, hide that exact
  // version before deduplicating directions. Keep only matching fingerprints,
  // never another stop record. A distinct visit or newer edit is not hidden.
  List<String> _supersededHistory(
    Map<String, dynamic>? current,
    List<SearchHistoryEntry> history,
  ) {
    if (history.isEmpty || _settings.maxHistory == 0) return const [];
    final retained = history.map((entry) => entry.visitKey).toSet();
    final dropped = {
      for (final entry in _historyFromRouteHistoryDevice(current))
        if (entry.visitRevision > 0 && !retained.contains(entry.visitKey))
          entry.visitKey: entry,
    };
    final old = _historyMarkers(current).toSet();
    if (dropped.isEmpty && old.isEmpty) return const [];
    final source = _accountSyncLocalState.preferences.preservedPayload;
    final remote = _stringMap(source?['routeHistory']);
    final devices = _stringMap(remote?['devices']);
    if (devices == null) return const [];
    final added = <SearchHistoryEntry>[];
    final active = <String>{};
    for (final device in devices.entries) {
      if (device.key == _authSession?.deviceId.trim()) continue;
      for (final entry in _historyFromRouteHistoryDevice(device.value)) {
        final removed = dropped[entry.visitKey];
        // An evicted destination edit did not move the visit. Its remote
        // copy still competes by the original search time on this direction.
        if (removed != null &&
            removed.pathId != entry.pathId &&
            _compareVisitEdits(removed, entry) >= 0) {
          added.add(entry);
        } else if (old.isNotEmpty) {
          active.add(_historyFingerprint(entry));
        }
      }
    }
    added.sort((a, b) => _compareSearches(b, a));
    // Bound independently of visible rows, in stable order even at the cap.
    return {
      ...added.map(_historyFingerprint),
      ...old.where(active.contains),
    }.take(_settings.maxHistory).toList(growable: false);
  }

  Future<void> _recordSyncedHistoryEntry(SearchHistoryEntry entry) async {
    if (!_tracksDeviceRouteHistory) return;
    final history =
        _historyFromRouteHistoryDevice(
              _accountSyncLocalState.routeHistoryDevicePayload,
            )
            .where(
              (item) =>
                  item.provider != entry.provider ||
                  item.routeKey != entry.routeKey ||
                  (item.pathId != entry.pathId &&
                      !(entry.pathId != null && item.pathId == null) &&
                      item.visitKey != entry.visitKey),
            )
            .toList();
    history.insert(0, entry);
    await _updateRouteHistoryDevicePayload(
      history: history.take(_settings.maxHistory).toList(growable: false),
    );
  }

  Future<void> _recordSyncedRouteUsage({
    required BusProvider provider,
    required int routeKey,
    required String routeName,
    required DateTime timestamp,
    required bool selection,
    required int? pathId,
    int? stopId,
  }) async {
    if (!_tracksDeviceRouteHistory) return;
    final current = _profilesFromRouteHistoryDevice(
      _accountSyncLocalState.routeHistoryDevicePayload,
    );
    final next = _buildUpdatedRouteUsageProfiles(
      provider: provider,
      routeKey: routeKey,
      pathId: pathId,
      record: (profile) => selection
          ? profile.recordSelection(timestamp, routeName: routeName)
          : profile.recordOpen(timestamp, routeName: routeName, stopId: stopId),
      create: () => selection
          ? RouteUsageProfile(
              provider: provider,
              routeKey: routeKey,
              pathId: pathId,
              routeName: routeName.trim(),
              totalOpens: 0,
              lastOpenedAtMs: 0,
              selectionTimestampsMs: [timestamp.millisecondsSinceEpoch],
            )
          : _newlyOpenedRouteProfile(
              provider: provider,
              routeKey: routeKey,
              pathId: pathId,
              routeName: routeName.trim(),
              timestamp: timestamp,
              stopId: stopId,
            ),
      source: current,
    );
    await _updateRouteHistoryDevicePayload(profiles: next);
  }

  Future<void> _recordSyncedDestinationChoice({
    required BusProvider provider,
    required int routeKey,
    required int departurePathId,
    required int boardingStopId,
    required int destinationPathId,
    required int destinationStopId,
    required String destinationStopName,
    required DateTime timestamp,
  }) async {
    if (!_tracksDeviceRouteHistory) return;
    final current = _destinationChoicesFromRouteHistoryDevice(
      _accountSyncLocalState.routeHistoryDevicePayload,
    );
    final next = _buildUpdatedDestinationChoiceProfiles(
      source: current,
      provider: provider,
      routeKey: routeKey,
      departurePathId: departurePathId,
      boardingStopId: boardingStopId,
      destinationPathId: destinationPathId,
      destinationStopId: destinationStopId,
      destinationStopName: destinationStopName,
      timestamp: timestamp,
    );
    await _updateRouteHistoryDevicePayload(destinationChoices: next);
  }

  Future<void> _updateRouteHistoryDevicePayload({
    List<SearchHistoryEntry>? history,
    List<RouteUsageProfile>? profiles,
    List<DestinationChoiceProfile>? destinationChoices,
    int? selectionHistoryClearedAtMs,
  }) async {
    if (!_tracksDeviceRouteHistory) return;
    final current = _accountSyncLocalState.routeHistoryDevicePayload;
    final nowMs = math.max(
      DateTime.now().millisecondsSinceEpoch,
      (_accountSyncLocalState.routeHistoryModifiedAtMs ?? 0) + 1,
    );
    final entries = history ?? _historyFromRouteHistoryDevice(current);
    final superseded = history == null
        ? _historyMarkers(current).toList(growable: false)
        : _supersededHistory(current, entries);
    _accountSyncLocalState = _accountSyncLocalState.copyWith(
      routeHistoryModifiedAtMs: nowMs,
      routeHistoryDevicePayload: _buildRouteHistoryDevicePayload(
        history: entries,
        profiles: profiles ?? _profilesFromRouteHistoryDevice(current),
        destinationChoices:
            destinationChoices ??
            _destinationChoicesFromRouteHistoryDevice(current),
        modifiedAtMs: nowMs,
        selectionHistoryClearedAtMs:
            selectionHistoryClearedAtMs ??
            _selectionHistoryClearMarkerFromPayload(current),
        supersededVisits: superseded,
      ),
    );
    await _saveAccountSyncLocalState();
    if (routeHistorySyncEnabled) {
      _scheduleChangeDrivenAccountSync();
    }
  }

  bool get _tracksDeviceRouteHistory =>
      isAuthenticated &&
      (routeHistorySyncEnabled ||
          _accountSyncLocalState.routeHistoryDevicePayload != null);

  Future<void> _applyRouteHistorySyncPayload(
    Map<String, dynamic>? payload, {
    Map<String, dynamic>? ownDevicePayloadOverride,
  }) async {
    final routeHistory = _stringMap(payload?['routeHistory']);
    final routeHistoryVersion = (routeHistory?['version'] as num?)?.toInt();
    if (routeHistoryVersion != 1 &&
        routeHistoryVersion != 2 &&
        routeHistoryVersion != 3) {
      return;
    }
    final devices = _stringMap(routeHistory?['devices']);
    if (devices == null) return;

    final deviceId = _authSession?.deviceId.trim() ?? '';
    if (deviceId.isNotEmpty && ownDevicePayloadOverride != null) {
      devices[deviceId] = ownDevicePayloadOverride;
    }
    if (devices.isEmpty) return;

    int? selectionHistoryClearedAtMs = _selectionHistoryClearedAtMs;
    final localPayloadSelectionHistoryClearedAtMs =
        _selectionHistoryClearMarkerFromPayload(
          _accountSyncLocalState.routeHistoryDevicePayload,
        );
    final remoteOwnPayload = _stringMap(devices[deviceId]);
    final remoteSelectionHistoryClearedAtMs =
        _selectionHistoryClearMarkerFromPayload(remoteOwnPayload);
    for (final candidate in [
      localPayloadSelectionHistoryClearedAtMs,
      remoteSelectionHistoryClearedAtMs,
    ]) {
      if (candidate != null &&
          (selectionHistoryClearedAtMs == null ||
              candidate > selectionHistoryClearedAtMs)) {
        selectionHistoryClearedAtMs = candidate;
      }
    }
    if (selectionHistoryClearedAtMs != null &&
        (_selectionHistoryClearedAtMs == null ||
            selectionHistoryClearedAtMs > _selectionHistoryClearedAtMs!)) {
      _selectionHistoryClearedAtMs = selectionHistoryClearedAtMs;
      _accountSyncLocalState = _accountSyncLocalState.copyWith(
        routeHistorySelectionHistoryClearedAtMs: selectionHistoryClearedAtMs,
      );
      await _saveAccountSyncLocalState();
    }

    // A device may update another device's visit, but can only publish to
    // its own bucket. Resolve revisions before grouping by final direction.
    final superseded = devices.values.expand(_historyMarkers).toSet();
    final visits = <(BusProvider, int, int?, int), SearchHistoryEntry>{};
    final profileParts = <String, List<RouteUsageProfile>>{};
    final destinationChoiceParts = <String, List<DestinationChoiceProfile>>{};
    for (final devicePayload in devices.values) {
      for (final entry in _historyFromRouteHistoryDevice(devicePayload)) {
        if (superseded.isNotEmpty &&
            superseded.contains(_historyFingerprint(entry))) {
          continue;
        }
        final existing = visits[entry.visitKey];
        if (existing == null || _compareVisitEdits(entry, existing) > 0) {
          visits[entry.visitKey] = entry;
        }
      }
      for (final profile in _profilesFromRouteHistoryDevice(devicePayload)) {
        final effectiveProfile = selectionHistoryClearedAtMs == null
            ? profile
            : profile.clearStopUsageBefore(selectionHistoryClearedAtMs);
        final key =
            '${effectiveProfile.provider.name}:${effectiveProfile.routeKey}:'
            '${effectiveProfile.pathId}';
        (profileParts[key] ??= []).add(effectiveProfile);
      }
      for (final profile in _destinationChoicesFromRouteHistoryDevice(
        devicePayload,
      )) {
        final effectiveProfile = selectionHistoryClearedAtMs == null
            ? profile
            : profile.clearSelectionsBefore(selectionHistoryClearedAtMs);
        if (selectionHistoryClearedAtMs != null &&
            effectiveProfile.selectionTimestampsMs.isEmpty) {
          continue;
        }
        final key =
            '${effectiveProfile.provider.name}:${effectiveProfile.routeKey}:'
            '${effectiveProfile.departurePathId}:${effectiveProfile.boardingStopId}:'
            '${effectiveProfile.destinationPathId}:${effectiveProfile.destinationStopId}';
        (destinationChoiceParts[key] ??= []).add(effectiveProfile);
      }
    }

    final ownPayload = _stringMap(devices[deviceId]);
    if (ownPayload != null) {
      final effectiveOwnPayload = Map<String, dynamic>.from(ownPayload);
      if (selectionHistoryClearedAtMs != null) {
        // A response may echo an older copy of this device's bucket. Keep the
        // local clear marker so a later merge cannot resurrect old stop ids.
        effectiveOwnPayload['selectionHistoryClearedAtMs'] =
            selectionHistoryClearedAtMs;
      }
      _accountSyncLocalState = _accountSyncLocalState.copyWith(
        routeHistoryDevicePayload: effectiveOwnPayload,
      );
    }

    final historyByRoute = <(BusProvider, int, int?), SearchHistoryEntry>{};
    for (final entry in visits.values) {
      final key = (entry.provider, entry.routeKey, entry.pathId);
      final existing = historyByRoute[key];
      if (existing == null || _compareSearches(entry, existing) > 0) {
        historyByRoute[key] = entry;
      }
    }
    _history = historyByRoute.values.toList()
      ..sort((left, right) => _compareSearches(right, left));
    _history = _history.take(_settings.maxHistory).toList(growable: false);
    _routeUsageProfiles =
        profileParts.values
            .map(_mergeRouteUsageProfiles)
            .toList(growable: false)
          ..sort(_compareRouteUsageProfiles);
    _destinationChoiceProfiles = destinationChoiceParts.values
        .map(_mergeDestinationChoiceProfiles)
        .toList(growable: false);
    await storage.saveHistory(_history);
    await storage.saveRouteUsageProfiles(_routeUsageProfiles);
    await storage.saveDestinationChoiceProfiles(_destinationChoiceProfiles);
  }

  DestinationChoiceProfile _mergeDestinationChoiceProfiles(
    List<DestinationChoiceProfile> profiles,
  ) {
    final first = profiles.first;
    final timestamps =
        profiles
            .expand((profile) => profile.selectionTimestampsWithin())
            .toSet()
            .toList()
          ..sort();
    final latest = profiles.reduce(
      (left, right) =>
          left.lastSelectedAtMs() >= right.lastSelectedAtMs() ? left : right,
    );
    return DestinationChoiceProfile(
      provider: first.provider,
      routeKey: first.routeKey,
      departurePathId: first.departurePathId,
      boardingStopId: first.boardingStopId,
      destinationPathId: first.destinationPathId,
      destinationStopId: first.destinationStopId,
      destinationStopName: latest.destinationStopName,
      selectionTimestampsMs: timestamps,
    );
  }

  RouteUsageProfile _mergeRouteUsageProfiles(List<RouteUsageProfile> profiles) {
    final first = profiles.first;
    var routeName = first.routeName;
    var totalOpens = 0;
    var lastOpenedAtMs = 0;
    final hourlyOpens = <int, int>{};
    final selections = <int>[];
    final visits = <RouteVisit>[];
    int? legacyAsOfMs;
    for (final profile in profiles) {
      totalOpens += profile.totalOpens;
      if (profile.lastOpenedAtMs >= lastOpenedAtMs) {
        lastOpenedAtMs = profile.lastOpenedAtMs;
        if (profile.routeName.trim().isNotEmpty) routeName = profile.routeName;
      }
      profile.hourlyOpens.forEach((hour, count) {
        hourlyOpens[hour] = (hourlyOpens[hour] ?? 0) + count;
      });
      selections.addAll(profile.selectionTimestampsWithin());
      visits.addAll(profile.visits);
      // The counters are summed, so they are as recent as the most recent
      // device that still relies on them.
      final profileLegacyAsOfMs = profile.legacyAsOfMs;
      if (profileLegacyAsOfMs != null &&
          (legacyAsOfMs == null || profileLegacyAsOfMs > legacyAsOfMs)) {
        legacyAsOfMs = profileLegacyAsOfMs;
      }
    }
    selections.sort();
    return RouteUsageProfile(
      provider: first.provider,
      routeKey: first.routeKey,
      pathId: first.pathId,
      routeName: routeName,
      totalOpens: totalOpens,
      lastOpenedAtMs: lastOpenedAtMs,
      hourlyOpens: hourlyOpens,
      selectionTimestampsMs: selections,
      visits: RouteUsageProfile.normalizeVisits(
        visits,
        nowMs: DateTime.now().millisecondsSinceEpoch,
      ),
      legacyAsOfMs: legacyAsOfMs,
    );
  }

  AppSettings _settingsFromSyncPayload(Map<String, dynamic>? payload) {
    final merged = Map<String, dynamic>.from(_settings.toJson());
    final root = payload ?? const <String, dynamic>{};
    final appearance = _stringMap(root['appearance']);
    if (appearance != null) {
      _copyKnownKey(appearance, merged, 'themeMode');
      _copyKnownKey(appearance, merged, 'useAmoledDark');
      _copyKnownKey(appearance, merged, 'colorSource');
      _copyKnownKey(appearance, merged, 'seedColor');
      _copyKnownKey(appearance, merged, 'homeBackgroundOpacity');
      _copyKnownKey(appearance, merged, 'overlayOpacity');
      _copyKnownKey(appearance, merged, 'enableCompactMode');
      _copyKnownKey(appearance, merged, 'showWeatherInAppBar');
    }

    final usage = _stringMap(root['usage']);
    if (usage != null) {
      _copyKnownKey(usage, merged, 'alwaysShowSeconds');
      _copyKnownKey(usage, merged, 'enableHapticFeedback');
      _copyKnownKey(usage, merged, 'enableSmartRecommendations');
      _copyKnownKey(usage, merged, 'enableSmartRouteNotifications');
      _copyKnownKey(usage, merged, 'keepScreenAwakeOnRouteDetail');
      _copyKnownKey(usage, merged, 'enableRouteBackgroundMonitor');
      _copyKnownKey(usage, merged, 'maxHistory');
    }

    final updates = _stringMap(root['updates']);
    if (updates != null) {
      _copyKnownKey(updates, merged, 'favoriteWidgetAutoRefreshMinutes');
      _copyKnownKey(updates, merged, 'busUpdateTime');
      _copyKnownKey(updates, merged, 'busErrorUpdateTime');
      _copyKnownKey(updates, merged, 'appUpdateChannel');
      _copyKnownKey(updates, merged, 'appUpdateCheckMode');
      _copyKnownKey(updates, merged, 'databaseAutoUpdateMode');
    }

    final platform = _stringMap(root['platform']);
    final mobile = _stringMap(platform?['mobile']);
    if (mobile != null) {
      _copyKnownKey(mobile, merged, 'mobileMapProvider');
      _copyKnownKey(mobile, merged, 'wearSyncEnabled');
      _copyKnownKey(mobile, merged, 'wearSelectedFavoriteIds');
      _copyKnownKey(mobile, merged, 'wearSmartSuggestionsEnabled');
      _copyKnownKey(mobile, merged, 'androidDiscordPresenceEnabled');
    }
    final desktop = _stringMap(platform?['desktop']);
    if (desktop != null) {
      _copyKnownKey(desktop, merged, 'desktopDiscordPresenceEnabled');
      _copyKnownKey(desktop, merged, 'desktopDiscordShowProvider');
      _copyKnownKey(desktop, merged, 'desktopDiscordShowScreen');
      _copyKnownKey(desktop, merged, 'desktopDiscordShowRouteName');
    }

    return AppSettings.fromJson(merged);
  }

  Map<String, List<FavoriteItem>> _favoriteGroupsFromSyncPayload(
    Map<String, dynamic>? payload,
  ) {
    final rawGroups = _stringMap(payload?['groups']);
    if (rawGroups == null) {
      return {};
    }

    final groups = <String, List<FavoriteItem>>{};
    for (final entry in rawGroups.entries) {
      final groupName = entry.key.trim();
      final value = entry.value;
      if (groupName.isEmpty || value is! List) {
        continue;
      }
      final favorites = value
          .whereType<Map>()
          .map(
            (item) => FavoriteItem.fromJson(
              item.map((key, value) => MapEntry(key.toString(), value)),
            ),
          )
          .where(_isValidFavoriteItemForController)
          .toList(growable: false);
      groups[groupName] = favorites;
    }
    return groups;
  }

  Map<String, FavoriteGroupKind> _favoriteGroupKindsFromSyncPayload(
    Map<String, dynamic>? payload,
    Iterable<String> groupNames,
  ) {
    final rawKinds = _stringMap(payload?['groupKinds']);
    return {
      for (final groupName in groupNames)
        groupName: FavoriteGroupKind.fromJson(rawKinds?[groupName]),
    };
  }

  Future<DatabaseConnectionKind> _resolveDatabaseConnectionKind() async {
    try {
      final results = await Connectivity().checkConnectivity();
      if (results.contains(ConnectivityResult.wifi)) {
        return DatabaseConnectionKind.wifi;
      }
      if (results.contains(ConnectivityResult.mobile)) {
        return DatabaseConnectionKind.cellular;
      }
      if (results.contains(ConnectivityResult.none)) {
        return DatabaseConnectionKind.offline;
      }
      if (results.any((result) => result != ConnectivityResult.none)) {
        return DatabaseConnectionKind.other;
      }
    } catch (_) {
      return DatabaseConnectionKind.unknown;
    }
    return DatabaseConnectionKind.unknown;
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelScheduledAccountSync();
    _wearEventSubscription?.cancel();
    _rootRevision.dispose();
    super.dispose();
  }

  @override
  void notifyListeners() {
    if (_disposed) return;
    if (!identical(_lastRecommendationRoutes, _routeUsageProfiles) ||
        !identical(_lastRecommendationFavorites, _favoriteGroups) ||
        !identical(_lastRecommendationUsage, _favoriteUsageProfiles)) {
      _lastRecommendationRoutes = _routeUsageProfiles;
      _lastRecommendationFavorites = _favoriteGroups;
      _lastRecommendationUsage = _favoriteUsageProfiles;
      _recommendationRevision++;
      _cachedSmartRouteSignature = null;
    }
    final nextRootSettings = _RootSettings.from(_settings);
    if (nextRootSettings != _lastRootSettings) {
      _lastRootSettings = nextRootSettings;
      _rootRevision.value += 1;
    }
    super.notifyListeners();
  }
}

class _RootSettings {
  const _RootSettings({
    required this.themeMode,
    required this.language,
    required this.interfaceScale,
    required this.useAmoledDark,
    required this.colorSource,
    required this.seedColor,
    required this.overlayOpacity,
    required this.backgroundImagePaths,
  });

  factory _RootSettings.from(AppSettings settings) {
    return _RootSettings(
      themeMode: settings.themeMode,
      language: settings.language,
      interfaceScale: settings.interfaceScale,
      useAmoledDark: settings.useAmoledDark,
      colorSource: settings.colorSource,
      seedColor: settings.seedColor,
      overlayOpacity: settings.overlayOpacity,
      backgroundImagePaths: Map<String, String>.unmodifiable(
        settings.pageBackgroundImagePaths,
      ),
    );
  }

  final ThemeMode themeMode;
  final Locale? language;
  final double interfaceScale;
  final bool useAmoledDark;
  final AppColorSource colorSource;
  final Color? seedColor;
  final double overlayOpacity;
  final Map<String, String> backgroundImagePaths;

  @override
  bool operator ==(Object other) {
    return other is _RootSettings &&
        other.themeMode == themeMode &&
        other.language == language &&
        other.interfaceScale == interfaceScale &&
        other.useAmoledDark == useAmoledDark &&
        other.colorSource == colorSource &&
        other.seedColor == seedColor &&
        other.overlayOpacity == overlayOpacity &&
        mapEquals(other.backgroundImagePaths, backgroundImagePaths);
  }

  @override
  int get hashCode => Object.hash(
    themeMode,
    language,
    interfaceScale,
    useAmoledDark,
    colorSource,
    seedColor,
    overlayOpacity,
    Object.hashAll(
      backgroundImagePaths.entries
          .map((entry) => '${entry.key}:${entry.value}')
          .toList()
        ..sort(),
    ),
  );
}

class _WearFavoriteSelection {
  const _WearFavoriteSelection({
    required this.groupName,
    required this.favorite,
  });

  final String groupName;
  final FavoriteItem favorite;
}

FavoriteGroupKind _groupKindForItemType(FavoriteItemType itemType) =>
    switch (itemType) {
      FavoriteItemType.route => FavoriteGroupKind.route,
      FavoriteItemType.station => FavoriteGroupKind.station,
      FavoriteItemType.boarding => FavoriteGroupKind.boarding,
    };

bool _isValidFavoriteItemForController(FavoriteItem item) => switch (item) {
  FavoriteRoute(:final routeKey, :final routeId, :final routeName) =>
    routeKey > 0 && routeId.isNotEmpty && routeName.isNotEmpty,
  FavoriteStation(:final stationId, :final stationName) =>
    stationId.isNotEmpty && stationName.isNotEmpty,
  FavoriteStop(:final routeKey, :final stopId) => routeKey > 0 && stopId > 0,
  _ => false,
};

FavoriteItem _mergeFavoriteItem(FavoriteItem existing, FavoriteItem incoming) {
  if (existing is FavoriteStop && incoming is FavoriteStop) {
    final destinationStopId = incoming.destinationStopId;
    final mergedDestinationStopId =
        destinationStopId ?? existing.destinationStopId;
    return FavoriteStop(
      provider: incoming.provider,
      routeKey: incoming.routeKey,
      pathId: incoming.pathId,
      stopId: incoming.stopId,
      routeId: incoming.routeId?.trim().isNotEmpty == true
          ? incoming.routeId
          : existing.routeId,
      routeName: incoming.routeName?.trim().isNotEmpty == true
          ? incoming.routeName
          : existing.routeName,
      stopName: incoming.stopName?.trim().isNotEmpty == true
          ? incoming.stopName
          : existing.stopName,
      rawStopId: incoming.rawStopId?.trim().isNotEmpty == true
          ? incoming.rawStopId
          : existing.rawStopId,
      destinationPathId: mergedDestinationStopId == null
          ? null
          : (destinationStopId == null
                ? existing.destinationPathId
                : (incoming.destinationPathId ?? incoming.pathId)),
      destinationStopId: mergedDestinationStopId,
      destinationStopName: destinationStopId == null
          ? existing.destinationStopName
          : incoming.destinationStopName,
    );
  }
  if (existing is FavoriteRoute && incoming is FavoriteRoute) {
    return FavoriteRoute(
      provider: incoming.provider,
      routeKey: incoming.routeKey,
      routeId: incoming.routeId,
      routeName: incoming.routeName.isNotEmpty
          ? incoming.routeName
          : existing.routeName,
      routeDescription: incoming.routeDescription?.isNotEmpty == true
          ? incoming.routeDescription
          : existing.routeDescription,
    );
  }
  if (existing is FavoriteStation && incoming is FavoriteStation) {
    return FavoriteStation(
      provider: incoming.provider,
      stationId: incoming.stationId,
      stationName: incoming.stationName.isNotEmpty
          ? incoming.stationName
          : existing.stationName,
    );
  }
  return incoming;
}

Map<String, dynamic> _preferencesSyncPayloadFromSettings(AppSettings settings) {
  final json = settings.toJson();
  return {
    'appearance': {
      'themeMode': json['themeMode'],
      'useAmoledDark': json['useAmoledDark'],
      'colorSource': json['colorSource'],
      'seedColor': json['seedColor'],
      'homeBackgroundOpacity': json['homeBackgroundOpacity'],
      'overlayOpacity': json['overlayOpacity'],
      'enableCompactMode': json['enableCompactMode'],
      'showWeatherInAppBar': json['showWeatherInAppBar'],
    },
    'usage': {
      'alwaysShowSeconds': json['alwaysShowSeconds'],
      'enableHapticFeedback': json['enableHapticFeedback'],
      'enableSmartRecommendations': json['enableSmartRecommendations'],
      'enableSmartRouteNotifications': json['enableSmartRouteNotifications'],
      'keepScreenAwakeOnRouteDetail': json['keepScreenAwakeOnRouteDetail'],
      'enableRouteBackgroundMonitor': json['enableRouteBackgroundMonitor'],
      'maxHistory': json['maxHistory'],
    },
    'updates': {
      'favoriteWidgetAutoRefreshMinutes':
          json['favoriteWidgetAutoRefreshMinutes'],
      'busUpdateTime': json['busUpdateTime'],
      'busErrorUpdateTime': json['busErrorUpdateTime'],
      'appUpdateChannel': json['appUpdateChannel'],
      'appUpdateCheckMode': json['appUpdateCheckMode'],
      'databaseAutoUpdateMode': json['databaseAutoUpdateMode'],
    },
    'platform': {
      'mobile': {
        'mobileMapProvider': json['mobileMapProvider'],
        'wearSyncEnabled': json['wearSyncEnabled'],
        'wearSelectedFavoriteIds': json['wearSelectedFavoriteIds'],
        'wearSmartSuggestionsEnabled': json['wearSmartSuggestionsEnabled'],
        'androidDiscordPresenceEnabled': json['androidDiscordPresenceEnabled'],
      },
      'desktop': {
        'desktopDiscordPresenceEnabled': json['desktopDiscordPresenceEnabled'],
        'desktopDiscordShowProvider': json['desktopDiscordShowProvider'],
        'desktopDiscordShowScreen': json['desktopDiscordShowScreen'],
        'desktopDiscordShowRouteName': json['desktopDiscordShowRouteName'],
      },
    },
  };
}

// Revision dominates clock skew. For concurrent confirmations only, prefer
// the later edit time, then stable model fields (including legacy no-time
// edits). Never use device map order or bucket modification time as a vote.
int _compareVisitEdits(SearchHistoryEntry a, SearchHistoryEntry b) {
  final revision = a.visitRevision.compareTo(b.visitRevision);
  if (revision != 0) return revision;
  final edited = a.visitEditedAtMs.compareTo(b.visitEditedAtMs);
  if (edited != 0) return edited;
  return jsonEncode(a.toJson()).compareTo(jsonEncode(b.toJson()));
}

int _compareSearches(SearchHistoryEntry a, SearchHistoryEntry b) {
  final time = a.timestampMs.compareTo(b.timestampMs);
  return time != 0 ? time : _compareVisitEdits(a, b);
}

Iterable<String> _historyMarkers(Object? device) {
  final raw = _stringMap(device)?['supersededVisits'];
  if (raw is! List) return const [];
  return raw.take(200).whereType<String>().where((key) => key.length == 64);
}

String _historyFingerprint(SearchHistoryEntry entry) {
  // Match legacy originals by visit identity; discriminate edited siblings.
  final version = [
    entry.provider.name,
    entry.routeKey,
    entry.visitPathId,
    entry.timestampMs,
    if (entry.visitRevision > 0) entry.toJson(),
  ];
  return sha256.convert(utf8.encode(jsonEncode(version))).toString();
}

Map<String, dynamic> _mergeJsonMaps(
  Map<String, dynamic> base,
  Map<String, dynamic> overlay,
) {
  final result = <String, dynamic>{
    for (final entry in base.entries) entry.key: _deepCloneJson(entry.value),
  };

  for (final entry in overlay.entries) {
    final existing = result[entry.key];
    final value = entry.value;
    if (existing is Map && value is Map) {
      result[entry.key] = _mergeJsonMaps(
        existing.map((key, value) => MapEntry(key.toString(), value)),
        value.map((key, value) => MapEntry(key.toString(), value)),
      );
      continue;
    }
    result[entry.key] = _deepCloneJson(value);
  }
  return result;
}

void _copyKnownKey(
  Map<String, dynamic> from,
  Map<String, dynamic> to,
  String key,
) {
  if (from.containsKey(key)) {
    to[key] = _deepCloneJson(from[key]);
  }
}

Map<String, dynamic>? _stringMap(Object? value) {
  if (value is! Map) {
    return null;
  }
  return value.map((key, item) => MapEntry(key.toString(), item));
}

DateTime? _dateTimeFromMs(int? value) {
  if (value == null) {
    return null;
  }
  return DateTime.fromMillisecondsSinceEpoch(value);
}

int? _latestModifiedAtMs(int? left, int? right) {
  if (left == null) return right;
  if (right == null) return left;
  return math.max(left, right);
}

Object? _deepCloneJson(Object? value) {
  if (value == null || value is num || value is bool || value is String) {
    return value;
  }
  if (value is List) {
    return value.map(_deepCloneJson).toList(growable: false);
  }
  if (value is Map) {
    return value.map(
      (key, item) => MapEntry(key.toString(), _deepCloneJson(item)),
    );
  }
  return '$value';
}
