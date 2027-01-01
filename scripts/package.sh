#!/bin/bash
# Builds dist/MoneyJar.dmg. Needs only Apple's free Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="${VERSION:-1.4.0}"
BUILD=".build/package"
WORK="$(mktemp -d)"
DISK=""
trap '[ -n "$DISK" ] && hdiutil detach -quiet -force "$DISK"; rm -rf "$WORK"' EXIT

swift scripts/make-icon.swift "$WORK/AppIcon.iconset" &
ICON=$!
swift scripts/make-installer-background.swift "$WORK/background.tiff" &
BACKGROUND=$!
swift build -c release --product MoneyJar --scratch-path "$BUILD"
wait "$ICON"
wait "$BACKGROUND"

APP="$WORK/dmg/MoneyJar.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" dist
cp "$(swift build -c release --scratch-path "$BUILD" --show-bin-path)/MoneyJar" "$APP/Contents/MacOS/MoneyJar"
iconutil -c icns "$WORK/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>MoneyJar</string>
  <key>CFBundleDisplayName</key><string>MoneyJar</string>
  <key>CFBundleIdentifier</key><string>local.moneyjar.app</string>
  <key>CFBundleExecutable</key><string>MoneyJar</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>5</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.finance</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSLocalNetworkUsageDescription</key><string>MoneyJar syncs with your iPhone over your own network.</string>
  <key>NSBonjourServices</key><array><string>_moneyjar._tcp</string></array>
</dict></plist>
PLIST
# Debug symbols hold the file paths of the Mac that built the app.
strip -S "$APP/Contents/MacOS/MoneyJar"
# Ad-hoc signature with the hardened runtime: free, and other processes can't inject code or attach a debugger.
codesign --force --options runtime --sign - "$APP"
codesign --verify --strict "$APP"

ln -s /Applications "$WORK/dmg/Applications"
# No loose app is left in dist: macOS would list it as a second MoneyJar.
rm -rf dist/MoneyJar.app dist/MoneyJar.dmg
mkdir "$WORK/dmg/.background"
cp "$WORK/background.tiff" "$WORK/dmg/.background/background.tiff"
# The window's size, icon places and background. Made by scripts/make-installer-layout.py, which is only needed to change them.
cp scripts/installer.DS_Store "$WORK/dmg/.DS_Store"
hdiutil create -quiet -volname MoneyJar -srcfolder "$WORK/dmg" -fs HFS+ -format UDRW "$WORK/window.dmg"
# hdiutil leaves the disk's own icon out, so it's added to the finished disk.
DISK="$WORK/disk"
mkdir "$DISK"
hdiutil attach -quiet -readwrite -noverify -nobrowse -mountpoint "$DISK" "$WORK/window.dmg"
cp "$APP/Contents/Resources/AppIcon.icns" "$DISK/.VolumeIcon.icns"
SetFile -a C "$DISK"
rm -rf "$DISK/.fseventsd" "$DISK/.Trashes"
hdiutil detach -quiet "$DISK" || { sleep 3; hdiutil detach -quiet "$DISK"; }
DISK=""
hdiutil convert -quiet "$WORK/window.dmg" -format UDZO -o dist/MoneyJar.dmg
echo "Built dist/MoneyJar.dmg"
