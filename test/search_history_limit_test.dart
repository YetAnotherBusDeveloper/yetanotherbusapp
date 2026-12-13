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

  test(
    'a confirmed trip moves only its visit and deduplicates the new tab',
    () async {
      final controller = await createAdTestController();
      addTearDown(controller.dispose);
      Future<SearchHistoryEntry?> search(int path) => controller
          .addHistoryEntry(route, provider: BusProvider.tpe, pathId: path);
      Future<SearchHistoryEntry?> confirm(
        Future<SearchHistoryEntry?> opened,
        int path,
      ) => controller.updateLatestHistoryDestination(
        provider: BusProvider.tpe,
        routeKey: 307,
        openedEntry: opened,
        departurePathId: path,
        boardingStopId: 1,
        boardingStopName: 'First',
        destinationPathId: path,
        destinationStopId: 2,
        destinationStopName: 'Last',
      );

      await search(1);
      final opened = search(0);
      final first = confirm(opened, 1);
      final second = confirm(first, 2);
      await second;
      expect(controller.history.single.pathId, 2);
      expect(
        controller.history.single.timestampMs,
        (await opened)!.timestampMs,
      );
      expect((await controller.storage.loadHistory()).single.pathId, 2);

      await controller.clearHistory();
      await search(2);
      expect(await confirm(second, 1), isNull);
      expect(controller.history.single.pathId, 2);
      expect(controller.history.single.destinationStopId, isNull);

      final older = search(0);
      await older;
      await search(1);
      final rejected = confirm(older, 1);
      final restored = confirm(rejected, 0);
      expect(await rejected, same(await older));
      expect((await restored)!.destinationStopId, 2);
      expect(controller.history.map((e) => e.pathId), [1, 0, 2]);
      expect(controller.history.map((e) => e.destinationStopId), [
        null,
        2,
        null,
      ]);

      await controller.updateMaxHistory(0);
      final disabled = search(0);
      expect(await confirm(disabled, 1), isNull);
      expect(controller.history, isEmpty);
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
