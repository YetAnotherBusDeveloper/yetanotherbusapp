import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/core/app_launch_service.dart';
import 'package:taiwanbus_flutter/core/app_routes.dart';
import 'package:taiwanbus_flutter/core/models.dart';

void main() {
  test('web entry paths open the App home without changing native home', () {
    expect(parseAppRoute('/').kind, AppRouteKind.home);
    expect(parseAppRoute('/').location, AppRoutes.home);
    expect(parseAppRoute('/app').kind, AppRouteKind.home);
    expect(parseAppRoute('/app').location, AppRoutes.webHome);
    expect(parseAppRoute('/app/').kind, AppRouteKind.home);
    expect(parseAppRoute('/app/').location, AppRoutes.webHome);
  });

  test('parseAppRoute recognizes feedback route', () {
    final intent = parseAppRoute('/feedback');

    expect(intent.kind, AppRouteKind.feedback);
    expect(intent.location, AppRoutes.feedback);
  });

  test('pack links accept only a single immutable release reference', () {
    final release = 'ab23' * 16;
    final path = AppRoutes.packPath(release);
    const base = 'https://busapp.avianjay.sbs';
    final native = AppLaunchAction.fromMap({
      'target': 'internal_location',
      'location': path,
    });
    for (final link in [path, '$base$path', '#$path', native.location]) {
      final intent = parseAppRoute(link);
      expect(intent.kind, AppRouteKind.uiPacks);
      expect(intent.location, path);
      expect(intent.packRelease, release);
    }
    for (final link in [
      '/ui-packs',
      '/ui-packs?release=unknown',
      '/ui-packs?release=${'a' * 65}',
      '/ui-packs?source=local',
      '$path&apply=true',
      '$path#install',
      '$base$path&release=$release',
      '$base$path&url=external',
    ]) {
      final intent = parseAppRoute(link);
      expect(intent.kind, AppRouteKind.uiPacks);
      expect(intent.packRelease, isNull);
      expect(intent.location, AppRoutes.uiPacks);
    }
    expect(parseAppRoute('https://example.test$path').kind, AppRouteKind.home);
  });

  test('normalize maps feedback aliases to the canonical route', () {
    expect(AppRoutes.normalize('feedback'), AppRoutes.feedback);
    expect(AppRoutes.normalize('feedbacks'), AppRoutes.feedback);
  });

  test('parseAppRoute recognizes announcement detail route', () {
    final intent = parseAppRoute('/announcement/test-announcement');

    expect(intent.kind, AppRouteKind.announcementDetail);
    expect(intent.announcementId, 'test-announcement');
    expect(
      intent.location,
      AppRoutes.normalize(
        AppRoutes.announcementDetailPath('test-announcement'),
      ),
    );
  });

  test('route detail routes preserve routeId for direct opens', () {
    final location = AppRoutes.routeDetailPath(
      provider: BusProvider.tpe,
      routeKey: 123456,
      routeId: 'TPE12345',
      pathId: 1,
      stopId: 2,
    );
    final intent = parseAppRoute(location);

    expect(intent.kind, AppRouteKind.routeDetail);
    expect(intent.provider, BusProvider.tpe);
    expect(intent.routeKey, 123456);
    expect(intent.routeId, 'TPE12345');
    expect(intent.pathId, 1);
    expect(intent.stopId, 2);
  });

  test('bus map routes keep the city they were opened for', () {
    final intent = parseAppRoute('/map?city=nwt');

    expect(intent.kind, AppRouteKind.busMap);
    expect(intent.provider, BusProvider.nwt);
    expect(intent.location, '/map?city=nwt');
  });

  test('bus map accepts the routeid prefix as well as the enum name', () {
    expect(parseAppRoute('/map?city=NWT').provider, BusProvider.nwt);
    expect(parseAppRoute('/map?city=TPE').provider, BusProvider.tpe);
    expect(parseAppRoute('/map?city=inter').provider, BusProvider.inter);
  });

  test('bus map without a usable city falls back to the default', () {
    // Null rather than a guess: the screen then opens the user's own city.
    expect(parseAppRoute('/map').provider, isNull);
    expect(parseAppRoute('/map?city=').provider, isNull);
    expect(parseAppRoute('/map?city=atlantis').provider, isNull);
    expect(parseAppRoute('/map').kind, AppRouteKind.busMap);
  });

  test('bus map aliases resolve to the canonical path', () {
    expect(AppRoutes.normalize('map'), AppRoutes.busMap);
    expect(AppRoutes.normalize('bus_map'), AppRoutes.busMap);
    expect(
      parseAppRoute('https://busapp.avianjay.sbs/map?city=tpe').provider,
      BusProvider.tpe,
    );
  });

  test('busMapPath round-trips through the parser', () {
    for (final provider in [
      BusProvider.tpe,
      BusProvider.txg,
      BusProvider.inter,
    ]) {
      final location = AppRoutes.busMapPath(provider: provider);

      expect(parseAppRoute(location).provider, provider);
    }
    expect(AppRoutes.busMapPath(), AppRoutes.busMap);
  });

  test('normalize accepts supported absolute internal route URLs', () {
    final location = AppRoutes.normalize(
      'https://busapp.avianjay.sbs/route/tpe/123456?routeId=TPE12345',
    );
    final intent = parseAppRoute(location);

    expect(location, '/route/tpe/123456?routeId=TPE12345');
    expect(intent.kind, AppRouteKind.routeDetail);
    expect(intent.routeId, 'TPE12345');
  });

  test('station detail routes preserve provider and station identity', () {
    final location = AppRoutes.stationDetailPath(
      provider: BusProvider.tpe,
      stationId: 'TPE-STATION/01',
    );
    final intent = parseAppRoute(location);

    expect(intent.kind, AppRouteKind.stationDetail);
    expect(intent.provider, BusProvider.tpe);
    expect(intent.stationId, 'TPE-STATION/01');
  });

  test('native station launch payload preserves station identity', () {
    final action = AppLaunchAction.fromMap({
      'target': 'station_detail',
      'provider': 'tpe',
      'stationId': 'TPE-STATION-1',
    });

    expect(action.target, AppLaunchTarget.stationDetail);
    expect(action.provider, BusProvider.tpe);
    expect(action.stationId, 'TPE-STATION-1');
    expect(action.routeKey, isNull);
    expect(action.stopId, isNull);
  });

  test('native route launch payload keeps 64-bit stop ids', () {
    // 高雄 stop ids exceed 32 bits, and the platform channel hands those over
    // as a 64-bit integer. A widget or notification tap has to arrive naming
    // the same stop the route screen's own models hold, or nothing is selected.
    const stopId = 101111144601;
    final action = AppLaunchAction.fromMap({
      'target': 'route_detail',
      'provider': 'khh',
      'routeKey': 100,
      'routeId': 'KHH100',
      'pathId': 0,
      'stopId': stopId,
      'destinationPathId': 0,
      'destinationStopId': stopId + 30,
    });

    expect(action.target, AppLaunchTarget.routeDetail);
    expect(action.provider, BusProvider.khh);
    expect(action.stopId, stopId);
    expect(action.destinationStopId, stopId + 30);
  });
}
