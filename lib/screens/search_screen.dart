import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../widgets/ad_banner_widget.dart';
import '../app/bus_app.dart';
import '../core/app_motion.dart';
import '../widgets/app_content_transition.dart';
import '../core/app_controller.dart';
import '../core/haptic_feedback_service.dart';
import '../core/models.dart';
import '../core/passive_location.dart';
import '../core/route_direction_label.dart';
import '../core/route_search_ranking.dart';
import '../l10n/app_localizations.dart';
import '../l10n/localized_labels.dart';
import '../widgets/auto_favorited_snack_bar.dart';
import '../widgets/background_image_wrapper.dart';
import '../widgets/cat_state_card.dart';
import '../widgets/route_name_badge.dart';
import '../widgets/route_search_keypad.dart';
import '../widgets/transit_station_name.dart';
import 'plate_search_screen.dart';
import 'route_detail_navigation.dart';

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  final _keypadScroll = ScrollController();

  Timer? _debounce;
  bool _isLoading = false;
  bool _isResolvingStopDistances = false;
  bool _hasPartialStopResults = false;
  String? _error;
  List<_SearchDisplayItem> _results = const <_SearchDisplayItem>[];
  BusProvider? _webPreferredProvider;
  Position? _lastResolvedSearchPosition;
  int _activeSearchToken = 0;
  int _routeNameLoadToken = 0;
  String? _loadedRouteNameProviders;
  Set<String>? _availableRouteNames;
  late bool _isRouteKeypadVisible;
  bool _isUsingNativeKeyboard = false;

  bool get _supportsRouteKeypad =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  @override
  void initState() {
    super.initState();
    _isRouteKeypadVisible = _supportsRouteKeypad;
    if (kIsWeb) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_resolveWebPreferredProvider());
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = AppControllerScope.of(context);
    if (!controller.routeHistoryReady) {
      unawaited(controller.ensureRouteHistoryReady().catchError((Object _) {}));
    }
    if (!_supportsRouteKeypad) {
      return;
    }
    final providers = controller.downloadedProviders;
    final providerKey = providers.map((provider) => provider.name).join('|');
    if (_loadedRouteNameProviders == providerKey) {
      return;
    }
    _loadedRouteNameProviders = providerKey;
    _availableRouteNames = null;
    final token = ++_routeNameLoadToken;
    unawaited(_loadAvailableRouteNames(controller, token));
  }

  Future<void> _loadAvailableRouteNames(
    AppController controller,
    int token,
  ) async {
    try {
      final routeNames = await controller.routeNamesForDownloadedProviders();
      if (!mounted || token != _routeNameLoadToken) {
        return;
      }
      setState(() => _availableRouteNames = routeNames);
    } catch (_) {
      if (mounted && token == _routeNameLoadToken) {
        setState(() => _availableRouteNames = null);
      }
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    _searchFocusNode.dispose();
    _keypadScroll.dispose();
    super.dispose();
  }

  void _showRouteKeypad() {
    if (!_supportsRouteKeypad) {
      return;
    }
    _searchFocusNode.unfocus();
    setState(() {
      _isUsingNativeKeyboard = false;
      _isRouteKeypadVisible = true;
    });
  }

  void _collapseRouteKeypad() {
    _searchFocusNode.unfocus();
    setState(() {
      _isRouteKeypadVisible = false;
    });
  }

  void _requestNativeKeyboard() {
    if (!_supportsRouteKeypad) {
      return;
    }
    _searchFocusNode.unfocus();
    setState(() {
      _isUsingNativeKeyboard = true;
      _isRouteKeypadVisible = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _searchFocusNode.requestFocus();
      }
    });
  }

  void _onSearchFieldTap() {
    if (_supportsRouteKeypad &&
        !_isUsingNativeKeyboard &&
        !_isRouteKeypadVisible) {
      setState(() {
        _isRouteKeypadVisible = true;
      });
    }
  }

  void _submitNativeSearch(String value) {
    _debounce?.cancel();
    _searchFocusNode.unfocus();
    unawaited(_search(value));
  }

  Widget? _buildSearchSuffix() {
    final l10n = AppLocalizations.of(context);
    final showClear = _controller.text.isNotEmpty;
    final showKeypad =
        _supportsRouteKeypad &&
        (_isUsingNativeKeyboard || !_isRouteKeypadVisible);
    if (!showClear && !showKeypad) {
      return null;
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showClear)
          IconButton(
            key: const ValueKey<String>('clear-search-query'),
            tooltip: l10n.searchClearTooltip,
            onPressed: () {
              _controller.clear();
              _onQueryChanged('');
            },
            icon: const Icon(Icons.close_rounded),
          ),
        if (showKeypad)
          IconButton(
            key: const ValueKey<String>('show-route-keypad'),
            tooltip: l10n.searchShowKeypadTooltip,
            onPressed: _showRouteKeypad,
            icon: const Icon(Icons.dialpad_rounded),
          ),
      ],
    );
  }

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    // Invalidate immediately, including the debounce window before the next
    // request starts. Slow replies must not replace a newer query's results.
    _activeSearchToken += 1;
    setState(() {
      _isLoading = value.trim().isNotEmpty;
      _isResolvingStopDistances = false;
      _hasPartialStopResults = false;
      _error = null;
    });
    if (value.trim().isEmpty) {
      setState(() {
        _results = const <_SearchDisplayItem>[];
        _isLoading = false;
        _isResolvingStopDistances = false;
        _error = null;
      });
      return;
    }

    _debounce = Timer(const Duration(milliseconds: 280), () {
      unawaited(_search(value));
    });
  }

  int _providerPriority(AppController busController, BusProvider provider) {
    if (kIsWeb) {
      final webPreferredProvider = _webPreferredProvider;
      if (webPreferredProvider == null) {
        return 0;
      }
      if (provider == webPreferredProvider) {
        return 0;
      }
      return provider == BusProvider.inter ? 2 : 1;
    }
    final currentProvider = busController.settings.provider;
    if (provider == currentProvider) {
      return 0;
    }
    if (provider == BusProvider.inter) {
      return 1;
    }
    return 2;
  }

  List<RouteSummary> _sortRouteResults(
    Iterable<RouteSummary> routes,
    String query,
    AppController busController,
  ) {
    return sortRouteSummariesForQuery(
      routes,
      query: query,
      providerPriority: (provider) =>
          _providerPriority(busController, provider),
    );
  }

  List<StopRouteSearchResult> _sortStopResults(
    Iterable<StopRouteSearchResult> results,
    String query,
    AppController busController, {
    Map<String, int>? baseOrder,
  }) {
    final sorted = results.toList();
    sorted.sort(
      (left, right) => _compareStopResults(
        left,
        right,
        query: query,
        busController: busController,
        baseOrder: baseOrder,
      ),
    );
    return sorted;
  }

  int _compareStopResults(
    StopRouteSearchResult left,
    StopRouteSearchResult right, {
    required String query,
    required AppController busController,
    Map<String, int>? baseOrder,
  }) {
    final leftDistance = left.nearestDistanceMeters;
    final rightDistance = right.nearestDistanceMeters;
    if (leftDistance != null && rightDistance != null) {
      final distanceCompare = leftDistance.compareTo(rightDistance);
      if (distanceCompare != 0) {
        return distanceCompare;
      }
    } else if (leftDistance != null) {
      return -1;
    } else if (rightDistance != null) {
      return 1;
    }

    final leftMatchTier = _stopSearchMatchTier(
      _bestStopSearchName(left.matchedStop, query),
      query,
    );
    final rightMatchTier = _stopSearchMatchTier(
      _bestStopSearchName(right.matchedStop, query),
      query,
    );
    if (leftMatchTier != rightMatchTier) {
      return leftMatchTier.compareTo(rightMatchTier);
    }

    final leftGap = _stopSearchLengthGap(
      _bestStopSearchName(left.matchedStop, query),
      query,
    );
    final rightGap = _stopSearchLengthGap(
      _bestStopSearchName(right.matchedStop, query),
      query,
    );
    if (leftGap != rightGap) {
      return leftGap.compareTo(rightGap);
    }

    final leftProviderPriority = _providerPriority(
      busController,
      busProviderFromString(left.route.sourceProvider),
    );
    final rightProviderPriority = _providerPriority(
      busController,
      busProviderFromString(right.route.sourceProvider),
    );
    if (leftProviderPriority != rightProviderPriority) {
      return leftProviderPriority.compareTo(rightProviderPriority);
    }

    final routeNameCompare = left.route.routeName.compareTo(
      right.route.routeName,
    );
    if (routeNameCompare != 0) {
      return routeNameCompare;
    }

    final descriptionCompare = left.route.description.compareTo(
      right.route.description,
    );
    if (descriptionCompare != 0) {
      return descriptionCompare;
    }

    final leftIndex = baseOrder?[_stopResultKey(left)];
    final rightIndex = baseOrder?[_stopResultKey(right)];
    if (leftIndex != null && rightIndex != null && leftIndex != rightIndex) {
      return leftIndex.compareTo(rightIndex);
    }

    return left.route.routeId.compareTo(right.route.routeId);
  }

  int _stopSearchMatchTier(String stopName, String query) {
    final normalizedStopName = _normalizeSearchText(stopName);
    final normalizedQuery = _normalizeSearchText(query);
    if (normalizedQuery.isEmpty) {
      return 0;
    }
    if (normalizedStopName == normalizedQuery) {
      return 0;
    }
    if (normalizedStopName.startsWith(normalizedQuery)) {
      return 1;
    }
    if (normalizedStopName.contains(normalizedQuery)) {
      return 2;
    }
    return 3;
  }

  String _bestStopSearchName(StopInfo stop, String query) {
    final names = [
      stop.stopName,
      if (stop.stopNameEn?.isNotEmpty == true) stop.stopNameEn!,
    ];
    names.sort((left, right) {
      final tier = _stopSearchMatchTier(
        left,
        query,
      ).compareTo(_stopSearchMatchTier(right, query));
      return tier != 0
          ? tier
          : _stopSearchLengthGap(
              left,
              query,
            ).compareTo(_stopSearchLengthGap(right, query));
    });
    return names.first;
  }

  int _stopSearchLengthGap(String stopName, String query) {
    final normalizedStopName = _normalizeSearchText(stopName);
    final normalizedQuery = _normalizeSearchText(query);
    if (normalizedQuery.isEmpty) {
      return 0;
    }
    return (normalizedStopName.length - normalizedQuery.length).abs();
  }

  Future<void> _resolveWebPreferredProvider() async {
    final position = await _resolveSearchPosition();
    if (!mounted || position == null) {
      return;
    }

    final nextProvider = nearestBusProvider(
      latitude: position.latitude,
      longitude: position.longitude,
    );
    if (nextProvider == _webPreferredProvider) {
      return;
    }

    final busController = AppControllerScope.read(context);
    setState(() {
      _webPreferredProvider = nextProvider;
      if (_results.isNotEmpty && _controller.text.trim().isNotEmpty) {
        final query = _controller.text.trim();
        final routeResults = _results
            .where((item) => !item.isStopSearchResult)
            .map((item) => item.route)
            .toList();
        if (routeResults.length == _results.length) {
          _results = _sortRouteResults(
            routeResults,
            query,
            busController,
          ).map(_SearchDisplayItem.route).toList();
        }
      }
    });
  }

  Future<Position?> _resolveSearchPosition({bool useCached = false}) async {
    try {
      if (!await Geolocator.isLocationServiceEnabled() ||
          !await hasPassiveLocationAccess()) {
        _lastResolvedSearchPosition = null;
        return null;
      }
      if (useCached && _lastResolvedSearchPosition != null) {
        return _lastResolvedSearchPosition;
      }

      Position? lastKnown;
      try {
        lastKnown = await Geolocator.getLastKnownPosition();
      } catch (_) {
        lastKnown = null;
      }

      try {
        final currentPosition = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.medium,
            timeLimit: Duration(seconds: 5),
          ),
        );
        _lastResolvedSearchPosition = currentPosition;
        return currentPosition;
      } on PermissionDeniedException {
        _lastResolvedSearchPosition = null;
        return null;
      } catch (_) {
        _lastResolvedSearchPosition = lastKnown;
        return lastKnown;
      }
    } catch (_) {
      _lastResolvedSearchPosition = null;
      return null;
    }
  }

  bool _looksLikeRouteQuery(String query) {
    final normalized = query.trim().replaceAll(RegExp(r'\s+'), '');
    if (normalized.isEmpty) {
      return false;
    }

    if (RegExp(
          r'^[a-z0-9][a-z0-9\-/]*$',
          caseSensitive: false,
        ).hasMatch(normalized) &&
        RegExp(r'\d').hasMatch(normalized) &&
        normalized.length <= 10) {
      return true;
    }

    if (RegExp(r'\d').hasMatch(normalized) && normalized.length <= 12) {
      return true;
    }

    const prefixes = <String>[
      '紅',
      '藍',
      '綠',
      '棕',
      '橘',
      '黃',
      '紫',
      '小',
      '副',
      '幹',
      '跳蛙',
      '市民',
      '內科',
      '南軟',
      '通勤',
      '快捷',
      '快線',
      '先導',
    ];
    if (prefixes.any(normalized.startsWith) && normalized.length <= 12) {
      return true;
    }

    if (normalized.endsWith('幹線') ||
        normalized.contains('快線') ||
        normalized.contains('跳蛙')) {
      return true;
    }

    return false;
  }

  bool _hasStrongRouteMatch(String query, List<RouteSummary> routes) {
    final normalizedQuery = _normalizeSearchText(query);
    if (normalizedQuery.isEmpty) {
      return false;
    }

    for (final route in routes.take(6)) {
      final normalizedRouteName = _normalizeSearchText(
        route.searchableRouteName,
      );
      final normalizedRouteId = _normalizeSearchText(route.routeId);
      if (normalizedRouteName == normalizedQuery ||
          normalizedRouteId == normalizedQuery) {
        return true;
      }
      if (normalizedQuery.length >= 3 &&
          normalizedRouteName.startsWith(normalizedQuery) &&
          normalizedRouteName.length <= normalizedQuery.length + 2) {
        return true;
      }
    }

    return false;
  }

  String _normalizeSearchText(String value) {
    return value.trim().toLowerCase().replaceAll('臺', '台');
  }

  Future<void> _search(String query) async {
    final busController = AppControllerScope.read(context);
    final trimmedQuery = query.trim();
    if (trimmedQuery.isEmpty) {
      _onQueryChanged('');
      return;
    }
    final token = ++_activeSearchToken;
    final providerCount = busController.searchProviders.length;
    final localProviderCount = busController.searchProviders
        .where(
          (provider) =>
              provider.supportsLocalDatabase &&
              busController.isDatabaseReady(provider),
        )
        .length;
    final remoteProviderCount = providerCount - localProviderCount;
    final likelyStopSearch = !_looksLikeRouteQuery(trimmedQuery);

    setState(() {
      _isLoading = true;
      _isResolvingStopDistances = likelyStopSearch;
      _hasPartialStopResults = false;
      _error = null;
    });

    try {
      final routeResults = _sortRouteResults(
        await busController.searchRoutesAcrossSelected(trimmedQuery),
        trimmedQuery,
        busController,
      );

      if (!mounted || token != _activeSearchToken) {
        return;
      }

      final shouldTryStopSearch =
          (routeResults.isEmpty || !_looksLikeRouteQuery(trimmedQuery)) &&
          !_hasStrongRouteMatch(trimmedQuery, routeResults);

      if (shouldTryStopSearch) {
        List<StopRouteSearchResult> stopResults;
        try {
          stopResults = await _runProgressiveStopSearchFallback(
            trimmedQuery,
            token: token,
            busController: busController,
          );
        } catch (_) {
          if (routeResults.isEmpty) rethrow;
          if (!mounted || token != _activeSearchToken) return;
          stopResults = const [];
          _hasPartialStopResults = true;
        }

        if (!mounted || token != _activeSearchToken) {
          return;
        }

        if (stopResults.isNotEmpty) {
          // `_runProgressiveStopSearchFallback` owns the staged UI updates for
          // stop results, including nearest-stop resolution, so we must not
          // overwrite `_results` here with the older unresolved snapshot.
          unawaited(
            busController.analytics.logSearchExecuted(
              queryLength: trimmedQuery.length,
              resultsCount: stopResults.length,
              providerCount: providerCount,
              localProviderCount: localProviderCount,
              remoteProviderCount: remoteProviderCount,
            ),
          );
          return;
        }
      }

      setState(() {
        _results = routeResults.map(_SearchDisplayItem.route).toList();
        _isLoading = false;
        _isResolvingStopDistances = false;
      });

      unawaited(
        busController.analytics.logSearchExecuted(
          queryLength: trimmedQuery.length,
          resultsCount: routeResults.length,
          providerCount: providerCount,
          localProviderCount: localProviderCount,
          remoteProviderCount: remoteProviderCount,
        ),
      );
    } catch (error) {
      if (!mounted || token != _activeSearchToken) {
        return;
      }
      setState(() {
        _error = localizedFriendlyError(AppLocalizations.of(context), error);
        _isResolvingStopDistances = false;
      });
      unawaited(
        busController.analytics.logSearchFailed(
          queryLength: trimmedQuery.length,
          providerCount: providerCount,
        ),
      );
    } finally {
      if (mounted && token == _activeSearchToken && _isLoading) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Future<List<StopRouteSearchResult>> _runProgressiveStopSearchFallback(
    String query, {
    required int token,
    required AppController busController,
  }) async {
    final searchProviders = busController.searchProviders;
    if (!kIsWeb) {
      await Future.wait(
        searchProviders.map((provider) async {
          try {
            await busController.ensureProviderDatabaseState(provider);
          } catch (_) {
            // An unreadable local database can still use the remote search.
          }
        }),
      );
    }
    if (!mounted || token != _activeSearchToken) return const [];
    final providers = searchProviders
        .where(busController.isDatabaseReady)
        .toList();
    final remoteProviders = searchProviders
        .where((provider) => !busController.isDatabaseReady(provider))
        .toList();
    if (providers.isEmpty && remoteProviders.isEmpty) {
      if (mounted && token == _activeSearchToken) {
        setState(() {
          _isResolvingStopDistances = false;
        });
      }
      return const <StopRouteSearchResult>[];
    }

    final positionFuture = providers.isEmpty
        ? Future<Position?>.value(null)
        : _resolveSearchPosition();
    final collectedResults = <StopRouteSearchResult>[];
    final baseOrder = <String, int>{};
    var nextBaseOrder = 0;
    Object? firstError;

    if (mounted && token == _activeSearchToken) {
      setState(() {
        _isLoading = false;
        _isResolvingStopDistances = true;
        _results = const <_SearchDisplayItem>[];
      });
    }

    final pendingBatches = <int, Future<_StopSearchBatch>>{
      for (var index = 0; index < providers.length; index += 1)
        index: busController
            .searchRoutesByStop(query, provider: providers[index])
            .then(
              (results) =>
                  _StopSearchBatch(providerIndex: index, results: results),
              onError: (Object error) => _StopSearchBatch(
                providerIndex: index,
                results: const [],
                error: error,
              ),
            ),
      if (remoteProviders.isNotEmpty)
        providers.length: busController
            .searchRoutesByStopFromApi(
              query,
              providers: kIsWeb ? null : remoteProviders,
            )
            .then(
              (results) => _StopSearchBatch(
                providerIndex: providers.length,
                results: results,
              ),
              onError: (Object error) => _StopSearchBatch(
                providerIndex: providers.length,
                results: const [],
                error: error,
              ),
            ),
    };

    while (pendingBatches.isNotEmpty) {
      final batch = await Future.any(pendingBatches.values);
      pendingBatches.remove(batch.providerIndex);
      if (!mounted || token != _activeSearchToken) {
        return const <StopRouteSearchResult>[];
      }
      if (batch.error != null) {
        firstError ??= batch.error;
        setState(() => _hasPartialStopResults = true);
        continue;
      }

      final sortedProviderResults = _sortStopResults(
        batch.results,
        query,
        busController,
      );
      var didAppend = false;
      for (final result in sortedProviderResults) {
        final resultKey = _stopResultKey(result);
        if (baseOrder.containsKey(resultKey)) {
          continue;
        }
        baseOrder[resultKey] = nextBaseOrder;
        nextBaseOrder += 1;
        collectedResults.add(result);
        didAppend = true;
      }

      if (!didAppend) {
        continue;
      }
      setState(() {
        _results = _sortStopResults(
          collectedResults,
          query,
          busController,
          baseOrder: baseOrder,
        ).map(_SearchDisplayItem.stop).toList();
      });
    }

    if (collectedResults.isEmpty) {
      if (firstError != null) throw firstError;
      if (mounted && token == _activeSearchToken) {
        setState(() {
          _isResolvingStopDistances = false;
        });
      }
      return const <StopRouteSearchResult>[];
    }

    final position = await positionFuture;
    if (!mounted || token != _activeSearchToken) {
      return collectedResults;
    }

    if (position == null) {
      setState(() {
        _isResolvingStopDistances = false;
      });
      return _sortStopResults(
        collectedResults,
        query,
        busController,
        baseOrder: baseOrder,
      );
    }

    return _progressivelyResolveStopSearchResults(
      collectedResults,
      query: query,
      position: position,
      token: token,
      busController: busController,
    );
  }

  Future<List<StopRouteSearchResult>> _progressivelyResolveStopSearchResults(
    List<StopRouteSearchResult> initialResults, {
    required String query,
    required Position position,
    required int token,
    required AppController busController,
  }) async {
    final workingResults = List<StopRouteSearchResult>.of(initialResults);
    final baseOrder = <String, int>{
      for (var index = 0; index < initialResults.length; index += 1)
        _stopResultKey(initialResults[index]): index,
    };
    final routeStopsCache = <String, Future<List<StopInfo>>>{};

    try {
      for (final result in initialResults) {
        if (!mounted || token != _activeSearchToken) {
          return workingResults;
        }
        // Remote search is a compact lookup. Fetching every matching route's
        // full stop list here would turn one query into dozens of API calls.
        // Resolve a remote route's boarding stop only when the rider selects it.
        if (!busController.isDatabaseReady(
          busProviderFromString(result.route.sourceProvider),
        )) {
          continue;
        }

        final resolvedResult = await _resolveNearestStopSearchResult(
          result,
          position: position,
          busController: busController,
          routeStopsCache: routeStopsCache,
        );
        if (!mounted || token != _activeSearchToken) {
          return workingResults;
        }

        final resultKey = _stopResultKey(result);
        final workingIndex = workingResults.indexWhere(
          (item) => _stopResultKey(item) == resultKey,
        );
        if (workingIndex < 0) {
          continue;
        }

        workingResults[workingIndex] = resolvedResult;
        final sortedResults = _sortStopResults(
          workingResults,
          query,
          busController,
          baseOrder: baseOrder,
        );
        setState(() {
          _results = sortedResults.map(_SearchDisplayItem.stop).toList();
        });
      }
    } finally {
      if (mounted && token == _activeSearchToken) {
        setState(() {
          _isResolvingStopDistances = false;
        });
      }
    }

    return _sortStopResults(
      workingResults,
      query,
      busController,
      baseOrder: baseOrder,
    );
  }

  Future<StopRouteSearchResult> _resolveNearestStopSearchResult(
    StopRouteSearchResult result, {
    required Position position,
    required AppController busController,
    required Map<String, Future<List<StopInfo>>> routeStopsCache,
  }) async {
    final route = result.route;
    final provider = busProviderFromString(route.sourceProvider);
    final cacheKey = '${provider.name}:${route.routeId}';

    try {
      final routeStopsFuture = routeStopsCache.putIfAbsent(cacheKey, () {
        return busController.getStopsByRoute(
          route.routeKey,
          provider: provider,
          routeIdHint: route.routeId,
        );
      });

      final pathStops = (await routeStopsFuture)
          .where((stop) => stop.pathId == result.matchedStop.pathId)
          .toList();
      if (pathStops.isEmpty) {
        return result;
      }

      StopInfo? nearestStop;
      double? nearestDistanceMeters;
      for (final stop in pathStops) {
        final distanceMeters = Geolocator.distanceBetween(
          position.latitude,
          position.longitude,
          stop.lat,
          stop.lon,
        );
        if (nearestDistanceMeters == null ||
            distanceMeters < nearestDistanceMeters) {
          nearestStop = stop;
          nearestDistanceMeters = distanceMeters;
        }
      }

      if (nearestStop == null || nearestDistanceMeters == null) {
        return result;
      }

      return result.copyWith(
        nearestStop: nearestStop,
        nearestDistanceMeters: nearestDistanceMeters,
      );
    } catch (_) {
      return result;
    }
  }

  String _stopResultKey(StopRouteSearchResult result) {
    return [
      result.route.sourceProvider,
      result.route.routeId,
      result.matchedStop.pathId,
      result.matchedStop.stopId,
    ].join(':');
  }

  Future<_ResolvedStopSearchLaunch> _resolveStopSearchLaunch(
    StopRouteSearchResult stopSearch,
    AppController busController,
  ) async {
    final enableAutoDestination =
        busController.settings.enableRouteBackgroundMonitor;
    final fallbackInitialStop =
        stopSearch.nearestStop ?? stopSearch.matchedStop;
    final fallbackSuppressAutoDestination =
        enableAutoDestination &&
        _isSamePhysicalStop(fallbackInitialStop, stopSearch.matchedStop);
    final fallback = _ResolvedStopSearchLaunch(
      pathId: stopSearch.matchedStop.pathId,
      stopId: fallbackInitialStop.stopId,
      destinationPathId:
          enableAutoDestination && !fallbackSuppressAutoDestination
          ? stopSearch.matchedStop.pathId
          : null,
      destinationStopId:
          enableAutoDestination && !fallbackSuppressAutoDestination
          ? stopSearch.matchedStop.stopId
          : null,
      suppressAutoDestinationSelection: fallbackSuppressAutoDestination,
    );

    final position = await _resolveSearchPosition(useCached: true);
    if (position == null) {
      return fallback;
    }

    final provider = busProviderFromString(stopSearch.route.sourceProvider);
    final List<StopInfo> routeStops;
    try {
      routeStops = await busController.getStopsByRoute(
        stopSearch.route.routeKey,
        provider: provider,
        routeIdHint: stopSearch.route.routeId,
      );
    } catch (_) {
      return fallback;
    }
    if (routeStops.isEmpty) {
      return fallback;
    }

    final normalizedTargetStopName = _normalizeSearchText(
      stopSearch.matchedStop.stopName,
    );
    final stopsByPath = <int, List<StopInfo>>{};
    for (final stop in routeStops) {
      stopsByPath.putIfAbsent(stop.pathId, () => <StopInfo>[]).add(stop);
    }

    final candidates = <_StopSearchPathCandidate>[];
    for (final entry in stopsByPath.entries) {
      final pathStops = List<StopInfo>.of(entry.value)
        ..sort((left, right) => left.sequence.compareTo(right.sequence));
      final nearestStop = _nearestStopForPath(pathStops, position);
      if (nearestStop == null) {
        continue;
      }
      final nearestDistanceMeters = Geolocator.distanceBetween(
        position.latitude,
        position.longitude,
        nearestStop.lat,
        nearestStop.lon,
      );
      final destinationStops = pathStops
          .where(
            (stop) =>
                _normalizeSearchText(stop.stopName) == normalizedTargetStopName,
          )
          .toList();
      for (final destinationStop in destinationStops) {
        candidates.add(
          _StopSearchPathCandidate(
            pathId: entry.key,
            nearestStop: nearestStop,
            destinationStop: destinationStop,
            nearestDistanceMeters: nearestDistanceMeters,
            sequenceGap: destinationStop.sequence - nearestStop.sequence,
            samePhysicalStop: _isSamePhysicalStop(nearestStop, destinationStop),
          ),
        );
      }
    }

    if (candidates.isEmpty) {
      return fallback;
    }

    final forwardCandidates = candidates
        .where((candidate) => candidate.sequenceGap > 0)
        .toList();
    if (forwardCandidates.isEmpty) {
      return _ResolvedStopSearchLaunch(
        pathId: fallback.pathId,
        stopId: fallback.stopId,
        destinationPathId: null,
        destinationStopId: null,
        suppressAutoDestinationSelection: enableAutoDestination,
      );
    }

    forwardCandidates.sort((left, right) {
      if (left.samePhysicalStop != right.samePhysicalStop) {
        return left.samePhysicalStop ? 1 : -1;
      }
      final distanceCompare = left.nearestDistanceMeters.compareTo(
        right.nearestDistanceMeters,
      );
      if (distanceCompare != 0) {
        return distanceCompare;
      }
      if (left.pathId == stopSearch.matchedStop.pathId &&
          right.pathId != stopSearch.matchedStop.pathId) {
        return -1;
      }
      if (right.pathId == stopSearch.matchedStop.pathId &&
          left.pathId != stopSearch.matchedStop.pathId) {
        return 1;
      }
      return left.sequenceGap.compareTo(right.sequenceGap);
    });

    final bestCandidate = forwardCandidates.first;
    final suppressAutoDestination =
        enableAutoDestination && bestCandidate.samePhysicalStop;
    return _ResolvedStopSearchLaunch(
      pathId: bestCandidate.pathId,
      stopId: bestCandidate.nearestStop.stopId,
      destinationPathId: enableAutoDestination && !suppressAutoDestination
          ? bestCandidate.destinationStop.pathId
          : null,
      destinationStopId: enableAutoDestination && !suppressAutoDestination
          ? bestCandidate.destinationStop.stopId
          : null,
      suppressAutoDestinationSelection: suppressAutoDestination,
    );
  }

  StopInfo? _nearestStopForPath(List<StopInfo> pathStops, Position position) {
    StopInfo? nearestStop;
    double? nearestDistanceMeters;
    for (final stop in pathStops) {
      if (stop.lat == 0 || stop.lon == 0) {
        continue;
      }
      final distanceMeters = Geolocator.distanceBetween(
        position.latitude,
        position.longitude,
        stop.lat,
        stop.lon,
      );
      if (nearestDistanceMeters == null ||
          distanceMeters < nearestDistanceMeters) {
        nearestStop = stop;
        nearestDistanceMeters = distanceMeters;
      }
    }
    return nearestStop;
  }

  bool _isSamePhysicalStop(StopInfo left, StopInfo right) {
    final normalizedLeft = _normalizeSearchText(left.stopName);
    final normalizedRight = _normalizeSearchText(right.stopName);
    if (normalizedLeft.isNotEmpty && normalizedLeft == normalizedRight) {
      return true;
    }
    if (left.lat == 0 || left.lon == 0 || right.lat == 0 || right.lon == 0) {
      return false;
    }
    final distanceMeters = Geolocator.distanceBetween(
      left.lat,
      left.lon,
      right.lat,
      right.lon,
    );
    return distanceMeters <= 80;
  }

  String _subtitleForResult(
    _SearchDisplayItem item,
    String locale,
    AppLocalizations l10n,
  ) {
    final route = item.route;
    final providerLabel = busProviderFromString(route.sourceProvider).label;
    final hasPathName =
        route.description.trim().isNotEmpty ||
        (route.pathNameEn?.trim().isNotEmpty ?? false);
    final routeMeta = !hasPathName
        ? providerLabel
        : '$providerLabel | ${routeDirectionLabelForLocale(route: route, pathId: route.rtrip, locale: locale)}';
    final stopSearch = item.stopSearch;
    if (stopSearch == null) {
      return routeMeta;
    }

    final details = <String>[routeMeta];
    final nearestStop = stopSearch.nearestStop;
    final nearestDistanceMeters = stopSearch.nearestDistanceMeters;
    if (nearestStop != null && nearestDistanceMeters != null) {
      details.add(
        l10n.searchNearestStop(
          nearestStop.transitName.displayForLocale(locale),
          formatDistance(nearestDistanceMeters),
        ),
      );
    }

    return details.join('\n');
  }

  Future<void> _openRoute({
    required BusProvider provider,
    required int routeKey,
    required String routeName,
    String? routeIdHint,
    int? initialPathId,
    int? initialStopId,
    int? initialDestinationPathId,
    int? initialDestinationStopId,
    bool suppressAutoDestinationSelection = false,
    RouteSummary? route,
    bool saveHistory = false,
    SearchHistoryEntry? reopenedEntry,
    String source = 'search_result',
  }) async {
    unawaited(AppHaptics.selectionClick());
    final busController = AppControllerScope.read(context);
    final initialTopologyFuture = busController
        .getRouteTopology(
          routeKey,
          provider: provider,
          routeIdHint: routeIdHint,
          routeNameHint: routeName,
        )
        .then<RouteDetailData?>((detail) => detail)
        .catchError((_) => null);
    final normalizedRouteId = routeIdHint?.trim() ?? '';
    final initialAlertsFuture = normalizedRouteId.isEmpty
        ? null
        : busController
              .getRouteAlerts(normalizedRouteId)
              .catchError((_) => const <RouteAlert>[]);
    final initialCancelledDeparturesFuture = provider != BusProvider.txg
        ? null
        : busController.repository
              .fetchTaichungCancelledDepartures(
                routeId: normalizedRouteId,
                routeName: routeName,
                date: DateTime.now(),
              )
              .catchError((_) => const <CancelledDeparture>[]);
    // Keep navigation independent of the topology and history writes. Only
    // an explicit stop confirmation needs to await the exact opened entry.
    final historyEntry = () async {
      if (saveHistory && route != null) {
        String? pathName;
        String? boardingStopName;
        String? destinationStopName;
        if (initialPathId != null ||
            initialStopId != null ||
            initialDestinationStopId != null) {
          final topology = await initialTopologyFuture;
          for (final path in topology?.paths ?? const <PathInfo>[]) {
            if (path.pathId == initialPathId) {
              pathName = path.name;
              break;
            }
          }
          final boardingStops = topology?.stopsByPath[initialPathId];
          for (final stop in boardingStops ?? const <StopInfo>[]) {
            if (stop.stopId == initialStopId) {
              boardingStopName = stop.stopName;
              break;
            }
          }
          final destinationStops =
              topology?.stopsByPath[initialDestinationPathId ?? initialPathId];
          for (final stop in destinationStops ?? const <StopInfo>[]) {
            if (stop.stopId == initialDestinationStopId) {
              destinationStopName = stop.stopName;
              break;
            }
          }
        }
        return busController.addHistoryEntry(
          route,
          provider: provider,
          pathId: initialPathId,
          pathName: pathName,
          boardingStopId: initialStopId,
          boardingStopName: boardingStopName,
          destinationPathId: initialDestinationPathId,
          destinationStopId: initialDestinationStopId,
          destinationStopName: destinationStopName,
        );
      }
      return reopenedEntry;
    }();
    unawaited(() async {
      await historyEntry;
      final autoFavorited = await busController.recordRouteSelection(
        provider: provider,
        routeKey: routeKey,
        routeName: routeName,
        source: source,
        pathId: initialPathId,
        stopId: initialStopId,
      );
      if (mounted && autoFavorited != null) {
        showAutoFavoritedSnackBar(context, busController, autoFavorited);
      }
    }());
    await openRouteDetailPage(
      context,
      routeKey: routeKey,
      provider: provider,
      routeIdHint: routeIdHint,
      routeNameHint: routeName,
      initialPathId: initialPathId,
      initialStopId: initialStopId,
      initialDestinationPathId: initialDestinationPathId,
      initialDestinationStopId: initialDestinationStopId,
      initialTopologyFuture: initialTopologyFuture,
      initialAlertsFuture: initialAlertsFuture,
      initialCancelledDeparturesFuture: initialCancelledDeparturesFuture,
      suppressAutoDestinationSelection: suppressAutoDestinationSelection,
      updateSearchHistoryOnDestinationChange: true,
      searchHistoryEntry: historyEntry,
    );
  }

  Widget _buildRouteResultCard(
    _SearchDisplayItem item,
    AppController busController,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(child: _buildRouteResultTile(item, busController)),
    );
  }

  Widget _buildRouteResultTile(
    _SearchDisplayItem item,
    AppController busController,
  ) {
    final locale = Localizations.localeOf(context).toLanguageTag();
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final routeName = item.route.transitName.displayForLocale(locale);
    final matchedStop = item.stopSearch?.matchedStop;
    return ListTile(
      leading: RouteNameBadge(name: item.route.routeName),
      title: matchedStop != null
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TransitStationName(
                  name: matchedStop.transitName,
                  primaryStyle: theme.textTheme.titleMedium,
                ),
                Text(
                  '($routeName)',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            )
          : Text(routeName, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        _subtitleForResult(item, locale, l10n),
        maxLines: item.isStopSearchResult ? 4 : 2,
        overflow: TextOverflow.ellipsis,
      ),
      onTap: () async {
        final route = item.route;
        final stopSearch = item.stopSearch;
        final routeProvider = busProviderFromString(route.sourceProvider);
        final resolvedStopSearchLaunch = stopSearch == null
            ? null
            : await _resolveStopSearchLaunch(stopSearch, busController);
        if (!mounted) return;
        await _openRoute(
          provider: routeProvider,
          routeKey: route.routeKey,
          routeName: route.routeName,
          routeIdHint: route.routeId,
          initialPathId:
              resolvedStopSearchLaunch?.pathId ??
              stopSearch?.matchedStop.pathId ??
              route.rtrip,
          initialStopId: resolvedStopSearchLaunch?.stopId,
          initialDestinationPathId: resolvedStopSearchLaunch?.destinationPathId,
          initialDestinationStopId: resolvedStopSearchLaunch?.destinationStopId,
          suppressAutoDestinationSelection:
              resolvedStopSearchLaunch?.suppressAutoDestinationSelection ??
              false,
          route: route,
          saveHistory: true,
          source: stopSearch == null ? 'search_result' : 'search_stop_result',
        );
      },
    );
  }

  // AppBar is a PreferredSizeWidget. Reserve the actual line height after
  // accounting for the buttons rather than forcing the title onto one line.
  double _titleHeight(BuildContext context, String title, bool hasAction) {
    final leading = ModalRoute.of(context)?.impliesAppBarDismissal ?? false;
    final width =
        MediaQuery.sizeOf(context).width -
        MediaQuery.paddingOf(context).horizontal -
        (leading ? kToolbarHeight : 0) -
        (hasAction ? kMinInteractiveDimension : 0) -
        2 * NavigationToolbar.kMiddleSpacing;
    final theme = Theme.of(context);
    final painter = TextPainter(
      text: TextSpan(
        text: title,
        style: theme.appBarTheme.titleTextStyle ?? theme.textTheme.titleLarge,
      ),
      textDirection: Directionality.of(context),
      locale: Localizations.localeOf(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout(maxWidth: width.clamp(1.0, double.infinity));
    final height = painter.height;
    painter.dispose();
    return height < kToolbarHeight ? kToolbarHeight : height;
  }

  @override
  Widget build(BuildContext context) {
    final busController = AppControllerScope.of(context);
    final l10n = AppLocalizations.of(context);
    final canSearchPlate = busController.settings.featureEnabled(
      AppFeature.plateSearch,
    );
    final hasSearchBackgroundImage = hasBackgroundImageForPage(
      busController.settings,
      pageKey: 'search',
    );
    final resultState = _controller.text.trim().isEmpty
        ? 'history'
        : _isLoading
        ? 'loading'
        : _error != null
        ? 'error'
        : _results.isEmpty
        ? 'empty'
        : 'results';

    return BackgroundImageWrapper(
      pageKey: 'search',
      child: Scaffold(
        backgroundColor: hasSearchBackgroundImage ? Colors.transparent : null,
        appBar: AppBar(
          toolbarHeight: _titleHeight(
            context,
            l10n.searchTitle,
            canSearchPlate,
          ),
          title: Text(
            l10n.searchTitle,
            softWrap: true,
            overflow: TextOverflow.visible,
          ),
          actions: [
            if (canSearchPlate)
              IconButton(
                key: const ValueKey('search-open-plate-search'),
                tooltip: l10n.plateSearchTitle,
                icon: const Icon(Icons.pin_outlined),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    settings: const RouteSettings(name: 'plate_search'),
                    builder: (_) => const PlateSearchScreen(),
                  ),
                ),
              ),
          ],
        ),
        body: LayoutBuilder(
          builder: (context, bounds) => Column(
            children: [
              Expanded(
                child: _SearchPanel(
                  header: _buildSearchHeader(l10n),
                  results: AppContentTransition(
                    state: resultState,
                    child: resultState == 'results'
                        ? ListView.builder(
                            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                            itemCount: _results.length,
                            itemBuilder: (context, index) => Column(
                              children: [
                                _buildRouteResultCard(
                                  _results[index],
                                  busController,
                                ),
                                if (index == _results.length - 1)
                                  const AdBannerWidget(
                                    minimumDensity: 3,
                                    isInline: true,
                                  ),
                              ],
                            ),
                          )
                        : ListView(
                            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                            children: [
                              if (resultState == 'history' &&
                                  !busController.routeHistoryReady)
                                const Center(child: CircularProgressIndicator())
                              else if (resultState == 'history')
                                _HistorySection(
                                  history: busController.history,
                                  onClear: busController.clearHistory,
                                  onSelect: (entry) {
                                    unawaited(
                                      _openRoute(
                                        provider: entry.provider,
                                        routeKey: entry.routeKey,
                                        routeName: entry.routeName,
                                        routeIdHint: entry.routeId,
                                        initialPathId: entry.pathId,
                                        initialStopId: entry.boardingStopId,
                                        initialDestinationPathId:
                                            entry.destinationPathId,
                                        initialDestinationStopId:
                                            entry.destinationStopId,
                                        source: 'search_history',
                                        reopenedEntry: entry,
                                      ),
                                    );
                                  },
                                )
                              else if (_isLoading)
                                const Padding(
                                  padding: EdgeInsets.symmetric(vertical: 40),
                                  child: Center(
                                    child: CircularProgressIndicator(),
                                  ),
                                )
                              else if (_error != null)
                                CatStateCard(
                                  mood: CatStateMood.cry,
                                  title: l10n.searchErrorTitle,
                                  message: _error,
                                  actionLabel: l10n.commonRetry,
                                  onAction: () =>
                                      unawaited(_search(_controller.text)),
                                )
                              else if (_isResolvingStopDistances &&
                                  _results.isEmpty)
                                CatStateCard(
                                  mood: CatStateMood.laugh,
                                  title: l10n.searchResolvingTitle,
                                  message: l10n.searchResolvingMessage,
                                )
                              else if (_results.isEmpty)
                                CatStateCard(
                                  mood: CatStateMood.sad,
                                  title: l10n.searchEmptyTitle,
                                  message: l10n.searchEmptyMessage,
                                ),
                              if (resultState == 'history' &&
                                  busController.history.isNotEmpty)
                                const AdBannerWidget(
                                  minimumDensity: 3,
                                  isInline: true,
                                ),
                            ],
                          ),
                  ),
                ),
              ),
              _buildKeypad(bounds.maxHeight),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSearchHeader(AppLocalizations l10n) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
          child: TextField(
            controller: _controller,
            focusNode: _searchFocusNode,
            onChanged: _onQueryChanged,
            onTap: _onSearchFieldTap,
            readOnly: _supportsRouteKeypad && !_isUsingNativeKeyboard,
            showCursor: true,
            textInputAction: TextInputAction.search,
            onSubmitted: _submitNativeSearch,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search_rounded),
              hintText: l10n.searchHint,
              hintMaxLines: 6,
              maintainHintSize: false,
              suffixIcon: _buildSearchSuffix(),
            ),
          ),
        ),
        if (_hasPartialStopResults && _results.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                Expanded(child: Text(l10n.searchPartialResults)),
                TextButton(
                  onPressed: _isLoading
                      ? null
                      : () => unawaited(_search(_controller.text)),
                  child: Text(l10n.commonRetry),
                ),
              ],
            ),
          ),
        if (_isResolvingStopDistances) ...[
          const LinearProgressIndicator(),
          const SizedBox(height: 12),
        ],
      ],
    );
  }

  Widget _buildKeypad(double availableHeight) {
    final visible =
        _supportsRouteKeypad &&
        _isRouteKeypadVisible &&
        !_isUsingNativeKeyboard;
    // Leave space for results even on short displays. Keep full-size buttons
    // and their positions stable when a wrapped hint is replaced by text.
    // Allow for the field, one result, their padding and text scaling.
    // At short heights divide space equally so neither pane disappears.
    final searchSpace = (96 + 4 * MediaQuery.textScalerOf(context).scale(16))
        .clamp(0.0, availableHeight / 2);
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: availableHeight - searchSpace),
      child: AnimatedSize(
        duration: AppMotion.duration(context),
        curve: AppMotion.curve,
        alignment: Alignment.bottomCenter,
        child: visible
            ? Scrollbar(
                controller: _keypadScroll,
                thumbVisibility: true,
                child: SingleChildScrollView(
                  controller: _keypadScroll,
                  child: RouteSearchKeypad(
                    controller: _controller,
                    onChanged: _onQueryChanged,
                    onRequestTextInput: _requestNativeKeyboard,
                    onCollapse: _collapseRouteKeypad,
                    availableRouteNames: _availableRouteNames,
                  ),
                ),
              )
            : const SizedBox.shrink(),
      ),
    );
  }
}

