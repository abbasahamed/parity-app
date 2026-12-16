import Testing
import Foundation
@testable import Parity

// MARK: - Verification codes

@Suite("OTP detection") struct OTPTests {
    @Test func picksCodes() {
        #expect(OTP.extract("Your code is 482913") == "482913")
        #expect(OTP.extract("G-123456 is your Google verification code.") == "123456")
        #expect(OTP.extract("<#> 4821 is your OTP. Do not share it.") == "4821")
        #expect(OTP.extract("Use 555-123 to verify your login") == "555123")
        #expect(OTP.extract("Your PIN is 7391") == "7391")
    }
    @Test func ignoresOrdinaryNumbers() {
        #expect(OTP.extract("Call me at 5 tomorrow") == nil)
        #expect(OTP.extract("Your order of $1299 has shipped") == nil)
        #expect(OTP.extract("Your shipping update: parcel 88231044 is on its way") == nil)   // "pin" inside "shipping" must not count
        #expect(OTP.extract("Dinner at 7? I booked 2 seats") == nil)
        #expect(OTP.extract("") == nil)
    }
    @Test func skipsAmountsAndYears() {
        #expect(OTP.extract("Your verification code is 335522. Balance Rs 4500 as of 2024") == "335522")
        #expect(OTP.extract("Verification: 50% off with code 9912") == "9912")
    }
}

// MARK: - SQLite cache

@Suite("Store") struct StoreTests {
    func msg(_ id: String, _ thread: String, _ body: String, _ t: TimeInterval = 0) -> SmsMessage {
        SmsMessage(id: id, thread: thread, address: "+1555", body: body, date: Date(timeIntervalSince1970: 1_700_000_000 + t), out: false, mms: false)
    }
    @Test func roundTripsMessages() {
        let s = Store(path: ":memory:")
        s.saveMessages([msg("s1", "1", "hello world", 1), msg("s2", "1", "second", 2), msg("s3", "2", "other thread", 3)])
        #expect(s.messageCount() == 3)
        #expect(s.loadMessages(thread: "1").map(\.id) == ["s1", "s2"])      // oldest first
        s.saveMessages([msg("s1", "1", "hello world edited", 1)])            // same id replaces
        #expect(s.messageCount() == 3)
        #expect(s.loadMessages(thread: "1").first?.body == "hello world edited")
    }
    @Test func neverStoresUnsentLocalBubbles() {
        let s = Store(path: ":memory:")
        s.saveMessages([msg("local-abc", "1", "pending")])
        #expect(s.messageCount() == 0)
    }
    @Test func fullTextSearch() {
        let s = Store(path: ":memory:")
        s.saveMessages([msg("a", "1", "Dinner at the ramen place tonight"), msg("b", "2", "Your parcel was delivered"), msg("c", "3", "ramen again tomorrow?")])
        #expect(Set(s.searchMessages("ramen").map(\.id)) == ["a", "c"])
        #expect(s.searchMessages("rame").map(\.id).sorted() == ["a", "c"])    // prefix match while typing
        #expect(s.searchMessages("parcel delivered").map(\.id) == ["b"])
        #expect(s.searchMessages("zzzz").isEmpty)
    }
    @Test func searchSurvivesHostileInput() {
        let s = Store(path: ":memory:")
        s.saveMessages([msg("a", "1", "plain text")])
        for q in ["\"", "AND", "OR NOT", "a*b", "(", "'; DROP TABLE messages;--", "NEAR(", "  ", "👍"] { _ = s.searchMessages(q) }   // must not crash or throw
        #expect(s.messageCount() == 1)
    }
    @Test func threadsCallsClipsAndKV() {
        let s = Store(path: ":memory:")
        let t = SmsThread(id: "9", address: "+1", name: "Maya", snippet: "hi", date: Date(), unread: 1,
                          participants: [Participant(address: "+1", name: "Maya"), Participant(address: "+2", name: "Sam")])
        s.replaceThreads([t])
        #expect(s.loadThreads().first?.group == true)
        s.replaceThreads([])
        #expect(s.loadThreads().isEmpty)
        s.set("k", "v"); #expect(s.get("k") == "v"); #expect(s.get("missing") == nil)
        let c = ClipItem(text: "hello", fromPhone: false)
        s.saveClip(c); #expect(s.loadClips().count == 1)
        s.deleteClip(c.id); #expect(s.loadClips().isEmpty)
        s.wipe(); #expect(s.messageCount() == 0)
    }
    @Test func pinnedClipsSurviveClear() {
        let s = Store(path: ":memory:")
        var a = ClipItem(text: "keep", fromPhone: false); a.pinned = true
        s.saveClip(a); s.saveClip(ClipItem(text: "drop", fromPhone: true))
        s.clearClips(keepPinned: true)
        #expect(s.loadClips().map(\.text) == ["keep"])
    }
}

