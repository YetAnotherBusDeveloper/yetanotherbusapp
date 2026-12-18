import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/core/android_trip_monitor.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/core/route_family.dart';

void main() {
  final clock = DateTime.now().toUtc();
  final handoff = clock.add(const Duration(seconds: 31));
  String at(int age) =>
      clock.subtract(Duration(seconds: age)).toIso8601String();
  int millis(int age) => DateTime.parse(at(age)).millisecondsSinceEpoch;

  StopInfo report(
    int id,
    int? seconds, {
    int age = 45,
    int referenceAge = 50,
    String? plate,
    bool arriving = false,
    String? message,
    bool receipt = false,
    int path = 0,
    String platform = 'A',
    EtaSnapshotState state = EtaSnapshotState.normal,
  }) => StopInfo(
    routeKey: id,
    pathId: path,
    stopId: id,
    rawStopId: platform,
    stopName: platform,
    sequence: id,
    lat: 24.1,
    lon: 120.6,
    sec: seconds,
    msg: message,
    t: at(age),
    etaReferenceAt: at(referenceAge),
    etaReferenceIsReceipt: receipt,
    etaSnapshot: EtaSnapshot(state: state),
    buses: [
      if (plate != null)
        BusVehicle(
          id: plate,
          type: '0',
          note: '',
          full: false,
          carOnStop: arriving,
        ),
    ],
    etas: [
      if (plate != null || arriving)
        StopEta(sec: seconds, vehicleId: plate, isArriving: arriving),
    ],
  );

  StopInfo merge(StopInfo base, List<StopInfo> variants) {
    RouteDetailData detail(StopInfo stop) => RouteDetailData(
      route: RouteSummary(
        sourceProvider: 'TXG',
        hashMd5: '',
        routeKey: stop.routeKey,
        routeId: 'TXG${stop.routeKey}',
        routeName: '307',
        officialRouteName: '307',
        description: '',
        category: '',
        sequence: 0,
        rtrip: 0,
      ),
      paths: [
        PathInfo(routeKey: stop.routeKey, pathId: stop.pathId, name: '終點'),
      ],
      stopsByPath: {
        stop.pathId: [stop],
      },
      hasLiveData: true,
    );
    return mergeRouteFamilyLiveData(
      detail(base),
      variants.map(detail).toList(),
    ).stopsByPath[0]!.single;
  }

  final old = report(
    307,
    0,
    age: 60,
    referenceAge: 12,
    plate: 'OLD',
    arriving: true,
  );
  final next = report(3072, 360, plate: 'NEXT');

  test(
    'a badge expiring between merge and handoff uses only a matching sibling',
    () {
      final merged = merge(old, [
        next,
        report(3073, 90, path: 1, plate: 'RETURN'),
        report(3074, 100, platform: 'B', plate: 'OTHER'),
        report(3075, 120, state: EtaSnapshotState.stale),
        report(3076, 125, state: EtaSnapshotState.untimed),
      ]);
      expect(merged.sec, 0);
      final stop = TripMonitorStop.fromStop(merged, at: handoff);
      expect(stop.stopId, old.stopId);
      expect(stop.sequence, old.sequence);
      final live = stop.liveData!;
      expect(live['eta'], 279);
      expect(live['observedEta'], 360);
      expect(live['observedAtMs'], millis(50));
      expect(live['updatedAtMs'], millis(45));
      expect(live['message'], isNull);
      final observation = (live['observations'] as List).single as Map;
      expect(observation['source'], 'TXG3072');
      expect(observation['displayEta'], 279);
      expect(observation['arriving'], isFalse);
      expect(live['buses'], [
        {'id': 'NEXT'},
      ]);
      final eta = (live['etas'] as List).single as Map;
      expect(eta['plate'], 'NEXT');
      expect(eta['eta'], 279);
      expect(eta['routes'], ['TXG3072']);
      expect(eta['observedEta'], 360);
      expect(merged.sec, 0, reason: 'the handoff must not mutate the screen');
    },
  );

  test(
    'a nonwinning route expires without leaving ghost buses or shared clocks',
    () {
      final merged = merge(next, [
        report(3073, 600, referenceAge: 60, plate: 'OTHER'),
        report(3074, 600, plate: 'VALID'),
      ]);
      final live = TripMonitorStop.fromStop(merged, at: handoff).liveData!;
      expect(live['eta'], 279);
      expect(live['buses'], [
        {'id': 'NEXT'},
        {'id': 'VALID'},
      ]);
      expect((live['etas'] as List).map((e) => e['plate']), ['NEXT', 'VALID']);
    },
  );

  test('equal reports retain the surviving plate, route and countdown', () {
    final merged = merge(
      report(307, 360, age: 60, referenceAge: 59, plate: 'NEXT'),
      [next],
    );
    expect(merged.etas.single.routeIds, ['TXG307', 'TXG3072']);
    final live = TripMonitorStop.fromStop(merged, at: handoff).liveData!;
    final eta = (live['etas'] as List).single as Map;
    expect(eta['routes'], ['TXG3072']);
    expect(eta['eta'], 279);
  });

  test('a receipt is not a new observation and does not redate a vehicle', () {
    final merged = merge(old, [
      report(3072, 360, referenceAge: 0, receipt: true),
      report(3073, 400),
    ]);
    final live = TripMonitorStop.fromStop(merged, at: handoff).liveData!;
    expect(live['eta'], 319);
    expect(live['observedEta'], 400);
    expect(live['updatedAtMs'], millis(45));
    expect(live['observedAtMs'], millis(50));
    final legacy = (live['observations'] as List).first as Map;
    expect(legacy['displayEta'], 329);
    expect(legacy['atMs'], millis(45));
  });

  test(
    'a current service message and an unplated arrival keep their roles',
    () {
      final merged = merge(old, [
        report(3072, null, message: '尚未發車'),
        report(3073, null, arriving: true),
      ]);
      final live = TripMonitorStop.fromStop(merged, at: handoff).liveData!;
      expect(live['message'], '尚未發車');
      expect(live['eta'], isNull);
      final entry = (live['etas'] as List).single as Map;
      expect(entry['plate'], isNull);
      expect(entry['is_arriving'], isTrue);
      expect(entry['routes'], ['TXG3073']);
    },
  );

  test('an explicit -1 arrival survives but an expired source does not', () {
    final merged = merge(old, [report(3072, -1, arriving: true)]);
    final live = TripMonitorStop.fromStop(merged, at: handoff).liveData!;
    expect(live['eta'], -1);
    expect(live['buses'], isEmpty);
    final entry = (live['etas'] as List).single as Map;
    expect(entry['is_arriving'], isTrue);
    expect(entry['plate'], isNull);
  });

  test(
    'a negative no-service sentinel without an arrival cannot beat a live bus',
    () {
      final merged = merge(report(307, -1, age: 60, arriving: true), [
        report(3073, -1),
        next,
      ]);
      final live = TripMonitorStop.fromStop(merged, at: handoff).liveData!;
      expect(live['eta'], 279);
      expect(live['observedEta'], 360);
      expect(live['observedAtMs'], millis(50));
      final reports = (live['observations'] as List).cast<Map>();
      expect(reports.map((r) => r['source']), ['TXG3073', 'TXG3072']);
      expect(reports.first['eta'], -1);
      expect(reports.first['arriving'], isFalse);
      expect(reports.first['atMs'], millis(50));
    },
  );

  test('a negative sample can still carry the arrival message', () {
    final merged = merge(report(3073, -1, message: '進站中'), [old, next]);
    final live = TripMonitorStop.fromStop(merged, at: handoff).liveData!;
    expect(live['eta'], 279);
    expect(live['message'], isNull);
    final reports = (live['observations'] as List).cast<Map>();
    expect(reports.map((r) => r['source']), ['TXG3073', 'TXG3072']);
    expect(reports.first['eta'], -1);
    expect(reports.first['message'], '進站中');
    expect(reports.first['arriving'], isFalse);
  });

  test(
    'a failed aggregate stays blank without discarding independent reports',
    () {
      final merged = merge(old, [report(3072, 0, arriving: true)]);
      final failed = merged.copyWith(etaSnapshot: merged.etaSnapshot.asStale());
      final live = TripMonitorStop.fromStop(failed, at: handoff).liveData!;
      expect(live['eta'], isNull);
      expect(live['observedAtMs'], isNull);
      final observation = (live['observations'] as List).single as Map;
      expect(observation['source'], 'TXG3072');
      expect(observation['atMs'], millis(50));
      expect(live['etas'], isEmpty);
    },
  );

  test(
    'no surviving clock means no service, arrival, or departure evidence',
    () {
      final merged = merge(old, [
        report(3072, 360, referenceAge: 61, plate: 'PAST'),
        report(3073, 360, state: EtaSnapshotState.stale),
      ]);
      final live = TripMonitorStop.fromStop(merged, at: handoff).liveData!;
      for (final key in [
        'eta',
        'observedEta',
        'observedAtMs',
        'updatedAtMs',
        'message',
      ]) {
        expect(live[key], isNull, reason: key);
      }
      for (final key in ['observations', 'buses', 'etas']) {
        expect(live[key], isEmpty, reason: key);
      }
    },
  );
}
