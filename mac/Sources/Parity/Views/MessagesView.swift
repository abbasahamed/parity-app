import SwiftUI
import UniformTypeIdentifiers

struct MessagesView: View {
    @ObservedObject var model: AppModel
    @State private var composing = false
    @State private var search = ""
    @FocusState private var searchFocused: Bool

    private var searching: Bool { !search.trimmingCharacters(in: .whitespaces).isEmpty }

    var filtered: [SmsThread] {
        guard searching else { return model.orderedThreads }
        return model.orderedThreads.filter { $0.title.localizedCaseInsensitiveContains(search) || $0.snippet.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                PageHeader(title: "Messages", subtitle: model.unreadThreadCount > 0 ? "\(model.unreadThreadCount) unread" : "All caught up") {
                    Button { composing = true } label: { Image(systemName: "square.and.pencil") }.buttonStyle(RoundStyle(size: 36))
                        .help("New message (⌘N)").accessibilityLabel("New message")
                }
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Color.pbSub)
                    TextField("Search messages", text: $search).textFieldStyle(.plain).focused($searchFocused)
                    if searching { Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Color.pbFaint) }.buttonStyle(.plain).accessibilityLabel("Clear search") }
                }
                .padding(.horizontal, 16).frame(height: 40).well(20)
                .padding(.leading, 28).padding(.trailing, 16).padding(.bottom, 8)

                if filtered.isEmpty && model.searchResults.isEmpty {
                    EmptyState(icon: searching ? "magnifyingglass" : "message", title: searching ? "No results" : "No conversations",
                               subtitle: searching ? "Nothing matches “\(search)”." : (model.connected ? "Messages from your phone will appear here." : "Connect your phone to see messages."))
                } else {
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            if searching && !filtered.isEmpty { SectionLabel("Conversations") }
                            ForEach(filtered) { t in
                                ThreadRow(model: model, thread: t, selected: model.selectedThread == t.id)
                                    .onTapGesture { model.selectedThread = t.id }
                                    .contextMenu { ThreadMenu(model: model, thread: t) }
                            }
                            if searching && !model.searchResults.isEmpty {
                                SectionLabel("Messages")
                                ForEach(model.searchResults) { m in
                                    SearchHit(model: model, message: m, query: search)
                                        .onTapGesture { model.selectedThread = m.thread; search = "" }
                                }
                            }
                        }.padding(.leading, 20).padding(.trailing, 12).padding(.bottom, 16)
                    }
                }
            }
            .frame(width: 350)
            Group {
                if let id = model.selectedThread, let t = model.threads.first(where: { $0.id == id }) {
                    ThreadView(model: model, thread: t)
                } else {
                    EmptyState(icon: "bubble.left.and.bubble.right", title: "Select a conversation", subtitle: "Pick a chat on the left, or start a new one.")
                }
            }
            .raised(30).padding(.trailing, 16).padding(.vertical, 16)
        }
        .sheet(isPresented: $composing) { ComposeSheet(model: model, isPresented: $composing) }
        .onChange(of: search) { _, q in model.runSearch(q) }
        .onReceive(NotificationCenter.default.publisher(for: .pbCompose)) { _ in composing = true }
        .onReceive(NotificationCenter.default.publisher(for: .pbSearch)) { _ in searchFocused = true }
    }
}

struct SectionLabel: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View {
        Text(text).font(.system(size: 12, weight: .medium)).foregroundStyle(Color.pbFaint)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 2)
    }
}

struct ThreadMenu: View {
    @ObservedObject var model: AppModel
    let thread: SmsThread
    var body: some View {
        Button(model.pinned.contains(thread.id) ? "Unpin" : "Pin to top") { model.togglePin(thread.id) }
        Button(model.muted.contains(thread.id) ? "Unmute notifications" : "Mute notifications") { model.toggleMute(thread.id) }
        Button("Mark as unread") { model.markUnread(thread.id) }
        if !thread.group { Divider(); Button("Call") { model.dial(thread.address) } }
    }
}

struct SearchHit: View {
    let model: AppModel
    let message: SmsMessage
    let query: String
    var title: String { model.threads.first { $0.id == message.thread }?.title ?? message.address }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Spacer()
                Text(shortTime(message.date)).font(.caption).foregroundStyle(.secondary)
            }
            Text(highlight(message.body, query)).font(.system(size: 13)).lineLimit(2).foregroundStyle(.secondary)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }
    func highlight(_ s: String, _ q: String) -> AttributedString {
        var a = AttributedString(s)
        for tok in q.split(whereSeparator: { !$0.isLetter && !$0.isNumber }) {
            var from = a.startIndex
            while let r = a[from...].range(of: String(tok), options: [.caseInsensitive, .diacriticInsensitive]) {
                a[r].font = .system(size: 13, weight: .bold); a[r].foregroundColor = .primary
                from = r.upperBound
            }
        }
        return a
    }
}

