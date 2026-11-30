// What Ghost OS shows on the lens, and how the touchpad (and later the R1 ring) moves through it.
//
// Screens:  WELCOME → APPS (Documents, ChatGPT, Settings) → a document / a chat / settings.
// Gestures (G2, Mentra SDK + our fork): swipe_down = next / down, swipe_up = previous / up, single_tap = open /
// select (nothing in a document, 0.31.1), double_tap = back, long_press = the reading menu (">>" markers; chat: newest).
//
// TWO LAYOUTS (0.9.0). The G2 is only fast when existing text boxes change their TEXT; a page rebuild doesn't
// erase removed boxes, and only a full page reset (SDK fork ghost.10, a short blink) really clears the lens.
//   HOME: status strip (clock picture + date, weather icon picture, weather text) + a 5-line body.
//         Welcome, Apps, Settings, Glasses info, the Documents and ChatGPT lists. Moving here = text updates only.
//   FULL: head line + 8-line text, for reading a document or a chat. Opening / closing one = one page reset.
//         In SCROLL mode the text box itself takes the touches, so the glasses scroll it smoothly by themselves
//         and only tell Ghost when you swipe past an end (then the next part is loaded).
// G2 picture rule: width must be a multiple of 8 (76 / 84 px were rejected, error 5).
import Foundation
import UIKit

@MainActor
final class Lens {
    private unowned let glasses: Glasses
    private var library: Library { glasses.library }

    enum Screen: Equatable {
        case welcome, apps, settings, glassesInfo, docs, chats, pcs
        case reader(String), convo(String), pc(String), trading(String)
        /// Claude on a computer: its conversations (pc), one conversation (pc, session).
        case claudes(String), claude(String, String)
        /// New conversation: browse a computer's folders (pc, path; "" = the drives), then start Claude in one.
        case folders(String, String), claudeStart(String, String)
        /// To-do list; Route: start (recent + new), search results, how to go, BKK trip options, the running route.
        case todo, route, routeResults, routeMode, transitOptions, nav
        /// Timer and alarms (Timers.swift).
        case timer, alarms

        var key: String {
            switch self {
            case .welcome: "welcome"
            case .apps: "apps"
            case .settings: "settings"
            case .glassesInfo: "glasses"
            case .docs: "docs"
            case .chats: "chats"
            case .pcs: "pcs"
            case .todo: "todo"
            case .timer: "timer"
            case .alarms: "alarms"
            case .route: "route"
            case .routeResults: "routeResults"
            case .routeMode: "routeMode"
            case .transitOptions: "transitOptions"
            case .nav: "nav"
            case let .pc(id): "pc:" + id
            case let .trading(id): "trading:" + id
            case let .claudes(id): "claudes:" + id
            case let .claude(pc, s): "claude:" + pc + ":" + s
            case let .folders(pc, p): "folders:" + pc + ":" + p
            case let .claudeStart(pc, p): "start:" + pc + ":" + p
            case let .reader(id): "reader:" + id
            case let .convo(id): "convo:" + id
            }
        }
        var isFull: Bool {
            switch self { case .reader, .convo, .trading, .claude, .folders, .claudeStart: true; default: false }
        }
    }

    /// home = status strip + 5-line body; full = head + 8-line text (reading); split = head + two columns (trading).
    /// picture = a document page drawn as a picture (text sizes other than Normal): head line + one 400x200 picture
    /// (the driver tiles it into 4 x 200x100, the G2's limit).
    /// reading = documents in the glasses' font: ONE text box over the whole lens (no title, no time; Taki: "fill it
    /// fully"), 10 lines of 556 px. The chapters menu / Ghost panel draw into the same box (no page switch).
    /// nav = the running route: head + steps (left) + minimap picture and totals (right).
    private enum Layout { case home, full, split, picture, reading, off, nav }

    // MARK: auto display off (Settings): blank lens after N s without a touch; the next touch only wakes it.
    private var asleep = false
    private var lastTouch = Date()
    private static let displayOffChoices = [0, 10, 30, 60, 300]
    private static func displayOffLabel(_ s: Int) -> String { s == 0 ? "OFF" : s < 60 ? "\(s) S" : "\(s / 60) MIN" }
    private static let readLines = 10
    private static let readWrapW = 556

    // Document text sizes (Taki, 2026-11-27: only documents, set in the chapters menu). Normal = the glasses' own font.
    private static let textSizes: [(id: String, label: String, px: CGFloat)] = [
        ("normal", "Normal", 0), ("big", "Big", 22), ("medium", "Medium", 19), ("small", "Small", 16),
        ("tiny", "Tiny", 14), ("micro", "Micro", 12), ("nano", "Nano", 10),
    ]
    private static let picX = 88, picY = 44, picW = 400, picH = 200
    private var picturePx: CGFloat? {
        // 0.31.1 (Taki: "there are still pages even if I'm in scroll mode"): the glasses can only scroll their own font,
        // so Scroll always reads in Normal; the chosen picture size stays for Pages.
        if glasses.readMode == "scroll" { return nil }
        let px = Self.textSizes.first { $0.id == glasses.docTextSize }?.px ?? 0
        return px > 0 ? px : nil
    }

