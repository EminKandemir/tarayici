import Foundation

public enum ScanMode: String, Codable, Sendable {
    case object, area
}

public struct ScanMeta: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var createdAt: Date
    public var mode: ScanMode
    public var scaleFactor: Double

    public init(id: UUID, name: String, createdAt: Date, mode: ScanMode, scaleFactor: Double = 1) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.mode = mode
        self.scaleFactor = scaleFactor
    }
}

/// Bir tarama = bir klasör: root/<uuid>/meta.json, Images/, model.usdz.
public final class ScanStore: Sendable {
    private let root: URL

    public init(root: URL) {
        self.root = root
    }

    private var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }

    private var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    public func folder(for id: UUID) -> URL {
        root.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    public func imagesFolder(for id: UUID) -> URL {
        folder(for: id).appendingPathComponent("Images", isDirectory: true)
    }

    public func modelURL(for id: UUID) -> URL {
        folder(for: id).appendingPathComponent("model.usdz")
    }

    private func metaURL(for id: UUID) -> URL {
        folder(for: id).appendingPathComponent("meta.json")
    }

    public func create(name: String, mode: ScanMode) throws -> ScanMeta {
        let meta = ScanMeta(id: UUID(), name: name, createdAt: Date(), mode: mode, scaleFactor: 1)
        try FileManager.default.createDirectory(at: imagesFolder(for: meta.id), withIntermediateDirectories: true)
        try save(meta)
        return meta
    }

    public func save(_ meta: ScanMeta) throws {
        try FileManager.default.createDirectory(at: folder(for: meta.id), withIntermediateDirectories: true)
        try encoder.encode(meta).write(to: metaURL(for: meta.id), options: .atomic)
    }

    /// Yeniden eskiye. Bozuk meta.json atlanır ve AppLog'a yazılır.
    public func list() throws -> [ScanMeta] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: root.path) else { return [] }
        let dirs = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey])
        var result: [ScanMeta] = []
        for dir in dirs {
            guard (try? dir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
            let file = dir.appendingPathComponent("meta.json")
            do {
                let data = try Data(contentsOf: file)
                result.append(try decoder.decode(ScanMeta.self, from: data))
            } catch {
                AppLog.shared.add("Bozuk meta.json atlandı: \(dir.lastPathComponent)")
            }
        }
        return result.sorted { $0.createdAt > $1.createdAt }
    }

    /// Yeniden çekim hazırlığı: Images/ boşaltılır (klasör yeniden oluşturulur),
    /// model.usdz silinir, ölçek katsayısı 1'e döner ve kaydedilir.
    @discardableResult
    public func resetForRecapture(_ meta: ScanMeta) throws -> ScanMeta {
        let fm = FileManager.default
        let images = imagesFolder(for: meta.id)
        if fm.fileExists(atPath: images.path) {
            try fm.removeItem(at: images)
        }
        try fm.createDirectory(at: images, withIntermediateDirectories: true)
        let model = modelURL(for: meta.id)
        if fm.fileExists(atPath: model.path) {
            try fm.removeItem(at: model)
        }
        var updated = meta
        updated.scaleFactor = 1
        try save(updated)
        return updated
    }

    public func delete(id: UUID) throws {
        let dir = folder(for: id)
        guard FileManager.default.fileExists(atPath: dir.path) else { return }
        try FileManager.default.removeItem(at: dir)
    }
}

/// Dışa aktarma dosya adı: `/ \ : * ? " < > |` ve boşluk -> `_`; boş ad -> "tarama".
/// `suffix` uzantıdan önce eklenir (ör. birim için "_mm").
public func exportFileName(name: String, ext: String, suffix: String = "") -> String {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    let base = trimmed.isEmpty ? "tarama" : trimmed
    let bad = Set<Character>(["/", "\\", ":", "*", "?", "\"", "<", ">", "|", " "])
    let cleaned = String(base.map { bad.contains($0) ? "_" : $0 })
    return "\(cleaned)\(suffix).\(ext)"
}
