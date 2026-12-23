import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart' show LatLng;

import '../app/bus_app.dart';
import '../core/app_controller.dart';
import '../core/app_lifecycle_gate.dart';
import '../core/app_motion.dart';
import '../core/app_route_observer.dart';
import '../core/app_routes.dart';
import '../core/favorite_live_times.dart';
import '../core/haptic_feedback_service.dart';
import '../core/models.dart';
import '../core/refresh_backoff.dart';
import '../core/route_direction_label.dart';
import '../core/storage_service.dart';
import '../core/user_location.dart';
import '../l10n/app_localizations.dart';
import '../l10n/localized_labels.dart';
import '../widgets/ad_banner_widget.dart';
import '../widgets/app_content_transition.dart';
import '../widgets/approach_map.dart';
import '../widgets/auto_favorited_snack_bar.dart';
import '../widgets/bus_approach.dart';
import '../widgets/bus_map_geometry.dart';
import '../widgets/bus_minutes.dart';
import '../widgets/fill_above.dart';
import '../widgets/nearby_station_picker.dart';
import '../widgets/startup_transition.dart';
import 'bus_map_screen.dart';
import 'favorites_screen.dart';
import 'nearby_screen.dart';
import 'route_detail_navigation.dart';
import 'search_screen.dart';

/// The home screen on phones: the saved stops with live times, so the next bus
/// is there the moment the app opens. Search, nearby stops and the bus map stay
/// one tap away around them.
class HomeFavoritesView extends StatefulWidget {
  const HomeFavoritesView({super.key});

  @override
  State<HomeFavoritesView> createState() => _HomeFavoritesViewState();
}

/// The bus usually taken around this time of day.
typedef _UsualBus = ({FavoriteResolvedItem item, RouteDetailData detail});

