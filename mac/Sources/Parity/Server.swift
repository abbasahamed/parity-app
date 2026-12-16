import Foundation
import Network
import CryptoKit
import Darwin

/// One connected phone (possibly not yet authenticated).
final class Peer {
    let conn: NWConnection
    var deviceId = ""
    var name = "Phone"
    var authed = false
    var keys: SessionKeys?
    var pair: (secret: Data, pubP: Data, pubM: Data, id: String, name: String)?
    var battery: Int?
    var charging = false
    var nextOut = 1
    var nextRid = 1
    var pending: [Int: (Result<[String: Any], Error>) -> Void] = [:]
    var incoming: [Int: (handle: FileHandle, url: URL)] = [:]
    var inTotal: [Int: Int64] = [:]
    var inDone: [Int: Int64] = [:]
    var lastInTick = Date.distantPast
    var inName: [Int: String] = [:]
    var lastRx = Date()
    var pairVia = "code"
    init(_ c: NWConnection) { conn = c }
}

struct BridgeError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Paired devices (id -> name + 32-byte secret), kept in UserDefaults.
struct DeviceStore {
    private let key = "pairedDevices2"
    private var all: [String: [String: String]] {
        get { UserDefaults.standard.dictionary(forKey: key) as? [String: [String: String]] ?? [:] }
        nonmutating set { UserDefaults.standard.set(newValue, forKey: key) }
    }
    func secret(for id: String) -> Data? { all[id]?["secret"].flatMap { Data(base64Encoded: $0) } }
    func save(id: String, name: String, secret: Data) { var a = all; a[id] = ["name": name, "secret": secret.base64EncodedString()]; all = a }
    func clear() { all = [:] }
    var count: Int { all.count }
}

/// WebSocket server. Everything runs on the main queue, so no locking is needed.
final class Server {
    // PARITY_PORT / PARITY_NO_BONJOUR let automated tests run beside the real app without being visible to the real phone.
    static let port: UInt16 = UInt16(ProcessInfo.processInfo.environment["PARITY_PORT"] ?? "") ?? 8788
    static let receiveDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads/Parity")

    private var listener: NWListener?
    private(set) var peers: [Peer] = []
    // PARITY_CODE pins the first pairing code (for automated tests only).
    private(set) var code = ProcessInfo.processInfo.environment["PARITY_CODE"] ?? Server.makeCode()
    private var failedAttempts = 0
    private var qrFailures = 0
    /// 128-bit one-time secret shown as a QR code. Unlike the 6-digit code it cannot be brute-forced offline.
    // PARITY_QR pins the QR secret (automated tests only).
    private(set) var qrToken = ProcessInfo.processInfo.environment["PARITY_QR"] ?? Server.makeToken()
    private var qrIssued = Date()
    let store = DeviceStore()
    private var heartbeat: Timer?

    var onChange: (() -> Void)?
    var onClip: ((String) -> Void)?
    var onNotif: (([String: Any]) -> Void)?
    var onNotifGone: ((String) -> Void)?
    var onNotifSync: (([String]) -> Void)?
    var onNotifOpened: ((Bool) -> Void)?
    var onFile: ((URL, [String: Any]) -> Void)?
    var onNotice: ((String, String) -> Void)?
    var onError: ((String) -> Void)?
    /// Progress of every file transfer (both directions).
    var onTransfer: ((Transfer) -> Void)?
    /// Any other phone->Mac event (sms.new, call.state, media.new, alarm.next …).
    var onEvent: ((Peer, String, [String: Any]) -> Void)?

    var connected: [Peer] { peers.filter { $0.authed } }

    static func makeCode() -> String { String(format: "%06d", Int.random(in: 0...999_999)) }
    static func makeToken() -> String { PBCrypto.random(16).map { String(format: "%02x", $0) }.joined() }

