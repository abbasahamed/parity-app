<div align="center">

<img src="docs/screenshots/icon.png" width="112" alt="Parity icon">

# Parity

**Your Android phone on your Mac.** Messages, calls, photos, notifications, clipboard, files, alarms and Find My Phone, over your own Wi-Fi. No cloud, no account.

[![Release](https://img.shields.io/github/v/release/abbasahamed/parity-app?color=9DCDF0&labelColor=14293A)](../../releases/latest)
[![License: MIT](https://img.shields.io/badge/license-MIT-9DCDF0?labelColor=14293A)](LICENSE)
![macOS 26+](https://img.shields.io/badge/macOS-26%2B-9DCDF0?labelColor=14293A)
![Android 10+](https://img.shields.io/badge/Android-10%2B-9DCDF0?labelColor=14293A)

[**Download for Mac (DMG)**](../../releases/latest) &nbsp;·&nbsp; [**Download for Android (APK)**](../../releases/latest)

<img src="docs/screenshots/light-messages.png" width="820" alt="Parity on Mac: Messages">

</div>

## Features

| | |
|---|---|
| **Messages** | Read and send SMS and MMS from the Mac. Reply to RCS chats through notifications. |
| **Calls** | See incoming calls, answer, decline or dial from the Mac. Audio stays on the phone. |
| **Photos** | Browse albums, view photos and video, drag images to Finder. |
| **Notifications** | Mirrored both ways. Dismiss on one device, it clears on the other. Click one to open it on the phone. |
| **Clipboard, files** | Copy on one, paste on the other. Fast file transfer in both directions. |
| **Alarms, Find My Phone** | See the next alarm, set alarms and timers, ring or locate the phone. |
| **Private by design** | Pairing by QR code, AES-256-GCM on every message, local network only. See [SECURITY.md](SECURITY.md). |

## Screenshots

Demo data only.

<table>
<tr>
<td><img src="docs/screenshots/light-home.png" alt="Home"></td>
<td><img src="docs/screenshots/light-calls.png" alt="Calls"></td>
</tr>
<tr>
<td><img src="docs/screenshots/light-photos.png" alt="Photos"></td>
<td><img src="docs/screenshots/dark-messages.png" alt="Dark mode"></td>
</tr>
</table>

### Android

<p>
<img src="docs/screenshots/android-pair.png" width="240" alt="Pairing">
<img src="docs/screenshots/android-settings.png" width="240" alt="Permissions">
<img src="docs/screenshots/android-pair-dark.png" width="240" alt="Dark mode">
</p>

## Install

1. Download `Parity-<version>.dmg` and `Parity-<version>.apk` from the Releases page. Check them against `SHA256SUMS`.
2. **Mac**: open the DMG, drag Parity to Applications. The app is not notarized (that needs a paid Apple Developer ID), so the first time: right-click Parity, choose Open, then Open. Or build it yourself (below).
3. **Phone**: open the APK. Android will ask you to allow installs from your browser or Files app. That is normal for any app not from the Play Store. If Play Protect says it has not seen the app, choose **More details → Install anyway**. See "About install warnings".
4. Open Parity on both. On the phone tap **Scan QR code** and scan the code shown on the Mac, or type the Mac's 6-digit code. Both devices must be on the same Wi-Fi (or the phone's hotspot).
5. On the phone, open Settings → Access for Mac features and allow what you want. Nothing is on until you allow it.

## About install warnings

Parity asks for sensitive permissions (SMS, call log, contacts, notifications) because that is what a Phone Link app does. Google Play Protect treats sideloaded apps with those permissions carefully, and a brand new signing key has no reputation yet. No build setting removes this. What we do to keep warnings as small as possible: release-signed APK (v2/v3 signature), current target SDK, minified build, no debug flag, backups off, no network use outside your LAN. If your phone blocks it anyway: Settings → Security → Google Play Protect → turn off "Scan apps with Play Protect" only while installing, then turn it back on. You can also build the APK yourself and sign it with your own key.

## Build

Mac (needs Xcode Command Line Tools, macOS 26 SDK):

```bash
cd mac && ./build.sh          # makes mac/Parity.app (ad-hoc signed)
../scripts/make-dmg.sh        # makes dist/Parity-<version>.dmg
```

Android (needs JDK 17+ and the Android SDK; Android Studio's bundled JDK works):

```bash
cd android
keytool -genkeypair -keystore ~/parity-release.jks -alias parity -keyalg RSA -keysize 4096 -validity 36500
cp keystore.properties.example keystore.properties   # then fill in your key details
./gradlew assembleRelease     # app/build/outputs/apk/release/app-release.apk
```

Without `keystore.properties` the release build is unsigned; `./gradlew assembleDebug` gives a debug APK for development.

## Test

```bash
bash tests/run.sh             # Swift unit tests, protocol tests against a real Mac instance, Android unit tests
```

The protocol tests start a throw-away Mac instance on a private port with no Bonjour, an in-memory database and a fake phone. They never touch your real pairing.

## Privacy

Everything stays between your two devices. The Mac keeps a local cache of messages and photo thumbnails in `~/Library/Application Support/Parity` (owner-only). Received files go to `~/Downloads/Parity`. The apps send nothing to any server.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Security reports: [SECURITY.md](SECURITY.md).

## License

MIT. See [LICENSE](LICENSE).
