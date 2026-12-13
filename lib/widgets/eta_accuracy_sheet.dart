import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/eta_accuracy.dart';
import '../l10n/app_localizations.dart';

const _minStripDomainSeconds = 240;
const _maxStripDomainSeconds = 900;

/// 早 2 分 / 準時 / 晚 1 分 for an error in seconds (actual minus shown).
String formatEtaAccuracyOffset(AppLocalizations l10n, int seconds) {
  final minutes = (seconds / 60).round();
  if (minutes == 0) {
    return l10n.etaAccuracyOnTime;
  }
  return minutes < 0
      ? l10n.etaAccuracyEarly(-minutes)
      : l10n.etaAccuracyLate(minutes);
}

/// Where eight buses in ten arrived for [band], e.g. 早 2 分～晚 1 分.
String formatEtaAccuracyRange(AppLocalizations l10n, EtaAccuracyBand band) {
  final from = formatEtaAccuracyOffset(l10n, band.p10);
  final to = formatEtaAccuracyOffset(l10n, band.p90);
  return from == to ? from : l10n.etaAccuracyRange(from, to);
}

/// The shown-ETA range of [band], e.g. 5–10 分.
String formatEtaAccuracyBandLabel(
  AppLocalizations l10n,
  EtaAccuracyBand band,
) => l10n.etaAccuracyBandLabel(
  band.minSeconds ~/ 60,
  (band.maxSeconds + 59) ~/ 60,
);

/// How far the range strips reach on each side of "on time": four minutes,
/// or as far as the widest reliable band needs in steps of two minutes. All
/// strips of a direction share it so they can be compared.
int etaAccuracyStripDomainSeconds(PathEtaAccuracy path) {
  var reach = 0;
  for (final band in path.bands) {
    if (band.isReliable) {
      reach = math.max(reach, math.max(band.p10.abs(), band.p90.abs()));
    }
  }
  final stepped = ((reach + 119) ~/ 120) * 120;
  return stepped.clamp(_minStripDomainSeconds, _maxStripDomainSeconds);
}

Future<void> showEtaAccuracySheet(
  BuildContext context, {
  required Widget title,
  required String subtitle,
  required PathEtaAccuracy path,
  required int windowDays,
  int? Function(DateTime now)? shownSecondsAt,
}) {
  // Keep the opening estimate for the plan. Age only the "now" label until
  // the source expires or no longer belongs to the same historical band.
  final openedAt = DateTime.now();
  final initial = shownSecondsAt?.call(openedAt);
  final band = initial == null || initial < 60 ? null : path.bandFor(initial);
  Stream<int?> minutes() async* {
    if (band == null || !band.isReliable || shownSecondsAt == null) return;
    const interval = Duration(seconds: 1);
    await for (final tick in Stream.periodic(interval, (i) => i + 1)) {
      // Route refreshes pause behind the sheet; also allow for missed ticks
      // when the app returns from the background.
      final tickAt = openedAt.add(interval * tick);
      final now = DateTime.now();
      final remaining = shownSecondsAt(now.isAfter(tickAt) ? now : tickAt);
      if (remaining == null || remaining < 60 || !band.contains(remaining)) {
        yield null;
        return;
      }
      yield remaining ~/ 60;
    }
  }

  final clock = minutes().distinct();
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetContext) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: StreamBuilder<int?>(
          stream: clock,
          initialData: initial == null ? null : initial ~/ 60,
          builder: (context, snapshot) => EtaAccuracySheet(
            title: title,
            subtitle: subtitle,
            path: path,
            windowDays: windowDays,
            shownSeconds: snapshot.hasData ? initial : null,
            currentMinutes: snapshot.data,
          ),
        ),
      ),
    ),
  );
}

/// One direction's ETA accuracy: a headline for the band that matters to the
/// rider, then every band as its figures over a range strip.
class EtaAccuracySheet extends StatelessWidget {
  const EtaAccuracySheet({
    required this.title,
    required this.subtitle,
    required this.path,
    required this.windowDays,
    this.shownSeconds,
    this.currentMinutes,
    super.key,
  });

  final Widget title;
  final String subtitle;
  final PathEtaAccuracy path;
  final int windowDays;

