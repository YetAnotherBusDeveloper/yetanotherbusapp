import 'dart:async';

import 'package:flutter/material.dart';

import '../app/bus_app.dart';
import '../core/models.dart';
import '../core/plate_search.dart';
import '../core/transit_name.dart';
import '../l10n/app_localizations.dart';
import '../l10n/localized_labels.dart';
import '../widgets/feature_route.dart';
import 'bus_map_screen.dart';
import 'route_detail_navigation.dart';

/// Finds the bus with a given plate and the route it is running right now.
///
/// Fetch a single regional snapshot at a time. On web, general route search
/// spans every region, so reusing that scope would fan out across the country.
/// Only a deliberate tap on a specific vehicle looks up its route details.
class PlateSearchScreen extends StatelessWidget {
  const PlateSearchScreen({
    this.providers,
    this.loadSnapshot,
    this.now,
    super.key,
  });

  /// Test seam: override the scope. Otherwise start in the current region.
  final List<BusProvider>? providers;

  /// Test seam: how a city's snapshot is fetched. Defaults to the repository.
  final CitySnapshotLoader? loadSnapshot;

  /// Test seam: the clock used to age displayed reports without polling.
  final DateTime Function()? now;

  @override
  Widget build(BuildContext context) => FeatureRoute(
    feature: AppFeature.plateSearch,
    child: _ActivePlateSearchScreen(this),
  );
}

class _ActivePlateSearchScreen extends StatefulWidget {
  const _ActivePlateSearchScreen(this.page);
  final PlateSearchScreen page;

  @override
  State<_ActivePlateSearchScreen> createState() => _PlateSearchScreenState();
}

class _PlateSearchScreenState extends State<_ActivePlateSearchScreen> {
  final _controller = TextEditingController();
  PlateSearchIndex? _index;
  BusProvider? _region;
  bool _loading = true;
  int _loadSerial = 0;
  Timer? _staleTimer;

