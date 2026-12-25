import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:geolocator/geolocator.dart';

import '../app/bus_app.dart';
import '../app/app_theme.dart';
import '../core/json_theme.dart';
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
import '../widgets/auto_favorited_snack_bar.dart';
import '../widgets/bus_minutes.dart';
import '../widgets/nearby_station_picker.dart';
import '../widgets/startup_transition.dart';
import '../widgets/weather_app_bar_title.dart';
import 'adaptive_settings_presenter.dart';
import 'bus_map_screen.dart';
import 'database_settings_screen.dart';
import 'favorites_screen.dart';
import 'nearby_screen.dart';
import 'route_detail_navigation.dart';
import 'search_screen.dart';
import 'weather_screen.dart';

/// The home screen on phones: the saved stops with live times, so the next bus
/// is there the moment the app opens. Each group is a tab, and the first tab
/// has the usual bus and the stops around.
class HomeFavoritesView extends StatefulWidget {
  const HomeFavoritesView({this.action, super.key});

  /// One more button for the header.
  final Widget? action;

  @override
  State<HomeFavoritesView> createState() => _HomeFavoritesViewState();
}

/// The bus usually taken around this time of day.
typedef _UsualBus = ({FavoriteResolvedItem item, RouteDetailData detail});

class _HomeFavoritesViewState extends State<HomeFavoritesView>
    with WidgetsBindingObserver, RouteAware, TickerProviderStateMixin {
  final _backoff = RefreshBackoff();

  /// Ticks once a second, so times keep running down between two updates.
  final _clock = ValueNotifier<int>(0);

  /// How much of the time until the next update is left, from 1 to 0.
  final _untilRefresh = ValueNotifier<double>(1);
  Timer? _ticker;
  int _ticks = 0;
  int _ticksToRefresh = 0;
  int _ticksBetweenRefreshes = 1;

  /// Switched off, times are updated on opening the screen or pulling down.
  bool _autoUpdate = true;
  int _refreshRequest = 0;
  bool _refreshing = false;

  ModalRoute<dynamic>? _route;
  bool _routeVisible = true;

  bool _preparing = false;
  bool _ready = false;
  Object? _preparationError;

  /// The open group, or null for the first tab.
  String? _group;

  /// The group of the last visit.
  String? _rememberedGroup;
  List<String?> _groups = const [null];
  late TabController _tabs = _newTabs();

  /// The last known times of each tab, by [_keyOf].
  final _live = <String, FavoriteLiveTimes>{};

  /// What each tab contained when its stops were looked up, and when every
  /// one of them had been asked about. Until then a missing time means
  /// "loading", not "no bus".
  final _resolved = <String, String>{};
  final _loaded = <String, String>{};
  String? _problem;
  DateTime? _updatedAt;

  _UsualBus? _usual;
  Object? _usualKey;
  int _usualRequest = 0;

  Position? _me;

  static String _keyOf(String? group) => group ?? '';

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
    _tabs.dispose();
    _clock.dispose();
    _untilRefresh.dispose();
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
      final groups = _groupsWithFavorites(controller);
      setState(() {
        _rememberedGroup = remembered;
        _group = groups.contains(remembered) ? remembered : groups.firstOrNull;
        _autoUpdate = autoUpdate;
        _ready = true;
        _preparationError = null;
        _syncFavorites(controller);
      });
      _syncUsualBus(controller);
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

  TabController _newTabs() {
    final tabs = TabController(
      length: _groups.length,
      initialIndex: math.max(0, _groups.indexOf(_group)),
      vsync: this,
    );
    return tabs..addListener(() => _select(_groups[tabs.index]));
  }

  void _syncFavorites(AppController controller) {
    if (!_ready) return;
    final groups = [null, ..._groupsWithFavorites(controller)];
    if (!listEquals(groups, _groups)) {
      _groups = groups;
      if (!groups.contains(_group)) _group = groups.elementAtOrNull(1);
      _tabs.dispose();
      _tabs = _newTabs();
    }
    if (_resolved[_keyOf(_group)] != _contentsOf(controller, _group)) {
      _refreshAfterFrame();
    }
  }

  /// Changes when a tab needs to be loaded again. The order does not count:
  /// sorting favorites needs no new data.
  String _contentsOf(AppController controller, String? group) => group == null
      ? _usual?.item.reference.stableKey ?? ''
      : (controller
                .favoritesInGroup(group)
                .map((favorite) => jsonEncode(favorite.toJson()))
                .toList()
              ..sort())
            .join('|');

  /// Only the first tab shows it, so nobody else has to wait for it.
  void _syncUsualBus(AppController controller) {
    if (!_ready || _group != null) return;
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
    if (_group == null) _refreshAfterFrame();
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
    // Ten small steps a second look like the rings are running down, without
    // drawing every frame for as long as the screen is open.
    _ticker = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (appIsInBackground) return;
      if (++_ticks % 10 == 0) _clock.value++;
      if (_refreshing || !_autoUpdate) return;
      _ticksToRefresh--;
      if (!AppMotion.isReduced(context)) {
        _untilRefresh.value = (_ticksToRefresh / _ticksBetweenRefreshes).clamp(
          0,
          1,
        );
      }
      if (_ticksToRefresh <= 0) unawaited(_refresh());
    });
    _refreshAfterFrame();
  }

  void _refreshAfterFrame() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_refresh());
    });
  }

  Future<void> _refresh({bool resolveStops = false}) async {
    final group = _group;
    final usual = group == null ? _usual : null;
    // Out of sight, the ticker asks again as soon as the list is back.
    if (!_ready || _ticker == null) return;
    final controller = AppControllerScope.read(context);
    final l10n = AppLocalizations.of(context);
    final request = ++_refreshRequest;
    final key = _keyOf(group);
    final contents = _contentsOf(controller, group);
    bool isCurrent() => mounted && request == _refreshRequest;
    FavoriteLiveTimes live() => _live[key] ?? const FavoriteLiveTimes();
    if (group == null && usual == null) {
      _refreshing = false;
      _resolved[key] = contents;
      _waitForRefresh(controller.settings.busUpdateTime);
      return;
    }
    _refreshing = true;

    var succeeded = false;
    DateTime? updatedAt;
    String? problem;
    try {
      final result = await loadFavoriteLiveTimes(
        controller,
        key,
        extra: usual?.item,
        previous: live(),
        resolveStops: resolveStops || _resolved[key] != contents,
        isCurrent: isCurrent,
        onStops: (stops) => setState(
          () => _live[key] = FavoriteLiveTimes(
            stops: stops,
            stations: live().stations,
          ),
        ),
        onStations: (stations) => setState(
          () => _live[key] = FavoriteLiveTimes(
            stops: live().stops,
            stations: stations,
          ),
        ),
      );
      if (result == null) return;
      _resolved[key] = contents;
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
      _loaded[key] = contents;
      _problem = problem;
      _updatedAt = updatedAt ?? _updatedAt;
    });
    _waitForRefresh(
      _backoff.nextSeconds(
        succeeded: succeeded,
        normalSeconds: controller.settings.busUpdateTime,
        errorSeconds: controller.settings.busErrorUpdateTime,
        retryAfter: controller.repository.realtimeRetryAfter,
      ),
    );
  }

  void _waitForRefresh(int seconds) {
    _ticksToRefresh = _ticksBetweenRefreshes = math.max(1, seconds * 10);
    _untilRefresh.value = 1;
  }

  void _select(String? group) {
    if (group == _group) return;
    unawaited(AppHaptics.selectionClick());
    setState(() {
      _group = group;
      _problem = null;
    });
    // The app opens with saved stops, whatever was looked at last.
    if (group != null) {
      _rememberedGroup = group;
      unawaited(StorageService().saveHomeFavoriteGroup(group));
    }
    _syncUsualBus(AppControllerScope.read(context));
    unawaited(_refresh());
  }

  void _setAutoUpdate(bool enabled) {
    unawaited(AppHaptics.selectionClick());
    setState(() => _autoUpdate = enabled);
    _untilRefresh.value = 1;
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
    final resolved = _resolvedStop(_group, favorite);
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

  FavoriteResolvedItem? _resolvedStop(String? group, FavoriteStop favorite) {
    for (final item in _live[_keyOf(group)]?.stops ?? const []) {
      if (item.reference.sameAs(favorite)) return item;
    }
    final usual = group == null ? _usual?.item : null;
    return usual != null && usual.reference.sameAs(favorite) ? usual : null;
  }

  /// The saved copy of the usual bus knows the destination, which each group
  /// has its own of. The one of the last open group counts first.
  FavoriteStop? _savedCopyOf(AppController controller, FavoriteStop usual) =>
      [?_rememberedGroup, ...controller.favoriteGroupNames]
          .expand(controller.favoritesInGroup)
          .whereType<FavoriteStop>()
          .where((favorite) => favorite.sameAs(usual))
          .firstOrNull;

  List<_RowData> _rows(AppController controller, String? group) {
    if (group != null) {
      return [
        for (final favorite in controller.favoritesInGroup(group))
          _rowOf(controller, group, favorite),
      ];
    }
    final usual = _usual?.item.reference;
    if (usual == null) return const [];
    final saved = _savedCopyOf(controller, usual);
    return [_rowOf(controller, null, saved ?? usual, saved: saved != null)];
  }

  _RowData _rowOf(
    AppController controller,
    String? group,
    FavoriteItem favorite, {
    bool saved = true,
  }) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final hasLoaded = _loaded[_keyOf(group)] == _contentsOf(controller, group);
    switch (favorite) {
      case FavoriteStop():
        final resolved = _resolvedStop(group, favorite);
        final destination = favorite.destinationStopName?.trim() ?? '';
        return _RowData(
          key: favorite.stableKey,
          title:
              resolved?.stop.transitName.stationDisplayForLocale(locale) ??
              favorite.stopName ??
              l10n.stopIdFallback(favorite.stopId),
          route:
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
          isLoading: resolved == null && !hasLoaded,
          open: () => _openStop(favorite, saved: saved),
        );
      case FavoriteStation():
        final station = _live[_keyOf(group)]?.stations[favorite.stableKey];
        final next = station == null
            ? null
            : nextStationArrivals(station).firstOrNull?.result;
        return _RowData(
          key: favorite.stableKey,
          title: favorite.stationName,
          route: next?.route.transitName.displayForLocale(locale) ?? '',
          towards: next == null
              ? hasLoaded
                    ? l10n.favoriteNoUpcomingArrivals
                    : l10n.favoriteFetchingRealtime
              : routeDirectionLabelForLocale(
                  route: next.route,
                  pathId: next.matchedStop.pathId,
                  locale: locale,
                ),
          stop: next?.matchedStop ?? _noTimes,
          isLoading: station == null && !hasLoaded,
          open: () => _openStation(favorite.provider, favorite.stationId),
        );
      case FavoriteRoute():
        return _RowData(
          key: favorite.stableKey,
          title: favorite.routeName,
          towards:
              favorite.routeDescription ??
              localizedBusProvider(l10n, favorite.provider),
          open: () => _openRoute(favorite),
        );
      default:
        return _RowData(key: favorite.stableKey, title: '', open: () {});
    }
  }

  void _openMenu() {
    final l10n = AppLocalizations.of(context);
    unawaited(
      showModalBottomSheet<void>(
        context: context,
        useRootNavigator: true,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (sheet) {
          final controller = AppControllerScope.of(sheet);
          final theme = Theme.of(sheet);
          Widget item(
            IconData icon,
            String label,
            VoidCallback open, {
            bool isNew = false,
          }) => ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 26),
            minTileHeight: 60,
            leading: Badge(
              isLabelVisible: isNew,
              child: Icon(icon, size: 27, color: theme.colorScheme.primary),
            ),
            title: Text(
              label,
              style: theme.textTheme.titleMedium?.copyWith(
                fontSize: 19,
                fontWeight: FontWeight.w700,
              ),
            ),
            onTap: () {
              Navigator.of(sheet).pop();
              open();
            },
          );
          return SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  item(
                    Icons.near_me_rounded,
                    l10n.homeNearbyTitle,
                    () => _push(AppRoutes.nearby, const NearbyScreen()),
                  ),
                  item(
                    Icons.map_rounded,
                    l10n.homeBusMapShortcut,
                    () => _push('bus_map', const BusMapScreen()),
                  ),
                  item(
                    Icons.campaign_rounded,
                    l10n.announcementsTitle,
                    () => unawaited(
                      Navigator.of(context).pushNamed(AppRoutes.announcements),
                    ),
                    isNew: controller.hasUnreadAnnouncements,
                  ),
                  if (!kIsWeb)
                    item(
                      Icons.download_for_offline_rounded,
                      l10n.databaseDownloadsTitle,
                      () => _push(
                        AppRoutes.databaseSettings,
                        const DatabaseSettingsScreen(),
                      ),
                      isNew: controller.hasPendingDatabaseUpdates,
                    ),
                  item(
                    Icons.settings_rounded,
                    l10n.commonSettings,
                    () => unawaited(openAdaptiveSettingsScreen(context)),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildHeader(AppController controller) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final hasNews =
        controller.hasUnreadAnnouncements ||
        !kIsWeb && controller.hasPendingDatabaseUpdates;
    final ground = homeHeaderColors(
      theme,
      isAmoled: controller.settings.useAmoledDark,
    );
    final ink = homeHeaderInk(theme, ground);
    final hasLightInk = readableOn(ink) != Colors.white;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      // The clock is on the colour of the header in both themes.
      value:
          (theme.appBarTheme.systemOverlayStyle ?? SystemUiOverlayStyle.light)
              .copyWith(
                statusBarColor: Colors.transparent,
                statusBarIconBrightness: hasLightInk
                    ? Brightness.light
                    : Brightness.dark,
                statusBarBrightness: hasLightInk
                    ? Brightness.dark
                    : Brightness.light,
              ),
      child: Stack(
        children: [
          Positioned.fill(
            child: StartupEntrance.header(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: ground.length == 1
                        ? [ground.first, ground.first]
                        : ground,
                  ),
                ),
              ),
            ),
          ),
          IconTheme.merge(
            data: IconThemeData(color: ink),
            child: SafeArea(
              bottom: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  StartupEntrance.block(
                    0,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(6, 8, 6, 0),
                      child: Row(
                        children: [
                          IconButton(
                            tooltip: l10n.homeMenu,
                            color: ink,
                            iconSize: 28,
                            onPressed: _openMenu,
                            icon: Badge(
                              isLabelVisible: hasNews,
                              child: const Icon(Icons.menu_rounded),
                            ),
                          ),
                          const SizedBox(width: 4),
                          Expanded(
                            child: _SearchBar(
                              ink: ink,
                              onTap: () =>
                                  _push(AppRoutes.search, const SearchScreen()),
                            ),
                          ),
                          const SizedBox(width: 4),
                          ?widget.action,
                          _buildMore(ink),
                        ],
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 16, 18, 4),
                    child: DefaultTextStyle.merge(
                      style: TextStyle(color: ink),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: WeatherAppBarTitle(
                          title: 'YABus',
                          titleWidth: _wordmark.width,
                          titleWidget: StartupWordmark(
                            size: _wordmark,
                            color: ink,
                          ),
                          // It already knows the place; pass that on so the
                          // page loads at once.
                          onTap: (latitude, longitude) => unawaited(
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => WeatherScreen(
                                  latitude: latitude,
                                  longitude: longitude,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  StartupEntrance.block(1, child: _buildTabs(ink)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  static const _wordmark = Size(150, 33);

  Widget _buildTabs(Color ink) {
    final style = Theme.of(
      context,
    ).textTheme.titleMedium?.copyWith(fontSize: 19);
    return TabBar(
      controller: _tabs,
      isScrollable: true,
      tabAlignment: TabAlignment.center,
      dividerHeight: 0,
      labelPadding: const EdgeInsets.symmetric(horizontal: 18),
      labelColor: ink,
      labelStyle: style?.copyWith(fontWeight: FontWeight.w800),
      unselectedLabelColor: ink.withValues(alpha: .72),
      unselectedLabelStyle: style?.copyWith(fontWeight: FontWeight.w600),
      indicatorSize: TabBarIndicatorSize.label,
      indicator: UnderlineTabIndicator(
        borderSide: BorderSide(color: ink, width: 3.5),
        borderRadius: const BorderRadius.all(Radius.circular(2)),
      ),
      splashBorderRadius: BorderRadius.circular(12),
      tabs: [
        for (final group in _groups)
          Tab(
            height: 46,
            text: group ?? AppLocalizations.of(context).homeRecommendedTab,
          ),
      ],
    );
  }

  Widget _buildMore(Color ink) {
    final l10n = AppLocalizations.of(context);
    return PopupMenuButton<VoidCallback>(
      tooltip: l10n.homeMore,
      iconColor: ink,
      iconSize: 28,
      icon: const Icon(Icons.more_horiz_rounded),
      position: PopupMenuPosition.under,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      onSelected: (action) => action(),
      itemBuilder: (_) => [
        CheckedPopupMenuItem(
          value: () => _setAutoUpdate(!_autoUpdate),
          checked: _autoUpdate,
          child: Text(l10n.homeAutoUpdate),
        ),
        PopupMenuItem(
          value: () => _push(
            AppRoutes.favorites,
            FavoritesScreen(initialGroupName: _group),
          ),
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.edit_outlined),
            title: Text(l10n.homeManageFavorites),
          ),
        ),
      ],
    );
  }

  Widget _buildPage(AppController controller, String? group) {
    final rows = _rows(controller, group);
    final showSeconds = controller.settings.alwaysShowSeconds;
    final showsNearby = group == null;
    return RefreshIndicator.adaptive(
      onRefresh: () => _refresh(resolveStops: true),
      child: ListView(
        key: PageStorageKey('home-page-${_keyOf(group)}'),
        physics: const AlwaysScrollableScrollPhysics(),
        // The bottom bar floats on the list.
        padding: EdgeInsets.only(
          bottom: MediaQuery.paddingOf(context).bottom + 12,
        ),
        children: [
          for (final (index, row) in rows.indexed)
            StartupEntrance.block(
              2 + index,
              child: _BusRow(
                key: ValueKey('home-favorite-${row.key}'),
                data: row,
                clock: _clock,
                untilRefresh: _untilRefresh,
                showSeconds: showSeconds,
              ),
            ),
          if (showsNearby)
            StartupEntrance.block(
              2 + rows.length,
              child: _Nearby(
                hint: _groups.length == 1,
                position: _me,
                onLocated: (position) => setState(() => _me = position),
                onOpenStation: (station) =>
                    _openStation(station.provider, station.stationId),
              ),
            ),
          if (group == _group) ?_buildNote(hasTimes: rows.isNotEmpty),
          const AdBannerWidget(isInline: true),
        ],
      ),
    );
  }

  /// Only when something is wrong, or when the times are not live.
  Widget? _buildNote({required bool hasTimes}) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final updatedAt = _updatedAt;
    // Times stop running down when they get old, so say how old they are.
    final note =
        _problem ??
        (_autoUpdate || updatedAt == null || !hasTimes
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
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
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
      padding: const EdgeInsets.all(24),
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildHeader(controller),
        Expanded(
          child: MediaQuery.removePadding(
            context: context,
            removeTop: true,
            child: error != null
                ? _buildPreparationError(error)
                : !_ready
                ? const SizedBox.shrink()
                : TabBarView(
                    controller: _tabs,
                    children: [
                      for (final group in _groups)
                        _KeptPage(
                          key: ValueKey(group),
                          isOpen: group == _group,
                          child: Builder(
                            builder: (_) => _buildPage(controller, group),
                          ),
                        ),
                    ],
                  ),
          ),
        ),
      ],
    );
  }
}

/// The top of the front page with made-up buses, in the theme around it.
class HomeLookPreview extends StatelessWidget {
  const HomeLookPreview({this.isLow = false, super.key});

  /// Whether there is only room for the most important parts.
  final bool isLow;

  static StopInfo _in(int seconds) => StopInfo(
    routeKey: 0,
    pathId: 0,
    stopId: 0,
    stopName: '',
    sequence: 0,
    lon: 0,
    lat: 0,
    sec: seconds,
  );

  @override
  Widget build(BuildContext context) {
    // It is drawn at this size and then made to fit.
    final size = isLow ? const Size(470, 200) : const Size(340, 400);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final ground = homeHeaderColors(
      theme,
      isAmoled: theme.scaffoldBackgroundColor == Colors.black,
    );
    final ink = homeHeaderInk(theme, ground);
    final isDocked = theme.look.bar == HomeBarStyle.docked;
    const always = AlwaysStoppedAnimation<double>(.7);
    final untilRefresh = ValueNotifier(always.value);
    Widget row(String route, String towards, String title, int seconds) =>
        _BusRow(
          data: _RowData(
            key: route,
            route: route,
            towards: towards,
            title: title,
            stop: _in(seconds),
            open: () {},
          ),
          clock: always,
          untilRefresh: untilRefresh,
          showSeconds: false,
        );
    return ExcludeSemantics(
      child: IgnorePointer(
        child: FittedBox(
          fit: BoxFit.cover,
          alignment: Alignment.topCenter,
          clipBehavior: Clip.hardEdge,
          child: SizedBox.fromSize(
            size: size,
            child: MediaQuery(
              // The same picture for everyone, whatever their text size is.
              data: MediaQueryData(size: size),
              child: Material(
                color: theme.scaffoldBackgroundColor,
                child: Stack(
                  children: [
                    ListView(
                      padding: EdgeInsets.zero,
                      physics: const NeverScrollableScrollPhysics(),
                      children: [
                        DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: ground.length == 1
                                  ? [ground.first, ground.first]
                                  : ground,
                            ),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (!isLow) ...[
                                  _SearchBar(ink: ink, onTap: () {}),
                                  const SizedBox(height: 14),
                                ],
                                SvgPicture.asset(
                                  'assets/branding/YABus-black.svg',
                                  width: 132,
                                  height: 29,
                                  colorFilter: ColorFilter.mode(
                                    ink,
                                    BlendMode.srcIn,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        row('307', '往 撫遠街', '捷運西門站', 40),
                        row('234', '往 板橋', '臺北車站', 150),
                        if (!isLow) row('669', '往 臺大醫院', '國父紀念館', 540),
                      ],
                    ),
                    if (!isLow)
                      Align(
                        alignment: Alignment.bottomCenter,
                        child: Container(
                          height: 54,
                          margin: isDocked
                              ? EdgeInsets.zero
                              : const EdgeInsets.fromLTRB(14, 0, 14, 12),
                          decoration: BoxDecoration(
                            color: colors.surfaceContainerHigh,
                            borderRadius: isDocked
                                ? null
                                : BorderRadius.circular(27),
                            border: isDocked
                                ? Border(
                                    top: BorderSide(
                                      color: colors.outlineVariant,
                                    ),
                                  )
                                : Border.all(color: colors.outlineVariant),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                            children: [
                              for (final (index, icon) in const [
                                Icons.directions_bus_rounded,
                                Icons.subway_rounded,
                                Icons.train_rounded,
                                Icons.pedal_bike_rounded,
                              ].indexed)
                                Icon(
                                  icon,
                                  size: 26,
                                  color: index == 0
                                      ? colors.primary
                                      : colors.onSurfaceVariant,
                                ),
                            ],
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
    );
  }
}

/// The colours of the header from top to bottom, dark enough for white text.
@visibleForTesting
List<Color> homeHeaderColors(ThemeData theme, {bool isAmoled = false}) {
  final look = theme.look;
  if (look.header == HomeHeaderStyle.plain) {
    return [theme.scaffoldBackgroundColor];
  }
  if (look.headerColors case final colors?) return colors;
  final isDark = theme.brightness == Brightness.dark;
  if (isDark && isAmoled && look.background == null) {
    return const [Colors.black, Colors.black];
  }
  final color = HSLColor.fromColor(theme.colorScheme.primary);
  final saturation = math.min(color.saturation, .78);
  Color shade(double turn, double lightness) => HSLColor.fromAHSL(
    1,
    (color.hue + turn) % 360,
    saturation,
    lightness,
  ).toColor();
  return [shade(-22, isDark ? .29 : .31), shade(4, isDark ? .24 : .29)];
}

/// The colour of what is written on [ground].
@visibleForTesting
Color homeHeaderInk(ThemeData theme, List<Color> ground) {
  final wanted =
      theme.look.headerText ??
      (theme.look.header == HomeHeaderStyle.plain
          ? theme.colorScheme.onSurface
          : null);
  return wanted != null &&
          ground.every((color) => contrastBetween(wanted, color) >= 3)
      ? wanted
      : readableOnAll(ground);
}

/// Keeps a tab as it was while another one is open, but at rest.
class _KeptPage extends StatefulWidget {
  const _KeptPage({required this.isOpen, required this.child, super.key});

  final bool isOpen;
  final Widget child;

  @override
  State<_KeptPage> createState() => _KeptPageState();
}

class _KeptPageState extends State<_KeptPage>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return TickerMode(enabled: widget.isOpen, child: widget.child);
  }
}

/// What a row says.
class _RowData {
  const _RowData({
    required this.key,
    required this.title,
    required this.open,
    this.route = '',
    this.towards = '',
    this.stop,
    this.isLoading = false,
  });

  final String key;

  /// The name of the stop, or of the route if that is all that was saved.
  final String title;
  final String route;
  final String towards;

  /// Null for a route without a stop, and so without a time.
  final StopInfo? stop;
  final bool isLoading;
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
  const _SearchBar({required this.ink, required this.onTap});

  final Color ink;

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      child: Material(
        color: ink.withValues(
          alpha: readableOn(ink) == Colors.white ? .08 : .2,
        ),
        borderRadius: BorderRadius.circular(
          Theme.of(context).look.inputRadius ?? 14,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 46),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.search_rounded, color: ink),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      AppLocalizations.of(context).searchTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                        color: ink,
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

/// One saved stop: how long its next bus takes, which one that is, and where.
class _BusRow extends StatelessWidget {
  const _BusRow({
    required this.data,
    required this.clock,
    required this.untilRefresh,
    required this.showSeconds,
    super.key,
  });

  final _RowData data;
  final Listenable clock;
  final ValueListenable<double> untilRefresh;
  final bool showSeconds;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final text = theme.textTheme;
    final stop = data.stop;
    final look = theme.look;
    final isCard = look.rows == HomeRowStyle.cards;
    final lineWidth = look.borderWidth ?? 1;
    final row = MergeSemantics(
      child: Semantics(
        button: true,
        child: InkWell(
          onTap: data.open,
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: isCard || lineWidth == 0
                  ? null
                  : Border(
                      bottom: BorderSide(
                        width: lineWidth,
                        color: colors.outlineVariant.withValues(
                          alpha: look.border == null ? .45 : 1,
                        ),
                      ),
                    ),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 16, 12),
              child: Row(
                children: [
                  if (stop != null)
                    ListenableBuilder(
                      listenable: clock,
                      builder: (context, _) => _TimeRing(
                        seconds: data.isLoading
                            ? null
                            : effectiveStopEtaSeconds(stop),
                        untilRefresh: untilRefresh,
                        child: BusMinutes(
                          stop: stop,
                          size: 28,
                          isLoading: data.isLoading,
                          showSeconds: showSeconds,
                          color: look.times == HomeTimeStyle.filled
                              ? readableOn(
                                  _TimeRing.colorFor(
                                    data.isLoading
                                        ? null
                                        : effectiveStopEtaSeconds(stop),
                                    theme,
                                  ),
                                )
                              : null,
                        ),
                      ),
                    )
                  else
                    _TimeRing(
                      child: Icon(
                        Icons.directions_bus_rounded,
                        size: 26,
                        color: look.times == HomeTimeStyle.filled
                            ? readableOn(_TimeRing.colorFor(null, theme))
                            : colors.primary,
                      ),
                    ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text.rich(
                          TextSpan(
                            children: [
                              if (data.route.isNotEmpty)
                                TextSpan(
                                  text: '${data.route} ',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w800,
                                    color: colors.onSurface,
                                  ),
                                ),
                              TextSpan(text: data.towards),
                            ],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.bodyLarge?.copyWith(
                            fontSize: 18,
                            height: 1.25,
                            fontWeight: FontWeight.w600,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          data.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.titleLarge?.copyWith(
                            fontSize: 21,
                            height: 1.25,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (!isCard) return row;
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 10, 12, 0),
      clipBehavior: Clip.antiAlias,
      child: row,
    );
  }
}

/// The frame around a time. It runs down until the next update, so one can see
/// that the times are live.
class _TimeRing extends StatelessWidget {
  const _TimeRing({this.seconds, this.untilRefresh, required this.child});

  /// Until the bus comes, if that is known.
  final int? seconds;
  final ValueListenable<double>? untilRefresh;
  final Widget child;

  static Color colorFor(int? seconds, ThemeData theme) =>
      theme.look.timeColor(seconds) ??
      (seconds == null
          ? theme.colorScheme.outline
          : seconds < 180
          ? BusMinutes.colorFor(seconds, theme)
          : theme.colorScheme.primary);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final look = theme.look;
    final scale = (MediaQuery.textScalerOf(context).scale(10) / 10).clamp(
      1.0,
      1.35,
    );
    return CustomPaint(
      painter: _RingPainter(
        colorFor(seconds, theme),
        untilRefresh,
        style: look.times ?? HomeTimeStyle.ring,
        radius: look.timeRadius,
      ),
      child: SizedBox(
        width: 86 * scale,
        height: 50 * scale,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11),
          child: FittedBox(fit: BoxFit.scaleDown, child: child),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter(
    this.color,
    this.left, {
    required this.style,
    required this.radius,
  }) : super(repaint: style == HomeTimeStyle.plain ? null : left);

  final Color color;
  final HomeTimeStyle style;
  final double? radius;
  final ValueListenable<double>? left;

  @override
  void paint(Canvas canvas, Size size) {
    if (style == HomeTimeStyle.plain) return;
    const width = 3.0;
    var frame = (Offset.zero & size).deflate(width / 2);
    var shape = RRect.fromRectAndRadius(
      frame,
      Radius.circular(
        math.min(this.radius ?? frame.height / 2.3, frame.height / 2),
      ),
    );
    final isFilled = style == HomeTimeStyle.filled;
    canvas.drawRRect(
      isFilled ? shape.inflate(width / 2) : shape,
      Paint()..color = isFilled ? color : color.withValues(alpha: .13),
    );
    // Inside a filled one, as it would not show at the edge.
    final lineColor = isFilled
        ? readableOn(color).withValues(alpha: .55)
        : color;
    if (isFilled) {
      shape = shape.deflate(2.5);
      frame = shape.outerRect;
    }
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = isFilled ? 2 : width
      ..strokeCap = StrokeCap.round;
    final left = this.left?.value ?? 1;
    if (left >= 1) {
      if (!isFilled) canvas.drawRRect(shape, line..color = lineColor);
      return;
    }
    if (!isFilled) {
      canvas.drawRRect(shape, line..color = lineColor.withValues(alpha: .3));
    }
    if (left <= 0) return;
    // From the middle of the top, clockwise.
    final radius = shape.tlRadius;
    final way = Path()
      ..moveTo(frame.center.dx, frame.top)
      ..lineTo(frame.right - radius.x, frame.top)
      ..arcToPoint(Offset(frame.right, frame.top + radius.y), radius: radius)
      ..lineTo(frame.right, frame.bottom - radius.y)
      ..arcToPoint(Offset(frame.right - radius.x, frame.bottom), radius: radius)
      ..lineTo(frame.left + radius.x, frame.bottom)
      ..arcToPoint(Offset(frame.left, frame.bottom - radius.y), radius: radius)
      ..lineTo(frame.left, frame.top + radius.y)
      ..arcToPoint(Offset(frame.left + radius.x, frame.top), radius: radius)
      ..close();
    final metric = way.computeMetrics().first;
    canvas.drawPath(
      metric.extractPath(metric.length * (1 - left), metric.length),
      line..color = lineColor,
    );
  }

  @override
  bool shouldRepaint(_RingPainter oldDelegate) =>
      color != oldDelegate.color ||
      left != oldDelegate.left ||
      style != oldDelegate.style ||
      radius != oldDelegate.radius;
}

/// The stops around the rider with hearts. It asks for the location only when
/// tapped.
class _Nearby extends StatefulWidget {
  const _Nearby({
    required this.hint,
    required this.position,
    required this.onLocated,
    required this.onOpenStation,
  });

  /// Whether to say what the hearts do, for people who have nothing saved.
  final bool hint;
  final Position? position;
  final ValueChanged<Position> onLocated;
  final void Function(StationPassbyData station) onOpenStation;

  @override
  State<_Nearby> createState() => _NearbyState();
}

class _NearbyState extends State<_Nearby> {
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
        if (widget.hint)
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 6),
            child: Text(
              l10n.homeSaveHint,
              style: theme.textTheme.titleMedium?.copyWith(
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        if (position != null)
          NearbyStationPicker(
            position: position,
            isCard: false,
            onOpen: widget.onOpenStation,
          )
        else
          Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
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
                    blocked
                        ? l10n.nearbyPermissionSettings
                        : l10n.homeFindNearby,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
