"""Publish one rolling prerelease. Only retire old IDs after public verification."""

import hashlib
import http.client
import json
import os
from pathlib import Path
import re
import subprocess
import time

MARKER = "<!-- YABUS_ROLLING_NIGHTLY -->"
SUFFIXES = (".apk", "-windows-x64-setup.exe", "-linux-amd64.deb",
            "-linux-amd64.AppImage", "-macos.dmg", ".ipa")
TAG = re.compile(r"nightly-[a-f0-9]{40}")


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def filenames(tag):
    return [f"YABus-{tag}{suffix}" for suffix in SUFFIXES]


def digest(path):
    h = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            h.update(block)
    return f"sha256:{h.hexdigest()}"


class Conflict(RuntimeError):
    """Do not overwrite a known conflicting publication."""


def retry(read):
    # Retry only observations. A failed mutation may have reached GitHub.
    for delay in (2, 5):
        try:
            return read()
        except Conflict:
            raise
        except (RuntimeError, subprocess.CalledProcessError):
            time.sleep(delay)
    return read()


def head(url):
    status = subprocess.check_output([
        "curl", "-fsSIL", "--proto", "=https", "--proto-redir", "=https",
        "--connect-timeout", "5", "--max-time", "15", "--max-redirs", "5",
        "-o", os.devnull, "-w", "%{http_code}", url,
    ])
    require(status.startswith(b"2"), "Download not ready")


def metadata(release):
    return {key: release[key] for key in ("tag_name", "name", "body", "prerelease", "draft")}


def assets(release):
    rows = release["assets"]
    indexed = {row["name"]: row for row in rows}
    require(len(indexed) == len(rows) == len({row["id"] for row in rows}), "Duplicate assets")
    return indexed


def publisher(actor):
    return (isinstance(actor, dict) and actor.get("id") == 41898282
            and actor.get("login") == "github-actions[bot]" and actor.get("type") == "Bot")


def identity(row):
    # Capture upload receipts even for an incomplete or bad-digest upload.
    require(type(row["id"]) is int and row["id"] > 0, "Invalid asset ID")
    return (row["id"], row["size"], row.get("digest"), row["state"],
            publisher(row.get("uploader")))


def fingerprint(row):
    require(row["state"] == "uploaded" and type(row["size"]) is int
            and row["size"] > 0, "Invalid asset")
    return identity(row)


def starter(row):
    # GitHub can leave a zero-byte reservation after HTTP 502.
    return (row["state"] == "starter" and row["size"] == 0
            and not row.get("digest") and publisher(row.get("uploader")))


def generated(sha, *, draft=False):
    return dict(tag_name=f"nightly-{sha}", name=f"Nightly {sha[:7]}", prerelease=True,
                body=f"{MARKER}\n\nNightly build for commit `{sha}`.", draft=draft)


