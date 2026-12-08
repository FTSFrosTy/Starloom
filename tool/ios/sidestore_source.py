#!/usr/bin/env python3
"""Writes the SideStore / AltStore source for the iPhone app.

A "source" is a small JSON file that SideStore (and AltStore) read to see
which apps you can install from it and which version is newest. SideStore on
the phone checks it, and when the version here is newer than the one you
have, it offers an Update button. Nothing else is in it: the app's name,
icon, version and the GitHub download link of the .ipa.

SideStore checks the downloaded .ipa against this file (bundle ID, version,
build number and size), so everything is read from the real .ipa.

Usage: sidestore_source.py <ipa> <build N> <out.json> [notes.txt]
"""
import datetime
import hashlib
import json
import os
import plistlib
import re
import sys
import zipfile

REPO = "FTSFrosTy/Starloom"
LATEST = f"https://github.com/{REPO}/releases/latest/download"
SOURCE_URL = f"{LATEST}/starloom-source.json"
IPA_URL = f"{LATEST}/Starloom-SideStore.ipa"
ICON_URL = f"https://raw.githubusercontent.com/{REPO}/main/tool/icon/icon-1024.png"
PRIVACY = re.compile(r"^NS\w*UsageDescription$")


def app_plists(zf):
    """Info.plist of the app and of each of its extensions (PlugIns)."""
    main, exts = None, []
    for name in zf.namelist():
        if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", name):
            main = plistlib.loads(zf.read(name))
        elif re.fullmatch(r"Payload/[^/]+\.app/PlugIns/[^/]+\.appex/Info\.plist", name):
            exts.append(plistlib.loads(zf.read(name)))
    if main is None:
        raise SystemExit("No Payload/*.app/Info.plist in the .ipa")
    return main, exts


def build_source(ipa_path, build, notes=""):
    with zipfile.ZipFile(ipa_path) as zf:
        if any(n.startswith("Payload/") and "/Watch/" in n for n in zf.namelist()):
            raise SystemExit("The SideStore .ipa must not contain the Watch app")
        info, exts = app_plists(zf)
    data = open(ipa_path, "rb").read()
    privacy = {}
    for p in [info] + exts:
        for k, v in p.items():
            if PRIVACY.match(k):
                privacy.setdefault(k, str(v))
    version = str(info["CFBundleShortVersionString"])
    build_version = str(info["CFBundleVersion"])
    if build_version != str(build):
        raise SystemExit(f"The .ipa says build {build_version}, expected {build}")
    today = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    return {
        "name": "Starloom",
        "subtitle": "Starloom's own builds from GitHub",
        "description": f"Official Starloom builds, straight from github.com/{REPO}.",
        "iconURL": ICON_URL,
        "website": f"https://github.com/{REPO}",
        "tintColor": "#E9B44C",
        "apps": [
            {
                "name": "Starloom",
                "bundleIdentifier": info["CFBundleIdentifier"],
                "developerName": "FTSFrosTy",
                "subtitle": "Your music, in clay and moonlight.",
                "localizedDescription": "A music player for your own songs, with lyrics, EQ, "
                "listening parties and PC sync.",
                "iconURL": ICON_URL,
                "tintColor": "#E9B44C",
                "category": "entertainment",
                "versions": [
                    {
                        "version": version,
                        "buildVersion": build_version,
                        "marketingVersion": version,
                        "date": today,
                        "size": len(data),
                        "sha256": hashlib.sha256(data).hexdigest(),
                        "downloadURL": IPA_URL,
                        "minOSVersion": str(info.get("MinimumOSVersion", "15.0")),
                        "localizedDescription": notes.strip() or f"Build {build}",
                    }
                ],
                # Starloom is built unsigned, so it asks for no special
                # entitlements; these are the permission prompts it can show.
                "appPermissions": {"entitlements": [], "privacy": privacy},
            }
        ],
        "news": [],
    }


def main(argv):
    if len(argv) not in (4, 5):
        raise SystemExit(__doc__)
    ipa, build, out = argv[1], int(argv[2]), argv[3]
    notes = open(argv[4], encoding="utf-8").read() if len(argv) == 5 and os.path.exists(argv[4]) else ""
    src = build_source(ipa, build, notes)
    with open(out, "w", encoding="utf-8") as f:
        json.dump(src, f, indent=2, ensure_ascii=False)
        f.write("\n")
    v = src["apps"][0]["versions"][0]
    print(f"Source: {src['apps'][0]['bundleIdentifier']} {v['version']} ({v['buildVersion']}), {v['size']} bytes")


if __name__ == "__main__":
    main(sys.argv)
