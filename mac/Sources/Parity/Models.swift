import Foundation
import AppKit

// MARK: - Data types (Codable so the SQLite cache can store them)

struct Participant: Codable, Hashable {
    var address: String
    var name: String
    var title: String { name.isEmpty ? address : name }
}

struct MsgPart: Codable, Hashable, Identifiable {
    let id: String
    var ct: String
    var isImage: Bool { ct.hasPrefix("image/") }
    var isVideo: Bool { ct.hasPrefix("video/") }
}

struct SmsThread: Codable, Identifiable, Hashable {
    let id: String
    var address: String
    var name: String
    var snippet: String
    var date: Date
    var unread: Int
    var participants: [Participant] = []
    var group: Bool { participants.count > 1 }
    var title: String {
        if !name.isEmpty { return name }
        if group { return participants.map { $0.title }.joined(separator: ", ") }
        return address
    }
}

struct SmsMessage: Codable, Identifiable, Hashable {
    let id: String
    var thread: String
    var address: String
    var sender: String = ""        // contact name of the sender (group chats)
    var body: String
    var date: Date
    var out: Bool
    var mms: Bool
    var parts: [MsgPart] = []
    var failed = false
}

struct CallEntry: Codable, Identifiable, Hashable {
    let id: String
    var number: String
    var name: String
    var type: String      // in, out, missed, rejected, voicemail
    var date: Date
    var duration: Int
    var title: String { name.isEmpty ? (number.isEmpty ? "Unknown" : number) : name }
}

struct PhoneContact: Identifiable, Hashable {
    let id: String
    var name: String
    var number: String
}

struct Album: Identifiable, Hashable {
    let id: String
    var name: String
    var count: Int
    var cover: String
}

struct MediaItem: Codable, Identifiable, Hashable {
    let id: String
    var name: String
    var date: Date
    var width: Int
    var height: Int
    var video: Bool
    var duration: Int
    var size: Int
}

struct NotifItem: Identifiable, Hashable {
    let id: String            // phone notification key
    var app: String
    var title: String
    var text: String
    var time: Date
    var canReply = false
    var pkg = ""
}

struct ClipItem: Identifiable, Hashable {
    var id = UUID()
    var text: String
    var date = Date()
    var fromPhone: Bool
    var imagePath: String? = nil
    var pinned = false
    var isImage: Bool { imagePath != nil }
}

struct CallState: Equatable {
    var state: String         // ringing, offhook, idle
    var number: String
    var name: String
    var incoming: Bool
    var title: String { name.isEmpty ? (number.isEmpty ? "Unknown caller" : number) : name }
}

struct PhoneStatus: Equatable {
    var battery = 0
    var charging = false
    var temp: Double?
    var net = "none"                 // wifi, cell, none
    var wifiName = ""
    var wifiLevel = 0                // 0...4
    var wifiRssi = 0                 // dBm
    var wifiHidden = false           // true when Android withholds the name (Location off or not allowed)
    var storageFree: Int64 = 0
    var storageTotal: Int64 = 0
    var ramFree: Int64 = 0
    var ramTotal: Int64 = 0
    var ringer = "normal"            // normal, vibrate, silent
    var dnd = false
    var dndAccess = false
    var batteryUnrestricted = true
    var locationOK = false
    var updated = Date()
}

struct PhoneLocation: Equatable {
    var lat: Double, lon: Double, accuracy: Double
    var time: Date
}

struct Transfer: Identifiable, Equatable {
    let id: String
    var name: String
    var total: Int64
    var done: Int64
    var outgoing: Bool
    var finished = false
    var failed = false
    var fraction: Double { total > 0 ? min(1, Double(done) / Double(total)) : (finished ? 1 : 0) }
}

enum Page: String, CaseIterable, Identifiable {
    case home = "Home", messages = "Messages", calls = "Calls", photos = "Photos", notifications = "Notifications", clipboard = "Clipboard"
    case phone = "Phone", alarms = "Alarms", files = "Files", automations = "Automations", settings = "Settings"
    var id: String { rawValue }
    /// Thin outline symbols, like the rest of the system.
    var icon: String {
        switch self {
        case .home: return "house"
        case .messages: return "message"
        case .calls: return "phone"
        case .photos: return "photo.on.rectangle"
        case .phone: return "iphone.gen3"
        case .notifications: return "bell"
        case .clipboard: return "doc.on.clipboard"
        case .alarms: return "alarm"
        case .files: return "folder"
        case .automations: return "bolt"
        case .settings: return "gearshape"
        }
    }
}

// MARK: - Verification codes (OTP)

enum OTP {
    private static let keyword = try! NSRegularExpression(
        pattern: #"\b(code|otp|verification|verify|passcode|password|pin|security|one[- ]time|authenticat\w*|log ?in|sign[- ]?in|2fa|confirm\w*|token)\b"#,
        options: [.caseInsensitive])
    private static let candidate = try! NSRegularExpression(pattern: #"(?<![\w.])(?:G-)?(\d{3}[- ]\d{3}|\d{4,8})(?![\w])"#)

    /// Returns the verification code in a message, or nil. Needs a keyword so ordinary numbers are never picked up.
    static func extract(_ body: String) -> String? {
        let ns = body as NSString
        let all = NSRange(location: 0, length: ns.length)
        let kws = keyword.matches(in: body, range: all).map { $0.range.location }
        guard !kws.isEmpty else { return nil }
        var best: (digits: String, dist: Int)?
        for m in candidate.matches(in: body, range: all) {
            let digits = ns.substring(with: m.range(at: 1)).filter(\.isNumber)
            let start = m.range.location, end = m.range.location + m.range.length
            let before = ns.substring(with: NSRange(location: max(0, start - 4), length: min(4, start))).lowercased()
            let after = ns.substring(with: NSRange(location: end, length: min(3, ns.length - end)))
            // skip amounts and percentages
            if before.contains(where: { "$₹€£".contains($0) }) || before.hasSuffix("rs ") || before.hasSuffix("rs.") || before.hasSuffix("inr ") || before.hasSuffix("usd ") { continue }
            if after.hasPrefix("%") || after.hasPrefix("/-") { continue }
            // a bare 4-digit number that looks like a year is not a code, unless introduced as one ("code 2024")
            if digits.count == 4, !ns.substring(with: m.range).contains("-"), let y = Int(digits), (1900...2100).contains(y) {
                let intro = ns.substring(with: NSRange(location: max(0, start - 8), length: min(8, start))).lowercased()
                if !(intro.contains("code") || intro.contains("otp") || intro.contains("pin") || intro.contains("is ")) { continue }
            }
            let dist = kws.map { abs($0 - start) }.min() ?? 999
            if best == nil || dist < best!.dist { best = (digits, dist) }
        }
        return best?.digits
    }
}

struct Flash: Equatable { let text: String; let icon: String }
