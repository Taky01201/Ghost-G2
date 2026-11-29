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

/// What Ghost PC's TradingBuddy module sends (GET /trading), see pc/GhostPC/TradingModule.cs.
struct TradingSnapshot: Decodable, Equatable {
    struct Account: Decodable, Equatable {
        var name: String
        var today: Double
        var trades: Int
        var wins: Int
        var losses: Int
        var unrealized: Double
        var locked: String?
        /// TradingBuddy's eval panel numbers (Ghost PC EvalModule), when the account has funded settings.
        var eval: Eval?
    }
    struct OpenTrade: Decodable, Equatable {
        var account: String?
        var instrument: String?
        var direction: String?
        var qty: Int
        var avgEntry: Double
        var last: Double
        var net: Double
        var r: Double
        var stop: Double?
        var target: Double?
    }
    struct Condition: Decodable, Equatable {
        var key: String
        var label: String
        var value: String
        var verdict: String
        var fresh: Bool
    }
    /// The journal's Market Conditions card (newest line of market-diary/cards/<today>.jsonl).
    struct Card: Decodable, Equatable {
        var local: String?
        var bias: String?
        var net: Int?
        var regime: String?
        var htf: String?
        var htfRegime: String?
        var atr: Double?
        var speed: String?
        var news: String?
        var newsEvent: String?
        var newsMinutes: Int?
        var vol: String?
        var vix: Double?
        var dayStart: String?
        var fit: String?
        var ageSeconds: Int?

        private enum K: String, CodingKey {
            case local, bias, net, regime, htf, htfRegime, atr, speed, news, newsEvent, newsMinutes, vol, vix, dayStart, fit, ageSeconds
        }

        /// Tolerant: a field with an unexpected type is just left out (never breaks the whole update).
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: K.self)
            func str(_ k: K) -> String? { (try? c.decodeIfPresent(String.self, forKey: k)) ?? nil }
            func dbl(_ k: K) -> Double? { (try? c.decodeIfPresent(Double.self, forKey: k)) ?? nil }
            func int(_ k: K) -> Int? { dbl(k).map { Int($0.rounded()) } }
            local = str(.local); bias = str(.bias); net = int(.net); regime = str(.regime); htf = str(.htf)
            htfRegime = str(.htfRegime); atr = dbl(.atr); speed = str(.speed); news = str(.news)
            newsEvent = str(.newsEvent); newsMinutes = int(.newsMinutes); vol = str(.vol); vix = dbl(.vix)
            dayStart = str(.dayStart); fit = str(.fit); ageSeconds = int(.ageSeconds)
        }
    }
    var ninjaTrader: String
    var updated: String?
    var accounts: [Account]
    var open: [OpenTrade]
    var conditions: [Condition]
    var card: Card?
    /// TradingBuddy's news panel for today (High + Medium of every currency, bank holidays).
    var news: [NewsItem]?

    struct Eval: Decodable, Equatable {
        var phase: String
        var type: String
        var balance: Double
        var profit: Double
        var today: Double
        var target: Double?
        var toPass: Double?
        var drawdownLeft: Double?
        var dailyLeft: Double?
        var bestDay: Double
        var consistencyLimit: Double?
        var consistencyWarning: Bool
        var passed: Bool
        var blown: Bool
    }

    struct NewsItem: Decodable, Equatable {
        var time: String
        var impact: String
        var country: String
        var title: String
        var past: Bool
    }
}

struct ClaudeSession: Decodable, Equatable {
    var id: String
    var title: String
    var project: String?
    var updated: String?
    var busy: Bool
    var count: Int
}

struct FolderItem: Decodable, Equatable {
    var name: String
    var path: String
}

struct ClaudeMsg: Decodable, Equatable {
    var role: String   // user | assistant | tool
    var text: String
}

