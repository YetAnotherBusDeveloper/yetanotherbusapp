import 'dart:async';

import 'package:taiwanbus_flutter/core/christmas_theme.dart';

/// Midsummer, for every test that does not set a date of its own. Otherwise
/// the home page would grow a Christmas card in each run made in December.
DateTime midsummer() => DateTime(2026, 6, 15, 12);

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  seasonalClock = midsummer;
  await testMain();
}
