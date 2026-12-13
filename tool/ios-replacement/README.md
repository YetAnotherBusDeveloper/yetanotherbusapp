# Unsigned iOS Live Activity replacement check

This path is **not** the side-by-side alpha. It preserves the YABus host
bundle ID (`tw.avianjay.taiwanbus.flutter`) and `yabus:` links. It builds
9.9.9 (3), one build above the host-only 9.9.9 (2). This does not confer upgrade rights.
It never signs, installs, removes the old app, or publishes a release.

## Manual build

Only use the reviewed `super-alpha` branch of
`YetAnotherBusDeveloper/yetanotherbusapp`. Run **Build** (`build.yml`)
manually on that exact branch. Do not fall back to the default branch.
Check the selected ref and workflow revision first. The workflow code
comes from that revision, but the app source is fixed separately to
`38a33e6a87b137272009e8976251e699e51851ae`. A normal Build is not this
replacement build.

- Leave both inputs blank to verify only. No archive is uploaded.
- For delivery, confirm the canonical ID above in `super_alpha_bundle`
  and pass one **public** age X25519 recipient (`age1…`) in
  `super_alpha_age`. Use a fresh recipient; keep its identity file on
  your machine. Never put private keys, profiles, device IDs, tokens or
  passwords in a dispatch, log, artifact or commit. Inputs can be public.
- Download the single encrypted artifact within one day. Extract GitHub's
  outer ZIP, compare the ciphertext SHA-256 with the run summary, then
  decrypt locally to a new file and compare its SHA-256 too:

  ```sh
  age --decrypt -i /private/path/to/identity -o unsigned.ipa super-alpha.ipa.age
  ```

The macOS runner necessarily handles plaintext **temporarily**. The job has
read-only repository permissions, no inherited signing secrets, no upload
of a plaintext IPA, and no Nightly job. The summary includes only hashes
and verification information.

## What changes in the disposable export

The disposable export keeps the existing WidgetKit extension with only
`BusArrivalLiveActivity`. The original iOS 17+ extension target is retained;
it is not a promise of Dynamic Island support on every device. The local
ActivityKit bridge uses `pushType: nil`; it doesn't need APNs or an App Group.
The app supplies updates, not the extension. New ETAs still need app network
access and background updates depend on iOS. There is no Home Screen widget,
shared favorites storage, universal links, native account callback or Google
production configuration. It uses the developer channel and requires one exact
`YABUS_SUPER_ALPHA=true`, `APP_GIT_SHA` and `APP_UPDATE_CHANNEL=developer`
in Flutter's generated compiler settings. The unsigned device archive is
checked again for the expected host, version, SHA, architecture, and
exactly one WidgetKit extension matching the host build and revision, and
absence of embedded profiles. Archive checks cannot confirm phone behavior.

Favorites, settings and searches use ordinary app preferences
(`lib/core/storage_service.dart`, keys `favorite_groups`, `app_settings`,
`search_history`). Widget data is a copy, not the source of these values.
The Live Activity build doesn't use that copy or offer account sync.
It is not a data sandbox: a genuine in-place update can read and write
existing preferences.
Back up first. Verify the signing identity, entitlements, device and update
eligibility separately before installation. If verification fails, stop;
do not uninstall the app to work around an update failure.

A later device build must sign the nested extension
(`tw.avianjay.taiwanbus.flutter.widgets`) and containing app separately
with the same signing identity. Each must have a compatible profile for
its own App ID and device. A host-only explicit profile cannot sign the
extension. Never strip the extension or change identity to work around a
profile mismatch. Neither profiles nor signing material belong in this job.
