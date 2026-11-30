// The phone app's frame (redesign 0.29.0): a burger menu on the left with the apps, each app with its own screen and
// its own settings (gear, top right). Home = status tiles + the live lens + quick actions + the log.
import SwiftUI

enum GhostApp: String, CaseIterable, Identifiable {
    case home, documents, chatgpt, todo, timer, alarms, route, claude, trading, transfer, system
    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: "HOME"
        case .documents: "DOCUMENTS"
        case .chatgpt: "CHATGPT"
        case .todo: "TO-DO"
        case .timer: "TIMER"
        case .alarms: "REMINDERS"
        case .route: "ROUTE"
        case .claude: "CLAUDE"
        case .trading: "TRADING"
        case .transfer: "FILE TRANSFER"
        case .system: "SYSTEM"
        }
    }

    var menuName: String {
        switch self {
        case .home: "Home"
        case .documents: "Documents"
        case .chatgpt: "ChatGPT"
        case .todo: "To-do"
        case .timer: "Timer"
        case .alarms: "Reminders"
        case .route: "Route"
        case .claude: "Claude"
        case .trading: "Trading"
        case .transfer: "File transfer"
        case .system: "System"
        }
    }

    var icon: String {
        switch self {
        case .home: "house"
        case .documents: "doc.text"
        case .chatgpt: "bubble.left"
        case .todo: "checklist"
        case .timer: "timer"
        case .alarms: "alarm"
        case .route: "map"
        case .claude: "terminal"
        case .trading: "chart.line.uptrend.xyaxis"
        case .transfer: "arrow.up.arrow.down"
        case .system: "gearshape"
        }
    }

    /// Apps with their own settings sheet (the gear).
    var hasSettings: Bool { [.documents, .chatgpt, .route, .claude].contains(self) }
}

struct ContentView: View {
    @EnvironmentObject var glasses: Glasses
    @State private var app: GhostApp = .home
    @State private var menu = false
    @State private var settings = false

    var body: some View {
        ZStack(alignment: .leading) {
            NavigationStack {
                screen
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button { withAnimation(.easeOut(duration: 0.2)) { menu = true } } label: {
                                Image(systemName: "line.3.horizontal").foregroundStyle(Ghost.hi)
                                    .frame(width: 36, height: 36).overlay(Rectangle().stroke(Ghost.line, lineWidth: 1))
                            }
                            .accessibilityLabel("Open menu")
                        }
                        ToolbarItem(placement: .principal) {
                            Text(app.title).font(Ghost.big(22)).foregroundStyle(Ghost.hi)
                        }
                        if app.hasSettings {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button { settings = true } label: {
                                    Image(systemName: "gearshape").foregroundStyle(Ghost.sub)
                                }
                                .accessibilityLabel("\(app.menuName) settings")
                            }
                        }
                    }
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbarBackground(Ghost.bg, for: .navigationBar)
                    .toolbarBackground(.visible, for: .navigationBar)
            }
            .id(app)   // switching apps starts each at its first screen

            if menu {
                Color.black.opacity(0.55).ignoresSafeArea()
                    .onTapGesture { withAnimation(.easeOut(duration: 0.2)) { menu = false } }
                GhostMenu(app: $app, open: $menu)
                    .transition(.move(edge: .leading))
            }
        }
        .preferredColorScheme(.dark)
        .tint(Ghost.hi)
        .environmentObject(glasses.library)
        .environmentObject(glasses.todos)
        .environmentObject(glasses.timers)
        .environmentObject(glasses.computers)
        .sheet(isPresented: $settings) { AppSettings(app: app).environmentObject(glasses).environmentObject(glasses.library) }
        // Typing a prompt for the lens: opens by itself when the glasses ask for text (tap at the end of a Claude chat).
        .sheet(isPresented: Binding(get: { glasses.compose?.mode == .phone },
                                    set: { if !$0, glasses.compose?.mode == .phone { glasses.cancelCompose() } })) {
            ComposeSheet().environmentObject(glasses)
        }
    }

    @ViewBuilder private var screen: some View {
        switch app {
        case .home: HomeApp(open: { a in app = a })
        case .documents: DocumentsTab()
        case .chatgpt: ChatsTab()
        case .todo: TodoTab()
        case .timer: TimerTab()
        case .alarms: AlarmsTab()
        case .route: RouteTab(nav: glasses.nav)
        case .claude: ClaudeApp()
        case .trading: TradingApp()
        case .transfer: TransferApp()
        case .system: SystemApp()
        }
    }
}

// MARK: the burger menu

