import 'package:flutter/material.dart';

import 'pack.dart';
import 'pack_theme.dart';

/// Common frame for lazy transit rows. The native surface supplies all
/// fields, the badge and the single, non-overridable tap target.
class PackResultTile extends StatelessWidget {
  const PackResultTile({
    required this.style,
    required this.lines,
    required this.badge,
    required this.position,
    required this.fields,
    required this.onTap,
    super.key,
  });

  final PackTheme style;
  final bool lines;
  final Widget badge;
  final PackBadgePosition position;
  final List<Widget> fields;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: lines ? 2 : 5,
      children: [if (position == PackBadgePosition.above) badge, ...fields],
    );
    return Padding(
      padding: EdgeInsets.only(bottom: lines ? 0 : style.gap),
      child: Material(
        color: lines ? Colors.transparent : colors.surface,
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
                  if (position == PackBadgePosition.leading) badge,
                  Expanded(child: text),
                  if (position == PackBadgePosition.trailing) badge,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
