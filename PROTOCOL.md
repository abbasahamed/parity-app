# Parity protocol v2

Mac = WebSocket server `ws://<mac>:8788/` (Bonjour `_parity._tcp`). Phone = client.

## Handshake (plaintext JSON text frames, first 10 s)
**First pairing** (phone shows a 6-digit code typed from the Mac):
1. phone→Mac `{"t":"pair1","id","name","pub":b64(P-256 X9.63 point)}`
2. Mac→phone `{"t":"pair2","pub":b64(Mac point),"mac":"<name>"}`
3. both compute `S = HKDF-SHA256(ECDH raw secret, salt = code, info = "pb2 secret")` (32 bytes, stored as the pairing secret)
4. phone→Mac `{"t":"pair3","proof":b64(HMAC(S,"p"‖pubP‖pubM))}`; Mac→phone `{"t":"pair4","proof":b64(HMAC(S,"m"‖pubM‖pubP)),"mac"}`
5. session salt = `pubP‖pubM`

**Reconnect** (no code): phone `{"t":"hello","id","name","np":b64(16 random)}`; Mac `{"t":"hello2","nm":b64(16 random),"proof":b64(HMAC(S,"m"‖np‖nm)),"mac"}`; salt = `np‖nm`. The phone's first valid encrypted frame authenticates it.

Errors: `{"t":"error","msg"}` then close. 5 wrong codes rotate the code.

## Encrypted frames (everything after the handshake; WebSocket binary)
`frame = nonce(12) ‖ AES-256-GCM(type(1) ‖ payload) ‖ tag(16)`; nonce = 8-byte big-endian counter ‖ 4 zero bytes, strictly sequential per direction
(replay/reorder/forgery closes the socket). Keys: `HKDF(S, salt, "pb2 p2m")` phone→Mac, `"pb2 m2p"` Mac→phone.
`type 0` = JSON message, `type 1` = file chunk (`idx` u32 BE ‖ bytes).

## Messages
- RPC: Mac→phone `{"t":"req","rid","op","args"}` → `{"t":"res","rid","data"|"err"}`
  ops: `sms.threads` `sms.messages` `sms.send` `calls.log` `calls.dial` `calls.answer` `calls.decline` `media.list` `media.thumb` `media.get` `alarm.next` `alarm.set` `timer.set` `info`
- Events phone→Mac: `sms.new` `call.state` `media.new` `alarm.next` `alarm.ring` `battery` `notif` `notif_gone` `clip`
- Mac→phone: `notif_dismiss` `ring` `ring_stop` `clip`
- Files either way: `file_start{idx,name,size,[cache,mediaId]}` → type-1 chunks → `file_end{idx}`

## v2.1 additions (backward compatible)

**QR pairing.** The Mac shows `parity://pair?h=<ip1,ip2>&p=<port>&n=<name>&c=<token>` where `c` is a fresh 128-bit hex secret.
The phone sends `pair1` with `"via":"qr"` and uses the token's UTF-8 bytes as the HKDF salt instead of the 6-digit code
(`S = HKDF(ecdh, salt=token, "pb2 secret")`). Everything after is identical. The token is single use: it rotates after any
successful pairing, after 5 bad attempts and after 10 minutes. The phone tries each address in `h` in turn.

**Health.** Either side may send `{"t":"ping"}`; the other answers `{"t":"pong"}`. The Mac pings every 15 s and drops a phone
that has been silent for 50 s. The phone reconnects with back-off (2 s, 4 s ... 30 s) and immediately on a network change.

**New RPC ops (phone):** `status` (battery, charging, temp, net, wifi, wifiLevel, storageFree/Total, ramFree/Total, ringer, dnd,
dndAccess, batteryUnrestricted, locationOK), `audio.set{ringer: normal|vibrate|silent}`, `dnd.set{on}`, `loc.get` (lat, lon, acc, time),
`contact.photo{address}` (jpg base64, "" when none), `mms.part{id,size}` (jpg base64), `perm.open` (brings the phone app forward).
`sms.threads` items may carry `participants:[{address,name}]` (group chats); `sms.messages` items carry `sender` and
`parts:[{id,ct}]` for MMS pictures. `sms.send` accepts `thread`. Errors that start with "Allow " are permission problems the Mac
shows with an "Open on phone" button.

**New messages:** Mac to phone `notif_reply{key,text}` (answers a mirrored notification through its RemoteInput); `notif` events
carry `reply` (can be answered) and `cat` ("msg" for messages). Files: `file_start` may carry `mmsTo` (phone opens the picture in
Google Messages addressed to that number, user taps Send), `clipimg` (picture goes onto the Mac clipboard), `silent` (no progress UI).

## No router (hotspot)
Bonjour usually does not cross a phone's own hotspot. When the phone has a local private IPv4 interface (hotspot `ap0`/`swlan0`/`wlan1`, or Wi-Fi) and Bonjour finds nothing, it probes TCP 8788 across that /24 (350 ms timeout, 48 in parallel, own address skipped) and runs the normal `hello` handshake against the first responder. Anything that answers but lacks the pairing secret fails the handshake. While the hotspot is on, reconnect back-off is capped at 5 s.

## Tests
`tests/run.sh` runs the Swift unit tests (OTP, SQLite cache + search, automations, crypto), the protocol tests against a
real Mac instance (code and QR pairing, replay/tamper/plaintext rejection, files, clipboard, heartbeat), and the Android
unit tests. The crypto known-answer vector is checked by the Swift, Kotlin and Node tests.
