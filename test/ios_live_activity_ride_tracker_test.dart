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
  group('findPinnedLiveActivityBus', () {
    final stops = [
      _stop(1, 'A', sequence: 1, buses: [_bus('AAA-001')]),
      _stop(2, 'B', sequence: 2, buses: [_bus('BBB-002')]),
      _stop(
        3,
        'C',
        sequence: 3,
        sec: 60,
        etas: const [
          StopEta(sec: 60, vehicleId: 'BBB-002'),
          StopEta(sec: 900, vehicleId: 'DDD-004'),
        ],
      ),
      _stop(4, 'D', sequence: 4, buses: [_bus('CCC-003')]),
    ];
    ({String vehicleId, int? stopIndex})? find(List<String> pinned) =>
        findPinnedLiveActivityBus(stops, boardingIndex: 2, pinned: pinned);

    test('follows the pinned bus although another one is closer', () {
      expect(find(['aaa-001']), (vehicleId: 'AAA-001', stopIndex: 0));
    });
    test('skips a pinned bus that already passed the stop', () {
      expect(find(['CCC-003']), isNull);
      expect(find(['CCC-003', 'BBB-002'])?.vehicleId, 'BBB-002');
    });
    test('uses an estimate when the bus is not on the line yet', () {
      expect(find(['DDD-004']), (vehicleId: 'DDD-004', stopIndex: null));
    });
    test('skips a variant that does not stop at the boarding stop', () {
      StopInfo merged(StopInfo base, Map<String, StopInfo> members) =>
          base.copyWith(
            routeObservations: [
              for (final entry in members.entries)
                StopRouteObservation(
                  routeId: entry.key,
                  memberStop: entry.value,
                ),
            ],
          );
      final local = _stop(1, 'A', buses: [_bus('LOC-001')]);
      final express = _stop(1, 'A', buses: [_bus('EXP-001')]);
      final both = _stop(1, 'A', buses: [_bus('LOC-001'), _bus('EXP-001')]);
      final family = [
        merged(both, {'local': local, 'express': express}),
        merged(_stop(2, 'B'), {'local': _stop(2, 'B')}),
      ];
      expect(
        findPinnedLiveActivityBus(
          family,
          boardingIndex: 1,
          pinned: ['EXP-001'],
        ),
        isNull,
      );
      expect(
        findPinnedLiveActivityBus(
          family,
          boardingIndex: 1,
          pinned: ['LOC-001'],
        )?.stopIndex,
        0,
      );
    });
    test('finds nothing for a bus without live data', () {
      expect(find(['ZZZ-999']), isNull);
      expect(find([]), isNull);
    });
  });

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
          expect(tracker.boardedStopIndex, 5);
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

    test('standing still can match a fresh arrival after a long wait', () {
      tracker.reset();
      expect(sample(0, 0, 5), isFalse);
      expect(sample(180, 0, 5, fixSecond: 0, speed: 9, bus: 5), isFalse);
      expect(tracker.boardingWindowCandidateVehicleId, 'TEST-A');
      expect(sample(225, 0, 5, fixSecond: 0, speed: 9, bus: 6), isFalse);
      expect(
        tracker.isBoardingPromptDue(
          now: start.add(const Duration(seconds: 225)),
        ),
        isTrue,
      );
      // The stale fix cannot establish motion, even if its speed was high.
      expect(sample(226, 120, 6, speed: 8, bus: 6), isFalse);
      expect(sample(236, 205, 6, speed: 8, bus: 6), isTrue);
    });

    test(
      'waiting exception requires the exact previous fix and a fresh bus',
      () {
        tracker.reset();
        sample(0, 0, 5);
        sample(100, 0, 5, fixSecond: 0, bus: 5, feedSecond: 0);
        sample(101, 0, 6, fixSecond: 0, bus: 6);
        sample(102, 1, 5, fixSecond: 0, bus: 5);
        sample(301, 0, 5, fixSecond: 0, bus: 5);
        expect(tracker.boardingWindowOpen, isFalse);
        tracker.reset();
        sample(0, 300, 5);
        sample(103, 300, 5, fixSecond: 0, bus: 5);
        expect(tracker.boardingWindowOpen, isFalse);
      },
    );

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

    test(
      'confirms boarding via coordinate-derived fallback speed alone when CoreLocation speed is unavailable',
      () {
        final tracker = IosLiveActivityRideTracker();
        final t0 = DateTime(2026, 12, 4, 22, 10);

        expect(
          tracker.update(
            nearestIndex: 4,
            boardingIndex: 4,
            busStopsUntilBoarding: 0,
            isBoardingEtaImmediate: true,
            boardingDistanceMeters: 20,
            busIndexNearUser: 4,
            busVehicleIdNearUser: 'EAL-6059',
            userSpeedMetersPerSecond: -1,
            userLatitude: 25.0418,
            userLongitude: 121.5081,
            userLocationTimestamp: t0,
            now: t0,
          ),
          isFalse,
        );

        // Move ~111m north in 15s (~7.4 m/s bus speed) with speed=-1 and no
        // nearby bus in the feed so neither co-movement nor delayed-feed
        // branches can fire.
        final t1 = t0.add(const Duration(seconds: 15));
        expect(
          tracker.update(
            nearestIndex: 5,
            boardingIndex: 4,
            busStopsUntilBoarding: null,
            isBoardingEtaImmediate: false,
            boardingDistanceMeters: 111,
            busIndexNearUser: null,
            busVehicleIdNearUser: null,
            userSpeedMetersPerSecond: -1,
            userLatitude: 25.0428,
            userLongitude: 121.5081,
            userLocationTimestamp: t1,
            now: t1,
          ),
          isTrue,
        );
        expect(tracker.rideConfirmed, isTrue);
        expect(tracker.ridingVehicleId, 'EAL-6059');
      },
    );

    test(
      'does not overestimate speed or confirm boarding when replaying a cached location fix',
      () {
        final tracker = IosLiveActivityRideTracker();
        final t0 = DateTime(2026, 12, 4, 22, 10);

        expect(
          tracker.update(
            nearestIndex: 4,
            boardingIndex: 4,
            busStopsUntilBoarding: 0,
            isBoardingEtaImmediate: true,
            boardingDistanceMeters: 20,
            busIndexNearUser: 4,
            busVehicleIdNearUser: 'EAL-6059',
            userSpeedMetersPerSecond: -1,
            userLatitude: 25.0418,
            userLongitude: 121.5081,
            userLocationTimestamp: t0,
            now: t0,
          ),
          isFalse,
        );

        // Feed refresh replays the exact same cached fix at t=27s.
        expect(
          tracker.update(
            nearestIndex: 4,
            boardingIndex: 4,
            busStopsUntilBoarding: null,
            isBoardingEtaImmediate: false,
            boardingDistanceMeters: 20,
            busIndexNearUser: null,
            busVehicleIdNearUser: null,
            userSpeedMetersPerSecond: -1,
            userLatitude: 25.0418,
            userLongitude: 121.5081,
            userLocationTimestamp: t0,
            now: t0.add(const Duration(seconds: 27)),
          ),
          isFalse,
        );

        // New fix ~33m north at t=30s (~1.1 m/s walking pace, not ~11 m/s).
        final t30 = t0.add(const Duration(seconds: 30));
        expect(
          tracker.update(
            nearestIndex: 5,
            boardingIndex: 4,
            busStopsUntilBoarding: null,
            isBoardingEtaImmediate: false,
            boardingDistanceMeters: 53,
            busIndexNearUser: null,
            busVehicleIdNearUser: null,
            userSpeedMetersPerSecond: -1,
            userLatitude: 25.0421,
            userLongitude: 121.5081,
            userLocationTimestamp: t30,
            now: t30,
          ),
          isFalse,
        );
        expect(tracker.rideConfirmed, isFalse);
      },
    );

    test(
      'ignores identical replayed coordinates even when locationTimestamp is omitted',
      () {
        final tracker = IosLiveActivityRideTracker();
        final t0 = DateTime(2026, 12, 4, 22, 10);

        expect(
          tracker.update(
            nearestIndex: 4,
            boardingIndex: 4,
            busStopsUntilBoarding: 0,
            isBoardingEtaImmediate: true,
            boardingDistanceMeters: 20,
            busIndexNearUser: 4,
            busVehicleIdNearUser: 'EAL-6059',
            userSpeedMetersPerSecond: -1,
            userLatitude: 25.0418,
            userLongitude: 121.5081,
            now: t0,
          ),
          isFalse,
        );

        // Replay exact coordinates at t=27s without a locationTimestamp.
        expect(
          tracker.update(
            nearestIndex: 4,
            boardingIndex: 4,
            busStopsUntilBoarding: null,
            isBoardingEtaImmediate: false,
            boardingDistanceMeters: 20,
            busIndexNearUser: null,
            busVehicleIdNearUser: null,
            userSpeedMetersPerSecond: -1,
            userLatitude: 25.0418,
            userLongitude: 121.5081,
            now: t0.add(const Duration(seconds: 27)),
          ),
          isFalse,
        );

        // Walking ~33m north over 30s must not look like ~11 m/s.
        expect(
          tracker.update(
            nearestIndex: 5,
            boardingIndex: 4,
            busStopsUntilBoarding: null,
            isBoardingEtaImmediate: false,
            boardingDistanceMeters: 53,
            busIndexNearUser: null,
            busVehicleIdNearUser: null,
            userSpeedMetersPerSecond: -1,
            userLatitude: 25.0421,
            userLongitude: 121.5081,
            now: t0.add(const Duration(seconds: 30)),
          ),
          isFalse,
        );
        expect(tracker.rideConfirmed, isFalse);
      },
    );

    test(
      'ignores inaccurate GPS drift fixes when CoreLocation speed is unavailable',
      () {
        final tracker = IosLiveActivityRideTracker();
        final t0 = DateTime(2026, 12, 4, 22, 10);

        expect(
          tracker.update(
            nearestIndex: 4,
            boardingIndex: 4,
            busStopsUntilBoarding: 0,
            isBoardingEtaImmediate: true,
            boardingDistanceMeters: 20,
            busIndexNearUser: 4,
            busVehicleIdNearUser: 'EAL-6059',
            userSpeedMetersPerSecond: -1,
            userLatitude: 25.0418,
            userLongitude: 121.5081,
            userHorizontalAccuracyMeters: 12,
            userLocationTimestamp: t0,
            now: t0,
          ),
          isFalse,
        );

        // Noisy fix with 80m horizontal accuracy jumping ~89m north in 10s
        // must not trigger bus-pace boarding confirmation.
        final t10 = t0.add(const Duration(seconds: 10));
        expect(
          tracker.update(
            nearestIndex: 5,
            boardingIndex: 4,
            busStopsUntilBoarding: null,
            isBoardingEtaImmediate: false,
            boardingDistanceMeters: 89,
            busIndexNearUser: null,
            busVehicleIdNearUser: null,
            userSpeedMetersPerSecond: -1,
            userLatitude: 25.0426,
            userLongitude: 121.5081,
            userHorizontalAccuracyMeters: 80,
            userLocationTimestamp: t10,
            now: t10,
          ),
          isFalse,
        );
        expect(tracker.rideConfirmed, isFalse);
      },
    );

    test(
      'accumulates frequent short background fixes across samples to detect bus speed',
      () {
        final tracker = IosLiveActivityRideTracker();
        final t0 = DateTime(2026, 12, 4, 22, 10);

        expect(
          tracker.update(
            nearestIndex: 4,
            boardingIndex: 4,
            busStopsUntilBoarding: 0,
            isBoardingEtaImmediate: true,
            boardingDistanceMeters: 15,
            busIndexNearUser: 4,
            busVehicleIdNearUser: 'EAL-6059',
            userSpeedMetersPerSecond: -1,
            userLatitude: 25.04180,
            userLongitude: 121.5081,
            userHorizontalAccuracyMeters: 10,
            userLocationTimestamp: t0,
            now: t0,
          ),
          isFalse,
        );

        // Frequent ~11m updates every 1s (like 10m distanceFilter background
        // tracking at ~11 m/s). Early samples are below the 2s / 30m threshold
        // and must not reset the baseline anchor.
        for (var step = 1; step <= 2; step++) {
          final ts = t0.add(Duration(seconds: step));
          expect(
            tracker.update(
              nearestIndex: 4,
              boardingIndex: 4,
              busStopsUntilBoarding: null,
              isBoardingEtaImmediate: false,
              boardingDistanceMeters: 15.0 + step * 11.0,
              busIndexNearUser: null,
              busVehicleIdNearUser: null,
              userSpeedMetersPerSecond: -1,
              userLatitude: 25.04180 + step * 0.00010,
              userLongitude: 121.5081,
              userHorizontalAccuracyMeters: 10,
              userLocationTimestamp: ts,
              now: ts,
            ),
            isFalse,
          );
        }

        // At t=3s, cumulative movement from t=0 is ~33.4m (> max(30, 10+10))
        // over 3s (~11.1 m/s), confirming boarding without a nearby bus feed.
        final t3 = t0.add(const Duration(seconds: 3));
        expect(
          tracker.update(
            nearestIndex: 5,
            boardingIndex: 4,
            busStopsUntilBoarding: null,
            isBoardingEtaImmediate: false,
            boardingDistanceMeters: 48,
            busIndexNearUser: null,
            busVehicleIdNearUser: null,
            userSpeedMetersPerSecond: -1,
            userLatitude: 25.04210,
            userLongitude: 121.5081,
            userHorizontalAccuracyMeters: 10,
            userLocationTimestamp: t3,
            now: t3,
          ),
          isTrue,
        );
        expect(tracker.rideConfirmed, isTrue);
        expect(tracker.ridingVehicleId, 'EAL-6059');
      },
    );

    test('rejects movement within combined horizontal accuracy circles', () {
      final tracker = IosLiveActivityRideTracker();
      final t0 = DateTime(2026, 12, 4, 22, 10);

      expect(
        tracker.update(
          nearestIndex: 4,
          boardingIndex: 4,
          busStopsUntilBoarding: 0,
          isBoardingEtaImmediate: true,
          boardingDistanceMeters: 15,
          busIndexNearUser: 4,
          busVehicleIdNearUser: 'EAL-6059',
          userSpeedMetersPerSecond: -1,
          userLatitude: 25.0418,
          userLongitude: 121.5081,
          userHorizontalAccuracyMeters: 25,
          userLocationTimestamp: t0,
          now: t0,
        ),
        isFalse,
      );

      // ~44m jump in 5s is > 30m minimum movement, but within combined
      // 25m + 25m = 50m horizontal uncertainty.
      final t5 = t0.add(const Duration(seconds: 5));
      expect(
        tracker.update(
          nearestIndex: 5,
          boardingIndex: 4,
          busStopsUntilBoarding: null,
          isBoardingEtaImmediate: false,
          boardingDistanceMeters: 59,
          busIndexNearUser: null,
          busVehicleIdNearUser: null,
          userSpeedMetersPerSecond: -1,
          userLatitude: 25.0422,
          userLongitude: 121.5081,
          userHorizontalAccuracyMeters: 25,
          userLocationTimestamp: t5,
          now: t5,
        ),
        isFalse,
      );
      expect(tracker.rideConfirmed, isFalse);
    });
    test(
      'uses recent departure after a quiet wait, even without nearby bus',
      () {
        final tracker = IosLiveActivityRideTracker();
        final t0 = DateTime(2026, 12, 4, 22, 10);
        bool observe(
          int seconds,
          double metres,
          int nearestStop, {
          bool boardingBus = false,
        }) {
          final time = t0.add(Duration(seconds: seconds));
          return tracker.update(
            nearestIndex: nearestStop,
            boardingIndex: 4,
            busStopsUntilBoarding: boardingBus ? 0 : null,
            isBoardingEtaImmediate: boardingBus,
            boardingDistanceMeters: 15 + metres,
            busIndexNearUser: boardingBus ? 4 : null,
            busVehicleIdNearUser: boardingBus ? 'EAL-6059' : null,
            userSpeedMetersPerSecond: -1,
            userLatitude: 25.0418 + metres / 111195,
            userLongitude: 121.5081,
            userHorizontalAccuracyMeters: 4,
            userLocationTimestamp: time,
            now: time,
          );
        }

        expect(observe(0, 0, 4, boardingBus: true), isFalse);
        expect(observe(30, 12, 4), isFalse);
        expect(observe(35, 52, 5), isTrue);
      },
    );

    test('accumulates bus-pace movement through the accuracy margin', () {
      final tracker = IosLiveActivityRideTracker();
      final start = DateTime(2026, 12, 4, 22, 10);
      // At 6 m/s, the first 36 m passes the distance threshold but after
      // subtracting two 10 m radii only 16 m remains. Restarting the anchor
      // every 6 s would mask the entire ride.
      for (var seconds = 0; seconds <= 12; seconds += 2) {
        final at = start.add(Duration(seconds: seconds));
        final boarded = tracker.update(
          nearestIndex: seconds < 6 ? 4 : 5,
          boardingIndex: 4,
          busStopsUntilBoarding: seconds == 0 ? 0 : null,
          isBoardingEtaImmediate: seconds == 0,
          boardingDistanceMeters: 15.0 + 6 * seconds,
          busIndexNearUser: seconds == 0 ? 4 : null,
          busVehicleIdNearUser: seconds == 0 ? 'EAL-6059' : null,
          userSpeedMetersPerSecond: -1,
          userLatitude: 25.0418 + 6 * seconds / 111195,
          userLongitude: 121.5081,
          userHorizontalAccuracyMeters: 10,
          userLocationTimestamp: at,
          now: at,
        );
        if (seconds == 6) expect(boarded, isFalse);
      }
      expect(tracker.rideConfirmed, isTrue);
    });

    group('continuous fallback movement', () {
      late IosLiveActivityRideTracker tracker;
      final start = DateTime(2026, 12, 4, 22, 10);

      bool observe(
        int seconds,
        double metres, {
        int? fixSeconds,
        int? nearestIndex,
        double accuracy = 20,
        double speed = -1,
      }) {
        return tracker.update(
          nearestIndex: nearestIndex ?? (metres < 150 ? 4 : 5),
          boardingIndex: 4,
          busStopsUntilBoarding: 0,
          isBoardingEtaImmediate: seconds == 0,
          boardingDistanceMeters: metres,
          // A delayed feed keeps reporting the boarding stop.
          busIndexNearUser: 4,
          busVehicleIdNearUser: 'EAL-6059',
          userSpeedMetersPerSecond: speed,
          userLatitude: 25.0418 + metres / 111195,
          userLongitude: 121.5081,
          userHorizontalAccuracyMeters: accuracy,
          userLocationTimestamp: start.add(
            Duration(seconds: fixSeconds ?? seconds),
          ),
          now: start.add(Duration(seconds: seconds)),
        );
      }

      setUp(() {
        tracker = IosLiveActivityRideTracker();
        expect(observe(0, 0), isFalse);
      });

      test('a delayed bus cannot turn overlapping fixes into boarding', () {
        // Reopen the window with two 25 m accuracy radii. The same bus
        // stays one stop behind while the measured position advances 40 m.
        tracker.reset();
        expect(observe(0, 0, accuracy: 25), isFalse);
        expect(tracker.boardingWindowOpen, isTrue);
        expect(observe(25, 40, nearestIndex: 5, accuracy: 25), isFalse);
      });

      test('steady 4 m/s ride can clear two 20 m accuracy radii', () {
        // At 60 s (240 - 40) / 60 is still below 3.5 m/s; at 90 s it clears it.
        for (var t = 10; t <= 70; t += 10) {
          expect(observe(t, 4.0 * t), isFalse);
        }
        expect(observe(90, 360), isTrue);
        expect(tracker.ridingVehicleId, 'EAL-6059');
        expect(tracker.boardedStopIndex, 4);
      });

      test('replayed and rejected fixes cannot bridge a real GPS gap', () {
        expect(observe(20, 80), isFalse);
        expect(observe(60, 80, fixSeconds: 20), isFalse);
        expect(observe(70, 280, accuracy: 80), isFalse);
        // 70 s without a fresh fix: the new sample must become the baseline.
        expect(observe(90, 360), isFalse);
        expect(observe(100, 450), isTrue);
      });

      test('a cached fix cannot replay its old reported speed', () {
        expect(observe(10, 40, speed: 5), isFalse);
        // A changed nearest stop in the refreshed feed is not a new GPS fix.
        expect(
          observe(20, 40, fixSeconds: 10, nearestIndex: 5, speed: 5),
          isFalse,
        );
      });

      test('walking past the next stop never counts as boarding', () {
        for (var t = 10; t <= 110; t += 10) {
          expect(observe(t, 1.8 * t), isFalse);
        }
      });

      test('a long baseline cannot hide an implausible GPS jump', () {
        expect(observe(60, 240), isFalse);
        // Even discounting both accuracy radii this is 70 m in one second.
        expect(observe(61, 350), isFalse);
        expect(observe(90, 360), isTrue);
      });

      test('an out-of-order fix newer than the anchor is still stale', () {
        expect(observe(60, 240), isFalse);
        expect(observe(70, 300, fixSeconds: 30), isFalse);
        expect(observe(90, 360), isTrue);
      });
    });

    test('does not treat rejected movement as delayed-bus confirmation', () {
      final tracker = IosLiveActivityRideTracker();
      final t0 = DateTime(2026, 12, 4, 22, 10);
      bool observe(
        int seconds,
        double metres,
        int nearestStop, {
        required double accuracy,
        required bool candidateNear,
      }) {
        final time = t0.add(Duration(seconds: seconds));
        return tracker.update(
          nearestIndex: nearestStop,
          boardingIndex: 4,
          busStopsUntilBoarding: candidateNear ? 0 : null,
          isBoardingEtaImmediate: seconds == 0,
          boardingDistanceMeters: 15 + metres,
          busIndexNearUser: candidateNear ? 4 : null,
          busVehicleIdNearUser: candidateNear ? 'EAL-6059' : null,
          userSpeedMetersPerSecond: -1,
          userLatitude: 25.0418 + metres / 111195,
          userLongitude: 121.5081,
          userHorizontalAccuracyMeters: accuracy,
          userLocationTimestamp: time,
          now: time,
        );
      }

      expect(observe(0, 0, 4, accuracy: 25, candidateNear: true), isFalse);
      // The raw separation exceeds combined accuracy, but the conservative
      // displacement is only ~5 m in 10s. No bus evidence is supplied.
      expect(observe(10, 55, 5, accuracy: 25, candidateNear: false), isFalse);
      // The inaccurate next fix cannot turn that same, stationary candidate
      // into evidence of boarding.
      expect(observe(15, 58, 5, accuracy: 80, candidateNear: true), isFalse);
    });
  });

  group('shouldResetLiveActivityDismissal', () {
    test('keeps dismissal suppressed on the same route, path, and trip', () {
      expect(
        shouldResetLiveActivityDismissal(
          activePathId: 0,
          activeRouteKey: 307,
          activeProviderName: 'twn',
          activeTripSessionId: 'trip-1',
          pathId: 0,
          routeKey: 307,
          providerName: 'twn',
          tripSessionId: 'trip-1',
        ),
        isFalse,
      );
    });

    test(
      'resets dismissal when starting a new trip/destination on the same route',
      () {
        expect(
          shouldResetLiveActivityDismissal(
            activePathId: 0,
            activeRouteKey: 307,
            activeProviderName: 'twn',
            activeTripSessionId: 'trip-1',
            pathId: 0,
            routeKey: 307,
            providerName: 'twn',
            tripSessionId: 'trip-2',
          ),
          isTrue,
        );
      },
    );

    test('resets dismissal when switching direction on the same route', () {
      expect(
        shouldResetLiveActivityDismissal(
          activePathId: 0,
          activeRouteKey: 307,
          activeProviderName: 'twn',
          activeTripSessionId: 'trip-1',
          pathId: 1,
          routeKey: 307,
          providerName: 'twn',
          tripSessionId: 'trip-1',
        ),
        isTrue,
      );
    });
  });

  group('computeOnboardJourneyProgress', () {
    test(
      'measures progress from boarding stop to destination instead of stop 0',
      () {
        // Boarding late on a long route (stop 35 of 48, 12 stops to destination 47)
        final justBoarded = computeOnboardJourneyProgress(
          boardingIndex: 35,
          nearestIndex: 35,
          destinationIndex: 47,
        );
        expect(justBoarded.progressValue, 1);
        expect(justBoarded.progressTotal, 13);

        final halfway = computeOnboardJourneyProgress(
          boardingIndex: 35,
          nearestIndex: 41,
          destinationIndex: 47,
        );
        expect(halfway.progressValue, 7);
        expect(halfway.progressTotal, 13);

        final arrived = computeOnboardJourneyProgress(
          boardingIndex: 35,
          nearestIndex: 47,
          destinationIndex: 47,
        );
        expect(arrived.progressValue, 13);
        expect(arrived.progressTotal, 13);
      },
    );

    test(
      'locks boardedStopIndex on IosLiveActivityRideTracker when boarding confirms',
      () {
        final tracker = IosLiveActivityRideTracker();
        final t0 = DateTime(2026, 12, 11, 16, 10);

        expect(
          tracker.update(
            nearestIndex: 35,
            boardingIndex: 35,
            busStopsUntilBoarding: 0,
            isBoardingEtaImmediate: true,
            boardingDistanceMeters: 15,
            busIndexNearUser: 35,
            busVehicleIdNearUser: 'EAL-5959',
            userSpeedMetersPerSecond: 0,
            now: t0,
          ),
          isFalse,
        );
        expect(tracker.boardedStopIndex, isNull);

        expect(
          tracker.update(
            nearestIndex: 36,
            boardingIndex: 35,
            busStopsUntilBoarding: null,
            isBoardingEtaImmediate: false,
            boardingDistanceMeters: 120,
            busIndexNearUser: 36,
            busVehicleIdNearUser: 'EAL-5959',
            userSpeedMetersPerSecond: 8.0,
            now: t0.add(const Duration(seconds: 20)),
          ),
          isTrue,
        );
        expect(tracker.boardedStopIndex, 35);

        // Later stops preserve the original boardedStopIndex.
        expect(
          tracker.update(
            nearestIndex: 40,
            boardingIndex: 40,
            busStopsUntilBoarding: null,
            isBoardingEtaImmediate: false,
            boardingDistanceMeters: 1200,
            busIndexNearUser: 40,
            busVehicleIdNearUser: 'EAL-5959',
            userSpeedMetersPerSecond: 8.0,
            now: t0.add(const Duration(minutes: 4)),
          ),
          isTrue,
        );
        expect(tracker.boardedStopIndex, 35);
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

  group('shouldAutoClearAtDestination', () {
    test(
      'only fresh slow fixes count toward arrival after a moving approach',
      () {
        final tracker = IosLiveActivityRideTracker()..rideConfirmed = true;
        final start = DateTime.utc(2026);
        bool clear(
          int poll,
          int sample, {
          double speed = 7,
          double distance = 22,
        }) => tracker.shouldAutoClearAtDestination(
          nearestIndex: 5,
          destinationIndex: 5,
          destinationDistanceMeters: distance,
          userSpeedMetersPerSecond: speed,
          userLocationTimestamp: start.add(Duration(seconds: sample)),
          now: start.add(Duration(seconds: poll)),
        );
        expect(clear(0, 0, speed: 4, distance: 60), isFalse);
        expect(clear(30, 0, speed: 4, distance: 60), isFalse);
        expect(clear(35, 35, speed: 1, distance: 110), isFalse);
        expect(clear(40, 40, speed: 0), isFalse);
        expect(clear(60, 40, speed: 0), isFalse);
        expect(clear(61, 61, speed: 0), isTrue);
      },
    );

    test('moving through the stop at bus speed is not a walk away', () {
      final tracker = IosLiveActivityRideTracker()..rideConfirmed = true;
      for (final second in [0, 10, 20]) {
        expect(
          tracker.shouldAutoClearAtDestination(
            nearestIndex: 5,
            destinationIndex: 5,
            destinationDistanceMeters: second == 0 ? 15 : 120,
            userSpeedMetersPerSecond: second == 0 ? 0 : 8,
            now: DateTime.utc(2026).add(Duration(seconds: second)),
          ),
          isFalse,
        );
      }
    });

    test('passing the destination is not walking away or continuous dwell', () {
      final tracker = IosLiveActivityRideTracker()..rideConfirmed = true;
      bool clear(int second, int nearest, double distance) =>
          tracker.shouldAutoClearAtDestination(
            nearestIndex: nearest,
            destinationIndex: 5,
            destinationDistanceMeters: distance,
            now: DateTime.utc(2026).add(Duration(seconds: second)),
          );
      expect(clear(0, 5, 20), isFalse);
      expect(clear(12, 6, 180), isFalse);
      expect(clear(28, 5, 20), isFalse);
      expect(clear(39, 4, 155), isFalse);
      expect(clear(51, 5, 25), isFalse);
    });

    test(
      'clears after dwelling 20s within 80m of destination on confirmed ride',
      () {
        final tracker = IosLiveActivityRideTracker()..rideConfirmed = true;
        final t0 = DateTime(2026, 12, 17, 8, 0, 0);

        // Approaching stop before destination never clears.
        expect(
          tracker.shouldAutoClearAtDestination(
            nearestIndex: 4,
            destinationIndex: 5,
            destinationDistanceMeters: 150,
            userHorizontalAccuracyMeters: 15,
            now: t0,
          ),
          isFalse,
        );

        // First arrival at destination starts dwell timer (lets arrival alert show).
        expect(
          tracker.shouldAutoClearAtDestination(
            nearestIndex: 5,
            destinationIndex: 5,
            destinationDistanceMeters: 35,
            userHorizontalAccuracyMeters: 15,
            now: t0.add(const Duration(seconds: 5)),
          ),
          isFalse,
        );

        // Still dwelling at 19s -> does not clear yet.
        expect(
          tracker.shouldAutoClearAtDestination(
            nearestIndex: 5,
            destinationIndex: 5,
            destinationDistanceMeters: 30,
            userHorizontalAccuracyMeters: 15,
            now: t0.add(const Duration(seconds: 24)),
          ),
          isFalse,
        );

        // At 20s dwell -> auto-clears.
        expect(
          tracker.shouldAutoClearAtDestination(
            nearestIndex: 5,
            destinationIndex: 5,
            destinationDistanceMeters: 25,
            userHorizontalAccuracyMeters: 15,
            now: t0.add(const Duration(seconds: 25)),
          ),
          isTrue,
        );
      },
    );

    test(
      'clears after 10s when rider arrives and walks away from destination stop',
      () {
        final tracker = IosLiveActivityRideTracker()..rideConfirmed = true;
        final t0 = DateTime(2026, 12, 17, 8, 0, 0);

        expect(
          tracker.shouldAutoClearAtDestination(
            nearestIndex: 5,
            destinationIndex: 5,
            destinationDistanceMeters: 30,
            userHorizontalAccuracyMeters: 12,
            now: t0,
          ),
          isFalse,
        );

        expect(
          tracker.shouldAutoClearAtDestination(
            nearestIndex: 5,
            destinationIndex: 5,
            destinationDistanceMeters: 120,
            userHorizontalAccuracyMeters: 12,
            now: t0.add(const Duration(seconds: 10)),
          ),
          isTrue,
        );
      },
    );

    test('changing destination stop resets prior arrival dwell timer', () {
      final tracker = IosLiveActivityRideTracker()..rideConfirmed = true;
      final t0 = DateTime(2026, 12, 17, 8, 0, 0);

      expect(
        tracker.shouldAutoClearAtDestination(
          nearestIndex: 5,
          destinationIndex: 5,
          destinationDistanceMeters: 25,
          userHorizontalAccuracyMeters: 12,
          now: t0,
        ),
        isFalse,
      );

      expect(
        tracker.shouldAutoClearAtDestination(
          nearestIndex: 5,
          destinationIndex: 8,
          destinationDistanceMeters: 1200,
          userHorizontalAccuracyMeters: 12,
          now: t0.add(const Duration(seconds: 12)),
        ),
        isFalse,
      );
    });

    test(
      'ignores unboarded rides, missing destinations, and inaccurate fixes',
      () {
        final tracker = IosLiveActivityRideTracker();
        final t0 = DateTime(2026, 12, 17, 8, 0, 0);

        expect(
          tracker.shouldAutoClearAtDestination(
            nearestIndex: 5,
            destinationIndex: 5,
            destinationDistanceMeters: 10,
            userHorizontalAccuracyMeters: 10,
            now: t0,
          ),
          isFalse,
        );

        tracker.rideConfirmed = true;
        expect(
          tracker.shouldAutoClearAtDestination(
            nearestIndex: 5,
            destinationIndex: -1,
            destinationDistanceMeters: 10,
            userHorizontalAccuracyMeters: 10,
            now: t0,
          ),
          isFalse,
        );

        // Inaccurate GPS (> 100m) does not start or trigger auto-clear.
        expect(
          tracker.shouldAutoClearAtDestination(
            nearestIndex: 5,
            destinationIndex: 5,
            destinationDistanceMeters: 10,
            userHorizontalAccuracyMeters: 150,
            now: t0,
          ),
          isFalse,
        );
        expect(
          tracker.shouldAutoClearAtDestination(
            nearestIndex: 5,
            destinationIndex: 5,
            destinationDistanceMeters: 10,
            userHorizontalAccuracyMeters: 150,
            now: t0.add(const Duration(seconds: 30)),
          ),
          isFalse,
        );
      },
    );
  });
}
