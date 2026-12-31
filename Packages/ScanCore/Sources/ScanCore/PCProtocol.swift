import Foundation

// PC yardımcısı (pc/tarayici_pc.py) ile konuşulan JSON biçimleri. Anahtarlar snake_case.

/// PC'ye gönderilen işaretçi tanımı. Koordinatlar mm; x sağa, y yukarı. Her grup kendi içinde
/// rijittir; gruplar arası konum bilinmez.
public struct MarkerSet: Codable, Equatable, Sendable {
    public struct Tag: Codable, Equatable, Sendable {
        public var id: Int
        public var x: Double
        public var y: Double

        public init(id: Int, x: Double, y: Double) {
            self.id = id
            self.x = x
            self.y = y
        }
    }

    public struct Group: Codable, Equatable, Sendable {
        public var name: String
        public var tags: [Tag]

        public init(name: String, tags: [Tag]) {
            self.name = name
            self.tags = tags
        }
    }

    public var family: String
    public var tagSizeMillimeters: Double
    public var groups: [Group]

    public init(family: String, tagSizeMillimeters: Double, groups: [Group]) {
        self.family = family
        self.tagSizeMillimeters = tagSizeMillimeters
        self.groups = groups
    }

    enum CodingKeys: String, CodingKey {
        case family
        case tagSizeMillimeters = "tag_size_mm"
        case groups
    }
}

/// Yeni iş isteği (POST /jobs).
public struct PCJobRequest: Codable, Equatable, Sendable {
    public var name: String
    public var photoCount: Int
    /// "normal" ya da "high".
    public var quality: String
    public var markers: MarkerSet?
    /// İşaretçi kâğıdı görülürse kâğıt, masa ve çevre kesilsin mi? Yerinde taramada false.
    public var crop: Bool

    public init(name: String, photoCount: Int, quality: String, markers: MarkerSet?, crop: Bool = true) {
        self.name = name
        self.photoCount = photoCount
        self.quality = quality
        self.markers = markers
        self.crop = crop
    }

    enum CodingKeys: String, CodingKey {
        case name
        case photoCount = "photo_count"
        case quality
        case markers
        case crop
    }
}

/// PC'nin iş bitince verdiği rapor. Eksik alanlar varsayılan değerle okunur.
public struct PCReport: Codable, Equatable, Sendable {
    /// Model işaretçilerden gerçek boyuta ölçeklendi mi?
    public var scaled: Bool
    /// "sayfa", "serit" ya da "yok".
    public var scaleSource: String
    public var tagsSeen: [Int]
    /// Ölçeği belirleyen etiketlerin kalan hatası (RMS, mm).
    public var fitRMSMillimeters: Double?
    /// Ölçeğe girmeyen kontrol mesafelerinin en büyük ve RMS hatası (mm).
    public var checkMaxMillimeters: Double?
    public var checkRMSMillimeters: Double?
    public var checkCount: Int
    public var photosTotal: Int
    public var photosRegistered: Int
    public var triangles: Int
    public var previewTriangles: Int
    public var sizeMillimeters: [Double]
    public var outputFolder: String
    public var files: [String]
    public var seconds: Double
    public var warnings: [String]
    /// Kâğıt, masa ve çevre kesildi mi?
    public var cropped: Bool

    public init(
        scaled: Bool = false, scaleSource: String = "yok", tagsSeen: [Int] = [],
        fitRMSMillimeters: Double? = nil, checkMaxMillimeters: Double? = nil,
        checkRMSMillimeters: Double? = nil, checkCount: Int = 0,
        photosTotal: Int = 0, photosRegistered: Int = 0, triangles: Int = 0,
        previewTriangles: Int = 0, sizeMillimeters: [Double] = [], outputFolder: String = "",
        files: [String] = [], seconds: Double = 0, warnings: [String] = [], cropped: Bool = false
    ) {
        self.scaled = scaled
        self.scaleSource = scaleSource
        self.tagsSeen = tagsSeen
        self.fitRMSMillimeters = fitRMSMillimeters
        self.checkMaxMillimeters = checkMaxMillimeters
        self.checkRMSMillimeters = checkRMSMillimeters
        self.checkCount = checkCount
        self.photosTotal = photosTotal
        self.photosRegistered = photosRegistered
        self.triangles = triangles
        self.previewTriangles = previewTriangles
        self.sizeMillimeters = sizeMillimeters
        self.outputFolder = outputFolder
        self.files = files
        self.seconds = seconds
        self.warnings = warnings
        self.cropped = cropped
    }

