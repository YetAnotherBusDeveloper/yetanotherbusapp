import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:taiwanbus_flutter/core/tra_reminder.dart';

import 'support/tra_timetable_fixture.dart';

const _rail = MethodChannel('tw.avianjay.taiwanbus.flutter/tra_reminder');
const _permission = MethodChannel('flutter.baseflow.com/permissions/methods');
const _enabled = bool.fromEnvironment('YABUS_TRA_REMINDERS');
final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);
final _bell = find.byKey(const ValueKey('tra-reminder'));

class _Channels {
  final calls = <String>[];
  Map<String, String>? pending;
  Map<String, dynamic>? scheduled;
  PermissionStatus permission = PermissionStatus.granted;
  String? failure;
  Completer<PermissionStatus>? prompt;

  void install(WidgetTester tester) {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_rail, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'pending':
          return pending;
        case 'schedule':
          if (failure != null) throw PlatformException(code: failure!);
          scheduled = Map<String, dynamic>.from(call.arguments as Map);
          pending = {'id': 'rail-test', 'body': scheduled!['body'] as String};
          return null;
        case 'cancel':
          expect(call.arguments, {'id': pending!['id']});
          pending = null;
          return null;
        default:
          throw StateError(call.method);
      }
    });
    messenger.setMockMethodCallHandler(_permission, (call) async {
      calls.add(call.method);
      final notification = Permission.notification.value;
      if (call.method == 'checkPermissionStatus') {
        expect(call.arguments, notification);
        return permission.index;
      }
      expect(call.method, 'requestPermissions');
      expect(call.arguments, [notification]);
      return {notification: (await prompt?.future ?? permission).index};
    });
  }
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<RailFixture> _today(WidgetTester tester) async {
  final repo = await openRail(tester, size: const Size(390, 844), active: true);
  repo.boards.single.complete([]);
  repo.timetables.single.complete([
    train('101', departure: '00:00', arrival: '00:06'),
  ]);
  await tester.pumpAndSettle();
  return repo;
}

Future<RailFixture> _tomorrow(WidgetTester tester) async {
  final repo = await _today(tester);
  await tester.tap(find.text("View tomorrow's trains"));
  await tester.pump();
  repo.timetables.last.complete([
    train('205', departure: '21:00', arrival: '22:10'),
  ]);
  await tester.pumpAndSettle();
  return repo;
}

Future<void> _choose(WidgetTester tester) async {
  await _tap(tester, _bell);
  await _tap(tester, find.textContaining('TRA 205 · North → South'));
}

