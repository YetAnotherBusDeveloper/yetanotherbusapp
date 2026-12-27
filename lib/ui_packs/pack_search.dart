import 'package:flutter/material.dart';

import '../core/transit_name.dart';
import '../l10n/app_localizations.dart';
import '../widgets/route_name_badge.dart';
import '../widgets/transit_station_name.dart';
import 'pack.dart';
import 'pack_theme.dart';

/// The host supplies *one* input and a lazy results list. Neither its query
/// nor its controller is projected into the pack's data model.
class PackSearchBody extends StatefulWidget {
  const PackSearchBody({
    required this.pack,
    required this.input,
    required this.content,
    super.key,
  });

  final UiPack? pack;
  final Widget input;
  final List<Widget> content;

  @override
  State<PackSearchBody> createState() => _PackSearchBodyState();
}

class _PackSearchBodyState extends State<PackSearchBody> {
  ThemeData? _base;
  ThemeData? _theme;

  @override
  Widget build(BuildContext context) {
    final pack = widget.pack;
    final search = pack?.search;
    final bottom = search?.input == PackInputPosition.bottom;
    final body = Column(
      children: [
        if (!bottom) widget.input,
        ...widget.content,
        if (bottom) SafeArea(top: false, child: widget.input),
      ],
    );
    if (pack == null || search == null) return body;

    // Don't derive colors on every keystroke or once per result.
    final base = Theme.of(context);
    if (!identical(_base, base) || _theme == null) {
      _base = base;
      final colors = pack.theme.colors(base);
      _theme = base.copyWith(colorScheme: colors);
    }
    return Theme(data: _theme!, child: body);
  }

  @override
  void didUpdateWidget(PackSearchBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.pack != oldWidget.pack) _theme = null;
  }
}

/// A result template can rearrange, but never hide or forge, a route's
/// identity, matched station or contextual details. The entire tile always
/// invokes the original selection callback for that result.
class PackSearchTile extends StatelessWidget {
  const PackSearchTile({
    required this.template,
    required this.style,
    required this.badgeName,
    required this.routeName,
    required this.matchedStop,
    required this.details,
    required this.onTap,
    super.key,
  });

  final PackSearch template;
  final PackTheme style;
  final String badgeName;
  final String routeName;
  final TransitName? matchedStop;
  final String details;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final lines = template.layout == PackResultLayout.lines;
    final badge = RouteNameBadge(name: badgeName, size: lines ? 46 : 54);
    final fields = template.fields.where(
      (field) => field != PackResultField.stop || matchedStop != null,
    );
    Widget render(PackResultField field, bool first) {
      final label = first
          ? theme.textTheme.titleMedium?.copyWith(
              color: colors.onSurface,
              fontWeight: FontWeight.w700,
            )
          : theme.textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
            );
      return switch (field) {
        PackResultField.route => Text(routeName, style: label),
        PackResultField.stop => TransitStationName(
          name: matchedStop!,
          primaryStyle: label,
          primaryMaxLines: 2,
          secondaryMaxLines: 2,
        ),
        PackResultField.details => Text(details, style: label),
      };
    }

    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: lines ? 2 : 5,
      children: [
        if (template.badge == PackBadgePosition.above) badge,
        for (final (index, field) in fields.indexed) render(field, index == 0),
      ],
    );
    return Padding(
      padding: EdgeInsets.only(bottom: lines ? 0 : style.gap),
      child: Material(
        color: colors.surface,
        shape: lines
            ? Border(bottom: BorderSide(color: colors.outlineVariant))
            : RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(style.radius),
                side: style.border(colors.outlineVariant),
              ),
        clipBehavior: Clip.antiAlias,
        child: Semantics(
          button: true,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: lines ? 8 : 16,
                vertical: style.gap + 2,
              ),
              child: Row(
                spacing: 12,
                children: [
                  if (template.badge == PackBadgePosition.leading) badge,
                  Expanded(child: text),
                  if (template.badge == PackBadgePosition.trailing) badge,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// An inert input and synthetic rows, with exactly the same ordering and
/// layout as the installed surface. This route never instantiates SearchScreen.
class PackSearchPreview extends StatelessWidget {
  const PackSearchPreview({required this.pack, super.key});
  final UiPack pack;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.packSample)),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: PackSearchBody(
            pack: pack,
            input: Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
              child: InputDecorator(
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search_rounded),
                ),
                child: Text(l10n.packSampleStop),
              ),
            ),
            content: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                  children: [
                    for (final name in ['307', '21'])
                      PackSearchTile(
                        template: pack.search!,
                        style: pack.theme,
                        routeName: name,
                        badgeName: name,
                        matchedStop: const TransitName(
                          zh: '中央公園',
                          en: 'Central Park',
                          stableId: 'sample',
                        ),
                        details: l10n.destinationValue(l10n.packSampleStopTwo),
                        onTap: () => ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(l10n.packSample)),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
