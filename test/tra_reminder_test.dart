import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/core/tra_reminder.dart';

import 'support/tra_timetable_fixture.dart';

void main() {
  final date = DateTime.utc(2027, 1, 31, 18);
  final early = DateTime.utc(2027, 1, 30);
  TraReminderPlan? plan(
    String departure,
    String arrival, {
    DateTime? now,
    String number = '123',
  }) => TraReminderPlan.fromTimetable(
    train(number, departure: departure, arrival: arrival),
    date,
    now ?? early,
  );

  test('interprets the chosen date in Taipei, not in the device time zone', () {
    final p = plan('07:00', '08:30:45')!;
    expect(p.arrivalUtc, DateTime.utc(2027, 1, 31, 0, 30, 45));
    expect(p.triggerUtc, DateTime.utc(2027, 1, 31, 0, 20, 45));
    expect(TraReminderPlan.taipeiLabel(p.triggerUtc), '2027-01-31 08:20:45');
  });

  test('an early Taipei arrival may be on the preceding UTC day', () {
    final p = plan('00:30', '01:40:00')!;
    expect(p.triggerUtc, DateTime.utc(2027, 1, 30, 17, 30));
    expect(TraReminderPlan.taipeiLabel(p.triggerUtc), '2027-01-31 01:30');
  });

  test(
    'explicit 24-hour rollover works across a month, plain rollover is ambiguous',
    () {
      final p = plan('23:40', '24:15')!;
      expect(p.triggerUtc, DateTime.utc(2027, 1, 31, 16, 5));
      expect(TraReminderPlan.taipeiLabel(p.triggerUtc), '2027-02-01 00:05');
      expect(plan('23:40', '00:15'), isNull);
    },
  );

  test(
    'rejects stale or too-short rides, but allows an already boarded passenger',
    () {
      expect(plan('08:00', '08:09:59'), isNull);
      expect(plan('08:00', '08:10'), isNotNull);
      expect(
        plan('08:00', '09:00', now: DateTime.utc(2027, 1, 31, 0, 30)),
        isNotNull,
      );
      expect(
        plan('08:00', '09:00', now: DateTime.utc(2027, 1, 31, 0, 50)),
        isNull,
      );
      expect(
        plan('08:00', '09:00', now: DateTime.utc(2027, 1, 31, 0, 51)),
        isNull,
      );
    },
  );

  test('requires a train and complete, valid OD times', () {
    for (final invalid in [
      '',
      'x',
      '2:02',
      '17:60',
      '18:44:60',
      '18:44:11:00',
      '28:10',
      '19:30Z',
    ]) {
      expect(plan('01:00', invalid), isNull, reason: invalid);
      expect(plan(invalid, '27:55'), isNull, reason: invalid);
    }
    expect(plan('09:00', '10:00', number: ' '), isNull);
  });
}
