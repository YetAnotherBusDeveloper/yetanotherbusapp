import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../app/bus_app.dart';
import '../core/app_build_info.dart';
import '../core/app_controller.dart';
import '../core/app_routes.dart';
import '../core/haptic_feedback_service.dart';
import '../core/models.dart';
import '../core/nearest_city.dart';
import '../core/user_location.dart';
import '../l10n/app_localizations.dart';
import '../l10n/localized_labels.dart';
import '../widgets/nearby_station_picker.dart';
import '../widgets/startup_transition.dart';
import 'search_screen.dart';

class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  int _step = 0;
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
  void dispose() {
    _advance?.cancel();
    super.dispose();
  }

  void _goTo(int step) {
    _advance?.cancel();
    if (step == _step || _leaving || step < 0) return;
    setState(() => _step = step);
    if (step == 2) unawaited(_downloadCities());
  }

  void _continue() {
    unawaited(AppHaptics.selectionClick());
    switch (_step) {
      case 0:
        _goTo(1);
      case 1:
        if (_knowsCity) {
          _goTo(2);
        } else {
          unawaited(_locate());
        }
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
    setState(() => _leaving = true);
    try {
      await controller.completeOnboarding();
    } finally {
      if (mounted) setState(() => _leaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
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
    return PopScope(
      canPop: _step == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _goTo(_step - 1);
      },
      child: Scaffold(
        backgroundColor: colors.surface,
        body: SafeArea(
          minimum: const EdgeInsets.symmetric(vertical: 12),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_step > 0)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: SizedBox(
                        height: 48,
                        child: NavigationToolbar(
                          leading: IconButton(
                            tooltip: l10n.commonBack,
                            onPressed: () => _goTo(_step - 1),
                            icon: const Icon(
                              Icons.arrow_back_ios_new_rounded,
                              size: 20,
                            ),
                          ),
                          middle: const StartupWordmark(size: Size(96, 22)),
                          trailing: Padding(
                            padding: const EdgeInsetsDirectional.only(end: 12),
                            child: Text(
                              '$_step / 2',
                              semanticsLabel: l10n.onboardingProgress(_step, 2),
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  Expanded(
                    child: switch (_step) {
                      0 => _welcome(context),
                      1 => _city(context),
                      _ => _stops(context),
                    },
                  ),
                  StartupEntrance(
                    start: .4,
                    length: .25,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(24, 8, 24, 8),
                      child: FilledButton(
                        onPressed: onPressed,
                        style: FilledButton.styleFrom(
                          backgroundColor: colors.onSurface,
                          foregroundColor: colors.surface,
                          minimumSize: const Size.fromHeight(56),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                          textStyle: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(label),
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

  Widget _welcome(BuildContext context) {
    final theme = Theme.of(context);
    return CustomScrollView(
      slivers: [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
            child: Column(
              children: [
                const Spacer(),
                const StartupWordmark(size: Size(200, 45)),
                const SizedBox(height: 18),
                StartupEntrance(
                  start: .45,
                  length: .25,
                  child: Text(
                    AppLocalizations.of(context).onboardingTagline,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                const Spacer(),
                const StartupEntrance(
                  start: .4,
                  length: .25,
                  child: _LegalLine(),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _city(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 32, 24, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _PageTitle(l10n.onboardingCityTitle),
          const SizedBox(height: 16),
          if (_knowsCity)
            _CityChip(onTap: _openCities)
          else ...[
            Text(
              l10n.onboardingCityDescription,
              style: theme.textTheme.bodyLarge,
            ),
            const SizedBox(height: 12),
            Text(
              l10n.onboardingLocationUse,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            // On App Store builds the system permission prompt comes first.
            if (!AppBuildInfo.isAppStoreBuild) ...[
              const SizedBox(height: 12),
              TextButton(
                onPressed: _locating ? null : _openCities,
                style: TextButton.styleFrom(padding: EdgeInsets.zero),
                child: Text(l10n.onboardingChooseCity),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _stops(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final location = _location;
    return SingleChildScrollView(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _PageTitle(l10n.onboardingStopTitle),
                const SizedBox(height: 8),
                Text(
                  location == null
                      ? l10n.onboardingStopWithoutLocation
                      : l10n.onboardingStopDescription,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 20),
                TextButton.icon(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      settings: const RouteSettings(name: AppRoutes.search),
                      builder: (_) => const SearchScreen(),
                    ),
                  ),
                  style: TextButton.styleFrom(
                    foregroundColor: theme.colorScheme.onSurface,
                    backgroundColor: theme.colorScheme.surfaceContainerHighest,
                    alignment: AlignmentDirectional.centerStart,
                    minimumSize: const Size.fromHeight(50),
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                  ),
                  icon: const Icon(Icons.search_rounded),
                  label: Text(l10n.searchTitle),
                ),
                if (location != null) ...[
                  const SizedBox(height: 16),
                  NearbyStationPicker(position: location, maxStations: 2),
                ],
                const SizedBox(height: 8),
                TextButton(
                  onPressed: () =>
                      Navigator.of(context).pushNamed(AppRoutes.account),
                  child: Text(
                    l10n.onboardingSignIn,
                    textAlign: TextAlign.center,
                  ),
                ),
              ],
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
    final colors = Theme.of(context).colorScheme;
    final link = TextStyle(
      color: colors.onSurface,
      decoration: TextDecoration.underline,
      decorationColor: colors.onSurfaceVariant,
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
      textAlign: TextAlign.center,
      style: Theme.of(context).textTheme.bodySmall?.copyWith(
        height: 1.5,
        color: colors.onSurfaceVariant,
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
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(22),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 8, 8),
            child: IconTheme(
              data: IconThemeData(size: 20, color: scheme.onSurface),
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
                        color: scheme.onSurface,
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
