import 'dart:math' as math;
import 'dart:ui';

/// Relative luminance contrast for opaque surfaces.
double colorContrast(Color a, Color b) {
  final x = a.computeLuminance() + .05;
  final y = b.computeLuminance() + .05;
  return math.max(x, y) / math.min(x, y);
}

Color legibleInk(Color background, Color preferred) {
  if (colorContrast(background, preferred) >= 4.5) return preferred;
  const white = Color(0xffffffff);
  return colorContrast(background, white) >= 4.5
      ? white
      : const Color(0xff000000);
}
