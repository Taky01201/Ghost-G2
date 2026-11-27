// Documents: text pulled out of a file on the phone (.txt, .md, .pdf), kept in the app (Documents/docs/<id>.json),
// read on the glasses. Word for word, no AI. Headings are kept; a line starting with ">>" is your own jump point.
// Ported from the Even Hub Ghost (app/src/docs.ts); PDFs use Apple's PDFKit instead of pdf.js.
import Foundation
import PDFKit

struct Block: Codable, Equatable {
    /// 0 paragraph, 1...3 heading level, 9 = your ">>" marker
    var h: Int
    var t: String
}

struct Doc: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var blocks: [Block]
    var added: Date
    var chars: Int
    /// Where you stopped reading: character position in the laid-out text (same spot at any wrapping).
    var at: Int = 0
}

enum DocParser {
    static let markerHeading = 9

    /// A line starting with ">>" in your file is a jump point: ">> Chapter 2".
    static func marker(_ line: String) -> String? {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t.hasPrefix(">>") else { return nil }
        let rest = t.dropFirst(2).trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? nil : rest
    }

    static func read(url: URL) throws -> Doc {
        let ext = url.pathExtension.lowercased()
        var blocks: [Block]
        switch ext {
        case "md", "markdown": blocks = parseMarkdown(try String(contentsOf: url, encoding: .utf8))
        case "txt", "text": blocks = parsePlain(try readText(url))
        case "pdf": blocks = try parsePdf(url)
        default: throw GhostError("Only .pdf, .txt and .md files.")
        }
        blocks = blocks.filter { !$0.t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !blocks.isEmpty else { throw GhostError("No text found in this file.") }
        let name = url.deletingPathExtension().lastPathComponent
        return Doc(id: "\(Int(Date().timeIntervalSince1970 * 1000))-\(UUID().uuidString.prefix(6))", name: name,
                   blocks: blocks, added: Date(), chars: blocks.reduce(0) { $0 + $1.t.count })
    }

    private static func readText(_ url: URL) throws -> String {
        if let s = try? String(contentsOf: url, encoding: .utf8) { return s }
        return try String(contentsOf: url, encoding: .isoLatin1)
    }

    /// Split every ">>" line out of the paragraphs into its own marker block.
    static func splitMarkers(_ blocks: [Block]) -> [Block] {
        var out: [Block] = []
        for b in blocks {
            if b.h != 0 { out.append(b); continue }
            var para: [String] = []
            func flush() {
                let t = para.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { out.append(Block(h: 0, t: t)) }
                para = []
            }
            for line in b.t.components(separatedBy: "\n") {
                if let m = marker(line) { flush(); out.append(Block(h: markerHeading, t: m)) } else { para.append(line) }
            }
            flush()
        }
        return out
    }

    static func parsePlain(_ text: String) -> [Block] {
        let t = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var paras: [String] = []
        var cur: [String] = []
        for line in t.components(separatedBy: "\n") {
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                if !cur.isEmpty { paras.append(cur.joined(separator: "\n")); cur = [] }
            } else {
                cur.append(line.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression))
            }
        }
        if !cur.isEmpty { paras.append(cur.joined(separator: "\n")) }
        return splitMarkers(paras.map { Block(h: 0, t: $0) })
    }

    /// Markdown to plain reading text: headings kept as headings, formatting marks removed.
    static func parseMarkdown(_ md: String) -> [Block] {
        var out: [Block] = []
        var para: [String] = []
        var inCode = false
        func flush() { if !para.isEmpty { out.append(Block(h: 0, t: para.joined(separator: "\n"))); para = [] } }
        let text = md.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        for raw in text.components(separatedBy: "\n") {
            let trimmedStart = raw.drop(while: { $0 == " " || $0 == "\t" })
            if trimmedStart.hasPrefix("```") || trimmedStart.hasPrefix("~~~") { inCode.toggle(); if !inCode { flush() }; continue }
            if inCode { para.append(raw); continue }
            let line = raw.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
            if let m = line.range(of: "^#{1,6}\\s+", options: .regularExpression) {
                flush()
                let level = line[m].filter { $0 == "#" }.count
                let title = String(line[m.upperBound...]).replacingOccurrences(of: "\\s*#*\\s*$", with: "", options: .regularExpression)
                out.append(Block(h: min(3, level), t: inline(title)))
                continue
            }
            if line.trimmingCharacters(in: .whitespaces).isEmpty { flush(); continue }
            if line.range(of: "^\\s*([-*_])\\s*\\1\\s*\\1[\\s\\-*_]*$", options: .regularExpression) != nil { flush(); continue }
            if let r = line.range(of: "^(\\s*)([-*+]|\\d+[.)])\\s+", options: .regularExpression) {
                let bullet = line[r].trimmingCharacters(in: .whitespaces)
                let indent = String(line[r].prefix(while: { $0 == " " }))
                let mark = bullet.first?.isNumber == true ? bullet : "-"
                para.append(indent + mark + " " + inline(String(line[r.upperBound...])))
                continue
            }
            if marker(line) != nil { para.append(line) } else {
                para.append(inline(line.replacingOccurrences(of: "^\\s*>\\s?", with: "", options: .regularExpression)))
            }
        }
        flush()
        return splitMarkers(out)
    }

    private static func inline(_ s: String) -> String {
        var t = s
        let rules: [(String, String)] = [
            ("!\\[([^\\]]*)\\]\\([^)]*\\)", "[image: $1]"),
            ("\\[([^\\]]+)\\]\\([^)]*\\)", "$1"),
            ("`([^`]+)`", "$1"),
            ("(\\*\\*|__)(.+?)\\1", "$2"),
            ("(^|[^\\w*])[*_]([^*_\\n]+)[*_](?=[^\\w*]|$)", "$1$2"),
            ("~~(.+?)~~", "$1"),
            ("<[^>]+>", ""),
        ]
        for (pattern, template) in rules {
            t = t.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        return t.replacingOccurrences(of: "[image: ]", with: "[image]")
    }

    /// PDF text with PDFKit. Each page becomes a "Page N" heading, so you always know where you are.
    /// Lines are joined into paragraphs; "exam-" + "ple" is joined back. Scanned pages have no text.
    static func parsePdf(_ url: URL) throws -> [Block] {
        guard let pdf = PDFDocument(url: url) else { throw GhostError("This PDF can't be opened.") }
        var out: [Block] = []
        var anyText = false
        for n in 0 ..< pdf.pageCount {
            guard let text = pdf.page(at: n)?.string, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            out.append(Block(h: 3, t: "Page \(n + 1)"))
            var para = ""
            func flush() { if !para.isEmpty { out.append(Block(h: 0, t: para)); anyText = true; para = "" } }
            for raw in text.replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n") {
                let line = raw.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                    .trimmingCharacters(in: .whitespaces)
                if line.isEmpty { flush(); continue }
                if let m = marker(line) { flush(); out.append(Block(h: markerHeading, t: m)); continue }
                if para.isEmpty { para = line }
                else if para.range(of: "[A-Za-zÀ-ž]-$", options: .regularExpression) != nil { para = String(para.dropLast()) + line }
                else if para.range(of: "[.!?:]$", options: .regularExpression) != nil, line.first?.isUppercase == true {
                    flush(); para = line   // a sentence ended and a new one starts on a new line: new paragraph
                } else { para += " " + line }
            }
            flush()
        }
        guard anyText else { throw GhostError("This PDF has no text (it may be scanned pictures).") }
        return out
    }

    /// Wrapped lines for the reader, plus where each heading / ">>" marker starts.
    static func layout(_ doc: Doc, wrap: (String) -> [String]) -> (lines: [String], heads: [(h: Int, t: String, line: Int)]) {
        var lines: [String] = []
        var heads: [(h: Int, t: String, line: Int)] = []
        for (i, b) in doc.blocks.enumerated() {
            if i > 0 { lines.append("") }
            if b.h != 0 { heads.append((b.h, b.t, lines.count)) }
            lines += wrap(b.h == markerHeading ? "» " + b.t : b.h != 0 ? b.t.uppercased() : b.t)
        }
        return (lines, heads)
    }
}

