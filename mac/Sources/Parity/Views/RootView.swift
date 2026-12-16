import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct RootView: View {
    @ObservedObject var model: AppModel
    @State private var dropping = false

    /// Scales the whole interface (type, spacing, images) by laying it out at window size ÷ zoom, then magnifying.
    /// The zoom is capped so the layout never gets smaller than its minimum size.
    var body: some View {
        GeometryReader { g in
            let z = max(0.5, min(model.zoom, g.size.width / 960, g.size.height / 640))
            content
                .frame(width: g.size.width / z, height: g.size.height / z)
                .scaleEffect(z, anchor: .topLeading)
                .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
        }
        .ignoresSafeArea()
    }

    /// Opens and closes the sidebar; sits beside the traffic lights so it never moves.
    private var sidebarToggle: some View {
        Button { model.toggleSidebar() } label: { Image(systemName: "sidebar.left") }
            .buttonStyle(RoundStyle(size: 28))
            .help(model.sidebarOpen ? "Hide sidebar (⌃⌘S)" : "Show sidebar (⌃⌘S)")
            .accessibilityLabel(model.sidebarOpen ? "Hide sidebar" : "Show sidebar")
            .padding(.leading, 84).padding(.top, 9)
    }

    private var content: some View {
        HStack(spacing: 0) {
            Sidebar(model: model).frame(width: 252).padding(.leading, 16).padding(.top, 48).padding(.bottom, 16)
                .frame(width: model.sidebarOpen ? 268 : 0, alignment: .trailing)
                .opacity(model.sidebarOpen ? 1 : 0)
                .allowsHitTesting(model.sidebarOpen)
                .accessibilityHidden(!model.sidebarOpen)
            ZStack(alignment: .top) {
                if !model.paired && !model.connected {
                    PairingView(model: model)
                } else {
                    VStack(spacing: 0) {
                        if !model.connected { OfflineBanner(model: model) }
                        else if let e = model.pageErrors[model.page] { PageErrorBar(model: model, text: e) }
                        Group {
                            switch model.page {
                            case .home: HomeView(model: model)
                            case .messages: MessagesView(model: model)
                            case .calls: CallsView(model: model)
                            case .photos: PhotosView(model: model)
                            case .notifications: NotificationsView(model: model)
                            case .clipboard: ClipboardView(model: model)
                            case .phone: PhoneView(model: model)
                            case .alarms: AlarmsView(model: model)
                            case .files: FilesView(model: model)
                            case .automations: AutomationsView(model: model)
                            case .settings: SettingsView(model: model)
                            }
                        }
                        .transition(.opacity)
                    }
                }
                if !model.transfers.isEmpty { TransferStack(model: model) }
                if let e = model.lastError { ErrorToast(text: e) { model.lastError = nil } }
            }
            .overlay(alignment: .bottom) { if let f = model.flash { FlashToast(flash: f) } }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay { if dropping { DropOverlay(connected: model.connected) } }
        }
        .background(LinearGradient(colors: [.pbTop, .pbBot], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
        .overlay(alignment: .topLeading) { sidebarToggle }
        .ignoresSafeArea()
        .foregroundStyle(Color.pbText)
        .toggleStyle(PBSwitchStyle())
        .tint(Color.pbDark)
        .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in
            // Anything dropped on the window (that isn't a message photo) is sent to the phone.
            var urls: [URL] = []
            let group = DispatchGroup()
            for p in providers {
                group.enter()
                _ = p.loadObject(ofClass: URL.self) { u, _ in if let u { urls.append(u) }; group.leave() }
            }
            group.notify(queue: .main) { model.sendFiles(urls) }
            return true
        }
        .task {   // test hooks for snapshots
            let e = ProcessInfo.processInfo.environment
            if e["PARITY_PALETTE"] != nil { try? await Task.sleep(nanoseconds: 1_500_000_000); model.showPalette = true }
            if let f = e["PARITY_SEND_FILE"] { try? await Task.sleep(nanoseconds: 3_000_000_000); model.sendFiles([URL(fileURLWithPath: f)]) }
            if e["PARITY_TOAST"] != nil { try? await Task.sleep(nanoseconds: 3_000_000_000); model.flashToast("Copied") }
        }
        .overlay { if model.showPalette { CommandPalette(model: model) } }
        .animation(.easeOut(duration: 0.16), value: model.showPalette)
        .sheet(isPresented: $model.showHelp) { HelpSheet(model: model) }
        .sheet(isPresented: $model.showShortcuts) { ShortcutSheet(model: model) }
        .frame(minWidth: 960, minHeight: 640)
        .onChange(of: model.page) { _, _ in model.markVisibleSeen() }
        .onChange(of: model.selectedThread) { _, _ in model.markVisibleSeen() }
        .onChange(of: model.threads) { _, _ in model.markVisibleSeen() }
        .onChange(of: model.calls) { _, _ in model.markVisibleSeen() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.markVisibleSeen() }
    }
}

struct OfflineBanner: View {
    @ObservedObject var model: AppModel
    var lastSeenText: String {
        guard let d = model.lastSeen else { return "" }
        return " Last connected \(d.formatted(.relative(presentation: .named)))."
    }
    var body: some View {
        HStack(spacing: 12) {
            ProgressView().controlSize(.small)
            Text("Looking for your phone. Use the same Wi-Fi, or join the phone's hotspot.\(lastSeenText)").font(.system(size: 13)).lineLimit(2)
            Spacer()
            Button("Troubleshoot") { model.showHelp = true }.buttonStyle(.pbGhostSmall)
        }
        .padding(.leading, 16).padding(.trailing, 12).padding(.vertical, 8)
        .raised(22, small: true)
        .padding(.top, 16).padding(.horizontal, 28)
    }
}

struct ErrorToast: View {
    let text: String
    let close: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.circle").foregroundStyle(Color.bad)
            Text(text).font(.system(size: 13)).lineLimit(2)
            Button { close() } label: { Image(systemName: "xmark") }.buttonStyle(.plain).accessibilityLabel("Dismiss")
        }
        .padding(.horizontal, 16).padding(.vertical, 12).raised(24, small: true).padding(.top, 16)
        .task { try? await Task.sleep(nanoseconds: 6_000_000_000); close() }
    }
}

