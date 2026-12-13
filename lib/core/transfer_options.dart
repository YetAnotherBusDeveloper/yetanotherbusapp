import 'models.dart';

/// Taipei and New Taipei routes share platforms on both sides of the border.
/// This is a nearby lookup, not a nationwide search for a matching name.
List<BusProvider> transferProviders(BusProvider current) => [
  current,
  if (current == BusProvider.tpe) BusProvider.nwt,
  if (current == BusProvider.nwt) BusProvider.tpe,
];

class NearbyTransferStopGroup {
  const NearbyTransferStopGroup({
    required this.stopName,
    required this.distanceMeters,
    required this.routes,
  });

  final String stopName;
  final double distanceMeters;
  final List<NearbyStopResult> routes;

  String get nameKey => _nameKey(stopName);

  bool isAtStop(StopInfo stop) =>
      distanceMeters.round() == 0 && platformKey == _platformKey(stop);

  // Keep expansion state on the right platform when a second city responds.
  String get platformKey => _platformKey(routes.first.stop);
}

String _nameKey(String name) =>
    name.toLowerCase().replaceAll('臺', '台').replaceAll(RegExp(r'\s+'), '');

String _platformKey(StopInfo stop) {
  // Fold the same spelling variants as the related-routes lookup, but
  // retain the coordinates: opposite platforms can have the very same name.
  final name = _nameKey(stop.stopName);
  return '$name:${stop.lat.toStringAsFixed(4)}:${stop.lon.toStringAsFixed(4)}';
}

List<NearbyTransferStopGroup> groupNearbyTransferStops(
  List<NearbyStopResult> results,
) {
  final groups = <String, List<NearbyStopResult>>{};
  for (final result in results) {
    final key = _platformKey(result.stop);
    groups.putIfAbsent(key, () => <NearbyStopResult>[]).add(result);
  }

  final grouped = groups.values.map((routes) {
    routes.sort(
      (left, right) => left.route.routeName.compareTo(right.route.routeName),
    );
    return NearbyTransferStopGroup(
      stopName: routes.first.stop.stopName,
      distanceMeters: routes
          .map((result) => result.distanceMeters)
          .reduce((left, right) => left < right ? left : right),
      routes: List.unmodifiable(routes),
    );
  }).toList();
  grouped.sort(
    (left, right) => left.distanceMeters.compareTo(right.distanceMeters),
  );
  return grouped;
}
