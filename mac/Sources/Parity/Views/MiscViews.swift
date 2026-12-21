import SwiftUI
import AppKit
import ServiceManagement
import UniformTypeIdentifiers

// MARK: Notifications

struct NotificationsView: View {
    @ObservedObject var model: AppModel
    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Notifications", subtitle: "Mirrored from your phone") {
                if !model.notifications.isEmpty {
                    Button("Clear all") { model.notifications.forEach { model.dismissNotification($0) } }.buttonStyle(.pbGhostSmall)
                }
            }
            if model.notifications.isEmpty {
                EmptyState(icon: "bell.slash", title: "All caught up", subtitle: "Notifications from your phone appear here and as Mac banners. Turn mirroring on in the phone app.")
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(model.notifications) { n in
                            HStack(alignment: .top, spacing: 12) {
                                NotifIcon(model: model, n: n)
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(n.app).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.pbSub)
                                        Spacer()
                                        Text(shortTime(n.time)).font(.system(size: 12)).foregroundStyle(Color.pbSub)
                                    }
                                    if !n.title.isEmpty { Text(n.title).font(.system(size: 14, weight: .semibold)) }
                                    if !n.text.isEmpty { Text(n.text).font(.system(size: 13)).foregroundStyle(Color.pbSub).lineLimit(4) }
                                    if let code = OTP.extract(n.text) {
                                        Button { model.copy(code) } label: { Label("Copy code \(code)", systemImage: "doc.on.doc").font(.system(size: 12, weight: .semibold)) }
                                            .buttonStyle(.pbGhostSmall)
                                    }
                                    if n.canReply { NotifReply(model: model, n: n) }
                                }
                                Button { model.dismissNotification(n) } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)) }.buttonStyle(RoundStyle(size: 28)).accessibilityLabel("Dismiss")
                            }.card()
                            .contentShape(Rectangle())
                            .onTapGesture { model.openNotificationOnPhone(n) }
                            .help("Click to open on your phone")
                        }
                    }.padding(.horizontal, 28).padding(.bottom, 24)
                }
            }
        }
    }
}

struct NotifReply: View {
    let model: AppModel
    let n: NotifItem
    @State private var text = ""
    var body: some View {
        HStack {
            TextField("Reply", text: $text).textFieldStyle(PBFieldStyle()).onSubmit(send)
            Button("Send", action: send).buttonStyle(.pbInkSmall).disabled(text.isEmpty)
        }.padding(.top, 4)
    }
    func send() { model.replyToNotification(n, text: text); text = "" }
}

// MARK: Clipboard

struct ClipboardView: View {
    @ObservedObject var model: AppModel
    @State private var draft = ""
    @State private var query = ""

    var shown: [ClipItem] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? model.clipboard : model.clipboard.filter { !$0.isImage && $0.text.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Clipboard", subtitle: model.syncClip ? "Text synced with your phone · images kept on this Mac" : "Sync is off") {
                HStack(spacing: 12) {
                    if model.clipboard.contains(where: { !$0.pinned }) { Button("Clear") { model.clearClips() }.buttonStyle(.pbGhostSmall) }
                    Toggle("Sync", isOn: $model.syncClip).onChange(of: model.syncClip) { _, v in UserDefaults.standard.set(v, forKey: "syncClip") }
                }
            }
            HStack(spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Color.pbSub)
                    TextField("Search history", text: $query).textFieldStyle(.plain)
                }.padding(.horizontal, 16).frame(height: 40).well(20).frame(width: 240)
                TextField("Type something to send to your phone…", text: $draft).textFieldStyle(PBFieldStyle()).onSubmit(send)
                Button("Send", action: send).buttonStyle(.pbInkSmall).disabled(draft.isEmpty || !model.connected)
            }.padding(.horizontal, 28).padding(.bottom, 16)
            if shown.isEmpty {
                EmptyState(icon: query.isEmpty ? "doc.on.clipboard" : "magnifyingglass", title: query.isEmpty ? "Nothing copied yet" : "No matches",
                           subtitle: query.isEmpty ? "Copy text or an image on either device and it shows up here." : "Nothing in your history matches “\(query)”.")
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(shown) { c in ClipRow(model: model, clip: c) }
                    }.padding(.horizontal, 28).padding(.bottom, 24)
                }
            }
        }
    }
    func send() { guard !draft.isEmpty else { return }; model.sendClip(draft); draft = "" }
}

