import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import 'transit_repository.dart';

/// A single published timetable, never a prediction of the train's position.
final class TraReminderPlan {
  const TraReminderPlan._(this.train, this.departureUtc, this.arrivalUtc);

  static const _taipei = Duration(hours: 8);
  static const _lead = Duration(minutes: 10);
  static final _clock = RegExp(r'^([01]\d|2[0-7]):([0-5]\d)(?::([0-5]\d))?$');

  final TraOdTrain train;
  final DateTime departureUtc;
  final DateTime arrivalUtc;

  DateTime get triggerUtc => arrivalUtc.subtract(_lead);

  static String taipeiLabel(DateTime instant) {
    final local = instant.toUtc().add(_taipei);
    return local
        .toIso8601String()
        .substring(0, local.second == 0 ? 16 : 19)
        .replaceFirst('T', ' ');
  }

  static TraReminderPlan? fromTimetable(
    TraOdTrain train,
    DateTime serviceDate,
    DateTime now,
  ) {
    // The selected date is a Taiwan calendar date, even on devices overseas.
    // Wall clocks from the OD endpoint have no UTC offset or rollover flag.
    final midnight = DateTime.utc(
      serviceDate.year,
      serviceDate.month,
      serviceDate.day,
    ).subtract(_taipei);
    DateTime? parse(String value) {
      final match = _clock.firstMatch(value.trim());
      if (match == null) return null;
      return midnight.add(
        Duration(
          hours: int.parse(match[1]!),
          minutes: int.parse(match[2]!),
          seconds: int.parse(match[3] ?? '0'),
        ),
      );
    }

    final departure = parse(train.originDeparture);
    final arrival = parse(train.destArrival);
    if (train.trainNo.trim().isEmpty || departure == null || arrival == null) {
      return null;
    }
    // 24:15 is explicit; 23:45 → 00:15 is not. Never guess an extra day or
    // set a reminder before the passenger's scheduled boarding time.
    final plan = TraReminderPlan._(train, departure, arrival);
    if (plan.triggerUtc.isBefore(departure) || !plan.triggerUtc.isAfter(now)) {
      return null;
    }
    return plan;
  }
}

typedef PendingTraReminder = ({String id, String body});

class TraReminderService {
  const TraReminderService._();

  static const _channel = MethodChannel(
    'tw.avianjay.taiwanbus.flutter/tra_reminder',
  );

  static bool get supported =>
      const bool.fromEnvironment('YABUS_TRA_REMINDERS') &&
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.iOS;

  static Future<PendingTraReminder?> pending() async {
    if (!supported) throw MissingPluginException();
    final row = await _channel.invokeMapMethod<String, String>('pending');
    if (row == null) return null;
    final id = row['id'];
    final body = row['body'];
    if (id == null || id.isEmpty || body == null || body.isEmpty) {
      throw PlatformException(code: 'unavailable');
    }
    return (id: id, body: body);
  }

  static Future<void> cancel(String id) async {
    if (!supported) throw MissingPluginException();
    await _channel.invokeMethod<void>('cancel', {'id': id});
  }

  static Future<void> schedule({
    required TraReminderPlan plan,
    required String title,
    required String body,
    required bool Function() stillSelected,
  }) async {
    if (!supported) throw MissingPluginException();
    void checkSelection() {
      if (!stillSelected() || !plan.triggerUtc.isAfter(DateTime.now())) {
        throw PlatformException(code: 'changed');
      }
    }

    checkSelection();
    var permission = await Permission.notification.status;
    if (permission.isDenied) {
      checkSelection();
      permission = await Permission.notification.request();
    }
    if (!permission.isGranted) throw PlatformException(code: 'denied');
    // A system prompt may have kept the user away from the app for minutes.
    checkSelection();
    await _channel.invokeMethod<void>('schedule', {
      'title': title,
      'body': body,
      'triggerEpochSeconds': plan.triggerUtc.millisecondsSinceEpoch ~/ 1000,
    });
  }
}
