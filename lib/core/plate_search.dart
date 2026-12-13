import 'bus_map_filter.dart';
import 'http_error_utils.dart';
import 'models.dart';

/// A bus whose last report is older than this is not shown as a live position.
const plateReportStaleAfter = Duration(minutes: 3);

/// Reduces a plate to what identifies it: lower-case letters and digits.
///
/// `KKA-1234`, `kka 1234` and `kka1234` are the same plate to a rider, so case,
/// hyphens, spaces and any other punctuation are ignored on both sides of a
/// comparison. Full-width letters, digits and hyphens (`ＫＫＡ－１２３４`, as a
/// Chinese keyboard types them) are folded to ASCII first, the same way the
/// city map folds route queries.
String normalizePlate(String value) =>
    normalizeRouteQuery(value).replaceAll(RegExp(r'[^a-z0-9]'), '');

/// Whether [cityBus]'s position must not be presented as live: the upstream
/// served the snapshot from cache, the report is old, or it has no time at all.
bool isCityBusReportStale(
  CityBusSnapshot snapshot,
  CityBus cityBus,
  DateTime now,
) {
  if (snapshot.stale) return true;
  // A city snapshot's timestamp can advance on "304 Not Modified". That
  // does not make any individual vehicle's GPS fix newer.
  final reported = cityBus.bus.updatedAt;
  if (reported == null) return true;
  final age = now.difference(reported);
  return age < const Duration(seconds: -15) || age > plateReportStaleAfter;
}

/// What the city map does when opened on a bus found by plate.
enum PlateFocus {
  /// Select the bus and follow it: it is reporting live.
  select,

  /// Centre on where it last reported without selecting it. Selecting starts
  /// the map's motion model, which would draw the bus ahead of any position it
  /// actually reported.
  centerOnly,

  /// The bus is no longer in the snapshot (trip ended, changed route). Stay on
  /// the requested city; never fall back to the rider's own location, which
  /// can switch cities.
  missing,
}

PlateFocus plateFocusFor(
  CityBusSnapshot snapshot,
  CityBus? cityBus,
  DateTime now,
) {
  if (cityBus == null) return PlateFocus.missing;
  return isCityBusReportStale(snapshot, cityBus, now) || _notInService(cityBus)
      ? PlateFocus.centerOnly
      : PlateFocus.select;
}

bool _notInService(CityBus bus) =>
    bus.bus.statusCode == 99 || bus.bus.statusCode == 101;

/// One bus matched by a plate query, with the city snapshot it came from.
class PlateSearchResult {
  const PlateSearchResult({required this.snapshot, required this.cityBus});

  final CityBusSnapshot snapshot;
  final CityBus cityBus;

  BusProvider get provider => snapshot.provider;
  String get plate => cityBus.bus.id;
  String get routeName => snapshot.displayNameFor(cityBus);
  int? get pathId => cityBus.bus.statusCode == 91 || cityBus.bus.pathId == 255
      ? null
      : cityBus.bus.pathId;
  bool get notInService => _notInService(cityBus);
  double get lat => cityBus.bus.lat;
  double get lon => cityBus.bus.lon;

  /// When the vehicle itself last reported, not when the city feed refreshed.
  DateTime? get reportedAt => cityBus.bus.updatedAt;

  /// The route to open in 路線詳情, if the feed could pin one.
  String? get detailRouteId => snapshot.detailRouteIdFor(cityBus);

  /// True when the position must not be presented as live: the upstream served
  /// the snapshot from cache, the report is old, or it carries no time at all.
  bool isStale(DateTime now) => isCityBusReportStale(snapshot, cityBus, now);
}

/// The earliest upcoming stop actually reported for this plate and direction.
/// Never borrow another vehicle's faster ETA or extrapolate from a map marker.
typedef PlateStopEstimate = ({StopInfo stop, DateTime expiresAt});

