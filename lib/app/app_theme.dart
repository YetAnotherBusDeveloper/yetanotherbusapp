import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_motion.dart';
import '../core/json_theme.dart';
import '../core/models.dart';

/// Carries what a JSON theme says about parts that Flutter has no theme for.
class AppLook extends ThemeExtension<AppLook> {
  const AppLook(this.look);

  final ThemeLook look;

  @override
  AppLook copyWith({ThemeLook? look}) => AppLook(look ?? this.look);

  @override
  AppLook lerp(AppLook? other, double t) => t < .5 ? this : other ?? this;
}

extension ThemeLookOf on ThemeData {
  ThemeLook get look => extension<AppLook>()?.look ?? const ThemeLook();
}

/// The colour that is read best on all of [grounds].
Color readableOnAll(List<Color> grounds) {
  double worst(Color color) => grounds
      .map((ground) => contrastBetween(color, ground))
      .reduce((a, b) => a < b ? a : b);
  const dark = Color(0xFF101416);
  // White, as long as it is fine.
  return worst(Colors.white) >= 3 || worst(Colors.white) >= worst(dark)
      ? Colors.white
      : dark;
}

/// How a theme colours the title bar of the front page, if it does.
({LinearGradient gradient, Color ink})? homeBarColors(ThemeData theme) {
  final colors = theme.look.headerColors;
  if (colors == null || theme.look.header == HomeHeaderStyle.plain) return null;
  return (
    gradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: colors.length == 1 ? [colors.first, colors.first] : colors,
    ),
    ink: theme.look.headerText ?? readableOnAll(colors),
  );
}

/// The clock and the like in [ink] on a coloured bar.
SystemUiOverlayStyle overlayStyleFor(ThemeData theme, Color ink) {
  final isLight = readableOn(ink) != Colors.white;
  return (theme.appBarTheme.systemOverlayStyle ?? SystemUiOverlayStyle.light)
      .copyWith(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: isLight ? Brightness.light : Brightness.dark,
        statusBarBrightness: isLight ? Brightness.dark : Brightness.light,
      );
}

