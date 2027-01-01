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

    test('parses a route share as a view of a route, never a trip', () {
      final share = RemotePushAction.fromData({
        'type': 'route_share',
        'share_id': 'rs_abc',
        'link': 'https://busapp.avianjay.sbs/route/tpe/1?routeId=TPE1&pathId=0',
        'expires_at': '4102444800',
        'request_id': 'tr_not_this',
      });
      expect(share, isNotNull);
      expect(share!.isRouteShare, isTrue);
      expect(share.isTripRequest, isFalse);
      expect(share.shareId, 'rs_abc');
      expect(share.requestId, isNull);
      expect(share.location, '/route/tpe/1?routeId=TPE1&pathId=0');
      expect(share.toPayload(), {
        'type': 'route_share',
        'link': '/route/tpe/1?routeId=TPE1&pathId=0',
        'share_id': 'rs_abc',
        'expires_at': '4102444800',
      });
      expect(RemotePushAction.fromData(share.toPayload())?.shareId, 'rs_abc');
      for (final bad in [
        {'type': 'route_share', 'link': '/route/tpe/1'},
        {'type': 'route_share', 'share_id': '../x', 'link': '/route/tpe/1'},
        {
          'type': 'route_share',
          'share_id': 'rs_1',
          'link': 'https://evil.example/route/tpe/1',
        },
        {'type': 'route_share', 'share_id': 'rs_1', 'link': '/settings'},
        {
          'type': 'route_share',
          'share_id': 'rs_1',
          'link': '/route/tpe/1',
          'expires_at': '1',
        },
      ]) {
        expect(RemotePushAction.fromData(bad), isNull, reason: '$bad');
      }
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

  test('rejects expired, malformed and off-origin account push links', () {
    const reminder = {'type': 'arrival_reminder', 'link': '/route/tpe/1'};
    for (final raw in ['1', 'invalid', '-1']) {
      expect(
        RemotePushAction.fromData({...reminder, 'expires_at': raw}),
        isNull,
      );
    }
    for (final link in [
      'https://evil.example/route/tpe/1',
      '//evil.example/route/tpe/1',
      'file:///route/tpe/1',
      'https://busapp.avianjay.sbs:8080/route/tpe/1',
    ]) {
      expect(RemotePushAction.fromData({...reminder, 'link': link}), isNull);
    }
    expect(
      pushExpired({
        'expires_at': '3',
      }, now: DateTime.fromMillisecondsSinceEpoch(3000)),
      isTrue,
    );
    expect(
      pushExpired({}, now: DateTime.fromMillisecondsSinceEpoch(3000)),
      isFalse,
    );
  });

  test('native phones can confirm tracking; browsers cannot', () {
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
      'confirm',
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

    test('registers the FID on the signed-in device', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      expect(
        await RemoteTripService.instance.registerPush(
          ' fcm-1 ',
          installationKey: 'a' * 64,
        ),
        isTrue,
      );
      final request = requests.single;
      expect(request.method, 'PUT');
      expect(request.url.path, '/api/v1/account/devices/current/push');
      expect(request.headers['Authorization'], 'Bearer device-token');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['fid'], 'fcm-1');
      expect(body.containsKey('token'), isFalse);
      expect(body['capabilities'], containsPair('notifications', true));
      expect(body['capabilities'], containsPair('route_share', true));
    });

    test(
      'registers without route shares on a server that predates them',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        RemoteTripService.instance.clientOverride = MockClient((request) async {
          requests.add(request);
          final capabilities =
              (jsonDecode(request.body) as Map)['capabilities'] as Map;
          if (capabilities.containsKey('route_share')) {
            return http.Response(
              jsonEncode({
                'detail': "Unknown capabilities: ['route_share']",
                'code': 'invalid_capabilities',
              }),
              422,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response('{"ok":true}', 200);
        });
        expect(
          await RemoteTripService.instance.registerPush(
            'fcm-1',
            installationKey: 'a' * 64,
          ),
          isTrue,
        );
        expect(requests, hasLength(2));
        final retried = jsonDecode(requests.last.body) as Map<String, dynamic>;
        expect(retried['capabilities'], isNot(contains('route_share')));
        expect(retried['capabilities'], containsPair('notifications', true));

        // Any other rejection is not retried without the capability.
        requests.clear();
        statusCode = 422;
        responseBody = {'detail': 'bad', 'code': 'invalid_push_token'};
        RemoteTripService.instance.clientOverride = MockClient((request) async {
          requests.add(request);
          return http.Response(jsonEncode(responseBody), statusCode);
        });
        expect(
          await RemoteTripService.instance.registerPush(
            'fcm-1',
            installationKey: 'a' * 64,
          ),
          isFalse,
        );
        expect(requests, hasLength(1));
      },
    );

    test(
      'reports an opened route share for this device only by its id',
      () async {
        expect(
          await RemoteTripService.instance.reportRouteShareOpened('rs_1'),
          isTrue,
        );
        expect(requests.single.method, 'POST');
        expect(
          requests.single.url.path,
          '/api/v1/account/route-shares/rs_1/opened',
        );
        expect(requests.single.headers['Authorization'], 'Bearer device-token');
        expect(
          await RemoteTripService.instance.reportRouteShareOpened('../logout'),
          isFalse,
        );
        statusCode = 404;
        expect(
          await RemoteTripService.instance.reportRouteShareOpened('rs_2'),
          isFalse,
        );
        AuthTokenStore.token = null;
        expect(
          await RemoteTripService.instance.reportRouteShareOpened('rs_3'),
          isFalse,
        );
        expect(requests, hasLength(2));
      },
    );

    test(
      'device and Discord controls do not use a stale account or a submitted user id',
      () async {
        responseBody = {
          'devices': [
            {'device_id': '42', 'push_platform': 'ios'},
          ],
          'links': [
            {'client_id': 'discord-bot', 'link_id': '95'},
            {'client_id': 'other'},
          ],
        };
        final service = RemoteTripService.instance;
        final data = await service.integrationDevices();
        expect(data.devices.single['push_platform'], 'ios');
        expect(data.links.single['link_id'], '95');
        AuthTokenStore.token = 'switched';
        expect(
          await service.unlinkDiscord(linkId: '95', login: 'device-token'),
          isFalse,
        );
        expect(
          await service.unlinkDiscord(linkId: '../logout', login: 'switched'),
          isFalse,
        );
        expect(requests, hasLength(2));
        expect(
          await service.unlinkDiscord(linkId: '95', login: 'switched'),
          isTrue,
        );
        expect(requests.last.method, 'DELETE');
        expect(requests.last.url.path, '/api/v1/account/integrations/links/95');
        expect(requests.last.body, isEmpty);
      },
    );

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
