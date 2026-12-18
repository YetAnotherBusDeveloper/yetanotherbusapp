import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:taiwanbus_flutter/core/api_http.dart';
import 'package:taiwanbus_flutter/core/bus_repository.dart';
import 'package:taiwanbus_flutter/core/eta_accuracy.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/core/route_family.dart';

Map<String, Object?> _band(
  int min,
  int max, {
  int arrivals = 100,
  int p10 = -30,
  int p50 = 0,
  int p90 = 30,
}) => {
  'min_seconds': min,
  'max_seconds': max,
  'arrivals': arrivals,
  'p10': p10,
  'p50': p50,
  'p90': p90,
};

PathEtaAccuracy _path(List<Object?> bands, {int pathId = 0}) =>
    PathEtaAccuracy.tryParse({'pathid': pathId, 'bands': bands})!;

http.Response _json(Object? body, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: const {'content-type': 'application/json'},
);

StopInfo _stop({
  int? sec,
  String? msg,
  DateTime? at,
  List<StopRouteObservation> observations = const [],
}) => StopInfo(
  routeKey: 1,
  pathId: 0,
  stopId: 1,
  stopName: '測試站',
  sequence: 1,
  lon: 121,
  lat: 25,
  sec: sec,
  msg: msg,
  t: at?.toIso8601String(),
  etaReferenceAt: at?.toIso8601String(),
  routeObservations: observations,
);

