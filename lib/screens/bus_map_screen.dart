import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as gmaps;
import 'package:latlong2/latlong.dart';

import '../app/bus_app.dart';
import '../core/app_controller.dart';
import '../core/app_motion.dart';
import '../core/app_route_observer.dart';
import '../core/bus_map_filter.dart';
import '../core/http_error_utils.dart';
import '../core/models.dart';
import '../core/plate_search.dart';
import '../core/user_location.dart';
import '../l10n/app_localizations.dart';
import '../l10n/localized_labels.dart';
import '../widgets/ad_banner_widget.dart';
import '../widgets/apple_bus_map.dart';
import '../widgets/auto_favorited_snack_bar.dart';
import '../widgets/bus_map_geometry.dart';
import '../widgets/bus_map_markers.dart';
import '../widgets/bus_map_motion.dart';
import '../widgets/map_compass.dart';
import '../widgets/platform_map_provider.dart';
import '../widgets/transit_station_name.dart';
import 'route_detail_navigation.dart';

/// Every bus in one city on one map.
///
/// The city is the unit because that is what the feed is: one request returns a
/// whole authority's fleet, and mixing authorities would multiply the polling
/// for a view nobody asked for. Route lines and stops are loaded only for the
/// bus a rider taps: a whole city's shapes run to hundreds of thousands of
/// points, so drawing them all is not an option, and a single tapped route is
/// the only one whose detail is worth the request.
class BusMapScreen extends StatefulWidget {
  const BusMapScreen({
    this.initialProvider,
    this.initialZoom,
    this.initialFocusStateKey,
    this.tileProvider,
    super.key,
  });

  final BusProvider? initialProvider;

  /// A bus ([CityBus.stateKey]) to select and centre on once the first
  /// snapshot loads, e.g. when arriving from a plate search. Ignored if that
  /// bus is no longer in the snapshot.
  final String? initialFocusStateKey;

  /// Where the camera starts. Defaults to a whole-city view, where buses are
  /// shown as clustered counts rather than individually.
  final double? initialZoom;

  /// Test seam: lets a widget test render the map without fetching tiles.
  final TileProvider? tileProvider;

  @override
  State<BusMapScreen> createState() => _BusMapScreenState();
}

