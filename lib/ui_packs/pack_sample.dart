import 'package:flutter/material.dart';

import '../core/models.dart' show StopInfo;
import '../l10n/app_localizations.dart';
import '../screens/home_favorites_view.dart';
import '../widgets/eta_badge.dart';
import 'pack.dart';
import 'pack_arrival.dart';
import 'pack_theme.dart';
import 'pack_view.dart';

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
      if (pack.arrival != null) {
        return packArrival(
          pack: pack,
          route: name,
          stop: stop,
          direction: l10n.destinationValue(
            name == '307' ? l10n.packSampleSixth : l10n.packSampleThird,
          ),
          badge: badge,
          open: show,
          onFailure: () => onFrame?.call(false),
        );
      }
      return HomeDepartureRow(
        name: name,
        suffix: stop,
        style: style,
        details: l10n.packSample,
        leading: badge(50, style),
        onTap: show,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: switch (block.layout) {
        DepartureLayout.lines => 0,
        DepartureLayout.board => 2,
        DepartureLayout.cards => 8,
      },
      children: [
        Text(
          l10n.favoritesTitle,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        for (final (name, stop, seconds) in [
          ('307', l10n.packSampleStop, 120),
          ('21', l10n.packSampleStopTwo, 360),
        ].take(block.limit))
          row(name, stop, seconds),
      ],
    );
  }
}
