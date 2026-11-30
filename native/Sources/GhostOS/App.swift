// Ghost OS: Taki's own iPhone app that drives the Even G2 directly over Bluetooth (no Even app).
// Proven on the real glasses 2026-11-27: connect, text on the lens, gestures, stays connected when locked.
// Now: the Ghost home screen on the lens (menu driven by touchpad gestures). The lens screens live in Lens.swift.
import MentraBluetoothSDK
import SwiftUI

/// Shown on the lens ("GHOST 0.2.0"), in the phone title and in the log, so Taki can see an update arrived.
/// Bump on every install.
let ghostVersion = "0.31.0"

@main
struct GhostOSApp: App {
    @StateObject private var glasses = Glasses()

    var body: some Scene {
        WindowGroup {
            ContentView().environmentObject(glasses)
        }
    }
}

@MainActor
final class Glasses: NSObject, ObservableObject, MentraBluetoothSDKDelegate {
    // Analytics off (Taki's choice, 2026-11-27): no usage data to Mentra. The SDK still asks Mentra's
    // server once whether a newer SDK version exists (sends only the SDK version).
    let sdk = MentraBluetoothSDK(configuration: MentraBluetoothSDKConfiguration(analytics: .disabled))
    private var scanSession: ScanSession?
    private(set) lazy var lens = Lens(glasses: self)
    /// Documents and ChatGPT conversations (phone app + lens).
    let library = Library()
    /// Computers running Ghost PC, over Tailscale.
    let computers = Computers()
    /// The next events from the iPhone's calendars (Welcome screen).
    let calendar = CalendarFeed()
    let todos = Todos()
    /// The timer and the alarms (Timers.swift).
    let timers = Timers()
    let nav = Navigator()
    /// A prompt being written for the lens (voice or phone keyboard); see Compose.swift.
    @Published var compose: Compose? {
        didSet { if compose != oldValue { lens.composeChanged() } }
    }
    private let speech = SpeechInput()
    /// What the lens shows right now (every box with its text / picture), for the previews.
    @Published var lensPreview: [LensElement] = []

    @Published var found: [Device] = []
    @Published var status = "Not connected" {
        didSet { if status != oldValue { note("status: \(status)") } }
    }
    @Published var lastGesture = "-"
    @Published var log: [String] = []
    @Published var info = GlassesInfo()

    /// Saved to Documents/settings.json on every change (see Settings.swift).
    private var settings = SettingsFile.load() {
        didSet { SettingsFile.save(settings) }
    }

    /// Applied to the glasses on every connect.
    @Published var notificationsOn: Bool = SettingsFile.load().notificationsOn {
        didSet { settings.notificationsOn = notificationsOn }
    }

    /// Auto display off: seconds without a touch before the lens goes blank (0 = never). Saved at once.
    @Published var displayOff: Int = SettingsFile.load().displayOff ?? 0 {
        didSet { settings.displayOff = displayOff }
    }

    /// Documents only: "normal" (the glasses' font) or a picture size (big ... nano). Saved at once.
    @Published var docTextSize: String = SettingsFile.load().textSize ?? "normal" {
        didSet { settings.textSize = docTextSize }
    }

    /// Documents and chats: "page" or "scroll" (saved at once).
    @Published var readMode: String = SettingsFile.load().readMode ?? "page" {
        didSet { settings.readMode = readMode }
    }

    /// Name of the last connected glasses (e.g. S200LACJ130737). The SDK keeps it only in memory, so we save it.
    private var savedGlassesName: String? {
        get { settings.glassesName }
        set { if settings.glassesName != newValue { settings.glassesName = newValue } }
    }

    /// Set while a connect attempt runs: SDK "disconnected" updates and the end of a scan don't overwrite the status.
    private var connectingTo: String?
    private var connectTimeout: Task<Void, Never>?
    /// Debounced send of documents / chats / to-dos to Ghost PC (PcSync.swift).
    var syncTask: Task<Void, Never>?

