import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:taiwanbus_flutter/core/account_sync_models.dart';
import 'package:taiwanbus_flutter/core/account_sync_service.dart';
import 'package:taiwanbus_flutter/core/app_analytics.dart';
import 'package:taiwanbus_flutter/core/app_build_info.dart';
import 'package:taiwanbus_flutter/core/app_controller.dart';
import 'package:taiwanbus_flutter/core/app_launch_service.dart';
import 'package:taiwanbus_flutter/core/app_update_installer.dart';
import 'package:taiwanbus_flutter/core/app_update_service.dart';
import 'package:taiwanbus_flutter/core/auth_service.dart';
import 'package:taiwanbus_flutter/core/bus_repository.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/core/storage_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
  });

  Future<AppController> signedIn(_GatedStorage storage) async {
    const build = AppBuildInfo(
      version: '1.0.0',
      buildNumber: '1',
      gitSha: 'test',
      defaultUpdateChannel: AppUpdateChannel.release,
    );
    final controller = AppController(
      repository: BusRepository(),
      storage: storage,
      analytics: await AppAnalytics.initialize(),
      buildInfo: build,
      appUpdateService: AppUpdateService(buildInfo: build),
      appUpdateInstaller: createAppUpdateInstaller(),
      authService: _FakeAuthService(),
      accountSyncService: _FakeAccountSyncService(
        remoteFavorites: const {
          'groupKinds': {'Commute': 'boarding', 'Weekend': 'mixed'},
          'groups': {
            'Commute': [
              {'provider': 'txg', 'routeKey': 73, 'pathId': 1, 'stopId': 12},
              {'provider': 'txg', 'routeKey': 73, 'pathId': 1, 'stopId': 13},
            ],
            'Weekend': [],
          },
        },
      ),
    );
    addTearDown(controller.dispose);
    await controller.completeAuthCallback(
      const AppLaunchAction(
        target: AppLaunchTarget.authCallback,
        authToken: 'test-token',
        authAccountId: 'test-account',
        authDeviceId: 'test-device',
      ),
    );
    await controller.ensureFavoritesReady();
    return controller;
  }

  const namespace = AccountSyncNamespace.favorites;
  test('an overlapping stop save keeps restored mixed group types', () async {
    final storage = _GatedStorage()..pauseNext = true;
    final controller = await signedIn(storage);
    final restore = controller.restoreAccountNamespace(namespace);
    await storage.started.future;
    final save = controller.addFavoriteStop(
      const FavoriteStop(
        provider: BusProvider.txg,
        routeKey: 73,
        pathId: 1,
        stopId: 14,
      ),
      groupName: 'Commute',
    );
    await Future<void>.delayed(Duration.zero);
    storage.release.complete();
    await restore;
    await save;
    final reopened = await signedIn(storage);
    expect(reopened.favoriteGroupKind('Weekend'), FavoriteGroupKind.mixed);
    expect(reopened.favoritesInGroup('Commute'), hasLength(3));
    expect(reopened.accountSyncStatusFor(namespace).localChanges, isTrue);
  });

  test(
    'a rejected second removal keeps the first dirty after reload',
    () async {
      final storage = _GatedStorage();
      final controller = await signedIn(storage);
      await controller.restoreAccountNamespace(namespace);
      final stops = controller.favoritesInGroup('Commute');
      expect(controller.accountSyncStatusFor(namespace).localChanges, isFalse);
      storage.pauseNext = true;
      final first = controller.removeFavoriteItem('Commute', stops.first);
      await storage.started.future;
      storage.rejectNext = true;
      final second = expectLater(
        controller.removeFavoriteItem('Commute', stops.last),
        throwsStateError,
      );
      await Future<void>.delayed(Duration.zero);
      storage.release.complete();
      await first;
      storage.reject.complete();
      await second;
      expect(controller.accountSyncStatusFor(namespace).localChanges, isTrue);
      final reopened = await signedIn(storage);
      expect(reopened.accountSyncStatusFor(namespace).localChanges, isTrue);
      expect(
        reopened.favoritesInGroup('Commute').single.stableKey,
        stops.last.stableKey,
      );
    },
  );

  test('a delayed restore cannot overwrite a newer local edit', () async {
    final storage = _GatedStorage();
    final controller = await signedIn(storage);
    await controller.restoreAccountNamespace(namespace);
    final cloud = controller.accountSyncService as _FakeAccountSyncService;
    final requested = Completer<void>();
    final release = Completer<void>();
    cloud.beforeFavoriteFetch = () {
      requested.complete();
      return release.future;
    };
    final restore = controller.restoreAccountNamespace(namespace);
    await requested.future;
    final stops = controller.favoritesInGroup('Commute');
    await controller.removeFavoriteItem('Commute', stops.first);
    release.complete();
    await expectLater(restore, throwsStateError);
    final reopened = await signedIn(storage);
    expect(reopened.favoritesInGroup('Commute'), hasLength(1));
    expect(reopened.accountSyncStatusFor(namespace).localChanges, isTrue);
  });

  test('a deleted group keeps its type until the payload commits', () async {
    final storage = _GatedStorage();
    final controller = await signedIn(storage);
    await controller.restoreAccountNamespace(namespace);
    Map<String, FavoriteGroupKind>? firstCommit;
    storage.afterFirstWrite = () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final groups = await storage.loadFavoriteGroups();
      firstCommit = await storage.loadFavoriteGroupKinds(groups.keys);
    };
    await controller.deleteFavoriteGroup('Weekend');
    // A process restart after the first write must observe either the intact
    // mixed group or no group at all, never a boarding-only replacement.
    expect(firstCommit, isNotNull);
    expect(firstCommit!['Weekend'], anyOf(isNull, FavoriteGroupKind.mixed));
    expect(firstCommit!['Commute'], FavoriteGroupKind.boarding);
    expect((await signedIn(storage)).favoriteGroupNames, ['Commute']);
  });

  test('a failed orphan kind cleanup cannot undo a deletion', () async {
    final storage = _GatedStorage();
    final controller = await signedIn(storage);
    await controller.restoreAccountNamespace(namespace);
    storage.rejectKinds = true;
    await controller.deleteFavoriteGroup('Weekend');
    expect(controller.favoriteGroupNames, ['Commute']);
    final reopened = await signedIn(storage);
    expect(reopened.favoriteGroupNames, ['Commute']);
    storage.rejectKinds = false;
    await reopened.addFavoriteGroup('Weekend', kind: FavoriteGroupKind.route);
    expect(
      (await signedIn(storage)).favoriteGroupKind('Weekend'),
      FavoriteGroupKind.route,
    );
  });

  test('account sync preserves a newly created empty favorite group', () async {
    final buildInfo = AppBuildInfo(
      version: '1.0.0',
      buildNumber: '1',
      gitSha: 'test',
      defaultUpdateChannel: AppUpdateChannel.release,
    );
    final storage = StorageService();
    await storage.saveAccountSyncLocalState(
      'test-account',
      const AccountSyncLocalState(
        syncEnabled: null,
        favorites: AccountSyncNamespaceLocalState(),
        preferences: AccountSyncNamespaceLocalState(
          lastSuccessfulSyncAtMs: 1,
          lastSyncedServerRevision: 1,
        ),
      ),
    );
    final syncService = _FakeAccountSyncService();
    final controller = AppController(
      repository: BusRepository(),
      storage: storage,
      analytics: await AppAnalytics.initialize(),
      buildInfo: buildInfo,
      appUpdateService: AppUpdateService(buildInfo: buildInfo),
      appUpdateInstaller: createAppUpdateInstaller(),
      authService: _FakeAuthService(),
      accountSyncService: syncService,
    );
    addTearDown(controller.dispose);

    await controller.addFavoriteGroup('New group');
    await controller.completeAuthCallback(
      const AppLaunchAction(
        target: AppLaunchTarget.authCallback,
        authToken: 'test-token',
        authAccountId: 'test-account',
        authDeviceId: 'test-device',
        authRole: 'user',
        authProvider: 'test',
        authDisplayName: 'Test User',
      ),
    );

    await controller.syncAllAccountData();

    expect(syncService.favoritePayload, {
      'groupKinds': {'New group': 'boarding'},
      'groups': {'New group': <dynamic>[]},
    });
    expect(syncService.favoriteSchemaVersion, 2);
    expect(syncService.favoriteRestoreCount, 0);
    expect(controller.favoriteGroupNames, ['Old group', 'New group']);
    expect(controller.favoritesInGroup('Old group'), hasLength(1));
    expect(controller.favoritesInGroup('New group'), isEmpty);
  });

  test(
    'typed favorite groups enforce type, duplicate, and total limits',
    () async {
      final storage = StorageService();
      final controller = AppController(
        repository: BusRepository(),
        storage: storage,
        analytics: await AppAnalytics.initialize(),
        buildInfo: AppBuildInfo(
          version: '1.0.0',
          buildNumber: '1',
          gitSha: 'test',
          defaultUpdateChannel: AppUpdateChannel.release,
        ),
        appUpdateService: AppUpdateService(
          buildInfo: AppBuildInfo(
            version: '1.0.0',
            buildNumber: '1',
            gitSha: 'test',
            defaultUpdateChannel: AppUpdateChannel.release,
          ),
        ),
        appUpdateInstaller: createAppUpdateInstaller(),
        authService: _FakeAuthService(),
        accountSyncService: _FakeAccountSyncService(),
      );
      addTearDown(controller.dispose);

      await controller.addFavoriteGroup(
        'Routes',
        kind: FavoriteGroupKind.route,
      );
      await controller.addFavoriteGroup('Mixed', kind: FavoriteGroupKind.mixed);

      const station = FavoriteStation(
        provider: BusProvider.tpe,
        stationId: 'TPE-STATION',
        stationName: '臺北車站',
      );
      expect(
        controller.addFavoriteItem(station, groupName: 'Routes'),
        throwsA(isA<FavoriteGroupTypeMismatchException>()),
      );

      for (var index = 0; index < 25; index += 1) {
        await controller.addFavoriteItem(
          FavoriteRoute(
            provider: BusProvider.tpe,
            routeKey: index,
            routeId: 'TPE-$index',
            routeName: '$index',
          ),
          groupName: 'Routes',
        );
      }
      await controller.addFavoriteItem(
        const FavoriteRoute(
          provider: BusProvider.tpe,
          routeKey: 0,
          routeId: 'TPE-0',
          routeName: 'updated',
        ),
        groupName: 'Routes',
      );

      expect(controller.favoritesInGroup('Routes'), hasLength(25));
      expect(
        (controller.favoritesInGroup('Routes').first as FavoriteRoute)
            .routeName,
        'updated',
      );
      expect(
        controller.addFavoriteItem(station, groupName: 'Mixed'),
        throwsA(isA<FavoriteGroupFullException>()),
      );
    },
  );

  test(
    'route history sync is opt-in, preserves other devices, and removes its own bucket when disabled',
    () async {
      final storage = StorageService();
      final syncService = _FakeAccountSyncService(
        remotePreferences: const {
          'routeHistory': {
            'version': 1,
            'devices': {
              'remote-device': {
                'modifiedAtMs': 2,
                'history': [
                  {
                    'provider': 'nwt',
                    'routeKey': 99,
                    'routeName': '遠端路線',
                    'timestampMs': 2,
                  },
                  {
                    'provider': 7,
                    'routeKey': 100,
                    'routeName': '損壞資料',
                    'timestampMs': 3,
                  },
                ],
                'routeUsageProfiles': [
                  {
                    'provider': 'nwt',
                    'routeKey': 100,
                    'routeName': 7,
                    'totalOpens': 1,
                    'lastOpenedAtMs': 3,
                  },
                ],
              },
            },
          },
        },
      );
      final buildInfo = AppBuildInfo(
        version: '1.0.0',
        buildNumber: '1',
        gitSha: 'test',
        defaultUpdateChannel: AppUpdateChannel.release,
      );
      final controller = AppController(
        repository: BusRepository(),
        storage: storage,
        analytics: await AppAnalytics.initialize(),
        buildInfo: buildInfo,
        appUpdateService: AppUpdateService(buildInfo: buildInfo),
        appUpdateInstaller: createAppUpdateInstaller(),
        authService: _FakeAuthService(),
        accountSyncService: syncService,
      );
      addTearDown(controller.dispose);

      await controller.completeAuthCallback(
        const AppLaunchAction(
          target: AppLaunchTarget.authCallback,
          authToken: 'test-token',
          authAccountId: 'test-account',
          authDeviceId: 'test-device',
          authRole: 'user',
          authProvider: 'test',
          authDisplayName: 'Test User',
        ),
      );
      expect(controller.routeHistorySyncEnabled, isFalse);

      await controller.addHistoryEntry(
        const RouteSummary(
          sourceProvider: 'nwt',
          hashMd5: '',
          routeKey: 12,
          routeId: '12',
          routeName: '本機路線',
          officialRouteName: '本機路線',
          description: '',
          category: '',
          sequence: 0,
          rtrip: 0,
        ),
        provider: BusProvider.nwt,
        pathId: 0,
        pathName: '往市區',
      );
      await controller.setRouteHistorySyncEnabled(true);
      await controller.recordRouteSelection(
        provider: BusProvider.nwt,
        routeKey: 12,
        routeName: '本機路線',
        selectedAt: DateTime.now(),
        pathId: 0,
      );
      await controller.recordRouteSelection(
        provider: BusProvider.nwt,
        routeKey: 12,
        routeName: '本機路線',
        selectedAt: DateTime.now(),
        pathId: 1,
      );
      for (var index = 0; index < 3; index++) {
        await controller.recordDestinationChoice(
          provider: BusProvider.nwt,
          routeKey: 12,
          departurePathId: 0,
          boardingStopId: 10,
          destinationPathId: 0,
          destinationStopId: 20,
          destinationStopName: '終點',
        );
      }
      expect(
        controller.routeUsageProfiles.map((profile) => profile.pathId),
        containsAll(<int?>[0, 1]),
      );
      expect(syncService.preferencePayload, isNull);

      await controller.setAccountSyncEnabled(true);

      final enabledDevices =
          (syncService.preferencePayload!['routeHistory'] as Map)['devices']
              as Map;
      expect(
        (syncService.preferencePayload!['routeHistory'] as Map)['version'],
        3,
      );
      expect(
        enabledDevices.keys,
        containsAll(['remote-device', 'test-device']),
      );
      expect(
        controller.history.map((entry) => entry.routeKey),
        containsAll([12, 99]),
      );

      await controller.setRouteHistorySyncEnabled(false);

      final disabledDevices =
          (syncService.preferencePayload!['routeHistory'] as Map)['devices']
              as Map;
      expect(disabledDevices.keys, contains('remote-device'));
      expect(disabledDevices.keys, isNot(contains('test-device')));
      expect(controller.routeHistorySyncEnabled, isFalse);
      final localState = await storage.loadAccountSyncLocalState(
        'test-account',
      );
      expect(localState.routeHistoryDevicePayload, isNotNull);

      await controller.setRouteHistorySyncEnabled(true);
      final reenabledDevices =
          (syncService.preferencePayload!['routeHistory'] as Map)['devices']
              as Map;
      final ownProfiles =
          (reenabledDevices['test-device'] as Map)['routeUsageProfiles']
              as List;
      expect(ownProfiles, hasLength(2));
      expect(
        ownProfiles.map((profile) => (profile as Map)['totalSelections']),
        everyElement(1),
      );
      expect(
        ownProfiles.map((profile) => (profile as Map)['pathId']),
        containsAll([0, 1]),
      );
      final ownDestinationChoices =
          (reenabledDevices['test-device'] as Map)['destinationChoiceProfiles']
              as List;
      expect(ownDestinationChoices, hasLength(1));
      expect((ownDestinationChoices.single as Map)['destinationStopId'], 20);

      await controller.setAccountSyncEnabled(false);
      syncService.failPreferenceWrites = true;
      await expectLater(
        controller.setRouteHistorySyncEnabled(false),
        throwsStateError,
      );
      expect(controller.routeHistorySyncEnabled, isFalse);
      final pendingState = await storage.loadAccountSyncLocalState(
        'test-account',
      );
      expect(pendingState.routeHistoryDeletionPending, isTrue);

      syncService.failPreferenceWrites = false;
      await controller.setRouteHistorySyncEnabled(false);
      final optOutDevices =
          (syncService.preferencePayload!['routeHistory'] as Map)['devices']
              as Map;
      expect(optOutDevices.keys, isNot(contains('test-device')));
      expect(controller.routeHistorySyncEnabled, isFalse);
      final deletedState = await storage.loadAccountSyncLocalState(
        'test-account',
      );
      expect(deletedState.routeHistoryDeletionPending, isFalse);

      await controller.logoutAuth();
      expect(controller.history.map((entry) => entry.routeKey), [12]);
    },
  );

  test(
    'a local stop-history clear survives a later merge from another device',
    () async {
      final oldVisitAt = DateTime.now()
          .subtract(const Duration(hours: 1))
          .millisecondsSinceEpoch;
      final remoteProfile = RouteUsageProfile(
        provider: BusProvider.tpe,
        routeKey: 500,
        pathId: 0,
        routeName: '500',
        totalOpens: 1,
        lastOpenedAtMs: oldVisitAt,
        visits: [RouteVisit(atMs: oldVisitAt, stopId: 7)],
      );
      final syncService = _FakeAccountSyncService(
        remotePreferences: {
          'routeHistory': {
            'version': 3,
            'devices': {
              'remote-device': {
                'modifiedAtMs': 1,
                'history': const [],
                'routeUsageProfiles': [remoteProfile.toJson()],
                'destinationChoiceProfiles': const [],
              },
            },
          },
        },
      );
      final buildInfo = AppBuildInfo(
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
        authService: _FakeAuthService(),
        accountSyncService: syncService,
      );
      addTearDown(controller.dispose);
      await controller.completeAuthCallback(
        const AppLaunchAction(
          target: AppLaunchTarget.authCallback,
          authToken: 'test-token',
          authAccountId: 'test-account',
          authDeviceId: 'test-device',
          authRole: 'user',
          authProvider: 'test',
          authDisplayName: 'Test User',
        ),
      );

      const route = RouteSummary(
        sourceProvider: 'TPE',
        hashMd5: '',
        routeKey: 500,
        routeId: 'TPE500',
        routeName: '500',
        officialRouteName: '500',
        description: '',
        category: '',
        sequence: 0,
        rtrip: 0,
      );
      await controller.setRouteHistorySyncEnabled(true);
      await controller.recordRouteVisit(
        route,
        provider: BusProvider.tpe,
        pathId: 0,
        stopId: 7,
        openedAt: DateTime.fromMillisecondsSinceEpoch(oldVisitAt),
      );
      await controller.clearRouteSelectionHistory();
      await controller.setAccountSyncEnabled(true);

      expect(
        controller.routeUsageProfiles
            .expand((profile) => profile.visits)
            .where((visit) => visit.atMs <= oldVisitAt)
            .map((visit) => visit.stopId),
        everyElement(isNull),
      );
      // The clear is local policy, not a request to erase the other device's
      // cloud bucket.
      final sentDevices =
          (syncService.preferencePayload!['routeHistory'] as Map)['devices']
              as Map;
      final sentRemote = sentDevices['remote-device'] as Map;
      final sentVisit =
          ((sentRemote['routeUsageProfiles'] as List).single as Map)['visits']
              as List;
      expect((sentVisit.single as Map)['s'], 7);
    },
  );

  test(
    'a clear before first sync tombstones old destination choices',
    () async {
      final oldSelectionAt = DateTime.now()
          .subtract(const Duration(hours: 1))
          .millisecondsSinceEpoch;
      final remoteChoice = DestinationChoiceProfile(
        provider: BusProvider.tpe,
        routeKey: 500,
        departurePathId: 0,
        boardingStopId: 7,
        destinationPathId: 0,
        destinationStopId: 12,
        selectionTimestampsMs: [oldSelectionAt],
      );
      final syncService = _FakeAccountSyncService(
        remotePreferences: {
          'routeHistory': {
            'version': 3,
            'devices': {
              'remote-device': {
                'modifiedAtMs': 1,
                'history': const [],
                'routeUsageProfiles': const [],
                'destinationChoiceProfiles': [remoteChoice.toJson()],
              },
            },
          },
        },
      );
      final storage = StorageService();
      final buildInfo = AppBuildInfo(
        version: '1.0.0',
        buildNumber: '1',
        gitSha: 'test',
        defaultUpdateChannel: AppUpdateChannel.release,
      );
      final controller = AppController(
        repository: BusRepository(),
        storage: storage,
        analytics: await AppAnalytics.initialize(),
        buildInfo: buildInfo,
        appUpdateService: AppUpdateService(buildInfo: buildInfo),
        appUpdateInstaller: createAppUpdateInstaller(),
        authService: _FakeAuthService(),
        accountSyncService: syncService,
      );
      addTearDown(controller.dispose);
      await controller.completeAuthCallback(
        const AppLaunchAction(
          target: AppLaunchTarget.authCallback,
          authToken: 'test-token',
          authAccountId: 'test-account',
          authDeviceId: 'test-device',
          authRole: 'user',
          authProvider: 'test',
          authDisplayName: 'Test User',
        ),
      );

      await controller.clearRouteSelectionHistory();
      await controller.setRouteHistorySyncEnabled(true);
      await controller.setAccountSyncEnabled(true);

      expect(controller.destinationChoiceProfiles, isEmpty);
      final devices =
          (syncService.preferencePayload!['routeHistory'] as Map)['devices']
              as Map;
      expect(
        (devices['test-device'] as Map)['selectionHistoryClearedAtMs'],
        isNotNull,
      );
      // The local tombstone filters the imported result; it does not erase the
      // other device's cloud bucket from the document.
      expect(
        ((devices['remote-device'] as Map)['destinationChoiceProfiles']
            as List),
        hasLength(1),
      );
    },
  );

  test('logout restore applies the local clear tombstone', () async {
    final oldAt = DateTime.now()
        .subtract(const Duration(hours: 1))
        .millisecondsSinceEpoch;
    final clearedAt = DateTime.now().millisecondsSinceEpoch;
    final routeProfile = RouteUsageProfile(
      provider: BusProvider.tpe,
      routeKey: 500,
      pathId: 0,
      routeName: '500',
      totalOpens: 1,
      lastOpenedAtMs: oldAt,
      visits: [RouteVisit(atMs: oldAt, stopId: 7)],
    );
    final destinationProfile = DestinationChoiceProfile(
      provider: BusProvider.tpe,
      routeKey: 500,
      departurePathId: 0,
      boardingStopId: 7,
      destinationPathId: 0,
      destinationStopId: 12,
      selectionTimestampsMs: [oldAt],
    );
    final storage = StorageService();
    await storage.saveAccountSyncLocalState(
      'test-account',
      AccountSyncLocalState.empty().copyWith(
        routeHistorySyncEnabled: true,
        routeHistoryModifiedAtMs: clearedAt,
        routeHistoryDevicePayload: {
          'modifiedAtMs': clearedAt,
          'selectionHistoryClearedAtMs': clearedAt,
          'history': const [],
          'routeUsageProfiles': [routeProfile.toJson()],
          'destinationChoiceProfiles': [destinationProfile.toJson()],
        },
      ),
    );
    final buildInfo = AppBuildInfo(
      version: '1.0.0',
      buildNumber: '1',
      gitSha: 'test',
      defaultUpdateChannel: AppUpdateChannel.release,
    );
    final controller = AppController(
      repository: BusRepository(),
      storage: storage,
      analytics: await AppAnalytics.initialize(),
      buildInfo: buildInfo,
      appUpdateService: AppUpdateService(buildInfo: buildInfo),
      appUpdateInstaller: createAppUpdateInstaller(),
      authService: _FakeAuthService(),
      accountSyncService: _FakeAccountSyncService(),
    );
    addTearDown(controller.dispose);
    await controller.completeAuthCallback(
      const AppLaunchAction(
        target: AppLaunchTarget.authCallback,
        authToken: 'test-token',
        authAccountId: 'test-account',
        authDeviceId: 'test-device',
        authRole: 'user',
        authProvider: 'test',
        authDisplayName: 'Test User',
      ),
    );

    await controller.logoutAuth();

    expect(controller.routeUsageProfiles.single.visits.single.stopId, isNull);
    expect(controller.destinationChoiceProfiles, isEmpty);
  });
}

