"""Offline profile checks. No device, Apple account, provisioning or signing."""
import base64
import json
from pathlib import Path
import plistlib
import re
from tempfile import TemporaryDirectory
from unittest import TestCase, main, mock

import prepare_super_alpha as alpha

BUNDLE = "org.example.transit.superalpha"


class SuperAlphaTests(TestCase):
    @classmethod
    def setUpClass(cls):
        cls.sha, cls.source = alpha.read_sources()
        cls.files = cls.source.copy()
        alpha.prepare(cls.files, BUNDLE, cls.sha)

    def test_production_identity_and_wildcards_refused(self):
        for name in (alpha.PROD, alpha.PROD + ".superalpha", "group." + BUNDLE, "a.b.*",
                     "a.b/c.superalpha", "a..b.superalpha", "a.b.superalpha;echo"):
            with self.subTest(name=name), self.assertRaises(ValueError):
                alpha.validate_identity(name, self.sha)

    def test_target_pair_and_private_group(self):
        alpha.validate_sources(self.files, BUNDLE, self.sha)
        self.assertNotIn(alpha.GOOGLE, self.files)
        project = self.files[alpha.PROJECT].decode()
        for suffix in ("", ".widgets", ".YABusTests"):
            self.assertEqual(project.count(f"PRODUCT_BUNDLE_IDENTIFIER = {BUNDLE}{suffix};"), 6)
        for path in alpha.ENTITLEMENTS:
            self.assertEqual(plistlib.loads(self.files[path]), {alpha.GROUPS: ["group." + BUNDLE]})
            self.assertNotEqual(self.source[path], self.files[path])

    def test_group_or_widget_collision_denied(self):
        for name, source in ((alpha.ENTITLEMENTS[1], self.source[alpha.ENTITLEMENTS[1]]),
                             (alpha.PROJECT, self.files[alpha.PROJECT].replace(
                                 (BUNDLE + ".widgets").encode(), BUNDLE.encode(), 1))):
            with self.subTest(path=name), self.assertRaises(ValueError):
                alpha.validate_sources({**self.files, name: source}, BUNDLE, self.sha)

    def test_internal_links_only(self):
        for path, expected in (("YABusWidgets/FavoriteGroupWidgets.swift", 3),
                               ("YABusWidgets/BusArrivalLiveActivity.swift", 1),
                               ("YABus/AppLaunchBridge.swift", 2)):
            source = self.files["ios/" + path].decode()
            self.assertEqual(source.count('"yabus-superalpha"'), expected)
            self.assertNotIn('"yabus"', source)
            self.assertNotIn('return authPayload(', source)
            self.assertNotIn('return universalLinkPayload(', source)
        for path in ("YABusWidgets/FavoriteGroupWidgets.swift", "YABus/WidgetDataBridge.swift"):
            source = self.files["ios/" + path].decode()
            self.assertIn('"group.' + BUNDLE + '"', source)
            self.assertIn("return [fallback]", source)
            self.assertNotIn("appendUnique(provisioningProfile", source)

    def test_production_scheme_forbidden_even_as_a_second_scheme(self):
        plist = plistlib.loads(self.files[alpha.INFO[0]])
        plist["CFBundleURLTypes"][0]["CFBundleURLSchemes"].append("yabus")
        with self.assertRaisesRegex(ValueError, "URL registration"):
            alpha.validate_sources({**self.files, alpha.INFO[0]: plistlib.dumps(plist)}, BUNDLE, self.sha)

    def test_fail_closed_on_upstream_layout_or_profile_change(self):
        for name in ("ios/YABusWidgets/BusArrivalLiveActivity.swift",
                     "lib/widgets/platform_map_provider.dart", "lib/core/firebase_bootstrap.dart",
                     "lib/core/ad_service.dart", "lib/core/build_profile.dart"):
            with self.subTest(path=name), self.assertRaises(ValueError):
                alpha.prepare({**self.source, name: b""}, BUNDLE, self.sha)

    def test_effective_xcode_settings_and_define_guard(self):
        def encoded(*args):
            return ",".join(base64.b64encode(item.encode()).decode() for item in args)

        phases = re.findall(r'^\s*shellScript = (".*prepare_super_alpha\.py.*");$',
                            self.files[alpha.PROJECT].decode(), flags=re.M)
        valid = ("YABUS_SUPER_ALPHA=true", f"APP_GIT_SHA={self.sha}", "APP_UPDATE_CHANNEL=developer")
        with TemporaryDirectory() as temp, mock.patch.object(alpha, "ROOT", Path(temp)):
            for index, target in enumerate(("app", "widget")):
                entitlements = alpha.ROOT / alpha.ENTITLEMENTS[index]
                entitlements.parent.mkdir(parents=True)
                entitlements.write_bytes(self.files[alpha.ENTITLEMENTS[index]])
                env = {"PRODUCT_BUNDLE_IDENTIFIER": BUNDLE + (".widgets" if index else ""),
                       "CODE_SIGN_ENTITLEMENTS": alpha.ENTITLEMENTS[index][4:]}
                if not index:
                    env["DART_DEFINES"] = encoded(*valid)
                self.assertTrue(any(f"guard {target} {BUNDLE} {self.sha} || exit 1"
                                    in json.loads(p) for p in phases))
                alpha.check_build(target, BUNDLE, self.sha, env)
                with self.assertRaises(ValueError):
                    alpha.check_build(target, BUNDLE, self.sha, dict(env, PRODUCT_BUNDLE_IDENTIFIER=alpha.PROD))
                if not index:
                    for bad in ("", encoded(*valid[1:]), encoded(*valid, "YABUS_SUPER_ALPHA=false"),
                                encoded(*valid, "APP_UPDATE_CHANNEL=nightly"), encoded(valid[0], valid[2])):
                        with self.subTest(value=bad), self.assertRaises(ValueError):
                            alpha.check_build(target, BUNDLE, self.sha, dict(env, DART_DEFINES=bad))
                entitlements.write_bytes(self.source[alpha.ENTITLEMENTS[index]])
                with self.assertRaises(ValueError):
                    alpha.check_build(target, BUNDLE, self.sha, env)

    def test_built_app_metadata_pair_and_mismatched_revision(self):
        with TemporaryDirectory() as temp:
            app = Path(temp) / "YABus.app"
            widget = app / "PlugIns" / "YABusWidgets.appex"
            widget.mkdir(parents=True)
            for index, path in enumerate((app, widget)):
                info = plistlib.loads(self.files[alpha.INFO[index]])
                info["CFBundleIdentifier"] = BUNDLE + (".widgets" if index else "")
                (path / "Info.plist").write_bytes(plistlib.dumps(info, fmt=plistlib.FMT_BINARY))
            alpha.check_app(app, BUNDLE, self.sha)
            info["YABusGitSha"] = "0" * 40
            (widget / "Info.plist").write_bytes(plistlib.dumps(info))
            with self.assertRaises(ValueError):
                alpha.check_app(app, BUNDLE, self.sha)


if __name__ == "__main__":
    main()