  /// The tapped stop's estimate when the panel opened, while still usable.
  final int? shownSeconds;
  final int? currentMinutes;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final l10n = AppLocalizations.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: cs.onSurfaceVariant,
      height: 1.35,
    );
    final shown = shownSeconds;
    final headline = path.headlineBand(shown);
    final plan = path.planningWindow(shown);
    // Under a minute the badge counts seconds; "now 0 min" would say nothing.
    final current = shown == null || shown < 60 ? null : path.bandFor(shown);
    final showsCurrent = current != null && identical(headline, current);
    final domain = etaAccuracyStripDomainSeconds(path);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        DefaultTextStyle.merge(
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w700,
          ),
          child: title,
        ),
        Text(subtitle, style: muted),
        if (headline != null) ...[
          const SizedBox(height: 18),
          Text(
            showsCurrent
                ? l10n.etaAccuracyShownBandNow(
                    formatEtaAccuracyBandLabel(l10n, headline),
                    currentMinutes ?? shown! ~/ 60,
                  )
                : l10n.etaAccuracyShownBand(
                    formatEtaAccuracyBandLabel(l10n, headline),
                  ),
            key: const ValueKey('eta-accuracy-headline-band'),
            style: theme.textTheme.labelLarge?.copyWith(
              color: cs.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            l10n.etaAccuracyActual(formatEtaAccuracyRange(l10n, headline)),
            key: const ValueKey('eta-accuracy-headline'),
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
        if (plan != null) ...[
          const SizedBox(height: 10),
          Text(
            l10n.etaPlanningMedian(
              plan.arrivals,
              math.max(1, (plan.medianSeconds / 60).round()),
            ),
            key: const ValueKey('eta-planning-median'),
            style: muted,
          ),
          Text(
            plan.readySeconds < 60
                ? l10n.etaPlanningReadyNow
                : l10n.etaPlanningReady(plan.readySeconds ~/ 60),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: cs.primary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
        const SizedBox(height: 18),
        ExcludeSemantics(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: _rowInset),
            child: Row(
              children: [
                Text(l10n.etaAccuracyColumnShown, style: muted),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    l10n.etaAccuracyColumnActual,
                    style: muted,
                    textAlign: TextAlign.end,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 2),
        for (final band in path.bands)
          _BandRow(
            band: band,
            domainSeconds: domain,
            highlighted: showsCurrent && identical(band, current),
          ),
        // The strips' shared axis, under them as on a chart.
        ExcludeSemantics(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(_rowInset, 2, _rowInset, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    formatEtaAccuracyOffset(l10n, -domain),
                    key: const ValueKey('eta-accuracy-axis-early'),
                    style: muted,
                  ),
                ),
                Text(l10n.etaAccuracyOnTime, style: muted),
                Expanded(
                  child: Text(
                    formatEtaAccuracyOffset(l10n, domain),
                    key: const ValueKey('eta-accuracy-axis-late'),
                    style: muted,
                    textAlign: TextAlign.end,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        ExcludeSemantics(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: _rowInset),
            child: Wrap(
              spacing: 14,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _LegendItem(
                  swatch: Container(
                    width: 22,
                    height: 8,
                    decoration: BoxDecoration(
                      color: _rangeColor(cs),
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                  label: l10n.etaAccuracyLegendRange,
                  style: muted,
                ),
                _LegendItem(
                  swatch: Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: cs.primary,
                      shape: BoxShape.circle,
                    ),
                  ),
                  label: l10n.etaAccuracyLegendTypical,
                  style: muted,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text(l10n.etaAccuracyFootnote(windowDays, path.arrivals), style: muted),
      ],
    );
  }
}

/// Rows are inset so the highlighted one has room for its tint; everything
/// that lines up with the strips shares the inset.
const _rowInset = 8.0;

Color _rangeColor(ColorScheme cs) => cs.primary.withValues(alpha: 0.38);

/// One band: what the app showed and where the buses came, over the strip
/// that draws it. Stacked rather than side by side so the strip keeps the
/// sheet's full width on a narrow phone and with large text.
class _BandRow extends StatelessWidget {
  const _BandRow({
    required this.band,
    required this.domainSeconds,
    required this.highlighted,
  });

  final EtaAccuracyBand band;
  final int domainSeconds;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final l10n = AppLocalizations.of(context);
    final reliable = band.isReliable;
    // What the strip is drawn on: the sheet, tinted on the highlighted row.
    final highlight = cs.secondaryContainer.withValues(alpha: 0.6);
    final surface = highlighted
        ? Color.alphaBlend(highlight, cs.surfaceContainerLow)
        : cs.surfaceContainerLow;
    return MergeSemantics(
      child: Container(
        key: ValueKey('eta-accuracy-band-${band.minSeconds}'),
        margin: const EdgeInsets.symmetric(vertical: 2),
        padding: const EdgeInsets.fromLTRB(_rowInset, 6, _rowInset, 4),
        decoration: highlighted
            ? BoxDecoration(
                color: highlight,
                borderRadius: BorderRadius.circular(12),
              )
            : null,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  formatEtaAccuracyBandLabel(l10n, band),
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    reliable
                        ? formatEtaAccuracyRange(l10n, band)
                        : l10n.etaAccuracyNotEnough,
                    textAlign: TextAlign.end,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: reliable ? FontWeight.w600 : FontWeight.w400,
                      color: reliable ? cs.onSurface : cs.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
            ExcludeSemantics(
              child: SizedBox(
                height: 20,
                width: double.infinity,
                child: CustomPaint(
                  painter: _RangeStripPainter(
                    band: reliable ? band : null,
                    domainSeconds: domainSeconds,
                    range: _rangeColor(cs),
                    typical: cs.primary,
                    track: cs.outlineVariant,
                    zero: cs.outline,
                    ring: surface,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LegendItem extends StatelessWidget {
  const _LegendItem({
    required this.swatch,
    required this.label,
    required this.style,
  });

  final Widget swatch;
  final String label;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        swatch,
        const SizedBox(width: 6),
        Flexible(child: Text(label, style: style)),
      ],
    );
  }
}

/// A hairline track with "on time" marked, the p10–p90 range as a thin bar and
/// the median as a dot. Values past the domain are pinned to its edge; the
/// figure over the strip still states them exactly.
class _RangeStripPainter extends CustomPainter {
  const _RangeStripPainter({
    required this.band,
    required this.domainSeconds,
    required this.range,
    required this.typical,
    required this.track,
    required this.zero,
    required this.ring,
  });

  final EtaAccuracyBand? band;
  final int domainSeconds;
  final Color range;
  final Color typical;
  final Color track;
  final Color zero;
  final Color ring;

  @override
  void paint(Canvas canvas, Size size) {
    final mid = size.height / 2;
    final half = size.width / 2;
    double x(int seconds) =>
        half +
        seconds.clamp(-domainSeconds, domainSeconds) / domainSeconds * half;

    canvas.drawRect(
      Rect.fromLTWH(0, mid - 0.5, size.width, 1),
      Paint()..color = track,
    );
    canvas.drawRect(
      Rect.fromLTWH(half - 0.5, 2, 1, size.height - 4),
      Paint()..color = zero,
    );
    final band = this.band;
    if (band == null) {
      return;
    }
    // A range narrower than the dot still shows as a range.
    final left = math.min(x(band.p10), x(band.p50) - 4);
    final right = math.max(x(band.p90), x(band.p50) + 4);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTRB(left, mid - 4, right, mid + 4),
        const Radius.circular(4),
      ),
      Paint()..color = range,
    );
    final centre = Offset(x(band.p50), mid);
    canvas.drawCircle(centre, 7, Paint()..color = ring);
    canvas.drawCircle(centre, 5, Paint()..color = typical);
  }

  @override
  bool shouldRepaint(_RangeStripPainter oldDelegate) =>
      oldDelegate.band != band ||
      oldDelegate.domainSeconds != domainSeconds ||
      oldDelegate.range != range ||
      oldDelegate.typical != typical ||
      oldDelegate.track != track ||
      oldDelegate.zero != zero ||
      oldDelegate.ring != ring;
}

/// The route page's one-line notice for a direction whose buses tend to come
/// early or late. Tapping it opens the direction's [EtaAccuracySheet].
class EtaAccuracyNoticeCard extends StatelessWidget {
  const EtaAccuracyNoticeCard({
    required this.notice,
    required this.onTap,
    super.key,
  });

  final EtaAccuracyNotice notice;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final l10n = AppLocalizations.of(context);
    final early = notice.kind == EtaAccuracyNoticeKind.early;
    return Material(
      color: cs.tertiaryContainer,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
          child: Row(
            children: [
              Icon(
                early
                    ? Icons.directions_run_rounded
                    : Icons.hourglass_bottom_rounded,
                size: 20,
                color: cs.onTertiaryContainer,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  early
                      ? l10n.etaAccuracyNoticeEarly(notice.minutes)
                      : l10n.etaAccuracyNoticeLate(notice.minutes),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: cs.onTertiaryContainer,
                    fontWeight: FontWeight.w600,
                    height: 1.3,
                  ),
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: cs.onTertiaryContainer,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