class _BusMapScreenState extends State<BusMapScreen>
    with TickerProviderStateMixin, RouteAware, WidgetsBindingObserver {
  static const _simulationTick = Duration(milliseconds: 250);
  static const _splitLayoutBreakpoint = 1080.0;
  static const _cityZoom = 12.0;
  double get _openingZoom => widget.initialZoom ?? _cityZoom;
  static const _userZoom = 15.0;

  static const _viewportPadding = 0.2;
  // How far in a cluster tap takes you.
  static const _clusterZoomStep = 2.0;

  final MapController _mapController = MapController();
  gmaps.GoogleMapController? _googleMapController;
  AppleBusMapController? _appleMapController;
  bool _appleUnavailable = false;
  ({LatLng point, double zoom})? _pendingAppleMove;
  bool get _useAppleMap =>
      !_appleUnavailable &&
      useAppleBusMapFor(
        AppControllerScope.read(context).settings.mobileMapProvider,
      );
  final TextEditingController _filterController = TextEditingController();
  late final AnimationController _refreshProgressController;

  late BusProvider _provider;
  bool _readInitialProvider = false;

  CityBusSnapshot? _snapshot;
  Map<String, AnimatedBusState> _busStates = const {};
  Map<String, CityBus> _busByKey = const {};

  String? _selectedBusKey;
  String? _selectedGroupKey;
  int? _selectedPathId;
  RouteGeometry? _selectedGeometry;
  List<StopInfo> _selectedStops = const [];

  bool _favoritesOnly = false;
  String _nameFilter = '';
  bool _showFilterField = false;

  LatLng? _userLocation;
  String? _error;
  bool _unsupported = false;
  bool _isRefreshing = false;
  bool _hasLoadedOnce = false;

  Timer? _refreshTimer;
  Timer? _simulationTimer;
  int _refreshRequestSerial = 0;
  int _contextRequestSerial = 0;
  int _backoffSeconds = 0;

  ModalRoute<dynamic>? _route;
  bool _isRouteVisible = true;
  AppLifecycleState _appLifecycleState = AppLifecycleState.resumed;

  LatLngBounds? _visibleBounds;
  late double _zoom = _openingZoom;
  late final MapBearing _mapBearing;

  /// Ticks the bus animation without rebuilding the rest of the screen.
  ///
  /// A plain `setState` here rebuilt the selection sheet four times a second,
  /// which fought with the rider's drag.
  final ValueNotifier<int> _animationTick = ValueNotifier<int>(0);
  int _snapshotGeneration = 0;
  String? _osmMarkerCacheKey;
  List<Marker> _cachedOsmMarkers = const [];
  final Map<String, gmaps.BitmapDescriptor> _googleClusterIcons =
      <String, gmaps.BitmapDescriptor>{};
  final Set<String> _pendingGoogleClusterIconKeys = <String>{};
  bool _isMovingCameraProgrammatically = false;
  final Map<String, gmaps.BitmapDescriptor> _googleBusIcons =
      <String, gmaps.BitmapDescriptor>{};
  final Set<String> _pendingGoogleBusIconKeys = <String>{};
  gmaps.BitmapDescriptor? _googleUserLocationIcon;
  bool _isGeneratingGoogleUserLocationIcon = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refreshProgressController = AnimationController(vsync: this);
    _mapBearing = MapBearing(vsync: this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_readInitialProvider) {
      _readInitialProvider = true;
      final controller = AppControllerScope.read(context);
      _provider = widget.initialProvider ?? controller.settings.provider;
      controller.analytics.logBusMapOpened(
        provider: _provider,
        source: widget.initialProvider == null ? 'home_card' : 'deep_link',
      );
      unawaited(_initializeMap());
    }

    final route = ModalRoute.of(context);
    if (_route != route) {
      if (_route != null) {
        appRouteObserver.unsubscribe(this);
      }
      _route = route;
      if (route != null) {
        appRouteObserver.subscribe(this, route);
        _isRouteVisible = route.isCurrent;
      } else {
        _isRouteVisible = true;
      }
    }
  }

  @override
  void dispose() {
    if (_route != null) {
      appRouteObserver.unsubscribe(this);
    }
    WidgetsBinding.instance.removeObserver(this);
    _refreshTimer?.cancel();
    _simulationTimer?.cancel();
    _refreshProgressController.dispose();
    _animationTick.dispose();
    _mapBearing.dispose();
    _filterController.dispose();
    _googleMapController?.dispose();
    super.dispose();
  }

  // -- lifecycle ------------------------------------------------------------

  /// Whether this screen should be spending network and frames right now.
  bool get _isActive =>
      _isRouteVisible &&
      (_appLifecycleState == AppLifecycleState.resumed ||
          _appLifecycleState == AppLifecycleState.inactive);

  @override
  void didPush() => _isRouteVisible = true;

  @override
  void didPopNext() {
    _isRouteVisible = true;
    _resumeLoops();
  }

  @override
  void didPushNext() {
    _isRouteVisible = false;
    _pauseLoops();
  }

  @override
  void didPop() {
    _isRouteVisible = false;
    _pauseLoops();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appLifecycleState = state;
    if (_isActive) {
      _resumeLoops();
    } else {
      _pauseLoops();
    }
  }

  /// Stop everything and disown any reply still in flight.
  ///
  /// Without the serial bump a response that lands after the pause would
  /// re-arm the timer and quietly resume polling behind another screen.
  void _pauseLoops() {
    _refreshTimer?.cancel();
    _refreshTimer = null;
    _simulationTimer?.cancel();
    _simulationTimer = null;
    _refreshProgressController.stop();
    _refreshRequestSerial += 1;
    _contextRequestSerial += 1;
  }

  void _resumeLoops() {
    if (!_isActive || !mounted) {
      return;
    }
    _startSimulationTimer();
    unawaited(_loadBuses());
  }

  void _startSimulationTimer() {
    _simulationTimer?.cancel();
    _simulationTimer = null;
    if (!_isActive || _selectedGroupKey == null) {
      return;
    }
    _simulationTimer = Timer.periodic(_simulationTick, (_) {
      if (!mounted || !_isActive || _selectedGroupKey == null) {
        return;
      }
      _animationTick.value++;
    });
  }

  // -- data -----------------------------------------------------------------

  /// Never poll faster than the server refreshes: extra requests would return
  /// the identical cached body and spend the map's rate-limit budget for it.
  int get _refreshSeconds {
    final controller = AppControllerScope.read(context);
    final serverTtl = _snapshot?.ttlSeconds ?? 15;
    return math.max(controller.settings.busUpdateTime, serverTtl);
  }

  Future<void> _loadBuses({bool fitCamera = false}) async {
    if (!mounted) {
      return;
    }
    final controller = AppControllerScope.read(context);
    final provider = _provider;
    final requestId = ++_refreshRequestSerial;
    setState(() {
      _isRefreshing = true;
      if (_unsupported) {
        _unsupported = false;
      }
    });

    try {
      final snapshot = await controller.repository.getCityRealtimeBuses(
        provider,
      );
      if (!mounted ||
          requestId != _refreshRequestSerial ||
          provider != _provider) {
        return;
      }
      _applySnapshot(snapshot);
      setState(() {
        _error = null;
        _backoffSeconds = 0;
        _isRefreshing = false;
        _hasLoadedOnce = true;
      });
      if (fitCamera) {
        _moveCamera(_providerCenter(provider), _openingZoom);
      }
    } catch (error) {
      if (!mounted ||
          requestId != _refreshRequestSerial ||
          provider != _provider) {
        return;
      }
      setState(() {
        _isRefreshing = false;
        _hasLoadedOnce = true;
        if (error is CityBusFeedUnavailableException) {
          _unsupported = true;
          _error = null;
          _snapshot = null;
          _busStates = const {};
          _busByKey = const {};
        } else {
          _error = localizedFriendlyError(AppLocalizations.of(context), error);
          // Keep the last snapshot on screen: stale buses beat a blank map.
          _backoffSeconds = switch (_backoffSeconds) {
            0 => 15,
            15 => 30,
            _ => 60,
          };
        }
      });
    }
    if (!_unsupported) {
      _scheduleNextRefresh();
    }
  }

  Future<void> _initializeMap() async {
    await _loadBuses(fitCamera: true);
    if (!mounted) {
      return;
    }
    final focusKey = widget.initialFocusStateKey;
    if (focusKey != null) {
      // A targeted launch: whatever happens to that bus, stay in the city the
      // rider asked for rather than jumping to wherever they are standing.
      _focusRequestedBus(focusKey);
      return;
    }
    await _locateMe();
  }

  /// Camera target waiting for a map backend that was not ready when asked.
  LatLng? _pendingFocus;

  void _focusCamera(LatLng target) {
    _pendingFocus = target;
    if (_moveCamera(target, _userZoom)) {
      _pendingFocus = null;
    }
  }

  /// Applies a focus that arrived before the map could take it. Called when
  /// either backend reports ready; a cached snapshot can beat both.
  void _applyPendingFocus() {
    final target = _pendingFocus;
    if (target == null) {
      return;
    }
    if (_moveCamera(target, _userZoom)) {
      _pendingFocus = null;
    }
  }

  void _focusRequestedBus(String stateKey) {
    final snapshot = _snapshot;
    final cityBus = _busByKey[stateKey];
    switch (snapshot == null
        ? PlateFocus.missing
        : plateFocusFor(snapshot, cityBus, DateTime.now())) {
      case PlateFocus.select:
        _selectBus(stateKey);
        _focusCamera(LatLng(cityBus!.bus.lat, cityBus.bus.lon));
      case PlateFocus.centerOnly:
        _focusCamera(LatLng(cityBus!.bus.lat, cityBus.bus.lon));
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(AppLocalizations.of(context).plateSearchStale),
            ),
          );
      case PlateFocus.missing:
        break;
    }
  }

  void _applySnapshot(CityBusSnapshot snapshot) {
    final now = DateTime.now();
    final refreshSeconds = _refreshSeconds;
    final selectedGroupKey = _selectedGroupKey;

    final selected = <RouteRealtimeBus>[];
    final others = <RouteRealtimeBus>[];
    final byKey = <String, CityBus>{};
    for (final cityBus in snapshot.buses) {
      byKey[cityBus.stateKey] = cityBus;
      if (selectedGroupKey != null && cityBus.groupKey == selectedGroupKey) {
        selected.add(cityBus.bus);
      } else {
        others.add(cityBus.bus);
      }
    }

    String keyOf(RouteRealtimeBus bus) => '${bus.routeId}|${bus.id}';

    // Only the watched route has geometry to ride; the rest simply appear where
    // they were last reported.
    final states = <String, AnimatedBusState>{
      ...buildAnimatedBusStates(
        null,
        others,
        _busStates,
        now: now,
        refreshSeconds: refreshSeconds,
        keyOf: keyOf,
      ),
      ...buildAnimatedBusStates(
        _selectedGeometry,
        selected,
        _busStates,
        now: now,
        refreshSeconds: refreshSeconds,
        keyOf: keyOf,
        terminalStops: _selectedStops,
      ),
    };

    final selectedBusKey = _selectedBusKey;
    _snapshotGeneration++;
    setState(() {
      _snapshot = snapshot;
      _busByKey = byKey;
      _busStates = states;
      if (selectedBusKey != null && !byKey.containsKey(selectedBusKey)) {
        // The bus finished its trip while we were watching it.
        _selectedBusKey = null;
        _selectedGroupKey = null;
        _selectedPathId = null;
        _selectedGeometry = null;
        _selectedStops = const [];
      }
    });
    _startSimulationTimer();
  }

  void _scheduleNextRefresh() {
    _refreshTimer?.cancel();
    if (!mounted || !_isActive) {
      return;
    }
    final seconds = _backoffSeconds > 0 ? _backoffSeconds : _refreshSeconds;
    _refreshProgressController
      ..stop()
      ..duration = Duration(seconds: seconds)
      ..value = 0;
    unawaited(_refreshProgressController.forward(from: 0));
    _refreshTimer = Timer(Duration(seconds: seconds), () {
      if (!mounted) {
        return;
      }
      unawaited(_loadBuses());
    });
  }

  // -- selection ------------------------------------------------------------

  void _selectBus(String stateKey) {
    if (_selectedBusKey == stateKey) {
      _clearSelection();
      return;
    }
    final cityBus = _busByKey[stateKey];
    if (cityBus == null) {
      return;
    }
    setState(() {
      _selectedBusKey = stateKey;
      _selectedGroupKey = cityBus.groupKey;
      _selectedPathId = cityBus.bus.pathId ?? 0;
      _selectedGeometry = null;
      _selectedStops = const [];
    });
    _startSimulationTimer();
    unawaited(_loadSelectedRouteContext(cityBus));
  }

  void _clearSelection() {
    _contextRequestSerial += 1;
    setState(() {
      _selectedBusKey = null;
      _selectedGroupKey = null;
      _selectedPathId = null;
      _selectedGeometry = null;
      _selectedStops = const [];
    });
    _startSimulationTimer();
  }

  /// Load the line and the stops for the tapped bus's route.
  ///
  /// The two ids differ for buses the feed could not pin down: the shape often
  /// lives on a row that has no stops at all.
  Future<void> _loadSelectedRouteContext(CityBus cityBus) async {
    final snapshot = _snapshot;
    if (snapshot == null) {
      return;
    }
    final controller = AppControllerScope.read(context);
    final serial = ++_contextRequestSerial;
    final pathId = cityBus.bus.pathId ?? 0;
    final geometryRouteId = snapshot.geometryRouteIdFor(cityBus);
    final detailRouteId = snapshot.detailRouteIdFor(cityBus);

    // Deliberately independent: plenty of routes have stops but no usable
    // shape, and one missing piece must not take the other down with it.
    Object? failure;
    final pointsFuture = geometryRouteId == null
        ? Future<List<RoutePathPoint>>.value(const [])
        : controller.repository
              .getRoutePathPoints(geometryRouteId, pathId: pathId)
              .catchError((Object error) {
                failure ??= error;
                return const <RoutePathPoint>[];
              });
    final stopsFuture = detailRouteId == null
        ? Future<List<StopInfo>>.value(const [])
        : controller.repository
              .getStopsByRoute(
                controller.repository.routeKeyForRouteId(detailRouteId),
                provider: _provider,
                routeIdHint: detailRouteId,
              )
              .catchError((Object error) {
                failure ??= error;
                return const <StopInfo>[];
              });

    final points = await pointsFuture;
    final stops = await stopsFuture;
    if (!mounted ||
        serial != _contextRequestSerial ||
        _selectedBusKey != cityBus.stateKey) {
      return;
    }

    final geometry = points.length >= 2
        ? RouteGeometry.fromPoints(points)
        : null;
    setState(() {
      _selectedGeometry = geometry;
      _selectedStops = stops
          .where((stop) => stop.pathId == pathId)
          .toList(growable: false);
    });
    _snapToSelectedGeometry(geometry);

    // Only complain when nothing at all could be drawn: a missing line while
    // the stops arrived is not worth interrupting for.
    final error = failure;
    if (error != null && geometry == null && _selectedStops.isEmpty) {
      final l10n = AppLocalizations.of(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            l10n.busMapRouteDataLoadFailed(localizedFriendlyError(l10n, error)),
          ),
        ),
      );
    }
  }

  /// Re-run the animation for the watched route now that it has a line to ride.
  void _snapToSelectedGeometry(RouteGeometry? geometry) {
    final snapshot = _snapshot;
    final selectedGroupKey = _selectedGroupKey;
    if (geometry == null || snapshot == null || selectedGroupKey == null) {
      return;
    }
    final selected = snapshot.buses
        .where((cityBus) => cityBus.groupKey == selectedGroupKey)
        .map((cityBus) => cityBus.bus)
        .toList(growable: false);
    final states = buildAnimatedBusStates(
      geometry,
      selected,
      _busStates,
      now: DateTime.now(),
      refreshSeconds: _refreshSeconds,
      keyOf: (bus) => '${bus.routeId}|${bus.id}',
      terminalStops: _selectedStops,
    );
    setState(() => _busStates = {..._busStates, ...states});
  }

  Future<void> _openRouteDetail(CityBus cityBus, {StopInfo? stop}) async {
    final snapshot = _snapshot;
    if (snapshot == null) {
      return;
    }
    final detailRouteId = snapshot.detailRouteIdFor(cityBus);
    if (detailRouteId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppLocalizations.of(context).busMapRouteDetailUnavailable,
          ),
        ),
      );
      return;
    }
    final controller = AppControllerScope.read(context);
    final routeName = snapshot.displayNameFor(cityBus);
    final routeKey = controller.repository.routeKeyForRouteId(detailRouteId);
    unawaited(() async {
      final autoFavorited = await controller.recordRouteSelection(
        provider: _provider,
        routeKey: routeKey,
        routeName: routeName,
        source: stop == null ? 'bus_map_bus' : 'bus_map_stop',
        pathId: stop?.pathId ?? cityBus.bus.pathId,
        stopId: stop?.stopId,
        stopName: stop?.stopName,
      );
      if (mounted && autoFavorited != null) {
        showAutoFavoritedSnackBar(context, controller, autoFavorited);
      }
    }());
    await openRouteDetailPage(
      context,
      routeKey: routeKey,
      provider: _provider,
      routeIdHint: detailRouteId,
      routeNameHint: routeName,
      initialPathId: stop?.pathId ?? cityBus.bus.pathId,
      initialStopId: stop?.stopId,
    );
  }

  // -- camera / location ----------------------------------------------------

  LatLng _providerCenter(BusProvider provider) =>
      LatLng(provider.centerLatitude, provider.centerLongitude);

  /// Returns whether a map took the move; false means none was attached yet.
  bool _moveCamera(LatLng target, double zoom) {
    _zoom = zoom;
    if (_useAppleMap) {
      final apple = _appleMapController;
      if (apple == null) {
        _pendingAppleMove = (point: target, zoom: zoom);
        return false;
      }
      apple.move(toGoogleLatLng(target), zoom: zoom);
      return true;
    }
    final googleController = _googleMapController;
    if (googleController != null) {
      _isMovingCameraProgrammatically = true;
      googleController
          .animateCamera(
            gmaps.CameraUpdate.newLatLngZoom(toGoogleLatLng(target), zoom),
          )
          .whenComplete(() => _isMovingCameraProgrammatically = false);
      return true;
    }
    try {
      _mapController.move(target, zoom);
      // A controller-driven move emits MapEventMove, not MoveEnd, so the
      // viewport filter would keep culling against the previous view and a bus
      // in the newly shown area would have no marker until the next gesture.
      _syncFlutterMapViewport();
      return true;
    } catch (_) {
      // The controller is not attached yet; the initial camera already matches.
      return false;
    }
  }

  Future<void> _switchProvider(BusProvider provider) async {
    if (provider == _provider) {
      return;
    }
    _clearSelection();
    setState(() {
      _provider = provider;
      if (_useAppleMap) {
        _visibleBounds = null;
        _appleMapController = null;
        _pendingFocus = null;
        _pendingAppleMove = null;
      }
      _snapshot = null;
      _busStates = const {};
      _busByKey = const {};
      _error = null;
      _unsupported = false;
      _backoffSeconds = 0;
      _hasLoadedOnce = false;
    });
    AppControllerScope.read(
      context,
    ).analytics.logBusMapCityChanged(provider: provider);
    _moveCamera(_providerCenter(provider), _cityZoom);
    await _loadBuses();
  }

  Future<void> _locateMe({bool showFeedback = true}) async {
    try {
      final position = await resolveUserPosition();
      if (!mounted) {
        return;
      }
      final here = LatLng(position.latitude, position.longitude);
      setState(() => _userLocation = here);
      _moveCamera(here, _userZoom);

      final nearest = nearestBusProvider(
        latitude: position.latitude,
        longitude: position.longitude,
      );
      if (nearest != _provider) {
        final l10n = AppLocalizations.of(context);
        final previous = _provider;
        await _switchProvider(nearest);
        if (!mounted) {
          return;
        }
        _moveCamera(here, _userZoom);
        if (showFeedback) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(l10n.busMapSwitchedRegion(nearest.label)),
              action: SnackBarAction(
                label: l10n.commonUndo,
                onPressed: () => unawaited(_switchProvider(previous)),
              ),
            ),
          );
        }
      }
    } catch (error) {
      if (mounted && showFeedback) {
        _showLocationHint(
          localizedFriendlyError(AppLocalizations.of(context), error),
          failure: error is LocationFailure ? error : null,
        );
      }
    }
  }

  void _showLocationHint(String message, {LocationFailure? failure}) {
    if (!mounted) {
      return;
    }
    final l10n = AppLocalizations.of(context);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        action: failure?.serviceDisabled == true
            ? SnackBarAction(
                label: l10n.nearbyLocationSettings,
                onPressed: () => unawaited(Geolocator.openLocationSettings()),
              )
            : failure?.deniedForever == true
            ? SnackBarAction(
                label: l10n.nearbyPermissionSettings,
                onPressed: () => unawaited(Geolocator.openAppSettings()),
              )
            : null,
      ),
    );
  }

  // -- viewport -------------------------------------------------------------

  /// How many markers the current zoom can carry.
  ///
  /// Zoomed in, the viewport itself is the limit. Zoomed out it is not: a whole
  /// city fits, and drawing every bus costs frames to produce a mush of pins.
  /// How many individual markers the current zoom is allowed to draw.
  ///
  /// Clustering handles the wide views, so this only bounds the zoomed-in ones.
  /// The numbers are deliberately modest: every marker is a platform-channel
  /// update on Google Maps, and the app runs on phones where a few hundred of
  /// those drops frames.
  int get _markerLimit => busMarkerLimitForZoom(_zoom);

  bool _isWithinViewport(CityBus bus) {
    final bounds = _visibleBounds;
    if (bounds == null) {
      return true;
    }
    final latSpan = (bounds.north - bounds.south) * _viewportPadding;
    final lonSpan = (bounds.east - bounds.west) * _viewportPadding;
    return bus.bus.lat >= bounds.south - latSpan &&
        bus.bus.lat <= bounds.north + latSpan &&
        bus.bus.lon >= bounds.west - lonSpan &&
        bus.bus.lon <= bounds.east + lonSpan;
  }

  /// True when individual buses would be an unreadable smear.
  bool get _isClustered => _zoom < kBusClusterMaxZoom;

  VisibleBusesResult _visibleBuses(Set<String> favoriteRouteIds) {
    final snapshot = _snapshot;
    if (snapshot == null) {
      return const VisibleBusesResult(buses: [], matchingCount: 0);
    }
    final bounds = _visibleBounds;
    return visibleBusesFor(
      snapshot,
      favoritesOnly: _favoritesOnly,
      favoriteRouteIds: favoriteRouteIds,
      query: _nameFilter,
      visible: _isWithinViewport,
      selectedGroupKey: _selectedGroupKey,
      selectedBusKey: _selectedBusKey,
      limit: _markerLimit,
      centerLat: bounds == null ? null : (bounds.north + bounds.south) / 2,
      centerLon: bounds == null ? null : (bounds.east + bounds.west) / 2,
    );
  }

  /// What to actually draw: individual buses, plus clusters for the rest.
  ///
  /// The watched route is never clustered — the rider is following it — so it
  /// stays as real markers even while everything else collapses into bubbles.
  _BusMapDrawSet _drawSet(Set<String> favoriteRouteIds) {
    final result = _visibleBuses(favoriteRouteIds);
    final buses = result.buses;
    if (!_isClustered) {
      return _BusMapDrawSet(
        buses: buses,
        clusters: const [],
        matchingBusCount: result.matchingCount,
      );
    }
    final selectedGroupKey = _selectedGroupKey;
    final individual = <CityBus>[];
    final clusterable = <CityBus>[];
    for (final bus in buses) {
      if (selectedGroupKey != null && bus.groupKey == selectedGroupKey) {
        individual.add(bus);
      } else {
        clusterable.add(bus);
      }
    }
    return _BusMapDrawSet(
      buses: individual,
      clusters: clusterBuses(clusterable, clusterCellDegrees(_zoom)),
      matchingBusCount: result.matchingCount,
    );
  }

  void _zoomIntoCluster(BusCluster cluster) {
    _moveCamera(
      LatLng(cluster.lat, cluster.lon),
      math.min(_zoom + _clusterZoomStep, 18),
    );
  }

  /// Where to draw a bus right now.
  ///
  LatLng _pointFor(CityBus bus, DateTime now) {
    if (_selectedGroupKey == null || bus.groupKey != _selectedGroupKey) {
      return LatLng(bus.bus.lat, bus.bus.lon);
    }
    final state = _busStates[bus.stateKey];
    if (state == null) {
      return LatLng(bus.bus.lat, bus.bus.lon);
    }
    return state.positionAt(
      now,
      geometry: bus.groupKey == _selectedGroupKey ? _selectedGeometry : null,
    );
  }

  double _headingFor(CityBus bus, DateTime now) {
    if (_selectedGroupKey == null || bus.groupKey != _selectedGroupKey) {
      return normalizeHeading(bus.bus.azimuth) ?? kDefaultBusHeading;
    }
    final state = _busStates[bus.stateKey];
    if (state == null) {
      return normalizeHeading(bus.bus.azimuth) ?? kDefaultBusHeading;
    }
    return state.headingAt(
      now,
      geometry: bus.groupKey == _selectedGroupKey ? _selectedGeometry : null,
    );
  }

  Color _colorFor(CityBus bus) =>
      (_busStates[bus.stateKey]?.status ??
              describeBusStatus(bus.bus.statusCode))
          .color;

  double _opacityFor(CityBus bus) {
    if (_selectedGroupKey == null || bus.groupKey == _selectedGroupKey) {
      return 1;
    }
    return 0.35;
  }

  String _localeNameFor(CityBus bus) {
    return _snapshot!
        .transitNameFor(bus)
        .displayForLocale(Localizations.localeOf(context).toLanguageTag());
  }

  // -- build ----------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final controller = AppControllerScope.of(context);
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final favoriteRouteIds = favoriteRouteIdsFor(
      controller.favoriteGroups,
      _provider,
    );
    final drawSet = _drawSet(favoriteRouteIds);
    final useSplitLayout =
        MediaQuery.sizeOf(context).width >= _splitLayoutBreakpoint;
    final selectedBus = _selectedBusKey == null
        ? null
        : _busByKey[_selectedBusKey];

    final map = _unsupported
        ? _buildUnsupportedNotice(theme)
        : _buildMap(theme, drawSet, controller.settings.mobileMapProvider);

    final overlay = Stack(
      children: [
        Positioned.fill(child: map),
        if (!_unsupported)
          Positioned(
            top: 12,
            left: 12,
            right: 12,
            // The chips span the width, so the compass shares their row
            // rather than landing on top of them.
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: _buildStatusChips(theme, drawSet)),
                MapCompass(
                  bearing: _mapBearing,
                  onPressed: _turnMapNorth,
                  padding: const EdgeInsetsDirectional.only(start: 8),
                ),
              ],
            ),
          ),
        if (!useSplitLayout)
          Positioned.fill(
            // Leave the Apple Maps logo and Legal control tappable.
            bottom: _useAppleMap
                ? 44 + MediaQuery.paddingOf(context).bottom
                : 0,
            child: IgnorePointer(
              ignoring: selectedBus == null,
              child: AnimatedSwitcher(
                key: const ValueKey('bus-map-selection-transition'),
                duration: AppMotion.duration(context),
                reverseDuration: AppMotion.duration(context, AppMotion.quick),
                transitionBuilder: _buildSelectionTransition,
                child: selectedBus == null || _snapshot == null
                    ? const SizedBox.shrink(
                        key: ValueKey('bus-map-no-selection'),
                      )
                    : _BusMapSelectionSheet(
                        key: ValueKey(selectedBus.stateKey),
                        snapshot: _snapshot!,
                        cityBus: selectedBus,
                        state: _busStates[selectedBus.stateKey],
                        stops: _selectedStops,
                        pathId: _selectedPathId,
                        onOpenDetail: () =>
                            unawaited(_openRouteDetail(selectedBus)),
                        onShowWholeRoute: _fitSelectedRoute,
                        onClose: _clearSelection,
                        onStopSelected: (stop) => unawaited(
                          _openRouteDetail(selectedBus, stop: stop),
                        ),
                      ),
              ),
            ),
          ),
      ],
    );

    return Scaffold(
      appBar: AppBar(
        title: _showFilterField
            ? _buildFilterField(theme)
            : Text(l10n.busMapTitle(_provider.label)),
        actions: [
          IconButton(
            tooltip: _showFilterField
                ? l10n.busMapCloseFilter
                : l10n.busMapFilterRoutes,
            icon: Icon(
              _showFilterField ? Icons.close_rounded : Icons.search_rounded,
            ),
            onPressed: () {
              setState(() {
                _showFilterField = !_showFilterField;
                if (!_showFilterField) {
                  _filterController.clear();
                  _nameFilter = '';
                }
              });
            },
          ),
          IconButton(
            tooltip: l10n.busMapFavoritesOnly,
            isSelected: _favoritesOnly,
            icon: const Icon(Icons.favorite_border_rounded),
            selectedIcon: const Icon(Icons.favorite_rounded),
            onPressed: () {
              setState(() => _favoritesOnly = !_favoritesOnly);
              AppControllerScope.read(
                context,
              ).analytics.logBusMapFilterToggled(favoritesOnly: _favoritesOnly);
            },
          ),
          if (!kIsWeb)
            IconButton(
              tooltip: l10n.busMapLocate,
              icon: const Icon(Icons.my_location_rounded),
              onPressed: () => unawaited(_locateMe()),
            ),
          PopupMenuButton<BusProvider>(
            tooltip: l10n.busMapSwitchRegion,
            icon: const Icon(Icons.location_city_rounded),
            onSelected: (provider) => unawaited(_switchProvider(provider)),
            itemBuilder: (context) => _providerMenuItems(controller),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(2),
          child: AnimatedBuilder(
            animation: _refreshProgressController,
            builder: (context, _) => LinearProgressIndicator(
              minHeight: 2,
              value: _isRefreshing ? null : _refreshProgressController.value,
            ),
          ),
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: useSplitLayout
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        width: 380,
                        child: _buildSidebar(theme, selectedBus),
                      ),
                      VerticalDivider(
                        width: 1,
                        thickness: 1,
                        color: theme.colorScheme.outlineVariant,
                      ),
                      Expanded(child: overlay),
                    ],
                  )
                : overlay,
          ),
          const AdBannerWidget(),
        ],
      ),
    );
  }

  List<PopupMenuEntry<BusProvider>> _providerMenuItems(
    AppController controller,
  ) {
    final selected = controller.selectedProviders;
    final rest = BusProvider.values
        .where((provider) => !selected.contains(provider))
        .toList(growable: false);
    return [
      for (final provider in selected)
        CheckedPopupMenuItem<BusProvider>(
          value: provider,
          checked: provider == _provider,
          child: Text(provider.label),
        ),
      if (selected.isNotEmpty && rest.isNotEmpty) const PopupMenuDivider(),
      for (final provider in rest)
        CheckedPopupMenuItem<BusProvider>(
          value: provider,
          checked: provider == _provider,
          child: Text(provider.label),
        ),
    ];
  }

  Widget _buildFilterField(ThemeData theme) {
    final l10n = AppLocalizations.of(context);
    return TextField(
      controller: _filterController,
      autofocus: true,
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        hintText: l10n.busMapFilterHint,
        border: InputBorder.none,
      ),
      onChanged: (value) => setState(() => _nameFilter = value),
    );
  }

  Widget _buildStatusChips(ThemeData theme, _BusMapDrawSet drawSet) {
    final l10n = AppLocalizations.of(context);
    final shownCount = drawSet.buses.length + drawSet.clusteredBusCount;
    final snapshot = _snapshot;
    final matching = drawSet.matchingBusCount;
    final chips = <Widget>[];

    if (_error != null) {
      chips.add(
        _StatusChip(
          icon: Icons.cloud_off_rounded,
          label: _error!,
          onTap: () => unawaited(_loadBuses()),
          emphasize: true,
        ),
      );
    } else if (snapshot == null) {
      chips.add(
        _StatusChip(
          icon: Icons.directions_bus_rounded,
          label: _hasLoadedOnce
              ? l10n.busMapNoData
              : l10n.busMapLoadingPositions,
        ),
      );
    } else {
      final updated = snapshot.updatedAt;
      chips.add(
        _StatusChip(
          icon: Icons.directions_bus_rounded,
          label: updated == null
              ? l10n.busMapBusCount(matching)
              : l10n.busMapBusCountUpdated(
                  matching,
                  localizedRelativeTimestamp(l10n, updated),
                ),
        ),
      );
      if (drawSet.clusters.isNotEmpty) {
        chips.add(
          _StatusChip(
            icon: Icons.zoom_in_rounded,
            label: l10n.busMapZoomForBuses,
          ),
        );
      } else if (shownCount < matching) {
        chips.add(
          _StatusChip(
            icon: Icons.zoom_in_rounded,
            label: l10n.busMapShownCount(shownCount, matching),
          ),
        );
      }
      if (matching == 0 && snapshot.buses.isNotEmpty) {
        chips.add(
          _StatusChip(
            icon: Icons.filter_alt_off_rounded,
            label: _favoritesOnly
                ? l10n.busMapNoFavoriteRoutes
                : l10n.busMapNoMatches,
            onTap: () {
              setState(() {
                _favoritesOnly = false;
                _nameFilter = '';
                _filterController.clear();
              });
            },
          ),
        );
      }
      if (snapshot.stale) {
        chips.add(
          _StatusChip(icon: Icons.history_rounded, label: l10n.busMapDataStale),
        );
      }
      if (snapshot.truncated) {
        chips.add(
          _StatusChip(
            icon: Icons.warning_amber_rounded,
            label: l10n.busMapDataIncomplete,
          ),
        );
      }
    }

    return Wrap(spacing: 8, runSpacing: 8, children: chips);
  }

  Widget _buildUnsupportedNotice(ThemeData theme) {
    final l10n = AppLocalizations.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.map_outlined,
              size: 48,
              color: theme.colorScheme.outline,
            ),
            const SizedBox(height: 16),
            Text(
              l10n.busMapUnsupportedTitle,
              style: theme.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              l10n.busMapUnsupportedMessage,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.outline,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSidebar(ThemeData theme, CityBus? selectedBus) {
    final snapshot = _snapshot;
    final l10n = AppLocalizations.of(context);
    return AnimatedSwitcher(
      key: const ValueKey('bus-map-sidebar-selection-transition'),
      duration: AppMotion.duration(context),
      reverseDuration: AppMotion.duration(context, AppMotion.quick),
      transitionBuilder: _buildSelectionTransition,
      child: ListView(
        key: ValueKey(selectedBus?.stateKey ?? 'bus-map-no-selection'),
        padding: const EdgeInsets.all(16),
        children: [
          if (selectedBus != null && snapshot != null) ...[
            _BusMapSelectionCard(
              snapshot: snapshot,
              cityBus: selectedBus,
              state: _busStates[selectedBus.stateKey],
              stops: _selectedStops,
              pathId: _selectedPathId,
              onOpenDetail: () => unawaited(_openRouteDetail(selectedBus)),
              onShowWholeRoute: _fitSelectedRoute,
              onClose: _clearSelection,
            ),
            const SizedBox(height: 16),
            if (_selectedStops.isNotEmpty)
              Text(l10n.busMapRouteStops, style: theme.textTheme.titleSmall),
            for (final stop in _selectedStops)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Text('${stop.sequence}'),
                title: TransitStationName(name: stop.transitName),
                onTap: () =>
                    unawaited(_openRouteDetail(selectedBus, stop: stop)),
              ),
          ] else
            Text(
              l10n.busMapSelectionHint,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.outline,
              ),
            ),
        ],
      ),
    );
  }

  void _fitSelectedRoute() {
    final geometry = _selectedGeometry;
    if (geometry == null || geometry.points.isEmpty) {
      return;
    }
    if (_useAppleMap) {
      _appleMapController?.fit(
        googleBoundsFromLatLngs(geometry.points),
        mapBoundsDefaultPadding,
      );
      return;
    }
    final googleController = _googleMapController;
    if (googleController != null) {
      _isMovingCameraProgrammatically = true;
      googleController
          .animateCamera(
            gmaps.CameraUpdate.newLatLngBounds(
              googleBoundsFromLatLngs(geometry.points),
              mapBoundsDefaultPadding,
            ),
          )
          .whenComplete(() => _isMovingCameraProgrammatically = false);
      return;
    }
    try {
      _mapController.fitCamera(
        CameraFit.bounds(
          bounds: LatLngBounds.fromPoints(geometry.points),
          padding: const EdgeInsets.all(mapBoundsDefaultPadding),
        ),
      );
    } catch (_) {
      // Controller not ready; the user can pan.
    }
  }

  void _turnMapNorth() {
    if (_useAppleMap) {
      _appleMapController?.turnNorth();
      return;
    }
    if (!useGoogleMapsProviderFor(
      AppControllerScope.read(context).settings.mobileMapProvider,
    )) {
      _mapBearing.turnFlutterMapNorth(
        _mapController,
        duration: AppMotion.duration(context),
      );
      return;
    }
    final googleController = _googleMapController;
    final northUp = _mapBearing.googleNorthUp;
    if (googleController != null && northUp != null) {
      unawaited(googleController.animateCamera(northUp));
    }
  }

  // -- map backends ---------------------------------------------------------

  Widget _buildMap(
    ThemeData theme,
    _BusMapDrawSet drawSet,
    MobileMapProvider mapProvider,
  ) {
    if (_useAppleMap || useGoogleMapsProviderFor(mapProvider)) {
      // The native maps update markers through widget configuration, so
      // its map still needs the animation tick. The FlutterMap backend below
      // can isolate ticks to one marker layer instead of rebuilding the map.
      return ValueListenableBuilder<int>(
        valueListenable: _animationTick,
        builder: (context, _, _) => _buildNativeMap(theme, drawSet),
      );
    }
    return _buildFlutterMap(theme, drawSet);
  }

  Widget _buildFlutterMap(ThemeData theme, _BusMapDrawSet drawSet) {
    final buses = drawSet.buses;
    final geometry = _selectedGeometry;
    return FlutterMap(
      mapController: _mapController,
      options: MapOptions(
        initialCenter: _providerCenter(_provider),
        initialZoom: _openingZoom,
        interactionOptions: mapInteractionOptions,
        onTap: (_, _) {
          if (_selectedBusKey != null) {
            _clearSelection();
          }
        },
        onMapReady: () {
          _mapBearing.resetForNewMap();
          _syncFlutterMapViewport();
          _applyPendingFocus();
        },
        onMapEvent: (event) {
          _mapBearing.followFlutterMap(event);
          // A twist alone ends without a MoveEnd, yet it still changes
          // which buses are on screen.
          if (event is MapEventMoveEnd ||
              event is MapEventRotateEnd ||
              event is MapEventFlingAnimationEnd ||
              event is MapEventDoubleTapZoomEnd ||
              event is MapEventScrollWheelZoom) {
            _syncFlutterMapViewport();
          }
        },
      ),
      children: [
        TileLayer(
          urlTemplate: mapTileUrlTemplate(),
          userAgentPackageName: mapTileUserAgent,
          tileBuilder: mapTileBuilder(theme.brightness),
          tileProvider: widget.tileProvider,
        ),
        if (geometry != null && geometry.points.length >= 2)
          PolylineLayer(
            // Only the selected route is drawn here, so keeping its whole
            // geometry is cheap — and it stops Web dropping segments during
            // flutter_map's viewport culling (same fix as the route sheet).
            cullingMargin: null,
            polylines: [
              Polyline(
                points: geometry.points,
                strokeWidth: 5,
                color: theme.colorScheme.primary.withValues(alpha: 0.88),
                borderColor: theme.colorScheme.surface,
                borderStrokeWidth: 1.2,
              ),
            ],
          ),
        if (_userLocation != null)
          MarkerLayer(
            // Counter-rotates the markers, keeping them upright when the map is
            // turned.
            rotate: true,
            markers: [
              Marker(
                point: _userLocation!,
                width: 20,
                height: 20,
                child: const BusMapUserLocationMarker(),
              ),
            ],
          ),
        if (_selectedStops.isNotEmpty)
          MarkerLayer(
            rotate: true,
            markers: [
              for (final stop in _selectedStops)
                if (toLatLngIfValid(stop.lat, stop.lon) case final point?)
                  Marker(
                    point: point,
                    width: 26,
                    height: 26,
                    child: GestureDetector(
                      onTap: () {
                        final selected = _selectedBusKey == null
                            ? null
                            : _busByKey[_selectedBusKey];
                        if (selected != null) {
                          unawaited(_openRouteDetail(selected, stop: stop));
                        }
                      },
                      child: _RouteStopDot(
                        name: stop.transitName.stationDisplayForLocale(
                          Localizations.localeOf(context).toLanguageTag(),
                          separator: '\n',
                        ),
                      ),
                    ),
                  ),
            ],
          ),
        if (drawSet.clusters.isNotEmpty)
          MarkerLayer(
            rotate: true,
            markers: [
              for (final cluster in drawSet.clusters)
                Marker(
                  point: LatLng(cluster.lat, cluster.lon),
                  width: clusterMarkerSize(cluster.count),
                  height: clusterMarkerSize(cluster.count),
                  child: GestureDetector(
                    onTap: () => _zoomIntoCluster(cluster),
                    child: BusMapClusterMarker(count: cluster.count),
                  ),
                ),
            ],
          ),
        // A selected route animates four times per second. Keep that hot
        // rebuild below FlutterMap so tiles, route geometry, stop pins and
        // clusters remain untouched between server snapshots.
        ValueListenableBuilder<int>(
          valueListenable: _animationTick,
          builder: (context, _, _) => MarkerLayer(
            key: const ValueKey('bus-map-moving-marker-layer'),
            rotate: true,
            markers: _osmBusMarkers(buses, DateTime.now()),
          ),
        ),
        // Required by the OSM tile usage policy; kept last so nothing covers it.
        mapTileAttribution(),
      ],
    );
  }

  /// Reuse stationary markers while rebuilding only buses that can move.
  List<Marker> _osmBusMarkers(List<CityBus> buses, DateTime now) {
    final staticBuses = <CityBus>[];
    final animatedBuses = <CityBus>[];
    for (final bus in buses) {
      (_isAnimatedBus(bus) ? animatedBuses : staticBuses).add(bus);
    }
    final cacheKey = _staticMarkerCacheKey(staticBuses);
    if (cacheKey != _osmMarkerCacheKey) {
      _osmMarkerCacheKey = cacheKey;
      _cachedOsmMarkers = [
        for (final bus in staticBuses) _osmBusMarker(bus, now),
      ];
    }
    return [
      ..._cachedOsmMarkers,
      for (final bus in animatedBuses) _osmBusMarker(bus, now),
    ];
  }

  bool _isAnimatedBus(CityBus bus) {
    if (_selectedGroupKey == null || bus.groupKey != _selectedGroupKey) {
      return false;
    }
    final state = _busStates[bus.stateKey];
    if (state == null || state.speedMps <= 0) {
      return false;
    }
    return state.azimuth != null ||
        (bus.groupKey == _selectedGroupKey && _selectedGeometry != null);
  }

  Marker _osmBusMarker(CityBus bus, DateTime now) {
    final selected = bus.stateKey == _selectedBusKey;
    return Marker(
      point: _pointFor(bus, now),
      width: selected ? 64 : 56,
      height: selected ? 64 : 56,
      child: GestureDetector(
        onTap: () => _selectBus(bus.stateKey),
        child: Opacity(
          opacity: _opacityFor(bus),
          child: BusMapBusMarker(
            color: _colorFor(bus),
            selected: selected,
            label: '${_localeNameFor(bus)} ${bus.bus.id}',
            heading: _headingFor(bus, now),
          ),
        ),
      ),
    );
  }

  /// Identifies a set of markers that does not move between animation ticks.
  String _staticMarkerCacheKey(List<CityBus> buses) {
    final bounds = _visibleBounds;
    final viewportKey = bounds == null
        ? 'uninitialized'
        : [
            bounds.south,
            bounds.west,
            bounds.north,
            bounds.east,
          ].map((coordinate) => coordinate.toStringAsFixed(6)).join(',');
    return staticBusMarkerCacheKey(
      visibleBusIds: buses.map((bus) => bus.stateKey),
      dataGeneration: _snapshotGeneration,
      viewportKey: viewportKey,
      zoom: _zoom,
      filterKey: '$_favoritesOnly|${normalizeRouteQuery(_nameFilter)}',
      selectionKey:
          '${_selectedGroupKey ?? ''}|${_selectedBusKey ?? ''}|${_selectedGeometry?.points.length ?? 0}',
      locale: Localizations.localeOf(context).toLanguageTag(),
    );
  }

  void _syncFlutterMapViewport() {
    if (!mounted) {
      return;
    }
    try {
      final camera = _mapController.camera;
      setState(() {
        _visibleBounds = camera.visibleBounds;
        _zoom = camera.zoom;
      });
    } catch (_) {
      // Camera is unavailable until the map is laid out.
    }
  }

  Widget _buildNativeMap(ThemeData theme, _BusMapDrawSet drawSet) {
    final now = DateTime.now();
    _ensureGoogleIcons(theme, drawSet);
    final geometry = _selectedGeometry;
    final center = _providerCenter(_provider);

    final initial = gmaps.CameraPosition(
      target: toGoogleLatLng(center),
      zoom: _openingZoom,
    );
    final lines = {
      if (geometry != null && geometry.points.length >= 2)
        gmaps.Polyline(
          polylineId: const gmaps.PolylineId('selected-route'),
          points: geometry.points.map(toGoogleLatLng).toList(growable: false),
          color: theme.colorScheme.primary.withValues(alpha: 0.88),
          width: 5,
        ),
    };
    final markers = _buildGoogleMarkers(theme, drawSet, now);
    void cameraMoved(gmaps.CameraPosition position) {
      _zoom = position.zoom;
      _mapBearing.followGoogleMap(position);
    }

    void clearSelection() {
      if (_selectedBusKey != null) _clearSelection();
    }

    if (_useAppleMap) {
      final provider = _provider;
      return AppleBusMap(
        key: ValueKey('apple:${provider.name}'),
        initialPosition: initial,
        markers: markers,
        polylines: lines,
        onCreated: (controller) {
          if (!mounted || _provider != provider) return;
          _appleMapController = controller;
          _mapBearing.resetForNewMap();
          final pending = _pendingAppleMove;
          _pendingAppleMove = null;
          if (pending != null && _pendingFocus == null) {
            controller.move(toGoogleLatLng(pending.point), zoom: pending.zoom);
          }
          _applyPendingFocus();
        },
        onTap: clearSelection,
        onCameraMove: cameraMoved,
        onCameraIdle: (region) {
          if (!mounted || _provider != provider) return;
          setState(() {
            _visibleBounds = LatLngBounds(
              fromGoogleLatLng(region.southwest),
              fromGoogleLatLng(region.northeast),
            );
          });
        },
        onUnavailable: () {
          if (!mounted || _provider != provider) return;
          setState(() {
            _appleUnavailable = true;
            _pendingAppleMove = null;
            _appleMapController = null;
            _visibleBounds = null;
          });
        },
      );
    }
    return gmaps.GoogleMap(
      initialCameraPosition: initial,
      mapType: gmaps.MapType.normal,
      style: googleMapStyleForBrightness(theme.brightness),
      gestureRecognizers: buildGoogleMapGestureRecognizers(),
      // [MapCompass] stands in, where the status chips leave it room.
      compassEnabled: false,
      myLocationButtonEnabled: false,
      mapToolbarEnabled: false,
      zoomControlsEnabled: false,
      polylines: lines,
      markers: markers,
      onMapCreated: (controller) {
        _googleMapController = controller;
        _mapBearing.resetForNewMap();
        unawaited(_syncGoogleViewport());
        _applyPendingFocus();
      },
      onTap: (_) => clearSelection(),
      onCameraMove: cameraMoved,
      onCameraIdle: () {
        if (_isMovingCameraProgrammatically) {
          return;
        }
        unawaited(_syncGoogleViewport());
      },
    );
  }

  Future<void> _syncGoogleViewport() async {
    final controller = _googleMapController;
    if (controller == null) {
      return;
    }
    try {
      final region = await controller.getVisibleRegion();
      final zoom = await controller.getZoomLevel();
      if (!mounted) {
        return;
      }
      setState(() {
        _visibleBounds = LatLngBounds(
          fromGoogleLatLng(region.southwest),
          fromGoogleLatLng(region.northeast),
        );
        _zoom = zoom;
      });
    } catch (_) {
      // The platform view can report before it is ready.
    }
  }

  Set<gmaps.Marker> _buildGoogleMarkers(
    ThemeData theme,
    _BusMapDrawSet drawSet,
    DateTime now,
  ) {
    final buses = drawSet.buses;
    final markers = <gmaps.Marker>{};
    final pixelRatioForClusters = MediaQuery.of(
      context,
    ).devicePixelRatio.clamp(1.0, 3.0).toDouble();
    for (final cluster in drawSet.clusters) {
      final icon =
          _googleClusterIcons[googleClusterIconKey(
            count: cluster.count,
            pixelRatio: pixelRatioForClusters,
          )];
      markers.add(
        gmaps.Marker(
          markerId: gmaps.MarkerId('cluster:${cluster.key}'),
          position: gmaps.LatLng(cluster.lat, cluster.lon),
          consumeTapEvents: true,
          anchor: icon == null ? const Offset(0.5, 1) : const Offset(0.5, 0.5),
          icon:
              icon ??
              gmaps.BitmapDescriptor.defaultMarkerWithHue(
                googleMarkerHueForColor(theme.colorScheme.primaryContainer),
              ),
          infoWindow: gmaps.InfoWindow(
            title: AppLocalizations.of(
              context,
            ).busMapClusterCount(cluster.count),
          ),
          zIndexInt: 1,
          onTap: () => _zoomIntoCluster(cluster),
        ),
      );
    }
    final userLocation = _userLocation;
    if (userLocation != null) {
      final icon = _googleUserLocationIcon;
      markers.add(
        gmaps.Marker(
          markerId: const gmaps.MarkerId('user-location'),
          position: toGoogleLatLng(userLocation),
          anchor: icon == null ? const Offset(0.5, 1) : const Offset(0.5, 0.5),
          icon:
              icon ??
              gmaps.BitmapDescriptor.defaultMarkerWithHue(
                gmaps.BitmapDescriptor.hueAzure,
              ),
          zIndexInt: 4,
        ),
      );
    }

    final selectedBus = _selectedBusKey == null
        ? null
        : _busByKey[_selectedBusKey];
    for (final stop in _selectedStops) {
      final point = toLatLngIfValid(stop.lat, stop.lon);
      if (point == null) {
        continue;
      }
      markers.add(
        gmaps.Marker(
          markerId: gmaps.MarkerId('stop:${stop.stopId}'),
          position: toGoogleLatLng(point),
          consumeTapEvents: true,
          icon: gmaps.BitmapDescriptor.defaultMarkerWithHue(
            gmaps.BitmapDescriptor.hueCyan,
          ),
          infoWindow: gmaps.InfoWindow(
            title: stop.transitName.stationDisplayForLocale(
              Localizations.localeOf(context).toLanguageTag(),
              separator: '\n',
            ),
          ),
          zIndexInt: 1,
          onTap: selectedBus == null
              ? null
              : () => unawaited(_openRouteDetail(selectedBus, stop: stop)),
        ),
      );
    }

    final pixelRatio = MediaQuery.of(
      context,
    ).devicePixelRatio.clamp(1.0, 3.0).toDouble();
    for (final bus in buses) {
      final selected = bus.stateKey == _selectedBusKey;
      final color = _colorFor(bus);
      final position = toGoogleLatLng(_pointFor(bus, now));
      final icon =
          _googleBusIcons[googleBusIconKey(
            color: color,
            selected: selected,
            pixelRatio: pixelRatio,
          )];
      markers.add(
        gmaps.Marker(
          markerId: gmaps.MarkerId('bus:${bus.stateKey}'),
          position: position,
          consumeTapEvents: true,
          // Dimming with alpha rather than a second set of rasterised icons
          // keeps the bitmap cache to one entry per colour.
          alpha: _opacityFor(bus),
          anchor: icon == null ? const Offset(0.5, 1) : const Offset(0.5, 0.5),
          icon:
              icon ??
              gmaps.BitmapDescriptor.defaultMarkerWithHue(
                googleMarkerHueForColor(color),
              ),
          infoWindow: gmaps.InfoWindow(
            title: _localeNameFor(bus),
            snippet: bus.bus.id,
          ),
          zIndexInt: selected ? 3 : 2,
          onTap: () => _selectBus(bus.stateKey),
        ),
      );
      final pointer =
          _googleBusIcons[googleBusHeadingIconKey(
            color: color,
            selected: selected,
            pixelRatio: pixelRatio,
          )];
      // The pointer orbits the badge, so it waits for the badge's bitmap
      // rather than circling the fallback pin.
      if (icon != null && pointer != null) {
        markers.add(
          gmaps.Marker(
            markerId: gmaps.MarkerId('bus-heading:${bus.stateKey}'),
            position: position,
            consumeTapEvents: true,
            alpha: _opacityFor(bus),
            // Flat, so the map keeps it pointing along the street however
            // the camera turns.
            flat: true,
            rotation: normalizeMarkerHeading(_headingFor(bus, now)),
            anchor: const Offset(0.5, 0.5),
            icon: pointer,
            zIndexInt: selected ? 3 : 2,
            onTap: () => _selectBus(bus.stateKey),
          ),
        );
      }
    }
    return markers;
  }

  void _ensureGoogleIcons(ThemeData theme, _BusMapDrawSet drawSet) {
    final pixelRatio = MediaQuery.of(
      context,
    ).devicePixelRatio.clamp(1.0, 3.0).toDouble();
    final clusterRequests = <int>[];
    for (final cluster in drawSet.clusters) {
      final key = googleClusterIconKey(
        count: cluster.count,
        pixelRatio: pixelRatio,
      );
      if (_googleClusterIcons.containsKey(key) ||
          _pendingGoogleClusterIconKeys.contains(key)) {
        continue;
      }
      _pendingGoogleClusterIconKeys.add(key);
      clusterRequests.add(cluster.count);
    }
    if (clusterRequests.isNotEmpty) {
      unawaited(
        _generateGoogleClusterIcons(theme, clusterRequests, pixelRatio),
      );
    }

    final buses = drawSet.buses;
    final requests = <GoogleBusIconRequest>[];
    for (final bus in buses) {
      final color = _colorFor(bus);
      for (final selected in <bool>[false, bus.stateKey == _selectedBusKey]) {
        for (final headingPointer in const <bool>[false, true]) {
          final key = headingPointer
              ? googleBusHeadingIconKey(
                  color: color,
                  selected: selected,
                  pixelRatio: pixelRatio,
                )
              : googleBusIconKey(
                  color: color,
                  selected: selected,
                  pixelRatio: pixelRatio,
                );
          if (_googleBusIcons.containsKey(key) ||
              _pendingGoogleBusIconKeys.contains(key)) {
            continue;
          }
          _pendingGoogleBusIconKeys.add(key);
          requests.add(
            GoogleBusIconRequest(
              key: key,
              color: color,
              selected: selected,
              pixelRatio: pixelRatio,
              headingPointer: headingPointer,
            ),
          );
        }
      }
    }
    if (requests.isNotEmpty) {
      unawaited(_generateGoogleBusIcons(requests));
    }
    if (_userLocation != null &&
        _googleUserLocationIcon == null &&
        !_isGeneratingGoogleUserLocationIcon) {
      _isGeneratingGoogleUserLocationIcon = true;
      unawaited(_generateGoogleUserLocationIcon(pixelRatio));
    }
  }

  Future<void> _generateGoogleBusIcons(
    List<GoogleBusIconRequest> requests,
  ) async {
    final generated = <String, gmaps.BitmapDescriptor>{};
    try {
      for (final request in requests) {
        final bytes = await drawGoogleBusIcon(request);
        generated[request.key] = gmaps.BitmapDescriptor.bytes(
          bytes,
          imagePixelRatio: request.pixelRatio,
          width: request.logicalSize,
          height: request.logicalSize,
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          for (final request in requests) {
            _pendingGoogleBusIconKeys.remove(request.key);
          }
          _googleBusIcons.addAll(generated);
        });
      }
    }
  }

  Future<void> _generateGoogleClusterIcons(
    ThemeData theme,
    List<int> counts,
    double pixelRatio,
  ) async {
    final generated = <String, gmaps.BitmapDescriptor>{};
    final keys = <String>[];
    try {
      for (final count in counts) {
        final key = googleClusterIconKey(count: count, pixelRatio: pixelRatio);
        keys.add(key);
        final bytes = await drawGoogleClusterIcon(
          count: count,
          pixelRatio: pixelRatio,
          background: theme.colorScheme.primaryContainer,
          foreground: theme.colorScheme.onPrimaryContainer,
          border: theme.colorScheme.surface,
        );
        final size = clusterMarkerSize(count);
        generated[key] = gmaps.BitmapDescriptor.bytes(
          bytes,
          imagePixelRatio: pixelRatio,
          width: size,
          height: size,
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _pendingGoogleClusterIconKeys.removeAll(keys);
          _googleClusterIcons.addAll(generated);
        });
      }
    }
  }

  Future<void> _generateGoogleUserLocationIcon(double pixelRatio) async {
    try {
      final Uint8List bytes = await drawGoogleUserLocationIcon(pixelRatio);
      if (!mounted) {
        return;
      }
      setState(() {
        _googleUserLocationIcon = gmaps.BitmapDescriptor.bytes(
          bytes,
          imagePixelRatio: pixelRatio,
          width: GoogleUserLocationIconRequest.baseLogicalSize,
          height: GoogleUserLocationIconRequest.baseLogicalSize,
        );
      });
    } finally {
      _isGeneratingGoogleUserLocationIcon = false;
    }
  }
}

