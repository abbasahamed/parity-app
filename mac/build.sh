#!/bin/bash
# Builds Parity.app (ad-hoc signed) from the Swift package. No full Xcode needed.
# The macOS 27 SDK's SwiftUI needs a macro plugin that only ships with Xcode, so we compile against the 26 SDK.
set -e
cd "$(dirname "$0")"
SDK=/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk
swift build -c release --sdk "$SDK"
APP=Parity.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Parity "$APP/Contents/MacOS/Parity"
cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp AppIconDark.png "$APP/Contents/Resources/AppIconDark.png"
# Bundle the Android app and adb so Parity can install it over USB (installs from a computer are not blocked by Play Protect).
APK=$(ls ../dist/Parity-*.apk 2>/dev/null | tail -1)
[ -z "$APK" ] && APK=../android/app/build/outputs/apk/release/app-release.apk
[ -f "$APK" ] && cp "$APK" "$APP/Contents/Resources/Parity.apk"
ADB=$(command -v adb || ls /opt/homebrew/share/android-commandlinetools/platform-tools/adb "$HOME/Library/Android/sdk/platform-tools/adb" 2>/dev/null | head -1)
if [ -n "$ADB" ]; then lipo "$ADB" -thin arm64 -output "$APP/Contents/Resources/adb" 2>/dev/null || cp "$ADB" "$APP/Contents/Resources/adb"; fi
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>com.parity.mac</string>
  <key>CFBundleName</key><string>Parity</string>
  <key>CFBundleDisplayName</key><string>Parity</string>
  <key>CFBundleExecutable</key><string>Parity</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0.0</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSLocalNetworkUsageDescription</key><string>Parity talks to your phone over your local network.</string>
  <key>NSBonjourServices</key><array><string>_parity._tcp</string></array>
</dict></plist>
PLIST
codesign --force --deep -s - "$APP"
echo "Built $(pwd)/$APP"
