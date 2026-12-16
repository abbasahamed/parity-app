import SwiftUI

struct AutomationsView: View {
    @ObservedObject var model: AppModel
    @State private var editing: AutoRule?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PageHeader(title: "Automations", subtitle: "When something happens on your phone, do something on your Mac") {
                    Button { editing = AutoRule(name: "", trigger: .callRinging, action: .notify) } label: { Label("New rule", systemImage: "plus") }.buttonStyle(.pbInkSmall)
                }.padding(.horizontal, -28)

                if model.rules.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Start with a ready-made rule").font(.system(size: 15, weight: .semibold))
                        ForEach(AutomationEngine.presets, id: \.name) { p in
                            HStack {
                                Image(systemName: "wand.and.stars").foregroundStyle(Color.pbSub).frame(width: 36, height: 36).well(18)
                                VStack(alignment: .leading) {
                                    Text(p.name).font(.system(size: 14, weight: .semibold))
                                    Text("\(p.trigger.title) → \(p.action.title)").font(.system(size: 12)).foregroundStyle(Color.pbSub)
                                }
                                Spacer()
                                Button("Add") { var r = p; r.id = UUID(); model.addRule(r) }.buttonStyle(.pbGhostSmall)
                            }
                        }
                    }.card()
                } else {
                    ForEach(model.rules) { r in
                        HStack(spacing: 12) {
                            Image(systemName: "wand.and.stars").foregroundStyle(Color.pbSub).frame(width: 36, height: 36).well(18)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(r.name.isEmpty ? "Untitled rule" : r.name).font(.system(size: 14, weight: .semibold))
                                Text("When \(r.trigger.title.lowercased()) → \(r.action.title.lowercased())\(r.param.isEmpty ? "" : " “\(r.param)”")\(r.undoOnEnd ? ", then undo when the call ends" : "")")
                                    .font(.system(size: 12)).foregroundStyle(Color.pbSub)
                            }
                            Spacer()
                            Button("Edit") { editing = r }.buttonStyle(.pbGhostSmall)
                            Toggle("", isOn: Binding(get: { r.enabled }, set: { var n = r; n.enabled = $0; model.updateRule(n) })).toggleStyle(.switch).labelsHidden()
                        }.card()
                    }
                    Text("Rules run only on this Mac. “Pause music” and “Run a Shortcut” may ask for permission the first time.").font(.system(size: 12)).foregroundStyle(Color.pbSub)
                }
            }.padding(.horizontal, 28).padding(.bottom, 28)
        }
        .sheet(item: $editing) { r in RuleEditor(model: model, rule: r) { editing = nil } }
    }
}

struct RuleEditor: View {
    @ObservedObject var model: AppModel
    @State var rule: AutoRule
    let close: () -> Void
    var isNew: Bool { !model.rules.contains { $0.id == rule.id } }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(isNew ? "New rule" : "Edit rule").pbTitle()
            TextField("Name", text: $rule.name).textFieldStyle(PBFieldStyle())
            Picker("When", selection: $rule.trigger) { ForEach(AutoTrigger.allCases) { Text($0.title).tag($0) } }
            Picker("Then", selection: $rule.action) { ForEach(AutoAction.allCases) { Text($0.title).tag($0) } }
            if let label = rule.action.paramLabel { TextField(label, text: $rule.param).textFieldStyle(PBFieldStyle()) }
            if rule.action == .copyCode && rule.trigger != .codeReceived {
                Text("“Copy the verification code” only works when the trigger is “A verification code arrives”.").font(.system(size: 12)).foregroundStyle(Color.bad)
            }
            if rule.trigger == .callRinging && rule.action.reversible { Toggle("Undo when the call ends", isOn: $rule.undoOnEnd) }
            HStack {
                if !isNew { Button("Delete", role: .destructive) { model.removeRule(rule.id); close() } }
                Spacer()
                Button("Cancel", action: close).buttonStyle(.pbGhostSmall).keyboardShortcut(.cancelAction)
                Button("Save") {
                    if rule.name.isEmpty { rule.name = "\(rule.action.title) when \(rule.trigger.title.lowercased())" }
                    if isNew { model.addRule(rule) } else { model.updateRule(rule) }
                    close()
                }.buttonStyle(.pbInkSmall).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(width: 440).background(Color.pbCard)
    }
}
