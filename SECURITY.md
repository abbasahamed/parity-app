# Security

## Reporting

Open a private security advisory on the repository, or email the maintainers. Please do not file public issues for vulnerabilities. We aim to reply within 7 days.

## Design

- **Pairing**: the phone scans a QR code on the Mac (128-bit one-time secret, expires after 10 minutes, rotates after every use or 5 failures) or the user types a 6-digit code (rotates after 5 failures). An ECDH P-256 exchange is mixed with that secret, so someone watching the Wi-Fi cannot brute-force the code offline. Both sides prove they know the result (HMAC) before any data moves.
- **Session**: HKDF-SHA256 keys, one per direction, AES-256-GCM on every frame, strictly sequential nonces, so forged, replayed or reordered frames close the connection. A fresh session key is derived on every reconnect.
- **At rest**: the Android pairing secret is wrapped by an Android Keystore key. On the Mac the secret is in the app's preferences (owner-only file); the message cache is `0600` in a `0700` folder. Backups are disabled on Android.
- **Scope**: the apps only talk on the local network. Pairing refuses any address that is not a private LAN address.

## Audit (v1.0.0)

Found and fixed in this release:

| # | Where | Issue | Fix |
|---|-------|-------|-----|
| 1 | Android | **Critical.** The `parity://pair` link was openable from any web page or app and paired with the host in the link without asking. A malicious link could attach the phone to an attacker's server and expose messages, contacts and files. | Link pairing now shows a confirmation naming the Mac; only private LAN addresses are accepted (link, QR and typed). |
| 2 | Android | Pairing secret stored in plain text in preferences. | Wrapped with an Android Keystore AES-GCM key; old secrets migrate on first run. |
| 3 | Android | `mms.part` id was put into a content URI unchecked. | Must be a number. |
| 4 | Android | Peer public key not length-checked. | Must be a 65-byte uncompressed P-256 point. |
| 5 | Android | `BootReceiver` exported. | Not exported. Backup and device-transfer rules exclude everything. |
| 6 | Android | Unbounded number of simultaneous incoming files; weak file-name cleaning. | Max 16; path parts, control characters and leading dots removed. |
| 7 | Mac | Anyone on the LAN could open unlimited unauthenticated connections. | At most 6 half-open connections; handshake frames over 4 KB refused. |
| 8 | Mac | Handshake messages accepted again after the handshake started. | `pair1`/`hello` accepted once per connection. |
| 9 | Mac | Received file names trusted; files had default permissions and no quarantine flag. | Names sanitized, files `0600`, `com.apple.quarantine` set so Gatekeeper checks anything you open. |
| 10 | Mac | Message cache folder and database were readable by default permissions. | `0700` folder, `0600` database. |

Each fix has a test in `tests/` (protocol tests and `CoreTests.swift`).

## Known limits

- The Mac stores the pairing secret in preferences, not the Keychain, because an ad-hoc signed app would get a Keychain prompt on every update. Sign with a Developer ID and move it to the Keychain if you distribute widely.
- Anyone who can read your Mac user's files can read the cached messages. Use FileVault.
- The 6-digit code is for convenience on a trusted network; the QR code is stronger.
- Traffic is `ws://` with application-layer encryption. Android needs `usesCleartextTraffic` for raw IP addresses.
- A paired phone is trusted: it can send files to `~/Downloads/Parity` (quarantined) and put text on the Mac clipboard.
- Not yet audited by a third party.