/// Floating rounded sidebar card. One ink pill glides to whichever row (or the phone card) was tapped.
struct Sidebar: View {
    @ObservedObject var model: AppModel
    @Namespace private var glide

    private func badge(_ p: Page) -> Int {
        switch p {
        case .messages: return model.unreadThreadCount
        case .calls: return model.missedCallCount
        case .notifications: return model.notifications.count
        default: return 0
        }
    }

    static let glideAnimation = Animation.spring(response: 0.34, dampingFraction: 0.82)

    private func row(_ p: Page) -> some View {
        let on = model.page == p
        return Button { withAnimation(Self.glideAnimation) { model.page = p } } label: {
            HStack(spacing: 12) {
                Image(systemName: p.icon).font(.system(size: 15, weight: .regular)).frame(width: 20)
                Text(p.rawValue).font(.system(size: 14, weight: on ? .semibold : .medium))
                Spacer(minLength: 4)
                if badge(p) > 0 { Text("\(badge(p))").font(.system(size: 12, weight: .medium)).opacity(on ? 0.85 : 0.7) }
            }
            .padding(.horizontal, 12).frame(height: 38)
            .foregroundStyle(on ? Color.pbDarkInk : Color.pbSub)
            .background { if on { Capsule().fill(Color.pbDark).matchedGeometryEffect(id: "pill", in: glide) } }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 12) {
                Image(systemName: "dot.radiowaves.up.forward").font(.system(size: 16, weight: .semibold)).frame(width: 20)
                Text("Parity").font(.system(size: 17, weight: .semibold)).tracking(-0.3)
            }
            .padding(.horizontal, 12).padding(.top, 16).padding(.bottom, 12)
            row(.home); row(.messages); row(.calls); row(.photos); row(.notifications); row(.clipboard)
            Text("Tools").font(.system(size: 12)).foregroundStyle(Color.pbFaint).padding(.horizontal, 12).padding(.top, 16).padding(.bottom, 4)
            row(.alarms); row(.files); row(.automations)
            Spacer(minLength: 8)
            row(.settings)
            PhoneCard(model: model, glide: glide).padding(.top, 8)
        }
        .padding(.horizontal, 12).padding(.top, 4).padding(.bottom, 12)
        .frame(maxHeight: .infinity, alignment: .top)
        .raised(30)
    }
}

