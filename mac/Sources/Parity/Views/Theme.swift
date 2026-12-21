import SwiftUI
import AppKit
import CoreImage

// MARK: - Design tokens (soft, raised surfaces on a warm grey ground; light and dark are designed separately)

extension Color {
    /// Colour that switches with the appearance. Dark is not an inversion of light: it spreads the levels further apart.
    static func pb(_ light: UInt32, _ dark: UInt32, lightAlpha: Double = 1, darkAlpha: Double = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { ap in
            let isDark = ap.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let v = isDark ? dark : light, al = isDark ? darkAlpha : lightAlpha
            return NSColor(srgbRed: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: al)
        })
    }
    static let pbTop = pb(0xEEF3F8, 0x121417)
    static let pbBot = pb(0xDDE7F0, 0x0D0F11)
    static let pbCard = pb(0xF4F8FB, 0x1A1D21)
    static let pbWell = pb(0xE3EBF3, 0x0F1114)
    static let pbText = pb(0x14212C, 0xECEEF1)
    static let pbSub = pb(0x4F5E6B, 0x9EA4AC)
    static let pbFaint = pb(0x627180, 0x7D848D)
    static let pbDark = pb(0x14293A, 0xECEEF1)          // the "ink" pill: dark on light, light on dark
    static let pbDarkInk = pb(0xF1F6FA, 0x121417)
    static let pbAccent = pb(0x9DCDF0, 0x9DCDF0)        // sky blue; a fill and tint only, never text on a card (too light to read)
    static let pbOrbA = pb(0x9DCDF0, 0x9DCDF0, lightAlpha: 0.9, darkAlpha: 0.38)
    static let pbOrbB = pb(0x9DCDF0, 0x9DCDF0, lightAlpha: 0.35, darkAlpha: 0.14)
    static let pbAccentInk = pb(0x14293A, 0x14293A)
    static let pbHair = pb(0x000000, 0xFFFFFF, lightAlpha: 0.09, darkAlpha: 0.06)   // visible edge on both grounds
    static let pbHi = pb(0xFFFFFF, 0xFFFFFF, lightAlpha: 0.65, darkAlpha: 0.025)    // top-left light
    static let pbLo = pb(0x5C6E80, 0x000000, lightAlpha: 0.13, darkAlpha: 0.3)     // bottom-right shade
    /// Sage tints from the design: selected row/tile (24% in dark), sent bubble (32% in dark).
    static let pbSel = pb(0x9DCDF0, 0x9DCDF0, lightAlpha: 0.42, darkAlpha: 0.15)
    static let pbSelRing = pb(0x14293A, 0x9DCDF0, lightAlpha: 0.55, darkAlpha: 0.28)
    static let pbOut = pb(0x9DCDF0, 0x9DCDF0, lightAlpha: 0.62, darkAlpha: 0.22)
    static let good = pb(0x3F7F59, 0x7DC096)
    static let bad = pb(0xB4503F, 0xE58A78)
    static let brandA = Color.pbAccent
    static let brandB = Color.pbAccent
}

let brandGradient = Color.pbAccent

/// A control surface: raised soft card, or the solid ink pill.
struct ControlSurface<S: InsettableShape>: ViewModifier {
    let shape: S
    var ink = false
    @ViewBuilder func body(content: Content) -> some View {
        if ink {
            content.background(shape.fill(Color.pbDark))
        } else {
            content.background(shape.fill(Color.pbCard))
                .overlay(shape.strokeBorder(Color.pbHair, lineWidth: 0.75))
        }
    }
}

/// Surface for cards and rows: a flat fill and a hairline edge. No drop shadows, so it reads as part of the window.
struct Raised: ViewModifier {
    var radius: CGFloat; var small: Bool; var fill: Color
    func body(content: Content) -> some View {
        let r = min(radius, small ? 10 : 12)
        content
            .background(RoundedRectangle(cornerRadius: r, style: .continuous).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: r, style: .continuous).strokeBorder(Color.pbHair, lineWidth: 0.75))
    }
}

/// Inset surface for fields and tracks: a flat, slightly darker fill with a hairline.
struct Well: ViewModifier {
    var radius: CGFloat
    func body(content: Content) -> some View {
        let r = RoundedRectangle(cornerRadius: min(radius, 9), style: .continuous)
        content.background(r.fill(Color.pbWell)).overlay(r.strokeBorder(Color.pbHair, lineWidth: 0.75))
    }
}

/// A flat circle for avatars and icon badges.
struct Disc: ViewModifier {
    func body(content: Content) -> some View {
        content.background(Circle().fill(Color.pbWell)).overlay(Circle().strokeBorder(Color.pbHair, lineWidth: 0.75))
    }
}

