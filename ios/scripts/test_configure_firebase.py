"""Only synthetic client settings; no credentials or Apple SDK required."""

import base64
import plistlib
import tempfile
import unittest
from pathlib import Path

import configure_firebase as config


class FirebaseClientTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.source = self.root / "fixture.plist"
        self.destination = self.root / config.FILE
        self.options = {
            "API_KEY": "AI" + "za" + "x" * 35,
            "GCM_SENDER_ID": "12345",
            "GOOGLE_APP_ID": "1:12345:ios:abcdef",
            "PROJECT_ID": config.PROJECT,
            "BUNDLE_ID": config.APP,
            "IS_ANALYTICS_ENABLED": True,
            "unrelated": "never-bundle",
        }

    def test_missing_config_allowed_only_for_unsigned_or_local_builds(self):
        config.prepare("", required=False, source=self.source)
        with self.assertRaises(SystemExit):
            config.prepare("", required=True, source=self.source)
        self.destination.write_bytes(b"old build")
        config.embed(self.destination, source=self.source)
        self.assertFalse(self.destination.exists())

    def test_invalid_plist_sender_project_or_target_never_echoed(self):
        for changes in (
            {"BUNDLE_ID": config.APP + ".widgets"},
            {"GCM_SENDER_ID": "345"},
            {"PROJECT_ID": "other"},
            {"IS_GCM_ENABLED": False},
            {"GOOGLE_APP_ID": "1:12345:android:abc"},
        ):
            with self.assertRaises(SystemExit) as failure:
                config.client_options(plistlib.dumps(self.options | changes))
            self.assertNotIn("never-bundle", str(failure.exception))
        with self.assertRaises(SystemExit):
            config.prepare("not base64!", required=True, source=self.source)
        self.assertFalse(self.source.exists())

    def test_validate_export_and_privacy_flags(self):
        encoded = base64.b64encode(plistlib.dumps(self.options)).decode()
        config.prepare(encoded, required=True, source=self.source)
        config.embed(self.destination, source=self.source)
        public = plistlib.loads(self.destination.read_bytes())
        self.assertNotIn("unrelated", public)
        self.assertFalse(public["IS_ANALYTICS_ENABLED"])
        info = plistlib.loads((config.SOURCE.parents[1] / "YABus/Info.plist").read_bytes())
        self.assertIn("location", info["UIBackgroundModes"])
        self.assertIn("remote-notification", info["UIBackgroundModes"])
        self.assertEqual(info["YABusAPNsEnvironment"], "$(YABUS_APNS_ENVIRONMENT)")
        info["YABusAPNsEnvironment"] = "production"
        config.verify(self.root, info)
        for field, value in {
            "FirebaseAppDelegateProxyEnabled": False,
            "FIREBASE_ANALYTICS_COLLECTION_DEACTIVATED": False,
            "YABusAPNsEnvironment": "development",
        }.items():
            with self.assertRaises(SystemExit):
                config.verify(self.root, info | {field: value})

    def test_privacy_manifest_discloses_identifiers_and_status_not_tracking(self):
        path = config.SOURCE.parents[1] / "YABus/PrivacyInfo.xcprivacy"
        manifest = plistlib.loads(path.read_bytes())
        entries = {e["NSPrivacyCollectedDataType"]: e for e in manifest["NSPrivacyCollectedDataTypes"]}
        for field in ("UserID", "DeviceID", "ProductInteraction"):
            entry = entries[f"NSPrivacyCollectedDataType{field}"]
            self.assertTrue(entry["NSPrivacyCollectedDataTypeLinked"])
            self.assertFalse(entry["NSPrivacyCollectedDataTypeTracking"])
            self.assertEqual(entry["NSPrivacyCollectedDataTypePurposes"],
                             ["NSPrivacyCollectedDataTypePurposeAppFunctionality"])
