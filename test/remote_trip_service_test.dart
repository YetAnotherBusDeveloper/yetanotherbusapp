import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:taiwanbus_flutter/core/app_routes.dart';
import 'package:taiwanbus_flutter/core/auth_token_store.dart';
import 'package:taiwanbus_flutter/core/remote_trip_service.dart';

void main() {
  group('RemotePushAction.fromData', () {
    test('parses a remote trip request push from BusAPI', () {
      final action = RemotePushAction.fromData({
        'type': 'trip_request',
        'request_id': 'tr_abc',
        'link':
            'https://busapp.avianjay.sbs/route/tpe/355841368?routeId=TPE307&pathId=0&stopId=1001&destinationPathId=0&destinationStopId=1003&tripRequest=tr_abc',
      });
      expect(action, isNotNull);
      expect(action!.isTripRequest, isTrue);
      expect(action.requestId, 'tr_abc');
      expect(
        action.location,
        startsWith('/route/tpe/355841368?routeId=TPE307'),
      );

      // Opened as a plain link, the location is only a route with stops:
      // the request can be started and reported only once BusAPI confirms it
      // (VerifiedRemoteTrip), never from a `tripRequest` in a link.
      final intent = parseAppRoute(action.location);
      expect(intent.kind, AppRouteKind.routeDetail);
      expect(intent.routeKey, 355841368);
      expect(intent.stopId, 1001);
      expect(intent.destinationStopId, 1003);
    });

    test('ignores announcements, foreign links and incomplete requests', () {
      expect(
        RemotePushAction.fromData({
          'type': 'announcement',
          'link': '/route/x/1',
        }),
        isNull,
      );
      expect(
        RemotePushAction.fromData({
          'type': 'arrival_reminder',
          'link': 'https://evil.example/settings',
        }),
        isNull,
      );
      expect(
        RemotePushAction.fromData({
          'type': 'trip_request',
          'link': '/route/tpe/1?routeId=TPE1',
        }),
        isNull,
      );
      final reminder = RemotePushAction.fromData({
        'type': 'arrival_reminder',
        'link': '/route/tpe/1?routeId=TPE1&stopId=5',
      });
      expect(reminder?.isTripRequest, isFalse);
      expect(reminder?.toPayload(), {
        'type': 'arrival_reminder',
        'link': '/route/tpe/1?routeId=TPE1&stopId=5',
      });
    });
  });

  test('RemoteTripRequest.fromJson keeps only open requests', () {
    final json = {
      'request_id': 'tr_1',
      'status': 'delivered',
      'route_name': '307',
      'board_stop': {'stopid': '1001', 'name': '板橋前站'},
      'dest_stop': {'stopid': '1003', 'name': '西門'},
      'app_link': '/route/tpe/355841368?routeId=TPE307&pathId=0',
      'source': 'discord-bot',
    };
    final request = RemoteTripRequest.fromJson(json)!;
    expect(request.routeName, '307');
    expect(request.boardStopName, '板橋前站');
    expect(request.destStopName, '西門');
    expect(request.location, '/route/tpe/355841368?routeId=TPE307&pathId=0');
    expect(RemoteTripRequest.fromJson({...json, 'status': 'expired'}), isNull);
  });

  test('only Android can start tracking from a notification tap', () {
    expect(
      RemoteTripService.tripTrackingCapability(
        isWeb: false,
        platform: TargetPlatform.android,
      ),
      'confirm',
    );
    expect(
      RemoteTripService.tripTrackingCapability(
        isWeb: false,
        platform: TargetPlatform.iOS,
      ),
      'none',
    );
    expect(
      RemoteTripService.tripTrackingCapability(
        isWeb: true,
        platform: TargetPlatform.android,
      ),
      'none',
    );
  });

  group('RemoteTripService HTTP', () {
    final requests = <http.Request>[];
    late int statusCode;
    late Map<String, dynamic> responseBody;

    setUp(() {
      requests.clear();
      statusCode = 200;
      responseBody = {'ok': true};
      AuthTokenStore.token = 'device-token';
      RemoteTripService.instance.clientOverride = MockClient((request) async {
        requests.add(request);
        return http.Response(
          jsonEncode(responseBody),
          statusCode,
          headers: {'content-type': 'application/json'},
        );
      });
    });

    tearDown(() {
      AuthTokenStore.token = null;
      RemoteTripService.instance.clientOverride = null;
      debugDefaultTargetPlatformOverride = null;
    });

    test('native foreground confirmation never fabricates a push', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final service = RemoteTripService.instance;
      expect(await service.registerPush('fcm-1'), isFalse);
      await service.syncForegroundTrips(enabled: true);
      final request = requests.single;
      expect(request.method, 'PUT');
      expect(
        request.url.path,
        '/api/v1/account/devices/current/foreground-trip',
      );
      expect(request.headers['Authorization'], 'Bearer device-token');
      expect(jsonDecode(request.body), {'platform': 'ios', 'enabled': true});
      await service.syncForegroundTrips(enabled: false);
      expect(jsonDecode(requests.last.body), {
        'platform': 'ios',
        'enabled': false,
      });
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await service.syncForegroundTrips(enabled: true);
      expect(jsonDecode(requests.last.body), {
        'platform': 'android',
        'enabled': true,
      });
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      await service.syncForegroundTrips(enabled: true);
      expect(requests, hasLength(3));
    });

    test('older servers still support pending pulls', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final service = RemoteTripService.instance;
      statusCode = 404;
      await service.syncForegroundTrips(enabled: true);
      statusCode = 200;
      responseBody = {
        'requests': [
          {
            'request_id': 'tr_1',
            'status': 'delivered',
            'app_link': '/route/tpe/1?routeId=TPE307',
          },
        ],
      };
      expect((await service.fetchPending()).single.requestId, 'tr_1');
      expect(requests.map((request) => request.method), ['PUT', 'GET']);
    });

    test('registers the push token on the signed-in device', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      expect(await RemoteTripService.instance.registerPush(' fcm-1 '), isTrue);
      final request = requests.single;
      expect(request.method, 'PUT');
      expect(request.url.path, '/api/v1/account/devices/current/push');
      expect(request.headers['Authorization'], 'Bearer device-token');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['token'], 'fcm-1');
      expect(body['capabilities'], containsPair('notifications', true));
    });

    test('does nothing while signed out', () async {
      AuthTokenStore.token = null;
      await RemoteTripService.instance.syncForegroundTrips(enabled: true);
      expect(await RemoteTripService.instance.registerPush('fcm-1'), isFalse);
      expect(await RemoteTripService.instance.fetchPending(), isEmpty);
      expect(requests, isEmpty);
    });

    test('reports status and recognises closed requests', () async {
      expect(
        await RemoteTripService.instance.reportStatus(
          'tr_1',
          'failed',
          reason: 'permission_required',
        ),
        RemoteTripReportResult.accepted,
      );
      expect(
        requests.single.url.path,
        '/api/v1/account/trip-requests/tr_1/status',
      );
      expect(jsonDecode(requests.single.body), {
        'status': 'failed',
        'reason': 'permission_required',
      });

      statusCode = 409;
      responseBody = {'detail': 'closed', 'code': 'trip_request_closed'};
      expect(
        await RemoteTripService.instance.reportStatus('tr_1', 'opened'),
        RemoteTripReportResult.closed,
      );
      expect(jsonDecode(requests.last.body), {'status': 'opened'});

      statusCode = 503;
      responseBody = {'detail': 'down', 'code': 'primary_unavailable'};
      expect(
        await RemoteTripService.instance.reportStatus('tr_1', 'opened'),
        RemoteTripReportResult.failed,
      );
    });

    test('fetches pending requests for this device', () async {
      responseBody = {
        'requests': [
          {
            'request_id': 'tr_2',
            'status': 'delivered',
            'route_name': '307',
            'board_stop': {'name': 'A'},
            'dest_stop': {'name': 'B'},
            'app_link': '/route/tpe/1?routeId=TPE307',
          },
          {'request_id': 'broken'},
        ],
      };
      final pending = await RemoteTripService.instance.fetchPending();
      expect(pending.map((request) => request.requestId), ['tr_2']);
      expect(requests.single.url.path, '/api/v1/account/trip-requests/pending');
    });
  });
}
