<div align="center">

<img src="docs/screenshots/icon.png" width="112" alt="Parity icon">

# Parity

**Your Android phone on your Mac.** Messages, calls, photos, notifications, clipboard, files, alarms and Find My Phone, over your own Wi-Fi. No cloud, no account.

[![Release](https://img.shields.io/github/v/release/abbasahamed/parity-app?color=9DCDF0&labelColor=14293A)](../../releases/latest)
[![License: MIT](https://img.shields.io/badge/license-MIT-9DCDF0?labelColor=14293A)](LICENSE)
![macOS 26+](https://img.shields.io/badge/macOS-26%2B-9DCDF0?labelColor=14293A)
![Android 10+](https://img.shields.io/badge/Android-10%2B-9DCDF0?labelColor=14293A)

[**Website**](https://abbasahamed.github.io/parity-app/) &nbsp;·&nbsp; [**Download for Mac (DMG)**](../../releases/latest) &nbsp;·&nbsp; [**Download for Android (APK)**](../../releases/latest)

<picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/mac-dark-messages.png"><img src="docs/screenshots/mac-light-messages.png" width="820" alt="Parity on Mac: Messages"></picture>

</div>

## Features

| | |
|---|---|
| **Messages** | Read and send SMS and MMS from the Mac. Reply to RCS chats through notifications. |
| **Verification codes** | A code in a text or notification pops up on the Mac with a Copy button. Optionally copy it automatically. |
| **Calls** | See incoming calls, answer, decline or dial from the Mac. Audio stays on the phone. |
| **Photos** | Browse albums, view photos and video, drag images to Finder. |
| **Notifications** | Mirrored both ways. Dismiss on one device, it clears on the other. Click one to open it on the phone. |
| **Clipboard, files** | Copy on one, paste on the other. Fast file transfer in both directions. |
| **Alarms, Find My Phone** | See the next alarm, set alarms and timers, ring or locate the phone. |
| **Private by design** | Pairing by QR code, AES-256-GCM on every message, local network only. See [SECURITY.md](SECURITY.md). |

## Screenshots

Demo data only. Images follow your GitHub theme (light or dark).

### Mac

<table>
<tr>
<td align="center"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/mac-dark-home.png"><img src="docs/screenshots/mac-light-home.png" width="400" alt="Home"></picture><br><sub><b>Home</b>: phone status and what is waiting</sub></td>
<td align="center"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/mac-dark-calls.png"><img src="docs/screenshots/mac-light-calls.png" width="400" alt="Calls"></picture><br><sub><b>Calls</b>: log, dial pad, answer and decline</sub></td>
</tr>
<tr>
<td align="center"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/mac-dark-photos.png"><img src="docs/screenshots/mac-light-photos.png" width="400" alt="Photos"></picture><br><sub><b>Photos</b>: your gallery, by date</sub></td>
<td align="center"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/mac-dark-phone.png"><img src="docs/screenshots/mac-light-phone.png" width="400" alt="Phone"></picture><br><sub><b>Phone</b>: battery, network, storage, sound</sub></td>
</tr>
</table>

### Android

<p align="center">
<picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/android-dark.png"><img src="docs/screenshots/android-light.png" width="620" alt="Parity on Android: pairing and permissions"></picture>
<br><sub><b>Pairing</b> (scan a QR code or enter the code) and <b>Settings</b> (each permission powers one Mac feature)</sub>
</p>

## Install

1. Download `Parity-<version>.dmg` and `Parity-<version>.apk` from the Releases page. Check them against `SHA256SUMS`.
2. **Mac**: open the DMG, drag Parity to Applications. The app is not notarized (that needs a paid Apple Developer ID), so the first time: right-click Parity, choose Open, then Open. Or build it yourself (below).
3. **Phone**: easiest is the Mac app's **Install over USB** button (see "About install warnings"). Or open the APK. Android will ask you to allow installs from your browser or Files app. That is normal for any app not from the Play Store. If Android says "App blocked", see "About install warnings" below (a one-line `adb install` avoids it).
4. Open Parity on both. On the phone tap **Scan QR code** and scan the code shown on the Mac, or type the Mac's 6-digit code. Both devices must be on the same Wi-Fi (or the phone's hotspot).
5. On the phone, open Settings → Access for Mac features and allow what you want. Nothing is on until you allow it.

## Battery and background use

The Android app only runs in the background while it is connected to your Mac (you will see one quiet "Parity" notification). If the connection drops it keeps trying for about a minute, then stops completely: no notification, no network searching. Open Parity on the phone to connect again.

## About install warnings

If Android says **"App blocked to protect your device"**, that is Google Play Protect, not a fault in Parity. Google blocks apps installed from a browser or file manager when they declare SMS or notification-access permissions, because scam apps abuse them. Parity needs those to show your messages and notifications on the Mac, and a hobby project cannot get a Play Store exception for them. No code change removes this.

Ways to install anyway (pick one):

1. **From the Mac app (easiest).** Turn on USB debugging on the phone (Settings → About phone → tap Build number 7 times → Developer options → USB debugging), plug it in, open Parity on the Mac and click **Install over USB**. The APK and adb are inside the app. Installs from a computer are not blocked.
2. **With adb yourself.** `adb install Parity-1.0.0.apk`.
3. **Turn Play Protect scanning off for the install.** Play Store → profile picture → Play Protect → settings gear → turn off "Scan apps with Play Protect". Install the APK, then turn it back on.
4. **Allow it when asked.** On many phones the dialog has "More details → Install anyway". If it only shows OK, use option 1, 2 or 3.

The APK is release-signed, minified and not debuggable. Check it against `SHA256SUMS`, or build it yourself (below).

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
