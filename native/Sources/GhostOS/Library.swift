// Everything Ghost keeps on the phone and shows on the lens: documents and ChatGPT conversations.
// Files: Documents/docs/<id>.json and Documents/chats/<id>.json (readable over the cable like the log).
// The OpenAI key is in the iPhone Keychain only (never in a file, never in the repo).
// ChatGPT is called straight from the phone, only when you press Send. Ported from the Even Hub Ghost
// (app/src/openai.ts, chats.ts).
import Foundation
import Security
import UIKit

struct Turn: Codable, Equatable {
    var role: String   // "user" | "assistant"
    var content: String
    /// Photos sent with this message: small JPEGs, base64.
    var images: [String] = []
    /// Files sent with this message (their text). Optional so older chats still load.
    var files: [ChatFile]?
}

/// A file attached to a ChatGPT message: its name and the text read out of it (PDF / txt / md).
struct ChatFile: Codable, Equatable, Identifiable {
    var name: String
    var text: String
    var id: String { name }

    /// Read a picked file (security-scoped URL) into an attachment. Long files are cut at ~60 000 characters.
    static func read(_ url: URL) throws -> ChatFile {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let doc = try DocParser.read(url: url)
        var text = doc.blocks.map(\.t).joined(separator: "\n\n")
        if text.count > 60_000 { text = String(text.prefix(60_000)) + "\n[... cut: the file is longer]" }
        return ChatFile(name: url.lastPathComponent, text: text)
    }
}

struct Convo: Codable, Identifiable, Equatable {
    var id: String
    var title: String
    var turns: [Turn]
    var updated: Date
    /// Not saved: waiting for ChatGPT / the last error.
    var pending = false
    var error = ""

    enum CodingKeys: String, CodingKey { case id, title, turns, updated }
}

@MainActor
final class Library: ObservableObject {
    /// Timer / reminder tools in ChatGPT chats (0.31.0): "set an alarm for 2pm for gym" really sets it (Timers.runTool).
    var runTool: (String, [String: Any]) -> String = { _, _ in "not available" }
    @Published private(set) var docs: [Doc] = []
    @Published private(set) var convos: [Convo] = []
    /// Called when something the lens shows changed (a new answer...). Set by Lens.
    var onChange: (_ convoId: String?, _ fromPhone: Bool) -> Void = { _, _ in }

    @Published var model: String = UserDefaults.standard.string(forKey: "openaiModel") ?? "gpt-5-mini" {
        didSet { UserDefaults.standard.set(model, forKey: "openaiModel") }
    }
    var apiKey: String {
        get { Keychain.get("openai") ?? "" }
        set { Keychain.set("openai", newValue); objectWillChange.send() }
    }

    private static let root = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    private static let docsDir = root.appendingPathComponent("docs", isDirectory: true)
    private static let chatsDir = root.appendingPathComponent("chats", isDirectory: true)

    init() {
        for dir in [Self.docsDir, Self.chatsDir] {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        docs = Self.loadAll(Doc.self, from: Self.docsDir).sorted { $0.added > $1.added }
        convos = Self.loadAll(Convo.self, from: Self.chatsDir).sorted { $0.updated > $1.updated }
    }

    // MARK: documents

    /// Read files picked on the phone. Returns an error text per file that failed.
    func importFiles(_ urls: [URL]) -> [String] {
        var errors: [String] = []
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let doc = try DocParser.read(url: url)
                docs.insert(doc, at: 0)
                save(doc)
            } catch {
                errors.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        onChange(nil, true)
        return errors
    }

    func removeDoc(_ id: String) {
        docs.removeAll { $0.id == id }
        try? FileManager.default.removeItem(at: Self.docsDir.appendingPathComponent("\(id).json"))
        onChange(nil, true)
    }

    func doc(_ id: String) -> Doc? { docs.first { $0.id == id } }

    /// Remember where you stopped reading (saved a moment later, not on every page).
    private var placeTimer: Task<Void, Never>?
    func setPlace(_ id: String, at: Int) {
        guard let i = docs.firstIndex(where: { $0.id == id }), docs[i].at != at else { return }
        docs[i].at = at
        placeTimer?.cancel()
        placeTimer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard let self, !Task.isCancelled, let d = self.doc(id) else { return }
            self.save(d)
        }
    }

    private func save(_ d: Doc) { Self.write(d, to: Self.docsDir.appendingPathComponent("\(d.id).json")) }

    // MARK: ChatGPT

    func convo(_ id: String) -> Convo? { convos.first { $0.id == id } }

    func removeConvo(_ id: String) {
        convos.removeAll { $0.id == id }
        try? FileManager.default.removeItem(at: Self.chatsDir.appendingPathComponent("\(id).json"))
        onChange(nil, true)
    }

