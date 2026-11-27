// What Ghost OS shows on the lens, and how the touchpad (and later the R1 ring) moves through it.
//
// Two main screens, like pages:  WELCOME (time, date, weather)  ⇅  APPS (the menu).
//   Welcome: swipe down → Apps, tap → AI conversations. Swipe up: nothing (0.5.0). It opened the glasses' notification
//   list, but the SDK does that through Even AI, which took over the lens. Notifications still pop up by themselves.
//   Apps: swipe = move ▶, swipe up at the top → Welcome, tap = open.
//   Inside an app: double tap = back to Apps.  On Apps: double tap = Welcome.
//   HOLD anywhere (glasses long_press, ring hold) = the AI layer on top of everything; release / tap = back.
//   The AI is meant to become the "admin" that can open apps and change settings. Now: the layer only.
//
// G2 gestures (Mentra SDK, our fork): single_tap, double_tap, swipe_up, swipe_down, long_press, long_press_release,
// plus foreground_enter / foreground_exit / system_exit when the glasses' own system takes or gives back the screen.
// R1 ring (not tested yet, no ring): "hold" among others.
// Text is kept short (few lines) so the glasses never scroll the box themselves.
import Foundation
import UIKit

@MainActor
final class Lens {
    private unowned let glasses: Glasses

    private enum Screen: Equatable {
        case welcome
        case apps
        case glassesInfo
        case message(title: String, body: String)
        case ai
        case aiChats
    }

    private struct Item {
        /// Also the id in the glasses' system menu ("ghost.<id>"); nil = only in Ghost's Apps list.
        let id: String?
        /// Name in the glasses' system menu (max 15 characters).
        let menuName: String?
        let title: () -> String
        let open: () -> Void
    }

    private var screen: Screen = .welcome
    /// Where the AI layer returns to.
    private var beforeAI: Screen = .welcome
    private var cursor = 0
    /// First app shown in the 5-line Apps list (it scrolls when there are more apps).
    private var listTop = 0
    private var active = false
    private var clockTimer: Timer?
    private var shownMinute = ""
    private var weather: WeatherNow?
    private var weatherFetched: Date?
    private let sender = SceneSender()

    init(glasses: Glasses) {
        self.glasses = glasses
    }

    private lazy var items: [Item] = [
        Item(id: "reader", menuName: "Reader", title: { "Reader  (soon)" }, open: { [unowned self] in
            show(.message(title: "READER", body: "Your documents come here next."))
        }),
        Item(id: "chatgpt", menuName: "ChatGPT", title: { "ChatGPT  (soon)" }, open: { [unowned self] in
            show(.message(title: "CHATGPT", body: "Chat with photos comes after the reader."))
        }),
        Item(id: nil, menuName: nil, title: { [unowned self] in "Notifications: \(glasses.notificationsOn ? "on" : "off")" }, open: { [unowned self] in
            glasses.notificationsOn.toggle()
            glasses.applyNotifications()
            render()
        }),
        Item(id: "glasses", menuName: "Glasses info", title: { "Glasses info" }, open: { [unowned self] in show(.glassesInfo) }),
        Item(id: nil, menuName: nil, title: { "Note on dashboard" }, open: { [unowned self] in
            glasses.setDashboardNote("Ghost OS  \(Self.clock())")
            show(.message(title: "DASHBOARD", body: "Note sent to the glasses' own dashboard\n(the time / date screen). Look there."))
        }),
    ]

    /// Entries for the glasses' own system menu (dashboard app list): Ghost first, then the apps.
    /// Sent at every connect. Package names are "ghost.<id>".
    var systemMenu: [(name: String, packageName: String)] {
        [("Ghost", "ghost.home")] + items.compactMap { item in
            guard let id = item.id, let name = item.menuName else { return nil }
            return (name, "ghost.\(id)")
        }
    }

    /// The glasses' system menu picked one of our entries.
    func openFromSystemMenu(_ packageName: String) {
        active = true
        let id = packageName.replacingOccurrences(of: "ghost.", with: "")
        if let index = items.firstIndex(where: { $0.id == id }) {
            cursor = index
            items[index].open()
        } else {
            show(.welcome)
        }
    }

    // MARK: lifecycle

    /// Something else drew on the lens (e.g. the phone's "show this text"): repaint everything next time.
    func invalidate() { sender.invalidate() }

