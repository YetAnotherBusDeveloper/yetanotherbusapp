#!/usr/bin/env python3
"""Create a disposable, unsigned iOS source tree. Never modify a checkout or sign."""
import argparse
import base64
import io
import json
import os
from pathlib import Path, PurePosixPath
import plistlib
import re
import subprocess
import zipfile

ROOT = Path(__file__).resolve().parents[2]
HOST = "ios/YABus"
WIDGET = "ios/YABusWidgets"
PROJECT = "ios/YABus.xcodeproj/project.pbxproj"
SCRIPT = "ios/scripts/prepare_super_alpha.py"
GOOGLE = HOST + "/GoogleService-Info.plist"
PROD = "tw.avianjay.taiwanbus.flutter"
GROUPS = "com.apple.security.application-groups"
SCHEME = "yabus-superalpha"
LABEL = "YABus Super Alpha"
INFO = (HOST + "/Info.plist", WIDGET + "/Info.plist")
ENTITLEMENTS = (HOST + "/YABus.entitlements", WIDGET + "/YABusWidgets.entitlements")
CREDENTIAL_KEYS = {"GMSApiKey", "GIDClientID", "GIDServerClientID"}
# The iOS SDK is linked even with AdService disabled. Use Google's public sample,
# never the production app ID: https://developers.google.com/admob/ios/quick-start
TEST_ADMOB_ID = "ca-app-pub-3940256099942544~1458002511"


def require(ok, problem):
    if not ok:
        raise ValueError(problem)


def validate_identity(bundle, sha):
    require(re.fullmatch(r"[0-9a-f]{40}", sha), "Expected a full source commit")
    label = r"[a-z](?:[a-z0-9-]{0,61}[a-z0-9])?"
    require(len(bundle) <= 190 and re.fullmatch(rf"(?:{label}\.){{2,}}superalpha", bundle)
            and not bundle.startswith(("tw.avianjay.", "group.")),
            "Use a dedicated nonproduction reverse-DNS bundle ending in .superalpha")


def read_sources():
    def git(*args):
        return subprocess.check_output(("git", *args), cwd=ROOT)

    sha = git("rev-parse", "--verify", "HEAD^{commit}").decode().strip()
    # Only these committed inputs: no local configuration, profiles, Pods or CI jobs.
    archive = git("-c", "core.autocrlf=false", "archive", "--format=zip", sha, "--", ".metadata", "assets", "ios",
                  "lib", "l10n.yaml", "pubspec.lock", "pubspec.yaml", f":(exclude){GOOGLE}")
    files = {}
    with zipfile.ZipFile(io.BytesIO(archive)) as z:
        for info in z.infolist():
            if info.is_dir():
                continue
            name = info.filename
            require(not PurePosixPath(name).is_absolute() and ".." not in PurePosixPath(name).parts
                    and "\\" not in name and ":" not in name and (info.external_attr >> 28) in (0, 8)
                    and name != GOOGLE and not name.lower().endswith(
                        (".mobileprovision", ".p12", ".cer", ".pem", ".p8", ".key")),
                    "Unexpected source archive entry")
            files[name] = z.read(info)
    require(files.get(SCRIPT) == Path(__file__).read_bytes().replace(b"\r\n", b"\n"),
            "Use the committed generator from the same source revision")
    return sha, files


def replace(files, path, pattern, replacement, count=1):
    text, matches = re.subn(pattern, lambda _: replacement, files[path].decode(), flags=re.M)
    require(matches == count, f"Unexpected source layout: {path}")
    files[path] = text.encode()


def validate_info(pair, bundle, sha, *, built):
    app, widget = pair
    for info, suffix, title in ((app, "", LABEL), (widget, ".widgets", LABEL + " Widgets")):
        expected = bundle + suffix if built else "$(PRODUCT_BUNDLE_IDENTIFIER)"
        require(info["CFBundleIdentifier"] == expected and info["CFBundleDisplayName"] == title
                and info["YABusGitSha"] == sha and info["NSSupportsLiveActivities"] is True,
                "Wrong app/widget identity, revision or Live Activity settings")
        require(not CREDENTIAL_KEYS.intersection(info), "Unexpected production SDK configuration")
    require(app["CFBundleURLTypes"] == [{"CFBundleURLName": bundle,
             "CFBundleURLSchemes": [SCHEME]}] and "CFBundleURLTypes" not in widget
            and app["FlutterDeepLinkingEnabled"] is False,
            "Unexpected URL registration")
    require(app.get("GADApplicationIdentifier") == TEST_ADMOB_ID
            and app.get("FIREBASE_ANALYTICS_COLLECTION_DEACTIVATED") is True
            and app.get("FirebaseMessagingAutoInitEnabled") is False,
            "Production SDK settings are not isolated")
    require("location" in app["UIBackgroundModes"] and
            widget["NSExtension"]["NSExtensionPointIdentifier"] == "com.apple.widgetkit-extension",
            "Missing background location or WidgetKit")


