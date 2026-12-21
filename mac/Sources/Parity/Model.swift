import SwiftUI
import AppKit
import UserNotifications

// MARK: - Model

/// All UI state. Everything runs on the main thread (the server delivers callbacks on the main queue).
/// The UI is fed from the SQLite cache first, then refreshed from the phone.
final class AppModel: ObservableObject {
    let server = Server()
    let store: Store
    let automations = AutomationEngine()

    // connection
    @Published var page: Page = .home
    @Published var connected = false
    @Published var phoneName = ""
    @Published var battery: Int?
    @Published var charging = false
    @Published var code = ""
    @Published var paired = false
    @Published var lastError: String?
    @Published var pageErrors: [Page: String] = [:]
    @Published var lastSeen: Date?
    @Published var showHelp = false
    @Published var showPalette = false
    @Published var sidebarOpen = true
    func toggleSidebar() { withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) { sidebarOpen.toggle() } }
    /// Interface zoom (⌘+ / ⌘− / ⌘0), remembered between launches.
    @Published var zoom: Double = { let z = UserDefaults.standard.double(forKey: "uiZoom"); return z >= 0.7 && z <= 1.8 ? z : 1.0 }()
    func setZoom(_ z: Double) {
        let c = min(1.8, max(0.7, (z * 20).rounded() / 20))
        guard c != zoom else { return }
        zoom = c; UserDefaults.standard.set(c, forKey: "uiZoom")
        flashToast(c == 1 ? "Actual size" : "Zoom \(Int((c * 100).rounded()))%", icon: "textformat.size")
    }
    @Published var showShortcuts = false
    @Published var flash: Flash?
    private var flashGen = 0
    /// Brief confirmation toast ("Copied", "Saved") that dismisses itself.
    func flashToast(_ text: String, icon: String = "checkmark.circle.fill") {
        flashGen += 1; let g = flashGen
        withAnimation(.easeOut(duration: 0.25)) { flash = Flash(text: text, icon: icon) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [weak self] in
            guard let self, self.flashGen == g else { return }
            withAnimation(.easeIn(duration: 0.25)) { self.flash = nil }
        }
    }

    // messages
    @Published var threads: [SmsThread] = []
    @Published var messages: [String: [SmsMessage]] = [:]
    @Published var selectedThread: String?
    @Published var pinned: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "pinnedThreads") ?? [])
    @Published var muted: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "mutedThreads") ?? [])
    @Published var forcedUnread: Set<String> = []
    @Published var searchResults: [SmsMessage] = []

    // calls
    @Published var calls: [CallEntry] = []
    @Published var contacts: [PhoneContact] = []
    @Published var callState: CallState?

    // photos
    @Published var media: [MediaItem] = []
    @Published var mediaLoading = false
    @Published var albums: [Album] = []
    @Published var selectedAlbum: Album?
    @Published var mediaDone = false
    @Published var selecting = false
    @Published var selectedMedia: Set<String> = []
    @Published var bulk: (done: Int, total: Int)?

    // misc
    @Published var notifications: [NotifItem] = []
    @Published var clipboard: [ClipItem] = []
    @Published var nextAlarm: Date?
    @Published var received: [URL] = []
    @Published var transfers: [Transfer] = []
    @Published var status: PhoneStatus?
    @Published var location: PhoneLocation?
    @Published var ringing = false
    @Published var locating = false
    @Published var rules: [AutoRule] = []
    @Published var autoCopyCodes = UserDefaults.standard.object(forKey: "autoCopyCodes") as? Bool ?? false
    @Published var syncClip = UserDefaults.standard.object(forKey: "syncClip") as? Bool ?? true
    @Published var mirror = UserDefaults.standard.object(forKey: "mirror") as? Bool ?? true

    private var lastPB = NSPasteboard.general.changeCount
    private var mediaWaiters: [String: [(URL?) -> Void]] = [:]
    private var thumbCache = NSCache<NSString, NSImage>()
    private var thumbWaiters: [String: [(NSImage?) -> Void]] = [:]
    private var thumbQueue: [String] = []
    private var thumbInflight = 0
    private var photoCache = NSCache<NSString, NSImage>()
    private var photoPending: Set<String> = []
    private var recentSms: [(text: String, at: Date)] = []
    private var recentNotif: [(text: String, at: Date)] = []
    private var prefetching = false
    private var didAutoSelect = false
    private var alerted20 = false, alerted10 = false
    private var tick = 0
    var canNotify: Bool { Bundle.main.bundleIdentifier != nil }
    var phone: Peer? { server.connected.first }
    var pairingURL: String { server.pairingURL }

    init() {
        let path = ProcessInfo.processInfo.environment["PARITY_DB"] ?? Store.defaultPath
        store = Store(path: path)
        threads = store.loadThreads()
        calls = store.loadCalls()
        media = store.loadMedia(bucket: "")
        clipboard = store.loadClips()
        selectedThread = threads.first?.id
        didAutoSelect = selectedThread != nil
        rules = automations.rules
        if let s = store.get("lastSeen"), let t = Double(s) { lastSeen = Date(timeIntervalSince1970: t) }
        automations.onRun = { [weak self] r in self?.rules = self?.automations.rules ?? [] }
        NotificationCenter.default.addObserver(forName: .pbAutomationNotice, object: nil, queue: .main) { [weak self] n in
            self?.toast("Automation", (n.object as? String) ?? "")
        }
    }

    // MARK: lifecycle

    func start() {
        server.onChange = { [weak self] in self?.refreshConnection() }
        server.onError = { [weak self] m in self?.lastError = m }
        server.onNotice = { [weak self] t, b in self?.toast(t, b) }
        server.onFile = { [weak self] url, meta in self?.fileArrived(url, meta) }
        server.onClip = { [weak self] s in self?.clipFromPhone(s) }
        server.onNotif = { [weak self] o in self?.phoneNotification(o) }
        server.onTransfer = { [weak self] t in self?.transferUpdate(t) }
        server.onNotifSync = { [weak self] keys in
            DispatchQueue.main.async {
                guard let self else { return }
                let k = Set(keys)
                self.notifications.removeAll { !k.contains($0.id) }
                self.notifications.sort { $0.time > $1.time }
            }
        }
        server.onNotifOpened = { [weak self] ok in
            DispatchQueue.main.async {
                ok ? self?.flashToast("Opened on your phone", icon: "iphone") : self?.flashToast("Couldn't open it. Unlock the phone and try again", icon: "exclamationmark.circle.fill")
            }
        }
        server.onNotifGone = { [weak self] key in
            guard let self else { return }
            self.notifications.removeAll { $0.id == key }
            if self.canNotify { UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [key]) }
        }
        server.onEvent = { [weak self] _, t, o in self?.event(t, o) }
        server.start()
        refreshConnection()
        Timer.scheduledTimer(withTimeInterval: 0.7, repeats: true) { [weak self] _ in self?.pollClipboard() }
        Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in self?.slowTick() }
        try? FileManager.default.createDirectory(at: thumbDir, withIntermediateDirectories: true)
    }

    /// Every 4 s: phone status (every 20 s, or 8 s while the Phone page is open).
    private func slowTick() {
        tick += 1
        guard connected else { return }
        if page == .phone ? tick % 2 == 0 : tick % 5 == 0 { refreshStatus() }
    }

    private func refreshConnection() {
        let was = connected
        connected = !server.connected.isEmpty
        paired = server.store.count > 0
        code = server.code
        if let p = phone { phoneName = p.name; battery = p.battery; charging = p.charging }
        if connected && !was {
            pageErrors = [:]
            syncAll()
            automations.fire(.phoneConnected)
        }
        if !connected && was {
            callState = nil; CallPopup.shared.hide()
            lastSeen = Date(); store.set("lastSeen", String(Date().timeIntervalSince1970))
            status = nil; ringing = false
            automations.fire(.phoneDisconnected)
        }
        objectWillChange.send()
    }

    func syncAll() {
        refreshThreads(); refreshCalls(); refreshContacts(); refreshMedia(reset: true); refreshAlbums(); refreshAlarm(); refreshStatus()
    }

    // MARK: RPC helpers

    private static func page(for op: String) -> Page? {
        if op.hasPrefix("sms.") || op == "mms.part" { return op == "mms.part" ? nil : .messages }
        if op.hasPrefix("calls.") { return .calls }
        if op.hasPrefix("media.") { return op == "media.thumb" ? nil : .photos }
        if ["status", "audio.set", "dnd.set", "loc.get"].contains(op) { return .phone }
        if op.hasPrefix("alarm.") || op.hasPrefix("timer.") { return .alarms }
        return nil
    }

    /// Calls an op on the phone. Failures are shown on the page they belong to (permission problems, timeouts),
    /// and idempotent reads can retry once. `quiet` suppresses any error UI.
    func call(_ op: String, _ args: [String: Any] = [:], retry: Int = 0, quiet: Bool = false,
              fail: (() -> Void)? = nil, _ done: (([String: Any]) -> Void)? = nil) {
        guard let p = phone else { fail?(); return }
        server.request(p, op, args) { [weak self] r in
            guard let self else { return }
            switch r {
            case .success(let d):
                if let pg = Self.page(for: op) { self.pageErrors[pg] = nil }
                done?(d)
            case .failure(let e):
                if retry > 0 && self.connected {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
                        self?.call(op, args, retry: retry - 1, quiet: quiet, fail: fail, done)
                    }
                    return
                }
                fail?()
                guard !quiet else { return }
                let msg = e.localizedDescription
                if let pg = Self.page(for: op) {
                    if msg.hasPrefix("Allow ") { self.pageErrors[pg] = msg }
                    else if msg == "Timed out" { self.pageErrors[pg] = "Your phone didn't answer in time. It may be asleep or off Wi-Fi." }
                    else if msg == "Phone disconnected" { /* the offline banner already says so */ }
                    else { self.pageErrors[pg] = "\(msg)" }
                } else if msg != "Phone disconnected" { self.lastError = "\(op): \(msg)" }
            }
        }
    }

    private func num(_ v: Any?) -> Double { (v as? NSNumber)?.doubleValue ?? 0 }
    private func str(_ v: Any?) -> String { (v as? String) ?? "" }
    private func date(_ v: Any?) -> Date { Date(timeIntervalSince1970: num(v) / 1000) }
    private func items(_ d: [String: Any]) -> [[String: Any]] { (d["items"] as? [[String: Any]]) ?? [] }

    // MARK: messages

    func parseMessage(_ m: [String: Any]) -> SmsMessage {
        let parts = ((m["parts"] as? [[String: Any]]) ?? []).map { MsgPart(id: str($0["id"]), ct: str($0["ct"])) }
        return SmsMessage(id: str(m["id"]), thread: str(m["thread"]), address: str(m["address"]), sender: str(m["sender"]), body: str(m["body"]),
                          date: date(m["date"]), out: (m["out"] as? Bool) ?? false, mms: (m["mms"] as? Bool) ?? false, parts: parts)
    }

    func parseThread(_ t: [String: Any]) -> SmsThread {
        let ps = ((t["participants"] as? [[String: Any]]) ?? []).map { Participant(address: str($0["address"]), name: str($0["name"])) }
        return SmsThread(id: str(t["id"]), address: str(t["address"]), name: str(t["name"]), snippet: str(t["snippet"]),
                         date: date(t["date"]), unread: Int(num(t["unread"])), participants: ps)
    }

    /// Pinned conversations first, then newest.
    var orderedThreads: [SmsThread] {
        threads.filter { pinned.contains($0.id) } + threads.filter { !pinned.contains($0.id) }
    }

    func refreshThreads() {
        call("sms.threads", ["limit": 200], retry: 1) { [weak self] d in
            guard let self else { return }
            let new = self.items(d).map(self.parseThread)
            self.threads = new
            self.store.replaceThreads(new)
            if !self.didAutoSelect { self.didAutoSelect = true; if self.selectedThread == nil { self.selectedThread = new.first?.id } }
            self.prefetchHistory()
        }
    }

    /// Shows the cached conversation immediately, then refreshes from the phone.
    func loadMessages(_ thread: String) {
        if messages[thread] == nil { let cached = store.loadMessages(thread: thread); if !cached.isEmpty { messages[thread] = cached } }
        call("sms.messages", ["thread": thread, "limit": 300], retry: 1) { [weak self] d in
            guard let self else { return }
            let fresh = self.items(d).map(self.parseMessage)
            self.store.saveMessages(fresh)
            if let t = self.threads.first(where: { $0.id == thread }) { self.store.set("sync:\(thread)", String(Int64(t.date.timeIntervalSince1970 * 1000))) }
            // keep unsent local bubbles until the phone has them
            let pending = (self.messages[thread] ?? []).filter { p in p.id.hasPrefix("local-") && !fresh.contains { f in f.out && f.body == p.body && abs(f.date.timeIntervalSince(p.date)) < 120 } }
            self.messages[thread] = (self.store.loadMessages(thread: thread) + pending).sorted { $0.date < $1.date }
        }
    }

    /// Pulls recent history for the newest conversations in the background so search works across everything, offline.
    func prefetchHistory() {
        guard !prefetching, connected else { return }
        let next = threads.prefix(120).first { t in
            (Double(store.get("sync:\(t.id)") ?? "0") ?? 0) < t.date.timeIntervalSince1970 * 1000
        }
        guard let t = next else { return }
        prefetching = true
        call("sms.messages", ["thread": t.id, "limit": 300], quiet: true, fail: { [weak self] in
            self?.prefetching = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 30) { self?.prefetchHistory() }
        }) { [weak self] d in
            guard let self else { return }
            self.store.saveMessages(self.items(d).map(self.parseMessage))
            self.store.set("sync:\(t.id)", String(Int64(t.date.timeIntervalSince1970 * 1000)))
            self.prefetching = false
            DispatchQueue.main.async { self.prefetchHistory() }
        }
    }

    func runSearch(_ q: String) {
        searchResults = q.trimmingCharacters(in: .whitespaces).count < 2 ? [] : store.searchMessages(q)
    }

    func sendSMS(to address: String, body: String, thread: String?) {
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let localId = "local-\(UUID())"
        if let t = thread {
            messages[t, default: []].append(SmsMessage(id: localId, thread: t, address: address, body: text, date: Date(), out: true, mms: false))
        }
        var args: [String: Any] = ["address": address, "body": text]
        if let t = thread { args["thread"] = t }
        call("sms.send", args, fail: { [weak self] in self?.markFailed(thread, localId) }) { [weak self] _ in
            self?.refreshThreads()
            if let t = thread { self?.loadMessages(t) }
        }
    }

    private func markFailed(_ thread: String?, _ id: String) {
        guard let t = thread, let i = messages[t]?.firstIndex(where: { $0.id == id }) else { return }
        messages[t]![i].failed = true
    }

    func retry(_ m: SmsMessage) {
        messages[m.thread]?.removeAll { $0.id == m.id }
        sendSMS(to: m.address, body: m.body, thread: m.thread)
    }

    /// Sends a photo for a conversation: the phone opens it in Google Messages, ready to send (Android doesn't let
    /// other apps send MMS silently).
    func sendPhoto(_ url: URL, to address: String) {
        guard connected else { lastError = "Connect your phone first"; return }
        for p in server.connected { server.sendFile(url, to: p, extra: ["mmsTo": address, "silent": false]) }
        toast("Photo sent to your phone", "Open Google Messages on the phone and tap Send.")
    }

    func togglePin(_ id: String) {
        if pinned.contains(id) { pinned.remove(id) } else { pinned.insert(id) }
        UserDefaults.standard.set(Array(pinned), forKey: "pinnedThreads")
    }
    func toggleMute(_ id: String) {
        if muted.contains(id) { muted.remove(id) } else { muted.insert(id) }
        UserDefaults.standard.set(Array(muted), forKey: "mutedThreads")
    }
    func markUnread(_ id: String) {
        forcedUnread.insert(id)
        if selectedThread == id { selectedThread = nil }
    }

    // MARK: contact photos and MMS pictures

    private func digits(_ s: String) -> String { String(s.filter(\.isNumber).suffix(10)) }
    private var photoDir: URL { Server.cacheDir.appendingPathComponent("photos") }
    private var partDir: URL { Server.cacheDir.appendingPathComponent("parts") }

    // MARK: logos (sender pictures and app icons that arrive with mirrored notifications)

    private var logoCache = NSCache<NSString, NSImage>()
    private var logoDir: URL { Server.cacheDir.appendingPathComponent("logos") }
    private func logoName(_ kind: String, _ key: String) -> String {
        let k = key.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
        return "\(kind)-\(k.prefix(80)).png"
    }
    private func saveLogos(_ o: [String: Any], title: String) {
        func put(_ b64: String, _ name: String) {
            guard !b64.isEmpty, let d = Data(base64Encoded: b64), NSImage(data: d) != nil else { return }
            try? FileManager.default.createDirectory(at: logoDir, withIntermediateDirectories: true)
            try? d.write(to: logoDir.appendingPathComponent(name)); logoCache.removeObject(forKey: name as NSString)
        }
        let pkg = str(o["pkg"])
        put(str(o["icon"]), logoName("app", pkg))
        if !title.isEmpty { put(str(o["pic"]), logoName("who", title)) }
        if !str(o["pic"]).isEmpty || !str(o["icon"]).isEmpty { NotificationCenter.default.post(name: .pbLogos, object: nil) }
    }
    private func logo(_ name: String) -> NSImage? {
        if let i = logoCache.object(forKey: name as NSString) { return i }
        guard let i = NSImage(contentsOf: logoDir.appendingPathComponent(name)) else { return nil }
        logoCache.setObject(i, forKey: name as NSString); return i
    }
    /// Picture of a sender (a brand logo for RCS business chats) learned from the phone's notifications.
    func senderLogo(_ title: String) -> NSImage? { logo(logoName("who", title)) }
    func appIcon(_ pkg: String) -> NSImage? { pkg.isEmpty ? nil : logo(logoName("app", pkg)) }

    func contactPhoto(_ address: String, _ done: @escaping (NSImage?) -> Void) {
        let key = digits(address)
        guard key.count >= 6 else { return done(nil) }
        if let img = photoCache.object(forKey: key as NSString) { return done(img) }
        let f = photoDir.appendingPathComponent("\(key).jpg")
        if let img = NSImage(contentsOf: f) { photoCache.setObject(img, forKey: key as NSString); return done(img) }
        if let t = store.get("nophoto:\(key)"), let ts = Double(t), Date().timeIntervalSince1970 - ts < 7 * 86400 { return done(nil) }
        guard connected, !photoPending.contains(key) else { return done(nil) }
        photoPending.insert(key)
        call("contact.photo", ["address": address], quiet: true, fail: { [weak self] in self?.photoPending.remove(key) }) { [weak self] d in
            guard let self else { return }
            self.photoPending.remove(key)
            if let b = d["jpg"] as? String, !b.isEmpty, let data = Data(base64Encoded: b), let img = NSImage(data: data) {
                try? FileManager.default.createDirectory(at: self.photoDir, withIntermediateDirectories: true)
                try? data.write(to: f)
                self.photoCache.setObject(img, forKey: key as NSString)
                done(img)
            } else {
                self.store.set("nophoto:\(key)", String(Date().timeIntervalSince1970))
                done(nil)
            }
        }
    }

    func partImage(_ part: MsgPart, size: Int = 720, _ done: @escaping (NSImage?) -> Void) {
        let key = "\(part.id)-\(size)"
        if let img = photoCache.object(forKey: key as NSString) { return done(img) }
        let f = partDir.appendingPathComponent("\(key).jpg")
        if let img = NSImage(contentsOf: f) { photoCache.setObject(img, forKey: key as NSString); return done(img) }
        guard connected else { return done(nil) }
        call("mms.part", ["id": part.id, "size": size], quiet: true, fail: { done(nil) }) { [weak self] d in
            guard let self, let b = d["jpg"] as? String, let data = Data(base64Encoded: b), let img = NSImage(data: data) else { return done(nil) }
            try? FileManager.default.createDirectory(at: self.partDir, withIntermediateDirectories: true)
            try? data.write(to: f)
            self.photoCache.setObject(img, forKey: key as NSString)
            done(img)
        }
    }

    func openPart(_ part: MsgPart) {
        partImage(part, size: 2000) { img in
            guard let img, let data = img.tiffRepresentation, let rep = NSBitmapImageRep(data: data),
                  let jpg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.9]) else { return }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("Parity-\(UUID().uuidString.prefix(6)).jpg")
            try? jpg.write(to: url)
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: calls

    func refreshCalls() {
        call("calls.log", ["limit": 150], retry: 1) { [weak self] d in
            guard let self else { return }
            self.calls = self.items(d).map {
                CallEntry(id: self.str($0["id"]), number: self.str($0["number"]), name: self.str($0["name"]), type: self.str($0["type"]),
                          date: self.date($0["date"]), duration: Int(self.num($0["duration"])))
            }
            self.store.replaceCalls(self.calls)
        }
    }
    /// Open the existing conversation with this number, or the new-message sheet if there isn't one yet.
    func openThread(for number: String) {
        let key = String(number.filter(\.isNumber).suffix(9))
        if !key.isEmpty, let t = threads.first(where: { !$0.group && String($0.address.filter(\.isNumber).suffix(9)) == key }) { selectedThread = t.id }
        else { DispatchQueue.main.async { NotificationCenter.default.post(name: .pbCompose, object: nil) } }
    }

    func refreshContacts() {
        call("contacts.list", [:], quiet: true) { [weak self] d in
            guard let self else { return }
            self.contacts = self.items(d).map { PhoneContact(id: self.str($0["id"]) + "|" + self.str($0["number"]), name: self.str($0["name"]), number: self.str($0["number"])) }
        }
    }
    func dial(_ number: String) { call("calls.dial", ["number": number]) }
    func answer() { call("calls.answer") }
    func decline() { call("calls.decline") }

    // MARK: unread / missed badges
    //
    // The phone's "unread" flags include months-old OTPs and spam, and the Mac never told the phone when you read something.
    // So the Mac keeps its own "seen" watermarks: a conversation counts as unread only if the phone says unread AND it
    // has newer activity than the last time you looked at it here (and is under 30 days old).

    private var seenThreads: [String: Double] {
        get { (UserDefaults.standard.dictionary(forKey: "seenThreads") as? [String: Double]) ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "seenThreads") }
    }
    private var callsSeenAt: Double {
        get { UserDefaults.standard.double(forKey: "callsSeenAt") }
        set { UserDefaults.standard.set(newValue, forKey: "callsSeenAt") }
    }

    func isUnread(_ t: SmsThread) -> Bool {
        if forcedUnread.contains(t.id) { return true }
        return t.unread > 0 && t.date > Date().addingTimeInterval(-30 * 86400) && t.date.timeIntervalSince1970 * 1000 > (seenThreads[t.id] ?? 0)
    }
    var unreadThreadCount: Int { threads.filter { isUnread($0) && !muted.contains($0.id) }.count }
    var missedCallCount: Int {
        let since = callsSeenAt > 0 ? callsSeenAt : Date().addingTimeInterval(-86400).timeIntervalSince1970 * 1000
        return calls.filter { $0.type == "missed" && $0.date.timeIntervalSince1970 * 1000 > since }.count
    }

    /// Call whenever the visible page, selected thread or data changes: whatever you are looking at counts as seen.
    func markVisibleSeen() {
        defer { DispatchQueue.main.async { self.objectWillChange.send() } }   // after the write, so badges redraw with the new value
        guard NSApp.isActive || NSApp.keyWindow?.isVisible == true else { return }
        if page == .messages, let id = selectedThread, let t = threads.first(where: { $0.id == id }) {
            var s = seenThreads; s[id] = t.date.timeIntervalSince1970 * 1000; seenThreads = s
            forcedUnread.remove(id)
        }
        if page == .calls, let newest = calls.first { callsSeenAt = max(callsSeenAt, newest.date.timeIntervalSince1970 * 1000) }
    }

    // MARK: photos

    var thumbDir: URL { Server.cacheDir.appendingPathComponent("thumbs") }

    func refreshMedia(reset: Bool) {
        guard !mediaLoading else { return }
        if reset { mediaDone = false }
        mediaLoading = true
        let before = reset ? 0 : (media.last.map { Int($0.date.timeIntervalSince1970 * 1000) } ?? 0)
        let bucket = selectedAlbum?.id ?? ""
        call("media.list", ["before": before, "limit": 120, "bucket": bucket], retry: reset ? 1 : 0, fail: { [weak self] in self?.mediaLoading = false }) { [weak self] d in
            guard let self, self.selectedAlbum?.id ?? "" == bucket else { self?.mediaLoading = false; return }
            let new = self.items(d).map {
                MediaItem(id: self.str($0["id"]), name: self.str($0["name"]), date: self.date($0["date"]), width: Int(self.num($0["w"])),
                          height: Int(self.num($0["h"])), video: ($0["video"] as? Bool) ?? false, duration: Int(self.num($0["duration"])),
                          size: Int(self.num($0["size"])))
            }
            if reset { self.media = new; self.store.clearMedia(bucket: bucket) }
            else { self.media.append(contentsOf: new.filter { n in !self.media.contains { $0.id == n.id } }) }
            self.store.saveMedia(new, bucket: bucket)
            if new.count < 120 { self.mediaDone = true }
            self.mediaLoading = false
        }
        // if the request is lost the flag must still clear
        DispatchQueue.main.asyncAfter(deadline: .now() + 35) { [weak self] in self?.mediaLoading = false }
    }

    private var mediaChangedTick = 0
    /// Re-reads the open list from the phone (drops deleted photos); waits if a load is still running.
    private func reloadMediaSoon(_ tries: Int = 6) {
        if mediaLoading, tries > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.reloadMediaSoon(tries - 1) }; return }
        let keep = selectedMedia
        refreshMedia(reset: true)
        selectedMedia = keep.filter { id in media.contains { $0.id == id } }
    }

    func refreshAlbums() {
        call("media.albums", retry: 1) { [weak self] d in
            guard let self else { return }
            self.albums = self.items(d).map { Album(id: self.str($0["id"]), name: self.str($0["name"]), count: Int(self.num($0["count"])), cover: self.str($0["cover"])) }
        }
    }

    func selectAlbum(_ a: Album?) {
        selectedAlbum = a
        media = store.loadMedia(bucket: a?.id ?? "")
        mediaDone = false; mediaLoading = false
        clearSelection()
        refreshMedia(reset: true)
    }

    func thumbnail(_ id: String, _ done: @escaping (NSImage?) -> Void) {
        if let img = thumbCache.object(forKey: id as NSString) { return done(img) }
        let f = thumbDir.appendingPathComponent("\(id).jpg")
        // Disk read + JPEG decode happen off the main thread, so scrolling never waits on them.
        Self.decodeQueue.async { [weak self] in
            let img = Self.decodeThumb(f)
            DispatchQueue.main.async {
                guard let self else { return }
                if let img { self.thumbCache.setObject(img, forKey: id as NSString); return done(img) }
                guard self.connected else { return done(nil) }
                self.thumbWaiters[id, default: []].append(done)
                if self.thumbWaiters[id]!.count == 1 { self.thumbQueue.append(id); self.pumpThumbs() }
            }
        }
    }

    private static let decodeQueue = DispatchQueue(label: "pb.thumb.decode", qos: .userInitiated, attributes: .concurrent)
    /// Decodes at display size immediately (not lazily on first draw, which stutters while scrolling).
    private static func decodeThumb(_ url: URL) -> NSImage? { decodeThumb(source: CGImageSourceCreateWithURL(url as CFURL, nil)) }
    private static func decodeThumb(data: Data) -> NSImage? { decodeThumb(source: CGImageSourceCreateWithData(data as CFData, nil)) }
    private static func decodeThumb(source: CGImageSource?) -> NSImage? {
        guard let source else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceShouldCacheImmediately: true,
                                     kCGImageSourceThumbnailMaxPixelSize: 480, kCGImageSourceCreateThumbnailWithTransform: true]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width / 2, height: cg.height / 2))
    }

    private func pumpThumbs() {
        while thumbInflight < 4, let id = thumbQueue.popLast() {   // newest-requested first = what is on screen
            thumbInflight += 1
            call("media.thumb", ["id": id, "size": 360], quiet: true) { [weak self] d in
                guard let self else { return }
                var img: NSImage?
                if let b = d["jpg"] as? String, let data = Data(base64Encoded: b) {
                    try? data.write(to: self.thumbDir.appendingPathComponent("\(id).jpg"))
                    img = Self.decodeThumb(data: data) ?? NSImage(data: data)
                    if let img { self.thumbCache.setObject(img, forKey: id as NSString) }
                }
                guard self.thumbWaiters[id] != nil else { return }   // already released by the timeout below
                for w in self.thumbWaiters.removeValue(forKey: id) ?? [] { w(img) }
                self.thumbInflight -= 1; self.pumpThumbs()
            }
            // a failed or lost request must free its slot too
            DispatchQueue.main.asyncAfter(deadline: .now() + 35) { [weak self] in
                guard let self, self.thumbWaiters[id] != nil else { return }
                for w in self.thumbWaiters.removeValue(forKey: id) ?? [] { w(nil) }
                self.thumbInflight = max(0, self.thumbInflight - 1); self.pumpThumbs()
            }
        }
    }

    /// Downloads the original and returns a local file URL.
    func cachedMedia(_ item: MediaItem) -> URL? {
        let t = Server.cacheDir.appendingPathComponent("full-\(item.id)-\(item.name)")
        return FileManager.default.fileExists(atPath: t.path) ? t : nil
    }

    func fullMedia(_ item: MediaItem, _ done: @escaping (URL?) -> Void) {
        let target = Server.cacheDir.appendingPathComponent("full-\(item.id)-\(item.name)")
        if FileManager.default.fileExists(atPath: target.path) { return done(target) }
        guard connected else { return done(nil) }
        mediaWaiters[item.id, default: []].append(done)
        if mediaWaiters[item.id]!.count == 1 {
            call("media.get", ["id": item.id], fail: { [weak self] in
                for w in self?.mediaWaiters.removeValue(forKey: item.id) ?? [] { w(nil) }
            })
            // never leave a waiter hanging if the phone goes quiet mid-transfer
            DispatchQueue.main.asyncAfter(deadline: .now() + 180) { [weak self] in
                for w in self?.mediaWaiters.removeValue(forKey: item.id) ?? [] { w(nil) }
            }
        }
    }

    // selection + bulk save

    var selectAnchor: String?
    /// Click in selection mode: plain toggles, shift extends from the last clicked photo to this one.
    func tapSelect(_ id: String, shift: Bool) {
        selecting = true
        if shift, let a = selectAnchor, let i = media.firstIndex(where: { $0.id == a }), let j = media.firstIndex(where: { $0.id == id }) {
            for k in min(i, j)...max(i, j) { selectedMedia.insert(media[k].id) }
        } else { toggleSelect(id); selectAnchor = id }
    }
    func selectAll() { selecting = true; selectedMedia = Set(media.map(\.id)) }
    func toggleSelect(_ id: String) { if selectedMedia.contains(id) { selectedMedia.remove(id) } else { selectedMedia.insert(id) } }
    func clearSelection() { selectedMedia = []; selecting = false }
    var selectedItems: [MediaItem] { media.filter { selectedMedia.contains($0.id) } }

    /// Copies the originals into ~/Downloads/Parity one by one, with progress.
    func saveToDownloads(_ items: [MediaItem], then: (() -> Void)? = nil) {
        guard !items.isEmpty, bulk == nil else { return }
        let dir = Server.receiveDir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        bulk = (0, items.count)
        var failed = 0
        func next(_ i: Int) {
            guard i < items.count else {
                bulk = nil
                toast(failed == 0 ? "Saved \(items.count) item\(items.count == 1 ? "" : "s")" : "Saved \(items.count - failed) of \(items.count)", "Downloads/Parity")
                NSWorkspace.shared.activateFileViewerSelecting([dir])
                then?(); return
            }
            fullMedia(items[i]) { [weak self] url in
                guard let self else { return }
                if let url {
                    let dest = Self.uniqueURL(dir, items[i].name)
                    try? FileManager.default.copyItem(at: url, to: dest)
                } else { failed += 1 }
                self.bulk = (i + 1, items.count)
                next(i + 1)
            }
        }
        next(0)
    }

    static func uniqueURL(_ dir: URL, _ name: String) -> URL {
        var url = dir.appendingPathComponent(name), i = 1
        let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        while FileManager.default.fileExists(atPath: url.path) {
            url = dir.appendingPathComponent(ext.isEmpty ? "\(base) (\(i))" : "\(base) (\(i)).\(ext)"); i += 1
        }
        return url
    }

    // MARK: transfers

    private func transferUpdate(_ t: Transfer) {
        var t = t
        t.name = t.name.replacingOccurrences(of: #"^full-[iv]\d+-"#, with: "", options: .regularExpression)
        if let i = transfers.firstIndex(where: { $0.id == t.id }) { transfers[i] = t } else { transfers.append(t) }
        if t.finished {
            DispatchQueue.main.asyncAfter(deadline: .now() + (t.failed ? 10 : 5)) { [weak self] in self?.transfers.removeAll { $0.id == t.id } }
        }
    }

    private func fileArrived(_ url: URL, _ meta: [String: Any]) {
        if let mid = meta["mediaId"] as? String {
            for w in mediaWaiters.removeValue(forKey: mid) ?? [] { w(url) }
            return
        }
        if (meta["clipimg"] as? Bool) == true { clipImageFromPhone(url); return }
        received.insert(url, at: 0)
        toast("Received from phone", url.lastPathComponent)
    }

    // MARK: alarms

    func refreshAlarm() {
        call("alarm.next", retry: 1) { [weak self] d in
            guard let self else { return }
            let t = self.num(d["time"])
            self.nextAlarm = t > 0 ? Date(timeIntervalSince1970: t / 1000) : nil
        }
    }
    func setAlarm(hour: Int, minute: Int, label: String) {
        call("alarm.set", ["hour": hour, "minute": minute, "label": label]) { [weak self] _ in
            self?.toast("Alarm set", String(format: "%02d:%02d on your phone", hour, minute))
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self?.refreshAlarm() }
        }
    }
    func setTimer(seconds: Int, label: String) {
        call("timer.set", ["seconds": seconds, "label": label]) { [weak self] _ in self?.toast("Timer started", "\(seconds / 60) min on your phone") }
    }

    // MARK: phone status, controls, find my phone

    func refreshStatus() {
        call("status", quiet: true) { [weak self] d in
            guard let self else { return }
            var s = PhoneStatus()
            s.battery = Int(self.num(d["battery"])); s.charging = (d["charging"] as? Bool) ?? false
            s.temp = (d["temp"] as? NSNumber)?.doubleValue
            s.net = self.str(d["net"]); s.wifiName = self.str(d["wifi"]); s.wifiLevel = Int(self.num(d["wifiLevel"])); s.wifiRssi = Int(self.num(d["wifiRssi"])); s.wifiHidden = (d["wifiHidden"] as? Bool) ?? false
            s.storageFree = Int64(self.num(d["storageFree"])); s.storageTotal = Int64(self.num(d["storageTotal"]))
            s.ramFree = Int64(self.num(d["ramFree"])); s.ramTotal = Int64(self.num(d["ramTotal"]))
            s.ringer = self.str(d["ringer"]); s.dnd = (d["dnd"] as? Bool) ?? false; s.dndAccess = (d["dndAccess"] as? Bool) ?? false
            s.batteryUnrestricted = (d["batteryUnrestricted"] as? Bool) ?? true; s.locationOK = (d["locationOK"] as? Bool) ?? false
            self.status = s
            self.battery = s.battery; self.charging = s.charging
            self.batteryAlerts(s.battery, s.charging)
        }
    }

    private func batteryAlerts(_ level: Int, _ charging: Bool) {
        if charging || level > 25 { alerted20 = false; alerted10 = false; return }
        if level <= 10 && !alerted10 { alerted10 = true; alerted20 = true; toast("Phone battery very low", "\(level)% left. Plug it in."); automations.fire(.lowBattery) }
        else if level <= 20 && !alerted20 { alerted20 = true; toast("Phone battery low", "\(level)% left."); automations.fire(.lowBattery) }
    }

    func setRinger(_ mode: String) { call("audio.set", ["ringer": mode]) { [weak self] _ in self?.refreshStatus() } }
    func setDND(_ on: Bool) { call("dnd.set", ["on": on]) { [weak self] _ in self?.refreshStatus() } }
    func openPhoneSettings() { call("perm.open", quiet: true) }

    func ringPhone() {
        server.broadcast(["t": "ring"]); ringing = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in self?.ringing = false }
    }
    func stopRingingPhone() { server.broadcast(["t": "ring_stop"]); ringing = false }

    func locatePhone() {
        locating = true
        call("loc.get", fail: { [weak self] in self?.locating = false }) { [weak self] d in
            guard let self else { return }
            self.locating = false
            self.location = PhoneLocation(lat: self.num(d["lat"]), lon: self.num(d["lon"]), accuracy: self.num(d["acc"]),
                                          time: d["time"] != nil ? self.date(d["time"]) : Date())
        }
    }

    // MARK: events from the phone

    private func event(_ t: String, _ o: [String: Any]) {
        switch t {
        case "sms.new":
            guard let m = o["msg"] as? [String: Any] else { return }
            let msg = parseMessage(m)
            if messages[msg.thread] != nil, !messages[msg.thread]!.contains(where: { $0.id == msg.id }) { messages[msg.thread]!.append(msg) }
            store.saveMessages([msg])
            refreshThreads()
            if !msg.out { incomingSms(msg, name: str(o["name"])) }
        case "call.state":
            let st = CallState(state: str(o["state"]), number: str(o["number"]), name: str(o["name"]), incoming: (o["incoming"] as? Bool) ?? true)
            let before = callState
            if st.state == "idle" {
                callState = nil; CallPopup.shared.hide(); refreshCalls()
                if before != nil { automations.fire(.callEnded) }
            } else {
                callState = st; CallPopup.shared.show(self)
                if before == nil { automations.fire(.callRinging, ["from": st.title, "number": st.number]) }
            }
        case "media.changed":
            mediaChangedTick += 1; let tick = mediaChangedTick
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                guard let self, self.mediaChangedTick == tick else { return }
                self.refreshAlbums()
                self.reloadMediaSoon()
            }
        case "media.new":
            if let m = o["item"] as? [String: Any] {
                let it = MediaItem(id: str(m["id"]), name: str(m["name"]), date: date(m["date"]), width: Int(num(m["w"])), height: Int(num(m["h"])),
                                   video: (m["video"] as? Bool) ?? false, duration: Int(num(m["duration"])), size: Int(num(m["size"])))
                if selectedAlbum == nil, !media.contains(where: { $0.id == it.id }) { media.insert(it, at: 0); store.saveMedia([it], bucket: "") }
            }
        case "alarm.next":
            let t = num(o["time"]); nextAlarm = t > 0 ? Date(timeIntervalSince1970: t / 1000) : nil
        case "alarm.ring":
            toast("⏰ Alarm ringing on your phone", str(o["label"]))
            automations.fire(.alarmRinging)
        case "battery":
            let level = Int(num(o["level"])), chg = (o["charging"] as? Bool) ?? false
            battery = level; charging = chg
            if var s = status { s.battery = level; s.charging = chg; status = s }
            batteryAlerts(level, chg)
        default: break
        }
    }

    private func incomingSms(_ msg: SmsMessage, name: String) {
        let thread = threads.first { $0.id == msg.thread }
        let who = thread?.title ?? (name.isEmpty ? msg.address : name)
        recentSms.append((msg.body, Date())); recentSms.removeAll { Date().timeIntervalSince($0.at) > 60 }
        let code = OTP.extract(msg.body)
        automations.fire(.smsReceived, ["from": who, "text": msg.body])
        if let code { automations.fire(.codeReceived, ["code": code, "from": who]) }
        if let code { OTPPopup.shared.show(code: code, from: who, model: self) }
        if muted.contains(msg.thread) { return }
        // the same text may already have been shown as a mirrored phone notification
        if recentNotif.contains(where: { Date().timeIntervalSince($0.at) < 40 && ($0.text == msg.body || $0.text.hasSuffix(msg.body) || msg.body.hasSuffix($0.text)) }) { return }
        var info: [String: String] = ["address": msg.address, "thread": msg.thread]
        if let code { info["code"] = code }
        toast(who, msg.body, id: "sms-\(msg.id)", info: info, category: code != nil ? "sms-otp" : "sms")
    }

    // MARK: banner actions (reply / copy code)

    func handleBannerAction(_ action: String, userInfo: [AnyHashable: Any], text: String?) {
        switch action {
        case "reply":
            guard let text, !text.isEmpty else { return }
            if let key = userInfo["key"] as? String { server.broadcast(["t": "notif_reply", "key": key, "text": text]) }
            else if let address = userInfo["address"] as? String { sendSMS(to: address, body: text, thread: userInfo["thread"] as? String) }
        case "copy":
            if let c = userInfo["code"] as? String { copy(c) }
        default:
            if let t = userInfo["thread"] as? String { selectedThread = t; page = .messages }
            else if let k = userInfo["key"] as? String, let n = notifications.first(where: { $0.id == k }) { openNotificationOnPhone(n) }
        }
    }

    // MARK: clipboard (text and images, searchable, persisted)

    private var clipDir: URL { Server.cacheDir.appendingPathComponent("clips") }

    private func addClip(_ c: ClipItem) {
        if let i = clipboard.firstIndex(where: { !$0.isImage && !c.isImage && $0.text == c.text && !$0.pinned }) { store.deleteClip(clipboard[i].id); clipboard.remove(at: i) }
        clipboard.insert(c, at: 0)
        store.saveClip(c)
        let unpinned = clipboard.filter { !$0.pinned }
        if unpinned.count > 200, let last = unpinned.last {
            clipboard.removeAll { $0.id == last.id }; store.deleteClip(last.id)
            if let p = last.imagePath { try? FileManager.default.removeItem(atPath: p) }
        }
    }

    private func clipFromPhone(_ s: String) {
        addClip(ClipItem(text: s, fromPhone: true))
        guard syncClip else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
        lastPB = NSPasteboard.general.changeCount
    }

    private func clipImageFromPhone(_ url: URL) {
        guard let img = NSImage(contentsOf: url) else { return }
        try? FileManager.default.createDirectory(at: clipDir, withIntermediateDirectories: true)
        let dest = clipDir.appendingPathComponent("\(UUID().uuidString).png")
        if let d = img.tiffRepresentation, let rep = NSBitmapImageRep(data: d), let png = rep.representation(using: .png, properties: [:]) { try? png.write(to: dest) }
        try? FileManager.default.removeItem(at: url)
        addClip(ClipItem(text: "Image", fromPhone: true, imagePath: dest.path))
        if syncClip { NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects([img]); lastPB = NSPasteboard.general.changeCount }
        toast("Image copied from your phone", "It's on your Mac clipboard.")
    }

    private func pollClipboard() {
        let pb = NSPasteboard.general
        guard pb.changeCount != lastPB else { return }
        lastPB = pb.changeCount
        if let s = pb.string(forType: .string), !s.isEmpty {
            guard s.count < 100_000 else { return }
            if clipboard.first(where: { !$0.pinned })?.text != s || clipboard.first(where: { !$0.pinned })?.isImage == true { addClip(ClipItem(text: s, fromPhone: false)) }
            if syncClip, connected { server.broadcast(["t": "clip", "text": s]) }
        } else if let data = pb.data(forType: .png) ?? pb.data(forType: .tiff), data.count < 25_000_000,
                  let rep = NSBitmapImageRep(data: data), let png = rep.representation(using: .png, properties: [:]) {
            try? FileManager.default.createDirectory(at: clipDir, withIntermediateDirectories: true)
            let dest = clipDir.appendingPathComponent("\(UUID().uuidString).png")
            guard (try? png.write(to: dest)) != nil else { return }
            addClip(ClipItem(text: "Image", fromPhone: false, imagePath: dest.path))
        }
    }

    func copy(_ s: String) {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s, forType: .string)
        lastPB = NSPasteboard.general.changeCount
        flashToast("Copied")
    }
    func copyImage(_ c: ClipItem) {
        guard let p = c.imagePath, let img = NSImage(contentsOfFile: p) else { return }
        NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects([img]); lastPB = NSPasteboard.general.changeCount
        flashToast("Image copied")
    }
    func sendClip(_ s: String) { server.broadcast(["t": "clip", "text": s]) }
    func sendClipImage(_ c: ClipItem) {
        guard let p = c.imagePath else { return }
        for ph in server.connected { server.sendFile(URL(fileURLWithPath: p), to: ph) }
    }
    func togglePinClip(_ c: ClipItem) {
        guard let i = clipboard.firstIndex(where: { $0.id == c.id }) else { return }
        clipboard[i].pinned.toggle(); store.saveClip(clipboard[i])
        clipboard.sort { ($0.pinned ? 1 : 0, $0.date) > ($1.pinned ? 1 : 0, $1.date) }
    }
    func deleteClip(_ c: ClipItem) {
        clipboard.removeAll { $0.id == c.id }; store.deleteClip(c.id)
        if let p = c.imagePath { try? FileManager.default.removeItem(atPath: p) }
    }
    func clearClips() {
        for c in clipboard where !c.pinned { if let p = c.imagePath { try? FileManager.default.removeItem(atPath: p) } }
        clipboard.removeAll { !$0.pinned }; store.clearClips(keepPinned: true)
    }

    // MARK: notifications

    func toast(_ title: String, _ body: String, id: String = UUID().uuidString, info: [String: String] = [:], category: String? = nil) {
        guard canNotify else { print("[\(title)] \(body)"); return }
        let c = UNMutableNotificationContent()
        c.title = title; c.body = body; c.userInfo = info
        if let category { c.categoryIdentifier = category }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: c, trigger: nil))
    }

    private func phoneNotification(_ o: [String: Any]) {
        guard let key = o["key"] as? String else { return }
        let sync = (o["sync"] as? Bool) ?? false
        let pt = num(o["time"]); let posted = pt > 0 ? Date(timeIntervalSince1970: pt / 1000) : Date()
        let n = NotifItem(id: key, app: str(o["app"]), title: str(o["title"]), text: str(o["text"]), time: sync ? posted : Date(), canReply: (o["reply"] as? Bool) ?? false, pkg: str(o["pkg"]))
        saveLogos(o, title: n.title)
        if n.title.isEmpty && n.text.isEmpty { return }
        notifications.removeAll { $0.id == key }
        notifications.insert(n, at: 0)
        if notifications.count > 100 { notifications.removeLast() }
        if sync { return }   // already in the shade before we connected: list it, don't announce it again
        recentNotif.append((n.text, Date())); recentNotif.removeAll { Date().timeIntervalSince($0.at) > 60 }
        guard mirror else { return }
        if muted.contains(where: { id in threads.first { $0.id == id }?.title == n.title }) { return }
        // a text we already announced from the SMS provider
        if str(o["cat"]) == "msg", recentSms.contains(where: { Date().timeIntervalSince($0.at) < 40 && ($0.text == n.text || n.text.hasSuffix($0.text)) }) { return }
        var info = ["key": key]
        if let code = OTP.extract(n.text) { info["code"] = code; OTPPopup.shared.show(code: code, from: n.title.isEmpty ? n.app : n.title, model: self) }
        toast(n.title.isEmpty ? n.app : "\(n.app) · \(n.title)", n.text, id: key, info: info,
              category: info["code"] != nil ? (n.canReply ? "notif-otp-reply" : "notif-otp") : (n.canReply ? "notif-reply" : nil))
    }

    /// Taps the notification on the phone, as if you had touched it in the shade.
    func openNotificationOnPhone(_ n: NotifItem) {
        guard connected else { flashToast("Phone isn't connected", icon: "exclamationmark.circle.fill"); return }
        server.broadcast(["t": "notif_open", "key": n.id])
    }

    func dismissNotification(_ n: NotifItem) {
        notifications.removeAll { $0.id == n.id }
        server.broadcast(["t": "notif_dismiss", "key": n.id])
    }

    func replyToNotification(_ n: NotifItem, text: String) {
        guard !text.isEmpty else { return }
        server.broadcast(["t": "notif_reply", "key": n.id, "text": text])
    }

    // MARK: files

    func sendFiles(_ urls: [URL]) {
        guard connected else { lastError = "Your phone isn't connected."; return }
        for u in urls { for p in server.connected { server.sendFile(u, to: p) } }
    }

    // MARK: automations

    func addRule(_ r: AutoRule) { automations.add(r); rules = automations.rules }
    func updateRule(_ r: AutoRule) { automations.update(r); rules = automations.rules }
    func removeRule(_ id: UUID) { automations.remove(id); rules = automations.rules }

    func forgetPhone() {
        server.store.clear(); server.regenerateCode()
        for p in server.peers { server.close(p) }
        store.wipe()
        threads = []; messages = [:]; calls = []; media = []; albums = []; selectedAlbum = nil; notifications = []; status = nil; location = nil
        refreshConnection()
    }
}
