"""Stage public Firebase iOS client options only. No server or signing keys."""

import argparse
import base64
import os
import plistlib
import re
from pathlib import Path

APP = "tw.avianjay.taiwanbus.flutter"
PROJECT = "yabus-111c1"
FILE = "GoogleService-Info.plist"
SOURCE = Path(__file__).resolve().parents[1] / "Firebase" / FILE


def client_options(raw):
    try:
        data = plistlib.loads(raw)
        sender = data["GCM_SENDER_ID"]
        if not (
            data["BUNDLE_ID"] == APP
            and data["PROJECT_ID"] == PROJECT
            and re.fullmatch(r"\d+", sender)
            and re.fullmatch(rf"1:{sender}:ios:[a-zA-Z0-9]+", data["GOOGLE_APP_ID"])
            and re.fullmatch(r"AIza[A-Za-z0-9_-]{35}", data["API_KEY"])
            and data.get("IS_GCM_ENABLED", True) is True
        ):
            raise ValueError
    except Exception:
        raise SystemExit("Invalid Firebase iOS client plist, project or bundle ID") from None
    # Whitelist client fields rather than copying an arbitrary decoded file into
    # a public IPA. Existing Google sign-in is configured independently.
    public = {k: data[k] for k in ("BUNDLE_ID", "PROJECT_ID", "GCM_SENDER_ID", "GOOGLE_APP_ID", "API_KEY")}
    public.update(PLIST_VERSION="1", IS_GCM_ENABLED=True, IS_ANALYTICS_ENABLED=False, IS_ADS_ENABLED=False)
    return plistlib.dumps(public)


def prepare(encoded, *, required, source=SOURCE):
    if not encoded.strip():
        if required:
            raise SystemExit("Missing IOS_FIREBASE_PLIST_BASE64 for signed iOS build")
        print("No iOS Firebase client configuration; building without remote push.")
        return
    try:
        raw = base64.b64decode("".join(encoded.split()), validate=True)
    except ValueError:
        raise SystemExit("Invalid IOS_FIREBASE_PLIST_BASE64 encoding") from None
    options = client_options(raw)
    source.parent.mkdir(parents=True, exist_ok=True)
    source.write_bytes(options)


def embed(destination, *, source=SOURCE):
    if not source.is_file():
        # Never leave last build's config in an incremental build.
        destination.unlink(missing_ok=True)
        print("YABus: Firebase not configured; local trip alerts remain available.")
        return
    destination.write_bytes(client_options(source.read_bytes()))


def verify(app, info):
    config = app / FILE
    if not config.is_file():
        raise SystemExit("Signed YABus.app is missing Firebase configuration")
    client_options(config.read_bytes())
    if (
        info.get("YABusAPNsEnvironment") != "production"
        or info.get("FirebaseAppDelegateProxyEnabled", True) is not True
        or info.get("FIREBASE_ANALYTICS_COLLECTION_DEACTIVATED") is not True
        or info.get("FirebaseMessagingAutoInitEnabled") is not False
        or info.get("FirebaseMessagingInstallationIdEnabled") is not True
    ):
        raise SystemExit("Incorrect production messaging or privacy settings")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("action", choices=("prepare", "embed"))
    parser.add_argument("--required", action="store_true")
    args = parser.parse_args()
    if args.action == "prepare":
        prepare(os.environ.get("IOS_FIREBASE_PLIST_BASE64", ""), required=args.required)
    else:
        if os.environ.get("PRODUCT_BUNDLE_IDENTIFIER") != APP:
            raise SystemExit("Firebase must only be embedded in the main YABus target")
        root = Path(os.environ["TARGET_BUILD_DIR"]).resolve()
        bundle = (root / os.environ["UNLOCALIZED_RESOURCES_FOLDER_PATH"]).resolve()
        if not bundle.is_relative_to(root) or bundle.suffix != ".app":
            raise SystemExit("Unexpected Xcode resource path")
        embed(bundle / FILE)
