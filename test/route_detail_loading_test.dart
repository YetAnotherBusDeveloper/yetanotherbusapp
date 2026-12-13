import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:taiwanbus_flutter/core/bus_repository.dart';
import 'package:taiwanbus_flutter/core/eta_accuracy.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/core/route_search_ranking.dart';

http.Response jsonResponse(Object value, [int status = 200]) => http.Response(
  jsonEncode(value),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Map<String, Object> stopsPayload(
  String id, {
  String name = '500',
  String stopName = '共用站',
}) => {
  'routeid': id,
  'name': name,
  'paths': [
    for (final path in [0, 1])
      {
        'pathid': path,
        'name': path == 0 ? '去程' : '返程',
        'stops': [
          {
            'stopid': 'S$path',
            'seq': 1,
            'name': '$stopName$path',
            'lat': 24.1,
            'lon': 120.65,
          },
        ],
      },
  ],
};

Map<String, Object> livePayload(String id, int eta, {bool dated = true}) => {
  'routeid': id,
  'paths': [
    {
      'pathid': 0,
      'stops': [
        {
          'stopid': 'S0',
          'eta': eta,
          'message': '',
          if (dated) 'updated_at': DateTime.now().toIso8601String(),
          'buses': [
            {'id': '$id-bus', 'type': 'normal'},
          ],
        },
      ],
    },
  ],
};

List<Map<String, Object>> familyPayload() => [
  {'routeid': 'TXG500', 'route_name': '500', 'pathid': 0, 'path_name': '去程'},
  {'routeid': 'TXG501', 'route_name': '500延', 'pathid': 0, 'path_name': '去程'},
];

Stream<RouteDetailUpdate> watch(BusRepository repository) =>
    repository.watchRouteDetail(
      500,
      provider: BusProvider.txg,
      routeIdHint: 'TXG500',
      routeNameHint: '500',
    );

Future<void> until(bool Function() ready) async {
  for (var i = 0; i < 200 && !ready(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(ready(), isTrue, reason: 'Expected asynchronous work did not start');
}

class _RouteKeyRepository extends BusRepository {
  _RouteKeyRepository(http.Client client) : super(client: client);

  final lookups = <(BusProvider, int)>[];
  final pending = <Completer<Map<int, String>>>[];

  @override
  Future<Map<int, String>> routeIdsForRouteKeys(
    BusProvider provider,
    Set<int> routeKeys,
  ) {
    lookups.add((provider, routeKeys.single));
    final request = Completer<Map<int, String>>();
    pending.add(request);
    return request.future;
  }
}

void main() {
  late Directory directory;
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('route-loading-');
    await databaseFactory.setDatabasesPath(directory.path);
  });
  tearDown(() async {
    await directory.delete(recursive: true);
  });

  test('a key-only route shares one lookup for stops and ETA', () async {
    final calls = <String>[];
    final live = Completer<http.Response>();
    final repository = _RouteKeyRepository(
      MockClient((request) async {
        calls.add(request.url.path);
        if (request.url.path.endsWith('/realtime')) return live.future;
        return jsonResponse(stopsPayload('TXG500'));
      }),
    );
    final key = repository.routeKeyForRouteId('TXG500');
    final detail = repository.getCompleteBusInfo(
      key,
      provider: BusProvider.txg,
    );
    final topology = repository.getRouteTopology(
      key,
      provider: BusProvider.txg,
    );
    expect(repository.lookups, [(BusProvider.txg, key)]);
    repository.pending.single.complete({key: 'TXG500'});
    expect((await topology).hasLiveData, isFalse);
    expect(
      calls,
      unorderedEquals([
        '/api/v1/routes/TXG500/stops',
        '/api/v1/routes/TXG500/realtime',
      ]),
    );
    live.complete(jsonResponse(livePayload('TXG500', 120)));
    expect((await detail).stopsByPath[0]!.single.sec, 120);
  });

  test('key lookups isolate providers, retries and invalidated work', () async {
    final repository = _RouteKeyRepository(
      MockClient(
        (request) async => throw StateError('Unexpected HTTP request'),
      ),
    );
    Future<void> missing(BusProvider provider, int key) => expectLater(
      repository.getRouteTopology(key, provider: provider),
      throwsA(isA<DatabaseNotReadyException>()),
    );
    void fail(int index) => repository.pending[index].completeError(
      DatabaseNotReadyException('unavailable'),
    );

    final old = missing(BusProvider.txg, 1);
    final otherCity = missing(BusProvider.tpe, 1);
    final otherRoute = missing(BusProvider.txg, 2);
    repository.invalidateRouteData();
    final current = missing(BusProvider.txg, 1);
    fail(0);
    await old;
    final joined = missing(BusProvider.txg, 1);
    expect(repository.lookups, [
      (BusProvider.txg, 1),
      (BusProvider.tpe, 1),
      (BusProvider.txg, 2),
      (BusProvider.txg, 1),
    ]);
    for (final i in [1, 2, 3]) {
      fail(i);
    }
    await Future.wait([otherCity, otherRoute, current, joined]);
    final next = missing(BusProvider.txg, 1);
    expect(repository.lookups, hasLength(5));
    fail(4);
    await next;
  });

  test('selected-route watch skips family requests and updates', () async {
    final unexpected = <Uri>[];
    final repository = BusRepository(
      client: MockClient((request) async {
        if (request.url.path.endsWith('/TXG500/stops')) {
          return jsonResponse(stopsPayload('TXG500'));
        }
        if (request.url.path.endsWith('/TXG500/realtime')) {
          return jsonResponse(livePayload('TXG500', 420));
        }
        unexpected.add(request.url);
        return http.Response('', 404);
      }),
    );
    final updates = await repository
        .watchRouteDetail(
          500,
          provider: BusProvider.txg,
          routeIdHint: 'TXG500',
          includeFamily: false,
        )
        .toList();

    expect(updates.map((value) => value.phase), [
      RouteDetailPhase.stops,
      RouteDetailPhase.realtime,
    ]);
    expect(updates.last.detail.stopsByPath[0]!.first.sec, 420);
    expect(unexpected, isEmpty);
  });

  test(
    'recent ETA remains available after the network cache expires',
    () async {
      final delayedRefresh = Completer<http.Response>();
      var realtimeRequests = 0;
      final repository = BusRepository(
        client: MockClient((request) async {
          if (request.url.path.endsWith('/TXG500/stops')) {
            return jsonResponse(stopsPayload('TXG500'));
          }
          if (request.url.path.endsWith('/TXG500/realtime')) {
            expect(request.url.queryParameters['prefer_cached'], 'true');
            realtimeRequests += 1;
            return realtimeRequests == 1
                ? jsonResponse(livePayload('TXG500', 120))
                : delayedRefresh.future;
          }
          throw StateError('Unexpected request: ${request.url}');
        }),
      );

      await repository.getCompleteBusInfo(
        500,
        provider: BusProvider.txg,
        routeIdHint: 'TXG500',
      );
      expect(
        repository
            .getRecentRouteDetail(
              500,
              provider: BusProvider.txg,
              routeIdHint: 'TXG500',
            )!
            .stopsByPath[0]!
            .first
            .sec,
        120,
      );

      await Future<void>.delayed(const Duration(milliseconds: 2100));
      final refresh = repository.getCompleteBusInfo(
        500,
        provider: BusProvider.txg,
        routeIdHint: 'TXG500',
      );
      await until(() => realtimeRequests == 2);
      expect(
        repository.getRecentRouteDetail(
          500,
          provider: BusProvider.txg,
          routeIdHint: 'TXG500',
        ),
        isNotNull,
      );
      delayedRefresh.complete(http.Response('', 502));
      expect((await refresh).hasLiveData, isFalse);
      expect(
        repository.getRecentRouteDetail(
          500,
          provider: BusProvider.txg,
          routeIdHint: 'TXG500',
        ),
        isNotNull,
      );
    },
  );

  test('does not preview an ETA with an expired source timestamp', () async {
    final payload = livePayload('TXG500', 120);
    final path = (payload['paths'] as List).first as Map;
    final stop = (path['stops'] as List).first as Map;
    stop['updated_at'] = DateTime.now()
        .subtract(const Duration(seconds: 95))
        .toIso8601String();
    final repository = BusRepository(
      client: MockClient((request) async {
        if (request.url.path.endsWith('/TXG500/stops')) {
          return jsonResponse(stopsPayload('TXG500'));
        }
        if (request.url.path.endsWith('/TXG500/realtime')) {
          return jsonResponse(payload);
        }
        throw StateError('Unexpected request: ${request.url}');
      }),
    );

    await repository.getCompleteBusInfo(
      500,
      provider: BusProvider.txg,
      routeIdHint: 'TXG500',
    );
    expect(
      repository.getRecentRouteDetail(
        500,
        provider: BusProvider.txg,
        routeIdHint: 'TXG500',
      ),
      isNull,
    );
  });

  test(
    'partial cold ETA becomes a complete route snapshot on refresh',
    () async {
      var liveRequests = 0;
      final repository = BusRepository(
        client: MockClient((request) async {
          if (request.url.path.endsWith('/TXG500/stops')) {
            return jsonResponse(stopsPayload('TXG500'));
          }
          if (request.url.path.endsWith('/TXG500/realtime')) {
            expect(request.url.queryParameters['prefer_cached'], 'true');
            liveRequests += 1;
            if (liveRequests == 1) {
              return jsonResponse({
                ...livePayload('TXG500', 120),
                'partial': true,
              });
            }
            return jsonResponse(livePayload('TXG500', 60));
          }
          throw StateError('Unexpected request: ${request.url}');
        }),
      );

      final first = await repository.getCompleteBusInfo(
        500,
        provider: BusProvider.txg,
        routeIdHint: 'TXG500',
      );
      expect(first.stopsByPath[0]!.first.sec, 120);
      expect(repository.isRouteRealtimePartial('TXG500'), isTrue);

      await Future<void>.delayed(const Duration(milliseconds: 2100));
      final complete = await repository.getCompleteBusInfo(
        500,
        provider: BusProvider.txg,
        routeIdHint: 'TXG500',
      );
      expect(complete.stopsByPath[0]!.first.sec, 60);
      expect(repository.isRouteRealtimePartial('TXG500'), isFalse);
      expect(liveRequests, 2);
    },
  );

  test('only the dated route in a family gets a live plan', () async {
    for (final selectedDated in [false, true]) {
      final repository = BusRepository(
        client: MockClient((request) async {
          final path = request.url.path;
          if (path.endsWith('/TXG500/stops')) {
            return jsonResponse(stopsPayload('TXG500'));
          }
          if (path.endsWith('/TXG500/realtime')) {
            return jsonResponse(
              livePayload('TXG500', 400, dated: selectedDated),
            );
          }
          if (path.endsWith('/routes')) return jsonResponse(familyPayload());
          if (path.endsWith('/TXG501/stops')) {
            return jsonResponse(stopsPayload('TXG501', name: '500延'));
          }
          if (path.contains('/batchroutes/')) {
            return jsonResponse({
              'routes': {
                'TXG501': livePayload('TXG501', 300, dated: !selectedDated),
              },
            });
          }
          throw StateError('Unexpected request: $path');
        }),
      );
      final family = await watch(repository).last;
      final stop = family.detail.stopsByPath[0]!.single;
      expect(stop.routeObservations, hasLength(2));
      expect(
        etaAccuracyShownSeconds(stop, routeId: 'TXG500'),
        selectedDated ? isNotNull : isNull,
      );
      expect(
        etaAccuracyShownSeconds(stop, routeId: 'TXG501'),
        selectedDated ? isNull : isNotNull,
      );
    }
  });

  test(
    'stops and selected ETA render independently of slow family requests',
    () async {
      final stops = Completer<http.Response>();
      final live = Completer<http.Response>();
      final family = Completer<http.Response>();
      final siblingLive = Completer<http.Response>();
      final paths = <String>[];
      final repository = BusRepository(
        client: MockClient((request) async {
          final path = request.url.path;
          paths.add(path);
          if (path.endsWith('/TXG500/stops')) return stops.future;
          if (path.endsWith('/TXG500/realtime')) return live.future;
          if (path.endsWith('/routes')) return family.future;
          if (path.endsWith('/TXG501/stops')) {
            return jsonResponse(stopsPayload('TXG501', name: '500延'));
          }
          if (path.contains('/batchroutes/')) return siblingLive.future;
          throw StateError('Unexpected request: $path');
        }),
      );
      final updates = <RouteDetailUpdate>[];
      final finished = watch(repository).forEach(updates.add);
      await until(() => paths.length == 2);
      expect(
        paths,
        containsAll([
          '/api/v1/routes/TXG500/stops',
          '/api/v1/routes/TXG500/realtime',
        ]),
      );
      stops.complete(jsonResponse(stopsPayload('TXG500')));
      await until(() => updates.isNotEmpty);
      expect(updates.single.phase, RouteDetailPhase.stops);
      expect(updates.single.detail.paths.map((p) => p.pathId), [0, 1]);
      expect(updates.single.detail.stopsByPath[0]!.single.sec, isNull);
      live.complete(jsonResponse(livePayload('TXG500', 300)));
      await until(() => updates.length == 2);
      expect(updates.last.phase, RouteDetailPhase.realtime);
      expect(updates.last.detail.stopsByPath[0]!.single.sec, 300);
      expect(paths.where((p) => p.contains('/batchroutes/')), isEmpty);
      family.complete(jsonResponse(familyPayload()));
      await until(() => paths.any((p) => p.contains('/batchroutes/')));
      expect(paths.last, '/api/v1/batchroutes/TXG501/realtime');
      siblingLive.complete(
        jsonResponse({
          'routes': {'TXG501': livePayload('TXG501', 120)},
        }),
      );
      await finished;
      expect(updates.last.phase, RouteDetailPhase.family);
      expect(updates.last.detail.stopsByPath[0]!.single.sec, 120);
      expect(updates.last.detail.stopsByPath[0]!.single.buses, hasLength(2));
      expect(updates.first.detail.stopsByPath[0]!.single.buses, isEmpty);
      expect(updates[1].detail.stopsByPath[0]!.single.sec, 300);

      final before = paths.length;
      final reopened = await watch(repository).toList();
      expect(paths.length, before);
      expect(reopened.first.detail.stopsByPath[0]!.single.sec, isNull);
      expect(reopened.last.detail.stopsByPath[0]!.single.buses, hasLength(2));
    },
  );

  test(
    'stop-name search falls back to one API request without a local database',
    () async {
      var calls = 0;
      final repository = BusRepository(
        client: MockClient((request) async {
          calls++;
          expect(request.url.path, '/api/v1/stops/search');
          expect(request.url.queryParameters['cities'], 'Taichung');
          return jsonResponse([
            {
              'routeid': 'TXG500',
              'city_code': 'TXG',
              'route_name': '500',
              'pathid': 1,
              'path_name': '返程',
              'stopid': 'S1',
              'stop_name': '市政府',
              'seq': 2,
              'lat': 24.1,
              'lon': 120.65,
            },
          ]);
        }),
      );
      final results = await repository.searchRoutesByStopName(
        '市政府',
        provider: BusProvider.txg,
      );
      expect(results.single.matchedStop.pathId, 1);
      expect(results.single.matchedStop.rawStopId, 'S1');
      expect(calls, 1);
    },
  );

  test(
    'concurrent watchers coalesce stops, realtime and negative family lookups',
    () async {
      final paths = <String>[];
      final repository = BusRepository(
        client: MockClient((request) async {
          paths.add(request.url.path);
          if (request.url.path.endsWith('/stops')) {
            return jsonResponse(stopsPayload('TXG500'));
          }
          if (request.url.path.endsWith('/realtime')) {
            return jsonResponse(livePayload('TXG500', 90));
          }
          return jsonResponse([]);
        }),
      );
      final results = await Future.wait([
        watch(repository).toList(),
        watch(repository).toList(),
      ]);
      expect(
        results.every((updates) => updates.last.detail.hasLiveData),
        isTrue,
      );
      expect(paths, hasLength(3));
      await Future<void>.delayed(const Duration(milliseconds: 2100));
      await watch(repository).toList();
      expect(paths.where((p) => p.endsWith('/stops')), hasLength(1));
      expect(paths.where((p) => p.endsWith('/routes')), hasLength(1));
      expect(paths.where((p) => p.endsWith('/realtime')), hasLength(2));
    },
  );

  test(
    'batch shares overlapping pending requests and excludes cached routes',
    () async {
      final single = Completer<http.Response>();
      final batch = Completer<http.Response>();
      final paths = <String>[];
      final repository = BusRepository(
        client: MockClient((request) async {
          paths.add(request.url.path);
          return request.url.path.contains('/batchroutes/')
              ? batch.future
              : single.future;
        }),
      );
      repository.preloadRealtimeCache('TXG500', {});
      final singleWork = repository.getLiveStopMap('TXG501');
      final batchWork = repository.getBatchLiveStopMaps([
        'TXG500',
        'TXG501',
        'TXG502',
      ]);
      final overlapping = repository.getBatchLiveStopMaps(['TXG501', 'TXG502']);
      final sharedSingle = repository.getLiveStopMap('TXG502');
      await until(() => paths.length == 2);
      expect(paths, [
        '/api/v1/routes/TXG501/realtime',
        '/api/v1/batchroutes/TXG502/realtime',
      ]);
      single.complete(jsonResponse(livePayload('TXG501', 60)));
      batch.complete(
        jsonResponse({
          'routes': {'TXG502': livePayload('TXG502', 120)},
        }),
      );
      await singleWork;
      expect(
        (await batchWork).keys,
        containsAll(['TXG500', 'TXG501', 'TXG502']),
      );
      expect((await overlapping).keys, containsAll(['TXG501', 'TXG502']));
      expect(await sharedSingle, isNotEmpty);
      expect(paths, hasLength(2));
    },
  );

  test(
    'missing batch routes remain retryable without discarding successful routes',
    () async {
      var requests = 0;
      final repository = BusRepository(
        client: MockClient((request) async {
          requests++;
          if (request.url.path.contains('/batchroutes/')) {
            return jsonResponse({
              'routes': {'TXG500': livePayload('TXG500', 120)},
            });
          }
          return jsonResponse(livePayload('TXG501', 60));
        }),
      );
      final partial = await repository.getBatchLiveStopMaps([
        'TXG500',
        'TXG501',
      ]);
      expect(partial.keys, ['TXG500']);
      expect(await repository.getLiveStopMap('TXG501'), isNotEmpty);
      expect(requests, 2);
    },
  );

  test(
    'early realtime error is handled while stops are still loading',
    () async {
      final stops = Completer<http.Response>();
      final stopsStarted = Completer<void>();
      final repository = BusRepository(
        client: MockClient((request) async {
          if (request.url.path.endsWith('/stops')) {
            stopsStarted.complete();
            return stops.future;
          }
          if (request.url.path.endsWith('/realtime')) {
            // A 429 gates *new* requests. This test covers a topology request
            // already in flight when realtime fails, not one sent in cooldown.
            await stopsStarted.future;
            return jsonResponse({}, 429);
          }
          return jsonResponse([]);
        }),
      );
      final work = watch(repository).toList();
      await stopsStarted.future;
      await Future<void>.delayed(Duration.zero);
      stops.complete(jsonResponse(stopsPayload('TXG500')));
      final updates = await work;
      expect(updates.map((u) => u.phase), [
        RouteDetailPhase.stops,
        RouteDetailPhase.realtime,
        RouteDetailPhase.family,
      ]);
      expect(updates.last.detail.hasLiveData, isFalse);
      expect(updates.last.detail.stopsByPath[0]!.single.stopName, '共用站0');
    },
  );

  test(
    'family failures keep selected data and are not cached as no siblings',
    () async {
      var searches = 0;
      final repository = BusRepository(
        client: MockClient((request) async {
          if (request.url.path.endsWith('/stops')) {
            return jsonResponse(stopsPayload('TXG500'));
          }
          if (request.url.path.endsWith('/realtime')) {
            return jsonResponse(livePayload('TXG500', 120));
          }
          searches++;
          return searches == 1 ? jsonResponse({}, 503) : jsonResponse([]);
        }),
      );
      final first = await watch(repository).last;
      expect(first.familyUnavailable, isTrue);
      expect(first.detail.stopsByPath[0]!.single.sec, 120);
      await watch(repository).last;
      expect(searches, 2);
    },
  );

  test(
    'database invalidation prevents old responses repopulating caches',
    () async {
      final oldStops = Completer<http.Response>();
      final oldLive = Completer<http.Response>();
      var stopRequests = 0;
      var liveRequests = 0;
      final repository = BusRepository(
        client: MockClient((request) async {
          if (request.url.path.endsWith('/stops')) {
            stopRequests++;
            return stopRequests == 1
                ? oldStops.future
                : jsonResponse(stopsPayload('TXG500', stopName: '新站'));
          }
          if (request.url.path.endsWith('/realtime')) {
            liveRequests++;
            return liveRequests == 1
                ? oldLive.future
                : jsonResponse(livePayload('TXG500', 60));
          }
          return jsonResponse([]);
        }),
      );
      final obsolete = watch(repository).toList();
      await until(() => stopRequests == 1 && liveRequests == 1);
      repository.invalidateRouteData();
      final fresh = await watch(repository).last;
      oldStops.complete(jsonResponse(stopsPayload('TXG500', stopName: '舊站')));
      oldLive.complete(jsonResponse(livePayload('TXG500', 900)));
      expect(await obsolete, isEmpty);
      final reopened = await watch(repository).last;
      expect(fresh.detail.stopsByPath[0]!.single.stopName, '新站0');
      expect(reopened.detail.stopsByPath[0]!.single.stopName, '新站0');
      expect(reopened.detail.stopsByPath[0]!.single.sec, 60);
      expect(stopRequests, 2);
      expect(liveRequests, 2);
    },
  );

  test('route search API parses route and path English names', () async {
    final repository = BusRepository(
      client: MockClient(
        (_) async => jsonResponse([
          {
            'routeid': 'TXG500',
            'route_name': '500',
            'route_name_en': 'Five Hundred',
            'pathid': 0,
            'path_name': '去程',
            'path_name_en': 'Outbound',
          },
          {
            'routeid': 'TXG500',
            'route_name': '500',
            'route_name_en': 'Five Hundred',
            'pathid': 1,
            'path_name': '返程',
            'path_name_en': 'Inbound',
          },
        ]),
      ),
    );

    final routes = await repository.searchRoutesFromApi(
      'Five Hundred',
      provider: BusProvider.txg,
    );

    expect(routes.single.routeNameEn, 'Five Hundred');
    expect(routes.single.pathNameEn, 'Inbound / Outbound');
  });

  test('route search APIs exclude partial route ID-only matches', () async {
    final repository = BusRepository(
      client: MockClient(
        (_) async => jsonResponse([
          {
            'routeid': 'TPE41001',
            'route_name': '其他',
            'pathid': 0,
            'path_name': '去程',
          },
          {
            'routeid': 'TPE100',
            'route_name': '藍41',
            'pathid': 0,
            'path_name': '去程',
          },
          {
            'routeid': 'TPE101',
            'route_name': '41',
            'pathid': 0,
            'path_name': '去程',
          },
        ]),
      ),
    );

    for (final search in [
      repository.searchRoutesFromApi('41', provider: BusProvider.tpe),
      repository.searchRoutesAcrossApi('41'),
    ]) {
      final matches = await search;
      expect(matches.map((route) => route.routeName), ['41', '藍41']);
    }
    final exactId = await repository.searchRoutesFromApi(
      'TPE41001',
      provider: BusProvider.tpe,
    );
    expect(exactId.single.routeName, '其他');
  });

  test(
    'search distinguishes display fallback IDs from supplied names',
    () async {
      final repository = BusRepository(
        client: MockClient(
          (_) async => jsonResponse([
            {'routeid': 'TXG41', 'route_name': '  ', 'pathid': 0},
            {'routeid': 'TXG41', 'pathid': 1},
            {'routeid': 'TXG410', 'route_name': 'TXG410'},
            {'routeid': 'TXG1', 'route_name': '藍41'},
            {'routeid': 'TXG2', 'route_name_en': 'Blue 41'},
          ]),
        ),
      );

      for (final search in [
        (String query) =>
            repository.searchRoutesFromApi(query, provider: BusProvider.txg),
        (String query) => repository.searchRoutesAcrossApi(query),
      ]) {
        final partial = await search('41');
        expect(
          partial.map((route) => route.routeId),
          unorderedEquals(['TXG410', 'TXG1', 'TXG2']),
        );
        final results = await search('txg41');
        final exact = results.singleWhere((route) => route.routeId == 'TXG41');
        expect(exact.routeName, 'TXG41');
        expect(routeSummaryMatchesQuery(exact, '41'), isFalse);
      }
    },
  );

  test('local route search excludes partial route ID-only matches', () async {
    final folder = await Directory('${directory.path}/.yabus_backend').create();
    final metadata = await openDatabase(
      '${folder.path}/routes_metadata_v1.sqlite',
    );
    await metadata.execute(
      'CREATE TABLE routes(routeid TEXT, name TEXT, name_en TEXT, path_name TEXT)',
    );
    await metadata.execute(
      'CREATE TABLE paths(routeid TEXT, pathid INTEGER, name TEXT, name_en TEXT)',
    );
    for (final (id, name) in [
      ('TXG41001', '其他'),
      ('TXG100', '藍41'),
      ('TXG101', '41'),
    ]) {
      await metadata.insert('routes', {
        'routeid': id,
        'name': name,
        'name_en': '',
        'path_name': '去程',
      });
      await metadata.insert('paths', {
        'routeid': id,
        'pathid': 0,
        'name': '去程',
        'name_en': '',
      });
    }
    await metadata.close();

    final repository = BusRepository();
    final matches = await repository.searchRoutes(
      '41',
      provider: BusProvider.txg,
    );
    expect(matches.map((route) => route.routeName), ['41', '藍41']);
    final exactId = await repository.searchRoutes(
      'TXG41001',
      provider: BusProvider.txg,
    );
    expect(exactId.single.routeName, '其他');
    final lowercaseId = await repository.searchRoutes(
      'txg41001',
      provider: BusProvider.txg,
    );
    expect(lowercaseId.single.routeName, '其他');
  });

  test(
    'nearby API preserves server failure instead of returning no stops',
    () async {
      final requested = <Uri>[];
      final repository = BusRepository(
        client: MockClient((request) async {
          requested.add(request.url);
          return http.Response('', 503);
        }),
      );

      await expectLater(
        repository.fetchNearbyStops(
          provider: BusProvider.txg,
          latitude: 24.1,
          longitude: 120.65,
          limit: 80,
        ),
        throwsA(isA<HttpException>()),
      );
      final nearby = requested.singleWhere(
        (url) => url.path.endsWith('/stops/nearby'),
      );
      expect(nearby.queryParameters['limit'], '50');
    },
  );

  test('nearby API parses stop, route and path English names', () async {
    final repository = BusRepository(
      client: MockClient(
        (_) async => jsonResponse([
          {
            'routeid': 'TXG500',
            'route_name': '500',
            'route_name_en': 'Five Hundred',
            'pathid': 0,
            'path_name': '往車站',
            'path_name_en': 'To Station',
            'stopid': 'S0',
            'stop_name': '測試站',
            'stop_name_en': 'Test Stop',
            'seq': 1,
            'lat': 24.1,
            'lon': 120.65,
            'distance': 20,
          },
        ]),
      ),
    );

    final nearby = await repository.fetchNearbyStops(
      provider: BusProvider.txg,
      latitude: 24.1,
      longitude: 120.65,
    );

    expect(nearby.single.route.routeNameEn, 'Five Hundred');
    expect(nearby.single.route.pathNameEn, 'To Station');
    expect(nearby.single.stop.stopNameEn, 'Test Stop');
  });

  test('local database supplies the first stage without a stops request', () async {
    final folder = await Directory('${directory.path}/.yabus_backend').create();
    final metadata = await openDatabase(
      '${folder.path}/routes_metadata_v1.sqlite',
    );
    await metadata.execute(
      'CREATE TABLE routes(routeid TEXT, name TEXT, name_en TEXT, path_name TEXT)',
    );
    await metadata.execute(
      'CREATE TABLE paths(routeid TEXT, pathid INTEGER, name TEXT, name_en TEXT)',
    );
    await metadata.insert('routes', {
      'routeid': 'TXG500',
      'name': '500',
      'name_en': 'Five Hundred',
      'path_name': '去程',
    });
    await metadata.insert('paths', {
      'routeid': 'TXG500',
      'pathid': 0,
      'name': '去程',
      'name_en': 'Outbound',
    });
    await metadata.close();
    final city = await openDatabase('${folder.path}/bus_txg_v2.sqlite');
    await city.execute(
      'CREATE TABLE stops(routeid TEXT, pathid INTEGER, stopid TEXT, name TEXT, name_en TEXT, seq INTEGER, lon REAL, lat REAL)',
    );
    await city.insert('stops', {
      'routeid': 'TXG500',
      'pathid': 0,
      'stopid': 'S0',
      'name': '離線站',
      'name_en': 'Offline Stop',
      'seq': 1,
      'lon': 120.65,
      'lat': 24.1,
    });
    await city.close();
    final live = Completer<http.Response>();
    final paths = <String>[];
    final repository = BusRepository(
      client: MockClient((request) async {
        paths.add(request.url.path);
        if (request.url.path.endsWith('/realtime')) return live.future;
        if (request.url.path.endsWith('/routes')) return jsonResponse([]);
        throw StateError('Local stops unexpectedly requested via API');
      }),
    );
    final routeNameMatches = await repository.searchRoutes(
      'Five Hundred',
      provider: BusProvider.txg,
    );
    final pathNameMatches = await repository.searchRoutes(
      'Outbound',
      provider: BusProvider.txg,
    );
    final stopNameMatches = await repository.searchRoutesByStopName(
      'Offline Stop',
      provider: BusProvider.txg,
    );
    expect(routeNameMatches.single.routeNameEn, 'Five Hundred');
    expect(pathNameMatches.single.pathNameEn, 'Outbound');
    expect(stopNameMatches.single.matchedStop.stopNameEn, 'Offline Stop');
    final updates = <RouteDetailUpdate>[];
    final work = watch(repository).forEach(updates.add);
    await until(() => updates.isNotEmpty);
    expect(updates.first.detail.route.routeNameEn, 'Five Hundred');
    expect(updates.first.detail.paths.single.nameEn, 'Outbound');
    expect(updates.first.detail.stopsByPath[0]!.single.stopName, '離線站');
    expect(
      updates.first.detail.stopsByPath[0]!.single.stopNameEn,
      'Offline Stop',
    );
    live.complete(jsonResponse(livePayload('TXG500', 30)));
    await work;
    expect(paths.any((p) => p.endsWith('/stops')), isFalse);
  });
}
