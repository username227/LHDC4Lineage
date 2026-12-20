#!/usr/bin/env python3
"""Prepare release metadata or reconcile Magisk's feed with a published release."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import xml.etree.ElementTree as ET

PROP = "module/module.prop"
MANIFEST = "source/lsposed-v43/AndroidManifest.xml"
INSTALL = "module/customize.sh"
README = "module/README.txt"
CHANGELOG = "CHANGELOG.md"
FEED = "update.json"
ANDROID = "{http://schemas.android.com/apk/res/android}"
VERSION = r"(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)"
MAX_CODE = 2100000000


def require(condition, message):
    if not condition:
        raise ValueError(message)


def version_tuple(version):
    require(isinstance(version, str) and re.fullmatch(VERSION, version),
            "Expected a stable version of the form X.Y.Z (without v)")
    return tuple(map(int, version.split(".")))


def version_code(value):
    require(re.fullmatch(r"[1-9][0-9]*", str(value)),
            "Invalid versionCode")
    code = int(value)
    require(code <= MAX_CODE, "versionCode exceeds supported range")
    return code


def property_value(text, key):
    values = re.findall(rf"^{key}=(.*)$", text, re.MULTILINE)
    require(len(values) == 1, f"Expected exactly one {key} in module.prop")
    return values[0]


def metadata(read):
    prop = read(PROP)
    version = property_value(prop, "version")
    version_tuple(version)
    magisk_code = version_code(property_value(prop, "versionCode"))
    manifest = ET.fromstring(read(MANIFEST))
    require(manifest.tag == "manifest", "Invalid Android manifest")
    require(manifest.get(ANDROID + "versionName") == version,
            "APK and Magisk versions do not match")
    apk_code = version_code(manifest.get(ANDROID + "versionCode"))
    require(read(INSTALL).splitlines()[0] == f"ui_print '- Installing LHDC4Lineage v{version}'",
            "Installer version does not match")
    require(read(README).splitlines()[0] == f"LHDC4Lineage {version} — guarded LHDCv5 patcher",
            "Module README version does not match")
    changelog = read(CHANGELOG)
    require(changelog.startswith(f"# Changelog\n\n## v{version}\n"),
            "Latest changelog entry does not match")
    require(changelog.splitlines().count(f"## v{version}") == 1,
            "Duplicate changelog entry")
    return version, magisk_code, apk_code


def replace_once(text, old, new):
    require(text.count(old) == 1, f"Expected exactly one occurrence of {old!r}")
    return text.replace(old, new, 1)


def read_file(root, name):
    return (root / name).read_text(encoding="utf-8")


def feed_metadata(read):
    feed = json.loads(read(FEED))
    version = feed["version"]
    version_tuple(version)
    require(type(feed["versionCode"]) is int, "Feed versionCode must be an integer")
    return version, version_code(feed["versionCode"])


def prepare(root, new, notes):
    read = lambda name: read_file(root, name)
    old, magisk, apk = metadata(read)
    require(version_tuple(new) > version_tuple(old), "New version must be greater than current version")
    require(feed_metadata(read) == (old, magisk),
            "Publish/synchronize the current release before preparing another")
    version_code(magisk + 1)
    version_code(apk + 1)
    # GitHub's web dispatch input is single-line; also accept real newlines via CLI.
    bullets = []
    for line in notes.replace(r"\n", "\n").splitlines():
        line = line.strip()
        if line.startswith(("- ", "* ")):
            line = line[2:].strip()
        if line:
            bullets.append("- " + line)
    require(bullets, "Provide at least one changelog entry")
    changelog = read(CHANGELOG)
    require(f"## v{new}" not in changelog.splitlines(), "Version already in changelog")
    edits = {
        PROP: replace_once(replace_once(read(PROP), f"version={old}\n", f"version={new}\n"),
                           f"versionCode={magisk}\n", f"versionCode={magisk + 1}\n"),
        MANIFEST: replace_once(replace_once(read(MANIFEST), f'android:versionName="{old}"',
                                           f'android:versionName="{new}"'),
                               f'android:versionCode="{apk}"', f'android:versionCode="{apk + 1}"'),
        INSTALL: replace_once(read(INSTALL), f"ui_print '- Installing LHDC4Lineage v{old}'",
                              f"ui_print '- Installing LHDC4Lineage v{new}'"),
        README: replace_once(read(README), f"LHDC4Lineage {old} — guarded LHDCv5 patcher",
                             f"LHDC4Lineage {new} — guarded LHDCv5 patcher"),
        CHANGELOG: changelog.replace("# Changelog\n\n",
                                    f"# Changelog\n\n## v{new}\n" + "\n".join(bullets) + "\n\n", 1),
    }
    require(metadata(lambda name: edits[name]) == (new, magisk + 1, apk + 1),
            "Prepared metadata failed validation")
    for name, content in edits.items():
        (root / name).write_text(content, encoding="utf-8")
    print(f"Prepared v{new}: Magisk versionCode {magisk + 1}, APK versionCode {apk + 1}")


def release_version(release):
    require(release.get("draft") is False and release.get("prerelease") is False
            and release.get("published_at"), "Release must be published and stable")
    tag = release["tag_name"]
    require(isinstance(tag, str) and tag.startswith("v"), "Expected a vX.Y.Z release tag")
    version = tag[1:]
    version_tuple(version)
    return version


def publish(root, release, repo, tagged_read):
    version = release_version(release)
    tag = release["tag_name"]
    actual, magisk, _ = metadata(tagged_read)
    require(actual == version, "Release tag does not match tagged source version")
    filename = f"LHDC4Lineage-Magisk-{tag}.zip"
    url = f"https://github.com/{repo}/releases/download/{tag}/{filename}"
    assets = [asset for asset in release["assets"] if asset.get("name") == filename]
    require(len(assets) == 1, f"Expected exactly one release asset {filename}")
    asset = assets[0]
    require(asset.get("state") == "uploaded" and type(asset.get("size")) is int
            and asset["size"] > 0 and asset.get("browser_download_url") == url,
            "Magisk asset is not uploaded or its download URL is incorrect")

    old_version, old_code = feed_metadata(lambda name: read_file(root, name))
    if version == old_version:
        require(magisk == old_code, "Published versionCode disagrees with current feed")
    else:
        require(version_tuple(version) > version_tuple(old_version) and magisk > old_code,
                "Refusing to downgrade the update feed or reuse a versionCode")
    feed = {
        "version": version,
        "versionCode": magisk,
        "zipUrl": url,
        "changelog": f"https://raw.githubusercontent.com/{repo}/main/CHANGELOG.md",
    }
    path = root / FEED
    if json.loads(path.read_text(encoding="utf-8")) == feed:
        print(f"Update feed already matches {tag}")
        return
    path.write_text(json.dumps(feed, indent=2) + "\n", encoding="utf-8")
    print(f"Prepared update feed for {tag} (Magisk versionCode {magisk})")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    sub.add_parser("prepare")
    publisher = sub.add_parser("publish")
    publisher.add_argument("release_json", type=Path)
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[1]
    try:
        if args.command == "prepare":
            prepare(root, os.environ["RELEASE_VERSION"], os.environ["RELEASE_NOTES"])
        else:
            release = json.loads(args.release_json.read_text(encoding="utf-8"))
            release_version(release)
            ref = f'refs/tags/{release["tag_name"]}'
            # Only advertise releases of source already merged into main.
            subprocess.run(["git", "merge-base", "--is-ancestor", ref, "HEAD"],
                           cwd=root, check=True)
            def tagged_read(name):
                return subprocess.check_output(["git", "show", f"{ref}:{name}"],
                                               cwd=root, encoding="utf-8")
            publish(root, release, os.environ["GITHUB_REPOSITORY"], tagged_read)
    except (ValueError, KeyError, IndexError, TypeError, OSError, ET.ParseError,
            subprocess.CalledProcessError) as error:
        parser.exit(1, f"Release metadata: {error}\n")


if __name__ == "__main__":
    main()
