import Foundation

/// Tiny Codable-to-JSON file store. Writes are atomic; unreadable files are moved aside, never silently overwritten.
public final class JSONStore: @unchecked Sendable {
    public let directory: URL
    private let lock = NSLock()

    public init(directory: URL) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// ~/Library/Application Support/<appName>
    public static func applicationSupport(appName: String = "Focus") -> JSONStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return JSONStore(directory: base.appendingPathComponent(appName, isDirectory: true))
    }

    public func url(for name: String) -> URL { directory.appendingPathComponent(name) }

    private static func makeEncoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }

    private static func makeDecoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    public func load<T: Decodable>(_ type: T.Type, from name: String) -> T? {
        lock.lock(); defer { lock.unlock() }
        let url = url(for: name)
        guard let data = try? Data(contentsOf: url) else { return nil }
        do {
            return try Self.makeDecoder().decode(T.self, from: data)
        } catch {
            // Keep the unreadable file for inspection instead of clobbering it on next save.
            let stamp = Int(Date().timeIntervalSince1970)
            let backup = directory.appendingPathComponent("\(name).corrupt-\(stamp)")
            try? FileManager.default.moveItem(at: url, to: backup)
            return nil
        }
    }

    public func save<T: Encodable>(_ value: T, to name: String) throws {
        lock.lock(); defer { lock.unlock() }
        let data = try Self.makeEncoder().encode(value)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: url(for: name), options: .atomic)
    }

    public func remove(_ name: String) {
        lock.lock(); defer { lock.unlock() }
        try? FileManager.default.removeItem(at: url(for: name))
    }
}

/// File names used by the app.
public enum StoreFile {
    public static let settings = "settings.json"
    public static let tasks = "tasks.json"
    public static let history = "history.json"
    public static let snapshot = "session.json"
}