/// What one frame of the map should draw.
///
/// Zoomed in these are all individual buses; zoomed out most of them collapse
/// into [clusters] and only the watched route stays drawn bus by bus.
class _BusMapDrawSet {
  const _BusMapDrawSet({
    required this.buses,
    required this.clusters,
    required this.matchingBusCount,
  });

  final List<CityBus> buses;
  final List<BusCluster> clusters;
  final int matchingBusCount;

  int get clusteredBusCount =>
      clusters.fold(0, (total, cluster) => total + cluster.count);
}

/// A stop on the route being watched. Deliberately plain: the city map has no
/// ETA to show, so the badge the route sheet uses would be an empty promise.
class _RouteStopDot extends StatelessWidget {
  const _RouteStopDot({required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: name,
      child: Center(
        child: Container(
          width: 14,
          height: 14,
          decoration: BoxDecoration(
            color: colorScheme.surface,
            shape: BoxShape.circle,
            border: Border.all(color: colorScheme.primary, width: 3),
          ),
        ),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({
    required this.icon,
    required this.label,
    this.onTap,
    this.emphasize = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool emphasize;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final background = emphasize
        ? colorScheme.errorContainer
        : colorScheme.surface.withValues(alpha: 0.94);
    final foreground = emphasize
        ? colorScheme.onErrorContainer
        : colorScheme.onSurface;

    return Material(
      color: background,
      elevation: 2,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: foreground),
              const SizedBox(width: 6),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: math.min(
                    260,
                    math.max(0, MediaQuery.sizeOf(context).width - 100),
                  ),
                ),
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(
                    context,
                  ).textTheme.labelLarge?.copyWith(color: foreground),
                ),
              ),
              if (onTap != null) ...[
                const SizedBox(width: 4),
                Icon(Icons.chevron_right_rounded, size: 16, color: foreground),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// What the rider sees about the bus they tapped.
/// The selected bus on a phone: a sheet you can drag down out of the way.
///
/// A card pinned over the map looked fine at default text size and buried the
/// map at larger display sizes, where the rider most needs to see where the bus
/// actually is. As a sheet it collapses to a single line, and its stop list
/// becomes reachable without leaving the map.
///
/// Heights are measured rather than guessed at: the collapsed state has to fit
/// one line of the *user's* text size, so the fractions are derived from the
/// real line height instead of a constant that only holds at 1.0x.
/// The sheet's geometry, cached so rebuilds hand the SDK identical values.
///
/// `DraggableScrollableSheet` re-snaps whenever `snapSizes` is a different list
/// *instance* (it compares by identity, see `_replaceExtent`). Building a fresh
/// list each time therefore yanked the sheet back to a snap point whenever
/// anything else on the screen rebuilt — such as the timestamp ticking over
/// while the rider was still dragging.
class _SheetSizes {
  const _SheetSizes({
    required this.available,
    required this.titleHeight,
    required this.hasStops,
    required this.min,
    required this.rest,
    required this.max,
    required this.snapSizes,
  });

  factory _SheetSizes.compute({
    required double available,
    required double titleHeight,
    required bool hasStops,
  }) {
    // Drag handle, one line of the user's own text size, and breathing room.
    final collapsedHeight = 28 + titleHeight * 2.4;
    final min = (collapsedHeight / available).clamp(0.12, 0.5);
    final rest = (min * 2.6).clamp(min, 0.62);
    final max = math.max(hasStops ? 0.78 : rest, rest);
    return _SheetSizes(
      available: available,
      titleHeight: titleHeight,
      hasStops: hasStops,
      min: min,
      rest: rest,
      max: max,
      snapSizes: <double>{min, rest, max}.toList()..sort(),
    );
  }

  final double available;
  final double titleHeight;
  final bool hasStops;
  final double min;
  final double rest;
  final double max;
  final List<double> snapSizes;

  bool matches(double available, double titleHeight, bool hasStops) {
    return this.available == available &&
        this.titleHeight == titleHeight &&
        this.hasStops == hasStops;
  }
}

class _BusMapSelectionSheet extends StatefulWidget {
  const _BusMapSelectionSheet({
    super.key,
    required this.snapshot,
    required this.cityBus,
    required this.state,
    required this.stops,
    required this.pathId,
    required this.onOpenDetail,
    required this.onShowWholeRoute,
    required this.onClose,
    required this.onStopSelected,
  });

  final CityBusSnapshot snapshot;
  final CityBus cityBus;
  final AnimatedBusState? state;
  final List<StopInfo> stops;
  final int? pathId;
  final VoidCallback onOpenDetail;
  final VoidCallback onShowWholeRoute;
  final VoidCallback onClose;
  final ValueChanged<StopInfo> onStopSelected;

  @override
  State<_BusMapSelectionSheet> createState() => _BusMapSelectionSheetState();
}

class _BusMapSelectionSheetState extends State<_BusMapSelectionSheet> {
  _SheetSizes? _sizes;

  _SheetSizes _sizesFor(double available, double titleHeight, bool hasStops) {
    final cached = _sizes;
    if (cached != null && cached.matches(available, titleHeight, hasStops)) {
      return cached;
    }
    final sizes = _SheetSizes.compute(
      available: available,
      titleHeight: titleHeight,
      hasStops: hasStops,
    );
    _sizes = sizes;
    return sizes;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final stops = widget.stops;
    final textScaler = MediaQuery.textScalerOf(context);
    final titleHeight = textScaler.scale(
      theme.textTheme.titleMedium?.fontSize ?? 16,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final sizes = _sizesFor(
          constraints.maxHeight,
          titleHeight,
          stops.isNotEmpty,
        );

        return DraggableScrollableSheet(
          initialChildSize: sizes.rest,
          minChildSize: sizes.min,
          maxChildSize: sizes.max,
          snap: true,
          snapSizes: sizes.snapSizes,
          builder: (context, scrollController) {
            return Material(
              elevation: 8,
              color: theme.colorScheme.surface,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(20),
              ),
              clipBehavior: Clip.antiAlias,
              child: ListView(
                controller: scrollController,
                padding: EdgeInsets.zero,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      margin: const EdgeInsets.only(top: 10, bottom: 6),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.outlineVariant,
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                  _BusMapSelectionCard(
                    snapshot: widget.snapshot,
                    cityBus: widget.cityBus,
                    state: widget.state,
                    stops: stops,
                    pathId: widget.pathId,
                    onOpenDetail: widget.onOpenDetail,
                    onShowWholeRoute: widget.onShowWholeRoute,
                    onClose: widget.onClose,
                    embedded: true,
                  ),
                  if (stops.isNotEmpty) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                      child: Text(
                        l10n.busMapRouteStops,
                        style: theme.textTheme.titleSmall,
                      ),
                    ),
                    for (final stop in stops)
                      ListTile(
                        dense: true,
                        leading: Text('${stop.sequence}'),
                        title: TransitStationName(name: stop.transitName),
                        onTap: () => widget.onStopSelected(stop),
                      ),
                    const SizedBox(height: 12),
                  ],
                ],
              ),
            );
          },
        );
      },
    );
  }
}

