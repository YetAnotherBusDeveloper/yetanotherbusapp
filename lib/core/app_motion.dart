import 'package:flutter/material.dart';

/// Short, non-overshooting transitions. No decorative translation or bobbing,
/// except on the way in: the start of the app on iOS and the first launch.
abstract final class AppMotion {
  static const quick = Duration(milliseconds: 160);
  static const standard = Duration(milliseconds: 220);
  static const curve = Curves.easeInOutCubic;

  static Duration duration(BuildContext context, [Duration value = standard]) =>
      MediaQuery.disableAnimationsOf(context) ? Duration.zero : value;

  /// Whether to leave out movement. iOS reports its Reduce Motion setting
  /// apart from [MediaQueryData.disableAnimations], which covers fades too.
  static bool isReduced(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context) ||
      View.of(context).platformDispatcher.accessibilityFeatures.reduceMotion;

  static const pageTransitions = PageTransitionsTheme(
    builders: {
      TargetPlatform.android: AppFadePageTransitionsBuilder(),
      TargetPlatform.iOS: AppFadePageTransitionsBuilder(),
      TargetPlatform.macOS: AppFadePageTransitionsBuilder(),
      TargetPlatform.windows: AppFadePageTransitionsBuilder(),
      TargetPlatform.linux: AppFadePageTransitionsBuilder(),
      TargetPlatform.fuchsia: AppFadePageTransitionsBuilder(),
    },
  );
}

class AppFadePageTransitionsBuilder extends PageTransitionsBuilder {
  const AppFadePageTransitionsBuilder();

  @override
  Duration get transitionDuration => AppMotion.standard;

  @override
  Duration get reverseTransitionDuration => AppMotion.quick;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return FadeTransition(
      // Shows something right after the tap, where a curve that starts slowly
      // feels like a page that hangs.
      opacity: animation.drive(CurveTween(curve: Curves.easeOutCubic)),
      child: child,
    );
  }
}
