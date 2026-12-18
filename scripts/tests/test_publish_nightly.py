"""Offline publication contract: real transaction, fake GitHub and public downloads."""

from copy import deepcopy
import hashlib
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import publish_nightly as pn  # noqa: E402

OLD = "nightly-" + "a" * 40
NEW = "nightly-" + "b" * 40
NAMES = pn.filenames(NEW)
BOT = dict(id=41898282, login="github-actions[bot]", type="Bot")
HUMAN = dict(id=77, login="maintainer", type="User")


def starter(name, asset_id):
    return dict(name=name, id=asset_id, size=0, state="starter", digest=None, uploader=BOT)


def row(name, asset_id, contents):
    return dict(name=name, id=asset_id, size=len(contents), state="uploaded", uploader=BOT,
                digest="sha256:" + hashlib.sha256(contents).hexdigest())


class FakeGitHub(pn.Nightly):
    def __init__(self, folder, sha=NEW[8:]):
        super().__init__("owner/bus", sha, folder)
        self.release = dict(id=42, tag_name=OLD, name="Nightly aaaaaaa", author=BOT,
                            body=f"{pn.MARKER}\n\nNightly build for commit `{OLD[8:]}`.",
                            prerelease=True, draft=False, target_commitish=OLD[8:],
                            assets=[row(n, i, b"original") for i, n in enumerate(
                                pn.filenames(OLD)[:-1], 1)])
        self.tags = {OLD: OLD[8:]}
        self.main = self.sha
        self.calls = []
        self.fault = None
        self.expired = 0
        self.reads = 0

    def url(self, name):
        return f"https://github.com/{self.repo}/releases/download/{self.release['tag_name']}/{name}"

    def listing(self):
        data = deepcopy(self.release)
        for asset in data["assets"]:
            asset["browser_download_url"] = self.url(asset["name"])
            if (self.fault == "bad_url" and data["tag_name"] == NEW
                    and asset["name"] == NAMES[-1]):
                asset["browser_download_url"] = "https://unexpected.invalid/asset"
        if data["tag_name"] == NEW and self.fault == "missing_ipa":
            data["assets"] = [a for a in data["assets"] if a["name"] != NAMES[-1]]
        if data["tag_name"] == NEW and self.fault == "drift":
            data["assets"][-1]["digest"] = "sha256:" + "f" * 64
        return data

    def api(self, path, method="GET", payload=None, pages=False):
        if method == "GET":
            if path == "git/ref/heads/main":
                if self.fault == "private_note" and self.calls.count("upload") == 6:
                    self.release["assets"].append(dict(row("notes", 800, b"private"), uploader=HUMAN))
                return {"object": {"sha": self.main}}
            if path == f"git/matching-refs/tags/{self.tag}":
                return [{"ref": "refs/tags/" + tag, "object": {"type": "commit", "sha": sha}}
                        for tag, sha in self.tags.items() if tag == self.tag]
            if path == "git/ref/tags/" + NEW and self.fault == "missing_ref":
                raise RuntimeError("New git ref 404")
            if path == "releases/tags/" + NEW and self.fault == "missing_tag":
                raise RuntimeError("New release 404")
            if path.startswith("git/ref/tags/"):
                return {"object": {"type": "commit", "sha": self.tags[path.split("/")[-1]]}}
            if path == "releases?per_page=100" and pages:
                return [[self.listing()]] if self.release else [[]]
            if path == "releases/42":
                self.reads += 1
                data = self.listing()
                if self.fault == "draft_target_change":
                    data["target_commitish"] = OLD[8:]
                if self.fault == "draft_wrong_id":
                    data["id"] = 43
                if self.fault == "wrong_owner" and self.reads >= 2:
                    data["assets"][-1]["uploader"] = HUMAN
                if self.fault == "replaced" and self.reads >= 2:
                    data["assets"][-1]["id"] = 501
                return data
            if path == "releases/tags/" + self.release["tag_name"] and not self.release["draft"]:
                return {"id": 71 if self.fault == "wrong_id" and path.endswith(NEW) else 42}
        if method == "POST" and path == "releases" and payload["draft"]:
            self.calls.append("create")
            self.release = dict(payload, id=42, author=BOT, assets=[])
            return self.listing()
        if method == "PATCH" and path == "releases/42":
            tag = payload["tag_name"]
            change = "publish" if tag == self.tag and not payload["draft"] else "restore"
            if payload["draft"] and "target_commitish" in payload:
                change = "retarget"
            self.calls.append(change)
            if change == "restore" and "target_commitish" in payload:
                raise AssertionError("Do not recreate the old Git ref")
            if self.fault == "restore_unavailable" and change == "restore":
                raise RuntimeError("Rollback unavailable")
            if self.fault == "before_switch":
                raise RuntimeError("PATCH refused")
            self.release.update(payload)
            if not payload["draft"]:
                self.tags.setdefault(tag, tag[8:])
            if self.fault == "lost_response" and change == "publish":
                raise RuntimeError("PATCH response lost")
            return self.listing()
        if method == "DELETE" and path.startswith("releases/assets/"):
            asset_id = int(path.split("/")[-1])
            self.calls.append(f"delete:{asset_id}")
            if self.fault == "cleanup":
                raise RuntimeError("Cleanup interrupted")
            self.release["assets"] = [a for a in self.release["assets"] if a["id"] != asset_id]
            return
        if method == "DELETE" and path == "git/refs/tags/" + OLD:
            self.calls.append("retire_tag")
            del self.tags[OLD]
            return
        raise AssertionError((method, path))

    def upload(self, name):
        if name in pn.assets(self.release):
            raise AssertionError("No clobbering")
        if name == NAMES[-1] and self.fault == "partial_upload":
            raise RuntimeError("Interrupted upload")
        self.calls.append("upload")
        item = row(name, 100 + pn.filenames(self.tag).index(name), (self.directory / name).read_bytes())
        if self.fault == "digest" and name.endswith(".ipa"):
            item["digest"] = "sha256:" + "0" * 64
        if name.endswith(".ipa"):
            if self.fault == "advance":
                self.main = "c" * 40
            if self.fault == "starter":
                self.release["assets"].append(starter(name, item["id"]))
                raise RuntimeError("Upload returned HTTP 502")
            if self.fault == "wrong_receipt":
                self.release["assets"].append(starter(name, 815))
                return dict(item, id=1)
            if self.fault == "missing_digest":
                item["digest"] = None
            if self.fault in ("receipt_changed", "receipt_reused"):
                item["digest"] = "malformed"
                self.release["assets"].append(dict(item, id=905) if self.fault == "receipt_reused"
                                              else dict(item, uploader=HUMAN))
                return item
        self.release["assets"].append(item)
        return item

    def head(self, url):
        if self.release["draft"] or url not in {self.url(n) for n in pn.assets(self.release)}:
            raise AssertionError("Not a canonical public URL")
        name = url.split("/")[-1]
        if self.release["tag_name"] == self.tag:
            self.calls.append("live:" + name)
            if name == NAMES[-1] and (self.fault in ("missing", "concurrent", "restore_unavailable") or self.expired):
                if self.fault == "concurrent":
                    self.release["body"] = "Someone else edited this"
                self.expired = max(0, self.expired - 1)
                raise RuntimeError("Not propagated")
        elif name in NAMES:
            self.calls.append("staged")
            if self.fault == "staged":
                raise RuntimeError("Staged file unavailable")
        else:
            self.calls.append("original")