/// The phone at the bottom of the sidebar: status and the Phone page in one button.
struct PhoneCard: View {
    @ObservedObject var model: AppModel
    var glide: Namespace.ID
    var body: some View {
        let on = model.page == .phone
        let level = Double(model.battery ?? 0) / 100
        Button { withAnimation(Sidebar.glideAnimation) { model.page = .phone } } label: {
            HStack(spacing: 12) {
                ZStack {
                    Circle().stroke((on ? Color.pbDarkInk : Color.pbText).opacity(0.14), lineWidth: 3)
                    if model.connected { Circle().trim(from: 0, to: max(0.03, level)).stroke(model.charging ? Color.good : (level <= 0.2 ? Color.bad : (on ? Color.pbDarkInk : Color.pbText)), style: StrokeStyle(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90)) }
                    Image(systemName: model.connected ? "iphone.gen3" : "iphone.slash").font(.system(size: 15, weight: .regular))
                }
                .frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.paired || model.connected ? (model.phoneName.isEmpty ? "Your phone" : model.phoneName) : "No phone")
                        .font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    HStack(spacing: 5) {
                        Circle().fill(model.connected ? Color.good : Color.bad).frame(width: 6, height: 6).accessibilityHidden(true)
                        Text(model.connected ? "Connected" : "Offline").lineLimit(1).fixedSize()
                        if let b = model.battery, model.connected {
                            Text("· \(b)%").lineLimit(1).fixedSize()
                            if model.charging { Image(systemName: "bolt.fill").font(.system(size: 8)).foregroundStyle(Color.good) }
                        }
                    }.font(.system(size: 12)).opacity(0.75)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).frame(height: 62)
            .foregroundStyle(on ? Color.pbDarkInk : Color.pbText)
            .background {
                if on { Capsule().fill(Color.pbDark).matchedGeometryEffect(id: "pill", in: glide) }
                else { Capsule().fill(Color.pbWell).overlay(Capsule().strokeBorder(Color.pbHair, lineWidth: 0.75)) }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("\(model.phoneName), \(model.connected ? "connected" : "offline"). Open phone page"))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct PairingView: View {
    @ObservedObject var model: AppModel
    var formatted: String { model.code.count == 6 ? "\(model.code.prefix(3)) \(model.code.suffix(3))" : model.code }
    var body: some View {
        VStack(spacing: 24) {
            VStack(spacing: 8) {
                Text("Connect your Android phone").pbTitle()
                Text("Open Parity on your phone (same Wi-Fi) and tap “Scan QR code”.")
                    .foregroundStyle(Color.pbSub).multilineTextAlignment(.center).frame(maxWidth: 420)
            }
            QRView(text: model.pairingURL, size: 200).padding(16).background(Color.white, in: RoundedRectangle(cornerRadius: 22, style: .continuous)).raised(22, fill: .white)
            VStack(spacing: 4) {
                Text("or pick this Mac in the app and enter").font(.system(size: 13)).foregroundStyle(Color.pbSub)
                Text(formatted).font(.system(size: 34, weight: .semibold, design: .monospaced)).tracking(2).textSelection(.enabled)
            }
            Label("Waiting for your phone…", systemImage: "dot.radiowaves.left.and.right").foregroundStyle(Color.pbSub)
            InstallOnPhoneCard()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Shows a real reason when a page can't load (missing permission, phone asleep) instead of a silently empty page.
struct PageErrorBar: View {
    @ObservedObject var model: AppModel
    let text: String
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.circle").foregroundStyle(Color.bad)
            Text(text).font(.system(size: 13)).lineLimit(2)
            Spacer()
            if text.hasPrefix("Allow ") { Button("Open on phone") { model.openPhoneSettings() }.buttonStyle(.pbGhostSmall) }
            Button("Retry") { model.pageErrors[model.page] = nil; model.syncAll() }.buttonStyle(.pbInkSmall)
        }
        .padding(.leading, 16).padding(.trailing, 12).padding(.vertical, 8)
        .raised(22, small: true)
        .padding(.top, 16).padding(.horizontal, 28)
    }
}

struct TransferStack: View {
    @ObservedObject var model: AppModel
    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            Spacer()
            ForEach(model.transfers.suffix(4)) { t in
                HStack(spacing: 12) {
                    Image(systemName: t.failed ? "exclamationmark.circle.fill" : (t.finished ? "checkmark.circle.fill" : (t.outgoing ? "arrow.up.circle" : "arrow.down.circle")))
                        .foregroundStyle(t.failed ? Color.bad : (t.finished ? Color.good : Color.pbText))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(t.name).font(.system(size: 13, weight: .medium)).lineLimit(1).frame(maxWidth: 260, alignment: .leading)
                        if t.finished { Text(t.failed ? "Failed" : (t.outgoing ? "Sent" : "Received")).font(.caption2).foregroundStyle(.secondary) }
                        else { ProgressView(value: t.fraction).progressViewStyle(.linear).tint(Color.pbDark).frame(width: 200) }
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 12).raised(22, small: true)
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).allowsHitTesting(false)
        .animation(.easeOut(duration: 0.2), value: model.transfers.count)
    }
}

struct DropOverlay: View {
    let connected: Bool
    var body: some View {
        ZStack {
            Color.black.opacity(0.18)
            VStack(spacing: 12) {
                Image(systemName: connected ? "arrow.up.doc" : "wifi.slash").font(.system(size: 34, weight: .light))
                Text(connected ? "Drop to send to your phone" : "Connect your phone first").font(.system(size: 17, weight: .semibold))
            }
            .padding(.horizontal, 48).padding(.vertical, 40).raised(28)
            .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [7, 6])).foregroundStyle(Color.pbDark))
        }.allowsHitTesting(false).transition(.opacity)
    }
}

