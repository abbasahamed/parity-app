import SwiftUI
import AppKit

struct CallsView: View {
    enum Tab { case all, missed, contacts }
    @ObservedObject var model: AppModel
    @State private var tab: Tab = ProcessInfo.processInfo.environment["PARITY_CONTACTS"] != nil ? .contacts : .all   // env: snapshot hook
    @State private var number = ""
    @State private var query = ""
    @FocusState private var searching: Bool

    private var q: String { query.trimmingCharacters(in: .whitespaces) }
    private func digits(_ s: String) -> String { s.filter(\.isNumber) }
    private func matches(_ name: String, _ num: String) -> Bool {
        q.isEmpty || name.localizedCaseInsensitiveContains(q) || (!digits(q).isEmpty && digits(num).contains(digits(q)))
    }
    var calls: [CallEntry] {
        (tab == .missed ? model.calls.filter { $0.type == "missed" } : model.calls).filter { matches($0.title, $0.number) }
    }
    var people: [PhoneContact] { model.contacts.filter { matches($0.name, $0.number) } }
    /// Contacts grouped by first letter, like the Contacts app.
    var grouped: [(String, [PhoneContact])] {
        let g = Dictionary(grouping: people) { c -> String in
            let f = c.name.trimmingCharacters(in: .whitespaces).first.map { String($0).uppercased() } ?? "#"
            return f.first?.isLetter == true ? f : "#"
        }
        return g.keys.sorted { $0 == "#" ? false : ($1 == "#" ? true : $0 < $1) }.map { ($0, g[$0] ?? []) }
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                PageHeader(title: tab == .contacts ? "Contacts" : "Calls",
                           subtitle: tab == .contacts ? "\(model.contacts.count) people" : (model.missedCallCount > 0 ? "\(model.missedCallCount) missed" : "Recent")) {
                    HStack(spacing: 8) {
                        Button("All") { tab = .all }.buttonStyle(ChipStyle(on: tab == .all))
                        Button("Missed") { tab = .missed }.buttonStyle(ChipStyle(on: tab == .missed))
                        Button("Contacts") { tab = .contacts }.buttonStyle(ChipStyle(on: tab == .contacts))
                    }
                }
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Color.pbSub)
                    TextField(tab == .contacts ? "Search contacts" : "Search name or number", text: $query).textFieldStyle(.plain).focused($searching)
                    if !q.isEmpty { Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Color.pbFaint) }.buttonStyle(.plain).accessibilityLabel("Clear search") }
                }
                .padding(.horizontal, 16).frame(height: 40).well(20)
                .padding(.horizontal, 28).padding(.bottom, 8)
                .background(Button("") { searching = true }.keyboardShortcut("f", modifiers: .command).opacity(0).frame(width: 0, height: 0))

                if let cs = model.callState { ActiveCallCard(model: model, state: cs).padding(.horizontal, 28).padding(.bottom, 8) }
                if tab == .contacts { contactList } else { callList }
            }
            DialPad(number: $number) { model.dial(number); number = "" }.frame(width: 300)
                .fixedSize(horizontal: false, vertical: true).raised(30)
                .frame(maxHeight: .infinity, alignment: .top).padding(.trailing, 28).padding(.top, 32)
        }
    }

    @ViewBuilder private var callList: some View {
        if calls.isEmpty {
            EmptyState(icon: q.isEmpty ? "phone" : "magnifyingglass", title: q.isEmpty ? "No calls" : "No results",
                       subtitle: q.isEmpty ? "Your call history will appear here." : "Nothing matches “\(q)”.")
        } else {
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(calls) { c in CallRow(model: model, call: c) { model.dial(c.number) } }
                }.padding(.leading, 20).padding(.trailing, 12).padding(.bottom, 16)
            }
        }
    }

    @ViewBuilder private var contactList: some View {
        if people.isEmpty {
            EmptyState(icon: q.isEmpty ? "person.crop.circle" : "magnifyingglass", title: q.isEmpty ? "No contacts" : "No results",
                       subtitle: q.isEmpty ? (model.connected ? "Allow contacts access for Parity on your phone." : "Connect your phone to see its contacts.") : "Nothing matches “\(q)”.")
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4, pinnedViews: []) {
                    ForEach(grouped, id: \.0) { letter, list in
                        Text(letter).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.pbFaint).padding(.leading, 16).padding(.top, 8)
                        ForEach(list) { c in ContactRow(model: model, contact: c) }
                    }
                }.padding(.leading, 20).padding(.trailing, 12).padding(.bottom, 16)
            }
        }
    }
}

