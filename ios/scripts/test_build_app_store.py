"""Offline checks only: no Apple tools, signing files or network required."""

import hashlib
import plistlib
import tempfile
import unittest
from datetime import datetime, timezone
from pathlib import Path
from unittest.mock import patch

import build_app_store as store

IOS = Path(__file__).resolve().parents[1]
TARGETS = {
    store.APP: "YABus",
    store.WIDGET: "YABusWidgets",
    store.WATCH: "YABusWatch",
    store.WATCH_WIDGET: "YABusWatchWidgets",
}
IDENTITY = hashlib.sha1(b"test certificate").hexdigest().upper()


def profile(bundle):
    target = TARGETS[bundle]
    entitlements = plistlib.loads((IOS / target / f"{target}.entitlements").read_bytes())
    entitlements.update(
        {
            "application-identifier": f"{store.TEAM}.{bundle}",
            "com.apple.developer.team-identifier": store.TEAM,
            "beta-reports-active": True,
            "get-task-allow": False,
        }
    )
    if bundle == store.APP:
        entitlements["aps-environment"] = entitlements["aps-environment"].replace(
            "$(YABUS_APNS_ENVIRONMENT)", "production"
        )
    return {
        "TeamIdentifier": [store.TEAM],
        "ApplicationIdentifierPrefix": [store.TEAM],
        "Platform": ["iOS"],
        "ExpirationDate": datetime(2099, 1, 1, tzinfo=timezone.utc),
        "DeveloperCertificates": [b"test certificate"],
        "Entitlements": entitlements,
    }


class SigningTests(unittest.TestCase):
    def test_target_entitlements_and_swift_fallbacks(self):
        for bundle, source in [
            (store.APP, "YABus/WidgetDataBridge.swift"),
            (store.WIDGET, "YABusWidgets/FavoriteGroupWidgets.swift"),
        ]:
            store.check_profile(bundle, profile(bundle), IDENTITY)
            self.assertIn(
                f'fallbackAppGroupIdentifier = "{store.GROUP}"',
                (IOS / source).read_text(encoding="utf-8"),
            )

    def test_watch_targets(self):
        for bundle in [store.WATCH, store.WATCH_WIDGET]:
            store.check_profile(bundle, profile(bundle), IDENTITY)
        self.assertIn(
            f'appGroup = "{store.GROUP}"',
            (IOS / "YABusWatch/Shared/WatchFavoriteStore.swift").read_text(encoding="utf-8"),
        )
        info = plistlib.loads((IOS / "YABusWatch/Info.plist").read_bytes())
        self.assertEqual(info["WKCompanionAppBundleIdentifier"], store.APP)
        project = (IOS / "YABus.xcodeproj/project.pbxproj").read_text(encoding="utf-8")
        for bundle, setting in [
            (store.WATCH, "YABUS_WATCH_PROFILE"),
            (store.WATCH_WIDGET, "YABUS_WATCH_WIDGET_PROFILE"),
        ]:
            self.assertIn(f"PRODUCT_BUNDLE_IDENTIFIER = {bundle};", project)
            self.assertIn(f'PROVISIONING_PROFILE_SPECIFIER = "$({setting})";', project)

    def test_rejects_incompatible_profiles(self):
        for changes in [
            {"TeamIdentifier": ["wrong"]},
            {"DeveloperCertificates": [b"another certificate"]},
            {"ExpirationDate": datetime(2000, 1, 1, tzinfo=timezone.utc)},
            {"ProvisionedDevices": ["test device"]},
            {"ProvisionsAllDevices": True},
        ]:
            with self.subTest(changes=changes), self.assertRaises(SystemExit):
                store.check_profile(store.APP, profile(store.APP) | changes, IDENTITY)
        with self.assertRaises(SystemExit):
            store.check_profile(store.WIDGET, profile(store.APP), IDENTITY)
        development = profile(store.APP)
        development["Entitlements"]["aps-environment"] = "development"
        with self.assertRaisesRegex(SystemExit, "production APNs"):
            store.check_profile(store.APP, development, IDENTITY)

    def test_rejects_missing_capabilities(self):
        for bundle, key in [
            (store.WIDGET, "com.apple.security.application-groups"),
            (store.WATCH, "com.apple.security.application-groups"),
            (store.WATCH_WIDGET, "com.apple.security.application-groups"),
            (store.APP, "com.apple.security.application-groups"),
            (store.APP, "aps-environment"),
            (store.APP, "com.apple.developer.applesignin"),
            (store.APP, "beta-reports-active"),
        ]:
            invalid = profile(bundle)
            del invalid["Entitlements"][key]
            with self.subTest(bundle=bundle, key=key), self.assertRaises(SystemExit):
                store.check_profile(bundle, invalid, IDENTITY)

    @patch.object(store, "run")
    def test_archive_and_export_use_the_same_profiles(self, run):
        profiles = {
            store.APP: "app-profile",
            store.WIDGET: "widget-profile",
            store.WATCH: "watch-profile",
            store.WATCH_WIDGET: "watch-widget-profile",
        }
        with tempfile.TemporaryDirectory() as directory:
            work = Path(directory)
            (work / "export").mkdir()
            (work / "export/YABus.ipa").touch()
            store.archive_and_export(work, profiles, IDENTITY)
            archive, export = run.call_args_list
            self.assertIn("YABUS_APP_PROFILE=app-profile", archive.args)
            self.assertIn("YABUS_WIDGET_PROFILE=widget-profile", archive.args)
            self.assertIn("YABUS_WATCH_PROFILE=watch-profile", archive.args)
            self.assertIn("YABUS_WATCH_WIDGET_PROFILE=watch-widget-profile", archive.args)
            self.assertIn("YABUS_SIGN_STYLE=Manual", archive.args)
            options = export.args[export.args.index("-exportOptionsPlist") + 1]
            settings = plistlib.loads(options.read_bytes())
            self.assertEqual(settings["provisioningProfiles"], profiles)
            self.assertEqual(settings["signingCertificate"], IDENTITY)
            self.assertEqual(settings["method"], "app-store-connect")
            self.assertEqual(settings["destination"], "export")
            self.assertFalse(settings["manageAppVersionAndBuildNumber"])


if __name__ == "__main__":
    unittest.main()
