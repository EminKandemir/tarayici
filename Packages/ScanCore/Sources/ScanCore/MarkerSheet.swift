import Foundation

/// Basılabilir işaretçi kâğıdı (A4) yerleşimi, milimetre cinsinden; orijin sol üst köşe.
/// Hedefler 2 sütun × 3 satır; komşu hedefler arası mesafe kumpasla (150 mm) ölçülebilir.
/// Nesne ortadaki satırın iki hedefi arasına konur.
public enum MarkerSheet {
    public struct Target: Equatable, Sendable {
        public let id: Int
        public let x: Double
        public let y: Double
    }

    public struct Pair: Equatable, Hashable, Sendable {
        public let a: Int
        public let b: Int
        /// Kayıt ve CSV anahtarı, ör. "1-2".
        public var key: String { "\(a)-\(b)" }
    }

    public static let pageWidth = 210.0
    public static let pageHeight = 297.0
    /// Hedef dairesinin yarıçapı.
    public static let targetRadius = 6.0
    /// Baskı kontrolü için kâğıdın altındaki referans çizgisinin uzunluğu.
    public static let checkBarLength = 100.0

    public static let targets: [Target] = [
        Target(id: 1, x: 45, y: 38.5),
        Target(id: 2, x: 165, y: 38.5),
        Target(id: 3, x: 45, y: 153.5),
        Target(id: 4, x: 165, y: 153.5),
        Target(id: 5, x: 45, y: 268.5),
        Target(id: 6, x: 165, y: 268.5),
    ]

    /// Kumpasla ölçülecek çiftler: yataylar (120 mm) ve dikeyler (115 mm).
    public static let pairs: [Pair] = [
        Pair(a: 1, b: 2), Pair(a: 3, b: 4), Pair(a: 5, b: 6),
        Pair(a: 1, b: 3), Pair(a: 3, b: 5), Pair(a: 2, b: 4), Pair(a: 4, b: 6),
    ]

    public static func target(_ id: Int) -> Target? {
        targets.first { $0.id == id }
    }

    /// Çizimdeki (yazıcı sapması olmadan) merkezden merkeze mesafe, mm.
    public static func nominalMillimeters(_ pair: Pair) -> Double {
        guard let a = target(pair.a), let b = target(pair.b) else { return 0 }
        let dx = a.x - b.x
        let dy = a.y - b.y
        return (dx * dx + dy * dy).squareRoot()
    }

    /// Kullanıcının ölçtüğü mesafeler için CSV (RealityScan'e elle girilecek).
    /// Mesafe hem mm hem metre verilir; RealityScan varsayılan birimi metredir.
    public static func distancesCSV(_ measured: [Pair: Double]) -> String {
        var out = "hedef_a,hedef_b,mesafe_mm,mesafe_m\n"
        for pair in pairs {
            guard let mm = measured[pair], mm > 0 else { continue }
            out += "\(pair.a),\(pair.b)," + String(format: "%.2f,%.5f", mm, mm / 1000) + "\n"
        }
        return out
    }
}
