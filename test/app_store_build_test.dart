import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:taiwanbus_flutter/core/app_build_info.dart';
import 'package:taiwanbus_flutter/core/app_update_service.dart';
import 'package:taiwanbus_flutter/core/models.dart';

import 'support/ad_test_controller.dart';

// Run with --dart-define=APP_BUILD_APP_STORE=true to cover the App Store
// branch; the default run checks that the fake service is wired up, so the
// App Store expectations cannot pass by accident.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('App Store builds never offer updates from GitHub', () async {
    final updates = _CountingAppUpdateService();
    final controller = await createAdTestController(appUpdateService: updates);
    addTearDown(controller.dispose);

    final manual = await controller.checkForAppUpdate();
    final onLaunch = await controller.maybeCheckForAppUpdateOnLaunch();

    if (AppBuildInfo.isAppStoreBuild) {
      expect(manual.status, AppUpdateStatus.unavailable);
      expect(onLaunch, isNull);
      expect(updates.checks, 0);
      expect(AppSettings.defaults().appUpdateCheckMode, AppUpdateCheckMode.off);
      expect(
        AppSettings.fromJson(const {}).appUpdateCheckMode,
        AppUpdateCheckMode.off,
      );
    } else {
      expect(manual.status, AppUpdateStatus.upToDate);
      expect(updates.checks, greaterThan(0));
    }
  });
}

class _CountingAppUpdateService extends AppUpdateService {
  _CountingAppUpdateService()
    : super(
        buildInfo: const AppBuildInfo(
          version: '1.0.0',
          buildNumber: '1',
          gitSha: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
          defaultUpdateChannel: AppUpdateChannel.release,
        ),
      );

  int checks = 0;

  @override
  Future<AppUpdateCheckResult> checkForUpdates(AppUpdateChannel channel) async {
    checks++;
    return const AppUpdateCheckResult(
      status: AppUpdateStatus.upToDate,
      message: 'up to date',
    );
  }
}
