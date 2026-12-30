import 'package:flutter/material.dart';

import 'pack.dart';
import 'pack_theme.dart';
import 'transit_view.dart';

/// Shared by three hosts: the native favorite batch, the station board and
/// the offline editor. Only [badge] knows how the current ETA was obtained.
Widget packArrival({
  required UiPack pack,
  required String route,
  required String stop,
  required String direction,
  required Widget Function(double, DepartureStyle) badge,
  required VoidCallback open,
  Key? key,
  VoidCallback? onFailure,
}) => TransitTile(
  key: key,
  template: pack.arrival!,
  onFailure: onFailure,
  data: TransitBindings(
    route: route,
    stop: stop,
    direction: direction,
    eta: (spec) => badge(
      spec.size.toDouble(),
      pack.theme.rowStyle(DepartureLayout.lines, spec.times),
    ),
    command: (action) => action == TransitAction.open ? open : null,
  ),
);
