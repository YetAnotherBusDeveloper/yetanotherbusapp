import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../core/app_motion.dart';
import '../l10n/app_localizations.dart';
import '../ui_packs/pack.dart';
import '../ui_packs/pack_theme.dart';
import 'startup_transition.dart';
import 'transit_drawer.dart';

/// Trusted chrome, shared by the live shell and the inert studio preview.
/// A document can rearrange modes but cannot supply icons, labels or routes.
class TransitNavigation extends StatelessWidget {
  const TransitNavigation({
    required this.pack,
    required this.selected,
    required this.onSelected,
    required this.child,
    super.key,
  });

  final UiPack? pack;
  final TransitMode selected;
  final ValueChanged<TransitMode> onSelected;
  final Widget child;

  static const _desktopRailExtendedBreakpoint = 1280.0;
  static const _compactNavigationHeight = 64.0;

  @override
  Widget build(BuildContext context) {
    final order = pack?.modes;
    // All modes stay reachable. The stack remains keyed by mode, never by
    // index in a user-specified order, preserving loaded maps and rail state.
    final destinations = order == null
        ? kTransitModeDestinations
        : ([...kTransitModeDestinations]..sort(
            (a, b) => order
                .indexOf(a.mode.name)
                .compareTo(order.indexOf(b.mode.name)),
          ));
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isMobile = screenWidth < kDesktopNavigationRailBreakpoint;
    if (isMobile) {
      final mobileModeStack = MediaQuery.removePadding(
        context: context,
        removeBottom: true,
        child: child,
      );
      return Column(
        children: [
          Expanded(child: mobileModeStack),
          StartupEntrance.bottomBar(
            child: _tinted(
              context,
              (context) => _buildModeNavigation(context, destinations),
            ),
          ),
        ],
      );
    }

    final end = pack?.transit?.rail == PackRailSide.end;
    return Row(
      // Change placement without reparenting live screens or reversing text.
      textDirection: !end
          ? null
          : Directionality.of(context) == TextDirection.ltr
          ? TextDirection.rtl
          : TextDirection.ltr,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _tinted(context, (context) => _rail(context, destinations)),
        VerticalDivider(
          width: 1,
          thickness: 1,
          color: Theme.of(context).colorScheme.outlineVariant,
        ),
        Expanded(child: child),
      ],
    );
  }

  /// Other modes keep their native pages, so the bar goes back with them.
  Widget _tinted(BuildContext context, WidgetBuilder bar) {
    final style = selected == TransitMode.bus ? pack?.theme : null;
    return Theme(
      data: style?.chrome(Theme.of(context)) ?? Theme.of(context),
      child: Builder(builder: bar),
    );
  }

  Widget _rail(
    BuildContext context,
    List<TransitModeDestination> destinations,
  ) {
    final l10n = AppLocalizations.of(context);
    final colorScheme = Theme.of(context).colorScheme;
    final isExtendedRail =
        MediaQuery.sizeOf(context).width >= _desktopRailExtendedBreakpoint;
    return NavigationRail(
      extended: isExtendedRail,
      scrollable: pack != null,
      minExtendedWidth: 184,
      backgroundColor: colorScheme.surfaceContainerHigh,
      groupAlignment: -0.82,
      trailingAtBottom: true,
      trailing: Padding(
        padding: const EdgeInsets.all(16),
        child: SvgPicture.asset(
          'assets/branding/icon.svg',
          width: 48,
          height: 48,
          semanticsLabel: 'YABus',
          colorFilter: ColorFilter.mode(
            colorScheme.onSurfaceVariant,
            BlendMode.srcIn,
          ),
        ),
      ),
      selectedIndex: destinations.indexWhere(
        (destination) => destination.mode == selected,
      ),
      onDestinationSelected: (index) {
        if (index >= 0 && index < destinations.length) {
          onSelected(destinations[index].mode);
        }
      },
      labelType: isExtendedRail ? null : NavigationRailLabelType.all,
      destinations: [
        for (final destination in destinations)
          NavigationRailDestination(
            icon: Icon(destination.icon),
            selectedIcon: Icon(destination.icon),
            label: Text(_transitModeLabel(l10n, destination.mode)),
          ),
      ],
    );
  }

  Widget _buildModeNavigation(
    BuildContext context,
    List<TransitModeDestination> destinations,
  ) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    // NavigationBar has its own SafeArea. The status-bar inset belongs to
    // the page above, not to this bottom bar; keep the other insets intact.
    return MediaQuery.removePadding(
      context: context,
      removeTop: true,
      child: Material(
        color: theme.colorScheme.surfaceContainerHigh,
        elevation: 8,
        shadowColor: theme.colorScheme.shadow.withValues(alpha: 0.2),
        shape: Border(top: BorderSide(color: theme.colorScheme.outlineVariant)),
        child: SafeArea(
          top: false,
          child: pack?.transit?.mobile == PackMobileNavigation.express
              ? _ExpressBar(
                  destinations: destinations,
                  selected: selected,
                  onSelected: onSelected,
                )
              : NavigationBar(
                  animationDuration: pack?.theme.motion == PackMotion.none
                      ? Duration.zero
                      : AppMotion.duration(context),
                  height: _compactNavigationHeight,
                  backgroundColor: Colors.transparent,
                  elevation: 0,
                  surfaceTintColor: Colors.transparent,
                  labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
                  selectedIndex: destinations.indexWhere(
                    (destination) => destination.mode == selected,
                  ),
                  onDestinationSelected: (index) {
                    if (index >= 0 && index < destinations.length) {
                      onSelected(destinations[index].mode);
                    }
                  },
                  destinations: [
                    for (final destination in destinations)
                      NavigationDestination(
                        icon: Icon(destination.icon),
                        selectedIcon: Icon(destination.icon),
                        label: _transitModeLabel(l10n, destination.mode),
                      ),
                  ],
                ),
        ),
      ),
    );
  }
}

