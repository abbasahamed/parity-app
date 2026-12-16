import SwiftUI
import AppKit

/// Small keyboard-key chip, used next to actions so shortcuts are learned in passing.
struct KeyHint: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View {
        Text(text).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            .padding(.horizontal, 4).padding(.vertical, 1.5)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.gray.opacity(0.14)))
            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Color.gray.opacity(0.2), lineWidth: 0.5))
    }
}

struct PaletteItem: Identifiable {
    let id = UUID()
    let group: String
    let title: String
    var subtitle = ""
    let symbol: String
    var shortcut = ""
    let run: () -> Void
}

/// ⌘K: jump to any page, run an action, or open a conversation by typing.
struct CommandPalette: View {
    @ObservedObject var model: AppModel
    @State private var query = ""
    @State private var sel = 0
    @FocusState private var focus: Bool

    private func close() { model.showPalette = false }

    private var items: [PaletteItem] {
        var a: [PaletteItem] = []
        for (i, p) in Page.allCases.enumerated() {
            a.append(PaletteItem(group: "Go to", title: p.rawValue, symbol: p.icon, shortcut: i < 9 ? "⌘\(i + 1)" : "") { model.page = p })
        }
        a.append(PaletteItem(group: "Actions", title: "New Message", symbol: "square.and.pencil", shortcut: "⌘N") {
            model.page = .messages; DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { NotificationCenter.default.post(name: .pbCompose, object: nil) } })
        a.append(PaletteItem(group: "Actions", title: "Refresh", symbol: "arrow.clockwise", shortcut: "⌘R") { model.pageErrors = [:]; model.syncAll() })
        a.append(PaletteItem(group: "Actions", title: model.ringing ? "Stop Ringing Phone" : "Ring Phone", symbol: "bell.and.waves.left.and.right", shortcut: "⇧⌘R") {
            model.ringing ? model.stopRingingPhone() : model.ringPhone() })
        a.append(PaletteItem(group: "Actions", title: "Show Phone Location", symbol: "location", shortcut: "") { model.page = .phone; model.locatePhone() })
        a.append(PaletteItem(group: "Actions", title: "Set Phone to Silent", symbol: "bell.slash", shortcut: "") { model.setRinger("silent"); model.flashToast("Phone set to silent") })
        a.append(PaletteItem(group: "Actions", title: "Set Phone to Vibrate", symbol: "iphone.radiowaves.left.and.right", shortcut: "") { model.setRinger("vibrate"); model.flashToast("Phone set to vibrate") })
        a.append(PaletteItem(group: "Actions", title: "Set Phone to Ring", symbol: "bell", shortcut: "") { model.setRinger("normal"); model.flashToast("Phone set to ring") })
        a.append(PaletteItem(group: "Actions", title: (model.status?.dnd ?? false) ? "Turn Do Not Disturb Off" : "Turn Do Not Disturb On", symbol: "moon", shortcut: "") {
            model.setDND(!(model.status?.dnd ?? false)) })
        a.append(PaletteItem(group: "Actions", title: "Select All Photos", symbol: "checkmark.circle", shortcut: "⌘A") { model.page = .photos; model.selectAll() })
        a.append(PaletteItem(group: "Actions", title: "Keyboard Shortcuts", symbol: "keyboard", shortcut: "⌘/") { model.showShortcuts = true })
        a.append(PaletteItem(group: "Actions", title: "Connection Help", symbol: "questionmark.circle", shortcut: "") { model.showHelp = true })

        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        if q.count >= 1 {
            for t in model.orderedThreads.prefix(300) {
                a.append(PaletteItem(group: "Conversations", title: t.title, subtitle: t.snippet, symbol: t.group ? "person.2" : "person.crop.circle", shortcut: "") {
                    model.page = .messages; model.selectedThread = t.id })
            }
        }
        if q.count >= 2 {
            for m in model.searchResults.prefix(5) {
                let title = model.threads.first { $0.id == m.thread }?.title ?? m.address
                a.append(PaletteItem(group: "Messages", title: title, subtitle: m.body, symbol: "text.bubble", shortcut: "") {
                    model.page = .messages; model.selectedThread = m.thread })
            }
        }
        return a
    }

    private var results: [PaletteItem] {
        let toks = query.lowercased().split(separator: " ").map(String.init)
        guard !toks.isEmpty else { return items.filter { $0.group != "Conversations" && $0.group != "Messages" } }
        let hits = items.filter { it in
            let hay = (it.title + " " + it.subtitle).lowercased()
            return it.group == "Messages" || toks.allSatisfy { hay.contains($0) }
        }
        return Array(hits.prefix(40))
    }

