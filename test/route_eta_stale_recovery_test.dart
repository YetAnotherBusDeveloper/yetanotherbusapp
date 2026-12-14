import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:taiwanbus_flutter/core/android_trip_monitor.dart';
import 'package:taiwanbus_flutter/core/bus_repository.dart';
import 'package:taiwanbus_flutter/core/ios_live_activity_ride_tracker.dart';
import 'package:taiwanbus_flutter/core/models.dart';

const _id = 'TXG285';
typedef _Row = Map<String, Object?>;

http.Response _json(Object data) => http.Response(
  jsonEncode(data),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

// Reuse a stop ID across directions to catch a cross-direction fallback.
_Row _route(List<_Row> rows, {String id = _id, bool stale = false}) => {
  'routeid': id,
  'name': '285',
  'stale': stale,
  'paths': [
    for (final (path, row) in rows.indexed)
      {
        'pathid': path,
        'name': 'Path $path',
        'stops': [
          {'stopid': '10', ...row},
        ],
      },
  ],
};

http.Response _topology([String id = _id]) => _json(
  _route(
    List.filled(2, {'name': 'Stop', 'seq': 1, 'lat': 0, 'lon': 0}),
    id: id,
  ),
);

Future<RouteDetailData> _detail(BusRepository repo) =>
    repo.getCompleteBusInfo(285, provider: BusProvider.txg, routeIdHint: _id);

RouteDetailData? _preview(BusRepository repo) =>
    repo.getRecentRouteDetail(285, provider: BusProvider.txg, routeIdHint: _id);

String _badge(StopInfo stop, [DateTime? now]) =>
    buildEtaPresentation(stop, now: now, alwaysShowSeconds: false).text;

int _epoch() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  for (final batch in [false, true]) {
    test(
      'a route expires by either source or reference (batch: $batch)',
      () async {
        final t = _epoch();
        final now = DateTime.fromMillisecondsSinceEpoch(t * 1000, isUtc: true);
        final local = now.add(const Duration(hours: 8, seconds: -31));
        final source = local.toIso8601String().replaceFirst('Z', '+08:00');
        final packet = _route([
          {
            'updated_at': source,
            'eta_reference_at': (t - 5) * 1000,
            'eta': 284,
          },
          {'updated_at': t - 1, 'eta_reference_at': t - 91, 'eta': 0},
        ]);
        var requests = 0;
        final repo = BusRepository(
          client: MockClient((request) async {
            if (request.url.path.endsWith('/stops')) return _topology();
            requests++;
            return _json(
              batch
                  ? {
                      'routes': {_id: packet},
                    }
                  : packet,
            );
          }),
        );
        if (batch) await repo.getBatchLiveStopMaps([_id]);
        final detail = await _detail(repo);
        final out = detail.stopsByPath[0]!.single;
        final back = detail.stopsByPath[1]!.single;
        expect(out.etaReferenceIsReceipt, isFalse);
        expect(effectiveStopEtaSeconds(out, now: now), 279);
        expect(_badge(out, now), '4分');
        final cutoff = now.add(const Duration(seconds: 59));
        expect(isStopRealtimeStale(out, now: cutoff), isFalse);
        expect(
          _badge(out, cutoff.add(const Duration(milliseconds: 1))),
          '資料已過期',
        );
        expect(_badge(back, now), '資料已過期');
        expect(isLiveActivityBusAtStop(back, now: now), isFalse);
        expect(_preview(repo), isNull);
        expect(requests, 1);
      },
    );

    test(
      'first good snapshot supersedes a cached failed detail (batch: $batch)',
      () async {
        var requests = 0;
        final repo = BusRepository(
          client: MockClient((request) async {
            if (request.url.path.endsWith('/stops')) return _topology();
            if (++requests == 1) return http.Response('', 503);
            final packet = _route([
              {
                'updated_at': _epoch() - 31,
                'eta_reference_at': _epoch() - 4,
                'message': '尚未發車',
              },
              {
                'updated_at': _epoch() - 31,
                'eta_reference_at': _epoch() - 4,
                'eta': 284,
              },
            ]);
            return _json(
              batch
                  ? {
                      'routes': {_id: packet},
                    }
                  : packet,
            );
          }),
        );
        expect((await _detail(repo)).hasLiveData, isFalse);
        // An independent consumer, such as Favorites, already recovered.
        final live = batch
            ? (await repo.getBatchLiveStopMaps([_id]))[_id]!
            : await repo.getLiveStopMap(_id);
        expect(live['1:10']!.sec, 284);
        final recovered = await _detail(repo);
        expect(recovered.hasLiveData, isTrue);
        expect(_badge(recovered.stopsByPath[0]!.single), '尚未\n發車');
        expect(_badge(recovered.stopsByPath[1]!.single), '4分');
        expect(_preview(repo), isNotNull);
        expect(requests, 2);
      },
    );
  }

  for (final watch in [false, true]) {
    test('a slow topology cannot overwrite recovery (watch: $watch)', () async {
      final stops = Completer<http.Response>();
      final failed = Completer<http.Response>();
      var requests = 0;
      final repo = BusRepository(
        client: MockClient((request) async {
          if (request.url.path.endsWith('/stops')) return stops.future;
          if (request.url.path.endsWith('/routes')) return _json([]);
          if (++requests == 1) return failed.future;
          return _json({
            'routes': {
              _id: _route([
                {'eta': 280, 'updated_at': _epoch()},
              ]),
            },
          });
        }),
      );
      final pending = watch
          ? repo
                .watchRouteDetail(
                  285,
                  provider: BusProvider.txg,
                  routeIdHint: _id,
                )
                .firstWhere((entry) => entry.phase == RouteDetailPhase.realtime)
                .then((entry) => entry.detail)
          : _detail(repo);
      final joined = expectLater(
        repo.getLiveStopMap(_id),
        throwsA(isA<Exception>()),
      );
      failed.complete(http.Response('', 502));
      await joined;
      final live = await repo.getBatchLiveStopMaps([_id]);
      stops.complete(_topology());
      expect(live[_id]!['0:10']!.sec, 280);
      expect(_badge((await pending).stopsByPath[0]!.single), '4分');
      expect(_badge((await _detail(repo)).stopsByPath[0]!.single), '4分');
      expect(requests, 2);
    });
  }

  test(
    'a successful stale batch retires a prior preview; a replay cannot renew source age',
    () async {
      final now = _epoch();
      var requests = 0;
      final repo = BusRepository(
        client: MockClient((request) async {
          if (request.url.path.endsWith('/stops')) return _topology();
          if (++requests == 1) {
            return _json(
              _route([
                {'eta': 120, 'updated_at': now},
              ]),
            );
          }
          if (requests == 2) {
            return _json({
              'routes': {
                _id: _route([
                  {'eta': 0, 'updated_at': now},
                ], stale: true),
              },
            });
          }
          return _json(
            _route([
              {'eta': 0, 'updated_at': now - 91},
            ]),
          );
        }),
      );
      await _detail(repo);
      expect(_preview(repo), isNotNull);
      await Future<void>.delayed(const Duration(milliseconds: 2100));
      await repo.getBatchLiveStopMaps([_id]);
      expect(_preview(repo), isNull);
      final flagged = (await _detail(repo)).stopsByPath[0]!.single;
      expect(flagged.etaSnapshot.state, EtaSnapshotState.stale);
      expect(_badge(flagged), '資料已過期');
      for (var i = 0; i < 2; i++) {
        repo.invalidateRouteData();
        final replay = (await _detail(repo)).stopsByPath[0]!.single;
        expect(replay.etaReferenceIsReceipt, isTrue);
        expect(_badge(replay), '資料已過期');
        expect(_preview(repo), isNull);
      }
      expect(requests, 4);
    },
  );

  test(
    'only a fresh same-direction family member can supply the ETA',
    () async {
      const sibling = 'TXG285X'; // Synthetic extension, not 285副.
      final now = _epoch();
      final liveRequests = <String>[];
      final repo = BusRepository(
        client: MockClient((request) async {
          final path = request.url.path;
          if (path.endsWith('/stops')) {
            return _topology(request.url.pathSegments[3]);
          }
          if (path.endsWith('/routes')) {
            return _json([
              {'routeid': _id, 'route_name': '285', 'pathid': 0},
              {'routeid': 'TXG2851', 'route_name': '285副', 'pathid': 0},
              {'routeid': sibling, 'route_name': '285延', 'pathid': 0},
            ]);
          }
          liveRequests.add(path);
          final old = {
            'eta': 0,
            'updated_at': now - 91,
            'eta_reference_at': now,
          };
          if (path.contains('/batchroutes/')) {
            return _json({
              'routes': {
                sibling: _route([
                  old,
                  {
                    'eta': 284,
                    'updated_at': now - 31,
                    'eta_reference_at': now - 5,
                  },
                ], id: sibling),
              },
            });
          }
          return _json(_route([old, old]));
        }),
      );
      final detail = await repo.getCompleteRouteFamilyBusInfo(
        285,
        provider: BusProvider.txg,
        routeIdHint: _id,
      );
      expect(_badge(detail.stopsByPath[0]!.single), '資料已過期');
      expect(_badge(detail.stopsByPath[1]!.single), '4分');
      expect(liveRequests, [
        '/api/v1/routes/$_id/realtime',
        '/api/v1/batchroutes/$sibling/realtime',
      ]);
    },
  );

  test('a fresh 285副 cannot revive 285 where the routes share stops', () async {
    const branch = 'TXG2851';
    final liveRequests = <String>[];
    // The lines split and rejoin. A matching ID and matching sequence at
    // the first stop do not make them variants, nor do matching IDs later.
    _Row pair(String id, {bool topology = false, bool stale = false}) => {
      'routeid': id,
      'name': id == _id ? '285' : '285副',
      'stale': stale,
      'paths': [
        {
          'pathid': 0,
          'name': 'Outbound',
          'stops': [
            for (final (key, seq) in [('31', 8), ('42', id == _id ? 23 : 21)])
              {
                'stopid': key,
                'seq': seq,
                'name': 'Stop $key',
                if (!topology) ...{
                  'updated_at': _epoch(),
                  'eta': id == _id ? 280 : 500,
                },
              },
          ],
        },
      ],
    };
    final repo = BusRepository(
      client: MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/stops')) {
          return _json(pair(request.url.pathSegments[3], topology: true));
        }
        if (path.endsWith('/routes')) {
          return _json([
            {'routeid': _id, 'route_name': '285', 'pathid': 0},
            {'routeid': branch, 'route_name': '285副', 'pathid': 0},
          ]);
        }
        liveRequests.add(path);
        if (path.contains('/batchroutes/')) {
          return _json({
            'routes': {_id: pair(_id, stale: true), branch: pair(branch)},
          });
        }
        return _json(pair(_id));
      }),
    );
    await repo.getBatchLiveStopMaps([_id, branch]);
    final branchDetail = await repo.getCompleteBusInfo(
      2851,
      provider: BusProvider.txg,
      routeIdHint: branch,
    );
    final selected = await repo.getCompleteRouteFamilyBusInfo(
      285,
      provider: BusProvider.txg,
      routeIdHint: _id,
    );
    expect(branchDetail.stopsByPath[0]!.map((s) => s.sequence), [8, 21]);
    expect(selected.stopsByPath[0]!.map((s) => s.sequence), [8, 23]);
    expect(branchDetail.stopsByPath[0]!.map(_badge), ['8分', '8分']);
    expect(selected.stopsByPath[0]!.map(_badge), ['資料已過期', '資料已過期']);
    expect(_preview(repo), isNull);
    await Future<void>.delayed(const Duration(milliseconds: 2100));
    expect((await _detail(repo)).stopsByPath[0]!.map(_badge), ['4分', '4分']);
    expect(liveRequests, [
      '/api/v1/batchroutes/$_id,$branch/realtime',
      '/api/v1/routes/$_id/realtime',
    ]);
  });

  test(
    'a real, current ETA reference can retire an expired one on a source tie',
    () async {
      final now = _epoch();
      var legacy = true;
      final repo = BusRepository(
        client: MockClient((r) async {
          if (r.url.path.endsWith('/realtime')) {
            return _json(
              _route([
                {
                  'eta': 280,
                  'updated_at': now - 84,
                  if (!legacy) 'eta_reference_at': now - 4,
                },
              ]),
            );
          }
          return _json({
            'stopid': '10',
            'stop_name': 'Stop',
            'routes': [
              {
                'routeid': _id,
                'pathid': 0,
                'seq': 1,
                'route_name': '285',
                'eta': 30,
                'updated_at': now - 84,
                'eta_reference_at': now - 91,
              },
            ],
          });
        }),
      );
      final station = (await repo.getStopPassby(
        '10',
        provider: BusProvider.txg,
      )).single.matchedStop;
      expect(_badge(station), '資料已過期');
      // A matching source alone, plus the local time of receipt, cannot
      // establish that an expired calculation was redone.
      final receipt = (await repo.getLiveStopMap(_id)).values.single;
      expect(receipt.etaReferenceIsReceipt, isTrue);
      expect(receipt.replaceRealtimeFor(station), same(station));
      legacy = false;
      repo.invalidateRouteData();
      final clocked = (await repo.getLiveStopMap(_id)).values.single;
      final restored = clocked.replaceRealtimeFor(station);
      expect(restored.t, station.t);
      expect(_badge(restored), '4分');
      expect(receipt.replaceRealtimeFor(restored), same(restored));
    },
  );

  for (final row in <_Row>[
    {'message': '進站中'},
    {
      'etas': [
        {'message': '到站'},
      ],
    },
    {
      'buses': [
        {'id': 'fixture', 'car_on_stop': true},
      ],
    },
    {'eta': 0, 'updated_at': 'not a date'},
  ]) {
    test('no receipt-only arrival from ${row.keys.first}', () async {
      final repo = BusRepository(
        client: MockClient(
          (request) async => request.url.path.endsWith('/stops')
              ? _topology()
              : _json(
                  _route([
                    row,
                    {'message': '尚未發車'},
                  ]),
                ),
        ),
      );
      final detail = await _detail(repo);
      final stop = detail.stopsByPath[0]!.single;
      expect(stopRealtimeObservedAt(stop), isNull);
      expect(isLiveActivityBusAtStop(stop), isFalse);
      expect(_badge(stop), '時間不明');
      final handoff = TripMonitorStop.fromStop(stop).liveData!;
      expect(handoff['message'], isNull);
      expect(handoff['buses'], isEmpty);
      expect(handoff['etas'], isEmpty);
      expect(_badge(detail.stopsByPath[1]!.single), '尚未\n發車');
    });
  }
}