class _SearchPanel extends StatelessWidget {
  const _SearchPanel({required this.header, required this.results});
  final Widget header;
  final Widget results;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 680),
      child: LayoutBuilder(
        builder: (context, bounds) {
          // Measure after the keyboard's current animation frame. Preserve a
          // tappable result if the search hint or retry message wraps.
          final reserve = (bounds.maxHeight * .45).clamp(0.0, 112.0);
          return Column(
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: bounds.maxHeight - reserve,
                ),
                child: SingleChildScrollView(primary: false, child: header),
              ),
              Expanded(child: results),
            ],
          );
        },
      ),
    );
  }
}

class _SearchDisplayItem {
  const _SearchDisplayItem.route(this.route) : stopSearch = null;

  _SearchDisplayItem.stop(StopRouteSearchResult result)
    : route = result.route,
      stopSearch = result;

  final RouteSummary route;
  final StopRouteSearchResult? stopSearch;

  bool get isStopSearchResult => stopSearch != null;
}

class _StopSearchBatch {
  const _StopSearchBatch({
    required this.providerIndex,
    required this.results,
    this.error,
  });

  final Object? error;

  final int providerIndex;
  final List<StopRouteSearchResult> results;
}

class _ResolvedStopSearchLaunch {
  const _ResolvedStopSearchLaunch({
    required this.pathId,
    required this.stopId,
    required this.destinationPathId,
    required this.destinationStopId,
    required this.suppressAutoDestinationSelection,
  });