    override init() {
        super.init()
        sdk.delegate = self
        computers.onChange = { [weak self] in self?.lens.computersChanged() }
        calendar.onChange = { [weak self] in self?.lens.computersChanged() }
        todos.onChange = { [weak self] in self?.lens.todosChanged(); self?.scheduleSync() }
        timers.onChange = { [weak self] in self?.lens.timersChanged() }
        library.runTool = { [weak self] name, args in self?.timers.runTool(name, args) ?? "not available" }
        timers.onRing = { [weak self] title, text in
            self?.note("rang: \(title) \(text)")
            self?.lens.ring(title, text)
        }
        computers.runCommand = { [weak self] cmd in await self?.runPcCommand(cmd) }
        computers.wantsState = { [weak self] in self?.scheduleSync() }
        nav.onChange = { [weak self] in self?.lens.navChanged() }
        nav.log = { [weak self] in self?.note($0) }
        calendar.requestAccess()
        PhoneNotify.ask()
        speech.onText = { [weak self] t in
            guard let self, let base = self.compose?.voiceBase else { return }
            self.compose?.text = base.isEmpty ? t : base + (base.hasSuffix(" ") ? "" : " ") + t
        }
        speech.onError = { [weak self] e in
            self?.note("voice: " + e)
            self?.compose?.listening = false
            self?.compose?.text = e
        }
        library.onChange = { [weak self] convoId, fromPhone in
            self?.lens.libraryChanged(convoId: convoId, fromPhone: fromPhone)
            self?.scheduleSync()
        }
        note("app start \(ghostVersion), remembered glasses: \(savedGlassesName ?? "none")")
        autoReconnect()
    }

    /// On start (after an update or restart) connect to the remembered glasses by themselves.
    /// Bluetooth may still be waking up right after launch, so retry for ~20 s.
    private func autoReconnect() {
        guard let name = savedGlassesName, !released else { return }
        Task {
            var lastError = ""
            for attempt in 1...10 {
                if info.connected || connectingTo != nil { return }
                do {
                    try startConnect(Device(model: .g2, name: name))
                    note("auto-reconnect to \(name) (try \(attempt))")
                    return
                } catch {
                    lastError = "\(error)"
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                }
            }
            note("auto-reconnect gave up: \(lastError)")
        }
    }

    func scan() {
        found = []
        status = "Searching for the G2..."
        do {
            scanSession = try sdk.scan(model: .g2, timeout: 15, onResults: { [weak self] devices in
                Task { @MainActor in self?.found = devices }
            }, onComplete: { [weak self] devices in
                Task { @MainActor in
                    guard let self else { return }
                    self.found = devices
                    if !self.info.connected && self.connectingTo == nil {
                        self.status = devices.isEmpty ? "No G2 found. Is the Even app disconnected?" : "Pick your glasses"
                    }
                }
            })
        } catch {
            status = "Scan failed: \(error)"
        }
    }

    // MARK: R1 ring (0.28.3): Ghost never connected it, so the glasses had no ring address and no battery came.
    // The SDK's own way: scan for .r1 → connect → the SDK tells the glasses to link the ring, and remembers it.
    @Published var ringFound: [Device] = []
    @Published var ringStatus = ""
    private var ringScan: ScanSession?

    func scanRing() {
        ringFound = []
        ringStatus = "Searching for the ring... (wake it: tap it)"
        do {
            ringScan = try sdk.scan(model: .r1, timeout: 15, onResults: { [weak self] devices in
                Task { @MainActor in self?.ringFound = devices }
            }, onComplete: { [weak self] devices in
                Task { @MainActor in
                    guard let self else { return }
                    self.ringFound = devices
                    if !self.info.ringConnected {
                        self.ringStatus = devices.isEmpty
                            ? "No ring found. Is it charged, and not connected to the Even app?" : "Tap your ring."
                    }
                }
            })
            note("ring: scanning")
        } catch {
            ringStatus = "Ring scan failed: \(error)"
        }
    }