  DateTime _now() => widget.page.now?.call() ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    if (widget.page.providers == null) {
      _region = AppControllerScope.read(context).settings.provider;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_load()));
  }

  @override
  void dispose() {
    _staleTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _switchRegion(BusProvider region) {
    if (region == _region) return;
    _staleTimer?.cancel();
    setState(() {
      _region = region;
      _index = null;
    });
    unawaited(_load());
  }

  CitySnapshotLoader _loader() {
    final explicit = widget.page.loadSnapshot;
    if (explicit != null) return explicit;
    return AppControllerScope.read(context).repository.getCityRealtimeBuses;
  }

  Future<void> _load() async {
    if (!mounted) return;
    final serial = ++_loadSerial;
    final providers = widget.page.providers ?? [_region!];
    final loader = _loader();
    setState(() => _loading = true);
    final index = await loadPlateSearchIndex(providers, loader);
    if (!mounted || serial != _loadSerial) return;
    setState(() {
      _index = index;
      _loading = false;
    });
    _scheduleStaleUpdate();
  }

  // Snapshots are fetched only on entry or refresh. Age the currently matching
  // results locally, including their stale labels and their order in the list.
  void _scheduleStaleUpdate() {
    _staleTimer?.cancel();
    final now = _now();
    final results = searchBusesByPlate(
      _index?.snapshots ?? const [],
      _controller.text,
      now: now,
    );
    DateTime? next;
    for (final result in results) {
      if (result.isStale(now)) continue;
      // The staleness check uses a strict > comparison.
      final becomesStale = result.reportedAt!
          .add(plateReportStaleAfter)
          .add(const Duration(milliseconds: 1));
      if (next == null || becomesStale.isBefore(next)) next = becomesStale;
    }
    if (next == null) return;
    _staleTimer = Timer(next.difference(now), () {
      if (!mounted) return;
      setState(() {});
      _scheduleStaleUpdate();
    });
  }

  Future<void> _openRoute(PlateSearchResult result) async {
    final routeId = result.detailRouteId;
    if (routeId == null) {
      return _openMap(result);
    }
    final controller = AppControllerScope.read(context);
    await openRouteDetailPage(
      context,
      routeKey: controller.repository.routeKeyForRouteId(routeId),
      provider: result.provider,
      routeIdHint: routeId,
      routeNameHint: result.routeName,
      initialPathId: result.pathId,
    );
  }

  Future<void> _openMap(PlateSearchResult result) {
    return Navigator.of(context).push(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: 'bus_map'),
        builder: (_) => BusMapScreen(
          initialProvider: result.provider,
          initialFocusStateKey: result.cityBus.stateKey,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final query = _controller.text;
    final index = _index;

    Widget body;
    if (_loading && index == null) {
      body = const Center(child: CircularProgressIndicator());
    } else if (index != null && index.allFailed) {
      body = _Message(
        key: const ValueKey('plate-search-load-failed'),
        icon: Icons.cloud_off_rounded,
        text: l10n.plateSearchLoadFailed,
        action: FilledButton.tonal(
          onPressed: _load,
          child: Text(l10n.commonRetry),
        ),
      );
    } else if (index != null && index.snapshots.isEmpty) {
      body = _Message(
        key: const ValueKey('plate-search-no-feed'),
        icon: Icons.location_off_outlined,
        text: l10n.plateSearchNoFeed,
      );
    } else if (normalizePlate(query).isEmpty) {
      body = _Message(
        key: const ValueKey('plate-search-prompt'),
        icon: Icons.pin_outlined,
        text: l10n.plateSearchPrompt,
      );
    } else {
      final now = _now();
      final results = searchBusesByPlate(
        index?.snapshots ?? const [],
        query,
        now: now,
      );
      if (results.isEmpty) {
        body = _Message(
          key: const ValueKey('plate-search-empty'),
          icon: Icons.search_off_rounded,
          text: l10n.plateSearchNoResults,
        );
      } else {
        body = ListView.separated(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          itemCount: results.length,
          separatorBuilder: (context, index) => const SizedBox(height: 8),
          itemBuilder: (context, i) => _ResultCard(
            result: results[i],
            now: _now,
            onOpenRoute: () => unawaited(_openRoute(results[i])),
            onOpenMap: () => unawaited(_openMap(results[i])),
          ),
        );
      }
    }

    return Scaffold(
      appBar: AppBar(
        title: _region == null
            ? Text(l10n.plateSearchTitle)
            : PopupMenuButton<BusProvider>(
                key: const ValueKey('plate-search-region'),
                tooltip: l10n.busMapSwitchRegion,
                onSelected: _switchRegion,
                initialValue: _region,
                itemBuilder: (_) => [
                  for (final provider in BusProvider.values)
                    CheckedPopupMenuItem(
                      value: provider,
                      checked: provider == _region,
                      child: Text(localizedBusProvider(l10n, provider)),
                    ),
                ],
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        localizedBusProvider(l10n, _region!),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const Icon(Icons.arrow_drop_down),
                  ],
                ),
              ),
        actions: [
          IconButton(
            tooltip: l10n.commonRefresh,
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: TextField(
                  key: const ValueKey('plate-search-field'),
                  controller: _controller,
                  autofocus: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  textCapitalization: TextCapitalization.characters,
                  textInputAction: TextInputAction.search,
                  onChanged: (_) {
                    setState(() {});
                    _scheduleStaleUpdate();
                  },
                  decoration: InputDecoration(
                    labelText: l10n.plateSearchTitle,
                    prefixIcon: const Icon(Icons.pin_outlined),
                    hintText: l10n.plateSearchHint,
                  ),
                ),
              ),
              if (index != null && (index.partial || index.incomplete))
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                  child: Text(
                    index.partial
                        ? l10n.plateSearchPartialFailure
                        : l10n.busMapDataIncomplete,
                    key: ValueKey(
                      index.partial
                          ? 'plate-search-partial'
                          : 'plate-search-incomplete',
                    ),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ),
              if (_loading && index != null) const LinearProgressIndicator(),
              Expanded(child: body),
            ],
          ),
        ),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({
    required this.icon,
    required this.text,
    this.action,
    super.key,
  });

  final IconData icon;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 40, color: theme.colorScheme.outline),
            const SizedBox(height: 12),
            Text(
              text,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (action != null) ...[const SizedBox(height: 16), action!],
          ],
        ),
      ),
    );
  }
}

class _ResultCard extends StatelessWidget {
  const _ResultCard({
    required this.result,
    required this.now,
    required this.onOpenRoute,
    required this.onOpenMap,
  });

  final PlateSearchResult result;
  final DateTime Function() now;
  final VoidCallback onOpenRoute;
  final VoidCallback onOpenMap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final stale = result.isStale(now());
    final reported = result.reportedAt?.toLocal();
    final material = MaterialLocalizations.of(context);
    final when = reported == null
        ? l10n.plateSearchNoReportTime
        : '${l10n.plateSearchReported} ${material.formatShortDate(reported)} '
              '${material.formatTimeOfDay(TimeOfDay.fromDateTime(reported), alwaysUse24HourFormat: true)}';
    final routeName = result.snapshot
        .transitNameFor(result.cityBus)
        .displayForLocale(l10n.localeName);
    final direction = localizedDirectionOrdinal(l10n, result.pathId);
    final status = result.cityBus.bus.statusCode;

