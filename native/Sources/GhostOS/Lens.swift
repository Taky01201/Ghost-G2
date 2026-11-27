// What Ghost OS shows on the lens, and how the touchpad (and later the R1 ring) moves through it.
//
// Two main screens, like pages:  WELCOME (time, date, weather)  ⇅  APPS (the menu).
//   Welcome: swipe down → Apps, tap → AI conversations, swipe up → the glasses' own latest-notifications list.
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
        // Every second: the welcome screen shows seconds (only that small text box is resent).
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
        case (.welcome, "swipe_up"):
            // The glasses' own list of the latest notifications (Ghost can't read them itself).
            glasses.sdk.showNotificationsPanel()
            glasses.note("lens: opened the glasses' notifications list")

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
        if screen == .welcome {
            render()   // diff: only "secs" changes, plus the clock picture once a minute
        } else if Self.clock() != shownMinute {
            render()   // headers show HH:mm
        }
    }

    private func render() {
        guard active else { return }
        guard let frame = sender.diff(elements(for: screen)) else { return }
        glasses.sdk.displayScene(appId: "ghost", elements: frame.elements, removed: frame.removed, replay: frame.replay)
    }

    // ONE FIXED LAYOUT for every screen (576 x 288). Switching screens only changes contents (text, pictures),
    // never which boxes exist or where: adding/removing/moving a box makes the SDK rebuild the whole G2 page,
    // which plays the firmware's load animation and fires system_exit (the blinking, 2026-11-27).
    // Unused boxes get empty text (invisible) / a black picture. Borders can't be switched per screen either
    // (a restyle is a rebuild), so only the outer frame has one.
    // G2 budget: 6 text boxes + 4 pictures, all used:
    //   main   full screen, rounded frame; the body text of every screen except Welcome
    //   head   top left        foot  bottom line        secs  seconds beside the clock
    //   wtext  weather text    notif notifications text
    //   clock  big clock + date   wicon weather icon   bell  🔔   batt  battery icon + %
    private struct Slots {
        var main = "", head = "", foot = "", secs = "", wtext = "", notif = ""
        var clock: (key: String, png: String)? = nil
        var wicon: (key: String, png: String)? = nil
        var bell = false
    }

    private func elements(for screen: Screen) -> [LensElement] {
        let clock = Self.clock()
        shownMinute = clock
        var s = Slots()
        // Body text sits inside the frame, under the head line.
        func body(_ lines: [String]) -> String { "\n" + lines.joined(separator: "\n") }

        switch screen {
        case .welcome:
            let date = Self.date()
            s.head = "AI  ◀ TAP"
            s.clock = (clock + date, LensArt.clock(clock, date: date, w: 200, h: 100))
            s.secs = Self.seconds()
            if let w = weather {
                s.wicon = (w.symbol, LensArt.symbol(w.symbol, w: 84, h: 70))
                s.wtext = "\(w.temperature)°C\n\(w.summary.uppercased())\n\(w.low)° / \(w.high)°"
            } else {
                s.wtext = "weather\nloading..."
            }
            s.bell = true
            s.notif = "NOTIFICATIONS\nswipe up: latest"
            s.foot = "▼ APPS                              GHOST \(ghostVersion)"
        case .apps:
            s.head = "APPS   \(clock)"
            s.main = body(items.enumerated().map { i, item in (i == cursor ? "▶ " : "    ") + item.title().uppercased() })
        case .aiChats:
            s.head = "AI CONVERSATIONS   \(clock)"
            s.main = body(["", "No conversations yet.", "", "Hold anywhere to talk to the AI", "(the AI comes soon).", "", "TAP: BACK"])
        case .glassesInfo:
            let i = glasses.info
            s.head = "GLASSES   \(clock)"
            s.main = body([
                "> BATTERY   " + (i.battery.map { "\($0)%" } ?? "?") + (i.charging ? "  (CHARGING)" : ""),
                "> NAME      " + (i.name ?? "?"),
                "> FIRMWARE  " + (i.firmware ?? "?"),
                "",
                "TAP: REFRESH   DOUBLE TAP: BACK",
            ])
        case let .message(title, text):
            s.head = "\(title)   \(clock)"
            s.main = body(["> " + text, "", "TAP: BACK"])
        case .ai:
            s.head = "AI   \(clock)"
            s.main = body(["> LISTENING_", "", "(the AI comes soon)", "", "RELEASE OR TAP: BACK"])
        }

        let blankClock = ("blank", LensArt.blank(w: 200, h: 100))
        let blankIcon = ("blank", LensArt.blank(w: 84, h: 70))
        let level = glasses.info.battery
        let charging = glasses.info.charging
        return [
            .text("main", 0, 0, 576, 288, s.main).withBorder(2, radius: 12),
            .text("head", 16, 4, 380, 40, s.head),
            .text("secs", 222, 84, 64, 40, s.secs),
            .text("wtext", 392, 48, 174, 96, s.wtext),
            .text("notif", 344, 152, 222, 80, s.notif),
            .text("foot", 16, 240, 544, 40, s.foot),
            .image("clock", 20, 48, 200, 100, key: (s.clock ?? blankClock).0, png: (s.clock ?? blankClock).1),
            .image("wicon", 300, 50, 84, 70, key: (s.wicon ?? blankIcon).0, png: (s.wicon ?? blankIcon).1),
            .image("bell", 304, 156, 32, 32, key: s.bell ? "bell" : "blank",
                   png: s.bell ? LensArt.symbol("bell.fill", w: 32, h: 32) : LensArt.blank(w: 32, h: 32)),
            .image("batt", 464, 8, 104, 30, key: "\(level ?? -1)|\(charging)",
                   png: LensArt.battery(level: level, charging: charging, w: 104, h: 30)),
        ]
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
