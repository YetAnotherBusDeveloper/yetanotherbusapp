import 'dart:async';

import 'package:flutter/material.dart';

import '../app/bus_app.dart';
import '../core/models.dart';
import '../core/plate_search.dart';
import '../core/relative_time_formatter.dart';
import '../l10n/app_localizations.dart';
import 'bus_map_screen.dart';
import 'route_detail_navigation.dart';

/// Finds the bus with a given plate and the route it is running right now.
///
/// It loads one live snapshot per city up front and filters them locally as the
/// rider types, so typing never costs a request. The cities searched are the
/// rider's selected cities plus the current one; the snapshot endpoint is the
/// same one behind 全公車地圖, so no per-route polling is involved.
class PlateSearchScreen extends StatefulWidget {
  const PlateSearchScreen({this.providers, this.loadSnapshot, super.key});

  /// Test seam: the cities to search. Defaults to the rider's cities.
  final List<BusProvider>? providers;

  /// Test seam: how a city's snapshot is fetched. Defaults to the repository.
  final CitySnapshotLoader? loadSnapshot;

  @override
  State<PlateSearchScreen> createState() => _PlateSearchScreenState();
}

class _PlateSearchScreenState extends State<PlateSearchScreen> {
  final _controller = TextEditingController();
  PlateSearchIndex? _index;
  bool _loading = true;
  int _loadSerial = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_load()));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  List<BusProvider> _providers() {
    final explicit = widget.providers;
    if (explicit != null) return explicit;
    return AppControllerScope.read(
      context,
    ).searchProviders.where((p) => p.supportsLocalDatabase).toList();
  }

  CitySnapshotLoader _loader() {
    final explicit = widget.loadSnapshot;
    if (explicit != null) return explicit;
    return AppControllerScope.read(context).repository.getCityRealtimeBuses;
  }

  Future<void> _load() async {
    if (!mounted) return;
    final serial = ++_loadSerial;
    final providers = _providers();
    final loader = _loader();
    setState(() => _loading = true);
    final index = await loadPlateSearchIndex(providers, loader);
    if (!mounted || serial != _loadSerial) return;
    setState(() {
      _index = index;
      _loading = false;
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
    } else if (normalizePlate(query).isEmpty) {
      body = _Message(
        key: const ValueKey('plate-search-prompt'),
        icon: Icons.pin_outlined,
        text: l10n.plateSearchPrompt,
      );
    } else {
      final results = searchBusesByPlate(index?.snapshots ?? const [], query);
      if (results.isEmpty) {
        body = _Message(
          key: const ValueKey('plate-search-empty'),
          icon: Icons.search_off_rounded,
          text: l10n.plateSearchNoResults,
        );
      } else {
        final now = DateTime.now();
        body = ListView.separated(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          itemCount: results.length,
          separatorBuilder: (context, index) => const SizedBox(height: 8),
          itemBuilder: (context, i) => _ResultCard(
            result: results[i],
            now: now,
            onOpenRoute: () => unawaited(_openRoute(results[i])),
            onOpenMap: () => unawaited(_openMap(results[i])),
          ),
        );
      }
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.plateSearchTitle),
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
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.pin_outlined),
                    hintText: l10n.plateSearchHint,
                  ),
                ),
              ),
              if (index != null && index.partial)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                  child: Text(
                    l10n.plateSearchPartialFailure,
                    key: const ValueKey('plate-search-partial'),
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
  const _Message({required this.icon, required this.text, this.action, super.key});

  final IconData icon;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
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
  final DateTime now;
  final VoidCallback onOpenRoute;
  final VoidCallback onOpenMap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final stale = result.isStale(now);
    final reported = result.reportedAt;
    final when = reported == null
        ? l10n.plateSearchNoReportTime
        : '${l10n.plateSearchReported} ${formatRelativeTimestamp(reported)}';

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
                      '${result.provider.label} · ${result.routeName}',
                      style: theme.textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 2),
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
