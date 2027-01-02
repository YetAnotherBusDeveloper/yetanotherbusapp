import 'dart:async';
import 'dart:io';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:palette_generator/palette_generator.dart';

import '../core/announcement_models.dart';
import '../core/announcement_push_service.dart';
import '../core/app_controller.dart';
import '../core/app_motion.dart';
import '../core/auth_service.dart';
import '../core/app_analytics.dart';
import '../core/app_routes.dart';
import '../core/app_launch_service.dart';
import '../core/android_home_integration.dart';
import '../core/desktop_discord_presence_service.dart';
import '../core/desktop_discord_route_observer.dart';
import '../core/app_route_observer.dart';
import '../core/auth_token_store.dart';
import '../core/christmas_theme.dart';
import '../core/ios_widget_integration.dart';
import '../core/interface_scale_text_scaler.dart';
import '../core/models.dart';
import '../core/remote_trip_service.dart';
import '../core/route_detail_launch_bridge.dart';
import '../core/startup_permission_service.dart';
import '../core/web_update_checker_stub.dart'
    if (dart.library.html) '../core/web_update_checker_web.dart'
    as web_update;

import '../screens/account_screen.dart';
import '../screens/announcement_detail_page.dart';
import '../screens/announcements_page.dart';
import '../screens/bus_map_screen.dart';
import '../screens/database_settings_screen.dart';
import '../screens/feedback_screen.dart';
import '../screens/favorites_screen.dart';
import '../screens/main_transit_shell.dart';
import '../screens/nearby_screen.dart';
import '../screens/onboarding_screen.dart';
import '../screens/privacy_policy_page.dart';
import '../screens/route_detail_navigation.dart';
import '../screens/station_detail_screen.dart';
import '../screens/search_screen.dart';
import '../screens/settings_screen.dart';
import '../screens/terms_of_service_page.dart';
import '../widgets/app_update_dialog.dart';
import '../widgets/auth_link_result_presenter.dart';
import '../widgets/announcement_popup_dialog.dart';
import '../widgets/database_update_dialog.dart';
import '../widgets/remote_trip_dialogs.dart';
import '../widgets/startup_transition.dart';
import '../l10n/app_localizations.dart';
import '../l10n/localized_labels.dart';

class BusApp extends StatelessWidget {
  const BusApp({
    required this.controller,
    required this.analytics,
    this.automaticSeedColor,
    this.automaticSeedPath,
    this.startup,
    super.key,
  });

  final AppController controller;
  final AppAnalytics analytics;
  final Color? automaticSeedColor;
  final String? automaticSeedPath;

  /// Plays when the app opens on its home screen.
  final StartupAnimation? startup;

  @override
  Widget build(BuildContext context) {
    return AppControllerScope(
      controller: controller,
      child: DynamicColorBuilder(
        builder: (lightDynamic, darkDynamic) {
          return _AutomaticBackgroundColor(
            controller: controller,
            initialSeedColor: automaticSeedColor,
            initialPath: automaticSeedPath,
            builder: (automaticSeedColor) => AnimatedBuilder(
              animation: controller.rootRevision,
              builder: (context, _) {
                return MaterialApp(
                  onGenerateTitle: (context) =>
                      AppLocalizations.of(context).appTitle,
                  debugShowCheckedModeBanner: false,
                  locale: controller.settings.language,
                  localizationsDelegates:
                      AppLocalizations.localizationsDelegates,
                  supportedLocales: AppLocalizations.supportedLocales,
                  themeMode: controller.settings.themeMode,
                  theme: _buildTheme(
                    Brightness.light,
                    settings: controller.settings,
                    dynamicColorScheme: lightDynamic,
                    automaticSeedColor: automaticSeedColor,
                  ),
                  darkTheme: _buildTheme(
                    Brightness.dark,
                    settings: controller.settings,
                    dynamicColorScheme: darkDynamic,
                    automaticSeedColor: automaticSeedColor,
                  ),
                  navigatorObservers: [
                    appRouteObserver,
                    DesktopDiscordRouteObserver(controller),
                    analytics.observer,
                  ],
                  builder: (context, child) {
                    final content = AnnotatedRegion<SystemUiOverlayStyle>(
                      value: AppBarTheme.of(context).systemOverlayStyle!,
                      child: child ?? const SizedBox.shrink(),
                    );
                    final mediaQuery = MediaQuery.maybeOf(context);
                    if (mediaQuery == null) {
                      return content;
                    }
                    return MediaQuery(
                      data: mediaQuery.copyWith(
                        textScaler: InterfaceScaleTextScaler(
                          systemTextScaler: mediaQuery.textScaler,
                          interfaceScale: controller.settings.interfaceScale,
                        ),
                      ),
                      child: content,
                    );
                  },
                  onGenerateRoute: (settings) =>
                      _buildAppRoute(settings, controller),
                  onGenerateInitialRoutes: (initialRoute) =>
                      _buildInitialRoutes(initialRoute, controller, startup),
                  onUnknownRoute: (_) => _buildHomeRoute(controller),
                );
              },
            ),
          );
        },
      ),
    );
  }