@MainActor
final class Computers: ObservableObject {
    @Published private(set) var list: [Computer] = []
    /// Live state per computer id.
    @Published private(set) var online: [String: Bool] = [:]
    @Published private(set) var modules: [String: [PcModule]] = [:]
    @Published private(set) var lastError: [String: String] = [:]
    var onChange: () -> Void = {}
    /// PC sync (0.30.0, PcSync.swift): runs one command from a PC (nil = done, else the error); a PC wants our state.
    var runCommand: (([String: Any]) async -> String?)?
    var wantsState: () -> Void = {}
    private var commandsBusy: Set<String> = []
    /// Live trading data of the computer whose TradingBuddy screen is open (refreshed every second).
    @Published private(set) var trading: TradingSnapshot?
    @Published private(set) var tradingError: String?
    private var tradingTask: Task<Void, Never>?
    private var tradingFor: String?

    /// Claude (Ghost PC's Claude module): the session list of one computer, or one conversation, while open on the lens.
    @Published private(set) var claudeSessions: [ClaudeSession] = []
    @Published private(set) var claudeMessages: [ClaudeMsg] = []
    @Published private(set) var claudeBusy = false
    @Published private(set) var claudeRunning = false
    @Published var claudeError: String?
    private var claudeTask: Task<Void, Never>?
    private var claudeFor: String?
    /// Folders of a computer (path → its subfolders; "" = the drives), for "new conversation".
    @Published private(set) var folders: [String: [FolderItem]] = [:]
    @Published private(set) var folderError: [String: String] = [:]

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

    /// Watch Claude on a computer: the session list (session nil) or one conversation. nil pc = stop.
    func watchClaude(pc: String?, session: String?) {
        let key = pc.map { $0 + "|" + (session ?? "") }
        guard key != claudeFor else { return }
        claudeFor = key
        claudeTask?.cancel()
        claudeMessages = []
        claudeError = nil
        claudeBusy = false
        claudeRunning = false
        guard let pc else { return }
        claudeTask = Task { [weak self] in
            while !Task.isCancelled {
                if let session { await self?.pollClaude(pc, session) } else { await self?.pollSessions(pc) }
                try? await Task.sleep(nanoseconds: session == nil ? 3_000_000_000 : 1_000_000_000)
            }
        }
    }

    // MARK: lens preview for Ghost PC (POST /lens). At most 2 frames a second; a picture is only sent again when it
    // changed (or every 30 s, so a PC that came online later gets them too).
    private var lensPending: [LensElement]?
    private var lensSending = false
    private var lensSentKeys: [String: String] = [:]
    private var lensFullAt = Date.distantPast

