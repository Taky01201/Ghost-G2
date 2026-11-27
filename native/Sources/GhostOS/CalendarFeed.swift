// The next events from the iPhone's own calendars (iCloud, Google, school... whatever the phone shows),
// for the Welcome screen. Read-only; asks for calendar access once.
import EventKit
import Foundation

@MainActor
final class CalendarFeed {
    struct Item: Equatable {
        let start: Date
        let allDay: Bool
        let title: String
    }

    private let store = EKEventStore()
    private(set) var allowed: Bool?
    private(set) var next: [Item] = []
    var onChange: () -> Void = {}

    init() {
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.reload() }
        }
    }

    func requestAccess() {
        if EKEventStore.authorizationStatus(for: .event) == .fullAccess { allowed = true; reload(); return }
        store.requestFullAccessToEvents { [weak self] granted, _ in
            Task { @MainActor in
                self?.allowed = granted
                self?.reload()
            }
        }
    }

    /// Events from now until the end of tomorrow, soonest first (an event already running counts as "now").
    func reload() {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            allowed = EKEventStore.authorizationStatus(for: .event) == .notDetermined ? nil : false
            return
        }
        allowed = true
        let cal = Calendar.current
        let now = Date()
        let end = cal.date(byAdding: .day, value: 2, to: cal.startOfDay(for: now)) ?? now.addingTimeInterval(172_800)
        let predicate = store.predicateForEvents(withStart: now, end: end, calendars: nil)
        let items = store.events(matching: predicate)
            .filter { $0.endDate > now }
            .sorted { $0.startDate < $1.startDate }
            .prefix(6)
            .map { Item(start: $0.startDate, allDay: $0.isAllDay, title: $0.title ?? "(no title)") }
        if items != next {
            next = Array(items)
            onChange()
        }
    }

    /// One line per event: "14:00  Math class", "TMRW 09:00  School", "NOW  Lunch", "ALL DAY  Birthday".
    func lines(max count: Int) -> [String] {
        switch allowed {
        case nil: return ["CALENDAR: allow it on the phone"]
        case false?: return ["CALENDAR: not allowed", "(iPhone Settings → Ghost OS)"]
        default: break
        }
        if next.isEmpty { return ["NO EVENTS TODAY"] }
        let cal = Calendar.current
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return next.prefix(count).map { e in
            let tomorrow = !cal.isDateInToday(e.start) && e.start > Date()
            var when: String
            if e.allDay { when = tomorrow ? "TMRW" : "TODAY" }
            else if e.start <= Date() { when = "NOW" }
            else { when = (tomorrow ? "TMRW " : "") + f.string(from: e.start) }
            return when + "  " + e.title
        }
    }
}
