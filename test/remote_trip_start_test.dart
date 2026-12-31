import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:taiwanbus_flutter/core/active_trip.dart';
import 'package:taiwanbus_flutter/core/android_trip_monitor.dart';
import 'package:taiwanbus_flutter/core/auth_token_store.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/core/remote_trip_service.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/widgets/remote_trip_dialogs.dart';

/// Regression tests for the three P1 review findings on PR #136: a remote
/// trip request starts only once BusAPI confirmed it; `started` is reported
/// only when the monitor took up that very trip; and a trip being tracked is
/// kept unless the rider agrees to replace it.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Map<String, dynamic> openedPayload({
    String requestId = 'tr_1',
    String status = 'opened',
    String appLink =
        '/route/tpe/355841368?routeId=TPE307&pathId=1&stopId=2001&destinationPathId=1&destinationStopId=2005',
  }) => {
    'request_id': requestId,
    'status': status,
    'routeid': 'TPE307',
    'route_name': '307',
    'path_name': '往板橋',
    'board_stop': {'stopid': '2001', 'name': '台北車站'},
    'dest_stop': {'stopid': '2005', 'name': '西門'},
    'app_link': appLink,
  };

  VerifiedRemoteTrip verifiedTrip({String requestId = 'tr_1'}) =>
      VerifiedRemoteTrip.fromServer(
        openedPayload(requestId: requestId),
        requestId: requestId,
      )!;

  const otherTrip = ActiveTripInfo(
    key: 'trip:41',
    providerName: 'tpe',
    routeKey: 99,
    pathId: 0,
    routeName: '265',
    boardingStopName: '公館',
    destinationStopName: '捷運景美站',
    tripSessionId: 'rider-a',
    hasBoarded: true,
  );

  group('P1-1: only a request BusAPI confirmed may start', () {
    final requests = <http.Request>[];
    late Future<http.Response> Function(http.Request request) respond;

    setUp(() {
      requests.clear();
      AuthTokenStore.token = 'device-token';
      respond = (_) async => http.Response(
        jsonEncode(openedPayload()),
        200,
        headers: {'content-type': 'application/json'},
      );
      RemoteTripService.instance.clientOverride = MockClient((request) {
        requests.add(request);
        return respond(request);
      });
    });

    tearDown(() {
      AuthTokenStore.token = null;
      RemoteTripService.instance.clientOverride = null;
    });

    test('the trip comes from BusAPI\'s answer, not from the push', () async {
      final result = await RemoteTripService.instance.openRequest('tr_1');

      expect(result.status, RemoteTripOpenStatus.verified);
      expect(
        requests.single.url.path,
        '/api/v1/account/trip-requests/tr_1/status',
      );
      expect(jsonDecode(requests.single.body), {'status': 'opened'});
      final trip = result.trip!;
      expect(trip.provider, BusProvider.tpe);
      expect(trip.routeKey, 355841368);
      expect(trip.pathId, 1);
      expect(trip.boardStopId, 2001);
      expect(trip.destStopId, 2005);
      expect(trip.routeName, '307');
      expect(trip.boardStopName, '台北車站');
      expect(trip.location, isNot(contains('tripRequest')));
    });

    test(
      'anything but a confirmation of this open request starts nothing',
      () async {
        Future<RemoteTripOpenStatus> statusFor(
          Future<http.Response> Function(http.Request) answer,
        ) async {
          respond = answer;
          return (await RemoteTripService.instance.openRequest('tr_1')).status;
        }

        http.Response json(Object body, int code) => http.Response(
          jsonEncode(body),
          code,
          headers: {'content-type': 'application/json'},
        );

        expect(
          await statusFor(
            (_) async => json({'code': 'trip_request_closed'}, 409),
          ),
          RemoteTripOpenStatus.closed,
        );
        expect(
          await statusFor(
            (_) async => json({'code': 'trip_request_not_found'}, 404),
          ),
          RemoteTripOpenStatus.closed,
        );
        // BusAPI could not say: the request may well have been cancelled.
        for (final code in [401, 500, 502, 503]) {
          expect(
            await statusFor((_) async => json({'code': 'x'}, code)),
            RemoteTripOpenStatus.unavailable,
            reason: 'HTTP $code',
          );
        }
        expect(
          await statusFor((_) async => throw http.ClientException('offline')),
          RemoteTripOpenStatus.unavailable,
        );
        expect(
          await statusFor((_) async => throw TimeoutException('slow')),
          RemoteTripOpenStatus.unavailable,
        );
        // A 2xx that is not this request, or not open, is not a confirmation.
        expect(
          await statusFor(
            (_) async => json(openedPayload(requestId: 'tr_other'), 200),
          ),
          RemoteTripOpenStatus.unavailable,
        );
        expect(
          await statusFor(
            (_) async => json(openedPayload(status: 'cancelled'), 200),
          ),
          RemoteTripOpenStatus.unavailable,
        );
        expect(
          await statusFor(
            (_) async => json(
              openedPayload(appLink: '/route/tpe/355841368?routeId=TPE307'),
              200,
            ),
          ),
          RemoteTripOpenStatus.unavailable,
        );

        AuthTokenStore.token = null;
        requests.clear();
        expect(
          (await RemoteTripService.instance.openRequest('tr_1')).status,
          RemoteTripOpenStatus.unavailable,
        );
        expect(requests, isEmpty);
      },
    );

    test(
      'an unconfirmed request is not marked handled and can be retried',
      () async {
        var answer = RemoteTripOpenResult.unavailable;
        var verifications = 0;
        final opener = RemoteTripOpener(
          verify: (_) async {
            verifications++;
            return answer;
          },
          activeTrip: () async => null,
          reporter: RemoteTripStatusReporter(
            send: (_, _, {reason}) async => RemoteTripReportResult.accepted,
          ),
        );
        Future<bool> neverAsked(ActiveTripInfo _, VerifiedRemoteTrip _) =>
            throw StateError('no trip is active');

        final first = await opener.open('tr_1', confirmReplace: neverAsked);
        expect(first.kind, RemoteTripOpenDecisionKind.unavailable);
        expect(first.launch, isNull);
        expect(opener.isSettledOrOpening('tr_1'), isFalse);

        answer = RemoteTripOpenResult.verified(verifiedTrip());
        final retried = await opener.open('tr_1', confirmReplace: neverAsked);
        expect(retried.kind, RemoteTripOpenDecisionKind.start);
        expect(retried.launch?.trip.requestId, 'tr_1');
        expect(retried.launch?.replaceTripKey, isNull);
        expect(verifications, 2);

        // Answered now: tapping it again does nothing.
        final again = await opener.open('tr_1', confirmReplace: neverAsked);
        expect(again.kind, RemoteTripOpenDecisionKind.ignored);
        expect(verifications, 2);
      },
    );

    test(
      'a closed request is settled; one being opened is not opened twice',
      () async {
        final pending = Completer<RemoteTripOpenResult>();
        final opener = RemoteTripOpener(
          verify: (id) => id == 'tr_closed'
              ? Future.value(RemoteTripOpenResult.closed)
              : pending.future,
          activeTrip: () async => null,
        );
        Future<bool> neverAsked(ActiveTripInfo _, VerifiedRemoteTrip _) =>
            throw StateError('no trip is active');

        expect(
          (await opener.open('tr_closed', confirmReplace: neverAsked)).kind,
          RemoteTripOpenDecisionKind.closed,
        );
        expect(opener.isSettledOrOpening('tr_closed'), isTrue);

        final first = opener.open('tr_1', confirmReplace: neverAsked);
        expect(
          (await opener.open('tr_1', confirmReplace: neverAsked)).kind,
          RemoteTripOpenDecisionKind.ignored,
        );
        pending.complete(RemoteTripOpenResult.verified(verifiedTrip()));
        expect((await first).kind, RemoteTripOpenDecisionKind.start);
      },
    );
  });

  group('P1-2: started only when the monitor took up this trip', () {
    test(
      'every outcome but this very trip started is not reported as started',
      () {
        RemoteTripReport report(
          TripMonitorStartOutcome outcome, {
          String? tripSessionId = 'remote-1',
        }) => remoteTripReportForStart(outcome, tripSessionId: tripSessionId);

        expect(
          report(
            const TripMonitorStartOutcome(
              TripMonitorStartStatus.started,
              tripSessionId: 'remote-1',
            ),
          ),
          RemoteTripReport.started,
        );
        // Held off by a pause of the same stops.
        expect(
          report(const TripMonitorStartOutcome(TripMonitorStartStatus.paused)),
          const RemoteTripReport('failed', 'other'),
        );
        // Android refused the foreground service.
        expect(
          report(
            const TripMonitorStartOutcome(
              TripMonitorStartStatus.failed,
              reason: 'permission_required',
            ),
          ),
          const RemoteTripReport('failed', 'permission_required'),
        );
        expect(
          report(
            const TripMonitorStartOutcome(
              TripMonitorStartStatus.failed,
              reason: 'something_new',
            ),
          ),
          const RemoteTripReport('failed', 'other'),
        );
        // Another trip runs, not this one.
        expect(
          report(
            const TripMonitorStartOutcome(
              TripMonitorStartStatus.started,
              tripSessionId: 'someone-else',
            ),
          ),
          const RemoteTripReport('failed', 'other'),
        );
        expect(
          report(
            const TripMonitorStartOutcome(TripMonitorStartStatus.started),
            tripSessionId: null,
          ),
          const RemoteTripReport('failed', 'other'),
        );
        expect(
          report(TripMonitorStartOutcome.unknown),
          const RemoteTripReport('failed', 'other'),
        );
        expect(
          report(
            const TripMonitorStartOutcome(TripMonitorStartStatus.activeTrip),
          ),
          RemoteTripReport.activeTrip,
        );
      },
    );

    group('AndroidTripMonitor.startChecked', () {
      const channel = MethodChannel(
        'tw.avianjay.taiwanbus.flutter/trip_monitor',
      );
      final calls = <MethodCall>[];
      late Object? Function(MethodCall call) answer;

      setUp(() {
        calls.clear();
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              calls.add(call);
              return answer(call);
            });
      });

      tearDown(() {
        debugDefaultTargetPlatformOverride = null;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      TripMonitorSession session(String tripSessionId) => TripMonitorSession(
        providerName: 'tpe',
        routeKey: 355841368,
        routeName: '307',
        pathId: 1,
        pathName: '往板橋',
        appInForeground: true,
        backgroundLocationAlwaysGranted: false,
        boardingStopId: 2001,
        destinationStopId: 2005,
        tripSessionId: tripSessionId,
        stops: const [],
      );

      test('passes the guard and what the service said', () async {
        answer = (call) => {
          'status': 'active_trip',
          'activeTrip': {
            'key': 'trip:41',
            'provider': 'tpe',
            'routeKey': 99,
            'pathId': 0,
            'routeName': '265',
            'hasBoarded': true,
          },
        };

        final outcome = await AndroidTripMonitor.startChecked(
          session('remote-1'),
          replaceTripKey: 'trip:7',
        );

        expect(outcome.status, TripMonitorStartStatus.activeTrip);
        expect(outcome.activeTrip?.key, 'trip:41');
        expect(outcome.activeTrip?.hasBoarded, isTrue);
        final call = calls.single;
        expect(call.method, 'startTripMonitorChecked');
        final arguments = call.arguments as Map;
        expect(arguments['guardActiveTrip'], isTrue);
        expect(arguments['replaceTripKey'], 'trip:7');
        expect((arguments['session'] as Map)['tripSessionId'], 'remote-1');
      });

      test(
        'a start not heard back from counts only if its trip is tracked',
        () async {
          Object? tracked;
          answer = (call) => switch (call.method) {
            'startTripMonitorChecked' => {'status': 'unknown'},
            'getActiveTrip' => tracked,
            _ => null,
          };

          tracked = null;
          expect(
            (await AndroidTripMonitor.startChecked(session('remote-1'))).status,
            TripMonitorStartStatus.unknown,
          );

          tracked = {
            'key': 'trip:41',
            'provider': 'tpe',
            'routeKey': 99,
            'pathId': 0,
            'tripSessionId': 'rider-a',
          };
          expect(
            (await AndroidTripMonitor.startChecked(session('remote-1'))).status,
            TripMonitorStartStatus.unknown,
          );

          final cleared = {
            'key': 'trip:42',
            'provider': 'tpe',
            'routeKey': 355841368,
            'pathId': 1,
            'tripSessionId': 'remote-1',
            'boardingStopId': 2001,
          };
          tracked = cleared;
          // A destination may have been cleared while keeping the same
          // tripSessionId. That no longer confirms this request.
          expect(
            (await AndroidTripMonitor.startChecked(session('remote-1'))).status,
            TripMonitorStartStatus.unknown,
          );
          tracked = {...cleared, 'destinationStopId': 2005};
          final confirmed = await AndroidTripMonitor.startChecked(
            session('remote-1'),
          );
          expect(confirmed.status, TripMonitorStartStatus.started);
          expect(confirmed.tripKey, 'trip:42');
          expect(
            remoteTripReportForStart(confirmed, tripSessionId: 'remote-1'),
            RemoteTripReport.started,
          );
        },
      );

      test('an engine that is not there is not a start', () async {
        answer = (call) => throw PlatformException(code: 'detached');
        final outcome = await AndroidTripMonitor.startChecked(
          session('remote-1'),
        );
        expect(outcome.status, TripMonitorStartStatus.unknown);
      });
    });

    test(
      'a report that could not be sent is sent again until BusAPI takes it',
      () async {
        final sent = <String>[];
        final answers = [
          RemoteTripReportResult.failed,
          RemoteTripReportResult.failed,
          RemoteTripReportResult.accepted,
        ];
        final scheduled = <Duration>[];
        void Function()? due;
        final reporter = RemoteTripStatusReporter(
          send: (id, status, {reason}) async {
            sent.add('$id:$status:$reason');
            return answers.removeAt(0);
          },
          retryDelays: const [Duration(seconds: 5), Duration(seconds: 15)],
          schedule: (delay, callback) {
            scheduled.add(delay);
            due = callback;
            // Fired by hand above; this one never runs.
            return Timer(const Duration(days: 1), () {})..cancel();
          },
        );

        expect(
          await reporter.report('tr_1', 'started'),
          RemoteTripReportResult.failed,
        );
        expect(reporter.isPending('tr_1'), isTrue);
        expect(scheduled, [const Duration(seconds: 5)]);

        due!();
        await pumpEventQueue();
        expect(scheduled, [
          const Duration(seconds: 5),
          const Duration(seconds: 15),
        ]);
        expect(reporter.isPending('tr_1'), isTrue);

        // Coming back to the app sends it at once.
        reporter.retryNow();
        await pumpEventQueue();
        expect(sent, [
          'tr_1:started:null',
          'tr_1:started:null',
          'tr_1:started:null',
        ]);
        expect(reporter.isPending('tr_1'), isFalse);
      },
    );

    test(
      'coming back to the app does not use up the retries still to come',
      () async {
        var sent = 0;
        final scheduled = <Duration>[];
        void Function()? due;
        final reporter = RemoteTripStatusReporter(
          send: (_, _, {reason}) async {
            sent++;
            return RemoteTripReportResult.failed;
          },
          retryDelays: const [Duration(seconds: 5), Duration(seconds: 15)],
          schedule: (delay, callback) {
            scheduled.add(delay);
            due = callback;
            return Timer(const Duration(days: 1), () {})..cancel();
          },
        );

        await reporter.report('tr_1', 'started');
        for (var i = 0; i < 4; i++) {
          reporter.retryNow();
          await pumpEventQueue();
        }
        expect(sent, 5);
        expect(scheduled, List.filled(5, const Duration(seconds: 5)));

        due!();
        await pumpEventQueue();
        expect(scheduled.last, const Duration(seconds: 15));
        expect(reporter.isPending('tr_1'), isTrue);
        due!();
        await pumpEventQueue();
        expect(sent, 7);
        expect(reporter.isPending('tr_1'), isFalse, reason: 'it still ends');
      },
    );

    test(
      'a closed request is not reported again, and gives up in time',
      () async {
        var calls = 0;
        final closed = RemoteTripStatusReporter(
          send: (_, _, {reason}) async {
            calls++;
            return RemoteTripReportResult.closed;
          },
          schedule: (_, _) => throw StateError('nothing to retry'),
        );
        expect(
          await closed.report('tr_1', 'started'),
          RemoteTripReportResult.closed,
        );
        expect(closed.isPending('tr_1'), isFalse);
        expect(calls, 1);

        final down = RemoteTripStatusReporter(
          send: (_, _, {reason}) async => RemoteTripReportResult.failed,
          retryDelays: const [],
          schedule: (_, _) => throw StateError('no retries left'),
        );
        await down.report('tr_2', 'started');
        expect(down.isPending('tr_2'), isFalse);
      },
    );
  });

  group('P1-3: a trip being tracked is kept unless the rider agrees', () {
    late List<String> reported;
    late RemoteTripStatusReporter reporter;

    setUp(() {
      reported = [];
      reporter = RemoteTripStatusReporter(
        send: (id, status, {reason}) async {
          reported.add('$id:$status:$reason');
          return RemoteTripReportResult.accepted;
        },
      );
    });

    RemoteTripOpener opener(ActiveTripInfo? active) => RemoteTripOpener(
      verify: (id) async =>
          RemoteTripOpenResult.verified(verifiedTrip(requestId: id)),
      activeTrip: () async => active,
      reporter: reporter,
    );

    test(
      'iOS review: dismissal is retryable, decline is final and duplicate taps do not launch',
      () async {
        final phone = opener(null);
        var reviews = 0;
        Future<RemoteTripOpenDecision> review(bool? answer) => phone.open(
          'tr_1',
          confirmStart: (trip) async {
            reviews++;
            expect(trip.boardStopName, '台北車站');
            expect(trip.destStopName, '西門');
            return answer;
          },
          confirmReplace: (_, _) async => throw StateError('no active trip'),
        );
        expect((await review(null)).launch, isNull);
        expect(phone.isSettledOrOpening('tr_1'), isFalse);
        expect((await review(false)).launch, isNull);
        expect((await review(true)).launch, isNull);
        expect(reviews, 2);
        expect(reported, ['tr_1:declined:user_declined']);
      },
    );

    test(
      'iOS accepting a request still requires separate confirmation before replacing a trip',
      () async {
        final order = <String>[];
        final decision = await opener(otherTrip).open(
          'tr_1',
          confirmStart: (trip) async {
            order.add('review');
            return true;
          },
          confirmReplace: (_, _) async {
            order.add('replace');
            return false;
          },
        );
        expect(order, ['review', 'replace']);
        expect(decision.launch, isNull);
        expect(reported, ['tr_1:declined:active_trip']);
      },
    );

    test(
      'by default the trip is kept and the request declined as active_trip',
      () async {
        final shown = <(String, String)>[];
        final decision = await opener(otherTrip).open(
          'tr_1',
          confirmReplace: (active, trip) async {
            shown.add((active.key, trip.requestId));
            return false;
          },
        );
        await pumpEventQueue();

        expect(decision.kind, RemoteTripOpenDecisionKind.keptActiveTrip);
        expect(decision.launch, isNull);
        expect(shown, [('trip:41', 'tr_1')]);
        expect(reported, ['tr_1:declined:active_trip']);
      },
    );

    test('replacing names the very trip the rider agreed to give up', () async {
      final decision = await opener(
        otherTrip,
      ).open('tr_1', confirmReplace: (_, _) async => true);

      expect(decision.kind, RemoteTripOpenDecisionKind.start);
      expect(decision.launch?.replaceTripKey, 'trip:41');
      expect(reported, isEmpty);
    });

    test(
      'nothing to ask when no trip, or this same trip, is tracked',
      () async {
        Future<bool> neverAsked(ActiveTripInfo _, VerifiedRemoteTrip _) =>
            throw StateError('should not ask');

        final idle = await opener(
          null,
        ).open('tr_1', confirmReplace: neverAsked);
        expect(idle.kind, RemoteTripOpenDecisionKind.start);
        expect(idle.launch?.replaceTripKey, isNull);

        const sameTrip = ActiveTripInfo(
          key: 'trip:42',
          providerName: 'tpe',
          routeKey: 355841368,
          pathId: 1,
          boardingStopId: 2001,
          destinationStopId: 2005,
        );
        final same = await opener(
          sameTrip,
        ).open('tr_2', confirmReplace: neverAsked);
        expect(same.kind, RemoteTripOpenDecisionKind.start);

        // A ride paused on board for a destination is never "the same trip".
        const pausedOnBoard = ActiveTripInfo(
          key: 'pause:1',
          providerName: 'tpe',
          routeKey: 355841368,
          pathId: 1,
          boardingStopId: 2001,
          awaitingDestination: true,
        );
        var asked = false;
        await opener(pausedOnBoard).open(
          'tr_3',
          confirmReplace: (_, _) async {
            asked = true;
            return false;
          },
        );
        expect(asked, isTrue);
      },
    );

    test('ActiveTripInfo reads what the service reports', () {
      final info = ActiveTripInfo.fromMap({
        'key': 'trip:41',
        'provider': 'tpe',
        'routeKey': 99,
        'pathId': 0,
        'routeName': '265',
        'pathName': ' ',
        'boardingStopId': 9007199254740,
        'destinationStopName': '捷運景美站',
        'hasBoarded': true,
        'awaitingDestination': false,
      })!;
      expect(info.pathName, isNull);
      expect(info.boardingStopId, 9007199254740);
      expect(info.destinationStopName, '捷運景美站');
      expect(info.hasBoarded, isTrue);
      expect(ActiveTripInfo.fromMap({'key': 'x'}), isNull);
      expect(ActiveTripInfo.fromMap(null), isNull);
    });

    Future<Future<bool>> showDialogFor(WidgetTester tester) async {
      late Future<bool> result;
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('zh', 'TW'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () {
                result = confirmReplaceActiveTrip(
                  context,
                  otherTrip,
                  verifiedTrip(),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      return result;
    }

    testWidgets('the dialog shows both trips and keeps the current one', (
      tester,
    ) async {
      final kept = await showDialogFor(tester);
      expect(find.textContaining('265'), findsOneWidget);
      expect(find.textContaining('公館 → 捷運景美站'), findsOneWidget);
      expect(find.textContaining('已上車'), findsOneWidget);
      expect(find.textContaining('307（往板橋）'), findsOneWidget);
      expect(find.textContaining('台北車站 → 西門'), findsOneWidget);
      await tester.tap(find.text('保留目前行程'));
      await tester.pumpAndSettle();
      expect(await kept, isFalse);

      final dismissed = await showDialogFor(tester);
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(await dismissed, isFalse);

      final replaced = await showDialogFor(tester);
      await tester.tap(find.text('改追蹤新行程'));
      await tester.pumpAndSettle();
      expect(await replaced, isTrue);
    });
  });

  group('PR #136 change request', () {
    TripMonitorSession onScreen({
      String tripSessionId = 'set-up-1',
      String providerName = 'tpe',
      int routeKey = 355841368,
      int pathId = 1,
      int? boardingStopId = 2001,
      int? destinationStopId = 2005,
    }) => TripMonitorSession(
      providerName: providerName,
      routeKey: routeKey,
      routeName: '307',
      pathId: pathId,
      pathName: '往板橋',
      appInForeground: true,
      backgroundLocationAlwaysGranted: true,
      boardingStopId: boardingStopId,
      destinationStopId: destinationStopId,
      tripSessionId: tripSessionId,
      stops: const [],
    );

    test('only the trip BusAPI confirmed, as it was set up, is started', () {
      final trip = verifiedTrip();
      RemoteTripReport? change(TripMonitorSession session) =>
          remoteTripSetUpChange(
            trip,
            session,
            acceptedTripSessionId: 'set-up-1',
          );

      expect(change(onScreen()), isNull);
      const declined = RemoteTripReport('declined', 'user_declined');
      expect(change(onScreen(tripSessionId: 'set-up-2')), declined);
      expect(change(onScreen(boardingStopId: 2002)), declined);
      expect(change(onScreen(destinationStopId: 2004)), declined);
      expect(change(onScreen(destinationStopId: null)), declined);
      expect(change(onScreen(pathId: 0)), declined);
      expect(change(onScreen(routeKey: 1)), declined);
      expect(change(onScreen(providerName: 'txg')), declined);
      expect(
        remoteTripSetUpChange(trip, onScreen(), acceptedTripSessionId: null),
        const RemoteTripReport('failed', 'other'),
      );
    });

    group('a request prompt answered late', () {
      late List<String> reported;
      late Completer<RemoteTripOpenResult> answer;
      late RemoteTripOpener opener;

      setUp(() {
        reported = [];
        answer = Completer<RemoteTripOpenResult>();
        opener = RemoteTripOpener(
          verify: (_) => answer.future,
          activeTrip: () async => null,
          reporter: RemoteTripStatusReporter(
            send: (id, status, {reason}) async {
              reported.add('$id:$status:$reason');
              return RemoteTripReportResult.accepted;
            },
          ),
        );
      });

      Future<bool> neverAsked(ActiveTripInfo _, VerifiedRemoteTrip _) =>
          throw StateError('no trip is active');

      test('does not turn down a request opened from its push', () async {
        answer.complete(RemoteTripOpenResult.verified(verifiedTrip()));
        final opened = await opener.open('tr_1', confirmReplace: neverAsked);
        expect(opened.kind, RemoteTripOpenDecisionKind.start);

        expect(opener.decline('tr_1'), isFalse);
        await pumpEventQueue();
        expect(reported, isEmpty, reason: 'started is the route screen\'s');
      });

      test('does not turn down a request being opened', () async {
        final opening = opener.open('tr_1', confirmReplace: neverAsked);
        expect(opener.decline('tr_1'), isFalse);

        answer.complete(RemoteTripOpenResult.verified(verifiedTrip()));
        expect((await opening).kind, RemoteTripOpenDecisionKind.start);
        await pumpEventQueue();
        expect(reported, isEmpty);
      });

      test('turns down, once, a request not opened', () async {
        answer.complete(RemoteTripOpenResult.unavailable);
        await opener.open('tr_1', confirmReplace: neverAsked);

        expect(opener.decline('tr_1'), isTrue);
        expect(opener.decline('tr_1'), isFalse);
        expect(opener.decline(' '), isFalse);
        await pumpEventQueue();
        expect(reported, ['tr_1:declined:user_declined']);
        expect(
          (await opener.open('tr_1', confirmReplace: neverAsked)).kind,
          RemoteTripOpenDecisionKind.ignored,
        );
      });
    });
  });
}
