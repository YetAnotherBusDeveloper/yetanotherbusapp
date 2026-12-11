import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/core/route_load_timing.dart';

class _FakeStopwatch extends Stopwatch {
  Duration now = Duration.zero;

  @override
  Duration get elapsed => now;
}

void main() {
  test('records each phase once with the API time next to it', () {
    final clock = _FakeStopwatch();
    final lines = <String>[];
    final timing = RouteLoadTiming('TXG5000', clock: clock, log: lines.add);

    clock.now = const Duration(milliseconds: 120);
    timing.mark(RouteLoadPhase.stops);
    clock.now = const Duration(milliseconds: 840);
    timing.mark(
      RouteLoadPhase.eta,
      apiDuration: const Duration(milliseconds: 610),
    );
    clock.now = const Duration(seconds: 20);
    timing.mark(RouteLoadPhase.eta);

    expect(timing[RouteLoadPhase.stops], const Duration(milliseconds: 120));
    expect(timing[RouteLoadPhase.eta], const Duration(milliseconds: 840));
    expect(timing[RouteLoadPhase.failed], isNull);
    expect(lines, [
      '[route-load] TXG5000 stops: 120 ms',
      '[route-load] TXG5000 eta: 840 ms (API 610 ms)',
    ]);
  });
}
