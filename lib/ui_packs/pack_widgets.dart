import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import 'pack.dart';
import 'pack_theme.dart';

extension PackActionPresentation on PackAction {
  IconData get icon => switch (this) {
    PackAction.search => Icons.search_rounded,
    PackAction.favorites => Icons.favorite_outline_rounded,
    PackAction.nearby => Icons.near_me_outlined,
    PackAction.map => Icons.map_outlined,
    PackAction.metro => Icons.subway_rounded,
    PackAction.tra => Icons.tram_rounded,
    PackAction.thsr => Icons.train_rounded,
    PackAction.youbike => Icons.pedal_bike_rounded,
    PackAction.page => Icons.arrow_forward_rounded,
  };

  String label(AppLocalizations l10n) => switch (this) {
    PackAction.search => l10n.homeSearchTitle,
    PackAction.favorites => l10n.homeFavoritesTitle,
    PackAction.nearby => l10n.homeNearbyTitle,
    PackAction.map => l10n.homeBusMapShortcut,
    PackAction.metro => l10n.transitMetro,
    PackAction.tra => l10n.transitTra,
    PackAction.thsr => l10n.transitThsr,
    PackAction.youbike => l10n.transitYouBike,
    PackAction.page => l10n.commonView,
  };
}

extension PagePresentation on PackPageIcon {
  IconData get icon => switch (this) {
    PackPageIcon.page => Icons.layers_outlined,
    PackPageIcon.bus => Icons.directions_bus_rounded,
    PackPageIcon.rail => Icons.train_rounded,
    PackPageIcon.clock => Icons.schedule_rounded,
    PackPageIcon.walk => Icons.directions_walk_rounded,
    PackPageIcon.bike => Icons.pedal_bike_rounded,
  };
}

/// A small, non-interactive transit line illustration. Uses only the current
/// color pair, without layout-changing images or downloadable content.
class TrackPattern extends CustomPainter {
  const TrackPattern(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final unit = size.shortestSide;
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = unit * .042
      ..color = color;
    final dot = Paint()..color = color;
    for (var i = 0; i < 3; i++) {
      final x = size.width - unit * (.18 + i * .20);
      final y = size.height * .55 - i * unit * .09;
      canvas.drawPath(
        Path()
          ..moveTo(x, size.height + unit)
          ..lineTo(x, y + unit * .18)
          ..quadraticBezierTo(x, y, x + unit * .13, y - unit * .13)
          ..lineTo(x + size.height, y - size.height),
        line,
      );
      canvas.drawCircle(Offset(x, y + unit * .24), unit * .055, dot);
    }
  }

  @override
  bool shouldRepaint(TrackPattern oldDelegate) => oldDelegate.color != color;
}

class PackPanelView extends StatelessWidget {
  const PackPanelView({
    required this.tone,
    required this.style,
    required this.children,
    super.key,
  });

  final PackTone tone;
  final PackTheme style;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final ink = Theme.of(context).extension<PackInk>();
    final gradient = tone == PackTone.ink ? ink?.header : null;
    final customHeader = gradient != null && gradient.isNotEmpty;
    final (background, foreground) = switch (tone) {
      PackTone.card => (colors.surface, colors.onSurface),
      PackTone.soft => (colors.primaryContainer, colors.onPrimaryContainer),
      PackTone.ink => (colors.primary, ink?.headerText ?? colors.onPrimary),
    };
    return Material(
      color: background,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(style.radius),
        side: tone == PackTone.card
            ? style.border(colors.outlineVariant)
            : BorderSide.none,
      ),
      clipBehavior: Clip.antiAlias,
      child: Ink(
        decoration: customHeader
            ? BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: gradient.length == 1
                      ? [gradient.first, gradient.first]
                      : gradient,
                ),
              )
            : const BoxDecoration(),
        child: CustomPaint(
          painter: tone == PackTone.card || customHeader
              ? null
              : TrackPattern(foreground.withValues(alpha: .095)),
          child: Padding(
            padding: EdgeInsets.all(style.gap + 8),
            child: DefaultTextStyle.merge(
              style: TextStyle(color: foreground),
              child: Column(
                spacing: style.gap,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: children,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class PackActionList extends StatelessWidget {
  const PackActionList({
    required this.block,
    required this.style,
    required this.pages,
    required this.onOpen,
    super.key,
  });

  final PackActions block;
  final PackTheme style;
  final List<PackPage> pages;
  final ValueChanged<PackTarget> onOpen;

  @override
  Widget build(BuildContext context) {
    final gap = style.gap.clamp(8.0, 12.0);
    final language = Localizations.localeOf(context).languageCode;
    final l10n = AppLocalizations.of(context);
    Widget shortcut(PackTarget item) {
      final page = item.page == null
          ? null
          : pages.firstWhere((p) => p.id == item.page);
      return _Shortcut(
        layout: block.layout,
        radius: style.radius,
        icon: page?.icon.icon ?? item.action.icon,
        label: page?.title.inLanguage(language) ?? item.action.label(l10n),
        onTap: () => onOpen(item),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final grid = block.layout == PackLayout.grid;
        final pill = block.layout == PackLayout.pills;
        final minWidth = MediaQuery.textScalerOf(context).scale(14) * 9;
        final columns = grid
            ? ((constraints.maxWidth + gap) / (minWidth + gap)).floor().clamp(
                1,
                block.items.length.clamp(1, 4),
              )
            : 1;
        final width = (constraints.maxWidth + gap) / columns - gap;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final item in block.items)
              SizedBox(width: pill ? null : width, child: shortcut(item)),
          ],
        );
      },
    );
  }
}

class _Shortcut extends StatelessWidget {
  const _Shortcut({
    required this.layout,
    required this.radius,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final PackLayout layout;
  final double radius;
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final grid = layout == PackLayout.grid;
    final pill = layout == PackLayout.pills;
    final caption = Text(
      label,
      style: theme.textTheme.titleSmall?.copyWith(
        color: colors.onSurface,
        fontWeight: FontWeight.w700,
      ),
    );
    final symbol = Icon(icon, size: pill ? 20 : 26, color: colors.primary);
    return Semantics(
      button: true,
      child: Material(
        color: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(pill ? 40 : radius),
          side:
              theme.extension<PackInk>()?.style.border(colors.outlineVariant) ??
              BorderSide(color: colors.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: pill ? 48 : 64),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: pill ? 12 : 16,
                vertical: grid ? 18 : 10,
              ),
              child: grid
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [symbol, const SizedBox(height: 16), caption],
                    )
                  : Row(
                      mainAxisSize: pill ? MainAxisSize.min : MainAxisSize.max,
                      children: [
                        symbol,
                        SizedBox(width: pill ? 6 : 12),
                        Flexible(
                          fit: pill ? FlexFit.loose : FlexFit.tight,
                          child: caption,
                        ),
                        if (!pill)
                          Icon(
                            Icons.chevron_right,
                            color: colors.onSurfaceVariant,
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
