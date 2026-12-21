import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:url_launcher/url_launcher.dart';

import '../widgets/ad_banner_widget.dart';
import '../app/bus_app.dart';
import '../widgets/app_content_transition.dart';
import '../core/bus_repository.dart';
import '../core/catchability_estimator.dart';
import '../core/models.dart';
import '../core/route_direction_label.dart';
import '../core/transit_repository.dart';
import '../core/user_location.dart';
import '../core/you_bike_approach.dart';
import '../l10n/app_localizations.dart';
import '../l10n/localized_labels.dart';
import 'adaptive_settings_presenter.dart';
import '../widgets/auto_favorited_snack_bar.dart';
import '../widgets/background_image_wrapper.dart';
import '../widgets/eta_badge.dart';
import '../widgets/nearby_catchability_label.dart';
import '../widgets/transit_station_name.dart';
import 'nearby_stop_grouping.dart';
import 'route_detail_navigation.dart';

class NearbyScreen extends StatefulWidget {
  const NearbyScreen({super.key, this.bikeRepository});

  final TransitRepository? bikeRepository;

  @override
  State<NearbyScreen> createState() => _NearbyScreenState();
}

class _NearbyApproachDialog extends StatefulWidget {
  const _NearbyApproachDialog({
    required this.item,
    required this.liveStop,
    required this.position,
    required this.loadBike,
  });

  final NearbyStopResult item;
  final StopInfo? Function() liveStop;
  final Position position;
  final Future<YouBikeApproach?> Function() loadBike;

  @override
  State<_NearbyApproachDialog> createState() => _NearbyApproachDialogState();
}

class _NearbyApproachDialogState extends State<_NearbyApproachDialog> {
  Timer? _etaTimer;
  Timer? _bikeRefreshTimer;
  Timer? _bikeExpiryTimer;
  YouBikeApproach? _approach;
  bool _bikeLoading = false;
  bool _bikeFailed = false;
  bool _bikeExpired = false;

  @override
  void initState() {
    super.initState();
    _etaTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      setState(() {});
    });
    unawaited(_refreshBike());
    _bikeRefreshTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (ModalRoute.of(context)?.isCurrent == true) unawaited(_refreshBike());
    });
  }

  Future<void> _refreshBike() async {
    if (_bikeLoading) return;
    setState(() => _bikeLoading = true);
    try {
      final approach = await widget.loadBike();
      if (!mounted) return;
      _bikeExpiryTimer?.cancel();
      final now = DateTime.now();
      final expiry = approach?.availabilityExpiresAt(now);
      final expired = approach != null && !approach.hasCurrentAvailability(now);
      setState(() {
        _approach = approach;
        _bikeFailed = false;
        _bikeExpired = expired;
      });
      if (expiry != null && !expired) {
        _bikeExpiryTimer = Timer(
          expiry.difference(now) + const Duration(milliseconds: 1),
          () => setState(() => _bikeExpired = true),
        );
      }
    } catch (_) {
      if (mounted) setState(() => _bikeFailed = true);
    } finally {
      if (mounted) setState(() => _bikeLoading = false);
    }
  }

  @override
  void dispose() {
    _etaTimer?.cancel();
    _bikeRefreshTimer?.cancel();
    _bikeExpiryTimer?.cancel();
    super.dispose();
  }

  String _stationName(BikeStation station, bool isChinese) =>
      !isChinese && station.nameEn.isNotEmpty ? station.nameEn : station.name;

  Future<void> _openDirections(
    BuildContext context,
    String origin,
    String destination,
    String mode,
  ) async {
    final uri = Uri.https('www.google.com', '/maps/dir/', {
      'api': '1',
      'origin': origin,
      'destination': destination,
      'travelmode': mode,
    });
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {}
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(AppLocalizations.of(context).nearbyApproachMapsFailed),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final isChinese = Localizations.localeOf(context).languageCode == 'zh';
    final approach = _approach;
    final item = widget.item;
    final stop = item.stop;
    final position = widget.position;
    final liveStop = widget.liveStop();
    final now = DateTime.now();
    final userPoint = '${position.latitude},${position.longitude}';
    final stopPoint = '${stop.lat},${stop.lon}';
    String timeAndStatus(int seconds) {
      final minutes = seconds <= 60 ? 1 : (seconds / 60).ceil();
      final time = l10n.nearbyApproachMinutes(minutes);
      if (liveStop == null) return time;
      final assessment = estimateStopTravelCatchability(
        liveStop,
        travelSeconds: seconds,
        locationAccuracyMeters: position.accuracy,
        now: now,
      );
      if (assessment == null) return time;
      final status = switch (assessment.status) {
        CatchabilityStatus.likely => l10n.nearbyCatchLikely(
          assessment.remainingMinutes ?? 0,
        ),
        CatchabilityStatus.possible => l10n.nearbyApproachPossible,
        CatchabilityStatus.unlikely => l10n.nearbyApproachUnlikely,
        CatchabilityStatus.departed => l10n.nearbyCatchDeparted,
      };
      return '$time · $status';
    }

    Widget directionsButton(
      String label,
      String origin,
      String destination,
      String mode,
    ) => OutlinedButton(
      onPressed: () => _openDirections(context, origin, destination, mode),
      child: Text(label),
    );

    String stationSummary(BikeStation station) =>
        '${_stationName(station, isChinese)}\n'
        '${l10n.youBikeAvailability(station.availableRentGeneral, station.availableRentElectric, station.availableReturn)}';

    return AlertDialog(
      title: Text(l10n.nearbyApproachTitle),
      scrollable: true,
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${stop.transitName.displayForLocale(locale)} · ${item.route.transitName.displayForLocale(locale)}',
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 16),
            Text(
              l10n.nearbyApproachWalking,
              style: theme.textTheme.titleMedium,
            ),
            Text(timeAndStatus(estimateWalkingSeconds(item.distanceMeters))),
            directionsButton(
              l10n.nearbyApproachWalkToStop,
              userPoint,
              stopPoint,
              'walking',
            ),
            const Divider(height: 24),
            Text(l10n.transitYouBike, style: theme.textTheme.titleMedium),
            if (_bikeLoading && approach == null)
              const LinearProgressIndicator()
            else if (_bikeExpired)
              Text(l10n.nearbyApproachExpired)
            else if (_bikeFailed && approach == null)
              Text(l10n.nearbyApproachLoadFailed)
            else if (approach == null)
              Text(l10n.nearbyApproachNoBike)
            else ...[
              Text(timeAndStatus(approach.travelSeconds)),
              const SizedBox(height: 8),
              Text(l10n.nearbyApproachPickup(stationSummary(approach.pickup))),
              const SizedBox(height: 6),
              Text(
                l10n.nearbyApproachDropoff(stationSummary(approach.dropoff)),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  directionsButton(
                    l10n.nearbyApproachWalkToPickup,
                    userPoint,
                    '${approach.pickup.lat},${approach.pickup.lon}',
                    'walking',
                  ),
                  directionsButton(
                    l10n.nearbyApproachCycleToDropoff,
                    '${approach.pickup.lat},${approach.pickup.lon}',
                    '${approach.dropoff.lat},${approach.dropoff.lon}',
                    'bicycling',
                  ),
                  directionsButton(
                    l10n.nearbyApproachWalkFromDock,
                    '${approach.dropoff.lat},${approach.dropoff.lon}',
                    stopPoint,
                    'walking',
                  ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            Text(l10n.nearbyApproachHint, style: theme.textTheme.bodySmall),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.commonClose),
        ),
      ],
    );
  }
}

