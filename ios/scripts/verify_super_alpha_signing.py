#!/usr/bin/env python3
"""Read-only preflight for a final, development-signed iOS Super Alpha .app."""
import argparse
from datetime import datetime, timezone
from getpass import getpass, GetPassWarning
import hashlib
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import warnings

from prepare_super_alpha import GROUPS, check_app

SIGN = "/usr/bin/codesign"
SECURITY = "/usr/bin/security"
TEAM = "com.apple.developer.team-identifier"
APP_ID = "application-identifier"
DEBUG = "get-task-allow"
KEYCHAIN = "keychain-access-groups"


class Rejected(Exception):
    """Messages must not contain paths, profile values or tool output."""


def need(condition, message):
    if not condition:
        raise Rejected(message)


def run(*args):
    # No shell, output files, user keychain queries or diagnostics containing IDs.
    return subprocess.run(args, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                          stderr=subprocess.DEVNULL, timeout=60, check=False)


def read_plist(*args):
    result = run(*args)
    need(result.returncode == 0, "Unable to read signed entitlements or embedded profile.")
    value = plistlib.loads(result.stdout)
    need(isinstance(value, dict), "Malformed signing data.")
    return value


def check_claims(signed, profile, bundle, group, now):
    # plistlib returns naive UTC timestamps for a plist date by default.
    def utc(value):
        need(isinstance(value, datetime), "Missing profile dates.")
        return value if value.tzinfo else value.replace(tzinfo=timezone.utc)

    need(utc(profile.get("CreationDate")) <= now < utc(profile.get("ExpirationDate")),
         "Provisioning profile expired or not yet valid.")
    devices = profile.get("ProvisionedDevices")
    platforms = profile.get("Platform")
    need(isinstance(platforms, list) and "iOS" in platforms
         and not profile.get("ProvisionsAllDevices")
         and isinstance(devices, list) and devices
         and all(isinstance(v, str) and v.strip() for v in devices),
         "Expected development provisioning for registered iOS devices.")
    allowed = profile["Entitlements"]
    need(signed.get(DEBUG) is True and allowed.get(DEBUG) is True,
         "Expected a development build, not distribution.")
    team = signed[TEAM]
    prefix, = profile["ApplicationIdentifierPrefix"]
    need(re.fullmatch("[A-Z0-9]{10}", team) and re.fullmatch("[A-Z0-9]{10}", prefix)
         and profile["TeamIdentifier"] == [team] and allowed[TEAM] == team,
         "Mismatched signing team or App ID prefix.")
    identifier = prefix + "." + bundle
    need(signed[APP_ID] == allowed[APP_ID] == identifier, "Unexpected or wildcard App ID.")
    need(signed.get(GROUPS) == allowed.get(GROUPS) == [group],
         "Expected only the dedicated Super Alpha App Group.")
    need(set(signed) <= {APP_ID, TEAM, GROUPS, DEBUG, KEYCHAIN}, "Unexpected signed capability.")
    if KEYCHAIN in signed:
        permitted = allowed.get(KEYCHAIN)
        need(signed[KEYCHAIN] == [identifier] and isinstance(permitted, list)
             and (identifier in permitted or prefix + ".*" in permitted),
             "Unexpected shared or unauthorized Keychain group.")
    certificates = profile.get("DeveloperCertificates")
    need(isinstance(certificates, list) and certificates
         and all(isinstance(v, bytes) and v for v in certificates),
         "Missing authorized developer certificates.")
    return (team, prefix), {d.strip().casefold() for d in devices}, set(certificates)


def verify(app, bundle, sha, *, check_device=False):
    need(sys.platform == "darwin", "Requires a Mac with codesign and security.")
    app = app.absolute()
    paths = check_app(app, bundle, sha)
    need(list(app.rglob("*.appex")) == [paths[1]] and not any(app.rglob("*.app")),
         "Unexpected nested application or extension.")
    ids = (bundle, bundle + ".widgets")
    now = datetime.now(timezone.utc)
    claims = []
    for path, identifier, kind in zip(paths, ids, ("APPL", "XPC!")):
        info = plistlib.loads((path / "Info.plist").read_bytes())
        need(info.get("CFBundleSupportedPlatforms") == ["iPhoneOS"]
             and info.get("CFBundlePackageType") == kind
             and info.get("DTPlatformName", "iphoneos") == "iphoneos",
             "Expected an iOS device build, not a Simulator or desktop build.")
        profile = path / "embedded.mobileprovision"
        need(profile.is_file() and not profile.is_symlink(), "Missing local embedded profile.")
        # Verify both targets individually; additionally check nested frameworks.
        deep = ("--deep",) if path == app else ()
        need(run(SIGN, "--verify", "--strict", "--all-architectures", *deep, path).returncode == 0,
             "Invalid code signature or sealed resources.")
        signed = read_plist(SIGN, "--display", "--entitlements", "-", "--xml", path)
        provision = read_plist(SECURITY, "cms", "-D", "-i", profile)
        claims.append(check_claims(signed, provision, identifier, "group." + bundle, now))

    (identity, devices, certs), (other, widget_devices, widget_certs) = claims
    need(identity == other, "Different signing teams or App ID prefixes.")
    shared_devices = devices & widget_devices
    need(shared_devices, "No common provisioned device for both targets.")

    # Apple's requirement language uses H"..." for the SHA-1 fingerprint of
    # a public DER certificate. Require *one and the same* actual Apple signer
    # in both profiles, not just overlapping sets of authorized developers.
    def signed_by_both(cert):
        fingerprint = hashlib.sha1(cert).hexdigest()
        for path, identifier in zip(paths, ids):
            requirement = (f'=anchor apple generic and identifier "{identifier}" '
                           f'and certificate leaf[subject.OU] = "{identity[0]}" '
                           f'and certificate leaf = H"{fingerprint}"')
            if run(SIGN, "--verify", "--strict", "--all-architectures",
                   "-R", requirement, path).returncode != 0:
                return False
        return True

    need(any(signed_by_both(cert) for cert in certs & widget_certs),
         "No common, authorized Apple signer matched the two bundle IDs.")
    if check_device:
        need(sys.stdin.isatty(), "Use an interactive local terminal for device verification.")
        with warnings.catch_warnings():
            warnings.simplefilter("error", GetPassWarning)
            target = getpass("Target device ID (hidden, local only): ").strip().casefold()
        need(target in shared_devices, "Device is not provisioned for both targets.")


class PrivateParser(argparse.ArgumentParser):
    def error(self, message):
        # In particular, never echo a device ID accidentally passed as an option.
        self.exit(2, "STOP: invalid arguments. See --help; enter device ID only at the prompt.\n")


def main():
    parser = PrivateParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("app", type=Path)
    parser.add_argument("bundle")
    parser.add_argument("sha")
    parser.add_argument("--check-device", action="store_true",
                        help="Check the intended device using hidden terminal input.")
    args = parser.parse_args()
    try:
        verify(args.app, args.bundle, args.sha, check_device=args.check_device)
    except Rejected as exc:
        raise SystemExit(f"STOP: {exc}") from None
    except Exception:
        # Never turn raw profile, plist parser or operating system errors into logs.
        raise SystemExit("STOP: malformed or unavailable bundle, profile or signing data.") from None
    print("Local preflight passed. No installation performed." if args.check_device else
          "Bundle checks passed; intended device NOT checked. Run with --check-device before install.")


if __name__ == "__main__":
    main()
