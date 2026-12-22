import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../widgets/ad_banner_widget.dart';
import '../app/bus_app.dart';
import '../core/app_lifecycle_gate.dart';
import '../core/app_route_observer.dart';
import '../widgets/app_content_transition.dart';
import '../core/bus_repository.dart';
import '../core/models.dart';
import '../core/route_direction_label.dart';
import '../core/user_location.dart';
import '../l10n/app_localizations.dart';
import '../l10n/localized_labels.dart';
import 'adaptive_settings_presenter.dart';
import '../widgets/auto_favorited_snack_bar.dart';
import '../widgets/background_image_wrapper.dart';
import '../widgets/bus_map_geometry.dart' show isValidCoordinate;
import '../widgets/eta_badge.dart';
import '../widgets/nearby_catchability_label.dart';
import '../widgets/transit_station_name.dart';
import 'nearby_stop_grouping.dart';
import 'route_detail_navigation.dart';

class NearbyScreen extends StatefulWidget {
  const NearbyScreen({super.key});

  @override
  State<NearbyScreen> createState() => _NearbyScreenState();
}

class _NearbyScreenState extends State<NearbyScreen>
    with WidgetsBindingObserver, RouteAware {
  bool _loading = true;
  String? _error;
  LocationFailure? _locationFailure;
  List<NearbyStopResult> _results = const [];
  Map<String, LiveStopMap> _liveMaps = const {};
  double? _locationAccuracyMeters;
  bool _loadingEtas = false;
  int _requestGeneration = 0;
  int _etaLoadsInFlight = 0;
  int _etaLoadSequence = 0;
  final Map<String, int> _liveMapSequenceByRoute = {};

  // Fresh fixes while the screen is visible keep each row's catch advice in
  // step with the rider walking toward a stop. The stop list itself is not
  // reloaded on each fix.
  StreamSubscription<Position>? _positionSubscription;
  Position? _livePosition;
  // When the newest fix in use was taken; a stream fix older than this (iOS
  // can replay a cached one when the stream starts) is ignored.
  DateTime? _fixTimestamp;
  ModalRoute<dynamic>? _route;
  bool _routeVisible = true;
  bool _appVisible = !appIsInBackground;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadNearbyStops();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route != _route) {
      if (_route != null) appRouteObserver.unsubscribe(this);
      _route = route;
      if (route != null) {
        appRouteObserver.subscribe(this, route);
        _routeVisible = route.isCurrent;
      }
    }
  }

  @override
  void dispose() {
    _stopPositionTracking();
    if (_route != null) appRouteObserver.unsubscribe(this);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // `inactive` still counts as visible (Control Center, a dialog), as in
    // appIsInBackground, so the stream is not torn down and restarted.
    _setVisibility(appVisible: !appIsInBackground);
  }

  @override
  void didPushNext() => _setVisibility(routeVisible: false);

  @override
  void didPopNext() => _setVisibility(routeVisible: true);

  /// Whether the rows are on screen, so their per-second countdowns are worth
  /// running.
  bool get _visible => _routeVisible && _appVisible;

  void _setVisibility({bool? routeVisible, bool? appVisible}) {
    final wasVisible = _visible;
    _routeVisible = routeVisible ?? _routeVisible;
    _appVisible = appVisible ?? _appVisible;
    if (mounted && wasVisible != _visible) {
      // Rebuild so each row's ETA badge and catch label stop or resume their
      // per-second timers.
      setState(() {});
    }
    _syncPositionTracking();
  }

  bool get _shouldTrackPosition =>
      mounted &&
      _visible &&
      !_loading &&
      _error == null &&
      _results.isNotEmpty;

  void _stopPositionTracking() {
    final subscription = _positionSubscription;
    _positionSubscription = null;
    if (subscription != null) unawaited(subscription.cancel());
  }

  void _syncPositionTracking() {
    if (!_shouldTrackPosition) {
      _stopPositionTracking();
      return;
    }
    if (_positionSubscription != null) return;
    try {
      _positionSubscription =
          Geolocator.getPositionStream(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.high,
              distanceFilter: 10,
            ),
          ).listen(
            _onPosition,
            // Keep the advice from the last good fix; Refresh starts again.
            onError: (Object _) {
              _positionSubscription = null;
            },
            // A stream that simply ends must not block a later resubscribe.
            onDone: () {
              _positionSubscription = null;
            },
            cancelOnError: true,
          );
    } catch (_) {
      _positionSubscription = null;
    }
  }

  void _onPosition(Position position) {
    if (!mounted ||
        !isValidCoordinate(position.latitude, position.longitude) ||
        (position.latitude == 0 && position.longitude == 0)) {
      return;
    }
    final newest = _fixTimestamp;
    if (newest != null && position.timestamp.isBefore(newest)) return;
    setState(() {
      _livePosition = position;
      _fixTimestamp = position.timestamp;
      _locationAccuracyMeters = position.accuracy;
    });
  }

  /// The distance used for walking advice: from the latest fix when there is
  /// one, else the distance the stop list was loaded with.
  double _adviceDistanceMeters(NearbyStopResult item) {
    final position = _livePosition;
    final stop = item.stop;
    if (position == null || (stop.lat == 0 && stop.lon == 0)) {
      return item.distanceMeters;
    }
    return Geolocator.distanceBetween(
      position.latitude,
      position.longitude,
      stop.lat,
      stop.lon,
    );
  }

  Future<void> _loadNearbyStops() async {
    final requestGeneration = ++_requestGeneration;
    final controller = AppControllerScope.read(context);
    setState(() {
      _loading = true;
      _error = null;
      _locationFailure = null;
      _liveMaps = const {};
      _locationAccuracyMeters = null;
      _livePosition = null;
      _fixTimestamp = null;
      _liveMapSequenceByRoute.clear();
      _etaLoadsInFlight = 0;
      _loadingEtas = false;
    });

    try {
      final position = await resolveUserPosition();
      final results = await controller.getNearbyStops(
        latitude: position.latitude,
        longitude: position.longitude,
      );

      if (!mounted || requestGeneration != _requestGeneration) {
        return;
      }
      setState(() {
        _results = results;
        // The estimator treats a missing or invalid accuracy as unknown.
        _locationAccuracyMeters = position.accuracy;
        _fixTimestamp = position.timestamp;
      });

      unawaited(_loadEtas(results, requestGeneration: requestGeneration));
      // Phase 2: fill every visible stop group, then load any ETAs that were
      // not already embedded by the station endpoint. Seed ETA loading runs in
      // parallel so slow station-group completion cannot delay first arrivals.
      unawaited(
        _completeNearbyStops(
          position: position,
          seedResults: results,
          requestGeneration: requestGeneration,
        ),
      );
    } catch (error) {
      if (!mounted || requestGeneration != _requestGeneration) {
        return;
      }
      setState(() {
        _results = const [];
        _error = localizedFriendlyError(AppLocalizations.of(context), error);
        _locationFailure = error is LocationFailure ? error : null;
      });
    } finally {
      if (mounted && requestGeneration == _requestGeneration) {
        setState(() {
          _loading = false;
        });
        _syncPositionTracking();
      }
    }
  }

  Future<void> _completeNearbyStops({
    required Position position,
    required List<NearbyStopResult> seedResults,
    required int requestGeneration,
  }) async {
    if (seedResults.isEmpty ||
        !mounted ||
        requestGeneration != _requestGeneration) {
      return;
    }

    final controller = AppControllerScope.read(context);

    var completedResults = seedResults;
    try {
      completedResults = await controller.completeNearbyStopGroups(
        latitude: position.latitude,
        longitude: position.longitude,
        seedResults: seedResults,
      );
    } catch (_) {
      // Group completion is an enhancement. Keep the seed list usable when a
      // downloaded database or station lookup becomes unavailable.
    }

    if (!mounted || requestGeneration != _requestGeneration) {
      return;
    }
    final mergedResults = _preserveEmbeddedEtas(completedResults, _results);
    setState(() {
      _results = mergedResults;
    });
    await _loadEtas(mergedResults, requestGeneration: requestGeneration);
  }

  bool _hasEmbeddedLiveData(StopInfo stop) {
    return stop.sec != null ||
        (stop.msg?.trim().isNotEmpty ?? false) ||
        (stop.t?.trim().isNotEmpty ?? false) ||
        stop.buses.isNotEmpty ||
        stop.etas.isNotEmpty;
  }

  Future<void> _loadEtas(
    List<NearbyStopResult> results, {
    required int requestGeneration,
  }) async {
    if (!mounted || requestGeneration != _requestGeneration) {
      return;
    }

    final controller = AppControllerScope.read(context);

    final routeIds = results
        .where((result) => !_hasEmbeddedLiveData(result.stop))
        .map((result) => result.route.routeId)
        .toSet()
        .toList(growable: false);
    if (routeIds.isEmpty) {
      return;
    }

    final loadSequence = ++_etaLoadSequence;
    _etaLoadsInFlight += 1;
    setState(() => _loadingEtas = true);
    Map<String, LiveStopMap> liveMaps = const {};
    try {
      try {
        liveMaps = await controller.repository.getBatchLiveStopMaps(routeIds);
      } catch (_) {}

      final missingRouteIds = routeIds
          .map((routeId) => routeId.trim())
          .where((routeId) => !liveMaps.containsKey(routeId))
          .toSet();
      if (missingRouteIds.isNotEmpty) {
        final fallbackEntries = await Future.wait(
          missingRouteIds.map((routeId) async {
            try {
              final liveMap = await controller.repository.getLiveStopMap(
                routeId,
              );
              return MapEntry(routeId, liveMap);
            } catch (_) {
              return null;
            }
          }),
        );
        final merged = Map<String, LiveStopMap>.from(liveMaps);
        for (final entry in fallbackEntries) {
          if (entry != null) {
            merged[entry.key] = entry.value;
          }
        }
        liveMaps = merged;
      }

      if (!mounted || requestGeneration != _requestGeneration) {
        return;
      }
      setState(() {
        final merged = Map<String, LiveStopMap>.from(_liveMaps);
        for (final entry in liveMaps.entries) {
          if (loadSequence >= (_liveMapSequenceByRoute[entry.key] ?? 0)) {
            merged[entry.key] = entry.value;
            _liveMapSequenceByRoute[entry.key] = loadSequence;
          }
        }
        _liveMaps = merged;
      });
    } finally {
      if (mounted && requestGeneration == _requestGeneration) {
        _etaLoadsInFlight -= 1;
        setState(() {
          _loadingEtas = _etaLoadsInFlight > 0;
        });
      }
    }
  }

  List<NearbyStopResult> _preserveEmbeddedEtas(
    List<NearbyStopResult> completed,
    List<NearbyStopResult> current,
  ) {
    final currentByKey = {
      for (final item in current) _nearbyResultKey(item): item,
    };
    return completed
        .map((item) {
          final previous = currentByKey[_nearbyResultKey(item)];
          if (previous == null ||
              _hasEmbeddedLiveData(item.stop) ||
              !_hasEmbeddedLiveData(previous.stop)) {
            return item;
          }
          return NearbyStopResult(
            route: item.route,
            stop: previous.stop,
            distanceMeters: item.distanceMeters,
          );
        })
        .toList(growable: false);
  }

  String _nearbyResultKey(NearbyStopResult item) {
    final stopId = item.stop.rawStopId?.trim().isNotEmpty == true
        ? item.stop.rawStopId!.trim()
        : item.stop.stopId.toString();
    return '${item.route.routeId.trim()}:${item.stop.pathId}:$stopId';
  }

  StopInfo _liveStop(NearbyStopResult item) {
    final liveMap = _liveMaps[item.route.routeId.trim()];
    final payload = liveMap?['${item.stop.pathId}:${item.stop.stopId}'];
    if (payload == null) {
      return item.stop;
    }
    return payload.replaceRealtimeFor(item.stop);
  }

  // Returns the minute-of-day if the message starts with HH:MM, else null.
  int? _messageEtaMinutes(StopInfo stop) {
    final message = stop.msg?.trim();
    if (message == null || message.isEmpty) {
      return null;
    }
    final match = RegExp(r'^(\d{1,2}):(\d{2})').firstMatch(message);
    if (match == null) {
      return null;
    }
    final hour = int.tryParse(match.group(1)!);
    final minute = int.tryParse(match.group(2)!);
    if (hour == null || minute == null) {
      return null;
    }
    return hour * 60 + minute;
  }

  // Bucket 0: sec ETA  1: HH:MM message  2: other message  3: no data
  int _etaBucket(StopInfo stop) {
    if (stop.sec != null) {
      return 0;
    }
    if (_messageEtaMinutes(stop) != null) {
      return 1;
    }
    if (stop.msg?.trim().isNotEmpty ?? false) {
      return 2;
    }
    return 3;
  }

  int _compareByEta(NearbyStopResult a, NearbyStopResult b) {
    final aStop = _liveStop(a);
    final bStop = _liveStop(b);
    final aBucket = _etaBucket(aStop);
    final bBucket = _etaBucket(bStop);
    if (aBucket != bBucket) {
      return aBucket.compareTo(bBucket);
    }
    final aSec = aStop.sec;
    final bSec = bStop.sec;
    if (aSec != null && bSec != null && aSec != bSec) {
      return aSec.compareTo(bSec);
    }
    final aMin = _messageEtaMinutes(aStop);
    final bMin = _messageEtaMinutes(bStop);
    if (aMin != null && bMin != null && aMin != bMin) {
      return aMin.compareTo(bMin);
    }
    return a.route.routeKey.compareTo(b.route.routeKey);
  }

  List<NearbyStopGroup> _buildGroups(String locale) =>
      groupNearbyStops(_results, locale: locale, compareRoutes: _compareByEta);

  /// One route row inside a physical stop-side section.
  Widget _buildRouteRow(
    ThemeData theme,
    NearbyRouteRow row, {
    required bool alwaysShowSeconds,
  }) {
    final item = row.result;
    final liveStop = _liveStop(item);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final providerLabel = busProviderFromString(
      item.route.sourceProvider,
    ).label;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => _openRoute(item),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(
            children: [
              EtaBadge(
                stop: liveStop,
                countDown: _visible,
                alwaysShowSeconds: alwaysShowSeconds,
                size: 44,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.route.transitName.displayForLocale(locale),
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      providerLabel,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    NearbyCatchabilityLabel(
                      stop: liveStop,
                      distanceMeters: _adviceDistanceMeters(item),
                      locationAccuracyMeters: _locationAccuracyMeters,
                      active: _visible,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSideSection(
    ThemeData theme,
    NearbyStopSideGroup side, {
    required bool alwaysShowSeconds,
  }) {
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: theme.colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(14),
      ),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: TransitDirectionLabel(
                  label: side.directionLabel,
                  textAlign: TextAlign.start,
                  primaryStyle: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Chip(
                avatar: const Icon(Icons.directions_walk_rounded, size: 16),
                label: Text(formatDistance(side.distanceMeters)),
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
              ),
            ],
          ),
          const SizedBox(height: 2),
          for (var index = 0; index < side.routes.length; index++) ...[
            if (index > 0) const Divider(height: 1),
            _buildRouteRow(
              theme,
              side.routes[index],
              alwaysShowSeconds: alwaysShowSeconds,
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _openRoute(NearbyStopResult item) async {
    final controller = AppControllerScope.read(context);
    final routeProvider = busProviderFromString(item.route.sourceProvider);
    unawaited(() async {
      final autoFavorited = await controller.recordRouteSelection(
        provider: routeProvider,
        routeKey: item.route.routeKey,
        routeName: item.route.routeName,
        source: 'nearby',
        pathId: item.stop.pathId,
        stopId: item.stop.stopId,
        stopName: item.stop.stopName,
      );
      if (mounted && autoFavorited != null) {
        showAutoFavoritedSnackBar(context, controller, autoFavorited);
      }
    }());
    await openRouteDetailPage(
      context,
      routeKey: item.route.routeKey,
      provider: routeProvider,
      routeIdHint: item.route.routeId,
      routeNameHint: item.route.routeName,
      initialPathId: item.stop.pathId,
      initialStopId: item.stop.stopId,
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppControllerScope.of(context);
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final hasNearbyBackgroundImage = hasBackgroundImageForPage(
      controller.settings,
      pageKey: 'nearby',
    );
    final groups = _buildGroups(locale);
    // Windows reports an ordinary denial even when it will not prompt again.
    // A route or database failure still belongs in YABus settings.
    final failure = _locationFailure;
    final denied =
        !kIsWeb &&
        failure != null &&
        failure.permissionDenied &&
        !failure.deniedForever;
    final useLocationSettings =
        failure?.serviceDisabled == true ||
        (denied && defaultTargetPlatform == TargetPlatform.windows);
    final useAppSettings =
        failure?.deniedForever == true ||
        (denied &&
            (defaultTargetPlatform == TargetPlatform.android ||
                defaultTargetPlatform == TargetPlatform.iOS));

    return BackgroundImageWrapper(
      pageKey: 'nearby',
      child: Scaffold(
        backgroundColor: hasNearbyBackgroundImage ? Colors.transparent : null,
        appBar: AppBar(
          title: Text(l10n.nearbyTitle),
          actions: [
            IconButton(
              tooltip: l10n.commonRefresh,
              onPressed: _loading ? null : _loadNearbyStops,
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        body: AppContentTransition(
          state: _loading
              ? 'loading'
              : _error != null
              ? 'error'
              : groups.isEmpty
              ? 'empty'
              : 'content',
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_error!, textAlign: TextAlign.center),
                        const SizedBox(height: 16),
                        Wrap(
                          spacing: 12,
                          runSpacing: 12,
                          alignment: WrapAlignment.center,
                          children: [
                            FilledButton(
                              onPressed: _loadNearbyStops,
                              child: Text(l10n.commonRetry),
                            ),
                            OutlinedButton(
                              onPressed: useLocationSettings
                                  ? () => unawaited(
                                      Geolocator.openLocationSettings(),
                                    )
                                  : useAppSettings
                                  ? () =>
                                        unawaited(Geolocator.openAppSettings())
                                  : () => openAdaptiveSettingsScreen(context),
                              child: Text(
                                useLocationSettings
                                    ? l10n.nearbyLocationSettings
                                    : useAppSettings
                                    ? l10n.nearbyPermissionSettings
                                    : l10n.commonOpenSettings,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                )
              : groups.isEmpty
              ? Center(child: Text(l10n.nearbyEmpty))
              : Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 760),
                    child: ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                      itemCount: groups.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                      itemBuilder: (context, index) {
                        final group = groups[index];
                        return Column(
                          children: [
                            Card(
                              child: Padding(
                                padding: const EdgeInsets.all(16),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Container(
                                          width: 52,
                                          height: 52,
                                          alignment: Alignment.center,
                                          decoration: BoxDecoration(
                                            color: theme
                                                .colorScheme
                                                .primaryContainer,
                                            borderRadius: BorderRadius.circular(
                                              16,
                                            ),
                                          ),
                                          child: Icon(
                                            Icons.directions_bus_rounded,
                                            color: theme
                                                .colorScheme
                                                .onPrimaryContainer,
                                          ),
                                        ),
                                        const SizedBox(width: 14),
                                        Expanded(
                                          child: TransitStationName(
                                            name: group
                                                .sides
                                                .first
                                                .routes
                                                .first
                                                .result
                                                .stop
                                                .transitName,
                                            primaryStyle: theme
                                                .textTheme
                                                .titleMedium
                                                ?.copyWith(
                                                  fontWeight: FontWeight.w700,
                                                ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    if (_loadingEtas) ...[
                                      const SizedBox(height: 10),
                                      const LinearProgressIndicator(
                                        minHeight: 2,
                                      ),
                                    ],
                                    const SizedBox(height: 8),
                                    for (
                                      var sideIndex = 0;
                                      sideIndex < group.sides.length;
                                      sideIndex++
                                    ) ...[
                                      if (sideIndex > 0)
                                        const SizedBox(height: 10),
                                      _buildSideSection(
                                        theme,
                                        group.sides[sideIndex],
                                        alwaysShowSeconds: controller
                                            .settings
                                            .alwaysShowSeconds,
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                            if (index == groups.length - 1)
                              const AdBannerWidget(
                                minimumDensity: 2,
                                isInline: true,
                              ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}
