// Timer + alarms (0.31.0, Taki: "ask ChatGPT to set a timer for 20 min … under the time it displays that timer";
// "set an alarm to 2pm to gym, at 2pm it gives a message I can see whether the glasses are asleep or not").
// - Timer: one at a time. Lens: Apps → Timer (presets, hold = say "25 minutes"), the countdown on Welcome and UNDER THE
//   CLOCK in sleep mode. Phone: Timer app. Ghost (4 taps): "set a timer for 20 minutes".
// - Alarms: one-shot, at the next time it's hh:mm. Lens: Apps → Alarms. Phone: Alarms app. Ghost: "alarm at 2pm, gym".
// - Ringing: Ghost wakes the lens and shows it full screen (tap = OK), AND an iPhone notification is scheduled ahead
//   with iOS, so it also arrives when Ghost OS is suspended / not connected (the glasses show iPhone notifications).
// Saved as timers.json in the app's files.
import Foundation
import UserNotifications

struct GhostTimer: Codable, Equatable {
    var ends: Date
    var seconds: Int
    var label: String
}

/// A reminder (the phone app and the lens call them Reminders from 0.31.0; the code still says alarm).
/// `repeats`: nil = once, "day", "weekdays", "week", "month". `at` = the next time it rings.
struct GhostAlarm: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var at: Date
    var label: String
    var repeats: String? = nil
}

enum Repeat {
    static let all: [(key: String?, name: String)] = [(nil, "Once"), ("day", "Every day"), ("weekdays", "Weekdays (Mon-Fri)"),
                                                     ("week", "Every week"), ("month", "Every month")]
    static func name(_ r: String?) -> String { all.first { $0.key == r }?.name ?? "Once" }
    /// "daily", "every day", "weekly"… (what ChatGPT / Ghost send) → our key.
    static func key(_ s: String?) -> String? {
        switch s?.lowercased().trimmingCharacters(in: .whitespaces) {
        case "day", "daily", "every day", "everyday": "day"
        case "weekdays", "weekday", "workdays": "weekdays"
        case "week", "weekly", "every week": "week"
        case "month", "monthly", "every month": "month"
        default: nil
        }
    }
}

