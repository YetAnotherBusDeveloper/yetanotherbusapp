import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:geolocator/geolocator.dart';

import '../app/bus_app.dart';
import '../core/app_motion.dart';
import '../core/app_controller.dart';
import '../core/app_routes.dart';
import '../core/models.dart';
import '../l10n/app_localizations.dart';
import '../l10n/localized_labels.dart';
import '../widgets/app_content_transition.dart';
import '../widgets/app_dropdown.dart';

class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({required this.onQuickStart, super.key});

  final Future<void> Function() onQuickStart;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  static const _stepCount = 3;

  final PageController _pageController = PageController();
  int _stepIndex = 0;
  Object? _locationAttempt;
  // The welcome preview and guided setup share one system prompt. Always
  // re-check permission so an external grant/revocation still takes effect.
  bool _askedForPermission = false;
  bool _manualProviderSelection = false;
  bool _starting = false;
  BusProvider? _pendingProvider;
  String? _permissionMessage;
  BusProvider? _suggestedProvider;

  bool get _hasDatabaseStep => !kIsWeb;
  int get _effectiveStepCount => _hasDatabaseStep ? _stepCount : _stepCount - 1;

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _goToStep(int index) async {
    _pageController.jumpToPage(index);
  }

  Future<void> _nextStep() async {
    if (_stepIndex >= _effectiveStepCount - 1) {
      final controller = AppControllerScope.read(context);
      await controller.completeOnboarding();
      return;
    }
    await _goToStep(_stepIndex + 1);
  }

  Future<void> _selectRegion(
    AppController controller,
    BusProvider region,
  ) async {
    if (controller.settings.provider == region) return;
    // Replace the single default, but never discard a multi-region selection
    // when the welcome screen is reopened from Settings.
    if (controller.selectedProviders.length == 1) {
      await controller.updateSelectedProviders([region]);
    } else {
      await controller.updateProvider(region);
    }
  }

  Future<void> _start({required bool quick}) async {
    if (_starting) return;
    setState(() {
      _locationAttempt = null;
      _permissionMessage = null;
      _starting = true;
    });
    try {
      final region = _pendingProvider;
      if (region != null) {
        await _selectRegion(AppControllerScope.read(context), region);
        if (!mounted) return;
        _pendingProvider = null;
      }
      if (quick) {
        await widget.onQuickStart();
      } else {
        await _nextStep();
      }
    } catch (error) {
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(localizedFriendlyError(l10n, error))),
      );
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  Future<Position?> _resolveCurrentPosition({
    required bool allowCached,
    required bool Function() current,
  }) async {
    try {
      return await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: Duration(seconds: 6),
        ),
      );
    } on PermissionDeniedException {
      return null;
    } catch (_) {
      if (!allowCached || !current()) return null;
      try {
        return await Geolocator.getLastKnownPosition();
      } catch (_) {
        return null;
      }
    }
  }

  /// Keep the optional city preview separate from the guided setup. The
  /// preview doesn't save a region, advance onboarding or open search.
  Future<bool> _confirmRegionLookup(AppLocalizations l10n) async {
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            scrollable: true,
            title: Text(l10n.onboardingLocationTitle),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${l10n.busMapYourLocation} → ${l10n.databaseDefaultRegionLabel}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                Text(l10n.onboardingSearchDescription),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(l10n.commonCancel),
              ),
              FilledButton(
                key: const ValueKey('welcome-location-confirm'),
                onPressed: () => Navigator.pop(context, true),
                child: Text(l10n.railUseCurrentLocation),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _locateRegion({required bool preview}) async {
    if (_locationAttempt != null || _starting) return;
    final controller = AppControllerScope.read(context);
    final l10n = AppLocalizations.of(context);
    // Manual edits and navigation take precedence, even if another fix
    // starts before this one completes.
    final attempt = Object();
    bool current() =>
        mounted &&
        _locationAttempt == attempt &&
        ModalRoute.of(context)?.isCurrent != false;
    setState(() {
      _locationAttempt = attempt;
      _permissionMessage = null;
    });

    try {
      if (preview && !await _confirmRegionLookup(l10n)) return;
      if (!current()) return;
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!current()) return;
      if (!serviceEnabled) {
        _permissionMessage = l10n.onboardingLocationServiceDisabled;
        return;
      }
      var permission = await Geolocator.checkPermission();
      if (!current()) return;
      if (permission == LocationPermission.denied && !_askedForPermission) {
        _askedForPermission = true;
        permission = await Geolocator.requestPermission();
        if (!current()) return;
      }
      if (permission != LocationPermission.always &&
          permission != LocationPermission.whileInUse) {
        _permissionMessage = l10n.onboardingLocationPermissionDenied;
        return;
      }

      final position = await _resolveCurrentPosition(
        allowCached: !preview,
        current: current,
      );
      if (!current()) return;
      if (position == null ||
          !position.latitude.isFinite ||
          !position.longitude.isFinite ||
          position.latitude.abs() > 90 ||
          position.longitude.abs() > 180 ||
          DateTime.now().difference(position.timestamp).abs() >
              const Duration(minutes: 10)) {
        _permissionMessage = l10n.onboardingLocationUnavailable;
        return;
      }
      final suggested = nearestBusProvider(
        latitude: position.latitude,
        longitude: position.longitude,
      );
      _suggestedProvider = suggested;
      if (preview) {
        _pendingProvider = suggested;
        _manualProviderSelection = false;
        return;
      }
      if (!_manualProviderSelection) {
        await _selectRegion(controller, suggested);
        if (!current()) return;
      }
      await _nextStep();
    } catch (error) {
      if (current()) {
        _permissionMessage = l10n.onboardingLocationFailed(
          localizedFriendlyError(l10n, error),
        );
      }
    } finally {
      if (mounted && _locationAttempt == attempt) {
        setState(() => _locationAttempt = null);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final controller = AppControllerScope.of(context);
    final colorScheme = Theme.of(context).colorScheme;
    final suggestion = _suggestedProvider;
    final locationMessage =
        _permissionMessage ??
        (!_manualProviderSelection && suggestion != null
            ? l10n.onboardingNearestSuggestion(suggestion.label)
            : null);

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
              child: Column(
                children: [
                  if (_stepIndex > 0 && _hasDatabaseStep) ...[
                    Row(
                      children: List.generate(_stepCount - 1, (index) {
                        final active = index < _stepIndex;
                        return Expanded(
                          child: Padding(
                            padding: EdgeInsets.only(
                              right: index == _stepCount - 2 ? 0 : 8,
                            ),
                            child: AnimatedContainer(
                              duration: AppMotion.duration(context),
                              curve: AppMotion.curve,
                              height: 6,
                              decoration: BoxDecoration(
                                color: active
                                    ? colorScheme.primary
                                    : colorScheme.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(999),
                              ),
                            ),
                          ),
                        );
                      }),
                    ),
                    const SizedBox(height: 18),
                  ],
                  Expanded(
                    child: AppContentTransition(
                      state: _stepIndex,
                      child: PageView(
                        controller: _pageController,
                        physics: const NeverScrollableScrollPhysics(),
                        onPageChanged: (index) {
                          setState(() {
                            _stepIndex = index;
                          });
                        },
                        children: [
                          _IntroStep(
                            provider:
                                _pendingProvider ??
                                controller.settings.provider,
                            busy: _starting,
                            locating: _locationAttempt != null,
                            locationMessage: locationMessage,
                            onLocate: () => _locateRegion(preview: true),
                            onOpenLegal: (route) {
                              setState(() => _locationAttempt = null);
                              Navigator.of(context).pushNamed(route);
                            },
                            onRegionChanged: (region) {
                              setState(() {
                                _locationAttempt = null;
                                _permissionMessage = null;
                                _manualProviderSelection = true;
                                _pendingProvider = region;
                              });
                            },
                            onQuickStart: () => _start(quick: true),
                            onSetup: () => _start(quick: false),
                          ),
                          _PermissionStep(
                            busy: _locationAttempt != null,
                            permissionMessage: _permissionMessage,
                            onRequestPermission: () =>
                                _locateRegion(preview: false),
                            onSkip: _nextStep,
                            onBack: () {
                              _permissionMessage = null;
                              return _goToStep(_stepIndex - 1);
                            },
                          ),
                          if (_hasDatabaseStep)
                            _DatabaseStep(
                              controller: controller,
                              suggestedProvider: _suggestedProvider,
                              onProviderToggled: (provider, selected) async {
                                _manualProviderSelection = true;
                                if (selected) {
                                  await controller.updateProvider(provider);
                                } else {
                                  await controller.toggleSelectedProvider(
                                    provider,
                                    false,
                                  );
                                }
                              },
                              onBack: () => _goToStep(_stepIndex - 1),
                              onFinish: _nextStep,
                            ),
                        ],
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
}

class _IntroStep extends StatelessWidget {
  const _IntroStep({
    required this.provider,
    required this.busy,
    required this.locating,
    required this.locationMessage,
    required this.onLocate,
    required this.onOpenLegal,
    required this.onRegionChanged,
    required this.onQuickStart,
    required this.onSetup,
  });

  final BusProvider provider;
  final bool busy;
  final bool locating;
  final String? locationMessage;
  final VoidCallback onLocate;
  final ValueChanged<String> onOpenLegal;
  final ValueChanged<BusProvider> onRegionChanged;
  final VoidCallback onQuickStart;
  final VoidCallback onSetup;

  Widget _buildLegalLink(
    BuildContext context, {
    required String label,
    required String routeName,
  }) {
    final theme = Theme.of(context);
    return TextButton(
      onPressed: () => onOpenLegal(routeName),
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
      ),
      child: Text(
        label,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.primary,
          decoration: TextDecoration.underline,
          decorationColor: theme.colorScheme.primary,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l10n = AppLocalizations.of(context);
    final compact = MediaQuery.sizeOf(context).height < 630;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 408),
          child: Column(
            children: [
              SvgPicture.asset(
                'assets/branding/YABus-black.svg',
                width: compact ? 136 : 168,
                semanticsLabel: l10n.onboardingWelcome,
                colorFilter: ColorFilter.mode(
                  colors.onSurface,
                  BlendMode.srcIn,
                ),
              ),
              SizedBox(height: compact ? 12 : 18),
              Text(
                l10n.onboardingSearchDescription,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              SizedBox(height: compact ? 24 : 36),
              if (!kIsWeb) ...[
                AppDropdownFormField<BusProvider>(
                  key: ValueKey(provider),
                  initialValue: provider,
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.place_outlined),
                    labelText: l10n.databaseDefaultRegionLabel,
                  ),
                  items: [
                    for (final region in downloadableBusProviders())
                      DropdownMenuItem(
                        value: region,
                        child: Text(region.label),
                      ),
                  ],
                  onChanged: busy
                      ? null
                      : (region) {
                          if (region != null) onRegionChanged(region);
                        },
                ),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: TextButton.icon(
                    key: const ValueKey('welcome-location'),
                    onPressed: busy || locating ? null : onLocate,
                    icon: const Icon(Icons.my_location_rounded, size: 18),
                    label: Text(
                      locating
                          ? l10n.onboardingProcessing
                          : l10n.railUseCurrentLocation,
                    ),
                  ),
                ),
                if (locationMessage != null)
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      locationMessage!,
                      style: theme.textTheme.bodyMedium,
                      textAlign: TextAlign.center,
                    ),
                  ),
                const SizedBox(height: 8),
              ],
              FilledButton.icon(
                onPressed: busy ? null : onQuickStart,
                icon: const Icon(Icons.search_rounded),
                label: Text(l10n.onboardingQuickStart),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(double.infinity, 54),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
                  ),
                  textStyle: theme.textTheme.titleMedium,
                ),
              ),
              const SizedBox(height: 6),
              TextButton(
                onPressed: busy ? null : onSetup,
                style: TextButton.styleFrom(
                  foregroundColor: colors.onSurfaceVariant,
                ),
                child: Text(l10n.onboardingStart),
              ),
              SizedBox(height: compact ? 12 : 28),
              Wrap(
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    l10n.onboardingLegalPrefix,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  _buildLegalLink(
                    context,
                    label: l10n.termsOfService,
                    routeName: AppRoutes.termsOfService,
                  ),
                  Text(
                    l10n.onboardingLegalAnd,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  _buildLegalLink(
                    context,
                    label: l10n.privacyPolicy,
                    routeName: AppRoutes.privacyPolicy,
                  ),
                  Text(
                    l10n.onboardingLegalSuffix,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PermissionStep extends StatelessWidget {
  const _PermissionStep({
    required this.busy,
    required this.permissionMessage,
    required this.onRequestPermission,
    required this.onSkip,
    required this.onBack,
  });

  final bool busy;
  final String? permissionMessage;
  final Future<void> Function() onRequestPermission;
  final Future<void> Function() onSkip;
  final Future<void> Function() onBack;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return _OnboardingStepLayout(
      content: [
        const SizedBox(height: 12),
        Text(
          l10n.onboardingLocationTitle,
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 10),
        Text(
          l10n.onboardingLocationDescription,
          style: Theme.of(context).textTheme.bodyLarge,
        ),
        const SizedBox(height: 24),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l10n.onboardingLocationConsent),
                Text(l10n.onboardingLocationServerUse),
                if (permissionMessage != null) ...[
                  const SizedBox(height: 12),
                  Text(permissionMessage!),
                ],
              ],
            ),
          ),
        ),
      ],
      footer: [
        _OnboardingButtonRow(
          leading: OutlinedButton(
            onPressed: busy ? null : onBack,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(double.infinity, 52),
            ),
            child: Text(l10n.commonBack),
          ),
          trailing: FilledButton(
            onPressed: busy ? null : onRequestPermission,
            style: FilledButton.styleFrom(
              minimumSize: const Size(double.infinity, 52),
            ),
            child: Text(
              busy ? l10n.onboardingProcessing : l10n.onboardingAllowContinue,
            ),
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: TextButton(
            onPressed: busy ? null : onSkip,
            style: TextButton.styleFrom(
              minimumSize: const Size(double.infinity, 48),
            ),
            child: Text(
              kIsWeb ? l10n.commonLater : l10n.onboardingChooseManually,
            ),
          ),
        ),
      ],
    );
  }
}

class _DatabaseStep extends StatelessWidget {
  const _DatabaseStep({
    required this.controller,
    required this.suggestedProvider,
    required this.onProviderToggled,
    required this.onBack,
    required this.onFinish,
  });

  final AppController controller;
  final BusProvider? suggestedProvider;
  final Future<void> Function(BusProvider provider, bool selected)
  onProviderToggled;
  final Future<void> Function() onBack;
  final Future<void> Function() onFinish;

  @override
  Widget build(BuildContext context) {
    final provider = controller.settings.provider;
    final selectedProviders = controller.selectedProviders;
    final downloadedCount = selectedProviders
        .where(controller.isDatabaseReady)
        .length;
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxHeight < 600;
        // In short landscape windows, a pinned footer leaves no usable
        // height for the region list. Scroll everything as one page instead.
        final scrollPage = constraints.maxHeight < 420;
        final chips = Padding(
          padding: const EdgeInsets.all(12),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: downloadableBusProviders().map((item) {
              return FilterChip(
                label: Text(item.label),
                selected: selectedProviders.contains(item),
                onSelected: (selected) {
                  onProviderToggled(item, selected);
                },
                avatar: controller.isDatabaseReady(item)
                    ? const Icon(Icons.download_done_rounded, size: 18)
                    : const Icon(Icons.cloud_outlined, size: 18),
              );
            }).toList(),
          ),
        );
        final regions = DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: theme.colorScheme.outlineVariant),
          ),
          child: scrollPage
              ? chips
              : SingleChildScrollView(
                  primary: false,
                  physics: const ClampingScrollPhysics(),
                  child: chips,
                ),
        );
        final page = Padding(
          padding: EdgeInsets.only(bottom: compact ? 12 : 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(height: compact ? 0 : 12),
              Text(
                l10n.onboardingDownloadTitle,
                style: compact
                    ? theme.textTheme.titleLarge
                    : theme.textTheme.headlineSmall,
              ),
              SizedBox(height: compact ? 8 : 10),
              Text(
                l10n.onboardingDownloadDescription,
                style: compact
                    ? theme.textTheme.bodyMedium
                    : theme.textTheme.bodyLarge,
                maxLines: compact ? 2 : null,
                overflow: compact ? TextOverflow.ellipsis : null,
              ),
              SizedBox(height: compact ? 12 : 16),
              Text(
                l10n.onboardingRegionList,
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              if (scrollPage)
                regions
              else
                Expanded(
                  child: SizedBox(
                    height: kMinInteractiveDimension,
                    child: regions,
                  ),
                ),
              if (suggestedProvider != null) ...[
                SizedBox(height: compact ? 8 : 12),
                Text(
                  l10n.onboardingNearestSuggestion(suggestedProvider!.label),
                  style: theme.textTheme.bodyMedium,
                ),
              ],
              SizedBox(height: compact ? 8 : 12),
              Card(
                child: Padding(
                  padding: EdgeInsets.all(compact ? 8 : 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (!compact) ...[
                        Text(
                          l10n.onboardingDefaultSource(provider.label),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          l10n.onboardingSelectedDatabases(
                            localizedList(
                              l10n,
                              selectedProviders.map((item) => item.label),
                            ),
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 4),
                      ],
                      Text(
                        l10n.onboardingDatabaseProgress(
                          downloadedCount,
                          selectedProviders.length,
                        ),
                        style: compact ? theme.textTheme.bodySmall : null,
                      ),
                    ],
                  ),
                ),
              ),
              SizedBox(height: compact ? 12 : 20),
              _OnboardingButtonRow(
                allowStacking: false,
                leading: OutlinedButton(
                  onPressed: onBack,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(double.infinity, 52),
                  ),
                  child: Text(l10n.commonBack),
                ),
                trailing: FilledButton(
                  onPressed: controller.downloadingDatabase
                      ? null
                      : () async {
                          try {
                            await controller
                                .downloadSelectedProviderDatabases();
                            if (!context.mounted) {
                              return;
                            }
                            await onFinish();
                          } catch (error) {
                            if (!context.mounted) {
                              return;
                            }
                            final messenger = ScaffoldMessenger.of(context);
                            messenger.showSnackBar(
                              SnackBar(
                                content: Text(
                                  l10n.onboardingDownloadFailed(
                                    localizedFriendlyError(l10n, error),
                                  ),
                                ),
                              ),
                            );
                          }
                        },
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(double.infinity, 52),
                  ),
                  child: Text(
                    controller.downloadingDatabase
                        ? l10n.commonDownloading
                        : l10n.commonDownload,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.tonal(
                  onPressed: onFinish,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(double.infinity, 52),
                  ),
                  child: Text(
                    controller.databaseReady
                        ? l10n.commonDone
                        : l10n.commonLater,
                  ),
                ),
              ),
            ],
          ),
        );
        if (scrollPage) {
          return SingleChildScrollView(primary: false, child: page);
        }
        // Extra lines from larger text or a suggested region can still leave
        // no room for the list. Keep at least one tap target visible and let
        // the whole page scroll only if its contents no longer fit.
        return CustomScrollView(
          primary: false,
          slivers: [SliverFillRemaining(hasScrollBody: false, child: page)],
        );
      },
    );
  }
}

