import 'dart:async';

import 'package:flutter/material.dart';

import '../core/departure_style.dart';
import '../core/readability.dart';
import '../core/models.dart';
import '../core/app_motion.dart';
import '../l10n/app_localizations.dart';

class EtaBadge extends StatefulWidget {
  const EtaBadge({
    required this.stop,
    required this.alwaysShowSeconds,
    this.size = 58,
    this.isLoading = false,
    this.style,
    this.refreshFraction,
    super.key,
  });

  final StopInfo stop;
  final bool alwaysShowSeconds;
  final double size;
  final bool isLoading;
  final DepartureStyle? style;
  final double? refreshFraction;

  @override
  State<EtaBadge> createState() => _EtaBadgeState();
}

class _EtaBadgeState extends State<EtaBadge> {
  Timer? _expiryTimer;

  @override
  void initState() {
    super.initState();
    _scheduleExpiry();
  }

  @override
  void didUpdateWidget(EtaBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.stop != widget.stop) _scheduleExpiry();
  }

  void _scheduleExpiry() {
    _expiryTimer?.cancel();
    final updatedAt = stopRealtimeUpdatedAt(widget.stop);
    if (updatedAt == null) return;
    final remaining = updatedAt
        .add(maxRealtimeStopAge)
        .difference(DateTime.now());
    if (remaining.isNegative) return;
    // One expiry notification, not a per-stop polling loop. The stale state
    // must become visible even while the parent is waiting for network recovery.
    _expiryTimer = Timer(remaining + const Duration(milliseconds: 1), () {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _expiryTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final stop = widget.stop;
    final alwaysShowSeconds = widget.alwaysShowSeconds;
    final size = widget.size;
    final isLoading = widget.isLoading;
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final eta = buildEtaPresentation(
      stop,
      alwaysShowSeconds: alwaysShowSeconds,
      brightness: theme.brightness,
      colorScheme: theme.colorScheme,
      arrivingText: l10n.etaArriving,
      secondsText: l10n.etaSeconds,
      minutesText: l10n.etaMinutes,
      minutesSecondsText: l10n.etaMinutesSeconds,
    );
    final style = widget.style;
    final ring = style?.times == DepartureTimeStyle.ring;
    final plain = style?.times == DepartureTimeStyle.plain;
    // Packs lead with the number; the native list keeps its compact label.
    final fontSize = size * (style == null ? .24 : .3);
    final base = isLoading
        ? theme.colorScheme.surfaceContainerHighest
        : eta.backgroundColor;
    final ink = isLoading
        ? theme.colorScheme.onSurfaceVariant
        : eta.foregroundColor;
    // Plain times sit on a card or directly on the page.
    final face = ring || plain
        ? _standaloneInk(base, theme.colorScheme, [
            theme.colorScheme.surface,
            if (plain) theme.scaffoldBackgroundColor,
          ])
        : null;
    final foreground = style == null ? ink : face ?? legibleInk(base, ink);
    final radius = (style?.timeRadius ?? size * (ring ? .5 : .31)).clamp(
      0.0,
      size / 2,
    );
    final remaining = widget.refreshFraction;
    final text = isLoading ? l10n.etaLoading : eta.text;
    final label = AnimatedSwitcher(
      duration: AppMotion.duration(context),
      switchInCurve: AppMotion.curve,
      switchOutCurve: AppMotion.curve,
      child: _EtaBadgeText(
        key: ValueKey((isLoading, text)),
        text: text,
        numeralScale: style == null
            ? null
            : plain
            ? 1.8
            : 1.45,
        style: TextStyle(
          color: foreground,
          fontWeight: FontWeight.w700,
          fontSize: fontSize,
          height: 1.1,
        ),
      ),
    );

    final updatedAt = stopRealtimeUpdatedAt(stop);
    return Tooltip(
      message: updatedAt == null
          ? ''
          : l10n.etaLastUpdated(
              updatedAt.toLocal().toString().split('.').first,
            ),
      child: AnimatedContainer(
        duration: AppMotion.duration(context),
        curve: AppMotion.curve,
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: plain
              ? Colors.transparent
              : ring
              ? theme.colorScheme.surface
              : base,
          borderRadius: BorderRadius.circular(radius),
          border: ring ? Border.all(color: face!, width: 2) : null,
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: size * 0.08),
          // Progress follows the existing one-second clock; no second timer
          // or frame-by-frame animation for a row of stops.
          child: ring && remaining != null && !AppMotion.isReduced(context)
              ? Stack(
                  alignment: Alignment.center,
                  fit: StackFit.expand,
                  children: [
                    label,
                    Align(
                      alignment: const Alignment(0, .78),
                      child: SizedBox(
                        width: size * .45 * remaining.clamp(0.0, 1.0),
                        height: 2,
                        child: ColoredBox(color: foreground),
                      ),
                    ),
                  ],
                )
              : label,
        ),
      ),
    );
  }

  // Keep the host's red/orange urgency cues when removing the badge fill.
  // A light background may need a darker shade of the same warning color.
  Color _standaloneInk(Color base, ColorScheme colors, List<Color> grounds) {
    if (base == colors.surfaceContainerHighest) return colors.onSurfaceVariant;
    if (base == colors.primaryContainer) return colors.primary;
    for (final step in [0.0, .25, .5, .75]) {
      final candidate = Color.lerp(base, colors.onSurface, step)!;
      if (grounds.every((ground) => colorContrast(candidate, ground) >= 4.5)) {
        return candidate;
      }
    }
    return colors.onSurface;
  }
}

