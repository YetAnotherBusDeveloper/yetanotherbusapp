import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../app/app_theme.dart';
import '../app/bus_app.dart';
import '../core/app_controller.dart';
import '../core/app_lifecycle_gate.dart';
import '../core/app_motion.dart';
import '../core/haptic_feedback_service.dart';
import '../core/models.dart';
import '../core/nearest_city.dart';
import '../l10n/app_localizations.dart';
import '../l10n/localized_labels.dart';
import 'bus_minutes.dart';
import 'transit_station_name.dart';

/// The bus stops around [position] with their next buses, each with a heart
/// that saves the whole station. For people who have nothing saved yet, on the
/// home screen and at the end of the first launch.
class NearbyStationPicker extends StatefulWidget {
  const NearbyStationPicker({
    required this.position,
    this.maxStations = 5,
    this.isCard = true,
    this.onOpen,
    super.key,
  });

  final Position position;
  final int maxStations;

  /// Whether the list has a ground of its own.
  final bool isCard;

  /// Opens a tapped station. Without it, a tap anywhere on a card saves it.
  final void Function(StationPassbyData station)? onOpen;

  @override
  State<NearbyStationPicker> createState() => _NearbyStationPickerState();
}

class _NearbyStationPickerState extends State<NearbyStationPicker> {
  static const _refreshInterval = Duration(seconds: 20);

  /// How many stations to ask about. Some may have no bus, and each one is a
  /// request.
  static const _candidates = 6;

  List<({StationPassbyData station, double distance})>? _stations;

  /// Hearts that were just tapped. They change at once, while saving also
  /// refreshes the widgets and the watch.
  final _tapped = <String, bool>{};
  bool _failed = false;
  bool _loadedOffline = false;
  bool _visible = true;
  int _request = 0;
  Timer? _refreshTimer;

  BusProvider get _provider => nearestBusProvider(
    latitude: widget.position.latitude,
    longitude: widget.position.longitude,
  );

