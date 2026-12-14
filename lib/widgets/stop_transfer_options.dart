import 'dart:async';

import 'package:flutter/material.dart';

import 'directional_bus_icon.dart';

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
    required this.onRouteSelected,
    super.key,
  });

  final AppController controller;
  final BusProvider provider;
  final String currentRouteId;
  final StopInfo stop;
  final ValueChanged<NearbyStopResult> onRouteSelected;

  @override
  State<StopTransferOptions> createState() => _StopTransferOptionsState();
}

class _StopTransferOptionsState extends State<StopTransferOptions> {
  List<NearbyTransferStopGroup> _busGroups = const [];
  List<BikeStation> _bikeStations = const [];
  bool get _missingCoordinates => widget.stop.lat == 0 && widget.stop.lon == 0;
  bool _busLoading = true;
  bool _bikeLoading = true;
  final _busResults = <BusProvider, List<NearbyStopResult>>{};
  (BusProvider, Object)? _busError;

  @override
  void initState() {
    super.initState();
    if (!_missingCoordinates) {
      unawaited(_loadBusTransfers(widget.stop));
      unawaited(_loadBikeTransfers(widget.stop));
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
      bikes = await TransitRepository.shared.getBikeNearby(
        lat: stop.lat,
        lon: stop.lon,
        radius: 300,
      );
    } catch (_) {
      // YouBike is optional for this view.
    }
    if (!mounted) return;
    setState(() {
      _bikeStations = bikes;
      _bikeLoading = false;
    });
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
            l10n.transferWalkingRanges(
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
            const SizedBox(height: 18),
            Text(l10n.transitBus, style: theme.textTheme.titleSmall),
            const SizedBox(height: 6),
            for (final group in _busGroups)
              Card(
                key: ValueKey(group.platformKey),
                child: ExpansionTile(
                  initiallyExpanded:
                      identical(group, _busGroups.first) &&
                      (_busGroups.length == 1 || group.routes.length <= 3),
                  title: TransitStationName(
                    name: group.routes.first.stop.transitName,
                  ),
                  subtitle: Text(
                    l10n.transferRouteCount(
                      localizedDistance(l10n, group.distanceMeters),
                      group.routes.length,
                    ),
                  ),
                  children: [
                    for (final row in labelNearbyRouteDirections(
                      group.routes,
                      locale: locale,
                    ))
                      ListTile(
                        leading: DirectionalBusIcon(
                          pathId: row.result.stop.pathId,
                        ),
                        title: Text(
                          row.result.route.transitName.displayForLocale(locale),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: TransitDirectionLabel(
                          label: row.directionLabel,
                          textAlign: TextAlign.start,
                        ),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => widget.onRouteSelected(row.result),
                      ),
                  ],
                ),
              ),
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
}