/// A generic ETA badge that accepts seconds directly.
/// Useful for metro, rail, and other transit systems.
class GenericEtaBadge extends StatelessWidget {
  const GenericEtaBadge({
    required this.seconds,
    this.message,
    this.size = 58,
    this.darkBackground = false,
    super.key,
  });

  final int? seconds;
  final String? message;
  final double size;
  final bool darkBackground;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final eta = buildGenericEtaPresentation(
      seconds: seconds,
      message: message,
      brightness: theme.brightness,
      colorScheme: theme.colorScheme,
      arrivingText: l10n.etaArriving,
      secondsText: l10n.etaSeconds,
      minutesText: l10n.etaMinutes,
    );
    final fontSize = size * 0.24;
    final backgroundColor = darkBackground
        ? _darkenEtaColor(eta.backgroundColor)
        : eta.backgroundColor;

    return AnimatedContainer(
      duration: AppMotion.duration(context),
      curve: AppMotion.curve,
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(size * 0.31),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: size * 0.08),
        child: AnimatedSwitcher(
          duration: AppMotion.duration(context),
          switchInCurve: AppMotion.curve,
          switchOutCurve: AppMotion.curve,
          child: _EtaBadgeText(
            key: ValueKey(eta.text),
            text: eta.text,
            style: TextStyle(
              color: darkBackground ? Colors.white : eta.foregroundColor,
              fontWeight: FontWeight.w700,
              fontSize: fontSize,
              height: 1.1,
            ),
          ),
        ),
      ),
    );
  }
}

class _EtaBadgeText extends StatelessWidget {
  const _EtaBadgeText({
    required this.text,
    required this.style,
    this.numeralScale,
    super.key,
  });

  static final _amount = RegExp(r'^(\d+)(\D+)$');

  final String text;

  /// Enlarges the number of a "6 min" label over its unit.
  final double? numeralScale;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final hasNewline = text.contains('\n');
    final amount = numeralScale == null ? null : _amount.firstMatch(text);
    if (amount != null) {
      final size = style.fontSize!;
      return FittedBox(
        fit: BoxFit.scaleDown,
        child: Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: amount[1],
                style: TextStyle(
                  fontSize: size * numeralScale!,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              TextSpan(
                text: amount[2],
                style: TextStyle(fontSize: size * .8),
              ),
            ],
          ),
          softWrap: false,
          maxLines: 1,
          style: style.copyWith(height: 1),
        ),
      );
    }
    final isSingleToken = !text.contains(RegExp(r'\s'));
    if (isSingleToken || hasNewline) {
      return FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          text,
          textAlign: TextAlign.center,
          softWrap: false,
          maxLines: hasNewline ? 2 : 1,
          style: style,
        ),
      );
    }
    return Text(
      text,
      textAlign: TextAlign.center,
      softWrap: true,
      maxLines: 2,
      style: style,
    );
  }
}

Color _darkenEtaColor(Color color) {
  final hsl = HSLColor.fromColor(color);
  const maximumLightness = 0.32;
  if (hsl.lightness <= maximumLightness) {
    return color;
  }
  return hsl.withLightness(maximumLightness).toColor();
}

/// Build ETA presentation from raw seconds.
EtaPresentation buildGenericEtaPresentation({
  required int? seconds,
  String? message,
  Brightness brightness = Brightness.light,
  ColorScheme? colorScheme,
  String arrivingText = '進站中',
  String Function(int seconds)? secondsText,
  String Function(int minutes)? minutesText,
}) {
  final isDark = brightness == Brightness.dark;
  final cs = colorScheme;

  if (message != null && message.isNotEmpty) {
    return EtaPresentation(
      text: formatEtaBadgeText(message),
      backgroundColor:
          cs?.primaryContainer ??
          (isDark ? const Color(0xFF16383D) : Colors.teal.shade50),
      foregroundColor:
          cs?.onPrimaryContainer ??
          (isDark ? const Color(0xFFBEECEF) : Colors.teal.shade900),
    );
  }

  if (seconds == null) {
    return EtaPresentation(
      text: '--',
      backgroundColor: cs?.surfaceContainerHighest ?? const Color(0xFF364152),
      foregroundColor: cs?.onSurfaceVariant ?? const Color(0xFFD8E2F1),
    );
  }

  if (seconds <= 0) {
    return EtaPresentation(
      text: arrivingText,
      backgroundColor: Colors.red.shade800,
      foregroundColor: Colors.white,
    );
  }

  if (seconds < 60) {
    // For metro, show "即將到站" instead of exact seconds
    return EtaPresentation(
      text: secondsText?.call(seconds) ?? '$seconds秒',
      backgroundColor: Colors.red.shade600,
      foregroundColor: Colors.white,
    );
  }

  final minutes = seconds ~/ 60;
  final urgent = minutes < 3;

  return EtaPresentation(
    text: minutesText?.call(minutes) ?? '$minutes分',
    backgroundColor: urgent
        ? Colors.orange.shade700
        : (cs?.primary ??
              (isDark ? const Color(0xFF233A41) : const Color(0xFFE2F4F1))),
    foregroundColor: urgent
        ? Colors.white
        : (cs?.onSurface ??
              (isDark ? const Color(0xFFD7F1F3) : const Color(0xFF0D4E57))),
  );
}
