// Documents, ChatGPT and To-do from Ghost PC (0.30.0, Taki: "can't you make it that I can do the same from PC?").
// The phone stays the owner (and the only place with the OpenAI key):
//  - it sends every online Ghost PC a copy of its documents (names), chats and to-dos when something changes
//    (POST /sync/state; debounced 1.5 s; also when a PC comes online or asks with needState);
//  - what was done on the PC arrives as commands (/hello says pending > 0 → GET /sync/commands), the phone runs them
//    (add/remove a document, send a ChatGPT message with files, to-do add/toggle/remove/clear) → POST /sync/done.
import Foundation

extension Glasses {
    /// Something changed: send the new state to the PCs a moment later (many changes in a row = one send).
    func scheduleSync() {
        syncTask?.cancel()
        syncTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            self?.pushSync()
        }
    }

    func pushSync() {
        let iso = ISO8601DateFormatter()
        let docs: [[String: Any]] = library.docs.map {
            ["id": $0.id, "name": $0.name, "chars": $0.chars, "added": iso.string(from: $0.added)]
        }
        let convos: [[String: Any]] = library.convos.prefix(40).map { c in
            [
                "id": c.id, "title": c.title, "updated": iso.string(from: c.updated), "pending": c.pending, "error": c.error,
                "turns": c.turns.suffix(60).map { t in
                    ["role": t.role, "content": t.content, "files": (t.files ?? []).map(\.name), "images": t.images.count] as [String: Any]
                },
            ]
        }
        let todoList: [[String: Any]] = todos.sorted.map { ["id": $0.id, "text": $0.text, "done": $0.done] }
        guard let body = try? JSONSerialization.data(withJSONObject: ["docs": docs, "convos": convos, "todos": todoList]) else { return }
        computers.pushState(body)
    }

    /// One command from a PC. Returns an error text, or nil when it worked.
    func runPcCommand(_ cmd: [String: Any]) async -> String? {
        let type = cmd["type"] as? String ?? ""
        note("pc command: " + type)
        switch type {
        case "doc.add":
            guard let url = Self.tempFile(cmd) else { return "no file data" }
            defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
            return library.importFiles([url]).first
        case "doc.remove":
            guard let id = cmd["docId"] as? String else { return "no document id" }
            library.removeDoc(id)
        case "chat.send":
            var files: [ChatFile] = []
            for f in cmd["files"] as? [[String: Any]] ?? [] {
                guard let url = Self.tempFile(f) else { return "a file couldn't be read" }
                defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
                do { files.append(try ChatFile.read(url)) } catch { return "\(url.lastPathComponent): \(error.localizedDescription)" }
            }
            if library.apiKey.isEmpty { return "no OpenAI key on the iPhone (ChatGPT settings)" }
            library.send(cmd["text"] as? String ?? "", photos: [], files: files, in: cmd["convo"] as? String)
        case "chat.remove":
            guard let id = cmd["convoId"] as? String else { return "no chat id" }
            library.removeConvo(id)
        case "todo.add":
            todos.add(cmd["text"] as? String ?? "")
        case "todo.toggle":
            guard let id = cmd["todoId"] as? String else { return "no to-do id" }
            todos.toggle(id)
        case "todo.remove":
            guard let id = cmd["todoId"] as? String else { return "no to-do id" }
            todos.remove(id)
        case "todo.clearDone":
            todos.clearDone()
        default:
            return "this GhostProject doesn't know \"\(type)\" (update the phone app)"
        }
        return nil
    }

    /// A file sent by the PC ({name, data base64}) written to a temporary folder, so the normal readers can open it.
    private static func tempFile(_ f: [String: Any]) -> URL? {
        guard let b64 = f["data"] as? String, let data = Data(base64Encoded: b64) else { return nil }
        let name = ((f["name"] as? String) ?? "file.txt").replacingOccurrences(of: "/", with: "_")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pc-" + UUID().uuidString)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        return (try? data.write(to: url)) != nil ? url : nil
    }
}
