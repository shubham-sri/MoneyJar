"""Writes scripts/installer.DS_Store, which tells Finder how to show the DMG window. Run it only to change the layout.

Needs a mounted MoneyJar disk made by scripts/package.sh, and: pip install ds_store mac_alias
Usage: python3 make-installer-layout.py "/Volumes/MoneyJar" scripts/installer.DS_Store
"""
import sys
from ds_store import DSStore
from mac_alias import Alias, Bookmark, URL

volume, out = sys.argv[1:]
picture = volume + "/.background/background.tiff"
alias, bookmark = Alias.for_file(picture), Bookmark.for_file(picture)
# Another open MoneyJar disk turns the path into "/Volumes/MoneyJar 1". Record the usual one.
alias.volume.posix_path = "/Volumes/MoneyJar"


def usual(value):
    if isinstance(value, list): return [usual(v) for v in value]
    if isinstance(value, URL): return URL(usual(value.absolute))
    if isinstance(value, str): return "MoneyJar" if value == volume.split("/")[-1] else value.replace(volume, "/Volumes/MoneyJar").replace(volume.replace(" ", "%20"), "/Volumes/MoneyJar")
    return value


for _, entries in bookmark.tocs:
    for key in entries: entries[key] = usual(entries[key])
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