struct GhostMenu: View {
    @EnvironmentObject var glasses: Glasses
    @EnvironmentObject var library: Library
    @EnvironmentObject var todos: Todos
    @EnvironmentObject var timers: Timers
    @EnvironmentObject var computers: Computers
    @Binding var app: GhostApp
    @Binding var open: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    GhostLabel("// APPS")
                    Text("GHOST_OS█").font(Ghost.big(30)).foregroundStyle(Ghost.hi)
                }
                Spacer()
                Button { close() } label: {
                    Image(systemName: "xmark").foregroundStyle(Ghost.hi).frame(width: 44, height: 44)
                        .overlay(Rectangle().stroke(Ghost.line, lineWidth: 1))
                }
                .accessibilityLabel("Close menu")
            }
            .padding(.horizontal, 18).padding(.bottom, 14)
            Rectangle().fill(Ghost.line).frame(height: 1)

            VStack(spacing: 0) {
                ForEach(GhostApp.allCases.filter { $0 != .system }) { a in row(a) }
            }
            .padding(.vertical, 10)

            Spacer()
            Rectangle().fill(Ghost.line).frame(height: 1)
            row(.system)
            Text(statusLine).font(Ghost.mono(10)).foregroundStyle(Ghost.label).padding(.horizontal, 18).padding(.bottom, 8)
        }
        .padding(.top, 8)
        .frame(width: 300)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color(hex: 0x080808).opacity(0.98).ignoresSafeArea())
        .overlay(alignment: .trailing) { Rectangle().fill(Ghost.sub).frame(width: 1).ignoresSafeArea() }
    }

    private func row(_ a: GhostApp) -> some View {
        let selected = a == app
        return Button {
            app = a
            close()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: a.icon).frame(width: 22)
                Text(a.menuName)
                Spacer()
                badge(a)
            }
            .font(Ghost.mono(14, selected ? .bold : .regular))
            .foregroundStyle(selected ? Ghost.onHi : (a == .transfer ? Ghost.dim : Ghost.text))
            .padding(.horizontal, 18).frame(height: 46)
            .background(selected ? Ghost.hi : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private func badge(_ a: GhostApp) -> some View {
        switch a {
        case .documents: Text("\(library.docs.count)").font(Ghost.mono(10)).foregroundStyle(Ghost.label)
        case .chatgpt: Text("\(library.convos.count)").font(Ghost.mono(10)).foregroundStyle(Ghost.label)
        case .todo:
            let n = todos.sorted.filter { !$0.done }.count
            if n > 0 { Text("\(n) open").font(Ghost.mono(10)).foregroundStyle(Ghost.label) }
        case .timer:
            if let left = timers.timerLeft { Text(Timers.countdown(left)).font(Ghost.mono(10)).foregroundStyle(Ghost.hi) }
        case .alarms:
            if let a = timers.alarms.first { Text(Timers.when(a)).font(Ghost.mono(10)).foregroundStyle(Ghost.label) }
        case .claude: if computers.claudeBusy { Text("● busy").font(Ghost.mono(10)).foregroundStyle(Ghost.hi) }
        case .route: if glasses.nav.running { Text("● on").font(Ghost.mono(10)).foregroundStyle(Ghost.hi) }
        case .transfer:
            Text("SOON").font(Ghost.mono(9)).foregroundStyle(Ghost.warn)
                .padding(.horizontal, 4).padding(.vertical, 1).overlay(Rectangle().stroke(Ghost.warn, lineWidth: 1))
        default: EmptyView()
        }
    }

    private var statusLine: String {
        let g = glasses.info.connected ? "G2 " + (glasses.info.battery.map { "\($0)%" } ?? "?") : "G2 off"
        let pcs = computers.list.filter { computers.online[$0.id] == true }.map { $0.name.uppercased() }
        return g + " · " + (pcs.isEmpty ? "no PC" : pcs.joined(separator: ", ") + " up")
    }

    private func close() { withAnimation(.easeOut(duration: 0.2)) { open = false } }
}

// MARK: Home

