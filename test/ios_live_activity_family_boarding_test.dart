import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/core/ios_live_activity_ride_tracker.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/core/route_family.dart';

const _bus = BusVehicle(
  id: 'TEST-A',
  type: '0',
  note: '',
  full: false,
  carOnStop: true,
);
const _arrival = StopEta(vehicleId: 'TEST-A', isArriving: true);

StopInfo _stop({
  String? t,
  String? reference,
  int? sec,
  List<BusVehicle> buses = const [],
  List<StopEta> etas = const [],
  int path = 0,
  int platform = 1,
}) => StopInfo(
  routeKey: 1,
  pathId: path,
  stopId: platform,
  rawStopId: 'test-$platform',
  stopName: 'Stop $platform',
  sequence: platform,
  lat: 0,
  lon: 0,
  sec: sec,
  t: t,
  etaReferenceAt: reference,
  buses: buses,
  etas: etas,
);

RouteDetailData _route(String id, StopInfo stop) => RouteDetailData(
  route: RouteSummary(
    sourceProvider: 'TXG',
    hashMd5: '',
    routeKey: id.hashCode,
    routeId: id,
    routeName: id,
    officialRouteName: id,
    description: '',
    category: '',
    sequence: 0,
    rtrip: 0,
  ),
  paths: [PathInfo(routeKey: id.hashCode, pathId: stop.pathId, name: 'T')],
  stopsByPath: {
    stop.pathId: [stop],
  },
  hasLiveData: true,
);

StopInfo _family(StopInfo main, StopInfo variant) => mergeRouteFamilyLiveData(
  _route('500', main),
  [_route('500延', variant)],
).stopsByPath[main.pathId]!.single;