    /// Greedy word wrap measured with the picture font.
    private static func pictureWrap(_ text: String, px: CGFloat, maxW: CGFloat) -> [String] {
        let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: px)]
        func w(_ s: String) -> CGFloat { (s as NSString).size(withAttributes: attrs).width }
        var out: [String] = []
        for para in text.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n") {
            if para.trimmingCharacters(in: .whitespaces).isEmpty { out.append(""); continue }
            var line = ""
            for raw in para.split(separator: " ") {
                var word = String(raw)
                while w(word) > maxW, word.count > 1 {
                    var cut = word.count - 1
                    while cut > 1 && w(String(word.prefix(cut))) > maxW { cut -= 1 }
                    if !line.isEmpty { out.append(line); line = "" }
                    out.append(String(word.prefix(cut)))
                    word = String(word.dropFirst(cut))
                }
                let next = line.isEmpty ? word : line + " " + word
                if w(next) <= maxW { line = next } else { out.append(line); line = word }
            }
            out.append(line)
        }
        return out
    }

    private func layoutFor(_ s: Screen) -> Layout {
        if asleep { return .off }   // sleep mode: its own page (closing the old one erases the frame)
        if alert != nil { return .full }   // a timer / alarm rang: full screen until tapped away
        // writing (keyboard / voice) for anything but the Ghost pop-up uses the full text screen
        if let c = glasses.compose, !c.boss { return .full }
        return switch s {
        case .nav where menu == nil && bossPanel == nil: .nav
        case .nav: .full
        case .trading: .split
        case .reader where picturePx != nil && menu == nil && glasses.compose == nil && bossPanel == nil: .picture
        case .reader: .reading
        case .reader, .convo, .claude, .folders, .claudeStart: .full
        default: .home
        }
    }

    /// A list shown in the body (or the reading menu over a document).
    private struct ListItem { let label: String; let act: () -> Void }
    private struct Menu { let title: String; let items: [ListItem]; var sel: Int }

    private var stack: [Screen] = [.welcome]
    private var screen: Screen { stack.last ?? .welcome }
    private var sel: [String: Int] = [:]
    private var listTop: [String: Int] = [:]
    private var menu: Menu?
    private var layout: Layout = .home
    private var switching = false
    private var active = false
    private var clockTimer: Timer?
    private var shownMinute = ""
    private var weather: WeatherNow?
    private var weatherFetched: Date?
    private let sender = SceneSender()
    private var text: TextView?

    // Geometry
    private static let homeBodyLines = 5
    private static let homeWrapW = 516
    private static let fullLines = 8
    private static let fullWrapW = 540
    /// One scroll part: what a single text update can hold (the G2 refuses > 999 bytes).
    private static let scrollBytes = 950

    init(glasses: Glasses) {
        self.glasses = glasses
    }

    /// Entries for the glasses' own system menu (dashboard app list). Package names are "ghost.<id>".
    var systemMenu: [(name: String, packageName: String)] {
        [("Ghost", "ghost.home"), ("Documents", "ghost.docs"), ("ChatGPT", "ghost.chats"), ("Settings", "ghost.settings")]
    }

    func openFromSystemMenu(_ packageName: String) {
        active = true
        switch packageName {
        case "ghost.docs": stack = [.welcome, .apps, .docs]
        case "ghost.chats": stack = [.welcome, .apps, .chats]
        case "ghost.settings": stack = [.welcome, .apps, .settings]
        default: stack = [.welcome]
        }
        menu = nil
        refresh()
    }

    // MARK: lifecycle

    /// Something else drew on the lens (e.g. the phone's "show this text"): repaint everything next time.
    func invalidate() { sender.invalidate() }

    func start() {
        active = true
        stack = [.welcome]
        menu = nil
        text = nil
        layout = .home      // a new connection starts with a fresh page in the home layout
        asleep = false
        lastTouch = Date()
        captureOn = false
        switching = false
        sender.invalidate()
        render()
        refreshWeather()
        clockTimer?.invalidate()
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
        stack = [.welcome]
        menu = nil
        refresh()
    }

    /// The phone added / removed something, or a chat changed (convoId). A message sent from the phone opens on
    /// the lens only from Welcome, Apps or the ChatGPT screens (never in the middle of a document).
    func libraryChanged(convoId: String?, fromPhone: Bool) {
        guard active else { return }
        if let id = convoId, let c = library.convo(id), c.pending, fromPhone, screen != .convo(id) {
            switch screen {
            case .welcome, .apps, .chats, .convo:
                if case .convo = screen { stack.removeLast() }
                menu = nil
                stack.append(.convo(id))
                refresh()
                return
            default: break
            }
        }
        // drop screens of things that were deleted
        stack = stack.filter {
            switch $0 {
            case let .reader(id): library.doc(id) != nil
            case let .convo(id): library.convo(id) != nil
            default: true
            }
        }
        if stack.isEmpty { stack = [.welcome] }
        refresh()
    }

    // MARK: input

    func handle(gesture: String) {
        guard active, !switching else { return }
        // While the lens is off, ANY event from the glasses wakes it (0.26.1: Taki could only wake it from the phone;
        // the blank page may report the first touch as foreground_enter instead of a tap). Every event is logged.
        if asleep, gesture != "foreground_exit", gesture != "system_exit" {
            glasses.note("lens: asleep, got \(gesture) → waking")
        }
        if ["swipe_down", "swipe_up", "single_tap", "double_tap", "long_press", "long_press_release", "foreground_enter"].contains(gesture) {
            lastTouch = Date()
            if asleep {   // a touch on a blank lens only wakes it
                asleep = false
                glasses.note("lens: display on")
                // the clock / weather pictures take a few seconds to come back: count from then, and stay on >= 15 s
                lastTouch = Date().addingTimeInterval(max(5, 15 - Double(glasses.displayOff)))
                render()
                return
            }
        }
        let action: String
        switch gesture {
        case "swipe_down": action = "down"
        case "swipe_up": action = "up"
        case "single_tap": action = "select"
        case "double_tap": action = "back"
        case "long_press": action = "hold"
        case "long_press_release": action = "release"
        case "foreground_enter":
            // Our screen is back after the system took it: one content update revives the page if needed.
            sender.nudge(layout == .home ? "wtext" : "head")
            render()
            return
        case "system_exit":
            recoverAfterSystemExit()
            return
        default: return
        }

        // A timer / alarm is ringing: any tap or swipe = OK (the screen under it comes back).
        if alert != nil {
            if ["select", "back", "down", "up"].contains(action) {
                alert = nil
                lastTouch = Date()
                refresh()
            }
            return
        }

        // TRIPLE TAP = the boss AI (0.19.0). The glasses report 3 fast taps as tap + double tap (either order). No delay
        // is added to taps: Ghost remembers the state before each tap and, if the partner tap comes within 0.6 s,
        // undoes the first one and opens the boss panel.
        if gesture == "single_tap" || gesture == "double_tap" {
            // tap + double tap (either order) within 0.6 s, or two double taps within 1 s = the boss.
            // (A real triple tap arrives as ONE double tap on the G2: the third tap is swallowed, log 2026-11-27.)
            if let prev = lastTap, Date().timeIntervalSince(prev.at) < (prev.gesture == gesture ? 1.0 : 0.6),
               prev.gesture != gesture || gesture == "double_tap" {
                lastTap = nil
                restore(prev.snap)
                glasses.note("lens: 4 taps → Ghost")
                openBossPanel()
                return
            }
            lastTap = (gesture, Date(), snapshot())
        }

        if glasses.compose != nil { composeAction(action, gesture: gesture); return }
        if bossPanel != nil { bossPanelAction(action); return }
        // HOLD never calls the AI (only 4 taps do, Taki 2026-11-27): document = chapters, Claude / ChatGPT chat =
        // voice dictation into it; elsewhere nothing.

        if var m = menu {
            switch action {
            case "down": m.sel = (m.sel + 1) % max(1, m.items.count); menu = m; render()
            case "up": m.sel = (m.sel - 1 + m.items.count) % max(1, m.items.count); menu = m; render()
            case "select": menu = nil; m.items[safe: m.sel]?.act(); refresh()
            case "back", "hold": menu = nil; refresh()
            default: break
            }
            return
        }

        switch screen {
        case .welcome:
            if action == "down" || action == "select" { push(.apps) }
        case .trading:
            if action == "back" { pop() }
            if action == "down" || action == "up" { tradingPage = tradingPage == 0 ? 1 : 0; render() }
        case .reader, .convo, .claude:
            textAction(action)
        case .timer where action == "hold":
            startTargetCompose(.voice, title: "TIMER", timer: true)
        case .alarms where action == "hold":
            startTargetCompose(.voice, title: "REMINDER", alarm: true)
        case .todo where action == "hold":
            startTargetCompose(.voice, title: "TO-DO", todo: true)
        case .route where action == "hold":
            startTargetCompose(.voice, title: "WHERE TO?", route: true)
        case .nav:
            navAction(action)
        default:
            listAction(action)
        }
    }

    // MARK: to-do / route

    /// Write a to-do or a destination: glasses keyboard (with TYPE ON PHONE) or voice (release = done).
    private func startTargetCompose(_ mode: Compose.Mode, title: String, todo: Bool = false, route: Bool = false,
                                    timer: Bool = false, alarm: Bool = false) {
        glasses.compose = Compose(title: title, mode: mode, pc: "", session: "", todo: todo, route: route, timer: timer, alarm: alarm)
        kbGroup = nil
        kbSel = 0
        if mode == .voice { glasses.startListening() }
        render()
    }

    private enum RouteKind { case walk, transit, bike, drive }

    private func startRoute(_ kind: RouteKind, to p: RoutePlace) {
        let nav = glasses.nav
        Task {
            switch kind {
            case .walk, .drive:
                render()
                await nav.startApple(to: p, drive: kind == .drive)
                if nav.running { showNav() } else { render() }
            case .transit, .bike:
                push(.transitOptions)
                await nav.planTransit(to: p, bike: kind == .bike)
                render()
            }
        }
    }

    /// The running route on the lens (Apps → Route → nav).
    private func showNav() {
        stack = [.welcome, .apps, .route, .nav]
        refresh()
    }

    private func navAction(_ action: String) {
        let nav = glasses.nav
        switch action {
        case "down": nav.stepIndex = min(nav.stepIndex + 1, max(0, nav.steps.count - 1)); render()
        case "up": nav.stepIndex = max(0, nav.stepIndex - 1); render()
        case "back": stack = [.welcome, .apps, .route]; refresh()   // it keeps running: Route → CONTINUE
        case "hold":
            menu = Menu(title: "ROUTE", items: [
                ListItem(label: "End route") { [unowned self] in nav.stop(); stack = [.welcome, .apps, .route] },
                ListItem(label: "Keep going") {},
            ], sel: 0)
            refresh()
        default: break
        }
    }

    func timersChanged() {
        guard active else { return }
        switch screen { case .timer, .alarms, .welcome: render(); default: break }
    }

    /// A timer / alarm rang: wake the lens and show it full screen (tap = OK). Several at once are listed together.
    private var alert: (title: String, lines: [String])?
    func ring(_ title: String, _ text: String) {
        guard active else { return }
        if let a = alert { alert = (a.title, a.lines + [title + ": " + text]) } else { alert = (title, [text]) }
        asleep = false
        lastTouch = Date()
        refresh()
    }

    func todosChanged() {
        guard active, screen == .todo else { return }
        render()
    }

    func navChanged() {
        guard active else { return }
        switch screen {
        case .route, .routeResults, .routeMode, .transitOptions, .nav: render()
        default: break
        }
    }

    private var mapCache: (key: String, png: String)?
    private var turnCache: (key: String, png: String)?

    /// The phone's Route tab started a route: show it.
    func openNav() {
        asleep = false          // the lens may be asleep on Welcome while you plan on the phone
        lastTouch = Date()
        showNav()
    }

    /// NAV layout (Taki, 2026-11-28): top left EMPTY (to see the road) · top right the rotating street map (200x160)
    /// with km left / arrival / clock under it · bottom left the turn arrow (96x96) + the distance and street next to it.
    private func navElements(clock: String) -> [LensElement] {
        let nav = glasses.nav
        let tf = DateFormatter()
        tf.dateFormat = "HH:mm"
        let step = nav.steps[safe: nav.stepIndex]
        let turn: NavTurn = nav.arrived ? .arrive : step?.turn ?? .straight
        var near: String
        if nav.rerouting {
            near = "NEW ROUTE...\n" + Glyph.fit(nav.destination?.name ?? "", 260)
        } else if nav.arrived {
            near = "ARRIVED\n" + Glyph.fit(nav.destination?.name ?? "", 260)
        } else if let s = step {
            near = Glyph.fit(s.big ?? nav.distanceToStep.map(Self.meters) ?? "", 260) + "\n" + Glyph.fit(s.street, 260)
        } else {
            near = nav.error ?? "No route."
        }
        let info = [
            nav.distanceLeft.map { Self.meters($0) + " LEFT" } ?? "",
            nav.arrival.map { "ARRIVE " + tf.string(from: $0) } ?? "",
            clock,
        ].filter { !$0.isEmpty }
        let mapKey = nav.minimapKey()
        if mapCache?.key != mapKey { mapCache = (mapKey, nav.minimap(w: 200, h: 160)) }
        let turnKey = "turn:\(turn)"
        if turnCache?.key != turnKey { turnCache = (turnKey, Navigator.turnIcon(turn, w: 96, h: 96)) }
        return [
            .image("map", 376, 0, 200, 160, key: mapKey, png: mapCache?.png ?? ""),
            .text("info", 376, 164, 200, 124, info.joined(separator: "\n")),
            .image("turn", 0, 192, 96, 96, key: turnKey, png: turnCache?.png ?? ""),
            .text("near", 104, 204, 268, 84, near.isEmpty ? " " : near),
        ]
    }

    private static func meters(_ d: Double) -> String {
        d < 1000 ? "\(max(10, Int(d / 10) * 10)) M" : String(format: "%.1f KM", d / 1000)
    }

    private func push(_ s: Screen) { stack.append(s); refresh() }
    private func pop() {
        if stack.count > 1 { stack.removeLast() }
        refresh()
    }

    // MARK: lists (Apps, Settings, Documents, ChatGPT)

    private func items(for s: Screen) -> [ListItem] {
        switch s {
        case .apps:
            return [
                ListItem(label: "Documents") { [unowned self] in push(.docs) },
                ListItem(label: "ChatGPT") { [unowned self] in push(.chats) },
                ListItem(label: "To-do") { [unowned self] in push(.todo) },
                ListItem(label: "Timer") { [unowned self] in push(.timer) },
                ListItem(label: "Reminders") { [unowned self] in push(.alarms) },
                ListItem(label: "Route") { [unowned self] in push(.route) },
                ListItem(label: "PC") { [unowned self] in push(.pcs) },
                ListItem(label: "Settings") { [unowned self] in push(.settings) },
            ]
        case .settings:
            let scroll = glasses.readMode == "scroll"
            return [
                ListItem(label: "Notifications: " + (glasses.notificationsOn ? "ON" : "OFF")) { [unowned self] in
                    glasses.notificationsOn.toggle()
                    glasses.applyNotifications()
                    render()
                },
                ListItem(label: "Reading: " + (scroll ? "SCROLL" : "PAGES")) { [unowned self] in
                    glasses.readMode = scroll ? "page" : "scroll"
                    text = nil
                    render()
                },
                ListItem(label: "Display off: " + Self.displayOffLabel(glasses.displayOff)) { [unowned self] in
                    let all = Self.displayOffChoices
                    glasses.displayOff = all[((all.firstIndex(of: glasses.displayOff) ?? 0) + 1) % all.count]
                    lastTouch = Date()
                    render()
                },
                ListItem(label: "Glasses info") { [unowned self] in push(.glassesInfo) },
            ]
        case .todo:
            let todos = glasses.todos
            var out = [ListItem(label: "+ ADD") { [unowned self] in startTargetCompose(.glasses, title: "TO-DO", todo: true) }]
            out += todos.sorted.map { t in
                ListItem(label: (t.done ? "[x] " : "[  ] ") + t.text) { [unowned self] in todos.toggle(t.id); render() }
            }
            if todos.items.contains(where: \.done) {
                out.append(ListItem(label: "CLEAR DONE") { [unowned self] in todos.clearDone(); sel[Screen.todo.key] = 0; render() })
            }
            if todos.items.isEmpty { out.append(ListItem(label: "(nothing to do · hold: add by voice)") {}) }
            return out
        case .timer:
            let timers = glasses.timers
            var out: [ListItem] = []
            if let t = timers.timer, let left = timers.timerLeft {
                out.append(ListItem(label: "T-" + Timers.countdown(left) + "   " + Timers.timerName(t)) {})
                out.append(ListItem(label: "STOP TIMER") { [unowned self] in timers.stopTimer(); sel[Screen.timer.key] = 0; render() })
            }
            for m in [1, 5, 10, 15, 20, 25, 30, 45, 60, 90] {
                out.append(ListItem(label: "START \(m) MIN") { [unowned self] in
                    timers.startTimer(seconds: m * 60)
                    sel[Screen.timer.key] = 0
                    render()
                })
            }
            out.append(ListItem(label: "(hold: say a length, e.g. 25 minutes)") {})
            return out
        case .alarms:
            let timers = glasses.timers
            var out = [ListItem(label: "+ ADD (e.g. 14:00 gym every day)") { [unowned self] in startTargetCompose(.glasses, title: "REMINDER", alarm: true) }]
            out += timers.alarms.map { a in
                ListItem(label: Timers.when(a) + "   " + (a.label.isEmpty ? "REMINDER" : a.label.uppercased()) + "   (tap: delete)") { [unowned self] in
                    timers.removeAlarm(a.id)
                    render()
                }
            }
            if timers.alarms.isEmpty { out.append(ListItem(label: "(none · hold: say 2pm gym every day)") {}) }
            return out
        case .route:
            let nav = glasses.nav
            var out: [ListItem] = []
            if nav.running {
                out.append(ListItem(label: "▶ CONTINUE: " + (nav.destination?.name ?? "")) { [unowned self] in push(.nav) })
            }
            out.append(ListItem(label: "+ NEW ROUTE") { [unowned self] in startTargetCompose(.glasses, title: "WHERE TO?", route: true) })
            out += nav.recent.map { p in
                ListItem(label: p.name + (p.address.isEmpty || p.address == p.name ? "" : " · " + p.address)) { [unowned self] in
                    nav.destination = p
                    nav.error = nil
                    push(.routeMode)
                }
            }
            return out
        case .routeResults:
            let nav = glasses.nav
            if nav.busy { return [ListItem(label: "Searching \"\(nav.query)\"...") {}] }
            if let e = nav.error, nav.results.isEmpty { return [ListItem(label: "(" + e + ")") {}] }
            return nav.results.map { p in
                ListItem(label: p.name + (p.address.isEmpty || p.address == p.name ? "" : " · " + p.address)) { [unowned self] in
                    nav.destination = p
                    nav.error = nil
                    push(.routeMode)
                }
            }
        case .routeMode:
            let nav = glasses.nav
            guard let p = nav.destination else { return [] }
            var out: [ListItem] = []
            if nav.busy { return [ListItem(label: "Planning the route...") {}] }
            if let e = nav.error { out.append(ListItem(label: "(" + e + ")") {}) }
            out.append(ListItem(label: "WALK") { [unowned self] in startRoute(.walk, to: p) })
            out.append(ListItem(label: "BKK: METRO · TRAM · BUS") { [unowned self] in startRoute(.transit, to: p) })
            out.append(ListItem(label: "BIKE") { [unowned self] in startRoute(.bike, to: p) })
            out.append(ListItem(label: "CAR") { [unowned self] in startRoute(.drive, to: p) })
            return out
        case .transitOptions:
            let nav = glasses.nav
            if nav.busy { return [ListItem(label: "Asking BKK...") {}] }
            if let e = nav.error, nav.options.isEmpty { return [ListItem(label: "(" + e + ")") {}] }
            return nav.options.map { o in
                ListItem(label: o.summary) { [unowned self] in
                    guard let p = nav.destination else { return }
                    nav.startTransit(o, to: p)
                    showNav()
                }
            }
        case .docs:
            if library.docs.isEmpty { return [ListItem(label: "(add .pdf .txt .md files in the GhostProject app)") {}] }
            return library.docs.map { d in ListItem(label: d.name) { [unowned self] in push(.reader(d.id)) } }
        case .chats:
            let new = ListItem(label: "+ NEW CHAT") { [unowned self] in startChatCompose(.glasses, chat: nil) }
            return [new] + library.convos.map { c in
                ListItem(label: (c.pending ? "… " : "") + c.title) { [unowned self] in push(.convo(c.id)) }
            }
        case .pcs:
            let pcs = glasses.computers
            if pcs.list.isEmpty { return [ListItem(label: "(pair a computer: phone → Settings → Computers)") {}] }
            return pcs.list.map { c in
                let on = pcs.online[c.id] == true
                return ListItem(label: c.name.uppercased() + "     " + (on ? "CONNECTED" : "waiting...")) { [unowned self] in push(.pc(c.id)) }
            }
        case let .claudes(pc):
            let list = glasses.computers.claudeSessions
            let new = ListItem(label: "+ NEW CONVERSATION") { [unowned self] in push(.folders(pc, "")) }
            if list.isEmpty { return [new, ListItem(label: "(loading Claude conversations...)") {}] }
            return [new] + list.map { s in
                let label = (s.busy ? "● " : "") + s.title + (s.project.map { "  · " + $0 } ?? "")
                return ListItem(label: label) { [unowned self] in push(.claude(pc, s.id)) }
            }
        case let .folders(pc, path):
            let pcs = glasses.computers
            var out: [ListItem] = []
            if !path.isEmpty {
                out.append(ListItem(label: "▶ START CLAUDE HERE") { [unowned self] in startState = nil; push(.claudeStart(pc, path)) })
            }
            if let e = pcs.folderError[path] { return out + [ListItem(label: "(" + e + ")") {}] }
            guard let list = pcs.folders[path] else { return out + [ListItem(label: "(loading...)") {}] }
            if list.isEmpty && path.isEmpty { return [ListItem(label: "(no drives)") {}] }
            return out + list.map { f in ListItem(label: f.name) { [unowned self] in push(.folders(pc, f.path)) } }
        case let .claudeStart(pc, path):
            if let st = startState, !st.trusted {
                return [
                    ListItem(label: "YES, I TRUST THIS FOLDER") { [unowned self] in openNewClaude(pc: pc, id: st.id, folder: st.folder) },
                    ListItem(label: "NO, GO BACK") { [unowned self] in startState = nil; pop() },
                ]
            }
            return [
                ListItem(label: "RUN") { [unowned self] in runClaudeStart(pc: pc, path: path) },
                ListItem(label: "TYPE ON PHONE") { [unowned self] in
                    glasses.compose = Compose(title: "COMMAND", text: "claude --dangerously-skip-permissions", mode: .phone,
                                              pc: pc, session: "", startIn: path)
                    PhoneNotify.typePrompt("Start Claude in " + (Self.folderName(path)))
                },
            ]
        case let .pc(id):
            let pcs = glasses.computers
            guard pcs.online[id] == true else { return [] }
            return (pcs.modules[id] ?? []).map { m in
                ListItem(label: m.title + (m.status.isEmpty ? "" : "   (" + m.status + ")")) { [unowned self] in
                    if m.id == "trading" { push(.trading(id)) }
                    if m.id == "claude" { push(.claudes(id)) }
                }
            }
        default:
            return []
        }
    }

    /// A computer came online / went away, or its modules changed.
    func computersChanged() {
        guard active else { return }
        switch screen {
        case .welcome, .pcs, .pc, .trading, .claudes, .claude, .folders, .claudeStart: render()
        default: break
        }
    }

    private func listAction(_ action: String) {
        let list = items(for: screen)
        let k = screen.key
        var s = min(sel[k] ?? 0, max(0, list.count - 1))
        switch action {
        case "down":
            s = min(s + 1, max(0, list.count - 1))
        case "up":
            s = max(0, s - 1)   // only double tap goes back (Taki, 2026-11-27)
        case "select":
            if screen == .glassesInfo { render(); return }   // refresh
            sel[k] = s
            list[safe: s]?.act()
            return
        case "back":
            pop(); return
        default:
            return
        }
        sel[k] = s
        render()
    }

    /// Lines of a list with the ▶ cursor, scrolled so the cursor is visible (▲ / ▼ = more above / below).
    private func listLines(_ labels: [String], key: String, sel s: Int, visible: Int, width: Int) -> [String] {
        var top = listTop[key] ?? 0
        if s < top { top = s }
        if s >= top + visible { top = s - visible + 1 }
        top = max(0, min(top, max(0, labels.count - visible)))
        listTop[key] = top
        return labels.indices.dropFirst(top).prefix(visible).map { i in
            var mark = ""
            if i == top && top > 0 { mark = "  ▲" }
            if i == top + visible - 1 && i < labels.count - 1 { mark = "  ▼" }
            return Glyph.fit((i == s ? "▶ " : "    ") + labels[i], width - Glyph.width(mark)) + mark
        }
    }

    // MARK: reading (documents and chats)

    /// A document or a chat laid out in lines for the FULL layout.
    private final class TextView {
        let screen: Screen
        var version = ""
        var lines: [String] = []
        var pages: [Int] = [0]
        var jumps: [(label: String, line: Int)] = []
        /// Headings (PDF pages, Markdown headings): the chapters menu uses them when a file has no ">>" markers.
        var chapters: [(label: String, line: Int)] = []
        var newest = 0
        var top = 0
        var lastPart = Date.distantPast
        /// Picture text size of this document view (nil = the glasses' own font) and its lines per page.
        var picturePx: CGFloat?
        var perPage = 8
        init(screen: Screen) { self.screen = screen }
    }

    private var scrollMode: Bool { glasses.readMode == "scroll" }

    /// The current document / chat, built (again) when it or the reading mode changed.
    private func currentText() -> TextView? {
        let s = screen
        let mode = glasses.readMode
        switch s {
        case let .reader(id):
            guard let doc = library.doc(id) else { return nil }
            let px = picturePx
            let version = "\(mode)|\(doc.blocks.count)|\(glasses.docTextSize)"
            if let t = text, t.screen == s, t.version == version { return t }
            let t = TextView(screen: s)
            t.version = version
            t.picturePx = px
            let l = DocParser.layout(doc) { para in
                px.map { Self.pictureWrap(para, px: $0, maxW: CGFloat(Self.picW - 12)) } ?? Glyph.wrap(para, maxW: Self.readWrapW)
            }
            t.lines = l.lines
            let perPage = px.map { max(1, Int(CGFloat(Self.picH - 8) / ($0 * 1.25).rounded())) } ?? Self.readLines
            t.pages = Paging.paginate(l.lines, per: perPage, headings: l.heads.map(\.line))
            t.perPage = perPage
            t.jumps = l.heads.filter { $0.h == DocParser.markerHeading }.map { ("» " + $0.t, $0.line) }
            t.chapters = l.heads.filter { $0.h != DocParser.markerHeading }.map { (String(repeating: "  ", count: max(0, $0.h - 1)) + $0.t, $0.line) }
            t.top = Paging.lineAt(l.lines, char: doc.at)
            if !scrollMode || px != nil { t.top = t.pages[Paging.pageOf(t.pages, line: t.top)] }
            text = t
            return t
        case .claude:
            let pcs = glasses.computers
            let version = "\(mode)|\(pcs.claudeMessages.count)|\(pcs.claudeRunning)|\(pcs.claudeError ?? "")"
            if let t = text, t.screen == s, t.version == version { return t }
            let t = TextView(screen: s)
            t.version = version
            var lines: [String] = []
            var heads: [Int] = []
            var lastRole = ""
            func block(_ label: String?, _ body: String, gap: Bool = true) {
                if !lines.isEmpty && gap { lines.append("") }
                if let label { heads.append(lines.count); lines.append(label) }
                lines += Glyph.wrap(body, maxW: Self.fullWrapW)
            }
            for (i, m) in pcs.claudeMessages.enumerated() {
                if i == pcs.claudeMessages.count - 1 { t.newest = lines.count + (lines.isEmpty ? 0 : 1) }
                let step = lastRole == "tool" || lastRole == "result"
                switch m.role {
                case "user": block("YOU", m.text)
                case "tool": block(nil, m.text, gap: !step)
                case "result":   // a step's output, indented like a terminal
                    block(nil, m.text.split(separator: "\n", omittingEmptySubsequences: false).map { "   " + $0 }.joined(separator: "\n"), gap: false)
                default: block("CLAUDE", plainText(m.text))
                }
                lastRole = m.role
            }
            if pcs.claudeRunning { t.newest = lines.count + (lines.isEmpty ? 0 : 1); block("CLAUDE", "Working...") }
            if let e = pcs.claudeError { t.newest = lines.count + (lines.isEmpty ? 0 : 1); block("NOT SENT", e) }
            if lines.isEmpty {
                if case let .claude(_, sid) = s, let folder = newTitles[sid] {
                    lines = ["New conversation in " + folder + ".", "", "TAP: KEYBOARD / TYPE ON PHONE", "HOLD: SPEAK"]
                } else {
                    lines = ["Loading the conversation..."]
                }
            }
            t.lines = lines
            t.pages = Paging.paginate(lines, per: Self.fullLines, headings: heads)
            t.top = t.newest
            if !scrollMode { t.top = t.pages[Paging.pageOf(t.pages, line: t.top)] }
            text = t
            return t
        case let .convo(id):
            guard let c = library.convo(id) else { return nil }
            let version = "\(mode)|\(c.turns.count)|\(c.pending)|\(c.error)"
            if let t = text, t.screen == s, t.version == version { return t }
            let reopened = text?.screen != s
            let t = TextView(screen: s)
            t.version = version
            var lines: [String] = []
            var heads: [Int] = []
            func block(_ label: String, _ body: String) {
                if !lines.isEmpty { lines.append("") }
                heads.append(lines.count)
                lines.append(label)
                lines += Glyph.wrap(body, maxW: Self.fullWrapW)
            }
            for (i, turn) in c.turns.enumerated() {
                if i == c.turns.count - 1 { t.newest = lines.count + (lines.isEmpty ? 0 : 1) }
                let n = turn.images.count
                let f = turn.files?.count ?? 0
                var extras: [String] = []
                if n > 0 { extras.append("\(n) photo\(n > 1 ? "s" : "")") }
                if f > 0 { extras.append("\(f) file\(f > 1 ? "s" : "")") }
                let you = extras.isEmpty ? "YOU" : "YOU  (" + extras.joined(separator: ", ") + ")"
                block(turn.role == "user" ? you : "CHATGPT", turn.role == "user" ? turn.content : plainText(turn.content))
            }
            if c.pending { t.newest = lines.count + (lines.isEmpty ? 0 : 1); block("CHATGPT", "Thinking...") }
            if !c.error.isEmpty { t.newest = lines.count + (lines.isEmpty ? 0 : 1); block("NO ANSWER", c.error + "\n\nTap: try again") }
            t.lines = lines
            t.pages = Paging.paginate(lines, per: Self.fullLines, headings: heads)
            // Opens at the newest message, and shows each new message when it arrives (also after a mode change).
            _ = reopened
            t.top = t.newest
            if !scrollMode { t.top = t.pages[Paging.pageOf(t.pages, line: t.top)] }
            text = t
            return t
        default:
            return nil
        }
    }

    private func partEnd(_ t: TextView, from: Int) -> Int {
        var end = from, n = 0
        while end < t.lines.count {
            let b = t.lines[end].utf8.count + 1
            if n + b > Self.scrollBytes { break }
            n += b
            end += 1
        }
        return max(end, min(from + 1, t.lines.count))
    }

    private func partBefore(_ t: TextView, line: Int) -> Int {
        var from = min(line, t.lines.count), n = 0
        while from > 0 {
            let b = t.lines[from - 1].utf8.count + 1
            if n + b > Self.scrollBytes { break }
            n += b
            from -= 1
        }
        return from
    }

    private func atEnd(_ t: TextView) -> Bool {
        scrollMode && t.picturePx == nil ? partEnd(t, from: t.top) >= t.lines.count : Paging.pageOf(t.pages, line: t.top) >= t.pages.count - 1
    }

    private func moved(_ t: TextView) {
        if case let .reader(id) = t.screen { library.setPlace(id, at: Paging.charAt(t.lines, line: t.top)) }
        render()
    }

    private func textAction(_ action: String) {
        guard let t = currentText() else { pop(); return }
        if action == "back" { pop(); return }
        if case let .claude(pc, session) = t.screen {
            if action == "hold" { startCompose(.voice, pc: pc, session: session); return }
            if action == "select" { startCompose(.glasses, pc: pc, session: session); return }
        }
        if case let .convo(id) = t.screen {
            if action == "hold" { startChatCompose(.voice, chat: id); return }
            if action == "select" {
                if let c = library.convo(id), !c.error.isEmpty, !c.pending { library.retry(id) }   // after an error: try again
                else { startChatCompose(.glasses, chat: id) }
                return
            }
        }
        if action == "hold" { openReadingMenu(t); return }
        let endAction = { [unowned self] in
            if case let .convo(id) = t.screen, let c = library.convo(id), !c.error.isEmpty { library.retry(id) }
        }
        // 0.31.1 (Taki: "the tap to jump to the next marker, remove that"): a tap does nothing in a document.
        if action == "select", case .reader = t.screen { return }
        if !scrollMode || t.picturePx != nil {
            let p = Paging.pageOf(t.pages, line: t.top)
            switch action {
            case "down": if p < t.pages.count - 1 { t.top = t.pages[p + 1]; moved(t) }
            case "up": if p > 0 { t.top = t.pages[p - 1]; moved(t) }
            case "select": if atEnd(t) { endAction() } else { t.top = t.pages[p + 1]; moved(t) }
            default: break
            }
            return
        }
        // Scroll: the glasses scroll by themselves and only tell us when you swipe past an end.
        // One swipe can report the end twice: ignore repeats right after a new part was loaded.
        if (action == "down" || action == "up") && Date().timeIntervalSince(t.lastPart) < 0.7 { return }
        let load = { [unowned self] (line: Int) in t.top = line; t.lastPart = Date(); moved(t) }
        // 0.31.1 (Taki: "every time I scroll through a page, I completely lose where I was"): the next part starts with
        // EXACTLY the lines you were looking at (the glasses show a new part from its top and we can't move that), so
        // nothing jumps: the next swipe just carries on. Up: one screen back, the old top line stays in view.
        // The saved place (doc.at) is then the top of what's on the lens.
        let visible = { if case .reader = t.screen { Self.readLines } else { Self.fullLines } }()
        // (at least 3 new lines, for parts with very long lines that barely fill one screen)
        let next = { [unowned self] in min(t.lines.count - 1, max(t.top + 3, partEnd(t, from: t.top) - visible)) }
        switch action {
        case "down": if !atEnd(t) { load(next()) }
        case "up": if t.top > 0 { load(max(0, t.top - (visible - 2))) }
        case "select": if atEnd(t) { endAction() } else { load(next()) }
        default: break
        }
    }

    // MARK: new Claude conversation (folders → START CLAUDE HERE → RUN → trust? → conversation)

    /// "C:\Claude\Foo" → "Foo" (Windows paths; NSString only knows "/").
    static func folderName(_ path: String) -> String {
        path.split(whereSeparator: { $0 == "\\" || $0 == "/" }).last.map(String.init) ?? path
    }

    private var startState: (id: String, folder: String, trusted: Bool)?
    private var startError: String?
    /// Folder names of conversations started here, until Claude Code gives them a title.
    private var newTitles: [String: String] = [:]

    private func runClaudeStart(pc: String, path: String) {
        startError = nil
        Task {
            switch await glasses.computers.newClaude(pc: pc, cwd: path) {
            case let .failure(e):
                startError = e.message
            case let .success(r):
                if r.trusted { openNewClaude(pc: pc, id: r.id, folder: r.folder) }
                else { startState = (r.id, r.folder, false); sel[screen.key] = 0 }
            }
            render()
        }
    }

    /// Go back to the conversation list and open the new (empty) conversation; the first prompt starts Claude.
    private func openNewClaude(pc: String, id: String, folder: String) {
        newTitles[id] = folder
        startState = nil
        while let top = stack.last, top != .claudes(pc), stack.count > 1 { stack.removeLast() }
        stack.append(.claude(pc, id))
        text = nil
        refresh()
    }

    // MARK: undo for the triple tap

    private struct Snapshot {
        let stack: [Screen]
        let sel: [String: Int]
        let listTop: [String: Int]
        let menu: Menu?
        let compose: Compose?
        let bossPanel: BossPanel?
        let textTop: Int?
        let kbGroup: String?
        let kbSel: Int
        let notificationsOn: Bool
        let readMode: String
    }
    private var lastTap: (gesture: String, at: Date, snap: Snapshot)?

    private func snapshot() -> Snapshot {
        Snapshot(stack: stack, sel: sel, listTop: listTop, menu: menu, compose: glasses.compose, bossPanel: bossPanel,
                 textTop: text?.top, kbGroup: kbGroup, kbSel: kbSel, notificationsOn: glasses.notificationsOn, readMode: glasses.readMode)
    }

    private func restore(_ s: Snapshot) {
        stack = s.stack
        sel = s.sel
        listTop = s.listTop
        menu = s.menu
        bossPanel = s.bossPanel
        kbGroup = s.kbGroup
        kbSel = s.kbSel
        if glasses.notificationsOn != s.notificationsOn { glasses.notificationsOn = s.notificationsOn; glasses.applyNotifications() }
        if glasses.readMode != s.readMode { glasses.readMode = s.readMode; text = nil }
        if glasses.compose != s.compose {
            if glasses.compose?.listening == true { glasses.cancelCompose() }
            glasses.compose = s.compose
        }
        if let top = s.textTop, let t = text { t.top = top }
        refresh()
    }

    // MARK: the boss AI pop-up (BossAI.swift)
    // Hold anywhere (not in a Claude chat): a GHOST panel over the current screen, listening at once.
    // In the panel: hold = speak, tap = glasses keyboard (with TYPE ON PHONE), swipe = scroll the answer,
    // double tap = close. It only changes the screen when asked to ("open ...").

    private struct BossPanel {
        var question = ""
        var answer = ""
        var thinking = false
        var scroll = 0
    }
    private var bossPanel: BossPanel?
    private var overlayOff = false

    /// The Ghost chat this panel writes to (a ChatGPT chat); a new one each time the panel is opened.
    private var bossConvo: String?

    private func openBossPanel() {
        if bossPanel == nil { bossPanel = BossPanel(); bossConvo = nil }
        render()
    }

    private func openBoss(speak: Bool) {
        if bossPanel == nil { bossPanel = BossPanel(); bossConvo = nil }
        glasses.compose = Compose(title: "GHOST", mode: speak ? .voice : .glasses, pc: "", session: "", boss: true)
        kbGroup = nil
        kbSel = 0
        if speak { glasses.startListening() }
        render()
    }

    private func bossPanelAction(_ action: String) {
        switch action {
        case "hold": openBoss(speak: true)
        case "select": openBoss(speak: false)
        case "down": bossPanel?.scroll += 3
        case "up":
            let s = bossPanel?.scroll ?? 0
            bossPanel?.scroll = max(0, s - 3)
        case "back": bossPanel = nil; refresh(); return
        default: break
        }
        render()
    }

    /// The pop-up's lines for a text area of n lines and the given width.
    private func bossLines(_ n: Int, _ w: Int) -> [String] {
        if let c = glasses.compose, c.boss {
            if c.mode == .glasses && !c.listening {
                let list = kbItems(c)
                kbSel = min(kbSel, max(0, list.count - 1))
                return ["> " + Glyph.tail(c.text, w - 30) + "_"] + listLines(list.map(\.label), key: "kb", sel: kbSel, visible: n - 1, width: w)
            }
            let status = c.listening ? "LISTENING...  RELEASE: ASK" : c.mode == .phone ? "TYPING ON THE PHONE...  TAP: ASK" : "TAP: ASK   2x TAP: CANCEL"
            let words = Glyph.wrap(c.text.isEmpty ? (c.listening ? "(speak now)" : "") : c.text, maxW: w)
            return ["GHOST"] + Array(words.suffix(n - 2)) + [status]
        }
        guard var p = bossPanel else { return [] }
        var lines = p.question.isEmpty ? [] : [Glyph.fit("YOU: " + p.question, w)]
        let answer = p.thinking ? ["Thinking..."] : Glyph.wrap(p.answer.isEmpty ? "Ask Ghost anything: hold to speak, tap to type." : p.answer, maxW: w)
        let room = n - lines.count - 1
        p.scroll = min(p.scroll, max(0, answer.count - room))
        bossPanel?.scroll = p.scroll
        lines += answer.dropFirst(p.scroll).prefix(room)
        let more = p.scroll + room < answer.count ? "▼ " : ""
        lines.append(Glyph.fit(more + "HOLD: SPEAK  TAP: TYPE  2x TAP: CLOSE", w))
        return lines
    }

    private func askBoss(_ question: String) {
        bossPanel = BossPanel(question: question, answer: "", thinking: true, scroll: 0)
        render()
        let screenText = lensText()
        Task {
            let context = await bossContext(screenText: screenText)
            do {
                let history = bossConvo.flatMap { library.convo($0)?.turns } ?? []
                let (answer, actions) = try await BossAI.ask(question, history: history, context: context,
                                                            key: library.apiKey, model: library.model)
                glasses.note("boss: \(actions.count) action(s)")
                bossConvo = library.recordGhost(bossConvo, question: question, answer: answer)   // also a ChatGPT chat
                bossPanel?.thinking = false
                bossPanel?.answer = answer
                if !actions.isEmpty {
                    for a in actions { performBoss(a) }
                    bossPanel = nil   // it went where you asked; the answer is in the phone log
                    glasses.note("boss: " + answer)
                    refresh()
                    return
                }
            } catch {
                bossPanel?.thinking = false
                bossPanel?.answer = error.localizedDescription
            }
            render()
        }
    }

    /// What the lens shows under the pop-up, as text (what the boss "sees").
    private func lensText() -> String {
        overlayOff = true
        defer { overlayOff = false }
        return baseElements().compactMap { $0.kind == .text ? $0.text?.trimmingCharacters(in: .whitespacesAndNewlines) : nil }
            .filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private var bossSessions: [(pc: String, computer: String, s: ClaudeSession)] = []

    private func bossContext(screenText: String) async -> String {
        let f = DateFormatter()
        f.dateFormat = "EEEE yyyy-MM-dd HH:mm"
        var out = ["Now: " + f.string(from: Date()), "Screen: " + screen.key, "The glasses show:\n" + screenText]
        if let w = weather {
            out.append("Weather (Budapest): \(w.temperature)°C \(w.summary), low \(w.low)° high \(w.high)°"
                + (w.rainChance.map { ", rain \($0)%" } ?? "") + (w.sunset.map { ", sunset \($0)" } ?? ""))
        }
        out.append("Next events: " + glasses.calendar.lines(max: 5).joined(separator: "; "))
        out.append("Glasses battery: " + (glasses.info.battery.map { "\($0)%" } ?? "?") + ", phone battery: " + Self.phoneBattery()
                   + ", notifications " + (glasses.notificationsOn ? "on" : "off") + ", reading mode " + glasses.readMode)
        out.append("Documents: " + library.docs.prefix(40).map(\.name).joined(separator: " | "))
        if case let .reader(id) = screen, let t = currentText() {
            out.append("Open document: " + (library.doc(id)?.name ?? "") + "; markers: " + t.jumps.map(\.label).joined(separator: " | "))
        }
        out.append("ChatGPT chats: " + library.convos.prefix(20).map(\.title).joined(separator: " | "))
        let todos = glasses.todos.sorted
        let timers = glasses.timers
        out.append("Timer: " + (timers.timer.map { t in Timers.countdown(timers.timerLeft ?? 0) + " left of " + Timers.timerName(t) } ?? "none"))
        out.append("Reminders: " + (timers.alarms.isEmpty ? "none" : timers.alarms.map(Timers.describe).joined(separator: " | ")))
        out.append("To-do list: " + (todos.isEmpty ? "(empty)" : todos.map { ($0.done ? "[done] " : "") + $0.text }.joined(separator: " | ")))
        let nav = glasses.nav
        if nav.running, let d = nav.destination {
            out.append("Route running to \(d.name); step: " + (nav.steps[safe: nav.stepIndex]?.text ?? ""))
        }
        let pcs = glasses.computers
        bossSessions = []
        for c in pcs.list {
            let on = pcs.online[c.id] == true
            out.append("Computer \(c.name): " + (on ? "online" : "offline"))
            guard on else { continue }
            let sessions = await pcs.fetchSessions(pc: c.id)
            bossSessions += sessions.map { (c.id, c.name, $0) }
            if !sessions.isEmpty {
                out.append("  Claude sessions on \(c.name): " + sessions.map { $0.title + ($0.busy ? " (working)" : "") }.joined(separator: " | "))
            }
            if let t = await pcs.fetchTrading(pc: c.id) {
                var line = "  TradingBuddy on \(c.name): NinjaTrader \(t.ninjaTrader)"
                for a in t.accounts { line += "; \(a.name) today \(a.today)" + (a.locked.map { " LOCKED: \($0)" } ?? "") }
                for o in t.open { line += "; open \(o.instrument ?? "") \(o.direction ?? "") \(o.qty) P&L \(o.net) R \(o.r)" }
                if let card = t.card {
                    line += "; bias \(card.bias ?? "?"), regime \(card.regime ?? "?"), HTF bias \(card.htf ?? "?"), ATR \(card.speed ?? "?"), news \(card.news ?? "?"), fit \(card.fit ?? "?")"
                }
                out.append(line)
            }
        }
        return out.joined(separator: "\n")
    }

    private func performBoss(_ a: BossAction) {
        func find<T>(_ items: [T], _ name: (T) -> String, _ q: String) -> T? {
            let q = q.lowercased()
            return items.first { name($0).lowercased() == q } ?? items.first { name($0).lowercased().contains(q) }
                ?? items.first { q.contains(name($0).lowercased()) }
        }
        let pcs = glasses.computers
        func pcId(_ name: String?) -> String? {
            if let name, let c = find(pcs.list, { $0.name }, name) { return c.id }
            return pcs.list.first { pcs.online[$0.id] == true }?.id
        }
        menu = nil
        switch a {
        case let .openScreen(s):
            switch s {
            case "apps": stack = [.welcome, .apps]
            case "documents": stack = [.welcome, .apps, .docs]
            case "chatgpt": stack = [.welcome, .apps, .chats]
            case "pc": stack = [.welcome, .apps, .pcs]
            case "settings": stack = [.welcome, .apps, .settings]
            case "glasses_info": stack = [.welcome, .apps, .settings, .glassesInfo]
            case "todo": stack = [.welcome, .apps, .todo]
            case "timer": stack = [.welcome, .apps, .timer]
            case "alarms", "reminders": stack = [.welcome, .apps, .alarms]
            case "route": stack = [.welcome, .apps, .route]
            default: stack = [.welcome]
            }
        case let .openDocument(n):
            if let d = find(library.docs, { $0.name }, n) { stack = [.welcome, .apps, .docs, .reader(d.id)] }
        case let .openChat(t):
            if let c = find(library.convos, { $0.title }, t) { stack = [.welcome, .apps, .chats, .convo(c.id)] }
        case let .openClaude(computer, title):
            let pool = computer.flatMap { c in bossSessions.filter { $0.computer.lowercased() == c.lowercased() } } ?? bossSessions
            if let hit = find(pool.isEmpty ? bossSessions : pool, { $0.s.title }, title) {
                stack = [.welcome, .apps, .pcs, .pc(hit.pc), .claudes(hit.pc), .claude(hit.pc, hit.s.id)]
            }
        case let .openTrading(computer):
            if let id = pcId(computer) { stack = [.welcome, .apps, .pcs, .pc(id), .trading(id)] }
        case let .jumpToMarker(m):
            if let t = currentText(), let j = find(t.jumps, { $0.label }, m) {
                t.top = scrollMode ? j.line : t.pages[Paging.pageOf(t.pages, line: j.line)]
                moved(t)
            }
        case let .addTodo(t):
            glasses.todos.add(t)
            stack = [.welcome, .apps, .todo]
        case let .setTimer(s, label):
            glasses.timers.startTimer(seconds: s, label: label)
            sel[Screen.timer.key] = 0
            stack = [.welcome, .apps, .timer]
        case .stopTimer:
            glasses.timers.stopTimer()
            stack = [.welcome, .apps, .timer]
        case let .setAlarm(time, date, repeats, label):
            glasses.timers.addReminder(time: time, date: date, repeats: repeats, label: label)
            stack = [.welcome, .apps, .alarms]
        case let .cancelAlarm(w):
            glasses.timers.cancelAlarm(matching: w)
            stack = [.welcome, .apps, .alarms]
        case let .completeTodo(t):
            glasses.todos.complete(matching: t)
            stack = [.welcome, .apps, .todo]
        case let .startRoute(dest, how):
            stack = [.welcome, .apps, .route, .routeResults]
            let nav = glasses.nav
            Task {
                await nav.search(dest)
                guard let p = nav.results.first else { refresh(); return }
                nav.destination = p
                stack = [.welcome, .apps, .route, .routeMode]
                let kind: RouteKind = how == "transit" ? .transit : how == "bike" ? .bike : how == "drive" ? .drive : .walk
                if kind == .transit || kind == .bike {
                    stack.append(.transitOptions)
                    refresh()
                    await nav.planTransit(to: p, bike: kind == .bike)
                    if let o = nav.options.first { nav.startTransit(o, to: p); showNav() } else { refresh() }
                } else {
                    refresh()
                    await nav.startApple(to: p, drive: kind == .drive)
                    if nav.running { showNav() } else { refresh() }
                }
            }
        case let .setSetting(name, value):
            let v = value.lowercased()
            if name == "notifications" {
                glasses.notificationsOn = v.hasPrefix("on") || v == "true" || v == "yes"
                glasses.applyNotifications()
            } else if name == "reading_mode" {
                glasses.readMode = v.hasPrefix("scroll") ? "scroll" : "page"
                text = nil
            }
        }
    }

    // MARK: writing a prompt (voice / phone keyboard)

    private func startCompose(_ mode: Compose.Mode, pc: String, session: String) {
        let title = glasses.computers.claudeSessions.first { $0.id == session }?.title ?? newTitles[session] ?? "Claude"
        glasses.compose = Compose(title: title, mode: mode, pc: pc, session: session)
        kbGroup = nil
        kbSel = 0
        if mode == .voice { glasses.startListening() }
        if mode == .phone { PhoneNotify.typePrompt(title) }
        render()
    }

    /// Write a message for a ChatGPT chat (nil = a new chat): glasses keyboard (with TYPE ON PHONE) or voice.
    private func startChatCompose(_ mode: Compose.Mode, chat: String?) {
        let title = chat.flatMap { library.convo($0)?.title } ?? "NEW CHAT"
        glasses.compose = Compose(title: title, mode: mode, pc: "", session: "", chat: chat, newChat: chat == nil)
        kbGroup = nil
        kbSel = 0
        if mode == .voice { glasses.startListening() }
        render()
    }

    /// The phone keyboard or the speech recognizer changed the text.
    func composeChanged() {
        guard active else { return }
        render()
    }

    // The glasses keyboard (from the Even Hub Ghost): a list you move through with swipes and pick with a tap.
    // Letters come in groups (tap a group, then a letter); word suggestions; "Type on phone" switches to the phone.
    private static let kbGroups = ["abcde", "fghij", "klmno", "pqrst", "uvwxyz", "?.,!'-", "0123456789"]
    private static let kbDict = ("what is this the a an and are any can could do does how i in it me my of on or please say says " +
        "should tell that to translate when where which who why will with you your mean means explain simply today tomorrow " +
        "time meeting note remind read see answer question problem help need trading trade market news price risk summary " +
        "write message idea ideas good best more less about from for have has was were fix build check run open file code " +
        "test commit push glasses ghost claude change add remove make show").split(separator: " ").map(String.init)
    private var kbGroup: String?
    private var kbSel = 0

    private func kbItems(_ c: Compose) -> [ListItem] {
        if let g = kbGroup {
            return g.map { ch in ListItem(label: String(ch)) { [unowned self] in kbType(String(ch)) } }
                + [ListItem(label: "‹ letter groups") { [unowned self] in kbGroup = nil; kbSel = 0 }]
        }
        var out: [ListItem] = []
        let draft = c.text
        if !draft.trimmingCharacters(in: .whitespaces).isEmpty { out.append(ListItem(label: "SEND") { [unowned self] in sendCompose() }) }
        out.append(ListItem(label: "TYPE ON PHONE") { [unowned self] in
            glasses.compose?.mode = .phone
            PhoneNotify.typePrompt(glasses.compose?.title ?? "")
        })
        for w in kbSuggest(draft) {
            out.append(ListItem(label: "word: " + w) { [unowned self] in kbInsertWord(w) })
        }
        for g in Self.kbGroups {
            out.append(ListItem(label: g.map(String.init).joined(separator: " ")) { [unowned self] in kbGroup = g; kbSel = 0 })
        }
        out.append(ListItem(label: "space") { [unowned self] in glasses.compose?.text += " " })
        out.append(ListItem(label: "delete") { [unowned self] in _ = glasses.compose?.text.popLast() })
        return out
    }

    private func kbStartOfSentence(_ d: String) -> Bool {
        let t = d.trimmingCharacters(in: .whitespaces)
        return t.isEmpty || t.last.map { ".?!".contains($0) } == true
    }

    private func kbType(_ ch: String) {
        guard let d = glasses.compose?.text else { return }
        glasses.compose?.text = d + (kbStartOfSentence(d) ? ch.uppercased() : ch)
        kbGroup = nil
        kbSel = 0
    }

    private func kbSuggest(_ draft: String) -> [String] {
        if draft.trimmingCharacters(in: .whitespaces).isEmpty { return ["What", "How", "Explain"] }
        let part = draft.split(separator: " ", omittingEmptySubsequences: false).last.map(String.init)?.lowercased() ?? ""
        if part.isEmpty { return ["the", "this", "it"] }
        return Array(Self.kbDict.filter { $0.hasPrefix(part) && $0 != part }.prefix(3))
    }

    private func kbInsertWord(_ w: String) {
        guard let d = glasses.compose?.text else { return }
        let part = d.split(separator: " ", omittingEmptySubsequences: false).last.map(String.init) ?? ""
        let before = String(d.dropLast(part.count))
        let word = kbStartOfSentence(before) ? w.prefix(1).uppercased() + w.dropFirst() : w
        glasses.compose?.text = before + word + " "
        kbSel = 0
    }

    private func composeAction(_ action: String, gesture: String) {
        guard var c = glasses.compose else { return }
        if c.mode == .glasses && !c.listening {
            let list = kbItems(c)
            switch action {
            case "down": kbSel = (kbSel + 1) % max(1, list.count)
            case "up": kbSel = (kbSel - 1 + list.count) % max(1, list.count)
            case "select": list[safe: min(kbSel, list.count - 1)]?.act()
            case "back":
                if kbGroup != nil { kbGroup = nil; kbSel = 0 }
                else if !c.text.isEmpty { _ = glasses.compose?.text.popLast() }
                else { glasses.cancelCompose() }
            case "hold":
                glasses.startListening()
            default: break
            }
            render()
            return
        }
        switch action {
        case "hold":
            c.mode = .voice
            glasses.compose = c
            glasses.startListening()
        case "release":
            glasses.stopListening()
            if c.boss || c.todo || c.route || c.timer || c.alarm {
                Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 1_200_000_000)   // let the final words arrive
                    guard let self, let now = self.glasses.compose, now.boss || now.todo || now.route || now.timer || now.alarm, !now.listening else { return }
                    self.sendCompose()
                }
            }
        case "select":
            if c.listening { glasses.stopListening() } else { sendCompose() }
        case "back":
            glasses.cancelCompose()
        default:
            break
        }
        render()
    }

    /// Send what was written to Claude on that computer; the answer appears in the conversation.
    func sendCompose() {
        guard let c = glasses.compose else { return }
        let text = c.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        glasses.cancelCompose()
        if c.boss { askBoss(text); return }
        if c.timer {
            if let s = Timers.parseDuration(text) { glasses.timers.startTimer(seconds: s); sel[Screen.timer.key] = 0; render() }
            else { ring("TIMER", "Didn't get a length: \"\(text)\". Say e.g. 25 minutes.") }
            return
        }
        if c.alarm {
            if let p = Timers.parseAlarm(text) { glasses.timers.addAlarm(hour: p.hour, minute: p.minute, label: p.label, repeats: p.repeats, day: p.day); render() }
            else { ring("REMINDER", "Didn't get a time: \"\(text)\". Say e.g. 2pm gym or 7:00 run every day.") }
            return
        }
        if c.todo {
            glasses.todos.add(text)
            render()
            return
        }
        if c.route {
            sel[Screen.routeResults.key] = 0
            if screen != .routeResults { stack.append(.routeResults) }
            refresh()
            Task { await glasses.nav.search(text) }
            return
        }
        if c.chat != nil || c.newChat {   // a plain ChatGPT message (no Ghost tools)
            library.send(text, photos: [], in: c.chat)
            return
        }
        if let path = c.startIn {
            if text.lowercased().hasPrefix("claude") { runClaudeStart(pc: c.pc, path: path) }
            else { startError = "Only \"claude ...\" can be started from here (for now)."; render() }
            return
        }
        Task {
            if let error = await glasses.computers.sendClaude(pc: c.pc, session: c.session, text: text) {
                glasses.computers.claudeError = error
            }
            self.text = nil
            render()
        }
    }

    /// Long press while reading: your ">>" markers (a chat: newest message). The cursor starts at where you are.
    private func openReadingMenu(_ t: TextView) {
        var items: [ListItem] = []
        var title = "READING"
        if case .convo = t.screen {
            title = "CHAT"
            items.append(ListItem(label: "Newest message") { [unowned self] in
                t.top = scrollMode ? t.newest : t.pages[Paging.pageOf(t.pages, line: t.newest)]
                moved(t)
            })
        }
        var s = 0
        if case .reader = t.screen {
            title = "CHAPTERS"
            let current = Self.textSizes.first { $0.id == glasses.docTextSize }?.label ?? "Normal"
            items.append(ListItem(label: "TEXT SIZE: " + current.uppercased() + (scrollMode && current != "Normal" ? " (PAGES ONLY)" : "") + "  ▸") {
                [unowned self] in openTextSizeMenu()
            })
        }
        for j in (t.jumps.isEmpty ? t.chapters : t.jumps) {
            items.append(ListItem(label: j.label) { [unowned self] in
                t.top = scrollMode ? j.line : t.pages[Paging.pageOf(t.pages, line: j.line)]
                moved(t)
            })
            if j.line <= t.top { s = items.count - 1 }
        }
        if items.isEmpty { items.append(ListItem(label: "(no chapters or \">>\" lines in this file)") {}) }
        menu = Menu(title: title, items: items, sel: s)
        render()
    }

    /// The documents' text size (Normal = the glasses' font, instant; the others are pictures, slower page turns).
    private func openTextSizeMenu() {
        let items = Self.textSizes.map { size in
            ListItem(label: (size.id == glasses.docTextSize ? "● " : "○ ") + size.label
                     + (size.px > 0 ? "  (\(Int(size.px)) px, picture)" : "  (glasses font)")) { [unowned self] in
                glasses.docTextSize = size.id
                text = nil
                glasses.note("documents: text size \(size.id)")
            }
        }
        let s = Self.textSizes.firstIndex { $0.id == glasses.docTextSize } ?? 0
        DispatchQueue.main.async { [weak self] in   // after the chapters menu has closed
            self?.menu = Menu(title: "TEXT SIZE", items: items, sel: s)
            self?.refresh()
        }
    }

    // The G2 firmware sometimes closes our screen by itself (`system_exit`). The SDK only marks the page dead,
    // so we draw again, which recreates it. Guard: one redraw per 1.5 s, and stop after 5 exits in 30 s.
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
            guard let self, !Task.isCancelled, self.active, !self.switching else { return }
            self.glasses.note("lens: nudge after system_exit")
            self.sender.nudge(self.layout == .home ? "wtext" : "head")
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
                if changed && layout == .home { render() }
            } catch {
                glasses.note("weather failed: \(error.localizedDescription)")
                weatherFetched = nil
            }
        }
    }

    // MARK: drawing

    private func tick() {
        guard active else { return }
        refreshWeather()
        let off = glasses.displayOff
        // only the Welcome screen goes to sleep; inside any app the lens stays on (Taki, 2026-11-28).
        // Timer / Reminders may sleep too (0.31.0): the countdown shows under the sleep clock.
        let sleepy = screen == .welcome || screen == .timer || screen == .alarms
        let reading = !sleepy || menu != nil || bossPanel != nil || alert != nil
        if off > 0, !asleep, !switching, !reading, glasses.compose == nil, Date().timeIntervalSince(lastTouch) > Double(off) {
            asleep = true
            glasses.note("lens: sleep mode after \(off) s")
            refresh()
            return
        }
        let counting = glasses.timers.timer != nil
        if asleep {   // sleep mode: only the clock changes, once a minute (+ the timer every second while it runs)
            if Self.clock() != shownMinute || counting { render() }
            return
        }
        if counting, alert == nil, menu == nil, bossPanel == nil, glasses.compose == nil,
           screen == .welcome || screen == .timer {   // the countdown: a text update per second
            render()
            return
        }
        if Self.clock() != shownMinute {   // once a minute (each clock picture takes ~1-3 s)
            glasses.calendar.reload()
            render()
        }
    }

    /// Show the current screen; switches layout (one page reset) when needed.
    private func refresh() {
        guard active else { return }
        let need = layoutFor(screen)
        if !screen.isFull { text = nil }
        if case let .trading(id) = screen { glasses.computers.watchTrading(id) } else { glasses.computers.watchTrading(nil) }
        if case let .folders(pc, path) = screen { Task { await glasses.computers.loadFolder(pc: pc, path: path) } }
        switch screen {
        case let .claudes(pc): glasses.computers.watchClaude(pc: pc, session: nil)
        case let .claude(pc, s): glasses.computers.watchClaude(pc: pc, session: s)
        default: glasses.computers.watchClaude(pc: nil, session: nil)
        }
        let wantCapture = needsCapture(need)
        guard need != layout || wantCapture != captureOn else { render(); return }
        guard !switching else { return }
        switching = true
        layout = need
        captureOn = wantCapture
        let capture = wantCapture ? "text" : nil
        glasses.note("lens: layout \(need == .full ? "full" : "home")\(capture != nil ? " (scroll)" : "")")
        Task {
            await glasses.sdk.ghostResetPage(captureElementId: capture)
            sender.invalidate()
            switching = false
            // the screen may have changed while the page was reset
            if layoutFor(screen) != layout || needsCapture(layout) != captureOn { refresh() } else { render() }
        }
    }

    /// Scroll mode hands the touches to the text box (the glasses scroll it themselves), but ONLY while reading:
    /// lists, the keyboard and menus need every swipe (in 0.17.0 the folder list scrolled as a whole and the ▶
    /// moved late). Changing this needs a page reset (a short blink).
    private var captureOn = false
    private func needsCapture(_ layout: Layout) -> Bool {
        // The chapters menu of a document stays in the scrolling (touch) box: it's never more than fits (8 lines), so
        // every swipe still comes through, and opening it is a plain text update instead of a page rebuild (Taki: "make
        // it instant", 0.19.2). Other overlays (keyboard, boss panel) still switch the touch box.
        // (0.25.0: the chapters menu no longer stays in the touch box: the glasses animate that box on every swipe, so
        // the list jumped while choosing. In Scroll mode it costs one page switch; Pages mode is instant.)
        guard layout == .full || layout == .reading, scrollMode, glasses.compose == nil, menu == nil, bossPanel == nil else { return false }
        switch screen {
        case .reader, .convo, .claude: return true
        default: return false
        }
    }

    private func render() {
        guard active, !switching else { return }
        // the keyboard / a menu opened or closed over a reading screen in Scroll mode: switch the touch box first
        if needsCapture(layout) != captureOn || layoutFor(screen) != layout { refresh(); return }
        let els = elements()
        glasses.lensPreview = els            // the phone's live preview
        glasses.computers.sendLens(els)      // and Ghost PC's
        guard let frame = sender.diff(els) else { return }
        let ids = frame.elements.compactMap { $0["id"] as? String }.joined(separator: ",")
        LogFile.append("scene \(screen.key): [\(ids)]" + (frame.removed.isEmpty ? "" : " removed \(frame.removed)") + (frame.replay ? " REPLAY" : ""))
        glasses.sdk.displayScene(appId: "ghost", elements: frame.elements, removed: frame.removed, replay: frame.replay)
    }

    private func elements() -> [LensElement] {
        // Display off (0.26.2): the SAME page with empty boxes and black pictures. A separate empty page made the G2
        // close Ghost's page (system_exit), and then touches went to the glasses' system: only the phone could wake it.
        let base = baseElements()
        if let a = alert, layout == .full {
            let clock = Self.clock()
            var lines = [""]
            for l in a.lines { lines += Glyph.wrap(l, maxW: Self.fullWrapW) }
            lines = Array(lines.prefix(Self.fullLines - 2)) + ["", "TAP: OK"]
            return base.map { el in
                switch el.id {
                case "head": return el.withText(Glyph.spread(a.title, clock, Self.fullWrapW))
                case "text": return el.withText(lines.joined(separator: "\n"))
                default: return el
                }
            }
        }
        guard !overlayOff, bossPanel != nil || glasses.compose?.boss == true else { return base }
        let clock = Self.clock()
        return base.map { el in
            switch (layout, el.id) {
            case (.home, "body"): return el.withText(bossLines(5, Self.homeWrapW).joined(separator: "\n"))
            case (.full, "head"), (.split, "head"): return el.withText(Glyph.spread("GHOST", clock, Self.fullWrapW))
            case (.full, "text"): return el.withText(bossLines(Self.fullLines, Self.fullWrapW).joined(separator: "\n"))
            case (.reading, "text"): return el.withText(bossLines(Self.readLines, Self.readWrapW).joined(separator: "\n"))
            case (.split, "left"): return el.withText(bossLines(Self.fullLines, Self.leftW).joined(separator: "\n"))
            case (.split, "right"): return el.withText(" ")
            default: return el
            }
        }
    }

    private func baseElements() -> [LensElement] {
        let clock = Self.clock()
        shownMinute = clock
        switch layout {
        case .full: return fullElements(clock: clock)
        case .split: return splitElements(clock: clock)
        case .home: return homeElements(clock: clock)
        case .picture: return pictureElements(clock: clock)
        case .reading: return readingElements(clock: clock)
        // SLEEP MODE (0.26.4, Taki chose it): only a small clock in the top right corner. The visible clock keeps the
        // page "not empty" (a fully empty page made the G2 close Ghost: system_exit). Updated once a minute (text only).
        // 0.31.0: a running timer counts down under the clock ("T-19:42"), a text update per second.
        case .off:
            let t = glasses.timers.timerLeft.map { "\n" + "T-" + Timers.countdown($0) } ?? ""
            return [.text("sleep", 472, 4, 104, 72, clock + t)]
        case .nav: return navElements(clock: clock)
        }
    }

    /// READING layout: one full-screen text box. Pages: 10 lines, the page number right-aligned on the last line only
    /// when it fits there (it never takes a line of text). Scroll: a long part the glasses scroll themselves.
    private func readingElements(clock: String) -> [LensElement] {
        var body = ""
        if let m = menu {
            let s = min(m.sel, max(0, m.items.count - 1))
            body = ([Glyph.spread(m.title, clock, Self.readWrapW)]
                    + listLines(m.items.map(\.label), key: "menu", sel: s, visible: Self.readLines - 1, width: Self.readWrapW))
                .joined(separator: "\n")
        } else if let t = currentText() {
            if scrollMode {
                t.top = min(t.top, max(0, t.lines.count - 1))
                body = t.lines.isEmpty ? "" : t.lines[t.top ..< partEnd(t, from: t.top)].joined(separator: "\n")
            } else {
                let p = Paging.pageOf(t.pages, line: t.top)
                let from = min(t.pages[p], t.lines.count)
                let to = min(p + 1 < t.pages.count ? t.pages[p + 1] : t.lines.count, from + Self.readLines)
                var lines = Array(t.lines[from ..< max(from, to)])
                while lines.count < Self.readLines { lines.append("") }
                let mark = "\(p + 1)/\(t.pages.count)"
                let last = lines[Self.readLines - 1]
                if Glyph.width(last) + Glyph.width(mark) + 24 <= Self.readWrapW {
                    lines[Self.readLines - 1] = last.isEmpty
                        ? String(repeating: " ", count: max(1, (Self.readWrapW - Glyph.width(mark)) / max(1, Glyph.width(" ")))) + mark
                        : Glyph.spread(last, mark, Self.readWrapW)
                }
                body = lines.joined(separator: "\n")
            }
            body = body.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
        }
        return [.text("text", 0, 0, 576, 288, body.isEmpty ? " " : body)]
    }

    /// PICTURE layout: the head line (text) + the page as one 400x200 picture in the middle of the lens.
    private func pictureElements(clock: String) -> [LensElement] {
        guard case let .reader(id) = screen, let t = currentText(), let px = t.picturePx else {
            return [.text("head", 0, 0, 576, 40, " ")]
        }
        let p = Paging.pageOf(t.pages, line: t.top)
        let from = min(t.pages[p], t.lines.count)
        let to = min(p + 1 < t.pages.count ? t.pages[p + 1] : t.lines.count, from + t.perPage)
        let lines = Array(t.lines[from ..< max(from, to)])
        let head = Glyph.spread(library.doc(id)?.name ?? "", "\(p + 1)/\(t.pages.count)  \(clock)", Self.fullWrapW)
        return [
            .text("head", 0, 0, 576, 40, head),
            .image("page", Self.picX, Self.picY, Self.picW, Self.picH, key: "\(id)|\(glasses.docTextSize)|\(p)",
                   png: LensArt.textPage(lines, px: px, w: Self.picW, h: Self.picH)),
        ]
    }

    /// FULL layout: head line + 8 lines of text (Pages), or a long part the glasses scroll themselves (Scroll).
    private func fullElements(clock: String) -> [LensElement] {
        var head = ""
        var body = ""
        if glasses.compose == nil, menu == nil, case let .folders(pc, path) = screen {
            let list = items(for: screen)
            let s = min(sel[screen.key] ?? 0, max(0, list.count - 1))
            let name = glasses.computers.computer(pc)?.name.uppercased() ?? "PC"
            head = Glyph.spread(path.isEmpty ? "NEW CLAUDE · " + name + " · THIS PC" : Glyph.tail(path, 380), clock, Self.fullWrapW)
            body = listLines(list.map(\.label), key: screen.key, sel: s, visible: Self.fullLines, width: Self.fullWrapW).joined(separator: "\n")
        } else if glasses.compose == nil, menu == nil, case let .claudeStart(_, path) = screen {
            let list = items(for: screen)
            let s = min(sel[screen.key] ?? 0, max(0, list.count - 1))
            head = Glyph.spread("NEW CLAUDE · " + Self.folderName(path), clock, Self.fullWrapW)
            var lines = [Glyph.fit("cd " + path, Self.fullWrapW), "> claude --dangerously-skip-permissions", ""]
            if let e = startError { lines.append(Glyph.fit(e, Self.fullWrapW)) }
            if let st = startState, !st.trusted { lines.append("Do you trust the files in this folder?") }
            body = (lines + listLines(list.map(\.label), key: screen.key, sel: s, visible: Self.fullLines - lines.count,
                                      width: Self.fullWrapW)).joined(separator: "\n")
        } else if let c = glasses.compose, c.mode == .glasses, !c.listening {
            head = Glyph.spread("PROMPT → " + c.title, clock, Self.fullWrapW)
            let typed = "> " + Glyph.tail(c.text, Self.fullWrapW - 30) + "_"
            let list = kbItems(c)
            kbSel = min(kbSel, max(0, list.count - 1))
            body = ([typed] + listLines(list.map(\.label), key: "kb", sel: kbSel, visible: Self.fullLines - 1, width: Self.fullWrapW))
                .joined(separator: "\n")
        } else if let c = glasses.compose {
            head = Glyph.spread("PROMPT → " + c.title, clock, Self.fullWrapW)
            let wrapped = Glyph.wrap(c.text.isEmpty ? (c.mode == .voice ? "(speak now)" : "(type on your phone)") : c.text,
                                     maxW: Self.fullWrapW)
            let status = c.listening ? "LISTENING...   RELEASE / TAP: STOP"
                : c.mode == .phone ? "TYPING ON THE PHONE...   TAP: SEND   DOUBLE TAP: CANCEL"
                : "TAP: SEND   HOLD: SPEAK   DOUBLE TAP: CANCEL"
            body = (wrapped.suffix(Self.fullLines - 2) + ["", status]).joined(separator: "\n")
        } else if let m = menu {
            head = Glyph.spread(m.title, clock, Self.fullWrapW)
            body = listLines(m.items.map(\.label), key: "menu", sel: m.sel, visible: Self.fullLines, width: Self.fullWrapW)
                .joined(separator: "\n")
        } else if let t = currentText() {
            let title: String
            switch t.screen {
            case let .reader(id): title = library.doc(id)?.name ?? ""
            case let .convo(id): title = library.convo(id)?.title ?? ""
            case let .claude(pc, s):
                let c = glasses.computers
                title = "CLAUDE · " + (c.claudeSessions.first { $0.id == s }?.title ?? newTitles[s] ?? c.computer(pc)?.name ?? "")
                    + (c.claudeBusy ? " ●" : "")
            default: title = ""
            }
            let pos: String
            if scrollMode {
                t.top = min(t.top, max(0, t.lines.count - 1))
                body = t.lines.isEmpty ? "" : t.lines[t.top ..< partEnd(t, from: t.top)].joined(separator: "\n")
                pos = "\(t.lines.isEmpty ? 0 : Int((Double(t.top) / Double(t.lines.count) * 100).rounded()))%"
            } else {
                let p = Paging.pageOf(t.pages, line: t.top)
                let from = min(t.pages[p], t.lines.count)
                let to = min(p + 1 < t.pages.count ? t.pages[p + 1] : t.lines.count, from + Self.fullLines)
                body = t.lines[from ..< max(from, to)].joined(separator: "\n")
                pos = "\(p + 1)/\(t.pages.count)"
            }
            head = Glyph.spread(title, "\(pos)  \(clock)", Self.fullWrapW)
            body = body.replacingOccurrences(of: "\\n+$", with: "", options: .regularExpression)
        }
        return [
            .text("head", 0, 0, 576, 40, head.isEmpty ? " " : head),
            .text("text", 0, 40, 576, 248, body.isEmpty ? " " : body),
        ]
    }

    /// SPLIT layout (TradingBuddy live): head + market conditions on the left + live P&L on the right.
    /// Ghost PC on that computer reads the journal's Market Conditions card (once a minute) and NinjaTrader's
    /// TradingBuddy add-on files (up to 4x a second in a trade). Ghost asks every second.
    ///   TRADING · BOSS                                   NT LIVE  20:45
    ///   BIAS      SHORT (-4)          |  MNQ SHORT 2 @26330.25
    ///   REGIME    TRENDING            |  +$185  +1.2R
    ///   HTF BIAS  BEARISH             |  SL 26345  TP 26290
    ///   ATR       SLOW · 63.3         |  SIM101            $0
    ///   NEWS      NONE NEAR           |  FUNDED 02       -$333
    ///   HTF REG   RANGING             |
    ///   VOL       EXTREME (VIX 26.8)  |  LOCKED: Regime RANGING...
    private static let leftW = 284
    private static let rightW = 262

    private func splitElements(clock: String) -> [LensElement] {
        guard case let .trading(id) = screen else {
            return [.text("head", 0, 0, 576, 40, " "), .text("left", 0, 40, 300, 248, " "), .text("right", 300, 40, 276, 248, " ")]
        }
        let t = tradingColumns(id, clock: clock)
        return [
            .text("head", 0, 0, 576, 40, t.head),
            .text("left", 0, 40, 300, 248, t.left.isEmpty ? " " : t.left),
            .text("right", 300, 40, 276, 248, t.right.isEmpty ? " " : t.right),
        ]
    }

    /// 0 = LIVE (conditions + P&L), 1 = EVAL & NEWS. Swipe switches.
    private var tradingPage = 0

    private func tradingColumns(_ id: String, clock: String) -> (head: String, left: String, right: String) {
        let pcs = glasses.computers
        let name = pcs.computer(id)?.name.uppercased() ?? "PC"
        guard let snap = pcs.trading else {
            return (Glyph.spread("TRADING · " + name, clock, Self.fullWrapW), pcs.tradingError ?? "Loading...", "")
        }
        func money(_ v: Double) -> String {
            let s = String(format: "%.2f", abs(v)).replacingOccurrences(of: ".00", with: "")
            return (v < 0 ? "-$" : v > 0 ? "+$" : "$") + s
        }
        if tradingPage == 1 { return evalAndNews(snap, name: name, clock: clock, money: money) }
        func price(_ v: Double) -> String { String(format: "%g", v) }
        func up(_ s: String?) -> String { (s ?? "?").uppercased() }

        // LEFT: the Market Conditions card, written out (the five Taki checks first).
        var left: [String] = []
        if let c = snap.card {
            func row(_ label: String, _ value: String) -> String {
                Glyph.fit(label + String(repeating: " ", count: max(1, (92 - Glyph.width(label)) / max(1, Glyph.width(" ")))) + value, Self.leftW)
            }
            let bias = c.bias == nil || c.bias == "none" ? "NO BIAS" : up(c.bias)
            left.append(row("BIAS", bias + (c.net.map { " (\($0 > 0 ? "+" : "")\($0))" } ?? "")))
            left.append(row("REGIME", up(c.regime)))
            left.append(row("HTF BIAS", up(c.htf)))
            left.append(row("ATR", up(c.speed) + (c.atr.map { " · " + String(format: "%.1f", $0) } ?? "")))
            left.append(row("HTF REG", up(c.htfRegime)))
            left.append(row("VOL", up(c.vol) + (c.vix.map { " (VIX " + String(format: "%g", $0) + ")" } ?? "")))
            if let age = c.ageSeconds, age > 180 {
                left.append("OLD: card from \(c.local?.suffix(5) ?? "?")")
            } else {
                // TradingBuddy's "How the day started": the open vs yesterday's value area.
                let day: String
                switch c.dayStart {
                case "above value": day = "ABOVE VAH"
                case "below value": day = "BELOW VAL"
                case "inside value": day = "BETWEEN VAH-VAL"
                default: day = up(c.dayStart)
                }
                left.append(row("DAY", day))
            }
        } else {
            left = ["No conditions yet:", "open TradingBuddy", "(Market Conditions", "recorder) on " + name.capitalized + "."]
        }

        // RIGHT: open trade(s), then each account once, then the lock once.
        var right: [String] = []
        for t in snap.open.prefix(2) {
            let root = (t.instrument ?? "").components(separatedBy: " ").first ?? ""
            right.append(Glyph.fit("\(root) \(up(t.direction)) \(t.qty) @\(price(t.avgEntry))", Self.rightW))
            right.append("\(money(t.net))  \(String(format: "%+.1fR", t.r))")
            var sl: [String] = []
            if let s = t.stop { sl.append("SL \(price(s))") }
            if let g = t.target { sl.append("TP \(price(g))") }
            if !sl.isEmpty { right.append(Glyph.fit(sl.joined(separator: "  "), Self.rightW)) }
        }
        if snap.open.isEmpty { right.append(snap.ninjaTrader == "running" ? "FLAT" : "NINJATRADER CLOSED") }
        for a in snap.accounts.prefix(4) {
            let short = a.name.replacingOccurrences(of: "50k ", with: "").replacingOccurrences(of: "Lucid ", with: "").uppercased()
            right.append(Glyph.spread(Glyph.fit(short, 150), money(a.today), Self.rightW))
        }
        let lock = snap.accounts.compactMap(\.locked).first
        // Strategy fit, in TradingBuddy's words (marketVerdict.ts / tradeMarket.ts).
        var fit: String?
        switch snap.card?.fit {
        case "compatible": fit = "FIT: COMPATIBLE"
        case "mixed": fit = "FIT: MIXED"
        case "poor": fit = "FIT: POOR FIT"
        case "unconfigured": fit = "FIT: NOT SET"
        case nil: fit = nil
        default: fit = "FIT: UNKNOWN"
        }
        let reserve = Self.fullLines - (fit == nil ? 2 : 3)
        if right.count > reserve { right = Array(right.prefix(reserve)) }
        right.append("")
        right.append(Glyph.fit(lock.map { "LOCKED: " + $0 } ?? (snap.accounts.isEmpty ? "" : "READY"), Self.rightW))
        if let fit { right.append(fit) }

        let status = snap.ninjaTrader == "running" ? "NT LIVE" : "NT OFF"
        return (Glyph.spread("TRADING · " + name + "  1/2", status + "  " + clock, Self.fullWrapW),
                left.prefix(Self.fullLines).joined(separator: "\n"),
                right.prefix(Self.fullLines).joined(separator: "\n"))
    }

    /// Page 2: TradingBuddy's news panel for today (left) and its eval panel per account (right).
    ///   16:00 !! USD CPI m/m        |  DAILY 16          PASSED
    ///   ALL DAY  USD Bank Holiday   |    DD $2,924  DAY $1,200
    private func evalAndNews(_ snap: TradingSnapshot, name: String, clock: String, money: (Double) -> String)
        -> (head: String, left: String, right: String) {
        func dollars(_ v: Double) -> String { "$" + String(format: "%.0f", v.rounded()) }
        var left = ["NEWS TODAY"]
        let news = snap.news ?? []
        if news.isEmpty { left.append("No High / Medium news.") }
        for n in news {
            let mark = n.impact == "High" ? "!! " : n.impact == "Medium" ? "!  " : ""
            let when = n.time == "ALL DAY" ? "ALL DAY " : n.time + " "
            left.append(Glyph.fit((n.past ? "· " : "") + when + mark + n.country + " " + n.title, Self.leftW))
        }
        if left.count > Self.fullLines {   // keep the upcoming ones when the day is full
            let upcoming = news.enumerated().filter { !$0.element.past }.map(\.offset)
            let skip = max(0, min(upcoming.first ?? 0, left.count - Self.fullLines))
            left = ["NEWS TODAY"] + Array(left.dropFirst(1 + skip))
        }

        var right: [String] = []
        for a in snap.accounts {
            guard let e = a.eval else { continue }
            let short = a.name.replacingOccurrences(of: "50k ", with: "").replacingOccurrences(of: "Lucid ", with: "").uppercased()
            let state = e.blown ? "BLOWN" : e.passed ? "PASSED" : e.phase == "funded" ? "FUNDED"
                : e.toPass.map { "TO PASS " + dollars($0) } ?? "EVAL"
            right.append(Glyph.spread(Glyph.fit(short, 130), state, Self.rightW))
            var line: [String] = []
            if let dd = e.drawdownLeft { line.append("DD " + dollars(dd)) }
            if let d = e.dailyLeft { line.append("DAY " + dollars(d)) }
            if let lim = e.consistencyLimit { line.append("BEST " + dollars(e.bestDay) + "/" + dollars(lim) + (e.consistencyWarning ? "!" : "")) }
            right.append(Glyph.fit("  " + line.joined(separator: "  "), Self.rightW))
        }
        if right.isEmpty { right = ["No eval / funded", "settings in TradingBuddy", "for these accounts."] }
        let status = snap.ninjaTrader == "running" ? "NT LIVE" : "NT OFF"
        return (Glyph.spread("TRADING · " + name + "  2/2", status + "  " + clock, Self.fullWrapW),
                left.prefix(Self.fullLines).joined(separator: "\n"),
                right.prefix(Self.fullLines).joined(separator: "\n"))
    }

    /// HOME layout: status strip (always the same boxes) + a 5-line body that changes with the screen.
    private func homeElements(clock: String) -> [LensElement] {
        let g2 = glasses.info.battery.map { "\($0)%" + (glasses.info.charging ? "+" : "") } ?? "?"
        var body: [String]
        switch screen {
        case .welcome:
            // Left: batteries. Right: the computers reachable over Tailscale right now (Ghost PC answering).
            // (A notifications window isn't possible: iOS gives notification content only to the glasses.)
            let pcs = glasses.computers
            let online = pcs.list.filter { pcs.online[$0.id] == true }.map { $0.name.uppercased() }
            let tailscale = "TAILSCALE: " + (online.isEmpty ? "NO PC" : online.joined(separator: ", "))
            // Left: the next calendar events. Right: Tailscale, glasses, phone (Taki, 2026-11-27).
            // + the R1 ring's battery next to the phone's, once the ring is connected (Taki, 2026-11-29)
            // RING only with a real number (the glasses don't pass the ring's battery on; the phone's own ring link is unfinished)
            let ring = glasses.info.ringBattery.map { "   RING \($0)%" } ?? ""
            let right = [Glyph.fit(tailscale, 220), "GLASSES \(g2)", Glyph.fit("PHONE \(Self.phoneBattery())" + ring, 230)]
            let events = glasses.calendar.lines(max: 3)
            body = (0 ..< 3).map { i in
                let left = Glyph.fit(i < events.count ? events[i] : "", Self.homeWrapW - 236)
                return Glyph.spread(left.isEmpty ? " " : left, right[i], Self.homeWrapW)
            }
            // line 4: the running timer and the next alarm (0.31.0)
            let timers = glasses.timers
            let tLine = timers.timerLeft.map { "TIMER " + Timers.countdown($0) } ?? ""
            let aLine = timers.alarms.first.map { Glyph.fit("NEXT " + Timers.when($0) + " " + $0.label.uppercased(), 300) } ?? ""
            body += [tLine.isEmpty && aLine.isEmpty ? "" : Glyph.spread(tLine.isEmpty ? " " : tLine, aLine, Self.homeWrapW), "▼ APPS"]
        case let .pc(id) where glasses.computers.online[id] != true:
            let name = glasses.computers.computer(id)?.name.uppercased() ?? "PC"
            body = [
                "WAITING FOR \(name)...",
                "",
                "Open Ghost PC on that computer",
                "(Tailscale on, on both).",
                "DOUBLE TAP: BACK",
            ]
        case .glassesInfo:
            let i = glasses.info
            body = [
                "BATTERY   " + (i.battery.map { "\($0)%" } ?? "?") + (i.charging ? "  (CHARGING)" : ""),
                "NAME      " + (i.name ?? "?"),
                "FIRMWARE  " + (i.firmware ?? "?"),
                "",
                "TAP: REFRESH   DOUBLE TAP: BACK",
            ]
        default:
            let list = items(for: screen)
            let k = screen.key
            let s = min(sel[k] ?? 0, max(0, list.count - 1))
            body = listLines(list.map(\.label), key: k, sel: s, visible: Self.homeBodyLines, width: Self.homeWrapW)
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
        // "GHOST <version>" in the top right corner of Welcome (the frame box's own first line, pushed right).
        var corner = " "
        if screen == .welcome {
            let v = "GHOST \(ghostVersion)"
            corner = String(repeating: " ", count: max(1, (560 - Glyph.width(v)) / max(1, Glyph.width(" ")))) + v
        }
        return [
            LensElement.text("main", 0, 0, 576, 288, corner).withBorder(2, radius: 12),
            .image("clock", 16, 12, 200, 100, key: clock + date, png: LensArt.clock(clock, date: date, w: 200, h: 100)),
            .image("wicon", 228, 32, 72, 64, key: icon.key, png: icon.png),
            .text("wtext", 308, 34, 258, 92, weatherLines.joined(separator: "\n")),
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

    static func date() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.dateFormat = "EEE d MMM"
        return f.string(from: Date()).uppercased()
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