struct HomeApp: View {
    @EnvironmentObject var glasses: Glasses
    @EnvironmentObject var computers: Computers
    let open: (GhostApp) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                GhostLabel("// GHOSTPROJECT v\(ghostVersion)")
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    tile("[G2] GLASSES", glasses.info.connected ? (glasses.info.battery.map { "\($0)%" } ?? "--") : "OFF",
                         glasses.info.connected ? (glasses.info.ready ? "LINK OK" : "starting...") : "not connected",
                         warn: !glasses.info.connected)
                    tile("[R1] RING", glasses.info.ringBattery.map { "\($0)%" } ?? "--%",
                         glasses.info.ringConnected ? "LINKED" : "via glasses", warn: false)
                    let pcs = computers.list.filter { computers.online[$0.id] == true }.map { $0.name.uppercased() }
                    tile("[PC] TAILSCALE", pcs.first ?? "NONE", pcs.count > 1 ? "+\(pcs.count - 1) more" : (pcs.isEmpty ? "no PC online" : "online"),
                         warn: pcs.isEmpty, small: true)
                    tile("[IP] PHONE", Lens.phoneBattery(), glasses.nav.running ? "GPS on (route)" : "GPS idle", warn: false)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        GhostLabel("> LENS_FEED")
                        Spacer()
                        GhostLabel(glasses.info.connected ? "● LIVE" : "○ OFFLINE", color: glasses.info.connected ? Ghost.hi : Ghost.dim)
                    }
                    LensPreview(elements: glasses.lensPreview)
                        .overlay(Rectangle().stroke(Ghost.sub, lineWidth: 1))
                }

                HStack(spacing: 8) {
                    NavigationLink { RemoteTab().navigationTitle("REMOTE").ghostList() } label: { quick("REMOTE", "hand.tap") }
                    Button { open(.chatgpt) } label: { quick("CHAT", "bubble.left") }
                    Button { open(.route) } label: { quick("ROUTE", "map") }
                    Button { glasses.lens.goHome() } label: { quick("LENS HOME", "eyeglasses") }
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 3) {
                    Text("root@ghost:~$ tail -f ghost.log").foregroundStyle(Ghost.label)
                    ForEach(Array(glasses.log.prefix(5).reversed().enumerated()), id: \.offset) { _, line in
                        Text(line).lineLimit(1).foregroundStyle(Ghost.text.opacity(0.85))
                    }
                    Text("█").foregroundStyle(Ghost.hi)
                }
                .font(Ghost.mono(10.5))
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.black.opacity(0.75))
                .overlay(Rectangle().stroke(Ghost.line2, lineWidth: 1))
            }
            .padding(18)
        }
        .background(GhostBackground(skull: 0.09))
    }

    private func tile(_ label: String, _ value: String, _ sub: String, warn: Bool, small: Bool = false) -> some View {
        GhostPanel {
            GhostLabel(label)
            Text(value).font(Ghost.big(small ? 22 : 30)).foregroundStyle(Ghost.hi).lineLimit(1).minimumScaleFactor(0.6)
            Text(sub).font(Ghost.mono(10)).foregroundStyle(warn ? Ghost.warn : Ghost.sub).lineLimit(1)
        }
    }

    private func quick(_ title: String, _ icon: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 18))
            Text(title).font(Ghost.mono(9))
        }
        .foregroundStyle(Ghost.text)
        .frame(maxWidth: .infinity, minHeight: 64)
        .background(Ghost.panel.opacity(0.88))
        .overlay(Rectangle().stroke(Ghost.line, lineWidth: 1))
    }
}

// MARK: per-app settings (the gear)

struct AppSettings: View {
    @EnvironmentObject var glasses: Glasses
    @EnvironmentObject var library: Library
    @Environment(\.dismiss) private var dismiss
    let app: GhostApp
    @State private var key = ""
    @State private var check = ""
    @State private var bkk = ""
    @State private var bkkNote = ""