struct HelpSheet: View {
    @ObservedObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Can't connect?").pbTitle()
            VStack(alignment: .leading, spacing: 12) {
                step("wifi", "Same Wi-Fi", "The phone and this Mac must be on the same network. Guest networks and some mesh Wi-Fi block device-to-device traffic.")
                step("lock.open", "Local Network permission", "System Settings → Privacy & Security → Local Network → turn Parity on.")
                step("battery.100", "Keep the phone app alive", "Phone brands stop background apps. In Parity on the phone, open “Keep connected” for steps for your brand. Always set the app's Battery to “Unrestricted”.")
                step("personalhotspot", "No Wi-Fi? Use the phone's hotspot", "Turn on Mobile Hotspot on the phone and join it from this Mac's Wi-Fi menu. The phone finds the Mac on its own within a few seconds. Nothing needs the internet.")
                step("arrow.clockwise", "Wake it up", "Open Parity on the phone once. It reconnects by itself with back-off and whenever Wi-Fi changes.")
            }
            if let d = model.lastSeen { Text("Last connected \(d.formatted(date: .abbreviated, time: .shortened))").font(.caption).foregroundStyle(.secondary) }
            HStack { Spacer(); Button("Done") { model.showHelp = false }.buttonStyle(.pbInk).keyboardShortcut(.defaultAction) }
        }.padding(24).frame(width: 500).background(Color.pbCard)
    }
    func step(_ icon: String, _ t: String, _ d: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.system(size: 14)).foregroundStyle(Color.pbSub).frame(width: 34, height: 34).well(17)
            VStack(alignment: .leading, spacing: 2) { Text(t).font(.system(size: 14, weight: .semibold)); Text(d).font(.system(size: 13)).foregroundStyle(Color.pbSub) }
        }
    }
}