    func sendLens(_ els: [LensElement]) {
        lensPending = els
        guard !lensSending else { return }
        lensSending = true
        Task { [weak self] in
            while let self, let els = self.lensPending {
                self.lensPending = nil
                await self.postLens(els)
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            self?.lensSending = false
        }
    }

    private func postLens(_ els: [LensElement]) async {
        let targets = list.filter { online[$0.id] == true }
        guard !targets.isEmpty else { return }
        let full = Date().timeIntervalSince(lensFullAt) > 30
        if full { lensFullAt = Date() }
        let items: [[String: Any]] = els.map { el in
            var d: [String: Any] = ["id": el.id, "type": el.kind.rawValue, "x": el.x, "y": el.y, "w": el.w, "h": el.h,
                                    "border": el.border, "radius": el.radius, "text": el.text ?? ""]
            if el.kind == .image, let key = el.imageKey {
                d["key"] = key
                if full || lensSentKeys[el.id] != key, let png = el.data { d["png"] = png; lensSentKeys[el.id] = key }
            }
            return d
        }
        guard let body = try? JSONSerialization.data(withJSONObject: ["elements": items]) else { return }
        for c in targets {
            guard let u = url(c, "lens") else { continue }
            var req = URLRequest(url: u, timeoutInterval: 4)
            req.httpMethod = "POST"
            req.setValue("Bearer " + (Keychain.get("pc-" + c.id) ?? ""), forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = body
            _ = try? await URLSession.shared.data(for: req)
        }
    }

    /// One-off reads for the boss AI's context (no watching).
    func fetchSessions(pc: String) async -> [ClaudeSession] {
        guard let c = computer(pc), let json = await get(c, "claude/sessions"), let raw = json["sessions"],
              let data = try? JSONSerialization.data(withJSONObject: raw) else { return [] }
        return (try? JSONDecoder().decode([ClaudeSession].self, from: data)) ?? []
    }

    func fetchTrading(pc: String) async -> TradingSnapshot? {
        guard let c = computer(pc), let json = await get(c, "trading"),
              let data = try? JSONSerialization.data(withJSONObject: json) else { return nil }
        return try? JSONDecoder().decode(TradingSnapshot.self, from: data)
    }

    private func get(_ c: Computer, _ path: String) async -> [String: Any]? {
        guard let u = url(c, path) else { return nil }
        var req = URLRequest(url: u, timeoutInterval: 6)
        req.setValue("Bearer " + (Keychain.get("pc-" + c.id) ?? ""), forHTTPHeaderField: "Authorization")
        guard let (data, _) = try? await URLSession.shared.data(for: req) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private func pollSessions(_ pc: String) async {
        guard let c = computer(pc), let json = await get(c, "claude/sessions"),
              let raw = json["sessions"], let data = try? JSONSerialization.data(withJSONObject: raw),
              let list = try? JSONDecoder().decode([ClaudeSession].self, from: data) else { return }
        if list != claudeSessions { claudeSessions = list; onChange() }
    }

    private func pollClaude(_ pc: String, _ session: String) async {
        let key = pc + "|" + session
        guard let c = computer(pc),
              let json = await get(c, "claude/messages?id=\(session)&since=\(claudeMessages.count)"),
              claudeFor == key else { return }
        let count = json["count"] as? Int ?? 0
        var changed = false
        if count < claudeMessages.count { claudeMessages = []; changed = true }   // the file was replaced
        if let raw = json["messages"], let data = try? JSONSerialization.data(withJSONObject: raw),
           let more = try? JSONDecoder().decode([ClaudeMsg].self, from: data), !more.isEmpty {
            claudeMessages += more
            changed = true
        }
        let busy = json["busy"] as? Bool ?? false
        let running = json["running"] as? Bool ?? false
        let error = json["error"] as? String
        if busy != claudeBusy || running != claudeRunning || (error != nil && error != claudeError) {
            claudeBusy = busy
            claudeRunning = running
            if let error { claudeError = error }
            changed = true
        }
        if changed { onChange() }
    }

    func loadFolder(pc: String, path: String) async {
        guard let c = computer(pc) else { return }
        let q = path.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&+=")))
        guard let json = await get(c, "files/list?path=" + (q ?? "")) else {
            folderError[path] = "\(c.name) not reachable."
            onChange()
            return
        }
        if let e = json["error"] as? String { folderError[path] = e; onChange(); return }
        if let raw = json["folders"], let data = try? JSONSerialization.data(withJSONObject: raw),
           let list = try? JSONDecoder().decode([FolderItem].self, from: data) {
            folders[path] = list
            folderError[path] = nil
            onChange()
        }
    }

    /// Start a new Claude conversation in a folder. Returns (id, folder name, trusted) or an error text.
    func newClaude(pc: String, cwd: String) async -> Result<(id: String, folder: String, trusted: Bool), GhostError> {
        guard let c = computer(pc), let u = url(c, "claude/new") else { return .failure(GhostError("Computer not found.")) }
        var req = URLRequest(url: u, timeoutInterval: 10)
        req.httpMethod = "POST"
        req.setValue("Bearer " + (Keychain.get("pc-" + c.id) ?? ""), forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["cwd": cwd])
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return .failure(GhostError("\(c.name) not reachable."))
        }
        if let e = json["error"] as? String { return .failure(GhostError(e)) }
        guard let id = json["id"] as? String else { return .failure(GhostError("Ghost PC didn't start it.")) }
        return .success((id, json["folder"] as? String ?? "Claude", json["trusted"] as? Bool ?? false))
    }

    /// Send a prompt into a Claude conversation on that computer. Returns an error text, or nil.
    func sendClaude(pc: String, session: String, text: String) async -> String? {
        guard let c = computer(pc), let u = url(c, "claude/send") else { return "Computer not found." }
        var req = URLRequest(url: u, timeoutInterval: 10)
        req.httpMethod = "POST"
        req.setValue("Bearer " + (Keychain.get("pc-" + c.id) ?? ""), forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["id": session, "text": text])
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            if (resp as? HTTPURLResponse)?.statusCode == 200 { claudeError = nil; claudeRunning = true; onChange(); return nil }
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            return json?["error"] as? String ?? "Ghost PC refused it."
        } catch {
            return "\(c.name) not reachable."
        }
    }

    /// Poll a computer's TradingBuddy module every second while its screen is open on the lens (nil = stop).
    func watchTrading(_ id: String?) {
        guard id != tradingFor else { return }
        tradingFor = id
        tradingTask?.cancel()
        trading = nil
        tradingError = nil
        guard let id else { return }
        tradingTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.pollTrading(id)
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    private func pollTrading(_ id: String) async {
        guard let c = computer(id), let u = url(c, "trading") else { return }
        var req = URLRequest(url: u, timeoutInterval: 4)
        req.setValue("Bearer " + (Keychain.get("pc-" + c.id) ?? ""), forHTTPHeaderField: "Authorization")
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard tradingFor == id else { return }
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
                tradingError = "Ghost PC answered \((resp as? HTTPURLResponse)?.statusCode ?? 0)."
                onChange()
                return
            }
            let snap = try JSONDecoder().decode(TradingSnapshot.self, from: data)
            let changed = snap != trading || tradingError != nil
            trading = snap
            tradingError = nil
            if changed { onChange() }
        } catch {
            guard tradingFor == id else { return }
            let wasOk = tradingError == nil
            tradingError = "\(c.name) not reachable."
            if wasOk { onChange() }
        }
    }

