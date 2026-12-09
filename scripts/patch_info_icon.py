#!/usr/bin/env python3
"""Ensure the app has a primary home-screen icon.

The xcodebuild-generated Info.plist only carries CFBundleAlternateIcons, so iOS
finds no primary icon and shows a blank/placeholder tile. Mirror the Linux
build: add CFBundleIcons.CFBundlePrimaryIcon pointing at the AppIcon set that is
compiled into Assets.car.
"""
import plistlib
import sys


def main(path: str) -> int:
    with open(path, "rb") as fh:
        pl = plistlib.load(fh)
    icons = pl.setdefault("CFBundleIcons", {})
    icons["CFBundlePrimaryIcon"] = {
        "CFBundleIconFiles": ["AppIcon60x60"],
        "CFBundleIconName": "AppIcon",
    }
    with open(path, "wb") as fh:
        plistlib.dump(pl, fh)
    print("patch_info_icon: CFBundlePrimaryIcon set on", path)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
