import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../core/models.dart';
import '../l10n/app_localizations.dart';
import 'transit_station_name.dart';

enum TripStopPurpose { boarding, alighting, favorite }

/// Dismissing the sheet leaves the trip alone. Only the explicit clear button
/// returns a choice with no stop. A favorite never edits the current trip.
Future<({StopInfo? stop})?> showTripStopPicker(
  BuildContext context, {
  required List<StopInfo> stops,
  required TripStopPurpose purpose,
  required int? boardingStopId,
  int? destinationStopId,
  bool canClearBoarding = false,
}) {
  final l10n = AppLocalizations.of(context);
  final boarding = purpose == TripStopPurpose.boarding;
  final selectedId = boarding ? boardingStopId : destinationStopId;
  final blockedId = boarding ? destinationStopId : boardingStopId;
  final blockedReason = boarding
      ? l10n.routeDetailBlockedDestination
      : l10n.routeDetailBlockedBoarding;
  final supportsTripAlerts =
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);
  final hint = switch (purpose) {
    TripStopPurpose.boarding => l10n.routeDetailBoardingStopHint,
    TripStopPurpose.favorite => l10n.routeDetailFavoriteDestinationMessage,
    TripStopPurpose.alighting =>
      supportsTripAlerts
          ? l10n.routeDetailDestinationHint
          : l10n.routeDetailDestinationOnlyHint,
  };
  final canClear =
      selectedId != null &&
      (boarding ? canClearBoarding : purpose == TripStopPurpose.alighting);

  return showModalBottomSheet<({StopInfo? stop})>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.8,
        // Let the heading scroll too on short screens or at large text sizes.
        child: ListView.separated(
          itemCount: stops.length + 1,
          separatorBuilder: (_, _) => const Divider(height: 1),
          itemBuilder: (context, index) {
            if (index == 0) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 12, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Semantics(
                            header: true,
                            child: Text(
                              boarding
                                  ? l10n.routeDetailSetBoardingStop
                                  : l10n.routeDetailSetDestinationAlert,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                          ),
                        ),
                        if (canClear)
                          IconButton(
                            tooltip: boarding
                                ? l10n.routeDetailClearManualBoarding
                                : l10n.routeDetailClearDestinationAlert,
                            onPressed: () =>
                                Navigator.pop(context, (stop: null)),
                            icon: const Icon(Icons.clear_rounded),
                          ),
                      ],
                    ),
                    Text(hint, style: Theme.of(context).textTheme.bodyMedium),
                  ],
                ),
              );
            }
            final stop = stops[index - 1];
            final blocked = stop.stopId == blockedId;
            final selected = stop.stopId == selectedId;
            final sequence = l10n.stopSequence(index);
            return ListTile(
              enabled: !blocked,
              selected: selected,
              title: TransitStationName(name: stop.transitName),
              subtitle: Text(blocked ? '$sequence · $blockedReason' : sequence),
              trailing: blocked
                  ? const Icon(Icons.block_rounded)
                  : selected
                  ? const Icon(Icons.check_rounded)
                  : null,
              onTap: blocked
                  ? null
                  : () => Navigator.pop(context, (stop: stop)),
            );
          },
        ),
      ),
    ),
  );
}
