import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:taiwanbus_flutter/core/bus_repository.dart';
import 'package:taiwanbus_flutter/core/models.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  test('route topology is available while realtime remains pending', () async {
    final realtimeResponse = Completer<http.Response>();
    var stopRequests = 0;
    var realtimeRequests = 0;
    final client = MockClient((request) {
      if (request.url.path.endsWith('/api/v1/routes/TXG5000/stops')) {
        stopRequests += 1;
        return Future.value(_jsonResponse(_routeStopsPayload));
      }
      if (request.url.path.endsWith('/api/v1/routes/TXG5000/realtime')) {
        realtimeRequests += 1;
        return realtimeResponse.future;
      }
      return Future.value(http.Response('not found', 404));
    });
    final repository = BusRepository(client: client);

    var completeDetailFinished = false;
    final completeDetail = repository
        .getCompleteBusInfo(
          500,
          provider: BusProvider.txg,
          routeIdHint: 'TXG5000',
          routeNameHint: '500',
        )
        .then((detail) {
          completeDetailFinished = true;
          return detail;
        });

    final topology = await repository.getRouteTopology(
      500,
      provider: BusProvider.txg,
      routeIdHint: 'TXG5000',
      routeNameHint: '500',
    );

    expect(topology.route.routeName, '500');
    expect(topology.route.routeNameEn, 'Route 500');
    expect(topology.route.pathNameEn, 'Main Line');
    expect(topology.paths.single.nameEn, 'Main Line');
    expect(topology.stopsByPath[0]!.single.stopName, '測試站');
    expect(topology.stopsByPath[0]!.single.stopNameEn, 'Test Stop');
    expect(topology.hasLiveData, isFalse);
    expect(completeDetailFinished, isFalse);
    expect(stopRequests, 1);
    expect(realtimeRequests, 1);

    final canonicalTopology = await repository.getRouteTopology(
      500,
      provider: BusProvider.txg,
      routeIdHint: 'TXG5000',
    );
    expect(canonicalTopology.route.routeName, '500 官方');

    realtimeResponse.complete(_jsonResponse(_routeRealtimePayload));
    final detail = await completeDetail;

    expect(detail.hasLiveData, isTrue);
    expect(detail.stopsByPath[0]!.single.sec, 45);
    expect(stopRequests, 1);
    expect(detail.realtimeFetch?.source, RealtimeFetchSource.route);
    expect(detail.realtimeFetch?.delivery, RealtimeFetchDelivery.network);

    final cachedDetail = await repository.getCompleteBusInfo(
      500,
      provider: BusProvider.txg,
      routeIdHint: 'TXG5000',
    );
    expect(cachedDetail.realtimeFetch?.delivery, RealtimeFetchDelivery.cache);
    expect(
      cachedDetail.realtimeFetch?.startedAt,
      detail.realtimeFetch?.startedAt,
    );
  });

  test('a route shown from a batch result reports the batch request', () async {
    var routeRealtimeRequests = 0;
    final client = MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/api/v1/routes/TXG5000/stops')) {
        return _jsonResponse(_routeStopsPayload);
      }
      if (path.endsWith('/api/v1/batchroutes/TXG5000/realtime')) {
        return _jsonResponse({
          'routes': {'TXG5000': _routeRealtimePayload},
        });
      }
      if (path.endsWith('/api/v1/routes/TXG5000/realtime')) {
        routeRealtimeRequests += 1;
        return _jsonResponse(_routeRealtimePayload);
      }
      return http.Response('not found', 404);
    });
    final repository = BusRepository(client: client);

    await repository.getBatchLiveStopMaps(['TXG5000']);
    final detail = await repository.getCompleteBusInfo(
      500,
      provider: BusProvider.txg,
      routeIdHint: 'TXG5000',
    );

    expect(routeRealtimeRequests, 0);
    expect(detail.realtimeFetch?.source, RealtimeFetchSource.batch);
    expect(detail.realtimeFetch?.delivery, RealtimeFetchDelivery.cache);
  });

  test('route family lookup outlives the short search cache', () async {
    var searchRequests = 0;
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/api/v1/cities/Taichung/routes')) {
        searchRequests += 1;
        return _jsonResponse([
          {
            'routeid': 'TXG5000',
            'route_name': '500',
            'pathid': 0,
            'path_name': '主線',
          },
          {
            'routeid': 'TXG5002',
            'route_name': '500延',
            'pathid': 0,
            'path_name': '延駛',
          },
        ]);
      }
      return http.Response('not found', 404);
    });
    final repository = BusRepository(client: client);
    const selected = RouteSummary(
      sourceProvider: 'TXG',
      hashMd5: '',
      routeKey: 500,
      routeId: 'TXG5000',
      routeName: '500',
      officialRouteName: '500',
      description: '',
      category: '',
      sequence: 0,
      rtrip: 0,
    );

    final first = await repository.getRouteFamily(
      selected,
      provider: BusProvider.txg,
    );
    await Future<void>.delayed(const Duration(milliseconds: 2100));
    final second = await repository.getRouteFamily(
      selected,
      provider: BusProvider.txg,
    );

    expect(first.map((route) => route.routeId), ['TXG5000', 'TXG5002']);
    expect(second.map((route) => route.routeId), ['TXG5000', 'TXG5002']);
    expect(searchRequests, 1);
  });

  test('failed route family lookups are not cached', () async {
    var searchRequests = 0;
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/api/v1/cities/Taichung/routes')) {
        searchRequests += 1;
        if (searchRequests == 1) {
          return http.Response('unavailable', 503);
        }
        return _jsonResponse([
          {
            'routeid': 'TXG5000',
            'route_name': '500',
            'pathid': 0,
            'path_name': '主線',
          },
        ]);
      }
      return http.Response('not found', 404);
    });
    final repository = BusRepository(client: client);
    const selected = RouteSummary(
      sourceProvider: 'TXG',
      hashMd5: '',
      routeKey: 500,
      routeId: 'TXG5000',
      routeName: '500',
      officialRouteName: '500',
      description: '',
      category: '',
      sequence: 0,
      rtrip: 0,
    );

    await expectLater(
      repository.getRouteFamily(selected, provider: BusProvider.txg),
      throwsA(isA<HttpException>()),
    );
    final family = await repository.getRouteFamily(
      selected,
      provider: BusProvider.txg,
    );

    expect(family.single.routeId, 'TXG5000');
    expect(searchRequests, 2);
  });

  test(
    'actual family enrichment batches variants and tolerates a failed topology',
    () async {
      var singleRealtimeRequests = 0;
      var batchRequests = 0;
      final updatedAt = DateTime.now().toIso8601String();
      Map<String, Object> live(String id, int seconds) => {
        'routeid': id,
        'paths': [
          {
            'pathid': 0,
            'stops': [
              {
                'stopid': 'STOP-1',
                'eta': seconds,
                'updated_at': updatedAt,
                'eta_reference_at': updatedAt,
                'message': '',
                'buses': [],
                'etas': [],
              },
            ],
          },
        ],
      };
      final client = MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/api/v1/cities/Taichung/routes')) {
          return _jsonResponse([
            for (final entry in {
              'TXG5000': '500',
              'TXG5002': '500延',
              'TXG5003': '500跳蛙',
              'TXG5004': '500延跳蛙',
            }.entries)
              {
                'routeid': entry.key,
                'route_name': entry.value,
                'pathid': 0,
                'path_name': '主線',
              },
          ]);
        }
        if (path.contains('/batchroutes/')) {
          batchRequests++;
          expect(
            request.url.pathSegments[3].split(','),
            unorderedEquals(['TXG5002', 'TXG5003', 'TXG5004']),
          );
          return _jsonResponse({
            'routes': {
              'TXG5002': live('TXG5002', 60),
              'TXG5003': live('TXG5003', 90),
            },
          });
        }
        if (path.endsWith('/realtime')) {
          singleRealtimeRequests++;
          expect(path, endsWith('/TXG5000/realtime'));
          return _jsonResponse(live('TXG5000', 120));
        }
        if (path.endsWith('/stops')) {
          if (path.contains('TXG5004')) {
            return http.Response('unavailable', 503);
          }
          return _jsonResponse({
            ..._routeStopsPayload,
            'routeid': request.url.pathSegments[3],
          });
        }
        return http.Response('not found', 404);
      });
      final repository = BusRepository(client: client);
      final selected = await repository.getCompleteBusInfo(
        500,
        provider: BusProvider.txg,
        routeIdHint: 'TXG5000',
        routeNameHint: '500',
      );
      final results = await Future.wait([
        repository.enrichRouteWithFamily(selected, provider: BusProvider.txg),
        repository.enrichRouteWithFamily(selected, provider: BusProvider.txg),
      ]);
      expect(singleRealtimeRequests, 1);
      expect(batchRequests, 1);
      expect(selected.stopsByPath[0]!.single.sec, 120);
      for (final result in results) {
        expect(result.stopsByPath[0]!.single.sec, 60);
        expect(
          result.familyRouteIds,
          unorderedEquals(['TXG5000', 'TXG5002', 'TXG5003']),
        );
      }
    },
  );
}

http.Response _jsonResponse(Object body) {
  return http.Response.bytes(
    utf8.encode(jsonEncode(body)),
    200,
    headers: const {'content-type': 'application/json; charset=utf-8'},
  );
}

const _routeStopsPayload = <String, Object>{
  'routeid': 'TXG5000',
  'name': '500 官方',
  'name_en': 'Route 500',
  'paths': <Object>[
    <String, Object>{
      'pathid': 0,
      'name': '主線',
      'name_en': 'Main Line',
      'stops': <Object>[
        <String, Object>{
          'stopid': 'STOP-1',
          'seq': 1,
          'name': '測試站',
          'name_en': 'Test Stop',
          'lat': 24.1,
          'lon': 120.6,
        },
      ],
    },
  ],
};

const _routeRealtimePayload = <String, Object>{
  'routeid': 'TXG5000',
  'paths': <Object>[
    <String, Object>{
      'pathid': 0,
      'stops': <Object>[
        <String, Object>{
          'stopid': 'STOP-1',
          'eta': 45,
          'message': '',
          'updated_at': '2026-09-18T12:00:00+08:00',
          'buses': <Object>[],
          'etas': <Object>[],
        },
      ],
    },
  ],
};
