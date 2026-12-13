# Private iOS Super Alpha (not a distribution target)

This optional source export is for a **separate** developer build. It needs
Python 3.9+, Git, a Mac with Xcode/iOS SDK, CocoaPods and Flutter 3.44.0.
It does not create identifiers, provision a phone, sign, install or upload
anything. Do not re-sign the regular Nightly IPA: it has the normal identity.

Start from the reviewed, committed alpha integration. Choose an unused
reverse-DNS ID that **you** control ending in `.superalpha`. The ID below is
an example. Use a new sibling output path. Export reads committed HEAD only,
not worktree changes, .env files, installed Pods or signing material.

```sh
set -eu
SHA="$(git rev-parse HEAD)"
BUNDLE=org.example.transit.superalpha
python3 ios/scripts/test_prepare_super_alpha.py
python3 ios/scripts/prepare_super_alpha.py export "$BUNDLE" ../ios-alpha-src
cd ../ios-alpha-src
flutter pub get
flutter precache --ios
flutter build ios --release --no-codesign --config-only --flavor=YABus \
  --dart-define=YABUS_SUPER_ALPHA=true --dart-define=APP_GIT_SHA="$SHA" \
  --dart-define=APP_UPDATE_CHANNEL=developer
xcodebuild -hideShellScriptEnvironment -workspace ios/YABus.xcworkspace \
  -scheme YABus -configuration Release-YABus -sdk iphoneos \
  -destination 'generic/platform=iOS' -archivePath build/Alpha.xcarchive \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" archive
python3 ios/scripts/prepare_super_alpha.py check-app \
  build/Alpha.xcarchive/Products/Applications/YABus.app "$BUNDLE" "$SHA"
```

The generated host and widget use `$BUNDLE` and `$BUNDLE.widgets`. Both
use **only** `group.$BUNDLE`, even if other groups were available. The
widget and Live Activity open the app via `yabus-superalpha://`, not
`yabus://`. The generated native tests explicitly reject production
links and OAuth. No associated domains, production Google services file,
Maps API key or team are carried over. The linked ads SDK gets only
[Google's public example ID](https://developers.google.com/admob/ios/quick-start).
Shared Dart gates keep ads, Google Maps, Firebase, sign-in and updates off;
OpenStreetMap and public transport data still need network access.

**Stop at the unsigned archive for automated QA.** The metadata checker is
not a signature or device test. Before private device testing, the owner must
select their own team in the exported Xcode workspace and obtain compatible
development provisioning for **both** IDs and that one dedicated App Group.
If signing or App Group capability is unavailable, stop. Never reuse a
production ID/group, strip the widget or enable unrelated capabilities.
Use a generic build destination, not Run, until ownership and provisioning
are confirmed. Keep the same Release-YABus configuration and defines.

## Before installing a signed app

Use the **trusted source checkout** on a Mac to check the exact final
development-signed `.app`, not an unsigned intermediate or a store build.
Use the expected bundle and full SHA from the export, not values copied
from an unknown package. Repeat after any re-signing or repackaging.

```sh
python3 ios/scripts/verify_super_alpha_signing.py "$SIGNED_APP" "$BUNDLE" "$SHA" --check-device
```

The owner can enter the target device ID **locally at the hidden prompt**.
Do not send it in chat, set it in the environment or pass it as an argument.
Omitting the flag checks only that both profiles share at least one device;
that is **not** a check for this phone. The tool never contacts or installs
on a phone. Do not submit profiles, signing archives or keys to CI.

The command reuses `check-app`, calls macOS `codesign --verify --strict`
for both targets and compares the [signed entitlements and embedded
profiles](https://developer.apple.com/documentation/technotes/tn3125-inside-code-signing-provisioning-profiles)
in memory. Each target must have its own exact App ID, the same authorized
Apple signer, team, App ID prefix and dedicated group, a current development
profile and no unexpected signed capabilities. It does **not** establish
Apple server trust, revocation status, provenance of the source revision or
final iOS acceptance. No claim of device readiness follows from synthetic
tests (`python3 ios/scripts/test_verify_super_alpha_signing.py`).

Stop on any failure or if the installer proposes replacing an existing app.
On a compatible iPhone, separately test icon/name, independent favorites,
both widget deep links, and Live Activity start/update/end.