    /// This Mac's private IPv4 addresses (what the phone can reach), Wi-Fi first.
    static func localIPv4s() -> [String] {
        var out: [(String, String)] = []
        var ifap: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifap) == 0, let first = ifap else { return [] }
        defer { freeifaddrs(ifap) }
        var p: UnsafeMutablePointer<ifaddrs>? = first
        while let i = p {
            let f = i.pointee
            if let a = f.ifa_addr, a.pointee.sa_family == UInt8(AF_INET), (f.ifa_flags & UInt32(IFF_UP)) != 0, (f.ifa_flags & UInt32(IFF_LOOPBACK)) == 0 {
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(a, socklen_t(a.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                    let ip = String(cString: host), name = String(cString: f.ifa_name)
                    if ip.hasPrefix("192.168.") || ip.hasPrefix("10.") || ip.hasPrefix("172.") { out.append((name, ip)) }
                }
            }
            p = f.ifa_next
        }
        return out.sorted { $0.0 < $1.0 }.map { $0.1 }
    }

    /// Contents of the pairing QR code: parity://pair?h=<ips>&p=<port>&n=<mac name>&c=<128-bit token>
    var pairingURL: String {
        var c = URLComponents(); c.scheme = "parity"; c.host = "pair"
        c.queryItems = [URLQueryItem(name: "h", value: Server.localIPv4s().joined(separator: ",")),
                        URLQueryItem(name: "p", value: String(Server.port)),
                        URLQueryItem(name: "n", value: macName),
                        URLQueryItem(name: "c", value: qrToken)]
        return c.string ?? ""
    }

    func rotateToken() { qrToken = Server.makeToken(); qrIssued = Date(); qrFailures = 0; onChange?() }
    var macName: String { Host.current().localizedName ?? "Mac" }

