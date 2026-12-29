import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';

import '../app/bus_app.dart';
import '../core/app_build_info.dart';
import '../core/app_controller.dart';
import '../core/app_motion.dart';
import '../core/app_routes.dart';
import '../core/haptic_feedback_service.dart';
import '../core/models.dart';
import '../core/nearest_city.dart';
import '../core/user_location.dart';
import '../l10n/app_localizations.dart';
import '../l10n/localized_labels.dart';
import '../widgets/nearby_station_picker.dart';
import '../widgets/night_city.dart';
import '../widgets/startup_transition.dart';
import '../widgets/yabus_logo.dart';
import 'search_screen.dart';

/// The first launch is a bus ride with three stops: welcome, your city, and the
/// stop you use. The main button stays in one place, and nobody has to wait:
/// the city's data is downloaded on the way.
///
/// The welcome is a city at night that the arriving logo switches on. It closes
/// around the bus when that drives on to the next stop.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

double _part(double value, double start, double length) =>
    ((value - start) / length).clamp(0, 1);

double _eased(double value, double start, double length) =>
    Curves.easeInOutCubic.transform(_part(value, start, length));

class _OnboardingScreenState extends State<OnboardingScreen>
    with TickerProviderStateMixin {
  static const _stopCount = 3;

  int _step = 0;

  /// Where the bus is: 0, 1 and 2 are the stops.
  late final _position = AnimationController.unbounded(vsync: this);

  /// Seconds since the welcome came up, until everything is in place.
  late final _intro = AnimationController(
    vsync: this,
    upperBound: 2.4,
    duration: const Duration(milliseconds: 2400),
  );

  /// Seconds that the city has been moving.
  late final _clock = AnimationController(
    vsync: this,
    upperBound: const Duration(hours: 1).inSeconds.toDouble(),
    duration: const Duration(hours: 1),
  );
  late final _found = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  /// The words of the welcome. The city takes the space above them.
  final _wordsKey = GlobalKey();
  bool _started = false;

  /// What painting needs to know about the surroundings.
  bool _reduced = false;
  bool _arrives = false;
  var _padding = EdgeInsets.zero;
  double _barHeight = 0;
  double _nameScale = 1;

  bool _locating = false;
  bool _asked = false;
  Position? _location;

  /// Whether the city was picked by hand, and so must stay.
  bool _choseCity = false;
  Timer? _advance;

  bool _downloading = false;
  bool _downloadFailed = false;
  bool _leaving = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = AppMotion.isReduced(context);
    _arrives = StartupTransition.timeOf(context) != null;
    _padding = MediaQuery.paddingOf(context);
    _barHeight = _buttonHeightOf(context) + 16 + math.max(12, _padding.bottom);
    _nameScale = _RouteLine.nameScaleOf(context);
    if (!_started) {
      _started = true;
      if (_reduced) {
        _intro.value = _intro.upperBound;
        _clock.value = 2;
      } else {
        // In step with the logo, which starts after the first frame as well.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_intro.forward());
        });
      }
    }
    _syncClock();
  }

  @override
  void dispose() {
    _advance?.cancel();
    _position.dispose();
    _intro.dispose();
    _clock.dispose();
    _found.dispose();
    super.dispose();
  }

  /// Nothing of the last page moves by itself.
  void _syncClock() {
    final moves = !_reduced && _step < 2;
    if (moves == _clock.isAnimating) return;
    moves ? unawaited(_clock.forward()) : _clock.stop();
  }

  Future<void> _goTo(int step) async {
    _advance?.cancel();
    if (step == _step || _leaving) return;
    final leavesCity = _step == 1 && step == 2;
    setState(() => _step = step);
    if (leavesCity) unawaited(_downloadCities());
    if (_reduced) {
      _position.value = step.toDouble();
    } else {
      if (!_clock.isAnimating) unawaited(_clock.forward());
      final distance = (step - _position.value).abs();
      // The first leg also leaves the scene.
      final pace = math.min(step, _position.value) < 1 ? 1000 : 650;
      await _position.animateTo(
        step.toDouble(),
        duration: Duration(milliseconds: (pace * distance).round()),
      );
    }
    if (mounted) _syncClock();
  }

  void _continue() {
    unawaited(AppHaptics.selectionClick());
    switch (_step) {
      case 0:
        unawaited(_goTo(1));
      case 1:
        unawaited(_knowsCity ? _goTo(2) : _locate());
      default:
        unawaited(_finish());
    }
  }

  bool get _knowsCity => _asked || _choseCity;

  Future<void> _locate() async {
    setState(() => _locating = true);
    Position? position;
    try {
      final fix = await resolveUserPosition();
      // An old position could be from another city.
      if (fix.latitude.isFinite &&
          fix.longitude.isFinite &&
          DateTime.now().difference(fix.timestamp).abs() <
              const Duration(minutes: 10)) {
        position = fix;
      }
    } catch (_) {
      // Refused, switched off or not found: the city is chosen by hand.
    }
    if (!mounted) return;
    if (position != null) {
      await _useCity(
        nearestBusProvider(
          latitude: position.latitude,
          longitude: position.longitude,
        ),
      );
      if (!mounted) return;
    }
    setState(() {
      _locating = false;
      _asked = true;
      _location = position;
    });
    if (position == null) {
      if (_step == 1) await _openCities();
      return;
    }
    unawaited(AppHaptics.lightImpact());
    _reduced ? _found.value = 1 : unawaited(_found.forward());
    // Time to see the city. A screen reader would lose its place.
    if (_step == 1 && !MediaQuery.accessibleNavigationOf(context)) {
      _advance = Timer(const Duration(milliseconds: 1700), () => _goTo(2));
    }
  }

  /// Whether the only city is one that nobody chose or downloaded.
  bool _hasOnlyDefaultCity(AppController controller) =>
      !controller.settings.repeatsOnboarding &&
      !_choseCity &&
      _location == null &&
      controller.selectedProviders.length == 1 &&
      !controller.isDatabaseReady(controller.selectedProviders.single);

  Future<void> _useCity(BusProvider city) async {
    final controller = AppControllerScope.read(context);
    if (_hasOnlyDefaultCity(controller)) {
      await controller.updateSelectedProviders([city]);
    } else if (controller.settings.provider != city) {
      // Whoever comes back here from the settings keeps their other cities.
      await controller.updateProvider(city);
    }
  }

  Future<void> _openCities() async {
    _advance?.cancel();
    final done = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (_) => _CitySheet(
        replacesDefault: _hasOnlyDefaultCity(AppControllerScope.read(context)),
        onChosen: () => _choseCity = true,
      ),
    );
    if (!mounted) return;
    // Closed without a choice, the location can still find the city.
    setState(() => _choseCity |= done ?? false);
    if (_step == 2) unawaited(_downloadCities());
  }

  /// Goes on when this screen is gone.
  Future<void> _downloadCities() async {
    if (kIsWeb || _downloading) return;
    final controller = AppControllerScope.read(context);
    _downloading = true;
    _downloadFailed = false;
    try {
      while (true) {
        final missing = controller.selectedProviders
            .where((city) => !controller.isDatabaseReady(city))
            .firstOrNull;
        if (missing == null) break;
        await controller.downloadProviderDatabase(missing);
      }
    } catch (_) {
      _downloadFailed = true;
    }
    _downloading = false;
    if (mounted) setState(() {});
  }

  Future<void> _finish() async {
    if (_leaving) return;
    final controller = AppControllerScope.read(context);
    // The pages step aside. The bus stays and drives on to the home screen.
    setState(() => _leaving = true);
    if (!_reduced) await Future<void>.delayed(AppMotion.quick);
    try {
      await controller.completeOnboarding();
    } finally {
      if (mounted) setState(() => _leaving = false);
    }
  }

  /// The camera over the city of the welcome, which fills the space above the
  /// words.
  NightCityCamera _welcomeCamera(Size screen) {
    final words = _wordsKey.currentContext?.findRenderObject() as RenderBox?;
    final top = _padding.top;
    final bottom =
        screen.height -
        _barHeight -
        (words != null && words.hasSize ? words.size.height : 0);
    final free = math.max(120.0, bottom - top);
    final unit = math.min(screen.width * .205, free * .155).clamp(24.0, 120.0);
    return NightCityCamera.gliding(
      hub: Offset(screen.width / 2, top + free * .70),
      // Diving into the city on the way out.
      unit: unit * (1 + .9 * _eased(_position.value, 0, .6)),
      seconds: _clock.value,
    );
  }

  /// The box of the whole logo on the [screen].
  Rect _busRect(Size screen) {
    final position = _position.value;
    final line = _RouteLine.of(screen.width, _padding, _nameScale);
    final driven = position < 1
        ? _eased(position, .36, .64)
        : 1 + _eased(position, 1, 1);
    Rect box(Offset foot, double width) => Rect.fromLTWH(
      // The hand reaches out beside the body, which is what is in the middle.
      foot.dx - width * YabusLogo.bodyWidth / YabusLogo.size.width / 2,
      foot.dy - width / YabusLogo.size.aspectRatio,
      width,
      width / YabusLogo.size.aspectRatio,
    );
    final onLine = box(Offset(line.xOf(driven), line.y - 2), 34);
    if (position >= 1) return onLine;
    final view = _welcomeCamera(screen);
    final floating =
        math.sin(_clock.value * 1.7) *
        3 *
        ((_clock.value - _intro.upperBound) / 1.5).clamp(0.0, 1.0);
    return Rect.lerp(
      box(
        view.project(Offset.zero, 1.02) + Offset(0, floating),
        view.scaleOf(Offset.zero) * 1.5,
      ),
      onLine,
      _eased(position, 0, .52),
    )!;
  }

  /// The welcome is seen through a circle, which opens around the logo when the
  /// app starts and closes around the bus when it leaves.
  Path _portal(Size screen) {
    final everything = Offset.zero & screen;
    final opened = _arrives ? _eased(_intro.value, .20, .75) : 1;
    final open = opened * (1 - _eased(_position.value, 0, .56));
    if (open >= 1) return Path()..addRect(everything);
    final bus =
        (_arrives ? StartupTransition.flyingLogoOf(context) : null) ??
        _busRect(screen);
    final center =
        bus.centerLeft +
        Offset(bus.width * YabusLogo.bodyWidth / YabusLogo.size.width / 2, 0);
    var radius = 0.0;
    for (final corner in [
      everything.topLeft,
      everything.topRight,
      everything.bottomLeft,
      everything.bottomRight,
    ]) {
      radius = math.max(radius, (corner - center).distance);
    }
    return Path()
      ..addOval(Rect.fromCircle(center: center, radius: radius * open));
  }

  static const _buttonTextSize = 17.0;

  static double _buttonHeightOf(BuildContext context) => math.max(
    54,
    MediaQuery.textScalerOf(context).scale(_buttonTextSize) * 1.35 + 24,
  );

  /// How far a page is moved, in widths of the screen. The city lies below the
  /// welcome and does not move until the bus leaves it.
  double _pageOffset(int page) {
    final next = _eased(_position.value, 1, 1);
    return page == 1 ? -next : 1 - next;
  }

  Widget _buildPage(int page, Widget child) {
    final isCurrent = page == _step && !_leaving;
    return AnimatedBuilder(
      animation: _position,
      child: ExcludeSemantics(
        excluding: !isCurrent,
        child: ExcludeFocus(
          excluding: !isCurrent,
          child: IgnorePointer(
            ignoring: !isCurrent,
            child: RepaintBoundary(child: child),
          ),
        ),
      ),
      builder: (context, child) {
        final offset = _pageOffset(page);
        // Below the welcome there is nothing to see until the bus leaves it.
        final isHidden = offset.abs() >= 1 || _position.value <= 0;
        return Offstage(
          offstage: isHidden,
          child: TickerMode(
            enabled: !isHidden,
            child: FractionalTranslation(
              translation: Offset(offset, 0),
              child: child,
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      canPop: _step == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_goTo(_step - 1));
      },
      child: Scaffold(
        body: StartupLogoPlace(
          // It leaves with the bus if somebody taps before it has settled.
          logoRect: (size) =>
              _arrives && _position.value > 0 ? null : _busRect(size),
          color: _step == 0 || _arrives
              ? Colors.white
              : theme.colorScheme.primary,
          reveal: _portal,
          child: Stack(
            fit: StackFit.expand,
            children: [
              AnimatedOpacity(
                opacity: _leaving ? 0 : 1,
                duration: _reduced ? Duration.zero : AppMotion.quick,
                child: Padding(
                  // The bar with the main button lies over the pages.
                  padding: EdgeInsets.only(bottom: _barHeight),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _buildPage(1, _buildCity()),
                      // Looks for stops while the city is still shown.
                      if (_step == 2 || _location != null)
                        _buildPage(2, _buildStop()),
                      _buildRouteLine(),
                    ],
                  ),
                ),
              ),
              _buildWelcome(),
              IgnorePointer(
                child: CustomPaint(
                  painter: _BusPainter(this, theme.colorScheme.primary),
                ),
              ),
              Align(
                alignment: Alignment.bottomCenter,
                child: StartupEntrance(
                  clock: _intro,
                  start: .95,
                  length: .45,
                  offset: const Offset(0, 40),
                  child: _buildBottomBar(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildWelcome() {
    final l10n = AppLocalizations.of(context);
    final reach = _intro.drive(
      Animatable<double>.fromCallback(
        (seconds) => Curves.easeOutQuad.transform(_part(seconds, .46, 1.75)),
      ),
    );
    final signs = Theme(
      // Always at night.
      data: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: NightCity.cyan,
          brightness: Brightness.dark,
        ),
        textTheme: Theme.of(context).textTheme,
      ),
      child: CityStopSigns(
        seconds: _clock,
        camera: _welcomeCamera,
        presence: (index) => _part(_intro.value, 1.15 + index * .14, .35),
        children: [
          for (final stop in NightCity.stops) _StopSign(stop, seconds: _clock),
        ],
      ),
    );
    Widget words(double start, Widget child) => StartupEntrance(
      clock: _intro,
      start: start,
      length: .5,
      offset: const Offset(0, 34),
      child: child,
    );
    return AnimatedBuilder(
      animation: _position,
      builder: (context, child) {
        final isGone = _position.value >= .56;
        return Offstage(
          offstage: isGone,
          child: TickerMode(enabled: !isGone, child: child!),
        );
      },
      child: ExcludeSemantics(
        excluding: _step != 0,
        child: IgnorePointer(
          ignoring: _step != 0,
          child: ClipPath(
            clipper: _PortalClipper(this),
            // The clip decides where the light status bar begins, too.
            child: AnnotatedRegion<SystemUiOverlayStyle>(
              value: SystemUiOverlayStyle.light.copyWith(
                statusBarColor: Colors.transparent,
                systemNavigationBarColor: NightCity.sky,
              ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  RepaintBoundary(
                    child: CustomPaint(
                      painter: NightCityPainter(
                        seconds: _clock,
                        reach: reach,
                        camera: _welcomeCamera,
                      ),
                    ),
                  ),
                  ExcludeSemantics(child: signs),
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          stops: const [0, .30, 1],
                          colors: [
                            NightCity.sky.withValues(alpha: 0),
                            NightCity.sky.withValues(alpha: .86),
                            NightCity.sky,
                          ],
                        ),
                      ),
                      child: Padding(
                        padding: EdgeInsets.only(bottom: _barHeight),
                        child: ConstrainedBox(
                          key: _wordsKey,
                          constraints: BoxConstraints(
                            maxHeight: MediaQuery.sizeOf(context).height * .56,
                          ),
                          child: SingleChildScrollView(
                            physics: const ClampingScrollPhysics(),
                            padding: const EdgeInsets.fromLTRB(28, 56, 28, 10),
                            child: Center(
                              heightFactor: 1,
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 520,
                                ),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    words(
                                      .70,
                                      Semantics(
                                        header: true,
                                        child: Text(
                                          l10n.onboardingWelcome,
                                          textScaler: MediaQuery.textScalerOf(
                                            context,
                                          ).clamp(maxScaleFactor: 1.4),
                                          style: const TextStyle(
                                            fontSize: 34,
                                            height: 1.2,
                                            fontWeight: FontWeight.w800,
                                            color: Colors.white,
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    words(
                                      .80,
                                      Text(
                                        l10n.onboardingTagline,
                                        style: const TextStyle(
                                          fontSize: 17,
                                          height: 1.45,
                                          color: Color(0xD9FFFFFF),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 18),
                                    words(.90, const _LegalLine()),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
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

  Widget _buildCity() {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final quiet = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return _RoutePage(
      child: _PictureAndText(
        minPicture: 120,
        picture: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(28),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  CustomPaint(
                    painter: NightCityPainter(
                      seconds: _clock,
                      reach: _position.drive(
                        Animatable<double>.fromCallback(
                          (position) => _part(position, .35, .65),
                        ),
                      ),
                      camera: _searchCamera,
                      showsStops: false,
                    ),
                    foregroundPainter: CitySearchPainter(
                      seconds: _clock,
                      found: _found,
                      searching: _locating,
                      camera: _searchCamera,
                    ),
                  ),
                  if (_knowsCity)
                    Align(
                      alignment: AlignmentDirectional.bottomStart,
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        // The button below shows the city in full size.
                        child: MediaQuery.withClampedTextScaling(
                          maxScaleFactor: 1.4,
                          child: _CityChip(onTap: _openCities),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        text: Padding(
          padding: const EdgeInsets.fromLTRB(24, 22, 24, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _PageTitle(l10n.onboardingCityTitle),
              const SizedBox(height: 8),
              Text(
                _asked && _location == null
                    ? l10n.onboardingCityWithoutLocation
                    : l10n.onboardingCityDescription,
                style: theme.textTheme.bodyLarge,
              ),
              const SizedBox(height: 8),
              Text(l10n.onboardingLocationUse, style: quiet),
              // App Review (5.1.1(iv)) wants one neutral button before the
              // system asks for the location, and nothing that skips it. App
              // Store builds offer the list of cities afterwards.
              if (!AppBuildInfo.isAppStoreBuild)
                Visibility(
                  visible: !_knowsCity,
                  // The page should not jump when the city is found.
                  maintainSize: true,
                  maintainAnimation: true,
                  maintainState: true,
                  child: TextButton(
                    onPressed: _locating || _knowsCity ? null : _openCities,
                    style: TextButton.styleFrom(
                      padding: EdgeInsets.zero,
                      minimumSize: const Size(0, 44),
                    ),
                    child: Text(l10n.onboardingChooseCity),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStop() {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final location = _location;
    void open(Widget page, String name) => unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          settings: RouteSettings(name: name),
          builder: (_) => page,
        ),
      ),
    );
    return _RoutePage(
      child: Column(
        children: [
          Expanded(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: _PageTitle(l10n.onboardingStopTitle),
                    ),
                    const SizedBox(height: 6),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Text(
                        location == null
                            ? l10n.onboardingStopWithoutLocation
                            : l10n.onboardingStopDescription,
                        style: theme.textTheme.bodyLarge?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: _CityChip(onTap: _openCities),
                    ),
                    const SizedBox(height: 12),
                    if (location != null)
                      NearbyStationPicker(position: location),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: () =>
                          open(const SearchScreen(), AppRoutes.search),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(52),
                        backgroundColor: theme.colorScheme.surface,
                      ),
                      icon: const Icon(Icons.search_rounded),
                      label: Text(l10n.searchTitle),
                    ),
                    const SizedBox(height: 4),
                    TextButton(
                      onPressed: () =>
                          Navigator.of(context).pushNamed(AppRoutes.account),
                      style: TextButton.styleFrom(
                        minimumSize: const Size.fromHeight(48),
                      ),
                      child: Text(
                        l10n.onboardingSignIn,
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          _DownloadLine(
            failed: _downloadFailed,
            onRetry: () {
              setState(() => _downloadFailed = false);
              unawaited(_downloadCities());
            },
          ),
        ],
      ),
    );
  }

  Widget _buildRouteLine() {
    final l10n = AppLocalizations.of(context);
    final names = [
      l10n.onboardingStopWelcome,
      l10n.onboardingStopCity,
      l10n.onboardingStopFavorite,
    ];
    return Align(
      alignment: Alignment.topCenter,
      child: AnimatedBuilder(
        animation: _position,
        builder: (context, child) {
          final drawn = _eased(_position.value, .3, .3);
          return Offstage(
            offstage: drawn == 0,
            child: Opacity(opacity: drawn, child: child),
          );
        },
        child: Semantics(
          container: true,
          excludeSemantics: true,
          label: l10n.onboardingProgress(_step + 1, _stopCount),
          child: _RouteLineView(names: names, step: _step, position: _position),
        ),
      ),
    );
  }

  Widget _buildBottomBar() {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final controller = AppControllerScope.of(context);
    final hasSaved = controller.favoriteGroupNames.any(
      (group) => controller.favoritesInGroup(group).isNotEmpty,
    );
    final label = switch (_step) {
      0 => l10n.onboardingStart,
      1 when _locating => l10n.onboardingLocating,
      1 when _knowsCity => l10n.onboardingContinueIn(
        localizedBusProvider(l10n, controller.settings.provider),
      ),
      1 => l10n.onboardingContinue,
      _ => hasSaved ? l10n.commonDone : l10n.onboardingLookAround,
    };
    final onPressed = _leaving || (_step == 1 && _locating) ? null : _continue;
    // Looking around is fine, but saving a stop is the point.
    final isQuiet = _step == 2 && !hasSaved;
    final scheme = theme.colorScheme;
    final button = AnimatedBuilder(
      animation: _position,
      builder: (context, child) {
        // Bright over the night, then in the app's own colours. The words
        // change faster, or they would be as dark as the button for a moment.
        final day = _eased(_position.value, .15, .35);
        final words = _eased(_position.value, .28, .06);
        return FilledButton(
          onPressed: onPressed,
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            backgroundColor: Color.lerp(
              NightCity.cyan,
              isQuiet ? scheme.secondaryContainer : scheme.primary,
              day,
            ),
            foregroundColor: Color.lerp(
              NightCity.sky,
              isQuiet ? scheme.onSecondaryContainer : scheme.onPrimary,
              words,
            ),
            textStyle: theme.textTheme.titleMedium?.copyWith(
              fontSize: _buttonTextSize,
              fontWeight: FontWeight.w700,
            ),
          ),
          child: child,
        );
      },
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: AnimatedSwitcher(
          duration: _reduced ? Duration.zero : AppMotion.quick,
          // One label after the other, never both on top of each other.
          switchInCurve: const Interval(.5, 1),
          switchOutCurve: const Interval(.5, 1),
          child: Row(
            key: ValueKey(label),
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_step == 1 && _locating) ...[
                const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2.4),
                ),
                const SizedBox(width: 12),
              ],
              Text(label),
            ],
          ),
        ),
      ),
    );
    return AnimatedOpacity(
      opacity: _leaving ? 0 : 1,
      duration: _reduced ? Duration.zero : AppMotion.quick,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          8,
          20,
          8 + math.max(12, MediaQuery.paddingOf(context).bottom),
        ),
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: SizedBox(
              height: _buttonHeightOf(context),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizeTransition(
                    axis: Axis.horizontal,
                    alignment: AlignmentDirectional.centerStart,
                    sizeFactor: _position.drive(
                      Animatable<double>.fromCallback(
                        (position) => _eased(position, .35, .45),
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsetsDirectional.only(end: 12),
                      child: Center(
                        child: IconButton.outlined(
                          tooltip: l10n.commonBack,
                          onPressed: _step == 0
                              ? null
                              : () => unawaited(_goTo(_step - 1)),
                          style: IconButton.styleFrom(
                            fixedSize: const Size.square(54),
                          ),
                          icon: const Icon(Icons.arrow_back_rounded),
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: CustomPaint(
                      foregroundPainter: _SheenPainter(this),
                      child: button,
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

  /// The city of the second page, from above.
  NightCityCamera _searchCamera(Size size) => NightCityCamera.searching(
    hub: size.center(Offset(0, size.height * .14)),
    unit: math.min(size.width * .147, size.height * .125),
    seconds: _clock.value,
    found: Curves.easeInOutCubic.transform(_found.value),
  );
}

class _PortalClipper extends CustomClipper<Path> {
  _PortalClipper(this.state)
    : super(reclip: Listenable.merge([state._intro, state._position]));

  final _OnboardingScreenState state;

  @override
  Path getClip(Size size) => state._portal(size);

  @override
  bool shouldReclip(_PortalClipper oldClipper) => true;
}

/// A gleam that runs over the first button now and then.
class _SheenPainter extends CustomPainter {
  _SheenPainter(this.state)
    : super(repaint: Listenable.merge([state._clock, state._position]));

  final _OnboardingScreenState state;

  @override
  void paint(Canvas canvas, Size size) {
    final run = (state._clock.value % 4.2 - 2.2) / 1.0;
    if (state._position.value > 0 || run <= 0 || run >= 1) return;
    final x = size.width * (run * 1.5 - .25);
    canvas
      ..save()
      ..clipRRect(
        RRect.fromRectAndRadius(
          Offset.zero & size,
          Radius.circular(size.height / 2),
        ),
      )
      ..drawRect(
        Offset.zero & size,
        Paint()
          ..shader =
              LinearGradient(
                colors: [
                  Colors.white.withValues(alpha: 0),
                  Colors.white.withValues(alpha: .55),
                  Colors.white.withValues(alpha: 0),
                ],
                transform: const GradientRotation(.35),
              ).createShader(
                Rect.fromCenter(
                  center: Offset(x, size.height / 2),
                  width: 90,
                  height: size.height,
                ),
              ),
      )
      ..restore();
  }

  @override
  bool shouldRepaint(_SheenPainter oldDelegate) => false;
}

/// Draws the logo where [_OnboardingScreenState._busRect] has it: glowing over
/// the city at first, then as a small bus on the line.
class _BusPainter extends CustomPainter {
  _BusPainter(this.state, this.onLine)
    : super(
        repaint: Listenable.merge([
          state._position,
          state._intro,
          state._clock,
        ]),
      );

  final _OnboardingScreenState state;

  /// Its colour once it has left the city.
  final Color onLine;

  @override
  void paint(Canvas canvas, Size size) {
    final position = state._position.value;
    final rect = state._busRect(size);
    if (position > 0) YabusLogo.paint(canvas, rect, onLine);
    if (position >= 1) return;
    canvas
      ..save()
      ..clipPath(state._portal(size));
    _paintGlow(canvas, size, rect);
    // While it arrives, the logo of the launch screen is still flying.
    if (position > 0 || !state._arrives) {
      YabusLogo.paint(canvas, rect, Colors.white);
    }
    canvas.restore();
  }

  void _paintGlow(Canvas canvas, Size size, Rect rect) {
    final glow =
        _eased(state._intro.value, .45, .5) *
        (1 - _eased(state._position.value, 0, .5));
    if (glow == 0) return;
    final hub = state._welcomeCamera(size).project(Offset.zero);
    final foot = Offset(hub.dx, rect.bottom - 4);
    canvas
      // The light that carries it.
      ..drawPath(
        Path()..addPolygon([
          hub - const Offset(3, 0),
          hub + const Offset(3, 0),
          foot + Offset(rect.width * .30, 0),
          foot - Offset(rect.width * .30, 0),
        ], true),
        Paint()
          ..blendMode = BlendMode.plus
          ..shader = ui.Gradient.linear(hub, foot, [
            NightCity.cyan.withValues(alpha: .75 * glow),
            NightCity.cyan.withValues(alpha: 0),
          ]),
      )
      ..drawCircle(
        rect.center,
        rect.width,
        Paint()
          ..blendMode = BlendMode.plus
          ..shader = ui.Gradient.radial(rect.center, rect.width, [
            NightCity.cyan.withValues(alpha: .34 * glow),
            NightCity.cyan.withValues(alpha: 0),
          ]),
      )
      ..save()
      ..translate(rect.left, rect.top)
      ..scale(rect.width / YabusLogo.size.width)
      ..drawPath(
        YabusLogo.body,
        Paint()
          ..color = NightCity.cyan.withValues(alpha: .9 * glow)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 22),
      )
      ..restore();
  }

  @override
  bool shouldRepaint(_BusPainter oldDelegate) => true;
}

/// The number of a bus and its minutes, on a stop in the city.
class _StopSign extends StatefulWidget {
  const _StopSign(this.stop, {required this.seconds});

  final CityStop stop;
  final Animation<double> seconds;

  @override
  State<_StopSign> createState() => _StopSignState();
}

class _StopSignState extends State<_StopSign> {
  late int _eta = widget.stop.etaAt(widget.seconds.value);

  @override
  void initState() {
    super.initState();
    widget.seconds.addListener(_tick);
  }

  @override
  void dispose() {
    widget.seconds.removeListener(_tick);
    super.dispose();
  }

  void _tick() {
    final eta = widget.stop.etaAt(widget.seconds.value);
    if (eta != _eta) setState(() => _eta = eta);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final eta = buildEtaPresentation(
      StopInfo(
        routeKey: 0,
        pathId: 0,
        stopId: 0,
        stopName: '',
        sequence: 0,
        lon: 0,
        lat: 0,
        sec: _eta,
      ),
      alwaysShowSeconds: false,
      brightness: theme.brightness,
      colorScheme: theme.colorScheme,
      arrivingText: l10n.etaArriving,
      secondsText: l10n.etaSeconds,
      minutesText: l10n.etaMinutes,
      minutesSecondsText: l10n.etaMinutesSeconds,
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xF20A222B),
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: const Color(0x4DBDF6FF)),
        boxShadow: const [BoxShadow(color: Color(0x80000000), blurRadius: 14)],
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(5, 5, 12, 5),
        // A part of the picture, which keeps its size.
        child: MediaQuery.withNoTextScaling(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedContainer(
                duration: AppMotion.quick,
                width: 52,
                height: 34,
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                decoration: BoxDecoration(
                  color: eta.backgroundColor,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    eta.text,
                    style: TextStyle(
                      fontSize: 17,
                      height: 1.2,
                      fontWeight: FontWeight.w800,
                      color: eta.foregroundColor,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 9),
              Text(
                widget.stop.name,
                style: const TextStyle(
                  fontSize: 18,
                  height: 1.2,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The line on top of the pages, with a stop for each of them.
class _RouteLine {
  const _RouteLine(this.start, this.length, this.y);

  factory _RouteLine.of(double width, EdgeInsets padding, double nameScale) {
    // Half of the longest name fits beside the line.
    final side = math.max(padding.left, padding.right) + 48 * nameScale;
    final length = math.min(width - side * 2, 440.0);
    return _RouteLine((width - length) / 2, length, _topOf(padding) + 38);
  }

  final double start;
  final double length;
  final double y;

  double xOf(double stop) =>
      start + length * stop / (_OnboardingScreenState._stopCount - 1);

  /// The bus also keeps away from the edge where there is no status bar.
  static double _topOf(EdgeInsets padding) => math.max(12, padding.top);

  /// Space for the line and the names below it.
  static double heightOf(BuildContext context) =>
      _topOf(MediaQuery.paddingOf(context)) + 62 + 18 * nameScaleOf(context);

  /// The names have a third of the line each, so they cannot grow forever.
  static double nameScaleOf(BuildContext context) =>
      (MediaQuery.textScalerOf(context).scale(12) / 12).clamp(1, 1.5);
}

class _RouteLineView extends StatelessWidget {
  const _RouteLineView({
    required this.names,
    required this.step,
    required this.position,
  });

  final List<String> names;
  final int step;
  final Animation<double> position;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final nameScale = _RouteLine.nameScaleOf(context);
    return SizedBox(
      height: _RouteLine.heightOf(context),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final line = _RouteLine.of(
            constraints.maxWidth,
            MediaQuery.paddingOf(context),
            nameScale,
          );
          final slot = line.length / (names.length - 1);
          return Stack(
            children: [
              Positioned.fill(
                child: CustomPaint(
                  painter: _RouteLinePainter(
                    line,
                    position,
                    driven: scheme.primary,
                    ahead: scheme.outlineVariant,
                    page: theme.scaffoldBackgroundColor,
                  ),
                ),
              ),
              for (final (index, name) in names.indexed)
                Positioned(
                  left: line.xOf(index.toDouble()) - slot / 2,
                  width: slot,
                  top: line.y + 14,
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    textScaler: TextScaler.linear(nameScale),
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: index == step ? FontWeight.w700 : null,
                      color: index == step
                          ? scheme.primary
                          : scheme.onSurfaceVariant,
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _RouteLinePainter extends CustomPainter {
  _RouteLinePainter(
    this.line,
    this.position, {
    required this.driven,
    required this.ahead,
    required this.page,
  }) : super(repaint: position);

  final _RouteLine line;
  final Animation<double> position;
  final Color driven;
  final Color ahead;
  final Color page;

  @override
  void paint(Canvas canvas, Size size) {
    final value = position.value;
    final at = value < 1 ? _eased(value, .36, .64) : 1 + _eased(value, 1, 1);
    final stroke = Paint()
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    canvas
      ..drawLine(
        Offset(line.xOf(0), line.y),
        Offset(line.xOf(2), line.y),
        stroke..color = ahead,
      )
      ..drawLine(
        Offset(line.xOf(0), line.y),
        Offset(line.xOf(at), line.y),
        stroke..color = driven,
      );
    for (var stop = 0; stop < _OnboardingScreenState._stopCount; stop++) {
      final center = Offset(line.xOf(stop.toDouble()), line.y);
      final reached = at >= stop - .02;
      // Where the bus stands, there is no room for the sign of the stop.
      final free = _part((at - stop).abs(), .05, .2);
      canvas
        ..drawCircle(
          center,
          8 * free,
          Paint()..color = reached ? driven : ahead,
        )
        ..drawCircle(center, (reached ? 3 : 5) * free, Paint()..color = page);
    }
  }

  @override
  bool shouldRepaint(_RouteLinePainter oldDelegate) => true;
}

/// A page below the line of stops.
class _RoutePage extends StatelessWidget {
  const _RoutePage({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    bottom: false,
    child: Padding(
      padding: EdgeInsets.only(top: _RouteLine.heightOf(context) + 8),
      child: MediaQuery.removePadding(
        context: context,
        removeTop: true,
        removeBottom: true,
        child: child,
      ),
    ),
  );
}

class _PageTitle extends StatelessWidget {
  const _PageTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Text(
      text,
      style: Theme.of(
        context,
      ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
    ),
  );
}

enum _PagePart { picture, text }

/// A picture above its text. The text gets the height it needs, and scrolls
/// once it would leave less than [minPicture] for the picture.
class _PictureAndText extends StatelessWidget {
  const _PictureAndText({
    required this.minPicture,
    required this.picture,
    required this.text,
  });

  final double minPicture;
  final Widget picture;
  final Widget text;

  @override
  Widget build(BuildContext context) => CustomMultiChildLayout(
    delegate: _PictureAndTextLayout(minPicture),
    children: [
      LayoutId(
        id: _PagePart.picture,
        child: Center(child: picture),
      ),
      LayoutId(
        id: _PagePart.text,
        child: SingleChildScrollView(
          physics: const ClampingScrollPhysics(),
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: text,
            ),
          ),
        ),
      ),
    ],
  );
}

class _PictureAndTextLayout extends MultiChildLayoutDelegate {
  _PictureAndTextLayout(this.minPicture);

  final double minPicture;

  @override
  void performLayout(Size size) {
    final reserved = math.min(minPicture, size.height * .35);
    final text = layoutChild(
      _PagePart.text,
      BoxConstraints(
        minWidth: size.width,
        maxWidth: size.width,
        maxHeight: size.height - reserved,
      ),
    );
    layoutChild(
      _PagePart.picture,
      BoxConstraints.tight(Size(size.width, size.height - text.height)),
    );
    positionChild(_PagePart.picture, Offset.zero);
    positionChild(_PagePart.text, Offset(0, size.height - text.height));
  }

  @override
  bool shouldRelayout(_PictureAndTextLayout oldDelegate) =>
      minPicture != oldDelegate.minPicture;
}

class _LegalLine extends StatefulWidget {
  const _LegalLine();

  @override
  State<_LegalLine> createState() => _LegalLineState();
}

class _LegalLineState extends State<_LegalLine> {
  late final _terms = _opens(AppRoutes.termsOfService);
  late final _privacy = _opens(AppRoutes.privacyPolicy);

  TapGestureRecognizer _opens(String route) =>
      TapGestureRecognizer()
        ..onTap = () => unawaited(Navigator.of(context).pushNamed(route));

  @override
  void dispose() {
    _terms.dispose();
    _privacy.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    const link = TextStyle(
      color: Colors.white,
      decoration: TextDecoration.underline,
      decorationColor: Color(0x99FFFFFF),
    );
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(text: l10n.onboardingLegalPrefix),
          TextSpan(text: l10n.termsOfService, style: link, recognizer: _terms),
          TextSpan(text: l10n.onboardingLegalAnd),
          TextSpan(text: l10n.privacyPolicy, style: link, recognizer: _privacy),
          TextSpan(text: l10n.onboardingLegalSuffix),
        ],
      ),
      style: const TextStyle(
        fontSize: 12.5,
        height: 1.5,
        color: Color(0xB3FFFFFF),
      ),
    );
  }
}

/// The chosen city. Tapping it opens the list.
class _CityChip extends StatelessWidget {
  const _CityChip({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final controller = AppControllerScope.of(context);
    final others = controller.selectedProviders.length - 1;
    return Semantics(
      button: true,
      child: Material(
        color: scheme.primaryContainer,
        borderRadius: BorderRadius.circular(22),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 8, 8),
            child: IconTheme(
              data: IconThemeData(size: 20, color: scheme.onPrimaryContainer),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.location_on_rounded),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      [
                        localizedBusProvider(
                          AppLocalizations.of(context),
                          controller.settings.provider,
                        ),
                        if (others > 0) '+$others',
                      ].join(' '),
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: scheme.onPrimaryContainer,
                      ),
                    ),
                  ),
                  const Icon(Icons.expand_more_rounded),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CitySheet extends StatefulWidget {
  const _CitySheet({required this.replacesDefault, required this.onChosen});

  /// Whether the first choice takes the place of the selected city.
  final bool replacesDefault;
  final VoidCallback onChosen;

  @override
  State<_CitySheet> createState() => _CitySheetState();
}

class _CitySheetState extends State<_CitySheet> {
  late bool _replacesDefault = widget.replacesDefault;

  void _toggle(BusProvider city, bool selected) {
    final controller = AppControllerScope.read(context);
    unawaited(AppHaptics.selectionClick());
    widget.onChosen();
    if (_replacesDefault) {
      _replacesDefault = false;
      // Tapping the default itself keeps it.
      if (selected) unawaited(controller.updateSelectedProviders([city]));
      return;
    }
    unawaited(
      selected
          ? controller.updateProvider(city)
          : controller.toggleSelectedProvider(city, false),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final selected = AppControllerScope.of(context).selectedProviders;
    return SafeArea(
      minimum: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _PageTitle(l10n.onboardingCitySheetTitle),
                    const SizedBox(height: 4),
                    Text(
                      l10n.onboardingCitySheetDescription,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 2,
                      children: [
                        for (final city in downloadableBusProviders())
                          FilterChip(
                            label: Text(localizedBusProvider(l10n, city)),
                            selected: selected.contains(city),
                            onSelected: (value) => _toggle(city, value),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                  ],
                ),
              ),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(54),
              ),
              child: Text(l10n.commonDone),
            ),
          ],
        ),
      ),
    );
  }
}

/// How the download of the cities is going, without anybody having to wait.
class _DownloadLine extends StatelessWidget {
  const _DownloadLine({required this.failed, required this.onRetry});

  final bool failed;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final controller = AppControllerScope.of(context);
    final quiet = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final Widget content;
    if (failed) {
      content = Row(
        children: [
          Expanded(child: Text(l10n.onboardingDownloadProblem, style: quiet)),
          TextButton(onPressed: onRetry, child: Text(l10n.commonRetry)),
        ],
      );
    } else if (controller.downloadingDatabase) {
      content = ValueListenableBuilder(
        valueListenable: controller.repository.databaseDownloadProgress,
        builder: (context, value, _) {
          final progress = value ?? 0;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.onboardingDownloading((progress * 100).floor()),
                style: quiet,
              ),
              const SizedBox(height: 6),
              LinearProgressIndicator(
                value: progress,
                minHeight: 4,
                borderRadius: BorderRadius.circular(2),
              ),
            ],
          );
        },
      );
    } else if (!kIsWeb && controller.databaseReady) {
      content = Row(
        children: [
          Icon(
            Icons.check_circle_rounded,
            size: 16,
            color: theme.colorScheme.primary,
          ),
          const SizedBox(width: 6),
          Expanded(child: Text(l10n.onboardingDownloaded, style: quiet)),
        ],
      );
    } else {
      return const SizedBox.shrink();
    }
    return Center(
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 568),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 4),
          child: content,
        ),
      ),
    );
  }
}
