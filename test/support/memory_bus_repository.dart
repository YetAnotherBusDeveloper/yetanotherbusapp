import 'dart:async';

import 'package:taiwanbus_flutter/core/bus_repository.dart';
import 'package:taiwanbus_flutter/core/models.dart';

RouteSummary testRoute(int key, String name, String towards) => RouteSummary(
  routeKey: key,
  routeId: 'TPE$key',
  hashMd5: '',
  routeName: name,
  officialRouteName: name,
  description: towards,
  sourceProvider: 'tpe',
  category: '',
  sequence: 1,
  rtrip: 0,
);

StopInfo testStop(int routeKey, String name, {int stopId = 1, int? sec}) =>
    StopInfo(
      routeKey: routeKey,
      pathId: 0,
      stopId: stopId,
      rawStopId: '$stopId',
      stopName: name,
      sequence: 1,
      lat: 25.042,
      lon: 121.508,
      sec: sec,
    );

/// Answers from memory instead of the network and the downloaded databases.
class MemoryBusRepository extends BusRepository {
  MemoryBusRepository({this.downloaded = true});

  /// Whether the city database counts as downloaded.
  bool downloaded;

  /// The cities that were downloaded, in that order.
  final downloads = <BusProvider>[];

  /// Holds a download back at 40% until this completes.
  Completer<void>? downloadsHeld;

  /// Routes by key, each with the stop a favorite of it points to.
  final routes = <int, (RouteSummary, StopInfo)>{};

  /// Seconds until the next bus of each route.
  final seconds = <int, int>{};

  /// Stations by the raw id of one of their stops.
  final stations = <String, StationPassbyData>{};
  bool offline = false;
  int liveRequests = 0;
  List<List<String>> liveRouteIds = [];

  void addRoute(
    int key,
    String name,
    String towards,
    String stopName, {
    int? sec,
    int stopId = 1,
  }) {
    routes[key] = (
      testRoute(key, name, towards),
      testStop(key, stopName, stopId: stopId),
    );
    if (sec != null) seconds[key] = sec;
  }

  void addStation(
    String id,
    String name, {
    required List<(String route, String towards, int sec)> arrivals,
  }) {
    stations[id] = StationPassbyData(
      provider: BusProvider.tpe,
      stationId: 'station-$id',
      stationName: name,
      lat: 25.042,
      lon: 121.508,
      sides: [
        StationSideData(
          sideId: 'A',
          label: 'A',
          stopUid: id,
          rawStopId: id,
          lat: 25.042,
          lon: 121.508,
          routes: [
            for (final (index, (route, towards, sec)) in arrivals.indexed)
              StationRouteArrival(
                sideLabel: 'A',
                result: StopRouteSearchResult(
                  route: testRoute(900 + index, route, towards),
                  matchedStop: testStop(900 + index, name, sec: sec),
                ),
              ),
          ],
        ),
      ],
    );
  }

  @override
  Future<Map<BusProvider, int?>> checkForUpdates({
    Iterable<BusProvider>? providers,
  }) async => const {};

  @override
  Future<bool> databaseExists(BusProvider provider) async => downloaded;

  @override
  Future<void> downloadDatabase(BusProvider provider) async {
    downloads.add(provider);
    databaseDownloadProgress.value = .4;
    await downloadsHeld?.future;
    databaseDownloadProgress.value = null;
  }

  @override
  Future<bool> routeMetadataDatabaseExists() async => downloaded;

  @override
  Future<RouteSummary?> getRoute(
    int routeKey, {
    required BusProvider provider,
    String? routeIdHint,
    int? preferredPathId,
  }) async => routes[routeKey]?.$1;

  @override
  Future<List<StopInfo>> getStopsByRoute(
    int routeKey, {
    required BusProvider provider,
    String? routeIdHint,
  }) async => [?routes[routeKey]?.$2];

  @override
  Future<RouteDetailData> getCompleteBusInfo(
    int routeKey, {
    required BusProvider provider,
    String? routeIdHint,
    String? routeNameHint,
  }) async {
    final (route, stop) = routes[routeKey]!;
    return RouteDetailData(
      route: route,
      paths: [PathInfo(routeKey: routeKey, pathId: 0, name: route.description)],
      stopsByPath: {
        0: [stop.copyWith(sec: seconds[routeKey])],
      },
      hasLiveData: true,
    );
  }

  @override
  Future<BatchLiveStopMap> getBatchLiveStopMaps(List<String> routeIds) async {
    liveRequests++;
    liveRouteIds.add(routeIds);
    if (offline) throw StateError('offline');
    return {
      for (final MapEntry(:key, value: (route, stop)) in routes.entries)
        if (routeIds.contains(route.routeId) && seconds[key] != null)
          route.routeId: {
            '${stop.pathId}:${stop.stopId}': LiveStopPayload(
              sec: seconds[key],
              msg: null,
              t: null,
              buses: const [],
              etas: const [],
            ),
          },
    };
  }

  @override
  Future<StationPassbyData?> resolveStation(
    String stopId, {
    required BusProvider provider,
  }) async => offline ? throw StateError('offline') : stations[stopId];

  @override
  Future<StationPassbyData?> getStationPassby(
    String stationId, {
    required BusProvider provider,
  }) async => offline
      ? throw StateError('offline')
      : stations.values
            .where((station) => station.stationId == stationId)
            .firstOrNull;

  @override
  Future<List<NearbyStopResult>> fetchNearbyStops({
    required BusProvider provider,
    required double latitude,
    required double longitude,
    double radiusMeters = 500,
    int limit = 20,
  }) async => [
    for (final (index, MapEntry(:key, :value)) in stations.entries.indexed)
      NearbyStopResult(
        route: value.routes.first.result.route,
        stop: testStop(1, value.stationName, stopId: int.parse(key)),
        distanceMeters: 40.0 + 120 * index,
      ),
  ];
}
