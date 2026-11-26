// Ghost OS: Taki's own iPhone app that drives the Even G2 directly over Bluetooth (no Even app).
// Proven on the real glasses 2026-11-27: connect, text on the lens, gestures, stays connected when locked.
// Now: the Ghost home screen on the lens (menu driven by touchpad gestures). The lens screens live in Lens.swift.
import MentraBluetoothSDK
import SwiftUI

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

    @Published var found: [Device] = []
    @Published var status = "Not connected"
    @Published var lastGesture = "-"
    @Published var log: [String] = []
    @Published var info = GlassesInfo()

    /// Saved on the phone; applied to the glasses on every connect.
    @Published var notificationsOn: Bool = UserDefaults.standard.object(forKey: "notificationsOn") as? Bool ?? true {
        didSet { UserDefaults.standard.set(notificationsOn, forKey: "notificationsOn") }
    }

    override init() {
        super.init()
        sdk.delegate = self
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
                    if !self.info.connected {
                        self.status = devices.isEmpty ? "No G2 found. Is the Even app disconnected?" : "Pick your glasses"
                    }
                }
            })
        } catch {
            status = "Scan failed: \(error)"
        }
    }

    func connect(_ device: Device) {
        scanSession?.stop()
        status = "Connecting to \(device.name)..."
        do { try sdk.connect(to: device) } catch { status = "Connect failed: \(error)" }
    }

    func disconnect() {
        sdk.disconnect()
    }

    /// Puts text on the lens (one full-screen text box drawn by the glasses' own font).
    func show(_ text: String) {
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

    /// Text under the header of the glasses' own dashboard (the time/date/battery screen). Session only.
    func setDashboardNote(_ text: String) {
        Task { await sdk.setDashboardContent(text) }
    }

    func note(_ s: String) {
        log.insert(s, at: 0)
        if log.count > 40 { log.removeLast() }
    }

    // MARK: delegate

    func mentraBluetoothSDK(_ sdk: MentraBluetoothSDK, didUpdateGlasses glasses: GlassesRuntimeState) {
        if case let .connected(battery, _, device, firmware, _, ready, _, _, _) = glasses {
            let wasReady = info.ready
            info = GlassesInfo(
                connected: true, ready: ready, battery: battery.level, charging: battery.charging,
                name: device.bluetoothName, firmware: firmware.version ?? device.firmwareVersion
            )
            status = "Connected" + (battery.level.map { ", battery \($0)%" } ?? "") + (ready ? "" : " (starting...)")
            if ready && !wasReady {
                applyNotifications()
                lens.start()
            }
        } else {
            info = GlassesInfo()
            status = "Not connected (\(glasses.connection))"
            lens.stop()
        }
    }

    func mentraBluetoothSDK(_ sdk: MentraBluetoothSDK, didReceive event: BluetoothEvent) {
        switch event {
        case let .touch(touch):
            let name = touch.gestureName ?? "touch"
            lastGesture = name
            lens.handle(gesture: name)
        case let .buttonPress(press):
            lastGesture = "button \(press)"
        default:
            break
        }
        note("\(event)")
    }

    func mentraBluetoothSDK(_ sdk: MentraBluetoothSDK, didFail error: BluetoothSdkError) {
        note("error: \(error)")
    }
}

struct GlassesInfo: Equatable {
    var connected = false
    var ready = false
    var battery: Int?
    var charging = false
    var name: String?
    var firmware: String?
}

struct ContentView: View {
    @EnvironmentObject var glasses: Glasses
    @State private var text = "Hello from Ghost OS"

    var body: some View {
        NavigationStack {
            List {
                Section("Glasses") {
                    Text(glasses.status)
                    Button("Search for G2") { glasses.scan() }
                    ForEach(glasses.found) { device in
                        Button("Connect: \(device.name)") { glasses.connect(device) }
                    }
                    Button("Disconnect", role: .destructive) { glasses.disconnect() }
                }
                Section("Lens") {
                    Button("Show Ghost home on glasses") { glasses.lens.goHome() }
                    Toggle("iPhone notifications on the glasses", isOn: $glasses.notificationsOn)
                        .onChange(of: glasses.notificationsOn) { glasses.applyNotifications() }
                    TextField("Text for the lens", text: $text)
                    Button("Show this text on glasses") { glasses.show(text) }
                    Text("Last gesture: \(glasses.lastGesture)")
                }
                Section("Log") {
                    ForEach(Array(glasses.log.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.caption.monospaced())
                    }
                }
            }
            .navigationTitle("Ghost OS")
        }
    }
}