struct ContactRow: View {
    let model: AppModel
    let contact: PhoneContact
    @State private var hover = false
    var body: some View {
        HStack(spacing: 12) {
            ContactAvatar(model: model, address: contact.number, text: contact.name)
            VStack(alignment: .leading, spacing: 2) {
                Text(contact.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Text(contact.number).font(.system(size: 12)).foregroundStyle(Color.pbSub)
            }
            Spacer()
            Button { model.page = .messages; model.openThread(for: contact.number) } label: { Image(systemName: "message") }
                .buttonStyle(RoundStyle(size: 34)).opacity(hover ? 1 : 0).help("Message").accessibilityLabel("Message \(contact.name)")
            Button { model.dial(contact.number) } label: { Image(systemName: "phone") }
                .buttonStyle(RoundStyle(size: 34)).opacity(hover ? 1 : 0).help("Call").accessibilityLabel("Call \(contact.name)")
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.pbCard.opacity(hover ? 0.9 : 0)))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.pbHair.opacity(hover ? 1 : 0), lineWidth: 0.75))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture(count: 2) { model.dial(contact.number) }
    }
}

struct CallRow: View {
    let model: AppModel
    let call: CallEntry
    let redial: () -> Void
    @State private var hover = false
    var icon: (String, Color) {
        switch call.type {
        case "missed": return ("phone.arrow.down.left", .bad)
        case "rejected": return ("phone.down.fill", .bad)
        case "out": return ("phone.arrow.up.right", Color.pbSub)
        default: return ("phone.arrow.down.left", .good)
        }
    }
    var body: some View {
        HStack(spacing: 12) {
            ContactAvatar(model: model, address: call.number, text: call.title)
            VStack(alignment: .leading, spacing: 4) {
                Text(call.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(call.type == "missed" ? Color.bad : Color.pbText)
                HStack(spacing: 4) {
                    Image(systemName: icon.0).font(.system(size: 10)).foregroundStyle(icon.1)
                    Text(call.type == "missed" ? "Missed" : call.type == "rejected" ? "Declined" : call.type == "out" ? "Outgoing" : "Incoming")
                    if call.duration > 0 { Text("· \(durationText(call.duration))") }
                }.font(.system(size: 12)).foregroundStyle(Color.pbSub)
            }
            Spacer()
            Text(shortTime(call.date)).font(.system(size: 12)).foregroundStyle(Color.pbSub)
            Button(action: redial) { Image(systemName: "phone") }.buttonStyle(RoundStyle(size: 34))
                .opacity(hover ? 1 : 0.0).accessibilityLabel("Call \(call.title)")
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.pbCard.opacity(hover ? 0.9 : 0)))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.pbHair.opacity(hover ? 1 : 0), lineWidth: 0.75))
        .onHover { hover = $0 }
    }
}

struct ActiveCallCard: View {
    @ObservedObject var model: AppModel
    let state: CallState
    var body: some View {
        HStack(spacing: 16) {
            ContactAvatar(model: model, address: state.number, text: state.title, size: 46)
            VStack(alignment: .leading, spacing: 2) {
                Text(state.title).font(.system(size: 15, weight: .semibold))
                Text(state.state == "ringing" ? (state.incoming ? "Incoming call…" : "Calling…") : "On a call (audio on your phone)")
                    .font(.system(size: 13)).foregroundStyle(Color.pbSub)
            }
            Spacer()
            if state.state == "ringing" && state.incoming { CallButtons(model: model) }
            else { RoundButton(icon: "phone.down.fill", color: .bad) { model.decline() } }
        }
        .padding(16).raised(24, small: true)
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.good.opacity(0.8), lineWidth: 1.5))
    }
}

struct CallButtons: View {
    @ObservedObject var model: AppModel
    var body: some View {
        HStack(spacing: 12) {
            RoundButton(icon: "phone.down.fill", color: .bad) { model.decline() }
            RoundButton(icon: "phone.fill", color: .good) { model.answer() }
        }
    }
}

struct RoundButton: View {
    let icon: String, color: Color
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 42, height: 42).background(Circle().fill(color))
        }.buttonStyle(.plain).accessibilityLabel(icon.contains("down") ? "Decline call" : "Answer call")
    }
}

