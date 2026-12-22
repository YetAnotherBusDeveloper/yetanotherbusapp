"""Archive, export and verify YABus on the disposable macOS release runner."""

import base64
import binascii
import hashlib
import os
import plistlib
import re
import secrets
import shlex
import subprocess
import tempfile
from contextlib import ExitStack
from datetime import datetime, timezone
from pathlib import Path
from uuid import UUID

TEAM = "J4ZJ9YAM8U"
APP = "tw.avianjay.taiwanbus.flutter"
WIDGET = APP + ".widgets"
WATCH = APP + ".watchkitapp"
WATCH_WIDGET = WATCH + ".widgets"
GROUP = "group.tw.avianjay.taiwanbus.flutter.adhoc"


def secret(name):
    # Don't pass the signing secrets on to Xcode, Flutter or pod build phases.
    value = os.environ.pop(name, "")
    if not value:
        raise SystemExit(f"Missing GitHub Actions secret: {name}")
    return value


def decode(name):
    try:
        return base64.b64decode("".join(secret(name).split()), validate=True)
    except (binascii.Error, ValueError):
        raise SystemExit(f"Invalid Base64 in {name}") from None


def run(*args):
    # Neither security's output nor CalledProcessError (which includes the
    # full command, including passwords) is safe to send to the Actions log.
    result = subprocess.run(args, capture_output=True, check=False)
    if result.returncode:
        raise SystemExit(f"{args[0]} {args[1]} failed (exit {result.returncode})")
    return result.stdout


def import_identity(work, cleanup, certificate, password):
    p12 = work / "distribution.p12"
    p12.write_bytes(certificate)
    keychain = work / "signing.keychain-db"
    temporary_password = secrets.token_hex(32)
    previous = shlex.split(run("security", "list-keychains", "-d", "user").decode())
    run("security", "create-keychain", "-p", temporary_password, keychain)
    cleanup.callback(run, "security", "delete-keychain", keychain)
    cleanup.callback(run, "security", "list-keychains", "-d", "user", "-s", *previous)
    run("security", "set-keychain-settings", "-lut", "7200", keychain)
    run("security", "unlock-keychain", "-p", temporary_password, keychain)
    run(
        "security",
        "import",
        p12,
        "-k",
        keychain,
        "-f",
        "pkcs12",
        "-P",
        password,
        "-T",
        "/usr/bin/codesign",
    )
    p12.unlink()
    run(
        "security",
        "set-key-partition-list",
        "-S",
        "apple-tool:,apple:,codesign:",
        "-s",
        "-k",
        temporary_password,
        keychain,
    )
    run("security", "list-keychains", "-d", "user", "-s", keychain, *previous)
    identities = run("security", "find-identity", "-v", "-p", "codesigning", keychain)
    matches = re.findall(rb'([0-9A-F]{40}) "Apple Distribution:', identities)
    if len(matches) != 1:
        raise SystemExit("Expected one valid Apple Distribution identity with a private key")
    return matches[0].decode()


def check_entitlements(bundle, prefix, entitlements):
    # An App ID prefix can predate the current team. Check both independently.
    if (
        entitlements.get("application-identifier") != f"{prefix}.{bundle}"
        or entitlements.get("com.apple.developer.team-identifier") != TEAM
        or entitlements.get("get-task-allow")
    ):
        raise SystemExit(f"{bundle}: incorrect application ID, team or debugging entitlement")
    if GROUP not in entitlements.get("com.apple.security.application-groups", []):
        raise SystemExit(f"{bundle}: missing shared App Group")
    if bundle == APP:
        if entitlements.get("aps-environment") != "production":
            raise SystemExit("YABus requires production APNs")
        if "Default" not in entitlements.get("com.apple.developer.applesignin", []):
            raise SystemExit("YABus requires Sign in with Apple")
        if not entitlements.get("com.apple.developer.associated-domains"):
            raise SystemExit("YABus requires Associated Domains")


def check_profile(bundle, profile, identity):
    if (
        TEAM not in profile["TeamIdentifier"]
        or "iOS" not in profile["Platform"]
        or "ProvisionedDevices" in profile
        or profile.get("ProvisionsAllDevices")
        or (bundle == APP and not profile["Entitlements"].get("beta-reports-active"))
        or profile["ExpirationDate"].replace(tzinfo=timezone.utc) <= datetime.now(timezone.utc)
    ):
        raise SystemExit(f"{bundle}: expected a valid iOS App Store profile for {TEAM}")
    # security find-identity and Xcode identify the signing certificate by SHA-1.
    if not any(
        hashlib.sha1(cert).hexdigest().upper() == identity
        for cert in profile["DeveloperCertificates"]
    ):
        raise SystemExit(
            f"{bundle}: profile does not include the imported distribution certificate"
        )
    check_entitlements(bundle, profile["ApplicationIdentifierPrefix"][0], profile["Entitlements"])


