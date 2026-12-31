import 'package:flutter/material.dart';

import '../core/transit_repository.dart';
import '../core/app_motion.dart';
import '../l10n/app_localizations.dart';
import 'app_content_transition.dart';
import 'app_loading.dart';

/// One choice in a [TransitSegmentedControl].
class TransitSegment<T> {
  const TransitSegment({
    required this.value,
    required this.label,
    this.icon,
    this.key,
  });

  final T value;
  final String label;
  final IconData? icon;
  final Key? key;
}

/// Switches between the panels of a transit dashboard: equal parts in one pill
/// with a sliding highlight. Labels shrink instead of wrapping or overflowing,
/// so the control keeps its shape at large text sizes.
class TransitSegmentedControl<T> extends StatelessWidget {
  const TransitSegmentedControl({
    required this.segments,
    required this.selected,
    required this.onChanged,
    super.key,
  });

  final List<TransitSegment<T>> segments;
  final T selected;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final index = segments.indexWhere((segment) => segment.value == selected);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Stack(
          children: [
            if (index >= 0)
              Positioned.fill(
                child: AnimatedAlign(
                  duration: AppMotion.duration(context),
                  curve: AppMotion.curve,
                  alignment: AlignmentDirectional(
                    segments.length < 2
                        ? 0
                        : 2 * index / (segments.length - 1) - 1,
                    0,
                  ),
                  child: FractionallySizedBox(
                    widthFactor: 1 / segments.length,
                    heightFactor: 1,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: colors.primaryContainer,
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                ),
              ),
            Row(
              children: [
                for (final (position, segment) in segments.indexed)
                  Expanded(
                    child: _SegmentButton(
                      key: segment.key,
                      icon: segment.icon,
                      label: segment.label,
                      selected: position == index,
                      onTap: () => onChanged(segment.value),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SegmentButton extends StatelessWidget {
  const _SegmentButton({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    super.key,
  });

  final IconData? icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = selected
        ? theme.colorScheme.onPrimaryContainer
        : theme.colorScheme.onSurfaceVariant;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (icon != null) ...[
                        Icon(icon, size: 18, color: color),
                        const SizedBox(width: 6),
                      ],
                      Text(
                        label,
                        maxLines: 1,
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: color,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A single card holding a list, with hairlines between the rows. Used in place
/// of one bordered card per row, which stacked boxes inside boxes.
class TransitListCard extends StatelessWidget {
  const TransitListCard({required this.children, super.key});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Card(
      // Card adds 4 pt by default, which puts it out of line with the controls.
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, child) in children.indexed) ...[
            if (index > 0)
              Divider(
                height: 1,
                thickness: 1,
                indent: 16,
                endIndent: 16,
                color: Theme.of(
                  context,
                ).colorScheme.outlineVariant.withValues(alpha: 0.6),
              ),
            child,
          ],
        ],
      ),
    );
  }
}

enum TransitTone { positive, warning, negative, neutral }

/// The darkest orange is too pale to read on its own light tint.
final _warningOnLight = Colors.deepOrange.shade900;

/// Small status label (on time, few seats left, sold out). Tints are picked per
/// brightness: the light pastel backgrounds glare on the dark and AMOLED themes.
class TransitStatusPill extends StatelessWidget {
  const TransitStatusPill({
    required this.text,
    this.label,
    this.tone = TransitTone.neutral,
    super.key,
  });

  /// Quieter text in front of [text], for example the car type.
  final String? label;
  final String text;
  final TransitTone tone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final swatch = switch (tone) {
      TransitTone.positive => Colors.green,
      TransitTone.warning => Colors.orange,
      TransitTone.negative => Colors.red,
      TransitTone.neutral => null,
    };
    final background = swatch == null
        ? colors.surfaceContainerHighest.withValues(alpha: 0.7)
        : isDark
        ? swatch.shade400.withValues(alpha: 0.18)
        : swatch.shade50;
    final foreground = switch (tone) {
      TransitTone.neutral => colors.onSurfaceVariant,
      _ when isDark => swatch!.shade200,
      TransitTone.warning => _warningOnLight,
      _ => swatch!.shade900,
    };
    final style = theme.textTheme.labelMedium?.copyWith(
      color: foreground,
      fontWeight: FontWeight.w700,
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Text.rich(
        TextSpan(
          children: [
            if (label != null)
              TextSpan(
                text: '$label ',
                style: const TextStyle(fontWeight: FontWeight.w400),
              ),
            TextSpan(text: text),
          ],
        ),
        style: style,
      ),
    );
  }
}

/// Origin, destination and date of a timetable search in one card: the two
/// stations joined by a line, a swap button beside them and the date below.
class RailRoutePicker extends StatelessWidget {
  const RailRoutePicker({
    required this.origin,
    required this.destination,
    required this.onSwap,
    required this.date,
    required this.onPickDate,
    this.swapKey,
    this.dateKey,
    this.trailing,
    this.busy = false,
    super.key,
  });

  /// Usually a `RailStationField`.
  final Widget origin;
  final Widget destination;
  final VoidCallback? onSwap;
  final Key? swapKey;
  final String date;
  final VoidCallback onPickDate;
  final Key? dateKey;
  final Widget? trailing;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(width: 18),
                // The rows are equally tall, so the marks sit on their centres.
                Column(
                  children: [
                    const Spacer(),
                    _RouteMark(color: colors.primary, filled: false),
                    Expanded(
                      flex: 2,
                      child: Container(width: 2, color: colors.outlineVariant),
                    ),
                    _RouteMark(color: colors.primary, filled: true),
                    const Spacer(),
                  ],
                ),
                Expanded(
                  child: Column(
                    children: [
                      Expanded(child: origin),
                      Divider(
                        height: 1,
                        indent: 16,
                        color: colors.outlineVariant.withValues(alpha: 0.6),
                      ),
                      Expanded(child: destination),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: Center(
                    child: IconButton.filledTonal(
                      key: swapKey,
                      onPressed: onSwap,
                      icon: const Icon(Icons.swap_vert_rounded),
                      tooltip: AppLocalizations.of(context).railSwapStations,
                    ),
                  ),
                ),
              ],
            ),
          ),
          // Equally tall, so a refresh does not move the page.
          if (busy)
            const AppLoadingBar(height: 2)
          else
            Divider(
              height: 2,
              thickness: 1,
              color: colors.outlineVariant.withValues(alpha: 0.6),
            ),
          Padding(
            // With the button's own padding: in line with the station names.
            padding: const EdgeInsets.fromLTRB(30, 6, 14, 6),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                TextButton.icon(
                  key: dateKey,
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                  ),
                  onPressed: onPickDate,
                  icon: const Icon(Icons.calendar_today_rounded),
                  label: Text(date),
                ),
                if (trailing != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 0, 4),
                    child: trailing,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RouteMark extends StatelessWidget {
  const _RouteMark({required this.color, required this.filled});

  final Color color;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 12,
      height: 12,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: filled ? color : null,
        border: Border.all(color: color, width: 3),
      ),
    );
  }
}

/// One train between two stations: both times with the travel time between them,
/// then the service, where it is headed and its status.
class RailTripTile extends StatelessWidget {
  const RailTripTile({
    required this.departure,
    required this.arrival,
    required this.duration,
    required this.service,
    required this.detail,
    this.status,
    this.isPast = false,
    this.onTap,
    super.key,
  });

