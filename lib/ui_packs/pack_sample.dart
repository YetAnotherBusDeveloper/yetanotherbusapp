import 'package:flutter/material.dart';

import '../core/models.dart' show StopInfo;
import '../l10n/app_localizations.dart';
import '../screens/home_favorites_view.dart';
import '../widgets/eta_badge.dart';
import 'pack.dart';
import 'pack_arrival.dart';
import 'pack_theme.dart';
import 'pack_view.dart';

/// A still picture of the first page. No timers, focus, semantics or taps.
class PackThumbnail extends StatelessWidget {
  const PackThumbnail({required this.pack, super.key});

  final UiPack pack;

  static const _canvas = Size(330, 440);

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: ExcludeFocus(
      child: IgnorePointer(
        child: RepaintBoundary(
          child: FittedBox(
            fit: BoxFit.cover,
            alignment: Alignment.topCenter,
            child: SizedBox.fromSize(
              size: _canvas,
              child: MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  size: _canvas,
                  textScaler: TextScaler.noScaling,
                  padding: const EdgeInsets.only(top: 10),
                  viewPadding: EdgeInsets.zero,
                  viewInsets: EdgeInsets.zero,
                  disableAnimations: true,
                ),
                child: PrimaryScrollController.none(
                  child: TickerMode(
                    enabled: false,
                    child: Builder(
                      builder: (context) => Material(
                        color: pack.theme
                            .chrome(Theme.of(context))
                            .scaffoldBackgroundColor,
                        child: Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: PackSample(
                            pack: pack,
                            empty: false,
                            previewMinute: _minute,
                            open: (_) {},
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  // The hour many riders are on their way home. Fixed, so no clock runs.
  static const _minute = 17 * 60 + 40;
}

/// Shared by the interactive preview and the editor. This never mounts a real
/// favorites controller, ad, geo provider, route resolver or keyboard.
class PackSample extends StatelessWidget {
  const PackSample({
    required this.pack,
    required this.open,
    required this.empty,
    this.brightness,
    this.pageId,
    this.previewMinute,
    this.onFrame,
    super.key,
  });

  final UiPack pack;
  final bool empty;
  final Brightness? brightness;
  final String? pageId;
  final int? previewMinute;
  final ValueChanged<PackAction> open;
  final ValueChanged<bool>? onFrame;

  @override
  Widget build(BuildContext context) {
    final body = PackView(
      pack: pack,
      initialPage: pageId,
      previewMinute: previewMinute,
      data: (favorites: empty ? 0 : 2, regions: 2),
      open: open,
      onFrame: onFrame,
      departures: (block) =>
          Builder(builder: (context) => _sampleDepartures(context, block)),
    );
    final host = Theme.of(context);
    return Theme(
      data: brightness == null || brightness == host.brightness
          ? host
          : ThemeData(brightness: brightness),
      child: body,
    );
  }

  Widget _sampleDepartures(BuildContext context, PackDepartures block) {
    final l10n = AppLocalizations.of(context);
    if (empty) {
      return OutlinedButton.icon(
        onPressed: () => open(PackAction.favorites),
        icon: const Icon(Icons.favorite_outline_rounded),
        label: Text(l10n.homeSaveStopsTitle),
      );
    }
    final style = pack.theme.rowStyle(block.layout, block.times);
    final hero = block.limit == 1 && block.layout == DepartureLayout.cards;
    Widget row(String name, String stop, int seconds) {
      Widget badge(double size, DepartureStyle style) => EtaBadge(
        stop: StopInfo(
          routeKey: 0,
          pathId: 0,
          stopId: 0,
          stopName: stop,
          sequence: 0,
          lon: 0,
          lat: 0,
          sec: seconds,
        ),
        alwaysShowSeconds: false,
        size: size,
        style: style,
      );
      void show() => open(PackAction.favorites);
      final direction = l10n.packDirectionExample(
        name == '307' ? l10n.packSampleSixth : l10n.packSampleThird,
      );
      if (pack.arrival != null) {
        return packArrival(
          pack: pack,
          route: name,
          stop: stop,
          direction: direction,
          badge: badge,
          open: show,
          onFailure: () => onFrame?.call(false),
        );
      }
      return HomeDepartureRow(
        name: name,
        suffix: stop,
        style: style,
        details: direction,
        hero: hero,
        leading: badge(packBadgeSize(context, hero: hero), style),
        onTap: show,
      );
    }

    final rows = [
      for (final (name, stop, seconds) in [
        ('307', l10n.packSampleStop, 120),
        ('21', l10n.packSampleStopTwo, 360),
      ].take(block.limit))
        row(name, stop, seconds),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Text(
          l10n.favoritesTitle,
          style: Theme.of(
            context,
          ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
        ),
        if (pack.arrival == null)
          HomeDepartureGroup(style: style, children: rows)
        else
          ...rows,
      ],
    );
  }
}
