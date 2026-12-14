import 'dart:async';

import 'package:flutter/material.dart';

import '../app/bus_app.dart';
import '../core/models.dart';
import '../core/route_search_ranking.dart';
import '../l10n/app_localizations.dart';
import '../l10n/localized_labels.dart';
import 'feature_route.dart';
import 'route_name_badge.dart';

class BusPkRouteTarget {
  const BusPkRouteTarget({
    required this.provider,
    required this.routeKey,
    required this.routeName,
    this.routeId,
    this.description,
  });

  factory BusPkRouteTarget.fromSummary(RouteSummary route) {
    return BusPkRouteTarget(
      provider: busProviderFromString(route.sourceProvider),
      routeKey: route.routeKey,
      routeId: route.routeId.trim().isEmpty ? null : route.routeId.trim(),
      routeName: route.routeName,
      description: route.description.trim().isEmpty
          ? null
          : route.description.trim(),
    );
  }

  factory BusPkRouteTarget.fromFavoriteRoute(FavoriteRoute route) {
    return BusPkRouteTarget(
      provider: route.provider,
      routeKey: route.routeKey,
      routeId: route.routeId.trim().isEmpty ? null : route.routeId.trim(),
      routeName: route.routeName,
      description: route.routeDescription,
    );
  }

  factory BusPkRouteTarget.fromHistory(SearchHistoryEntry entry) {
    return BusPkRouteTarget(
      provider: entry.provider,
      routeKey: entry.routeKey,
      routeId: entry.routeId,
      routeName: entry.routeName,
      description: entry.departurePathName,
    );
  }

  final BusProvider provider;
  final int routeKey;
  final String? routeId;
  final String routeName;
  final String? description;

  String get identityKey {
    final normalizedId = routeId?.trim() ?? '';
    if (normalizedId.isNotEmpty) {
      return '${provider.name}:id:$normalizedId';
    }
    return '${provider.name}:key:$routeKey';
  }

  bool matches(BusPkRouteTarget? other) {
    if (other == null) {
      return false;
    }
    if (provider != other.provider) {
      return false;
    }
    final idA = routeId?.trim() ?? '';
    final idB = other.routeId?.trim() ?? '';
    if (idA.isNotEmpty && idB.isNotEmpty) {
      return idA == idB;
    }
    return routeKey == other.routeKey;
  }
}

Future<BusPkRouteTarget?> showBusPkRoutePickerSheet(
  BuildContext context, {
  BusPkRouteTarget? excludeRoute,
}) {
  if (!AppControllerScope.read(
    context,
  ).settings.featureEnabled(AppFeature.busPk)) {
    return Future.value();
  }
  return showModalBottomSheet<BusPkRouteTarget>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => FeatureRoute(
      feature: AppFeature.busPk,
      child: _BusPkRoutePickerSheet(excludeRoute: excludeRoute),
    ),
  );
}

class _BusPkRoutePickerSheet extends StatefulWidget {
  const _BusPkRoutePickerSheet({this.excludeRoute});

  final BusPkRouteTarget? excludeRoute;

  @override
  State<_BusPkRoutePickerSheet> createState() => _BusPkRoutePickerSheetState();
}

