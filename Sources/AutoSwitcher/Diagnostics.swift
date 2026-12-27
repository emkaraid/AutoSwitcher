import Foundation

enum Diag {
    /// Standard Apple location for per-user app logs:
    ///   ~/Library/Logs/AutoSwitcher/debug.log
    /// Survives reboots, is auto-recognised by Console.app, and shows up
    /// in any standard "show logs" tool. Created lazily on first write.
    static let path = (NSHomeDirectory() as NSString)
        .appendingPathComponent("Library/Logs/AutoSwitcher/debug.log")

    // Runs on the serial log queue. An external cleanup can remove either
    // the file or the entire directory between two writes.
    static func append(_ data:Data, at url:URL) -> Bool {
        let fm = FileManager.default
        for attempt in 0...1 {
            do {
                if attempt == 1 {
                    try fm.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true,
                                           attributes:[.posixPermissions:0o700])
                }
                if !fm.fileExists(atPath:url.path) {
                    guard fm.createFile(atPath:url.path,contents:nil,attributes:[.posixPermissions:0o600]) else { continue }
                }
                let handle = try FileHandle(forWritingTo:url)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf:data)
                return true
            } catch { continue }
        }
        return false
    }

    private static func write(_ data:Data) {
        let ok = append(data,at:URL(fileURLWithPath:path))
        DispatchQueue.main.async { EngineHealth.shared.recordLogging(ok) }
    }
    static func ensureLog(_ completion:@escaping (Bool)->Void) {
        queue.async {
            let ok = append(Data(),at:URL(fileURLWithPath:path))
            DispatchQueue.main.async {
                EngineHealth.shared.recordLogging(ok)
                completion(ok)
            }
        }
    }

    private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let queue = DispatchQueue(label: "com.autoswitcher.diag", qos: .utility)

    private static var expiry: Date?
    static var verboseEnabled: Bool { (expiry ?? .distantPast) > Date() }
    static func beginSession() {
        UserDefaults.standard.removeObject(forKey: AppSettings.Keys.verboseLogging)
    }
    static func setDetailed(_ on: Bool) { expiry = on ? Date().addingTimeInterval(600) : nil }
    enum ContextEvent: String {
        case activation, address, dictionary, navigation, click, shortcut, tapDisabled
        case excluded, stopped, functionKey, refused, overflow, overflowCleared
        case deletedBoundary, rejoined, unverifiedJoin, lostFocus, shiftCase
    }
    static func context(_ event: ContextEvent) {
        log("typing context: " + event.rawValue)
    }

    static func logSensitive(_ message: @autoclosure () -> String) {
        // Never persist input, including in the unified log. Detailed mode counts decisions.
        guard verboseEnabled else { return }
        let line = message()
        let category = line.hasPrefix("boundary ") ? "boundary" :
            line.hasPrefix("skip ") ? "skipped" : line.hasPrefix("CORRECT ") ? "converted" : "other"
        log("decision "+category)
    }
    static func clear() {
        queue.async {
            for file in [path,path+".prev"] { try? FileManager.default.removeItem(atPath:file) }
            write(Data())
        }
    }
    private static var rotated = false
    static func log(_ message: String) {
        guard Bundle.main.bundleIdentifier == "com.autoswitcher.app" else { return }
        let date = Date()
        queue.async {
            let fm = FileManager.default
            let size = (try? fm.attributesOfItem(atPath:path)[.size] as? NSNumber)?.intValue ?? 0
            if !rotated || size > 512*1024 {
                if fm.fileExists(atPath:path) {
                    try? fm.removeItem(atPath:path+".prev")
                    try? fm.moveItem(atPath:path,toPath:path+".prev")
                }
                rotated = true
            }
            let data = Data((isoFormatter.string(from:date)+"  "+message+"\n").utf8)
            write(data)
        }
    }
}
