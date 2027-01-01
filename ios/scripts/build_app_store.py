"""Archive, export and verify YABus on the disposable macOS release runner."""

import base64
import binascii
import hashlib
import json
import os
import plistlib
import re
import secrets
import shlex
import subprocess
import sys
import tempfile
from contextlib import ExitStack
from datetime import datetime, timezone
from pathlib import Path
from typing import NamedTuple
from uuid import UUID

import configure_firebase

TEAM = "J4ZJ9YAM8U"
APP = "tw.avianjay.taiwanbus.flutter"
WIDGET = APP + ".widgets"
WATCH = APP + ".watchkitapp"
WATCH_WIDGET = WATCH + ".widgets"
GROUP = "group.tw.avianjay.taiwanbus.flutter.adhoc"


class InstalledProfile(NamedTuple):
    name: str
    uuid: UUID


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


def archive_errors(bundle):
    # Xcode may report a failed phase on the console and put the reason
    # only in its build results. Keep the raw bundle on the temporary disk.
    if not bundle.is_dir():
        return
    try:
        result = subprocess.run(
            ["xcrun", "xcresulttool", "get", "build-results", "--path", bundle],
            capture_output=True,
            check=False,
            timeout=20,
        )
        if result.returncode == 0:
            for issue in json.loads(result.stdout).get("errors", []):
                message = issue.get("message")
                if isinstance(message, str) and message.strip():
                    yield message.strip().splitlines()[0]
    except (OSError, subprocess.TimeoutExpired, ValueError, AttributeError, TypeError):
        # The original archive failure takes precedence over reporting errors.
        return


def report_xcode_errors(args, result):
    # No shell commands, environment dumps or unfiltered log tails on public CI.
    messages = []
    if "-resultBundlePath" in args:
        messages.extend(archive_errors(args[args.index("-resultBundlePath") + 1]))
    for stream in (result.stderr, result.stdout):
        for line in stream.decode("utf-8", errors="replace").splitlines():
            line = re.sub(r"\x1b\[[0-9;]*m", "", line).strip()
            if re.search(
                r"(?:^|\s)(?:fatal )?error:|^error:?\s+exportArchive\b|"
                r"\berrSec\w+|^CodeSign failed|^Command .* failed with a nonzero exit code|"
                r"user interaction is not allowed|unable to build chain to self-signed root",
                line, re.I,
            ):
                messages.append(line)
    seen = set()
    for message in messages:
        if re.search(
            r"password|PRIVATE_KEY|-----BEGIN|secret|token\s*[:=]|authorization:|"
            r"base64|DART_DEFINES|APP_STORE_CONNECT_|\.p8\b|\.p12\b|##\[|::|"
            r"^\s*(?:export |/bin/|/usr/bin/)|\bsecurity (?:import|unlock-keychain)\b",
            message, re.I,
        ):
            continue
        message = re.sub(r"""Apple Distribution: [^"'\n]+""", "Apple Distribution: [redacted]", message)
        message = re.sub(r"[A-Za-z0-9+/=_-]{40,}", "[redacted]", message)
        message = re.sub(r"[\x00-\x1f\x7f]", " ", message)[:600]
        if message not in seen:
            print(f"[Xcode] {message}", file=sys.stderr)
            seen.add(message)
            if len(seen) == 12:
                break
    if not seen:
        print("[Xcode] No publishable error in build results or output.", file=sys.stderr)


def run(*args):
    # Neither security's output nor CalledProcessError (which includes the
    # full command, including passwords) is safe to send to the Actions log.
    result = subprocess.run(args, capture_output=True, check=False)
    if result.returncode:
        if args[0] == "xcodebuild":
            report_xcode_errors(args, result)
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
    name = profile.get("Name")
    if not isinstance(name, str) or not name.strip() or not name.isprintable():
        raise SystemExit(f"{bundle}: profile has no usable Name")
    # Keep Apple's original spelling for the filename. Compare UUIDs as
    # values only when verifying the exported IPA.
    raw_uuid = profile["UUID"]
    uuid = UUID(raw_uuid)
    if str(uuid) != raw_uuid.lower():
        raise SystemExit(f"{bundle}: expected a hyphenated profile UUID")
    library = Path.home() / "Library"
    current = library / "Developer/Xcode/UserData/Provisioning Profiles"
    legacy = library / "MobileDevice/Provisioning Profiles"
    # Support both Xcode's current profile store and the legacy CI location.
    # Never overwrite an existing profile or remove one we didn't install.
    for directory in (current, legacy):
        directory.mkdir(parents=True, exist_ok=True)
        if directory == legacy and directory.samefile(current):
            continue
        installed = directory / f"{raw_uuid}.mobileprovision"
        with installed.open("xb") as file:
            cleanup.callback(installed.unlink)
            file.write(data)
    return InstalledProfile(name, uuid)


def archive_and_export(work, profiles, identity):
    # Select by the exact name from each validated profile in both steps.
    names = {bundle: profile.name for bundle, profile in profiles.items()}
    archive = work / "YABus.xcarchive"
    export = work / "export"
    options = work / "ExportOptions.plist"
    settings = {
        "method": "app-store-connect",
        "destination": "export",
        "teamID": TEAM,
        "signingStyle": "manual",
        "signingCertificate": identity,
        "provisioningProfiles": names,
        "manageAppVersionAndBuildNumber": False,
    }
    if os.environ.get("TESTFLIGHT_INTERNAL_ONLY") == "true":
        settings["testFlightInternalTestingOnly"] = True
        print("Exporting for internal TestFlight testing only", flush=True)
    options.write_bytes(plistlib.dumps(settings))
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
        "-resultBundlePath",
        work / "YABus.xcresult",
        "YABUS_SIGN_STYLE=Manual",
        "YABUS_SIGN_IDENTITY=Apple Distribution",
        f"YABUS_APP_PROFILE={names[APP]}",
        f"YABUS_WIDGET_PROFILE={names[WIDGET]}",
        f"YABUS_WATCH_PROFILE={names[WATCH]}",
        f"YABUS_WATCH_WIDGET_PROFILE={names[WATCH_WIDGET]}",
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


def check_sdk(bundle, sdk):
    # ITMS-90725 concerns the SDK used to build the binary, not MinimumOSVersion.
    platform = "watchos" if bundle in (WATCH, WATCH_WIDGET) else "iphoneos"
    match = re.fullmatch(rf"{platform}([0-9]+)(?:\.[0-9]+)*", sdk or "")
    if not match or int(match[1]) < 27:
        raise SystemExit(f"{bundle}: expected {platform} SDK 27 or later, got {sdk!r}")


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
        check_sdk(bundle, info.get("DTSDKName"))
        profile = plistlib.loads(
            run("security", "cms", "-D", "-i", path / "embedded.mobileprovision")
        )
        if UUID(profile["UUID"]) != profiles[bundle].uuid:
            raise SystemExit(f"{bundle}: wrong embedded profile")
        signed = run("codesign", "-d", "--entitlements", "-", "--xml", path)
        check_entitlements(
            bundle, profile["ApplicationIdentifierPrefix"][0], plistlib.loads(signed)
        )
        if bundle == APP:
            configure_firebase.verify(app, info)
        elif (path / configure_firebase.FILE).exists():
            raise SystemExit("Firebase configuration must not be embedded in extensions or Watch")
        print(f"Verified {bundle} signature, profile, entitlements, version and SDK {info['DTSDKName']}")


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