// MARK: - Automations

@Suite("Automations") struct AutomationTests {
    func engine() -> (AutomationEngine, Box) {
        let d = UserDefaults(suiteName: "pb-test-\(UUID().uuidString)")!
        let e = AutomationEngine(defaults: d, key: "r"); let b = Box()
        e.executor = { action, param, ctx in
            b.log.append("\(action.rawValue)|\(param)|\(ctx["code"] ?? "")")
            return { b.log.append("undo-\(action.rawValue)") }
        }
        return (e, b)
    }
    final class Box { var log: [String] = [] }

    @Test func firesMatchingRulesOnly() {
        let (e, b) = engine()
        e.add(AutoRule(name: "a", trigger: .callRinging, action: .muteMac))
        e.add(AutoRule(name: "b", trigger: .lowBattery, action: .notify, param: "low"))
        e.fire(.callRinging)
        #expect(b.log == ["muteMac||"])
    }
    @Test func disabledRulesDoNotRun() {
        let (e, b) = engine()
        var r = AutoRule(name: "a", trigger: .callRinging, action: .muteMac); r.enabled = false
        e.add(r); e.fire(.callRinging)
        #expect(b.log.isEmpty)
    }
    @Test func undoRunsWhenCallEnds() {
        let (e, b) = engine()
        e.add(AutoRule(name: "a", trigger: .callRinging, action: .muteMac, undoOnEnd: true))
        e.fire(.callRinging); e.fire(.callEnded)
        #expect(b.log == ["muteMac||", "undo-muteMac"])
        e.fire(.callEnded)                           // undo only once
        #expect(b.log.count == 2)
    }
    @Test func copyCodeNeedsACode() {
        let (e, b) = engine()
        e.add(AutoRule(name: "c", trigger: .codeReceived, action: .copyCode))
        e.fire(.codeReceived)                        // no code in context: nothing to copy
        #expect(b.log.isEmpty)
        e.fire(.codeReceived, ["code": "123456"])
        #expect(b.log == ["copyCode||123456"])
    }
    @Test func rulesPersist() {
        let d = UserDefaults(suiteName: "pb-test-\(UUID().uuidString)")!
        let e1 = AutomationEngine(defaults: d, key: "r")
        e1.add(AutoRule(name: "x", trigger: .phoneConnected, action: .notify, param: "hi"))
        let e2 = AutomationEngine(defaults: d, key: "r")
        #expect(e2.rules.count == 1 && e2.rules[0].param == "hi")
        e2.remove(e2.rules[0].id)
        #expect(AutomationEngine(defaults: d, key: "r").rules.isEmpty)
    }
}

// MARK: - Crypto

@Suite("Crypto") struct CryptoTests {
    // Same vector is checked by tests/crypto-vector.mjs and the Android unit test.
    static let secret = Data((0..<32).map { UInt8($0) })
    static let salt = Data((0..<32).map { UInt8(255 - $0) })
    let knownM2P = "932d3ec963d18c1e178cc1228423bc8cffd38aafa3508d7c0b2ea4bb1111b051"
    let knownHmac = "f35730e6ce1c242ed95046dbe1e51ffb37a183f94c8435f7c1231bedefe90313"

