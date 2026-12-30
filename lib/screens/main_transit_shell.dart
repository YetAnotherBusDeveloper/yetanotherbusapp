import 'dart:async';

import 'package:flutter/material.dart';

import '../app/bus_app.dart';
import '../core/app_motion.dart';
import '../core/desktop_discord_presence_service.dart';
import '../l10n/app_localizations.dart';
import '../ui_packs/pack.dart';
import '../ui_packs/pack_library.dart';
import '../widgets/background_image_wrapper.dart';
import '../widgets/christmas_decorations.dart';
import '../widgets/transit_drawer.dart';
import '../widgets/transit_navigation.dart';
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
  // Crossing the rail breakpoint reparents the stack from Column to Row.
  // Preserve open pages, pack-local state, and any ongoing native polling.
  final _stackKey = GlobalKey();
  final _pages =
      <
        TransitMode,
        ({
          bool active,
          bool mobile,
          PackActivation? entry,
          bool toolbarHidden,
          Widget page,
        })
      >{};
  late final AnimationController _modeTransitionController;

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
    final library = AppControllerScope.read(context).uiPacks;
    final selection = library.selection;
    if (selection != null &&
        selection.studioOnly &&
        ModalRoute.isCurrentOf(context) != false) {
      unawaited(library.enterHome(selection));
    }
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
    final motion = AppControllerScope.read(
      context,
    ).uiPacks.active?.pack.theme.motion;
    final animate = !AppMotion.isReduced(context) && motion != PackMotion.none;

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
      builder: (context, _) => library.selection?.studioOnly == true
          ? const SizedBox.shrink()
          : _buildShell(context, library.activation),
    );
  }

  Widget _buildShell(BuildContext context, PackActivation? entry) {
    // Content is keyed by mode identity, never its presentation order.
    final isMobile =
        MediaQuery.sizeOf(context).width < kDesktopNavigationRailBreakpoint;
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
      key: _stackKey,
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

    return TransitNavigation(
      pack: entry?.pack,
      selected: _currentMode,
      onSelected: _setMode,
      child: modeStack,
    );
  }

  /// Adapted from #178: don't rebuild every visited transit screen at both
  /// ends of a fade. Include the install identity for the bus page only.
  /// TickerMode, localization, settings and other inherited inputs still flow.
  Widget _pageForMode(
    TransitMode mode, {
    required bool isMobile,
    required PackActivation? entry,
  }) {
    final active = mode == _currentMode;
    final toolbarHidden =
        entry != null &&
        AppControllerScope.read(context).uiPacks.homeToolbarHidden;
    final cached = _pages[mode];
    if (cached != null &&
        cached.active == active &&
        cached.mobile == isMobile &&
        cached.toolbarHidden == toolbarHidden &&
        identical(cached.entry, entry)) {
      return cached.page;
    }
    final screen = switch (mode) {
      TransitMode.bus =>
        entry == null
            ? const HomeScreen()
            : HomeScreen.withPack(
                entry: entry,
                selectMode: _setMode,
                toolbarHidden: toolbarHidden,
              ),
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
    _pages[mode] = (
      active: active,
      mobile: isMobile,
      entry: entry,
      toolbarHidden: toolbarHidden,
      page: page,
    );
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
