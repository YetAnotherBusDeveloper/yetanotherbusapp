import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/core/app_launch_service.dart';
import 'package:taiwanbus_flutter/core/ios_live_activity_ride_tracker.dart';
import 'package:taiwanbus_flutter/core/models.dart';

StopInfo _stop(
  int id,
  String name, {
  int sequence = 0,
  int? sec,
  String? msg,
  List<BusVehicle> buses = const [],
  List<StopEta> etas = const [],
}) {
  return StopInfo(
    routeKey: 300,
    pathId: 1,
    stopId: id,
    stopName: name,
    sequence: sequence,
    lon: 120.66,
    lat: 24.15,
    sec: sec,
    msg: msg,
    buses: buses,
    etas: etas,
  );
}

BusVehicle _bus(String id) {
  return BusVehicle(id: id, type: '0', note: '', full: false, carOnStop: true);
}

void main() {
  group('isLiveActivityBusAtStop and bus index resolution', () {
    test(
      'does not treat downstream ETA vehicleId as bus currently at stop',
      () {
        final stops = [
          _stop(1, '茄苳腳', sequence: 1, buses: [_bus('EAL-6059')]),
          _stop(
            2,
            '中正國小',
            sequence: 2,
            sec: 60,
            etas: const [StopEta(sec: 60, vehicleId: 'EAL-6059')],
          ),
          _stop(
            3,
            '科博館',
            sequence: 3,
            sec: 120,
            etas: const [StopEta(sec: 120, vehicleId: 'EAL-6059')],
          ),
          _stop(
            4,
            '新光/遠百',
            sequence: 4,
            sec: 600,
            etas: const [StopEta(sec: 600, vehicleId: 'EAL-6059')],
          ),
        ];

        expect(isLiveActivityBusAtStop(stops[0]), isTrue);
        expect(isLiveActivityBusAtStop(stops[1]), isFalse);
        expect(isLiveActivityBusAtStop(stops[2]), isFalse);
        expect(isLiveActivityBusAtStop(stops[3]), isFalse);
        expect(findClosestLiveActivityBusIndex(stops, 3), 0);
        expect(findLiveActivityStopIndexForVehicleId(stops, 'EAL-6059'), 0);
      },
    );

    test('falls back to arriving ETA when stop.buses is empty', () {
      final stops = [
        _stop(1, '茄苳腳', sequence: 1),
        _stop(
          2,
          '中正國小',
          sequence: 2,
          msg: '進站中',
          etas: const [
            StopEta(sec: 15, vehicleId: 'EAL-6059', isArriving: true),
          ],
        ),
        _stop(
          3,
          '科博館',
          sequence: 3,
          sec: 180,
          etas: const [StopEta(sec: 180, vehicleId: 'EAL-6059')],
        ),
      ];

      expect(isLiveActivityBusAtStop(stops[1]), isTrue);
      expect(findClosestLiveActivityBusIndex(stops, 2), 1);
      expect(findLiveActivityStopIndexForVehicleId(stops, 'EAL-6059'), 1);
    });

    test(
      'a bus past the boarding stop is ineligible for boarding progress',
      () {
        final stops = [
          _stop(1, '前一站'),
          _stop(2, '上車站'),
          _stop(3, '下一站', buses: [_bus('EAL-6059')]),
        ];

        expect(findClosestLiveActivityBusIndex(stops, 1), 2);
        expect(
          findClosestLiveActivityBusIndex(stops, 1, allowAhead: false),
          isNull,
        );
        stops[0] = _stop(1, '前一站', buses: [_bus('EAL-6060')]);
        expect(findClosestLiveActivityBusIndex(stops, 1, allowAhead: false), 0);
      },
    );
  });

  group('boarding window and vehicle identity', () {
    late IosLiveActivityRideTracker tracker;
    final start = DateTime(2026, 12, 4, 22, 10);

    bool poll({
      required int elapsedSeconds,
      required int riderIndex,
      int? busIndex,
      String? vehicleId,
      double? speed,
    }) {
      return tracker.update(
        nearestIndex: riderIndex,
        boardingIndex: 5,
        busStopsUntilBoarding: busIndex == 5 ? 0 : null,
        isBoardingEtaImmediate: false,
        boardingDistanceMeters: riderIndex == 5 ? 15 : 250,
        busIndexNearUser: busIndex,
        busVehicleIdNearUser: vehicleId,
        userSpeedMetersPerSecond: speed,
        now: start.add(Duration(seconds: elapsedSeconds)),
      );
    }

    setUp(() {
      tracker = IosLiveActivityRideTracker();
      expect(
        poll(
          elapsedSeconds: 0,
          riderIndex: 5,
          busIndex: 5,
          vehicleId: 'EAL-6059',
        ),
        isFalse,
      );
    });

    test('walking two stops does not confirm boarding during a feed gap', () {
      expect(poll(elapsedSeconds: 90, riderIndex: 7, speed: 1.2), isFalse);
      expect(tracker.boardingWindowOpen, isTrue);
    });

    test('an expired arrival cannot confirm boarding even at bus speed', () {
      expect(poll(elapsedSeconds: 121, riderIndex: 7, speed: 5), isFalse);
      expect(tracker.boardingWindowOpen, isFalse);
      expect(tracker.boardingWindowCandidateVehicleId, isNull);
    });

    test('a bus one stop ahead cannot open a boarding window', () {
      expect(
        poll(
          elapsedSeconds: 121,
          riderIndex: 5,
          busIndex: 6,
          vehicleId: 'EAL-6059',
        ),
        isFalse,
      );
      expect(tracker.boardingWindowOpen, isFalse);
    });

    test('accepts a new candidate after an expired arrival', () {
      expect(
        poll(
          elapsedSeconds: 121,
          riderIndex: 5,
          busIndex: 5,
          vehicleId: 'EAL-6060',
        ),
        isFalse,
      );
      expect(poll(elapsedSeconds: 150, riderIndex: 6, speed: 5), isTrue);
      expect(tracker.ridingVehicleId, 'EAL-6060');
    });

    test('keeps the boarded vehicle when the feed only shows another bus', () {
      expect(
        poll(
          elapsedSeconds: 30,
          riderIndex: 6,
          busIndex: 1,
          vehicleId: 'EAL-6060',
          speed: 5,
        ),
        isTrue,
      );
      expect(tracker.ridingVehicleId, 'EAL-6059');
      expect(
        poll(
          elapsedSeconds: 45,
          riderIndex: 7,
          busIndex: 6,
          vehicleId: 'EAL-6060',
        ),
        isTrue,
      );
      expect(tracker.ridingVehicleId, 'EAL-6059');
    });

    test('does not treat two different buses as a single moving vehicle', () {
      expect(
        poll(
          elapsedSeconds: 45,
          riderIndex: 6,
          busIndex: 6,
          vehicleId: 'EAL-6060',
          speed: 1.2,
        ),
        isFalse,
      );
    });

    test(
      'can confirm a slow ride when the same bus advances with the rider',
      () {
        expect(
          poll(
            elapsedSeconds: 45,
            riderIndex: 6,
            busIndex: 6,
            vehicleId: 'EAL-6059',
            speed: 1.2,
          ),
          isTrue,
        );
        expect(tracker.ridingVehicleId, 'EAL-6059');
      },
    );
  });

  test('boarding across asynchronous location and feed samples', () {
    final start = DateTime.utc(2026, 1, 1);
    final tracker = IosLiveActivityRideTracker();
    bool sample(int second, int nearest, double speed, int bus, String plate) =>
        tracker.update(
          nearestIndex: nearest,
          boardingIndex: 5,
          busStopsUntilBoarding: bus > 5 ? null : 5 - bus,
          isBoardingEtaImmediate: bus == 5,
          boardingDistanceMeters: nearest == 5 ? 0 : 250,
          busIndexNearUser: bus,
          busVehicleIdNearUser: plate,
          userSpeedMetersPerSecond: speed,
          now: start.add(Duration(seconds: second)),
        );
    expect(sample(0, 5, 0, 5, 'TEST-A'), isFalse);
    expect(sample(12, 5, 10, 5, 'TEST-A'), isFalse);
    expect(sample(50, 6, 0, 0, 'TEST-F'), isFalse);
    expect(sample(54, 6, 0, 6, 'TEST-A'), isTrue);
    expect(tracker.ridingVehicleId, 'TEST-A');
  });

  group('boarding observations', () {
    final now = DateTime.utc(2026, 1, 1);
    final fresh = now.toIso8601String();
    final stale = now.subtract(const Duration(minutes: 2)).toIso8601String();
    final stop = _stop(5, 'B').copyWith(t: fresh);

    test('prefers the matching live bus to an upcoming ETA or other bus', () {
      final live = stop.copyWith(
        buses: [_bus('TEST-F'), _bus('TEST-A')],
        etas: const [StopEta(sec: 0, vehicleId: 'TEST-E')],
      );
      expect(liveActivityBoardingVehicle(live, now: now, candidate: 'TEST-A'), (
        id: 'TEST-A',
        at: now.toLocal(),
      ));
      expect(
        liveActivityBoardingVehicle(live.copyWith(t: stale), now: now),
        isNull,
      );
    });

    test('uses only fresh arrivals if a stop has ETA reports alone', () {
      final eta = stop.copyWith(
        etas: [
          const StopEta(sec: 420, vehicleId: 'TEST-F'),
          StopEta(sec: 0, vehicleId: 'TEST-S', updatedAt: stale),
          const StopEta(sec: 0, vehicleId: 'TEST-P', estimated: true),
          const StopEta(
            sec: 0,
            vehicleId: 'TEST-B',
            source: backfillBusesDataSource,
          ),
        ],
      );
      expect(liveActivityBoardingVehicle(eta, now: now), isNull);
      final arriving = eta.copyWith(
        etas: [
          ...eta.etas,
          const StopEta(vehicleId: 'TEST-A', isArriving: true),
        ],
      );
      expect(liveActivityBoardingVehicle(arriving, now: now), (
        id: 'TEST-A',
        at: now.toLocal(),
      ));
    });

    test('aging a prediction to zero cannot move a plate', () {
      final older = now.subtract(const Duration(seconds: 25)).toIso8601String();
      final aged = stop.copyWith(
        t: older,
        sec: 20,
        etas: const [StopEta(sec: 20, vehicleId: 'TEST-F')],
      );
      expect(effectiveStopEtaSeconds(aged, now: now), 0);
      expect(liveActivityBoardingVehicle(aged, now: now), isNull);
      expect(
        liveActivityBoardingVehicle(
          _stop(5, 'B', buses: [_bus('TEST-A')]),
          now: now,
        ),
        isNull,
      );
    });
  });

  group('boarding across asynchronous location and feed samples', () {
    final start = DateTime.utc(2026, 1, 1);
    late IosLiveActivityRideTracker tracker;

    bool sample(
      int second,
      double metres,
      int nearest, {
      double speed = 0,
      int? fixSecond,
      double accuracy = 6,
      int? bus,
      String? plate = 'TEST-A',
      int? feedSecond,
    }) => tracker.update(
      nearestIndex: nearest,
      boardingIndex: 5,
      busStopsUntilBoarding: bus == null || bus > 5 ? null : 5 - bus,
      isBoardingEtaImmediate: bus == 5,
      boardingDistanceMeters: metres,
      busIndexNearUser: bus,
      busVehicleIdNearUser: bus == null ? null : plate,
      busObservedAt: start.add(Duration(seconds: feedSecond ?? second)),
      userSpeedMetersPerSecond: speed,
      userLatitude: 25 + metres / 111195,
      userLongitude: 121,
      userHorizontalAccuracyMeters: accuracy,
      userLocationTimestamp: start.add(Duration(seconds: fixSecond ?? second)),
      now: start.add(Duration(seconds: second)),
    );

    setUp(() {
      tracker = IosLiveActivityRideTracker();
      expect(sample(0, 0, 5, bus: 5), isFalse);
    });

    for (final speed in [0.0, -1.0]) {
      for (final busFirst in [false, true]) {
        test('stopped at next stop, speed=$speed, bus first=$busFirst', () {
          expect(sample(12, 120, 5, speed: 10, bus: 5), isFalse);
          if (busFirst) {
            expect(sample(30, 120, 5, fixSecond: 12, bus: 6), isFalse);
            expect(sample(50, 250, 6, speed: speed, bus: 6), isTrue);
          } else {
            expect(
              sample(50, 250, 6, speed: speed, bus: 0, plate: 'TEST-F'),
              isFalse,
            );
            expect(
              sample(54, 250, 6, fixSecond: 50, speed: speed, bus: 6),
              isTrue,
            );
          }
          expect(tracker.ridingVehicleId, 'TEST-A');
          expect(sample(62, 250, 6, bus: 5, plate: 'TEST-F'), isTrue);
          expect(tracker.ridingVehicleId, 'TEST-A');
        });
      }
    }

    for (final busFirst in [false, true]) {
      test('first confirmation in the mounted replay, bus first=$busFirst', () {
        expect(sample(10, 160, 5, speed: 16, bus: 5, feedSecond: 0), isFalse);
        expect(sample(16, 180, 5, bus: 5, feedSecond: 0), isFalse);
        expect(
          sample(18, 180, 5, fixSecond: 16, bus: 0, plate: 'TEST-F'),
          isFalse,
        );
        if (busFirst) {
          expect(sample(29, 180, 5, fixSecond: 16, bus: 6), isFalse);
          expect(sample(30, 230, 6, speed: -1, bus: 6, feedSecond: 29), isTrue);
        } else {
          expect(
            sample(30, 230, 6, bus: 0, plate: 'TEST-F', feedSecond: 18),
            isFalse,
          );
          expect(sample(32, 230, 6, fixSecond: 30, bus: 6), isTrue);
        }
        expect(tracker.ridingVehicleId, 'TEST-A');
        expect(
          sample(
            46,
            690,
            7,
            speed: 15,
            bus: 0,
            plate: 'TEST-F',
            feedSecond: 18,
          ),
          isTrue,
        );
        expect(tracker.ridingVehicleId, 'TEST-A');
      });
    }

    test('a noisy speed reading during a walk is insufficient', () {
      expect(sample(40, 55, 6, speed: 9, bus: 6), isFalse);
    });

    test(
      'drifting across the stop boundary after a sprint is insufficient',
      () {
        expect(sample(12, 120, 5, speed: 10, bus: 5), isFalse);
        expect(sample(45, 125, 6, speed: 0, bus: 6), isFalse);
      },
    );

    test('an expired bus sighting cannot be combined with newer GPS', () {
      expect(sample(12, 120, 5, speed: 10, bus: 5), isFalse);
      expect(sample(50, 250, 6, bus: 6, feedSecond: -80), isFalse);
      expect(sample(55, 250, 6, fixSecond: 50), isFalse);
    });

    test('expired initial vehicle cannot open a boarding window', () {
      tracker.reset();
      expect(sample(0, 0, 5, bus: 5, feedSecond: -100), isFalse);
      expect(tracker.boardingWindowOpen, isFalse);
      expect(sample(15, 140, 6, bus: 6, speed: 9, feedSecond: -100), isFalse);
    });

    test('a conflicting arrival is not rescued by a later missing feed', () {
      expect(sample(12, 120, 5, speed: 10, bus: 5), isFalse);
      expect(sample(30, 120, 5, fixSecond: 12, bus: 6), isFalse);
      expect(sample(50, 250, 6, bus: 6, plate: 'TEST-F'), isFalse);
      expect(sample(51, 250, 6, fixSecond: 50), isFalse);
    });

    test('a retreat invalidates earlier forward bus evidence', () {
      expect(sample(12, 120, 5, speed: 10, bus: 5), isFalse);
      expect(sample(30, 120, 5, fixSecond: 12, bus: 6), isFalse);
      expect(sample(35, 120, 5, fixSecond: 12, bus: 5), isFalse);
      expect(sample(50, 250, 6), isFalse);
    });

    test('a stationary rider is not moved by a bus at the next stop', () {
      expect(sample(15, 0, 5, bus: 6), isFalse);
      expect(sample(20, 0, 5, bus: 6, plate: 'TEST-F'), isFalse);
      expect(sample(32, 0, 5, bus: 6), isFalse);
    });

    test('walking beside an advancing vehicle does not confirm', () {
      expect(sample(40, 55, 6, speed: 1.3, bus: 6), isFalse);
    });

    test('inaccurate fixes cannot confirm even with reported speed', () {
      expect(sample(10, 80, 6, speed: 8, accuracy: 80, bus: 6), isFalse);
    });

    test('a replay with a changed nearest stop is not co-movement', () {
      expect(sample(12, 120, 5, speed: 10, bus: 5), isFalse);
      expect(sample(20, 120, 6, fixSecond: 12, speed: 10, bus: 6), isFalse);
    });

    test('another bus, a stationary plate, and a reverse do not confirm', () {
      expect(sample(12, 120, 5, speed: 10, bus: 5), isFalse);
      expect(sample(50, 250, 6, bus: 5), isFalse);
      expect(sample(52, 250, 6, fixSecond: 50, bus: 4), isFalse);
      expect(
        sample(53, 250, 6, fixSecond: 50, bus: 6, plate: 'TEST-F'),
        isFalse,
      );
      expect(sample(54, 250, 6, fixSecond: 50), isFalse);
    });

    test('confirmation cannot bridge an expired location or window', () {
      expect(sample(12, 120, 5, speed: 10, bus: 5), isFalse);
      expect(sample(50, 250, 6), isFalse);
      expect(sample(116, 250, 6, fixSecond: 50, bus: 6), isFalse);
      expect(sample(121, 250, 6, bus: 6), isFalse);
    });

    test('the matching bus may pass just before GPS, then drop out', () {
      expect(sample(12, 120, 5, speed: 10, bus: 5), isFalse);
      expect(sample(30, 120, 5, fixSecond: 12, bus: 6), isFalse);
      expect(sample(50, 250, 6), isTrue);
      expect(tracker.ridingVehicleId, 'TEST-A');
    });

    test('a source replay or an out-of-order update is not a new arrival', () {
      expect(sample(12, 120, 5, speed: 10, bus: 5, feedSecond: 0), isFalse);
      expect(sample(50, 250, 6, bus: 6, feedSecond: 0), isFalse);
      expect(
        sample(51, 250, 6, fixSecond: 50, bus: 6, feedSecond: -1),
        isFalse,
      );
      expect(
        sample(52, 250, 6, fixSecond: 50, bus: 6, feedSecond: 53),
        isFalse,
      );
      expect(sample(53, 250, 6, fixSecond: 50, bus: 6, feedSecond: 48), isTrue);
    });

    test('stale and future fixes cannot establish a departure', () {
      expect(sample(10, 120, 6, fixSecond: 11, speed: 10, bus: 6), isFalse);
      expect(sample(95, 120, 6, fixSecond: 12, speed: 10, bus: 6), isFalse);
    });

    test(
      'stationary, GPS scatter and changing plates do not establish a ride',
      () {
        expect(sample(10, 3, 5, bus: 5, plate: 'TEST-F'), isFalse);
        expect(sample(30, 9, 6, bus: 6, speed: 7), isFalse);
        expect(sample(33, 4, 5, bus: 5), isFalse);
        expect(sample(37, 4, 6, bus: 6), isFalse);
      },
    );

    test('another bus approaching from behind is not the boarding vehicle', () {
      tracker.reset();
      expect(sample(0, 0, 5, bus: 4, plate: 'TEST-F'), isFalse);
      expect(sample(1, 0, 5, bus: 5), isFalse);
      expect(sample(12, 120, 5, speed: 10), isFalse);
      expect(sample(50, 250, 6, bus: 6), isTrue);
      expect(tracker.ridingVehicleId, 'TEST-A');
    });

    test('a new selection drops previous movement and vehicle evidence', () {
      expect(sample(12, 120, 5, speed: 10, bus: 5), isFalse);
      expect(sample(50, 250, 6), isFalse);
      tracker.reset();
      expect(sample(52, 250, 6, bus: 6), isFalse);
    });
  });

  group('IosLiveActivityRideTracker', () {
    test(
      'confirms boarding when user boards near bus even if highlighted stop is further ahead',
      () {
        final tracker = IosLiveActivityRideTracker();
        final t0 = DateTime(2026, 12, 4, 22, 10);

        // User is at stop 2 (中正國小), highlighted stop is stop 7 (新光/遠百),
        // and bus EAL-6059 arrives at stop 2.
        final atBoarding = tracker.update(
          nearestIndex: 2,
          boardingIndex: 7,
          busStopsUntilBoarding: 5,
          isBoardingEtaImmediate: false,
          boardingDistanceMeters: 1500,
          busIndexNearUser: 2,
          busVehicleIdNearUser: 'EAL-6059',
          now: t0,
        );
        expect(atBoarding, isFalse);
        expect(tracker.boardingWindowOpen, isTrue);

        // User advances one stop to stop 3 (科博館) while bus is still reported at stop 2.
        final afterMoving = tracker.update(
          nearestIndex: 3,
          boardingIndex: 7,
          busStopsUntilBoarding: 4,
          isBoardingEtaImmediate: false,
          boardingDistanceMeters: 1200,
          busIndexNearUser: 2,
          busVehicleIdNearUser: 'EAL-6059',
          now: t0.add(const Duration(seconds: 35)),
        );
        expect(afterMoving, isTrue);
        expect(tracker.rideConfirmed, isTrue);
        expect(tracker.ridingVehicleId, 'EAL-6059');
      },
    );

    test('tolerates delayed bus feed across polls without missing boarding', () {
      final tracker = IosLiveActivityRideTracker();
      final t0 = DateTime(2026, 12, 4, 22, 10);

      // Bus arrives at boarding stop 5 while user is there.
      expect(
        tracker.update(
          nearestIndex: 5,
          boardingIndex: 5,
          busStopsUntilBoarding: 0,
          isBoardingEtaImmediate: true,
          boardingDistanceMeters: 20,
          busIndexNearUser: 5,
          busVehicleIdNearUser: 'EAL-6059',
          now: t0,
        ),
        isFalse,
      );

      // Poll 2: user already moved to stop 6, but bus feed temporarily has no bus near user.
      expect(
        tracker.update(
          nearestIndex: 6,
          boardingIndex: 5,
          busStopsUntilBoarding: null,
          isBoardingEtaImmediate: false,
          boardingDistanceMeters: 420,
          busIndexNearUser: null,
          busVehicleIdNearUser: null,
          now: t0.add(const Duration(seconds: 20)),
        ),
        isFalse,
      );

      // Poll 3: bus feed catches up to stop 5 while user is still at stop 6.
      // Old code missed this because previousNearest was already overwritten to 6.
      expect(
        tracker.update(
          nearestIndex: 6,
          boardingIndex: 5,
          busStopsUntilBoarding: 0,
          isBoardingEtaImmediate: false,
          boardingDistanceMeters: 450,
          busIndexNearUser: 5,
          busVehicleIdNearUser: 'EAL-6059',
          now: t0.add(const Duration(seconds: 35)),
        ),
        isTrue,
      );
      expect(tracker.ridingVehicleId, 'EAL-6059');
    });

    test(
      'does not falsely confirm boarding when walking with no bus nearby',
      () {
        final tracker = IosLiveActivityRideTracker();
        final t0 = DateTime(2026, 12, 4, 22, 10);

        expect(
          tracker.update(
            nearestIndex: 2,
            boardingIndex: 5,
            busStopsUntilBoarding: 4,
            isBoardingEtaImmediate: false,
            boardingDistanceMeters: 900,
            busIndexNearUser: 0,
            busVehicleIdNearUser: 'EAL-6059',
            userSpeedMetersPerSecond: 1.2,
            now: t0,
          ),
          isFalse,
        );

        expect(
          tracker.update(
            nearestIndex: 3,
            boardingIndex: 5,
            busStopsUntilBoarding: 3,
            isBoardingEtaImmediate: false,
            boardingDistanceMeters: 600,
            busIndexNearUser: 0,
            busVehicleIdNearUser: 'EAL-6059',
            userSpeedMetersPerSecond: 1.3,
            now: t0.add(const Duration(seconds: 40)),
          ),
          isFalse,
        );
        expect(tracker.rideConfirmed, isFalse);
      },
    );
  });

  group('AppLaunchAction Live Activity source', () {
    test('recognizes live_activity launch source', () {
      final action = AppLaunchAction.fromMap(<Object?, Object?>{
        'target': 'route_detail',
        'provider': 'txg',
        'routeKey': 300,
        'pathId': 1,
        'stopId': 12345,
        'source': 'live_activity',
      });

      expect(action.target, AppLaunchTarget.routeDetail);
      expect(action.isLiveActivityLaunch, isTrue);
      expect(action.stopId, 12345);
    });

    test('regular route launch has isLiveActivityLaunch false', () {
      final action = AppLaunchAction.fromMap(<Object?, Object?>{
        'target': 'route_detail',
        'provider': 'txg',
        'routeKey': 300,
        'pathId': 1,
        'stopId': 12345,
      });

      expect(action.isLiveActivityLaunch, isFalse);
    });
  });
}