class _OnboardingStepLayout extends StatelessWidget {
  const _OnboardingStepLayout({required this.content, required this.footer});

  final List<Widget> content;
  final List<Widget> footer;

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    return LayoutBuilder(
      builder: (context, constraints) {
        final scrollBottomPadding = bottomInset + 20.0;
        return SingleChildScrollView(
          physics: const ClampingScrollPhysics(),
          padding: EdgeInsets.only(bottom: scrollBottomPadding),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: constraints.maxHeight - scrollBottomPadding,
            ),
            child: IntrinsicHeight(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ...content,
                  const Spacer(),
                  const SizedBox(height: 20),
                  ...footer,
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _OnboardingButtonRow extends StatelessWidget {
  const _OnboardingButtonRow({
    required this.leading,
    required this.trailing,
    this.allowStacking = true,
  });

  final Widget leading;
  final Widget trailing;
  final bool allowStacking;

  @override
  Widget build(BuildContext context) {
    final shouldStack =
        allowStacking &&
        (MediaQuery.sizeOf(context).width < 360 ||
            MediaQuery.textScalerOf(context).scale(1) > 1.15);
    if (shouldStack) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [trailing, const SizedBox(height: 12), leading],
      );
    }
    return Row(
      children: [
        Expanded(child: leading),
        const SizedBox(width: 12),
        Expanded(child: trailing),
      ],
    );
  }
}
