import SwiftUI
import AppKit

/// A small floating card for verification codes: shows the code big, with a Copy button.
/// It does not take focus, goes away by itself, and never covers a call alert.
final class OTPPopup {
    static let shared = OTPPopup()
    private var panel: NSPanel?
    private var hideTask: DispatchWorkItem?
    private var lastCode = ""; private var lastAt = Date.distantPast

    func show(code: String, from: String, model: AppModel) {
        // The same code can arrive as an SMS and as a mirrored notification: show it once.
        if code == lastCode, Date().timeIntervalSince(lastAt) < 30 { return }
        lastCode = code; lastAt = Date()
        if model.autoCopyCodes { model.copy(code) }
        hide()
        let host = NSHostingView(rootView: OTPPopupView(code: code, from: from, auto: model.autoCopyCodes,
                                                         copy: { [weak self] in model.copy(code); self?.hide(after: 1.2) },
                                                         close: { [weak self] in self?.hide() }))
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 432, height: 112), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.contentView = host
        p.isFloatingPanel = true; p.level = .statusBar; p.backgroundColor = .clear; p.isOpaque = false; p.hasShadow = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        if let s = NSScreen.main {
            // below where the call alert sits, so both can be on screen
            p.setFrameOrigin(NSPoint(x: s.visibleFrame.maxX - 442, y: s.visibleFrame.maxY - (model.callState != nil ? 250 : 124)))
        }
        p.orderFrontRegardless()
        panel = p
        hide(after: 30)
    }

    func hide(after s: Double = 0) {
        hideTask?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.panel?.orderOut(nil); self?.panel = nil }
        hideTask = w
        if s <= 0 { w.perform() } else { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: w) }
    }
}

struct OTPPopupView: View {
    let code: String, from: String, auto: Bool
    let copy: () -> Void, close: () -> Void
    @State private var copied = false

    private var spaced: String {   // 123456 → 123 456 for reading; the copied value has no space
        code.count == 6 ? "\(code.prefix(3)) \(code.suffix(3))" : code
    }

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Verification code" + (from.isEmpty ? "" : " · \(from)")).font(.system(size: 12, weight: .medium)).foregroundStyle(Color.pbSub).lineLimit(1)
                Text(spaced).font(.system(size: 30, weight: .semibold, design: .monospaced)).tracking(1).foregroundStyle(Color.pbText)
            }
            Spacer(minLength: 8)
            Button {
                copy(); withAnimation(.easeOut(duration: 0.15)) { copied = true }
            } label: {
                Label(copied || auto ? "Copied" : "Copy", systemImage: copied || auto ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 13, weight: .semibold))
            }.buttonStyle(.pbGhostSmall)
        }
        .padding(.horizontal, 20).padding(.vertical, 16)
        .frame(width: 420, height: 100)
        .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(Color.pbCard))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(Color.pbHair, lineWidth: 1))
        .shadow(color: .black.opacity(0.28), radius: 14, y: 6)
        .overlay(alignment: .topTrailing) {
            Button(action: close) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Color.pbFaint).padding(8) }
                .buttonStyle(.plain).accessibilityLabel("Dismiss")
        }
        .padding(6)
    }
}
