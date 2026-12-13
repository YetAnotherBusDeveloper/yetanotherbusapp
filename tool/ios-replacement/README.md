# Unsigned iOS host-only replacement check

This path is **not** the side-by-side alpha. It preserves the YABus host
bundle ID (`tw.avianjay.taiwanbus.flutter`) and `yabus:` links. It builds
9.9.9 (2), one build above 9.9.9 (1). This does not confer upgrade rights.
It never signs, installs, removes the old app, or publishes a release.

## Manual build

Only use the reviewed `super-alpha` branch of
`YetAnotherBusDeveloper/yetanotherbusapp`. Run **Build** (`build.yml`)
manually on that exact branch. Do not fall back to the default branch.
Check the selected ref and workflow revision first. The workflow code
comes from that revision, but the app source is fixed separately to
`899a9bc9fcfa45c4ab15c3e2f43304ad0014c0c9`. A normal Build is not this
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

The source overlay drops the widget dependency and embedding, App Group
and associated domain requests, Live Activities, native account callback,
and Google production configuration. It does not change the original app
project. It uses the developer channel and requires one exact
`YABUS_SUPER_ALPHA=true`, `APP_GIT_SHA` and `APP_UPDATE_CHANNEL=developer`
in Flutter's generated compiler settings. The unsigned device archive is
checked again for the expected host, version, SHA, architecture, and
absence of extensions and profiles.

Favorites, settings and searches use ordinary app preferences
(`lib/core/storage_service.dart`, keys `favorite_groups`, `app_settings`,
`search_history`). Widget data is a copy, not the source of these values.
The host-only build does not access that copy or provide widgets, Live
Activities, universal links, sign-in or account sync. It is not a data
sandbox: a genuine in-place update can read and write existing preferences.
Back up first. Verify the signing identity, entitlements, device and update
eligibility separately before installation. If verification fails, stop;
do not uninstall the app to work around an update failure.
