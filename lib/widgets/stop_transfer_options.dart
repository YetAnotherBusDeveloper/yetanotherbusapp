import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import '../core/route_direction_label.dart';
import '../core/transit_name.dart';
import '../core/transit_repository.dart';
import '../core/transfer_options.dart';
import '../l10n/app_localizations.dart';
import '../l10n/localized_labels.dart';
import 'transit_station_name.dart';

class StopTransferOptions extends StatefulWidget {
  const StopTransferOptions({
    required this.controller,
    required this.provider,
    required this.currentRouteId,
    required this.stop,
    this.transitRepository,
    required this.onRouteSelected,
    super.key,
  });

  final AppController controller;
  final BusProvider provider;
  final String currentRouteId;
  final StopInfo stop;
  final TransitRepository? transitRepository;
  final ValueChanged<NearbyStopResult> onRouteSelected;

  @override
  State<StopTransferOptions> createState() => _StopTransferOptionsState();
}

class _StopTransferOptionsState extends State<StopTransferOptions> {
  List<NearbyTransferStopGroup> _busGroups = const [];
  late bool _includeBike;
  List<BikeStation> _bikeStations = const [];
  bool get _missingCoordinates => widget.stop.lat == 0 && widget.stop.lon == 0;
  bool _busLoading = true;
  bool _bikeLoading = false;
  final _busResults = <BusProvider, List<NearbyStopResult>>{};
  (BusProvider, Object)? _busError;

  @override
  void initState() {
    super.initState();
    _includeBike = widget.controller.settings.featureEnabled(
      AppFeature.youBike,
    );
    widget.controller.addListener(_onFeatureChange);
    if (!_missingCoordinates) {
      unawaited(_loadBusTransfers(widget.stop));
      if (_includeBike) {
        _bikeLoading = true;
        unawaited(_loadBikeTransfers(widget.stop));
      }
    }
  }

  Future<void> _loadBusTransfers(StopInfo stop) async {
    // A successful empty result also counts. Retry only missing providers
    // and keep the other city's routes usable while waiting.
    final providers = transferProviders(
      widget.provider,
    ).where((provider) => !_busResults.containsKey(provider)).toList();
    final currentRouteId = widget.currentRouteId;
    var pending = providers.length;
    (BusProvider, Object)? failure;
    Future<void> load(BusProvider provider) async {
      try {
        final nearby = await widget.controller.getNearbyStops(
          provider: provider,
          latitude: stop.lat,
          longitude: stop.lon,
          radiusMeters: 250,
          limit: 80,
        );
        if (!mounted) return;
        _busResults[provider] = nearby
            .where((result) => result.route.routeId != currentRouteId)
            .toList();
      } catch (error) {
        failure ??= (provider, error);
      }
      if (!mounted) return;
      pending--;
      // Show ready routes immediately, but offer retry only once settled.
      setState(() {
        _busGroups = groupNearbyTransferStops([
          for (final rows in _busResults.values) ...rows,
        ]);
        _busLoading = pending > 0;
        _busError = _busLoading ? null : failure;
      });
    }

    await Future.wait(providers.map(load));
  }

  void _retryBusTransfers() {
    if (_busLoading) return;
    setState(() {
      _busError = null;
      _busLoading = true;
    });
    unawaited(_loadBusTransfers(widget.stop));
  }

  Future<void> _loadBikeTransfers(StopInfo stop) async {
    List<BikeStation> bikes = const [];
    try {
      bikes = await (widget.transitRepository ?? TransitRepository.shared)
          .getBikeNearby(lat: stop.lat, lon: stop.lon, radius: 300);
    } catch (_) {
      // YouBike is optional for this view.
    }
    if (!mounted || !_includeBike) return;
    setState(() {
      _bikeStations = bikes;
      _bikeLoading = false;
    });
  }