Widget _buildSelectionTransition(Widget child, Animation<double> animation) {
  final curvedAnimation = animation.drive(CurveTween(curve: AppMotion.curve));
  return FadeTransition(
    opacity: curvedAnimation,
    child: ScaleTransition(
      scale: Tween<double>(begin: 0.97, end: 1).animate(curvedAnimation),
      alignment: Alignment.bottomCenter,
      child: child,
    ),
  );
}

class _BusMapSelectionCard extends StatelessWidget {
  const _BusMapSelectionCard({
    required this.snapshot,
    required this.cityBus,
    required this.state,
    required this.stops,
    required this.pathId,
    required this.onOpenDetail,
    required this.onShowWholeRoute,
    required this.onClose,
    this.embedded = false,
  });

  final CityBusSnapshot snapshot;
  final CityBus cityBus;
  final AnimatedBusState? state;
  final List<StopInfo> stops;
  final int? pathId;
  final VoidCallback onOpenDetail;
  final VoidCallback onShowWholeRoute;
  final VoidCallback onClose;

  /// True when a sheet already provides the surface and elevation.
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final name = snapshot.transitNameFor(cityBus).displayForLocale(locale);
    final status = state?.status ?? describeBusStatus(cityBus.bus.statusCode);
    final family = snapshot.families[cityBus.routeUid];
    final ambiguous = snapshot.isAmbiguous(cityBus);
    final direction = localizedRouteDirection(
      l10n,
      pathName: stops.isEmpty
          ? null
          : stops.last.transitName.displayForLocale(locale),
      pathId: pathId ?? cityBus.bus.pathId,
      routeName: name,
    );
    final speedKph = cityBus.bus.speedKph;
    final updatedAt = cityBus.bus.updatedAt;

