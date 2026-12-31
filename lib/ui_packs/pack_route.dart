import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import 'pack.dart';
import 'pack_theme.dart';
import 'route_layers.dart';
import 'transit_actions.dart';
import 'transit_view.dart';

/// The tab controller, the offered paths and the escape hatch always belong
/// to the host. Choice identities are never available as template bindings.
typedef RouteChoice = ({int id, String name});

class PackRouteStrip extends StatelessWidget {
  const PackRouteStrip({
    required this.plan,
    required this.choices,
    required this.selected,
    required this.select,
    required this.tabs,
    required this.command,
    required this.mapVisible,
    this.restore,
    super.key,
  });

  final PackRoute plan;
  final List<RouteChoice> choices;
  final int selected;
  final ValueChanged<int> select;
  final Widget tabs;
  final TransitCommands command;
  final bool mapVisible;
  final VoidCallback? restore;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = Theme.of(context).colorScheme;
    final current = choices.where((c) => c.id == selected).firstOrNull;
    // A PopupMenuRoute would suspend RouteAware and cause a network refresh
    // each time a rider simply looked at the directions. Stay in an overlay.
    final picker = MenuAnchor(
      consumeOutsideTap: true,
      menuChildren: [
        for (final path in choices)
          MenuItemButton(
            key: ValueKey('route-pack-path-${path.id}'),
            onPressed: () => select(path.id),
            leadingIcon: path.id == selected ? const Icon(Icons.check) : null,
            child: Text(path.name),
          ),
      ],
      builder: (_, menu, child) => Tooltip(
        message: l10n.packDirection,
        child: InkWell(
          key: const ValueKey('route-pack-picker'),
          onTap: () => menu.isOpen ? menu.close() : menu.open(),
          child: child,
        ),
      ),
      child: SizedBox(
        height: 48,
        child: Row(
          children: [
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                current?.name.replaceAll('\n', ' / ') ?? l10n.packDirection,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            const Icon(Icons.unfold_more_rounded, size: 20),
          ],
        ),
      ),
    );
    final tools = plan.dock;
    return Material(
      key: const ValueKey('route-pack-strip'),
      color: colors.surface,
      child: SafeArea(
        top: false,
        bottom: false,
        child: LayoutBuilder(
          builder: (context, size) {
            final space =
                size.maxWidth -
                (restore == null ? 0 : 48) -
                (plan.layers.isEmpty ? 0 : 48);
            final menu =
                tools.isNotEmpty &&
                (space - tools.length * 48 < 176 ||
                    MediaQuery.textScalerOf(context).scale(16) > 22);
            return Row(
              children: [
                Expanded(
                  child: plan.directions == DirectionStrip.picker || space < 210
                      ? picker
                      : tabs,
                ),
                if (plan.layers.isNotEmpty) const RouteLayerMenu(),
                if (menu)
                  MenuAnchor(
                    consumeOutsideTap: true,
                    builder: (_, menu, _) => IconButton(
                      key: const ValueKey('route-pack-tools'),
                      tooltip: l10n.packRouteTools,
                      icon: const Icon(Icons.more_vert_rounded),
                      onPressed: () => menu.isOpen ? menu.close() : menu.open(),
                    ),
                    menuChildren: [
                      for (final action in tools)
                        MenuItemButton(
                          key: ValueKey('route-pack-dock-${action.name}'),
                          onPressed: command(action),
                          child: Text(
                            action.label(l10n, mapVisible: mapVisible),
                          ),
                        ),
                    ],
                  )
                else
                  for (final action in tools)
                    TransitActionButton(
                      key: ValueKey('route-pack-dock-${action.name}'),
                      action: action,
                      onPressed: command(action),
                      mapVisible: mapVisible,
                    ),
                if (restore != null)
                  IconButton(
                    key: const ValueKey('route-pack-restore'),
                    tooltip: l10n.packRestore,
                    onPressed: restore,
                    icon: const Icon(Icons.settings_backup_restore_rounded),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

typedef FleetPosition = ({String name, int count, VoidCallback jump});

/// A bounded-height, lazy view over reported vehicle stops. The only gesture
/// scrolls to a host-provided anchor. Report expiry, including the case where
/// the fleet itself is conditionally hidden, belongs to the live host.
class PackFleet extends StatelessWidget {
  const PackFleet({required this.positions, required this.loading, super.key});
  final List<FleetPosition> positions;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l10n = AppLocalizations.of(context);
    final height = 38 + MediaQuery.textScalerOf(context).scale(16) * 1.6;
    return Material(
      color: colors.surface,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: positions.isEmpty
          ? Padding(
              padding: const EdgeInsets.all(12),
              child: Text(loading ? l10n.etaLoading : l10n.packNoVehicles),
            )
          : Semantics(
              label: l10n.packVehicles,
              container: true,
              child: SizedBox(
                height: height,
                child: ListView.separated(
                  key: const ValueKey('route-pack-fleet'),
                  primary: false,
                  scrollDirection: Axis.horizontal,
                  itemCount: positions.length,
                  separatorBuilder: (_, _) => VerticalDivider(
                    width: 1,
                    indent: 12,
                    endIndent: 12,
                    color: colors.outlineVariant,
                  ),
                  itemBuilder: (context, index) {
                    final item = positions[index];
                    final label = l10n.packVehicleStop(item.count, item.name);
                    return Semantics(
                      button: true,
                      label: label,
                      onTap: item.jump,
                      excludeSemantics: true,
                      child: Tooltip(
                        message: label,
                        child: InkWell(
                          key: ValueKey('route-pack-fleet-$index'),
                          onTap: item.jump,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.directions_bus_rounded,
                                  color: colors.primary,
                                  size: 20,
                                ),
                                if (item.count > 1) Text(' ×${item.count}'),
                                const SizedBox(width: 8),
                                ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 260,
                                  ),
                                  child: Text(
                                    item.name.replaceAll('\n', ' / '),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelLarge,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
    );
  }
}

/// Keep a visible word as well as a distinct glyph. In particular, a rider's
/// chosen boarding stop must not look like a second live vehicle.
class RouteSignal extends StatelessWidget {
  const RouteSignal(
    this.icon,
    this.label, {
    this.hint,
    this.onTap,
    this.warning = false,
    super.key,
  });
  final IconData icon;
  final String label;
  final String? hint;
  final bool warning;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final foreground = warning
        ? colors.onErrorContainer
        : colors.onSecondaryContainer;
    return Semantics(
      label: hint ?? label,
      excludeSemantics: true,
      button: onTap != null,
      onTap: onTap,
      child: Material(
        color: warning ? colors.errorContainer : colors.secondaryContainer,
        borderRadius: BorderRadius.circular(11),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            constraints: BoxConstraints(minHeight: onTap == null ? 30 : 48),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: Wrap(
                spacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Icon(icon, color: foreground, size: 17),
                  Text(
                    label,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: foreground,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Do not let a template filter out the trusted status line or lose vehicle
/// details. The same structural shell is used in the isolated preview.
class PackRouteStop extends StatelessWidget {
  const PackRouteStop({
    required this.item,
    required this.identity,
    required this.data,
    required this.selection,
    required this.signals,
    this.highlight = false,
    this.onFailure,
    super.key,
  });
  final TransitTemplate item;
  final LocalKey identity;
  final TransitBindings data;
  final ValueNotifier<Key?> selection;
  final List<Widget> signals;
  final bool highlight;
  final VoidCallback? onFailure;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final status = [if (!item.hasVehiclesSlot) ?data.vehicles, ...signals];
    // Loose chips between two stops could belong to either. One surface ties
    // a vehicle, notice or trip marker to its own stop.
    final grouped = highlight || status.isNotEmpty;
    final radius = Theme.of(context).extension<PackInk>()?.style.radius ?? 16;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: grouped ? colors.surface : null,
        borderRadius: grouped ? BorderRadius.circular(radius) : null,
        border: highlight
            ? Border.all(
                width: 2,
                color: colors.primary,
                strokeAlign: BorderSide.strokeAlignOutside,
              )
            : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          TransitTile(
            key: identity,
            selection: selection,
            template: item,
            data: data,
            onFailure: onFailure,
          ),
          if (status.isNotEmpty)
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(10, 0, 8, 10),
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: status,
              ),
            ),
        ],
      ),
    );
  }
}
