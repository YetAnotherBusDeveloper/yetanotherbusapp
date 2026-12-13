import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:taiwanbus_flutter/core/models.dart';

import 'support/ad_test_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  const route = RouteSummary(
    sourceProvider: 'tpe',
    hashMd5: '',
    routeKey: 307,
    routeId: '307',
    routeName: '307',
    officialRouteName: '307',
    description: '',
    category: '',
    sequence: 0,
    rtrip: 1,
  );

  test(
    'opening a route with history disabled keeps no entry or error',
    () async {
      final controller = await createAdTestController();
      addTearDown(controller.dispose);
      await controller.addHistoryEntry(
        route,
        provider: BusProvider.tpe,
        pathId: 1,
      );
      expect(controller.history, hasLength(1));
      await controller.updateMaxHistory(0);
      expect(controller.history, isEmpty);
      await controller.addHistoryEntry(
        route,
        provider: BusProvider.tpe,
        pathId: 1,
      );
      expect(controller.history, isEmpty);
      expect(await controller.storage.loadHistory(), isEmpty);
      await controller.updateMaxHistory(1);
      await controller.addHistoryEntry(
        route,
        provider: BusProvider.tpe,
        pathId: 1,
      );
      expect(controller.history.single.routeName, '307');
    },
  );

  test('a returning user can still open 307 with zero history', () async {
    final first = await createAdTestController();
    addTearDown(first.dispose);
    await first.initializeForFirstFrame();
    await first.completeOnboarding();
    await first.updateAlwaysShowSeconds(true);
    await first.updateMaxHistory(0);
    final returning = await createAdTestController();
    addTearDown(returning.dispose);
    await returning.initializeForFirstFrame();
    expect(returning.needsOnboarding, isFalse);
    expect(returning.settings.alwaysShowSeconds, isTrue);
    expect(returning.settings.maxHistory, 0);
    await returning.addHistoryEntry(
      route,
      provider: BusProvider.tpe,
      pathId: 1,
    );
    expect(returning.history, isEmpty);
    expect(await returning.storage.loadHistory(), isEmpty);
  });
}