void main() {
  testWidgets('the build opt-in alone cannot expose an iOS feature elsewhere', (
    tester,
  ) async {
    final channel = _Channels()..install(tester);
    await _today(tester);
    expect(_bell, findsNothing);
    expect(channel.calls, isEmpty);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets(
    'opening TRA never asks for permission or checks pending requests',
    (tester) async {
      final channel = _Channels()..install(tester);
      await _today(tester);
      expect(_bell, _enabled ? findsOneWidget : findsNothing);
      expect(channel.calls, isEmpty);
    },
    variant: _ios,
  );

  if (!_enabled) return;

  testWidgets('no permission prompt or schedule for an ineligible timetable', (
    tester,
  ) async {
    final channel = _Channels()..install(tester);
    await _today(tester);
    await _tap(tester, _bell);
    expect(find.textContaining('Choose stations and a date'), findsOneWidget);
    expect(channel.calls, ['pending']);
  }, variant: _ios);

  testWidgets(
    'confirming tomorrow uses the selected Taipei date; cancellation works after swapping',
    (tester) async {
      final channel = _Channels()..install(tester);
      final repo = await _tomorrow(tester);
      final day = repo.queries.last.$3;
      await _choose(tester);
      expect(find.textContaining('Remind me at $day 22:00'), findsOneWidget);
      expect(channel.calls, ['pending']);
      await _tap(tester, find.text('Set reminder'));
      expect(channel.calls, ['pending', 'checkPermissionStatus', 'schedule']);
      expect(channel.scheduled, {
        'title': 'TRA timetable reminder',
        'body':
            'TRA 205 · North → South\nScheduled arrival: $day 22:10 (Taiwan time)',
        'triggerEpochSeconds':
            DateTime.parse('${day}T14:00:00Z').millisecondsSinceEpoch ~/ 1000,
      });
      await tester.tap(find.byKey(const ValueKey('tra-swap')));
      await tester.pump();
      repo.timetables.last.completeError(Exception('connection lost'));
      await tester.pumpAndSettle();
      await _tap(tester, _bell);
      expect(find.textContaining('TRA 205 · North → South'), findsOneWidget);
      await _tap(tester, find.text('Cancel this reminder'));
      expect(channel.pending, isNull);
      expect(channel.calls.last, 'cancel');
    },
    variant: _ios,
  );

  testWidgets('closing confirmation never prompts or schedules', (
    tester,
  ) async {
    final channel = _Channels()..install(tester);
    await _tomorrow(tester);
    await _choose(tester);
    await _tap(tester, find.text('Close'));
    expect(channel.calls, ['pending']);
  }, variant: _ios);

  testWidgets(
    'denied notification permission cannot schedule or claim success',
    (tester) async {
      final channel = _Channels()
        ..permission = PermissionStatus.denied
        ..install(tester);
      await _tomorrow(tester);
      await _choose(tester);
      await _tap(tester, find.text('Set reminder'));
      expect(channel.calls, [
        'pending',
        'checkPermissionStatus',
        'requestPermissions',
      ]);
      expect(
        find.text('Allow notifications to use arrival alerts.'),
        findsOneWidget,
      );
    },
    variant: _ios,
  );

  testWidgets('a stale selection after the permission sheet is never sent', (
    tester,
  ) async {
    final channel = _Channels()
      ..permission = PermissionStatus.denied
      ..prompt = Completer()
      ..install(tester);
    await _tomorrow(tester);
    await _choose(tester);
    await _tap(tester, find.text('Set reminder'));
    expect(channel.calls.last, 'requestPermissions');
    await tester.pumpWidget(const SizedBox.shrink());
    channel.prompt!.complete(PermissionStatus.granted);
    await tester.pumpAndSettle();
    expect(channel.calls, isNot(contains('schedule')));
  }, variant: _ios);

  testWidgets('a previous reminder is never silently replaced', (tester) async {
    final channel = _Channels()
      ..pending = {'id': 'old', 'body': 'Earlier train'}
      ..install(tester);
    await _tomorrow(tester);
    await _tap(tester, _bell);
    expect(find.textContaining('Earlier train'), findsOneWidget);
    await _tap(tester, find.text('Close'));
    expect(channel.calls, ['pending']);
    expect(channel.pending?['id'], 'old');
  }, variant: _ios);

  testWidgets('native admission failure does not clear or promise a reminder', (
    tester,
  ) async {
    final channel = _Channels()
      ..failure = 'changed'
      ..install(tester);
    await _tomorrow(tester);
    await _choose(tester);
    await _tap(tester, find.text('Set reminder'));
    expect(channel.calls.last, 'schedule');
    expect(channel.calls, isNot(contains('cancel')));
    expect(
      find.textContaining('The train, time or reminder has changed'),
      findsOneWidget,
    );
    expect(find.text('Scheduled a one-time TRA reminder.'), findsNothing);
  }, variant: _ios);

  testWidgets(
    'an expired plan is rejected before touching permissions or native scheduling',
    (tester) async {
      final channel = _Channels()..install(tester);
      final plan = TraReminderPlan.fromTimetable(
        train('200'),
        DateTime.utc(2020, 1, 1),
        DateTime.utc(2019),
      )!;
      await expectLater(
        TraReminderService.schedule(
          plan: plan,
          title: '',
          body: '',
          stillSelected: () => true,
        ),
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', 'changed'),
        ),
      );
      expect(channel.calls, isEmpty);
    },
    variant: _ios,
  );
}
