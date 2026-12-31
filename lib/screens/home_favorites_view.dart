import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../app/bus_app.dart';
import '../core/app_controller.dart';
import '../core/app_lifecycle_gate.dart';
import '../core/app_route_observer.dart';
import '../core/app_routes.dart';
import '../core/departure_style.dart';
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
import '../widgets/auto_favorited_snack_bar.dart';
import '../widgets/eta_badge.dart';
import '../widgets/nearby_station_picker.dart';
import '../widgets/route_name_badge.dart';
import '../widgets/startup_transition.dart';
import 'bus_map_screen.dart';
import 'favorites_screen.dart';
import 'nearby_screen.dart';
import 'route_detail_navigation.dart';
import 'search_screen.dart';

/// The host resolves the favorite and owns both the clock and tap target.
/// An alternate row cannot request extra routes or observe the group key.
typedef HomeArrivalBuilder =
    Widget Function({
      required String route,
      required String stop,
      required String details,
      required Widget Function(double, DepartureStyle) badge,
      required VoidCallback open,
    });

/// The home screen on phones: the saved stops with live times, so the next bus
/// is there the moment the app opens. Search, nearby stops and the bus map stay
/// one tap away around them.
class HomeFavoritesView extends StatefulWidget {
  const HomeFavoritesView({super.key})
    : style = null,
      limit = null,
      arrival = null;

  /// A native, non-scrolling island for an alternate home layout. Deliberately
  /// excludes the layout notice, suggestions and automatic nearby lookup.
  const HomeFavoritesView.departures({
    required DepartureStyle this.style,
    required int this.limit,
    this.arrival,
    super.key,
  });

  final DepartureStyle? style;
  final int? limit;
  final HomeArrivalBuilder? arrival;

  @override
  State<HomeFavoritesView> createState() => _HomeFavoritesViewState();
}

/// The bus usually taken around this time of day.
typedef _UsualBus = ({FavoriteResolvedItem item, RouteDetailData detail});