  ThemeData _buildTheme(
    Brightness brightness, {
    required AppSettings settings,
    ColorScheme? dynamicColorScheme,
    Color? automaticSeedColor,
  }) {
    final useAmoled = settings.useAmoledDark && brightness == Brightness.dark;

    // Automatic color falls back to the system scheme while no image is set.
    final seedColor = switch (settings.colorSource) {
      AppColorSource.custom => settings.seedColor,
      AppColorSource.automatic => automaticSeedColor,
      AppColorSource.system => null,
    };
    // The Christmas theme only borrows the colours. What was chosen stays
    // saved, and is back the moment the theme is switched off.
    var colorScheme = ChristmasTheme.isActive(settings)
        ? ChristmasTheme.colorScheme(brightness)
        : seedColor != null
        ? ColorScheme.fromSeed(seedColor: seedColor, brightness: brightness)
        : (dynamicColorScheme ??
              ColorScheme.fromSeed(
                seedColor: const Color(0xFF0B7285),
                brightness: brightness,
              ));

    if (useAmoled) {
      colorScheme = colorScheme.copyWith(
        surface: Colors.black,
        surfaceDim: Colors.black,
        surfaceBright: const Color(0xFF1A1A1A),
        surfaceContainerLowest: Colors.black,
        surfaceContainerLow: const Color(0xFF0A0A0A),
        surfaceContainer: const Color(0xFF111111),
        surfaceContainerHigh: const Color(0xFF1A1A1A),
        surfaceContainerHighest: const Color(0xFF222222),
      );
    }

    final Color? scaffoldBackground;
    if (brightness == Brightness.light) {
      scaffoldBackground = const Color(0xFFF5F7F2);
    } else if (useAmoled) {
      scaffoldBackground = Colors.black;
    } else {
      scaffoldBackground = null;
    }

    // When background images are active, apply overlayOpacity to
    // Cards, AppBar, and BottomBar so content remains readable.
    final hasBackgroundImage = settings.pageBackgroundImagePaths.isNotEmpty;
    final overlayAlpha = hasBackgroundImage && !useAmoled
        ? settings.overlayOpacity.clamp(0.0, 1.0)
        : 1.0;

    // Use real alpha on component surfaces so the background image remains
    // visible behind AppBar, cards, inputs, and bottom bars.
    final Color overlaySurface = hasBackgroundImage && !useAmoled
        ? colorScheme.surface.withValues(alpha: overlayAlpha)
        : (scaffoldBackground ?? colorScheme.surface);
    final Color overlaySurfaceContainer = hasBackgroundImage && !useAmoled
        ? (useAmoled ? const Color(0xFF0A0A0A) : colorScheme.surfaceContainer)
              .withValues(alpha: overlayAlpha)
        : (useAmoled ? const Color(0xFF0A0A0A) : colorScheme.surface);
    final Color overlayInputFill = hasBackgroundImage && !useAmoled
        ? colorScheme.surface.withValues(alpha: overlayAlpha)
        : (useAmoled ? const Color(0xFF0A0A0A) : colorScheme.surface);

    final systemIcons = brightness == Brightness.dark
        ? Brightness.light
        : Brightness.dark;

    return ThemeData(
      useMaterial3: true,
      pageTransitionsTheme: AppMotion.pageTransitions,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: scaffoldBackground,
      appBarTheme: AppBarTheme(
        centerTitle: false,
        backgroundColor: hasBackgroundImage && !useAmoled
            ? overlaySurface
            : Colors.transparent,
        foregroundColor: colorScheme.onSurface,
        elevation: 0,
        // An app bar takes its transparent background for a dark one, and would
        // make the clock white on light pages.
        systemOverlayStyle: SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: systemIcons,
          statusBarBrightness: brightness,
          systemNavigationBarColor: scaffoldBackground ?? colorScheme.surface,
          systemNavigationBarDividerColor: Colors.transparent,
          systemNavigationBarIconBrightness: systemIcons,
          systemNavigationBarContrastEnforced: false,
        ),
      ),
      cardTheme: CardThemeData(
        color: hasBackgroundImage && !useAmoled
            ? overlaySurfaceContainer
            : (useAmoled ? const Color(0xFF0A0A0A) : colorScheme.surface),
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: BorderSide(color: colorScheme.outlineVariant),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: overlayInputFill,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide(color: colorScheme.outlineVariant),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide(color: colorScheme.outlineVariant),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide(color: colorScheme.primary, width: 1.6),
        ),
      ),
      bottomAppBarTheme: BottomAppBarThemeData(
        color: hasBackgroundImage && !useAmoled ? overlaySurface : null,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      ),
    );
  }
}

String? automaticBackgroundColorPath(AppSettings settings) {
  if (settings.colorSource != AppColorSource.automatic) {
    return null;
  }
  final paths = settings.pageBackgroundImagePaths;
  if (paths['bus']?.trim().isNotEmpty == true) {
    return paths['bus'];
  }
  return paths.values.cast<String?>().firstWhere(
    (value) => value?.trim().isNotEmpty == true,
    orElse: () => null,
  );
}

Future<Color?> resolveAutomaticBackgroundColor(String? path) async {
  if (path == null) {
    return null;
  }
  try {
    final ImageProvider provider = kIsWeb
        ? NetworkImage(path)
        : FileImage(File(path));
    final palette = await PaletteGenerator.fromImageProvider(
      provider,
      size: const Size(128, 128),
      maximumColorCount: 10,
    );
    return palette.dominantColor?.color;
  } catch (_) {
    return null;
  }
}

class _AutomaticBackgroundColor extends StatefulWidget {
  const _AutomaticBackgroundColor({
    required this.controller,
    required this.initialSeedColor,
    required this.initialPath,
    required this.builder,
  });

  final AppController controller;
  final Color? initialSeedColor;
  final String? initialPath;
  final Widget Function(Color? automaticSeedColor) builder;

  @override
  State<_AutomaticBackgroundColor> createState() =>
      _AutomaticBackgroundColorState();
}

class _AutomaticBackgroundColorState extends State<_AutomaticBackgroundColor> {
  Color? _seedColor;
  String? _resolvedPath;