void main() {
  group('parsing', () {
    test('reads paths and bands in shown-ETA order', () {
      final accuracy = RouteEtaAccuracy.tryParse({
        'routeid': 'TXG300',
        'generated_at': 1795611231,
        'window_days': 14,
        'paths': [
          {
            'pathid': 1,
            'arrivals': 412,
            'bands': [
              _band(300, 600, arrivals: 80, p10: -139, p50: -22, p90: 82),
              _band(60, 180, arrivals: 120, p10: -62, p50: -29, p90: 18),
            ],
          },
        ],
      }, routeId: 'ignored')!;

      expect(accuracy.routeId, 'TXG300');
      expect(accuracy.windowDays, 14);
      expect(
        accuracy.generatedAt,
        DateTime.fromMillisecondsSinceEpoch(1795611231000),
      );
      final path = accuracy.pathFor(1)!;
      expect(path.arrivals, 412);
      expect(path.bands.map((band) => band.minSeconds), [60, 300]);
      expect(path.bands.last.p10, -139);
      expect(accuracy.pathFor(0), isNull);
    });

    test('falls back to the requested route, 30 days and summed arrivals', () {
      final accuracy = RouteEtaAccuracy.tryParse({
        'paths': [
          {
            'pathid': '0',
            'bands': [
              _band(60, 180, arrivals: 40),
              _band(180, 300, arrivals: 35),
            ],
          },
        ],
      }, routeId: 'TPE500')!;

      expect(accuracy.routeId, 'TPE500');
      expect(accuracy.windowDays, 30);
      expect(accuracy.generatedAt, isNull);
      expect(accuracy.pathFor(0)!.arrivals, 75);
    });

    test('drops bands that cannot be drawn honestly', () {
      final path = _path([
        _band(60, 180),
        // Percentiles out of order.
        _band(180, 300, p10: 10, p50: 0, p90: 30),
        // Empty range.
        _band(300, 300),
        // A missing percentile.
        {'min_seconds': 600, 'max_seconds': 900, 'arrivals': 50, 'p10': 0},
        'not a band',
        // Overlaps the first band.
        _band(120, 240),
        _band(900, 1200),
      ]);

      expect(path.bands.map((band) => (band.minSeconds, band.maxSeconds)), [
        (60, 180),
        (900, 1200),
      ]);
    });

    test('holds nothing when no path has a usable band', () {
      expect(RouteEtaAccuracy.tryParse(null, routeId: 'R'), isNull);
      expect(RouteEtaAccuracy.tryParse(const [], routeId: 'R'), isNull);
      expect(
        RouteEtaAccuracy.tryParse({'paths': <Object?>[]}, routeId: 'R'),
        isNull,
      );
      expect(
        RouteEtaAccuracy.tryParse({
          'paths': [
            {'pathid': 0, 'bands': <Object?>[]},
            {
              'bands': [_band(60, 180)],
            },
          ],
        }, routeId: 'R'),
        isNull,
      );
    });
  });

  group('reliability', () {
    test('a band needs $etaAccuracyMinArrivals arrivals', () {
      final path = _path([
        _band(60, 180, arrivals: etaAccuracyMinArrivals - 1),
        _band(180, 300, arrivals: etaAccuracyMinArrivals),
      ]);
      expect(path.bands.first.isReliable, isFalse);
      expect(path.bands.last.isReliable, isTrue);
    });

    test('a direction counts only with a reliable band', () {
      final accuracy = RouteEtaAccuracy.tryParse({
        'paths': [
          {
            'pathid': 0,
            'bands': [_band(60, 180, arrivals: 5)],
          },
          {
            'pathid': 1,
            'bands': [_band(60, 180, arrivals: 5), _band(180, 300)],
          },
        ],
      }, routeId: 'R')!;

      expect(accuracy.pathFor(0), isNotNull);
      expect(accuracy.reliablePathFor(0), isNull);
      expect(accuracy.reliablePathFor(1)!.pathId, 1);
      expect(accuracy.reliablePathFor(2), isNull);
    });
  });

  group('headline band', () {
    final path = _path([
      _band(60, 180),
      _band(180, 300),
      _band(300, 600),
      _band(600, 1200, arrivals: 3),
    ]);

    test('is the band the stop is showing now', () {
      expect(path.headlineBand(100)!.minSeconds, 60);
      expect(path.headlineBand(180)!.minSeconds, 180);
      expect(path.headlineBand(599)!.minSeconds, 300);
    });

    test('is the first planning band when now has no reliable band', () {
      expect(path.headlineBand(null)!.minSeconds, 180);
      expect(path.headlineBand(700)!.minSeconds, 180);
      expect(path.headlineBand(5000)!.minSeconds, 180);
      expect(path.headlineBand(30)!.minSeconds, 180);
    });

    test('settles for a close band, and for nothing', () {
      expect(
        _path([
          _band(60, 180),
          _band(180, 300, arrivals: 2),
        ]).headlineBand(null)!.minSeconds,
        60,
      );
      expect(_path([_band(60, 180, arrivals: 2)]).headlineBand(100), isNull);
    });
  });

  group('direction notice', () {
    test('warns when one bus in ten comes two minutes early', () {
      final notice = _path([
        _band(180, 300, p10: -66, p50: 0, p90: 62),
        _band(300, 600, p10: -139, p50: -22, p90: 82),
      ]).notice()!;

      expect(notice.kind, EtaAccuracyNoticeKind.early);
      expect(notice.minutes, 2);
      expect(notice.band.minSeconds, 300);
    });

    test('stays quiet just short of two minutes', () {
      expect(
        _path([_band(300, 600, p10: -119, p50: 0, p90: 119)]).notice(),
        isNull,
      );
      expect(
        _path([_band(300, 600, p10: -120, p50: 0, p90: 30)]).notice()!.kind,
        EtaAccuracyNoticeKind.early,
      );
    });

    test('says so when the typical bus is two minutes late', () {
      final notice = _path([
        _band(180, 300, p10: 10, p50: 100, p90: 200),
        _band(300, 600, p10: 30, p50: 200, p90: 400),
      ]).notice()!;

      expect(notice.kind, EtaAccuracyNoticeKind.late);
      expect(notice.minutes, 3);
      expect(notice.band.minSeconds, 300);
      expect(
        _path([_band(300, 600, p10: 0, p50: 119, p90: 400)]).notice(),
        isNull,
      );
      final atThreshold = _path([
        _band(300, 600, p10: 0, p50: 120, p90: 400),
      ]).notice()!;
      expect(atThreshold.kind, EtaAccuracyNoticeKind.late);
      expect(atThreshold.minutes, 2);
    });

    test('puts early buses before late ones', () {
      final notice = _path([
        _band(180, 300, p10: -200, p50: -100, p90: 0),
        _band(300, 600, p10: 60, p50: 240, p90: 400),
      ]).notice()!;

      expect(notice.kind, EtaAccuracyNoticeKind.early);
      expect(notice.minutes, 3);
    });

    test('ignores bands close to the stop and bands without enough data', () {
      expect(
        _path([_band(60, 180, p10: -170, p50: -100, p90: 0)]).notice(),
        isNull,
      );
      expect(
        _path([
          _band(300, 600, arrivals: 5, p10: -300, p50: -200, p90: 0),
        ]).notice(),
        isNull,
      );
    });
  });

  group('arrival planning', () {
    final path = _path([
      _band(60, 180, arrivals: 29),
      _band(180, 300, arrivals: 30, p10: -200, p50: -30, p90: 20),
      _band(300, 600, p10: 20, p50: 90, p90: 120),
    ]);

    test('only offers the exact reliable band', () {
      for (final seconds in [null, 0, 59, 60, 179, 600]) {
        expect(path.planningWindow(seconds), isNull);
      }
      expect(path.planningWindow(180), (
        arrivals: 30,
        medianSeconds: 150,
        readySeconds: 0,
      ));
    });

    test('does not suggest waiting past the live prediction', () {
      expect(path.planningWindow(360), (
        arrivals: 100,
        medianSeconds: 450,
        readySeconds: 360,
      ));
      expect(
        _path([_band(60, 180, p10: -120, p50: -100)]).planningWindow(90),
        isNull,
      );
    });
  });

  group('same vehicle prediction revisions', () {
    final now = DateTime(2026, 11, 30, 8);
    StopInfo bus(
      int sec, {
      int age = 0,
      String id = 'KKA-1234',
      String source = 'tdx',
      bool estimated = false,
      bool arriving = false,
    }) {
      return _stop(
        sec: sec,
        at: now.subtract(Duration(seconds: age)),
      ).copyWith(
        etas: [
          StopEta(
            sec: sec,
            vehicleId: id,
            source: source,
            estimated: estimated,
            isArriving: arriving,
          ),
        ],
      );
    }

    final before = bus(450, age: 30);
    int? change(StopInfo after) => etaRevisionMinutes(before, after, now: now);

    test(
      'compares arrival times, not countdowns; both signs at exactly two minutes',
      () {
        expect(change(bus(420)), isNull);
        expect(change(bus(301)), isNull);
        expect(change(bus(300, id: ' kka-1234 ')), -2);
        expect(change(bus(539)), isNull);
        expect(change(bus(540)), 2);
      },
    );
    test(
      'ignores another vehicle, a mixed source, missing identity and tied vehicles',
      () {
        for (final after in [
          bus(270, id: 'KKA-5678'),
          bus(270, id: ' '),
          bus(270, source: 'city'),
          bus(270, source: backfillBusesDataSource),
          bus(270, estimated: true),
          bus(270, arriving: true),
          bus(270).copyWith(msg: '末班駛離'),
          bus(270).copyWith(
            etas: [
              ...bus(270).etas,
              ...bus(270, id: 'KKA-5678').etas,
            ],
          ),
          bus(270).copyWith(
            routeObservations: [const StopRouteObservation(routeId: 'A')],
          ),
        ]) {
          expect(change(after), isNull);
        }
      },
    );
    test(
      'requires a fresh, new source timestamp, not a reissued countdown',
      () {
        expect(change(bus(270, age: 30)), isNull);
        expect(change(bus(270, age: 31)), isNull);
        expect(change(bus(270).copyWith(t: 'invalid')), isNull);
        expect(
          change(
            bus(270).copyWith(
              etaReferenceAt: now
                  .subtract(const Duration(minutes: 4))
                  .toIso8601String(),
            ),
          ),
          isNull,
        );
        expect(
          etaRevisionMinutes(bus(450, age: 91), bus(180), now: now),
          isNull,
        );
        expect(
          etaRevisionMinutes(bus(15, age: 20), bus(180), now: now),
          isNull,
        );
      },
    );

    test(
      'does not combine a new route, stop or direction with previous readings',
      () {
        for (final ids in [(2, 0, 1), (1, 1, 1), (1, 0, 2)]) {
          final live = bus(250);
          final other = StopInfo(
            routeKey: ids.$1,
            pathId: ids.$2,
            stopId: ids.$3,
            stopName: live.stopName,
            lon: 121,
            lat: 25,
            sequence: 1,
            sec: live.sec,
            etas: live.etas,
            t: live.t,
          );
          expect(change(other), isNull);
        }
      },
    );

    test(
      'no current-band advice for undated, synthetic, or already arriving data',
      () {
        for (final stop in [
          _stop(sec: 270),
          bus(270, estimated: true),
          bus(270, arriving: true),
          bus(270, source: backfillBusesDataSource),
          bus(270).copyWith(
            routeObservations: [
              StopRouteObservation(
                routeId: 'A',
                sec: 270,
                updatedAt: now.toIso8601String(),
                isArriving: true,
              ),
            ],
          ),
          bus(270).copyWith(
            buses: [
              const BusVehicle(
                id: 'KKA-1234',
                type: '0',
                note: '',
                full: false,
                carOnStop: true,
              ),
            ],
          ),
        ]) {
          expect(etaAccuracyShownSeconds(stop, routeId: 'A', now: now), isNull);
        }
      },
    );
  });

  group('shown ETA', () {
    final now = DateTime(2026, 11, 30, 8);

    test('is the stop own countdown', () {
      expect(
        etaAccuracyShownSeconds(
          _stop(sec: 400, at: now.subtract(const Duration(seconds: 30))),
          routeId: 'A',
          now: now,
        ),
        370,
      );
    });

    test('is nothing for a message, a bus at the stop, or old data', () {
      expect(
        etaAccuracyShownSeconds(
          _stop(msg: '末班駛離', at: now),
          routeId: 'A',
          now: now,
        ),
        isNull,
      );
      expect(
        etaAccuracyShownSeconds(
          _stop(sec: 0, at: now),
          routeId: 'A',
          now: now,
        ),
        isNull,
      );
      expect(
        etaAccuracyShownSeconds(
          _stop(at: now),
          routeId: 'A',
          now: now,
        ),
        isNull,
      );
      expect(
        etaAccuracyShownSeconds(
          _stop(sec: 400, at: now.subtract(const Duration(minutes: 5))),
          routeId: 'A',
          now: now,
        ),
        isNull,
      );
    });

    test('only a vehicle at this route’s stop rules out planning', () {
      final clock = DateTime.now();
      final boarding = _stop(sec: 400, at: clock).copyWith(
        buses: const [
          BusVehicle(
            id: 'TEST',
            type: '0',
            note: '',
            full: false,
            carOnStop: true,
          ),
        ],
      );
      final waiting = _stop(sec: 360, at: clock);
      for (final selected in [true, false]) {
        final merged = mergeRouteFamilyStopLiveData(
          selected ? boarding : waiting,
          [selected ? waiting : boarding],
          baseRouteId: 'A',
          sharedRouteIds: const ['B'],
        );
        expect(
          etaAccuracyShownSeconds(merged, routeId: 'A', now: clock),
          selected ? isNull : 360,
        );
        expect(
          etaAccuracyShownSeconds(merged, routeId: 'B', now: clock),
          selected ? 360 : isNull,
        );
      }
    });

    test('on a family stop is what the route itself observed', () {
      final at = now.toIso8601String();
      final merged = _stop(
        // The badge shows the sibling route's sooner bus.
        sec: 120,
        at: now,
        observations: [
          StopRouteObservation(routeId: 'A', sec: 540, etaReferenceAt: at),
          StopRouteObservation(routeId: 'B', sec: 120, etaReferenceAt: at),
          StopRouteObservation(routeId: 'C', msg: '尚未發車', updatedAt: at),
        ],
      );

      expect(etaAccuracyShownSeconds(merged, routeId: 'A', now: now), 540);
      expect(etaAccuracyShownSeconds(merged, routeId: 'B', now: now), 120);
      expect(etaAccuracyShownSeconds(merged, routeId: 'C', now: now), isNull);
      expect(etaAccuracyShownSeconds(merged, routeId: 'D', now: now), isNull);
    });
  });

  group('repository', () {
    final payload = {
      'routeid': 'TPE/123',
      'window_days': 30,
      'paths': [
        {
          'pathid': 0,
          'bands': [_band(180, 300)],
        },
      ],
    };

    test('asks the encoded route endpoint once and keeps the answer', () async {
      final requests = <Uri>[];
      final repository = BusRepository(
        client: MockClient((request) async {
          requests.add(request.url);
          return _json(payload);
        }),
      );

      final results = await Future.wait([
        repository.fetchRouteEtaAccuracy('TPE/123'),
        repository.fetchRouteEtaAccuracy(' TPE/123 '),
      ]);
      final later = await repository.fetchRouteEtaAccuracy('TPE/123');

      expect(requests, hasLength(1));
      expect(
        requests.single.pathSegments,
        containsAllInOrder(const ['routes', 'TPE/123', 'eta-accuracy']),
      );
      expect(results.first.answered, isTrue);
      expect(results.first.accuracy!.pathFor(0)!.bands.single.minSeconds, 180);
      expect(results.last.accuracy, isNotNull);
      expect(later.accuracy, isNotNull);

      repository.invalidateRouteData();
      await repository.fetchRouteEtaAccuracy('TPE/123');
      expect(requests, hasLength(2));
    });

    test('keeps "no data" too: a 404 and an empty payload', () async {
      for (final response in [
        _json({'detail': 'Not Found'}, 404),
        _json({'routeid': 'R', 'paths': <Object?>[]}),
      ]) {
        var requests = 0;
        final repository = BusRepository(
          client: MockClient((_) async {
            requests++;
            return response;
          }),
        );

        const noData = (accuracy: null, answered: true);
        expect(await repository.fetchRouteEtaAccuracy('R'), noData);
        expect(await repository.fetchRouteEtaAccuracy('R'), noData);
        expect(requests, 1);
      }
    });

    test(
      'asks again once what it kept is six hours old, data or none',
      () async {
        final newer = {
          'routeid': 'R',
          'paths': [
            {
              'pathid': 0,
              'bands': [_band(300, 600)],
            },
          ],
        };
        for (final first in [
          _json(payload),
          _json({'detail': 'Not Found'}, 404),
        ]) {
          // Years from today: a cache that read the real clock at either end
          // of an answer's age would not pass.
          var now = DateTime(2031, 5, 1, 8);
          var requests = 0;
          final repository = BusRepository(
            client: MockClient(
              (_) async => ++requests == 1 ? first : _json(newer),
            ),
            now: () => now,
          );

          final kept = await repository.fetchRouteEtaAccuracy('R');
          now = now.add(const Duration(hours: 6));
          expect(await repository.fetchRouteEtaAccuracy('R'), kept);
          expect(requests, 1);

          now = now.add(const Duration(seconds: 1));
          final fresh = await repository.fetchRouteEtaAccuracy('R');
          expect(requests, 2);
          expect(fresh.accuracy!.pathFor(0)!.bands.single.minSeconds, 300);

          // The new answer is as old as its own request, not the first one.
          now = now.add(const Duration(hours: 6));
          expect(await repository.fetchRouteEtaAccuracy('R'), fresh);
          expect(requests, 2);
        }
      },
    );

    test(
      'hands out nothing it kept too long when asking again fails',
      () async {
        var now = DateTime(2031, 5, 1, 8);
        var requests = 0;
        final repository = BusRepository(
          client: MockClient(
            (_) async => ++requests == 1
                ? _json(payload)
                : _json({'detail': 'boom'}, 500),
          ),
          now: () => now,
        );
        expect(
          (await repository.fetchRouteEtaAccuracy('R')).accuracy,
          isNotNull,
        );

        now = now.add(const Duration(hours: 7));
        const unanswered = (accuracy: null, answered: false);
        expect(await repository.fetchRouteEtaAccuracy('R'), unanswered);
        expect(requests, 2);
      },
    );

    test('says when it got no answer, and asks again', () async {
      var requests = 0;
      final repository = BusRepository(
        client: MockClient((_) async {
          requests++;
          return switch (requests) {
            1 => _json({'detail': 'boom'}, 500),
            2 => throw http.ClientException('offline'),
            3 => http.Response('<html>', 200),
            _ => _json(payload),
          };
        }),
      );

      const unanswered = (accuracy: null, answered: false);
      expect(await repository.fetchRouteEtaAccuracy('R'), unanswered);
      expect(await repository.fetchRouteEtaAccuracy('R'), unanswered);
      expect(await repository.fetchRouteEtaAccuracy('R'), unanswered);
      final answer = await repository.fetchRouteEtaAccuracy('R');
      expect(answer.answered, isTrue);
      expect(answer.accuracy, isNotNull);
      expect(requests, 4);
    });

    testWidgets('gives up on a request that hangs, and asks again', (
      tester,
    ) async {
      var requests = 0;
      final repository = BusRepository(
        client: MockClient((_) {
          requests++;
          return requests == 1
              ? Completer<http.Response>().future
              : Future.value(_json(payload));
        }),
      );

      RouteEtaAccuracyAnswer? first;
      unawaited(repository.fetchRouteEtaAccuracy('R').then((a) => first = a));
      await tester.pump(apiRequestTimeout - const Duration(seconds: 1));
      expect(first, isNull);
      await tester.pump(const Duration(seconds: 1));
      expect(first, (accuracy: null, answered: false));

      RouteEtaAccuracyAnswer? second;
      unawaited(repository.fetchRouteEtaAccuracy('R').then((a) => second = a));
      await tester.pump();
      expect(requests, 2);
      expect(second?.accuracy, isNotNull);
    });

    test('holds a limited number of routes, the latest ones', () async {
      final requests = <String>[];
      final repository = BusRepository(
        client: MockClient((request) async {
          requests.add(request.url.pathSegments[3]);
          return _json(payload);
        }),
      );
      const routes = 200;
      for (var i = 0; i < routes; i++) {
        await repository.fetchRouteEtaAccuracy('R$i');
      }
      expect(requests, hasLength(routes));

      // Newest first, so that a route asked for again here does not push
      // out one that is yet to be checked.
      requests.clear();
      for (var i = routes - 1; i >= 0; i--) {
        await repository.fetchRouteEtaAccuracy('R$i');
      }
      expect(requests, [for (var i = routes - 65; i >= 0; i--) 'R$i']);
    });

    test('two waiting on one request do not push another route out', () async {
      final requests = <String>[];
      final repository = BusRepository(
        client: MockClient((request) async {
          requests.add(request.url.pathSegments[3]);
          return _json(payload);
        }),
      );
      for (var i = 0; i < 63; i++) {
        await repository.fetchRouteEtaAccuracy('R$i');
      }
      await Future.wait([
        repository.fetchRouteEtaAccuracy('shared'),
        repository.fetchRouteEtaAccuracy('shared'),
      ]);

      requests.clear();
      await repository.fetchRouteEtaAccuracy('R0');
      expect(requests, isEmpty);
    });

    test('does not ask for a blank route', () async {
      var requests = 0;
      final repository = BusRepository(
        client: MockClient((_) async {
          requests++;
          return _json(payload);
        }),
      );

      expect(await repository.fetchRouteEtaAccuracy('  '), (
        accuracy: null,
        answered: true,
      ));
      expect(requests, 0);
    });
  });
}