struct ClipRow: View {
    @ObservedObject var model: AppModel
    let clip: ClipItem
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: clip.fromPhone ? "iphone" : "laptopcomputer").foregroundStyle(Color.pbSub).frame(width: 34, height: 34).well(17)
            VStack(alignment: .leading, spacing: 4) {
                if let p = clip.imagePath, let img = ClipImageCache.image(p) {
                    Image(nsImage: img).resizable().scaledToFit().frame(maxWidth: 260, maxHeight: 150, alignment: .leading)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .onDrag { NSItemProvider(contentsOf: URL(fileURLWithPath: p)) ?? NSItemProvider() }
                } else {
                    Text(clip.text).font(.system(size: 13)).lineLimit(4).textSelection(.enabled)
                }
                Text("\(clip.fromPhone ? "From phone" : "From Mac") · \(shortTime(clip.date))").font(.system(size: 12)).foregroundStyle(Color.pbSub)
            }
            Spacer()
            Button { model.togglePinClip(clip) } label: { Image(systemName: clip.pinned ? "pin.fill" : "pin") }.buttonStyle(RoundStyle(size: 30)).help(clip.pinned ? "Unpin" : "Pin").accessibilityLabel(clip.pinned ? "Unpin" : "Pin")
            Button { clip.isImage ? model.copyImage(clip) : model.copy(clip.text) } label: { Image(systemName: "doc.on.doc") }.buttonStyle(RoundStyle(size: 30)).help("Copy").accessibilityLabel("Copy")
            Button { clip.isImage ? model.sendClipImage(clip) : model.sendClip(clip.text) } label: { Image(systemName: "paperplane") }
                .buttonStyle(RoundStyle(size: 30)).help(clip.isImage ? "Send to phone (saves to Downloads/Parity)" : "Send to phone").accessibilityLabel("Send to phone").disabled(!model.connected)
            Button { model.deleteClip(clip) } label: { Image(systemName: "trash") }.buttonStyle(RoundStyle(size: 30)).help("Delete").accessibilityLabel("Delete")
        }.card()
    }
}

// MARK: Alarms

struct AlarmsView: View {
    @ObservedObject var model: AppModel
    @State private var time = Calendar.current.date(bySettingHour: 7, minute: 0, second: 0, of: Date()) ?? Date()
    @State private var label = ""
    private let timers = [(5, "5 min"), (10, "10 min"), (15, "15 min"), (30, "30 min"), (60, "1 hour")]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PageHeader(title: "Alarms", subtitle: "Control your phone's clock") {
                    Button { model.refreshAlarm() } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(RoundStyle(size: 34)).accessibilityLabel("Refresh")
                }.padding(.horizontal, -28)

                // next alarm
                HStack(spacing: 16) {
                    ZStack {
                        Circle().fill(Color.pbAccent).frame(width: 64, height: 64)
                        Image(systemName: "alarm").font(.system(size: 28, weight: .light)).foregroundStyle(Color.pbAccentInk)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Next alarm").font(.system(size: 13)).foregroundStyle(Color.pbSub)
                        if let a = model.nextAlarm {
                            Text(a.formatted(date: .omitted, time: .shortened)).font(.system(size: 40, weight: .semibold)).tracking(-1)
                            Text(a.formatted(.dateTime.weekday(.wide).day().month(.wide)) + " · " + a.formatted(.relative(presentation: .named)))
                                .font(.system(size: 13)).foregroundStyle(Color.pbSub)
                        } else {
                            Text("No alarm set").font(.system(size: 26, weight: .semibold)).foregroundStyle(Color.pbSub)
                        }
                    }
                    Spacer()
                }.card()

                // new alarm
                VStack(alignment: .leading, spacing: 12) {
                    Text("New alarm on your phone").font(.system(size: 15, weight: .semibold))
                    HStack(spacing: 16) {
                        DatePicker("", selection: $time, displayedComponents: .hourAndMinute).labelsHidden().datePickerStyle(.field).scaleEffect(1.3).frame(width: 110)
                        TextField("Label (optional)", text: $label).textFieldStyle(PBFieldStyle())
                        Button("Set alarm") {
                            let c = Calendar.current.dateComponents([.hour, .minute], from: time)
                            model.setAlarm(hour: c.hour ?? 7, minute: c.minute ?? 0, label: label)
                        }.buttonStyle(.pbInkSmall).disabled(!model.connected)
                    }
                }.card()