class PublicationTest(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        folder = Path(scratch.name)
        for name in NAMES:
            (folder / name).write_bytes(name.encode())
        self.ipa_hash = pn.digest(folder / NAMES[-1]).split(":")[1]
        self.gh = FakeGitHub(folder)
        self.old = deepcopy(self.gh.release)
        for target, value in ((pn, {"head": self.gh.head}), (pn.time, {"sleep": lambda _: None})):
            mock = patch.multiple(target, **value)
            mock.start()
            self.addCleanup(mock.stop)

    def publish(self):
        self.gh.publish(self.ipa_hash)

    def assert_original(self):
        self.assertEqual(pn.metadata(self.gh.release), pn.metadata(self.old))
        self.assertEqual(self.gh.tags[OLD], OLD[8:])
        for original in self.old["assets"]:
            self.assertIn(original, self.gh.release["assets"])

    def test_retire_only_after_all_public_checks_and_retry(self):
        self.gh.expired = 1
        self.publish()
        calls = self.gh.calls
        self.assertEqual(calls[:13], ["upload"] * 6 + ["staged"] * 6 + ["publish"])
        self.assertEqual(calls[13:20], ["live:" + n for n in NAMES + [NAMES[-1]]])
        self.assertEqual(calls[20:], [f"delete:{i}" for i in range(1, 6)] + ["retire_tag"])
        self.assertEqual(set(pn.assets(self.gh.release)), set(NAMES))

    def test_initial_draft_no_public_checks_until_published(self):
        self.gh.release = None
        self.publish()
        self.assertEqual(self.gh.calls[:8], ["create"] + ["upload"] * 6 + ["publish"])
        self.assertFalse(self.gh.release["draft"])

    def test_resumes_own_partial_draft_without_clobber(self):
        self.gh.release = dict(self.gh.new, draft=True, target_commitish=self.gh.sha, id=42, author=BOT, assets=[])
        self.gh.upload(NAMES[0])
        self.publish()
        self.assertEqual(self.gh.calls.count("upload"), 6)
        self.assertNotIn("create", self.gh.calls)

    def test_same_sha_read_only_even_for_non_reproducible_archive(self):
        self.publish()
        self.gh.calls.clear()
        (self.gh.directory / NAMES[0]).write_bytes(b"another build")
        self.publish()
        self.assertEqual(self.gh.calls, ["live:" + n for n in NAMES])

    def test_wrong_ipa_sha_never_contacts_github(self):
        with patch.object(self.gh, "api", side_effect=AssertionError("unexpected request")):
            with self.assertRaisesRegex(RuntimeError, "checksum"):
                self.gh.publish("0" * 64)

    def test_bad_upload_or_staged_download_never_switches(self):
        for fault in ("digest", "staged", "partial_upload"):
            with self.subTest(fault=fault):
                self.gh.release = deepcopy(self.old)
                self.gh.fault = fault
                with self.assertRaises(RuntimeError):
                    self.publish()
                self.assert_original()
                self.assertNotIn("publish", self.gh.calls)
                if fault != "digest":
                    self.assertEqual(self.gh.release["assets"], self.old["assets"])

    def test_failed_switch_or_propagation_recovers_previous_five(self):
        for fault in ("missing", "bad_url", "lost_response", "before_switch",
                      "missing_tag", "missing_ref", "missing_ipa", "drift"):
            with self.subTest(fault=fault):
                self.gh.calls.clear()
                self.gh.fault = fault
                with self.assertRaises(RuntimeError):
                    self.publish()
                self.assert_original()
                self.assertEqual(self.gh.release["assets"], self.old["assets"])
                self.assertEqual(self.gh.calls.count("original"), 5)
                if fault == "missing":
                    self.assertEqual(self.gh.calls.count("live:" + NAMES[-1]), 3)

    def test_ambiguous_new_identity_or_external_edit_never_deletes(self):
        for fault in ("wrong_id", "concurrent"):
            with self.subTest(fault=fault):
                self.gh.release = deepcopy(self.old)
                self.gh.fault = fault
                with self.assertRaises(RuntimeError):
                    self.publish()
                self.assertNotIn("restore", self.gh.calls)
                self.assertFalse(any(c.startswith("delete:") for c in self.gh.calls))
                self.assertEqual(len(self.gh.release["assets"]), 11)
                self.assertIn(OLD, self.gh.tags)

    def test_rollback_unavailable_retains_both_generations(self):
        self.gh.fault = "restore_unavailable"
        with self.assertRaisesRegex(RuntimeError, "Rollback unavailable"):
            self.publish()
        self.assertEqual(len(self.gh.release["assets"]), 11)
        self.assertIn(OLD, self.gh.tags)
        self.assertFalse(any(c.startswith("delete:") for c in self.gh.calls))

    def test_previous_six_and_unrelated_asset_are_preserved_on_failure(self):
        extra = [row(pn.filenames(OLD)[-1], 6, b"old ipa"), row("other", 7, b"unrelated")]
        self.gh.release["assets"].extend(extra)
        self.old = deepcopy(self.gh.release)
        self.gh.fault = "missing"
        with self.assertRaises(RuntimeError):
            self.publish()
        self.assert_original()
        self.assertEqual(self.gh.calls.count("original"), 6)
        self.gh.fault = None
        self.publish()
        self.assertEqual(set(pn.assets(self.gh.release)), set(NAMES) | {"other"})

    def test_unrelated_draft_fails_before_upload(self):
        self.gh.release.update(draft=True, name="Private draft")
        with self.assertRaisesRegex(RuntimeError, "Unrelated draft"):
            self.publish()
        self.assertEqual(self.gh.calls, [])

    def test_failed_first_publication_returns_to_draft(self):
        self.gh.release = None
        self.gh.fault = "missing"
        with self.assertRaises(RuntimeError):
            self.publish()
        self.assertTrue(self.gh.release["draft"])

    def test_stale_main_or_moved_tag_fails_before_upload(self):
        for attr in ("main", NEW, OLD):
            with self.subTest(ref=attr):
                self.gh.main = "c" * 40 if attr == "main" else self.gh.sha
                self.gh.tags = {OLD: OLD[8:], attr: "c" * 40}
                with self.assertRaises(RuntimeError):
                    self.publish()
                self.assertEqual(self.gh.calls, [])

    def test_abandoned_first_draft_is_reused_for_next_main(self):
        self.gh.release = None
        self.gh.fault = "advance"
        with self.assertRaisesRegex(RuntimeError, "Stale main"):
            self.publish()
        self.assertTrue(self.gh.release["draft"])
        self.assertEqual(self.gh.release["assets"], [])
        # Follow the old first run with a real, different six-file generation.
        old_draft = self.gh.release
        folder = self.gh.directory / "next"
        folder.mkdir()
        for name in pn.filenames("nightly-" + self.gh.main):
            (folder / name).write_bytes(name.encode())
        next_run = FakeGitHub(folder, self.gh.main)
        next_run.release = old_draft
        with patch.object(pn, "head", next_run.head):
            next_run.publish(pn.digest(folder / pn.filenames(next_run.tag)[-1]).split(":")[1])
        self.assertEqual(next_run.release["id"], 42)
        self.assertEqual(next_run.release["tag_name"], next_run.tag)
        self.assertFalse(next_run.release["draft"])
        self.assertEqual(next_run.calls.count("retarget"), 1)
        self.assertEqual(len([c for c in next_run.calls if c.startswith("live:")]), 6)

    def test_failed_upload_then_same_commit_rerun(self):
        for fault in ("starter", "digest", "missing_digest"):
            with self.subTest(fault=fault):
                self.gh.calls.clear()
                self.gh.release = deepcopy(self.old)
                self.gh.tags = {OLD: OLD[8:]}
                self.gh.fault = fault
                with self.assertRaises(RuntimeError):
                    self.publish()
                self.assert_original()
                self.assertEqual(self.gh.release["assets"], self.old["assets"])
                self.gh.fault = None
                self.publish()
                self.assertEqual(set(pn.assets(self.gh.release)), set(NAMES))
                self.assertEqual(self.gh.release["tag_name"], NEW)

    def test_interrupted_starter_reconciled_before_retry(self):
        self.gh.release["assets"].append(starter(NAMES[-1], 900))
        self.publish()
        self.assertEqual(self.gh.calls[0], "delete:900")
        self.assertEqual(set(pn.assets(self.gh.release)), set(NAMES))

    def test_missing_old_installer_still_requires_six_new_downloads(self):
        self.gh.release["assets"].pop(1)
        self.publish()
        self.assertEqual(len([c for c in self.gh.calls if c.startswith("live:")]), 6)
        self.assertNotIn("delete:2", self.gh.calls)
        self.assertEqual(set(pn.assets(self.gh.release)), set(NAMES))

    def test_missing_old_installer_rollback_preserves_remaining_originals(self):
        self.gh.release["assets"].pop(0)
        self.old = deepcopy(self.gh.release)
        self.gh.fault = "missing"
        with self.assertRaises(RuntimeError):
            self.publish()
        self.assert_original()
        self.assertEqual(self.gh.calls.count("original"), 4)

    def test_never_claims_an_unowned_draft_or_foreign_draft_attachment(self):
        for fault in ("wrong_author", "foreign_extra", "target_change", "wrong_id", "bad_title"):
            with self.subTest(fault=fault):
                self.gh.calls.clear()
                self.gh.release = dict(self.gh.new, draft=True, target_commitish=self.gh.sha,
                                       id=42, author=BOT, assets=[])
                if fault == "wrong_author":
                    self.gh.release["author"] = HUMAN
                elif fault == "foreign_extra":
                    self.gh.release["assets"].append(dict(row("notes", 500, b"text"), uploader=HUMAN))
                elif fault == "bad_title":
                    self.gh.release["name"] = "Manually staged"
                self.gh.fault = "draft_" + fault
                with self.assertRaises(RuntimeError):
                    self.publish()
                self.assertEqual(self.gh.calls, [])

    def test_unowned_or_changed_starter_is_never_deleted(self):
        for fault in ("human", "wrong_owner", "replaced", "nonempty", "other_digest"):
            with self.subTest(fault=fault):
                self.gh.release = deepcopy(self.old)
                self.gh.calls.clear()
                asset = starter(NAMES[0], 500)
                if fault == "human":
                    asset["uploader"] = HUMAN
                elif fault == "nonempty":
                    asset["size"] = 12
                elif fault == "other_digest":
                    asset["digest"] = "sha256:" + "c" * 64
                self.gh.release["assets"].append(asset)
                self.gh.fault = fault
                self.gh.reads = 0
                with self.assertRaises(RuntimeError):
                    self.publish()
                self.assertNotIn("delete:500", self.gh.calls)
                self.assertNotIn("publish", self.gh.calls)
                self.assert_original()

    def test_no_removal_of_existing_conflicting_bytes_or_user_upload(self):
        for item in (row(NAMES[0], 501, b"different"),
                     dict(row(NAMES[0], 502, NAMES[0].encode()), uploader=HUMAN)):
            with self.subTest(asset=item["id"]):
                self.gh.release = deepcopy(self.old)
                self.gh.release["assets"].append(item)
                self.gh.calls.clear()
                with self.assertRaises(RuntimeError):
                    self.publish()
                self.assertEqual(self.gh.calls, [])
                self.assertIn(item, self.gh.release["assets"])

    def test_malformed_receipt_does_not_own_replaced_or_foreign_id(self):
        for fault in ("receipt_reused", "receipt_changed"):
            with self.subTest(fault=fault):
                self.gh.release = deepcopy(self.old)
                self.gh.calls.clear()
                self.gh.fault = fault
                with self.assertRaises(RuntimeError):
                    self.publish()
                self.assertNotIn("delete:105", self.gh.calls)
                self.assertNotIn("delete:905", self.gh.calls)
                self.assert_original()

    def test_bad_upload_receipt_does_not_claim_a_different_starter(self):
        self.gh.fault = "wrong_receipt"
        with self.assertRaises(RuntimeError):
            self.publish()
        self.assert_original()
        self.assertNotIn("delete:815", self.gh.calls)
        self.assertIn(starter(NAMES[-1], 815), self.gh.release["assets"])

    def test_late_private_attachment_cannot_go_public(self):
        self.gh.release = None
        self.gh.fault = "private_note"
        with self.assertRaises(RuntimeError):
            self.publish()
        self.assertTrue(self.gh.release["draft"])
        self.assertIn("notes", pn.assets(self.gh.release))
        self.assertNotIn("publish", self.gh.calls)

    def test_stale_draft_interrupted_mid_upload_only_clears_its_own_ids(self):
        self.gh.release["draft"] = True
        self.gh.release["assets"] = [self.gh.release["assets"][0], starter(pn.filenames(OLD)[1], 701)]
        self.publish()
        self.assertEqual(self.gh.calls[:3], ["delete:1", "delete:701", "retarget"])
        self.assertEqual(set(pn.assets(self.gh.release)), set(NAMES))

    def test_old_user_asset_with_a_canonical_name_is_not_retired(self):
        self.gh.release["assets"][0]["uploader"] = HUMAN
        self.publish()
        self.assertNotIn("delete:1", self.gh.calls)
        self.assertIn(pn.filenames(OLD)[0], pn.assets(self.gh.release))

    def test_cleanup_failure_does_not_revert_committed_publication(self):
        self.gh.fault = "cleanup"
        with self.assertRaisesRegex(RuntimeError, "Cleanup"):
            self.publish()
        self.assertEqual(self.gh.release["tag_name"], NEW)
        self.assertNotIn("restore", self.gh.calls)
        self.assertTrue(set(NAMES) <= set(pn.assets(self.gh.release)))


if __name__ == "__main__":
    unittest.main()
