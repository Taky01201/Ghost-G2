// Pictures Ghost draws on the phone for the lens (the glasses' own font has only one size):
// the big seven-segment clock (with the date under it), weather icons and the bell (Apple SF Symbols).
// White on black; the G2 turns it into 4-bit green. Cached by content, so each is drawn once per change.
import UIKit

@MainActor
enum LensArt {
    private static var cache: [String: String] = [:]

    /// Base64 PNG: `time` ("HH:mm") as big seven-segment digits, with `date` small underneath. Size w x h.
    static func clock(_ time: String, date: String, w: Int, h: Int) -> String {
        cached("clock|\(time)|\(date)|\(w)x\(h)") {
            render(w: w, h: h) { ctx in
                let dateH = CGFloat(h) * 0.24
                drawSevenSegment(time, in: CGRect(x: 0, y: 0, width: CGFloat(w), height: CGFloat(h) - dateH), ctx: ctx)
                drawText(date, in: CGRect(x: 0, y: CGFloat(h) - dateH, width: CGFloat(w), height: dateH), size: dateH * 0.8)
            }
        }
    }

    /// Base64 PNG of an Apple SF Symbol (e.g. "cloud.rain.fill"), white, fitted into w x h.
    static func symbol(_ name: String, w: Int, h: Int) -> String {
        cached("symbol|\(name)|\(w)x\(h)") {
            render(w: w, h: h) { _ in
                let config = UIImage.SymbolConfiguration(pointSize: CGFloat(min(w, h)) * 0.8, weight: .bold)
                guard let img = UIImage(systemName: name, withConfiguration: config)?
                    .withTintColor(.white, renderingMode: .alwaysOriginal) else { return }
                let s = min(CGFloat(w) / img.size.width, CGFloat(h) / img.size.height, 1)
                let size = CGSize(width: img.size.width * s, height: img.size.height * s)
                img.draw(in: CGRect(x: (CGFloat(w) - size.width) / 2, y: (CGFloat(h) - size.height) / 2,
                                    width: size.width, height: size.height))
            }
        }
    }

    /// Base64 PNG of plain black (an unused picture slot: black = nothing lit on the lens).
    static func blank(w: Int, h: Int) -> String {
        cached("blank|\(w)x\(h)") { render(w: w, h: h) { _ in } }
    }

    /// Base64 PNG: battery icon (outline, tip, fill by level, bolt when charging) and the percentage after it.
    static func battery(level: Int?, charging: Bool, w: Int, h: Int) -> String {
        cached("battery|\(level ?? -1)|\(charging)|\(w)x\(h)") {
            render(w: w, h: h) { ctx in
                let H = CGFloat(h), iconH = H * 0.62, iconW = iconH * 2.0
                let body = CGRect(x: 2, y: (H - iconH) / 2, width: iconW, height: iconH)
                ctx.setStrokeColor(UIColor.white.cgColor)
                ctx.setFillColor(UIColor.white.cgColor)
                ctx.setLineWidth(2)
                ctx.addPath(UIBezierPath(roundedRect: body, cornerRadius: 3).cgPath)
                ctx.strokePath()
                ctx.fill(CGRect(x: body.maxX + 1, y: body.midY - iconH * 0.2, width: 3, height: iconH * 0.4))
                let pct = CGFloat(max(0, min(100, level ?? 0))) / 100
                let inner = body.insetBy(dx: 3.5, dy: 3.5)
                ctx.fill(CGRect(x: inner.minX, y: inner.minY, width: inner.width * pct, height: inner.height))
                if charging {
                    // Bolt cut out of the fill (black), so it shows at any level.
                    ctx.setFillColor(UIColor.black.cgColor)
                    let b = UIBezierPath()
                    let cx = body.midX, cy = body.midY, s = iconH * 0.42
                    b.move(to: CGPoint(x: cx + s * 0.15, y: cy - s))
                    b.addLine(to: CGPoint(x: cx - s * 0.45, y: cy + s * 0.1))
                    b.addLine(to: CGPoint(x: cx - s * 0.02, y: cy + s * 0.1))
                    b.addLine(to: CGPoint(x: cx - s * 0.15, y: cy + s))
                    b.addLine(to: CGPoint(x: cx + s * 0.45, y: cy - s * 0.1))
                    b.addLine(to: CGPoint(x: cx + s * 0.02, y: cy - s * 0.1))
                    b.close()
                    ctx.addPath(b.cgPath)
                    ctx.fillPath()
                }
                let text = level.map { "\($0)%" } ?? "--%"
                let textRect = CGRect(x: body.maxX + 8, y: 0, width: CGFloat(w) - body.maxX - 8, height: H)
                drawText(text, in: textRect, size: H * 0.62)
            }
        }
    }

