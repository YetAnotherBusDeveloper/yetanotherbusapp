"""Unsigned, Live Activity only, original-ID YABus QA archive. Does not sign, install or change a checkout.

Run from the pinned app checkout, not from the workflow helper directory.
This is intentionally separate from the side-by-side exporter and its signer.
"""

import argparse
import base64
import os
from pathlib import Path
import plistlib
import re
import sys
import xml.etree.ElementTree as ET

sys.path.insert(0, str(Path.cwd() / "ios/scripts"))
import prepare_super_alpha as isolated

APP = "tw.avianjay.taiwanbus.flutter"
GROUP = "group." + APP
DOMAIN = "com.apple.developer.associated-domains"
DOMAINS = [kind + ":busapp.avianjay.sbs" for kind in ("applinks", "appclips", "webcredentials")]
SHA = os.environ["APP_GIT_SHA"]
require = isolated.require


def export(output):
    actual, files = isolated.read_sources()
    require(actual == SHA and isolated.PROD == APP, "Wrong app checkout")
    ids = sorted(re.findall(r"PRODUCT_BUNDLE_IDENTIFIER = ([^;]+);",
                            files[isolated.PROJECT].decode()))
    require(ids == sorted([APP, APP + ".widgets", APP + ".YABusTests"] * 6),
            "Unexpected app, widget or test bundle")
    path = isolated.ENTITLEMENTS[0]
    original = plistlib.loads(files[path])
    require(original == {isolated.GROUPS: [GROUP], DOMAIN: DOMAINS},
            "Unexpected original capabilities")
    # Local ActivityKit updates need neither App Groups nor APNs. Keep the
    # existing URL scheme, not the universal links or favorites data share.
    extension_profile = isolated.ENTITLEMENTS[1]
    require(plistlib.loads(files[extension_profile]) == {isolated.GROUPS: [GROUP]},
            "Unexpected extension capabilities")
    files[path] = files[extension_profile] = plistlib.dumps({})
    scheme = ET.fromstring(files["ios/YABus.xcodeproj/xcshareddata/xcschemes/YABus.xcscheme"])
    entries = scheme.findall(".//BuildActionEntry[@buildForArchiving='YES']/BuildableReference")
    require([e.get("BuildableName") for e in entries] == ["YABus.app"], "Unexpected archive scheme")

    # Preserve embedding and target dependency. Only remove Home Screen
    # widget registration, its code and the host's shared-data bridge.
    project = files[isolated.PROJECT]
    require(b"A66666666666666666666666 /* Embed App Extensions */," in project and
            b"ABABABABABABABABABABAB10 /* PBXTargetDependency */," in project and
            b"YABusWidgets.appex in Embed App Extensions */," in project and
            b"BusArrivalLiveActivity.swift in Sources */," in project and
            project.count(b"BusArrivalAttributes.swift in Sources */,") == 2,
            "Missing Live Activity targets")
    isolated.replace(files, isolated.PROJECT, r"^.*(?:FavoriteGroupWidgets|WidgetDataBridge)\.swift.*\n", "", 8)
    del files["ios/YABusWidgets/FavoriteGroupWidgets.swift"], files["ios/YABus/WidgetDataBridge.swift"]
    bundle = "ios/YABusWidgets/YABusWidgetsBundle.swift"
    isolated.replace(files, bundle, r"^ +FavoriteGroupWidget\(\)\n", "")
    require(b"BusArrivalLiveActivity()" in files[bundle] and
            b"ActivityConfiguration(for: BusArrivalAttributes.self)" in files["ios/YABusWidgets/BusArrivalLiveActivity.swift"],
            "Missing Live Activity widget")
    isolated.replace(files, isolated.PROJECT, r"^.*GoogleService-Info\.plist.*\n", "", 4)
    isolated.replace(files, isolated.PROJECT, r"^\s*DEVELOPMENT_TEAM = [^;]*;\n", "", 6)
    require(not re.search(rb"DEVELOPMENT_TEAM|DevelopmentTeam|PROVISIONING_PROFILE|GoogleService-Info",
                          files[isolated.PROJECT]), "Unexpected signing or SDK setting")

    path = isolated.INFO[0]
    info = plistlib.loads(files[path])
    info["CFBundleDisplayName"] = isolated.LABEL
    info["YABusGitSha"] = SHA
    extension = plistlib.loads(files[isolated.INFO[1]])
    require(info["NSSupportsLiveActivities"] is True and extension["NSSupportsLiveActivities"] is True,
            "Live Activities disabled")
    extension.update(CFBundleDisplayName="YABus Live Activity", YABusGitSha=SHA,
                     CFBundleShortVersionString="9.9.9", CFBundleVersion="4")
    files[isolated.INFO[1]] = plistlib.dumps(extension, sort_keys=False)
    link, = info["CFBundleURLTypes"]
    require("yabus" in link["CFBundleURLSchemes"], "Missing original URL scheme")
    link["CFBundleURLSchemes"] = ["yabus"]
    for key in isolated.CREDENTIAL_KEYS:
        info.pop(key, None)
    info["GADApplicationIdentifier"] = isolated.TEST_ADMOB_ID
    info["FIREBASE_ANALYTICS_COLLECTION_DEACTIVATED"] = True
    info["FirebaseMessagingAutoInitEnabled"] = False
    files[path] = plistlib.dumps(info, sort_keys=False)
    delegate = "ios/YABus/AppDelegate.swift"
    isolated.replace(files, delegate, r"^ +GMSServices\.provideAPIKey\(.*\)\n", "")
    for entry in (delegate, "ios/YABus/SceneDelegate.swift"):
        isolated.replace(files, entry, r"^ +WidgetDataBridge\.shared\.configure\(messenger: messenger\)\n", "")
        require(b"LiveActivityBridge.shared.configure(messenger: messenger)" in files[entry],
                "Missing native activity channel")
    isolated.replace(files, "lib/core/ios_widget_integration.dart",
                     r"static bool get _isIOS =>\n +!kIsWeb && defaultTargetPlatform == TargetPlatform\.iOS;",
                     "static bool get _isIOS => false;")
    isolated.replace(files, "ios/YABus/AppLaunchBridge.swift",
                     r'^    if host == "auth-callback" \{\n      return authPayload.*\n    }\n', "")

    root = output.resolve()
    require(isolated.ROOT not in root.parents and not output.is_symlink() and not root.exists(),
            "Expected a new directory outside the app checkout")
    root.mkdir(mode=0o700)
    for name, data in files.items():
        path = root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        with path.open("xb") as stream:
            stream.write(data)


