import 'app_loading.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../app/bus_app.dart';
import '../core/app_controller.dart';
import '../core/app_lifecycle_gate.dart';
import '../core/app_motion.dart';
import '../core/haptic_feedback_service.dart';
import '../core/models.dart';
import '../core/nearest_city.dart';
import '../l10n/app_localizations.dart';
import '../l10n/localized_labels.dart';
import 'eta_badge.dart';
import 'transit_station_name.dart';

/// The bus stops around [position] with their next buses, each with a heart
/// that saves the whole station. For people who have nothing saved yet, on the
/// home screen and at the end of the first launch.
class NearbyStationPicker extends StatefulWidget {
  const NearbyStationPicker({
    required this.position,
    this.maxStations = 5,
    this.onOpen,
    super.key,
  });

  final Position position;
  final int maxStations;

  /// Opens a tapped station. Without it, a tap anywhere on a card saves it.
  final void Function(StationPassbyData station)? onOpen;

  @override
  State<NearbyStationPicker> createState() => _NearbyStationPickerState();
}

class _NearbyStationPickerState extends State<NearbyStationPicker> {
  static const _refreshInterval = Duration(seconds: 20);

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
        nearestByName.values.take(widget.maxStations).map((result) async {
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
        child: AppLoadingIndicator(),
      );
    }
    if (stations.isEmpty) return _PickerMessage(text: l10n.nearbyEmpty);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, entry) in stations.indexed) ...[
          if (index > 0) const SizedBox(height: 8),
          _StationCard(
            station: entry.station,
            distance: entry.distance,
            saved:
                _tapped[entry.station.stationId] ??
                isFavoriteStation(controller, entry.station),
            alwaysShowSeconds: controller.settings.alwaysShowSeconds,
            onToggle: () => _toggle(entry.station),
            onOpen: widget.onOpen == null
                ? null
                : () => widget.onOpen!(entry.station),
          ),
        ],
      ],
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

class _StationCard extends StatelessWidget {
  const _StationCard({
    required this.station,
    required this.distance,
    required this.saved,
    required this.alwaysShowSeconds,
    required this.onToggle,
    required this.onOpen,
  });

  final StationPassbyData station;
  final double distance;
  final bool saved;
  final bool alwaysShowSeconds;
  final VoidCallback onToggle;
  final VoidCallback? onOpen;

  /// The next bus of each route, soonest first.
  List<StationRouteArrival> _nextArrivals() {
    final soonest = <String, (int, StationRouteArrival)>{};
    for (final arrival in station.routes) {
      final seconds = effectiveStopEtaSeconds(arrival.result.matchedStop);
      if (seconds == null || seconds < 0) continue;
      final best = soonest[arrival.result.route.routeName];
      if (best == null || seconds < best.$1) {
        soonest[arrival.result.route.routeName] = (seconds, arrival);
      }
    }
    final arrivals = soonest.values.toList()
      ..sort((left, right) => left.$1.compareTo(right.$1));
    return [for (final (_, arrival) in arrivals.take(3)) arrival];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final arrivals = _nextArrivals();
    final quiet = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
    );
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: saved
            ? BorderSide(color: colors.primary, width: 2)
            : BorderSide(color: colors.outlineVariant),
      ),
      child: InkWell(
        onTap: onOpen ?? onToggle,
        // The heart already says what a tap on the card does.
        excludeFromSemantics: onOpen == null,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 6, 8, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 10,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        TransitStationName(
                          name: station.transitName,
                          primaryMaxLines: 2,
                          primaryStyle: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.directions_walk_rounded,
                              size: 15,
                              color: colors.primary,
                            ),
                            const SizedBox(width: 2),
                            Text(formatDistance(distance), style: quiet),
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
              const SizedBox(height: 4),
              if (arrivals.isEmpty)
                Text(l10n.favoriteNoUpcomingArrivals, style: quiet)
              else
                Wrap(
                  spacing: 16,
                  runSpacing: 8,
                  children: [
                    for (final arrival in arrivals)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          EtaBadge(
                            stop: arrival.result.matchedStop,
                            alwaysShowSeconds: alwaysShowSeconds,
                            size: 40,
                          ),
                          const SizedBox(width: 7),
                          Flexible(
                            child: Text(
                              arrival.result.route.transitName.displayForLocale(
                                locale,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
            ],
          ),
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
