"""Offline checks only: no Apple tools, signing files or network required."""

import hashlib
import io
import json
import os
import plistlib
import subprocess
import tempfile
import unittest
from contextlib import ExitStack, redirect_stderr
from datetime import datetime, timezone
from pathlib import Path
from unittest.mock import patch
from uuid import UUID

import build_app_store as store

IOS = Path(__file__).resolve().parents[1]
TARGETS = {
    store.APP: "YABus",
    store.WIDGET: "YABusWidgets",
    store.WATCH: "YABusWatch",
    store.WATCH_WIDGET: "YABusWatchWidgets",
}
IDENTITY = hashlib.sha1(b"test certificate").hexdigest().upper()
PROFILE_ID = "acdab123-4321-4940-80fa-1234567890ac"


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


class XcodeReportingTests(unittest.TestCase):
    def failure(self, command, *responses):
        log = io.StringIO()
        with patch.object(store.subprocess, "run", side_effect=responses), redirect_stderr(log):
            with self.assertRaisesRegex(SystemExit, "failed .*exit 65") as error:
                store.run(*command)
        return log.getvalue() + str(error.exception)

    def test_capture_both_streams_without_printing_command_or_environment(self):
        command = ["xcodebuild", "archive", "YABUS_APP_PROFILE=hidden-argument"]
        stdout = (
            b"export DART_DEFINES=hidden-environment\n"
            b"error: IOS_DISTRIBUTION_CERTIFICATE_PASSWORD=hidden-password\n"
            b"error: ##[warning]hidden-workflow-command\n"
            b"error: Missing entitlement (in target 'YABusWatch')\n"
            b"error: Missing entitlement (in target 'YABusWatch')\n"
        )
        stderr = b"YABus.app: errSecInternalComponent\n"
        log = self.failure(command, subprocess.CompletedProcess(command, 65, stdout, stderr))
        self.assertIn("errSecInternalComponent", log)
        self.assertEqual(log.count("Missing entitlement"), 1)
        self.assertIn("YABusWatch", log)
        self.assertNotIn("hidden-", log)

    def test_archive_issues_and_unavailable_result_tool(self):
        with tempfile.TemporaryDirectory() as folder:
            command = ["xcodebuild", "archive", "-resultBundlePath", Path(folder)]
            failed = subprocess.CompletedProcess(command, 65, b"", b"error: phase failed")
            report = {"errors": [{"message": "Profile mismatch\nhidden-details"}]}
            summary = subprocess.CompletedProcess([], 0, json.dumps(report).encode(), b"")
            log = self.failure(command, failed, summary)
            self.assertIn("Profile mismatch", log)
            self.assertNotIn("hidden-details", log)
            for problem in [OSError(), subprocess.CompletedProcess([], 0, b"invalid", b"")]:
                self.assertIn("phase failed", self.failure(command, failed, problem))

    def test_export_failure_is_bounded_and_hides_certificate_name(self):
        command = ["xcodebuild", "-exportArchive"]
        stderr = b'error: exportArchive No matching "Apple Distribution: hidden-name"\n'
        stderr += b"".join(f"error: issue {i}\n".encode() for i in range(50))
        log = self.failure(command, subprocess.CompletedProcess(command, 65, b"", stderr))
        self.assertIn("exportArchive No matching", log)
        self.assertEqual(log.count("[Xcode]"), 12)
        self.assertNotIn("hidden-name", log)

    def test_never_log_security_or_codesign_output(self):
        for tool in ("security", "codesign"):
            command = [tool, "import", "-P", "hidden-pass"]
            failed = subprocess.CompletedProcess(command, 65, b"error: hidden", b"error: hidden")
            self.assertNotIn("hidden", self.failure(command, failed))