    func connectRing(_ device: Device) {
        ringScan?.stop()
        do {
            try sdk.connect(to: device)
            ringStatus = "Connecting to \(device.name)..."
            note("ring: connecting to \(device.name)")
        } catch {
            ringStatus = "Ring connect failed: \(error)"
        }
    }

    func connect(_ device: Device) {
        do { try startConnect(device) } catch { status = "Connect failed: \(error)" }
    }

    private func startConnect(_ device: Device) throws {
        scanSession?.stop()
        try sdk.connect(to: device)
        connectingTo = device.name
        status = "Connecting to \(device.name)..."
        connectTimeout?.cancel()
        connectTimeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            guard let self, !Task.isCancelled, self.connectingTo != nil else { return }
            self.connectingTo = nil
            if !self.info.connected { self.status = "Could not connect. Try Search for G2." }
        }
    }

    private func connectFinished() {
        connectingTo = nil
        connectTimeout?.cancel()
        connectTimeout = nil
    }

    func disconnect() {
        sdk.disconnect()
    }

    // MARK: sharing the glasses with the Even app (only one app can hold them at a time)

    /// Handed over to the Even app: GhostProject keeps its hands off (no reconnecting, also after a restart).
    @Published var released: Bool = SettingsFile.load().released ?? false {
        didSet { settings.released = released }
    }

    /// "Release glasses": disconnect and stay away, so the Even app can connect.
    func releaseGlasses() {
        released = true
        connectTimeout?.cancel()
        connectingTo = nil
        scanSession?.stop()
        lens.stop()
        sdk.disconnect()
        status = "Released for the Even app. Tap \"Take glasses back\" to return."
        note("glasses released for the Even app")
    }

    /// "Take glasses back": reconnect now (close the Even app or disconnect it there first).
    func takeGlassesBack() {
        released = false
        guard let name = savedGlassesName else { scan(); return }
        do {
            try startConnect(Device(model: .g2, name: name))
            note("taking the glasses back: \(name)")
        } catch {
            status = "Couldn't connect: \(error). Close the Even app first, then try again."
        }
    }

    /// Puts text on the lens (one full-screen text box drawn by the glasses' own font).
    func show(_ text: String) {
        lens.invalidate()   // plain text replaces Ghost's scene; the next lens draw repaints it all
        Task {
            do { try await sdk.displayText(text) } catch { note("display failed: \(error)") }
        }
    }

    /// The glasses read iPhone notifications themselves (like a smartwatch). This switches it on or off.
    func applyNotifications() {
        do {
            try sdk.configureNativeNotifications(
                NativeNotificationConfig(enabled: notificationsOn, autoDisplay: true, durationSeconds: 6)
            )
            note("notifications \(notificationsOn ? "on" : "off"): \(sdk.getNativeNotificationStatus().state)")
        } catch {
            note("notifications failed: \(error)")
        }
    }

    /// Puts Ghost's apps into the glasses' own system menu (needs our SDK fork, see Package.swift).
    func sendSystemMenu() {
        let entries = lens.systemMenu
        Task {
            do {
                try await sdk.setDashboardMenu(entries.map { DashboardMenuItem(title: $0.name, packageName: $0.packageName) })
                note("system menu sent: \(entries.map(\.name).joined(separator: ", "))")
            } catch {
                note("system menu failed: \(error)")
            }
        }
    }

    /// Text under the header of the glasses' own dashboard (the time/date/battery screen). Session only.
    func setDashboardNote(_ text: String) {
        Task { await sdk.setDashboardContent(text) }
    }

    // MARK: voice (G2 microphone → speech recognition)

    func startListening() {
        guard compose != nil else { return }
        compose?.voiceBase = compose?.text ?? ""
        compose?.listening = true
        sdk.setMicState(enabled: true, useGlassesMic: true)
        speech.start()
        note("voice: listening (\(SpeechInput.language))")
    }

    func stopListening() {
        guard compose?.listening == true else { return }
        compose?.listening = false
        sdk.setMicState(enabled: false)
        speech.stop()
    }

    func cancelCompose() {
        if compose?.listening == true {
            sdk.setMicState(enabled: false)
            speech.cancel()
        }
        compose = nil
    }

    func mentraBluetoothSDK(_ sdk: MentraBluetoothSDK, didReceiveMicPcm event: MicPcmEvent) {
        speech.append(event.pcm)
    }

    func note(_ s: String) {
        log.insert(s, at: 0)
        if log.count > 40 { log.removeLast() }
        LogFile.append(s)
    }

    // MARK: delegate

    func mentraBluetoothSDK(_ sdk: MentraBluetoothSDK, didUpdateGlasses glasses: GlassesRuntimeState) {
        if released, case .connected = glasses {   // something reconnected while released: let go again
            note("connected while released: disconnecting")
            sdk.disconnect()
            return
        }
        if case let .connected(battery, _, device, firmware, _, ready, _, _, _) = glasses {
            let wasReady = info.ready
            if let name = connectingTo ?? device.serialNumber, !name.isEmpty { savedGlassesName = name }
            connectFinished()
            info = GlassesInfo(
                connected: true, ready: ready, battery: battery.level, charging: battery.charging,
                name: device.bluetoothName, firmware: firmware.version ?? device.firmwareVersion,
                ringConnected: sdk.ring.connected, ringBattery: sdk.ring.battery
            )
            status = "Connected" + (battery.level.map { ", battery \($0)%" } ?? "") + (ready ? "" : " (starting...)")
            if info.ringConnected, ringStatus.hasPrefix("Connecting") {
                ringStatus = "Ring connected" + (info.ringBattery.map { ", battery \($0)%" } ?? "")
                note("ring: " + ringStatus)
            }
            if ready && !wasReady {
                applyNotifications()
                sendSystemMenu()
                lens.start()
            }
        } else {
            info = GlassesInfo()
            if connectingTo == nil { status = "Not connected (\(glasses.connection))" }
            lens.stop()
        }
    }

    func mentraBluetoothSDK(_ sdk: MentraBluetoothSDK, didReceive event: BluetoothEvent) {
        // Motion samples (~1/s, SDK fork ghost.9). The "put on → Hello Mark" idea (0.8.0) didn't work: on a table
        // the sensor still jitters ~0.01 g, above the 0.004 "still" limit. Ignored for now (not logged).
        if case let .raw(name, _) = event, name == "accel_event" { return }
        switch event {
        case let .touch(touch):
            let name = touch.gestureName ?? "touch"
            lastGesture = name
            lens.handle(gesture: name)
        case let .buttonPress(press):
            lastGesture = "button \(press)"
        case let .raw(name, values) where name == "miniapp_selected":
            if let packageName = values["packageName"] as? String {
                lastGesture = "system menu: \(packageName)"
                lens.openFromSystemMenu(packageName)
            }
        default:
            break
        }
        note("\(event)")
    }

    /// The SDK's own diagnostics (0.4.3, "measure first"): page rebuilds, picture fragments + acks, text updates,
    /// write queue depth, disconnect reasons. Only into ghost-log.txt (not the phone list), long lines cut.
    func mentraBluetoothSDK(_ sdk: MentraBluetoothSDK, didLog message: String) {
        let keep = message.hasPrefix("G2") || message.hasPrefix("BGCAP")
            || message.range(of: "disconnect", options: .caseInsensitive) != nil
        guard keep else { return }
        LogFile.append("sdk  " + (message.count > 240 ? String(message.prefix(240)) + "..." : message))
    }

    func mentraBluetoothSDK(_ sdk: MentraBluetoothSDK, didFail error: BluetoothSdkError) {
        note("error: \(error)")
        if connectingTo != nil, "\(error)".contains("pair_failure") {
            connectFinished()
            status = "Connect failed: \(error)"
        }
    }
}

struct GlassesInfo: Equatable {
    var connected = false
    var ready = false
    var battery: Int?
    var charging = false
    var name: String?
    var firmware: String?
    var ringConnected = false   // R1 ring (fork ghost.11: sdk.ring)
    var ringBattery: Int?
}