    private static func drawText(_ text: String, in rect: CGRect, size: CGFloat) {
        let font = UIFont(name: "Menlo-Bold", size: size) ?? .monospacedSystemFont(ofSize: size, weight: .bold)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.white, .kern: 1.5]
        let s = (text as NSString).size(withAttributes: attrs)
        (text as NSString).draw(at: CGPoint(x: rect.midX - s.width / 2, y: rect.midY - s.height / 2), withAttributes: attrs)
    }

    /// Base64 PNG of one line of monospaced text, centered, size w x h.
    static func line(_ text: String, w: Int, h: Int, fontSize: CGFloat) -> String {
        cached("line|\(text)|\(w)x\(h)|\(fontSize)") {
            render(w: w, h: h) { _ in
                let font = UIFont(name: "Menlo-Bold", size: fontSize) ?? .monospacedSystemFont(ofSize: fontSize, weight: .bold)
                let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.white, .kern: 2.0]
                let size = (text as NSString).size(withAttributes: attrs)
                let origin = CGPoint(x: (CGFloat(w) - size.width) / 2, y: (CGFloat(h) - size.height) / 2)
                (text as NSString).draw(at: origin, withAttributes: attrs)
            }
        }
    }

    // MARK: drawing helpers

    private static func cached(_ key: String, _ make: () -> String) -> String {
        if let hit = cache[key] { return hit }
        if cache.count > 64 { cache.removeAll() }
        let value = make()
        cache[key] = value
        return value
    }

    /// A document page drawn as a picture (text sizes other than Normal): white system font on black.
    static func textPage(_ lines: [String], px: CGFloat, w: Int, h: Int) -> String {
        let font = UIFont.systemFont(ofSize: px)
        let lineH = (px * 1.25).rounded()
        return render(w: w, h: h) { _ in
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.white]
            for (i, line) in lines.enumerated() {
                (line as NSString).draw(at: CGPoint(x: 4, y: 4 + CGFloat(i) * lineH), withAttributes: attrs)
            }
        }
    }

    private static func render(w: Int, h: Int, draw: (CGContext) -> Void) -> String {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: format).image { r in
            UIColor.black.setFill()
            r.fill(CGRect(x: 0, y: 0, width: w, height: h))
            draw(r.cgContext)
        }
        return image.pngData()?.base64EncodedString() ?? ""
    }

    //  aaa
    // f   b
    //  ggg
    // e   c
    //  ddd
    private static let segments: [Character: String] = [
        "0": "abcdef", "1": "bc", "2": "abged", "3": "abgcd", "4": "fgbc",
        "5": "afgcd", "6": "afgedc", "7": "abc", "8": "abcdefg", "9": "abcdfg",
    ]

    private static func drawSevenSegment(_ text: String, in rect: CGRect, ctx: CGContext) {
        let digitH = rect.height * 0.86
        let digitW = digitH * 0.52
        let thick = digitH * 0.11
        let gap = digitW * 0.28
        let colonW = digitW * 0.45
        let total = text.reduce(CGFloat(0)) { $0 + ($1 == ":" ? colonW : digitW) } + gap * CGFloat(max(text.count - 1, 0))
        var x = rect.midX - total / 2
        let y = rect.midY - digitH / 2
        let on = UIColor.white.cgColor

        for ch in text {
            if ch == ":" {
                ctx.setFillColor(on)
                let d = thick * 1.1
                ctx.fill(CGRect(x: x + (colonW - d) / 2, y: y + digitH * 0.30 - d / 2, width: d, height: d))
                ctx.fill(CGRect(x: x + (colonW - d) / 2, y: y + digitH * 0.70 - d / 2, width: d, height: d))
                x += colonW + gap
                continue
            }
            // Only the lit segments (Taki: no faint "off" segments).
            ctx.setFillColor(on)
            for seg in segments[ch] ?? "" {
                ctx.addPath(segmentPath(seg, x: x, y: y, w: digitW, h: digitH, t: thick))
                ctx.fillPath()
            }
            x += digitW + gap
        }
    }

    /// A segment as a long hexagon (pointed ends), the classic LED look.
    private static func segmentPath(_ s: Character, x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat, t: CGFloat) -> CGPath {
        let half = t / 2
        let inset = t * 0.15
        let midY = y + h / 2
        func horizontal(_ cy: CGFloat) -> CGPath {
            let x0 = x + half + inset, x1 = x + w - half - inset
            let p = CGMutablePath()
            p.move(to: CGPoint(x: x0, y: cy))
            p.addLine(to: CGPoint(x: x0 + half, y: cy - half))
            p.addLine(to: CGPoint(x: x1 - half, y: cy - half))
            p.addLine(to: CGPoint(x: x1, y: cy))
            p.addLine(to: CGPoint(x: x1 - half, y: cy + half))
            p.addLine(to: CGPoint(x: x0 + half, y: cy + half))
            p.closeSubpath()
            return p
        }
        func vertical(_ cx: CGFloat, _ y0: CGFloat, _ y1: CGFloat) -> CGPath {
            let a = y0 + half + inset, b = y1 - half - inset
            let p = CGMutablePath()
            p.move(to: CGPoint(x: cx, y: a))
            p.addLine(to: CGPoint(x: cx + half, y: a + half))
            p.addLine(to: CGPoint(x: cx + half, y: b - half))
            p.addLine(to: CGPoint(x: cx, y: b))
            p.addLine(to: CGPoint(x: cx - half, y: b - half))
            p.addLine(to: CGPoint(x: cx - half, y: a + half))
            p.closeSubpath()
            return p
        }
        let left = x + half, right = x + w - half
        switch s {
        case "a": return horizontal(y + half)
        case "g": return horizontal(midY)
        case "d": return horizontal(y + h - half)
        case "f": return vertical(left, y, midY)
        case "b": return vertical(right, y, midY)
        case "e": return vertical(left, midY, y + h)
        default: return vertical(right, midY, y + h)   // "c"
        }
    }
}
