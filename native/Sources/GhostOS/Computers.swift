// Your computers running Ghost PC (pc/GhostPC), reached over Tailscale. Ghost OS asks each one "hello" every
// few seconds, so the glasses can show which are connected and what each offers (TradingBuddy, Files, Claude...).
// Pairing: type the computer's Tailscale address and the 6-digit code from its Ghost PC window, once.
// The token it gives back is kept in the iPhone Keychain.
import Foundation
import UIKit

struct Computer: Codable, Identifiable, Equatable {
    var id: String
    /// Name shown on the glasses (Ghost PC sends it; editable there).
    var name: String
    /// Tailscale address or name, e.g. 100.101.102.103 or "boss".
    var address: String
    var port: Int = 7777
}

struct PcModule: Codable, Equatable {
    var id: String
    var title: String
    var status: String
}

@MainActor
final class Computers: ObservableObject {
    @Published private(set) var list: [Computer] = []
    /// Live state per computer id.
    @Published private(set) var online: [String: Bool] = [:]
    @Published private(set) var modules: [String: [PcModule]] = [:]
    @Published private(set) var lastError: [String: String] = [:]
    var onChange: () -> Void = {}

    private static let file = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("computers.json")
    private var poller: Task<Void, Never>?

    init() {
        if let data = try? Data(contentsOf: Self.file), let l = try? JSONDecoder().decode([Computer].self, from: data) { list = l }
        poller = Task { [weak self] in
            while !Task.isCancelled {
                await self?.pollAll()
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(list) { try? data.write(to: Self.file, options: .atomic) }
    }

    private func url(_ c: Computer, _ path: String) -> URL? {
        URL(string: "http://\(c.address):\(c.port)/\(path)")
    }

    /// Pair with a computer: its address + the code shown in Ghost PC. Throws a readable error.
    func pair(address: String, code: String) async throws {
        let addr = address.trimmingCharacters(in: .whitespaces)
        var c = Computer(id: UUID().uuidString, name: addr, address: addr)
        guard let u = url(c, "pair") else { throw GhostError("That address doesn't look right.") }
        var req = URLRequest(url: u, timeoutInterval: 8)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["code": code.trimmingCharacters(in: .whitespaces),
                                                                    "device": UIDevice.current.name])
        let data: Data, resp: URLResponse
        do { (data, resp) = try await URLSession.shared.data(for: req) } catch {
            throw GhostError("Can't reach \(addr). Is Ghost PC open there, and Tailscale on (on both)?")
        }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard (resp as? HTTPURLResponse)?.statusCode == 200, let token = json?["token"] as? String else {
            throw GhostError((json?["error"] as? String) ?? "Ghost PC refused the pairing.")
        }
        c.name = (json?["name"] as? String) ?? addr
        list.removeAll { $0.address == addr }
        list.append(c)
        Keychain.set("pc-" + c.id, token)
        save()
        await poll(c)
    }

    func remove(_ id: String) {
        list.removeAll { $0.id == id }
        Keychain.set("pc-" + id, "")
        online[id] = nil
        modules[id] = nil
        save()
        onChange()
    }

    func computer(_ id: String) -> Computer? { list.first { $0.id == id } }

    private func pollAll() async {
        for c in list { await poll(c) }
    }

    private func poll(_ c: Computer) async {
        let wasOnline = online[c.id] ?? false
        let oldModules = modules[c.id]
        guard let u = url(c, "hello") else { return }
        var req = URLRequest(url: u, timeoutInterval: 4)
        req.setValue("Bearer " + (Keychain.get("pc-" + c.id) ?? ""), forHTTPHeaderField: "Authorization")
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
                online[c.id] = false
                lastError[c.id] = (json?["error"] as? String) ?? "Ghost PC answered \((resp as? HTTPURLResponse)?.statusCode ?? 0)."
                if wasOnline { onChange() }
                return
            }
            online[c.id] = true
            lastError[c.id] = nil
            if let name = json?["name"] as? String, name != c.name, let i = list.firstIndex(where: { $0.id == c.id }) {
                list[i].name = name
                save()
            }
            let mods = (json?["modules"] as? [[String: Any]] ?? []).map {
                PcModule(id: $0["id"] as? String ?? "", title: $0["title"] as? String ?? "", status: $0["status"] as? String ?? "")
            }
            modules[c.id] = mods
            if !wasOnline || oldModules != mods { onChange() }
        } catch {
            online[c.id] = false
            lastError[c.id] = "Not reachable: Ghost PC closed, PC asleep, or Tailscale off."
            if wasOnline { onChange() }
        }
    }
}