    var body: some View {
        NavigationStack {
            Form {
                switch app {
                case .documents:
                    Section {
                        Picker("Reading", selection: $glasses.readMode) {
                            Text("Pages").tag("page")
                            Text("Scroll").tag("scroll")
                        }
                        Picker("Text size", selection: $glasses.docTextSize) {
                            ForEach([("normal", "Normal"), ("big", "Big"), ("medium", "Medium"), ("small", "Small"),
                                     ("tiny", "Tiny"), ("micro", "Micro"), ("nano", "Nano")], id: \.0) { Text($0.1).tag($0.0) }
                        }
                    } footer: {
                        Text("Normal = the glasses' own font (fast). The smaller sizes are pictures (slower to turn). The display stays on while reading. Also in the chapters menu on the glasses.")
                    }
                case .chatgpt:
                    Section {
                        SecureField("OpenAI API key (sk-...)", text: $key)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button("Save key") {
                            library.apiKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
                            check = library.apiKey.isEmpty ? "Key removed." : "Saved on this iPhone (Keychain)."
                        }
                        TextField("Model", text: $library.model).textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button("Check key and model") {
                            check = "Checking..."
                            Task {
                                do {
                                    try await OpenAI.check(key: library.apiKey, model: library.model)
                                    check = "OK: OpenAI accepts the key and knows \(library.model)."
                                } catch { check = error.localizedDescription }
                            }
                        }
                        if !check.isEmpty { Text(check).font(.footnote) }
                    } footer: {
                        Text("The key stays on this iPhone only. ChatGPT is asked only when you press Send.")
                    }
                case .route:
                    Section {
                        SecureField("BKK API key", text: $bkk).textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button("Save BKK key") {
                            Navigator.bkkKey = bkk.trimmingCharacters(in: .whitespacesAndNewlines)
                            bkkNote = Navigator.bkkKey.isEmpty ? "Key removed." : "Saved on this iPhone (Keychain)."
                        }
                        if !bkkNote.isEmpty { Text(bkkNote).font(.footnote) }
                    } header: { Text("BKK FUTÁR") } footer: {
                        Text("Your key from opendata.bkk.hu. It stays on this iPhone only. Used for metro / tram / bus and bike routes.")
                    }
                case .claude:
                    Section {
                        Picker("Voice language", selection: Binding(get: { SpeechInput.language }, set: { SpeechInput.language = $0 })) {
                            Text("English").tag("en-US")
                            Text("Magyar").tag("hu-HU")
                        }
                    } footer: {
                        Text("Hold on the glasses (in a Claude chat) and speak; the iPhone turns it into text.")
                    }
                default:
                    EmptyView()
                }
            }
            .ghostList()
            .navigationTitle(app.menuName + " settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onAppear { key = library.apiKey; bkk = Navigator.bkkKey }
        }
        .preferredColorScheme(.dark)
        .tint(Ghost.hi)
        .presentationDetents([.medium, .large])
    }
}

// MARK: System (devices, lens, debug)

struct SystemApp: View {
    @EnvironmentObject var glasses: Glasses
    @EnvironmentObject var computers: Computers
    @State private var pcAddress = ""
    @State private var pcCode = ""
    @State private var pairing = ""
    @State private var text = "Hello from Ghost"

    var body: some View {
        Form {
            Section {
                LabeledContent("Status", value: glasses.status)
                Button("Search for G2") { glasses.scan() }
                ForEach(glasses.found) { d in Button("Connect: \(d.name)") { glasses.connect(d) } }
                Button("Disconnect", role: .destructive) { glasses.disconnect() }
                if glasses.released {
                    Button("Take glasses back") { glasses.takeGlassesBack() }
                } else {
                    Button("Release glasses (for the Even app)") { glasses.releaseGlasses() }
                }
            } header: { Text("[01] G2 GLASSES") } footer: {
                Text("Only one app can hold the glasses. Release them, then open the Even app. To come back: close the Even app, then Take glasses back.")
            }

            Section {
                let r = glasses.info
                LabeledContent("Status", value: r.ringConnected
                    ? "Linked" + (r.ringBattery.map { ", \($0)%" } ?? "") : "Through the glasses")
                Button(r.ringConnected ? "Connect another ring" : "Connect ring") { glasses.scanRing() }.disabled(!r.connected)
                ForEach(glasses.ringFound, id: \.name) { d in
                    Button { glasses.connectRing(d) } label: { Label(d.name, systemImage: "circle.circle") }
                }
                if !glasses.ringStatus.isEmpty { Text(glasses.ringStatus).font(.footnote) }
            } header: { Text("[02] R1 RING") } footer: {
                Text("The ring already works through the glasses. Its battery isn't passed on by the glasses yet.")
            }

            Section {
                ForEach(computers.list) { c in
                    VStack(alignment: .leading) {
                        Text(c.name)
                        Text(computers.online[c.id] == true ? "CONNECTED" : (computers.lastError[c.id] ?? "waiting..."))
                            .font(.caption).foregroundStyle(computers.online[c.id] == true ? Ghost.hi : Ghost.warn)
                        Text(c.address).font(.caption2).foregroundStyle(Ghost.label)
                    }
                }
                .onDelete { idx in idx.map { computers.list[$0].id }.forEach(computers.remove) }
                TextField("Tailscale address (100.x.y.z)", text: $pcAddress)
                    .keyboardType(.numbersAndPunctuation).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Pairing code from Ghost PC", text: $pcCode).keyboardType(.numberPad)
                Button("Pair this computer") {
                    pairing = "Pairing..."
                    Task {
                        do {
                            try await computers.pair(address: pcAddress, code: pcCode)
                            pairing = "Paired."
                            pcAddress = ""
                            pcCode = ""
                        } catch { pairing = error.localizedDescription }
                    }
                }
                .disabled(pcAddress.isEmpty || pcCode.count < 6)
                if !pairing.isEmpty { Text(pairing).font(.footnote) }
            } header: { Text("[03] COMPUTERS · TAILSCALE") } footer: {
                Text("Ghost PC shows its Tailscale address and a 6-digit code. Tailscale must be on, on the computer and on this iPhone.")
            }

            Section("[04] LENS") {
                Picker("Display off", selection: $glasses.displayOff) {
                    Text("Never").tag(0)
                    Text("10 s").tag(10)
                    Text("30 s").tag(30)
                    Text("1 min").tag(60)
                    Text("5 min").tag(300)
                }
                Toggle("iPhone notifications on the glasses", isOn: $glasses.notificationsOn)
                    .onChange(of: glasses.notificationsOn) { glasses.applyNotifications() }
                Button("Show Ghost on the glasses") { glasses.lens.goHome() }
                NavigationLink("Remote (phone as touchpad)") { RemoteTab().navigationTitle("REMOTE").ghostList() }
            }

            Section("[05] DEBUG") {
                LabeledContent("Build", value: "\(ghostVersion) · sdk ghost.11")
                LabeledContent("Last gesture", value: glasses.lastGesture)
                TextField("Text for the lens", text: $text)
                Button("Show this text on the glasses") { glasses.show(text) }
                NavigationLink("Log (last 40 lines)") {
                    List(Array(glasses.log.enumerated()), id: \.offset) { _, line in
                        Text(line).font(Ghost.mono(11))
                    }
                    .ghostList()
                    .navigationTitle("LOG")
                }
            }
        }
        .ghostList()
    }
}

// MARK: Claude, Trading, File transfer

struct ClaudeApp: View {
    @EnvironmentObject var computers: Computers