def validate_sources(files, bundle, sha):
    validate_identity(bundle, sha)
    validate_info([plistlib.loads(files[name]) for name in INFO], bundle, sha, built=False)
    require(all(plistlib.loads(files[name]) == {GROUPS: ["group." + bundle]}
                for name in ENTITLEMENTS), "Wrong App Group or additional entitlement")
    project = files[PROJECT].decode()
    expected = [bundle + suffix for suffix in ("", ".widgets", ".YABusTests") for _ in range(6)]
    require(sorted(re.findall(r"PRODUCT_BUNDLE_IDENTIFIER = ([^;]+);", project)) == sorted(expected)
            and not re.search(r"DEVELOPMENT_TEAM|DevelopmentTeam|PROVISIONING_PROFILE|GoogleService-Info", project)
            and project.count("prepare_super_alpha.py") == 2 and GOOGLE not in files,
            "Unexpected bundle, signing, Google or build phase settings")
    for name, guard in (("lib/widgets/platform_map_provider.dart", b"if (isSuperAlphaBuild || kIsWeb)"),
                        ("lib/core/ad_service.dart", b"!isSuperAlphaBuild &&"),
                        ("lib/core/firebase_bootstrap.dart", b"if (isSuperAlphaBuild ||"),
                        ("lib/core/build_profile.dart", b"bool.fromEnvironment('YABUS_SUPER_ALPHA')")):
        require(guard in files[name], f"Missing shared Super Alpha guard in {name}")


def prepare(files, bundle, sha):
    validate_identity(bundle, sha)
    for index, path in enumerate(INFO):
        info = plistlib.loads(files[path])
        info["CFBundleDisplayName"] = LABEL + (" Widgets" if index else "")
        info["YABusGitSha"] = sha
        if not index:
            info["CFBundleURLTypes"] = [{"CFBundleURLName": bundle, "CFBundleURLSchemes": [SCHEME]}]
            info["FlutterDeepLinkingEnabled"] = False  # the native bridge owns widget URLs
            info["GADApplicationIdentifier"] = TEST_ADMOB_ID
            info["FIREBASE_ANALYTICS_COLLECTION_DEACTIVATED"] = True
            info["FirebaseMessagingAutoInitEnabled"] = False
            for key in CREDENTIAL_KEYS:
                info.pop(key, None)
        files[path] = plistlib.dumps(info, sort_keys=False)
        files[ENTITLEMENTS[index]] = plistlib.dumps({GROUPS: ["group." + bundle]})

    replace(files, PROJECT, r"^.*GoogleService-Info\.plist.*\n", "", 4)
    replace(files, PROJECT, r"^\s*DEVELOPMENT_TEAM = [^;]*;\n", "", 6)
    replace(files, PROJECT, re.escape("PRODUCT_BUNDLE_IDENTIFIER = " + PROD),
            "PRODUCT_BUNDLE_IDENTIFIER = " + bundle, 18)
    # Run before both the Flutter build and the widget metadata phase. Preserve the
    # actual scripts (including paths with quotes) from the current project.
    for target, marker in (("app", 'xcode_backend.sh\\" build'),
                           ("widget", "configure_widget_build_info.sh")):
        pattern = r'^\s*shellScript = (".*' + re.escape(marker) + r'.*");$'
        phase, = re.findall(pattern, files[PROJECT].decode(), flags=re.M)
        guard = (f'python3 "$SRCROOT/scripts/prepare_super_alpha.py" guard '
                 f'{target} {bundle} {sha} || exit 1\n')
        if target == "widget":
            guard += f'export APP_GIT_SHA={sha}\n'
        replace(files, PROJECT, re.escape(phase), json.dumps(guard + json.loads(phase)))

    replace(files, HOST + "/AppDelegate.swift", r"^ +GMSServices\.provideAPIKey\(.*\)\n", "")
    launch = HOST + "/AppLaunchBridge.swift"
    replace(files, launch, r'scheme == "yabus"', f'scheme == "{SCHEME}"', 2)
    replace(files, launch, r'^    if \(scheme == "http".*\n      return universalLinkPayload.*\n    }\n', "")
    replace(files, launch, r'^    if host == "auth-callback" \{\n      return authPayload.*\n    }\n', "")
    favorites = WIDGET + "/FavoriteGroupWidgets.swift"
    for path, count in ((favorites, 3), (WIDGET + "/BusArrivalLiveActivity.swift", 1)):
        replace(files, path, r'components\.scheme = "yabus"', f'components.scheme = "{SCHEME}"', count)
    for path in (HOST + "/WidgetDataBridge.swift", favorites):
        replace(files, path, re.escape("group." + PROD), "group." + bundle)
        # Even if a developer's provisioning profile permits other groups, never
        # enumerate them or attempt a write outside the isolated alpha container.
        replace(files, path, r"^    var identifiers = \[String\]\(\)\n(?:    appendUnique\(.*\n){3}"
                r"    return identifiers$", "    return [fallback]")
    # In this derived tree, the production URL test must assert rejection.
    tests = "ios/YABusTests/YABusTests.swift"
    replace(files, tests, "yabus://", SCHEME + "://", 2)
    replace(files, tests, r"^  func testStationUniversalLinkCreatesStationLaunchTarget\(\) throws \{"
            r"[\s\S]*?^  }$", """  func testSuperAlphaRejectsProductionAndAuthURLs() throws {
    for raw in ["https://busapp.avianjay.sbs/station/tpe/TPE-STATION-1",
                "yabus://station?provider=tpe&stationId=TPE-STATION-1",
                "yabus-superalpha://auth-callback?error=untrusted"] {
      let url = try XCTUnwrap(URL(string: raw))
      XCTAssertNil(AppLaunchBridge.shared.payloadForTesting(url: url))
    }
  }""")
    validate_sources(files, bundle, sha)