class _GatedStorage extends StorageService {
  var pauseNext = false;
  var rejectNext = false;
  final started = Completer<void>();
  final release = Completer<void>();
  final reject = Completer<void>();

  var rejectKinds = false;
  Future<void> Function()? afterFirstWrite;

  Future<void> _observeWrite() async {
    final observe = afterFirstWrite;
    afterFirstWrite = null;
    await observe?.call();
  }

  @override
  Future<void> saveFavoriteGroupKinds(
    Map<String, FavoriteGroupKind> kinds,
  ) async {
    if (rejectKinds) throw StateError('kind cleanup rejected');
    await super.saveFavoriteGroupKinds(kinds);
    await _observeWrite();
  }

  @override
  Future<void> saveFavoriteGroups(
    Map<String, List<FavoriteItem>> value, {
    int? modifiedAtMs,
  }) async {
    if (rejectNext) {
      rejectNext = false;
      await reject.future;
      throw StateError('rejected second edit');
    }
    await super.saveFavoriteGroups(value, modifiedAtMs: modifiedAtMs);
    await _observeWrite();
    if (pauseNext) {
      pauseNext = false;
      started.complete();
      await release.future;
    }
  }
}

class _FakeAuthService extends AuthService {
  AuthSession? _fakeSession;

  @override
  AuthSession? get session => _fakeSession;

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
  Future<AuthAccount> fetchAccount() async {
    return const AuthAccount(
      accountId: 'test-account',
      deviceId: 'test-device',
      role: 'user',
      device: null,
      identities: [],
    );
  }
}