    func start() {
        active = true
        sender.invalidate()
        screen = .welcome
        render()
        refreshWeather()
        clockTimer?.invalidate()
        // Checks every second; the lens text only changes when the minute changes.
        clockTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    func stop() {
        active = false
        clockTimer?.invalidate()
        clockTimer = nil
    }

    /// Phone button "Show Ghost on glasses".
    func goHome() {
        show(.welcome)
    }

    // MARK: input

    func handle(gesture: String) {
        guard active else { return }

        // The AI layer works the same everywhere.
        if gesture == "long_press" || gesture == "hold" {
            if screen != .ai { beforeAI = screen }
            show(.ai)
            return
        }
        if screen == .ai {
            if ["long_press_release", "single_tap", "double_tap"].contains(gesture) { show(beforeAI) }
            return
        }

        switch (screen, gesture) {
        case (.welcome, "swipe_down"):
            show(.apps)
        case (.welcome, "single_tap"):
            show(.aiChats)

        case (.aiChats, "double_tap"), (.aiChats, "single_tap"):
            show(.welcome)

        case (.apps, "swipe_down"):
            cursor = min(cursor + 1, items.count - 1)
            render()
        case (.apps, "swipe_up"):
            if cursor == 0 { show(.welcome) } else { cursor -= 1; render() }
        case (.apps, "single_tap"):
            items[cursor].open()
        case (.apps, "double_tap"):
            show(.welcome)

        case (.glassesInfo, "single_tap"):
            render()   // refresh
        case (.message, "single_tap"):
            show(.apps)
        case (_, "double_tap"):
            show(.apps)

        case (_, "foreground_enter"):
            // Our screen is back after the system took it. Don't repaint from scratch (that rebuilds the
            // page = load animation + more system_exit); one content update revives the page if needed.
            sender.nudge("head")
            render()
        case (_, "system_exit"):
            recoverAfterSystemExit()
        default:
            break
        }
    }

    // The G2 firmware sometimes closes our screen by itself (`system_exit`, no touch; Mentra's G2 driver notes it
    // "spams systemExit"). The SDK then only marks the page dead, so we draw again, which recreates it.
    // Guard: one redraw per 1.5 s, and stop after 5 exits in 30 s (then the next gesture brings Ghost back).
    private var recentExits: [Date] = []
    private var recoverTask: Task<Void, Never>?

    private func recoverAfterSystemExit() {
        let now = Date()
        recentExits = recentExits.filter { now.timeIntervalSince($0) < 30 } + [now]
        guard recentExits.count <= 5 else {
            glasses.note("lens: system_exit x\(recentExits.count) in 30 s, not redrawing")
            return
        }
        recoverTask?.cancel()
        recoverTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard let self, !Task.isCancelled, self.active else { return }
            self.glasses.note("lens: nudge after system_exit")
            self.sender.nudge("head")   // content update only; the SDK rebuilds a dead page ONCE by itself
            self.render()
        }
    }

    // MARK: data

    private func refreshWeather(force: Bool = false) {
        if !force, let t = weatherFetched, Date().timeIntervalSince(t) < 15 * 60 { return }
        weatherFetched = Date()
        Task {
            do {
                let w = try await WeatherService.fetch()
                let changed = w != weather
                weather = w
                if changed && screen == .welcome { render() }
            } catch {
                glasses.note("weather failed: \(error.localizedDescription)")
                weatherFetched = nil
            }
        }
    }

    // MARK: drawing

    private func show(_ s: Screen) {
        screen = s
        render()
    }

    private func tick() {
        guard active else { return }
        refreshWeather()
        if Self.clock() != shownMinute { render() }   // once a minute (no seconds: each clock picture takes ~1-3 s)
    }

    private func render() {
        guard active else { return }
        guard let frame = sender.diff(elements(for: screen)) else { return }
        let ids = frame.elements.compactMap { $0["id"] as? String }.joined(separator: ",")
        LogFile.append("scene \(screen): [\(ids)]" + (frame.removed.isEmpty ? "" : " removed \(frame.removed)") + (frame.replay ? " REPLAY" : ""))
        glasses.sdk.displayScene(appId: "ghost", elements: frame.elements, removed: frame.removed, replay: frame.replay)
    }

