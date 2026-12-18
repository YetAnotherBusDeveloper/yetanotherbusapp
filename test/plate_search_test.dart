import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/core/http_error_utils.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/core/plate_search.dart';

final _now = DateTime(2026, 12, 11, 12);

CityBus _bus(
  String plate, {
  String routeId = 'r1',
  DateTime? updatedAt,
  int? pathId = 0,
  int? status,
}) => CityBus(
  routeUid: 'uid-$routeId',
  routeId: routeId,
  bus: RouteRealtimeBus(
    id: plate,
    routeId: routeId,
    pathId: pathId,
    statusCode: status,
    lat: 25.0,
    lon: 121.5,
    updatedAt: updatedAt ?? _now.subtract(const Duration(seconds: 20)),
  ),
);

CityBusSnapshot _snapshot(
  BusProvider provider,
  List<CityBus> buses, {
  bool stale = false,
  Map<String, String> names = const {'r1': '307', 'r2': '672'},
}) => CityBusSnapshot(
  provider: provider,
  buses: buses,
  routes: {
    for (final e in names.entries)
      e.key: CityBusRouteInfo(routeId: e.key, name: e.value),
  },
  families: const {},
  ttlSeconds: 15,
  updatedAt: _now,
  stale: stale,
);

void main() {
  group('normalizePlate', () {
    test('ignores case, hyphens, spaces and punctuation', () {
      for (final input in ['KKA-1234', 'kka1234', ' kka 1234 ', 'K.K.A_1234']) {
        expect(normalizePlate(input), 'kka1234', reason: input);
      }
    });

    test('folds full-width letters, digits and hyphens', () {
      expect(normalizePlate('ＫＫＡ－１２３４'), 'kka1234');
      // Mixed width must not strip only half of the plate.
      expect(normalizePlate('ＫＫＡ-1234'), 'kka1234');
      expect(normalizePlate('kka　1234'), 'kka1234');
    });

    test('a full-width query finds an ASCII plate', () {
      final s = _snapshot(BusProvider.tpe, [
        _bus('KKA-1234'),
        _bus('EAL-0012'),
      ]);
      expect(
        searchBusesByPlate([s], 'ＫＫＡ－１２３４', now: _now).map((r) => r.plate),
        ['KKA-1234'],
      );
    });

    test('a query with no letters or digits normalizes to empty', () {
      expect(normalizePlate(' - '), isEmpty);
      expect(normalizePlate(''), isEmpty);
    });
  });

  group('searchBusesByPlate', () {
    final snapshot = _snapshot(BusProvider.tpe, [
      _bus('KKA-1234'),
      _bus('KKA-1299', routeId: 'r2'),
      _bus('EAL-0012'),
    ]);

    test('matches a full plate regardless of formatting', () {
      for (final query in ['KKA-1234', 'kka1234', 'kka 1234']) {
        final results = searchBusesByPlate([snapshot], query, now: _now);
        expect(results.map((r) => r.plate), ['KKA-1234'], reason: query);
        expect(results.single.routeName, '307');
        expect(results.single.provider, BusProvider.tpe);
      }
    });

    test('matches a partial plate anywhere in the plate', () {
      expect(
        searchBusesByPlate([snapshot], 'kka', now: _now).map((r) => r.plate),
        ['KKA-1234', 'KKA-1299'],
      );
      expect(
        searchBusesByPlate([snapshot], '12', now: _now).map((r) => r.plate),
        containsAll(['KKA-1234', 'KKA-1299', 'EAL-0012']),
      );
    });

    test('an empty or symbol-only query matches nothing, not everything', () {
      expect(searchBusesByPlate([snapshot], '', now: _now), isEmpty);
      expect(searchBusesByPlate([snapshot], ' - ', now: _now), isEmpty);
    });

    test('no match gives an empty list', () {
      expect(searchBusesByPlate([snapshot], 'zzz999', now: _now), isEmpty);
    });

    test('exact ranks above prefix above substring', () {
      final s = _snapshot(BusProvider.tpe, [
        _bus('XX-123-A'),
        _bus('123-AB'),
        _bus('123'),
      ]);
      expect(searchBusesByPlate([s], '123', now: _now).map((r) => r.plate), [
        '123',
        '123-AB',
        'XX-123-A',
      ]);
    });

    test('live reports sort before stale ones within a rank', () {
      final s = _snapshot(BusProvider.tpe, [
        _bus('AAA-1', updatedAt: _now.subtract(const Duration(minutes: 30))),
        _bus('AAA-2'),
      ]);
      expect(searchBusesByPlate([s], 'aaa', now: _now).map((r) => r.plate), [
        'AAA-2',
        'AAA-1',
      ]);
    });

    test('searches every city and reports which city each bus is in', () {
      final other = _snapshot(BusProvider.nwt, [
        _bus('KKA-1234', routeId: 'r2'),
      ]);
      final results = searchBusesByPlate(
        [snapshot, other],
        'kka1234',
        now: _now,
      );
      expect(results.map((r) => r.provider).toSet(), {
        BusProvider.tpe,
        BusProvider.nwt,
      });
    });
  });

  group('freshness', () {
    PlateSearchResult result(CityBusSnapshot s) =>
        PlateSearchResult(snapshot: s, cityBus: s.buses.single);

    test('a renewed snapshot is not a GPS timestamp', () {
      const vehicle = CityBus(
        routeUid: 'uid-r1',
        routeId: 'r1',
        bus: RouteRealtimeBus(
          id: 'A-1',
          routeId: 'r1',
          pathId: 0,
          lat: 25,
          lon: 121,
        ),
      );
      final s = _snapshot(BusProvider.tpe, [vehicle]);
      expect(result(s).isStale(_now), isTrue);
      expect(result(s).reportedAt, isNull);
      expect(plateFocusFor(s, vehicle, _now), PlateFocus.centerOnly);
    });

    test('future GPS fixes cannot keep a plate live indefinitely', () {
      final s = _snapshot(BusProvider.tpe, [
        _bus('A-1', updatedAt: _now.add(const Duration(hours: 1))),
      ]);
      expect(result(s).isStale(_now), isTrue);
    });

    test('a recent report is live', () {
      expect(
        result(_snapshot(BusProvider.tpe, [_bus('A-1')])).isStale(_now),
        isFalse,
      );
    });

    test('an old report is not shown as live', () {
      final s = _snapshot(BusProvider.tpe, [
        _bus('A-1', updatedAt: _now.subtract(plateReportStaleAfter * 2)),
      ]);
      expect(result(s).isStale(_now), isTrue);
    });

    test('a snapshot served from cache after an upstream failure is stale', () {
      final s = _snapshot(BusProvider.tpe, [_bus('A-1')], stale: true);
      expect(result(s).isStale(_now), isTrue);
    });

    test('a bus with no timestamp anywhere is stale', () {
      final noTime = CityBusSnapshot(
        provider: BusProvider.tpe,
        buses: [
          CityBus(
            routeUid: 'u',
            routeId: 'r1',
            bus: const RouteRealtimeBus(
              id: 'A-1',
              routeId: 'r1',
              pathId: 0,
              lat: 25,
              lon: 121,
            ),
          ),
        ],
        routes: const {},
        families: const {},
        ttlSeconds: 15,
      );
      expect(result(noTime).isStale(_now), isTrue);
    });
  });

  group('nextReportedPlateStop', () {
    final snapshot = _snapshot(BusProvider.tpe, [_bus('KKA-1234')]);
    final vehicle = searchBusesByPlate([snapshot], '1234', now: _now).single;
    StopInfo stop(int id, StopEta eta, {int path = 0, int age = 0}) => StopInfo(
      routeKey: 1,
      pathId: path,
      stopId: id,
      stopName: 'Station $id',
      sequence: id,
      lon: 121,
      lat: 25,
      sec: 3,
      t: _now.subtract(Duration(seconds: age)).toIso8601String(),
      etas: [eta],
    );
    PlateStopEstimate? next(List<StopInfo> stops, {String route = 'r1'}) =>
        nextReportedPlateStop(
          vehicle,
          RouteDetailData(
            route: RouteSummary.fromMap({'route_id': route}),
            paths: const [],
            stopsByPath: {0: stops},
            hasLiveData: true,
          ),
          now: _now,
        );

    test('normalizes the same plate and uses its own ETA and expiry', () {
      final found = next([
        stop(2, const StopEta(vehicleId: 'KKA-1234', sec: 80)),
        stop(1, const StopEta(vehicleId: 'ｋｋａ 1234', sec: 32)),
      ]);
      expect(found?.stop.stopId, 1);
      expect(found?.expiresAt, _now.add(const Duration(seconds: 32)));
      expect(
        next([
          stop(1, const StopEta(vehicleId: 'KKA-1234', sec: 80), age: 75),
        ])?.expiresAt,
        _now.add(const Duration(seconds: 5)),
      );
    });

    test('only a validated same-plate row can rank or expire a stop', () {
      const rejected = StopEta(vehicleId: 'KKA-1234', sec: 8, estimated: true);
      const later = StopEta(vehicleId: 'KKA-1234', sec: 120);
      final first = stop(1, later).copyWith(etas: const [rejected, later]);
      final second = stop(2, const StopEta(vehicleId: 'KKA-1234', sec: 40));
      final found = next([first, second]);
      expect(found?.stop.stopId, 2);
      expect(found?.expiresAt, _now.add(const Duration(seconds: 40)));

      // The chosen row has its own calculation time; the stop-level clock
      // still applies when a feed does not supply one.
      final timed = StopEta(
        vehicleId: 'KKA-1234',
        sec: 45,
        etaReferenceAt: _now
            .subtract(const Duration(seconds: 10))
            .toIso8601String(),
      );
      final revised = first.copyWith(etas: [rejected, timed]);
      expect(next([revised, second])?.stop.stopId, 1);
      expect(next([revised])?.expiresAt, _now.add(const Duration(seconds: 35)));
      final fallback = first.copyWith(
        t: _now.subtract(const Duration(seconds: 15)).toIso8601String(),
        etas: const [
          rejected,
          StopEta(vehicleId: 'KKA-1234', sec: 45),
        ],
      );
      expect(
        next([fallback])?.expiresAt,
        _now.add(const Duration(seconds: 30)),
      );
    });

    test(
      'never assigns another bus, stale, guessed, ambiguous or cross-path ETA',
      () {
        const eta = StopEta(vehicleId: 'KKA-1234', sec: 60);
        expect(next([stop(1, eta)], route: 'r2'), isNull);
        expect(next([stop(1, eta), stop(2, eta)]), isNull);
        for (final other in [
          stop(1, eta, path: 1),
          stop(1, eta, age: 91),
          stop(1, const StopEta(vehicleId: 'KKA-12345', sec: 7)),
          stop(
            1,
            const StopEta(vehicleId: 'KKA-1234', sec: 7, estimated: true),
          ),
          stop(
            1,
            const StopEta(
              vehicleId: 'KKA-1234',
              sec: 7,
              source: 'backfill_buses',
            ),
          ),
          stop(1, const StopEta(vehicleId: 'KKA-1234', sec: 7, msg: '今日未營運')),
          stop(
            1,
            const StopEta(vehicleId: 'KKA-1234', sec: 7, routeIds: ['r2']),
          ),
        ]) {
          expect(next([other]), isNull);
        }
      },
    );
  });

  group('loadPlateSearchIndex', () {
    test('keeps working cities and reports failed ones', () async {
      final index = await loadPlateSearchIndex(
        [BusProvider.tpe, BusProvider.nwt, BusProvider.tao],
        (provider) async {
          if (provider == BusProvider.nwt) throw Exception('boom');
          return _snapshot(provider, [_bus('A-1')]);
        },
      );
      expect(index.snapshots.map((s) => s.provider), [
        BusProvider.tpe,
        BusProvider.tao,
      ]);
      expect(index.failed, [BusProvider.nwt]);
      expect(index.partial, isTrue);
      expect(index.allFailed, isFalse);
    });

    test('a city without a bus feed is skipped, not a failure', () async {
      final index = await loadPlateSearchIndex(
        [BusProvider.tpe, BusProvider.kee],
        (provider) async {
          if (provider == BusProvider.kee) {
            throw CityBusFeedUnavailableException(provider);
          }
          return _snapshot(provider, [_bus('A-1')]);
        },
      );
      expect(index.snapshots.map((s) => s.provider), [BusProvider.tpe]);
      expect(index.failed, isEmpty);
    });

    test('every city failing is reported as allFailed', () async {
      final index = await loadPlateSearchIndex([
        BusProvider.tpe,
        BusProvider.nwt,
      ], (_) async => throw Exception('offline'));
      expect(index.allFailed, isTrue);
      expect(index.snapshots, isEmpty);
    });

    test('requests are bounded by the concurrency limit', () async {
      var running = 0;
      var peak = 0;
      await loadPlateSearchIndex(
        BusProvider.values.where((p) => p != BusProvider.inter),
        (provider) async {
          running++;
          if (running > peak) peak = running;
          await Future<void>.delayed(const Duration(milliseconds: 5));
          running--;
          return _snapshot(provider, const []);
        },
        concurrency: 3,
      );
      expect(peak, lessThanOrEqualTo(3));
    });
  });

  group('plateFocusFor', () {
    test('an out-of-service or charter bus is never tracked as in service', () {
      for (final status in [99, 101]) {
        final s = _snapshot(BusProvider.tpe, [_bus('A-1', status: status)]);
        expect(plateFocusFor(s, s.buses.single, _now), PlateFocus.centerOnly);
      }
    });

    test('a live bus is selected', () {
      final s = _snapshot(BusProvider.tpe, [_bus('A-1')]);
      expect(plateFocusFor(s, s.buses.single, _now), PlateFocus.select);
    });

    test('a stale bus is only centred, never tracked', () {
      final s = _snapshot(BusProvider.tpe, [
        _bus('A-1', updatedAt: _now.subtract(plateReportStaleAfter * 3)),
      ]);
      expect(plateFocusFor(s, s.buses.single, _now), PlateFocus.centerOnly);
      final cached = _snapshot(BusProvider.tpe, [_bus('A-1')], stale: true);
      expect(
        plateFocusFor(cached, cached.buses.single, _now),
        PlateFocus.centerOnly,
      );
    });

    test('a bus missing from the snapshot stays on the requested city', () {
      final s = _snapshot(BusProvider.tpe, [_bus('A-1')]);
      expect(plateFocusFor(s, null, _now), PlateFocus.missing);
    });
  });
}