    func start() {
        do {
            let params = NWParameters.tcp
            let ws = NWProtocolWebSocket.Options()
            ws.autoReplyPing = true
            ws.maximumMessageSize = 16 * 1024 * 1024
            params.defaultProtocolStack.applicationProtocols.insert(ws, at: 0)
            let l = try NWListener(using: params, on: NWEndpoint.Port(rawValue: Server.port)!)
            if ProcessInfo.processInfo.environment["PARITY_NO_BONJOUR"] == nil { l.service = NWListener.Service(name: macName, type: "_parity._tcp") }
            l.newConnectionHandler = { [weak self] c in self?.accept(c) }
            l.stateUpdateHandler = { [weak self] st in
                if case .failed(let e) = st { self?.onError?("Server failed: \(e)") }
            }
            l.start(queue: .main)
            listener = l
            heartbeat?.invalidate()
            heartbeat = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in self?.beat() }
        } catch {
            onError?("Could not start server: \(error)")
        }
    }

    func regenerateCode() { code = Server.makeCode(); failedAttempts = 0; rotateToken() }

    /// Every 15 s: ping the phone, drop connections that went silent (phone asleep, Wi-Fi gone) and expire old QR codes.
    private func beat() {
        for p in connected {
            if Date().timeIntervalSince(p.lastRx) > 50 { drop(p) } else { send(p, ["t": "ping"]) }
        }
        if Date().timeIntervalSince(qrIssued) > 600 { rotateToken() }
    }

    // MARK: connections

    private func accept(_ c: NWConnection) {
        // Anyone on the LAN can connect: cap half-open connections so a flood can't exhaust the server.
        if peers.filter({ !$0.authed }).count >= 6 { c.cancel(); return }
        let p = Peer(c)
        peers.append(p)
        c.stateUpdateHandler = { [weak self, weak p] st in
            guard let self, let p else { return }
            switch st {
            case .failed, .cancelled: self.drop(p)
            default: break
            }
        }
        c.start(queue: .main)
        receive(p)
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self, weak p] in
            if let p, !p.authed { self?.close(p) }
        }
    }

    private func receive(_ p: Peer) {
        p.conn.receiveMessage { [weak self, weak p] data, ctx, _, err in
            guard let self, let p else { return }
            if err != nil { self.drop(p); return }
            if let meta = ctx?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata {
                switch meta.opcode {
                case .text:
                    // plaintext frames exist only for the handshake
                    if !p.authed, let d = data, d.count < 4096,
                       let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] { self.handshake(p, o) }
                    else { self.drop(p); return }
                case .binary:
                    guard let d = data, let k = p.keys, let f = k.open(d) else { self.drop(p); return }
                    p.lastRx = Date()
                    if !p.authed { self.finishHello(p) }
                    if f.type == 0, let o = try? JSONSerialization.jsonObject(with: f.payload) as? [String: Any] { self.handle(p, o) }
                    else if f.type == 1 { self.handleBinary(p, f.payload) }
                case .close:
                    self.drop(p); return
                default: break
                }
            }
            self.receive(p)
        }
    }

    private func drop(_ p: Peer) {
        guard let i = peers.firstIndex(where: { $0 === p }) else { return }
        peers.remove(at: i)
        for (idx, f) in p.incoming {
            try? f.handle.close()
            onTransfer?(Transfer(id: "in-\(ObjectIdentifier(p).hashValue)-\(idx)", name: p.inName[idx] ?? "file", total: p.inTotal[idx] ?? 0, done: p.inDone[idx] ?? 0, outgoing: false, finished: true, failed: true))
        }
        for (_, cb) in p.pending { cb(.failure(BridgeError(message: "Phone disconnected"))) }
        p.pending.removeAll()
        p.conn.cancel()
        onChange?()
    }

    func close(_ p: Peer) {
        p.conn.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [weak self] _ in self?.drop(p) })
    }

    // MARK: sending

    private func sendPlain(_ p: Peer, _ obj: [String: Any], then: (() -> Void)? = nil) {
        guard let d = try? JSONSerialization.data(withJSONObject: obj) else { return }
        let ctx = NWConnection.ContentContext(identifier: "t", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)])
        p.conn.send(content: d, contentContext: ctx, isComplete: true, completion: .contentProcessed { _ in then?() })
    }

    private func sendFrame(_ p: Peer, type: UInt8, _ payload: Data, then: (() -> Void)? = nil) {
        guard let k = p.keys, let f = k.seal(type: type, payload) else { return }
        let ctx = NWConnection.ContentContext(identifier: "b", metadata: [NWProtocolWebSocket.Metadata(opcode: .binary)])
        p.conn.send(content: f, contentContext: ctx, isComplete: true, completion: .contentProcessed { _ in then?() })
    }

    func send(_ p: Peer, _ obj: [String: Any], then: (() -> Void)? = nil) {
        guard let d = try? JSONSerialization.data(withJSONObject: obj) else { return }
        sendFrame(p, type: 0, d, then: then)
    }

    func broadcast(_ obj: [String: Any]) { for p in connected { send(p, obj) } }

    /// Request/response call to the phone. `op` examples: "sms.threads", "media.list".
    func request(_ p: Peer, _ op: String, _ args: [String: Any] = [:], timeout: TimeInterval = 30,
                 _ done: @escaping (Result<[String: Any], Error>) -> Void) {
        let rid = p.nextRid; p.nextRid += 1
        p.pending[rid] = done
        send(p, ["t": "req", "rid": rid, "op": op, "args": args])
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak p] in
            if let cb = p?.pending.removeValue(forKey: rid) { cb(.failure(BridgeError(message: "Timed out"))) }
        }
    }

    func sendFile(_ url: URL, to p: Peer, extra: [String: Any] = [:]) {
        guard p.authed, let h = try? FileHandle(forReadingFrom: url) else { return }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let idx = p.nextOut; p.nextOut += 1
        var start: [String: Any] = ["t": "file_start", "idx": idx, "name": url.lastPathComponent, "size": size]
        for (k, v) in extra { start[k] = v }
        send(p, start)
        let tid = "out-\(ObjectIdentifier(p).hashValue)-\(idx)"
        var sent: Int64 = 0
        let name = url.lastPathComponent
        onTransfer?(Transfer(id: tid, name: name, total: Int64(size), done: 0, outgoing: true))
        // Pipelined: the disk is read on a background queue and several 1 MiB frames are in flight at once,
        // so neither the disk nor a network round trip leaves the link idle (it used to send one 256 KB frame at a time).
        let readQ = DispatchQueue(label: "pb.file.read", qos: .userInitiated)
        let window = 8, chunkSize = 1 << 20
        var inflight = 0, reading = false, eof = false, over = false
        var lastTick = Date.distantPast
        func progress(force: Bool = false) {
            if force || Date().timeIntervalSince(lastTick) > 0.1 {
                lastTick = Date()
                onTransfer?(Transfer(id: tid, name: name, total: Int64(size), done: sent, outgoing: true))
            }
        }
        func abort() {
            guard !over else { return }
            over = true; try? h.close()
            onTransfer?(Transfer(id: tid, name: name, total: Int64(size), done: sent, outgoing: true, finished: true, failed: true))
        }
        func finishIfDone() {
            guard eof, inflight == 0, !over else { return }
            over = true; try? h.close()
            send(p, ["t": "file_end", "idx": idx]) { [weak self] in
                self?.onTransfer?(Transfer(id: tid, name: name, total: Int64(size), done: Int64(size), outgoing: true, finished: true))
                if extra["silent"] == nil { self?.onNotice?("Sent to \(p.name)", name) }
            }
        }
        func fill() {
            guard !over else { return }
            guard p.authed else { return abort() }
            guard !reading, !eof, inflight < window else { return }
            reading = true
            readQ.async {
                let chunk = h.readData(ofLength: chunkSize)
                DispatchQueue.main.async {
                    reading = false
                    guard !over else { return }
                    if chunk.isEmpty { eof = true; finishIfDone(); return }
                    var be = UInt32(idx).bigEndian
                    var d = Data(capacity: 4 + chunk.count)
                    d.append(Data(bytes: &be, count: 4)); d.append(chunk)
                    sent += Int64(chunk.count)
                    inflight += 1
                    self.sendFrame(p, type: 1, d) { inflight -= 1; progress(); fill(); finishIfDone() }
                    progress()
                    fill()
                }
            }
        }
        fill()
    }

    // MARK: handshake (plaintext, then keys)

    private func fail(_ p: Peer, _ msg: String) {
        sendPlain(p, ["t": "error", "msg": msg]) { [weak self] in self?.close(p) }
    }

    private func b64(_ o: [String: Any], _ k: String) -> Data? { (o[k] as? String).flatMap { Data(base64Encoded: $0) } }

    private func handshake(_ p: Peer, _ o: [String: Any]) {
        switch o["t"] as? String {
        case "pair1":
            guard p.keys == nil, p.pair == nil, let id = o["id"] as? String, let pubP = b64(o, "pub"), pubP.count == 65,
                  let peerKey = try? P256.KeyAgreement.PublicKey(x963Representation: pubP) else { return fail(p, "Bad pairing request") }
            let via = (o["via"] as? String) == "qr" ? "qr" : "code"
            if via == "qr", Date().timeIntervalSince(qrIssued) > 600 { rotateToken() }   // an expired QR is as good as a wrong one
            p.pairVia = via
            let priv = P256.KeyAgreement.PrivateKey()
            let pubM = priv.publicKey.x963Representation
            guard let z = try? priv.sharedSecretFromKeyAgreement(with: peerKey) else { return fail(p, "Bad key") }
            let raw = z.withUnsafeBytes { Data($0) }
            // The one-time code is mixed into the secret: a wrong code yields a different secret and the proof fails.
            let secret = PBCrypto.hkdf(raw, salt: Data((via == "qr" ? qrToken : code).utf8), info: "pb2 secret")
            p.pair = (secret, pubP, pubM, id, (o["name"] as? String) ?? "Phone")
            sendPlain(p, ["t": "pair2", "pub": pubM.base64EncodedString(), "mac": macName])
        case "pair3":
            guard let st = p.pair, let proof = b64(o, "proof") else { return fail(p, "Bad pairing request") }
            let expect = PBCrypto.hmac(st.secret, Data("p".utf8), st.pubP, st.pubM)
            guard PBCrypto.equal(expect, proof) else {
                if p.pairVia == "qr" {
                    qrFailures += 1
                    if qrFailures >= 5 { rotateToken() }
                    return fail(p, "This QR code is out of date. Scan the new one on your Mac.")
                }
                failedAttempts += 1
                if failedAttempts >= 5 { code = Server.makeCode(); failedAttempts = 0; onChange?() }
                return fail(p, "Wrong pairing code")
            }
            store.save(id: st.id, name: st.name, secret: st.secret)
            p.deviceId = st.id; p.name = st.name
            sendPlain(p, ["t": "pair4", "proof": PBCrypto.hmac(st.secret, Data("m".utf8), st.pubM, st.pubP).base64EncodedString(), "mac": macName])
            p.keys = SessionKeys(secret: st.secret, salt: st.pubP + st.pubM)
            p.pair = nil; p.authed = true
            code = Server.makeCode(); failedAttempts = 0; rotateToken()
            onNotice?("Phone paired", p.name)
            onChange?()
        case "hello":
            guard p.keys == nil, let id = o["id"] as? String, id.count <= 64, let np = b64(o, "np"), np.count == 16, let secret = store.secret(for: id) else { return fail(p, "Not paired") }
            let nm = PBCrypto.random(16)
            p.deviceId = id; p.name = (o["name"] as? String) ?? "Phone"
            p.keys = SessionKeys(secret: secret, salt: np + nm)   // authed once the first valid frame arrives
            sendPlain(p, ["t": "hello2", "nm": nm.base64EncodedString(),
                          "proof": PBCrypto.hmac(secret, Data("m".utf8), np, nm).base64EncodedString(), "mac": macName])
        default: break
        }
    }

    private func finishHello(_ p: Peer) {
        p.authed = true
        for other in peers where other !== p && other.deviceId == p.deviceId && other.authed { close(other) }
        onChange?()
    }

    // MARK: receiving (encrypted)

    private func handle(_ p: Peer, _ o: [String: Any]) {
        guard let t = o["t"] as? String else { return }
        switch t {
        case "ready", "pong": break
        case "ping": send(p, ["t": "pong"])
        case "res":
            if let rid = o["rid"] as? Int, let cb = p.pending.removeValue(forKey: rid) {
                if let e = o["err"] as? String { cb(.failure(BridgeError(message: e))) }
                else { cb(.success((o["data"] as? [String: Any]) ?? [:])) }
            }
        case "clip": if let s = o["text"] as? String { onClip?(s) }
        case "notif": onNotif?(o.merging(["device": p.name]) { a, _ in a })
        case "notif_sync": onNotifSync?((o["keys"] as? [Any])?.compactMap { $0 as? String } ?? [])
        case "notif_open_res": onNotifOpened?((o["ok"] as? Bool) ?? false)
        case "notif_gone": if let k = o["key"] as? String { onNotifGone?(k) }
        case "battery":
            p.battery = o["level"] as? Int; p.charging = (o["charging"] as? Bool) ?? false; onChange?()
            onEvent?(p, t, o)
        case "file_start":
            guard let idx = o["idx"] as? Int else { return }
            guard p.incoming.count < 16 else { return }
            let name = Server.safeName(o["name"] as? String)
            // files the Mac asked for (gallery "save") go to a cache folder instead of Downloads
            let dir = (o["cache"] as? Bool) == true ? Server.cacheDir : Server.receiveDir
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = (o["cache"] as? Bool) == true ? dir.appendingPathComponent(name) : uniqueURL(dir, name)
            FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
            if (o["cache"] as? Bool) != true { Server.quarantine(url) }
            if let h = try? FileHandle(forWritingTo: url) {
                p.incoming[idx] = (h, url); fileMeta[ObjectIdentifier(p).hashValue ^ idx] = o
                p.inTotal[idx] = Int64((o["size"] as? NSNumber)?.int64Value ?? 0); p.inDone[idx] = 0; p.inName[idx] = name
                if (o["silent"] as? Bool) != true { onTransfer?(Transfer(id: "in-\(ObjectIdentifier(p).hashValue)-\(idx)", name: name, total: p.inTotal[idx] ?? 0, done: 0, outgoing: false)) }
            }
        case "file_end":
            if let idx = o["idx"] as? Int, let f = p.incoming.removeValue(forKey: idx) {
                try? f.handle.close()
                let meta = fileMeta.removeValue(forKey: ObjectIdentifier(p).hashValue ^ idx) ?? [:]
                if (meta["silent"] as? Bool) != true {
                    let total = p.inTotal[idx] ?? 0
                    onTransfer?(Transfer(id: "in-\(ObjectIdentifier(p).hashValue)-\(idx)", name: p.inName[idx] ?? f.url.lastPathComponent, total: total, done: p.inDone[idx] ?? total, outgoing: false, finished: true))
                }
                p.inTotal[idx] = nil; p.inDone[idx] = nil; p.inName[idx] = nil
                onFile?(f.url, meta)
            }
        default: onEvent?(p, t, o)
        }
    }

    private var fileMeta: [Int: [String: Any]] = [:]

    static var cacheDir: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Parity")
    }

    private func handleBinary(_ p: Peer, _ d: Data) {
        guard p.authed, d.count >= 4 else { return }
        let idx = Int(d.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) })
        if let f = p.incoming[idx] {
            try? f.handle.write(contentsOf: d.dropFirst(4))
            p.inDone[idx, default: 0] += Int64(d.count - 4)
            let nowT = Date()
            if nowT.timeIntervalSince(p.lastInTick) > 0.1, let total = p.inTotal[idx], let name = p.inName[idx], (fileMeta[ObjectIdentifier(p).hashValue ^ idx]?["silent"] as? Bool) != true {
                p.lastInTick = nowT
                onTransfer?(Transfer(id: "in-\(ObjectIdentifier(p).hashValue)-\(idx)", name: name, total: total, done: p.inDone[idx] ?? 0, outgoing: false))
            }
        }
    }

    /// A file name from the network is untrusted: drop any path, leading dots, control characters and absurd lengths.
    static func safeName(_ raw: String?) -> String {
        var n = ((raw ?? "") as NSString).lastPathComponent
        n = String(n.unicodeScalars.filter { $0.value >= 32 && $0.value != 127 && $0 != ":" && $0 != "\\" })
        while n.hasPrefix(".") { n.removeFirst() }
        n = n.trimmingCharacters(in: .whitespaces)
        if n.isEmpty { return "file" }
        if n.count > 120 { let ext = (n as NSString).pathExtension; n = String(n.prefix(100)) + (ext.isEmpty || ext.count > 12 ? "" : "." + ext) }
        return n
    }

    /// Mark a received file as downloaded from outside so Gatekeeper checks it before it ever runs.
    static func quarantine(_ url: URL) {
        let v = "0081;\(String(Int(Date().timeIntervalSince1970), radix: 16));Parity;"
        _ = v.withCString { setxattr(url.path, "com.apple.quarantine", $0, strlen($0), 0, 0) }
    }

    private func uniqueURL(_ dir: URL, _ name: String) -> URL {
        var url = dir.appendingPathComponent(name), i = 1
        let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        while FileManager.default.fileExists(atPath: url.path) {
            url = dir.appendingPathComponent(ext.isEmpty ? "\(base) (\(i))" : "\(base) (\(i)).\(ext)"); i += 1
        }
        return url
    }
}
