import Foundation
import SQLite3

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Local cache on the Mac (SQLite, WAL). Everything the app shows is loaded from here first, so the UI is instant and
/// still works while the phone is asleep; a sync from the phone then refreshes it.
/// Not thread-safe: use from the main thread only (all callers do).
final class Store {
    private var db: OpaquePointer?
    let path: String

    /// `path == ":memory:"` gives a throw-away database (used by tests).
    init(path: String) {
        self.path = path
        if path != ":memory:" {
            try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        if sqlite3_open(path, &db) != SQLITE_OK { print("[store] cannot open \(path)"); db = nil; return }
        if path != ":memory:" { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path) }   // message cache: owner only
        exec("PRAGMA journal_mode=WAL")
        exec("PRAGMA synchronous=NORMAL")
        migrate()
    }

    deinit { if let db { sqlite3_close(db) } }

    static var defaultPath: String {
        Server.cacheDir.deletingLastPathComponent().appendingPathComponent("Parity").appendingPathComponent("cache.sqlite").path
    }

    // MARK: low level

    @discardableResult
    func exec(_ sql: String) -> Bool {
        guard let db else { return false }
        var err: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &err)
        if rc != SQLITE_OK { print("[store] \(String(cString: err!)) in: \(sql.prefix(80))"); sqlite3_free(err) }
        return rc == SQLITE_OK
    }

    private func run(_ sql: String, _ args: [Any?] = [], row: ((OpaquePointer) -> Void)? = nil) {
        guard let db else { return }
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK, let st else {
            print("[store] prepare failed: \(String(cString: sqlite3_errmsg(db))) in: \(sql.prefix(80))"); return
        }
        defer { sqlite3_finalize(st) }
        for (i, a) in args.enumerated() {
            let n = Int32(i + 1)
            switch a {
            case let v as String: sqlite3_bind_text(st, n, v, -1, SQLITE_TRANSIENT)
            case let v as Int: sqlite3_bind_int64(st, n, Int64(v))
            case let v as Int64: sqlite3_bind_int64(st, n, v)
            case let v as Double: sqlite3_bind_double(st, n, v)
            case let v as Bool: sqlite3_bind_int(st, n, v ? 1 : 0)
            default: sqlite3_bind_null(st, n)
            }
        }
        while true {
            let rc = sqlite3_step(st)
            if rc == SQLITE_ROW { row?(st) } else {
                if rc != SQLITE_DONE { print("[store] step failed: \(String(cString: sqlite3_errmsg(db)))") }
                break
            }
        }
    }

    private func text(_ st: OpaquePointer, _ i: Int32) -> String { sqlite3_column_text(st, i).map { String(cString: $0) } ?? "" }

    func transaction(_ body: () -> Void) { exec("BEGIN"); body(); exec("COMMIT") }

    private func migrate() {
        var version = 0
        run("PRAGMA user_version") { version = Int(sqlite3_column_int($0, 0)) }
        if version < 1 {
            exec("""
            CREATE TABLE IF NOT EXISTS kv(k TEXT PRIMARY KEY, v TEXT);
            CREATE TABLE IF NOT EXISTS threads(id TEXT PRIMARY KEY, date INTEGER, json TEXT);
            CREATE TABLE IF NOT EXISTS messages(id TEXT PRIMARY KEY, thread TEXT, date INTEGER, json TEXT);
            CREATE INDEX IF NOT EXISTS messages_thread ON messages(thread, date);
            CREATE VIRTUAL TABLE IF NOT EXISTS msg_fts USING fts5(body, id UNINDEXED, thread UNINDEXED, tokenize='unicode61 remove_diacritics 2');
            CREATE TABLE IF NOT EXISTS calls(id TEXT PRIMARY KEY, date INTEGER, json TEXT);
            CREATE TABLE IF NOT EXISTS media(id TEXT PRIMARY KEY, date INTEGER, bucket TEXT, json TEXT);
            CREATE INDEX IF NOT EXISTS media_date ON media(date);
            CREATE TABLE IF NOT EXISTS clips(id TEXT PRIMARY KEY, date INTEGER, kind TEXT, body TEXT, path TEXT, pinned INTEGER, from_phone INTEGER);
            PRAGMA user_version = 1;
            """)
        }
    }

    // MARK: key/value

    func get(_ k: String) -> String? { var r: String?; run("SELECT v FROM kv WHERE k=?", [k]) { r = self.text($0, 0) }; return r }
    func set(_ k: String, _ v: String) { run("INSERT OR REPLACE INTO kv(k,v) VALUES(?,?)", [k, v]) }

    // MARK: JSON helpers

    private func enc<T: Encodable>(_ v: T) -> String { (try? JSONEncoder().encode(v)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}" }
    private func dec<T: Decodable>(_ s: String) -> T? { s.data(using: .utf8).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
    private func ms(_ d: Date) -> Int64 { Int64(d.timeIntervalSince1970 * 1000) }

    // MARK: threads

    func replaceThreads(_ items: [SmsThread]) {
        transaction {
            run("DELETE FROM threads")
            for t in items { run("INSERT OR REPLACE INTO threads(id,date,json) VALUES(?,?,?)", [t.id, ms(t.date), enc(t)]) }
        }
    }
    func loadThreads() -> [SmsThread] {
        var out: [SmsThread] = []
        run("SELECT json FROM threads ORDER BY date DESC") { if let t: SmsThread = self.dec(self.text($0, 0)) { out.append(t) } }
        return out
    }

    // MARK: messages

    func saveMessages(_ items: [SmsMessage]) {
        transaction {
            for m in items where !m.id.hasPrefix("local-") {
                run("INSERT OR REPLACE INTO messages(id,thread,date,json) VALUES(?,?,?,?)", [m.id, m.thread, ms(m.date), enc(m)])
                run("DELETE FROM msg_fts WHERE id=?", [m.id])
                if !m.body.isEmpty { run("INSERT INTO msg_fts(body,id,thread) VALUES(?,?,?)", [m.body, m.id, m.thread]) }
            }
        }
    }
    func loadMessages(thread: String, limit: Int = 500) -> [SmsMessage] {
        var out: [SmsMessage] = []
        run("SELECT json FROM messages WHERE thread=? ORDER BY date DESC LIMIT ?", [thread, limit]) {
            if let m: SmsMessage = self.dec(self.text($0, 0)) { out.append(m) }
        }
        return out.reversed()
    }
    func messageCount() -> Int { var n = 0; run("SELECT COUNT(*) FROM messages") { n = Int(sqlite3_column_int64($0, 0)) }; return n }

    /// Turns free text into a safe FTS5 prefix query: `ra mo` -> `"ra"* "mo"*`.
    static func ftsQuery(_ q: String) -> String? {
        let tokens = q.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        guard !tokens.isEmpty else { return nil }
        return tokens.map { "\"\($0)\"*" }.joined(separator: " ")
    }

    func searchMessages(_ q: String, limit: Int = 60) -> [SmsMessage] {
        guard let fq = Store.ftsQuery(q) else { return [] }
        var out: [SmsMessage] = []
        run("""
            SELECT m.json FROM msg_fts f JOIN messages m ON m.id = f.id
            WHERE msg_fts MATCH ? ORDER BY m.date DESC LIMIT ?
            """, [fq, limit]) { if let m: SmsMessage = self.dec(self.text($0, 0)) { out.append(m) } }
        return out
    }

    // MARK: calls

    func replaceCalls(_ items: [CallEntry]) {
        transaction {
            run("DELETE FROM calls")
            for c in items { run("INSERT OR REPLACE INTO calls(id,date,json) VALUES(?,?,?)", [c.id, ms(c.date), enc(c)]) }
        }
    }
    func loadCalls() -> [CallEntry] {
        var out: [CallEntry] = []
        run("SELECT json FROM calls ORDER BY date DESC") { if let c: CallEntry = self.dec(self.text($0, 0)) { out.append(c) } }
        return out
    }

    // MARK: media index

    func saveMedia(_ items: [MediaItem], bucket: String) {
        transaction {
            for m in items { run("INSERT OR REPLACE INTO media(id,date,bucket,json) VALUES(?,?,?,?)", [m.id, ms(m.date), bucket, enc(m)]) }
        }
    }
    func clearMedia(bucket: String) { run("DELETE FROM media WHERE bucket=?", [bucket]) }
    func loadMedia(bucket: String, limit: Int = 600) -> [MediaItem] {
        var out: [MediaItem] = []
        run("SELECT json FROM media WHERE bucket=? ORDER BY date DESC LIMIT ?", [bucket, limit]) {
            if let m: MediaItem = self.dec(self.text($0, 0)) { out.append(m) }
        }
        return out
    }

    // MARK: clipboard history

    func saveClip(_ c: ClipItem) {
        run("INSERT OR REPLACE INTO clips(id,date,kind,body,path,pinned,from_phone) VALUES(?,?,?,?,?,?,?)",
            [c.id.uuidString, ms(c.date), c.imagePath == nil ? "text" : "image", c.text, c.imagePath, c.pinned, c.fromPhone])
    }
    func deleteClip(_ id: UUID) { run("DELETE FROM clips WHERE id=?", [id.uuidString]) }
    func clearClips(keepPinned: Bool = true) { run(keepPinned ? "DELETE FROM clips WHERE pinned=0" : "DELETE FROM clips") }
    func loadClips(limit: Int = 300) -> [ClipItem] {
        var out: [ClipItem] = []
        run("SELECT id,date,body,path,pinned,from_phone FROM clips ORDER BY pinned DESC, date DESC LIMIT ?", [limit]) { st in
            let path = self.text(st, 3)
            out.append(ClipItem(id: UUID(uuidString: self.text(st, 0)) ?? UUID(), text: self.text(st, 2),
                                date: Date(timeIntervalSince1970: Double(sqlite3_column_int64(st, 1)) / 1000),
                                fromPhone: sqlite3_column_int(st, 5) != 0, imagePath: path.isEmpty ? nil : path, pinned: sqlite3_column_int(st, 4) != 0))
        }
        return out
    }

    /// Wipes everything about the phone (used by "Forget phone").
    func wipe() {
        for t in ["threads", "messages", "msg_fts", "calls", "media", "kv"] { exec("DELETE FROM \(t)") }
    }
}