  final int pathId;
  final int? stopId;
  final int? destinationPathId;
  final int? destinationStopId;
  final bool suppressAutoDestinationSelection;
}

class _StopSearchPathCandidate {
  const _StopSearchPathCandidate({
    required this.pathId,
    required this.nearestStop,
    required this.destinationStop,
    required this.nearestDistanceMeters,
    required this.sequenceGap,
    required this.samePhysicalStop,
  });

  final int pathId;
  final StopInfo nearestStop;
  final StopInfo destinationStop;
  final double nearestDistanceMeters;
  final int sequenceGap;
  final bool samePhysicalStop;
}

class _HistorySection extends StatelessWidget {
  const _HistorySection({
    required this.history,
    required this.onClear,
    required this.onSelect,
  });

  final List<SearchHistoryEntry> history;
  final Future<void> Function() onClear;
  final ValueChanged<SearchHistoryEntry> onSelect;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    if (history.isEmpty) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(l10n.searchHistoryEmpty),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              l10n.searchRecentTitle,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const Spacer(),
            TextButton(
              onPressed: () async {
                await onClear();
              },
              child: Text(l10n.commonClear),
            ),
          ],
        ),
        const SizedBox(height: 8),
        ...history.map(
          (entry) => Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Card(
              child: ListTile(
                leading: const Icon(Icons.history_rounded),
                title: Text(entry.routeName),
                subtitle: Text(
                  [
                    entry.provider.label,
                    routeDirectionLabel(
                      pathName: entry.pathName,
                      pathId: entry.pathId,
                      routeName: entry.routeName,
                    ),
                  ].where((part) => part.isNotEmpty).join(' | '),
                ),
                onTap: () => onSelect(entry),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