    /// Send a message (in a conversation, or a new one when convoId is nil). Returns the conversation id.
    @discardableResult
    func send(_ text: String, photos: [String], files: [ChatFile] = [], in convoId: String?) -> String? {
        let n = photos.count
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty && n > 0 { t = n > 1 ? "Do all the tasks in these photos." : "Do all the tasks in this photo." }
        if t.isEmpty && !files.isEmpty { t = files.count > 1 ? "Read the attached files and summarize them." : "Read the attached file and summarize it." }
        guard !t.isEmpty else { return convoId }
        var c: Convo
        if let id = convoId, let existing = convo(id) {
            c = existing
            if c.pending { return id }
        } else {
            let title = (n > 0 ? "[\(n) photo\(n > 1 ? "s" : "")] " : "") + (files.isEmpty ? "" : "[\(files.map(\.name).joined(separator: ", "))] ") + t
            c = Convo(id: "\(Int(Date().timeIntervalSince1970 * 1000))-\(UUID().uuidString.prefix(6))",
                      title: String(title.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).prefix(80)),
                      turns: [], updated: Date())
        }
        c.turns.append(Turn(role: "user", content: t, images: photos, files: files.isEmpty ? nil : files))
        answer(c)
        return c.id
    }

    /// Save a Ghost (boss AI) exchange as a ChatGPT chat, so it shows in the ChatGPT list and can be continued there.
    /// Returns the chat id (a new chat "Ghost: <question>" when id is nil).
    @discardableResult
    func recordGhost(_ id: String?, question: String, answer: String) -> String {
        var c: Convo
        if let id, let existing = convo(id) { c = existing } else {
            c = Convo(id: "\(Int(Date().timeIntervalSince1970 * 1000))-\(UUID().uuidString.prefix(6))",
                      title: String(("Ghost: " + question).prefix(80)), turns: [], updated: Date())
        }
        c.turns.append(Turn(role: "user", content: question))
        c.turns.append(Turn(role: "assistant", content: answer))
        touch(c)
        return c.id
    }

    /// Ask again after an error (the question is already the last message).
    func retry(_ id: String) {
        guard let c = convo(id), !c.pending, c.turns.last?.role == "user" else { return }
        answer(c)
    }

    private func answer(_ start: Convo) {
        var c = start
        c.pending = true
        c.error = ""
        touch(c)
        let key = apiKey, model = model
        Task { [c] in
            var c = c
            do {
                let reply = try await OpenAI.chat(key: key, model: model, turns: c.turns,
                                                  runTool: { [weak self] n, a in self?.runTool(n, a) ?? "not available" })
                c.turns.append(Turn(role: "assistant", content: reply))
            } catch {
                c.error = error.localizedDescription
            }
            c.pending = false
            touch(c)
        }
    }

    /// A conversation changed: move it to the top, save it, tell the lens.
    private func touch(_ c: Convo) {
        var c = c
        c.updated = Date()
        convos = [c] + convos.filter { $0.id != c.id }
        Self.write(c, to: Self.chatsDir.appendingPathComponent("\(c.id).json"))
        onChange(c.id, true)
    }

    // MARK: files

    private static func loadAll<T: Decodable>(_ type: T.Type, from dir: URL) -> [T] {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        let dec = JSONDecoder()
        return files.filter { $0.pathExtension == "json" }.compactMap { try? dec.decode(T.self, from: Data(contentsOf: $0)) }
    }

    private static func write<T: Encodable>(_ value: T, to url: URL) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

/// ChatGPT writes Markdown; the lens shows plain text. Keeps the words, drops the marks.
func plainText(_ md: String) -> String {
    var t = md.replacingOccurrences(of: "\r\n", with: "\n")
    let rules: [(String, String)] = [
        ("(?m)^\\s*```.*$", ""),
        ("(?m)^#{1,6}\\s+", ""),
        ("(?m)^(\\s*)[*+]\\s+", "$1- "),
        ("(?m)^\\s*(---+|\\*\\*\\*+)\\s*$", ""),
        ("!?\\[([^\\]]*)\\]\\([^)]*\\)", "$1"),
        ("(\\*\\*|__)(.+?)\\1", "$2"),
        ("`([^`]*)`", "$1"),
        ("\\n{3,}", "\n\n"),
    ]
    for (p, r) in rules { t = t.replacingOccurrences(of: p, with: r, options: .regularExpression) }
    return t.trimmingCharacters(in: .whitespacesAndNewlines)
}

/// A photo for ChatGPT: max 1280 px, JPEG 0.8, base64 (quick and cheap to send).
func photoForChat(_ image: UIImage, max: CGFloat = 1280) -> String? {
    let scale = min(1, max / Swift.max(image.size.width, image.size.height))
    let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    return small.jpegData(compressionQuality: 0.8)?.base64EncodedString()
}

enum OpenAI {
    static let api = URL(string: "https://api.openai.com/v1")!
    static let system = "You are ChatGPT, talking with Mark. He may read your answers on small smart glasses, " +
        "so prefer short paragraphs and simple lists; avoid tables and wide code blocks unless he asks for them. " +
        "When he sends photos, look for tasks, exercises or questions in them and do ALL of them right away, " +
        "in the order they appear, numbered like in the photo, ending each with its answer on its own line " +
        "(\"Answer: ...\"). Do not ask what he wants first. If a photo has no task in it, say briefly what it shows. " +
        "If he writes his own instructions with the photos, follow those instead."

