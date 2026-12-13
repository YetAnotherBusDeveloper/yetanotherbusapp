import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:taiwanbus_flutter/core/android_trip_monitor.dart';
import 'package:taiwanbus_flutter/core/bus_pk_matcher.dart';
import 'package:taiwanbus_flutter/core/bus_repository.dart';
import 'package:taiwanbus_flutter/core/catchability_estimator.dart';
import 'package:taiwanbus_flutter/core/eta_accuracy.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/core/route_family.dart';
import 'package:taiwanbus_flutter/core/tra_bus_connection.dart';

const _id = 'TXG101';
const _stop = StopInfo(
  routeKey: 101,
  pathId: 1,
  stopId: 1,
  stopName: '臺中車站',
  sequence: 1,
  lon: 120.685,
  lat: 24.136,
);

Future<LiveStopPayload> _batch(
  DateTime now, {
  bool stale = false,
  bool legacy = false,
  bool untimed = false,
  int seconds = 720,
}) async {
  final source =
      now.subtract(const Duration(seconds: 5)).millisecondsSinceEpoch ~/ 1000;
  final repo = BusRepository(
    client: MockClient((request) async {
      expect(request.url.path, '/api/v1/batchroutes/TXG101/realtime');
      return http.Response(
        jsonEncode({
          'routes': {
            _id: {
              'routeid': _id,
              'stale': stale,
              'paths': [
                {
                  'pathid': 1,
                  'stops': [
                    {
                      'stopid': '1',
                      'eta': seconds,
                      if (!untimed) 'updated_at': source,
                      if (!untimed && !legacy) 'eta_reference_at': source + 5,
                      'etas': [
                        {
                          'source': 'taichung_ebus',
                          'plate': 'ABC',
                          'eta': seconds,
                        },
                      ],
                    },
                  ],
                },
              ],
            },
          },
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    }),
  );
  return (await repo.getBatchLiveStopMaps([_id]))[_id]!['1:1']!;
}

void main() {
  test(
    'PK direct, swapped and recomputed comparisons never pick stale buses',
    () async {
      final now = DateTime.now();
      final fresh = (await _batch(now)).replaceRealtimeFor(_stop);
      final other = (await _batch(now, seconds: 810)).replaceRealtimeFor(_stop);
      expect(
        matchCommonStops([fresh], [other], now: now).single.winner,
        BusPkWinner.routeA,
      );
      for (final data in [
        await _batch(now, stale: true),
        await _batch(now, untimed: true),
      ]) {
        final flagged = data.replaceRealtimeFor(_stop);
        expect(extractBusPkSideEta(flagged, now: now).etaSeconds, isEmpty);
        expect(
          matchCommonStops([flagged], [other], now: now).single.winner,
          BusPkWinner.none,
        );
        expect(
          matchCommonStops([other], [flagged], now: now).single.winner,
          BusPkWinner.none,
        );
      }
      final later = now.add(const Duration(seconds: 91));
      expect(
        matchCommonStops([fresh], [other], now: later).single.winner,
        BusPkWinner.none,
      );
      expect(extractBusPkSideEta(fresh, now: later).etaSeconds, isEmpty);
    },
  );

  test('PK filters each family report by its own time, including arrivals', () {
    final now = DateTime.now();
    final old = now.subtract(const Duration(seconds: 95)).toIso8601String();
    final current = _stop.copyWith(
      sec: 120,
      t: now.toIso8601String(),
      etas: [
        StopEta(sec: 20, vehicleId: 'old', updatedAt: old),
        StopEta(isArriving: true, vehicleId: 'older', updatedAt: old),
        const StopEta(sec: 120, vehicleId: 'current'),
      ],
    );
    expect(extractBusPkSideEta(current, now: now).etaSeconds, [120]);
  });

  test(
    'TRA skips the server stale flag even inside both timing windows',
    () async {
      final now = DateTime.now();
      List<TraBusConnection> compare(LiveStopPayload data) => traBusConnections(
        now: now,
        trainArrival: now.add(const Duration(minutes: 5)),
        stops: [
          NearbyStopResult(
            route: RouteSummary.fromMap({
              'provider': 'txg',
              'route_key': 101,
              'route_id': _id,
              'route_name': '101',
              'sequence': 1,
            }),
            stop: _stop,
            distanceMeters: 120,
          ),
        ],
        live: {
          _id: {'1:1': data},
        },
      );
      expect(compare(await _batch(now)), hasLength(1));
      expect(compare(await _batch(now, stale: true)), isEmpty);
      expect(compare(await _batch(now, untimed: true)), isEmpty);
    },
  );

  test(
    'walking, YouBike and prediction advice use the same data age',
    () async {
      final now = DateTime.now();
      for (final data in [
        await _batch(now, stale: true),
        await _batch(now, untimed: true),
      ]) {
        final stop = data.replaceRealtimeFor(_stop);
        expect(
          estimateStopCatchability(stop, distanceMeters: 20, now: now),
          isNull,
        );
        expect(
          estimateStopTravelCatchability(stop, travelSeconds: 60, now: now),
          isNull,
        );
        expect(etaAccuracyShownSeconds(stop, routeId: _id, now: now), isNull);
        expect(
          effectiveStopEtaSecondsForReport(stop, stop.etas.single, now: now),
          isNull,
        );
      }
      final fresh = (await _batch(now, legacy: true)).replaceRealtimeFor(_stop);
      final family = mergeRouteFamilyStopLiveData(
        fresh,
        const [],
        baseRouteId: _id,
        sharedRouteIds: const [],
      );
      expect(family.etaReferenceIsReceipt, isTrue);
      expect(family.etaSnapshot.report?.source, 'taichung_ebus');
      expect(family.routeObservations.single.etaReferenceIsReceipt, isTrue);
      expect(
        family.routeObservations.single.observedAt(),
        stopRealtimeUpdatedAt(fresh),
      );
      expect(
        estimateStopCatchability(family, distanceMeters: 20, now: now),
        isNotNull,
      );
      expect(
        estimateStopTravelCatchability(family, travelSeconds: 60, now: now),
        isNotNull,
      );
      expect(etaAccuracyShownSeconds(family, routeId: _id, now: now), 720);
    },
  );
  test(
    'a stale family member keeps attribution, never a prediction or alert',
    () async {
      final now = DateTime.now();
      final bad = (await _batch(
        now,
        stale: true,
        seconds: 15,
      )).replaceRealtimeFor(_stop);
      final good = _stop.copyWith(sec: 300, t: now.toIso8601String());
      final family = mergeRouteFamilyStopLiveData(
        bad,
        [good],
        baseRouteId: _id,
        sharedRouteIds: ['TXG102'],
      );
      expect(family.sec, 300);
      expect(family.etaSnapshot.report, isNull);
      expect(
        family.routeObservations.first.etaSnapshot.report?.source,
        'taichung_ebus',
      );
      expect(etaAccuracyShownSeconds(family, routeId: _id, now: now), isNull);
      expect(etaAccuracyShownSeconds(family, routeId: 'TXG102', now: now), 300);
      final android = TripMonitorStop.fromStop(family).liveData!;
      final observations = android['observations'] as List;
      expect(observations.single['source'], 'TXG102');
    },
  );
}