PlateStopEstimate? nextReportedPlateStop(
  PlateSearchResult result,
  RouteDetailData detail, {
  required DateTime now,
}) {
  final path = result.pathId;
  if (path == null ||
      result.notInService ||
      result.isStale(now) ||
      result.cityBus.routeId != detail.route.routeId ||
      !detail.hasLiveData ||
      detail.familyRouteIds.isNotEmpty) {
    return null;
  }

  final plate = normalizePlate(result.plate);
  if (plate.isEmpty) return null;
  PlateStopEstimate? next;
  int? soonest;
  bool tied = false;
  for (final stop in detail.stopsByPath[path] ?? const <StopInfo>[]) {
    if (stop.pathId != path) continue;
    for (final eta in stop.etas) {
      if (normalizePlate(eta.vehicleId ?? '') != plate ||
          eta.estimated ||
          isBackfillBusSource(eta.source) ||
          eta.msg?.trim().isNotEmpty == true ||
          (eta.routeIds.isNotEmpty &&
              !eta.routeIds.contains(detail.route.routeId))) {
        continue;
      }
      final source = StopRouteObservation(
        routeId: detail.route.routeId,
        updatedAt: eta.updatedAt ?? stop.t,
      ).observedAt(now: now);
      if (source == null || now.difference(source) >= maxRealtimeStopAge) {
        continue;
      }
      final seconds = eta.isArriving
          ? 0
          : effectiveStopEtaSecondsForVehicle(stop, eta.vehicleId, now: now);
      if (seconds == null || (seconds <= 0 && !eta.isArriving)) continue;
      if (seconds == soonest) {
        tied = true;
        continue;
      }
      if (soonest != null && seconds > soonest) continue;
      soonest = seconds;
      tied = false;
      // Expire rather than silently skipping on to the following stop.
      var expiry = source.add(maxRealtimeStopAge);
      final arrival = now.add(Duration(seconds: seconds));
      if (seconds > 0 && arrival.isBefore(expiry)) expiry = arrival;
      next = (stop: stop, expiresAt: expiry);
    }
  }
  return tied ? null : next;
}

/// Buses in [snapshots] whose plate contains [query], best matches first.
///
/// Matching is on [normalizePlate] of both sides, so a partial plate works. An
/// exact plate ranks above a prefix, which ranks above a plain substring; within
/// a rank, live reports come before stale ones and then plates sort
/// alphabetically. An empty query (or one with no letters or digits) matches
/// nothing rather than everything.
List<PlateSearchResult> searchBusesByPlate(
  Iterable<CityBusSnapshot> snapshots,
  String query, {
  DateTime? now,
}) {
  final needle = normalizePlate(query);
  if (needle.isEmpty) {
    return const [];
  }
  final clock = now ?? DateTime.now();
  final ranked = <(int, PlateSearchResult)>[];
  for (final snapshot in snapshots) {
    for (final cityBus in snapshot.buses) {
      final plate = normalizePlate(cityBus.bus.id);
      final index = plate.indexOf(needle);
      if (index < 0) continue;
      final rank = plate == needle ? 0 : (index == 0 ? 1 : 2);
      ranked.add((
        rank,
        PlateSearchResult(snapshot: snapshot, cityBus: cityBus),
      ));
    }
  }
  ranked.sort((a, b) {
    final byRank = a.$1.compareTo(b.$1);
    if (byRank != 0) return byRank;
    final aStale = a.$2.isStale(clock) || a.$2.notInService;
    final bStale = b.$2.isStale(clock) || b.$2.notInService;
    if (aStale != bStale) return aStale ? 1 : -1;
    final byPlate = a.$2.plate.compareTo(b.$2.plate);
    if (byPlate != 0) return byPlate;
    return a.$2.routeName.compareTo(b.$2.routeName);
  });
  return ranked.map((entry) => entry.$2).toList(growable: false);
}

/// Live city snapshots for a plate search, plus the cities that failed.
class PlateSearchIndex {
  const PlateSearchIndex({required this.snapshots, required this.failed});

  final List<CityBusSnapshot> snapshots;
  final List<BusProvider> failed;

  bool get allFailed => snapshots.isEmpty && failed.isNotEmpty;
  bool get partial => snapshots.isNotEmpty && failed.isNotEmpty;

  bool get incomplete => snapshots.any((snapshot) => snapshot.truncated);
}

typedef CitySnapshotLoader =
    Future<CityBusSnapshot> Function(BusProvider provider);

/// Fetches one snapshot per city, a few at a time.
///
/// This is deliberately one request per city (the endpoint behind the 全公車地圖)
/// and never one per route. A city that errors is reported in
/// [PlateSearchIndex.failed] instead of failing the whole search; a city the
/// server has no feed for is skipped.
Future<PlateSearchIndex> loadPlateSearchIndex(
  Iterable<BusProvider> providers,
  CitySnapshotLoader load, {
  int concurrency = 4,
}) async {
  final queue = providers.toSet().toList(growable: false);
  final snapshots = <CityBusSnapshot>[];
  final failed = <BusProvider>[];
  var next = 0;

  Future<void> worker() async {
    while (next < queue.length) {
      final provider = queue[next++];
      try {
        snapshots.add(await load(provider));
      } on CityBusFeedUnavailableException {
        // The server has no bus feed for this city: nothing to search there,
        // which is not a failure the rider can act on.
      } catch (_) {
        failed.add(provider);
      }
    }
  }

  final workers = concurrency < 1 ? 1 : concurrency;
  await Future.wait(List.generate(workers, (_) => worker()));
  // Keep a stable order regardless of which request finished first.
  int order(BusProvider p) => queue.indexOf(p);
  snapshots.sort((a, b) => order(a.provider).compareTo(order(b.provider)));
  failed.sort((a, b) => order(a).compareTo(order(b)));
  return PlateSearchIndex(snapshots: snapshots, failed: failed);
}
