// Phone side of the timer and the alarms (0.31.0). Same data as the lens (Timers.swift).
import SwiftUI

struct TimerTab: View {
    @EnvironmentObject var timers: Timers
    @State private var custom = ""
    @State private var label = ""

    var body: some View {
        List {
            Section {
                if let t = timers.timer, let left = timers.timerLeft {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(Timers.countdown(left)).font(Ghost.big(56)).foregroundStyle(Ghost.hi)
                        Text(Timers.timerName(t)).font(Ghost.mono(12)).foregroundStyle(Ghost.sub)
                    }
                    Button("Stop timer", role: .destructive) { timers.stopTimer() }
                } else {
                    Text("No timer running").foregroundStyle(Ghost.sub)
                }
            }
            Section {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 8) {
                    ForEach([1, 5, 10, 15, 20, 25, 30, 45, 60, 90], id: \.self) { m in
                        Button("\(m) min") { timers.startTimer(seconds: m * 60, label: label) }
                            .buttonStyle(GhostButtonStyle())
                    }
                }
                HStack {
                    TextField("Length, e.g. 25 or 1h 30", text: $custom).onSubmit(startCustom)
                    Button("Start", action: startCustom).disabled(Timers.parseDuration(custom) == nil)
                }
                TextField("Label (optional), e.g. pasta", text: $label)
            } header: {
                Text("Start")
            } footer: {
                Text("On the glasses: Welcome and Apps → Timer show the countdown, and in sleep mode it sits under the clock. "
                     + "Ghost (4 taps): \"set a timer for 20 minutes\". When it ends the lens wakes up and the iPhone sends a notification.")
            }
        }
        .ghostList()
    }

    private func startCustom() {
        guard let s = Timers.parseDuration(custom) else { return }
        timers.startTimer(seconds: s, label: label)
        custom = ""
    }
}

/// Reminders (the code says alarms): a time, optionally a day, and a repeat (once / every day / weekdays / week / month).
struct AlarmsTab: View {
    @EnvironmentObject var timers: Timers
    @State private var time = Calendar.current.date(byAdding: .hour, value: 1, to: Date()) ?? Date()
    @State private var label = ""
    @State private var repeats: String? = nil

    var body: some View {
        List {
            Section {
                TextField("What for, e.g. Gym", text: $label).onSubmit(add)
                DatePicker("When", selection: $time, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                Picker("Repeat", selection: $repeats) {
                    ForEach(Repeat.all, id: \.name) { r in Text(r.name).tag(r.key) }
                }
                Button("Add reminder", action: add).buttonStyle(GhostButtonStyle())
            } header: {
                Text("New reminder")
            } footer: {
                Text("At that time the iPhone sends a notification (the glasses show it, even asleep or when Ghost isn't on the lens), "
                     + "and if Ghost is on the lens it wakes up and shows it. Repeating ones keep coming by themselves. "
                     + "Also: ask in a ChatGPT chat (\"set an alarm for 2pm for gym\", \"remind me every day at 7 to run\"), "
                     + "Ghost (4 taps), or glasses Apps → Reminders.")
            }
            Section("Reminders (\(timers.alarms.count))") {
                ForEach(timers.alarms) { a in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(Timers.when(a)).font(Ghost.mono(15, .bold))
                            Text(a.label.isEmpty ? "Reminder" : a.label)
                        }
                        if a.repeats != nil {
                            Text("next: " + a.at.formatted(date: .abbreviated, time: .shortened)).font(Ghost.mono(11)).foregroundStyle(Ghost.sub)
                        }
                    }
                }
                .onDelete { idx in idx.map { timers.alarms[$0].id }.forEach(timers.removeAlarm) }
            }
        }
        .ghostList()
    }

    private func add() {
        let c = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: time)
        let at = Calendar.current.date(from: c) ?? time
        timers.addAlarm(at: at, label: label, repeats: repeats)
        label = ""
    }
}
