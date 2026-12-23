import 'package:flutter/material.dart';

import 'models.dart';

/// The clock the seasonal theme reads. Tests pin it, so that nothing they
/// render depends on the month they happen to run in.
DateTime Function() seasonalClock = DateTime.now;

/// When the Christmas theme is on offer, and what it looks like.
abstract final class ChristmasTheme {
  /// The theme and its switch are there for the whole of December.
  static bool isSeason(DateTime now) => now.month == DateTime.december;

  /// The home card stops asking once Christmas Day is over.
  static bool isPromptWindow(DateTime now) => isSeason(now) && now.day <= 25;

  static bool isChristmasDay(DateTime now) => isSeason(now) && now.day == 25;

  /// Only ever on for the December it was switched on in.
  static bool isActive(AppSettings settings, [DateTime? now]) {
    final at = now ?? seasonalClock();
    return isSeason(at) && settings.christmasThemeYear == at.year;
  }

  /// Nobody is asked twice in one December, whatever they answered.
  static bool shouldPrompt(AppSettings settings, [DateTime? now]) {
    final at = now ?? seasonalClock();
    return isPromptWindow(at) &&
        settings.christmasPromptYear != at.year &&
        settings.christmasThemeYear != at.year;
  }

  static const _pine = Color(0xFF1F7A4D);
  static const _berry = Color(0xFFC0392B);

  /// The home card wears the same deep pine in light and dark, so it reads as
  /// an invitation rather than as one more list row.
  static final ColorScheme promptScheme = ColorScheme.fromSeed(
    seedColor: _pine,
    brightness: Brightness.dark,
    dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
  );

  /// Pine green leads. Arrival badges already mean "here now" with red, so red
  /// only comes in as the accent.
  static ColorScheme colorScheme(Brightness brightness) {
    // Left at the default variant, so that pages keep the pale wash they have
    // under any other colour.
    final green = ColorScheme.fromSeed(
      seedColor: _pine,
      brightness: brightness,
    );
    final red = ColorScheme.fromSeed(
      seedColor: _berry,
      brightness: brightness,
      dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
    );
    return green.copyWith(
      tertiary: red.primary,
      onTertiary: red.onPrimary,
      tertiaryContainer: red.primaryContainer,
      onTertiaryContainer: red.onPrimaryContainer,
      tertiaryFixed: red.primaryFixed,
      tertiaryFixedDim: red.primaryFixedDim,
      onTertiaryFixed: red.onPrimaryFixed,
      onTertiaryFixedVariant: red.onPrimaryFixedVariant,
    );
  }
}