    // ONE FIXED LAYOUT (0.7.2). The G2 is only fast when existing boxes change their TEXT. Adding/removing boxes
    // (a page rebuild) redraws the whole page slowly, and a rebuild does NOT erase removed boxes (0.7.0/0.7.1: Welcome
    // stayed visible under Apps); only a full page shutdown clears, with the load animation. So the boxes never change:
    //   top strip (always there, like a phone status bar): clock picture (time + date), weather icon picture,
    //            weather text.
    //   body:    what the screen is about (Welcome: quick info; Apps: the list; ...), max 5 lines.
    //   frame:   full-screen rounded border, no text.
    // A swipe = one text update. Only the clock picture is resent, once a minute.
    // G2 picture rule found 2026-11-27: width must be a multiple of 8 (76 and 84 px wide were rejected, error 5).
    private func elements(for screen: Screen) -> [LensElement] {
        let clock = Self.clock()
        shownMinute = clock
        let g2 = glasses.info.battery.map { "\($0)%" + (glasses.info.charging ? "+" : "") } ?? "?"

        let body: [String]
        switch screen {
        case .welcome:
            body = [
                "GLASSES \(g2)        PHONE \(Self.phoneBattery())",
                "NOTIFICATIONS " + (glasses.notificationsOn ? "ON" : "OFF"),
                "",
                "TAP: AI      ▼ APPS               GHOST \(ghostVersion)",
            ]
        case .apps:
            // 5 lines visible; with more apps the list scrolls with the ▶ (▲ / ▼ mark more above / below).
            let visible = 5
            if cursor < listTop { listTop = cursor }
            if cursor >= listTop + visible { listTop = cursor - visible + 1 }
            listTop = max(0, min(listTop, max(0, items.count - visible)))
            body = items.indices.dropFirst(listTop).prefix(visible).map { i in
                var line = (i == cursor ? "▶ " : "    ") + items[i].title().uppercased()
                if i == listTop && listTop > 0 { line += "   ▲" }
                if i == listTop + visible - 1 && i < items.count - 1 { line += "   ▼" }
                return line
            }
        case .aiChats:
            body = ["AI CONVERSATIONS", "No conversations yet.", "Hold anywhere to talk to the AI (soon).", "", "TAP: BACK"]
        case .glassesInfo:
            let i = glasses.info
            body = [
                "BATTERY   " + (i.battery.map { "\($0)%" } ?? "?") + (i.charging ? "  (CHARGING)" : ""),
                "NAME      " + (i.name ?? "?"),
                "FIRMWARE  " + (i.firmware ?? "?"),
                "",
                "TAP: REFRESH   DOUBLE TAP: BACK",
            ]
        case let .message(title, text):
            body = [title, text, "", "TAP: BACK"]
        case .ai:
            body = ["AI  > LISTENING_", "(the AI comes soon)", "", "RELEASE OR TAP: BACK"]
        }

        let date = Self.date()
        var weatherLines = ["WEATHER", "LOADING..."]
        var icon = (key: "blank", png: LensArt.blank(w: 72, h: 64))
        if let w = weather {
            icon = (w.symbol, LensArt.symbol(w.symbol, w: 72, h: 64))
            weatherLines = ["\(w.temperature)°C  \(w.summary.uppercased())", "\(w.low)° / \(w.high)°"]
            var extra: [String] = []
            if let r = w.rainChance { extra.append("RAIN \(r)%") }
            if let s = w.sunset { extra.append("SUNSET \(s)") }
            if !extra.isEmpty { weatherLines.append(extra.joined(separator: "  ")) }
        }
        return [
            LensElement.text("main", 0, 0, 576, 288, " ").withBorder(2, radius: 12),
            .image("clock", 16, 12, 200, 100, key: clock + date, png: LensArt.clock(clock, date: date, w: 200, h: 100)),
            .image("wicon", 228, 24, 72, 64, key: icon.key, png: icon.png),
            .text("wtext", 308, 12, 258, 104, weatherLines.joined(separator: "\n")),
            .text("body", 16, 124, 544, 156, body.joined(separator: "\n")),
        ]
    }

    /// The iPhone's own battery, e.g. "80%" ("80%+" while charging).
    static func phoneBattery() -> String {
        let d = UIDevice.current
        d.isBatteryMonitoringEnabled = true
        guard d.batteryLevel >= 0 else { return "?" }
        let charging = d.batteryState == .charging || d.batteryState == .full
        return "\(Int((d.batteryLevel * 100).rounded()))%" + (charging ? "+" : "")
    }

    static func clock() -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: Date())
    }

    static func seconds() -> String {
        let f = DateFormatter()
        f.dateFormat = "ss"
        return f.string(from: Date())
    }

    static func date() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.dateFormat = "EEE d MMM"
        return f.string(from: Date()).uppercased()
    }
}
