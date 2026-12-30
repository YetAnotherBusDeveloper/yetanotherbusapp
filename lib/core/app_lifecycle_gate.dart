import 'package:flutter/widgets.dart';

/// Whether the app is currently out of sight (screen off, another app on top).
///
/// A running trip monitor keeps the process alive in the background, and a
/// `Timer.periodic` keeps firing there: repaint ticks nobody sees and network
/// refreshes nobody reads, which cost battery for nothing. Periodic work that
/// only matters while the screen is visible should return early when this is
/// true. `inactive` counts as visible (a dialog or the app switcher is over
/// the app, not instead of it), and an unknown state is treated as visible.
bool get appIsInBackground {
  final state = WidgetsBinding.instance.lifecycleState;
  return state == AppLifecycleState.paused ||
      state == AppLifecycleState.hidden ||
      state == AppLifecycleState.detached;
}
