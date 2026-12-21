#!/bin/bash
# Packs mac/Parity.app into dist/Parity-<version>.dmg with a background, an Applications shortcut and set icon positions.
# Uses dmgbuild (writes the Finder layout directly, so it does not depend on Finder automation or on another "Parity" volume being mounted).
set -euo pipefail
cd "$(dirname "$0")/.."
[[ -d mac/Parity.app ]] || { echo "Build the app first: (cd mac && ./build.sh)"; exit 1; }
VER=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" mac/Parity.app/Contents/Info.plist)
OUT="dist/Parity-$VER.dmg"
VENV=".dmgbuild-venv"
[[ -x $VENV/bin/dmgbuild ]] || { python3 -m venv "$VENV" && "$VENV/bin/pip" install -q dmgbuild; }
mkdir -p dist; rm -f "$OUT"
PARITY_ROOT="$PWD" "$VENV/bin/dmgbuild" -s scripts/dmg-settings.py Parity "$OUT" >/dev/null
echo "$OUT"