                VStack(alignment: .leading, spacing: 12) {
                    Text("Start a timer").font(.system(size: 15, weight: .semibold))
                    HStack {
                        ForEach(timers, id: \.0) { m, t in
                            Button(t) { model.setTimer(seconds: m * 60, label: "") }.buttonStyle(.pbGhostSmall).disabled(!model.connected)
                        }
                    }
                    Text("Android only shares your next alarm with other apps, so existing alarms can't be edited from the Mac.")
                        .font(.system(size: 12)).foregroundStyle(Color.pbSub)
                }.card()
            }.padding(.horizontal, 28).padding(.bottom, 28)
        }
    }
}

// MARK: Files

struct FilesView: View {
    @ObservedObject var model: AppModel
    @State private var targeted = false
    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Files", subtitle: "Drop files to send them to your phone") {
                Button("Open received folder") {
                    try? FileManager.default.createDirectory(at: Server.receiveDir, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(Server.receiveDir)
                }.buttonStyle(.pbGhostSmall)
            }
            VStack(spacing: 12) {
                Image(systemName: "arrow.down.doc").font(.system(size: 34, weight: .light)).foregroundStyle(Color.pbSub)
                Text(targeted ? "Release to send" : "Drop files here").font(.system(size: 15, weight: .semibold))
                Button("Choose files…") {
                    let p = NSOpenPanel(); p.allowsMultipleSelection = true; p.canChooseDirectories = false
                    if p.runModal() == .OK { model.sendFiles(p.urls) }
                }.buttonStyle(.pbInkSmall).disabled(!model.connected)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 32)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [8]))
                .foregroundStyle(targeted ? AnyShapeStyle(Color.pbDark) : AnyShapeStyle(Color.pbFaint.opacity(0.7))))
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(targeted ? Color.pbAccent.opacity(0.3) : Color.clear))
            .padding(.horizontal, 28)
            .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
                for p in providers {
                    _ = p.loadObject(ofClass: URL.self) { url, _ in if let url { DispatchQueue.main.async { model.sendFiles([url]) } } }
                }
                return true
            }
            Text("Received from phone").font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 28).padding(.top, 24)
            if model.received.isEmpty {
                EmptyState(icon: "tray", title: "Nothing received yet", subtitle: "Use Share → Parity on your phone to send files here.")
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(model.received, id: \.self) { u in
                            HStack {
                                Image(systemName: "doc").foregroundStyle(Color.pbSub)
                                Text(u.lastPathComponent).lineLimit(1)
                                Spacer()
                                Button("Show") { NSWorkspace.shared.activateFileViewerSelecting([u]) }.buttonStyle(.pbGhostSmall)
                            }.card()
                        }
                    }.padding(.horizontal, 28).padding(.vertical, 8)
                }
            }
        }
    }
}

// MARK: Settings

/// QR pairing (recommended, 128-bit secret) with the 6-digit code as a fallback.
struct PairCard: View {
    @ObservedObject var model: AppModel
    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            QRView(text: model.pairingURL, size: 140).padding(12).background(Color.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            VStack(alignment: .leading, spacing: 8) {
                Text("Open Parity on the phone and tap “Scan QR code”, or use your camera app. The code changes after every pairing.")
                    .font(.system(size: 13)).foregroundStyle(Color.pbSub)
                Divider().overlay(Color.pbHair).padding(.vertical, 2)
                Text("No camera? Pick this Mac in the phone app and enter:").font(.system(size: 12)).foregroundStyle(Color.pbSub)
                Text(model.code.count == 6 ? "\(model.code.prefix(3)) \(model.code.suffix(3))" : model.code)
                    .font(.system(size: 24, weight: .semibold, design: .monospaced)).textSelection(.enabled)
            }
            Spacer(minLength: 0)
        }.padding(.vertical, 4)
    }
}

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @State private var login = SMAppService.mainApp.status == .enabled

    private func row<T: View>(_ title: String, _ sub: String = "", @ViewBuilder trailing: () -> T) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14, weight: .medium))
                if !sub.isEmpty { Text(sub).font(.system(size: 12)).foregroundStyle(Color.pbSub) }
            }
            Spacer(minLength: 12)
            trailing()
        }.padding(.vertical, 4)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PageHeader(title: "Settings", subtitle: "Pairing and preferences") { EmptyView() }.padding(.horizontal, -28)

                HStack(spacing: 16) {
                    Image(systemName: "iphone.gen3").font(.system(size: 20, weight: .light)).foregroundStyle(Color.pbSub).frame(width: 48, height: 48).well(24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.paired ? (model.phoneName.isEmpty ? "Paired phone" : model.phoneName) : "No phone paired").font(.system(size: 15, weight: .semibold))
                        Text(model.connected ? "Connected, encrypted" : (model.paired ? "Offline" : "Waiting for pairing")).font(.system(size: 13)).foregroundStyle(Color.pbSub)
                    }
                    Spacer()
                    if model.paired { Button("Forget phone") { model.forgetPhone() }.buttonStyle(.pbGhostSmall) }
                }.card()

                VStack(alignment: .leading, spacing: 12) {
                    Text("Pair a phone").pbSection()
                    PairCard(model: model)
                }.card()