class _FakeAccountSyncService extends AccountSyncService {
  _FakeAccountSyncService({
    this.remotePreferences = const {},
    this.remoteFavorites = const {'groups': {}},
  });

  final Map<String, dynamic> remoteFavorites;
  Future<void> Function()? beforeFavoriteFetch;

  static const _oldFavorite = {
    'provider': 'tpe',
    'routeKey': 123,
    'pathId': 0,
    'stopId': 456,
  };

  Map<String, dynamic>? favoritePayload;
  Map<String, dynamic>? preferencePayload;
  int? favoriteSchemaVersion;
  int favoriteRestoreCount = 0;
  bool failPreferenceWrites = false;
  final Map<String, dynamic> remotePreferences;

  @override
  Future<AccountSyncSummary> fetchSummary() async {
    return AccountSyncSummary(
      serverTime: DateTime.utc(2026, 7, 14),
      documents: {
        AccountSyncNamespace.favorites: _document(
          AccountSyncNamespace.favorites,
          payload: const {
            'groups': {
              'Old group': [_oldFavorite],
            },
          },
        ),
        AccountSyncNamespace.preferences: _document(
          AccountSyncNamespace.preferences,
          payload: remotePreferences,
        ),
      },
    );
  }

  @override
  Future<AccountSyncDocument> fetchDocument(
    AccountSyncNamespace namespace,
  ) async {
    if (namespace == AccountSyncNamespace.favorites) {
      favoriteRestoreCount += 1;
      await beforeFavoriteFetch?.call();
      return _document(namespace, payload: remoteFavorites);
    }
    return _document(namespace, payload: const {'groups': {}});
  }