  @override
  void initState() {
    super.initState();
    _refreshTimer = Timer.periodic(_refreshInterval, (_) {
      if (_visible && !appIsInBackground) unawaited(_refreshTimes());
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible = TickerMode.valuesOf(context).enabled;
    // The server lists only 50 rows, which one busy stop can fill on its own.
    // Look again once the city has been downloaded.
    final offline = AppControllerScope.of(context).isDatabaseReady(_provider);
    if (_request == 0 ||
        offline &&
            !_loadedOffline &&
            (_stations?.length ?? 0) < widget.maxStations) {
      _loadedOffline = offline;
      unawaited(_load());
    }
  }

  @override
  void didUpdateWidget(NearbyStationPicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.position != widget.position) unawaited(_load());
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final controller = AppControllerScope.read(context);
    final provider = _provider;
    final request = ++_request;
    try {
      var nearby = const <NearbyStopResult>[];
      for (final radius in const [500.0, 1500.0]) {
        nearby = await controller.getNearbyStops(
          latitude: widget.position.latitude,
          longitude: widget.position.longitude,
          provider: provider,
          radiusMeters: radius,
          limit: 400,
        );
        if (nearby.isNotEmpty) break;
      }
      final nearestByName = <String, NearbyStopResult>{};
      for (final result in nearby) {
        if (result.stop.rawStopId?.trim().isNotEmpty == true) {
          nearestByName.putIfAbsent(result.stop.stopName, () => result);
        }
      }
      final loaded = await Future.wait(
        nearestByName.values.take(_candidates).map((result) async {
          try {
            final station = await controller.repository.resolveStation(
              result.stop.rawStopId!,
              provider: provider,
            );
            return station == null
                ? null
                : (station: station, distance: result.distanceMeters);
          } catch (_) {
            return null;
          }
        }),
      );
      if (!mounted || request != _request) return;
      final seen = <String>{};
      final stations = [
        for (final entry in loaded)
          if (entry != null && seen.add(entry.station.stationId)) entry,
      ];
      setState(() {
        _failed = stations.isEmpty && nearestByName.isNotEmpty;
        // A second, fuller look must not empty the list it was to extend.
        if (stations.isNotEmpty || _stations == null) _stations = stations;
      });
    } catch (_) {
      if (!mounted || request != _request) return;
      setState(() => _failed = _stations?.isNotEmpty != true);
    }
  }

  /// The nearest stations with a bus on its way. Those without one only take up
  /// room, unless there is nothing else, as at night.
  List<({StationPassbyData station, double distance})> _worthShowing(
    List<({StationPassbyData station, double distance})> stations,
  ) {
    final controller = AppControllerScope.read(context);
    final busy = [
      for (final entry in stations)
        if (_tapped.containsKey(entry.station.stationId) ||
            isFavoriteStation(controller, entry.station) ||
            nextStationArrivals(entry.station).isNotEmpty)
          entry,
    ];
    final isQuiet = stations.every(
      (entry) => nextStationArrivals(entry.station).isEmpty,
    );
    return (isQuiet ? stations : busy).take(widget.maxStations).toList();
  }

  Future<void> _refreshTimes() async {
    final stations = _stations;
    if (stations == null || stations.isEmpty) return;
    final repository = AppControllerScope.read(context).repository;
    final request = _request;
    final updated = await Future.wait(
      stations.map((entry) async {
        try {
          final station = await repository.getStationPassby(
            entry.station.stationId,
            provider: entry.station.provider,
          );
          return (station: station ?? entry.station, distance: entry.distance);
        } catch (_) {
          return entry;
        }
      }),
    );
    if (mounted && request == _request) setState(() => _stations = updated);
  }

  Future<void> _toggle(StationPassbyData station) async {
    final id = station.stationId;
    if (_tapped.containsKey(id)) return;
    final controller = AppControllerScope.read(context);
    setState(() => _tapped[id] = !isFavoriteStation(controller, station));
    final favorite = FavoriteStation(
      provider: station.provider,
      stationId: station.stationId,
      stationName: station.stationName,
    );
    unawaited(AppHaptics.lightImpact());
    try {
      await toggleFavoriteStation(controller, favorite);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            localizedFriendlyError(AppLocalizations.of(context), error),
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _tapped.remove(id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppControllerScope.of(context);
    final l10n = AppLocalizations.of(context);
    final stations = _stations;
    if (_failed) {
      return _PickerMessage(
        text: l10n.tryAgainLater,
        action: TextButton(
          onPressed: () {
            setState(() {
              _failed = false;
              _stations = null;
            });
            unawaited(_load());
          },
          child: Text(l10n.commonRetry),
        ),
      );
    }
    if (stations == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 48),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (stations.isEmpty) return _PickerMessage(text: l10n.nearbyEmpty);
    final theme = Theme.of(context);
    final inset = widget.isCard ? 18.0 : 0.0;
    final shown = _worthShowing(stations);
    // Late in the evening, once is enough to say it.
    final allQuiet = shown.every(
      (entry) => nextStationArrivals(entry.station).isEmpty,
    );
    return Material(
      color: widget.isCard
          ? theme.cardTheme.color ?? theme.colorScheme.surface
          : Colors.transparent,
      borderRadius: BorderRadius.circular(
        widget.isCard ? theme.look.cardRadius ?? 24 : 0,
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (allQuiet)
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 4),
              child: Text(
                l10n.favoriteNoUpcomingArrivals,
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          for (final (index, entry) in shown.indexed) ...[
            if (index > 0)
              Divider(
                height: 1,
                indent: inset,
                endIndent: inset,
                color: theme.colorScheme.outlineVariant.withValues(alpha: .5),
              ),
            _StationRow(
              station: entry.station,
              distance: entry.distance,
              saysNothingComes: !allQuiet,
              saved:
                  _tapped[entry.station.stationId] ??
                  isFavoriteStation(controller, entry.station),
              onToggle: () => _toggle(entry.station),
              onOpen: widget.onOpen == null
                  ? null
                  : () => widget.onOpen!(entry.station),
            ),
          ],
        ],
      ),
    );
  }
}

class _PickerMessage extends StatelessWidget {
  const _PickerMessage({required this.text, this.action});

  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 32),
      child: Column(
        children: [
          Text(
            text,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          ?action,
        ],
      ),
    );
  }
}

/// Until a bus that is only known by the time on its schedule, such as 22:16.
int? _untilDeparture(StopInfo stop, DateTime now) {
  final time = RegExp(
    r'^(\d{1,2}):(\d{2})$',
  ).firstMatch(stop.msg?.trim() ?? '');
  if (time == null) return null;
  // Taiwan has no summer time, and the phone may be in another country.
  final here = now.toUtc().add(const Duration(hours: 8));
  final minutes =
      int.parse(time[1]!) * 60 +
      int.parse(time[2]!) -
      (here.hour * 60 + here.minute);
  // One that has just left is late. Anything else before now is tomorrow.
  return (minutes < -30 ? minutes + 24 * 60 : math.max(0, minutes)) * 60;
}

/// The next bus of each route at a station, soonest first.
List<StationRouteArrival> nextStationArrivals(StationPassbyData station) {
  final now = DateTime.now();
  final soonest = <String, (int, StationRouteArrival)>{};
  for (final arrival in station.routes) {
    final stop = arrival.result.matchedStop;
    final seconds = effectiveStopEtaSeconds(stop) ?? _untilDeparture(stop, now);
    if (seconds == null || seconds < 0) continue;
    final best = soonest[arrival.result.route.routeName];
    if (best == null || seconds < best.$1) {
      soonest[arrival.result.route.routeName] = (seconds, arrival);
    }
  }
  final arrivals = soonest.values.toList()
    ..sort((left, right) => left.$1.compareTo(right.$1));
  return [for (final (_, arrival) in arrivals) arrival];
}

