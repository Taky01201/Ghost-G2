// Ghost draws the lens as a "scene": positioned text boxes, frames (rect) and images (PNG), through our SDK fork's
// displayScene (Mentra's display.render() pipeline). G2 limits: 6 text/rect boxes + 4 images; an image is cut into
// tiles of max 200x100 (each tile = one of the 4). Text boxes are at least ~40 px high (one firmware line).
// Input goes to the SDK's own invisible 1x1 box, so our boxes never slide on swipes.
//
// Only changed elements are sent ("unchanged" ones are skipped by the driver); "replay" repaints everything
// (after a reconnect, after the glasses closed our page, or after plain text was shown).
import Foundation

struct LensElement {
    enum Kind: String { case text, rect, image }

    let id: String
    let kind: Kind
    let x: Int, y: Int, w: Int, h: Int
    var text: String? = nil
    /// base64 PNG, for images.
    var data: String? = nil
    /// What identifies the image content cheaply (e.g. "12:34"), so an unchanged picture isn't resent.
    var imageKey: String? = nil
    var border: Int = 0
    var radius: Int = 0

    static func text(_ id: String, _ x: Int, _ y: Int, _ w: Int, _ h: Int, _ text: String) -> LensElement {
        LensElement(id: id, kind: .text, x: x, y: y, w: w, h: h, text: text)
    }

    /// Same box, other text (e.g. the framed full-screen box that also carries a screen's body text).
    func withText(_ text: String) -> LensElement {
        var copy = self
        copy.text = text
        return copy
    }

    /// A text box with its own border (e.g. the notifications box).
    func withBorder(_ width: Int, radius: Int) -> LensElement {
        var copy = self
        copy.border = width
        copy.radius = radius
        return copy
    }

    static func frame(_ id: String, _ x: Int, _ y: Int, _ w: Int, _ h: Int, border: Int = 2, radius: Int = 10) -> LensElement {
        LensElement(id: id, kind: .rect, x: x, y: y, w: w, h: h, border: border, radius: radius)
    }

    /// `png` is the base64 PNG; callers cache it by `key` (see LensArt) so it is only drawn when the content changes.
    static func image(_ id: String, _ x: Int, _ y: Int, _ w: Int, _ h: Int, key: String, png: String) -> LensElement {
        LensElement(id: id, kind: .image, x: x, y: y, w: w, h: h, data: png, imageKey: key)
    }

    /// Everything that matters for "did it change".
    var signature: String {
        "\(kind.rawValue)|\(x),\(y),\(w),\(h)|\(border),\(radius)|\(text ?? "")|\(imageKey ?? "")"
    }

    var dictionary: [String: Any] {
        var d: [String: Any] = [
            "id": id,
            "type": kind.rawValue,
            "box": ["x": x, "y": y, "w": w, "h": h],
            "style": ["border": border, "radius": radius],
        ]
        if let text { d["text"] = text }
        if let data { d["data"] = data }
        return d
    }
}

@MainActor
final class SceneSender {
    private var shown: [String: String] = [:]   // id → signature on the glasses
    private var needsReplay = true

    /// Next frame repaints everything (new connection, or something else drew on the lens).
    /// Avoid otherwise: a full repaint rebuilds the G2 page (firmware load animation + system_exit).
    func invalidate() { needsReplay = true }

    /// Next frame resends this element's content even if unchanged (a content update, never a page rebuild).
    /// If the firmware closed our page, the SDK rebuilds it once from this.
    func nudge(_ id: String) { shown[id] = nil }

    /// Returns (elements with change annotations, removed ids, replay) or nil when nothing changed.
    func diff(_ elements: [LensElement]) -> (elements: [[String: Any]], removed: [String], replay: Bool)? {
        let replay = needsReplay
        var out: [[String: Any]] = []
        var changed = replay
        for el in elements {
            var d = el.dictionary
            let before = shown[el.id]
            let change = replay || before == nil ? "created" : (before == el.signature ? "unchanged" : "updated")
            if change != "unchanged" { changed = true }
            d["change"] = change
            if change == "unchanged", el.kind == .image { d["data"] = nil }
            out.append(d)
        }
        let ids = Set(elements.map(\.id))
        let removed = shown.keys.filter { !ids.contains($0) }
        if !removed.isEmpty { changed = true }
        guard changed else { return nil }
        shown = Dictionary(uniqueKeysWithValues: elements.map { ($0.id, $0.signature) })
        needsReplay = false
        return (out, removed, replay)
    }
}
