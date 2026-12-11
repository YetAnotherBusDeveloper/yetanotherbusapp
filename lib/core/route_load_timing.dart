import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';

/// Milestones of one route page load, measured from when the page opened.
enum RouteLoadPhase {
  /// A recently seen ETA was shown while the fresh one loads.
  cachedEta,

  /// The stops are on screen, without a fresh ETA yet.
  stops,

  /// A fresh ETA is on screen.
  eta,

  /// The first load failed or came back without realtime data.
  failed,
}

/// Records how long a route page took to reach each [RouteLoadPhase], next
/// to how long the realtime request itself took, so the time spent waiting
/// on the API can be told apart from the time spent getting it on screen.
///
/// Each phase is recorded once. Outside release builds every phase is
/// printed as `[route-load]` and added to the DevTools timeline.
class RouteLoadTiming {
  RouteLoadTiming(this.label, {Stopwatch? clock, void Function(String)? log})
    : _clock = clock ?? (Stopwatch()..start()),
      _log = log ?? (kReleaseMode ? null : debugPrint);

  final String label;
  final Stopwatch _clock;
  final void Function(String)? _log;
  final Map<RouteLoadPhase, Duration> _marks = {};

  Duration? operator [](RouteLoadPhase phase) => _marks[phase];

  /// Records [phase] unless it was already recorded. [apiDuration] is the
  /// time the request behind this phase took.
  void mark(RouteLoadPhase phase, {Duration? apiDuration}) {
    if (_marks.containsKey(phase)) return;
    final elapsed = _clock.elapsed;
    _marks[phase] = elapsed;
    final log = _log;
    if (log == null) return;
    final api = apiDuration == null
        ? ''
        : ' (API ${apiDuration.inMilliseconds} ms)';
    log('[route-load] $label ${phase.name}: ${elapsed.inMilliseconds} ms$api');
    developer.Timeline.instantSync(
      'route-load ${phase.name}',
      arguments: {
        'route': label,
        'elapsedMs': elapsed.inMilliseconds,
        if (apiDuration != null) 'apiMs': apiDuration.inMilliseconds,
      },
    );
  }
}