@MainActor
final class Timers: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    @Published private(set) var timer: GhostTimer?
    @Published private(set) var alarms: [GhostAlarm] = []
    /// Ticks every second while a timer runs (the phone's countdown redraws on it).
    @Published private(set) var now = Date()
    var onChange: () -> Void = {}
    /// Something rang: (title, text). The lens shows it.
    var onRing: (String, String) -> Void = { _, _ in }

    private struct Saved: Codable { var timer: GhostTimer?; var alarms: [GhostAlarm] }
    private static let file = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("timers.json")
    private var ticker: Timer?

    override init() {
        super.init()
        if let data = try? Data(contentsOf: Self.file), let s = try? JSONDecoder().decode(Saved.self, from: data) {
            timer = s.timer
            alarms = s.alarms
        }
        UNUserNotificationCenter.current().delegate = self
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.check() }
        }
    }

    // MARK: timer

    var timerLeft: Int? { timer.map { max(0, Int(ceil($0.ends.timeIntervalSince(now)))) } }

    func startTimer(seconds: Int, label: String = "") {
        let s = max(1, min(seconds, 24 * 3600))
        let t = GhostTimer(ends: Date().addingTimeInterval(Double(s)), seconds: s, label: label.trimmingCharacters(in: .whitespaces))
        timer = t
        now = Date()
        Self.schedule(id: "ghost-timer", at: t.ends, title: "TIMER DONE", body: Self.timerName(t))
        save()
    }

    func stopTimer() {
        timer = nil
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["ghost-timer"])
        save()
    }

    /// "20 MIN" / "1 H 30 MIN" / "45 S", plus the label.
    static func timerName(_ t: GhostTimer) -> String {
        let s = t.seconds
        let len = s < 60 ? "\(s) S" : s % 3600 == 0 ? "\(s / 3600) H" : s >= 3600 ? "\(s / 3600) H \(s % 3600 / 60) MIN"
            : s % 60 == 0 ? "\(s / 60) MIN" : "\(s / 60) MIN \(s % 60) S"
        return t.label.isEmpty ? len + " TIMER" : len + " · " + t.label.uppercased()
    }

    /// 19:42 / 1:05:00
    static func countdown(_ s: Int) -> String {
        s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s % 3600 / 60, s % 60) : String(format: "%02d:%02d", s / 60, s % 60)
    }

    // MARK: alarms

    /// The next time at hh:mm (today if still ahead, else tomorrow), or on `day` when given.
    static func nextTime(hour: Int, minute: Int, day: Date? = nil) -> Date {
        let cal = Calendar.current
        var at = cal.date(bySettingHour: hour, minute: minute, second: 0, of: day ?? Date()) ?? Date()
        if day == nil, at <= Date() { at = cal.date(byAdding: .day, value: 1, to: at) ?? at }
        return at
    }

    @discardableResult
    func addAlarm(hour: Int, minute: Int, label: String, repeats: String? = nil, day: Date? = nil) -> GhostAlarm {
        addAlarm(at: Self.nextTime(hour: hour, minute: minute, day: day), label: label, repeats: repeats)
    }

    @discardableResult
    func addAlarm(at: Date, label: String, repeats: String?) -> GhostAlarm {
        var a = GhostAlarm(at: at, label: label.trimmingCharacters(in: .whitespacesAndNewlines), repeats: repeats)
        a.at = Self.firstRing(a)
        if a.repeats != nil { while a.at <= Date() { a.at = Self.step(a) } }
        alarms.append(a)
        alarms.sort { $0.at < $1.at }
        Self.scheduleAlarm(a)
        save()
        return a
    }

    func removeAlarm(_ id: String) {
        alarms.removeAll { $0.id == id }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: Self.notificationIds(id))
        save()
    }

    /// One reminder as ChatGPT / Ghost should read it: "MON-FRI 07:00 Run (weekdays (mon-fri))".
    static func describe(_ a: GhostAlarm) -> String {
        when(a) + " " + (a.label.isEmpty ? "Reminder" : a.label) + (a.repeats == nil ? "" : " (" + Repeat.name(a.repeats).lowercased() + ")")
    }

    /// Set by ChatGPT / Ghost: time "14:00", optional date "2026-12-24", optional repeat "daily"…
    @discardableResult
    func addReminder(time: String, date: String?, repeats: String?, label: String) -> GhostAlarm? {
        guard let t = Self.parseTime(time) else { return nil }
        var day: Date?
        if let d = date?.trimmingCharacters(in: .whitespaces), !d.isEmpty {
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd"
            f.locale = Locale(identifier: "en_US_POSIX")
            day = f.date(from: d)
        }
        return addAlarm(hour: t.hour, minute: t.minute, label: label, repeats: Repeat.key(repeats), day: day)
    }

    /// Ghost's "cancel the gym alarm" / "cancel the 2pm alarm": by label, else by time.
    @discardableResult
    func cancelAlarm(matching q: String) -> Bool {
        let q = q.lowercased().trimmingCharacters(in: .whitespaces)
        let hit = alarms.first { $0.label.lowercased() == q } ?? alarms.first { !$0.label.isEmpty && $0.label.lowercased().contains(q) }
            ?? alarms.first { !$0.label.isEmpty && q.contains($0.label.lowercased()) }
            ?? Self.parseTime(q).flatMap { t in alarms.first { Self.hhmm($0.at) == String(format: "%02d:%02d", t.hour, t.minute) } }
        guard let hit else { return false }
        removeAlarm(hit.id)
        return true
    }

    /// "14:00", "TMRW 07:00", "FRI 18:00", "24 DEC 09:00"; repeating: "DAILY 07:00", "MON-FRI 07:00",
    /// "EVERY MON 18:00", "MONTHLY 15. 09:00".
    static func when(_ a: GhostAlarm) -> String {
        let cal = Calendar.current, d = a.at
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        switch a.repeats {
        case "day": return "DAILY " + hhmm(d)
        case "weekdays": return "MON-FRI " + hhmm(d)
        case "week": f.dateFormat = "EEE"; return "EVERY " + f.string(from: d).uppercased() + " " + hhmm(d)
        case "month": return "MONTHLY \(cal.component(.day, from: d)). " + hhmm(d)
        default: break
        }
        if cal.isDateInToday(d) { return hhmm(d) }
        if cal.isDateInTomorrow(d) { return "TMRW " + hhmm(d) }
        f.dateFormat = d.timeIntervalSinceNow < 6 * 86400 ? "EEE" : "d MMM"
        return f.string(from: d).uppercased() + " " + hhmm(d)
    }

    static func hhmm(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: d)
    }

    // MARK: tools for ChatGPT chats ("set an alarm for 2pm for gym" typed in a ChatGPT chat)

    nonisolated static var chatTools: [[String: Any]] {
        func fn(_ name: String, _ desc: String, _ props: [String: Any], _ req: [String]) -> [String: Any] {
            ["type": "function", "function": ["name": name, "description": desc,
                                              "parameters": ["type": "object", "properties": props, "required": req]]]
        }
        return [
            fn("set_timer", "Start the countdown timer on Mark's glasses (replaces a running one).",
               ["minutes": ["type": "number", "description": "length in minutes (0.5 = 30 seconds, 90 = 1.5 hours)"],
                "label": ["type": "string", "description": "optional, e.g. pasta"]], ["minutes"]),
            fn("stop_timer", "Stop the running timer.", [:], []),
            fn("set_reminder", "Set a reminder / alarm. At that time the iPhone sends a notification and the glasses show it. "
               + "Use for \"set an alarm\", \"remind me\", repeating things (every day, weekdays, every week, every month).",
               ["time": ["type": "string", "description": "24-hour HH:mm, e.g. 14:00 for 2pm"],
                "date": ["type": "string", "description": "optional YYYY-MM-DD; leave out for the next time it's that time (today, else tomorrow). For weekly: the first day it rings."],
                "repeat": ["type": "string", "enum": ["none", "daily", "weekdays", "weekly", "monthly"]],
                "label": ["type": "string", "description": "what it's for, e.g. Gym"]], ["time"]),
            fn("cancel_reminder", "Delete a reminder (its label or its time HH:mm).", ["which": ["type": "string"]], ["which"]),
            fn("list_reminders", "List the reminders and the running timer.", [:], []),
        ]
    }

    /// Runs one tool call from a ChatGPT chat; the answer goes back to ChatGPT.
    func runTool(_ name: String, _ args: [String: Any]) -> String {
        let str = { (k: String) in (args[k] as? String).map { $0.trimmingCharacters(in: .whitespaces) } }
        switch name {
        case "set_timer":
            let m = (args["minutes"] as? Double) ?? (args["minutes"] as? Int).map(Double.init) ?? Double(str("minutes") ?? "")
            guard let m, m > 0 else { return "error: no length" }
            startTimer(seconds: Int((m * 60).rounded()), label: str("label") ?? "")
            return "timer started: " + Self.timerName(timer!)
        case "stop_timer":
            stopTimer()
            return "timer stopped"
        case "set_reminder":
            guard let a = addReminder(time: str("time") ?? "", date: str("date"), repeats: str("repeat"), label: str("label") ?? "")
            else { return "error: time must be HH:mm" }
            return "reminder set: " + Self.describe(a)
        case "cancel_reminder":
            return cancelAlarm(matching: str("which") ?? "") ? "deleted" : "no such reminder"
        case "list_reminders":
            let t = timer.map { "timer: " + Self.countdown(timerLeft ?? 0) + " left (" + Self.timerName($0) + ")" } ?? "no timer"
            return t + "\nreminders: " + (alarms.isEmpty ? "none" : alarms.map(Self.describe).joined(separator: "; "))
        default: return "unknown tool"
        }
    }

    // MARK: parsing what was typed / said

    /// "14:00 gym", "2pm gym", "gym at 2:30 pm", "7.15 run", "14 óra edzés" → (hour, minute, label).
    /// Also "every day / daily / weekdays / every week / monthly / every monday / on friday / tomorrow" (+ Hungarian).
    static func parseAlarm(_ text: String) -> (hour: Int, minute: Int, label: String, repeats: String?, day: Date?)? {
        guard let t = parseTime(text) else { return nil }
        var label = text
        if let r = Range(t.range, in: text) { label.removeSubrange(r) }
        var repeats: String?
        var day: Date?
        func take(_ pattern: String) -> Bool {
            guard let r = label.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { return false }
            label.removeSubrange(r)
            return true
        }
        if take(#"\b(every\s*day|daily|minden\s+nap|naponta)\b"#) { repeats = "day" }
        else if take(#"\b(on\s+)?(every\s+)?(weekdays?|work\s*days|hétköznap(onként)?)\b"#) { repeats = "weekdays" }
        else if take(#"\b(every\s+week|weekly|hetente|minden\s+héten)\b"#) { repeats = "week" }
        else if take(#"\b(every\s+month|monthly|havonta|minden\s+hónapban)\b"#) { repeats = "month" }
        let names: [[String]] = [["sunday", "vasárnap"], ["monday", "hétfő"], ["tuesday", "kedd"], ["wednesday", "szerda"],
                                 ["thursday", "csütörtök"], ["friday", "péntek"], ["saturday", "szombat"]]
        for (i, ns) in names.enumerated() {
            let alt = ns.joined(separator: "|")
            let every = take(#"\b(every|minden)\s+("# + alt + #")\w*"#)
            if every || take(#"\b(on\s+)?("# + alt + #")\w*"#) {
                // the next such weekday (today counts while the time is still ahead)
                let cal = Calendar.current
                var d = cal.startOfDay(for: Date())
                for _ in 0..<8 {
                    if cal.component(.weekday, from: d) == i + 1,
                       (cal.date(bySettingHour: t.hour, minute: t.minute, second: 0, of: d) ?? d) > Date() { break }
                    d = cal.date(byAdding: .day, value: 1, to: d) ?? d
                }
                day = d
                if every { repeats = "week" }
                break
            }
        }
        if day == nil, take(#"\b(tomorrow|holnap)\b"#) { day = Calendar.current.date(byAdding: .day, value: 1, to: Date()) }
        _ = take(#"\b(today)\b"#)
        label = label.replacingOccurrences(of: #"(?i)^\s*(set\s+)?(an?\s+)?(alarm|reminder|remind\s+me|ébresztő|emlékeztető)\s*"#, with: "", options: .regularExpression)
        label = label.replacingOccurrences(of: #"(?i)\b(at|for|to|óra|órakor|kor)\b"#, with: " ", options: .regularExpression)
        label = label.trimmingCharacters(in: CharacterSet(charactersIn: " -–,.:;")).replacingOccurrences(of: "  ", with: " ")
        return (t.hour, t.minute, label, repeats, day)
    }

    static func parseTime(_ text: String) -> (hour: Int, minute: Int, range: NSRange)? {
        let re = try! NSRegularExpression(pattern: #"(?i)\b(\d{1,2})(?:[:.](\d{2}))?\s*(a\.?m\.?|p\.?m\.?)?(?=\s|$|[,;!?])"#)
        let ns = text as NSString
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            var h = Int(ns.substring(with: m.range(at: 1))) ?? 99
            let min = m.range(at: 2).location != NSNotFound ? Int(ns.substring(with: m.range(at: 2))) ?? 99 : 0
            if m.range(at: 3).location != NSNotFound {
                let pm = ns.substring(with: m.range(at: 3)).lowercased().hasPrefix("p")
                guard (1...12).contains(h) else { continue }
                h = h % 12 + (pm ? 12 : 0)
            }
            if (0...23).contains(h), (0...59).contains(min) { return (h, min, m.range) }
        }
        return nil
    }

    /// "25", "25 min", "1 hour 30", "90 seconds", "1.5 h", "20 perc" → seconds. A bare number = minutes.
    static func parseDuration(_ text: String) -> Int? {
        let re = try! NSRegularExpression(pattern: #"(?i)(\d+(?:[.,]\d+)?)\s*(hours?|hrs?|h|óra|minutes?|mins?|m|perc|seconds?|secs?|s|mp)?\b"#)
        let ns = text as NSString
        var total = 0.0
        var found = false
        var lastUnit = 60.0
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let n = Double(ns.substring(with: m.range(at: 1)).replacingOccurrences(of: ",", with: ".")) ?? 0
            var unit: Double
            if m.range(at: 2).location != NSNotFound {
                let u = ns.substring(with: m.range(at: 2)).lowercased()
                unit = u.hasPrefix("h") || u == "óra" ? 3600 : u.hasPrefix("s") || u == "mp" ? 1 : 60
            } else {
                unit = found && lastUnit == 3600 ? 60 : found && lastUnit == 60 ? 1 : 60   // "1 hour 30" = 1 h 30 min
            }
            total += n * unit
            lastUnit = unit
            found = true
        }
        return found && total >= 1 ? Int(total.rounded()) : nil
    }

    // MARK: ringing

    private func check() {
        let t = Date()
        if timer != nil { now = t }
        if let tm = timer, tm.ends <= t {
            timer = nil
            save()
            if t.timeIntervalSince(tm.ends) < 120 { onRing("TIMER DONE", Self.timerName(tm)) }
        }
        let due = alarms.filter { $0.at <= t }
        if !due.isEmpty {
            // once = gone; repeating = moves on to its next time (iOS keeps its repeating notification by itself)
            alarms = alarms.compactMap { a in
                guard a.at <= t else { return a }
                guard a.repeats != nil else { return nil }
                var n = a
                while n.at <= t { n.at = Self.step(n) }
                return n
            }.sorted { $0.at < $1.at }
            save()
            // more than 2 min late = Ghost OS was suspended; the iPhone notification already went out then
            for a in due where t.timeIntervalSince(a.at) < 120 {
                onRing("REMINDER " + Self.hhmm(a.at), a.label.isEmpty ? "REMINDER" : a.label.uppercased())
            }
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(Saved(timer: timer, alarms: alarms)) { try? data.write(to: Self.file, options: .atomic) }
        onChange()
    }

    /// The next ring after `a.at` (repeating reminders).
    static func step(_ a: GhostAlarm) -> Date {
        let cal = Calendar.current
        switch a.repeats {
        case "week": return cal.date(byAdding: .day, value: 7, to: a.at) ?? a.at.addingTimeInterval(7 * 86400)
        case "month":
            // the same day of the month (a 31st skips months without one, like iOS does)
            let day = cal.component(.day, from: a.at)
            for k in 1...12 {
                if let m = cal.date(byAdding: .month, value: k, to: a.at), cal.component(.day, from: m) == day { return m }
            }
            return cal.date(byAdding: .month, value: 1, to: a.at) ?? a.at
        case "weekdays":
            var d = cal.date(byAdding: .day, value: 1, to: a.at) ?? a.at
            while !(2...6).contains(cal.component(.weekday, from: d)) { d = cal.date(byAdding: .day, value: 1, to: d) ?? d }
            return d
        default: return cal.date(byAdding: .day, value: 1, to: a.at) ?? a.at.addingTimeInterval(86400)
        }
    }

    /// A weekdays reminder set for a Saturday starts on Monday.
    static func firstRing(_ a: GhostAlarm) -> Date {
        guard a.repeats == "weekdays", !(2...6).contains(Calendar.current.component(.weekday, from: a.at)) else { return a.at }
        return step(a)
    }

    static func notificationIds(_ id: String) -> [String] {
        ["ghost-alarm-" + id] + (2...6).map { "ghost-alarm-\(id)-wd\($0)" }
    }

    /// Reminders go to iOS ahead: once = at that moment; repeating = an iOS repeating calendar notification
    /// (weekdays = one per weekday), so they keep coming even when Ghost OS doesn't run.
    private static func scheduleAlarm(_ a: GhostAlarm) {
        let title = "REMINDER " + hhmm(a.at), body = a.label.isEmpty ? "Ghost reminder" : a.label
        guard let r = a.repeats else { schedule(id: "ghost-alarm-" + a.id, at: a.at, title: title, body: body); return }
        let cal = Calendar.current
        var comps = cal.dateComponents([.hour, .minute], from: a.at)
        func add(_ id: String, _ c: DateComponents) {
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content,
                                                                        trigger: UNCalendarNotificationTrigger(dateMatching: c, repeats: true)))
        }
        switch r {
        case "weekdays":
            for wd in 2...6 { var c = comps; c.weekday = wd; add("ghost-alarm-\(a.id)-wd\(wd)", c) }
        case "week": comps.weekday = cal.component(.weekday, from: a.at); add("ghost-alarm-" + a.id, comps)
        case "month": comps.day = cal.component(.day, from: a.at); add("ghost-alarm-" + a.id, comps)
        default: add("ghost-alarm-" + a.id, comps)
        }
    }

    /// Scheduled with iOS ahead of time: arrives even when Ghost OS isn't running (and the glasses show it).
    private static func schedule(id: String, at: Date, title: String, body: String) {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, at.timeIntervalSinceNow), repeats: false)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: c, trigger: trigger))
    }

    // Timer / alarm notifications also show (banner + sound) while Ghost OS is open on the phone.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let id = notification.request.identifier
        completionHandler(id.hasPrefix("ghost-timer") || id.hasPrefix("ghost-alarm") ? [.banner, .list, .sound] : [])
    }
}
