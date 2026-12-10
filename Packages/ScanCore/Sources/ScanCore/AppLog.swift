import Foundation

/// Thread-safe in-memory log keeping the most recent 500 lines.
/// Line format: "HH:mm:ss mesaj".
public final class AppLog: @unchecked Sendable {
    public static let shared = AppLog()

    private let lock = NSLock()
    private var storage: [String] = []
    private let maxLines = 500
    private let formatter: DateFormatter

    public init() {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm:ss"
        formatter = f
    }

    public func add(_ message: String) {
        lock.lock()
        defer { lock.unlock() }
        storage.append("\(formatter.string(from: Date())) \(message)")
        if storage.count > maxLines {
            storage.removeFirst(storage.count - maxLines)
        }
    }

    public var lines: [String] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    public func text() -> String {
        lines.joined(separator: "\n")
    }
}
