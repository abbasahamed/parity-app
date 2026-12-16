import SwiftUI

/// Home: what your phone is doing and what is waiting for you, in one screen.
struct HomeView: View {
    @ObservedObject var model: AppModel
    @State private var draft = ""
    @FocusState private var focus: Bool

    private var greeting: String {
        let h = Calendar.current.component(.hour, from: Date())
        let g = h < 5 ? "Good night" : h < 12 ? "Good morning" : h < 18 ? "Good afternoon" : "Good evening"
        let first = NSFullUserName().split(separator: " ").first.map(String.init) ?? ""
        return first.isEmpty ? g : "\(g), \(first)"
    }

    private var statusLine: String {
        guard model.connected else { return model.paired ? "Waiting for your phone" : "No phone paired" }
        var parts: [String] = []
        if let b = model.battery { parts.append("\(b)% battery\(model.charging ? ", charging" : "")") }
        if let s = model.status {
            parts.append(s.net == "wifi" ? (s.wifiName.isEmpty ? "Wi-Fi" : s.wifiName) : (s.net == "cell" ? "Mobile data" : "No connection"))
            if s.storageFree > 0 { parts.append(ByteCountFormatter.string(fromByteCount: s.storageFree, countStyle: .file) + " free") }
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                HStack(spacing: 16) {
                    Avatar(text: NSFullUserName(), size: 46)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(greeting).font(.system(size: 16, weight: .semibold))
                        Text(Date().formatted(.dateTime.weekday(.wide).day().month(.wide))).font(.system(size: 13)).foregroundStyle(Color.pbSub)
                    }
                    Spacer()
                    Button { model.page = .notifications } label: {
                        Image(systemName: "bell").overlay(alignment: .topTrailing) {
                            if !model.notifications.isEmpty { Circle().fill(Color.bad).frame(width: 8, height: 8).offset(x: 3, y: -2) }
                        }
                    }.buttonStyle(RoundStyle(size: 40)).accessibilityLabel("Notifications, \(model.notifications.count)")
                }
                .padding(.top, 32).padding(.bottom, 16)

                hero
                tiles.padding(.top, 24)
            }
            .padding(.horizontal, 28).padding(.bottom, 32).frame(maxWidth: 880)
            .frame(maxWidth: .infinity)
        }
    }

    private var hero: some View {
        VStack(spacing: 8) {
            Orb(connected: model.connected).padding(.top, 8)
            Text(model.connected ? "Your \(model.phoneName.isEmpty ? "phone" : model.phoneName)\nis connected" : "Your phone\nis offline")
                .font(.system(size: 26, weight: .semibold)).tracking(-0.6).multilineTextAlignment(.center).padding(.top, 8)
            Text(statusLine).font(.system(size: 14)).foregroundStyle(Color.pbSub)
            HStack(spacing: 8) {
                ForEach([Page.messages, .calls, .photos, .files], id: \.self) { p in
                    Button(p.rawValue) { model.page = p }.buttonStyle(ChipStyle(on: false))
                }
            }.padding(.top, 12)
            HStack(spacing: 8) {
                Image(systemName: "doc.on.clipboard").foregroundStyle(Color.pbSub).padding(.leading, 8)
                TextField("Send text to your phone's clipboard…", text: $draft).textFieldStyle(.plain).focused($focus)
                    .font(.system(size: 14)).frame(height: 38).onSubmit(send)
                Button(action: send) { Image(systemName: "arrow.up") }.buttonStyle(RoundStyle(size: 34, ink: true))
                    .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty || !model.connected).accessibilityLabel("Send to phone")
            }
            .padding(.leading, 12).padding(.trailing, 4).padding(.vertical, 4).well(26).padding(.top, 16)
        }
        .padding(.horizontal, 24).padding(.vertical, 20)
        .frame(maxWidth: .infinity)
        .raised(34, fill: .pbCard)
    }

    private func send() {
        let t = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, model.connected else { return }
        model.sendClip(t); draft = ""
        model.flashToast("Sent to your phone's clipboard", icon: "iphone")
    }

    private var tiles: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Waiting for you").pbSection().padding(.horizontal, 4)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 16)], spacing: 16) {
                tile(.messages, "\(model.unreadThreadCount)", "Unread messages", model.unreadThreadCount == 0 ? "All read" : "Open your inbox")
                tile(.calls, "\(model.missedCallCount)", "Missed calls", model.missedCallCount == 0 ? "Nothing missed" : "Call back")
                tile(.notifications, "\(model.notifications.count)", "Notifications", model.notifications.isEmpty ? "All caught up" : "Mirrored from your phone")
                tile(.clipboard, "\(model.clipboard.count)", "Clipboard items", model.clipboard.first.map { String($0.text.prefix(28)) } ?? "Nothing copied yet")
            }
        }
    }

    private func tile(_ p: Page, _ big: String, _ title: String, _ sub: String) -> some View {
        Button { model.page = p } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .bottom) {
                    Text(big).font(.system(size: 34, weight: .semibold)).tracking(-0.8)
                    Spacer()
                    Image(systemName: p.icon).font(.system(size: 17)).foregroundStyle(Color.pbSub)
                }
                .padding(16).frame(height: 84, alignment: .bottom)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.pbSel))
                Text(title).font(.system(size: 14, weight: .semibold)).padding(.horizontal, 8).padding(.top, 12)
                Text(sub).font(.system(size: 13)).foregroundStyle(Color.pbSub).lineLimit(1).padding(.horizontal, 8).padding(.top, 2)
            }
            .padding(8).padding(.bottom, 8).frame(maxWidth: .infinity, alignment: .leading)
            .raised(24, small: true).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

/// Soft sage orb with a phone glyph; it rings out gently while connected.
struct Orb: View {
    let connected: Bool
    @State private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body: some View {
        ZStack {
            if connected && !reduce {
                Circle().stroke(Color.pbAccent.opacity(0.55), lineWidth: 2).frame(width: 118, height: 118)
                    .scaleEffect(pulse ? 1.3 : 1).opacity(pulse ? 0 : 0.8)
            }
            Circle().fill(Color.pbCard).frame(width: 118, height: 118)
                .shadow(color: .pbHi, radius: 8, x: -5, y: -5).shadow(color: .pbLo, radius: 14, x: 6, y: 8)
            Circle().fill(RadialGradient(colors: [connected ? Color.pbOrbA : Color.pbAccent.opacity(0.25), connected ? Color.pbOrbB : Color.pbAccent.opacity(0.1)], center: .topLeading, startRadius: 4, endRadius: 80))
                .frame(width: 92, height: 92)
            Image(systemName: connected ? "iphone.gen3" : "iphone.slash").font(.system(size: 34, weight: .light)).foregroundStyle(Color.pbText.opacity(connected ? 0.85 : 0.5))
        }
        .frame(width: 140, height: 140)
        .onAppear { if connected && !reduce { withAnimation(.easeOut(duration: 2.2).repeatForever(autoreverses: false)) { pulse = true } } }
        .accessibilityHidden(true)
    }
}
