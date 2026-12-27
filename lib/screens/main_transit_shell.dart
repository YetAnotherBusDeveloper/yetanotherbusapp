import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../app/bus_app.dart';
import '../core/app_motion.dart';
import '../core/desktop_discord_presence_service.dart';
import '../l10n/app_localizations.dart';
import '../ui_packs/pack_library.dart';
import '../widgets/background_image_wrapper.dart';
import '../widgets/christmas_decorations.dart';
import '../widgets/startup_transition.dart';
import '../widgets/transit_drawer.dart';
import 'home_screen.dart';
import 'metro_dashboard_screen.dart';
import 'thsr_dashboard_screen.dart';
import 'tra_screen.dart';
import 'youbike_screen.dart';

/// Main shell that manages in-place switching between transit modes.
///
/// Lazily mounts top-level screens and animates between visited ones in place.
class MainTransitShell extends StatefulWidget {
  const MainTransitShell({super.key});

  @override
  State<MainTransitShell> createState() => _MainTransitShellState();
}

class _MainTransitShellState extends State<MainTransitShell>
    with SingleTickerProviderStateMixin {
  TransitMode _currentMode = TransitMode.bus;
  TransitMode? _outgoingMode;
  final Set<TransitMode> _loadedModes = {TransitMode.bus};
  final _pages =
      <
        TransitMode,
        ({bool active, bool mobile, InstalledPack? entry, Widget page})
      >{};
  late final AnimationController _modeTransitionController;

  static const _desktopRailExtendedBreakpoint = 1280.0;
  static const _compactNavigationHeight = 64.0;
  static const _switchDuration = AppMotion.standard;

  @override
  void initState() {
    super.initState();
    _modeTransitionController =
        AnimationController(vsync: this, duration: _switchDuration)
          ..addStatusListener((status) {
            if (status == AnimationStatus.completed && mounted) {
              setState(() => _outgoingMode = null);
            }
          });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _modeTransitionController.value = 1;
    }
    unawaited(_syncDesktopPresenceForMode(_currentMode));
  }

  void _setMode(TransitMode mode) {
    if (!kTransitModeDestinations.any(
      (destination) => destination.mode == mode,
    )) {
      mode = TransitMode.bus;
    }
    if (mode == _currentMode) {
      return;
    }
    final outgoingMode = _currentMode;
    final animate = !MediaQuery.disableAnimationsOf(context);

    setState(() {
      _loadedModes.add(mode);
      _outgoingMode = animate ? outgoingMode : null;
      _currentMode = mode;
    });
    if (animate) _modeTransitionController.forward(from: 0);
    unawaited(_syncDesktopPresenceForMode(mode));
  }

  @override
  void dispose() {
    _modeTransitionController.dispose();
    super.dispose();
  }

  Future<void> _syncDesktopPresenceForMode(TransitMode mode) async {
    final controller = AppControllerScope.read(context);
    final l10n = AppLocalizations.of(context);
    final screenLabel = switch (mode) {
      TransitMode.bus => l10n.transitBusHomePresence,
      TransitMode.metro => l10n.transitMetro,
      TransitMode.thsr => l10n.transitThsr,
      TransitMode.tra => l10n.transitTra,
      TransitMode.youbike => l10n.transitYouBike,
    };
    final provider = switch (mode) {
      TransitMode.bus => controller.settings.provider,
      _ => null,
    };
    await desktopDiscordPresenceService.updateScreen(
      settings: controller.settings,
      screenLabel: screenLabel,
      provider: provider,
    );
  }

  @override
  Widget build(BuildContext context) {
    final library = AppControllerScope.read(context).uiPacks;
    return ListenableBuilder(
      listenable: library,
      builder: (context, _) => _buildShell(context, library.active),
    );
  }

  Widget _buildShell(BuildContext context, InstalledPack? entry) {
    final l10n = AppLocalizations.of(context);
    final order = entry?.pack.modes;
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
    final screens = kTransitModeDestinations
        .where((destination) => _loadedModes.contains(destination.mode))
        .map(
          (destination) => (
            mode: destination.mode,
            child: _pageForMode(
              destination.mode,
              isMobile: isMobile,
              entry: destination.mode == TransitMode.bus ? entry : null,
            ),
          ),
        )
        .toList();
    final orderedScreens = [
      ...screens.where((screen) => screen.mode != _currentMode),
      ...screens.where((screen) => screen.mode == _currentMode),
    ];

    final modeStack = Stack(
      fit: StackFit.expand,
      children: [
        for (final screen in orderedScreens)
          KeyedSubtree(
            key: ValueKey(screen.mode),
            child: _buildModeLayer(mode: screen.mode, child: screen.child),
          ),
        const WinterEffects(),
      ],
    );

    if (isMobile) {
      final mobileModeStack = MediaQuery.removePadding(
        context: context,
        removeBottom: true,
        child: modeStack,
      );
      return Column(
        children: [
          Expanded(child: mobileModeStack),
          StartupEntrance.bottomBar(child: _buildModeNavigation(destinations)),
        ],
      );
    }

    final colorScheme = Theme.of(context).colorScheme;
    final isExtendedRail = screenWidth >= _desktopRailExtendedBreakpoint;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NavigationRail(
          extended: isExtendedRail,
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
            (destination) => destination.mode == _currentMode,
          ),
          onDestinationSelected: (index) {
            if (index >= 0 && index < destinations.length) {
              _setMode(destinations[index].mode);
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
        ),
        VerticalDivider(
          width: 1,
          thickness: 1,
          color: colorScheme.outlineVariant,
        ),
        Expanded(child: modeStack),
      ],
    );
  }

  Widget _buildModeNavigation(List<TransitModeDestination> destinations) {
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
          child: NavigationBar(
            animationDuration: AppMotion.duration(context),
            height: _compactNavigationHeight,
            backgroundColor: Colors.transparent,
            elevation: 0,
            surfaceTintColor: Colors.transparent,
            labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
            selectedIndex: destinations.indexWhere(
              (destination) => destination.mode == _currentMode,
            ),
            onDestinationSelected: (index) {
              if (index >= 0 && index < destinations.length) {
                _setMode(destinations[index].mode);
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

  /// Adapted from #178: don't rebuild every visited transit screen at both
  /// ends of a fade. Include the install identity for the bus page only.
  /// TickerMode, localization, settings and other inherited inputs still flow.
  Widget _pageForMode(
    TransitMode mode, {
    required bool isMobile,
    required InstalledPack? entry,
  }) {
    final active = mode == _currentMode;
    final cached = _pages[mode];
    if (cached != null &&
        cached.active == active &&
        cached.mobile == isMobile &&
        identical(cached.entry, entry)) {
      return cached.page;
    }
    final screen = switch (mode) {
      TransitMode.bus =>
        entry == null
            ? const HomeScreen()
            : HomeScreen.withPack(entry: entry, selectMode: _setMode),
      TransitMode.metro => MetroScreen(
        isActive: active,
        adMinimumDensity: isMobile ? 4 : 1,
      ),
      TransitMode.thsr => ThsrScreen(
        isActive: active,
        adMinimumDensity: isMobile ? 4 : 1,
      ),
      TransitMode.tra => TraScreen(
        isActive: active,
        adMinimumDensity: isMobile ? 4 : 1,
      ),
      TransitMode.youbike => YouBikeScreen(
        isActive: active,
        adMinimumDensity: isMobile ? 4 : 1,
      ),
    };
    final page = BackgroundImageWrapper(pageKey: 'bus', child: screen);
    _pages[mode] = (active: active, mobile: isMobile, entry: entry, page: page);
    return page;
  }

  Widget _buildModeLayer({required TransitMode mode, required Widget child}) {
    final isActive = mode == _currentMode;
    final isOutgoing = mode == _outgoingMode;
    return Offstage(
      offstage: !isActive && !isOutgoing,
      child: IgnorePointer(
        ignoring: !isActive,
        child: ExcludeSemantics(
          excluding: !isActive,
          child: TickerMode(
            enabled: isActive,
            child: AnimatedBuilder(
              animation: _modeTransitionController,
              child: child,
              builder: (context, child) {
                final opacity = isActive && _outgoingMode != null
                    ? AppMotion.curve.transform(_modeTransitionController.value)
                    : 1.0;
                return Opacity(opacity: opacity, child: child);
              },
            ),
          ),
        ),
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