    return Card(
      margin: EdgeInsets.zero,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onOpenRoute,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      result.plate,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      [
                        localizedBusProvider(l10n, result.provider),
                        routeName,
                        if (direction.isNotEmpty) direction,
                      ].join(' · '),
                      style: theme.textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 2),
                    if (status != null && status != 0)
                      Text(localizedBusStatus(l10n, describeBusStatus(status))),
                    if (result.snapshot.isAmbiguous(result.cityBus))
                      Text(
                        l10n.busMapAmbiguousFamily(routeName),
                        style: theme.textTheme.bodySmall,
                      ),
                    Text(
                      'GPS: ${result.lat.toStringAsFixed(5)}, ${result.lon.toStringAsFixed(5)}',
                      style: theme.textTheme.bodySmall,
                    ),
                    Text(
                      when,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    if (stale)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.history_rounded,
                              size: 14,
                              color: theme.colorScheme.error,
                            ),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                l10n.plateSearchStale,
                                key: const ValueKey('plate-result-stale'),
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.error,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (!result.notInService && result.cityBus.routeId != null)
                      _PlateDetails(
                        key: ObjectKey(result.cityBus),
                        result: result,
                        now: now,
                      ),
                  ],
                ),
              ),
              IconButton(
                tooltip: l10n.plateSearchViewOnMap,
                onPressed: onOpenMap,
                icon: const Icon(Icons.map_outlined),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Only ever requested for one, explicitly chosen, unambiguous route. A
/// route can have several operators, so do not assign one to this vehicle.
class _PlateDetails extends StatefulWidget {
  const _PlateDetails({super.key, required this.result, required this.now});

  final PlateSearchResult result;
  final DateTime Function() now;

  @override
  State<_PlateDetails> createState() => _PlateDetailsState();
}

class _PlateDetailsState extends State<_PlateDetails> {
  bool _loading = false;
  List<RouteOperator>? _operators;
  StopInfo? _nextStop;
  Timer? _expiry;

  @override
  void dispose() {
    _expiry?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final repository = AppControllerScope.read(context).repository;
    final result = widget.result;
    final id = result.cityBus.routeId!;
    setState(() => _loading = true);
    var operators = const <RouteOperator>[];
    PlateStopEstimate? estimate;
    try {
      operators = await repository.fetchRouteOperators(id);
    } catch (_) {
      // Missing operator metadata must not suppress a reliable stop estimate.
    }
    if (!mounted) return;
    if (!result.isStale(widget.now()) && result.pathId != null) {
      try {
        final detail = await repository.getCompleteBusInfo(
          repository.routeKeyForRouteId(id),
          provider: result.provider,
          routeIdHint: id,
          routeNameHint: result.routeName,
        );
        if (!mounted) return;
        if (!repository.isRouteRealtimePartial(id)) {
          estimate = nextReportedPlateStop(result, detail, now: widget.now());
        }
      } catch (_) {
        // Keep the operator list even when live stop data is unavailable.
      }
    }
    if (!mounted) return;
    setState(() {
      _loading = false;
      _operators = operators;
      _nextStop = estimate?.stop;
    });
    if (estimate != null) {
      _expiry = Timer(estimate.expiresAt.difference(widget.now()), () {
        if (mounted) setState(() => _nextStop = null);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    if (_loading) return const LinearProgressIndicator();
    if (_operators == null) {
      return TextButton(
        key: const ValueKey('plate-search-details'),
        onPressed: _load,
        child: Text(l10n.plateSearchDetails),
      );
    }
    final operators = _operators!
        .map(
          (op) => TransitName(
            zh: op.name,
            en: op.nameEn,
            stableId: '',
          ).forLocale(l10n.localeName),
        )
        .where((name) => name.isNotEmpty)
        .toSet();
    final next = _nextStop;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          operators.isEmpty
              ? l10n.plateSearchNoOperators
              : l10n.plateSearchOperators(
                  operators.join(l10n.localeName.startsWith('zh') ? '、' : ', '),
                ),
        ),
        Text(
          next == null || widget.result.isStale(widget.now())
              ? l10n.plateSearchNoNextStop
              : l10n.plateSearchNextStop(
                  next.transitName.displayForLocale(l10n.localeName),
                ),
        ),
      ],
    );
  }
}