    final body = Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  name,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              IconButton(
                tooltip: l10n.busMapClearSelection,
                icon: const Icon(Icons.close_rounded),
                onPressed: onClose,
              ),
            ],
          ),
          if (direction.isNotEmpty)
            Text(direction, style: theme.textTheme.bodyMedium),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              Chip(
                visualDensity: VisualDensity.compact,
                label: Text(cityBus.bus.id),
              ),
              Chip(
                visualDensity: VisualDensity.compact,
                backgroundColor: status.color,
                label: Text(
                  localizedBusStatus(l10n, status),
                  style: TextStyle(
                    color: status.color.computeLuminance() > 0.45
                        ? Colors.black87
                        : Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (speedKph != null)
                Chip(
                  visualDensity: VisualDensity.compact,
                  label: Text(l10n.speedKilometersPerHour(speedKph.round())),
                ),
              if (updatedAt != null)
                Chip(
                  visualDensity: VisualDensity.compact,
                  label: Text(localizedRelativeTimestamp(l10n, updatedAt)),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            l10n.busMapSameRouteRunning(snapshot.siblingCountFor(cityBus)),
            style: theme.textTheme.bodySmall,
          ),
          if (ambiguous && family != null) ...[
            const SizedBox(height: 6),
            Text(
              family.isBareCode
                  ? l10n.busMapBareRouteCode(cityBus.routeUid)
                  : l10n.busMapAmbiguousFamily(
                      family.transitName.displayForLocale(locale),
                    ),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.outline,
              ),
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.tonalIcon(
                onPressed: onOpenDetail,
                icon: const Icon(Icons.list_alt_rounded),
                label: Text(l10n.busMapRouteDetails),
              ),
              OutlinedButton.icon(
                onPressed: onShowWholeRoute,
                icon: const Icon(Icons.route_rounded),
                label: Text(l10n.busMapShowWholeRoute),
              ),
            ],
          ),
        ],
      ),
    );

    if (embedded) {
      return body;
    }
    return Card(elevation: 6, child: body);
  }
}
