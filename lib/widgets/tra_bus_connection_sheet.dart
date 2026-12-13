import 'dart:async';

import 'package:flutter/material.dart';

import '../app/bus_app.dart';
import '../core/bus_repository.dart';
import '../core/models.dart';
import '../core/tra_bus_connection.dart';
import '../core/transit_repository.dart';
import '../l10n/app_localizations.dart';
import '../l10n/localized_labels.dart';
import '../screens/route_detail_navigation.dart';

Future<void> showTraBusConnections(
  BuildContext context, {
  required TraOdTrain train,
  required RailStation destination,
  required DateTime scheduled,
  required TransitRepository repository,
  required DateTime Function() clock,
}) async {
  final buses = AppControllerScope.read(context).repository;
  final result = await showModalBottomSheet<NearbyStopResult>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => FractionallySizedBox(
      heightFactor: 0.78,
      child: TraBusConnectionSheet(
        train: train,
        destination: destination,
        scheduled: scheduled,
        repository: repository,
        buses: buses,
        clock: clock,
      ),
    ),
  );
  if (!context.mounted || result == null) return;
  await openRouteDetailPage(
    context,
    routeKey: result.route.routeKey,
    provider: busProviderFromString(result.route.sourceProvider),
    routeIdHint: result.route.routeId,
    routeNameHint: result.route.routeName,
    initialPathId: result.stop.pathId,
    initialStopId: result.stop.stopId,
  );
}

class TraBusConnectionSheet extends StatefulWidget {
  const TraBusConnectionSheet({
    super.key,
    required this.train,
    required this.destination,
    required this.scheduled,
    required this.repository,
    required this.buses,
    this.clock = DateTime.now,
  });
  final RailStation destination;
  final TraOdTrain train;
  final DateTime scheduled;
  final TransitRepository repository;
  final BusRepository buses;
  final DateTime Function() clock;
  @override
  State<TraBusConnectionSheet> createState() => _TraBusConnectionSheetState();
}

class _TraBusConnectionSheetState extends State<TraBusConnectionSheet>
    with WidgetsBindingObserver {
  Timer? _timer;
  DateTime? _requestedAt;
  TraArrival? _arrival;
  bool _loading = false;
  bool _failed = false;
  late final _provider = nearestBusProvider(
    latitude: widget.destination.lat,
    longitude: widget.destination.lon,
  );
  List<NearbyStopResult> _stops = const [];
  BatchLiveStopMap _live = const {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _repaint();
  }

  bool get _expired =>
      _requestedAt != null &&
      widget.clock().difference(_requestedAt!) >= traConnectionLifetime;

  void _repaint() {
    if (!mounted) return;
    if (_expired) _timer?.cancel();
    setState(() {});
  }

  Future<void> _load() async {
    if (_loading) return;
    _timer?.cancel();
    setState(() {
      _loading = true;
      _failed = false;
      _arrival = null;
      _stops = const [];
      _live = const {};
      _requestedAt = widget.clock();
    });
    final station = widget.destination;
    try {
      if (!canCheckTraConnection(widget.scheduled, widget.clock()) ||
          !isTraConnectionPoint(station.lat, station.lon)) {
        return;
      }
      final board = await widget.repository
          .getTraLiveBoard(station.stationId)
          .catchError((_) => const <TraLiveBoardEntry>[]);
      if (!mounted) return;
      _arrival = traArrivalForConnection(
        train: widget.train,
        destination: station,
        scheduled: widget.scheduled,
        board: board,
        now: widget.clock(),
      );
      if (_arrival == null || _expired) return;
      final nearby = await widget.buses.fetchNearbyStops(
        provider: _provider,
        latitude: station.lat,
        longitude: station.lon,
        radiusMeters: traConnectionRadius,
        limit: traConnectionLimit,
      );
      if (!mounted || _expired) return;
      _stops = traConnectionStops(nearby, _provider);
      final ids = _stops.map((s) => s.route.routeId).toSet().toList();
      if (ids.isNotEmpty) _live = await widget.buses.getBatchLiveStopMaps(ids);
    } catch (_) {
      _failed = true;
    } finally {
      if (mounted) {
        setState(() => _loading = false);
        // Re-evaluate ages and transfer margins without polling the network.
        if (_arrival != null && !_failed && !_expired) {
          _timer = Timer.periodic(
            const Duration(seconds: 5),
            (_) => _repaint(),
          );
        }
      }
    }
  }

  String _time(DateTime at) {
    const offset = Duration(hours: 8);
    final wall = at.toUtc().add(offset);
    final today = widget.clock().toUtc().add(offset);
    final day = wall.day == today.day ? '' : '${wall.month}/${wall.day} ';
    return '$day${wall.hour.toString().padLeft(2, '0')}:${wall.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final now = widget.clock();
    final station = widget.destination;
    final en = l.localeName.startsWith('en') && station.nameEn.isNotEmpty;
    final train = _arrival;
    final connections = train == null || _expired || _loading
        ? const <TraBusConnection>[]
        : traBusConnections(
            trainArrival: train.at,
            stops: _stops,
            live: _live,
            now: now,
          );
    return SafeArea(
      top: false,
      child: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  l.traBusTitle(
                    widget.train.trainNo,
                    en ? station.nameEn : station.name,
                  ),
                  style: theme.textTheme.titleLarge,
                ),
              ),
              IconButton(
                onPressed: _loading ? null : _load,
                tooltip: l.commonRefresh,
                icon: const Icon(Icons.refresh_rounded),
              ),
              IconButton(
                onPressed: () => Navigator.pop(context),
                tooltip: l.commonClose,
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (_loading)
            const LinearProgressIndicator()
          else if (_expired)
            Text(l.traBusExpired)
          else if (_failed)
            Text(l.traBusUnavailable)
          else if (train == null)
            Text(l.traBusMismatch)
          else ...[
            Text(
              train.delayMinutes == null
                  ? l.traBusScheduled(_time(train.at))
                  : l.traBusDelayed(train.delayMinutes!, _time(train.at)),
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 8),
            Text(
              l.traBusInfo(localizedBusProvider(l, _provider)),
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            if (connections.isEmpty)
              Text(l.traBusEmpty)
            else
              for (final c in connections) _option(c, l, theme),
          ],
        ],
      ),
    );
  }

  Widget _option(TraBusConnection c, AppLocalizations l, ThemeData theme) {
    final route = c.item.route;
    final stop = c.item.stop;
    final direction = localizedRouteDirectionForRoute(
      l,
      route: route,
      pathId: stop.pathId,
    );
    final name = route.transitName.displayForLocale(l.localeName);
    final waitingAt = stop.transitName.stationDisplayForLocale(l.localeName);
    final arrival = c.followingBus
        ? l.traBusLater(_time(c.arrival))
        : l.traBusArrival(_time(c.arrival));
    final status = switch (c.rank) {
      0 => l.traBusMargin(c.margin.inMinutes),
      1 => l.traBusTight,
      _ => l.traBusMiss,
    };
    return Card(
      child: ListTile(
        key: ValueKey('tra-bus-${route.routeId}-${stop.pathId}-${stop.stopId}'),
        title: Text('$name · $direction\n$waitingAt'),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l.traBusWalk(c.item.distanceMeters.ceil(), c.walkMinutes)),
            Text(
              '$arrival · $status',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: c.rank == 0
                    ? theme.colorScheme.primary
                    : theme.colorScheme.onSurface,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => Navigator.pop(context, c.item),
      ),
    );
  }
}
