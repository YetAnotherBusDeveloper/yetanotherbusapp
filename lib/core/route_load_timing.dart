import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';

import 'models.dart';

/// Milestones of one route page load, measured from when the page opened.
enum RouteLoadPhase {
  /// A recently seen ETA is on screen while the fresh one loads.
  cachedEta,

  /// An ETA handed over with the route's topology is on screen.
  prefetchedEta,

  /// The stops are on screen, with or without an ETA.
  stops,

  /// A fresh ETA from this page's realtime request is on screen.
  eta,

  /// The first load failed or came back without realtime data.
  failed,
}

/// Records how long a route page took to put each [RouteLoadPhase] on
/// screen, next to the realtime request behind it, so the time spent waiting
/// on the API can be told apart from the time spent getting it on screen.
///
/// Create it when the page opens. Each phase is recorded once. Outside
/// release builds every phase is printed as `[route-load]` and added to the
/// DevTools timeline.
///
/// The request is described by its source (`route` or `batch` endpoint), how
/// this page got it (`network` when it waited for its own request, `shared`
/// when it joined one already running, `cache` when it did not wait) and when
/// it started relative to the page opening. Only a `network` request that
/// started at or after `+0 ms` is time this page itself spent on the API.
class RouteLoadTiming {
  RouteLoadTiming(
    this.label, {
    Stopwatch? clock,
    DateTime? openedAt,
    void Function(String)? log,
  }) : _clock = clock ?? (Stopwatch()..start()),
       openedAt = openedAt ?? DateTime.now(),
       _log = log;

  final String label;

  /// When the page opened, to place [RealtimeFetch.startedAt] against.
  final DateTime openedAt;
  final Stopwatch _clock;
  final void Function(String)? _log;
  final Map<RouteLoadPhase, Duration> _marks = {};

  Duration? operator [](RouteLoadPhase phase) => _marks[phase];

  /// Records [phase] unless it was already recorded. [realtime] is the
  /// request behind the ETA now on screen.
  void mark(RouteLoadPhase phase, {RealtimeFetch? realtime}) {
    if (_marks.containsKey(phase)) return;
    final elapsed = _clock.elapsed;
    _marks[phase] = elapsed;
    final log = _log ?? (kReleaseMode ? null : debugPrint);
    if (log == null) return;
    final startMs = realtime?.startedAt.difference(openedAt).inMilliseconds;
    final api = realtime == null
        ? ''
        : ' (${realtime.source.name} API ${realtime.duration.inMilliseconds} ms'
              ' via ${realtime.delivery.name}, started at '
              '${startMs! < 0 ? '' : '+'}$startMs ms)';
    log('[route-load] $label ${phase.name}: ${elapsed.inMilliseconds} ms$api');
    developer.Timeline.instantSync(
      'route-load ${phase.name}',
      arguments: {
        'route': label,
        'elapsedMs': elapsed.inMilliseconds,
        if (realtime != null) ...{
          'apiMs': realtime.duration.inMilliseconds,
          'apiSource': realtime.source.name,
          'apiDelivery': realtime.delivery.name,
          'apiStartMs': startMs,
        },
      },
    );
  }
}