  @override
  void initState() {
    super.initState();
    _seedColor = widget.initialSeedColor;
    _resolvedPath = _seedColor == null ? null : widget.initialPath;
    widget.controller.addListener(_updateColor);
    _updateColor();
    // Display the cached palette immediately, then refresh it after painting.
    final path = _resolvedPath;
    if (path != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _resolvedPath == path) unawaited(_extractColor(path));
      });
    }
  }

  @override
  void didUpdateWidget(covariant _AutomaticBackgroundColor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_updateColor);
      widget.controller.addListener(_updateColor);
      _seedColor = widget.initialSeedColor;
      _resolvedPath = _seedColor == null ? null : widget.initialPath;
      _updateColor();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_updateColor);
    super.dispose();
  }

  void _updateColor() {
    final path = automaticBackgroundColorPath(widget.controller.settings);
    if (path == _resolvedPath) return;
    _resolvedPath = path;
    if (_seedColor != null && mounted) setState(() => _seedColor = null);
    if (path == null) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _resolvedPath != path) return;
      unawaited(_extractColor(path));
    });
  }

  Future<void> _extractColor(String path) async {
    try {
      final color = await resolveAutomaticBackgroundColor(path);
      if (!mounted || _resolvedPath != path) return;
      if (color == null && _seedColor != null) return;
      if (color != _seedColor) setState(() => _seedColor = color);
      if (color != null) {
        try {
          await widget.controller.storage.saveBackgroundColorCache(
            path,
            color.toARGB32(),
          );
        } catch (_) {
          // A palette cache failure must not change the resolved theme.
        }
      }
    } catch (_) {
      if (mounted && _resolvedPath == path && _seedColor != null) {
        setState(() => _seedColor = null);
      }
    }
  }

  @override
  Widget build(BuildContext context) => widget.builder(_seedColor);
}

Route<dynamic> _buildHomeRoute(
  AppController controller, {
  String location = AppRoutes.home,
  StartupAnimation? startup,
}) {
  return MaterialPageRoute<void>(
    settings: RouteSettings(name: location),
    builder: (_) => _AppHome(controller: controller, startup: startup),
  );
}

Route<dynamic>? _buildAppRoute(
  RouteSettings settings,
  AppController controller,
) {
  final intent = parseAppRoute(settings.name);
  switch (intent.kind) {
    case AppRouteKind.home:
      return _buildHomeRoute(controller, location: intent.location);
    case AppRouteKind.search:
      return MaterialPageRoute<void>(
        settings: const RouteSettings(name: AppRoutes.search),
        builder: (_) => const SearchScreen(),
      );
    case AppRouteKind.favorites:
      return MaterialPageRoute<void>(
        settings: const RouteSettings(name: AppRoutes.favorites),
        builder: (_) => const FavoritesScreen(),
      );
    case AppRouteKind.nearby:
      return MaterialPageRoute<void>(
        settings: const RouteSettings(name: AppRoutes.nearby),
        builder: (_) => const NearbyScreen(),
      );
    case AppRouteKind.settings:
      return MaterialPageRoute<void>(
        settings: const RouteSettings(name: AppRoutes.settings),
        builder: (_) => const SettingsScreen(),
      );
    case AppRouteKind.account:
      return MaterialPageRoute<void>(
        settings: const RouteSettings(name: AppRoutes.account),
        builder: (_) => const AccountScreen(),
      );
    case AppRouteKind.feedback:
      return MaterialPageRoute<void>(
        settings: const RouteSettings(name: AppRoutes.feedback),
        builder: (_) => const FeedbackScreen(),
      );
    case AppRouteKind.databaseSettings:
      return MaterialPageRoute<void>(
        settings: const RouteSettings(name: AppRoutes.databaseSettings),
        builder: (_) => const DatabaseSettingsScreen(),
      );
    case AppRouteKind.termsOfService:
      return MaterialPageRoute<void>(
        settings: const RouteSettings(name: AppRoutes.termsOfService),
        builder: (_) => const TermsOfServicePage(),
      );
    case AppRouteKind.privacyPolicy:
      return MaterialPageRoute<void>(
        settings: const RouteSettings(name: AppRoutes.privacyPolicy),
        builder: (_) => const PrivacyPolicyPage(),
      );
    case AppRouteKind.announcements:
      return MaterialPageRoute<void>(
        settings: const RouteSettings(name: AppRoutes.announcements),
        builder: (_) => const AnnouncementsPage(),
      );
    case AppRouteKind.busMap:
      return MaterialPageRoute<void>(
        settings: RouteSettings(name: intent.location),
        builder: (_) => BusMapScreen(initialProvider: intent.provider),
      );
    case AppRouteKind.announcementDetail:
      final announcementId = intent.announcementId;
      if (announcementId == null || announcementId.isEmpty) {
        return null;
      }
      return MaterialPageRoute<void>(
        settings: RouteSettings(name: intent.location),
        builder: (_) => AnnouncementDetailPage(announcementId: announcementId),
      );
    case AppRouteKind.routeDetail:
      final provider = intent.provider;
      final routeKey = intent.routeKey;
      if (provider == null || routeKey == null) {
        return null;
      }
      return buildRouteDetailRoute(
        routeKey: routeKey,
        provider: provider,
        routeIdHint: intent.routeId,
        initialPathId: intent.pathId,
        initialStopId: intent.stopId,
        initialDestinationPathId: intent.destinationPathId,
        initialDestinationStopId: intent.destinationStopId,
      );
    case AppRouteKind.stationDetail:
      final provider = intent.provider;
      final stationId = intent.stationId;
      if (provider == null || stationId == null) {
        return null;
      }
      return MaterialPageRoute<void>(
        settings: RouteSettings(name: intent.location),
        builder: (_) =>
            StationDetailScreen(provider: provider, stationId: stationId),
      );
    case AppRouteKind.stopDetail:
    case AppRouteKind.unknown:
      return null;
  }
}

List<Route<dynamic>> _buildInitialRoutes(
  String initialRoute,
  AppController controller,
  StartupAnimation? startup,
) {
  final intent = parseAppRoute(initialRoute);
  if (intent.kind == AppRouteKind.home) {
    return [
      _buildHomeRoute(controller, location: intent.location, startup: startup),
    ];
  }

  startup?.finish();
  final homeRoute = _buildHomeRoute(controller);
  final leafRoute = _buildAppRoute(
    RouteSettings(name: intent.location),
    controller,
  );
  if (leafRoute == null) {
    return [homeRoute];
  }
  return [homeRoute, leafRoute];
}

