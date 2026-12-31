import 'package:flutter/material.dart';

import '../core/models.dart' show StopInfo;
import '../core/transit_name.dart';
import '../l10n/app_localizations.dart';
import '../widgets/eta_badge.dart';
import '../widgets/transit_station_name.dart';
import 'pack.dart';
import 'pack_arrival.dart';
import 'pack_result_tile.dart';
import 'pack_theme.dart';

/// The host owns the side order, labels and row builders. No route or stop
/// identifiers need to be bound into the document or copied into a view model.
typedef PackStationSide = ({
  String title,
  String empty,
  int count,
  IndexedWidgetBuilder row,
});

class PackStationBody extends StatelessWidget {
  const PackStationBody({
    required this.pack,
    required this.sides,
    this.refreshing = false,
    this.onRefresh,
    super.key,
  });

  final UiPack pack;
  final List<PackStationSide> sides;
  final bool refreshing;
  final Future<void> Function()? onRefresh;

  @override
  Widget build(BuildContext context) {
    final theme = pack.theme.resolve(Theme.of(context));
    return Theme(
      data: theme,
      child: Material(
        color: theme.scaffoldBackgroundColor,
        child: SafeArea(
          top: false,
          child: Column(
            children: [
              if (refreshing) const LinearProgressIndicator(minHeight: 2),
              Expanded(child: LayoutBuilder(builder: _board)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _board(BuildContext context, BoxConstraints size) {
    if (pack.station!.sides == PackStationSides.tabs) {
      return DefaultTabController(
        length: sides.length,
        child: Column(
          children: [
            TabBar(
              isScrollable: true,
              tabs: [for (final side in sides) Tab(text: side.title)],
            ),
            Expanded(
              child: TabBarView(
                children: [
                  for (final side in sides) _list(context, [side]),
                ],
              ),
            ),
          ],
        ),
      );
    }
    // On a tablet, riders can compare opposite directions without switching
    // tabs. Don't squeeze larger text or an arbitrary number of sides into it.
    final largeText = MediaQuery.textScalerOf(context).scale(16) > 22;
    if (sides.length == 2 && size.maxWidth >= 760 && !largeText) {
      return Row(
        children: [
          for (final side in sides)
            Expanded(child: _list(context, [side], headers: true)),
        ],
      );
    }
    return _list(context, sides, headers: true);
  }

  Widget _list(
    BuildContext context,
    List<PackStationSide> groups, {
    bool headers = false,
  }) {
    final theme = Theme.of(context);
    final list = CustomScrollView(
      primary: false,
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        for (final side in groups)
          SliverMainAxisGroup(
            slivers: [
              if (headers)
                PinnedHeaderSliver(
                  child: Material(
                    color: theme.scaffoldBackgroundColor,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 18, 16, 12),
                      child: Semantics(
                        header: true,
                        child: Text(
                          side.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                            color: theme.colorScheme.primary,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              if (side.count == 0)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(side.empty),
                  ),
                )
              else
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(16, headers ? 0 : 16, 16, 16),
                  sliver: SliverList.builder(
                    itemCount: side.count,
                    itemBuilder: side.row,
                  ),
                ),
            ],
          ),
      ],
    );
    final refresh = onRefresh;
    if (refresh == null) return list;
    return RefreshIndicator(onRefresh: refresh, child: list);
  }
}

class PackStationTile extends StatelessWidget {
  const PackStationTile({
    required this.pack,
    required this.route,
    required this.direction,
    required this.stop,
    required this.alwaysShowSeconds,
    required this.onTap,
    this.onFailure,
    super.key,
  });

  final UiPack pack;
  final TransitName route;
  final String direction;
  final StopInfo stop;
  final bool alwaysShowSeconds;
  final VoidCallback onTap;
  final VoidCallback? onFailure;

  @override
  Widget build(BuildContext context) {
    final template = pack.station!;
    if (pack.arrival != null) {
      final locale = Localizations.localeOf(context).toLanguageTag();
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: packArrival(
          key: ValueKey((stop.routeKey, stop.pathId, stop.stopId)),
          pack: pack,
          route: route.stationDisplayForLocale(locale),
          stop: stop.transitName.stationDisplayForLocale(locale),
          direction: direction,
          badge: (size, style) => EtaBadge(
            stop: stop,
            alwaysShowSeconds: alwaysShowSeconds,
            size: size,
            style: style,
          ),
          open: onTap,
          onFailure: onFailure,
        ),
      );
    }
    final style = pack.theme.rowStyle(template.layout, template.times);
    final theme = Theme.of(context);
    final board = style.layout == DepartureLayout.board;
    return PackResultTile(
      style: pack.theme,
      lines: style.layout != DepartureLayout.cards,
      position: board ? PackBadgePosition.trailing : PackBadgePosition.leading,
      badge: EtaBadge(
        stop: stop,
        alwaysShowSeconds: alwaysShowSeconds,
        style: style,
      ),
      onTap: onTap,
      fields: [
        TransitStationName(
          name: route,
          primaryStyle: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.bold,
          ),
          primaryMaxLines: 2,
          secondaryMaxLines: 2,
        ),
        TransitDirectionLabel(
          label: direction,
          primaryStyle: theme.textTheme.bodyMedium,
          textAlign: TextAlign.start,
        ),
      ],
    );
  }
}

/// No repository, refresh callback, shortcut, ad or route target in preview.
class PackStationPreview extends StatelessWidget {
  const PackStationPreview({required this.pack, super.key});
  final UiPack pack;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    const lines = ['307', '21', '262'];
    return Scaffold(
      appBar: AppBar(title: Text(l10n.packSample)),
      body: PackStationBody(
        pack: pack,
        sides: [
          for (final (side, name, minutes) in [
            ('A', l10n.packSampleStop, 2),
            ('B', l10n.packSampleStopTwo, 5),
          ])
            (
              title: l10n.stationSideDirection(
                side,
                l10n.destinationValue(name),
              ),
              empty: l10n.stationSideNoRoutes(side),
              count: lines.length,
              row: (context, index) => PackStationTile(
                pack: pack,
                route: TransitName(zh: lines[index], stableId: 'sample-$index'),
                direction: l10n.destinationValue(name),
                stop: StopInfo(
                  routeKey: 0,
                  pathId: 0,
                  stopId: 0,
                  sequence: 0,
                  stopName: name,
                  lat: 0,
                  lon: 0,
                  sec: (minutes + 3 * index) * 60,
                ),
                alwaysShowSeconds: false,
                onTap: () => ScaffoldMessenger.of(
                  context,
                ).showSnackBar(SnackBar(content: Text(l10n.packSample))),
              ),
            ),
        ],
      ),
    );
  }
}
