// Ghost OS keeps its log in a file too, so it can be read later:
// on the PC over the cable (`afcclient --documents com.taky.ghostos`, file ghost-log.txt),
// or on the iPhone in Files → On My iPhone → Ghost OS.
// When the file passes ~1 MB it is renamed to ghost-log-old.txt and a new one starts.
import Foundation

enum LogFile {
    private static let maxBytes = 1_000_000

    private static var folder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    private static var url: URL { folder.appendingPathComponent("ghost-log.txt") }
    private static var oldURL: URL { folder.appendingPathComponent("ghost-log-old.txt") }

    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f
    }()

    static func append(_ line: String) {
        let data = Data("\(stamp.string(from: Date()))  \(line)\n".utf8)
        let fm = FileManager.default
        if let size = (try? fm.attributesOfItem(atPath: url.path))?[.size] as? Int, size > maxBytes {
            try? fm.removeItem(at: oldURL)
            try? fm.moveItem(at: url, to: oldURL)
        }
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: url)
        }
    }
}
