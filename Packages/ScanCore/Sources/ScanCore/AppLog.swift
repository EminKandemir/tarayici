import Foundation

/// Thread-safe log keeping the most recent 500 lines in memory.
/// Line format: "HH:mm:ss mesaj".
/// Optionally persisted to a text file with `attachFile(_:)`: every new line is appended
/// to the file, and the file is trimmed to the last 500 lines once it grows past 1000.
public final class AppLog: @unchecked Sendable {
    public static let shared = AppLog()

    private let lock = NSLock()
    private var storage: [String] = []
    private let maxLines = 500
    private let maxFileLines = 1000
    private let formatter: DateFormatter
    private var fileURL: URL?
    private var fileLineCount = 0

    public init() {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm:ss"
        formatter = f
    }

    /// Loads the last 500 lines of `url` (if it exists) in front of the lines already in
    /// memory, then appends every later line to the file. File errors are ignored:
    /// the log has nowhere else to report them.
    public func attachFile(_ url: URL) {
        lock.lock()
        defer { lock.unlock() }
        let pending = storage
        var existing: [String] = []
        if let data = try? Data(contentsOf: url) {
            existing = String(decoding: data, as: UTF8.self)
                .split(separator: "\n", omittingEmptySubsequences: true)
                .map(String.init)
        }
        fileURL = url
        storage = Array((existing + pending).suffix(maxLines))
        fileLineCount = existing.count + pending.count
        if fileLineCount > maxFileLines || existing.isEmpty {
            rewriteFile()
        } else {
            for line in pending {
                appendToFile(line)
            }
        }
    }

    public func add(_ message: String) {
        lock.lock()
        defer { lock.unlock() }
        let line = "\(formatter.string(from: Date())) \(message)"
        storage.append(line)
        if storage.count > maxLines {
            storage.removeFirst(storage.count - maxLines)
        }
        guard fileURL != nil else { return }
        fileLineCount += 1
        if fileLineCount > maxFileLines {
            rewriteFile()
        } else {
            appendToFile(line)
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

    // MARK: - File (caller holds `lock`)

    /// Replaces the file with the in-memory lines (the last 500).
    private func rewriteFile() {
        guard let fileURL else { return }
        let body = storage.isEmpty ? "" : storage.joined(separator: "\n") + "\n"
        try? Data(body.utf8).write(to: fileURL, options: .atomic)
        fileLineCount = storage.count
    }

    private func appendToFile(_ line: String) {
        guard let fileURL else { return }
        let data = Data((line + "\n").utf8)
        if let handle = try? FileHandle(forWritingTo: fileURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
