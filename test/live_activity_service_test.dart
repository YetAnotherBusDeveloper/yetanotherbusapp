import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/core/ios_live_activity_ride_tracker.dart';
import 'package:taiwanbus_flutter/core/live_activity_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('tw.avianjay.taiwanbus.flutter/live_activity');

  late List<MethodCall> log;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    log = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall methodCall) async {
          log.add(methodCall);
          switch (methodCall.method) {
            case 'startLiveActivity':
              return 'mock-activity-id';
            case 'updateLiveActivity':
              return true;
            case 'endLiveActivity':
              return null;
            case 'isLiveActivityActive':
              return true;
            default:
              return null;
          }
        });
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('startLiveActivity sends route and display arguments', () async {
    final state = LiveActivityDisplayState(
      stopId: 101,
      stopName: '西門町',
      previousStopName: '北門',
      nextStopName: '小南門',
      lineStopNames: const ['北門', '西門町', '小南門'],
      lineCurrentStopIndex: 1,
      lineHighlightedStopIndex: 2,
      modeLabel: '尚未上車',
      etaSeconds: 300,
      progressValue: 2,
      progressTotal: 5,
    );

    final didStart = await LiveActivityService.startLiveActivity(
      routeName: '307',
      pathName: '往板橋',
      routeKey: 307,
      provider: 'twn',
      pathId: 0,
      state: state,
    );

    expect(didStart, isTrue);
    expect(LiveActivityService.isActive, isTrue);
    expect(log, hasLength(1));
    expect(log.single.method, 'startLiveActivity');

    final args = log.single.arguments as Map<dynamic, dynamic>;
    expect(args['routeName'], '307');
    expect(args['pathName'], '往板橋');
    expect(args['routeKey'], 307);
    expect(args['provider'], 'twn');
    expect(args['pathId'], 0);
    expect(args['displayStopId'], 101);
    expect(args['displayStopName'], '西門町');
    expect(args['previousStopName'], '北門');
    expect(args['nextStopName'], '小南門');
    expect(args['lineStopNames'], ['北門', '西門町', '小南門']);
    expect(args['lineCurrentStopIndex'], 1);
    expect(args['lineHighlightedStopIndex'], 2);
    expect(args['modeLabel'], '尚未上車');
    expect(args['etaSeconds'], 300);
    expect(args['progressValue'], 2);
    expect(args['progressTotal'], 5);
    expect(args.containsKey('etaMessage'), isFalse);
  });

  for (final staysOnBoard in [false, true]) {
    testWidgets(
      'locking during dwell publishes an alert and respects later motion (aboard: $staysOnBoard)',
      (tester) async {
        final start = DateTime.utc(2026);
        final alerts = LiveActivityDestinationAlerts();
        addTearDown(alerts.dispose);
        final tracker = IosLiveActivityRideTracker()..rideConfirmed = true;
        final owner = await LiveActivityService.startOwnedLiveActivity(
          routeName: '307',
          pathName: 'Outbound',
          routeKey: 307,
          provider: 'tpe',
          pathId: 0,
          state: const LiveActivityDisplayState(
            stopId: 5,
            stopName: 'Destination',
          ),
        );
        final delivered = Completer<bool>();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              log.add(call);
              if (call.method == 'updateLiveActivity') return delivered.future;
              return null;
            });

        Future<void> fix(
          int second, {
          required bool foreground,
          int nearest = 5,
          double speed = 0,
          int? fixSecond,
          double accuracy = 8,
        }) async {
          final now = start.add(Duration(seconds: second));
          final arrived = tracker.shouldAutoClearAtDestination(
            nearestIndex: nearest,
            destinationIndex: 5,
            destinationDistanceMeters: 30,
            userLocationTimestamp: start.add(
              Duration(seconds: fixSecond ?? second),
            ),
            userHorizontalAccuracyMeters: accuracy,
            userSpeedMetersPerSecond: speed,
            onVehicleDeparture: alerts.cancelPendingEnd,
            now: now,
          );
          if (arrived) {
            alerts.requestAutoClear(
              ownerActivityId: owner,
              foreground: foreground,
              end: () => unawaited(
                LiveActivityService.endLiveActivity(ownerActivityId: owner),
              ),
            );
          }
          final kind = alerts.next(
            foreground: foreground,
            remainingStops: 0,
            destinationDistanceMeters: 30,
          );
          if (kind == null) return;
          await alerts.publish(
            LiveActivityDisplayState(
              stopId: 5,
              stopName: 'Destination',
              alertKind: kind,
            ),
            ownerActivityId: owner,
          );
        }

        await fix(0, foreground: true);
        expect(log, hasLength(1));
        final publishing = fix(21, foreground: false);
        await fix(22, foreground: false);
        expect(log.last.method, 'updateLiveActivity');
        expect(
          (log.last.arguments as Map)['alertKind'],
          'destination_arriving',
        );
        expect((log.last.arguments as Map)['ownerActivityId'], owner);
        delivered.complete(true);
        await publishing;
        // An old or inaccurate reading isn't a departure. The new nearest
        // stop should only prevent cleanup if the rider leaves at bus speed.
        await tester.pump(const Duration(seconds: 6));
        await fix(26, foreground: false, speed: 8, fixSecond: 18);
        await fix(27, foreground: false, speed: 8, accuracy: 180);
        await fix(
          28,
          foreground: false,
          nearest: 6,
          speed: staysOnBoard ? 8 : 1,
        );
        await tester.pump(const Duration(seconds: 3));
        expect(LiveActivityService.ownsActivity(owner), isTrue);
        await tester.pump(const Duration(seconds: 1));
        expect(LiveActivityService.isActive, staysOnBoard);
        expect(log.map((call) => call.method), [
          'startLiveActivity',
          'updateLiveActivity',
          if (!staysOnBoard) 'endLiveActivity',
        ]);
        debugDefaultTargetPlatformOverride = null;
      },
    );
  }

  for (final changeOwner in [false, true]) {
    testWidgets(
      'deferred cleanup is scoped to the destination and owner ($changeOwner)',
      (tester) async {
        final alerts = LiveActivityDestinationAlerts();
        final state = LiveActivityDisplayState(
          stopId: 5,
          stopName: 'Destination',
          alertKind: alerts.next(
            foreground: false,
            remainingStops: 0,
            destinationDistanceMeters: 45,
          ),
        );
        final owner = await LiveActivityService.startOwnedLiveActivity(
          routeName: '307',
          pathName: 'Outbound',
          routeKey: 307,
          provider: 'tpe',
          pathId: 0,
          state: state,
        );
        await alerts.publish(state, ownerActivityId: owner);
        var ended = false;
        alerts.requestAutoClear(
          ownerActivityId: owner,
          foreground: false,
          end: () => ended = true,
        );
        if (changeOwner) {
          await LiveActivityService.endLiveActivity(ownerActivityId: owner);
        } else {
          alerts.dispose();
        }
        await tester.pump(const Duration(seconds: 11));
        expect(ended, isFalse);
        alerts.dispose();
        debugDefaultTargetPlatformOverride = null;
      },
    );
  }

  test('an unavailable update does not consume the arrival alert', () async {
    final alerts = LiveActivityDestinationAlerts();
    String? next() => alerts.next(
      foreground: false,
      remainingStops: 1,
      destinationDistanceMeters: 100,
    );
    final state = LiveActivityDisplayState(
      stopId: 5,
      stopName: 'Destination',
      alertKind: next(),
    );
    final owner = await LiveActivityService.startOwnedLiveActivity(
      routeName: '307',
      pathName: 'Outbound',
      routeKey: 307,
      provider: 'tpe',
      pathId: 0,
      state: state,
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          channel,
          (_) async => throw PlatformException(code: 'busy'),
        );
    expect(
      await alerts.publish(state, ownerActivityId: owner),
      LiveActivityUpdate.unavailable,
    );
    var ended = false;
    alerts.requestAutoClear(
      ownerActivityId: owner,
      foreground: false,
      end: () => ended = true,
    );
    expect(ended, isFalse);
    expect(next(), 'destination_arriving');
    alerts.dispose();
  });

  test('updateLiveActivity sends display-only payload when active', () async {
    await LiveActivityService.startLiveActivity(
      routeName: '307',
      pathName: '往板橋',
      routeKey: 307,
      provider: 'twn',
      pathId: 0,
      state: const LiveActivityDisplayState(stopId: 100, stopName: '臺北車站'),
    );

    log.clear();

    final updated = await LiveActivityService.updateLiveActivity(
      const LiveActivityDisplayState(
        stopId: 102,
        stopName: '龍山寺',
        previousStopName: '西門町',
        nextStopName: '江子翠',
        lineStopNames: ['西門町', '龍山寺', '江子翠'],
        lineCurrentStopIndex: 1,
        lineHighlightedStopIndex: 2,
        modeLabel: '已上車',
        statusText: '最近站牌 西門町',
        etaMessage: '進站中',
      ),
    );

    expect(updated, LiveActivityUpdate.updated);
    expect(log, hasLength(1));
    expect(log.single.method, 'updateLiveActivity');
    final args = log.single.arguments as Map<dynamic, dynamic>;
    expect(args['ownerActivityId'], 'mock-activity-id');
    expect(args['displayStopId'], 102);
    expect(args['displayStopName'], '龍山寺');
    expect(args['previousStopName'], '西門町');
    expect(args['nextStopName'], '江子翠');
    expect(args['lineStopNames'], ['西門町', '龍山寺', '江子翠']);
    expect(args['lineCurrentStopIndex'], 1);
    expect(args['lineHighlightedStopIndex'], 2);
    expect(args['modeLabel'], '已上車');
    expect(args['statusText'], '最近站牌 西門町');
    expect(args['etaMessage'], '進站中');
    expect(args.containsKey('routeName'), isFalse);
  });

  test('updateLiveActivity does nothing when no activity is active', () async {
    await LiveActivityService.endLiveActivity();
    log.clear();

    final updated = await LiveActivityService.updateLiveActivity(
      const LiveActivityDisplayState(stopId: 101, stopName: '西門町'),
    );

    expect(updated, LiveActivityUpdate.superseded);
    expect(log, isEmpty);
  });

  test('updateLiveActivity skips updates from a non-owner', () async {
    await LiveActivityService.startLiveActivity(
      routeName: '307',
      pathName: '往板橋',
      routeKey: 307,
      provider: 'twn',
      pathId: 0,
      state: const LiveActivityDisplayState(stopId: 100, stopName: '臺北車站'),
    );
    log.clear();

    final updated = await LiveActivityService.updateLiveActivity(
      const LiveActivityDisplayState(stopId: 999, stopName: '別條路線'),
      ownerActivityId: 'stale-activity-id',
    );

    expect(updated, LiveActivityUpdate.superseded);
    expect(log, isEmpty);
    expect(LiveActivityService.isActive, isTrue);
  });

  test('updateLiveActivity clears active id when native reports a missing '
      'activity', () async {
    await LiveActivityService.startLiveActivity(
      routeName: '307',
      pathName: '往板橋',
      routeKey: 307,
      provider: 'twn',
      pathId: 0,
      state: const LiveActivityDisplayState(stopId: 100, stopName: '臺北車站'),
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall methodCall) async {
          log.add(methodCall);
          return methodCall.method == 'updateLiveActivity' ? false : null;
        });
    log.clear();

    final updated = await LiveActivityService.updateLiveActivity(
      const LiveActivityDisplayState(stopId: 101, stopName: '西門町'),
      ownerActivityId: LiveActivityService.activeActivityId,
    );

    expect(updated, LiveActivityUpdate.ended);
    expect(LiveActivityService.isActive, isFalse);
  });

  test('failed replacement during an update is not a dismissal of A', () async {
    final updatingA = Completer<bool>();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'startLiveActivity') {
        if ((call.arguments as Map)['routeName'] == 'B') {
          throw PlatformException(code: 'start_failed');
        }
        return 'A';
      }
      return updatingA.future;
    });
    const state = LiveActivityDisplayState(stopId: 1, stopName: 'Origin');
    Future<bool> start(String route) => LiveActivityService.startLiveActivity(
      routeName: route,
      pathName: 'Outbound',
      routeKey: 1,
      provider: 'txg',
      pathId: 0,
      state: state,
    );
    expect(await start('A'), isTrue);
    final update = LiveActivityService.updateLiveActivity(
      state,
      ownerActivityId: 'A',
    );
    expect(await start('B'), isFalse);
    updatingA.complete(false);
    expect(await update, LiveActivityUpdate.superseded);
    expect(LiveActivityService.isActive, isFalse);
    expect(await start('A'), isTrue);
  });

  test('endLiveActivity skips when another owner holds the activity', () async {
    await LiveActivityService.startLiveActivity(
      routeName: '307',
      pathName: '往板橋',
      routeKey: 307,
      provider: 'twn',
      pathId: 0,
      state: const LiveActivityDisplayState(stopId: 100, stopName: '臺北車站'),
    );
    log.clear();

    await LiveActivityService.endLiveActivity(
      ownerActivityId: 'stale-activity-id',
    );

    expect(LiveActivityService.isActive, isTrue);
    expect(log, isEmpty);
  });

  test('endLiveActivity resets active state', () async {
    await LiveActivityService.startLiveActivity(
      routeName: '307',
      pathName: '往板橋',
      routeKey: 307,
      provider: 'twn',
      pathId: 0,
      state: const LiveActivityDisplayState(stopId: 100, stopName: '臺北車站'),
    );

    log.clear();
    await LiveActivityService.endLiveActivity();

    expect(LiveActivityService.isActive, isFalse);
    expect(log, hasLength(1));
    expect(log.single.method, 'endLiveActivity');
    expect(log.single.arguments, isNull);
  });

  for (final action in ['update', 'end']) {
    test('queued $action for A cannot touch B while B is starting', () async {
      final startingB = Completer<void>();
      final allowStart = Completer<void>();
      final runQueuedAction = Completer<void>();
      String? nativeOwner;
      String? lastDisplay;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        log.add(call);
        final args = call.arguments as Map<dynamic, dynamic>?;
        if (call.method == 'startLiveActivity') {
          final route = args!['routeName'] as String;
          if (route == 'B') {
            startingB.complete();
            await allowStart.future;
          }
          nativeOwner = route;
          lastDisplay = route;
          return route;
        }
        // The bridge works FIFO. Its active id has changed by the time it
        // gets to this operation, but Dart still saw A when sending it.
        await runQueuedAction.future;
        final owner = args?['ownerActivityId'];
        if (owner != null && owner != nativeOwner) return false;
        if (call.method == 'updateLiveActivity') {
          lastDisplay = args!['displayStopName'] as String;
          return true;
        }
        nativeOwner = null;
        return null;
      });
      Future<bool> start(String route) => LiveActivityService.startLiveActivity(
        routeName: route,
        pathName: 'Outbound',
        routeKey: 1,
        provider: 'txg',
        pathId: 0,
        state: const LiveActivityDisplayState(stopId: 1, stopName: 'Origin'),
      );

      expect(await start('A'), isTrue);
      final replacement = start('B');
      await startingB.future;
      final stale = action == 'update'
          ? LiveActivityService.updateLiveActivity(
              const LiveActivityDisplayState(stopId: 2, stopName: 'A'),
              ownerActivityId: 'A',
            )
          : LiveActivityService.endLiveActivity(ownerActivityId: 'A');
      allowStart.complete();
      expect(await replacement, isTrue);
      runQueuedAction.complete();
      await stale;

      expect(nativeOwner, 'B');
      expect(lastDisplay, 'B');
      expect(LiveActivityService.activeActivityId, 'B');
      expect((log.last.arguments as Map)['ownerActivityId'], 'A');
    });
  }

  test('isLiveActivityActive delegates to method channel', () async {
    final isLiveActive = await LiveActivityService.isLiveActivityActive();

    expect(isLiveActive, isTrue);
    expect(log, hasLength(1));
    expect(log.single.method, 'isLiveActivityActive');
  });

  test('startLiveActivity returns false on non-iOS platforms', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    log.clear();

    final didStart = await LiveActivityService.startLiveActivity(
      routeName: '307',
      pathName: '往板橋',
      routeKey: 307,
      provider: 'twn',
      pathId: 0,
      state: const LiveActivityDisplayState(stopId: 101, stopName: '西門町'),
    );

    expect(didStart, isFalse);
    expect(log, isEmpty);
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
  });
}