class Nightly:
    def __init__(self, repo, sha, directory):
        self.repo = repo
        self.sha = sha
        self.tag = f"nightly-{sha}"
        self.directory = directory
        require(TAG.fullmatch(self.tag), "Invalid source commit")
        self.new = generated(sha)
        self.release_id = None

    def api(self, path, method="GET", payload=None, pages=False):
        cmd = ["gh", "api", f"repos/{self.repo}/{path}", "--method", method]
        if pages:
            cmd.extend(["--paginate", "--slurp"])
        if payload is not None:
            cmd.extend(["--input", "-"])
        result = subprocess.check_output(cmd, input=json.dumps(payload).encode() if payload else None)
        return json.loads(result) if result else None

    def upload(self, name):
        # Address this release by ID, not by a tag another run could move.
        # Use the official upload host only, no redirects or replacement of existing files.
        conn = http.client.HTTPSConnection("uploads.github.com", timeout=180)
        path = self.directory / name
        try:
            with path.open("rb") as data:
                conn.request("POST", f"/repos/{self.repo}/releases/{self.release_id}/assets?name={name}",
                             body=data, headers={"Authorization": "Bearer " + os.environ["GH_TOKEN"],
                                                 "User-Agent": "YABus-Nightly",
                                                 "Content-Type": "application/octet-stream",
                                                 "Content-Length": str(path.stat().st_size)})
                response = conn.getresponse()
                require(response.status == 201, f"Upload failed for {name}: {response.status}")
                return json.load(response)
        finally:
            conn.close()

    def source(self):
        require(self.api("git/ref/heads/main")["object"]["sha"] == self.sha, "Stale main build")
        for ref in self.api(f"git/matching-refs/tags/{self.tag}"):
            if ref["ref"] == f"refs/tags/{self.tag}":
                require(ref["object"]["type"] == "commit" and ref["object"]["sha"] == self.sha,
                        "Conflicting target tag")

    def tag_ref(self, tag):
        obj = self.api(f"git/ref/tags/{tag}")["object"]
        if obj["type"] != "commit" or tag != "nightly-" + obj["sha"]:
            raise Conflict("Tag moved")

    def snapshot(self, expected, identities, *, check_tag=True):
        current = self.api(f"releases/{self.release_id}")
        require(current["id"] == self.release_id and metadata(current) == expected
                and publisher(current.get("author")) and not current.get("immutable"),
                "Release identity or metadata changed")
        rows = assets(current)
        if expected["draft"]:
            sha = expected["tag_name"].removeprefix("nightly-")
            require(current["target_commitish"] == sha and expected == generated(sha, draft=True),
                    "Unrelated draft")
            # Never publish or discard someone else's private attachments.
            require(rows.keys() <= set(filenames(expected["tag_name"]))
                    and all(publisher(r.get("uploader")) for r in rows.values()),
                    "Unowned draft asset")
        for name, observed in identities.items():
            require(name in rows and identity(rows[name]) == observed, f"Asset changed: {name}")
        if check_tag and not expected["draft"]:
            tag = expected["tag_name"]
            if self.api(f"releases/tags/{tag}")["id"] != self.release_id:
                raise Conflict("Release ID changed")
            self.tag_ref(tag)
        return rows

    def verify(self, expected, identities, names):
        def observe():
            rows = self.snapshot(expected, identities)
            if not expected["draft"]:
                for name in names:
                    url = f"https://github.com/{self.repo}/releases/download/{expected['tag_name']}/{name}"
                    require(rows[name]["browser_download_url"] == url, f"Unexpected URL: {name}")
            return rows

        rows = retry(observe)
        if not expected["draft"]:
            for name in names:
                retry(lambda: head(rows[name]["browser_download_url"]))
            rows = retry(observe)
        return rows

    def patch(self, fields):
        self.api(f"releases/{self.release_id}", "PATCH", dict(fields, make_latest="false"))

    def retire(self, expected, identities, obsolete):
        # Never delete a release or purge by name. Recheck ownership before
        # each deletion; an ambiguous read leaves the remaining files intact.
        remaining = identities.copy()
        for name in obsolete:
            current = self.snapshot(expected, remaining)
            require(publisher(current[name].get("uploader")), "Unowned asset")
            asset_id = remaining.pop(name)[0]
            self.api(f"releases/assets/{asset_id}", "DELETE")

    def advance_draft(self, before, rows, draft):
        # A superseded first build can leave a private draft. Keep its ID;
        # only clear its own canonical, recorded uploads before retargeting.
        old = {}
        for name, item in rows.items():
            if not starter(item):
                require(re.fullmatch("sha256:[0-9a-f]{64}", item.get("digest") or ""),
                        "Unrecognized draft asset")
                fingerprint(item)
            old[name] = identity(item)
        self.retire(before, old, old)
        self.source()
        require(not self.snapshot(before, {}), "Draft changed during recovery")
        self.patch(dict(draft, target_commitish=self.sha))
        require(not self.snapshot(draft, {}), "Draft changed during retarget")

    def publish(self, ipa_sha):
        names = filenames(self.tag)
        require(set(self.directory.iterdir()) == {self.directory / name for name in names},
                "Expected the six canonical Nightly files")
        local = {}
        for name in names:
            path = self.directory / name
            require(path.is_file() and not path.is_symlink() and path.stat().st_size > 0, name)
            local[name] = path.stat().st_size, digest(path)
        require(local[names[-1]][1] == f"sha256:{ipa_sha}", "IPA checksum mismatch")

        pages = self.api("releases?per_page=100", pages=True)
        candidates = [r for page in pages for r in page
                      if TAG.fullmatch(r["tag_name"]) or MARKER in (r.get("body") or "")]
        require(len(candidates) <= 1, "Ambiguous Nightly releases")
        self.source()
        draft = dict(self.new, draft=True)
        release = candidates[0] if candidates else self.api(
            "releases", "POST", dict(draft, target_commitish=self.sha, make_latest="false"))
        before = metadata(release)
        old_tag = before["tag_name"]
        self.release_id = release["id"]
        require(type(self.release_id) is int and self.release_id > 0 and before["prerelease"]
                and TAG.fullmatch(old_tag) and MARKER in (before["body"] or "")
                and publisher(release.get("author")), "Unowned Nightly")
        if before["draft"]:
            require(release.get("target_commitish") == old_tag.removeprefix("nightly-")
                    and before == generated(release["target_commitish"], draft=True), "Unrelated draft")

        rows = self.snapshot(before, {})
        listed = assets(release)
        for name in set(names + filenames(old_tag)) & (rows.keys() | listed.keys()):
            require(name in rows and name in listed and identity(rows[name]) == identity(listed[name]),
                    "Asset changed during discovery")
        if before["draft"] and old_tag != self.tag:
            self.advance_draft(before, rows, draft)
            before, old_tag, rows = draft, self.tag, {}
        if old_tag == self.tag and not before["draft"]:
            # A rebuilt ZIP need not be byte-identical. Never overwrite an existing publication.
            live = {name: fingerprint(rows[name]) for name in names}
            require(all(re.fullmatch("sha256:[0-9a-f]{64}", item[2] or "") for item in live.values()),
                    "Missing published digest")
            self.verify(before, live, names)
            return

        # SHA-qualified names can coexist on the same release. The existing updater
        # selects by tag. Never rename or delete any current name while staging.
        previous = {}
        if not before["draft"]:
            previous = {n: fingerprint(rows[n]) for n in filenames(old_tag) if n in rows}

        # A previous process may have died after GitHub reserved a name.
        # Never replace existing bytes, a live name or another uploader's row.
        orphans = {}
        for name in names:
            if name not in rows:
                continue
            if starter(rows[name]):
                orphans[name] = identity(rows[name])
            else:
                require(publisher(rows[name].get("uploader"))
                        and fingerprint(rows[name])[1:3] == local[name], "Conflicting staged asset")
        self.retire(before, previous | orphans, orphans)
        initial_ids = {row["id"] for row in rows.values()}
        staged, attempted = {}, {}
        switching = False
        try:
            for name in names:
                if name in rows and name not in orphans:
                    staged[name] = fingerprint(rows[name])
                    continue
                try:
                    item = self.upload(name)
                except Exception:
                    # No receipt. A mismatching 201 below is not a missing
                    # receipt and must never claim a different starter ID.
                    attempted[name] = None
                    raise
                require(item["name"] == name and item["id"] not in initial_ids
                        and publisher(item.get("uploader")), "Unrecognized upload receipt")
                attempted[name] = identity(item)
                require(fingerprint(item)[1:3] == local[name], f"Unexpected staged bytes: {name}")
                staged[name] = attempted[name]
            identities = previous | staged
            self.verify(before, identities, names)
            self.source()
            self.snapshot(before, identities)
            switching = True
            self.patch(dict(self.new, target_commitish=self.sha))
            self.verify(self.new, identities, names)
        except Conflict:
            raise
        except Exception:
            # A timed-out PATCH may have committed. Use the numeric release and
            # intact *old* assets for recovery, independent of the broken new URL,
            # tag lookup or digest. Never overwrite an intervening edit.
            if switching and metadata(retry(lambda: self.api(f"releases/{self.release_id}"))) != before:
                retry(lambda: self.snapshot(self.new, previous, check_tag=False))
                if not before["draft"]:
                    self.tag_ref(old_tag)
                self.patch(before)
            restored = self.verify(before, previous, previous)
            owned = {}
            for name, receipt in attempted.items():
                item = restored.get(name)
                if item and item["id"] not in initial_ids and (
                        (receipt is None and starter(item)) or receipt == identity(item)):
                    owned[name] = identity(item)
            self.retire(before, previous | owned, owned)
            raise

        # Commit point. A cleanup failure must never retag a partially retired
        # generation; only touch the specific old IDs we captured before staging.
        if not before["draft"]:
            obsolete = [n for n in previous if publisher(rows[n].get("uploader"))]
            self.retire(self.new, identities, obsolete)
            self.snapshot(self.new, staged)
            self.tag_ref(old_tag)
            self.api(f"git/refs/tags/{old_tag}", "DELETE")


if __name__ == "__main__":
    Nightly(os.environ["GITHUB_REPOSITORY"], os.environ["GITHUB_SHA"],
            Path("nightly-release")).publish(os.environ["IPA_SHA256"])