  // This sheet represents one request. Re-enabling restores the entry,
  // but does not start another lookup until the user opens the stop again.
  void _onFeatureChange() {
    if (!_includeBike ||
        widget.controller.settings.featureEnabled(AppFeature.youBike)) {
      return;
    }
    setState(() {
      _includeBike = false;
      _bikeStations = const [];
      _bikeLoading = false;
    });
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onFeatureChange);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final hasResults = _busGroups.isNotEmpty || _bikeStations.isNotEmpty;
    final loading = _busLoading || _bikeLoading;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(l10n.stopActionTransfers, style: theme.textTheme.titleMedium),
        if (_missingCoordinates)
          Text(
            l10n.transferMissingCoordinates,
            style: theme.textTheme.bodyMedium,
          )
        else if (_busError == null && loading && !hasResults)
          const Center(child: CircularProgressIndicator.adaptive())
        else if (_busError == null && !hasResults)
          Text(l10n.transferEmpty, style: theme.textTheme.bodyMedium)
        else ...[
          const SizedBox(height: 4),
          Text(
            (_includeBike
                ? l10n.transferWalkingRanges
                : l10n.transferBusWalkingRange)(
              widget.stop.transitName.stationDisplayForLocale(
                locale,
                separator: '\n',
              ),
            ),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          if (_busError case (final provider, final error)) ...[
            Text(
              _busResults.isEmpty
                  ? localizedFriendlyError(l10n, error)
                  : '${localizedBusProvider(l10n, provider)} · ${localizedFriendlyError(l10n, error)}',
            ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                key: const ValueKey('retry-nearby-bus-transfers'),
                onPressed: _retryBusTransfers,
                child: Text(l10n.commonRetry),
              ),
            ),
          ],
          if (_busGroups.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(l10n.transitBus, style: theme.textTheme.titleSmall),
            ..._busPlatforms(context, locale),
          ],
          if (_bikeStations.isNotEmpty) ...[
            const SizedBox(height: 18),
            Text(l10n.transitYouBike, style: theme.textTheme.titleSmall),
            const SizedBox(height: 6),
            for (final station in _bikeStations)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.pedal_bike_rounded),
                  title: TransitStationName(
                    name: TransitName(
                      zh: station.name,
                      en: station.nameEn,
                      stableId: station.stationUid.trim().isEmpty
                          ? station.stationId
                          : station.stationUid,
                    ),
                  ),
                  subtitle: Text(
                    station.distanceMeters == null
                        ? l10n.transferBikeAvailability(
                            station.availableRent,
                            station.availableReturn,
                          )
                        : l10n.transferBikeAvailabilityDistance(
                            localizedDistance(
                              l10n,
                              station.distanceMeters!.toDouble(),
                            ),
                            station.availableRent,
                            station.availableReturn,
                          ),
                  ),
                ),
              ),
          ],
        ],
      ],
    );
  }

  Iterable<Widget> _busPlatforms(BuildContext context, String locale) sync* {
    // Opposite platforms can have exactly the same route numbers. Pick a
    // distinguishing destination without inferring the street side from pathId.
    final rows = {
      for (final group in _busGroups)
        group: labelNearbyRouteDirections(group.routes, locale: locale),
    };
    String label(NearbyRouteRow row) =>
        '${row.result.route.transitName.forLocale(locale)} ${row.directionLabel.replaceAll('\n', ' / ')}';
    final platforms = <String, int>{};
    final counts = <(String, String), int>{};
    for (final entry in rows.entries) {
      final key = entry.key.nameKey;
      platforms[key] = (platforms[key] ?? 0) + 1;
      for (final text in entry.value.map(label).toSet()) {
        counts[(key, text)] = (counts[(key, text)] ?? 0) + 1;
      }
    }
    for (final entry in rows.entries) {
      final group = entry.key;
      final key = group.nameKey;
      if (!identical(group, _busGroups.first)) yield const Divider(height: 1);
      yield _busPlatform(
        context,
        group,
        entry.value,
        locale,
        preview: platforms[key] == 1
            ? null
            : entry.value
                  .map(label)
                  .firstWhere(
                    (text) => counts[(key, text)] == 1,
                    orElse: () => label(entry.value.first),
                  ),
      );
    }
  }

  Widget _busPlatform(
    BuildContext context,
    NearbyTransferStopGroup group,
    List<NearbyRouteRow> rows,
    String locale, {
    required String? preview,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l10n = AppLocalizations.of(context);
    final here = group.isAtStop(widget.stop);
    final distance = here
        ? l10n.transferAtSameStop
        : localizedDistance(l10n, group.distanceMeters);
    return ExpansionTile(
      key: ValueKey(group.platformKey),
      initiallyExpanded:
          identical(group, _busGroups.first) &&
          (_busGroups.length == 1 || rows.length <= 3),
      shape: const Border(),
      collapsedShape: const Border(),
      tilePadding: EdgeInsets.zero,
      minTileHeight: 48,
      dense: true,
      textColor: colors.onSurface,
      collapsedTextColor: colors.onSurface,
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TransitStationName(
            name: group.routes.first.stop.transitName,
            primaryStyle: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
            primaryMaxLines: 3,
            secondaryMaxLines: 2,
          ),
          Wrap(
            spacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                l10n.transferRouteCount(distance, rows.length),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: here ? colors.primary : colors.onSurfaceVariant,
                ),
              ),
              if (preview != null)
                Builder(
                  builder: (context) {
                    final controller = ExpansibleController.of(context);
                    return ListenableBuilder(
                      listenable: controller,
                      builder: (_, child) => controller.isExpanded
                          ? const SizedBox.shrink()
                          : child!,
                      child: Text(
                        preview,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: colors.primary,
                        ),
                      ),
                    );
                  },
                ),
            ],
          ),
        ],
      ),
      children: [
        for (final row in rows)
          _TransferRoute(
            name: row.result.route.transitName.displayForLocale(locale),
            direction: row.directionLabel,
            onTap: () => widget.onRouteSelected(row.result),
          ),
      ],
    );
  }
}

class _TransferRoute extends StatelessWidget {
  const _TransferRoute({
    required this.name,
    required this.direction,
    required this.onTap,
  });

  final String name;
  final String direction;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final stacked =
        MediaQuery.textScalerOf(context).scale(14) > 20 ||
        name.characters.length > 5;
    final badge = Container(
      constraints: BoxConstraints(
        minWidth: 52,
        maxWidth: stacked ? double.infinity : 76,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: colors.primaryContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        name,
        textAlign: TextAlign.center,
        style: theme.textTheme.labelLarge?.copyWith(
          fontWeight: FontWeight.w700,
          color: colors.onPrimaryContainer,
        ),
      ),
    );
    final destination = Text(direction, style: theme.textTheme.bodyMedium);
    return Semantics(
      button: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(
            children: [
              if (stacked)
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [badge, const SizedBox(height: 4), destination],
                  ),
                )
              else ...[
                badge,
                const SizedBox(width: 10),
                Expanded(child: destination),
              ],
              const SizedBox(width: 4),
              Icon(
                Icons.chevron_right_rounded,
                color: colors.onSurfaceVariant,
                size: 20,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