extension View {
    func raised(_ radius: CGFloat = 24, small: Bool = false, fill: Color = .pbCard) -> some View { modifier(Raised(radius: radius, small: small, fill: fill)) }
    func well(_ radius: CGFloat = 999) -> some View { modifier(Well(radius: radius)) }
    func disc() -> some View { modifier(Disc()) }
    /// Kept for the existing call sites: now a raised surface.
    func glassPanel(_ radius: CGFloat = 12, tint: Color? = nil, interactive: Bool = false) -> some View {
        raised(radius, small: true)
    }
    /// Type scale from the design: 30 semibold titles, 17 section heads, 13 captions.
    func pbTitle() -> some View { font(.system(size: 24, weight: .semibold)).tracking(-0.4) }
    func pbSection() -> some View { font(.system(size: 15, weight: .semibold)) }
}

// MARK: - Controls

/// Pill buttons. `.ink` is the primary action, `.ghost` the quiet one, `.accent` a sage call to action with dark text.
struct PillStyle: ButtonStyle {
    enum Kind { case ink, ghost, accent }
    var kind: Kind = .ink
    var small = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration c: Configuration) -> some View {
        let h: CGFloat = small ? 30 : 36
        c.label
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, small ? 12 : 16).frame(height: h)
            .foregroundStyle(kind == .ink ? Color.pbDarkInk : (kind == .accent ? Color.pbAccentInk : Color.pbText))
            .modifier(PillSurface(kind: kind))
            .opacity(enabled ? 1 : 0.45)
            .opacity(c.isPressed ? 0.8 : 1)
    }
}

private struct PillSurface: ViewModifier {
    let kind: PillStyle.Kind
    @ViewBuilder func body(content: Content) -> some View {
        switch kind {
        case .ink: content.modifier(ControlSurface(shape: RoundedRectangle(cornerRadius: 8, style: .continuous), ink: true))
        case .ghost: content.modifier(ControlSurface(shape: RoundedRectangle(cornerRadius: 8, style: .continuous)))
        case .accent: content.background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.pbAccent))
        }
    }
}

/// Filter chip. Selected = the ink pill, so state never depends on the sage tint.
struct ChipStyle: ButtonStyle {
    var on: Bool
    func makeBody(configuration c: Configuration) -> some View {
        c.label
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 12).frame(height: 28)
            .foregroundStyle(on ? Color.pbDarkInk : Color.pbSub)
            .modifier(ControlSurface(shape: RoundedRectangle(cornerRadius: 7, style: .continuous), ink: on))
            .opacity(c.isPressed ? 0.8 : 1)
    }
}

/// Round icon button (28 to 44 pt).
struct RoundStyle: ButtonStyle {
    var size: CGFloat = 36
    var ink = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label
            .font(.system(size: size * 0.42, weight: .medium))
            .frame(width: size, height: size)
            .foregroundStyle(ink ? Color.pbDarkInk : Color.pbText)
            .modifier(ControlSurface(shape: RoundedRectangle(cornerRadius: max(7, size * 0.28), style: .continuous), ink: ink))
            .opacity(c.isPressed ? 0.8 : 1)
    }
}

extension ButtonStyle where Self == PillStyle {
    static var pbInk: PillStyle { PillStyle(kind: .ink) }
    static var pbGhost: PillStyle { PillStyle(kind: .ghost) }
    static var pbAccent: PillStyle { PillStyle(kind: .accent) }
    static var pbInkSmall: PillStyle { PillStyle(kind: .ink, small: true) }
    static var pbGhostSmall: PillStyle { PillStyle(kind: .ghost, small: true) }
}
extension ButtonStyle where Self == RoundStyle {
    static var pbRound: RoundStyle { RoundStyle() }
    static var pbRoundInk: RoundStyle { RoundStyle(ink: true) }
}

/// On = ink track with a light knob (the design's sage-on-grey switch was nearly indistinguishable from off).
struct PBSwitchStyle: ToggleStyle {
    func makeBody(configuration c: Configuration) -> some View {
        HStack {
            c.label
            Spacer(minLength: 12)
            Button { withAnimation(.easeOut(duration: 0.15)) { c.isOn.toggle() } } label: {
                ZStack(alignment: c.isOn ? .trailing : .leading) {
                    Capsule().fill(c.isOn ? Color.pbDark : Color.pbWell).frame(width: 38, height: 22)
                        .overlay(Capsule().strokeBorder(Color.pbHair, lineWidth: 0.75))
                    Circle().fill(c.isOn ? Color.pbDarkInk : Color.pbFaint).frame(width: 16, height: 16).padding(3)
                }
            }.buttonStyle(.plain)
            .accessibilityLabel(Text("toggle")).accessibilityValue(Text(c.isOn ? "On" : "Off"))
        }
    }
}

/// Rounded search / text field in a well.
struct PBFieldStyle: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration.textFieldStyle(.plain)
            .padding(.horizontal, 12).frame(height: 34).well(8)
    }
}

