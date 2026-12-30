import 'package:flutter/material.dart';

import '../core/active_trip.dart';
import '../core/remote_trip_service.dart';
import '../l10n/app_localizations.dart';

/// The trip being tracked, as the rider would recognise it.
String describeActiveTrip(AppLocalizations l10n, ActiveTripInfo trip) {
  final routeName = trip.routeName;
  final pathName = trip.pathName;
  final route = routeName == null
      ? '${trip.routeKey}'
      : pathName == null
      ? routeName
      : l10n.remoteTripRouteWithPath(routeName, pathName);
  final hasStops =
      trip.boardingStopName != null || trip.destinationStopName != null;
  final state = trip.awaitingDestination
      ? l10n.remoteTripAwaitingDestination
      : trip.hasBoarded
      ? l10n.remoteTripOnBoard
      : null;
  return [
    route,
    if (hasStops)
      l10n.remoteTripStops(
        trip.boardingStopName ?? l10n.remoteTripNoStop,
        trip.destinationStopName ?? l10n.remoteTripNoStop,
      ),
    ?state,
  ].join('\n');
}

/// A requested trip, as the rider would recognise it.
String describeRemoteTrip(AppLocalizations l10n, VerifiedRemoteTrip trip) {
  final pathName = trip.pathName;
  return [
    pathName == null
        ? trip.routeName
        : l10n.remoteTripRouteWithPath(trip.routeName, pathName),
    l10n.remoteTripStops(trip.boardStopName, trip.destStopName),
  ].join('\n');
}

/// Asks whether the trip being tracked ([active]) should give way to a
/// remote request ([requested]). Only one trip can be tracked at a time, so
/// both are shown; anything but an explicit "track the new trip" keeps the
/// current one.
Future<bool> confirmReplaceActiveTrip(
  BuildContext context,
  ActiveTripInfo active,
  VerifiedRemoteTrip requested,
) async {
  final l10n = AppLocalizations.of(context);
  final replace = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(l10n.remoteTripReplaceTitle),
      content: Text(
        l10n.remoteTripReplaceBody(
          describeActiveTrip(l10n, active),
          describeRemoteTrip(l10n, requested),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(l10n.remoteTripReplaceConfirm),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(l10n.remoteTripReplaceKeep),
        ),
      ],
    ),
  );
  return replace == true;
}