/// Two pinned destinations plus the complete native menu. The final control
/// always names the current mode when the rider is outside the pinned pair.
class _ExpressBar extends StatelessWidget {
  const _ExpressBar({
    required this.destinations,
    required this.selected,
    required this.onSelected,
  });

  final List<TransitModeDestination> destinations;
  final TransitMode selected;
  final ValueChanged<TransitMode> onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l10n = AppLocalizations.of(context);
    final pinned = destinations.take(2);
    final current = destinations.firstWhere((item) => item.mode == selected);
    final inMenu = !pinned.contains(current);
    Widget label(IconData icon, String text, bool active) {
      final ink = active ? colors.onSecondaryContainer : colors.onSurface;
      return Ink(
        decoration: BoxDecoration(
          color: active ? colors.secondaryContainer : null,
          borderRadius: BorderRadius.circular(20),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, color: ink, size: 20),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    text,
                    style: theme.textTheme.labelLarge?.copyWith(color: ink),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(
        children: [
          for (final item in pinned)
            Expanded(
              child: Semantics(
                button: true,
                selected: item.mode == selected,
                child: InkWell(
                  key: ValueKey('express-${item.mode.name}'),
                  borderRadius: BorderRadius.circular(20),
                  onTap: () => onSelected(item.mode),
                  child: label(
                    item.icon,
                    _transitModeLabel(l10n, item.mode),
                    item.mode == selected,
                  ),
                ),
              ),
            ),
          Expanded(
            child: PopupMenuButton<TransitMode>(
              key: const ValueKey('express-menu'),
              tooltip: l10n.packModeMenu,
              initialValue: selected,
              onSelected: onSelected,
              itemBuilder: (_) => [
                for (final item in destinations)
                  PopupMenuItem(
                    value: item.mode,
                    child: Row(
                      children: [
                        Icon(item.icon),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(_transitModeLabel(l10n, item.mode)),
                        ),
                        if (item.mode == selected)
                          const Icon(Icons.check_rounded),
                      ],
                    ),
                  ),
              ],
              child: label(
                Icons.expand_less_rounded,
                inMenu ? _transitModeLabel(l10n, selected) : l10n.packMoreModes,
                inMenu,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String _transitModeLabel(AppLocalizations l10n, TransitMode mode) {
  return switch (mode) {
    TransitMode.bus => l10n.transitBus,
    TransitMode.metro => l10n.transitMetro,
    TransitMode.thsr => l10n.transitThsr,
    TransitMode.tra => l10n.transitTra,
    TransitMode.youbike => l10n.transitYouBike,
  };
}
