"""Writes scripts/installer.DS_Store, which tells Finder how to show the DMG window. Run it only to change the layout.

Needs a disk made by scripts/package.sh, mounted at /Volumes/MoneyJar with no other MoneyJar disk open, and: pip install ds_store mac_alias
Usage: python3 make-installer-layout.py /Volumes/MoneyJar scripts/installer.DS_Store
"""
import getpass
import os
import subprocess
import sys
from ds_store import DSStore
from mac_alias import Alias, Bookmark

volume, out = sys.argv[1:]
picture = volume + "/.background/background.tiff"
# Finder follows this bookmark to the picture. It has to come from macOS: one made by mac_alias stops working once the disk is built again.
bookmark = Bookmark.from_bytes(subprocess.run(["swift", "-", picture], check=True, capture_output=True, input=b"""
import Foundation
FileHandle.standardOutput.write(try URL(fileURLWithPath: CommandLine.arguments[1]).bookmarkData(options: .minimalBookmark))
""").stdout)
# The rest says where the DMG is on this Mac, which nobody else needs to know.
bookmark.tocs = [(number, {k: v for k, v in entries.items() if k != 0xf080}) for number, entries in bookmark.tocs[:1]]
alias = Alias.for_file(picture)
alias.volume.disk_image_alias = None  # Where the DMG is on this Mac.
with DSStore.open(out, "w+") as d:
    d["."]["vSrn"] = ("long", 1)
    d["."]["bwsp"] = {
        "WindowBounds": "{{300, 200}, {640, 448}}", "ShowSidebar": False, "ShowStatusBar": False, "ShowTabView": False,
        "ShowToolbar": False, "ShowPathbar": False, "ContainerShowSidebar": False, "PreviewPaneVisibility": False, "SidebarWidth": 0}
    d["."]["icvp"] = {
        "viewOptionsVersion": 1, "backgroundType": 2, "backgroundImageAlias": alias.to_bytes(),
        "backgroundColorRed": 1.0, "backgroundColorGreen": 1.0, "backgroundColorBlue": 1.0,
        "arrangeBy": "none", "gridOffsetX": 0.0, "gridOffsetY": 0.0, "gridSpacing": 100.0, "iconSize": 112.0, "textSize": 13.0,
        "labelOnBottom": True, "showIconPreview": False, "showItemInfo": False, "scrollPositionX": 0.0, "scrollPositionY": 0.0}
    d["."]["icvl"] = ("type", b"icnv")
    d["."]["pBBk"] = bookmark
    d["MoneyJar.app"]["Iloc"] = (170, 205)
    d["Applications"]["Iloc"] = (470, 205)

with open(out, "rb") as f:
    written = f.read().lower()
for private in (os.path.expanduser("~"), getpass.getuser()):
    if private.lower().encode() in written or private.lower().encode("utf-16-be") in written: sys.exit(f"{out} contains {private}; don't publish it")
