import 'dart:async';

import 'package:taiwanbus_flutter/core/christmas_theme.dart';

/// Pin unrelated tests to midsummer so neither the winter notice nor the
/// continuous snowfall depends on the day the tests run.
DateTime midsummer() => DateTime(2026, 6, 15, 12);

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  seasonalClock = midsummer;
  await testMain();
}
