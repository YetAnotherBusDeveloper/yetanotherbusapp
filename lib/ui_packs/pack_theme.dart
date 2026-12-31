import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/readability.dart';
import 'pack.dart';

/// Scoped to pack surfaces, never attached to the app or its security UI.
/// Like the look extension in #178, this holds roles Material doesn't expose.
class PackInk extends ThemeExtension<PackInk> {
  const PackInk(this.style, this.header, this.headerText);

  final PackTheme style;
  final List<Color> header;
  final Color headerText;

  @override
  PackInk copyWith({
    PackTheme? style,
    List<Color>? header,
    Color? headerText,
  }) => PackInk(
    style ?? this.style,
    header ?? this.header,
    headerText ?? this.headerText,
  );

  @override
  PackInk lerp(PackInk? other, double t) => t < .5 ? this : other ?? this;
}

Color? _readable(Iterable<Color?> options, List<Color> on) {
  for (final value in options) {
    if (value != null && on.every((bg) => colorContrast(value, bg) >= 4.5)) {
      return value;
    }
  }
  return null;
}

// For each interpolated opaque color the luminance is bounded by the RGB
// channel minima and maxima of the gradient. Checking this whole range avoids
// the "white on yellow halfway through a gradient" failure of endpoint tests.
Color? _gradientInk(List<Color> colors, Color? preferred) {
  if (colors.isEmpty) return null;
  Color bound(Color a, Color b, int Function(int, int) select) {
    int channel(int shift) =>
        select((a.toARGB32() >> shift) & 255, (b.toARGB32() >> shift) & 255);
    return Color.fromARGB(255, channel(16), channel(8), channel(0));
  }

  var lowest = colors.first.computeLuminance();
  var highest = lowest;
  for (var i = 1; i < colors.length; i++) {
    var previous = colors[i - 1];
    // Smaller bounds avoid rejecting a readable gradient just because two
    // different stops have their maxima in different color channels.
    for (var j = 1; j <= 8; j++) {
      final next = Color.lerp(colors[i - 1], colors[i], j / 8)!;
      lowest = math.min(
        lowest,
        bound(previous, next, math.min).computeLuminance(),
      );
      highest = math.max(
        highest,
        bound(previous, next, math.max).computeLuminance(),
      );
      previous = next;
    }
  }
  for (final color in [preferred, Colors.white, Colors.black]) {
    if (color == null) continue;
    final value = color.computeLuminance();
    if ((value + .05) / (highest + .05) >= 4.5 ||
        (lowest + .05) / (value + .05) >= 4.5) {
      return color;
    }
  }
  return null;
}

extension PackStyle on PackTheme {
  DepartureStyle rowStyle(DepartureLayout layout, DepartureTimeStyle times) => (
    layout: layout,
    times: times,
    timeRadius: timeRadius?.toDouble(),
    radius: radius,
    borderWidth: borderWidth.toDouble(),
  );

  double get radius =>
      cardRadius?.toDouble() ??
      switch (shape) {
        PackShape.square => 8,
        PackShape.soft => 18,
        PackShape.round => 28,
      };

  double get gap => switch (spacing) {
    PackSpacing.compact => 8,
    PackSpacing.regular => 12,
    PackSpacing.airy => 18,
  };

  BorderSide border(Color color) => borderWidth == 0
      ? BorderSide.none
      : BorderSide(color: color, width: borderWidth.toDouble());

  /// A palette without a seed still needs matching containers, switches and
  /// badges, so its own primary color takes the seed's place.
  ColorScheme colors(ThemeData base) {
    final palette = base.brightness == Brightness.dark ? dark : light;
    final source = seed ?? palette?.colors[PackColor.primary];
    return source == null
        ? base.colorScheme
        : ColorScheme.fromSeed(
            seedColor: Color(source),
            brightness: base.brightness,
          );
  }

  /// Colors for the native bars around a pack, so the page reads as one
  /// surface. Type, shape and scale stay native, and [resolve] has already
  /// replaced every unreadable pair: recovery controls remain legible.
  ThemeData chrome(ThemeData base) {
    final resolved = resolve(base);
    final ground = resolved.scaffoldBackgroundColor;
    final colors = resolved.colorScheme;
    return base.copyWith(
      colorScheme: colors.copyWith(surfaceContainerHigh: colors.surface),
      scaffoldBackgroundColor: ground,
      textTheme: base.textTheme.apply(
        bodyColor: colors.onSurface,
        displayColor: colors.onSurface,
      ),
      appBarTheme: base.appBarTheme.copyWith(
        backgroundColor: ground,
        foregroundColor: colors.onSurface,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
      ),
    );
  }