struct Avatar: View {
    let text: String
    var size: CGFloat = 42
    private var initials: String {
        // letters only: emoji and digits never become initials ("Ammi 🫶" -> "A")
        let words = text.split(separator: " ").filter { $0.first?.isLetter == true }
        let t = text.trimmingCharacters(in: .whitespaces)
        let shortCode = !t.contains(" ") && t.contains("-") && t == t.uppercased()   // e.g. JD-ADHAAR-S
        if shortCode { return "" }
        return words.prefix(2).compactMap { $0.first.map(String.init) }.joined().uppercased()
    }
    var body: some View {
        ZStack {
            if initials.isEmpty { Image(systemName: "person.fill").font(.system(size: size * 0.4)).foregroundStyle(Color.pbSub) }
            else { Text(initials).font(.system(size: size * 0.38, weight: .semibold)).foregroundStyle(Color.pbSub) }
        }
        .frame(width: size, height: size).disc()
    }
}

struct EmptyState: View {
    let icon: String, title: String, subtitle: String
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 26, weight: .light)).foregroundStyle(Color.pbSub)
                .frame(width: 56, height: 56).disc()
            Text(title).font(.system(size: 15, weight: .semibold))
            Text(subtitle).font(.system(size: 13)).foregroundStyle(Color.pbSub).multilineTextAlignment(.center).frame(maxWidth: 320)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct CardStyle: ViewModifier {
    func body(content: Content) -> some View { content.padding(14).raised(12, small: true) }
}
extension View { func card() -> some View { modifier(CardStyle()) } }

/// Page title, subtitle and actions, drawn in the page itself (the window's title bar is transparent).
struct PageHeader<Trailing: View>: View {
    let title: String
    var subtitle: String = ""
    @ViewBuilder var trailing: () -> Trailing
    var body: some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).pbTitle()
                if !subtitle.isEmpty { Text(subtitle).font(.system(size: 13)).foregroundStyle(Color.pbSub).lineLimit(1) }
            }
            Spacer(minLength: 12)
            trailing().buttonStyle(.pbGhostSmall)
        }
        .padding(.horizontal, 24).padding(.top, 28).padding(.bottom, 14)
    }
}

func shortTime(_ d: Date) -> String {
    let cal = Calendar.current
    if cal.isDateInToday(d) { return d.formatted(date: .omitted, time: .shortened) }
    if cal.isDateInYesterday(d) { return "Yesterday" }
    if let days = cal.dateComponents([.day], from: d, to: Date()).day, days < 7 { return d.formatted(.dateTime.weekday(.wide)) }
    return d.formatted(date: .numeric, time: .omitted)
}

func durationText(_ s: Int) -> String {
    if s <= 0 { return "" }
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}

// MARK: - Shared pieces added for contact photos, QR codes and notifications

/// Contact photo from the phone when there is one, otherwise the coloured initials avatar.
struct ContactAvatar: View {
    let model: AppModel
    let address: String
    let text: String
    var size: CGFloat = 42
    var group = false
    @State private var img: NSImage?
    var body: some View {
        Group {
            if group {
                ZStack {
                    Image(systemName: "person.2.fill").font(.system(size: size * 0.4)).foregroundStyle(Color.pbSub)
                }.frame(width: size, height: size).disc()
            } else if let img {
                Image(nsImage: img).resizable().scaledToFill().frame(width: size, height: size).clipShape(Circle())
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
            } else { Avatar(text: text, size: size) }
        }
        .onAppear { load() }
        .onChange(of: address) { _, _ in img = nil; load() }
        .onReceive(NotificationCenter.default.publisher(for: .pbLogos)) { _ in if img == nil { load() } }
    }
    /// Phone contact photo first, then the brand logo / picture seen in that sender's notifications.
    private func load() { if !group { model.contactPhoto(address) { img = $0 ?? model.senderLogo(text) } } }
}

enum QR {
    /// Crisp QR code image for a string (nearest-neighbour scaling so the squares stay sharp).
    static func image(_ s: String, size: CGFloat = 220) -> NSImage? {
        guard let f = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        f.setValue(Data(s.utf8), forKey: "inputMessage"); f.setValue("M", forKey: "inputCorrectionLevel")
        guard let out = f.outputImage else { return nil }
        let scale = max(1, floor(size / out.extent.width))
        let scaled = out.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let rep = NSCIImageRep(ciImage: scaled)
        let img = NSImage(size: rep.size); img.addRepresentation(rep)
        return img
    }
}

struct QRView: View {
    let text: String
    var size: CGFloat = 200
    var body: some View {
        Group {
            if let i = QR.image(text, size: size * 2) { Image(nsImage: i).interpolation(.none).resizable().scaledToFit() }
            else { Color.gray.opacity(0.2) }
        }
        .frame(width: size, height: size).padding(12)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white))
    }
}

extension Notification.Name {
    static let pbCompose = Notification.Name("pb.compose")
    static let pbSearch = Notification.Name("pb.search")
    static let pbLogos = Notification.Name("pb.logos")
}