/// The app's own look, with what the theme in the settings changes about it.
ThemeData buildAppTheme(
  Brightness mode, {
  required AppSettings settings,
  ColorScheme? dynamicColorScheme,
  Color? automaticSeedColor,
}) {
  final look =
      jsonThemeOf(settings.themeSource)?.look(mode) ?? const ThemeLook();
  final background = look.background;
  // A light page is a light theme, whatever the phone is set to.
  final brightness = background == null
      ? mode
      : readableOn(background) == Colors.white
      ? Brightness.dark
      : Brightness.light;
  final isDark = brightness == Brightness.dark;
  final useAmoled = settings.useAmoledDark && isDark && background == null;

  // Automatic color falls back to the system scheme while no image is set.
  final seedColor =
      look.primary ??
      switch (settings.colorSource) {
        AppColorSource.custom => settings.seedColor,
        AppColorSource.automatic => automaticSeedColor,
        AppColorSource.system => null,
      };
  var colorScheme = seedColor != null
      ? ColorScheme.fromSeed(seedColor: seedColor, brightness: brightness)
      : dynamicColorScheme != null &&
            dynamicColorScheme.brightness == brightness
      ? dynamicColorScheme
      : ColorScheme.fromSeed(
          seedColor: const Color(0xFF0B7285),
          brightness: brightness,
        );

  if (useAmoled) {
    colorScheme = colorScheme.copyWith(
      surface: Colors.black,
      surfaceDim: Colors.black,
      surfaceBright: const Color(0xFF1A1A1A),
      surfaceContainerLowest: Colors.black,
      surfaceContainerLow: const Color(0xFF0A0A0A),
      surfaceContainer: const Color(0xFF111111),
      surfaceContainerHigh: const Color(0xFF1A1A1A),
      surfaceContainerHighest: const Color(0xFF222222),
    );
  }
  colorScheme = _withLook(colorScheme, look);

  final Color? scaffoldBackground;
  if (background != null) {
    scaffoldBackground = background;
  } else if (!isDark) {
    scaffoldBackground = const Color(0xFFF5F7F2);
  } else if (useAmoled) {
    scaffoldBackground = Colors.black;
  } else {
    scaffoldBackground = null;
  }

  // When background images are active, apply overlayOpacity to
  // Cards, AppBar, and BottomBar so content remains readable.
  final showsImage = settings.pageBackgroundImagePaths.isNotEmpty && !useAmoled;
  final overlayAlpha = showsImage
      ? settings.overlayOpacity.clamp(0.0, 1.0)
      : 1.0;

  // Use real alpha on component surfaces so the background image remains
  // visible behind AppBar, cards, inputs, and bottom bars.
  final overlaySurface = colorScheme.surface.withValues(alpha: overlayAlpha);
  final plainCard =
      look.card ?? (useAmoled ? const Color(0xFF0A0A0A) : colorScheme.surface);
  final cardColor = showsImage
      ? (look.card ?? colorScheme.surfaceContainer).withValues(
          alpha: overlayAlpha,
        )
      : plainCard;

  final systemIcons = isDark ? Brightness.light : Brightness.dark;
  final cardRadius = look.cardRadius ?? 24;
  final inputRadius = BorderRadius.circular(look.inputRadius ?? 18);
  final borderWidth = look.borderWidth ?? 1;
  BorderSide side(Color color, [double? width]) => borderWidth == 0
      ? BorderSide.none
      : BorderSide(color: color, width: width ?? borderWidth);
  final outline = side(colorScheme.outlineVariant);
  final cardShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(cardRadius),
    side: outline,
  );
  final buttonShape = switch (look.buttonRadius) {
    final radius? => RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(radius),
    ),
    null => null,
  };
  final buttonStyle = buttonShape == null
      ? null
      : ButtonStyle(shape: WidgetStatePropertyAll(buttonShape));

  final result = ThemeData(
    useMaterial3: true,
    pageTransitionsTheme: AppMotion.pageTransitions,
    colorScheme: colorScheme,
    scaffoldBackgroundColor: scaffoldBackground,
    fontFamily: _fontFamily(look.font),
    fontFamilyFallback: _fontFallback(look.font),
    extensions: [AppLook(look)],
    appBarTheme: AppBarTheme(
      centerTitle: false,
      backgroundColor: showsImage ? overlaySurface : Colors.transparent,
      foregroundColor: colorScheme.onSurface,
      elevation: 0,
      // An app bar takes its transparent background for a dark one, and would
      // make the clock white on light pages.
      systemOverlayStyle: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: systemIcons,
        statusBarBrightness: brightness,
        systemNavigationBarColor: scaffoldBackground ?? colorScheme.surface,
        systemNavigationBarDividerColor: Colors.transparent,
        systemNavigationBarIconBrightness: systemIcons,
        systemNavigationBarContrastEnforced: false,
      ),
    ),
    cardTheme: CardThemeData(color: cardColor, elevation: 0, shape: cardShape),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: showsImage ? overlaySurface : plainCard,
      border: OutlineInputBorder(
        borderRadius: inputRadius,
        borderSide: outline,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: inputRadius,
        borderSide: outline,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: inputRadius,
        borderSide: BorderSide(color: colorScheme.primary, width: 1.6),
      ),
    ),
    bottomAppBarTheme: BottomAppBarThemeData(
      color: showsImage ? overlaySurface : null,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
    ),
    dialogTheme: look.cardRadius == null
        ? null
        : DialogThemeData(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(cardRadius),
            ),
          ),
    bottomSheetTheme: look.cardRadius == null
        ? null
        : BottomSheetThemeData(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.vertical(
                top: Radius.circular(cardRadius),
              ),
            ),
          ),
    filledButtonTheme: FilledButtonThemeData(style: buttonStyle),
    elevatedButtonTheme: ElevatedButtonThemeData(style: buttonStyle),
    outlinedButtonTheme: OutlinedButtonThemeData(style: buttonStyle),
    textButtonTheme: TextButtonThemeData(style: buttonStyle),
    segmentedButtonTheme: SegmentedButtonThemeData(style: buttonStyle),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      shape: buttonShape,
    ),
    chipTheme: buttonShape == null
        ? null
        : ChipThemeData(
            shape: buttonShape.copyWith(
              side: BorderSide(color: colorScheme.outlineVariant),
            ),
          ),
  );
  if (look.bold == null) return result;
  return result.copyWith(textTheme: _weighted(result.textTheme, look.bold!));
}