class _BusPkRoutePickerSheetState extends State<_BusPkRoutePickerSheet> {
  final TextEditingController _searchController = TextEditingController();
  Timer? _debounce;
  bool _isSearching = false;
  String? _error;
  List<RouteSummary> _searchResults = const <RouteSummary>[];
  int _searchToken = 0;

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    _searchToken += 1;
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      setState(() {
        _isSearching = false;
        _error = null;
        _searchResults = const <RouteSummary>[];
      });
      return;
    }

    setState(() {
      _isSearching = true;
      _error = null;
    });

    _debounce = Timer(const Duration(milliseconds: 220), () {
      unawaited(_runSearch(trimmed));
    });
  }

  Future<void> _runSearch(String query) async {
    final token = ++_searchToken;
    final controller = AppControllerScope.read(context);
    try {
      final raw = await controller.searchRoutesAcrossSelected(query);
      if (!mounted || token != _searchToken) {
        return;
      }
      final currentProvider = controller.settings.provider;
      final sorted = sortRouteSummariesForQuery(
        raw,
        query: query,
        providerPriority: (provider) {
          if (provider == currentProvider) return 0;
          if (provider == BusProvider.inter) return 1;
          return 2;
        },
      );
      final filtered = sorted
          .where(
            (route) => !BusPkRouteTarget.fromSummary(
              route,
            ).matches(widget.excludeRoute),
          )
          .toList(growable: false);
      setState(() {
        _searchResults = filtered;
        _isSearching = false;
        _error = null;
      });
    } catch (error) {
      if (!mounted || token != _searchToken) {
        return;
      }
      setState(() {
        _isSearching = false;
        _error = localizedFriendlyError(AppLocalizations.of(context), error);
      });
    }
  }

  List<BusPkRouteTarget> _collectFavoriteRoutes() {
    final controller = AppControllerScope.of(context);
    final seen = <String>{};
    final items = <BusPkRouteTarget>[];
    for (final group in controller.favoriteGroups.values) {
      for (final item in group) {
        if (item is! FavoriteRoute) {
          continue;
        }
        final target = BusPkRouteTarget.fromFavoriteRoute(item);
        if (target.matches(widget.excludeRoute)) {
          continue;
        }
        if (seen.add(target.identityKey)) {
          items.add(target);
        }
      }
    }
    return items;
  }

  List<BusPkRouteTarget> _collectRecentRoutes(Set<String> alreadyListedKeys) {
    final controller = AppControllerScope.of(context);
    final seen = <String>{...alreadyListedKeys};
    final items = <BusPkRouteTarget>[];
    for (final entry in controller.history) {
      final target = BusPkRouteTarget.fromHistory(entry);
      if (target.matches(widget.excludeRoute)) {
        continue;
      }
      if (seen.add(target.identityKey)) {
        items.add(target);
      }
    }
    return items;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final query = _searchController.text.trim();

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.78,
      minChildSize: 0.45,
      maxChildSize: 0.94,
      builder: (context, scrollController) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: Text(
                l10n.busPkPickerTitle,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: TextField(
                key: const ValueKey<String>('bus-pk-picker-search-field'),
                controller: _searchController,
                autofocus: true,
                textInputAction: TextInputAction.search,
                onChanged: _onQueryChanged,
                onSubmitted: (value) {
                  _debounce?.cancel();
                  final trimmed = value.trim();
                  if (trimmed.isNotEmpty) {
                    unawaited(_runSearch(trimmed));
                  }
                },
                decoration: InputDecoration(
                  hintText: l10n.busPkPickerSearchHint,
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: query.isEmpty
                      ? null
                      : IconButton(
                          tooltip: l10n.searchClearTooltip,
                          onPressed: () {
                            _searchController.clear();
                            _onQueryChanged('');
                          },
                          icon: const Icon(Icons.close_rounded),
                        ),
                ),
              ),
            ),
            Expanded(
              child: _buildListBody(
                context,
                scrollController: scrollController,
                query: query,
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildListBody(
    BuildContext context, {
    required ScrollController scrollController,
    required String query,
  }) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);

    if (query.isNotEmpty) {
      if (_isSearching) {
        return const Center(child: CircularProgressIndicator());
      }
      if (_error != null) {
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              _error!,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ),
        );
      }
      if (_searchResults.isEmpty) {
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              l10n.busPkPickerNoResults,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        );
      }

      return ListView.separated(
        controller: scrollController,
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        itemCount: _searchResults.length,
        separatorBuilder: (_, _) => const SizedBox(height: 6),
        itemBuilder: (context, index) {
          final route = _searchResults[index];
          final target = BusPkRouteTarget.fromSummary(route);
          final locale = Localizations.localeOf(context).toLanguageTag();
          return _RoutePickerTile(
            target: target,
            displayName: route.transitName.displayForLocale(locale),
            subtitle: route.transitPathName.displayForLocale(locale),
            onTap: () => Navigator.of(context).pop(target),
          );
        },
      );
    }

    final favoriteRoutes = _collectFavoriteRoutes();
    final recentRoutes = _collectRecentRoutes(
      favoriteRoutes.map((e) => e.identityKey).toSet(),
    );

    if (favoriteRoutes.isEmpty && recentRoutes.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            l10n.busPkPickerEmpty,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }

    return ListView(
      controller: scrollController,
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        if (favoriteRoutes.isNotEmpty) ...[
          _SectionLabel(label: l10n.busPkPickerFavoritesSection),
          for (final target in favoriteRoutes)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: _RoutePickerTile(
                target: target,
                displayName: target.routeName,
                subtitle: target.description ?? '',
                onTap: () => Navigator.of(context).pop(target),
              ),
            ),
          const SizedBox(height: 8),
        ],
        if (recentRoutes.isNotEmpty) ...[
          _SectionLabel(label: l10n.busPkPickerRecentSection),
          for (final target in recentRoutes)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: _RoutePickerTile(
                target: target,
                displayName: target.routeName,
                subtitle: target.description ?? '',
                onTap: () => Navigator.of(context).pop(target),
              ),
            ),
        ],
      ],
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
      child: Text(
        label,
        style: theme.textTheme.labelLarge?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _RoutePickerTile extends StatelessWidget {
  const _RoutePickerTile({
    required this.target,
    required this.displayName,
    required this.subtitle,
    required this.onTap,
  });

  final BusPkRouteTarget target;
  final String displayName;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final providerText = localizedBusProvider(l10n, target.provider);
    final subtitleText = subtitle.trim().isEmpty
        ? providerText
        : '$providerText · ${subtitle.trim()}';

    return Card(
      margin: EdgeInsets.zero,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              RouteNameBadge(name: displayName, size: 46),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitleText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.chevron_right_rounded,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
