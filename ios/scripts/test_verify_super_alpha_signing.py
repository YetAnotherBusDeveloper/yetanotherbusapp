"""Synthetic signing-tool responses only. Never call a keychain, device or real CLI."""
import contextlib
from datetime import datetime, timedelta, timezone
import hashlib
import io
from pathlib import Path
import plistlib
import subprocess
from tempfile import TemporaryDirectory
from unittest import TestCase, main, mock

import prepare_super_alpha as alpha
import verify_super_alpha_signing as check

BUNDLE = "org.example.transit.superalpha"
SHA = "a" * 40
TEAM = "T" * 10
PREFIX = "P" * 10  # An older App ID prefix can differ from the team.
DEVICE = "synthetic-target-only"
LEAF = b"mock public certificate"
NOW = datetime.now(timezone.utc).replace(tzinfo=None)


class SigningTests(TestCase):
    def setUp(self):
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.app = Path(temp.name) / "YABus.app"
        self.widget = self.app / "PlugIns" / "Widget.appex"
        self.widget.mkdir(parents=True)
        self.signed, self.profiles, self.actors, self.calls = {}, {}, {}, []
        for i, path in enumerate((self.app, self.widget)):
            bundle = BUNDLE + (".widgets" if i else "")
            info = dict(CFBundleIdentifier=bundle, CFBundlePackageType="XPC!" if i else "APPL",
                        CFBundleSupportedPlatforms=["iPhoneOS"], YABusGitSha=SHA,
                        CFBundleDisplayName=alpha.LABEL + (" Widgets" if i else ""),
                        NSSupportsLiveActivities=True)
            if i:
                info["NSExtension"] = {"NSExtensionPointIdentifier": "com.apple.widgetkit-extension"}
            else:
                info.update(CFBundleURLTypes=[dict(CFBundleURLName=bundle, CFBundleURLSchemes=[alpha.SCHEME])],
                            UIBackgroundModes=["location"], FlutterDeepLinkingEnabled=False,
                            GADApplicationIdentifier=alpha.TEST_ADMOB_ID,
                            FIREBASE_ANALYTICS_COLLECTION_DEACTIVATED=True, FirebaseMessagingAutoInitEnabled=False)
            (path / "Info.plist").write_bytes(plistlib.dumps(info, fmt=plistlib.FMT_BINARY))
            (path / "embedded.mobileprovision").write_bytes(b"not a profile")
            app_id = PREFIX + "." + bundle
            self.signed[path] = {check.APP_ID: app_id, check.DEBUG: True, check.TEAM: TEAM,
                                 alpha.GROUPS: ["group." + BUNDLE], check.KEYCHAIN: [app_id]}
            self.profiles[path] = dict(Entitlements={**self.signed[path], check.KEYCHAIN: [PREFIX + ".*"]},
                                       Platform=["iOS"], TeamIdentifier=[TEAM], ApplicationIdentifierPrefix=[PREFIX],
                                       DeveloperCertificates=[LEAF], ProvisionedDevices=[DEVICE],
                                       CreationDate=NOW - timedelta(days=1), ExpirationDate=NOW + timedelta(days=1))
            self.actors[path] = LEAF

    def fake_run(self, cmd, **kwargs):
        self.calls.append(cmd)
        target = cmd[-1]
        self.assertNotIn(DEVICE, str(cmd))
        self.assertEqual(kwargs["stderr"], subprocess.DEVNULL)
        if cmd[0] == check.SECURITY:
            self.assertEqual(cmd[1:-1], ("cms", "-D", "-i"))
            data = plistlib.dumps(self.profiles[target.parent])
        elif cmd[1] == "--display":
            self.assertEqual(cmd[2:-1], ("--entitlements", "-", "--xml"))
            data = plistlib.dumps(self.signed[target], fmt=plistlib.FMT_BINARY)
        else:
            self.assertEqual(cmd[:3], (check.SIGN, "--verify", "--strict"))
            self.assertIn("--all-architectures", cmd)
            if "-R" in cmd:
                rule = cmd[-2]
                bundle = BUNDLE + (".widgets" if target == self.widget else "")
                self.assertIn(f'anchor apple generic and identifier "{bundle}"', rule)
                self.assertIn(f'leaf[subject.OU] = "{TEAM}"', rule)
                if hashlib.sha1(self.actors[target]).hexdigest() not in rule:
                    return subprocess.CompletedProcess(cmd, 1)
            data = b""
        return subprocess.CompletedProcess(cmd, 0, data)

    def cli(self, *, device=None, fail=False, runner=None, platform="darwin"):
        command = ["validator", str(self.app), BUNDLE, SHA]
        if device is not None:
            command.append("--check-device")
        out = io.StringIO()
        with mock.patch.object(check.sys, "platform", platform), mock.patch.object(check.sys, "argv", command), \
                mock.patch.object(check.sys.stdin, "isatty", return_value=True), \
                mock.patch.object(check, "getpass", return_value=device) as prompt, \
                mock.patch.object(subprocess, "run", side_effect=runner or self.fake_run), \
                contextlib.redirect_stdout(out), contextlib.redirect_stderr(out):
            if fail:
                with self.assertRaisesRegex(SystemExit, "STOP:") as error:
                    check.main()
                out.write(str(error.exception))
            else:
                check.main()
            self.assertNotIn(DEVICE, out.getvalue())
            self.assertNotIn(TEAM, out.getvalue())
            if device is None:
                prompt.assert_not_called()
        return out.getvalue()

    def test_host_extension_and_hidden_device_match(self):
        self.assertIn("passed", self.cli(device=DEVICE))
        for path in (self.app, self.widget):
            self.assertTrue(any(c[-1] == path and "--strict" in c and "-R" in c for c in self.calls))

    def test_no_device_check_does_not_claim_ready(self):
        self.assertIn("device NOT checked", self.cli())

    def test_wrong_exact_device_and_disjoint_profiles(self):
        self.assertIn("not provisioned for both", self.cli(device="not-covered", fail=True))
        self.profiles[self.widget]["ProvisionedDevices"] = ["other-device"]
        self.assertIn("No common provisioned device", self.cli(fail=True))

    def test_foreign_group_app_id_keychain_and_unexpected_capabilities(self):
        for target in (self.app, self.widget):
            for key, value in ((alpha.GROUPS, ["group." + alpha.PROD]), (check.APP_ID, PREFIX + "." + alpha.PROD),
                               (check.KEYCHAIN, [PREFIX + ".*"]), ("aps-environment", "production"),
                               ("com.apple.developer.associated-domains", ["applinks:example.test"])):
                with self.subTest(key=key), mock.patch.dict(self.signed[target], {key: value}):
                    self.cli(fail=True)

    def test_wrong_grant_expiry_team_certificate_or_distribution(self):
        profile = self.profiles[self.widget]
        for key, value in (("ExpirationDate", NOW), ("CreationDate", NOW + timedelta(days=1)),
                           ("ProvisionsAllDevices", True), ("ProvisionedDevices", []),
                           ("TeamIdentifier", ["X" * 10]), ("DeveloperCertificates", [b"not the signer"])):
            with self.subTest(key=key), mock.patch.dict(profile, {key: value}):
                self.cli(fail=True)
        for key, value in ((alpha.GROUPS, []), (check.APP_ID, PREFIX + ".*"), (check.DEBUG, False),
                           (check.KEYCHAIN, [PREFIX + "." + BUNDLE])):
            with self.subTest(key=key), mock.patch.dict(profile["Entitlements"], {key: value}):
                self.cli(fail=True)

    def test_individually_consistent_but_different_teams(self):
        different = "X" * 10
        self.signed[self.widget][check.TEAM] = different
        self.profiles[self.widget]["Entitlements"][check.TEAM] = different
        self.profiles[self.widget]["TeamIdentifier"] = [different]
        self.assertIn("Different signing teams", self.cli(fail=True))

    def test_additional_nested_application_denied(self):
        (self.app / "Other.app").mkdir()
        self.assertIn("Unexpected nested", self.cli(fail=True))

    def test_distinct_signers_even_when_both_certificates_permitted(self):
        self.actors[self.widget] = b"other public signer"
        for profile in self.profiles.values():
            profile["DeveloperCertificates"] = list(self.actors.values())
        self.assertIn("No common, authorized Apple signer", self.cli(fail=True))

    def test_production_scheme_and_simulator(self):
        path = self.app / "Info.plist"
        for key, value in (("CFBundleURLTypes", [{"CFBundleURLSchemes": ["yabus"]}]),
                           ("CFBundleSupportedPlatforms", ["iPhoneSimulator"])):
            data = plistlib.loads(path.read_bytes())
            original = data[key]
            data[key] = value
            path.write_bytes(plistlib.dumps(data))
            self.cli(fail=True)
            data[key] = original
            path.write_bytes(plistlib.dumps(data))

    def test_signature_cms_failure_and_malformed_output_redacted(self):
        for op in ("--verify", "cms", "--display"):
            def fail_tool(args, **kwargs):
                if args[1] == op and self.widget in (args[-1], args[-1].parent):
                    return subprocess.CompletedProcess(args, int(op != "--display"), DEVICE.encode())
                return self.fake_run(args, **kwargs)
            with self.subTest(op=op):
                self.cli(fail=True, runner=fail_tool)

    def test_accidental_command_line_device_id_is_never_echoed(self):
        error = io.StringIO()
        args = ["validator", str(self.app), BUNDLE, SHA, "--check-device", DEVICE]
        with mock.patch.object(check.sys, "argv", args), contextlib.redirect_stderr(error), \
                self.assertRaises(SystemExit):
            check.main()
        self.assertIn("STOP:", error.getvalue())
        self.assertNotIn(DEVICE, error.getvalue())

    def test_no_non_mac_fallback(self):
        self.cli(fail=True, platform="win32")
        self.assertFalse(self.calls)


if __name__ == "__main__":
    main()
