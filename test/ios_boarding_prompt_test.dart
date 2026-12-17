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
      final events = <bool>[];
      TripMonitorNotifications.setBoardingActionHandler(events.add);

      TripMonitorNotifications.handleNotificationResponseForTesting(
        const NotificationResponse(
          notificationResponseType:
              NotificationResponseType.selectedNotificationAction,
          id: TripMonitorNotifications.boardingCheckNotificationId,
          actionId: TripMonitorNotifications.boardingActionBoarded,
        ),
      );
      TripMonitorNotifications.handleNotificationResponseForTesting(
        const NotificationResponse(
          notificationResponseType:
              NotificationResponseType.selectedNotificationAction,
          id: TripMonitorNotifications.boardingCheckNotificationId,
          actionId: TripMonitorNotifications.boardingActionNotBoarded,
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

      expect(events, <bool>[true, false]);
    });

    test('buffers pending action until handler attaches', () {
      TripMonitorNotifications.setBoardingActionHandler(null);
      TripMonitorNotifications.dispatchBoardingAction(true);

      final events = <bool>[];
      TripMonitorNotifications.setBoardingActionHandler(events.add);
      expect(events, <bool>[true]);
    });
  });

  group('LiveActivityService boarding prompt integration', () {
    const channel = MethodChannel('tw.avianjay.taiwanbus.flutter/live_activity');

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
        boardingPromptActive: true,
      );
      expect(state.toArguments()['boardingPromptActive'], isTrue);
    });

    test('drains pending boarding action and handles live callbacks', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
            if (call.method == 'takePendingBoardingAction') {
              return true;
            }
            return null;
          });

      final events = <bool>[];
      await LiveActivityService.setBoardingActionHandler(events.add);
      expect(events, <bool>[true]);

      final codec = const StandardMethodCodec();
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            channel.name,
            codec.encodeMethodCall(
              const MethodCall('onBoardingAction', <String, Object>{
                'boarded': false,
              }),
            ),
            (_) {},
          );

      expect(events, <bool>[true, false]);
    });
  });
}