    // MARK: PC sync (Documents / ChatGPT / To-do from Ghost PC)

    /// Send our documents / chats / to-dos to every online Ghost PC (older Ghost PCs answer 404: ignored).
    func pushState(_ body: Data) {
        for c in list where online[c.id] == true {
            guard let u = url(c, "sync/state") else { continue }
            var req = URLRequest(url: u, timeoutInterval: 10)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("Bearer " + (Keychain.get("pc-" + c.id) ?? ""), forHTTPHeaderField: "Authorization")
            req.httpBody = body
            Task { _ = try? await URLSession.shared.data(for: req) }
        }
    }

    private func fetchCommands(_ c: Computer) async {
        guard !commandsBusy.contains(c.id), let run = runCommand, let u = url(c, "sync/commands") else { return }
        commandsBusy.insert(c.id)
        defer { commandsBusy.remove(c.id) }
        var req = URLRequest(url: u, timeoutInterval: 30)
        req.setValue("Bearer " + (Keychain.get("pc-" + c.id) ?? ""), forHTTPHeaderField: "Authorization")
        guard let (data, resp) = try? await URLSession.shared.data(for: req), (resp as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let cmds = json["commands"] as? [[String: Any]], !cmds.isEmpty else { return }
        var ids: [String] = []
        var errors: [String: String] = [:]
        for cmd in cmds {
            guard let id = cmd["id"] as? String else { continue }
            if let e = await run(cmd) { errors[id] = e }
            ids.append(id)
        }
        guard let du = url(c, "sync/done"),
              let body = try? JSONSerialization.data(withJSONObject: ["ids": ids, "errors": errors]) else { return }
        var done = URLRequest(url: du, timeoutInterval: 10)
        done.httpMethod = "POST"
        done.setValue("application/json", forHTTPHeaderField: "Content-Type")
        done.setValue("Bearer " + (Keychain.get("pc-" + c.id) ?? ""), forHTTPHeaderField: "Authorization")
        done.httpBody = body
        _ = try? await URLSession.shared.data(for: done)
    }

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
            if !wasOnline || json?["needState"] as? Bool == true { wantsState() }
            if let n = json?["pending"] as? Int, n > 0 { await fetchCommands(c) }
        } catch {
            online[c.id] = false
            lastError[c.id] = "Not reachable: Ghost PC closed, PC asleep, or Tailscale off."
            if wasOnline { onChange() }
        }
    }
}