class _HomeFavoritesViewState extends State<HomeFavoritesView>
    with WidgetsBindingObserver, RouteAware {
  final _backoff = RefreshBackoff();

  /// Ticks once a second, so times keep running down between two updates.
  final _clock = ValueNotifier<int>(0);
  Timer? _ticker;
  int _secondsToRefresh = 0;

  /// Switched off, times are updated on opening the screen or pulling down.
  bool _autoUpdate = true;
  int _refreshRequest = 0;
  bool _refreshing = false;
  bool _resolveStops = false;

  ModalRoute<dynamic>? _route;
  bool _routeVisible = true;

  bool _preparing = false;
  bool _ready = false;
  Object? _preparationError;
  String? _groupName;
  String _signature = '';
  FavoriteLiveTimes _live = const FavoriteLiveTimes();
  String? _loadedSignature;
  String? _problem;
  DateTime? _updatedAt;

  _UsualBus? _usual;
  Object? _usualKey;
  int _usualRequest = 0;

  /// The favorite on the map: the one that was tapped, or else the first that
  /// has a bus coming. It stays until its bus is gone.
  String? _tappedKey;
  String? _shownKey;

  /// The ways to the stops shown so far, by [_Target.key].
  final _approaches = <String, StopApproach>{};
  _OnMap? _onMap;
  int _approachRequest = 0;

  Position? _me;
  List<LatLng> _nearby = const [];

  /// Whether every shown favorite has been asked about. Until then a missing
  /// time means "loading", not "no bus".
  bool get _hasLoaded => _loadedSignature == _signature;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_lookForMe());
  }

  /// Never asks for the location. That is up to the button.
  Future<void> _lookForMe() async {
    final position = await knownUserPosition();
    if (mounted && position != null) setState(() => _me = position);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (_route != route) {
      if (_route != null) appRouteObserver.unsubscribe(this);
      _route = route;
      if (route != null) appRouteObserver.subscribe(this, route);
      _routeVisible = route?.isCurrent ?? true;
    }
    final controller = AppControllerScope.of(context);
    if (!_ready && !_preparing) unawaited(_prepare());
    _syncFavorites(controller);
    _syncUsualBus(controller);
    _syncTicker();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    // The times on screen are as old as the last visit, and another bus may be
    // the usual one by now.
    _syncUsualBus(AppControllerScope.read(context));
    unawaited(_lookForMe());
    if (_ticker != null) unawaited(_refresh());
  }

  @override
  void didPushNext() {
    _routeVisible = false;
    _syncTicker();
  }

  @override
  void didPopNext() {
    _routeVisible = true;
    _syncTicker();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_route != null) appRouteObserver.unsubscribe(this);
    _ticker?.cancel();
    _clock.dispose();
    super.dispose();
  }

  Future<void> _prepare() async {
    final controller = AppControllerScope.read(context);
    _preparing = true;
    try {
      final storage = StorageService();
      final remembered = await storage.loadHomeFavoriteGroup();
      final autoUpdate = await storage.loadHomeAutoUpdate();
      await controller.ensureFavoritesReady();
      if (!mounted) return;
      setState(() {
        _groupName = remembered;
        _autoUpdate = autoUpdate;
        _ready = true;
        _preparationError = null;
      });
      _syncFavorites(controller);
    } catch (error) {
      if (mounted) setState(() => _preparationError = error);
    } finally {
      _preparing = false;
    }
  }

  static List<String> _groupsWithFavorites(AppController controller) => [
    for (final group in controller.favoriteGroupNames)
      if (controller.favoritesInGroup(group).isNotEmpty) group,
  ];

  /// Loads the shown group again when its contents changed. The order does not
  /// count: sorting favorites needs no new data.
  void _syncFavorites(AppController controller) {
    if (!_ready) return;
    final groups = _groupsWithFavorites(controller);
    if (!groups.contains(_groupName)) _groupName = groups.firstOrNull;
    final group = _groupName;
    final signature = group == null
        ? ''
        : [
            group,
            ...controller
                .favoritesInGroup(group)
                .map((favorite) => jsonEncode(favorite.toJson()))
                .toList()
              ..sort(),
          ].join('|');
    if (signature == _signature) return;
    _signature = signature;
    _resolveStops = true;
    _refreshAfterFrame();
  }

  void _syncUsualBus(AppController controller) {
    final settings = controller.settings;
    final key = (
      settings.enableSmartRecommendations,
      settings.provider,
      controller.databaseReady,
      controller.recommendationRevision,
      DateTime.now().hour,
    );
    if (key == _usualKey) return;
    _usualKey = key;
    unawaited(_loadUsualBus(controller));
  }

  Future<void> _loadUsualBus(AppController controller) async {
    final request = ++_usualRequest;
    bool isCurrent() => mounted && request == _usualRequest;
    _UsualBus? usual;
    if (controller.settings.enableSmartRecommendations) {
      try {
        await controller.ensureProviderDatabaseState(
          controller.settings.provider,
        );
        await controller.ensureRecommendationDataReady();
        if (!isCurrent()) return;
        if (controller.databaseReady &&
            controller.routeUsageProfiles.isNotEmpty) {
          final suggestions = await controller.getSmartRouteSuggestions(
            position: await knownUserPosition(),
            limit: 1,
          );
          usual = suggestions.isEmpty ? null : _usualBusOf(suggestions.first);
        }
      } catch (_) {
        // The list is complete without it.
        return;
      }
    }
    if (!isCurrent() || (usual == null && _usual == null)) return;
    setState(() => _usual = usual);
    _refreshAfterFrame();
  }

  static _UsualBus? _usualBusOf(SmartRouteSuggestion suggestion) {
    final detail = suggestion.detail;
    final stop = suggestion.recommendedStop;
    if (detail == null || stop == null) return null;
    final route = detail.route;
    final path = suggestion.recommendedPath;
    return (
      detail: detail,
      item: FavoriteResolvedItem(
        reference: FavoriteStop(
          provider: suggestion.profile.provider,
          routeKey: suggestion.profile.routeKey,
          pathId: path?.pathId ?? stop.pathId,
          stopId: stop.stopId,
          rawStopId: stop.rawStopId,
          routeId: route.routeId,
          routeName: suggestion.profile.routeName,
          stopName: stop.stopName,
        ),
        route: RouteSummary(
          sourceProvider: route.sourceProvider,
          hashMd5: route.hashMd5,
          routeKey: route.routeKey,
          routeId: route.routeId,
          routeName: route.routeName,
          officialRouteName: route.officialRouteName,
          description: path?.name ?? route.description,
          category: route.category,
          sequence: route.sequence,
          rtrip: route.rtrip,
          usesRouteIdAsName: route.usesRouteIdAsName,
          routeNameEn: route.routeNameEn,
          pathNameEn: path == null ? route.pathNameEn : path.nameEn,
        ),
        stop: stop,
      ),
    );
  }

  /// Asks for new times only while somebody can see them.
  void _syncTicker() {
    final visible = _routeVisible && TickerMode.valuesOf(context).enabled;
    if (visible == (_ticker != null)) return;
    if (!visible) {
      _ticker!.cancel();
      _ticker = null;
      return;
    }
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (appIsInBackground) return;
      _clock.value++;
      if (_refreshing || !_autoUpdate) return;
      _secondsToRefresh--;
      if (_secondsToRefresh <= 0) unawaited(_refresh());
    });
    _refreshAfterFrame();
  }

  void _refreshAfterFrame() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_refresh());
    });
  }

  Future<void> _refresh() async {
    final group = _groupName;
    final usual = _usual;
    // Out of sight, the ticker asks again as soon as the list is back.
    if (!_ready || _ticker == null || (group == null && usual == null)) return;
    final controller = AppControllerScope.read(context);
    final l10n = AppLocalizations.of(context);
    final request = ++_refreshRequest;
    final signature = _signature;
    bool isCurrent() => mounted && request == _refreshRequest;
    _refreshing = true;

    var succeeded = false;
    DateTime? updatedAt;
    String? problem;
    try {
      final result = await loadFavoriteLiveTimes(
        controller,
        group ?? '',
        extra: usual?.item,
        previous: _live,
        resolveStops: _resolveStops,
        isCurrent: isCurrent,
        onStops: (stops) => setState(
          () =>
              _live = FavoriteLiveTimes(stops: stops, stations: _live.stations),
        ),
        onStations: (stations) => setState(
          () =>
              _live = FavoriteLiveTimes(stops: _live.stops, stations: stations),
        ),
      );
      if (result == null) return;
      _resolveStops = false;
      succeeded = result.failedCount == 0;
      if (!result.allFailed) updatedAt = DateTime.now();
      problem = result.allFailed
          ? l10n.favoritesRealtimeUpdateFailed
          : succeeded
          ? null
          : l10n.favoritesPartialUpdateFailed;
    } catch (_) {
      if (!isCurrent()) return;
      problem = l10n.favoritesRealtimeUpdateFailed;
    }
    setState(() {
      _refreshing = false;
      _loadedSignature = signature;
      _problem = problem;
      _updatedAt = updatedAt ?? _updatedAt;
    });
    unawaited(_followBus());
    _secondsToRefresh = _backoff.nextSeconds(
      succeeded: succeeded,
      normalSeconds: controller.settings.busUpdateTime,
      errorSeconds: controller.settings.busErrorUpdateTime,
      retryAfter: controller.repository.realtimeRetryAfter,
    );
  }

  /// What the map needs to know about the favorite with the [key].
  _Target? _targetOf(AppController controller, String? key) {
    if (key == null) return null;
    final usual = _usual?.item;
    if (usual != null && usual.reference.stableKey == key) {
      final live = _resolvedStop(usual.reference) ?? usual;
      return _Target(live.reference.provider, live.route, live.stop);
    }
    final group = _groupName;
    if (group == null) return null;
    for (final favorite in controller.favoritesInGroup(group)) {
      if (favorite.stableKey != key) continue;
      if (favorite is FavoriteStop) {
        final live = _resolvedStop(favorite);
        return live == null
            ? null
            : _Target(favorite.provider, live.route, live.stop);
      }
      if (favorite is FavoriteStation) {
        final next = _live.stations[key]?.nextArrival?.result;
        return next == null
            ? null
            : _Target(favorite.provider, next.route, next.matchedStop);
      }
    }
    return null;
  }

  /// Which favorite is on the map.
  String? _chooseShown(AppController controller) {
    final group = _groupName;
    final keys = [
      ?_usual?.item.reference.stableKey,
      if (group != null)
        for (final favorite in controller.favoritesInGroup(group))
          if (favorite is! FavoriteRoute) favorite.stableKey,
    ];
    if (keys.contains(_tappedKey)) return _tappedKey;
    int? secondsOf(String key) => switch (_targetOf(controller, key)?.stop) {
      final stop? => effectiveStopEtaSeconds(stop),
      null => null,
    };
    final shown = _shownKey;
    if (keys.contains(shown) && secondsOf(shown!) != null) return shown;
    var best = keys.firstOrNull;
    int? soonest;
    for (final key in keys) {
      final seconds = secondsOf(key);
      if (seconds == null || (soonest != null && seconds >= soonest)) continue;
      best = key;
      soonest = seconds;
      // The usual bus comes first, whatever else is on the way.
      if (key == keys.first && _usual != null) break;
    }
    return best;
  }

  /// Finds out where the shown bus is. The times on the screen do not wait for
  /// this, and do without it when it fails.
  Future<void> _followBus() async {
    final controller = AppControllerScope.read(context);
    final shown = _chooseShown(controller);
    if (shown != _shownKey) setState(() => _shownKey = shown);
    final target = _targetOf(controller, shown);
    final request = ++_approachRequest;
    bool isCurrent() => mounted && request == _approachRequest;
    if (target == null) {
      final station = _live.stations[shown];
      final next = _OnMap(
        stop: station == null
            ? null
            : toLatLngIfValid(station.lat, station.lon),
      );
      final last = _onMap;
      if (last == null || last.key != null || last.stop != next.stop) {
        setState(() => _onMap = next);
      }
      return;
    }
    final repository = controller.repository;
    StopApproach? approach;
    ApproachingBus? bus;
    try {
      approach = _approaches[target.key] ??= await StopApproach.load(
        repository,
        provider: target.provider,
        route: target.route,
        stop: target.stop,
      );
      if (!isCurrent()) return;
      // Without a time for it, a bus on the line is somebody else's.
      if (effectiveStopEtaSeconds(target.stop) != null) {
        bus = approach.nextOf(
          await repository.getRouteRealtimeBuses(
            target.route.routeId,
            pathId: target.stop.pathId,
          ),
          vehicleId: target.vehicleId,
        );
      }
    } catch (_) {
      // Keep the bus where it was if only this update is missing.
      if (_onMap?.key == target.key) bus = _onMap?.bus;
    }
    if (!isCurrent()) return;
    setState(
      () => _onMap = _OnMap(
        key: target.key,
        shownKey: shown,
        routeName: target.route.routeName,
        stop: toLatLngIfValid(target.stop.lat, target.stop.lon),
        approach: approach,
        bus: bus,
      ),
    );
  }

  void _show(String key) {
    unawaited(AppHaptics.selectionClick());
    setState(() {
      _tappedKey = key;
      _shownKey = key;
    });
    unawaited(_followBus());
  }

  void _selectGroup(String group) {
    if (group == _groupName) return;
    unawaited(AppHaptics.selectionClick());
    setState(() {
      _groupName = group;
      _tappedKey = null;
    });
    unawaited(StorageService().saveHomeFavoriteGroup(group));
    _syncFavorites(AppControllerScope.read(context));
  }

  void _setAutoUpdate(bool enabled) {
    unawaited(AppHaptics.selectionClick());
    setState(() => _autoUpdate = enabled);
    unawaited(StorageService().saveHomeAutoUpdate(enabled));
    if (enabled) unawaited(_refresh());
  }

  void _push(String name, Widget page) {
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          settings: RouteSettings(name: name),
          builder: (_) => page,
        ),
      ),
    );
  }

  Future<void> _openStop(FavoriteStop favorite, {required bool saved}) async {
    final controller = AppControllerScope.read(context);
    final resolved = _resolvedStop(favorite);
    final usual = _usual;
    final detail = usual != null && usual.item.reference.sameAs(favorite)
        ? usual.detail
        : null;
    final routeName = resolved?.route.routeName ?? favorite.routeName ?? '';
    unawaited(AppHaptics.selectionClick());
    unawaited(() async {
      final autoFavorited = await controller.recordRouteSelection(
        provider: favorite.provider,
        routeKey: favorite.routeKey,
        routeName: routeName,
        favorite: saved ? favorite : null,
        source: saved ? 'favorite' : 'smart_suggestion',
        pathId: favorite.pathId,
        stopId: favorite.stopId,
        stopName: favorite.stopName ?? resolved?.stop.stopName,
      );
      if (mounted && autoFavorited != null) {
        showAutoFavoritedSnackBar(context, controller, autoFavorited);
      }
    }());
    await openRouteDetailPage(
      context,
      routeKey: favorite.routeKey,
      provider: favorite.provider,
      routeIdHint: favorite.routeId ?? resolved?.route.routeId,
      routeNameHint: routeName,
      initialPathId: favorite.pathId,
      initialStopId: favorite.stopId,
      initialDestinationPathId: favorite.destinationPathId,
      initialDestinationStopId: favorite.destinationStopId,
      initialTopologyFuture: detail == null ? null : Future.value(detail),
    );
  }

  Future<void> _openRoute(FavoriteRoute favorite) async {
    unawaited(AppHaptics.selectionClick());
    unawaited(
      AppControllerScope.read(context).recordRouteSelection(
        provider: favorite.provider,
        routeKey: favorite.routeKey,
        routeName: favorite.routeName,
        source: 'favorite_route',
      ),
    );
    await openRouteDetailPage(
      context,
      routeKey: favorite.routeKey,
      provider: favorite.provider,
      routeIdHint: favorite.routeId,
      routeNameHint: favorite.routeName,
      suppressAutoDestinationSelection: true,
    );
  }

  void _openStation(BusProvider provider, String stationId) {
    unawaited(AppHaptics.selectionClick());
    unawaited(
      Navigator.of(context).pushNamed(
        AppRoutes.stationDetailPath(provider: provider, stationId: stationId),
      ),
    );
  }

  FavoriteResolvedItem? _resolvedStop(FavoriteStop favorite) {
    for (final item in _live.stops) {
      if (item.reference.sameAs(favorite)) return item;
    }
    final usual = _usual?.item;
    return usual != null && usual.reference.sameAs(favorite) ? usual : null;
  }

  /// The rows, each with the name of its stop unless the row above has it too.
  List<_RowData> _rows(AppController controller) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final group = _groupName;
    final favorites = group == null
        ? const <FavoriteItem>[]
        : controller.favoritesInGroup(group);
    final usual = _usual?.item.reference;
    // The saved copy knows the destination, which each group has its own of.
    final savedUsual = usual == null
        ? null
        : favorites
              .followedBy(
                controller.favoriteGroupNames.expand(
                  controller.favoritesInGroup,
                ),
              )
              .where((favorite) => favorite.sameAs(usual))
              .firstOrNull;
    return [
      if (usual != null)
        _rowOf(
          l10n,
          locale,
          savedUsual ?? usual,
          isUsual: true,
          saved: savedUsual != null,
        ),
      for (final favorite in favorites)
        if (usual == null || !favorite.sameAs(usual))
          _rowOf(l10n, locale, favorite, isUsual: false, saved: true),
    ];
  }

  _RowData _rowOf(
    AppLocalizations l10n,
    String locale,
    FavoriteItem favorite, {
    required bool isUsual,
    required bool saved,
  }) {
    switch (favorite) {
      case FavoriteStop():
        final resolved = _resolvedStop(favorite);
        final destination = favorite.destinationStopName?.trim() ?? '';
        return _RowData(
          key: favorite.stableKey,
          place:
              resolved?.stop.transitName.stationDisplayForLocale(locale) ??
              favorite.stopName ??
              l10n.stopIdFallback(favorite.stopId),
          name:
              resolved?.route.transitName.displayForLocale(locale) ??
              favorite.routeName ??
              l10n.routeIdFallback(favorite.routeKey),
          // Where the rider gets off says more than where the bus ends.
          towards: destination.isNotEmpty
              ? '→ $destination'
              : resolved == null
              ? ''
              : routeDirectionLabelForLocale(
                  route: resolved.route,
                  pathId: favorite.pathId,
                  locale: locale,
                ),
          stop: resolved?.stop ?? _noTimes,
          isLoading: resolved == null && !_hasLoaded,
          isUsual: isUsual,
          open: () => _openStop(favorite, saved: saved),
        );
      case FavoriteStation():
        final station = _live.stations[favorite.stableKey];
        final arrivals = station == null
            ? const <StationRouteArrival>[]
            : nextStationArrivals(station);
        final next = arrivals.firstOrNull?.result;
        return _RowData(
          key: favorite.stableKey,
          place: favorite.stationName,
          name: next?.route.transitName.displayForLocale(locale) ?? '',
          towards: next == null
              ? _hasLoaded
                    ? l10n.favoriteNoUpcomingArrivals
                    : l10n.favoriteFetchingRealtime
              : routeDirectionLabelForLocale(
                  route: next.route,
                  pathId: next.matchedStop.pathId,
                  locale: locale,
                ),
          stop: next?.matchedStop,
          others: [
            for (final arrival in arrivals.skip(1).take(4))
              (
                name: arrival.result.route.transitName.displayForLocale(locale),
                stop: arrival.result.matchedStop,
              ),
          ],
          open: () => _openStation(favorite.provider, favorite.stationId),
        );
      case FavoriteRoute():
        return _RowData(
          key: favorite.stableKey,
          name: favorite.routeName,
          towards:
              favorite.routeDescription ??
              localizedBusProvider(l10n, favorite.provider),
          open: () => _openRoute(favorite),
          isRoute: true,
        );
      default:
        return _RowData(key: favorite.stableKey, open: () {});
    }
  }

  List<Widget> _buildFavorites(AppController controller) {
    final group = _groupName;
    final theme = Theme.of(context);
    final rows = _rows(controller);
    final groups = _groupsWithFavorites(controller);
    final manage = controller.favoriteGroupNames.isEmpty
        ? null
        : IconButton(
            tooltip: AppLocalizations.of(context).homeManageFavorites,
            onPressed: () => _push(
              AppRoutes.favorites,
              FavoritesScreen(initialGroupName: group),
            ),
            icon: const Icon(Icons.edit_outlined),
          );
    final showSeconds = controller.settings.alwaysShowSeconds;
    Widget place(String name, {Widget? action}) => Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontSize: 21,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
          ?action,
        ],
      ),
    );

    // With only one group there is nothing to choose, and the first stop gets
    // the place of the buttons.
    final hasGroups = groups.length > 1;
    final list = <Widget>[
      if (!hasGroups && manage != null)
        place(
          rows.firstOrNull?.place ??
              AppLocalizations.of(context).favoritesTitle,
          action: manage,
        ),
    ];
    for (final (index, row) in rows.indexed) {
      final above = index == 0 ? null : rows[index - 1].place;
      final isNamed = index == 0 && !hasGroups && manage != null;
      if (row.place != null && row.place != above && !isNamed) {
        list
          ..add(SizedBox(height: index == 0 ? 4 : 18))
          ..add(place(row.place!))
          ..add(const SizedBox(height: 8));
      } else if (index > 0) {
        list.add(const SizedBox(height: 8));
      }
      final isShown = row.key == _shownKey && !row.isRoute;
      list.add(
        StartupEntrance.block(
          2 + index,
          child: _FavoriteRow(
            key: ValueKey('home-favorite-${row.key}'),
            data: row,
            clock: _clock,
            showSeconds: showSeconds,
            isShown: isShown,
            // The last seconds and the last position are never from the same
            // moment, and would contradict each other.
            stopsLeft:
                isShown &&
                    _onMap?.shownKey == row.key &&
                    row.stop != null &&
                    (effectiveStopEtaSeconds(row.stop!) ?? 0) >= 60
                ? _onMap?.bus?.stopsLeft
                : null,
            onTap: isShown || row.isRoute ? row.open : () => _show(row.key),
          ),
        ),
      );
    }
    return [
      if (hasGroups)
        StartupEntrance.block(
          1,
          child: _GroupBar(
            groups: groups,
            selected: group,
            onSelected: _selectGroup,
            action: manage,
          ),
        ),
      AppContentTransition(
        state: group,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: list,
        ),
      ),
      if (group == null) ...[
        if (rows.isNotEmpty) const SizedBox(height: 18),
        StartupEntrance.block(
          2,
          child: _NearbyStarter(
            position: _me,
            onLocated: (position) => setState(() => _me = position),
            onFound: (places) => setState(() => _nearby = places),
            onOpenStation: (station) =>
                _openStation(station.provider, station.stationId),
          ),
        ),
      ],
    ];
  }

  Widget _buildMap(AppController controller) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final settings = controller.settings;
    final onMap = _onMap;
    final isEmpty = _groupName == null && _usual == null;
    final me = _me == null
        ? null
        : toLatLngIfValid(_me!.latitude, _me!.longitude);
    void openMap() => _push('bus_map', const BusMapScreen());
    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Not before it is clear what to show, because a map that jumps from
          // place to place is worse than a moment without one.
          if (_ready && (isEmpty || onMap != null))
            // For screen readers there is the button.
            ExcludeSemantics(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: openMap,
                child: ApproachMap(
                  key: ValueKey(isEmpty),
                  center: LatLng(
                    settings.provider.centerLatitude,
                    settings.provider.centerLongitude,
                  ),
                  approach: onMap?.approach,
                  bus: onMap?.bus,
                  stop: onMap?.stop,
                  routeName: onMap?.routeName ?? '',
                  me: me,
                  places: isEmpty ? _nearby : const [],
                  // Clear of the buttons, and of the number above the bus.
                  padding: isEmpty
                      ? const EdgeInsets.fromLTRB(46, 92, 46, 56)
                      : const EdgeInsets.fromLTRB(46, 132, 52, 112),
                  fade: 84,
                ),
              ),
            ),
          Positioned(
            left: 16,
            right: 16,
            top: 12,
            child: StartupEntrance.block(
              0,
              child: Row(
                children: [
                  Expanded(
                    child: _SearchBar(
                      onTap: () =>
                          _push(AppRoutes.search, const SearchScreen()),
                    ),
                  ),
                  const SizedBox(width: 10),
                  _RoundButton(
                    icon: Icons.near_me_rounded,
                    label: l10n.homeNearbyTitle,
                    onTap: () => _push(AppRoutes.nearby, const NearbyScreen()),
                  ),
                ],
              ),
            ),
          ),
          if (!isEmpty)
            Positioned(
              left: 16,
              bottom: 14,
              child: StartupEntrance.block(1, child: _buildUpdateSwitch()),
            ),
          Positioned(
            right: 16,
            bottom: 30,
            child: StartupEntrance.block(
              1,
              child: _RoundButton(
                icon: Icons.map_rounded,
                label: l10n.homeBusMapShortcut,
                onTap: openMap,
              ),
            ),
          ),
          Positioned(
            right: 16,
            bottom: 8,
            child: Text(
              '© OpenMapTiles © OpenStreetMap',
              textScaler: TextScaler.noScaling,
              style: theme.textTheme.labelSmall?.copyWith(
                fontSize: 9.5,
                height: 1.2,
                color: theme.colorScheme.onSurfaceVariant.withValues(alpha: .8),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Says that times are live, and stops them when tapped.
  Widget _buildUpdateSwitch() {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l10n = AppLocalizations.of(context);
    final failed = _problem != null;
    final isDark = theme.brightness == Brightness.dark;
    return MergeSemantics(
      child: Semantics(
        toggled: _autoUpdate,
        child: Material(
          color: _floating(theme),
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => _setAutoUpdate(!_autoUpdate),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AnimatedContainer(
                      duration: AppMotion.duration(context),
                      width: 9,
                      height: 9,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: !_autoUpdate
                            ? colors.outline
                            : failed
                            ? colors.error
                            : isDark
                            ? const Color(0xFF4ADE80)
                            : const Color(0xFF16924A),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      _autoUpdate
                          ? l10n.homeAutoUpdating
                          : l10n.homeAutoUpdateOff,
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Only when something is wrong, or when the times are not live.
  Widget? _buildNote() {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final updatedAt = _updatedAt;
    // Times stop running down when they get old, so say how old they are.
    final note =
        _problem ??
        (_autoUpdate || updatedAt == null
            ? null
            : l10n.homeLastUpdated(
                MaterialLocalizations.of(context).formatTimeOfDay(
                  TimeOfDay.fromDateTime(updatedAt),
                  alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(
                    context,
                  ),
                ),
              ));
    if (note == null) return null;
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Text(
        note,
        textAlign: TextAlign.center,
        style: theme.textTheme.bodyMedium?.copyWith(
          color: _problem == null
              ? theme.colorScheme.onSurfaceVariant
              : theme.colorScheme.error,
        ),
      ),
    );
  }

  Widget _buildPreparationError(Object error) {
    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Column(
        children: [
          Text(
            localizedFriendlyError(l10n, error),
            textAlign: TextAlign.center,
          ),
          TextButton(
            onPressed: () => unawaited(_prepare()),
            child: Text(l10n.commonRetry),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppControllerScope.of(context);
    final error = _preparationError;
    return MediaQuery.removePadding(
      context: context,
      removeBottom: true,
      child: LayoutBuilder(
        builder: (context, constraints) => RefreshIndicator.adaptive(
          onRefresh: () {
            _resolveStops = true;
            return _refresh();
          },
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            child: FillAbove(
              height: constraints.maxHeight,
              minTop: (constraints.maxHeight * .44).clamp(236.0, 420.0),
              top: _buildMap(controller),
              bottom: Padding(
                padding: const EdgeInsets.fromLTRB(16, 2, 16, 18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (error != null)
                      _buildPreparationError(error)
                    else if (_ready)
                      ..._buildFavorites(controller),
                    ?_buildNote(),
                    const AdBannerWidget(isInline: true),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The ground of what floats on the map.
Color _floating(ThemeData theme) => theme.brightness == Brightness.dark
    ? const Color(0xF21B2A31)
    : const Color(0xF7FFFFFF);

/// A stop that a bus is waited for at.
class _Target {
  _Target(this.provider, this.route, this.stop);

  final BusProvider provider;
  final RouteSummary route;
  final StopInfo stop;

  String get key =>
      '${provider.name}:${route.routeId}:${stop.pathId}:${stop.stopId}';

  /// The bus that the shown time belongs to.
  String? get vehicleId {
    StopEta? next;
    for (final eta in stop.etas) {
      if (eta.sec == null || eta.vehicleId == null) continue;
      if (next == null || eta.sec! < next.sec!) next = eta;
    }
    return next?.vehicleId;
  }
}

/// What the map shows. It stays until everything about the next one is known.
class _OnMap {
  const _OnMap({
    this.key,
    this.shownKey,
    this.routeName = '',
    this.stop,
    this.approach,
    this.bus,
  });

  /// The [_Target.key], unless this is only a stop without a bus.
  final String? key;

  /// The favorite this belongs to.
  final String? shownKey;
  final String routeName;
  final LatLng? stop;
  final StopApproach? approach;
  final ApproachingBus? bus;
}

/// What a row says.
class _RowData {
  const _RowData({
    required this.key,
    required this.open,
    this.place,
    this.name = '',
    this.towards = '',
    this.stop,
    this.isLoading = false,
    this.isUsual = false,
    this.isRoute = false,
    this.others = const [],
  });

  final String key;

  /// The name of the stop, which rows at the same stop share.
  final String? place;
  final String name;
  final String towards;
  final StopInfo? stop;
  final bool isLoading;
  final bool isUsual;

  /// Whether this is a route without a stop, and so without a time.
  final bool isRoute;

  /// The buses after the next one.
  final List<({String name, StopInfo stop})> others;
  final VoidCallback open;
}

const _noTimes = StopInfo(
  routeKey: 0,
  pathId: 0,
  stopId: 0,
  stopName: '',
  sequence: 0,
  lon: 0,
  lat: 0,
);

class _SearchBar extends StatelessWidget {
  const _SearchBar({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Semantics(
      button: true,
      child: Material(
        color: _floating(theme),
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 50),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
              child: Row(
                children: [
                  Icon(Icons.search_rounded, color: colors.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      AppLocalizations.of(context).searchTitle,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The groups as buttons, with the way to sorting and removing at the end.
class _GroupBar extends StatelessWidget {
  const _GroupBar({
    required this.groups,
    required this.selected,
    required this.onSelected,
    this.action,
  });

  final List<String> groups;
  final String? selected;
  final ValueChanged<String> onSelected;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Row(
      children: [
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final (index, group) in groups.indexed) ...[
                  if (index > 0) const SizedBox(width: 8),
                  ChoiceChip(
                    label: Text(group),
                    selected: group == selected,
                    showCheckmark: false,
                    onSelected: (_) => onSelected(group),
                    shape: StadiumBorder(
                      side: BorderSide(
                        color: group == selected
                            ? colors.primary
                            : colors.outlineVariant,
                      ),
                    ),
                    color: WidgetStateProperty.resolveWith(
                      (states) => states.contains(WidgetState.selected)
                          ? colors.primary
                          : theme.cardTheme.color,
                    ),
                    labelStyle: theme.textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: group == selected
                          ? colors.onPrimary
                          : colors.onSurface,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        ?action,
      ],
    );
  }
}

/// One bus: its number, where it goes, and how long it takes.
class _FavoriteRow extends StatelessWidget {
  const _FavoriteRow({
    required this.data,
    required this.clock,
    required this.showSeconds,
    required this.isShown,
    required this.stopsLeft,
    required this.onTap,
    super.key,
  });

  final _RowData data;
  final Listenable clock;
  final bool showSeconds;

  /// Whether this bus is on the map.
  final bool isShown;
  final int? stopsLeft;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final text = theme.textTheme;
    final l10n = AppLocalizations.of(context);
    final stop = data.stop;
    final left = stopsLeft;
    final card = Material(
      color: isShown && theme.brightness == Brightness.dark
          ? Color.alphaBlend(
              colors.primary.withValues(alpha: .13),
              theme.cardTheme.color ?? colors.surface,
            )
          : theme.cardTheme.color ?? colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: isShown
            ? BorderSide(color: colors.primary, width: 2)
            : BorderSide.none,
      ),
      clipBehavior: Clip.antiAlias,
      child: MergeSemantics(
        child: Semantics(
          button: true,
          selected: isShown,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 13, 16, 13),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (data.name.isNotEmpty)
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  data.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: text.headlineSmall?.copyWith(
                                    fontSize: 28,
                                    height: 1.15,
                                    fontWeight: FontWeight.w800,
                                    color: colors.primary,
                                  ),
                                ),
                              ),
                              if (data.isUsual) ...[
                                const SizedBox(width: 9),
                                _UsualTag(label: l10n.homeUsualTag),
                              ],
                            ],
                          ),
                        if (data.towards.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            data.towards,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: text.bodyLarge?.copyWith(
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                        if (left != null && left > 0) ...[
                          const SizedBox(height: 3),
                          Text(
                            l10n.homeStopsLeft(left),
                            style: text.bodyLarge?.copyWith(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              color: colors.primary,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  if (stop != null)
                    ListenableBuilder(
                      listenable: clock,
                      builder: (context, _) => BusMinutes(
                        stop: stop,
                        isLoading: data.isLoading,
                        showSeconds: showSeconds,
                      ),
                    )
                  else if (data.isRoute)
                    Icon(
                      Icons.chevron_right_rounded,
                      color: colors.onSurfaceVariant,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (data.others.isEmpty) return card;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        card,
        const SizedBox(height: 10),
        ListenableBuilder(
          listenable: clock,
          builder: (context, _) => _NextBuses(data.others),
        ),
      ],
    );
  }
}

class _UsualTag extends StatelessWidget {
  const _UsualTag({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        child: Text(
          label,
          style: theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.onPrimaryContainer,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

/// The buses after the next one at a whole stop, side by side.
class _NextBuses extends StatelessWidget {
  const _NextBuses(this.buses);

  final List<({String name, StopInfo stop})> buses;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    // Four of them have no room for large text.
    final fits = MediaQuery.textScalerOf(context).scale(10) > 13 ? 2 : 4;
    return Row(
      children: [
        for (final (index, bus) in buses.take(fits).indexed) ...[
          if (index > 0) const SizedBox(width: 8),
          Expanded(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: theme.cardTheme.color ?? colors.surface,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 6,
                  vertical: 11,
                ),
                child: Column(
                  children: [
                    Text(
                      bus.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: colors.primary,
                      ),
                    ),
                    const SizedBox(height: 3),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: BusMinutes(stop: bus.stop, size: 23),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// A round button that floats on the map.
class _RoundButton extends StatelessWidget {
  const _RoundButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Tooltip(
      message: label,
      child: Material(
        color: _floating(theme),
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox.square(
            dimension: 50,
            child: Icon(icon, color: theme.colorScheme.primary),
          ),
        ),
      ),
    );
  }
}

/// Fills the place of the list while nothing is saved: the stops around the
/// rider with hearts. It asks for the location only when tapped.
class _NearbyStarter extends StatefulWidget {
  const _NearbyStarter({
    required this.position,
    required this.onLocated,
    required this.onFound,
    required this.onOpenStation,
  });

  final Position? position;
  final ValueChanged<Position> onLocated;
  final ValueChanged<List<LatLng>> onFound;
  final void Function(StationPassbyData station) onOpenStation;

  @override
  State<_NearbyStarter> createState() => _NearbyStarterState();
}

class _NearbyStarterState extends State<_NearbyStarter> {
  bool _locating = false;
  Object? _error;

  Future<void> _locate() async {
    setState(() {
      _locating = true;
      _error = null;
    });
    try {
      final position = await resolveUserPosition();
      if (mounted) widget.onLocated(position);
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final position = widget.position;
    final error = _error;
    final blocked = error is LocationFailure && error.deniedForever && !kIsWeb;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            l10n.homeSaveHint,
            style: theme.textTheme.titleLarge?.copyWith(
              fontSize: 21,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        const SizedBox(height: 10),
        if (position != null)
          NearbyStationPicker(
            position: position,
            maxStations: 4,
            onFound: (stations) => widget.onFound([
              for (final station in stations)
                ?toLatLngIfValid(station.lat, station.lon),
            ]),
            onOpen: widget.onOpenStation,
          )
        else ...[
          if (error != null) ...[
            Text(
              localizedFriendlyError(l10n, error),
              style: TextStyle(color: theme.colorScheme.error),
            ),
            const SizedBox(height: 8),
          ],
          FilledButton.icon(
            onPressed: _locating
                ? null
                : blocked
                ? () => unawaited(Geolocator.openAppSettings())
                : _locate,
            style: FilledButton.styleFrom(minimumSize: const Size(0, 54)),
            icon: const Icon(Icons.near_me_rounded),
            label: Text(
              blocked ? l10n.nearbyPermissionSettings : l10n.homeFindNearby,
            ),
          ),
        ],
      ],
    );
  }
}
