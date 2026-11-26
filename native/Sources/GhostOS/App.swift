// Ghost OS, proof of concept. Goal: prove that our own iPhone app can
//   1. find and connect to the G2 (Even app disconnected),
//   2. put text on the lens,
//   3. receive touchpad gestures,
//   4. switch on the glasses' own iPhone notifications (ANCS: the glasses read them themselves).
// Everything else (home screen, AI, settings) comes after this works on the real glasses.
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
    private let sdk = MentraBluetoothSDK()
    private var scanSession: ScanSession?
    private var greeted = false

    @Published var found: [Device] = []
    @Published var status = "Not connected"
    @Published var lastGesture = "-"
    @Published var log: [String] = []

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
                    self.status = devices.isEmpty ? "No G2 found. Is the Even app disconnected?" : "Pick your glasses"
                }
            })
        } catch {
            status = "Scan failed: \(error)"
        }
    }

    func connect(_ device: Device) {
        scanSession?.stop()
        greeted = false
        status = "Connecting to \(device.name)..."
        do { try sdk.connect(to: device) } catch { status = "Connect failed: \(error)" }
    }

    func disconnect() {
        sdk.disconnect()
    }

    func show(_ text: String) {
        Task {
            do { try await sdk.displayText(text) } catch { note("display failed: \(error)") }
        }
    }

    /// The glasses read iPhone notifications themselves (like a smartwatch). This only switches it on.
    func enableNotifications() {
        do {
            try sdk.configureNativeNotifications(NativeNotificationConfig(enabled: true, autoDisplay: true, durationSeconds: 6))
            note("notifications: \(sdk.getNativeNotificationStatus())")
        } catch {
            note("notifications failed: \(error)")
        }
    }

    private func note(_ s: String) {
        log.insert(s, at: 0)
        if log.count > 40 { log.removeLast() }
    }

    // MARK: delegate

    func mentraBluetoothSDK(_ sdk: MentraBluetoothSDK, didUpdateGlasses glasses: GlassesRuntimeState) {
        if case let .connected(battery, _, _, _, _, ready, _, _, _) = glasses {
            status = "Connected" + (battery.level.map { ", battery \($0)%" } ?? "") + (ready ? "" : " (starting...)")
            if ready && !greeted {
                greeted = true
                show("Hello Taki\nGhost OS is talking to your glasses.\nTap or swipe the touchpad.")
            }
        } else {
            status = "Not connected (\(glasses.connection))"
            greeted = false
        }
    }

    func mentraBluetoothSDK(_ sdk: MentraBluetoothSDK, didReceive event: BluetoothEvent) {
        switch event {
        case let .touch(touch):
            let name = touch.gestureName ?? "touch"
            lastGesture = name
            show("You did: \(name)")
        case let .buttonPress(press):
            lastGesture = "button \(press)"
            show("Button: \(press)")
        default:
            break
        }
        note("\(event)")
    }

    func mentraBluetoothSDK(_ sdk: MentraBluetoothSDK, didFail error: BluetoothSdkError) {
        note("error: \(error)")
    }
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
                Section("Test") {
                    TextField("Text for the lens", text: $text)
                    Button("Show on glasses") { glasses.show(text) }
                    Button("Turn on iPhone notifications on the glasses") { glasses.enableNotifications() }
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
