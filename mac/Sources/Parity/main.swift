import AppKit
import SwiftUI
import UserNotifications

/// App shell: Dock app + SwiftUI window + a menu-bar item that stays when the window is closed.
final class App: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate, UNUserNotificationCenterDelegate {
    let model = AppModel()
    var window: NSWindow!
    var item: NSStatusItem!

    func applicationDidFinishLaunching(_ n: Notification) {
        updateDockIcon()
        if ProcessInfo.processInfo.environment["PARITY_SIDEBAR_CLOSED"] != nil { model.sidebarOpen = false }
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("AppleInterfaceThemeChangedNotification"), object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self?.updateDockIcon() }
        }
        NSApp.setActivationPolicy(.regular)
        if model.canNotify {
            let c = UNUserNotificationCenter.current()
            c.delegate = self
            registerCategories(c)
            c.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
        model.start()
        buildWindow()
        buildStatusItem()
        NSApp.mainMenu = mainMenu()
        NSApp.activate(ignoringOtherApps: true)
        // a headless self-check hook used by automated tests
        if let out = ProcessInfo.processInfo.environment["PARITY_SNAPSHOT"] { snapshot(to: out) }
    }

    /// Banner actions: inline reply (text input) and "Copy code".
    func registerCategories(_ c: UNUserNotificationCenter) {
        let reply = UNTextInputNotificationAction(identifier: "reply", title: "Reply", options: [], textInputButtonTitle: "Send", textInputPlaceholder: "Reply…")
        let copy = UNNotificationAction(identifier: "copy", title: "Copy code", options: [])
        let mk = { (id: String, a: [UNNotificationAction]) in UNNotificationCategory(identifier: id, actions: a, intentIdentifiers: [], options: []) }
        c.setNotificationCategories([mk("sms", [reply]), mk("sms-otp", [copy, reply]), mk("notif-reply", [reply]),
                                     mk("notif-otp", [copy]), mk("notif-otp-reply", [copy, reply])])
    }

    func buildWindow() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 740),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true      // the floating sidebar card sits under the traffic lights
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.backgroundColor = NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(srgbRed: 0.055, green: 0.063, blue: 0.059, alpha: 1) : NSColor(srgbRed: 0.847, green: 0.851, blue: 0.843, alpha: 1) }
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 960, height: 640)
        window.contentViewController = NSHostingController(rootView: RootView(model: model))
        window.setContentSize(NSSize(width: 1120, height: 740))
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("ParityMain")
        window.makeKeyAndOrderFront(nil)
    }

    func buildStatusItem() {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu(); menu.delegate = self; item.menu = menu
        let img = NSImage(systemSymbolName: "iphone.gen3.radiowaves.left.and.right", accessibilityDescription: "Parity")
        img?.isTemplate = true
        item.button?.image = img
        item.button?.toolTip = "Parity"
        if let b = item.button {
            let drop = StatusDropView(frame: b.bounds); drop.autoresizingMask = [.width, .height]
            drop.onDrop = { [weak self] urls in self?.model.sendFiles(urls) }
            b.addSubview(drop)
        }
    }

    func mainMenu() -> NSMenu {
        let m = NSMenu()
        let app = NSMenuItem(), sub = NSMenu()
        let prefs = sub.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ","); prefs.target = self
        sub.addItem(.separator())
        sub.addItem(withTitle: "Hide Parity", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        sub.addItem(.separator())
        sub.addItem(withTitle: "Quit Parity", action: #selector(quit), keyEquivalent: "q").target = self
        app.submenu = sub; m.addItem(app)

        let edit = NSMenuItem(), es = NSMenu(title: "Edit")
        for (t, a, k) in [("Undo", Selector(("undo:")), "z"), ("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"),
                          ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a")] {
            es.addItem(withTitle: t, action: a, keyEquivalent: k)
        }
        es.addItem(.separator())
        let f = es.addItem(withTitle: "Find in Messages", action: #selector(findInMessages), keyEquivalent: "f"); f.target = self
        edit.submenu = es; m.addItem(edit)

        let go = NSMenuItem(), gs = NSMenu(title: "Go")
        let n = gs.addItem(withTitle: "New Message", action: #selector(newMessage), keyEquivalent: "n"); n.target = self
        let r = gs.addItem(withTitle: "Refresh", action: #selector(refreshAll), keyEquivalent: "r"); r.target = self
        let ring = gs.addItem(withTitle: "Ring Phone", action: #selector(toggleRing), keyEquivalent: "r"); ring.keyEquivalentModifierMask = [.command, .shift]; ring.target = self
        gs.addItem(.separator())
        for (i, p) in Page.allCases.enumerated() where i < 9 {
            let it = gs.addItem(withTitle: p.rawValue, action: #selector(goPage(_:)), keyEquivalent: "\(i + 1)"); it.tag = i; it.target = self
        }
        gs.addItem(.separator())
        let pal = gs.addItem(withTitle: "Command Palette…", action: #selector(openPalette), keyEquivalent: "k"); pal.target = self
        let sc = gs.addItem(withTitle: "Keyboard Shortcuts", action: #selector(openShortcuts), keyEquivalent: "/"); sc.target = self
        go.submenu = gs; m.addItem(go)

        let view = NSMenuItem(), vs = NSMenu(title: "View")
        let sb = vs.addItem(withTitle: "Toggle Sidebar", action: #selector(toggleSidebarMenu), keyEquivalent: "s"); sb.keyEquivalentModifierMask = [.control, .command]; sb.target = self
        vs.addItem(.separator())
        vs.addItem(withTitle: "Actual Size", action: #selector(zoomReset), keyEquivalent: "0").target = self
        vs.addItem(withTitle: "Zoom In", action: #selector(zoomIn), keyEquivalent: "+").target = self
        let zi2 = vs.addItem(withTitle: "Zoom In", action: #selector(zoomIn), keyEquivalent: "="); zi2.target = self; zi2.isHidden = true; zi2.allowsKeyEquivalentWhenHidden = true
        vs.addItem(withTitle: "Zoom Out", action: #selector(zoomOut), keyEquivalent: "-").target = self
        view.submenu = vs; m.addItem(view)

        let win = NSMenuItem(), ws = NSMenu(title: "Window")
        ws.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        ws.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        win.submenu = ws; m.addItem(win); NSApp.windowsMenu = ws
        return m
    }

    // closing the window keeps syncing in the background
    func windowShouldClose(_ sender: NSWindow) -> Bool { sender.orderOut(nil); return false }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { showWindow(); return true }
    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { false }
    @objc func showWindow() { window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true) }
    @objc func quit() { NSApp.terminate(nil) }

    // MARK: menu-bar item

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let phones = model.server.connected
        menu.addItem(withTitle: phones.isEmpty ? (model.paired ? "Waiting for your phone…" : "No phone paired") : phones.map {
            "● \($0.name)" + ($0.battery.map { " · \($0)%" } ?? "") }.joined(separator: ", "), action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        add(menu, "Open Parity", #selector(showWindow))
        add(menu, "Send Clipboard to Phone", #selector(sendClip), on: !phones.isEmpty)
        add(menu, model.ringing ? "Stop Ringing" : "Find My Phone: Ring", #selector(toggleRing), on: !phones.isEmpty)
        add(menu, "Show Phone Location", #selector(locate), on: !phones.isEmpty)
        menu.addItem(.separator())
        let c = model.server.code
        add(menu, "Pairing code: \(c.prefix(3)) \(c.suffix(3))", #selector(copyCode))
        menu.addItem(.separator())
        add(menu, "Quit Parity", #selector(quit))
    }

    @discardableResult
    func add(_ menu: NSMenu, _ title: String, _ sel: Selector, on: Bool = true) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: on ? sel : nil, keyEquivalent: ""); i.target = self; menu.addItem(i); return i
    }
    @objc func sendClip() { if let s = NSPasteboard.general.string(forType: .string) { model.sendClip(s) } }
    @objc func toggleRing() { model.ringing ? model.stopRingingPhone() : model.ringPhone() }
    @objc func locate() { model.page = .phone; model.locatePhone(); showWindow() }
    @objc func goPage(_ s: NSMenuItem) { if let p = Page.allCases[safe: s.tag] { model.page = p; showWindow() } }
    @objc func newMessage() { model.page = .messages; showWindow(); NotificationCenter.default.post(name: .pbCompose, object: nil) }
    @objc func findInMessages() { model.page = .messages; showWindow(); NotificationCenter.default.post(name: .pbSearch, object: nil) }
    @objc func toggleSidebarMenu() { model.toggleSidebar() }
    /// The Dock icon follows the system appearance (the icon file itself can't switch, so the running app swaps it).
    func updateDockIcon() {
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if dark, let u = Bundle.main.url(forResource: "AppIconDark", withExtension: "png"), let i = NSImage(contentsOf: u) { NSApp.applicationIconImage = i }
        else { NSApp.applicationIconImage = nil }
    }
    @objc func zoomIn() { model.setZoom(model.zoom + 0.1) }
    @objc func zoomOut() { model.setZoom(model.zoom - 0.1) }
    @objc func zoomReset() { model.setZoom(1) }
    @objc func openPalette() { showWindow(); model.showPalette.toggle() }
    @objc func openShortcuts() { showWindow(); model.showShortcuts = true }
    @objc func refreshAll() { model.pageErrors = [:]; model.syncAll() }
    @objc func openSettings() { model.page = .settings; showWindow() }
    @objc func copyCode() { model.copy(model.server.code) }

    // MARK: notifications

    func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .list, .sound] }
    func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse) async {
        let info = r.notification.request.content.userInfo
        let action = r.actionIdentifier
        let text = (r as? UNTextInputNotificationResponse)?.userText
        await MainActor.run {
            switch action {
            case "reply", "copy":
                model.handleBannerAction(action, userInfo: info, text: text)
            default:
                if let key = info["key"] as? String { model.server.broadcast(["t": "notif_dismiss", "key": key]) }
                if action == UNNotificationDefaultActionIdentifier { model.handleBannerAction("open", userInfo: info, text: nil); showWindow() }
            }
        }
    }

    // MARK: test hook

    func snapshot(to path: String) {
        let pages = ProcessInfo.processInfo.environment["PARITY_PAGES"]?.split(separator: ",").map(String.init) ?? ["Messages"]
        if let a = ProcessInfo.processInfo.environment["PARITY_APPEARANCE"] { window.appearance = NSAppearance(named: a == "dark" ? .darkAqua : .aqua) }
        var delay = Double(ProcessInfo.processInfo.environment["PARITY_SNAPSHOT_AFTER"] ?? "") ?? 2.5
        for p in pages {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [self] in
                if let pg = Page(rawValue: p) { model.page = pg }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [self] in
                    let pr = Process(); pr.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                    pr.arguments = ["-x", "-o", "-l", String(window.windowNumber), "\(path)-\(p).png"]
                    try? pr.run(); pr.waitUntilExit()
                    if !FileManager.default.fileExists(atPath: "\(path)-\(p).png"), let v = window.contentView?.superview, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                        v.cacheDisplay(in: v.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(path)-\(p).png"))
                    }
                }
            }
            delay += 2.5
        }
    }
}

extension Array { subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil } }

/// Transparent view over the menu-bar icon so files can be dropped on it to send them to the phone.
final class StatusDropView: NSView {
    var onDrop: (([URL]) -> Void)?
    override init(frame: NSRect) { super.init(frame: frame); registerForDraggedTypes([.fileURL]) }
    required init?(coder: NSCoder) { nil }
    override func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation { .copy }
    override func performDragOperation(_ s: NSDraggingInfo) -> Bool {
        guard let urls = s.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty else { return false }
        onDrop?(urls); return true
    }
    /// Clicks must reach the menu-bar button underneath; only drags land here.
    override func hitTest(_ p: NSPoint) -> NSView? {
        switch NSApp.currentEvent?.type {
        case .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp, .mouseMoved, .mouseEntered, .mouseExited, .scrollWheel: return nil
        default: return self
        }
    }
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.run()
