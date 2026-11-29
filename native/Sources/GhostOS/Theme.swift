// GhostProject look (redesign 0.29.0, Taki 2026-11-29: "dark, matrix feeling, a bit hacker, the skull behind, grey not
// green, and greyer, not white"). Design: https://claude.ai/artifact/NQityGai5tNqppDd3r3Kbn (the v2 grey screens).
import SwiftUI

enum Ghost {
    static let bg = Color(hex: 0x050505)
    static let panel = Color(hex: 0x121212)
    static let line = Color(hex: 0x3A3A3A)
    static let line2 = Color(hex: 0x262626)
    static let text = Color(hex: 0xB5B5B5)
    static let hi = Color(hex: 0xBDBDBD)       // brightest: active text, the selected item
    static let label = Color(hex: 0x7C7C7C)    // "// APP 01", "[G2] GLASSES"
    static let sub = Color(hex: 0x949494)
    static let dim = Color(hex: 0x777777)
    static let warn = Color(hex: 0xFFB547)     // amber: warnings, SOON
    static let onHi = Color(hex: 0x0A0A0A)     // text on a selected (light grey) item
    static let lens = Color(red: 0.35, green: 1.0, blue: 0.45)   // only the lens mirror keeps the glasses' green

    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
    /// Big numbers / titles (the mockup's VT323 look, closest system font).
    static func big(_ size: CGFloat) -> Font { .system(size: size, weight: .light, design: .monospaced) }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// Near black + the skull, faint + scanlines. Behind every app.
struct GhostBackground: View {
    var skull = 0.07
    var body: some View {
        ZStack {
            Ghost.bg
            if let img = SkullArt.image {
                Image(uiImage: img).resizable().scaledToFit().frame(maxWidth: 520).opacity(skull).offset(y: 120)
            }
            Canvas { ctx, size in   // scanlines: a dark line every 3 px
                var y: CGFloat = 2
                while y < size.height {
                    ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1)), with: .color(.black.opacity(0.35)))
                    y += 3
                }
            }
            .allowsHitTesting(false)
        }
        .ignoresSafeArea()
    }
}

/// "[G2] GLASSES" style label.
struct GhostLabel: View {
    let text: String
    var color = Ghost.label
    init(_ text: String, color: Color = Ghost.label) { self.text = text; self.color = color }
    var body: some View { Text(text).font(Ghost.mono(10)).tracking(2).foregroundStyle(color) }
}

/// A square panel with a 1 px border (no rounded corners: the hacker look).
struct GhostPanel<Content: View>: View {
    var border = Ghost.line
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 4) { content }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Ghost.panel.opacity(0.88))
            .overlay(Rectangle().stroke(border, lineWidth: 1))
    }
}

/// Square bordered button. `filled` = the light grey "selected / main action" style.
struct GhostButtonStyle: ButtonStyle {
    var filled = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Ghost.mono(12, filled ? .bold : .regular))
            .foregroundStyle(filled ? Ghost.onHi : Ghost.hi)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(filled ? Ghost.hi : Color.clear)
            .overlay(Rectangle().stroke(filled ? Ghost.hi : Ghost.line, lineWidth: 1))
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// Lists and forms on the dark background (rows keep iOS's dark grouped grey).
struct GhostListStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .background(GhostBackground())
            .font(Ghost.mono(14))
    }
}

extension View {
    func ghostList() -> some View { modifier(GhostListStyle()) }
}
