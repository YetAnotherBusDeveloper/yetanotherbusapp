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
import '../widgets/transit_station_name.dart';
import 'nearby_stop_grouping.dart';
import 'route_detail_navigation.dart';

class NearbyScreen extends StatefulWidget {
  const NearbyScreen({super.key});

  @override
  State<NearbyScreen> createState() => _NearbyScreenState();
}

class _NearbyApproachDialog extends StatefulWidget {
  const _NearbyApproachDialog({
    required this.item,
    required this.liveStop,
    required this.position,
    required this.bike,
  });

  final NearbyStopResult item;
  final StopInfo Function() liveStop;
  final Position position;
  final Future<YouBikeApproach?> bike;

  @override
  State<_NearbyApproachDialog> createState() => _NearbyApproachDialogState();
}

class _NearbyApproachDialogState extends State<_NearbyApproachDialog> {
  Timer? _etaTimer;

  @override
  void initState() {
    super.initState();
    _etaTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      setState(() {});
    });
  }

  @override
  void dispose() {
    _etaTimer?.cancel();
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
    final isChinese = AppLocalizations.of(context).localeName.startsWith('zh');
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(isChinese ? '無法開啟地圖。' : 'Could not open maps.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final isChinese = l10n.localeName.startsWith('zh');
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final item = widget.item;
    final stop = item.stop;
    final position = widget.position;
    final liveStop = widget.liveStop();
    final now = DateTime.now();
    final userPoint = '${position.latitude},${position.longitude}';
    final stopPoint = '${stop.lat},${stop.lon}';
    String timeAndStatus(int seconds) {
      final assessment = estimateStopTravelCatchability(
        liveStop,
        travelSeconds: seconds,
        locationAccuracyMeters: position.accuracy,
        now: now,
      );
      final minutes = seconds <= 60 ? 1 : (seconds / 60).ceil();
      final time = isChinese ? '約 $minutes 分鐘' : 'About $minutes min';
      if (assessment == null) return time;
      final status = switch (assessment.status) {
        CatchabilityStatus.likely => l10n.nearbyCatchLikely(
          assessment.remainingMinutes ?? 0,
        ),
        CatchabilityStatus.possible => isChinese ? '可能來得及' : 'Might make it',
        CatchabilityStatus.unlikely =>
          isChinese ? '可能來不及，建議搭乘下一班' : 'May miss it; try the next bus',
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
      title: Text(isChinese ? '步行或騎 YouBike 前往' : 'Walk or take YouBike'),
      scrollable: true,
      content: SizedBox(
        width: 420,
        child: FutureBuilder<YouBikeApproach?>(
          future: widget.bike,
          builder: (context, snapshot) {
            final approach = snapshot.data;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${stop.transitName.displayForLocale(locale)} · ${item.route.transitName.displayForLocale(locale)}',
                  style: theme.textTheme.titleSmall,
                ),
                const SizedBox(height: 16),
                Text(
                  isChinese ? '步行' : 'Walking',
                  style: theme.textTheme.titleMedium,
                ),
                Text(
                  timeAndStatus(estimateWalkingSeconds(item.distanceMeters)),
                ),
                directionsButton(
                  isChinese ? '步行前往站牌' : 'Walk to bus stop',
                  userPoint,
                  stopPoint,
                  'walking',
                ),
                const Divider(height: 24),
                Text(l10n.transitYouBike, style: theme.textTheme.titleMedium),
                if (snapshot.connectionState != ConnectionState.done)
                  const LinearProgressIndicator()
                else if (snapshot.hasError)
                  Text(
                    isChinese
                        ? '暫時無法取得 YouBike 即時資料。'
                        : 'Live YouBike availability could not be loaded.',
                  )
                else if (approach == null)
                  Text(
                    isChinese
                        ? '附近沒有同時可借車及還車的站點組合。'
                        : 'No nearby pair has both a bike to rent and a dock to return it.',
                  )
                else ...[
                  Text(timeAndStatus(approach.travelSeconds)),
                  const SizedBox(height: 8),
                  Text(
                    '${isChinese ? '借車' : 'Pickup'}: ${stationSummary(approach.pickup)}',
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '${isChinese ? '還車' : 'Drop-off'}: ${stationSummary(approach.dropoff)}',
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      directionsButton(
                        isChinese ? '走去借車' : 'Walk to pickup',
                        userPoint,
                        '${approach.pickup.lat},${approach.pickup.lon}',
                        'walking',
                      ),
                      directionsButton(
                        isChinese ? '騎車去還車' : 'Cycle to drop-off',
                        '${approach.pickup.lat},${approach.pickup.lon}',
                        '${approach.dropoff.lat},${approach.dropoff.lon}',
                        'bicycling',
                      ),
                      directionsButton(
                        isChinese ? '從還車點走到站牌' : 'Walk from dock to stop',
                        '${approach.dropoff.lat},${approach.dropoff.lon}',
                        stopPoint,
                        'walking',
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 12),
                Text(
                  isChinese
                      ? '時間為估算，含借車及還車時間。車輛與空位可能變動。'
                      : 'Times are approximate and include rental and return. Bikes and docks may become unavailable.',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            );
          },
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

class _CatchabilityLabel extends StatefulWidget {
  const _CatchabilityLabel({
    required this.stop,
    required this.distanceMeters,
    required this.locationAccuracyMeters,
  });

  final StopInfo stop;
  final double distanceMeters;
  final double? locationAccuracyMeters;

  @override
  State<_CatchabilityLabel> createState() => _CatchabilityLabelState();
}

class _CatchabilityLabelState extends State<_CatchabilityLabel> {
  Timer? _expiryTimer;

  @override
  void initState() {
    super.initState();
    _scheduleExpiry();
  }

  @override
  void didUpdateWidget(_CatchabilityLabel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.stop != widget.stop) _scheduleExpiry();
  }

  // Drop the estimate at the moment the ETA badge beside it goes stale, even
  // if no refresh rebuilds the row.
  void _scheduleExpiry() {
    _expiryTimer?.cancel();
    final updatedAt = stopRealtimeUpdatedAt(widget.stop);
    if (updatedAt == null) return;
    final remaining = updatedAt
        .add(maxRealtimeStopAge)
        .difference(DateTime.now());
    if (remaining.isNegative) return;
    _expiryTimer = Timer(remaining + const Duration(milliseconds: 1), () {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _expiryTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final assessment = estimateStopCatchability(
      widget.stop,
      distanceMeters: widget.distanceMeters,
      locationAccuracyMeters: widget.locationAccuracyMeters,
    );
    if (assessment == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final (icon, color, message) = switch (assessment.status) {
      CatchabilityStatus.likely => (
        Icons.directions_walk_rounded,
        theme.colorScheme.tertiary,
        l10n.nearbyCatchLikely(assessment.remainingMinutes ?? 0),
      ),
      CatchabilityStatus.possible => (
        Icons.access_time_rounded,
        theme.colorScheme.primary,
        l10n.nearbyCatchPossible(assessment.walkingMinutes ?? 0),
      ),
      CatchabilityStatus.unlikely => (
        Icons.warning_amber_rounded,
        theme.colorScheme.error,
        l10n.nearbyCatchUnlikely(assessment.walkingMinutes ?? 0),
      ),
      CatchabilityStatus.departed => (
        Icons.directions_bus_filled_rounded,
        theme.colorScheme.onSurfaceVariant,
        l10n.nearbyCatchDeparted,
      ),
    };

    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Tooltip(
        message: '$message\n${l10n.nearbyCatchHint}',
        child: Row(
          children: [
            Icon(icon, size: 15, color: color),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                message,
                style: theme.textTheme.labelSmall?.copyWith(color: color),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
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
    return item.stop.copyWith(
      sec: payload.sec,
      msg: payload.msg,
      t: payload.t,
      etaReferenceAt: payload.etaReferenceAt,
      buses: payload.buses,
      etas: payload.etas,
    );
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
                    _CatchabilityLabel(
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
                  tooltip: l10n.localeName.startsWith('zh')
                      ? '比較步行與 YouBike'
                      : 'Compare walking and YouBike',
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
    final bike = loadYouBikeApproach(
      startLat: position.latitude,
      startLon: position.longitude,
      stopLat: item.stop.lat,
      stopLon: item.stop.lon,
    );
    unawaited(
      showDialog<void>(
        context: context,
        builder: (_) => _NearbyApproachDialog(
          item: item,
          liveStop: () => _liveStop(item),
          position: position,
          bike: bike,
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
