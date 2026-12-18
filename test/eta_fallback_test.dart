import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:taiwanbus_flutter/core/android_trip_monitor.dart';
import 'package:taiwanbus_flutter/core/bus_repository.dart';
import 'package:taiwanbus_flutter/core/ios_live_activity_ride_tracker.dart';
import 'package:taiwanbus_flutter/core/eta_accuracy.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/core/route_family.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/widgets/eta_badge.dart';

const _tpe = 'TPE101320';
const _txg = 'TXG307';
const _credit =
    '臺北市公共運輸處 2026「臺北市預估到站時間(公車)」'
    '依政府資料開放授權條款第1版釋出，請遵循條款利用：https://data.gov.tw/license';

http.Response _json(Object data) => http.Response(
  jsonEncode(data),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

// BusAPI #13 / #15: ETA seconds are already adjusted to eta_reference_at.
// Only the route snapshot carries stale. Pass-by endpoints flatten a stop.
Map<String, Object?> _row(
  String source, {
  int seconds = 93,
  int? sourceAt,
  int? referenceAt,
}) => {
  'stopid': '33210',
  'eta': seconds,
  'message': '',
  'updated_at': ?sourceAt,
  'eta_reference_at': ?referenceAt,
  'buses': [],
  'etas': [
    {
      'eta': seconds,
      'source': source,
      'estimated': false,
      'plate': null,
      'is_arriving': seconds == 0,
      if (source == 'taipei_opendata') 'attribution': _credit,
    },
  ],
};

Map<String, Object?> _snapshot(
  String routeId,
  Map<String, Object?>? stop, {
  bool stale = false,
  Map<String, Object?>? reverse,
}) => {
  'routeid': routeId,
  'stale': stale,
  if (stop != null) ...{
    'updated_at': stop['updated_at'],
    'eta_reference_at': stop['eta_reference_at'],
  },
  'paths': [
    for (final (path, row) in [stop, reverse].indexed)
      {
        'pathid': path,
        'stops': [?row],
      },
  ],
};

http.Response _topology(String id) => _json({
  'routeid': id,
  'name': '307',
  'paths': [
    for (final path in [0, 1])
      {
        'pathid': path,
        'name': 'Path $path',
        'stops': [
          {
            'stopid': '33210',
            'name': 'Station',
            'seq': 1,
            'lat': 25,
            'lon': 121,
          },
        ],
      },
  ],
});

Future<RouteDetailData> _detail(BusRepository repo, [String id = _tpe]) =>
    repo.getCompleteBusInfo(
      307,
      provider: busProviderFromString(id.substring(0, 3)),
      routeIdHint: id,
    );

Future<void> _show(
  WidgetTester tester,
  StopInfo stop, {
  bool english = false,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      locale: english ? const Locale('en') : const Locale('zh', 'TW'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Center(child: EtaBadge(stop: stop, alwaysShowSeconds: false)),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(tester.getSize(find.byType(EtaBadge)), const Size(58, 58));
}

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  test('early display expiry survives handing a route to Android', () async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final repo = BusRepository(
      client: MockClient((request) async {
        if (request.url.path.endsWith('/stops')) return _topology(_txg);
        return _json(
          _snapshot(
            _txg,
            _row(
              'taichung_ebus',
              seconds: 121,
              sourceAt: now - 81,
              referenceAt: now,
            ),
          ),
        );
      }),
    );
    final first = await _detail(repo, _txg);
    final stop = first.stopsByPath[0]!.single;
    final handoff = TripMonitorStop.fromStop(stop).liveData!;
    final family = mergeRouteFamilyStopLiveData(
      stop,
      [
        stop.copyWith(sec: 360, t: '$now', etas: const [StopEta(sec: 360)]),
      ],
      baseRouteId: _txg,
      sharedRouteIds: ['TXG3072'],
    );
    final merged = TripMonitorStop.fromStop(family).liveData!;
    final after = DateTime.fromMillisecondsSinceEpoch((now + 12) * 1000);
    expect(isStopRealtimeStale(stop, now: after), isTrue);
    expect(handoff['observedAtMs'], now * 1000);
    expect(handoff['updatedAtMs'], (now - 81) * 1000);
    expect(
      ((merged['observations'] as List).first as Map)['updatedAtMs'],
      (now - 81) * 1000,
    );
  });

  testWidgets('route badge credits Taipei and clears credit on TDX recovery', (
    tester,
  ) async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    var source = 'taipei_opendata';
    var requests = 0;
    final repo = BusRepository(
      client: MockClient((request) async {
        if (request.url.path.endsWith('/stops')) return _topology(_tpe);
        requests++;
        expect(request.url.path, '/api/v1/routes/$_tpe/realtime');
        return _json(
          _snapshot(_tpe, _row(source, sourceAt: now - 7, referenceAt: now)),
        );
      }),
    );
    final first = (await tester.runAsync(() => _detail(repo)))!;
    final stop = first.stopsByPath[0]!.single;
    expect(stop.etas.single.source, source);
    expect(stop.t, '${now - 7}');
    expect(stop.etaReferenceAt, '$now');
    expect(stop.sec, 93);
    await _show(tester, stop);
    expect(find.text('1分'), findsOneWidget);
    expect(find.text('北市公運處'), findsOneWidget);
    await tester.longPress(find.byType(EtaBadge));
    await tester.pumpAndSettle();
    expect(find.textContaining(_credit), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    source = 'tdx';
    repo.invalidateRouteData();
    final recovered = (await tester.runAsync(() => _detail(repo)))!;
    await _show(tester, recovered.stopsByPath[0]!.single);
    expect(find.text('1分'), findsOneWidget);
    expect(find.text('北市公運處'), findsNothing);
    expect(find.textContaining(_credit), findsNothing);
    expect(requests, 2);
  });

  testWidgets(
    'batch stale is per route, not an imminent arrival or a preview',
    (tester) async {
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      var requests = 0;
      final repo = BusRepository(
        client: MockClient((request) async {
          final path = request.url.path;
          if (path.endsWith('/stops')) {
            return _topology(request.url.pathSegments[3]);
          }
          requests++;
          expect(path, '/api/v1/batchroutes/$_txg,$_tpe/realtime');
          return _json({
            'routes': {
              _txg: _snapshot(
                _txg,
                _row(
                  'taichung_ebus',
                  seconds: 0,
                  sourceAt: now - 5,
                  referenceAt: now,
                ),
                stale: true,
              ),
              _tpe: _snapshot(
                _tpe,
                _row('tdx', sourceAt: now, referenceAt: now),
                reverse: _row(
                  'taipei_opendata',
                  sourceAt: now - 7,
                  referenceAt: now,
                ),
              ),
            },
          });
        }),
      );
      final batch = await repo.getBatchLiveStopMaps([_txg, _tpe]);
      expect(batch, hasLength(2));
      final txg = (await tester.runAsync(() => _detail(repo, _txg)))!;
      final stale = txg.stopsByPath[0]!.single;
      expect(stale.t, '${now - 5}');
      await _show(tester, stale);
      expect(find.text('進站中'), findsNothing);
      expect(find.text('資料已過期'), findsOneWidget);
      expect(find.text('中市 eBus'), findsOneWidget);
      expect(hasFreshRouteEta(txg), isFalse);
      expect(isLiveActivityBusAtStop(stale), isFalse);
      final android = TripMonitorStop.fromStop(stale).liveData!;
      expect(android['eta'], isNull);
      expect(android['observedEta'], isNull);
      // A new clock plus a missing ETA is a departure to the native monitor.
      expect(android['observedAtMs'], isNull);
      expect(android['etas'], isEmpty);
      expect(
        repo.getRecentRouteDetail(
          307,
          provider: BusProvider.txg,
          routeIdHint: _txg,
        ),
        isNull,
      );
      final tpe = (await tester.runAsync(() => _detail(repo)))!;
      await _show(tester, tpe.stopsByPath[0]!.single);
      expect(find.text('1分'), findsOneWidget);
      expect(find.text('北市公運處'), findsNothing);
      await _show(tester, tpe.stopsByPath[1]!.single, english: true);
      expect(find.text('Taipei'), findsOneWidget);
      expect(requests, 1);
    },
  );

  testWidgets('NTPC fallback credits the provider of the selected ETA', (
    tester,
  ) async {
    const id = 'NWT157491';
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final repo = BusRepository(
      client: MockClient((request) async {
        if (request.url.path.endsWith('/stops')) return _topology(id);
        return _json(
          _snapshot(
            id,
            _row('ntpc_opendata', seconds: 45, sourceAt: now, referenceAt: now),
          ),
        );
      }),
    );
    final detail = (await tester.runAsync(() => _detail(repo, id)))!;
    final stop = detail.stopsByPath[0]!.single;
    await _show(tester, stop);
    expect(find.text('新北市府'), findsOneWidget);
    expect(find.text('北市公運處'), findsNothing);
    await _show(tester, stop, english: true);
    expect(find.text('New Taipei'), findsOneWidget);
  });

  testWidgets('a visible loaded badge expires without requesting a refresh', (
    tester,
  ) async {
    final origin = DateTime.now();
    var now = origin;
    var calls = 0;
    final sourceAt = origin.millisecondsSinceEpoch ~/ 1000;
    final repo = BusRepository(
      client: MockClient((request) async {
        calls++;
        return _json(
          _snapshot(
            _txg,
            _row(
              'taichung_ebus',
              seconds: 300,
              sourceAt: sourceAt - 88,
              referenceAt: sourceAt,
            ),
          ),
        );
      }),
    );
    final payload = (await repo.getLiveStopMap(_txg)).values.single;
    final stop = payload.replaceRealtimeFor(
      const StopInfo(
        routeKey: 1,
        pathId: 0,
        stopId: 33210,
        stopName: 'Station',
        sequence: 1,
        lat: 25,
        lon: 121,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Center(
            child: EtaBadge(
              stop: stop,
              size: 44,
              alwaysShowSeconds: false,
              now: () => now,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('TC eBus'), findsOneWidget);
    expect(find.text('Outdated'), findsNothing);
    now = now.add(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('Outdated'), findsOneWidget);
    expect(find.text('TC eBus'), findsOneWidget);
    expect(calls, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('untimed municipal pass-by is not fresh on receipt', (
    tester,
  ) async {
    final repo = BusRepository(
      client: MockClient(
        (request) async => _json({
          'stopid': '33210',
          'stop_name': 'Station',
          'routes': [
            {
              'routeid': _txg,
              'route_name': '307',
              'pathid': 1,
              'seq': 1,
              ..._row('taichung_ebus'),
            },
          ],
        }),
      ),
    );
    final stop = (await repo.getStopPassby(
      '33210',
      provider: BusProvider.txg,
    )).single.matchedStop;
    expect(stop.sec, 93);
    await _show(tester, stop);
    expect(find.text('時間不明'), findsOneWidget);
    expect(find.text('中市 eBus'), findsOneWidget);
    await tester.pump(const Duration(minutes: 2));
    expect(find.text('93秒'), findsOneWidget);
    expect(find.text('進站中'), findsNothing);
    await _show(tester, stop.copyWith(sec: 0));
    expect(find.text('0秒'), findsNothing);
    expect(find.text('進站中'), findsNothing);
    expect(etaAccuracyShownSeconds(stop, routeId: _txg), isNull);
    expect(stopRealtimeObservedAt(stop), isNull);
  });

  test(
    'stale family ETA cannot beat a fresh variant or supply a recommendation',
    () async {
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final repo = BusRepository(
        client: MockClient((request) async {
          if (request.url.path.endsWith('/stops')) return _topology(_tpe);
          return _json(
            _snapshot(
              _tpe,
              _row(
                'taipei_opendata',
                seconds: 15,
                sourceAt: now - 7,
                referenceAt: now,
              ),
              stale: true,
            ),
          );
        }),
      );
      final stale = (await _detail(repo)).stopsByPath[0]!.single;
      final fresh = StopInfo(
        routeKey: 2,
        pathId: 0,
        stopId: stale.stopId,
        stopName: stale.stopName,
        sequence: 1,
        lon: 121,
        lat: 25,
        sec: 300,
        t: '$now',
      );
      final merged = mergeRouteFamilyStopLiveData(
        stale,
        [fresh],
        baseRouteId: _tpe,
        sharedRouteIds: ['TPE2'],
      );
      expect(merged.sec, 300);
      expect(etaAccuracyShownSeconds(merged, routeId: _tpe), isNull);
      expect(
        etaAccuracyShownSeconds(merged, routeId: 'TPE2'),
        greaterThan(290),
      );
      expect(etaAccuracyShownSeconds(stale, routeId: _tpe), isNull);
    },
  );

  testWidgets('arrival-only variant preserves the fresh service badge', (
    tester,
  ) async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final stop = StopInfo(
      routeKey: 1,
      pathId: 0,
      stopId: 33210,
      stopName: 'Station',
      sequence: 1,
      lat: 25,
      lon: 121,
      t: now.toString(),
    );
    final merged = mergeRouteFamilyStopLiveData(
      stop.copyWith(msg: '尚未發車'),
      [
        stop.copyWith(etas: const [StopEta(isArriving: true)]),
      ],
      baseRouteId: _tpe,
      sharedRouteIds: ['TPE2'],
    );

    await _show(tester, merged);
    expect(find.text('尚未\n發車'), findsOneWidget);
    expect(isLiveActivityBusAtStop(merged), isTrue);
    expect(merged.etas.single.routeIds, ['TPE2']);
    expect(merged.routeObservations.last.isArriving, isTrue);
  });

  test(
    'a live arrival-only family member survives a stale selected route',
    () async {
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final repo = BusRepository(
        client: MockClient(
          (_) async => _json({
            'routes': {
              _tpe: _snapshot(
                _tpe,
                _row('taipei_opendata', sourceAt: now, referenceAt: now),
                stale: true,
              ),
              'TPE2': _snapshot('TPE2', {
                'stopid': '33210',
                'updated_at': now - 2,
                'eta_reference_at': now,
                'etas': [
                  {'is_arriving': true, 'source': 'tdx'},
                ],
              }),
            },
          }),
        ),
      );
      final live = await repo.getBatchLiveStopMaps([_tpe, 'TPE2']);
      const topology = StopInfo(
        routeKey: 1,
        pathId: 0,
        stopId: 33210,
        stopName: 'Station',
        sequence: 1,
        lat: 25,
        lon: 121,
      );
      final merged = mergeRouteFamilyStopLiveData(
        live[_tpe]!.values.single.replaceRealtimeFor(topology),
        [live['TPE2']!.values.single.replaceRealtimeFor(topology)],
        baseRouteId: _tpe,
        sharedRouteIds: ['TPE2'],
      );
      expect(isLiveActivityBusAtStop(merged), isTrue);
      expect(merged.etaSnapshot.report, isNull);
      expect(merged.t, (now - 2).toString());
      expect(merged.sec, isNull);
      expect(etaAccuracyShownSeconds(merged, routeId: _tpe), isNull);
      expect(
        (TripMonitorStop.fromStop(merged).liveData!['etas'] as List)
            .single['is_arriving'],
        isTrue,
      );
    },
  );

  test(
    'a late station fallback cannot replace a recovered TDX response',
    () async {
      final first = Completer<http.Response>();
      final started = Completer<void>();
      var requests = 0;
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      http.Response reply(String source) => _json({
        'city': 'TPE',
        'station_id': 'A',
        'station_name': 'Station',
        'sides': [
          {
            'side_id': '1',
            'label': 'A',
            'stopid': '33210',
            'routes': [
              {
                'routeid': _tpe,
                'pathid': 0,
                'seq': 1,
                'route_name': '307',
                ..._row(source, sourceAt: now - 7, referenceAt: now),
              },
            ],
          },
        ],
      });
      final repo = BusRepository(
        client: MockClient((request) async {
          if (++requests == 1) {
            started.complete();
            return first.future;
          }
          return reply('tdx');
        }),
      );
      Future<StopInfo> load() async => (await repo.getStationPassby(
        'A',
        provider: BusProvider.tpe,
      ))!.sides.single.routes.single.result.matchedStop;
      final pending = load();
      await started.future;
      repo.invalidateRouteData();
      expect((await load()).etas.single.source, 'tdx');
      first.complete(reply('taipei_opendata'));
      await pending;
      expect((await load()).etas.single.source, 'tdx');
      expect(requests, 2);
    },
  );

  test(
    'an authoritative empty snapshot retires the older instant preview',
    () async {
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      var count = 0;
      final repo = BusRepository(
        client: MockClient((request) async {
          if (request.url.path.endsWith('/stops')) return _topology(_txg);
          return _json(
            _snapshot(
              _txg,
              ++count == 1
                  ? _row('taichung_ebus', sourceAt: now, referenceAt: now)
                  : null,
            ),
          );
        }),
      );
      RouteDetailData? preview() => repo.getRecentRouteDetail(
        307,
        provider: BusProvider.txg,
        routeIdHint: _txg,
      );
      await _detail(repo, _txg);
      expect(preview(), isNotNull);
      await Future<void>.delayed(const Duration(milliseconds: 2100));
      final empty = await _detail(repo, _txg);
      expect(empty.hasLiveData, isTrue);
      expect(empty.stopsByPath[0]!.single.sec, isNull);
      expect(preview(), isNull);
      expect(count, 2);
    },
  );

  test(
    'old servers use receipt for countdown only; repeats keep source age',
    () async {
      final source = DateTime.now().toUtc().subtract(
        const Duration(seconds: 31),
      );
      final stamp = source.toIso8601String();
      var calls = 0;
      final legacy = <String, Object?>{
        'stopid': '33210',
        'eta': 120,
        'updated_at': stamp,
      };
      final repo = BusRepository(
        client: MockClient((request) async {
          calls++;
          return _json({
            'paths': [
              {
                'pathid': 0,
                'stops': [legacy],
              },
            ],
          });
        }),
      );
      const topology = StopInfo(
        routeKey: 1,
        pathId: 0,
        stopId: 33210,
        stopName: 'Station',
        sequence: 1,
        lat: 25,
        lon: 121,
      );
      Future<StopInfo> load() async => (await repo.getLiveStopMap(
        _txg,
      ))['0:33210']!.replaceRealtimeFor(topology);
      final first = await load();
      final cached = await load();
      expect(cached.etaReferenceAt, first.etaReferenceAt);
      expect(calls, 1);
      repo.invalidateRouteData();
      final repeat = await load();
      expect(calls, 2);
      for (final stop in [first, cached, repeat]) {
        final received = DateTime.parse(stop.etaReferenceAt!);
        expect(stop.t, stamp);
        expect(effectiveStopEtaSeconds(stop, now: received), 120);
        expect(stopRealtimeObservedAt(stop)?.toUtc(), source);
        expect(
          effectiveStopEtaSeconds(
            stop,
            now: source.add(const Duration(seconds: 91)),
          ),
          isNull,
        );
        expect(stop.etas, isEmpty);
      }
    },
  );

  // BusAPI test_route_aliases.py: both directions now use the surviving
  // route ID, but old favorites and widgets still request the absorbed ID.
  for (final batch in [false, true]) {
    test(
      'a merged route keeps its direction aliases (batch: $batch)',
      () async {
        const old = 'INTTHB181502';
        const canonical = 'INTTHB181501';
        final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final snapshot = _snapshot(
          canonical,
          null,
          reverse: _row('tdx', seconds: 45, sourceAt: now, referenceAt: now),
        );
        var calls = 0;
        final repo = BusRepository(
          client: MockClient((request) async {
            calls++;
            return _json(
              batch
                  ? {
                      'routes': {canonical: snapshot, old: snapshot},
                    }
                  : snapshot,
            );
          }),
        );
        final map = batch
            ? (await repo.getBatchLiveStopMaps([old]))[old]!
            : await repo.getLiveStopMap(old);
        expect(map.values.single.sec, 45);
        expect((await repo.getLiveStopMap(old)).values.single.sec, 45);
        expect(calls, 1);
      },
    );
  }

  test('a known route cannot borrow its neighbor’s snapshot', () async {
    final repo = BusRepository(
      client: MockClient((request) async {
        if (request.url.path.endsWith('/stops')) return _topology(_tpe);
        return _json(_snapshot('TPE2', _row('tdx')));
      }),
    );
    await repo.getRouteTopology(
      307,
      provider: BusProvider.tpe,
      routeIdHint: _tpe,
    );
    await expectLater(repo.getLiveStopMap(_tpe), throwsFormatException);
  });

  test('invalid route identity is not a successful empty response', () async {
    final repo = BusRepository(
      client: MockClient((request) async {
        final wrong = _snapshot(_txg, _row('taichung_ebus'));
        if (request.url.path.contains('/batchroutes/')) {
          return _json({
            'routes': {_tpe: wrong, 'TXG2': wrong, _txg: _snapshot(_txg, null)},
          });
        }
        return _json(wrong);
      }),
    );
    expect(await repo.getBatchLiveStopMaps([_txg, _tpe, 'TXG2']), {
      _txg: isEmpty,
    });
    await expectLater(repo.getLiveStopMap(_tpe), throwsFormatException);
  });

  test(
    'cache warnings apply on ties, then confirmed TDX clears old credit',
    () async {
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      var stale = true;
      final repo = BusRepository(
        client: MockClient(
          (request) async => _json(
            _snapshot(
              _tpe,
              _row(
                stale ? 'taipei_opendata' : 'tdx',
                sourceAt: now,
                referenceAt: now,
              ),
              stale: stale,
            ),
          ),
        ),
      );
      final stop = StopInfo(
        routeKey: 1,
        pathId: 0,
        stopId: 33210,
        stopName: 'Station',
        sequence: 1,
        lat: 25,
        lon: 121,
        sec: 90,
        t: '$now',
      );
      final payload = (await repo.getLiveStopMap(_tpe))['0:33210']!;
      final flagged = payload.replaceRealtimeFor(stop);
      expect(isStopRealtimeStale(flagged), isTrue);
      expect(flagged.etaSnapshot.report?.attribution, _credit);
      stale = false;
      repo.invalidateRouteData();
      final fresh = (await repo.getLiveStopMap(_tpe))['0:33210']!;
      final restored = fresh.replaceRealtimeFor(flagged);
      expect(isStopRealtimeStale(restored), isFalse);
      expect(restored.etaSnapshot.report?.attribution, isNull);
      expect(restored.etas.single.source, 'tdx');
      expect(restored.t, stop.t);
      final newer = stop.copyWith(t: (now + 1).toString());
      expect(payload.replaceRealtimeFor(newer), same(newer));
    },
  );
}