class _NearbyScreenState extends State<NearbyScreen> {
  bool _loading = true;
  String? _error;
  LocationFailure? _locationFailure;
  List<NearbyStopResult> _results = const [];
  Map<String, LiveStopMap> _liveMaps = const {};
  Position? _position;
  bool _loadingEtas = false;
  int _requestGeneration = 0;
  int _etaLoadsInFlight = 0;
  int _etaLoadSequence = 0;
  final Map<String, int> _liveMapSequenceByRoute = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadNearbyStops();
    });
  }

  Future<void> _loadNearbyStops() async {
    final requestGeneration = ++_requestGeneration;
    final controller = AppControllerScope.read(context);
    setState(() {
      _loading = true;
      _error = null;
      _locationFailure = null;
      _liveMaps = const {};
      _position = null;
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
        _position = position;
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
    final l10n = AppLocalizations.of(context);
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
                countDown: true,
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
                      distanceMeters: item.distanceMeters,
                      locationAccuracyMeters: _position?.accuracy,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (_position != null && item.stop.lat != 0 && item.stop.lon != 0)
                IconButton(
                  tooltip: l10n.nearbyApproachCompare,
                  icon: const Icon(Icons.directions_bike_rounded),
                  onPressed: () => _showApproach(item, _position!),
                ),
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

  void _showApproach(NearbyStopResult item, Position position) {
    // Station expansion can replace the seed while the dialog is open.
    // Read the same row as the list; another platform is not a substitute.
    final key = _nearbyResultKey(item);
    var results = _results;
    NearbyStopResult? selected = item;
    StopInfo? liveStop() {
      if (!mounted) return null;
      if (!identical(results, _results)) {
        results = _results;
        selected =
            results
                .where((current) => _nearbyResultKey(current) == key)
                .firstOrNull ??
            _findApproachStopAlias(item, results);
      }
      final current = selected;
      return current == null ? null : _liveStop(current);
    }

    unawaited(
      showDialog<void>(
        context: context,
        builder: (_) => _NearbyApproachDialog(
          item: item,
          liveStop: liveStop,
          position: position,
          loadBike: () => loadYouBikeApproach(
            startLat: position.latitude,
            startLon: position.longitude,
            stopLat: item.stop.lat,
            stopLon: item.stop.lon,
            repository: widget.bikeRepository,
          ),
        ),
      ),
    );
  }

  NearbyStopResult? _findApproachStopAlias(
    NearbyStopResult seed,
    List<NearbyStopResult> results,
  ) {
    final stop = seed.stop;
    if (stop.sequence <= 0) return null;
    NearbyStopResult? alias;
    for (final item in results) {
      final candidate = item.stop;
      if (item.route.routeId.trim() != seed.route.routeId.trim() ||
          candidate.pathId != stop.pathId ||
          candidate.sequence != stop.sequence ||
          candidate.stopName != stop.stopName ||
          Geolocator.distanceBetween(
                stop.lat,
                stop.lon,
                candidate.lat,
                candidate.lon,
              ) >
              5) {
        continue;
      }
      if (alias != null) return null;
      alias = item;
    }
    return alias;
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
                              onPressed:
                                  _locationFailure?.serviceDisabled == true
                                  ? () => unawaited(
                                      Geolocator.openLocationSettings(),
                                    )
                                  : _locationFailure?.deniedForever == true
                                  ? () =>
                                        unawaited(Geolocator.openAppSettings())
                                  : () => openAdaptiveSettingsScreen(context),
                              child: Text(
                                _locationFailure?.serviceDisabled == true
                                    ? l10n.nearbyLocationSettings
                                    : _locationFailure?.deniedForever == true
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
