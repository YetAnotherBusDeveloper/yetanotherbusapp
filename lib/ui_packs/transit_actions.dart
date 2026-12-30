import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import 'pack.dart';

/// A host may withhold any operation. Templates cannot change the name,
/// accessibility text, target, argument or behavior of an action.
typedef TransitCommands = VoidCallback? Function(TransitAction action);

extension TransitActionLabel on TransitAction {
  String label(
    AppLocalizations l10n, {
    bool expanded = false,
    bool arrival = false,
    bool destination = false,
    bool mapVisible = false,
  }) => switch (this) {
    TransitAction.open => arrival ? l10n.packArrivalOpen : l10n.packRouteMenu,
    TransitAction.expand => expanded ? l10n.packCollapse : l10n.packExpand,
    TransitAction.map =>
      mapVisible ? l10n.routeDetailHideMap : l10n.routeMapTitle,
    TransitAction.info => l10n.routeDetailScheduleTooltip,
    TransitAction.saveRoute => l10n.routeInfoFavoriteRoute,
    TransitAction.trip => l10n.routeDetailBackgroundDrawerTitle,
    TransitAction.nextDirection => l10n.packNextDirection,
    TransitAction.jumpDestination => l10n.packJumpDestination,
    TransitAction.favorite => l10n.routeDetailFavoriteStop,
    TransitAction.schedule => l10n.stopActionSchedule,
    TransitAction.remind =>
      destination
          ? l10n.routeDetailClearDestinationAlert
          : l10n.stopActionSetDestination,
  };

  IconData icon({
    bool expanded = false,
    bool arrival = false,
    bool destination = false,
    bool mapVisible = false,
  }) => switch (this) {
    TransitAction.open =>
      arrival ? Icons.arrow_forward_rounded : Icons.more_horiz_rounded,
    TransitAction.expand =>
      expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
    TransitAction.map => mapVisible ? Icons.map_rounded : Icons.map_outlined,
    TransitAction.info => Icons.info_outline_rounded,
    TransitAction.saveRoute => Icons.bookmark_add_outlined,
    TransitAction.trip => Icons.notifications_active_outlined,
    TransitAction.nextDirection => Icons.swap_horiz_rounded,
    TransitAction.jumpDestination => Icons.flag_rounded,
    TransitAction.favorite => Icons.favorite_border_rounded,
    TransitAction.schedule => Icons.schedule_outlined,
    TransitAction.remind =>
      destination ? Icons.notifications_off_outlined : Icons.add_alert_outlined,
  };
}

extension PieceGlyphIcon on PieceGlyph {
  IconData get icon => switch (this) {
    PieceGlyph.bus => Icons.directions_bus_rounded,
    PieceGlyph.stop => Icons.pin_drop_outlined,
    PieceGlyph.clock => Icons.schedule_rounded,
    PieceGlyph.arrow => Icons.arrow_forward_rounded,
    PieceGlyph.transfer => Icons.alt_route_rounded,
    PieceGlyph.flag => Icons.flag_outlined,
    PieceGlyph.walk => Icons.directions_walk_rounded,
    PieceGlyph.rail => Icons.train_outlined,
  };
}

class TransitActionButton extends StatelessWidget {
  const TransitActionButton({
    required this.action,
    required this.onPressed,
    this.look = PieceLook.icon,
    this.expanded = false,
    this.arrival = false,
    this.destination = false,
    this.mapVisible = false,
    this.color,
    super.key,
  });

  final TransitAction action;
  final VoidCallback? onPressed;
  final PieceLook look;
  final bool expanded;
  final bool arrival;
  final bool destination;
  final bool mapVisible;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final label = action.label(
      AppLocalizations.of(context),
      expanded: expanded,
      arrival: arrival,
      destination: destination,
      mapVisible: mapVisible,
    );
    final icon = action.icon(
      expanded: expanded,
      arrival: arrival,
      destination: destination,
      mapVisible: mapVisible,
    );
    if (look == PieceLook.icon) {
      return IconButton(
        tooltip: label,
        onPressed: onPressed,
        color: color,
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        icon: Icon(icon, size: 22),
      );
    }
    // A Row or a single ellipsized label can lose the verb that tells a
    // rider whether the action sets or clears a reminder. Wrap it instead.
    final content = Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 6,
      children: [
        Icon(icon, size: 18),
        Text(label, textAlign: TextAlign.center),
      ],
    );
    const minimum = Size(48, 48);
    const padding = EdgeInsets.symmetric(horizontal: 12, vertical: 8);
    if (look == PieceLook.filled) {
      return FilledButton(
        style: FilledButton.styleFrom(minimumSize: minimum, padding: padding),
        onPressed: onPressed,
        child: content,
      );
    }
    return TextButton(
      style: TextButton.styleFrom(
        foregroundColor: color,
        minimumSize: minimum,
        padding: padding,
      ),
      onPressed: onPressed,
      child: content,
    );
  }
}