ColorScheme _withLook(ColorScheme scheme, ThemeLook look) {
  final primary = look.primary;
  if (primary != null) {
    scheme = scheme.copyWith(
      primary: primary,
      onPrimary: look.onPrimary ?? readableOn(primary),
    );
  } else if (look.onPrimary case final onPrimary?
      when contrastBetween(onPrimary, scheme.primary) >= 3) {
    scheme = scheme.copyWith(onPrimary: onPrimary);
  }

  final background = look.background;
  if (background != null) {
    final isDark = scheme.brightness == Brightness.dark;
    // Levels above the page, for all that floats or stands out.
    Color level(double amount) =>
        Color.lerp(background, isDark ? Colors.white : Colors.black, amount)!;
    scheme = scheme.copyWith(
      surface: isDark ? level(.05) : Color.lerp(background, Colors.white, .6),
      surfaceDim: background,
      surfaceBright: isDark ? level(.16) : background,
      surfaceContainerLowest: background,
      surfaceContainerLow: level(.03),
      surfaceContainer: level(isDark ? .07 : .04),
      surfaceContainerHigh: level(isDark ? .1 : .06),
      surfaceContainerHighest: level(isDark ? .14 : .09),
      surfaceTint: Colors.transparent,
      onSurface: readableOn(background),
      onSurfaceVariant: Color.lerp(readableOn(background), background, .28),
      outline: level(isDark ? .4 : .45),
      outlineVariant: level(isDark ? .18 : .15),
    );
  }
  scheme = scheme.copyWith(surface: look.card);
  if (look.surface case final surface?) {
    final text = look.text ?? scheme.onSurface;
    scheme = scheme.copyWith(
      surfaceContainerLow: surface,
      surfaceContainer: surface,
      surfaceContainerHigh: surface,
      surfaceContainerHighest: Color.lerp(surface, text, .08),
      surfaceTint: Colors.transparent,
    );
  }
  if (look.text case final text?) {
    scheme = scheme.copyWith(
      onSurface: text,
      onSurfaceVariant: Color.lerp(text, scheme.surface, .28),
    );
  }
  if (background != null) {
    // Chips and what is selected, in the colours of the theme.
    Color tint(double amount) =>
        Color.lerp(scheme.surfaceContainerHigh, scheme.primary, amount)!;
    scheme = scheme.copyWith(
      primaryContainer: tint(.2),
      onPrimaryContainer: scheme.onSurface,
      secondaryContainer: tint(.2),
      onSecondaryContainer: scheme.onSurface,
    );
  }
  return scheme.copyWith(
    onSurfaceVariant: look.mutedText,
    outline: look.border,
    outlineVariant: look.border,
    error: look.error,
    onError: look.error == null ? null : readableOn(look.error!),
  );
}

String? _fontFamily(ThemeFont? font) {
  final platform = defaultTargetPlatform;
  final isApple =
      platform == TargetPlatform.iOS || platform == TargetPlatform.macOS;
  return switch (font) {
    null || ThemeFont.system => null,
    ThemeFont.serif =>
      isApple
          ? 'Georgia'
          : platform == TargetPlatform.windows
          ? 'Georgia'
          : 'serif',
    ThemeFont.mono =>
      isApple
          ? 'Menlo'
          : platform == TargetPlatform.windows
          ? 'Consolas'
          : 'monospace',
  };
}

/// These fonts have no Chinese, so say which one goes with them.
List<String>? _fontFallback(ThemeFont? font) => switch (font) {
  ThemeFont.serif => const [
    'Songti TC',
    'Noto Serif CJK TC',
    'Noto Serif TC',
    'PMingLiU',
    'serif',
  ],
  ThemeFont.mono => const [
    'PingFang TC',
    'Noto Sans Mono CJK TC',
    'Microsoft JhengHei',
    'monospace',
  ],
  _ => null,
};

TextTheme _weighted(TextTheme text, bool isBold) {
  TextStyle? weigh(TextStyle? style, FontWeight bold) =>
      style?.copyWith(fontWeight: isBold ? bold : FontWeight.w400);
  const body = FontWeight.w600, title = FontWeight.w800;
  return text.copyWith(
    displayLarge: weigh(text.displayLarge, title),
    displayMedium: weigh(text.displayMedium, title),
    displaySmall: weigh(text.displaySmall, title),
    headlineLarge: weigh(text.headlineLarge, title),
    headlineMedium: weigh(text.headlineMedium, title),
    headlineSmall: weigh(text.headlineSmall, title),
    titleLarge: weigh(text.titleLarge, title),
    titleMedium: weigh(text.titleMedium, title),
    titleSmall: weigh(text.titleSmall, title),
    bodyLarge: weigh(text.bodyLarge, body),
    bodyMedium: weigh(text.bodyMedium, body),
    bodySmall: weigh(text.bodySmall, body),
    labelLarge: weigh(text.labelLarge, title),
    labelMedium: weigh(text.labelMedium, title),
    labelSmall: weigh(text.labelSmall, title),
  );
}
