import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'trip_presence.dart';

/// Discord application ID for the Android Social SDK path, injected with
/// `--dart-define=DISCORD_APP_ID=...`. Empty turns the Android path off.
const androidDiscordAppId = String.fromEnvironment('DISCORD_APP_ID');

/// MainActivity's side of the Android Discord Social SDK.
const androidDiscordSdkChannel = MethodChannel(
  'tw.avianjay.taiwanbus.flutter/discord_social_sdk',
);

/// Whether this Android build carries the SDK and the Discord app is
/// installed. Presence on Android only works through the Discord app.
Future<bool> isAndroidDiscordPresenceAvailable() async {
  if (kIsWeb ||
      defaultTargetPlatform != TargetPlatform.android ||
      androidDiscordAppId.isEmpty) {
    return false;
  }
  try {
    return await androidDiscordSdkChannel.invokeMethod<bool>(
          'isDiscordInstalled',
        ) ??
        false;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  }
}

/// Where the ride the background trip reminder is tracking stands; idle while
/// it tracks none (paused or stopped). It emits the current state first.
/// Android only.
Stream<TripPresenceState> androidTripMonitorPresence() {
  return const EventChannel(
    'tw.avianjay.taiwanbus.flutter/trip_monitor_state',
  ).receiveBroadcastStream().map(TripPresenceState.fromEvent);
}

/// Why Android presence last failed, shown under the settings switch. Null
/// while it works, so the section looks the same as on desktop.
final discordPresenceError = ValueNotifier<String?>(null);