    enum CodingKeys: String, CodingKey {
        case scaled
        case scaleSource = "scale_source"
        case tagsSeen = "tags_seen"
        case fitRMSMillimeters = "fit_rms_mm"
        case checkMaxMillimeters = "check_max_mm"
        case checkRMSMillimeters = "check_rms_mm"
        case checkCount = "check_count"
        case photosTotal = "photos_total"
        case photosRegistered = "photos_registered"
        case triangles
        case previewTriangles = "preview_triangles"
        case sizeMillimeters = "size_mm"
        case outputFolder = "output_folder"
        case files
        case seconds
        case warnings
        case cropped
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        scaled = try c.decodeIfPresent(Bool.self, forKey: .scaled) ?? false
        scaleSource = try c.decodeIfPresent(String.self, forKey: .scaleSource) ?? "yok"
        tagsSeen = try c.decodeIfPresent([Int].self, forKey: .tagsSeen) ?? []
        fitRMSMillimeters = try c.decodeIfPresent(Double.self, forKey: .fitRMSMillimeters)
        checkMaxMillimeters = try c.decodeIfPresent(Double.self, forKey: .checkMaxMillimeters)
        checkRMSMillimeters = try c.decodeIfPresent(Double.self, forKey: .checkRMSMillimeters)
        checkCount = try c.decodeIfPresent(Int.self, forKey: .checkCount) ?? 0
        photosTotal = try c.decodeIfPresent(Int.self, forKey: .photosTotal) ?? 0
        photosRegistered = try c.decodeIfPresent(Int.self, forKey: .photosRegistered) ?? 0
        triangles = try c.decodeIfPresent(Int.self, forKey: .triangles) ?? 0
        previewTriangles = try c.decodeIfPresent(Int.self, forKey: .previewTriangles) ?? 0
        sizeMillimeters = try c.decodeIfPresent([Double].self, forKey: .sizeMillimeters) ?? []
        outputFolder = try c.decodeIfPresent(String.self, forKey: .outputFolder) ?? ""
        files = try c.decodeIfPresent([String].self, forKey: .files) ?? []
        seconds = try c.decodeIfPresent(Double.self, forKey: .seconds) ?? 0
        warnings = try c.decodeIfPresent([String].self, forKey: .warnings) ?? []
        cropped = try c.decodeIfPresent(Bool.self, forKey: .cropped) ?? false
    }
}

public enum PCJobState: String, Sendable {
    case uploading, queued, running, done, failed, cancelled, unknown
}

/// İş durumu (GET /jobs/<id>).
public struct PCJobStatus: Decodable, Equatable, Sendable {
    public var state: PCJobState
    /// O anki adımın Türkçe adı.
    public var step: String
    public var progress: Double
    public var message: String
    public var report: PCReport?

    public init(state: PCJobState, step: String = "", progress: Double = 0, message: String = "", report: PCReport? = nil) {
        self.state = state
        self.step = step
        self.progress = progress
        self.message = message
        self.report = report
    }

    enum CodingKeys: String, CodingKey {
        case status, step, progress, message, report
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let raw = try c.decodeIfPresent(String.self, forKey: .status) ?? ""
        state = PCJobState(rawValue: raw) ?? .unknown
        step = try c.decodeIfPresent(String.self, forKey: .step) ?? ""
        let value = try c.decodeIfPresent(Double.self, forKey: .progress) ?? 0
        progress = min(max(value, 0), 1)
        message = try c.decodeIfPresent(String.self, forKey: .message) ?? ""
        report = try c.decodeIfPresent(PCReport.self, forKey: .report)
    }
}

/// PC adresi: "192.168.1.23:8765", "192.168.1.23" (varsayılan kapı) ya da "http://…" kabul edilir.
public struct PCEndpoint: Equatable, Sendable {
    public static let defaultPort = 8765

    public var host: String
    public var port: Int

    public init?(_ text: String) {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.hasPrefix("http://") {
            value.removeFirst("http://".count)
        }
        while value.hasSuffix("/") {
            value.removeLast()
        }
        let parts = value.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 2 else { return nil }
        let host = String(parts[0])
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789.-")
        guard !host.isEmpty, host.allSatisfy({ allowed.contains($0) }) else { return nil }
        var port = Self.defaultPort
        if parts.count == 2 {
            guard let number = Int(parts[1]), (1...65535).contains(number) else { return nil }
            port = number
        }
        self.host = host
        self.port = port
    }

    public var display: String { "\(host):\(port)" }

    /// `path` "/" ile başlar, ör. "/jobs".
    public func url(_ path: String) -> URL? {
        URL(string: "http://\(host):\(port)\(path)")
    }
}

/// Eşleştirme kodu: tam 6 rakam.
public func isValidPCCode(_ text: String) -> Bool {
    text.count == 6 && text.allSatisfy { $0.isASCII && $0.isNumber }
}

/// PC'ye yüklenen fotoğrafın adı (1'den başlar): IMG_0001.jpg.
public func pcPhotoName(index: Int) -> String {
    String(format: "IMG_%04d.jpg", index)
}
