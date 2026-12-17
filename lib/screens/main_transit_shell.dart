import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../app/bus_app.dart';
import '../core/app_motion.dart';
import '../core/desktop_discord_presence_service.dart';
import '../core/models.dart';
import '../l10n/app_localizations.dart';
import '../widgets/background_image_wrapper.dart';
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
  late List<TransitModeDestination> _destinations;
  TransitMode _currentMode = TransitMode.bus;
  TransitMode? _outgoingMode;
  (String, BusProvider?)? _lastPresence;
  final Set<TransitMode> _loadedModes = {TransitMode.bus};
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
    final settings = AppControllerScope.of(context).settings;
    _destinations = [
      for (final destination in kTransitModeDestinations)
        if (destination.availableIn(settings)) destination,
    ];
    final enabled = _destinations
        .map((destination) => destination.mode)
        .toSet();
    _loadedModes.retainAll(enabled);
    if (!enabled.contains(_currentMode) ||
        (_outgoingMode != null && !enabled.contains(_outgoingMode))) {
      _modeTransitionController.stop();
      _currentMode = TransitMode.bus;
      _outgoingMode = null;
    }
    if (MediaQuery.disableAnimationsOf(context)) {
      _modeTransitionController.value = 1;
    }
    unawaited(_syncDesktopPresenceForMode(_currentMode));
  }

  void _setMode(TransitMode mode) {
    // Even a callback captured immediately before a rebuild must not
    // re-open an option which is now disabled.
    final settings = AppControllerScope.read(context).settings;
    if (!_destinations.any(
      (destination) =>
          destination.mode == mode && destination.availableIn(settings),
    )) {
      return;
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
    // The whole shell now listens for settings changes. Do not overwrite
    // the presence of another route on unrelated controller notifications.
    final presence = (screenLabel, provider);
    if (presence == _lastPresence) return;
    _lastPresence = presence;
    await desktopDiscordPresenceService.updateScreen(
      settings: controller.settings,
      screenLabel: screenLabel,
      provider: provider,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isMobile = screenWidth < kDesktopNavigationRailBreakpoint;
    final destinations = _destinations;
    final showNavigation = destinations.length > 1;
    final screens = destinations
        .where((destination) => _loadedModes.contains(destination.mode))
        .map(
          (destination) => (
            mode: destination.mode,
            child: _buildScreenForMode(destination.mode, isMobile: isMobile),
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
      ],
    );

    if (isMobile) {
      final mobileModeStack = MediaQuery.removePadding(
        context: context,
        removeBottom: showNavigation,
        child: modeStack,
      );
      return Column(
        children: [
          Expanded(child: mobileModeStack),
          if (showNavigation) _buildModeNavigation(destinations),
        ],
      );
    }

    final colorScheme = Theme.of(context).colorScheme;
    final isExtendedRail = screenWidth >= _desktopRailExtendedBreakpoint;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showNavigation)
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
        if (showNavigation)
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

  Widget _buildScreenForMode(TransitMode mode, {required bool isMobile}) {
    return switch (mode) {
      TransitMode.bus => const HomeScreen(),
      TransitMode.metro => MetroScreen(
        isActive: mode == _currentMode,
        adMinimumDensity: isMobile ? 4 : 1,
      ),
      TransitMode.thsr => ThsrScreen(
        isActive: mode == _currentMode,
        adMinimumDensity: isMobile ? 4 : 1,
      ),
      TransitMode.tra => TraScreen(
        isActive: mode == _currentMode,
        adMinimumDensity: isMobile ? 4 : 1,
      ),
      TransitMode.youbike => YouBikeScreen(
        isActive: mode == _currentMode,
        adMinimumDensity: isMobile ? 4 : 1,
      ),
    };
  }

  Widget _buildModeLayer({required TransitMode mode, required Widget child}) {
    final isActive = mode == _currentMode;
    final isOutgoing = mode == _outgoingMode;
    // All 5 transit modes share the 'bus' (main/home) page key
    // so the background image is shared across the home page tabs.
    const pageKey = 'bus';
    final content = BackgroundImageWrapper(pageKey: pageKey, child: child);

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
              child: content,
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