def defines(config):
    encoded, = re.findall(r"^DART_DEFINES=([^\s]+)$", config.read_text(), re.M)
    values = [base64.b64decode(item, validate=True).decode() for item in encoded.split(",")]
    for key, value in (("YABUS_SUPER_ALPHA", "true"), ("APP_GIT_SHA", SHA),
                       ("APP_UPDATE_CHANNEL", "developer")):
        require([v for v in values if v.startswith(key + "=")] == [key + "=" + value],
                f"Missing or conflicting {key}")
    print(encoded)  # Captured directly by the build step, not logged.


def check(app):
    path = app / "Info.plist"
    ext = app / "PlugIns" / "YABusWidgets.appex"
    require(app.name == "YABus.app" and app.is_dir() and not app.is_symlink() and not path.is_symlink()
            and not (app / "PlugIns").is_symlink() and not any(app.rglob("GoogleService-Info.plist"))
            and not any(app.rglob("*.mobileprovision")) and list(app.rglob("*.appex")) == [ext]
            and not any(app.rglob("*.app")) and ext.is_dir() and not ext.is_symlink()
            and not (ext / "Info.plist").is_symlink(), "Unexpected app, extension, SDK or profile")
    info = plistlib.loads(path.read_bytes())
    require(info["CFBundleIdentifier"] == APP and info["YABusGitSha"] == SHA
            and info["CFBundleDisplayName"] == isolated.LABEL and info["NSSupportsLiveActivities"] is True
            and info["DTPlatformName"] == "iphoneos" and not isolated.CREDENTIAL_KEYS.intersection(info),
            "Wrong device archive identity or SDK settings")
    link, = info["CFBundleURLTypes"]
    require(link["CFBundleURLSchemes"] == ["yabus"] and "location" in info["UIBackgroundModes"]
            and info["GADApplicationIdentifier"] == isolated.TEST_ADMOB_ID
            and info["FIREBASE_ANALYTICS_COLLECTION_DEACTIVATED"] is True
            and info["FirebaseMessagingAutoInitEnabled"] is False, "Unexpected host configuration")
    require(info["CFBundleShortVersionString"] == "9.9.9" and info["CFBundleVersion"] == "4",
            "Expected the replacement build 9.9.9+4")
    activity = plistlib.loads((ext / "Info.plist").read_bytes())
    require(activity["CFBundleIdentifier"] == APP + ".widgets" and activity["YABusGitSha"] == SHA
            and activity["CFBundleExecutable"] == "YABusWidgets" and activity["DTPlatformName"] == "iphoneos"
            and activity["NSSupportsLiveActivities"] is True
            and activity["NSExtension"]["NSExtensionPointIdentifier"] == "com.apple.widgetkit-extension"
            and all(activity[key] == info[key] for key in ("CFBundleShortVersionString", "CFBundleVersion"))
            and not isolated.CREDENTIAL_KEYS.intersection(activity), "Invalid Live Activity extension")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=["export", "defines", "check"])
    parser.add_argument("path", type=Path)
    args = parser.parse_args()
    try:
        {"export": export, "defines": defines, "check": check}[args.mode](args.path)
    except (ValueError, KeyError, OSError) as exc:
        raise SystemExit(f"Replacement validation failed: {exc}") from exc