    /// Send the conversation (the last 40 messages) and get ChatGPT's next answer.
    /// Photos cost tokens every time, so only those in the last 6 messages go along.
    /// `tools` + `runTool`: ChatGPT may call Ghost's timer / reminder tools; their results go back and it answers after.
    static func chat(key: String, model: String, turns: [Turn],
                     runTool: (@MainActor @Sendable (String, [String: Any]) -> String)? = nil) async throws -> String {
        let recent = Array(turns.suffix(40))
        var sys = system
        if runTool != nil {
            let f = DateFormatter()
            f.dateFormat = "EEEE yyyy-MM-dd HH:mm"
            sys += " Now it is " + f.string(from: Date()) + " (Mark's local time). You can set a timer and reminders / alarms on his "
                + "iPhone and glasses with the tools: when he asks for one, call the tool, then confirm in one short line."
        }
        var messages: [[String: Any]] = [["role": "system", "content": sys]]
        for (i, t) in recent.enumerated() {
            let fresh = i >= recent.count - 6
            var content = t.content
            if let files = t.files, !files.isEmpty {
                content += fresh ? files.map { "\n\n[File: \($0.name)]\n\($0.text)" }.joined()
                                 : " [files: \(files.map(\.name).joined(separator: ", "))]"
            }
            if t.images.isEmpty || !fresh {
                let note = t.images.isEmpty ? "" : "[\(t.images.count) photo\(t.images.count > 1 ? "s" : "")] "
                messages.append(["role": t.role, "content": note + content])
            } else {
                var parts: [[String: Any]] = [["type": "text", "text": content]]
                for img in t.images {
                    parts.append(["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + img]])
                }
                messages.append(["role": t.role, "content": parts])
            }
        }
        var done: [String] = []
        for _ in 0..<4 {
            var body: [String: Any] = ["model": model, "messages": messages]
            if runTool != nil { body["tools"] = Timers.chatTools }
            let data = try await call(key: key, path: "chat/completions", body: body, timeout: 120)
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            guard let msg = (json?["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any] else { break }
            if let calls = msg["tool_calls"] as? [[String: Any]], !calls.isEmpty, let runTool {
                messages.append(msg)
                for call in calls {
                    let fn = call["function"] as? [String: Any]
                    let name = fn?["name"] as? String ?? ""
                    let args = ((fn?["arguments"] as? String)?.data(using: .utf8))
                        .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
                    let result = await runTool(name, args)
                    done.append(result)
                    messages.append(["role": "tool", "tool_call_id": call["id"] as? String ?? "", "content": result])
                }
                continue
            }
            if let answer = (msg["content"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !answer.isEmpty {
                return answer
            }
            break
        }
        if !done.isEmpty { return done.joined(separator: "\n") }   // the tool ran, ChatGPT just didn't add words
        throw GhostError("ChatGPT sent an empty answer. Try again.")
    }

    /// Free check: is the key accepted and does the model exist?
    static func check(key: String, model: String) async throws {
        _ = try await call(key: key, path: "models/" + (model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model),
                           body: nil, timeout: 15)
    }

    static func call(key: String, path: String, body: [String: Any]?, timeout: TimeInterval) async throws -> Data {
        guard !key.isEmpty else { throw GhostError("No OpenAI key yet. Add it in the Settings tab.") }
        var req = URLRequest(url: api.appendingPathComponent(path), timeoutInterval: timeout)
        req.httpMethod = body == nil ? "GET" : "POST"
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let body { req.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let data: Data, response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: req)
        } catch let e as URLError where e.code == .timedOut {
            throw GhostError("ChatGPT took too long to answer.")
        } catch {
            throw GhostError("Can't reach OpenAI. Is the phone online?")
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200 ..< 300).contains(status) else {
            let err = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? [String: Any]
            switch status {
            case 401: throw GhostError("OpenAI didn't accept the key. Check it in Settings.")
            case 429:
                throw GhostError((err?["code"] as? String) == "insufficient_quota"
                    ? "No OpenAI credit left. Add credit at platform.openai.com (Billing)."
                    : "Too many requests. Wait a moment and try again.")
            case 404: throw GhostError("OpenAI doesn't know the model \"\(path.hasPrefix("models/") ? String(path.dropFirst(7)) : "")\". Change it in Settings.")
            default: throw GhostError((err?["message"] as? String) ?? "OpenAI answered \(status).")
            }
        }
        return data
    }
}

/// The OpenAI key lives in the iPhone Keychain (this device only).
enum Keychain {
    private static func query(_ name: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.taky.ghostos", kSecAttrAccount as String: name]
    }

    static func get(_ name: String) -> String? {
        var q = query(name)
        q[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func set(_ name: String, _ value: String) {
        SecItemDelete(query(name) as CFDictionary)
        guard !value.isEmpty else { return }
        var q = query(name)
        q[kSecValueData as String] = Data(value.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }
}