class _AppHome extends StatefulWidget {
  const _AppHome({required this.controller, this.startup});

  final AppController controller;
  final StartupAnimation? startup;

  @override
  State<_AppHome> createState() => _AppHomeState();
}

class _AppHomeState extends State<_AppHome> with WidgetsBindingObserver {
  bool _startupCheckScheduled = false;
  bool _widgetSyncScheduled = false;
  bool _announcementCheckScheduled = false;
  bool _accountSyncPromptScheduled = false;
  bool _showingAnnouncementPopup = false;
  bool _showingAccountSyncPrompt = false;
  AppLaunchAction? _pendingLaunchAction;
  String? _pendingAnnouncementOpenId;
  final Set<String> _deferredAnnouncementPopupIds = <String>{};
  StreamSubscription<AppLaunchAction>? _launchSubscription;
  StreamSubscription<String>? _announcementOpenSubscription;
  StreamSubscription<RemotePushAction>? _remoteOpenSubscription;
  RemotePushAction? _pendingRemoteAction;
  final RemoteTripOpener _remoteTrips = RemoteTripOpener();
  DateTime? _lastRemoteTripPullAt;
  (AuthSession, bool)? _foregroundTripState;
  bool _showingRemoteTripPrompt = false;
  Timer? _remoteTripPullTimer;
  StreamSubscription<web_update.WebUpdateCheckResult>? _webUpdateSubscription;
  Timer? _winterRefresh;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.controller.addListener(_handleControllerChanged);
    AnnouncementPushService.instance.registration.configure(
      tracking: widget.controller.settings.enableRouteBackgroundMonitor,
      locale: widget.controller.settings.language,
    );
    _scheduleWinterRefresh();
    unawaited(AndroidHomeIntegration.setApplicationInForeground(true));
    _pendingLaunchAction = AppLaunchService.instance.takePendingInitialAction();
    _pendingAnnouncementOpenId = AnnouncementPushService.instance
        .takePendingAnnouncementId();
    _pendingRemoteAction = AnnouncementPushService.instance
        .takePendingRemoteAction();
    if (_pendingLaunchAction != null ||
        _pendingAnnouncementOpenId != null ||
        _pendingRemoteAction != null) {
      widget.startup?.finish();
    }
    _launchSubscription = AppLaunchService.instance.actions.listen((action) {
      _pendingLaunchAction = action;
      _maybeScheduleLaunchAction();
    });
    _announcementOpenSubscription = AnnouncementPushService
        .instance
        .announcementOpens
        .listen((announcementId) {
          _pendingAnnouncementOpenId = announcementId;
          _maybeScheduleAnnouncementOpen();
        });
    _remoteOpenSubscription = AnnouncementPushService.instance.remoteOpens
        .listen((action) {
          _pendingRemoteAction = action;
          _maybeScheduleRemoteAction();
        });
    _scheduleRemoteTripPull();
    _scheduleIOSWidgetSync();
    if (!widget.controller.needsOnboarding) _scheduleStartupPermissionPrompt();
    _initWebUpdateChecker();
  }

  // A transit dashboard can stay open overnight without a resume event.
  void _scheduleWinterRefresh() {
    _winterRefresh?.cancel();
    final now = seasonalClock();
    final midnight = DateTime(now.year, now.month, now.day + 1);
    _winterRefresh = Timer(midnight.difference(now), () {
      widget.controller.refreshSeasonalTheme();
      _scheduleWinterRefresh();
    });
  }

  void _scheduleStartupPermissionPrompt() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(StartupPermissionService.instance.requestInitialPermissions());
    });
  }

  void _initWebUpdateChecker() {
    if (!kIsWeb) return;
    final checker = web_update.createWebUpdateChecker();
    if (checker == null) return;
    _webUpdateSubscription = checker.onUpdateAvailable.listen((result) {
      if (!mounted) return;
      _showWebUpdateBanner(result);
    });
    checker.startPeriodicCheck();
  }

  void _showWebUpdateBanner(web_update.WebUpdateCheckResult result) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final l10n = AppLocalizations.of(context);
    messenger?.showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 8),
        content: Text(
          l10n.shellWebUpdateAvailable(
            result.latestVersion,
            result.latestBuildNumber,
          ),
        ),
        action: SnackBarAction(
          label: l10n.commonReload,
          onPressed: () => web_update.reloadPage(),
        ),
      ),
    );
  }

  @override
  void dispose() {
    unawaited(AndroidHomeIntegration.setApplicationInForeground(false));
    unawaited(desktopDiscordPresenceService.dispose());
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_handleControllerChanged);
    _winterRefresh?.cancel();
    _launchSubscription?.cancel();
    _announcementOpenSubscription?.cancel();
    _remoteOpenSubscription?.cancel();
    _remoteTripPullTimer?.cancel();
    _webUpdateSubscription?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final isForeground = switch (state) {
      AppLifecycleState.resumed => true,
      AppLifecycleState.inactive => true,
      AppLifecycleState.hidden => false,
      AppLifecycleState.paused => false,
      AppLifecycleState.detached => false,
    };
    unawaited(AndroidHomeIntegration.setApplicationInForeground(isForeground));
    if (!isForeground) {
      AnnouncementPushService.instance.activeChanged(false);
      _winterRefresh?.cancel();
      // A quick switch to Discord and back can create a new request well
      // inside the same-foreground debounce window.
      _remoteTripPullTimer?.cancel();
      _lastRemoteTripPullAt = null;
      _foregroundTripState = null;
    }
    if (state == AppLifecycleState.resumed) {
      AnnouncementPushService.instance.activeChanged(
        true,
        locale: widget.controller.settings.language,
      );
      _maybeScheduleRemoteAction();
      _syncIOSWidgets();
      widget.controller.scheduleForegroundAccountSync();
      widget.controller.refreshSeasonalTheme();
      _scheduleWinterRefresh();
      RemoteTripStatusReporter.instance.retryNow();
      _scheduleRemoteTripPull();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _maybeScheduleStartupCheck();
    _maybeScheduleAccountSyncPrompt();
    _maybeScheduleLaunchAction();
    _maybeScheduleAnnouncementOpen();
    _maybeScheduleRemoteAction();
    _maybeScheduleAnnouncementChecks();
  }

  @override
  void didUpdateWidget(covariant _AppHome oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_handleControllerChanged);
      widget.controller.addListener(_handleControllerChanged);
    }
    _maybeScheduleStartupCheck();
    _maybeScheduleAccountSyncPrompt();
    _maybeScheduleLaunchAction();
    _maybeScheduleAnnouncementOpen();
    _maybeScheduleRemoteAction();
    _maybeScheduleAnnouncementChecks();
  }

  void _handleControllerChanged() {
    AnnouncementPushService.instance.registration.configure(
      tracking: widget.controller.settings.enableRouteBackgroundMonitor,
      locale: widget.controller.settings.language,
    );
    _observeForegroundTrips();
    _maybeScheduleAccountSyncPrompt();
    _maybeScheduleLaunchAction();
    _maybeScheduleAnnouncementOpen();
    _maybeScheduleRemoteAction();
  }

  void _maybeScheduleStartupCheck() {
    if (_startupCheckScheduled || widget.controller.needsOnboarding) {
      return;
    }

    _startupCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _runStartupCheck();
    });
  }

  void _maybeScheduleAccountSyncPrompt() {
    if (_accountSyncPromptScheduled ||
        _showingAccountSyncPrompt ||
        !widget.controller.shouldPromptToEnableAccountSync) {
      return;
    }
    _accountSyncPromptScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _accountSyncPromptScheduled = false;
      unawaited(_showAccountSyncPromptIfNeeded());
    });
  }

  Future<void> _showAccountSyncPromptIfNeeded() async {
    if (!mounted ||
        _showingAccountSyncPrompt ||
        !widget.controller.shouldPromptToEnableAccountSync) {
      return;
    }
    _showingAccountSyncPrompt = true;
    final l10n = AppLocalizations.of(context);
    final enabled = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        return AlertDialog(
          title: Text(l10n.shellEnableSyncTitle),
          content: Text(l10n.shellEnableSyncDescription),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(l10n.commonNotNow),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(l10n.shellEnableSyncAction),
            ),
          ],
        );
      },
    );
    _showingAccountSyncPrompt = false;
    if (!mounted) {
      return;
    }
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      await widget.controller.setAccountSyncEnabled(enabled == true);
      if (!mounted) {
        return;
      }
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            enabled == true ? l10n.shellSyncEnabled : l10n.shellSyncSkipped,
          ),
        ),
      );
    } catch (error) {
      if (!mounted) {
        return;
      }
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            l10n.shellSyncPreferenceFailed(localizedFriendlyError(l10n, error)),
          ),
        ),
      );
    }
  }

  void _scheduleIOSWidgetSync() {
    if (_widgetSyncScheduled) {
      return;
    }

    _widgetSyncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _widgetSyncScheduled = false;
      _syncIOSWidgets();
    });
  }

  void _syncIOSWidgets() {
    unawaited(() async {
      try {
        await widget.controller.ensureFavoritesReady();
        if (!mounted) return;
        await IOSWidgetIntegration.syncFavoriteGroups(
          widget.controller.favoriteGroups,
          waitForBridge: true,
        );
      } catch (_) {
        // Never publish a default-empty collection when hydration fails.
      }
    }());
  }

  void _maybeScheduleLaunchAction() {
    final action = _pendingLaunchAction;
    // Signing in is part of the first launch. Everything else opens a page, so
    // it waits.
    if (action == null ||
        (widget.controller.needsOnboarding &&
            action.target != AppLaunchTarget.authCallback)) {
      return;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _consumeLaunchAction();
    });
    // Nothing may be moving on the screen that somebody comes back to.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _maybeScheduleAnnouncementOpen() {
    if (_pendingAnnouncementOpenId == null ||
        widget.controller.needsOnboarding) {
      return;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_consumeAnnouncementOpen());
    });
    // Native notification taps can arrive while Flutter is completely idle.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _maybeScheduleRemoteAction() {
    if (_pendingRemoteAction == null || widget.controller.needsOnboarding) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_consumeRemoteAction());
    });
    // As with announcements, the tap can arrive while Flutter is idle.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Opens a tapped remote trip request / arrival reminder / route share.
  Future<void> _consumeRemoteAction() async {
    final action = _pendingRemoteAction;
    if (!mounted ||
        action == null ||
        _showingRemoteTripPrompt ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.paused ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.hidden) {
      return;
    }
    _pendingRemoteAction = null;
    await widget.controller.ensureAccountReady();
    if (!mounted ||
        pushExpired(action.toPayload()) ||
        !AnnouncementPushService.instance.registration.account) {
      return;
    }
    final requestId = action.requestId;
    if (action.isRouteShare) {
      // A shared route is only shown: it never sets a trip up or starts
      // tracking. Telling BusAPI it was opened must not hold up the screen.
      final shareId = action.shareId;
      if (shareId != null) {
        unawaited(RemoteTripService.instance.reportRouteShareOpened(shareId));
      }
      final route = buildRouteShareRoute(action.location);
      if (route != null) {
        await Navigator.of(context).push(route);
      }
      return;
    }
    if (!action.isTripRequest) {
      final route = buildArrivalReminderRoute(action.location);
      if (route != null) {
        await Navigator.of(context).push(route);
      }
      return;
    }
    if (requestId != null) {
      await _openRemoteTripRequest(
        requestId,
        review: !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS,
      );
    }
  }

  /// A trip request starts only once BusAPI confirms it is open for this
  /// device, and from what BusAPI says it is — not from the push. When that
  /// cannot be confirmed nothing starts, and the rider can try again; a trip
  /// being tracked is kept unless the rider agrees to replace it.
  Future<void> _openRemoteTripRequest(
    String requestId, {
    bool review = false,
  }) async {
    final login = AuthTokenStore.token;
    final decision = await _remoteTrips.open(
      requestId,
      confirmStart: !review
          ? null
          : (trip) async {
              if (!mounted ||
                  _showingRemoteTripPrompt ||
                  login != AuthTokenStore.token) {
                return null;
              }
              final answer = await _confirmRemoteTrip(
                trip.routeName,
                trip.boardStopName,
                trip.destStopName,
              );
              return mounted &&
                      login == AuthTokenStore.token &&
                      AnnouncementPushService.instance.registration.account
                  ? answer
                  : null;
            },
      confirmReplace: (active, trip) async =>
          mounted && await confirmReplaceActiveTrip(context, active, trip),
    );
    if (!mounted || login != AuthTokenStore.token) {
      return;
    }
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    switch (decision.kind) {
      case RemoteTripOpenDecisionKind.ignored:
        return;
      case RemoteTripOpenDecisionKind.closed:
        messenger?.showSnackBar(
          SnackBar(content: Text(l10n.remoteTripRequestClosed)),
        );
      case RemoteTripOpenDecisionKind.unavailable:
        messenger?.showSnackBar(
          SnackBar(
            content: Text(l10n.remoteTripVerifyFailed),
            action: SnackBarAction(
              label: l10n.commonRetry,
              onPressed: () =>
                  unawaited(_openRemoteTripRequest(requestId, review: review)),
            ),
          ),
        );
      case RemoteTripOpenDecisionKind.keptActiveTrip:
        messenger?.showSnackBar(
          SnackBar(content: Text(l10n.remoteTripKeptCurrent)),
        );
      case RemoteTripOpenDecisionKind.start:
        final launch = decision.launch!;
        final trip = launch.trip;
        await Navigator.of(context).push(
          buildRouteDetailRoute(
            routeKey: trip.routeKey,
            provider: trip.provider,
            routeIdHint: trip.routeId,
            initialPathId: trip.pathId,
            initialStopId: trip.boardStopId,
            initialDestinationPathId: trip.pathId,
            initialDestinationStopId: trip.destStopId,
            remoteTrip: launch,
          ),
        );
    }
  }

  (AuthSession, bool)? get _currentForegroundTrips {
    final controller = widget.controller;
    final session = controller.authSession;
    if (!RemoteTripService.supportsForegroundTrips ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.paused ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.hidden ||
        controller.needsOnboarding ||
        session == null ||
        session.token.trim() != AuthTokenStore.token) {
      return null;
    }
    // The general background setting can arrive via account sync. Only
    // a separate local opt-in makes this phone eligible to offer a prompt.
    return (
      session,
      controller.settings.enableRouteBackgroundMonitor &&
          controller.foregroundTripPromptsEnabled,
    );
  }

  void _observeForegroundTrips({bool schedulePull = true}) {
    final current = _currentForegroundTrips;
    if (current == _foregroundTripState) return;
    _foregroundTripState = current;
    _lastRemoteTripPullAt = null;
    _remoteTripPullTimer?.cancel();
    if (current == null) return;
    // Publish the preference before the rider can switch to Discord.
    // The delay is for pending requests racing a notification tap only.
    unawaited(
      RemoteTripService.instance.syncForegroundTrips(enabled: current.$2),
    );
    if (schedulePull && current.$2) _scheduleRemoteTripPull();
  }

  /// Fallback for devices that did not get (or dismissed) the push:
  /// ask about requests waiting for this device when the app comes forward.
  void _scheduleRemoteTripPull() {
    if (!RemoteTripService.supportsForegroundTrips ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.paused ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.hidden) {
      return;
    }
    // Give a notification tap (onMessageOpenedApp) the chance to arrive first.
    _remoteTripPullTimer?.cancel();
    _remoteTripPullTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) {
        unawaited(_pullPendingRemoteTrips());
      }
    });
  }

  Future<void> _pullPendingRemoteTrips() async {
    if (widget.controller.needsOnboarding) {
      return;
    }
    await widget.controller.ensureAccountReady();
    if (!mounted) return;
    _observeForegroundTrips(schedulePull: false);
    final state = _foregroundTripState;
    if (state == null) return;
    final now = DateTime.now();
    final last = _lastRemoteTripPullAt;
    if (last != null && now.difference(last) < const Duration(seconds: 30)) {
      return;
    }
    _lastRemoteTripPullAt = now;
    if (!state.$2 || _showingRemoteTripPrompt || _pendingRemoteAction != null) {
      return;
    }
    final pending = await RemoteTripService.instance.fetchPending();
    final request = pending
        .where((item) => !_remoteTrips.isSettledOrOpening(item.requestId))
        .firstOrNull;
    if (!mounted ||
        request == null ||
        _showingRemoteTripPrompt ||
        state != _currentForegroundTrips) {
      return;
    }
    final accepted = await _confirmRemoteTrip(
      request.routeName,
      request.boardStopName,
      request.destStopName,
    );
    if (!mounted || state != _currentForegroundTrips) {
      return;
    }
    if (accepted == true) {
      await _openRemoteTripRequest(request.requestId);
    } else if (accepted == false) {
      _remoteTrips.decline(request.requestId);
    }
  }

  Future<bool?> _confirmRemoteTrip(
    String route,
    String board,
    String destination,
  ) async {
    _showingRemoteTripPrompt = true;
    final l10n = AppLocalizations.of(context);
    try {
      return await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(l10n.remoteTripPromptTitle),
          content: Text(l10n.remoteTripPromptBody(route, board, destination)),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(l10n.remoteTripPromptDecline),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(l10n.remoteTripPromptStart),
            ),
          ],
        ),
      );
    } finally {
      _showingRemoteTripPrompt = false;
      if (mounted) _maybeScheduleRemoteAction();
    }
  }

  void _maybeScheduleAnnouncementChecks() {
    if (_announcementCheckScheduled || widget.controller.needsOnboarding) {
      return;
    }

    _announcementCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _announcementCheckScheduled = false;
      unawaited(_syncAnnouncementsAndMaybeShowPopup());
    });
  }

  Future<void> _syncAnnouncementsAndMaybeShowPopup() async {
    await widget.controller.ensureAnnouncementsLoaded();
    if (!mounted) {
      return;
    }
    await _maybeShowAnnouncementPopup();
  }

  Future<void> _maybeShowAnnouncementPopup() async {
    if (!mounted ||
        _showingAnnouncementPopup ||
        widget.controller.needsOnboarding) {
      return;
    }

    final announcement = widget.controller.nextPendingAnnouncementPopup(
      sessionDeferredIds: _deferredAnnouncementPopupIds,
    );
    if (announcement == null) {
      return;
    }

    _showingAnnouncementPopup = true;
    final result = await showAnnouncementPopupDialog(
      context,
      announcement: announcement,
    );
    await widget.controller.markAnnouncementPopupShown(announcement);
    if (!mounted) {
      _showingAnnouncementPopup = false;
      return;
    }

    switch (result) {
      case AnnouncementPopupResult.dismissForever:
        await widget.controller.dismissAnnouncementPopup(announcement);
      case AnnouncementPopupResult.viewDetails:
        await Navigator.of(
          context,
        ).pushNamed(AppRoutes.announcementDetailPath(announcement.id));
      case AnnouncementPopupResult.later:
        if (announcement.behavior.popup == AnnouncementRepeatBehavior.forever) {
          _deferredAnnouncementPopupIds.add(announcement.id);
        }
    }

    _showingAnnouncementPopup = false;
    if (mounted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_maybeShowAnnouncementPopup());
      });
    }
  }

  Future<void> _consumeAnnouncementOpen() async {
    final announcementId = _pendingAnnouncementOpenId;
    if (!mounted || announcementId == null || announcementId.isEmpty) {
      return;
    }
    _pendingAnnouncementOpenId = null;

    await widget.controller.refreshAnnouncements(force: true);
    if (!mounted) {
      return;
    }
    await Navigator.of(
      context,
    ).pushNamed(AppRoutes.announcementDetailPath(announcementId));
  }

  Future<void> _consumeLaunchAction() async {
    final action = _pendingLaunchAction;
    if (!mounted || action == null) {
      return;
    }
    _pendingLaunchAction = null;

    if (action.target == AppLaunchTarget.authCallback) {
      final messenger = ScaffoldMessenger.maybeOf(context);
      final l10n = AppLocalizations.of(context);
      if (action.authLinkStatus != null) {
        await _consumeAuthLinkCallback(action, messenger);
        return;
      }
      try {
        await widget.controller.completeAuthCallback(action);
        if (!mounted) {
          return;
        }
        messenger?.showSnackBar(
          SnackBar(content: Text(l10n.shellSignInSucceeded)),
        );
      } catch (error) {
        if (!mounted) {
          return;
        }
        messenger?.showSnackBar(
          SnackBar(
            content: Text(
              l10n.shellSignInFailed(localizedFriendlyError(l10n, error)),
            ),
          ),
        );
      }
      return;
    }

    final navigator = Navigator.of(context);

    if (action.target == AppLaunchTarget.routeDetail) {
      final didHandleInPlace = await RouteDetailLaunchBridge.instance.tryHandle(
        action,
      );
      if (didHandleInPlace) {
        return;
      }
    }

    switch (action.target) {
      case AppLaunchTarget.routeDetail:
        final provider = action.provider;
        final routeKey = action.routeKey;
        if (provider == null || routeKey == null) {
          return;
        }
        await navigator.push(
          buildRouteDetailRoute(
            routeKey: routeKey,
            provider: provider,
            routeIdHint: action.routeId,
            initialPathId: action.pathId,
            initialStopId: action.stopId,
            initialDestinationPathId: action.destinationPathId,
            initialDestinationStopId: action.destinationStopId,
          ),
        );
        return;
      case AppLaunchTarget.stationDetail:
        final provider = action.provider;
        final stationId = action.stationId;
        if (provider == null || stationId == null || stationId.isEmpty) {
          return;
        }
        await navigator.pushNamed(
          AppRoutes.stationDetailPath(provider: provider, stationId: stationId),
        );
        return;
      case AppLaunchTarget.favoritesGroup:
        await navigator.push(
          MaterialPageRoute<void>(
            builder: (_) => FavoritesScreen(initialGroupName: action.groupName),
          ),
        );
        return;
      case AppLaunchTarget.internalLocation:
        final location = action.location;
        if (location == null || location.isEmpty) {
          return;
        }
        final intent = parseAppRoute(location);
        if (intent.kind == AppRouteKind.unknown ||
            intent.kind == AppRouteKind.stopDetail) {
          return;
        }
        if (intent.kind == AppRouteKind.home) {
          navigator.popUntil((route) => route.isFirst);
          return;
        }
        await navigator.pushNamed(intent.location);
        return;
      case AppLaunchTarget.authCallback:
        return;
    }
  }

  Future<void> _consumeAuthLinkCallback(
    AppLaunchAction action,
    ScaffoldMessengerState? messenger,
  ) async {
    final l10n = AppLocalizations.of(context);
    try {
      final result = await widget.controller.completeAuthLinkCallback(action);
      if (!mounted) {
        return;
      }
      await presentAuthLinkResult(
        context,
        widget.controller,
        result,
        messenger: messenger,
      );
    } on AuthTokenExpiredException {
      if (!mounted) return;
      messenger?.showSnackBar(
        SnackBar(content: Text(l10n.accountLinkSignInAgain)),
      );
    } catch (error) {
      if (!mounted) {
        return;
      }
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            l10n.shellLinkFailed(localizedFriendlyError(l10n, error)),
          ),
        ),
      );
    }
  }

  Future<void> _runStartupCheck() async {
    final l10n = AppLocalizations.of(context);
    try {
      final databasePlan = await widget.controller
          .maybeCheckForDatabaseUpdatesOnLaunch();
      if (mounted && databasePlan != null && databasePlan.hasUpdates) {
        if (databasePlan.shouldAutoDownload) {
          final providers = databasePlan.updates.keys.toList();
          final messenger = ScaffoldMessenger.maybeOf(context);
          messenger?.showSnackBar(
            SnackBar(content: Text(l10n.shellDatabaseUpdating)),
          );
          try {
            await widget.controller.downloadProviderDatabases(providers);
            if (!mounted) {
              return;
            }
            messenger?.showSnackBar(
              SnackBar(
                content: Text(
                  l10n.shellDatabaseUpdated(
                    localizedList(
                      l10n,
                      providers.map((provider) => provider.label),
                    ),
                  ),
                ),
              ),
            );
          } catch (error) {
            if (!mounted) {
              return;
            }
            messenger?.showSnackBar(
              SnackBar(
                content: Text(
                  l10n.shellDatabaseAutoUpdateFailed(
                    localizedFriendlyError(l10n, error),
                  ),
                ),
              ),
            );
          }
        } else if (databasePlan.shouldShowPopup) {
          final shouldUpdate = await showDatabaseUpdateDialog(
            context,
            updates: databasePlan.updates,
          );
          if (shouldUpdate && mounted) {
            try {
              await widget.controller.downloadProviderDatabases(
                databasePlan.updates.keys,
              );
              if (!mounted) {
                return;
              }
              ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                SnackBar(content: Text(l10n.shellDatabaseUpdateComplete)),
              );
            } catch (error) {
              if (!mounted) {
                return;
              }
              ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                SnackBar(
                  content: Text(
                    l10n.shellDatabaseUpdateFailed(
                      localizedFriendlyError(l10n, error),
                    ),
                  ),
                ),
              );
            }
          }
        } else if (databasePlan.shouldShowNotification) {
          final messenger = ScaffoldMessenger.maybeOf(context);
          messenger?.showSnackBar(
            SnackBar(
              content: Text(
                l10n.shellDatabaseUpdatesAvailable(
                  localizedList(
                    l10n,
                    databasePlan.updates.keys.map((provider) => provider.label),
                  ),
                ),
              ),
              action: SnackBarAction(
                label: l10n.commonUpdate,
                onPressed: () async {
                  final shouldUpdate = await showDatabaseUpdateDialog(
                    context,
                    updates: databasePlan.updates,
                  );
                  if (!mounted || !shouldUpdate) {
                    return;
                  }
                  try {
                    await widget.controller.downloadProviderDatabases(
                      databasePlan.updates.keys,
                    );
                    if (!mounted) {
                      return;
                    }
                    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                      SnackBar(content: Text(l10n.shellDatabaseUpdateComplete)),
                    );
                  } catch (error) {
                    if (!mounted) {
                      return;
                    }
                    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                      SnackBar(
                        content: Text(
                          l10n.shellDatabaseUpdateFailed(
                            localizedFriendlyError(l10n, error),
                          ),
                        ),
                      ),
                    );
                  }
                },
              ),
            ),
          );
        } else if (databasePlan.deferredReason != null) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            SnackBar(content: Text(l10n.shellDatabaseUpdateDeferred)),
          );
        }
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(
              l10n.shellDatabaseCheckFailed(
                localizedFriendlyError(l10n, error),
              ),
            ),
          ),
        );
      }
    }

    final result = await widget.controller.maybeCheckForAppUpdateOnLaunch();
    if (!mounted || result == null || !result.hasUpdate) {
      return;
    }

    switch (widget.controller.settings.appUpdateCheckMode) {
      case AppUpdateCheckMode.off:
        return;
      case AppUpdateCheckMode.notify:
        final messenger = ScaffoldMessenger.maybeOf(context);
        messenger?.showSnackBar(
          SnackBar(
            content: Text(localizedAppUpdateResult(l10n, result)),
            action: SnackBarAction(
              label: l10n.commonView,
              onPressed: () {
                showAppUpdateDialog(
                  context,
                  controller: widget.controller,
                  result: result,
                );
              },
            ),
          ),
        );
      case AppUpdateCheckMode.popup:
        await showAppUpdateDialog(
          context,
          controller: widget.controller,
          result: result,
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppControllerScope.of(context);
    final home = controller.needsOnboarding
        ? const OnboardingScreen()
        : const MainTransitShell();
    final startup = widget.startup;
    return startup == null
        ? home
        : StartupTransition(
            startup: startup,
            isFirstLaunch: controller.needsOnboarding,
            child: home,
          );
  }
}

class AppControllerScope extends InheritedNotifier<AppController> {
  const AppControllerScope({
    required AppController controller,
    required super.child,
    super.key,
  }) : super(notifier: controller);

  static AppController of(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<AppControllerScope>();
    assert(scope != null, 'AppControllerScope not found in widget tree.');
    return scope!.notifier!;
  }

  static AppController read(BuildContext context) {
    final element = context
        .getElementForInheritedWidgetOfExactType<AppControllerScope>();
    final scope = element?.widget as AppControllerScope?;
    assert(scope != null, 'AppControllerScope not found in widget tree.');
    return scope!.notifier!;
  }
}