struct ThreadRow: View {
    @ObservedObject var model: AppModel
    let thread: SmsThread
    let selected: Bool
    var unread: Bool { model.isUnread(thread) }
    var body: some View {
        HStack(spacing: 12) {
            ContactAvatar(model: model, address: thread.address, text: thread.title, group: thread.group)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text(thread.title).font(.system(size: 14, weight: unread ? .bold : .medium)).lineLimit(1)
                    if model.pinned.contains(thread.id) { Image(systemName: "pin.fill").font(.system(size: 9)).opacity(0.6) }
                    if model.muted.contains(thread.id) { Image(systemName: "bell.slash.fill").font(.system(size: 9)).opacity(0.6) }
                    Spacer()
                    Text(shortTime(thread.date)).font(.system(size: 12)).foregroundStyle(Color.pbSub)
                }
                HStack {
                    Text(thread.snippet).font(.system(size: 13)).lineLimit(2).foregroundStyle(Color.pbSub)
                    Spacer(minLength: 0)
                    if unread { Circle().fill(Color.pbText).frame(width: 8, height: 8).accessibilityLabel("Unread") }
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background {
            if selected {
                RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.pbSel)
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.pbSelRing, lineWidth: 1))
            }
        }
        .contentShape(Rectangle())
    }
}

struct ThreadView: View {
    @ObservedObject var model: AppModel
    let thread: SmsThread
    @State private var draft = ""
    @State private var dropTargeted = false

    var msgs: [SmsMessage] { model.messages[thread.id] ?? [] }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                ContactAvatar(model: model, address: thread.address, text: thread.title, size: 38, group: thread.group)
                VStack(alignment: .leading, spacing: 1) {
                    Text(thread.title).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                    if thread.group {
                        Text("\(thread.participants.count) people").font(.system(size: 12)).foregroundStyle(Color.pbSub)
                    } else if !thread.name.isEmpty { Text(thread.address).font(.system(size: 12)).foregroundStyle(Color.pbSub) }
                }
                Spacer()
                Menu {
                    ThreadMenu(model: model, thread: thread)
                } label: { Image(systemName: "ellipsis") }
                    .menuStyle(.button).buttonStyle(RoundStyle(size: 36)).menuIndicator(.hidden).accessibilityLabel("More")
                if !thread.group {
                    Button { model.dial(thread.address) } label: { Image(systemName: "phone") }
                        .buttonStyle(RoundStyle(size: 36)).help("Call").accessibilityLabel("Call \(thread.title)")
                }
            }
            .padding(.horizontal, 24).padding(.vertical, 16)
            Divider().overlay(Color.pbHair)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(Array(msgs.enumerated()), id: \.element.id) { i, m in
                            if i == 0 || !Calendar.current.isDate(msgs[i - 1].date, inSameDayAs: m.date) {
                                Text(m.date.formatted(date: .abbreviated, time: .omitted)).font(.system(size: 12)).foregroundStyle(Color.pbFaint).padding(.vertical, 8)
                            }
                            Bubble(model: model, message: m, group: thread.group,
                                   showSender: thread.group && !m.out && (i == 0 || msgs[i - 1].address != m.address || msgs[i - 1].out)).id(m.id)
                        }
                    }
                    .padding(.horizontal, 20).padding(.vertical, 12)
                }
                                .onChange(of: msgs.last?.id) { _, _ in if let l = msgs.last { withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(l.id, anchor: .bottom) } } }
                .onAppear { if let l = msgs.last { proxy.scrollTo(l.id, anchor: .bottom) } }
            }

            HStack(alignment: .bottom, spacing: 12) {
                if !thread.group {
                    Button(action: attach) { Image(systemName: "photo.badge.plus") }
                        .buttonStyle(RoundStyle(size: 40)).help("Send a photo (opens in Google Messages on your phone)").accessibilityLabel("Send a photo")
                }
                HStack(alignment: .bottom, spacing: 8) {
                    TextField("Type your message…", text: $draft, axis: .vertical).textFieldStyle(.plain).lineLimit(1...5)
                        .padding(.leading, 12).padding(.vertical, 12).onSubmit(send)
                    Button(action: send) { Image(systemName: "arrow.up") }.buttonStyle(RoundStyle(size: 34, ink: true))
                        .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
                        .opacity(draft.trimmingCharacters(in: .whitespaces).isEmpty ? 0.45 : 1).padding(.bottom, 4).accessibilityLabel("Send message")
                }
                .padding(.horizontal, 8).well(24)
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
        }
        .overlay { if dropTargeted { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.pbDark, style: StrokeStyle(lineWidth: 2, dash: [7, 6])).padding(8).allowsHitTesting(false) } }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            guard !thread.group, let p = providers.first else { return false }
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                if let url, UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true {
                    DispatchQueue.main.async { model.sendPhoto(url, to: thread.address) }
                }
            }
            return true
        }
        .onAppear { model.loadMessages(thread.id) }
        .onChange(of: thread.id) { _, id in model.loadMessages(id) }
    }

    func send() { model.sendSMS(to: thread.address, body: draft, thread: thread.id); draft = "" }

    func attach() {
        let p = NSOpenPanel(); p.allowedContentTypes = [.image]; p.allowsMultipleSelection = false
        if p.runModal() == .OK, let u = p.url { model.sendPhoto(u, to: thread.address) }
    }
}