def check_build(target, bundle, sha, env):
    validate_identity(bundle, sha)
    index = int(target == "widget")
    require(env.get("PRODUCT_BUNDLE_IDENTIFIER") == bundle + (".widgets" if index else "")
            and env.get("CODE_SIGN_ENTITLEMENTS") == ENTITLEMENTS[index].removeprefix("ios/"),
            "Xcode target identity/entitlements overridden")
    require(plistlib.loads((ROOT / ENTITLEMENTS[index]).read_bytes()) == {GROUPS: ["group." + bundle]},
            "Unexpected signing capability; do not share any production group")
    if not index:
        defines = [base64.b64decode(v, validate=True).decode() for v in env.get("DART_DEFINES", "").split(",")]
        for key, value in (("YABUS_SUPER_ALPHA", "true"), ("APP_GIT_SHA", sha),
                           ("APP_UPDATE_CHANNEL", "developer")):
            require([v for v in defines if v.startswith(key + "=")] == [key + "=" + value],
                    f"Missing, duplicate or wrong {key}")


def check_app(app, bundle, sha):
    validate_identity(bundle, sha)
    require(app.suffix == ".app" and app.is_dir() and not app.is_symlink()
            and not (app / "PlugIns").is_symlink(), "Expected a local application bundle")
    widgets = list((app / "PlugIns").glob("*.appex"))
    require(len(widgets) == 1 and widgets[0].is_dir() and not widgets[0].is_symlink()
            and all(not (p / "Info.plist").is_symlink() for p in (app, widgets[0]))
            and not any(app.rglob("GoogleService-Info.plist")),
            "Expected one embedded extension and no GoogleService-Info.plist")
    pair = [plistlib.loads((path / "Info.plist").read_bytes()) for path in (app, widgets[0])]
    validate_info(pair, bundle, sha, built=True)
    return app, widgets[0]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_subparsers(dest="mode", required=True)
    export = modes.add_parser("export")
    export.add_argument("bundle")
    export.add_argument("output", type=Path)
    guard = modes.add_parser("guard")
    guard.add_argument("target", choices=["app", "widget"])
    guard.add_argument("bundle")
    guard.add_argument("sha")
    check = modes.add_parser("check-app")
    check.add_argument("app", type=Path)
    check.add_argument("bundle")
    check.add_argument("sha")
    args = parser.parse_args()
    if args.mode == "guard":
        check_build(args.target, args.bundle, args.sha, os.environ)
    elif args.mode == "check-app":
        check_app(args.app, args.bundle, args.sha)
        print("App metadata matches. This is NOT a signature or device check.")
    else:
        output = args.output.resolve()
        require(ROOT not in output.parents and not args.output.is_symlink() and not output.exists(),
                "Choose a new directory outside this checkout")
        sha, files = read_sources()
        prepare(files, args.bundle, sha)
        output.mkdir()
        for name, data in files.items():
            path = output / name
            path.parent.mkdir(parents=True, exist_ok=True)
            with path.open("xb") as target:
                target.write(data)
        print(f"Unsigned sources only: {sha} / {args.bundle} / group.{args.bundle}")


if __name__ == "__main__":
    try:
        main()
    except (KeyError, ValueError) as exc:
        raise SystemExit(f"Super Alpha check failed: {exc}") from exc
