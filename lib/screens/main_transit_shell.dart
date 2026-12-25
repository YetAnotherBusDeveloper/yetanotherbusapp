import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../app/app_theme.dart';
import '../app/bus_app.dart';
import '../core/app_motion.dart';
import '../core/desktop_discord_presence_service.dart';
import '../l10n/app_localizations.dart';
import '../widgets/background_image_wrapper.dart';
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
  final Set<TransitMode> _loadedModes = {TransitMode.bus};

  /// The pages as last built. Handing out the same widget again keeps a switch
  /// from rebuilding the pages that have nothing to do with it.
  final Map<TransitMode, ({bool isActive, bool isMobile, Widget page})> _pages =
      {};
  late final AnimationController _modeTransitionController;

  static const _desktopRailExtendedBreakpoint = 1280.0;
  static const _compactNavigationHeight = 64.0;
  static const _navigationMargin = 10.0;
  static const _switchDuration = AppMotion.quick;

  late final Animation<double> _arrival = _modeTransitionController.drive(
    CurveTween(curve: Curves.easeOutCubic),
  );

  @override
  void initState() {
    super.initState();
    _modeTransitionController = AnimationController(
      vsync: this,
      duration: _switchDuration,
      value: 1,
    );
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
    setState(() {
      _loadedModes.add(mode);
      _currentMode = mode;
    });
    // A native map cannot fade without being copied for every frame.
    if (mode == TransitMode.youbike || AppMotion.isReduced(context)) {
      _modeTransitionController.value = 1;
    } else {
      unawaited(_modeTransitionController.forward(from: 0));
    }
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
    final l10n = AppLocalizations.of(context);
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isMobile = screenWidth < kDesktopNavigationRailBreakpoint;
    final screens = kTransitModeDestinations
        .where((destination) => _loadedModes.contains(destination.mode))
        .map(
          (destination) => (
            mode: destination.mode,
            child: _pageForMode(destination.mode, isMobile: isMobile),
          ),
        )
        .toList();
    final modeStack = Stack(
      fit: StackFit.expand,
      children: [
        for (final screen in screens)
          KeyedSubtree(
            key: ValueKey(screen.mode),
            child: _buildModeLayer(mode: screen.mode, child: screen.child),
          ),
      ],
    );

    if (isMobile) {
      // The lists go on under a bar that floats.
      return ColoredBox(
        color: Theme.of(context).scaffoldBackgroundColor,
        child: Stack(
          fit: StackFit.expand,
          children: [
            modeStack,
            Align(
              alignment: Alignment.bottomCenter,
              child: StartupEntrance.bottomBar(child: _buildModeNavigation()),
            ),
          ],
        ),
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
          selectedIndex: kTransitModeDestinations.indexWhere(
            (destination) => destination.mode == _currentMode,
          ),
          onDestinationSelected: (index) {
            if (index >= 0 && index < kTransitModeDestinations.length) {
              _setMode(kTransitModeDestinations[index].mode);
            }
          },
          labelType: isExtendedRail ? null : NavigationRailLabelType.all,
          destinations: [
            for (final destination in kTransitModeDestinations)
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

  Widget _buildModeNavigation() {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final colors = theme.colorScheme;
    final insets = MediaQuery.paddingOf(context);
    final bar = NavigationBar(
      animationDuration: AppMotion.duration(context),
      height: _compactNavigationHeight,
      backgroundColor: Colors.transparent,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      selectedIndex: kTransitModeDestinations.indexWhere(
        (destination) => destination.mode == _currentMode,
      ),
      onDestinationSelected: (index) {
        if (index >= 0 && index < kTransitModeDestinations.length) {
          _setMode(kTransitModeDestinations[index].mode);
        }
      },
      destinations: [
        for (final destination in kTransitModeDestinations)
          NavigationDestination(
            icon: Icon(destination.icon),
            selectedIcon: Icon(destination.icon),
            label: _transitModeLabel(l10n, destination.mode),
          ),
      ],
    );
    if (!_isFloating(context)) {
      // NavigationBar has its own SafeArea. The status-bar inset belongs to
      // the page above, not to this bottom bar; keep the other insets intact.
      return MediaQuery.removePadding(
        context: context,
        removeTop: true,
        child: Material(
          color: colors.surfaceContainerHigh,
          elevation: 8,
          shadowColor: colors.shadow.withValues(alpha: 0.2),
          shape: Border(top: BorderSide(color: colors.outlineVariant)),
          child: SafeArea(top: false, child: bar),
        ),
      );
    }
    return Padding(
      padding: EdgeInsets.fromLTRB(
        insets.left + 14,
        0,
        insets.right + 14,
        _navigationBottom(context),
      ),
      // NavigationBar has its own SafeArea, but the insets are around the bar.
      child: MediaQuery.removePadding(
        context: context,
        removeLeft: true,
        removeTop: true,
        removeRight: true,
        removeBottom: true,
        child: Material(
          color: colors.surfaceContainerHigh.withValues(alpha: .96),
          elevation: 10,
          shadowColor: Colors.black.withValues(alpha: .5),
          surfaceTintColor: Colors.transparent,
          shape: StadiumBorder(
            side: BorderSide(
              color: colors.outlineVariant.withValues(alpha: .6),
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: bar,
        ),
      ),
    );
  }

  /// Phones without a home button leave more room below than the bar needs.
  double _navigationBottom(BuildContext context) =>
      math.max(_navigationMargin, MediaQuery.paddingOf(context).bottom - 12);

  static bool _isFloating(BuildContext context) =>
      Theme.of(context).look.hasFloatingBar;

  /// The lists end above a floating bar, but show under it. The bicycle map has
  /// its buttons down there, and stays above, as all pages do with a docked one.
  Widget _aboveNavigation(TransitMode mode, Widget page) => Builder(
    builder: (context) {
      final isFloating = _isFloating(context);
      final height =
          _compactNavigationHeight +
          (isFloating
              ? _navigationBottom(context)
              : MediaQuery.paddingOf(context).bottom);
      if (!isFloating || mode == TransitMode.youbike) {
        return Padding(
          padding: EdgeInsets.only(
            bottom: height + (isFloating ? _navigationMargin : 0),
          ),
          child: MediaQuery.removePadding(
            context: context,
            removeBottom: true,
            child: page,
          ),
        );
      }
      final media = MediaQuery.of(context);
      return MediaQuery(
        data: media.copyWith(
          padding: media.padding.copyWith(bottom: height),
          viewPadding: media.viewPadding.copyWith(bottom: height),
        ),
        child: page,
      );
    },
  );

  Widget _pageForMode(TransitMode mode, {required bool isMobile}) {
    final isActive = mode == _currentMode;
    final last = _pages[mode];
    if (last != null &&
        last.isActive == isActive &&
        last.isMobile == isMobile) {
      return last.page;
    }
    final page = BackgroundImageWrapper(
      // All 5 transit modes share the 'bus' (main/home) page key
      // so the background image is shared across the home page tabs.
      pageKey: 'bus',
      child: isMobile
          ? _aboveNavigation(mode, _buildScreenForMode(mode, isMobile: true))
          : _buildScreenForMode(mode, isMobile: false),
    );
    _pages[mode] = (isActive: isActive, isMobile: isMobile, page: page);
    return page;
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

  /// The page that is left goes at once, so that only one page is drawn while
  /// the next comes in.
  Widget _buildModeLayer({required TransitMode mode, required Widget child}) {
    final isActive = mode == _currentMode;
    return Offstage(
      offstage: !isActive,
      child: IgnorePointer(
        ignoring: !isActive,
        child: ExcludeSemantics(
          excluding: !isActive,
          child: TickerMode(
            enabled: isActive,
            child: FadeTransition(
              opacity: isActive ? _arrival : kAlwaysCompleteAnimation,
              child: RepaintBoundary(child: child),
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
