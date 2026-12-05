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