struct DialPad: View {
    @Binding var number: String
    let call: () -> Void
    private let keys = [["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"], ["*", "0", "#"]]
    private let sub = ["2": "ABC", "3": "DEF", "4": "GHI", "5": "JKL", "6": "MNO", "7": "PQRS", "8": "TUV", "9": "WXYZ", "0": "+"]
    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                Text(number.isEmpty ? "Enter a number" : number)
                    .font(.system(size: 22, weight: .semibold)).tracking(0.5)
                    .foregroundStyle(number.isEmpty ? Color.pbFaint : Color.pbText)
                    .lineLimit(1).minimumScaleFactor(0.6).frame(maxWidth: .infinity, alignment: .leading)
                if !number.isEmpty {
                    Button { number.removeLast() } label: { Image(systemName: "delete.left").font(.system(size: 15)) }
                        .buttonStyle(.plain).foregroundStyle(Color.pbSub).accessibilityLabel("Delete digit")
                }
            }
            .padding(.horizontal, 16).frame(height: 52).well(26)
            .padding(.bottom, 8)
            ForEach(keys, id: \.self) { row in
                HStack(spacing: 12) {
                    ForEach(row, id: \.self) { k in
                        Button { number += k } label: {
                            VStack(spacing: 1) {
                                Text(k).font(.system(size: 20, weight: .medium))
                                Text(sub[k] ?? " ").font(.system(size: 9, weight: .semibold)).tracking(0.6).foregroundStyle(Color.pbFaint)
                            }
                            .frame(maxWidth: .infinity).frame(height: 54)
                            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.pbWell.opacity(0.6)))
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
            Button(action: call) { Label("Call", systemImage: "phone.fill").frame(maxWidth: .infinity) }
                .buttonStyle(.pbInk).disabled(number.isEmpty).padding(.top, 8)
        }
        .padding(16)
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// Floating incoming-call window, like Phone Link's call toast.
final class CallPopup {
    static let shared = CallPopup()
    private var panel: NSPanel?

    func show(_ model: AppModel) {
        guard panel == nil else { return }
        let host = NSHostingView(rootView: CallPopupView(model: model))
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 440, height: 124),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.contentView = host
        p.isFloatingPanel = true; p.level = .statusBar; p.backgroundColor = .clear; p.isOpaque = false; p.hasShadow = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        if let s = NSScreen.main {
            p.setFrameOrigin(NSPoint(x: s.visibleFrame.maxX - 450, y: s.visibleFrame.maxY - 132))
        }
        p.orderFrontRegardless()
        panel = p
    }

    func hide() { panel?.orderOut(nil); panel = nil }
}

struct CallPopupView: View {
    @ObservedObject var model: AppModel
    @State private var since = Date()
    @State private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduce

    private func label(_ s: CallState) -> String {
        s.state == "ringing" ? (s.incoming ? "Incoming call" : "Calling…") : "On a call"
    }

    var body: some View {
        if let s = model.callState {
            let ringing = s.state == "ringing"
            HStack(spacing: 14) {
                ZStack {
                    if ringing {
                        Circle().stroke(Color.good.opacity(0.5), lineWidth: 2).frame(width: 56, height: 56)
                            .scaleEffect(pulse ? 1.22 : 1).opacity(pulse ? 0 : 1)
                    }
                    ContactAvatar(model: model, address: s.number, text: s.title, size: 48)
                }.frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 3) {
                    Text(s.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    HStack(spacing: 6) {
                        Circle().fill(ringing ? Color.pbFaint : Color.good).frame(width: 6, height: 6)
                        if ringing { Text(label(s)) }
                        else { TimelineView(.periodic(from: since, by: 1)) { c in Text(duration(c.date.timeIntervalSince(since))).monospacedDigit() } }
                    }.font(.system(size: 12, weight: .medium)).foregroundStyle(Color.pbSub)
                }
                Spacer(minLength: 8)
                if ringing && s.incoming {
                    HStack(spacing: 10) {
                        action("phone.down.fill", .bad, "Decline") { model.decline() }
                        action("phone.fill", .good, "Answer") { model.answer() }
                    }
                } else {
                    Button { model.decline() } label: {
                        HStack(spacing: 6) { Image(systemName: "phone.down.fill").font(.system(size: 12, weight: .semibold)); Text("End").font(.system(size: 13, weight: .semibold)) }
                            .foregroundStyle(.white).padding(.horizontal, 16).frame(height: 38).background(Capsule().fill(Color.bad))
                    }.buttonStyle(.plain).accessibilityLabel("End call")
                }
            }
            .padding(.horizontal, 16).frame(width: 392, height: 80)
            .background(RoundedRectangle(cornerRadius: 40, style: .continuous).fill(Color.pbCard))
            .overlay(RoundedRectangle(cornerRadius: 40, style: .continuous).strokeBorder(Color.pbHair.opacity(2), lineWidth: 1))
            .shadow(color: .black.opacity(0.28), radius: 14, y: 6)
            .padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 30)
            .foregroundStyle(Color.pbText)
            .onChange(of: s.state) { _, _ in since = Date() }
            .onAppear { if !reduce { withAnimation(.easeOut(duration: 1.3).repeatForever(autoreverses: false)) { pulse = true } } }
        } else { Color.clear.frame(width: 1, height: 1) }
    }

    private func duration(_ t: TimeInterval) -> String {
        let n = Int(max(0, t)); return n >= 3600 ? String(format: "%d:%02d:%02d", n / 3600, n % 3600 / 60, n % 60) : String(format: "%d:%02d", n / 60, n % 60)
    }

    private func action(_ icon: String, _ color: Color, _ label: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 44, height: 44).background(Circle().fill(color))
        }.buttonStyle(.plain).accessibilityLabel(label).help(label)
    }
}
