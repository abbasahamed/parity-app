import Foundation
import CryptoKit

/// Crypto helpers for protocol v2. See PROTOCOL.md.
enum PBCrypto {
    static func hkdf(_ ikm: Data, salt: Data, info: String, length: Int = 32) -> Data {
        let k = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: ikm), salt: salt,
                                       info: Data(info.utf8), outputByteCount: length)
        return k.withUnsafeBytes { Data($0) }
    }

    static func hmac(_ key: Data, _ parts: Data...) -> Data {
        var h = HMAC<SHA256>(key: SymmetricKey(data: key))
        for p in parts { h.update(data: p) }
        return Data(h.finalize())
    }

    static func equal(_ a: Data, _ b: Data) -> Bool {
        guard a.count == b.count else { return false }
        var r: UInt8 = 0
        for (x, y) in zip(a, b) { r |= x ^ y }
        return r == 0
    }

    static func random(_ n: Int) -> Data { Data((0..<n).map { _ in UInt8.random(in: 0...255) }) }
}

/// Per-connection AES-GCM state. Counters are strictly sequential, so replays and drops are rejected.
final class SessionKeys {
    private let sendKey: SymmetricKey
    private let recvKey: SymmetricKey
    private var sendCtr: UInt64 = 0
    private var recvCtr: UInt64 = 0

    /// `secret` is the 32-byte pairing secret; the Mac sends on the m2p key and receives on p2m.
    init(secret: Data, salt: Data) {
        sendKey = SymmetricKey(data: PBCrypto.hkdf(secret, salt: salt, info: "pb2 m2p"))
        recvKey = SymmetricKey(data: PBCrypto.hkdf(secret, salt: salt, info: "pb2 p2m"))
    }

    private func nonce(_ c: UInt64) -> AES.GCM.Nonce {
        var d = Data()
        for i in (0..<8).reversed() { d.append(UInt8((c >> (UInt64(i) * 8)) & 0xff)) }
        d.append(contentsOf: [0, 0, 0, 0])
        return try! AES.GCM.Nonce(data: d)
    }

    /// frame = nonce(12) || ciphertext || tag(16); plaintext = type(1) || payload
    func seal(type: UInt8, _ payload: Data) -> Data? {
        var plain = Data([type]); plain.append(payload)
        guard let box = try? AES.GCM.seal(plain, using: sendKey, nonce: nonce(sendCtr)) else { return nil }
        sendCtr += 1
        return box.combined
    }

    func open(_ frame: Data) -> (type: UInt8, payload: Data)? {
        guard frame.count >= 12 + 16 + 1,
              let box = try? AES.GCM.SealedBox(combined: frame),
              box.nonce.withUnsafeBytes({ Data($0) }) == nonce(recvCtr).withUnsafeBytes({ Data($0) }),
              let plain = try? AES.GCM.open(box, using: recvKey), !plain.isEmpty else { return nil }
        recvCtr += 1
        return (plain[plain.startIndex], plain.dropFirst())
    }
}
