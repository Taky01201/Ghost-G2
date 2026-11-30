// Writing a prompt for the lens (Claude now; ChatGPT can use it too): by VOICE through the glasses' microphone
// (hold), or by TYPING ON THE PHONE (tap). Whatever is written shows live on the lens.
// Voice: the G2 mic (16 kHz PCM through the Mentra SDK) → Apple's speech recognition on the iPhone, in the language
// chosen in Settings (English / Hungarian). Typing: the phone app opens a keyboard sheet; if the app is in the
// background, a notification "Ghost: type your prompt" opens it (iOS doesn't let an app raise its keyboard from there).
import AVFoundation
import Foundation
import Speech
import UIKit
import UserNotifications

struct Compose: Equatable {
    enum Mode { case glasses, phone, voice }
    var title: String
    var text: String = ""
    var mode: Mode
    var listening = false
    /// What was written before voice started (voice text is added after it).
    var voiceBase = ""
    /// Where it goes: (computer id, Claude session id).
    var pc: String
    var session: String
    /// Set when this is the start command of a new conversation in that folder (not a prompt).
    var startIn: String? = nil
    /// A question for the boss AI (the pop-up), not a Claude prompt.
    var boss = false
    /// A message for a ChatGPT chat (its id), or a new chat (newChat).
    var chat: String? = nil
    var newChat = false
    /// A new item for the to-do list / a destination to search (Route).
    var todo = false
    var route = false
    /// A timer length ("25 minutes") / an alarm ("14:00 gym").
    var timer = false
    var alarm = false
}

@MainActor
final class SpeechInput {
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!
    private(set) var running = false
    /// Text so far (partial results while listening, the final one after stop).
    var onText: (String) -> Void = { _ in }
    var onError: (String) -> Void = { _ in }

    static var language: String {
        get { UserDefaults.standard.string(forKey: "voiceLang") ?? "en-US" }
        set { UserDefaults.standard.set(newValue, forKey: "voiceLang") }
    }

    func start() {
        guard !running else { return }
        SFSpeechRecognizer.requestAuthorization { status in
            Task { @MainActor in
                guard status == .authorized else { self.onError("Speech recognition isn't allowed (iPhone Settings → Ghost OS)."); return }
                self.begin()
            }
        }
    }

    private func begin() {
        guard let r = SFSpeechRecognizer(locale: Locale(identifier: Self.language)), r.isAvailable else {
            onError("Speech recognition for \(Self.language) isn't available right now.")
            return
        }
        recognizer = r
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        if r.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        request = req
        running = true
        task = r.recognitionTask(with: req) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let failed = error != nil && result == nil
            Task { @MainActor in
                guard let self else { return }
                if let text { self.onText(text) }
                if failed { self.running = false }
            }
        }
    }

    /// 16 kHz signed 16-bit mono PCM from the glasses.
    func append(_ pcm: Data) {
        guard running, let request, pcm.count >= 2,
              let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(pcm.count / 2)) else { return }
        buf.frameLength = AVAudioFrameCount(pcm.count / 2)
        pcm.withUnsafeBytes { raw in
            if let src = raw.baseAddress, let dst = buf.int16ChannelData?[0] { memcpy(dst, src, Int(buf.frameLength) * 2) }
        }
        request.append(buf)
    }

    func stop() {
        guard running else { return }
        running = false
        request?.endAudio()
        request = nil
        // the task delivers its final text a moment later through onText
    }

    func cancel() {
        running = false
        task?.cancel()
        task = nil
        request = nil
    }
}

enum PhoneNotify {
    static func ask() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// Shown only when the app isn't on screen: tapping it opens Ghost OS with the keyboard ready.
    static func typePrompt(_ title: String) {
        guard UIApplication.shared.applicationState != .active else { return }
        let c = UNMutableNotificationContent()
        c.title = "Ghost: type your prompt"
        c.body = title
        c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "ghost-compose", content: c, trigger: nil))
    }
}
