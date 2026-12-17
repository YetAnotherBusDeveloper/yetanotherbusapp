import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:taiwanbus_flutter/core/account_sync_service.dart';
import 'package:taiwanbus_flutter/core/app_analytics.dart';
import 'package:taiwanbus_flutter/core/app_build_info.dart';
import 'package:taiwanbus_flutter/core/app_controller.dart';
import 'package:taiwanbus_flutter/core/app_update_installer.dart';
import 'package:taiwanbus_flutter/core/app_update_service.dart';
import 'package:taiwanbus_flutter/core/auth_service.dart';
import 'package:taiwanbus_flutter/core/background_image_store.dart';
import 'package:taiwanbus_flutter/core/bus_repository.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/core/storage_service.dart';

import 'support/ad_test_controller.dart';

class _SwitchHost extends InMemorySharedPreferencesStore {
  _SwitchHost() : super.empty();

  Object? rejectNext;
  bool rejectRead = false;
  @override
  Future<Map<String, Object>> getAll() async {
    if (rejectRead) throw Exception('temporary settings read failure');
    return super.getAll();
  }

  Completer<void>? gate;
  final started = Completer<void>();

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (key == 'flutter.app_settings') {
      final reject = rejectNext;
      rejectNext = null;
      if (reject is Exception) throw reject;
      if (reject == false) return false;
      if (gate != null) {
        if (!started.isCompleted) started.complete();
        await gate!.future;
      }
    }
    return super.setValue(valueType, key, value);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
  });
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test(
    'retry a failed startup read without overwriting local switches',
    () async {
      final host = _SwitchHost();
      await host.setValue(
        'String',
        'flutter.app_settings',
        '{"featureSwitches":{"metro":false},"maxHistory":12}',
      );
      SharedPreferencesStorePlatform.instance = host;
      final controller = await createAdTestController();
      addTearDown(controller.dispose);
      host.rejectRead = true;
      await expectLater(controller.initializeForFirstFrame(), throwsException);
      host.rejectRead = false;
      await controller.initializeForFirstFrame();
      expect(controller.settings.disabledFeatures, {AppFeature.metro});
      expect(controller.settings.maxHistory, 12);
    },
  );

  test(
    'local edits serialize with each other, preserve the sync clock and survive restart',
    () async {
      final host = _SwitchHost();
      SharedPreferencesStorePlatform.instance = host;
      final controller = await createAdTestController();
      addTearDown(controller.dispose);
      final storage = controller.storage;
      await storage.saveSettings(
        AppSettings.defaults().copyWith(maxHistory: 15),
        modifiedAtMs: 400,
      );
      await storage.saveRailOdSelection(
        'tra',
        origin: 'Taichung',
        dest: 'Taipei',
      );
      await controller.initializeForFirstFrame();
      host.gate = Completer<void>();
      final first = controller.updateFeatureEnabled(AppFeature.tra, false);
      await host.started.future;
      final more = [
        controller.updateFeatureEnabled(AppFeature.tra, true),
        controller.updateFeatureEnabled(AppFeature.metro, false),
        controller.updateFeatureEnabled(AppFeature.tra, false),
      ];
      host.gate!.complete();
      expect(await Future.wait([first, ...more]), everyElement(isTrue));
      expect(await storage.loadSettingsLastModifiedAtMs(), 400);
      final other = await createAdTestController();
      addTearDown(other.dispose);
      await other.initializeForFirstFrame();
      expect(other.settings.disabledFeatures, {
        AppFeature.tra,
        AppFeature.metro,
      });
      expect(other.settings.maxHistory, 15);
      expect(await storage.loadRailOdSelection('tra'), (
        origin: 'Taichung',
        dest: 'Taipei',
      ));
    },
  );

  test(
    'unrelated setting written during a switch edit is not rolled back',
    () async {
      final host = _SwitchHost();
      SharedPreferencesStorePlatform.instance = host;
      final controller = await createAdTestController();
      addTearDown(controller.dispose);
      await controller.initializeForFirstFrame();
      host.gate = Completer<void>();
      final first = controller.updateFeatureEnabled(AppFeature.metro, false);
      await host.started.future;
      final other = controller.updateEnableCompactMode(true);
      host.gate!.complete();
      expect(await first, isTrue);
      await other;
      final stored = await controller.storage.loadSettings();
      expect(stored.enableCompactMode, isTrue);
      expect(stored.disabledFeatures, {AppFeature.metro});
      expect(controller.settings.toJson(), stored.toJson());
    },
  );

  for (final rejection in [false, Exception('disk full')]) {
    test(
      'a failed switch write ($rejection) rolls back the prefs cache and retries',
      () async {
        final host = _SwitchHost();
        SharedPreferencesStorePlatform.instance = host;
        final controller = await createAdTestController();
        addTearDown(controller.dispose);
        await controller.initializeForFirstFrame();
        await controller.updateFeatureEnabled(AppFeature.thsr, false);
        host.rejectNext = rejection;
        expect(
          await controller.updateFeatureEnabled(AppFeature.thsr, true),
          isFalse,
        );
        expect(controller.failedFeatureValue(AppFeature.thsr), isTrue);
        expect(controller.settings.disabledFeatures, {AppFeature.thsr});
        expect((await controller.storage.loadSettings()).disabledFeatures, {
          AppFeature.thsr,
        });
        expect(
          await controller.updateFeatureEnabled(AppFeature.thsr, true),
          isTrue,
        );
        expect(controller.failedFeatureValue(AppFeature.thsr), isNull);
        expect(
          (await controller.storage.loadSettings()).disabledFeatures,
          isEmpty,
        );
      },
    );
  }

  for (final failCleanup in [false, true]) {
    test(
      'startup cleanup is deferred and serialized (failure=$failCleanup)',
      () async {
        final store = _DeferredCleanupStore();
        final storage = StorageService();
        await storage.saveSettings(
          AppSettings.defaults().copyWith(desktopDiscordPresenceEnabled: false),
        );
        const buildInfo = AppBuildInfo(
          version: '1.0.0',
          buildNumber: '1',
          gitSha: 'test',
          defaultUpdateChannel: AppUpdateChannel.release,
        );
        final controller = AppController(
          repository: _NoDatabaseRepository(),
          storage: storage,
          analytics: AppAnalytics.deferred(),
          buildInfo: buildInfo,
          appUpdateService: AppUpdateService(buildInfo: buildInfo),
          appUpdateInstaller: createAppUpdateInstaller(),
          authService: AuthService(),
          accountSyncService: AccountSyncService(),
          backgroundImageStore: store,
        );
        addTearDown(controller.dispose);

        await controller.initialize();
        expect(controller.initialized, isTrue);
        expect(store.cleanups, 0);
        expect(store.normalizations, [false]);

        final startup = controller.initializeAfterFirstFrame();
        await store.cleanupStarted.future;
        await controller.initializeAfterFirstFrame();
        expect(store.cleanups, 1);

        final update = controller.updatePageBackgroundImagePath(
          'bus',
          'new.png',
        );
        await Future<void>.delayed(Duration.zero);
        // The new file cannot be imported until cleanup has finished.
        expect(store.normalizations, [false]);
        if (failCleanup) {
          store.cleanupFinished.completeError(StateError('cleanup failed'));
        } else {
          store.cleanupFinished.complete();
        }
        await update;
        await startup;
        expect(controller.settings.pageBackgroundImagePaths, {
          'bus': 'new.png',
        });
        expect((await storage.loadSettings()).pageBackgroundImagePaths, {
          'bus': 'new.png',
        });
        expect(store.normalizations, [false, true]);
      },
    );
  }
}

class _DeferredCleanupStore extends BackgroundImageStore {
  final cleanupStarted = Completer<void>();
  final cleanupFinished = Completer<void>();
  final normalizations = <bool>[];
  var cleanups = 0;

  @override
  Future<Map<String, String>> normalizeSettingsPaths(
    Map<String, String> paths, {
    bool cleanup = true,
  }) async {
    normalizations.add(cleanup);
    return Map.of(paths);
  }

  @override
  Future<void> cleanupUnusedImages(Iterable<String> referencedPaths) {
    cleanups++;
    cleanupStarted.complete();
    return cleanupFinished.future;
  }
}

class _NoDatabaseRepository extends BusRepository {
  @override
  Future<bool> databaseExists(BusProvider provider) async => false;
}