void main() {
  // The production merge reads the wall clock. Advance only the consumer's
  // clock so the same merged instance can expire without another fetch.
  late DateTime now;
  String stamp(int age) =>
      now.subtract(Duration(seconds: age)).toIso8601String();
  setUp(() => now = DateTime.now());

  for (final useBus in [false, true]) {
    final kind = useBus ? 'live bus' : 'arrival flag';
    StopInfo reporting(String? time, {String? reference, int? sec}) => _stop(
      t: time,
      reference: reference,
      sec: sec,
      buses: useBus ? const [_bus] : const [],
      etas: useBus ? const [] : const [_arrival],
    );

    test('$kind survives a sibling whose zero ETA was already stale', () {
      final merged = _family(_stop(t: stamp(100), sec: 0), reporting(stamp(4)));
      expect(liveActivityBoardingVehicle(merged, now: now), (
        id: 'TEST-A',
        at: now.subtract(const Duration(seconds: 4)),
      ));
    });

    test('$kind outlives the display ETA but not its own clock', () {
      final merged = _family(_stop(t: stamp(70), sec: 0), reporting(stamp(4)));
      expect(merged.t, stamp(70));
      final expiry = now.add(const Duration(seconds: 86));
      expect(isStopRealtimeStale(merged, now: expiry), isTrue);
      expect(liveActivityBoardingVehicle(merged, now: expiry), (
        id: 'TEST-A',
        at: now.subtract(const Duration(seconds: 4)),
      ));
      expect(
        liveActivityBoardingVehicle(
          merged,
          now: expiry.add(const Duration(milliseconds: 1)),
        ),
        isNull,
      );
    });

    test('$kind cannot borrow a newer sibling clock', () {
      final display = _stop(t: stamp(1), sec: 0);
      final merged = _family(display, reporting(stamp(65)));
      expect(
        liveActivityBoardingVehicle(merged, now: now)?.at,
        now.subtract(const Duration(seconds: 65)),
      );
      expect(
        liveActivityBoardingVehicle(
          merged,
          now: now.add(const Duration(seconds: 26)),
        ),
        isNull,
      );
    });

    test('$kind without a valid source cannot borrow the display ETA', () {
      final display = _stop(t: stamp(2), sec: 0);
      for (final badTime in [null, stamp(100), stamp(-2), 'invalid']) {
        final merged = _family(display, reporting(badTime));
        expect(
          liveActivityBoardingVehicle(merged, now: now),
          isNull,
          reason: 'source=$badTime',
        );
      }
    });
  }

  test('a fresh clock cannot rescue a future or expired ETA report', () {
    for (final age in [-5, 100]) {
      final other = _stop(
        t: stamp(5),
        etas: [StopEta(vehicleId: 'TEST-A', sec: 0, updatedAt: stamp(age))],
      );
      final merged = _family(_stop(t: stamp(1), sec: 0), other);
      expect(liveActivityBoardingVehicle(merged, now: now), isNull);
    }
  });

  test('another stop or direction is not evidence at this stop', () {
    final display = _stop(t: stamp(4), sec: 0);
    for (final other in [
      _stop(t: stamp(1), platform: 2, buses: const [_bus]),
      _stop(t: stamp(1), path: 1, etas: const [_arrival]),
    ]) {
      expect(
        liveActivityBoardingVehicle(_family(display, other), now: now),
        isNull,
      );
    }
  });

  test('a single stale stop cannot be revived by an individual ETA', () {
    final stale = _stop(
      t: stamp(100),
      sec: 0,
      etas: [StopEta(vehicleId: 'TEST-A', sec: 0, updatedAt: stamp(2))],
    );
    expect(liveActivityBoardingVehicle(stale, now: now), isNull);
    expect(
      liveActivityBoardingVehicle(
        _family(stale, _stop(t: stamp(1), sec: 450)),
        now: now,
      ),
      isNull,
    );
  });

  test('a future source cannot fall through to the ETA calculation time', () {
    final display = _stop(t: stamp(1), sec: 0);
    for (final age in [-2, -60]) {
      final future = _stop(
        t: stamp(age),
        reference: stamp(2),
        buses: const [_bus],
      );
      expect(
        liveActivityBoardingVehicle(_family(display, future), now: now),
        isNull,
        reason: 'source age=$age',
      );
    }
    // Calculation time is still valid when the feed supplied only that clock.
    final onlyReference = _stop(reference: stamp(3), buses: const [_bus]);
    expect(
      liveActivityBoardingVehicle(
        _family(display, onlyReference),
        now: now,
      )?.at,
      now.subtract(const Duration(seconds: 3)),
    );
  });

  test('a candidate at this stop keeps its own time, not another bus time', () {
    final selected = _stop(
      t: stamp(3),
      sec: 0,
      buses: const [
        BusVehicle(
          id: 'TEST-B',
          type: '0',
          note: '',
          full: false,
          carOnStop: true,
        ),
      ],
    );
    final variant = _stop(t: stamp(60), buses: const [_bus]);
    final merged = _family(selected, variant);
    expect(liveActivityBoardingVehicle(merged, now: now, candidate: 'TEST-A'), (
      id: 'TEST-A',
      at: now.subtract(const Duration(seconds: 60)),
    ));
    expect(
      liveActivityBoardingVehicle(
        merged,
        now: now.add(const Duration(seconds: 31)),
        candidate: 'TEST-A',
      )?.id,
      'TEST-B',
    );
  });

  test('an earlier reporting timestamp stays with the arriving plate', () {
    final report = _stop(
      t: stamp(4),
      etas: [StopEta(sec: 0, vehicleId: 'TEST-A', updatedAt: stamp(32))],
    );
    final merged = _family(_stop(t: stamp(70), sec: 0), report);
    final later = now.add(const Duration(seconds: 22));
    expect(liveActivityBoardingVehicle(merged, now: later), (
      id: 'TEST-A',
      at: now.subtract(const Duration(seconds: 32)),
    ));
  });

  test('a family without member provenance cannot time a bus', () {
    final legacy = _stop(t: stamp(2), sec: 0, buses: const [_bus]).copyWith(
      routeObservations: [
        StopRouteObservation(routeId: '500', updatedAt: stamp(2)),
        StopRouteObservation(routeId: '500延', updatedAt: stamp(3)),
      ],
    );
    expect(liveActivityBoardingVehicle(legacy, now: now), isNull);
  });

  test(
    'a fresh variant cannot turn a replay or a different bus into a ride',
    () {
      final tracker = IosLiveActivityRideTracker();
      bool sample(int second, double metres, int index, StopInfo merged) {
        final clock = now.add(Duration(seconds: second));
        final observation = liveActivityBoardingVehicle(
          merged,
          now: clock,
          candidate: tracker.boardingWindowCandidateVehicleId,
        );
        return tracker.update(
          nearestIndex: index,
          boardingIndex: 5,
          busStopsUntilBoarding: index == 5 ? 0 : null,
          isBoardingEtaImmediate: index == 5,
          boardingDistanceMeters: metres,
          busIndexNearUser: observation == null ? null : index,
          busVehicleIdNearUser: observation?.id,
          busObservedAt: observation?.at,
          userSpeedMetersPerSecond: second == 12 ? 10 : 0,
          userLatitude: 25 + metres / 111195,
          userLongitude: 121,
          userHorizontalAccuracyMeters: 6,
          userLocationTimestamp: clock,
          now: clock,
        );
      }

      final first = _stop(t: stamp(10), buses: const [_bus], platform: 5);
      expect(sample(0, 0, 5, first), isFalse);
      expect(sample(12, 120, 5, first), isFalse);
      final display = _stop(t: stamp(1), sec: 0, platform: 6);
      final replay = _stop(t: stamp(10), buses: const [_bus], platform: 6);
      expect(sample(50, 250, 6, _family(display, replay)), isFalse);
      final other = _stop(
        t: stamp(3),
        platform: 6,
        etas: const [StopEta(vehicleId: 'TEST-B', isArriving: true)],
      );
      expect(sample(51, 250, 6, _family(display, other)), isFalse);
      expect(tracker.boardingWindowCandidateVehicleId, 'TEST-A');

      // A new sighting of the original vehicle, not just a newer sibling ETA.
      final next = _stop(t: stamp(2), buses: const [_bus], platform: 6);
      expect(sample(52, 250, 6, _family(display, next)), isTrue);
      expect(tracker.ridingVehicleId, 'TEST-A');
    },
  );

  test(
    'an explicit stale state, untimed sample or receipt is not a source',
    () {
      final display = _stop(t: stamp(3), sec: 0);
      final item = _stop(t: stamp(2), buses: const [_bus]);
      final merged = _family(display, item);
      const stale = EtaSnapshot(state: EtaSnapshotState.stale);
      expect(
        liveActivityBoardingVehicle(
          merged.copyWith(etaSnapshot: stale),
          now: now,
        ),
        isNull,
      );
      for (final invalid in [
        item.copyWith(etaSnapshot: stale),
        item.copyWith(
          etaSnapshot: const EtaSnapshot(state: EtaSnapshotState.untimed),
        ),
        _stop(
          reference: stamp(2),
          buses: const [_bus],
        ).copyWith(etaReferenceIsReceipt: true),
        _stop(t: stamp(4), reference: stamp(100), etas: const [_arrival]),
      ]) {
        expect(
          liveActivityBoardingVehicle(_family(display, invalid), now: now),
          isNull,
        );
      }
    },
  );
}