  @override
  Future<AccountSyncWriteResult> upsertDocument({
    required AccountSyncNamespace namespace,
    required Map<String, dynamic> payload,
    required DateTime clientModifiedAt,
    required int schemaVersion,
    AccountSyncConflictPolicy conflictPolicy = AccountSyncConflictPolicy.abort,
    int? baseRevision,
    String? baseEtag,
  }) async {
    if (namespace == AccountSyncNamespace.favorites) {
      favoritePayload = payload;
      favoriteSchemaVersion = schemaVersion;
    } else {
      if (failPreferenceWrites) {
        throw StateError('preference write failed');
      }
      preferencePayload = payload;
    }
    final documentPayload = namespace == AccountSyncNamespace.favorites
        ? {
            'groupKinds': {
              'Old group': 'boarding',
              ...((payload['groupKinds'] as Map).map(
                (key, value) => MapEntry(key.toString(), value),
              )),
            },
            'groups': {
              'Old group': [_oldFavorite],
              ...((payload['groups'] as Map).map(
                (key, value) => MapEntry(key.toString(), value),
              )),
            },
          }
        : payload;
    return AccountSyncWriteResult(
      status: 'updated',
      conflictPolicy: conflictPolicy,
      document: _document(namespace, payload: documentPayload),
    );
  }

  AccountSyncDocument _document(
    AccountSyncNamespace namespace, {
    required Map<String, dynamic> payload,
  }) {
    final timestamp = DateTime.utc(2026, 7, 14);
    return AccountSyncDocument(
      namespace: namespace,
      hasData: true,
      schemaVersion: namespace == AccountSyncNamespace.favorites ? 2 : 1,
      revision: 1,
      etag: 'test-etag',
      updatedAt: timestamp,
      lastSyncedAt: timestamp,
      lastClientModifiedAt: timestamp,
      payloadSizeBytes: 1,
      payload: payload,
    );
  }
}
