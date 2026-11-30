// The "boss" AI of the glasses (0.18.0): hold anywhere (outside a Claude chat), speak, release.
// ChatGPT (the phone's OpenAI key, Settings) gets the question + what the lens shows + Ghost's context (time, weather,
// calendar, batteries, computers, documents, chats, Claude sessions, TradingBuddy) and may call TOOLS that Ghost
// carries out on the lens (open a screen / document / chat / Claude session / TradingBuddy, jump to a ">>" marker,
// change a setting). It cannot send prompts to Claude on purpose (a misheard voice command could run on the PC).
import Foundation

enum BossAction: Equatable {
    case openScreen(String)
    case openDocument(String)
    case openChat(String)
    case openClaude(computer: String?, title: String)
    case openTrading(computer: String?)
    case jumpToMarker(String)
    case setSetting(name: String, value: String)
    case addTodo(String)
    case completeTodo(String)
    case startRoute(destination: String, mode: String)
    case setTimer(seconds: Int, label: String)
    case stopTimer
    case setAlarm(time: String, date: String?, repeats: String?, label: String)
    case cancelAlarm(String)
}

enum BossAI {
    static var tools: [[String: Any]] { [
        fn("open_screen", "Open a Ghost screen on the glasses.",
           ["screen": ["type": "string", "enum": ["welcome", "apps", "documents", "chatgpt", "pc", "todo", "timer", "reminders", "route", "settings", "glasses_info"]]],
           ["screen"]),
        fn("open_document", "Open a document in the reader (use the exact name from the documents list).",
           ["name": ["type": "string"]], ["name"]),
        fn("open_chatgpt_chat", "Open a ChatGPT conversation (exact title from the chats list).",
           ["title": ["type": "string"]], ["title"]),
        fn("open_claude_session", "Open a Claude Code conversation on a computer (exact title from the Claude sessions list).",
           ["title": ["type": "string"], "computer": ["type": "string"]], ["title"]),
        fn("open_trading", "Open the TradingBuddy live screen (P&L, conditions) of a computer.",
           ["computer": ["type": "string"]], []),
        fn("jump_to_marker", "In the open document, jump to one of its \">>\" markers (exact name from the marker list).",
           ["marker": ["type": "string"]], ["marker"]),
        fn("add_todo", "Add an item to Mark's to-do list.", ["text": ["type": "string"]], ["text"]),
        fn("complete_todo", "Mark a to-do item done (text as in the to-do list).", ["text": ["type": "string"]], ["text"]),
        fn("set_timer", "Start the countdown timer on the glasses (replaces a running one).",
           ["minutes": ["type": "number", "description": "length in minutes (0.5 = 30 seconds, 90 = 1.5 hours)"],
            "label": ["type": "string", "description": "optional, e.g. pasta"]],
           ["minutes"]),
        fn("stop_timer", "Stop / cancel the running timer.", [:], []),
        fn("set_reminder", "Set a reminder / alarm at a clock time. At that time the iPhone sends a notification and the glasses show it. "
           + "Use for \"set an alarm\", \"remind me\", and repeating things (every day, weekdays, every week, every month).",
           ["time": ["type": "string", "description": "24-hour HH:mm, e.g. 14:00 for 2pm"],
            "date": ["type": "string", "description": "optional YYYY-MM-DD; leave out for the next time it's that time (today, else tomorrow). For weekly: the first day it rings."],
            "repeat": ["type": "string", "enum": ["none", "daily", "weekdays", "weekly", "monthly"]],
            "label": ["type": "string", "description": "what it's for, e.g. Gym"]],
           ["time"]),
        fn("cancel_reminder", "Delete a reminder (its label, or its time HH:mm, as in the reminders list).",
           ["which": ["type": "string"]], ["which"]),
        fn("start_route", "Navigate somewhere on the glasses (search the place near Mark, then route to it).",
           ["destination": ["type": "string", "description": "place name or address, as Mark said it"],
            "mode": ["type": "string", "enum": ["walk", "transit", "bike", "drive"],
                     "description": "transit = Budapest public transport (BKK); default walk"]],
           ["destination"]),
        fn("set_setting", "Change a Ghost setting.",
           ["name": ["type": "string", "enum": ["notifications", "reading_mode"]],
            "value": ["type": "string", "description": "notifications: on/off; reading_mode: pages/scroll"]],
           ["name", "value"]),
    ] }

