#!/bin/bash
# Packs mac/Parity.app into dist/Parity-<version>.dmg with an Applications shortcut.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ -d mac/Parity.app ]] || { echo "Build the app first: (cd mac && ./build.sh)"; exit 1; }
VER=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" mac/Parity.app/Contents/Info.plist)
STAGE=$(mktemp -d)
cp -R mac/Parity.app "$STAGE/"
ln -s /Applications "$STAGE/Applications"
mkdir -p dist
rm -f "dist/Parity-$VER.dmg"
hdiutil create -volname "Parity" -srcfolder "$STAGE" -ov -format UDZO "dist/Parity-$VER.dmg" >/dev/null
rm -rf "$STAGE"
echo "dist/Parity-$VER.dmg"