struct Bubble: View {
    let model: AppModel
    let message: SmsMessage
    var group = false
    var showSender = false
    var otp: String? { message.out ? nil : OTP.extract(message.body) }

    var body: some View {
        HStack {
            if message.out { Spacer(minLength: 80) }
            VStack(alignment: message.out ? .trailing : .leading, spacing: 4) {
                if showSender {
                    Text(message.sender.isEmpty ? message.address : message.sender).font(.system(size: 12, weight: .medium)).foregroundStyle(Color.pbSub).padding(.leading, 8)
                }
                let images = message.parts.filter { $0.isImage }
                if !images.isEmpty {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(images.count == 1 ? 240 : 118), spacing: 4), count: images.count == 1 ? 1 : 2), spacing: 4) {
                        ForEach(images) { PartImage(model: model, part: $0, single: images.count == 1) }
                    }
                }
                if message.parts.contains(where: { $0.isVideo }) {
                    Label("Video message", systemImage: "play.rectangle.fill").font(.callout).padding(8)
                        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.08)))
                }
                if !message.body.isEmpty || (message.mms && message.parts.isEmpty) {
                    Text(message.body.isEmpty ? "📷 Media message" : message.body)
                        .font(.system(size: 14)).textSelection(.enabled)
                        .padding(.horizontal, 16).padding(.vertical, 8)
                        .foregroundStyle(Color.pbText)
                        .modifier(BubbleSurface(out: message.out, failed: message.failed))
                }
                if let otp {
                    Button { model.copy(otp) } label: { Label("Copy code \(otp)", systemImage: "doc.on.doc") .font(.system(size: 12, weight: .semibold)) }
                        .buttonStyle(.pbGhostSmall)
                }
                if message.failed {
                    Button { model.retry(message) } label: { Label("Not sent. Tap to retry", systemImage: "exclamationmark.circle.fill").font(.system(size: 11, weight: .semibold)) }
                        .buttonStyle(.plain).foregroundStyle(Color.bad)
                } else {
                    Text(message.date.formatted(date: .omitted, time: .shortened) + (message.id.hasPrefix("local-") ? " · sending…" : ""))
                        .font(.system(size: 11)).foregroundStyle(Color.pbSub)
                }
            }
            if !message.out { Spacer(minLength: 80) }
        }
    }
}

struct PartImage: View {
    let model: AppModel
    let part: MsgPart
    let single: Bool
    @State private var img: NSImage?
    var body: some View {
        Color.pbWell
            .frame(width: single ? 240 : 118, height: single ? 180 : 118)
            .overlay { if let img { Image(nsImage: img).resizable().scaledToFill().transition(.opacity) } else { ProgressView().controlSize(.small) } }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .animation(.easeOut(duration: 0.2), value: img != nil)
            .onTapGesture { model.openPart(part) }
            .onAppear { model.partImage(part) { img = $0 } }
    }
}

struct ComposeSheet: View {
    @ObservedObject var model: AppModel
    @Binding var isPresented: Bool
    @State private var to = ""
    @State private var text = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("New message").pbTitle()
            TextField("Phone number", text: $to).textFieldStyle(PBFieldStyle())
            TextField("Message", text: $text, axis: .vertical).lineLimit(3...6).textFieldStyle(.plain).padding(16).well(20)
            HStack {
                Spacer()
                Button("Cancel") { isPresented = false }.buttonStyle(.pbGhost).keyboardShortcut(.cancelAction)
                Button("Send") {
                    model.sendSMS(to: to, body: text, thread: nil); isPresented = false
                }.buttonStyle(.pbInk).keyboardShortcut(.defaultAction).disabled(to.isEmpty || text.isEmpty)
            }
        }
        .padding(24).frame(width: 400).background(Color.pbCard)
    }
}

/// Received = raised card, sent = sage tint with dark text (white on sage does not pass contrast), failed = red tint.
struct BubbleSurface: ViewModifier {
    let out: Bool, failed: Bool
    func body(content: Content) -> some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 20, bottomLeadingRadius: out ? 20 : 7, bottomTrailingRadius: out ? 7 : 20, topTrailingRadius: 20, style: .continuous)
        if out {
            content.background(shape.fill(failed ? Color.bad.opacity(0.25) : Color.pbOut))
                .overlay(shape.strokeBorder(failed ? Color.bad : Color.pbHair, lineWidth: failed ? 1.5 : 0.75))
        } else {
            content.background(shape.fill(Color.pbCard).shadow(color: .pbHi, radius: 3, x: -2, y: -2).shadow(color: .pbLo, radius: 5, x: 2, y: 3))
                .overlay(shape.strokeBorder(Color.pbHair, lineWidth: 0.75))
        }
    }
}