    private static func fn(_ name: String, _ desc: String, _ props: [String: Any], _ required: [String]) -> [String: Any] {
        ["type": "function", "function": ["name": name, "description": desc,
                                         "parameters": ["type": "object", "properties": props, "required": required]]]
    }

    static let system = """
    You are Ghost, the assistant built into Mark's Even G2 smart glasses (a small green text display).
    You see what the glasses show right now and Mark's context below. Answer in 1-4 short plain sentences
    (no Markdown, no lists unless asked), in the language Mark speaks. When he asks to open, show, go to or
    change something, call the matching tool instead of describing it; use exact names from the lists.
    You can't send messages to Claude; if he asks, tell him to open the Claude session and hold to speak there.
    """

    /// Ask the boss. Returns its answer text and the actions it wants Ghost to carry out.
    static func ask(_ question: String, history: [Turn] = [], context: String, key: String, model: String) async throws -> (String, [BossAction]) {
        var messages: [[String: Any]] = [["role": "system", "content": system + "\n\nCONTEXT\n" + context]]
        for t in history.suffix(12) { messages.append(["role": t.role, "content": t.content]) }
        messages.append(["role": "user", "content": question])
        var actions: [BossAction] = []
        for _ in 0 ..< 3 {
            let data = try await OpenAI.call(key: key, path: "chat/completions",
                                             body: ["model": model, "messages": messages, "tools": tools], timeout: 60)
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            guard let msg = ((json?["choices"] as? [[String: Any]])?.first?["message"]) as? [String: Any] else {
                throw GhostError("ChatGPT sent no answer.")
            }
            let calls = msg["tool_calls"] as? [[String: Any]] ?? []
            if calls.isEmpty {
                let text = (msg["content"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                return (text.isEmpty ? (actions.isEmpty ? "(no answer)" : "Done.") : text, actions)
            }
            messages.append(msg)
            for call in calls {
                let f = call["function"] as? [String: Any]
                let name = f?["name"] as? String ?? ""
                let args = (f?["arguments"] as? String).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) } as? [String: Any] ?? [:]
                func a(_ k: String) -> String? { (args[k] as? String)?.trimmingCharacters(in: .whitespaces) }
                switch name {
                case "open_screen": if let s = a("screen") { actions.append(.openScreen(s)) }
                case "open_document": if let n = a("name") { actions.append(.openDocument(n)) }
                case "open_chatgpt_chat": if let t = a("title") { actions.append(.openChat(t)) }
                case "open_claude_session": if let t = a("title") { actions.append(.openClaude(computer: a("computer"), title: t)) }
                case "open_trading": actions.append(.openTrading(computer: a("computer")))
                case "jump_to_marker": if let m = a("marker") { actions.append(.jumpToMarker(m)) }
                case "set_setting": if let n = a("name"), let v = a("value") { actions.append(.setSetting(name: n, value: v)) }
                case "add_todo": if let t = a("text") { actions.append(.addTodo(t)) }
                case "complete_todo": if let t = a("text") { actions.append(.completeTodo(t)) }
                case "set_timer":
                    let m = (args["minutes"] as? Double) ?? (args["minutes"] as? Int).map(Double.init) ?? Double(a("minutes") ?? "")
                    if let m, m > 0 { actions.append(.setTimer(seconds: Int((m * 60).rounded()), label: a("label") ?? "")) }
                case "stop_timer": actions.append(.stopTimer)
                case "set_reminder", "set_alarm":
                    if let t = a("time") { actions.append(.setAlarm(time: t, date: a("date"), repeats: a("repeat"), label: a("label") ?? "")) }
                case "cancel_reminder", "cancel_alarm": if let w = a("which") { actions.append(.cancelAlarm(w)) }
                case "start_route": if let d = a("destination") { actions.append(.startRoute(destination: d, mode: a("mode") ?? "walk")) }
                default: break
                }
                messages.append(["role": "tool", "tool_call_id": call["id"] as? String ?? "", "content": "{\"ok\": true}"])
            }
        }
        return ("Done.", actions)
    }
}
