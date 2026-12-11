#!/bin/bash
# Packs a built Overnight.app into Overnight.dmg: a window with the app, an arrow, and an
# Applications shortcut, so people drag it into Applications.
#
#   scripts/make-dmg.sh path/to/Overnight.app path/to/Overnight.dmg
#
# Uses only macOS tools (hdiutil, Finder via AppleScript for the window layout).
set -euo pipefail

app="${1:?usage: make-dmg.sh Overnight.app Overnight.dmg}"
out="${2:?usage: make-dmg.sh Overnight.app Overnight.dmg}"
repo="$(cd "$(dirname "$0")/.." && pwd)"
volume="Overnight"

[ -d "$app" ] || { echo "no app at $app" >&2; exit 1; }
if [ -d "/Volumes/$volume" ]; then
  echo "/Volumes/$volume is already mounted; eject it first" >&2
  exit 1
fi

work="$(mktemp -d)"
trap 'hdiutil detach "/Volumes/$volume" -quiet 2>/dev/null || true; rm -rf "$work"' EXIT

stage="$work/stage"
mkdir -p "$stage/.background"
ditto "$app" "$stage/Overnight.app"
ln -s /Applications "$stage/Applications"
cp "$repo/Resources/dmg-background.tiff" "$stage/.background/background.tiff"

hdiutil create -quiet -volname "$volume" -srcfolder "$stage" -fs HFS+ -format UDRW -ov "$work/rw.dmg"
hdiutil attach -quiet -readwrite -noverify -noautoopen "$work/rw.dmg"

# The window layout: icons at the two ends of the arrow.
if ! osascript <<APPLESCRIPT
tell application "Finder"
  tell disk "$volume"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set bounds of container window to {200, 120, 860, 548}
    set opts to the icon view options of container window
    set arrangement of opts to not arranged
    set icon size of opts to 112
    set text size of opts to 13
    set background picture of opts to file ".background:background.tiff"
    set position of item "Overnight.app" of container window to {165, 200}
    set position of item "Applications" of container window to {495, 200}
    update without registering applications
    delay 1
    close
  end tell
end tell
APPLESCRIPT
then
  echo "warning: couldn't set the window layout (Finder automation not allowed?); the disk still works" >&2
fi

# The disk's own icon (after Finder is done with the window, which resets it).
cp "$repo/Resources/AppIcon.icns" "/Volumes/$volume/.VolumeIcon.icns"
SetFile -a V "/Volumes/$volume/.VolumeIcon.icns"
SetFile -a C "/Volumes/$volume"
rm -rf "/Volumes/$volume/.fseventsd"
chmod -Rf go-w "/Volumes/$volume" 2>/dev/null || true
sync
hdiutil detach -quiet "/Volumes/$volume"

mkdir -p "$(dirname "$out")"
rm -f "$out"
hdiutil convert -quiet "$work/rw.dmg" -format UDZO -imagekey zlib-level=9 -o "$out"
echo "Built $out"
