# Contributing

- Run `bash tests/run.sh` before sending a change. It must print `ALL TESTS PASSED`.
- Protocol changes: update [PROTOCOL.md](PROTOCOL.md) and both sides (`mac/Sources/Parity/Server.swift`, `android/app/src/main/java/com/parity/android/Bridge.kt`) in the same change, with a protocol test.
- Anything that reads phone data must work only after the user grants that permission on the phone, and must fail with a clear message when they have not.
- Never log message text, numbers, file names or secrets.
- Never test with real messages, photos or calls. Use `tests/fakephone.mjs` demo data.
- Design: the Mac UI uses the tokens in `mac/Sources/Parity/Views/Theme.swift`. No new loud gradients or glow effects.
