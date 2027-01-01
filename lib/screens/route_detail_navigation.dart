import 'package:flutter/material.dart';

import '../core/app_routes.dart';
import '../core/models.dart';
import '../core/remote_trip_service.dart';
import 'route_detail_screen.dart';

/// A stop reminder opens a view of that stop, not a request for tracking.
Route<void>? buildArrivalReminderRoute(String location) =>
    _buildViewOnlyRoute(location);

/// A route shared to this device (e.g. by the rider's AI assistant) opens the
/// same view-only screen as a reminder: it never primes or starts the trip
/// monitor unless the rider sets a trip up there themselves.
Route<void>? buildRouteShareRoute(String location) =>
    _buildViewOnlyRoute(location);

Route<void>? _buildViewOnlyRoute(String location) {
  final intent = parseAppRoute(location);
  final provider = intent.provider;
  final routeKey = intent.routeKey;
  if (intent.kind != AppRouteKind.routeDetail ||
      provider == null ||
      routeKey == null) {
    return null;
  }
  return buildRouteDetailRoute(
    routeKey: routeKey,
    provider: provider,
    routeIdHint: intent.routeId,
    initialPathId: intent.pathId,
    initialStopId: intent.stopId,
    suppressAutoDestinationSelection: true,
    fromArrivalReminder: true,
  );
}

Route<void> buildRouteDetailRoute({
  required int routeKey,
  required BusProvider provider,
  String? routeIdHint,
  String? routeNameHint,
  int? initialPathId,
  int? initialStopId,
  int? initialDestinationPathId,
  int? initialDestinationStopId,
  Future<RouteDetailData?>? initialTopologyFuture,
  Future<List<RouteAlert>>? initialAlertsFuture,
  Future<List<CancelledDeparture>>? initialCancelledDeparturesFuture,
  bool suppressAutoDestinationSelection = false,
  bool updateSearchHistoryOnDestinationChange = false,
  RemoteTripLaunch? remoteTrip,
  bool fromArrivalReminder = false,
}) {
  return MaterialPageRoute<void>(
    settings: RouteSettings(
      name: AppRoutes.routeDetailPath(
        provider: provider,
        routeKey: routeKey,
        routeId: routeIdHint,
        pathId: initialPathId,
        stopId: initialStopId,
        destinationPathId: initialDestinationPathId,
        destinationStopId: initialDestinationStopId,
      ),
    ),
    builder: (_) => RouteDetailScreen(
      routeKey: routeKey,
      provider: provider,
      routeIdHint: routeIdHint,
      routeNameHint: routeNameHint,
      initialPathId: initialPathId,
      initialStopId: initialStopId,
      initialDestinationPathId: initialDestinationPathId,
      initialDestinationStopId: initialDestinationStopId,
      initialTopologyFuture: initialTopologyFuture,
      initialAlertsFuture: initialAlertsFuture,
      initialCancelledDeparturesFuture: initialCancelledDeparturesFuture,
      suppressAutoDestinationSelection: suppressAutoDestinationSelection,
      updateSearchHistoryOnDestinationChange:
          updateSearchHistoryOnDestinationChange,
      remoteTrip: remoteTrip,
      fromArrivalReminder: fromArrivalReminder,
    ),
  );
}

Future<void> openRouteDetailPage(
  BuildContext context, {
  required int routeKey,
  required BusProvider provider,
  String? routeIdHint,
  String? routeNameHint,
  int? initialPathId,
  int? initialStopId,
  int? initialDestinationPathId,
  int? initialDestinationStopId,
  Future<RouteDetailData?>? initialTopologyFuture,
  Future<List<RouteAlert>>? initialAlertsFuture,
  Future<List<CancelledDeparture>>? initialCancelledDeparturesFuture,
  bool suppressAutoDestinationSelection = false,
  bool updateSearchHistoryOnDestinationChange = false,
}) {
  return Navigator.of(context).push(
    buildRouteDetailRoute(
      routeKey: routeKey,
      provider: provider,
      routeIdHint: routeIdHint,
      routeNameHint: routeNameHint,
      initialPathId: initialPathId,
      initialStopId: initialStopId,
      initialDestinationPathId: initialDestinationPathId,
      initialDestinationStopId: initialDestinationStopId,
      initialTopologyFuture: initialTopologyFuture,
      initialAlertsFuture: initialAlertsFuture,
      initialCancelledDeparturesFuture: initialCancelledDeparturesFuture,
      suppressAutoDestinationSelection: suppressAutoDestinationSelection,
      updateSearchHistoryOnDestinationChange:
          updateSearchHistoryOnDestinationChange,
    ),
  );
}