def install_profile(work, cleanup, bundle, data, identity):
    path = work / f"{bundle}.mobileprovision"
    path.write_bytes(data)
    profile = plistlib.loads(run("security", "cms", "-D", "-i", path))
    check_profile(bundle, profile, identity)
    uuid = str(UUID(profile["UUID"])).upper()
    # Xcode 16 and later look here, not in ~/Library/MobileDevice.
    directory = Path.home() / "Library/Developer/Xcode/UserData/Provisioning Profiles"
    directory.mkdir(parents=True, exist_ok=True)
    installed = directory / f"{uuid}.mobileprovision"
    with installed.open("xb") as file:
        cleanup.callback(installed.unlink)
        file.write(data)
    return uuid


def archive_and_export(work, profiles, identity):
    archive = work / "YABus.xcarchive"
    export = work / "export"
    options = work / "ExportOptions.plist"
    options.write_bytes(
        plistlib.dumps(
            {
                "method": "app-store-connect",
                "destination": "export",
                "teamID": TEAM,
                "signingStyle": "manual",
                "signingCertificate": identity,
                "provisioningProfiles": profiles,
                "manageAppVersionAndBuildNumber": False,
            }
        )
    )
    # Only the four Release-YABus targets consume these overrides, not Pods.
    print("Archiving the iPhone and Apple Watch targets with Apple Distribution", flush=True)
    run(
        "xcodebuild",
        "archive",
        "-quiet",
        "-hideShellScriptEnvironment",
        "-workspace",
        "ios/YABus.xcworkspace",
        "-scheme",
        "YABus",
        "-configuration",
        "Release-YABus",
        "-destination",
        "generic/platform=iOS",
        "-archivePath",
        archive,
        "YABUS_SIGN_STYLE=Manual",
        "YABUS_SIGN_IDENTITY=Apple Distribution",
        f"YABUS_APP_PROFILE={profiles[APP]}",
        f"YABUS_WIDGET_PROFILE={profiles[WIDGET]}",
        f"YABUS_WATCH_PROFILE={profiles[WATCH]}",
        f"YABUS_WATCH_WIDGET_PROFILE={profiles[WATCH_WIDGET]}",
    )
    run(
        "xcodebuild",
        "-exportArchive",
        "-archivePath",
        archive,
        "-exportPath",
        export,
        "-exportOptionsPlist",
        options,
    )
    ipas = list(export.glob("*.ipa"))
    if len(ipas) != 1:
        raise SystemExit("Expected exactly one exported App Store IPA")
    return ipas[0]


def verify_ipa(work, ipa, profiles):
    run("ditto", "-x", "-k", ipa, work / "unpacked")
    app = work / "unpacked/Payload/YABus.app"
    run("codesign", "--verify", "--deep", "--strict", app)
    watch = app / "Watch/YABusWatch.app"
    for bundle, path in [
        (APP, app),
        (WIDGET, app / "PlugIns/YABusWidgets.appex"),
        (WATCH, watch),
        (WATCH_WIDGET, watch / "PlugIns/YABusWatchWidgets.appex"),
    ]:
        info = plistlib.loads((path / "Info.plist").read_bytes())
        if (
            info["CFBundleIdentifier"] != bundle
            or info["CFBundleShortVersionString"] != os.environ["RELEASE_VERSION"]
            or info["CFBundleVersion"] != os.environ["IOS_BUILD_NUMBER"]
        ):
            raise SystemExit(f"{bundle}: exported bundle ID, version or build number mismatch")
        profile = plistlib.loads(
            run("security", "cms", "-D", "-i", path / "embedded.mobileprovision")
        )
        if profile["UUID"].upper() != profiles[bundle]:
            raise SystemExit(f"{bundle}: wrong embedded profile")
        signed = run("codesign", "-d", "--entitlements", "-", "--xml", path)
        check_entitlements(
            bundle, profile["ApplicationIdentifierPrefix"][0], plistlib.loads(signed)
        )
        print(f"Verified {bundle} signature, profile, entitlements and version")


def main():
    os.umask(0o077)
    temp = Path(os.environ["RUNNER_TEMP"])
    certificate = decode("IOS_DISTRIBUTION_CERTIFICATE_BASE64")
    password = secret("IOS_DISTRIBUTION_CERTIFICATE_PASSWORD")
    data = {
        APP: decode("IOS_PROVISION_PROFILE_BASE64"),
        WIDGET: decode("IOS_WIDGET_PROVISION_PROFILE_BASE64"),
        WATCH: decode("IOS_WATCH_PROVISION_PROFILE_BASE64"),
        WATCH_WIDGET: decode("IOS_WATCH_WIDGET_PROVISION_PROFILE_BASE64"),
    }
    with tempfile.TemporaryDirectory(dir=temp) as directory, ExitStack() as cleanup:
        work = Path(directory)
        identity = import_identity(work, cleanup, certificate, password)
        profiles = {
            bundle: install_profile(work, cleanup, bundle, raw, identity)
            for bundle, raw in data.items()
        }
        ipa = archive_and_export(work, profiles, identity)
        verify_ipa(work, ipa, profiles)
        ipa.rename(temp / "YABus-AppStore.ipa")


if __name__ == "__main__":
    main()
