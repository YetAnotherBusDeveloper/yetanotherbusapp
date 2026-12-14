import 'dart:async';

import 'package:flutter/material.dart';

import '../app/bus_app.dart';
import '../core/app_controller.dart';
import '../core/bus_pk_matcher.dart';
import '../core/models.dart';
import '../core/route_direction_label.dart';
import '../l10n/app_localizations.dart';
import '../l10n/localized_labels.dart';
import '../widgets/feature_route.dart';
import '../widgets/background_image_wrapper.dart';
import '../widgets/bus_pk_route_picker_sheet.dart';
import 'favorite_groups_screen.dart';
import 'route_detail_navigation.dart';

// Keep the title and active direction readable between the fixed actions.
bool _compactComparison(BuildContext context) =>
    MediaQuery.sizeOf(context).width < 400;

class BusPkScreen extends StatelessWidget {
  const BusPkScreen({
    required this.initialRouteA,
    required this.initialRouteB,
    this.initialPathIdA,
    this.initialDetailA,
    super.key,
  });

  final BusPkRouteTarget initialRouteA;
  final BusPkRouteTarget initialRouteB;
  final int? initialPathIdA;
  final RouteDetailData? initialDetailA;

  @override
  Widget build(BuildContext context) =>
      FeatureRoute(feature: AppFeature.busPk, child: _ActiveBusPkScreen(this));
}

class _ActiveBusPkScreen extends StatefulWidget {
  const _ActiveBusPkScreen(this.page);
  final BusPkScreen page;

  @override
  State<_ActiveBusPkScreen> createState() => _BusPkScreenState();
}

enum _RightDirectionMode { automatic, preserveSwap, manual }

typedef _FavoriteOption = ({FavoriteStop stop, String route, String pole});

class _BusPkScreenState extends State<_ActiveBusPkScreen> {
  late BusPkRouteTarget _routeA;
  late BusPkRouteTarget _routeB;

  RouteDetailData? _detailA;
  RouteDetailData? _detailB;
  int? _pathIdA;
  int? _pathIdB;
  _RightDirectionMode _rightDirectionMode = _RightDirectionMode.automatic;

  bool _loadingA = true;
  bool _loadingB = true;
  bool _isRefreshing = false;
  String? _errorA;
  String? _errorB;

  StreamSubscription<RouteDetailUpdate>? _subA;
  StreamSubscription<RouteDetailUpdate>? _subB;
  int _tokenA = 0;
  int _tokenB = 0;

  Timer? _countdownTimer;
  final ValueNotifier<int> _remainingSeconds = ValueNotifier<int>(0);
  int _refreshIntervalSeconds = 10;
  bool _didInitLoad = false;
  bool _choosingFavorite = false;

  @override
  void initState() {
    super.initState();
    _routeA = widget.page.initialRouteA;
    _routeB = widget.page.initialRouteB;
    final initialDetail = widget.page.initialDetailA;
    // A family snapshot's top-level ETA can belong to a different route.
    // Wait for this route's own topology and realtime instead of displaying it.
    _detailA =
        initialDetail != null &&
            initialDetail.familyRouteIds.every((id) => id == _routeA.routeId)
        ? initialDetail
        : null;
    _pathIdA =
        widget.page.initialPathIdA ??
        (_detailA?.paths.isNotEmpty == true
            ? _detailA!.paths.first.pathId
            : null);
    _loadingA = _detailA == null;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = AppControllerScope.of(context);
    _refreshIntervalSeconds = controller.settings.busUpdateTime.clamp(3, 120);
    if (!_didInitLoad) {
      _didInitLoad = true;
      // Read existing stars without delaying ETAs. Retry with feedback on tap.
      controller.ensureFavoritesReady().ignore();
      _startRefreshCycle();
    }
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    unawaited(_subA?.cancel());
    unawaited(_subB?.cancel());
    _remainingSeconds.dispose();
    super.dispose();
  }

  void _startRefreshCycle() {
    _countdownTimer?.cancel();
    _remainingSeconds.value = 0;
    setState(() {
      _isRefreshing = true;
    });
    _watchRouteA();
    _watchRouteB();
  }