    var body: some View {
        let pcs = computers.list.filter { (computers.modules[$0.id] ?? []).contains { $0.id == "claude" } }
        Form {
            Section {
                if pcs.isEmpty { Text("No computer with Claude yet (Ghost PC + Claude Code on it).").foregroundStyle(Ghost.sub) }
                ForEach(pcs) { c in
                    LabeledContent(c.name, value: computers.online[c.id] == true ? "ONLINE" : "offline")
                }
                if computers.claudeBusy { Text("● Claude is working").foregroundStyle(Ghost.hi) }
            } header: { Text("[PC] CLAUDE CODE") } footer: {
                Text("Read and answer Claude on the glasses: Apps → PC → Claude. A phone view of the conversations comes later.")
            }
        }
        .ghostList()
    }
}

struct TradingApp: View {
    @EnvironmentObject var computers: Computers

    var body: some View {
        Form {
            if let t = computers.trading {
                Section("[TB] TODAY") {
                    ForEach(t.accounts, id: \.name) { a in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(a.name)
                                Spacer()
                                Text(String(format: "%+.0f $", a.today)).foregroundStyle(a.today < 0 ? Ghost.warn : Ghost.hi)
                            }
                            Text("\(a.trades) trades · \(a.wins)W \(a.losses)L" + (a.locked.map { " · LOCKED: \($0)" } ?? ""))
                                .font(.caption).foregroundStyle(a.locked == nil ? Ghost.sub : Ghost.warn)
                        }
                    }
                }
            } else {
                Section {
                    Text(computers.tradingError ?? "No trading data yet.").foregroundStyle(Ghost.sub)
                } footer: {
                    Text("TradingBuddy live data comes from Ghost PC on the trading computer (read only). Open it on the glasses: Apps → PC → Trading.")
                }
            }
        }
        .ghostList()
    }
}

struct TransferApp: View {
    var body: some View {
        VStack {
            Spacer()
            VStack(alignment: .leading, spacing: 8) {
                Text("MODULE NOT LOADED").font(Ghost.big(28)).foregroundStyle(Ghost.warn)
                Text("error 0x404: file_transfer: not built yet").font(Ghost.mono(12)).foregroundStyle(Color(hex: 0xE8CF9F))
                Text("Coming later: phone ⇄ laptop ⇄ home PC, over Tailscale.").font(Ghost.mono(12)).foregroundStyle(Ghost.sub)
                Text("[░░░░░░░░░░░░░░░░] 0%█").font(Ghost.mono(12)).foregroundStyle(Ghost.label)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(red: 0.05, green: 0.03, blue: 0.01).opacity(0.9))
            .overlay(Rectangle().stroke(Ghost.warn, lineWidth: 1))
        }
        .padding(18)
        .padding(.bottom, 24)
        .background(GhostBackground(skull: 0.18))
    }
}
