import 'package:flutter/material.dart';

import '../app/app_theme.dart';
import '../core/models.dart';
import '../l10n/app_localizations.dart';

/// The time until a bus comes, as large plain text: a big number with a small
/// unit. Orange when it is time to go, and red when the bus is there.
class BusMinutes extends StatelessWidget {
  const BusMinutes({
    required this.stop,
    this.size = 34,
    this.showSeconds = false,
    this.isLoading = false,
    this.color,
    super.key,
  });

  final StopInfo stop;

  /// Of the digits.
  final double size;
  final bool showSeconds;
  final bool isLoading;

  /// Instead of the one that says how soon the bus comes.
  final Color? color;

  static final _parts = RegExp(r'\d+|\D+');

  static Color colorFor(int? seconds, ThemeData theme) {
    final themed = theme.look.timeColor(seconds);
    if (themed != null) return themed;
    final isDark = theme.brightness == Brightness.dark;
    if (seconds == null) return theme.colorScheme.onSurfaceVariant;
    if (seconds < 60) {
      return isDark ? const Color(0xFFFF7B6E) : const Color(0xFFC02619);
    }
    if (seconds < 180) {
      return isDark ? const Color(0xFFFFA94D) : const Color(0xFFB45309);
    }
    return theme.colorScheme.onSurface;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final hasMessage = stop.msg?.trim().isNotEmpty == true;
    final seconds = hasMessage ? null : effectiveStopEtaSeconds(stop);
    final text = isLoading
        ? '…'
        : seconds != null && seconds > 0 && seconds < 60 && !showSeconds
        ? l10n.homeBusDue
        : buildEtaPresentation(
            stop,
            alwaysShowSeconds: showSeconds,
            arrivingText: l10n.etaArriving,
            secondsText: l10n.etaSeconds,
            minutesText: l10n.etaMinutes,
            minutesSecondsText: l10n.etaMinutesSeconds,
          ).text.replaceAll('\n', '');
    // Two numbers, or words instead of one, take more room.
    final isShort = _parts.allMatches(text).length > 1;
    final digits = !isShort
        ? size * .62
        : showSeconds && (seconds ?? 0) >= 60
        ? size * .72
        : size;
    final style = theme.textTheme.headlineMedium!.copyWith(
      height: 1.1,
      fontWeight: FontWeight.w800,
      color: color ?? colorFor(seconds, theme),
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Text.rich(
      TextSpan(
        children: [
          if (isShort)
            for (final RegExpMatch(:start, :end) in _parts.allMatches(text))
              TextSpan(
                text: text.substring(start, end),
                style: TextStyle(
                  fontSize: int.tryParse(text.substring(start, end)) != null
                      ? digits
                      : digits * .62,
                ),
              )
          else
            TextSpan(text: text),
        ],
      ),
      maxLines: 1,
      style: style.copyWith(fontSize: digits),
    );
  }
}