  void _scheduleNextTick() {
    if (!mounted) {
      return;
    }
    if (_loadingA || _loadingB) {
      return;
    }
    final controller = AppControllerScope.read(context);
    final hasError = _errorA != null || _errorB != null;
    final interval = hasError
        ? controller.settings.busErrorUpdateTime.clamp(2, 60)
        : controller.settings.busUpdateTime.clamp(3, 120);
    _refreshIntervalSeconds = interval;
    _remainingSeconds.value = interval;
    if (_isRefreshing) {
      setState(() {
        _isRefreshing = false;
      });
    }

    _countdownTimer?.cancel();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      final next = _remainingSeconds.value - 1;
      if (next <= 0) {
        timer.cancel();
        _startRefreshCycle();
      } else {
        _remainingSeconds.value = next;
      }
    });
  }

  void _watchRouteA() {
    unawaited(_subA?.cancel());
    final token = ++_tokenA;
    final controller = AppControllerScope.read(context);
    setState(() {
      _loadingA = true;
      _errorA = null;
    });

    _subA = controller
        .watchRouteDetail(
          _routeA.routeKey,
          provider: _routeA.provider,
          routeIdHint: _routeA.routeId,
          routeNameHint: _routeA.routeName,
          includeFamily: false,
        )
        .listen(
          (update) {
            if (!mounted || token != _tokenA) {
              return;
            }
            setState(() {
              _detailA = update.detail;
              _errorA = null;
              if (_pathIdA == null ||
                  !update.detail.paths.any((p) => p.pathId == _pathIdA)) {
                _pathIdA = update.detail.paths.isNotEmpty
                    ? update.detail.paths.first.pathId
                    : null;
              }
              _maybeAutoSelectPathB();
              if (!update.isLoadingLive) {
                _loadingA = false;
              }
            });
            if (!update.isLoadingLive) {
              _scheduleNextTick();
            }
          },
          onError: (Object error) {
            if (!mounted || token != _tokenA) {
              return;
            }
            setState(() {
              _loadingA = false;
              _errorA = localizedFriendlyError(
                AppLocalizations.of(context),
                error,
              );
            });
            _scheduleNextTick();
          },
          onDone: () {
            if (!mounted || token != _tokenA) {
              return;
            }
            if (_loadingA) {
              setState(() {
                _loadingA = false;
              });
              _scheduleNextTick();
            }
          },
        );
  }

  void _watchRouteB() {
    unawaited(_subB?.cancel());
    final token = ++_tokenB;
    final controller = AppControllerScope.read(context);
    setState(() {
      _loadingB = true;
      _errorB = null;
    });

    _subB = controller
        .watchRouteDetail(
          _routeB.routeKey,
          provider: _routeB.provider,
          routeIdHint: _routeB.routeId,
          routeNameHint: _routeB.routeName,
          includeFamily: false,
        )
        .listen(
          (update) {
            if (!mounted || token != _tokenB) {
              return;
            }
            setState(() {
              _detailB = update.detail;
              _errorB = null;
              if (_pathIdB == null ||
                  !update.detail.paths.any((p) => p.pathId == _pathIdB)) {
                _pathIdB = update.detail.paths.isNotEmpty
                    ? update.detail.paths.first.pathId
                    : null;
              }
              _maybeAutoSelectPathB();
              if (!update.isLoadingLive) {
                _loadingB = false;
              }
            });
            if (!update.isLoadingLive) {
              _scheduleNextTick();
            }
          },
          onError: (Object error) {
            if (!mounted || token != _tokenB) {
              return;
            }
            setState(() {
              _loadingB = false;
              _errorB = localizedFriendlyError(
                AppLocalizations.of(context),
                error,
              );
            });
            _scheduleNextTick();
          },
          onDone: () {
            if (!mounted || token != _tokenB) {
              return;
            }
            if (_loadingB) {
              setState(() {
                _loadingB = false;
              });
              _scheduleNextTick();
            }
          },
        );
  }

  // A swap keeps the visible pair through refresh. Only an explicit choice
  // on the right should stay pinned when the left route or direction changes.
  void _releaseSwapOverride() {
    if (_rightDirectionMode == _RightDirectionMode.preserveSwap) {
      _rightDirectionMode = _RightDirectionMode.automatic;
    }
  }

  void _maybeAutoSelectPathB() {
    if (_rightDirectionMode != _RightDirectionMode.automatic) {
      return;
    }
    final detailA = _detailA;
    final detailB = _detailB;
    final pathIdA = _pathIdA;
    if (detailA == null || detailB == null || pathIdA == null) {
      return;
    }
    final bestB = bestMatchingPathIdForRouteB(
      detailA: detailA,
      pathIdA: pathIdA,
      detailB: detailB,
      sameStopIdNamespace: _routeA.provider == _routeB.provider,
    );
    if (bestB != null) {
      _pathIdB = bestB;
    }
  }

  void _swapRoutes() {
    final hasPendingComparison = _loadingA || _loadingB;
    setState(() {
      final tmpRoute = _routeA;
      _routeA = _routeB;
      _routeB = tmpRoute;

      final tmpDetail = _detailA;
      _detailA = _detailB;
      _detailB = tmpDetail;

      final tmpPath = _pathIdA;
      _pathIdA = _pathIdB;
      _pathIdB = tmpPath;
      _rightDirectionMode = tmpPath == null
          ? _RightDirectionMode.automatic
          : _RightDirectionMode.preserveSwap;

      final tmpError = _errorA;
      _errorA = _errorB;
      _errorB = tmpError;
    });
    // Pending requests were bound to the pre-swap columns. Restart them
    // before they can overwrite the swapped data; an idle swap needs no I/O.
    if (hasPendingComparison) _startRefreshCycle();
  }

  Future<void> _changeRoute({required bool isRouteA}) async {
    final picked = await showBusPkRoutePickerSheet(
      context,
      excludeRoute: isRouteA ? _routeB : _routeA,
    );
    if (!mounted ||
        picked == null ||
        !AppControllerScope.read(
          context,
        ).settings.featureEnabled(AppFeature.busPk) ||
        picked.matches(isRouteA ? _routeA : _routeB)) {
      return;
    }
    setState(() {
      if (isRouteA) {
        _releaseSwapOverride();
        _routeA = picked;
        _detailA = null;
        _pathIdA = null;
        _errorA = null;
        _loadingA = true;
      } else {
        _routeB = picked;
        _detailB = null;
        _pathIdB = null;
        _rightDirectionMode = _RightDirectionMode.automatic;
        _errorB = null;
        _loadingB = true;
      }
    });
    _countdownTimer?.cancel();
    if (isRouteA) {
      _watchRouteA();
    } else {
      _watchRouteB();
    }
  }

  String _routeDisplayName(
    RouteDetailData? detail,
    BusPkRouteTarget fallback,
    String locale,
  ) {
    return detail?.route.transitName.displayForLocale(locale) ??
        fallback.routeName;
  }

  String _directionLabel(
    PathInfo path,
    RouteDetailData detail,
    String locale,
  ) {
    final zh = isMeaningfulPathName(path.name, routeName: detail.route.routeName)
        ? routeDirectionLabel(
            pathName: path.name,
            pathId: path.pathId,
            routeName: detail.route.routeName,
          )
        : null;
    final en =
        isMeaningfulPathName(path.nameEn, routeName: detail.route.routeNameEn)
        ? path.nameEn
        : null;
    final ordinal = directionOrdinalLabel(path.pathId);
    if (locale.toLowerCase().startsWith('en') && en != null && en.isNotEmpty) {
      return en;
    }
    if (zh != null && zh.isNotEmpty) {
      return zh;
    }
    if (en != null && en.isNotEmpty) {
      return en;
    }
    return ordinal;
  }

  // A PK match can pair nearby poles with different names and IDs. Snapshot
  // each column before opening the sheet: refresh may change the pairing.
  _FavoriteOption? _favoriteOption(
    BusPkRouteTarget target,
    RouteDetailData detail,
    int? selectedPath,
    StopInfo stop,
    String locale,
  ) {
    final route = detail.route;
    final targetId = target.routeId?.trim() ?? '';
    final path = detail.paths
        .where((p) => p.pathId == selectedPath)
        .firstOrNull;
    if (path == null ||
        stop.pathId != path.pathId ||
        stop.routeKey != route.routeKey ||
        (targetId.isNotEmpty && route.routeId.trim().isNotEmpty
            ? targetId != route.routeId.trim()
            : target.routeKey != route.routeKey) ||
        route.routeKey <= 0 ||
        stop.stopId <= 0) {
      return null;
    }
    return (
      stop: FavoriteStop(
        provider: target.provider,
        routeKey: route.routeKey,
        routeId: route.routeId.trim().isEmpty ? target.routeId : route.routeId,
        routeName: route.routeName.trim().isEmpty
            ? target.routeName
            : route.routeName,
        pathId: stop.pathId,
        stopId: stop.stopId,
        rawStopId: stop.rawStopId,
        stopName: stop.stopName,
      ),
      route:
          '${_routeDisplayName(detail, target, locale)} · ${_directionLabel(path, detail, locale)}',
      pole: stop.transitName.displayForLocale(locale),
    );
  }

  Future<void> _chooseFavorite(List<_FavoriteOption> options) async {
    if (_choosingFavorite) return;
    _choosingFavorite = true;
    final controller = AppControllerScope.read(context);
    final l10n = AppLocalizations.of(context);
    try {
      await controller.ensureFavoritesReady();
      if (!mounted || ModalRoute.isCurrentOf(context) == false) return;
      final groups = controller.compatibleFavoriteGroupNames(
        FavoriteItemType.boarding,
      );
      Widget optionTile(BuildContext context, _FavoriteOption option) {
        final saved = groups
            .where((g) => controller.favoritesInGroup(g).any(option.stop.sameAs))
            .toList();
        final provider = localizedBusProvider(l10n, option.stop.provider);
        return ListTile(
          key: ValueKey('bus-pk-option-${option.stop.stableKey}'),
          enabled: saved.isEmpty || saved.length < groups.length,
          leading: Icon(
            saved.isEmpty ? Icons.star_border_rounded : Icons.star_rounded,
          ),
          title: Text(option.route),
          subtitle: Text(
            [
              '$provider · ${option.pole}',
              if (saved.isNotEmpty)
                l10n.routeDetailFavoriteAdded(saved.join(' / ')),
            ].join('\n'),
          ),
          onTap: () => Navigator.pop(context, option),
        );
      }

      final choice = await showModalBottomSheet<_FavoriteOption>(
        context: context,
        showDragHandle: true,
        useSafeArea: true,
        isScrollControlled: true,
        builder: (context) => SafeArea(
          top: false,
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.only(bottom: 12),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  l10n.routeDetailFavoriteStop,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              for (final option in options) optionTile(context, option),
            ],
          ),
        ),
      );
      if (!mounted || choice == null) return;
      final stop = choice.stop;
      final group = await selectFavoriteGroup(
        context,
        FavoriteItemType.boarding,
        excludeSaved: stop,
      );
      if (!mounted ||
          group == null ||
          controller.favoritesInGroup(group).any(stop.sameAs)) {
        return;
      }
      final savedGroup = await controller.addFavoriteStop(
        stop,
        groupName: group,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..removeCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              '${choice.route} · ${choice.pole}\n${l10n.routeDetailFavoriteAdded(savedGroup)}',
            ),
            persist: MediaQuery.accessibleNavigationOf(context),
            action: SnackBarAction(
              label: l10n.commonUndo,
              onPressed: () async {
                // An edited or re-added stop belongs to a later action.
                if (!controller.favoritesInGroup(savedGroup).contains(stop)) {
                  return;
                }
                try {
                  await controller.removeFavoriteStop(savedGroup, stop);
                } catch (error) {
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(localizedFriendlyError(l10n, error))),
                  );
                }
              },
            ),
          ),
        );
    } catch (error) {
      if (!mounted) return;
      final message = error is FavoriteGroupFullException
          ? l10n.routeDetailFavoriteLimit(error.maxStops)
          : localizedFriendlyError(l10n, error);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    } finally {
      _choosingFavorite = false;
    }
  }

  String _formatSingleEtaSeconds(
    int seconds, {
    required AppLocalizations l10n,
    required bool alwaysShowSeconds,
  }) {
    if (seconds <= 0) {
      return l10n.etaArriving;
    }
    if (seconds < 60) {
      return l10n.etaSeconds(seconds);
    }
    final minutes = seconds ~/ 60;
    final leftover = seconds % 60;
    if (alwaysShowSeconds && leftover > 0) {
      return '${l10n.etaMinutes(minutes)}${l10n.etaSeconds(leftover)}';
    }
    return l10n.etaMinutes(minutes);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final controller = AppControllerScope.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();

    final detailA = _detailA;
    final detailB = _detailB;
    final stopsA = (detailA != null && _pathIdA != null)
        ? (detailA.stopsByPath[_pathIdA!] ?? const <StopInfo>[])
        : const <StopInfo>[];
    final stopsB = (detailB != null && _pathIdB != null)
        ? (detailB.stopsByPath[_pathIdB!] ?? const <StopInfo>[])
        : const <StopInfo>[];

    final commonStops = (detailA != null && detailB != null)
        ? matchCommonStops(
            stopsA,
            stopsB,
            sameStopIdNamespace: _routeA.provider == _routeB.provider,
          )
        : const <BusPkCommonStop>[];

    final routeAName = _routeDisplayName(detailA, _routeA, locale);
    final routeBName = _routeDisplayName(detailB, _routeB, locale);
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final bottomBarColor =
        theme.bottomAppBarTheme.color ?? theme.colorScheme.surface;

    return BackgroundImageWrapper(
      pageKey: 'route_detail',
      child: Scaffold(
        appBar: AppBar(
          titleSpacing: _compactComparison(context) ? 4 : null,
          title: Text(
            l10n.busPkTitle,
            softWrap: true,
            maxLines: 2,
            style: _compactComparison(context)
                ? theme.textTheme.titleMedium?.copyWith(height: 1.2)
                : null,
          ),
          actions: [
            IconButton(
              key: const ValueKey<String>('bus-pk-swap-routes'),
              tooltip: l10n.busPkSwapRoutesTooltip,
              onPressed: _swapRoutes,
              icon: const Icon(Icons.swap_horiz_rounded),
            ),
            IconButton(
              key: const ValueKey<String>('bus-pk-refresh'),
              tooltip: l10n.busPkRefreshTooltip,
              onPressed: _isRefreshing ? null : _startRefreshCycle,
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        bottomNavigationBar: DecoratedBox(
          decoration: BoxDecoration(
            color: bottomBarColor,
            border: Border(
              top: BorderSide(
                color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
              ),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ValueListenableBuilder<int>(
                valueListenable: _remainingSeconds,
                builder: (context, remaining, _) {
                  final progress = (_isRefreshing || _refreshIntervalSeconds <= 0)
                      ? null
                      : (remaining / _refreshIntervalSeconds).clamp(0.0, 1.0);
                  return LinearProgressIndicator(
                    minHeight: 3,
                    value: progress,
                  );
                },
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(16, 8, 16, bottomInset + 10),
                child: ValueListenableBuilder<int>(
                  valueListenable: _remainingSeconds,
                  builder: (context, remaining, _) {
                    final statusText = _isRefreshing
                        ? l10n.routeDetailStatusRefreshing
                        : l10n.routeMapRefreshCountdown(remaining);
                    return Text(
                      statusText,
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 920),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: _RouteHeaderCard(
                          cardKey: const ValueKey<String>('bus-pk-header-a'),
                          routeName: routeAName,
                          detail: detailA,
                          selectedPathId: _pathIdA,
                          isLoading: _loadingA && detailA == null,
                          error: _errorA,
                          directionLabelBuilder: (path) =>
                              _directionLabel(path, detailA!, locale),
                          onChangeRoute: () => _changeRoute(isRouteA: true),
                          onSelectPath: (pathId) {
                            setState(() {
                              if (_pathIdA != pathId) _releaseSwapOverride();
                              _pathIdA = pathId;
                              _maybeAutoSelectPathB();
                            });
                          },
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 3,
                          vertical: 20,
                        ),
                        child: Text(
                          'VS',
                          style: theme.textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.w900,
                            color: theme.colorScheme.primary,
                          ),
                        ),
                      ),
                      Expanded(
                        child: _RouteHeaderCard(
                          cardKey: const ValueKey<String>('bus-pk-header-b'),
                          routeName: routeBName,
                          detail: detailB,
                          selectedPathId: _pathIdB,
                          isLoading: _loadingB && detailB == null,
                          error: _errorB,
                          directionLabelBuilder: (path) =>
                              _directionLabel(path, detailB!, locale),
                          onChangeRoute: () => _changeRoute(isRouteA: false),
                          onSelectPath: (pathId) {
                            setState(() {
                              _pathIdB = pathId;
                              _rightDirectionMode = _RightDirectionMode.manual;
                            });
                          },
                        ),
                      ),
                    ],
                  ),
                ),
                if (detailA != null && detailB != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Row(
                      children: [
                        Icon(
                          Icons.compare_arrows_rounded,
                          size: 16,
                          color: theme.colorScheme.primary,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          l10n.busPkCommonStopsCount(commonStops.length),
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                Expanded(
                  child: _buildComparisonBody(
                    context,
                    detailA: detailA,
                    detailB: detailB,
                    routeAName: routeAName,
                    routeBName: routeBName,
                    commonStops: commonStops,
                    alwaysShowSeconds: controller.settings.alwaysShowSeconds,
                    locale: locale,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildComparisonBody(
    BuildContext context, {
    required RouteDetailData? detailA,
    required RouteDetailData? detailB,
    required String routeAName,
    required String routeBName,
    required List<BusPkCommonStop> commonStops,
    required bool alwaysShowSeconds,
    required String locale,
  }) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);

    if ((detailA == null && _loadingA) || (detailB == null && _loadingB)) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 12),
            Text(l10n.busPkLoading),
          ],
        ),
      );
    }

    if (detailA == null || detailB == null) {
      final errorText = _errorA ?? _errorB ?? l10n.busPkLoadFailed;
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.error_outline_rounded,
                size: 40,
                color: theme.colorScheme.error,
              ),
              const SizedBox(height: 12),
              Text(errorText, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton.tonalIcon(
                onPressed: _startRefreshCycle,
                icon: const Icon(Icons.refresh_rounded),
                label: Text(l10n.busPkRefreshTooltip),
              ),
            ],
          ),
        ),
      );
    }

    if (commonStops.isEmpty) {
      final bestPair = findBestCommonDirectionPair(
        detailA,
        detailB,
        sameStopIdNamespace: _routeA.provider == _routeB.provider,
      );
      return Center(
        child: SingleChildScrollView(
          padding: _compactComparison(context)
              ? const EdgeInsets.symmetric(horizontal: 16, vertical: 6)
              : const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.alt_route_rounded,
                size: 44,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(height: 12),
              Text(
                l10n.busPkNoCommonStopsTitle,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                l10n.busPkNoCommonStopsSubtitle,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              if (bestPair != null &&
                  (bestPair.pathIdA != _pathIdA ||
                      bestPair.pathIdB != _pathIdB)) ...[
                const SizedBox(height: 16),
                FilledButton.tonalIcon(
                  key: const ValueKey<String>('bus-pk-switch-best-direction'),
                  onPressed: () {
                    setState(() {
                      _pathIdA = bestPair.pathIdA;
                      _pathIdB = bestPair.pathIdB;
                      _rightDirectionMode = _RightDirectionMode.manual;
                    });
                  },
                  icon: const Icon(Icons.swap_vert_rounded),
                  label: Text(
                    l10n.busPkSwitchBestDirection(bestPair.commonStopCount),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }

    final savedKeys = AppControllerScope.of(context).favoriteGroups.values
        .expand((items) => items)
        .whereType<FavoriteStop>()
        .map((stop) => stop.stableKey)
        .toSet();
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 20),
      itemCount: commonStops.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final item = commonStops[index];
        final stopAName = item.stopA.transitName.displayForLocale(locale);
        final stopBName = item.stopB.transitName.displayForLocale(locale);
        final showNearbyNote = item.hasDifferentNames;
        final options = <_FavoriteOption>[
          ?_favoriteOption(_routeA, detailA, _pathIdA, item.stopA, locale),
          ?_favoriteOption(_routeB, detailB, _pathIdB, item.stopB, locale),
        ];
        final savedCount = options
            .where((o) => savedKeys.contains(o.stop.stableKey))
            .length;

        return Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        stopAName,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (item.winner == BusPkWinner.tie)
                      _StatusChip(
                        label: l10n.busPkTieBadge,
                        backgroundColor:
                            theme.colorScheme.secondaryContainer,
                        foregroundColor:
                            theme.colorScheme.onSecondaryContainer,
                      ),
                    if (options.isNotEmpty)
                      IconButton(
                        constraints: const BoxConstraints.tightFor(
                          width: 48,
                          height: 48,
                        ),
                        visualDensity: VisualDensity.standard,
                        tooltip:
                            '${l10n.routeDetailFavoriteStop} · ${options.map((o) => o.pole).toSet().join(' / ')}',
                        icon: Icon(
                          savedCount == 0
                              ? Icons.star_border_rounded
                              : savedCount == options.length
                              ? Icons.star_rounded
                              : Icons.star_half_rounded,
                        ),
                        onPressed: () => _chooseFavorite(options),
                      ),
                  ],
                ),
                if (showNearbyNote) ...[
                  const SizedBox(height: 2),
                  Text(
                    l10n.busPkNearbyStopNote(
                      routeBName,
                      stopBName,
                      item.distanceMeters != null
                          ? formatDistance(item.distanceMeters!)
                          : '',
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: _EtaComparisonCell(
                        routeName: routeAName,
                        eta: item.etaA,
                        isFaster: item.winner == BusPkWinner.routeA,
                        alwaysShowSeconds: alwaysShowSeconds,
                        formatSeconds: (sec) => _formatSingleEtaSeconds(
                          sec,
                          l10n: l10n,
                          alwaysShowSeconds: alwaysShowSeconds,
                        ),
                        onTap: () => unawaited(
                          openRouteDetailPage(
                            context,
                            routeKey: _routeA.routeKey,
                            provider: _routeA.provider,
                            routeIdHint: _routeA.routeId,
                            routeNameHint: detailA.route.routeName.trim().isEmpty
                                ? _routeA.routeName
                                : detailA.route.routeName,
                            initialPathId: _pathIdA,
                            initialStopId: item.stopA.stopId,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _EtaComparisonCell(
                        routeName: routeBName,
                        eta: item.etaB,
                        isFaster: item.winner == BusPkWinner.routeB,
                        alwaysShowSeconds: alwaysShowSeconds,
                        formatSeconds: (sec) => _formatSingleEtaSeconds(
                          sec,
                          l10n: l10n,
                          alwaysShowSeconds: alwaysShowSeconds,
                        ),
                        onTap: () => unawaited(
                          openRouteDetailPage(
                            context,
                            routeKey: _routeB.routeKey,
                            provider: _routeB.provider,
                            routeIdHint: _routeB.routeId,
                            routeNameHint: detailB.route.routeName.trim().isEmpty
                                ? _routeB.routeName
                                : detailB.route.routeName,
                            initialPathId: _pathIdB,
                            initialStopId: item.stopB.stopId,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _RouteHeaderCard extends StatelessWidget {
  const _RouteHeaderCard({
    required this.cardKey,
    required this.routeName,
    required this.detail,
    required this.selectedPathId,
    required this.isLoading,
    required this.error,
    required this.directionLabelBuilder,
    required this.onChangeRoute,
    required this.onSelectPath,
  });

  final Key cardKey;
  final String routeName;
  final RouteDetailData? detail;
  final int? selectedPathId;
  final bool isLoading;
  final String? error;
  final String Function(PathInfo path) directionLabelBuilder;
  final VoidCallback onChangeRoute;
  final ValueChanged<int> onSelectPath;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final paths = detail?.paths ?? const <PathInfo>[];

    Widget directionChip(PathInfo path) {
      final label = directionLabelBuilder(path);
      return ChoiceChip(
        tooltip: label,
        label: ConstrainedBox(
          constraints: BoxConstraints(
            minWidth: _compactComparison(context)
                ? double.infinity
                : kMinInteractiveDimension,
          ),
          child: Text(
            label,
            maxLines: 1,
            textAlign: TextAlign.center,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall,
          ),
        ),
        selected: path.pathId == selectedPathId,
        padding: const EdgeInsets.all(4),
        labelPadding: EdgeInsets.zero,
        visualDensity: VisualDensity.standard,
        materialTapTargetSize: MaterialTapTargetSize.padded,
        onSelected: (_) => onSelectPath(path.pathId),
      );
    }

    return Card(
      key: cardKey,
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    routeName,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                      height: 1.25,
                    ),
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.standard,
                  tooltip: l10n.busPkChangeRouteTooltip,
                  onPressed: onChangeRoute,
                  icon: const Icon(Icons.edit_rounded, size: 17),
                ),
              ],
            ),
            if (isLoading)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: LinearProgressIndicator(minHeight: 2),
              )
            else if (paths.isNotEmpty)
              Wrap(
                spacing: 6,
                children: [for (final path in paths) directionChip(path)],
              )
            else if (error != null) ...[
              const SizedBox(height: 6),
              Text(
                error!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _EtaComparisonCell extends StatelessWidget {
  const _EtaComparisonCell({
    required this.routeName,
    required this.eta,
    required this.isFaster,
    required this.alwaysShowSeconds,
    required this.formatSeconds,
    required this.onTap,
  });

  final String routeName;
  final BusPkSideEta eta;
  final bool isFaster;
  final bool alwaysShowSeconds;
  final String Function(int seconds) formatSeconds;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final cs = theme.colorScheme;

    final backgroundColor = isFaster
        ? cs.primaryContainer.withValues(alpha: 0.72)
        : cs.surfaceContainerHighest.withValues(alpha: 0.55);
    final borderColor = isFaster
        ? cs.primary
        : cs.outlineVariant.withValues(alpha: 0.5);

    final formattedList = eta.etaSeconds
        .take(3)
        .map(formatSeconds)
        .toList(growable: false);
    final rawStatus = eta.statusMessage?.trim() ?? '';
    final localizedStatus = switch (rawStatus) {
      '' => '--',
      '即將進站' => l10n.routeDetailBusApproaching,
      '進站中' => l10n.etaArriving,
      '尚未發車' => l10n.routeDetailEtaNotDeparted,
      '末班駛離' => l10n.routeDetailEtaLastBusPassed,
      _ => rawStatus,
    };
    final etaText = formattedList.isNotEmpty
        ? formattedList.join(' / ')
        : localizedStatus;

    return Material(
      color: backgroundColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: borderColor, width: isFaster ? 1.5 : 1),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      routeName,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: isFaster
                            ? cs.onPrimaryContainer
                            : cs.onSurfaceVariant,
                        fontWeight: FontWeight.w700,
                        height: 1.2,
                      ),
                    ),
                  ),
                  if (isFaster) ...[
                    const SizedBox(width: 4),
                    _StatusChip(
                      label: l10n.busPkFasterBadge,
                      backgroundColor: cs.primary,
                      foregroundColor: cs.onPrimary,
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 6),
              Text(
                etaText,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: isFaster
                      ? cs.onPrimaryContainer
                      : (eta.hasLiveEta
                            ? cs.onSurface
                            : cs.onSurfaceVariant),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({
    required this.label,
    required this.backgroundColor,
    required this.foregroundColor,
  });

  final String label;
  final Color backgroundColor;
  final Color foregroundColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: foregroundColor,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