class _HomeFavoritesViewState extends State<HomeFavoritesView>
    with WidgetsBindingObserver, RouteAware, AutomaticKeepAliveClientMixin {
  final _backoff = RefreshBackoff();

  // Scrolling the island in and out of view must not restart the network load.
  @override
  bool get wantKeepAlive => widget.style != null;

  // Keep the choice on screen for this visit even after recording that the
  // notice was seen. Live arrival updates mustn't make it disappear.
  late bool _showLayoutNotice =
      AppControllerScope.read(context).settings.homeLayout == null;

  /// Ticks once a second, so times keep running down between two updates.
  final _clock = ValueNotifier<int>(0);
  Timer? _ticker;
  int _secondsToRefresh = 0;
  int _refreshInterval = 0;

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

  /// Whether every shown favorite has been asked about. Until then a missing
  /// time means "loading", not "no bus".
  bool get _hasLoaded => _loadedSignature == _signature;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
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
    if (widget.style != null) return;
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
    _secondsToRefresh = _backoff.nextSeconds(
      succeeded: succeeded,
      normalSeconds: controller.settings.busUpdateTime,
      errorSeconds: controller.settings.busErrorUpdateTime,
      retryAfter: controller.repository.realtimeRetryAfter,
    );
    _refreshInterval = _secondsToRefresh;
  }

  void _selectGroup(String group) {
    if (group == _groupName) return;
    unawaited(AppHaptics.selectionClick());
    setState(() => _groupName = group);
    unawaited(StorageService().saveHomeFavoriteGroup(group));
    _syncFavorites(AppControllerScope.read(context));
  }

  void _setAutoUpdate(bool enabled) {
    unawaited(AppHaptics.selectionClick());
    setState(() => _autoUpdate = enabled);
    unawaited(StorageService().saveHomeAutoUpdate(enabled));
    if (enabled) unawaited(_refresh());
  }

  void _chooseLayout(HomeLayout layout) {
    setState(() => _showLayoutNotice = false);
    unawaited(AppControllerScope.read(context).updateHomeLayout(layout));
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

  /// A page asking for one card wants that card to be the page.
  bool get _hero =>
      widget.limit == 1 && widget.style?.layout == DepartureLayout.cards;

  Widget _buildBadge(
    StopInfo? stop, {
    required bool alwaysShowSeconds,
    double? size,
    DepartureStyle? style,
  }) => ValueListenableBuilder(
    valueListenable: _clock,
    builder: (context, _, _) => EtaBadge(
      stop: stop ?? _noTimes,
      isLoading: stop == null && !_hasLoaded,
      alwaysShowSeconds: alwaysShowSeconds,
      size:
          size ??
          (widget.style == null
              ? _badgeSize(context)
              : packBadgeSize(context, hero: _hero)),
      style: style ?? widget.style,
      refreshFraction: !_autoUpdate || _refreshing || _refreshInterval == 0
          ? null
          : _secondsToRefresh / _refreshInterval,
    ),
  );

  Widget _buildRow(
    AppController controller,
    FavoriteItem favorite, {
    required bool isUsual,
    required bool saved,
  }) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final showSeconds = controller.settings.alwaysShowSeconds;
    final key = ValueKey('home-favorite-${favorite.stableKey}');
    switch (favorite) {
      case FavoriteStop():
        final resolved = _resolvedStop(favorite);
        final destination = favorite.destinationStopName?.trim() ?? '';
        final name =
            resolved?.route.transitName.displayForLocale(locale) ??
            favorite.routeName ??
            l10n.routeIdFallback(favorite.routeKey);
        final stopName =
            resolved?.stop.transitName.stationDisplayForLocale(locale) ??
            favorite.stopName ??
            l10n.stopIdFallback(favorite.stopId);
        final details = [
          if (resolved != null)
            routeDirectionLabelForLocale(
              route: resolved.route,
              pathId: favorite.pathId,
              locale: locale,
            ),
          if (destination.isNotEmpty) l10n.destinationValue(destination),
        ].join(' · ');
        void open() => unawaited(_openStop(favorite, saved: saved));
        final custom = widget.arrival;
        if (custom != null) {
          return KeyedSubtree(
            key: key,
            child: custom(
              route: name,
              stop: stopName,
              details: details,
              badge: (size, style) => _buildBadge(
                resolved?.stop,
                alwaysShowSeconds: showSeconds,
                size: size,
                style: style,
              ),
              open: open,
            ),
          );
        }
        return HomeDepartureRow(
          key: key,
          style: widget.style,
          hero: _hero,
          leading: _buildBadge(resolved?.stop, alwaysShowSeconds: showSeconds),
          name: name,
          suffix: stopName,
          details: details,
          isUsual: isUsual,
          onTap: open,
        );
      case FavoriteStation():
        final arrival = _live.stations[favorite.stableKey]?.nextArrival;
        final route = arrival?.result.route;
        return HomeDepartureRow(
          key: key,
          style: widget.style,
          hero: _hero,
          leading: _buildBadge(
            arrival?.result.matchedStop,
            alwaysShowSeconds: showSeconds,
          ),
          name: favorite.stationName,
          suffix: l10n.favoriteTypeStation,
          details: route != null
              ? [
                  l10n.homeNextBus(route.transitName.displayForLocale(locale)),
                  routeDirectionLabelForLocale(
                    route: route,
                    pathId: arrival!.result.matchedStop.pathId,
                    locale: locale,
                  ),
                ].join(' · ')
              : _hasLoaded
              ? l10n.favoriteNoUpcomingArrivals
              : l10n.favoriteFetchingRealtime,
          onTap: () => _openStation(favorite.provider, favorite.stationId),
        );
      case FavoriteRoute():
        return HomeDepartureRow(
          key: key,
          style: widget.style,
          hero: _hero,
          leading: RouteNameBadge(
            name: favorite.routeName,
            size: _badgeSize(context),
          ),
          name: favorite.routeName,
          details:
              favorite.routeDescription ??
              localizedBusProvider(l10n, favorite.provider),
          onTap: () => _openRoute(favorite),
        );
      default:
        return const SizedBox.shrink();
    }
  }

  List<Widget> _buildFavorites(AppController controller) {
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
    final rows = [
      if (usual != null)
        _buildRow(
          controller,
          savedUsual ?? usual,
          isUsual: true,
          saved: savedUsual != null,
        ),
      for (final favorite in favorites.take(widget.limit ?? favorites.length))
        if (usual == null || !favorite.sameAs(usual))
          _buildRow(controller, favorite, isUsual: false, saved: true),
    ];
    return [
      // Empty groups have no button here, but are still there to be managed.
      if (controller.favoriteGroupNames.isNotEmpty) ...[
        StartupEntrance.block(
          1,
          child: _GroupBar(
            groups: _groupsWithFavorites(controller),
            selected: group,
            onSelected: _selectGroup,
            onRefresh: widget.style == null ? null : _manualRefresh,
            onManage: () => _push(
              AppRoutes.favorites,
              FavoritesScreen(initialGroupName: group),
            ),
          ),
        ),
        const SizedBox(height: 10),
      ],
      AppContentTransition(
        state: group,
        child: switch (widget.style) {
          // Author templates draw their own rows and rules.
          final style? when widget.arrival == null => HomeDepartureGroup(
            style: style,
            children: rows,
          ),
          _ => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (index, row) in rows.indexed) ...[
                if (index > 0) const SizedBox(height: 8),
                StartupEntrance.block(2 + index, child: row),
              ],
            ],
          ),
        },
      ),
      if (group == null && widget.style == null) ...[
        if (rows.isNotEmpty) const SizedBox(height: 16),
        StartupEntrance.block(
          2,
          child: _NearbyStarter(
            onOpenStation: (station) =>
                _openStation(station.provider, station.stationId),
          ),
        ),
      ],
    ];
  }

  Widget _buildUpdateSwitch() {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final quiet = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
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
    return Column(
      children: [
        MergeSemantics(
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: () => _setAutoUpdate(!_autoUpdate),
              borderRadius: BorderRadius.circular(22),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          _autoUpdate
                              ? l10n.homeAutoUpdating
                              : l10n.homeAutoUpdateOff,
                          style: quiet,
                        ),
                      ),
                      const SizedBox(width: 8),
                      // Small, because it belongs to the line of text.
                      SizedBox(
                        height: 22,
                        child: FittedBox(
                          child: Switch(
                            value: _autoUpdate,
                            onChanged: _setAutoUpdate,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        if (note != null)
          Text(
            note,
            textAlign: TextAlign.center,
            style: _problem == null
                ? quiet
                : quiet?.copyWith(color: theme.colorScheme.error),
          ),
      ],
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

  Future<void> _manualRefresh() {
    if (_refreshing) return Future.value();
    _resolveStops = true;
    return _refresh();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final controller = AppControllerScope.of(context);
    final l10n = AppLocalizations.of(context);
    final error = _preparationError;
    if (widget.style != null) {
      if (error != null) return _buildPreparationError(error);
      if (!_ready) return const LinearProgressIndicator();
      if (_groupName == null) {
        return OutlinedButton.icon(
          onPressed: () => _push(AppRoutes.favorites, const FavoritesScreen()),
          icon: const Icon(Icons.favorite_outline_rounded),
          label: Text(l10n.homeSaveStopsTitle),
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [..._buildFavorites(controller), _buildUpdateSwitch()],
      );
    }
    // Side by side while both labels fit.
    final wideShortcuts = MediaQuery.textScalerOf(context).scale(10) <= 14;
    final shortcuts = [
      _Shortcut(
        icon: Icons.near_me_outlined,
        label: l10n.homeNearbyTitle,
        onTap: () => _push(AppRoutes.nearby, const NearbyScreen()),
      ),
      _Shortcut(
        icon: Icons.map_outlined,
        label: l10n.homeBusMapShortcut,
        onTap: () => _push('bus_map', const BusMapScreen()),
      ),
    ];
    return MediaQuery.removePadding(
      context: context,
      removeBottom: true,
      child: RefreshIndicator.adaptive(
        onRefresh: () {
          _resolveStops = true;
          return _refresh();
        },
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          children: [
            StartupEntrance.block(
              0,
              child: _SearchBar(
                onTap: () => _push(AppRoutes.search, const SearchScreen()),
              ),
            ),
            const SizedBox(height: 12),
            if (_showLayoutNotice) ...[
              StartupEntrance.block(
                1,
                child: _HomeLayoutNotice(onSelected: _chooseLayout),
              ),
              const SizedBox(height: 12),
            ],
            if (error != null)
              _buildPreparationError(error)
            else if (_ready)
              ..._buildFavorites(controller),
            const AdBannerWidget(minimumDensity: 2, isInline: true),
            const SizedBox(height: 14),
            StartupEntrance.block(
              5,
              child: wideShortcuts
                  ? Row(
                      children: [
                        Expanded(child: shortcuts.first),
                        const SizedBox(width: 8),
                        Expanded(child: shortcuts.last),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        shortcuts.first,
                        const SizedBox(height: 8),
                        shortcuts.last,
                      ],
                    ),
            ),
            if (_groupName != null) ...[
              const SizedBox(height: 4),
              StartupEntrance.block(5, child: _buildUpdateSwitch()),
            ],
            const AdBannerWidget(isInline: true),
          ],
        ),
      ),
    );
  }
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

/// Shared with the offline sample, so a preview has the real proportions.
double packBadgeSize(BuildContext context, {bool hero = false}) {
  final size = hero ? 104.0 : 60.0;
  return MediaQuery.textScalerOf(context).scale(size).clamp(size, size * 1.3);
}

double _badgeSize(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(46).clamp(50.0, 72.0);

/// A one-time choice, not a startup dialog: someone rushing for a bus can
/// still search immediately or read the times below.
class _HomeLayoutNotice extends StatelessWidget {
  const _HomeLayoutNotice({required this.onSelected});

  final ValueChanged<HomeLayout> onSelected;

  @override
  Widget build(BuildContext context) {
    final controller = AppControllerScope.of(context);
    if (controller.settings.homeLayout == null &&
        ModalRoute.isCurrentOf(context) != false &&
        TickerMode.valuesOf(context).enabled &&
        StartupTransition.timeOf(context) == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted ||
            ModalRoute.isCurrentOf(context) == false ||
            !TickerMode.valuesOf(context).enabled) {
          return;
        }
        controller.markHomeLayoutNoticeShown();
      });
    }

    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text(
                l10n.homeLayoutNoticeTitle,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              l10n.homeLayoutNoticeBody,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 4,
              children: [
                OutlinedButton(
                  onPressed: () => onSelected(HomeLayout.classic),
                  child: Text(l10n.homeLayoutUseClassic),
                ),
                FilledButton(
                  onPressed: () => onSelected(HomeLayout.favorites),
                  child: Text(l10n.homeLayoutKeepNew),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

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
        color: theme.cardTheme.color,
        shape: StadiumBorder(side: BorderSide(color: colors.outlineVariant)),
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

/// The groups as buttons, or a heading when there is nothing to choose, with
/// the way to sorting and removing at the end.
class _GroupBar extends StatelessWidget {
  const _GroupBar({
    required this.groups,
    required this.selected,
    required this.onSelected,
    required this.onManage,
    this.onRefresh,
  });

  final List<String> groups;
  final String? selected;
  final ValueChanged<String> onSelected;
  final VoidCallback onManage;
  final VoidCallback? onRefresh;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l10n = AppLocalizations.of(context);
    return Row(
      children: [
        Expanded(
          child: groups.length < 2
              ? Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Text(
                    l10n.favoritesTitle,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                )
              : SingleChildScrollView(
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
        if (onRefresh != null)
          IconButton(
            tooltip: l10n.commonRefresh,
            onPressed: onRefresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
        IconButton(
          tooltip: l10n.homeManageFavorites,
          onPressed: onManage,
          icon: const Icon(Icons.edit_outlined),
        ),
      ],
    );
  }
}

/// Also used in the offline preview with clearly labelled sample data.
class HomeDepartureRow extends StatelessWidget {
  const HomeDepartureRow({
    required this.leading,
    required this.name,
    required this.details,
    required this.onTap,
    this.suffix,
    this.isUsual = false,
    this.style,
    this.hero = false,
    super.key,
  });

  final Widget leading;
  final String name;

  /// Quieter text behind [name], such as the stop of a route.
  final String? suffix;
  final String details;
  final bool isUsual;
  final DepartureStyle? style;

  /// The only departure on the page, set large enough to read at a distance.
  final bool hero;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final style = this.style;
    if (style != null) return _styled(context, style);
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(
          color: isUsual ? colors.primary : colors.outlineVariant,
        ),
      ),
      child: MergeSemantics(
        child: Semantics(
          button: true,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 10, 14),
              child: Row(
                children: [
                  leading,
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(
                                text: name,
                                style: TextStyle(
                                  color: colors.primary,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              if (suffix != null) TextSpan(text: ' $suffix'),
                            ],
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium,
                        ),
                        if (details.isNotEmpty) ...[
                          const SizedBox(height: 3),
                          Text(
                            details,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (isUsual) ...[
                    const SizedBox(width: 8),
                    _usualTag(context),
                  ],
                  const SizedBox(width: 4),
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
  }

  Widget _usualTag(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: colors.primaryContainer,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Text(
        AppLocalizations.of(context).homeUsualTag,
        style: theme.textTheme.labelMedium?.copyWith(
          color: colors.onPrimaryContainer,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  /// Rows of a UI pack: find the route number, then read the time.
  Widget _styled(BuildContext context, DepartureStyle style) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final cards = style.layout == DepartureLayout.cards;
    final text = theme.textTheme;
    // Station names are too long to be set like a route number.
    final headline = hero ? text.displaySmall : text.titleLarge;
    final title = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: headline?.copyWith(
            color: colors.onSurface,
            fontWeight: FontWeight.w700,
            height: 1.15,
          ),
        ),
        if (suffix case final suffix?)
          Text(
            suffix,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: (hero ? text.titleLarge : text.titleSmall)?.copyWith(
              color: colors.onSurface,
            ),
          ),
        if (details.isNotEmpty)
          Text(
            details,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: (hero ? text.bodyLarge : text.bodySmall)?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
      ],
    );
    // Lines read like a printed timetable, with the time in the margin.
    final leadsWithTime = style.layout == DepartureLayout.lines;
    return Material(
      color: cards ? colors.surface : Colors.transparent,
      shape: cards
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(style.radius),
              side: style.borderWidth == 0
                  ? BorderSide.none
                  : BorderSide(
                      color: colors.outlineVariant,
                      width: style.borderWidth,
                    ),
            )
          : null,
      clipBehavior: cards ? Clip.antiAlias : Clip.none,
      child: MergeSemantics(
        child: Semantics(
          button: true,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: hero
                  ? const EdgeInsets.all(20)
                  : const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                spacing: 14,
                children: [
                  if (leadsWithTime) leading,
                  Expanded(child: title),
                  if (isUsual) _usualTag(context),
                  if (!leadsWithTime) leading,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One surface for a board or a timetable, instead of a card for every row.
class HomeDepartureGroup extends StatelessWidget {
  const HomeDepartureGroup({
    required this.style,
    required this.children,
    super.key,
  });

  final DepartureStyle style;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    if (style.layout == DepartureLayout.cards) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: children,
      );
    }
    final rule = BorderSide(
      color: colors.outlineVariant,
      width: style.borderWidth == 0 ? 1 : style.borderWidth,
    );
    final lines = style.layout == DepartureLayout.lines;
    return Material(
      color: lines ? Colors.transparent : colors.surface,
      shape: lines
          ? Border(top: rule, bottom: rule)
          : RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(style.radius),
              side: style.borderWidth == 0 ? BorderSide.none : rule,
            ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, child) in children.indexed) ...[
            if (index > 0)
              Divider(
                height: rule.width,
                thickness: rule.width,
                indent: lines ? 0 : 16,
                endIndent: lines ? 0 : 16,
                color: rule.color,
              ),
            child,
          ],
        ],
      ),
    );
  }
}

class _Shortcut extends StatelessWidget {
  const _Shortcut({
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
    final colors = theme.colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: colors.outlineVariant),
      ),
      child: Semantics(
        button: true,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: colors.primaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(icon, size: 20, color: colors.onPrimaryContainer),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Fills the place of the list while nothing is saved: the stops around the
/// rider with hearts. It asks for the location only when tapped.
class _NearbyStarter extends StatefulWidget {
  const _NearbyStarter({required this.onOpenStation});

  final void Function(StationPassbyData station) onOpenStation;

  @override
  State<_NearbyStarter> createState() => _NearbyStarterState();
}

class _NearbyStarterState extends State<_NearbyStarter> {
  Position? _position;
  bool _locating = true;
  Object? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_lookQuietly());
  }

  Future<void> _lookQuietly() async {
    final position = await knownUserPosition();
    if (!mounted) return;
    setState(() {
      _position = position;
      _locating = false;
    });
  }

  Future<void> _locate() async {
    setState(() {
      _locating = true;
      _error = null;
    });
    try {
      final position = await resolveUserPosition();
      if (mounted) setState(() => _position = position);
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
    final position = _position;
    final error = _error;
    final blocked = error is LocationFailure && error.deniedForever && !kIsWeb;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l10n.homeSaveStopsTitle,
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          l10n.homeSaveStopsDescription,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 12),
        if (position != null)
          NearbyStationPicker(position: position, onOpen: widget.onOpenStation)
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
