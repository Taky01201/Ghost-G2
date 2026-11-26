// What Ghost OS shows on the lens, and how the touchpad moves through it.
// G2 gestures (from the Mentra SDK's G2 driver): single_tap, double_tap, swipe_up, swipe_down,
// plus foreground_enter / foreground_exit / system_exit when the glasses' own system takes or gives back the screen.
//
// Controls everywhere: swipe = move, tap = open / do, double tap = back.
// Text is kept short (few lines) so the glasses never scroll the box themselves.
import Foundation

@MainActor
final class Lens {
    private unowned let glasses: Glasses

    private enum Screen: Equatable {
        case home
        case glassesInfo
        case message(title: String, body: String)
    }

    private struct Item {
        let title: () -> String
        let open: () -> Void
    }

    private var screen: Screen = .home
    private var cursor = 0
    private var active = false
    private var clockTimer: Timer?
    private var shownMinute = ""

    init(glasses: Glasses) {
        self.glasses = glasses
    }

    private lazy var items: [Item] = [
        Item(title: { "Reader  (soon)" }, open: { [unowned self] in
            show(.message(title: "READER", body: "Your documents come here next."))
        }),
        Item(title: { "ChatGPT  (soon)" }, open: { [unowned self] in
            show(.message(title: "CHATGPT", body: "Chat with photos comes after the reader."))
        }),
        Item(title: { [unowned self] in "Notifications: \(glasses.notificationsOn ? "on" : "off")" }, open: { [unowned self] in
            glasses.notificationsOn.toggle()
            glasses.applyNotifications()
            render()
        }),
        Item(title: { "Glasses info" }, open: { [unowned self] in show(.glassesInfo) }),
        Item(title: { "Note on dashboard" }, open: { [unowned self] in
            glasses.setDashboardNote("Ghost OS  \(Self.clock())")
            show(.message(title: "DASHBOARD", body: "Note sent to the glasses' own dashboard\n(the time / date screen). Look there."))
        }),
    ]

    // MARK: lifecycle

    func start() {
        active = true
        screen = .home
        render()
        clockTimer?.invalidate()
        clockTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    func stop() {
        active = false
        clockTimer?.invalidate()
        clockTimer = nil
    }

    func goHome() {
        screen = .home
        render()
    }

    // MARK: input

    func handle(gesture: String) {
        guard active else { return }
        switch (screen, gesture) {
        case (.home, "swipe_down"):
            cursor = min(cursor + 1, items.count - 1)
            render()
        case (.home, "swipe_up"):
            cursor = max(cursor - 1, 0)
            render()
        case (.home, "single_tap"):
            items[cursor].open()
        case (_, "double_tap"):
            goHome()
        case (.glassesInfo, "single_tap"):
            render()   // refresh
        case (.message, "single_tap"):
            goHome()
        case (_, "foreground_enter"):
            render()   // our screen is back after the system took it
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
            self.glasses.note("lens: redraw after system_exit")
            self.render()
        }
    }

    // MARK: drawing

    private func show(_ s: Screen) {
        screen = s
        render()
    }

    private func tick() {
        guard active, screen == .home, Self.clock() != shownMinute else { return }
        render()
    }

    private func render() {
        guard active else { return }
        glasses.show(text(for: screen))
    }

    private func header(_ title: String) -> String {
        var parts = [title, Self.clock()]
        if let b = glasses.info.battery { parts.append("\(b)%\(glasses.info.charging ? "+" : "")") }
        return parts.joined(separator: "   ")
    }

    private func text(for screen: Screen) -> String {
        switch screen {
        case .home:
            shownMinute = Self.clock()
            let rows = items.enumerated().map { i, item in (i == cursor ? "▶ " : "    ") + item.title() }
            return ([header("GHOST"), ""] + rows).joined(separator: "\n")
        case .glassesInfo:
            let i = glasses.info
            let rows = [
                "Battery: " + (i.battery.map { "\($0)%" } ?? "?") + (i.charging ? " (charging)" : ""),
                "Name: " + (i.name ?? "?"),
                "Firmware: " + (i.firmware ?? "?"),
                "",
                "Tap: refresh   Double tap: back",
            ]
            return ([header("GLASSES"), ""] + rows).joined(separator: "\n")
        case let .message(title, body):
            return [header(title), "", body, "", "Tap or double tap: back"].joined(separator: "\n")
        }
    }

    static func clock() -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: Date())
    }
}