  /// All user-supplied colors are opaque. Choose a compatible foreground, or
  /// lose the decoration, never the labels. A pack cannot switch system mode.
  ThemeData resolve(ThemeData base) {
    final source = colors(base);
    final night = base.brightness == Brightness.dark;
    final palette = night ? dark : light;
    Color? role(PackColor role) {
      final argb = palette?.colors[role];
      return argb == null ? null : Color(argb);
    }

    final amoled = night && base.scaffoldBackgroundColor == Colors.black;
    final modeInk = night ? Colors.white : Colors.black;
    Color surface(Color? wanted, Color fallback) =>
        wanted != null && colorContrast(wanted, modeInk) >= 4.5
        ? wanted
        : fallback;
    final background = amoled
        ? Colors.black
        : surface(
            role(PackColor.background),
            night ? source.surface : source.surfaceContainer,
          );
    final card = surface(
      role(PackColor.card) ?? role(PackColor.surface),
      night ? source.surfaceContainerHigh : source.surfaceContainerLowest,
    );
    final grounds = [background, card];
    final text =
        _readable([role(PackColor.text), source.onSurface, modeInk], grounds) ??
        modeInk;
    final muted =
        _readable([
          role(PackColor.mutedText),
          source.onSurfaceVariant,
        ], grounds) ??
        text;
    final primary =
        _readable([role(PackColor.primary), source.primary], grounds) ?? text;
    final onPrimary = _readable(
      [role(PackColor.onPrimary), source.onPrimary, Colors.white, Colors.black],
      [primary],
    )!;
    final banner = palette?.header.map(Color.new).toList() ?? const <Color>[];
    final bannerText = _gradientInk(banner, role(PackColor.headerText));
    final ink = PackInk(
      this,
      bannerText == null ? const [] : List.unmodifiable(banner),
      bannerText ?? onPrimary,
    );
    final scheme = source.copyWith(
      primary: primary,
      onPrimary: onPrimary,
      surface: card,
      onSurface: text,
      onSurfaceVariant: muted,
      outlineVariant: role(PackColor.border),
    );
    final family = switch (font) {
      PackFont.system => null,
      PackFont.serif => 'serif',
      PackFont.mono => 'monospace',
    };
    var typography = base.textTheme.apply(
      displayColor: text,
      bodyColor: text,
      fontFamily: family,
      fontFamilyFallback: family == null
          ? null
          : [
              if (font == PackFont.serif) ...const [
                'Times New Roman',
                'Noto Serif TC',
                'Songti TC',
                'PMingLiU',
              ] else ...const ['Menlo', 'Consolas'],
              ?base.textTheme.bodyMedium?.fontFamily,
              'Roboto',
              'Noto Sans TC',
              'PingFang TC',
              'Microsoft JhengHei',
            ],
    );
    if (bold || scale != 100) {
      // ThemeData may still contain unsized styles before localization.
      TextStyle? adjust(TextStyle? style) => style?.copyWith(
        fontSize: style.fontSize == null ? null : style.fontSize! * scale / 100,
        fontWeight: bold ? FontWeight.w700 : null,
      );
      typography = typography.copyWith(
        bodySmall: adjust(typography.bodySmall),
        bodyMedium: adjust(typography.bodyMedium),
        bodyLarge: adjust(typography.bodyLarge),
        titleSmall: adjust(typography.titleSmall),
        titleMedium: adjust(typography.titleMedium),
        titleLarge: adjust(typography.titleLarge),
        headlineLarge: adjust(typography.headlineLarge),
        labelLarge: adjust(typography.labelLarge),
        labelMedium: adjust(typography.labelMedium),
      );
    }
    return base.copyWith(
      colorScheme: scheme,
      scaffoldBackgroundColor: background,
      cardTheme: base.cardTheme.copyWith(color: card),
      textTheme: typography,
      extensions: [...base.extensions.values, ink],
    );
  }
}
