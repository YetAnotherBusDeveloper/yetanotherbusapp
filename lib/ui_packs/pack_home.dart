import 'dart:async';

import 'package:flutter/material.dart';

import '../app/bus_app.dart';
import '../core/app_controller.dart';
import '../core/app_routes.dart';
import '../l10n/app_localizations.dart';
import '../screens/home_favorites_view.dart';
import '../widgets/ad_banner_widget.dart';
import '../widgets/transit_drawer.dart';
import 'pack.dart';
import 'pack_arrival.dart';
import 'pack_library.dart';
import 'pack_messages.dart';
import 'pack_studio.dart';
import 'pack_theme.dart';
import 'pack_view.dart';
import 'pack_widgets.dart';

/// The trust boundary. App navigation, permissions, user data and recovery
/// controls live here, not in pack documents or the editor.
class PackHome extends StatefulWidget {
  const PackHome({
    required this.entry,
    required this.selectMode,
    required this.onHideToolbar,
    super.key,
  });

  final PackActivation entry;
  final ValueChanged<TransitMode> selectMode;
  final VoidCallback? onHideToolbar;

  @override
  State<PackHome> createState() => _PackHomeState();
}

class _PackHomeState extends State<PackHome> {
  bool get _current =>
      mounted &&
      identical(
        AppControllerScope.read(context).uiPacks.activation,
        widget.entry,
      );

  @override
  void initState() {
    super.initState();
    if (widget.entry.pack.usesFavorites) _loadFavorites();
  }

  void _loadFavorites() {
    final controller = AppControllerScope.read(context);
    unawaited(controller.ensureFavoritesReady().catchError((Object _) {}));
  }

  void _open(PackAction target) {
    if (!_current) return;
    final navigator = Navigator.of(context);
    switch (target) {
      case PackAction.search:
        navigator.pushNamed(AppRoutes.search);
      case PackAction.favorites:
        navigator.pushNamed(AppRoutes.favorites);
      case PackAction.nearby:
        navigator.pushNamed(AppRoutes.nearby);
      case PackAction.map:
        navigator.pushNamed(AppRoutes.busMap);
      case PackAction.metro:
        widget.selectMode(TransitMode.metro);
      case PackAction.tra:
        widget.selectMode(TransitMode.tra);
      case PackAction.thsr:
        widget.selectMode(TransitMode.thsr);
      case PackAction.youbike:
        widget.selectMode(TransitMode.youbike);
      case PackAction.page:
        // Pack-local navigation never crosses into the host navigator.
        return;
    }
  }

  Future<void> _restore() async {
    try {
      await AppControllerScope.read(
        context,
      ).uiPacks.useOriginal(ifCurrent: widget.entry);
    } on PackLibraryError catch (error) {
      if (mounted) packFailure(context, error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppControllerScope.of(context);
    final library = controller.uiPacks;
    final l10n = AppLocalizations.of(context);
    final entry = widget.entry;
    final pack = entry.pack;
    final quiet = Theme.of(context).colorScheme.onSurfaceVariant;
    final hasError =
        pack.usesFavorites &&
        controller.localDataError(AppLocalData.favorites) != null;
    final count = pack.usesFavorites && controller.favoritesReady
        ? controller.favoriteGroups.values.fold<int>(
            0,
            (sum, group) => sum + group.length,
          )
        : null;

    return Column(
      children: [
        // Native controls outside the document and its scrolling viewport.
        // Only the checked colors of the pack reach them.
        if (widget.onHideToolbar case final hideToolbar?)
          Material(
            key: const ValueKey('pack-home-toolbar'),
            type: MaterialType.transparency,
            child: SafeArea(
              top: false,
              bottom: false,
              // Lines up with the wordmark above and the settings icon.
              minimum: const EdgeInsetsDirectional.only(
                start: 12,
                end: 16,
              ).resolve(Directionality.of(context)),
              child: Row(
                children: [
                  Expanded(
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TextButton(
                        onPressed: () => openPackStudio(context),
                        style: TextButton.styleFrom(
                          foregroundColor: quiet,
                          minimumSize: const Size(48, 48),
                        ),
                        child: Text(
                          pack.name.inLanguage(
                            Localizations.localeOf(context).languageCode,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ),
                  PopupMenuButton<PackAction>(
                    tooltip: l10n.packShortcuts,
                    icon: Icon(Icons.apps_rounded, color: quiet),
                    onSelected: _open,
                    itemBuilder: (_) => [
                      for (final action in const [
                        PackAction.search,
                        PackAction.favorites,
                        PackAction.nearby,
                        PackAction.map,
                      ])
                        PopupMenuItem(
                          value: action,
                          child: Row(
                            children: [
                              Icon(action.icon),
                              const SizedBox(width: 12),
                              Flexible(child: Text(action.label(l10n))),
                            ],
                          ),
                        ),
                    ],
                  ),
                  IconButton(
                    key: const ValueKey('pack-restore'),
                    tooltip: l10n.packRestore,
                    color: quiet,
                    onPressed: _restore,
                    icon: const Icon(Icons.settings_backup_restore_rounded),
                  ),
                  IconButton(
                    key: const ValueKey('pack-toolbar-hide'),
                    tooltip: l10n.packHideToolbar,
                    color: quiet,
                    onPressed: hideToolbar,
                    icon: const Icon(Icons.keyboard_arrow_up_rounded),
                  ),
                ],
              ),
            ),
          ),
        if (hasError)
          TextButton.icon(
            onPressed: _loadFavorites,
            icon: const Icon(Icons.refresh_rounded),
            label: Text(l10n.commonRetry),
          ),
        Expanded(
          key: const ValueKey('pack-home-content'),
          child: PackView(
            pack: pack,
            data: (
              favorites: count,
              regions: controller.selectedProviders.length,
            ),
            open: _open,
            departures: (block) => HomeFavoritesView.departures(
              style: pack.theme.rowStyle(block.layout, block.times),
              limit: block.limit,
              arrival: pack.arrival == null
                  ? null
                  : ({
                      required route,
                      required stop,
                      required details,
                      required badge,
                      required open,
                    }) => packArrival(
                      pack: pack,
                      route: route,
                      stop: stop,
                      direction: details,
                      badge: badge,
                      open: () {
                        if (_current) open();
                      },
                      onFailure: () => unawaited(library.recover(entry)),
                    ),
            ),
            midpoint: const AdBannerWidget(minimumDensity: 2, isInline: true),
            footer: const AdBannerWidget(isInline: true),
            onFrame: (healthy) => unawaited(
              healthy ? library.acknowledge(entry) : library.recover(entry),
            ),
          ),
        ),
      ],
    );
  }
}
