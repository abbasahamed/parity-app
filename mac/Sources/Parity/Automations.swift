import Foundation
import AppKit

/// "When X happens on the phone, do Y on the Mac". Rules are stored locally and run only on this Mac.
enum AutoTrigger: String, Codable, CaseIterable, Identifiable {
    case callRinging, callEnded, lowBattery, phoneConnected, phoneDisconnected, smsReceived, codeReceived, alarmRinging
    var id: String { rawValue }
    var title: String {
        switch self {
        case .callRinging: return "A call comes in"
        case .callEnded: return "A call ends"
        case .lowBattery: return "Phone battery is low (20%)"
        case .phoneConnected: return "Phone connects"
        case .phoneDisconnected: return "Phone disconnects"
        case .smsReceived: return "A text arrives"
        case .codeReceived: return "A verification code arrives"
        case .alarmRinging: return "An alarm rings on the phone"
        }
    }
}

enum AutoAction: String, Codable, CaseIterable, Identifiable {
    case muteMac, pauseMedia, runShortcut, notify, copyCode, openURL
    var id: String { rawValue }
    var title: String {
        switch self {
        case .muteMac: return "Mute the Mac"
        case .pauseMedia: return "Pause Music / Spotify"
        case .runShortcut: return "Run a Shortcut"
        case .notify: return "Show a notification"
        case .copyCode: return "Copy the verification code"
        case .openURL: return "Open a link"
        }
    }
    var paramLabel: String? {
        switch self {
        case .runShortcut: return "Shortcut name"
        case .notify: return "Message"
        case .openURL: return "https://…"
        default: return nil
        }
    }
    /// Actions that can be reversed when a call ends.
    var reversible: Bool { self == .muteMac || self == .pauseMedia }
}

struct AutoRule: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var trigger: AutoTrigger
    var action: AutoAction
    var param = ""
    var enabled = true
    /// For call rules: undo the action (unmute / resume) when the call ends.
    var undoOnEnd = false
}

final class AutomationEngine {
    typealias Executor = (_ action: AutoAction, _ param: String, _ ctx: [String: String]) -> (() -> Void)?

    private(set) var rules: [AutoRule]
    private let key: String
    private let defaults: UserDefaults
    private var undo: [UUID: () -> Void] = [:]
    var executor: Executor = AutomationEngine.realExecutor
    var onRun: ((AutoRule) -> Void)?

    init(defaults: UserDefaults = .standard, key: String = "automationRules") {
        self.defaults = defaults; self.key = key
        if let d = defaults.data(forKey: key), let r = try? JSONDecoder().decode([AutoRule].self, from: d) { rules = r } else { rules = [] }
    }

    static let presets: [AutoRule] = [
        AutoRule(name: "Mute the Mac during calls", trigger: .callRinging, action: .muteMac, enabled: true, undoOnEnd: true),
        AutoRule(name: "Pause music during calls", trigger: .callRinging, action: .pauseMedia, enabled: true, undoOnEnd: true),
        AutoRule(name: "Copy verification codes", trigger: .codeReceived, action: .copyCode),
        AutoRule(name: "Tell me when the phone battery is low", trigger: .lowBattery, action: .notify, param: "Your phone battery is at 20%"),
    ]

    func save() { if let d = try? JSONEncoder().encode(rules) { defaults.set(d, forKey: key) } }
    func add(_ r: AutoRule) { rules.append(r); save() }
    func update(_ r: AutoRule) { if let i = rules.firstIndex(where: { $0.id == r.id }) { rules[i] = r; save() } }
    func remove(_ id: UUID) { rules.removeAll { $0.id == id }; undo[id] = nil; save() }

    /// Runs every enabled rule for the trigger. `callEnded` also reverses what call rules did.
    func fire(_ t: AutoTrigger, _ ctx: [String: String] = [:]) {
        if t == .callEnded {
            for (id, u) in undo { u(); undo[id] = nil }
        }
        for r in rules where r.enabled && r.trigger == t {
            if r.action == .copyCode && ctx["code"] == nil { continue }
            if let u = executor(r.action, r.param, ctx), r.undoOnEnd, r.action.reversible { undo[r.id] = u }
            onRun?(r)
        }
    }

    // MARK: real actions (run off the main thread, never block the UI)

    private static func osascript(_ script: String) -> String {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript"); p.arguments = ["-e", script]
        let out = Pipe(); p.standardOutput = out; p.standardError = Pipe()
        do { try p.run() } catch { return "" }
        p.waitUntilExit()
        return String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    static let realExecutor: Executor = { action, param, ctx in
        switch action {
        case .muteMac:
            let was = osascript("output muted of (get volume settings)") == "true"
            DispatchQueue.global().async { _ = osascript("set volume output muted true") }
            return was ? nil : { DispatchQueue.global().async { _ = osascript("set volume output muted false") } }
        case .pauseMedia:
            var paused: [String] = []
            for app in ["Music", "Spotify"] {
                let state = osascript("if application \"\(app)\" is running then tell application \"\(app)\" to return (player state as string)")
                if state == "playing" { _ = osascript("tell application \"\(app)\" to pause"); paused.append(app) }
            }
            return paused.isEmpty ? nil : { DispatchQueue.global().async { for a in paused { _ = osascript("tell application \"\(a)\" to play") } } }
        case .runShortcut:
            guard !param.isEmpty else { return nil }
            DispatchQueue.global().async {
                let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts"); p.arguments = ["run", param]
                p.standardOutput = Pipe(); p.standardError = Pipe(); try? p.run()
            }
        case .notify:
            DispatchQueue.main.async { NotificationCenter.default.post(name: .pbAutomationNotice, object: param.isEmpty ? "Automation ran" : param) }
        case .copyCode:
            if let c = ctx["code"] { DispatchQueue.main.async { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(c, forType: .string) } }
        case .openURL:
            if let u = URL(string: param), ["http", "https"].contains(u.scheme?.lowercased()) { DispatchQueue.main.async { NSWorkspace.shared.open(u) } }
        }
        return nil
    }
}

extension Notification.Name { static let pbAutomationNotice = Notification.Name("pb.automation.notice") }
