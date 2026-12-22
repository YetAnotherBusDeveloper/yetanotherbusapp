import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/core/bus_repository.dart';
import 'package:taiwanbus_flutter/core/catchability_estimator.dart';
import 'package:taiwanbus_flutter/core/models.dart';

void main() {
  group('estimateCatchability', () {
    test('reports a likely catch with remaining time after walking', () {
      final result = estimateCatchability(
        distanceMeters: 300,
        etaSeconds: 11 * 60,
      )!;

      expect(result.status, CatchabilityStatus.likely);
      expect(result.walkingMinutes, 6);
      expect(result.remainingMinutes, 5);
    });

    test('downgrades a close arrival when GPS accuracy adds a buffer', () {
      final result = estimateCatchability(
        distanceMeters: 300,
        etaSeconds: 8 * 60,
        locationAccuracyMeters: 120,
      )!;

      expect(result.status, CatchabilityStatus.possible);
      // 2 minutes of realtime delay plus the 120 m of uncertainty walked at
      // the same speed and route factor (about 2.2, so 3 minutes).
      expect(result.safetyBufferMinutes, 5);
      expect(result.walkingMinutes, 6);
    });

    test('a coarse fix widens the margin by the walk it could hide', () {
      // 500 m of uncertainty is the whole Nearby search radius: no advice.
      expect(
        estimateCatchability(
          distanceMeters: 50,
          etaSeconds: 6 * 60,
          locationAccuracyMeters: 500,
        ),
        isNull,
      );

      // 300 m could hide a 5.4-minute walk, so a six-minute ETA to a stop
      // 50 m away is no longer "likely".
      final coarse = estimateCatchability(
        distanceMeters: 50,
        etaSeconds: 6 * 60,
        locationAccuracyMeters: 300,
      )!;
      expect(coarse.status, CatchabilityStatus.possible);
      expect(coarse.safetyBufferMinutes, 2 + 6);

      final precise = estimateCatchability(
        distanceMeters: 50,
        etaSeconds: 6 * 60,
        locationAccuracyMeters: 10,
      )!;
      expect(precise.status, CatchabilityStatus.likely);
    });

    test('an unmeasured accuracy is unknown, not perfect', () {
      // geolocator reports 0.0 when Android has no accuracy, and iOS passes
      // a negative horizontalAccuracy through for an invalid fix.
      for (final accuracy in [0.0, -1.0, double.nan, double.infinity]) {
        expect(
          estimateCatchability(
            distanceMeters: 50,
            etaSeconds: 6 * 60,
            locationAccuracyMeters: accuracy,
          ),
          isNull,
          reason: 'accuracy $accuracy',
        );
      }
    });

    test('recommends the next bus when walking takes too long', () {
      final result = estimateCatchability(
        distanceMeters: 600,
        etaSeconds: 10 * 60,
      )!;

      expect(result.status, CatchabilityStatus.unlikely);
      expect(result.walkingMinutes, 11);
      expect(result.remainingMinutes, isNull);
    });

    test('does not write off a bus under a minute away from someone at the '
        'stop', () {
      final result = estimateCatchability(distanceMeters: 20, etaSeconds: 50)!;

      expect(result.status, CatchabilityStatus.possible);
      expect(result.walkingMinutes, 1);
    });

    test('does not promise a bus that is already at the stop', () {
      final result = estimateCatchability(distanceMeters: 20, etaSeconds: 0)!;

      expect(result.status, CatchabilityStatus.departed);
    });

    test('gives no estimate without ETA data', () {
      expect(estimateCatchability(distanceMeters: 200, etaSeconds: null), null);
    });
  });

  group('estimateStopCatchability', () {
    final now = DateTime(2026, 6, 9, 8, 0);

    StopInfo stop({int? sec, String? msg, Duration? age}) => StopInfo(
      routeKey: 1,
      pathId: 0,
      stopId: 10,
      stopName: 'Main Station',
      sequence: 1,
      lon: 121.5,
      lat: 25.0,
      sec: sec,
      msg: msg,
      t: age == null ? null : now.subtract(age).toIso8601String(),
    );

    test('uses the same counted-down ETA as the badge', () {
      final live = stop(sec: 300, age: const Duration(seconds: 60));

      expect(effectiveStopEtaSeconds(live, now: now), 240);
      // 150 m is a 162 s walk: 138 s to spare from the raw 300 s would read
      // as likely, but only 78 s are left of the counted-down 240 s.
      expect(
        estimateCatchability(distanceMeters: 150, etaSeconds: live.sec)!.status,
        CatchabilityStatus.likely,
      );
      expect(
        estimateStopCatchability(live, distanceMeters: 150, now: now)!.status,
        CatchabilityStatus.possible,
      );
    });

    test('gives no estimate before live data has loaded', () {
      expect(
        estimateStopCatchability(stop(), distanceMeters: 100, now: now),
        isNull,
      );
    });

    test('gives no estimate when the badge shows a status message', () {
      for (final live in [
        stop(msg: '未發車'),
        stop(msg: '末班已過', sec: -3),
        stop(msg: '08:25', sec: 1500, age: const Duration(seconds: 10)),
      ]) {
        expect(
          estimateStopCatchability(live, distanceMeters: 100, now: now),
          isNull,
          reason: live.msg,
        );
      }
    });

    test('gives no advice for an ETA without a verifiable timestamp', () {
      final untimed = stop(sec: 300);

      expect(
        estimateStopCatchability(untimed, distanceMeters: 20, now: now),
        isNull,
      );
    });

    test('a new observation cannot give an embedded old ETA a fresh time', () {
      final old = stop(sec: 300, age: const Duration(minutes: 4));
      final refreshed = LiveStopPayload(
        sec: null,
        msg: null,
        t: now.toIso8601String(),
        buses: const [],
        etas: const [],
      ).replaceRealtimeFor(old);

      expect(refreshed.stopId, old.stopId);
      expect(refreshed.sec, isNull);
      expect(
        estimateStopCatchability(refreshed, distanceMeters: 20, now: now),
        isNull,
      );
    });

    test('a live countdown replaces the previous status message', () {
      final old = stop(msg: '未發車', age: const Duration(seconds: 30));
      final refreshed = LiveStopPayload(
        sec: 50,
        msg: null,
        t: now.toIso8601String(),
        buses: const [],
        etas: const [],
      ).replaceRealtimeFor(old);

      expect(refreshed.msg, isNull);
      expect(
        estimateStopCatchability(
          refreshed,
          distanceMeters: 20,
          now: now,
        )?.status,
        CatchabilityStatus.possible,
      );
    });

    test('gives no estimate from stale realtime data', () {
      final live = stop(sec: 600, age: const Duration(minutes: 4));

      expect(isStopRealtimeStale(live, now: now), isTrue);
      expect(
        estimateStopCatchability(live, distanceMeters: 100, now: now),
        isNull,
      );
    });
  });
}