    var body: some View {
        let list = results
        ZStack(alignment: .top) {
            Color.black.opacity(0.25).ignoresSafeArea().onTapGesture(perform: close)
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Image(systemName: "magnifyingglass").font(.system(size: 15)).foregroundStyle(.secondary)
                    TextField("Search pages, actions and conversations", text: $query).textFieldStyle(.plain).font(.system(size: 17))
                        .focused($focus).onSubmit { run(list) }
                        .onKeyPress(.downArrow) { sel = min(sel + 1, max(0, list.count - 1)); return .handled }
                        .onKeyPress(.upArrow) { sel = max(sel - 1, 0); return .handled }
                    KeyHint("esc")
                }.padding(.horizontal, 16).padding(.vertical, 12)
                Divider()
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(list.enumerated()), id: \.element.id) { i, it in
                                if i == 0 || list[i - 1].group != it.group {
                                    Text(it.group.uppercased()).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                                        .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 4)
                                }
                                row(it, selected: i == sel).id(i).onTapGesture { sel = i; run(list) }
                            }
                            if list.isEmpty { Text("No results").foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(24) }
                        }.padding(.horizontal, 8).padding(.bottom, 8)
                    }
                    .frame(maxHeight: 380)
                    .onChange(of: sel) { _, v in withAnimation(.easeOut(duration: 0.1)) { proxy.scrollTo(v) } }
                }
            }
            .frame(width: 600)
            .raised(26)
            .shadow(color: .black.opacity(0.18), radius: 30, y: 14)
            .padding(.top, 80)
            .transition(.scale(scale: 0.97, anchor: .top).combined(with: .opacity))
        }
        .onAppear { focus = true }
        .onChange(of: query) { _, q in sel = 0; model.runSearch(q) }
        .onExitCommand(perform: close)
    }

    private func row(_ it: PaletteItem, selected: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: it.symbol).font(.system(size: 13)).frame(width: 20)
            Text(it.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
            if !it.subtitle.isEmpty { Text(it.subtitle).font(.system(size: 12)).foregroundStyle(selected ? Color.pbDarkInk.opacity(0.8) : Color.pbSub).lineLimit(1) }
            Spacer(minLength: 8)
            if !it.shortcut.isEmpty { Text(it.shortcut).font(.system(size: 11)).foregroundStyle(selected ? Color.pbDarkInk.opacity(0.8) : Color.pbSub) }
        }
        .foregroundStyle(selected ? Color.pbDarkInk : Color.pbText)
        .padding(.horizontal, 12).frame(height: 32)
        .background(Capsule().fill(selected ? Color.pbDark : .clear))
        .contentShape(Rectangle())
    }

    private func run(_ list: [PaletteItem]) {
        guard list.indices.contains(sel) else { return }
        let it = list[sel]
        close()
        it.run()
    }
}

/// ⌘/: every shortcut in one place.
struct ShortcutSheet: View {
    @ObservedObject var model: AppModel
    private let groups: [(String, [(String, String)])] = [
        ("General", [("Command palette", "⌘K"), ("Keyboard shortcuts", "⌘/"), ("Settings", "⌘,"), ("Refresh", "⌘R"), ("Ring phone", "⇧⌘R")]),
        ("Go to", Page.allCases.prefix(9).enumerated().map { ($1.rawValue, "⌘\($0 + 1)") }),
        ("Messages", [("New message", "⌘N"), ("Search messages", "⌘F"), ("Send", "↩")]),
        ("Photos", [("Select all", "⌘A"), ("Select a range", "⇧ click"), ("Add to selection", "⌘ click"), ("Leave selection", "esc"), ("Previous / next photo", "← →"), ("Browse photos", "2-finger swipe")]),
    ]
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack { Text("Keyboard Shortcuts").pbTitle(); Spacer(); KeyHint("esc") }
            HStack(alignment: .top, spacing: 28) {
                VStack(alignment: .leading, spacing: 16) { section(groups[0]); section(groups[2]) }
                VStack(alignment: .leading, spacing: 16) { section(groups[1]) }
                VStack(alignment: .leading, spacing: 16) { section(groups[3]) }
            }
        }
        .padding(24).frame(width: 760).background(Color.pbCard)
        .onExitCommand { model.showShortcuts = false }
    }
    private func section(_ g: (String, [(String, String)])) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(g.0.uppercased()).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            ForEach(Array(g.1.enumerated()), id: \.offset) { _, r in
                HStack { Text(r.0).font(.system(size: 13)); Spacer(minLength: 12); KeyHint(r.1) }
            }
        }.frame(minWidth: 200, alignment: .leading)
    }
}

/// Short confirmation that slides in from the bottom and goes away by itself.
struct FlashToast: View {
    let flash: Flash
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: flash.icon).foregroundStyle(Color.pbAccent)
            Text(flash.text).font(.system(size: 13, weight: .medium))
        }
        .foregroundStyle(Color.pbDarkInk)
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(Capsule().fill(Color.pbDark))
        .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
        .padding(.bottom, 24)
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .accessibilityElement(children: .combine)
    }
}
