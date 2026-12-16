#!/bin/bash
# Packs mac/Parity.app into dist/Parity-<version>.dmg with a background, an Applications shortcut and tidy icon positions.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ -d mac/Parity.app ]] || { echo "Build the app first: (cd mac && ./build.sh)"; exit 1; }
VER=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" mac/Parity.app/Contents/Info.plist)
OUT="dist/Parity-$VER.dmg"; RW=$(mktemp -d)/rw.dmg
STAGE=$(mktemp -d)
cp -R mac/Parity.app "$STAGE/"
ln -s /Applications "$STAGE/Applications"
mkdir "$STAGE/.background" && cp mac/dmg/background.tiff "$STAGE/.background/background.tiff"
mkdir -p dist; rm -f "$OUT"
hdiutil create -volname Parity -srcfolder "$STAGE" -ov -format UDRW -fs HFS+ "$RW" >/dev/null
DEV=$(hdiutil attach "$RW" -readwrite -noverify -noautoopen | awk '/\/Volumes\//{print $1; exit}')
# Lay out the window. This needs Finder automation; if it is refused the DMG still works, just without the layout.
osascript <<'AS' || echo "note: Finder layout skipped"
tell application "Finder"
  tell disk "Parity"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {200, 120, 860, 548}
    set opts to the icon view options of container window
    set arrangement of opts to not arranged
    set icon size of opts to 128
    set text size of opts to 13
    set background picture of opts to file ".background:background.tiff"
    set position of item "Parity.app" to {180, 190}
    set position of item "Applications" to {480, 190}
    close
    open
    update without registering applications
    delay 2
    close
  end tell
end tell
AS
sync; hdiutil detach "$DEV" -quiet || hdiutil detach "$DEV" -force -quiet
hdiutil convert "$RW" -format UDZO -imagekey zlib-level=9 -o "$OUT" >/dev/null
rm -rf "$STAGE" "$(dirname "$RW")"
echo "$OUT"