VStack(alignment: .leading, spacing: 8) {
                    Text("General").pbSection().padding(.bottom, 4)
                    row("Sync clipboard", "Text you copy on one device is available on the other") {
                        Toggle("", isOn: $model.syncClip).labelsHidden().onChange(of: model.syncClip) { _, v in UserDefaults.standard.set(v, forKey: "syncClip") }
                    }
                    Divider().overlay(Color.pbHair)
                    row("Phone notifications as Mac banners") {
                        Toggle("", isOn: $model.mirror).labelsHidden().onChange(of: model.mirror) { _, v in UserDefaults.standard.set(v, forKey: "mirror") }
                    }
                    Divider().overlay(Color.pbHair)
                    row("Copy verification codes automatically", "A code in a text or notification goes straight to your clipboard") {
                        Toggle("", isOn: $model.autoCopyCodes).labelsHidden().onChange(of: model.autoCopyCodes) { _, v in UserDefaults.standard.set(v, forKey: "autoCopyCodes") }
                    }
                    Divider().overlay(Color.pbHair)
                    row("Open Parity at login") {
                        Toggle("", isOn: $login).labelsHidden().onChange(of: login) { _, v in
                            do { if v { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
                            catch { model.lastError = "Login item: \(error.localizedDescription)" }
                        }
                    }
                    Divider().overlay(Color.pbHair)
                    row("Connection help", "Wi-Fi, hotspot and pairing tips") {
                        Button("Open") { model.showHelp = true }.buttonStyle(.pbGhostSmall)
                    }
                }.card()

                Text("Everything stays on your Wi-Fi and is encrypted end to end between your phone and this Mac.")
                    .font(.system(size: 12)).foregroundStyle(Color.pbSub).padding(.horizontal, 4)
            }.padding(.horizontal, 28).padding(.bottom, 28).frame(maxWidth: 760).frame(maxWidth: .infinity)
        }
    }
}


/// Sender picture (or brand logo) with the app's icon as a small badge, like the Android notification shade.
struct NotifIcon: View {
    let model: AppModel
    let n: NotifItem
    @State private var tick = 0
    var body: some View {
        let who = model.senderLogo(n.title), app = model.appIcon(n.pkg)
        ZStack(alignment: .bottomTrailing) {
            if let who { Image(nsImage: who).resizable().scaledToFill().frame(width: 38, height: 38).clipShape(Circle()) }
            else if let app { Image(nsImage: app).resizable().scaledToFit().frame(width: 38, height: 38).clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous)) }
            else { Avatar(text: n.app, size: 38) }
            if who != nil, let app {
                Image(nsImage: app).resizable().frame(width: 16, height: 16).clipShape(Circle())
                    .overlay(Circle().strokeBorder(Color.pbCard, lineWidth: 1.5)).offset(x: 3, y: 3)
            }
        }
        .id(tick)
        .onReceive(NotificationCenter.default.publisher(for: .pbLogos)) { _ in tick += 1 }
    }
}

/// Clipboard images decoded once (at display size) instead of on every redraw.
enum ClipImageCache {
    private static let cache = NSCache<NSString, NSImage>()
    static func image(_ path: String) -> NSImage? {
        if let i = cache.object(forKey: path as NSString) { return i }
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceShouldCacheImmediately: true,
                                                                   kCGImageSourceThumbnailMaxPixelSize: 640, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else { return nil }
        let i = NSImage(cgImage: cg, size: NSSize(width: cg.width / 2, height: cg.height / 2))
        cache.setObject(i, forKey: path as NSString); return i
    }
}
