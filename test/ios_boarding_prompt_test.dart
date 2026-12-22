import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/core/ios_live_activity_ride_tracker.dart';
import 'package:taiwanbus_flutter/core/live_activity_service.dart';
import 'package:taiwanbus_flutter/core/trip_monitor_notifications.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('IosLiveActivityRideTracker manual boarding prompt', () {
    final start = DateTime.utc(2026, 12, 20);
    DateTime at(int seconds) => start.add(Duration(seconds: seconds));
    void arrive(
      IosLiveActivityRideTracker tracker,
      int seconds,
      String? plate,
    ) {
      tracker.update(
        nearestIndex: 5,
        boardingIndex: 5,
        busStopsUntilBoarding: 0,
        isBoardingEtaImmediate: true,
        boardingDistanceMeters: 10,
        busIndexNearUser: plate == null ? null : 5,
        busVehicleIdNearUser: plate,
        now: at(seconds),
      );
    }

    test('declining an unidentified arrival never blocks the next vehicle', () {
      final tracker = IosLiveActivityRideTracker();
      arrive(tracker, 0, null);
      expect(tracker.boardingWindowCandidateVehicleId, isNull);
      expect(
        tracker.answerBoardingPrompt(
          promptId: tracker.boardingPromptId(now: at(45))!,
          boarded: false,
          now: at(46),
        ),
        isTrue,
      );
      arrive(tracker, 50, 'NEXT');
      expect(tracker.boardingWindowCandidateVehicleId, 'NEXT');
    });

    test('expired actions cannot confirm a new bus or suppress its prompt', () {
      final tracker = IosLiveActivityRideTracker();
      arrive(tracker, 0, 'FIRST');
      final oldId = tracker.boardingPromptId(now: at(45))!;
      expect(
        tracker.answerBoardingPrompt(
          promptId: oldId,
          boarded: true,
          now: at(120),
        ),
        isFalse,
      );
      arrive(tracker, 121, 'NEXT');
      final newId = tracker.boardingPromptId(now: at(166))!;
      expect(newId, isNot(oldId));
      for (final boarded in [true, false]) {
        expect(
          tracker.answerBoardingPrompt(
            promptId: oldId,
            boarded: boarded,
            now: at(170),
          ),
          isFalse,
        );
      }
      expect(tracker.rideConfirmed, isFalse);
      expect(
        tracker.answerBoardingPrompt(
          promptId: newId,
          boarded: true,
          now: at(170),
        ),
        isTrue,
      );
      expect(tracker.ridingVehicleId, 'NEXT');
      expect(
        tracker.answerBoardingPrompt(
          promptId: newId,
          boarded: false,
          now: at(171),
        ),
        isFalse,
      );
    });

    test('a different bus in the same window gets a distinct prompt', () {
      final tracker = IosLiveActivityRideTracker();
      arrive(tracker, 0, 'FIRST');
      final oldId = tracker.boardingPromptId(now: at(45))!;
      arrive(tracker, 46, 'NEXT');
      expect(tracker.boardingPromptId(now: at(47)), isNull);
      expect(
        tracker.answerBoardingPrompt(
          promptId: oldId,
          boarded: true,
          now: at(95),
        ),
        isFalse,
      );
      expect(tracker.boardingPromptId(now: at(95)), isNotNull);
      expect(tracker.boardingWindowCandidateVehicleId, 'NEXT');
    });

    test('becomes due after 45s and clears on manual confirm', () {
      final tracker = IosLiveActivityRideTracker();
      final t0 = DateTime(2026, 12, 17, 17, 10, 0);

      tracker.update(
        nearestIndex: 5,
        boardingIndex: 5,
        busStopsUntilBoarding: 0,
        isBoardingEtaImmediate: true,
        boardingDistanceMeters: 15,
        busIndexNearUser: 5,
        busVehicleIdNearUser: '761-U5',
        busObservedAt: t0,
        now: t0,
      );

      expect(tracker.boardingWindowOpen, isTrue);
      expect(
        tracker.isBoardingPromptDue(now: t0.add(const Duration(seconds: 44))),
        isFalse,
      );
      expect(
        tracker.isBoardingPromptDue(now: t0.add(const Duration(seconds: 45))),
        isTrue,
      );

      tracker.confirmManualBoarding(boardingIndex: 5, vehicleId: '761-U5');
      expect(tracker.rideConfirmed, isTrue);
      expect(tracker.ridingVehicleId, '761-U5');
      expect(tracker.boardedStopIndex, 5);
      expect(tracker.boardingWindowOpen, isFalse);
      expect(
        tracker.isBoardingPromptDue(now: t0.add(const Duration(seconds: 60))),
        isFalse,
      );
    });

    test('decline suppresses same bus during cooldown but allows next bus', () {
      final tracker = IosLiveActivityRideTracker();
      final t0 = DateTime(2026, 12, 17, 17, 10, 0);

      tracker.update(
        nearestIndex: 5,
        boardingIndex: 5,
        busStopsUntilBoarding: 0,
        isBoardingEtaImmediate: true,
        boardingDistanceMeters: 15,
        busIndexNearUser: 5,
        busVehicleIdNearUser: '761-U5',
        busObservedAt: t0,
        now: t0,
      );

      final tDecline = t0.add(const Duration(seconds: 50));
      tracker.declineManualBoarding(now: tDecline);
      expect(tracker.rideConfirmed, isFalse);
      expect(tracker.boardingWindowOpen, isFalse);
      expect(tracker.isBoardingPromptDue(now: tDecline), isFalse);

      // Same bus 20s later should stay suppressed.
      final tSameBus = tDecline.add(const Duration(seconds: 20));
      tracker.update(
        nearestIndex: 5,
        boardingIndex: 5,
        busStopsUntilBoarding: 0,
        isBoardingEtaImmediate: true,
        boardingDistanceMeters: 15,
        busIndexNearUser: 5,
        busVehicleIdNearUser: '761-U5',
        busObservedAt: tSameBus,
        now: tSameBus,
      );
      expect(tracker.boardingWindowOpen, isFalse);

      // A different bus arriving clears the decline suppression.
      final tNextBus = tDecline.add(const Duration(seconds: 30));
      tracker.update(
        nearestIndex: 5,
        boardingIndex: 5,
        busStopsUntilBoarding: 0,
        isBoardingEtaImmediate: true,
        boardingDistanceMeters: 15,
        busIndexNearUser: 5,
        busVehicleIdNearUser: '888-U5',
        busObservedAt: tNextBus,
        now: tNextBus,
      );
      expect(tracker.boardingWindowOpen, isTrue);
      expect(tracker.boardingWindowCandidateVehicleId, '888-U5');
    });
  });

  group('TripMonitorNotifications boarding action dispatch', () {
    tearDown(() {
      TripMonitorNotifications.setBoardingActionHandler(null);
    });

    test('parses and dispatches boarded and not_boarded actions', () {
      final events = <(bool, String)>[];
      TripMonitorNotifications.setBoardingActionHandler(
        (b, id) => events.add((b, id)),
      );

      TripMonitorNotifications.handleNotificationResponseForTesting(
        const NotificationResponse(
          notificationResponseType:
              NotificationResponseType.selectedNotificationAction,
          id: TripMonitorNotifications.boardingCheckNotificationId,
          actionId: TripMonitorNotifications.boardingActionBoarded,
          payload: 'window-A',
        ),
      );
      TripMonitorNotifications.handleNotificationResponseForTesting(
        const NotificationResponse(
          notificationResponseType:
              NotificationResponseType.selectedNotificationAction,
          id: TripMonitorNotifications.boardingCheckNotificationId,
          actionId: TripMonitorNotifications.boardingActionNotBoarded,
          payload: 'window-B',
        ),
      );
      TripMonitorNotifications.handleNotificationResponseForTesting(
        const NotificationResponse(
          notificationResponseType:
              NotificationResponseType.selectedNotification,
          id: TripMonitorNotifications.boardingCheckNotificationId,
          actionId: 'unknown',
        ),
      );

      TripMonitorNotifications.handleNotificationResponseForTesting(
        const NotificationResponse(
          notificationResponseType:
              NotificationResponseType.selectedNotificationAction,
          actionId: TripMonitorNotifications.boardingActionBoarded,
        ),
      );
      expect(events, [(true, 'window-A'), (false, 'window-B')]);
    });

    test('buffers pending action until handler attaches', () {
      TripMonitorNotifications.setBoardingActionHandler(null);
      TripMonitorNotifications.dispatchBoardingAction(true, 'pending');

      final events = <(bool, String)>[];
      TripMonitorNotifications.setBoardingActionHandler(
        (b, id) => events.add((b, id)),
      );
      expect(events, [(true, 'pending')]);
    });
  });

  group('LiveActivityService boarding prompt integration', () {
    const channel = MethodChannel(
      'tw.avianjay.taiwanbus.flutter/live_activity',
    );

    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    });

    tearDown(() async {
      await LiveActivityService.setBoardingActionHandler(null);
      debugDefaultTargetPlatformOverride = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('serializes boardingPromptActive in display state arguments', () {
      const state = LiveActivityDisplayState(
        stopId: 73,
        stopName: '文心南大慶街口',
        boardingPromptId: 'window-A',
      );
      expect(state.toArguments()['boardingPromptActive'], isTrue);
      expect(state.toArguments()['boardingPromptId'], 'window-A');
    });

    test('drains pending boarding action and handles live callbacks', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
            if (call.method == 'takePendingBoardingAction') {
              return {'boarded': true, 'promptId': 'window-A'};
            }
            return null;
          });

      final events = <(bool, String)>[];
      await LiveActivityService.setBoardingActionHandler(
        (b, id) => events.add((b, id)),
      );
      expect(events, [(true, 'window-A')]);

      final codec = const StandardMethodCodec();
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            channel.name,
            codec.encodeMethodCall(
              const MethodCall('onBoardingAction', <String, Object>{
                'boarded': false,
                'promptId': 'window-B',
              }),
            ),
            (_) {},
          );

      expect(events, [(true, 'window-A'), (false, 'window-B')]);
    });
  });
}