  final String departure;
  final String arrival;
  final String duration;

  /// Train type and number, for example "自強 123".
  final String service;
  final String detail;
  final Widget? status;

  /// Past trains are drawn in quieter colours. They are not wrapped in Opacity:
  /// cards are already translucent when a background image is set.
  final bool isPast;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final timeStyle = theme.textTheme.titleLarge?.copyWith(
      fontWeight: FontWeight.w700,
      fontFeatures: const [FontFeature.tabularFigures()],
      color: isPast ? colors.onSurfaceVariant : colors.onSurface,
    );
    final quiet = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
    );
    final line = Expanded(
      child: Container(height: 1, color: colors.outlineVariant),
    );
    final arrow = Icon(
      Icons.arrow_right_rounded,
      size: 18,
      color: colors.outline,
    );
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        child: LayoutBuilder(
          builder: (context, constraints) {
            // What the two times leave for the line between them. That depends
            // on the screen, the text size and the language together.
            final free =
                constraints.maxWidth -
                _widthOf(context, departure, timeStyle) -
                _widthOf(context, arrival, timeStyle) -
                32;
            final durationInline =
                duration.isNotEmpty &&
                free >= _widthOf(context, duration, quiet) + 40;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (free < 12)
                  Wrap(
                    spacing: 10,
                    children: [
                      Text(departure, style: timeStyle),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          arrow,
                          const SizedBox(width: 4),
                          Text(arrival, style: timeStyle),
                        ],
                      ),
                    ],
                  )
                else
                  Row(
                    children: [
                      Text(departure, style: timeStyle),
                      const SizedBox(width: 10),
                      line,
                      if (durationInline) ...[
                        const SizedBox(width: 8),
                        Text(duration, style: quiet),
                        const SizedBox(width: 8),
                        line,
                      ],
                      arrow,
                      const SizedBox(width: 4),
                      Text(arrival, style: timeStyle),
                    ],
                  ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          TransitStatusPill(text: service),
                          if (!durationInline && duration.isNotEmpty)
                            Text(duration, style: quiet),
                          Text(detail, style: quiet),
                        ],
                      ),
                    ),
                    if (status != null) ...[const SizedBox(width: 8), status!],
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// The width of [text] on one line, as a [Text] would draw it.
  static double _widthOf(BuildContext context, String text, TextStyle? style) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: DefaultTextStyle.of(context).style
            .merge(style)
            .merge(
              MediaQuery.boldTextOf(context)
                  ? const TextStyle(fontWeight: FontWeight.bold)
                  : null,
            ),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }
}

