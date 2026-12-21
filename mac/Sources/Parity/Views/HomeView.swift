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
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(greeting).pbTitle()
                    Text(Date().formatted(.dateTime.weekday(.wide).day().month(.wide))).font(.system(size: 13)).foregroundStyle(Color.pbSub)
                }
                deviceCard
                sendCard
                attention
            }
            .padding(.horizontal, 24).padding(.top, 28).padding(.bottom, 28)
            .frame(maxWidth: 820, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The one thing that matters first: is the phone reachable, and how is it doing.
    private var deviceCard: some View {
        HStack(spacing: 14) {
            Image(systemName: model.connected ? "iphone.gen3" : "iphone.slash").font(.system(size: 20, weight: .regular))
                .foregroundStyle(model.connected ? Color.pbText : Color.pbSub)
                .frame(width: 44, height: 44).background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.pbSel))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(model.phoneName.isEmpty ? "Your phone" : model.phoneName).font(.system(size: 15, weight: .semibold))
                    Circle().fill(model.connected ? Color.good : Color.bad).frame(width: 7, height: 7).accessibilityHidden(true)
                    Text(model.connected ? "Connected" : "Offline").font(.system(size: 12)).foregroundStyle(Color.pbSub)
                }
                Text(statusLine).font(.system(size: 13)).foregroundStyle(Color.pbSub).lineLimit(1)
            }
            Spacer(minLength: 12)
            Button("Send files") { model.page = .files }.buttonStyle(.pbGhostSmall).disabled(!model.connected)
            Button("Phone") { model.page = .phone }.buttonStyle(.pbGhostSmall)
        }
        .padding(14).raised(12)
    }

    private var sendCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Send to your phone").pbSection()
            HStack(spacing: 8) {
                TextField("Type or paste text. It lands on the phone's clipboard.", text: $draft).textFieldStyle(.plain).focused($focus)
                    .font(.system(size: 13)).padding(.horizontal, 10).frame(height: 32).well(8).onSubmit(send)
                Button("Send", action: send).buttonStyle(.pbInkSmall)
                    .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty || !model.connected)
            }
        }
    }

    private func send() {
        let t = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, model.connected else { return }
        model.sendClip(t); draft = ""
        model.flashToast("Sent to your phone's clipboard", icon: "iphone")
    }

    /// A short list instead of four big counters: each row says what is waiting and takes you there.
    private var attention: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Waiting for you").pbSection()
            VStack(spacing: 0) {
                item(.messages, "Unread messages", model.unreadThreadCount, model.unreadThreadCount == 0 ? "All read" : "Open your inbox")
                Divider().overlay(Color.pbHair)
                item(.calls, "Missed calls", model.missedCallCount, model.missedCallCount == 0 ? "Nothing missed" : "Call back")
                Divider().overlay(Color.pbHair)
                item(.notifications, "Notifications", model.notifications.count, model.notifications.isEmpty ? "All caught up" : "Mirrored from your phone")
                Divider().overlay(Color.pbHair)
                item(.clipboard, "Clipboard", model.clipboard.count, model.clipboard.first.map { String($0.text.prefix(48)) } ?? "Nothing copied yet")
            }.raised(12)
        }
    }

    private func item(_ p: Page, _ title: String, _ n: Int, _ sub: String) -> some View {
        Button { model.page = p } label: {
            HStack(spacing: 12) {
                Image(systemName: p.icon).font(.system(size: 14)).foregroundStyle(Color.pbSub).frame(width: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 13, weight: .medium))
                    Text(sub).font(.system(size: 12)).foregroundStyle(Color.pbSub).lineLimit(1)
                }
                Spacer()
                Text("\(n)").font(.system(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(n > 0 && p != .clipboard ? Color.pbText : Color.pbFaint)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Color.pbFaint)
            }
            .padding(.horizontal, 14).frame(height: 48).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