class SigningTests(unittest.TestCase):
    def test_exported_device_sdks(self):
        for bundle in (store.APP, store.WIDGET):
            for sdk in ("iphoneos27.0", "iphoneos27.2", "iphoneos28.0"):
                store.check_sdk(bundle, sdk)
            for sdk in (None, "iphoneos26.5", "iphonesimulator27.0", "watchos27.0", "iphoneos27x"):
                with self.subTest(bundle=bundle, sdk=sdk), self.assertRaisesRegex(SystemExit, "SDK 27"):
                    store.check_sdk(bundle, sdk)
        for bundle in (store.WATCH, store.WATCH_WIDGET):
            store.check_sdk(bundle, "watchos27.1")
            with self.assertRaisesRegex(SystemExit, "watchos SDK 27"):
                store.check_sdk(bundle, "iphoneos27.1")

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
    def test_install_profiles_preserves_filename_and_cleans_up(self, run):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory)
            current = home / "Library/Developer/Xcode/UserData/Provisioning Profiles"
            legacy = home / "Library/MobileDevice/Provisioning Profiles"
            with patch.object(Path, "home", return_value=home), ExitStack() as cleanup:
                for i, (bundle, target) in enumerate(TARGETS.items()):
                    raw = PROFILE_ID[:-1] + str(i)
                    if i % 2:
                        raw = raw.upper()
                    name = f"{target} App Store"
                    fixture = profile(bundle) | {
                        "UUID": raw, "Name": name, "ExpirationDate": datetime(2099, 1, 1)
                    }
                    run.return_value = plistlib.dumps(fixture)
                    data = f"test-{target}".encode()
                    installed = store.install_profile(home, cleanup, bundle, data, IDENTITY)
                    self.assertEqual(installed.name, name)
                    self.assertEqual(installed.uuid, UUID(raw))
                    for base in (current, legacy):
                        self.assertEqual((base / f"{raw}.mobileprovision").read_bytes(), data)
            for base in (current, legacy):
                self.assertEqual(list(base.iterdir()), [])

    @patch.object(store, "run")
    def test_install_failure_keeps_existing_profile(self, run):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory)
            old = home / "Library/MobileDevice/Provisioning Profiles" / f"{PROFILE_ID}.mobileprovision"
            old.parent.mkdir(parents=True)
            old.write_bytes(b"existing")
            fixture = profile(store.APP) | {
                "UUID": PROFILE_ID, "Name": "YABus", "ExpirationDate": datetime(2099, 1, 1)
            }
            run.return_value = plistlib.dumps(fixture)
            with patch.object(Path, "home", return_value=home), ExitStack() as cleanup:
                with self.assertRaises(FileExistsError):
                    store.install_profile(home, cleanup, store.APP, b"new", IDENTITY)
            self.assertEqual(list(home.rglob(old.name)), [old])
            self.assertEqual(old.read_bytes(), b"existing")

    @patch.object(store, "run")
    @patch.dict(os.environ, TESTFLIGHT_INTERNAL_ONLY="false")
    def test_archive_and_export_use_the_same_profiles(self, run):
        names = {bundle: f"{target} App Store" for bundle, target in TARGETS.items()}
        profiles = {
            bundle: store.InstalledProfile(name, UUID(int=i))
            for i, (bundle, name) in enumerate(names.items(), start=1)
        }
        with tempfile.TemporaryDirectory() as directory:
            work = Path(directory)
            (work / "export").mkdir()
            (work / "export/YABus.ipa").touch()
            store.archive_and_export(work, profiles, IDENTITY)
            archive, export = run.call_args_list
            self.assertIn("-hideShellScriptEnvironment", archive.args)
            self.assertEqual(
                archive.args[archive.args.index("-resultBundlePath") + 1], work / "YABus.xcresult"
            )
            self.assertIn("YABUS_APP_PROFILE=YABus App Store", archive.args)
            self.assertIn("YABUS_WIDGET_PROFILE=YABusWidgets App Store", archive.args)
            self.assertIn("YABUS_WATCH_PROFILE=YABusWatch App Store", archive.args)
            self.assertIn("YABUS_WATCH_WIDGET_PROFILE=YABusWatchWidgets App Store", archive.args)
            self.assertIn("YABUS_SIGN_STYLE=Manual", archive.args)
            options = export.args[export.args.index("-exportOptionsPlist") + 1]
            settings = plistlib.loads(options.read_bytes())
            self.assertEqual(settings["provisioningProfiles"], names)
            self.assertEqual(settings["signingCertificate"], IDENTITY)
            self.assertEqual(settings["method"], "app-store-connect")
            self.assertEqual(settings["destination"], "export")
            self.assertFalse(settings["manageAppVersionAndBuildNumber"])
            self.assertNotIn("testFlightInternalTestingOnly", settings)

            with patch.dict(os.environ, TESTFLIGHT_INTERNAL_ONLY="true"):
                store.archive_and_export(work, profiles, IDENTITY)
            internal = plistlib.loads(options.read_bytes())
            self.assertEqual(internal, {**settings, "testFlightInternalTestingOnly": True})

    @patch.dict(os.environ, RELEASE_VERSION="0.6.0", IOS_BUILD_NUMBER="27.1")
    @patch.object(store, "run")
    def test_ipa_rejects_different_uuid_even_with_same_name(self, run):
        with tempfile.TemporaryDirectory() as directory:
            work = Path(directory)
            app = work / "unpacked/Payload/YABus.app"
            app.mkdir(parents=True)
            (app / "Info.plist").write_bytes(plistlib.dumps({
                "CFBundleIdentifier": store.APP,
                "CFBundleShortVersionString": "0.6.0",
                "CFBundleVersion": "27.1",
                "DTSDKName": "iphoneos27.0",
            }))
            expected = store.InstalledProfile("YABus App Store", UUID(PROFILE_ID))
            run.return_value = plistlib.dumps({"UUID": str(UUID(int=1)), "Name": expected.name})
            with self.assertRaisesRegex(SystemExit, "wrong embedded profile"):
                store.verify_ipa(work, work / "test.ipa", {store.APP: expected})


if __name__ == "__main__":
    unittest.main()