struct GhostError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

// MARK: - reading helpers shared by documents and chats

enum Paging {
    /// Start line of every page. A page never starts with an empty line, and never ends with a heading.
    static func paginate(_ lines: [String], per: Int, headings: [Int] = []) -> [Int] {
        let isHead = Set(headings)
        var starts: [Int] = []
        var i = 0
        while i < lines.count {
            while i < lines.count && lines[i].trimmingCharacters(in: .whitespaces).isEmpty { i += 1 }
            if i >= lines.count { break }
            starts.append(i)
            var end = min(i + per, lines.count)
            // A heading in the last two lines of a page moves to the next page, with its text.
            var h = end - 1
            while h >= max(i + 1, end - 2) {
                if isHead.contains(h) && end < lines.count { end = h; break }
                h -= 1
            }
            i = end
        }
        return starts.isEmpty ? [0] : starts
    }

    static func pageOf(_ pages: [Int], line: Int) -> Int {
        var p = 0
        for (i, start) in pages.enumerated() where start <= line { p = i }
        return p
    }

    /// Characters before a line (each line + its break): the same spot for any wrapping of the text.
    static func charAt(_ lines: [String], line: Int) -> Int {
        var n = 0
        for i in 0 ..< min(line, lines.count) { n += lines[i].count + 1 }
        return n
    }

    static func lineAt(_ lines: [String], char at: Int) -> Int {
        var n = 0
        for (i, l) in lines.enumerated() {
            n += l.count + 1
            if n > at { return i }
        }
        return max(0, lines.count - 1)
    }
}
