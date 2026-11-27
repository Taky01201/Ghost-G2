// Ghost OS settings, written to Documents/settings.json IMMEDIATELY on every change.
// (UserDefaults saves lazily: swiping the app away right after a change lost the glasses' name, 2026-11-27.)
// Readable over the cable like the log: afcclient --container XTL-<team>.com.taky.ghostos get /Documents/settings.json
import Foundation

struct GhostSettings: Codable {
    /// Last connected glasses (e.g. S200LACJ130737), used to reconnect on start.
    var glassesName: String?
    /// iPhone notifications on the glasses; applied on every connect.
    var notificationsOn: Bool = true
    /// Documents and chats: "page" (swipe = next page) or "scroll" (the glasses scroll the text themselves).
    /// Optional, so a settings file from an older version still loads.
    var readMode: String?
    /// "normal" = the glasses' own font. (Smaller sizes = pictures: not built yet.)
    var textSize: String?
    /// The glasses were handed over to the Even app: don't reconnect by yourself until "Take glasses back".
    var released: Bool?
    /// Lens goes blank after this many seconds without a touch (nil / 0 = never).
    var displayOff: Int?
}

enum SettingsFile {
    private static var url: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("settings.json")
    }

    static func load() -> GhostSettings {
        guard let data = try? Data(contentsOf: url),
              let s = try? JSONDecoder().decode(GhostSettings.self, from: data)
        else { return GhostSettings() }
        return s
    }

    static func save(_ s: GhostSettings) {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(s) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
