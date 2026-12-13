import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/core/route_load_timing.dart';

class _FakeStopwatch extends Stopwatch {
  Duration now = Duration.zero;

  @override
  Duration get elapsed => now;
}

void main() {
  final openedAt = DateTime(2026, 12, 12, 8);

  test('records each phase once with its realtime request next to it', () {
    final clock = _FakeStopwatch();
    final lines = <String>[];
    final timing = RouteLoadTiming(
      'TXG5000',
      clock: clock,
      openedAt: openedAt,
      log: lines.add,
    );

    clock.now = const Duration(milliseconds: 120);
    timing.mark(RouteLoadPhase.stops);
    clock.now = const Duration(milliseconds: 840);
    timing.mark(
      RouteLoadPhase.eta,
      realtime: RealtimeFetch(
        source: RealtimeFetchSource.route,
        delivery: RealtimeFetchDelivery.network,
        startedAt: openedAt.add(const Duration(milliseconds: 30)),
        duration: const Duration(milliseconds: 610),
      ),
    );
    clock.now = const Duration(seconds: 20);
    timing.mark(RouteLoadPhase.eta);

    expect(timing[RouteLoadPhase.stops], const Duration(milliseconds: 120));
    expect(timing[RouteLoadPhase.eta], const Duration(milliseconds: 840));
    expect(timing[RouteLoadPhase.failed], isNull);
    expect(lines, [
      '[route-load] TXG5000 stops: 120 ms',
      '[route-load] TXG5000 eta: 840 ms '
          '(route API 610 ms via network, started at +30 ms)',
    ]);
  });

  test('says when the request came from elsewhere before the page opened', () {
    final clock = _FakeStopwatch();
    final lines = <String>[];
    final timing = RouteLoadTiming(
      'TXG5000',
      clock: clock,
      openedAt: openedAt,
      log: lines.add,
    );

    clock.now = const Duration(milliseconds: 15);
    timing.mark(
      RouteLoadPhase.cachedEta,
      realtime: RealtimeFetch(
        source: RealtimeFetchSource.batch,
        delivery: RealtimeFetchDelivery.cache,
        startedAt: openedAt.subtract(const Duration(milliseconds: 1500)),
        duration: const Duration(milliseconds: 480),
      ),
    );

    expect(lines, [
      '[route-load] TXG5000 cachedEta: 15 ms '
          '(batch API 480 ms via cache, started at -1500 ms)',
    ]);
  });

  test('starts timing when it is created, not at the first mark', () async {
    final timing = RouteLoadTiming('TXG5000', log: (_) {});
    await Future<void>.delayed(const Duration(milliseconds: 30));
    timing.mark(RouteLoadPhase.stops);
    expect(
      timing[RouteLoadPhase.stops],
      greaterThanOrEqualTo(const Duration(milliseconds: 30)),
    );
  });
}
