# Super Alpha (isolated QA only)

Use one switch for Flutter and the native runner. Set the commit SHA from
the checkout being tested, not from a different branch:

    flutter build windows --release --dart-define=YABUS_SUPER_ALPHA=true --dart-define=APP_GIT_SHA=<sha>
    flutter build apk --release --dart-define=YABUS_SUPER_ALPHA=true --dart-define=APP_GIT_SHA=<sha>

- **Windows:** zip the whole runner Release directory. Extract to a new
  folder. Do not use the normal installer, install over another copy, or
  register a URL protocol. Verify the EXE ProductName is **YABus Super Alpha**;
  Windows preferences and SQLite use its separate application support folder.
- **Android:** verify the APK uses package
  **tw.avianjay.taiwanbus.flutter.superalpha**, label **YABus Super Alpha**,
  local debug signing and no official app link filters. Never sign with
  a production key or publish to a store.
- **Accounts:** this profile has no authorized test identity provider.
  It ignores saved credentials and blocks sign-in, OAuth callbacks and
  account sync. Discord presence is also disabled even when the desktop app
  is running. Ads and Firebase startup are disabled. Public transit data is
  still available; this is not an offline mode.
- **Maps:** the isolated mobile app IDs use OpenStreetMap, even if a preference
  for Google Maps was restored. No production Maps SDK view is created.
- **Updates:** only manual replacement with another verified test build.
  This is not a Nightly, store or iOS release profile. Omitting the switch
  produces a normal build, not an isolated test artifact.

Run the opt-in regressions in addition to ordinary unflagged tests:

    flutter test --dart-define=YABUS_SUPER_ALPHA=true --dart-define=APP_UPDATE_CHANNEL=nightly --plain-name "Super Alpha" test/app_update_service_test.dart test/settings_navigation_test.dart test/super_alpha_profile_test.dart