/// A stop with its next buses in one line, and a heart.
class _StationRow extends StatelessWidget {
  const _StationRow({
    required this.station,
    required this.distance,
    required this.saysNothingComes,
    required this.saved,
    required this.onToggle,
    required this.onOpen,
  });

  final StationPassbyData station;
  final double distance;
  final bool saysNothingComes;
  final bool saved;
  final VoidCallback onToggle;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final arrivals = nextStationArrivals(station).take(2);
    final quiet = theme.textTheme.bodyMedium?.copyWith(
      color: colors.onSurfaceVariant,
    );
    return InkWell(
      onTap: onOpen ?? onToggle,
      // The heart already says what a tap on the row does.
      excludeFromSemantics: onOpen == null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 15, 8, 16),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Flexible(
                        child: TransitStationName(
                          name: station.transitName,
                          primaryStyle: theme.textTheme.titleMedium?.copyWith(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(formatDistance(distance), style: quiet),
                    ],
                  ),
                  if (arrivals.isNotEmpty || saysNothingComes)
                    const SizedBox(height: 9),
                  if (arrivals.isEmpty && saysNothingComes)
                    Text(l10n.favoriteNoUpcomingArrivals, style: quiet)
                  else if (arrivals.isNotEmpty)
                    Wrap(
                      spacing: 22,
                      runSpacing: 8,
                      children: [
                        for (final arrival in arrivals)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: Text(
                                  arrival.result.route.transitName
                                      .displayForLocale(locale),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontSize: 20,
                                    fontWeight: FontWeight.w800,
                                    color: colors.onSurface,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              _MinutesChip(arrival.result.matchedStop),
                            ],
                          ),
                      ],
                    ),
                ],
              ),
            ),
            MergeSemantics(
              child: Semantics(
                label: station.stationName,
                toggled: saved,
                child: IconButton(
                  tooltip: l10n.routeDetailFavoriteStation,
                  onPressed: onToggle,
                  iconSize: 28,
                  icon: AnimatedSwitcher(
                    duration: AppMotion.duration(context),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: const Threshold(1),
                    transitionBuilder: (child, animation) =>
                        ScaleTransition(scale: animation, child: child),
                    child: Icon(
                      saved
                          ? Icons.favorite_rounded
                          : Icons.favorite_border_rounded,
                      key: ValueKey(saved),
                      color: saved
                          ? favoriteHeartColor(theme.brightness)
                          : colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Filled, so that the minutes are not read as a part of the route's number.
class _MinutesChip extends StatelessWidget {
  const _MinutesChip(this.stop);

  final StopInfo stop;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = BusMinutes.colorFor(effectiveStopEtaSeconds(stop), theme);
    final isCalm = color == theme.colorScheme.onSurface;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: isCalm
            ? theme.colorScheme.primaryContainer
            : color.withValues(alpha: .2),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        child: BusMinutes(
          stop: stop,
          size: 19,
          color: isCalm ? theme.colorScheme.onPrimaryContainer : null,
        ),
      ),
    );
  }
}

/// Readable on the cards of both themes.
Color favoriteHeartColor(Brightness brightness) => brightness == Brightness.dark
    ? const Color(0xFFFF6B8F)
    : const Color(0xFFD81B52);

bool isFavoriteStation(AppController controller, StationPassbyData station) =>
    controller.favoriteGroupNames.any(
      (group) => controller
          .favoritesInGroup(group)
          .any(
            (item) =>
                item is FavoriteStation &&
                item.provider == station.provider &&
                item.stationId == station.stationId,
          ),
    );

/// Saves [favorite], or removes it from every group it is in.
Future<void> toggleFavoriteStation(
  AppController controller,
  FavoriteStation favorite,
) async {
  await controller.ensureFavoritesReady();
  final groups = controller.favoriteGroupNames;
  final holding = [
    for (final group in groups)
      if (controller.favoritesInGroup(group).any(favorite.sameAs)) group,
  ];
  if (holding.isNotEmpty) {
    for (final group in holding) {
      await controller.removeFavoriteItem(group, favorite);
    }
    return;
  }

  var target = groups
      .where((group) => controller.favoriteGroupKind(group).accepts(favorite))
      .firstOrNull;
  if (target == null) {
    target = AppController.defaultFavoriteGroupName;
    for (var number = 2; groups.contains(target); number++) {
      target = '${AppController.defaultFavoriteGroupName} $number';
    }
    // Mixed, so that the first single stop or route saved later fits in too.
    await controller.addFavoriteGroup(target!, kind: FavoriteGroupKind.mixed);
  }
  await controller.addFavoriteItem(favorite, groupName: target);
}