/// Placeholder shown when a panel has nothing to list yet.
class TransitEmptyPanel extends StatelessWidget {
  const TransitEmptyPanel({
    required this.icon,
    required this.label,
    this.action,
    super.key,
  });

  final IconData icon;
  final String label;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(
          alpha: 0.35,
        ),
        borderRadius: BorderRadius.circular(22),
      ),
      child: Column(
        children: [
          Icon(icon, size: 28, color: theme.colorScheme.outline),
          const SizedBox(height: 10),
          Text(
            label,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          if (action != null) ...[const SizedBox(height: 14), action!],
        ],
      ),
    );
  }
}

/// Full-page error state with a retry button.
class TransitErrorState extends StatelessWidget {
  const TransitErrorState({
    required this.message,
    required this.onRetry,
    super.key,
  });

  final String message;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded),
              label: Text(l10n.commonRetry),
            ),
          ],
        ),
      ),
    );
  }
}

/// Operating-notice card shared by the TRA and THSR dashboards.
///
/// The two private copies this replaces hard-coded `Colors.orange.shade50` on
/// `Colors.orange.shade900`, which is close to invisible under the AMOLED dark
/// theme (`bus_app.dart:136-147` drives surfaces to near-black). The amber
/// identity is kept — status colours are hard-coded `Colors.*` by convention
/// here — but now picked per brightness.
class RailAlertCard extends StatelessWidget {
  const RailAlertCard({required this.alerts, this.maxAlerts = 3, super.key});

  final List<RailAlert> alerts;
  final int maxAlerts;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final background = isDark
        ? Colors.orange.shade900.withValues(alpha: 0.22)
        : Colors.orange.shade50;
    final foreground = isDark ? Colors.orange.shade200 : _warningOnLight;

    final shown = alerts.take(maxAlerts).toList(growable: false);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.warning_amber_rounded,
            size: 20,
            color: foreground,
            semanticLabel: l10n.railOperatingNotices,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (index, alert) in shown.indexed) ...[
                  if (index > 0) const SizedBox(height: 6),
                  Text(
                    alert.title,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: foreground,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Disclosure header that hides the departures a user can no longer catch.
///
/// A full day of 臺北→臺中 is ~65 trains; by early evening ~45 have gone, so
/// showing them all greyed means opening the app to a wall of grey. Collapsed,
/// the first visible row is the next catchable train — which also removes any
/// need for scroll-to-first machinery.
class PastTrainsDisclosure extends StatelessWidget {
  const PastTrainsDisclosure({
    required this.count,
    required this.expanded,
    required this.onToggle,
    super.key,
  });

  final int count;
  final bool expanded;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    return InkWell(
      onTap: onToggle,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
        child: Row(
          children: [
            AppContentTransition(
              state: expanded,
              child: Icon(
                expanded
                    ? Icons.expand_more_rounded
                    : Icons.chevron_right_rounded,
                size: 20,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                expanded
                    ? l10n.railHideDeparted(count)
                    : l10n.railShowDeparted(count),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
