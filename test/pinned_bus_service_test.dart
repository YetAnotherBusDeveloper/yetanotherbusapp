import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:taiwanbus_flutter/core/pinned_bus_service.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('PinnedBusService', () {
    test('persists pinned bus across reopen and filters by route', () async {
      final serviceA = const PinnedBusService();
      final t0 = DateTime(2026, 12, 5, 13, 48);

      final pinned = await serviceA.pinBus(
        provider: 'txg',
        routeKey: 300,
        vehicleId: 'EAL-5960',
        pathId: 1,
        routeName: '綠3',
        now: t0,
      );
      expect(pinned, isNotNull);
      expect(pinned!.expiresAt, t0.add(const Duration(hours: 2)));

      // Fresh service instance simulates app reopen.
      final serviceB = const PinnedBusService();
      final loaded = await serviceB.loadForRoute(
        provider: 'txg',
        routeKey: 300,
        now: t0.add(const Duration(minutes: 45)),
      );
      expect(loaded, hasLength(1));
      expect(loaded.first.vehicleId, 'EAL-5960');
      expect(
        loaded.first.matchesVehicle(
          provider: 'TXG',
          routeKey: 300,
          vehicleId: ' eal-5960 ',
        ),
        isTrue,
      );
      expect(
        loaded.first.remainingAt(t0.add(const Duration(minutes: 45))),
        const Duration(minutes: 75),
      );

      final otherRoute = await serviceB.loadForRoute(
        provider: 'txg',
        routeKey: 301,
        now: t0.add(const Duration(minutes: 45)),
      );
      expect(otherRoute, isEmpty);
    });

    test('auto-clears pinned bus after 2 hours and prunes storage', () async {
      const service = PinnedBusService();
      final t0 = DateTime(2026, 12, 5, 13, 48);

      await service.pinBus(
        provider: 'txg',
        routeKey: 300,
        vehicleId: 'EAL-5960',
        now: t0,
      );

      // Still active right before 2 hours.
      final beforeExpiry = await service.loadForRoute(
        provider: 'txg',
        routeKey: 300,
        now: t0.add(const Duration(hours: 1, minutes: 59)),
      );
      expect(beforeExpiry, hasLength(1));

      // Automatically cleared at exactly 2 hours.
      final atExpiry = await service.loadForRoute(
        provider: 'txg',
        routeKey: 300,
        now: t0.add(const Duration(hours: 2)),
      );
      expect(atExpiry, isEmpty);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(PinnedBusService.storageKey), isNull);
    });

    test('unpins only the targeted vehicle and keeps other pins', () async {
      const service = PinnedBusService();
      final t0 = DateTime(2026, 12, 5, 13, 48);

      await service.pinBus(
        provider: 'txg',
        routeKey: 300,
        vehicleId: 'EAL-5960',
        now: t0,
      );
      await service.pinBus(
        provider: 'tpe',
        routeKey: 299,
        vehicleId: 'KKA-1234',
        now: t0,
      );

      await service.unpinBus(
        provider: 'txg',
        routeKey: 300,
        vehicleId: 'eal-5960',
        now: t0.add(const Duration(minutes: 5)),
      );

      final remaining = await service.loadAll(
        now: t0.add(const Duration(minutes: 5)),
      );
      expect(remaining, hasLength(1));
      expect(remaining.first.vehicleId, 'KKA-1234');
    });

    test('recovers cleanly from malformed stored json', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        PinnedBusService.storageKey: '{not valid json',
      });
      const service = PinnedBusService();

      final loaded = await service.loadAll();
      expect(loaded, isEmpty);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(PinnedBusService.storageKey), isNull);
    });
  });
}
