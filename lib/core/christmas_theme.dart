import 'package:flutter/material.dart';

import 'models.dart';

/// The clock the seasonal theme reads. Tests pin it, so that nothing they
/// render depends on the month they happen to run in.
DateTime Function() seasonalClock = DateTime.now;

/// Christmas colours end on the 25th. Snow lasts through the following January.
abstract final class ChristmasTheme {
  static bool isSeason(DateTime now) =>
      now.month == DateTime.december && now.day <= 25;

  static bool isSnowSeason(DateTime now) =>
      now.month == DateTime.december || now.month == DateTime.january;

  /// A winter is named for its December, so New Year's Day does not reset
  /// either switch or show another notification.
  static int winterYear(DateTime now) =>
      now.month == DateTime.january ? now.year - 1 : now.year;

  static bool isActive(AppSettings settings, [DateTime? now]) {
    final at = now ?? seasonalClock();
    return settings.hasCompletedOnboarding &&
        isSeason(at) &&
        settings.christmasThemeOffYear != at.year;
  }

  static bool isSnowActive(AppSettings settings, [DateTime? now]) {
    final at = now ?? seasonalClock();
    return settings.hasCompletedOnboarding &&
        isSnowSeason(at) &&
        settings.winterSnowOffYear != winterYear(at);
  }

  static const _pine = Color(0xFF1F7A4D);
  static const _berry = Color(0xFFC0392B);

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