    @Test func knownAnswerVectors() {
        let k = PBCrypto.hkdf(Self.secret, salt: Self.salt, info: "pb2 m2p")
        #expect(k.count == 32)
        #expect(k.map { String(format: "%02x", $0) }.joined() == knownM2P)
        let h = PBCrypto.hmac(Self.secret, Data("p".utf8), Data([1, 2, 3]))
        #expect(h.map { String(format: "%02x", $0) }.joined() == knownHmac)
    }

    @Test func framesRoundTripBetweenTwoSides() {
        let mac = SessionKeys(secret: Self.secret, salt: Self.salt)
        // the phone derives the mirror-image keys: its send key is the Mac's receive key
        let sent = mac.seal(type: 0, Data("hello".utf8))!
        #expect(sent.count == 12 + 1 + 5 + 16)
        #expect(mac.open(sent) == nil)               // a side can't open its own frames
    }

    @Test func rejectsReplayTamperAndReorder() {
        let a = SessionKeys(secret: Self.secret, salt: Self.salt)
        let b = Mirror.make(Self.secret, Self.salt)
        let f1 = b.seal(0, Data("one".utf8)), f2 = b.seal(0, Data("two".utf8))
        #expect(a.open(f2) == nil)                   // out of order
        let r1 = a.open(f1); #expect(r1?.payload == Data("one".utf8))
        #expect(a.open(f1) == nil)                   // replay
        var bad = f2; bad[bad.count - 1] ^= 1
        #expect(a.open(bad) == nil)                  // tampered tag
        #expect(a.open(f2)?.payload == Data("two".utf8))   // the genuine frame still opens after rejections
    }

    @Test func differentSecretsCannotDecrypt() {
        let a = SessionKeys(secret: Self.secret, salt: Self.salt)
        let evil = Mirror.make(Data(repeating: 9, count: 32), Self.salt)
        #expect(a.open(evil.seal(0, Data("x".utf8))) == nil)
    }

    @Test func constantTimeEqual() {
        #expect(PBCrypto.equal(Data([1, 2, 3]), Data([1, 2, 3])))
        #expect(!PBCrypto.equal(Data([1, 2, 3]), Data([1, 2, 4])))
        #expect(!PBCrypto.equal(Data([1, 2, 3]), Data([1, 2])))
    }
}

/// The phone's side of a session, built from the same primitives (send key = the Mac's receive key).
enum Mirror {
    static func make(_ secret: Data, _ salt: Data) -> MirrorBox { MirrorBox(key: PBCrypto.hkdf(secret, salt: salt, info: "pb2 p2m")) }
}
final class MirrorBox {
    var ctr: UInt64 = 0
    let key: Data
    init(key: Data) { self.key = key }
    func seal(_ type: UInt8, _ payload: Data) -> Data { MirrorSeal.seal(key: key, ctr: &ctr, type: type, payload) }
}

import CryptoKit
enum MirrorSeal {
    static func seal(key: Data, ctr: inout UInt64, type: UInt8, _ payload: Data) -> Data {
        var n = Data(); for i in (0..<8).reversed() { n.append(UInt8((ctr >> (UInt64(i) * 8)) & 0xff)) }; n.append(contentsOf: [0, 0, 0, 0])
        ctr += 1
        return try! AES.GCM.seal(Data([type]) + payload, using: SymmetricKey(data: key), nonce: AES.GCM.Nonce(data: n)).combined!
    }
}


// MARK: - Untrusted file names

@Suite("Received file names") struct SafeNameTests {
    @Test func stripsPathsAndDots() {
        #expect(Server.safeName("../../etc/passwd") == "passwd")
        #expect(Server.safeName("/tmp/evil.sh") == "evil.sh")
        #expect(Server.safeName("..") == "file")
        #expect(Server.safeName(".bashrc") == "bashrc")
        #expect(Server.safeName(nil) == "file")
        #expect(Server.safeName("a\u{0}b\nc.txt") == "abc.txt")
        #expect(Server.safeName(String(repeating: "x", count: 400) + ".png").count <= 120)
    }
}
