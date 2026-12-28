#!/usr/bin/env python3
"""Offline tests for release preparation and publication (no GitHub writes)."""
import importlib.util
import json
from pathlib import Path
import tempfile
import sys
import unittest

sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location(
    "release_metadata", Path(__file__).resolve().parents[1] / "tools/release-metadata.py")
release = importlib.util.module_from_spec(spec)
spec.loader.exec_module(release)

REPO = "username227/LHDC4Lineage"
BASE = {
    release.PROP: "id=lhdc_quality_800\nversion=0.5.2\nversionCode=18\n",
    release.MANIFEST: '<manifest xmlns:android="http://schemas.android.com/apk/res/android" '
                      'android:versionName="0.5.2" android:versionCode="12" />\n',
    release.INSTALL: "ui_print '- Installing LHDC4Lineage v0.5.2'\nkeep me\n",
    release.README: "LHDC4Lineage 0.5.2 — guarded LHDCv5 patcher\nhistorical 0.5.2\n",
    release.CHANGELOG: "# Changelog\n\n## v0.5.2\n- Previous release.\n",
    release.FEED: json.dumps({
        "version": "0.5.2",
        "versionCode": 18,
        "zipUrl": f"https://github.com/{REPO}/releases/download/v0.5.2/LHDC4Lineage-Magisk-v0.5.2.zip",
        "changelog": f"https://raw.githubusercontent.com/{REPO}/main/CHANGELOG.md",
    }) + "\n",
    "README.md": "Since version 0.5.2...",
    "docs/history.md": "Historical 0.5.2",
}


def published(version="0.5.3"):
    filename = f"LHDC4Lineage-Magisk-v{version}.zip"
    return {
        "tag_name": f"v{version}", "draft": False, "prerelease": False,
        "published_at": "2026-01-01T00:00:00Z",
        "assets": [{
            "name": filename, "size": 10, "state": "uploaded",
            "browser_download_url": f"https://github.com/{REPO}/releases/download/v{version}/{filename}",
        }],
    }


class ReleaseMetadataTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        for name, contents in BASE.items():
            path = self.root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(contents, encoding="utf-8")

    def read(self, name):
        return (self.root / name).read_text(encoding="utf-8")

    def snapshot(self):
        return {name: self.read(name) for name in BASE}

    def assert_rejected_unchanged(self, func, *args):
        before = self.snapshot()
        with self.assertRaises(ValueError):
            func(*args)
        self.assertEqual(self.snapshot(), before)

    def prepare(self):
        release.prepare(self.root, "0.5.3", r"- Fixed a bug.\n* Improved stability." + "\nThird bullet.")

    def test_prepare_only_changes_expected_files(self):
        self.prepare()
        self.assertEqual(release.metadata(self.read), ("0.5.3", 19, 13))
        changed = {name for name, text in self.snapshot().items() if text != BASE[name]}
        self.assertEqual(changed, {release.PROP, release.MANIFEST, release.INSTALL,
                                   release.README, release.CHANGELOG})
        self.assertIn("## v0.5.3\n- Fixed a bug.\n- Improved stability.\n- Third bullet.\n\n"
                      "## v0.5.2\n- Previous release.", self.read(release.CHANGELOG))
        self.assertIn("historical 0.5.2", self.read(release.README))

    def test_invalid_new_versions(self):
        for version in ("0.5.2", "0.5.1", "0.05.3", "v0.5.3", "0.5.3-rc1",
                        "0.5.3\n", "0.5.3; touch BAD", ""):
            with self.subTest(version=version):
                self.assert_rejected_unchanged(release.prepare, self.root, version, "Note")

    def test_missing_notes(self):
        self.assert_rejected_unchanged(release.prepare, self.root, "0.5.3", "  \n ")

    def test_unpublished_source(self):
        self.prepare()
        self.assert_rejected_unchanged(release.prepare, self.root, "0.5.4", "Note")

    def test_metadata_mismatch(self):
        for name, invalid in (
            (release.PROP, BASE[release.PROP] + "versionCode=18\n"),
            (release.MANIFEST, BASE[release.MANIFEST].replace("0.5.2", "0.5.1")),
            (release.INSTALL, "ui_print 'wrong'\n"),
            (release.README, "Wrong header\n"),
            (release.CHANGELOG, "# Changelog\n\n## v0.5.1\n"),
        ):
            with self.subTest(name=name):
                path = self.root / name
                path.write_text(invalid, encoding="utf-8")
                self.assert_rejected_unchanged(release.prepare, self.root, "0.5.3", "Note")
                path.write_text(BASE[name], encoding="utf-8")

    def test_publish_uses_tagged_version_and_code(self):
        self.prepare()
        tagged = self.snapshot()
        before = self.snapshot()
        release.publish(self.root, published(), REPO, tagged.__getitem__)
        changed = {name for name, text in self.snapshot().items() if text != before[name]}
        self.assertEqual(changed, {release.FEED})
        feed = json.loads(self.read(release.FEED))
        self.assertEqual(feed["version"], "0.5.3")
        self.assertEqual(feed["versionCode"], 19)
        self.assertEqual(feed["zipUrl"], published()["assets"][0]["browser_download_url"])
        self.assertEqual(feed["changelog"], json.loads(BASE[release.FEED])["changelog"])
        before = self.snapshot()
        release.publish(self.root, published(), REPO, tagged.__getitem__)
        self.assertEqual(self.snapshot(), before)
        self.assert_rejected_unchanged(release.publish, self.root, published("0.5.2"),
                                       REPO, BASE.__getitem__)

    def test_publish_rejects_bad_release_or_asset(self):
        self.prepare()
        tagged = self.snapshot()
        for bad in (
            {"draft": True}, {"prerelease": True}, {"published_at": None},
            {"tag_name": "v0.5.4"}, {"tag_name": "v0.5.3-rc1"}, {"assets": []},
            {"assets": [published()["assets"][0]] * 2},
        ):
            with self.subTest(bad=bad):
                self.assert_rejected_unchanged(release.publish, self.root, published() | bad,
                                               REPO, tagged.__getitem__)
        for bad in ({"state": "new"}, {"size": 0}, {"browser_download_url": "https://example.com"},
                    {"name": "LHDC4Lineage-Magisk-v0.5.2.zip"}):
            with self.subTest(bad=bad):
                item = published()
                item["assets"][0].update(bad)
                self.assert_rejected_unchanged(release.publish, self.root, item, REPO, tagged.__getitem__)

    def test_publish_rejects_reused_code(self):
        self.prepare()
        tagged = self.snapshot()
        tagged[release.PROP] = tagged[release.PROP].replace("versionCode=19", "versionCode=18")
        self.assert_rejected_unchanged(release.publish, self.root, published(), REPO, tagged.__getitem__)

    def test_current_release_is_noop(self):
        before = self.snapshot()
        release.publish(self.root, published("0.5.2"), REPO, BASE.__getitem__)
        self.assertEqual(self.snapshot(), before)


if __name__ == "__main__":
    unittest.main()
