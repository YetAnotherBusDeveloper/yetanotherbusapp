import 'app_controller.dart';
import 'bus_repository.dart';
import 'models.dart';

/// The favorites of one group with their latest arrival times.
class FavoriteLiveTimes {
  const FavoriteLiveTimes({
    this.stops = const [],
    this.stations = const {},
    this.requestCount = 0,
    this.failedCount = 0,
    this.hasLiveData = false,
  });

  final List<FavoriteResolvedItem> stops;

  /// Keyed by [FavoriteItem.stableKey].
  final Map<String, StationPassbyData> stations;
  final int requestCount;
  final int failedCount;
  final bool hasLiveData;

  bool get allFailed => requestCount > 0 && failedCount == requestCount;
}

/// Loads live times for the favorites in [groupName], for the favorites page
/// and the home screen. The home screen may ask for one stop outside the group
/// in the same request: [extra] then comes back among the stops.
///
/// Boarding stops and whole stations load side by side, and [onStops] and
/// [onStations] report each half as soon as it is there. A favorite that
/// cannot be updated keeps the times it has in [previous]. [isCurrent] turning
/// false abandons the load, and null is returned.
Future<FavoriteLiveTimes?> loadFavoriteLiveTimes(
  AppController controller,
  String groupName, {
  FavoriteResolvedItem? extra,
  required FavoriteLiveTimes previous,
  required bool resolveStops,
  required bool Function() isCurrent,
  required void Function(List<FavoriteResolvedItem> stops) onStops,
  required void Function(Map<String, StationPassbyData> stations) onStations,
}) async {
  final stationEntriesFuture = Future.wait(
    controller.favoritesInGroup(groupName).whereType<FavoriteStation>().map((
      favorite,
    ) async {
      try {
        final station = await controller.repository.getStationPassby(
          favorite.stationId,
          provider: favorite.provider,
        );
        return MapEntry(favorite.stableKey, station);
      } catch (_) {
        return MapEntry<String, StationPassbyData?>(favorite.stableKey, null);
      }
    }),
  );
  final stationsFuture = stationEntriesFuture.then((entries) {
    final stations = {
      for (final entry in entries)
        entry.key: ?(entry.value ?? previous.stations[entry.key]),
    };
    if (isCurrent()) onStations(stations);
    return stations;
  });

  final groupItems = resolveStops
      ? await controller.resolveFavoriteGroup(groupName)
      : previous.stops;
  if (!isCurrent()) return null;
  // Keyed, because the previous stops may already hold the extra one.
  final baseItems = {
    for (final item in [...groupItems, ?extra]) item.reference.stableKey: item,
  }.values;

  final uniqueRoutes = <String, FavoriteStop>{};
  final routeSummariesByKey = <String, RouteSummary>{};
  for (final item in baseItems) {
    final routeRequestKey = _routeRequestKey(item.reference);
    uniqueRoutes.putIfAbsent(routeRequestKey, () => item.reference);
    routeSummariesByKey.putIfAbsent(routeRequestKey, () => item.route);
  }

  // --- Batch realtime fetch to avoid 429 ---
  // Collect unique route IDs and fetch all realtime data in a single
  // batch request.  The batch API accepts up to 25 route IDs which
  // matches the account-sync favourite limit.
  final routeIdByRequestKey = <String, String>{};
  for (final entry in uniqueRoutes.entries) {
    final routeId = entry.value.routeId?.trim();
    final routeSummary = routeSummariesByKey[entry.key];
    final effectiveRouteId =
        (routeId?.isNotEmpty == true ? routeId : null) ?? routeSummary?.routeId;
    if (effectiveRouteId != null && effectiveRouteId.isNotEmpty) {
      routeIdByRequestKey[entry.key] = effectiveRouteId;
    }
  }

  var batchLiveMap = const <String, LiveStopMap>{};
  if (routeIdByRequestKey.isNotEmpty) {
    try {
      batchLiveMap = await controller.repository.getBatchLiveStopMaps(
        routeIdByRequestKey.values.toList(),
      );
    } catch (_) {
      // Counted below: every route is missing from the empty map.
    }
  }
  if (!isCurrent()) return null;

  final previousByKey = {
    for (final item in previous.stops) _boardingKey(item.reference): item,
  };
  final stops = baseItems.map((item) {
    final routeId = routeIdByRequestKey[_routeRequestKey(item.reference)];
    final liveMap = routeId == null ? null : batchLiveMap[routeId];
    final payload = liveMap?['${item.stop.pathId}:${item.stop.stopId}'];
    if (payload != null) {
      return _applyLivePayload(item, payload);
    }

    final previousItem = previousByKey[_boardingKey(item.reference)];
    if (previousItem != null && hasRealtimeStopData(previousItem.stop)) {
      return FavoriteResolvedItem(
        reference: item.reference,
        route: item.route,
        stop: previousItem.stop,
      );
    }

    return item;
  }).toList();
  onStops(stops);

  final stations = await stationsFuture;
  if (!isCurrent()) return null;

  final liveRouteCount = routeIdByRequestKey.values
      .where(batchLiveMap.containsKey)
      .toSet()
      .length;
  final stationCount = (await stationEntriesFuture).length;
  return FavoriteLiveTimes(
    stops: stops,
    stations: stations,
    requestCount: uniqueRoutes.length + stationCount,
    failedCount:
        uniqueRoutes.length - liveRouteCount + stationCount - stations.length,
    hasLiveData:
        liveRouteCount > 0 ||
        stations.values.any((station) => station.nextArrival != null),
  );
}

String _boardingKey(FavoriteStop favorite) =>
    '${favorite.provider.name}:${favorite.routeKey}:${favorite.pathId}:${favorite.stopId}';

String _routeRequestKey(FavoriteStop favorite) =>
    '${favorite.provider.name}:${favorite.routeKey}';

FavoriteResolvedItem _applyLivePayload(
  FavoriteResolvedItem item,
  LiveStopPayload payload,
) {
  final stop = item.stop;
  return FavoriteResolvedItem(
    reference: item.reference,
    route: item.route,
    stop: StopInfo(
      routeKey: stop.routeKey,
      pathId: stop.pathId,
      stopId: stop.stopId,
      stopName: stop.stopName,
      sequence: stop.sequence,
      lon: stop.lon,
      lat: stop.lat,
      rawStopId: stop.rawStopId,
      sec: payload.sec,
      msg: payload.msg,
      t: payload.t,
      etaReferenceAt: payload.etaReferenceAt,
      buses: payload.buses,
      etas: payload.etas,
    ),
  );
}
