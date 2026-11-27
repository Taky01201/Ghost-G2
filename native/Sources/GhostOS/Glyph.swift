// Text layout for the G2 lens with the glasses' own glyph widths (G2FontWidths.swift, from Even's pretext table),
// so what we wrap here wraps the same way on the glasses. Ported from the Even Hub Ghost (app/src/glyph.ts).
import Foundation

enum Glyph {
    /// Pixel width of one character on the lens.
    static func width(_ scalar: Unicode.Scalar) -> Int {
        let v = scalar.value
        if let w = G2Font.widths[v] { return Int(w) }
        if (0x2E80 ... 0x9FFF).contains(v) || (0xF900 ... 0xFAFF).contains(v) || (0xAC00 ... 0xD7AF).contains(v) {
            return G2Font.cjkWidth
        }
        return v >= 32 ? 4 : 0   // the firmware's placeholder for a missing glyph
    }

    static func width<S: StringProtocol>(_ text: S) -> Int {
        text.unicodeScalars.reduce(0) { $0 + width($1) }
    }

    /// Greedy word wrap to a pixel width. Long words are cut by character. Keeps empty lines.
    static func wrap(_ text: String, maxW: Int) -> [String] {
        var out: [String] = []
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        for para in normalized.components(separatedBy: "\n") {
            if para.trimmingCharacters(in: .whitespaces).isEmpty { out.append(""); continue }
            var line = ""
            for raw in para.split(separator: " ", omittingEmptySubsequences: true) {
                var word = String(raw)
                while width(word) > maxW {
                    // hard-break a word that can never fit
                    var cut = word.count - 1
                    while cut > 1 && width(word.prefix(cut)) > maxW { cut -= 1 }
                    if !line.isEmpty { out.append(line); line = "" }
                    out.append(String(word.prefix(cut)))
                    word = String(word.dropFirst(cut))
                }
                let next = line.isEmpty ? word : line + " " + word
                if width(next) <= maxW { line = next } else { out.append(line); line = word }
            }
            out.append(line)
        }
        return out
    }

    /// Cut to fit the width, adding "..." when cut.
    static func fit(_ text: String, _ maxW: Int) -> String {
        if width(text) <= maxW { return text }
        var s = Substring(text)
        while !s.isEmpty && width(s) + width("...") > maxW { s = s.dropLast() }
        return s + "..."
    }

    /// The END of a string that fits (a text cursor showing the latest typed words).
    static func tail(_ text: String, _ maxW: Int) -> String {
        if width(text) <= maxW { return text }
        var s = Substring(text)
        while !s.isEmpty && width("...") + width(s) > maxW { s = s.dropFirst() }
        return "..." + s
    }

    /// "left ........ right" filled with spaces to the pixel width.
    static func spread(_ left: String, _ right: String, _ maxW: Int) -> String {
        if right.isEmpty { return fit(left, maxW) }
        let rw = width(right)
        let l = fit(left, max(20, maxW - rw - 12))
        let space = max(1, width(" "))
        let n = max(1, (maxW - width(l) - rw) / space)
        return l + String(repeating: " ", count: n) + right
    }
}
