import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:taiwanbus_flutter/core/ios_live_activity_ride_tracker.dart';
import 'package:taiwanbus_flutter/core/ios_trip_refresh.dart';
import 'package:taiwanbus_flutter/core/models.dart';

void main() {
  final start = DateTime.utc(2026, 1, 1, 9);
  DateTime at(int seconds) => start.add(Duration(seconds: seconds));

  Position fix({
    int time = 0,
    double offset = 0,
    double speed = 8,
    double accuracy = 8,
  }) => Position(
    latitude: 25 + offset,
    longitude: 121,
    timestamp: at(time),
    accuracy: accuracy,
    altitude: 0,
    altitudeAccuracy: 0,
    heading: 0,
    headingAccuracy: 0,
    speed: speed,
    speedAccuracy: 1,
  );

  late IosTripRefreshPolicy policy;
  setUp(() => policy = IosTripRefreshPolicy());

  test(
    'refreshes a stationary fix at most once per minute, not every bus poll',
    () {
      bool request(int second, Position? position) => policy.takeFixRefresh(
        now: at(second),
        fix: position,
        rideConfirmed: false,
        nearDestination: false,
      );
      expect(request(50, null), isFalse);
      expect(request(59, fix()), isFalse);
      expect(request(60, fix()), isTrue);
      expect(request(75, fix()), isFalse);
      expect(request(120, fix(time: 110)), isFalse);
      expect(request(170, fix(time: 110)), isTrue);
      policy.reset();
      expect(request(171, fix(time: 110)), isTrue);
    },
  );

  test('confirmed rides refresh a quiet stream only near the destination', () {
    bool request(int second, {bool near = true, int fixTime = 0}) =>
        policy.takeFixRefresh(
          now: at(second),
          fix: fix(time: fixTime),
          rideConfirmed: true,
          nearDestination: near,
        );
    expect(request(14), isFalse);
    expect(request(15, near: false), isFalse);
    expect(request(15), isTrue);
    expect(request(20), isFalse);
    expect(request(30, fixTime: 25), isFalse);
    expect(request(40, fixTime: 25), isTrue);
  });

  test('quiet destination fixes clear a ride even with 60 s bus polls', () {
    final tracker = IosLiveActivityRideTracker()..rideConfirmed = true;
    var position = fix(speed: 6);
    bool arrived(int now) => tracker.shouldAutoClearAtDestination(
      nearestIndex: 5,
      destinationIndex: 5,
      destinationDistanceMeters: 30,
      userHorizontalAccuracyMeters: position.accuracy,
      userSpeedMetersPerSecond: position.speed,
      userLocationTimestamp: position.timestamp,
      now: at(now),
    );
    expect(arrived(0), isFalse);
    for (final poll in [61, 123]) {
      expect(arrived(poll), isFalse); // old data alone never clears
      expect(
        policy.takeFixRefresh(
          now: at(poll),
          fix: position,
          rideConfirmed: true,
          nearDestination: true,
        ),
        isTrue,
      );
      position = fix(time: poll + 1, speed: 0);
      expect(arrived(poll + 1), poll == 123);
    }
  });

  bool cruise({
    int time = 0,
    bool confirmed = true,
    bool available = true,
    int? target = 10,
    int? nearest = 1,
    int? previous = 0,
    int? turn,
    int? eta = 480,
    int age = 0,
    Position? position,
    Position? previousFix,
    List<StopEta> predictions = const [],
  }) => policy.canCruise(
    now: at(time),
    rideConfirmed: confirmed,
    realtimeAvailable: available,
    stops: [
      for (var id = 1; id <= 12; id++)
        StopInfo(
          routeKey: 500,
          pathId: 1,
          stopId: id,
          stopName: 'Stop $id',
          sequence: id,
          lat: id == turn ? 25.0001 : 25 + (id - 1) * .004,
          lon: 121,
          sec: eta,
          t: at(time - age).toIso8601String(),
          etas: predictions,
        ),
    ],
    nearestStopId: nearest,
    previousIndex: previous,
    destinationStopId: target,
    ridingVehicleId: 'BUS1',
    fix: position ?? fix(time: time),
    previousFix: previousFix,
  );

  test('only a known confirmed ride far from all alert stops can coast', () {
    expect(cruise(), isTrue);
    expect(cruise(confirmed: false), isFalse);
    expect(cruise(available: false), isFalse);
    expect(cruise(target: null), isFalse);
    expect(cruise(target: 99), isFalse);
    expect(cruise(nearest: null), isFalse);
    expect(cruise(target: 1), isFalse);
    expect(cruise(target: 5), isFalse);
    expect(cruise(target: 6), isTrue);
    for (final turn in [8, 9, 10]) {
      expect(cruise(turn: turn), isFalse);
    }
  });

  test('unreliable or short estimates retain the fast rate', () {
    expect(cruise(eta: null), isFalse);
    expect(cruise(age: 61), isFalse);
    expect(cruise(age: -1), isFalse);
    expect(cruise(eta: 180, age: 30), isFalse);
    expect(cruise(eta: 181, age: 30), isTrue);
    for (final prediction in [
      const StopEta(vehicleId: 'BUS2', sec: 400),
      const StopEta(vehicleId: 'BUS1', sec: 400, isArriving: true),
      const StopEta(vehicleId: 'BUS1', sec: 400, estimated: true),
      StopEta(
        vehicleId: 'BUS1',
        sec: 400,
        updatedAt: at(-80).toIso8601String(),
      ),
    ]) {
      expect(cruise(predictions: [prediction]), isFalse);
    }
    expect(
      cruise(predictions: const [StopEta(vehicleId: 'BUS1', sec: 400)]),
      isTrue,
    );
  });

  test('old, noisy, unknown-speed and off-route fixes never slow polling', () {
    for (final point in [
      fix(time: -31),
      fix(time: 1),
      fix(speed: -1),
      fix(speed: double.nan),
      fix(accuracy: 51),
      fix(accuracy: 0),
      fix(offset: .006),
      fix(offset: double.nan),
    ]) {
      expect(cruise(position: point), isFalse);
    }
  });

  test(
    'fast travel, stop jumps, reversal or out-of-order GPS hold the fast rate',
    () {
      for (final moving in [
        () => cruise(position: fix(speed: 22)),
        () => cruise(previous: 2),
        () => cruise(nearest: 3, position: fix(offset: .008)),
        () => cruise(previousFix: fix(time: -1, offset: .002)),
        () => cruise(previousFix: fix(time: 1)),
      ]) {
        policy.reset();
        expect(moving(), isFalse);
        expect(cruise(time: 29), isFalse);
        expect(cruise(time: 30), isTrue);
      }
    },
  );

  test('one deadline per request, fast recovery and longer user settings', () {
    const normal = IosTripRefresh(userSeconds: 10, cruising: false);
    const steady = IosTripRefresh(userSeconds: 10, cruising: true);
    const manual = IosTripRefresh(userSeconds: 60, cruising: true);
    expect(normal.nextWake(at(12), start), const Duration(seconds: 3));
    expect(steady.nextWake(at(12), start), const Duration(seconds: 18));
    expect(normal.nextWake(at(16), start), Duration.zero);
    expect(steady.nextWake(at(-1), start), steady.timerInterval);
    expect(manual.minimumGap, const Duration(minutes: 1));
    expect(manual.timerInterval, const Duration(minutes: 1));

    // Synthetic steady ten-minute interval [0, 600); not an energy estimate.
    int requests(Duration interval) =>
        [for (var i = 0; i < 600; i += interval.inSeconds) i].length;
    expect(requests(normal.minimumGap), 60);
    expect(requests(normal.timerInterval), 40);
    expect(requests(steady.minimumGap), 20);
    expect(requests(steady.timerInterval), 20);
  });
}
