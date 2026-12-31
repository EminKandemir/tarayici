import Foundation

/// Basılabilir işaretçi kâğıdı (A4), milimetre; orijin sol üst köşe, y aşağı.
/// Sayfa 1: çevrede 8 AprilTag (tag36h11, ID 0–7); ortası nesne için boş.
/// Sayfa 2: kesilip sert bir çıtaya yapıştırılan iki şerit (ID 8–9 ve 10–11); kâğıdın
/// altına sığmayan yerler (araç içi) için.
/// Ölçek: X ve Y yönünde 140 mm'lik iki çizgi kumpasla ölçülür. Yazıcının iki eksendeki
/// sapması bu iki sayıdan düzeltilir; böylece kumpastan uzun mesafeler de bilinir.
public enum MarkerSheet {
    public struct Tag: Equatable, Hashable, Sendable {
        public let id: Int
        /// Etiket merkezi (mm).
        public let x: Double
        public let y: Double

        public init(id: Int, x: Double, y: Double) {
            self.id = id
            self.x = x
            self.y = y
        }
    }

    /// İki uçlu rijit şerit.
    public struct Strip: Equatable, Sendable {
        public let name: String
        public let a: Tag
        public let b: Tag
    }

    /// Kumpasla ölçülen düz çizgi (uç noktaları, mm).
    public struct Bar: Equatable, Sendable {
        public let x0: Double
        public let y0: Double
        public let x1: Double
        public let y1: Double
    }

    /// Yazıcı düzeltmesi: gerçek / çizim, eksen başına.
    public struct PrintScale: Equatable, Sendable {
        public var x: Double
        public var y: Double

        public init(x: Double, y: Double) {
            self.x = x
            self.y = y
        }

        public static let nominal = PrintScale(x: 1, y: 1)
    }

    public static let pageWidth = 210.0
    public static let pageHeight = 297.0
    /// Etiketin bir hücresi.
    public static let cellSize = 3.0
    /// Siyah karenin kenarı (8 hücre).
    public static let tagSize = 24.0
    /// Çevredeki bir hücrelik beyaz boşluk dahil kenar.
    public static let tagFootprint = 30.0
    /// Kumpas çizgilerinin çizimdeki uzunluğu.
    public static let barLength = 140.0

    public static let barX = Bar(x0: 35, y0: 70, x1: 175, y1: 70)
    public static let barY = Bar(x0: 55, y0: 80, x1: 55, y1: 220)

    /// Sayfa 1 etiketleri: üst sıra 0-1-2, orta 3 ve 4, alt sıra 5-6-7.
    public static let tags: [Tag] = [
        Tag(id: 0, x: 25, y: 35), Tag(id: 1, x: 105, y: 35), Tag(id: 2, x: 185, y: 35),
        Tag(id: 3, x: 25, y: 148.5), Tag(id: 4, x: 185, y: 148.5),
        Tag(id: 5, x: 25, y: 262), Tag(id: 6, x: 105, y: 262), Tag(id: 7, x: 185, y: 262),
    ]

    /// Sayfa 2 şeritleri; her şeridin iki etiketi çizimde 240 mm aralıklıdır.
    public static let strips: [Strip] = [
        Strip(name: "serit-1", a: Tag(id: 8, x: 60, y: 30), b: Tag(id: 9, x: 60, y: 270)),
        Strip(name: "serit-2", a: Tag(id: 10, x: 150, y: 30), b: Tag(id: 11, x: 150, y: 270)),
    ]
    public static let stripWidth = 44.0
    /// Şerit kesim çerçevesinin üst ve alt kenarı.
    public static let stripTop = 12.0
    public static let stripBottom = 288.0

    /// Kumpasla ölçülen çizgi uzunluklarından yazıcı düzeltmesi. Ölçü yoksa o eksen 1 kalır.
    public static func printScale(barX: Double?, barY: Double?) -> PrintScale {
        func factor(_ measured: Double?) -> Double {
            guard let measured, measured > 0 else { return 1 }
            return measured / barLength
        }
        return PrintScale(x: factor(barX), y: factor(barY))
    }

    /// İki etiket merkezi arası gerçek mesafe (mm), yazıcı düzeltmesiyle.
    public static func distanceMillimeters(_ a: Tag, _ b: Tag, scale: PrintScale) -> Double {
        let dx = (a.x - b.x) * scale.x
        let dy = (a.y - b.y) * scale.y
        return (dx * dx + dy * dy).squareRoot()
    }

    /// PC yardımcısına gönderilen tanım: mm, x sağa, y yukarı, yazıcı düzeltmesi uygulanmış.
    public static func markerSet(scale: PrintScale) -> MarkerSet {
        func point(_ tag: Tag) -> MarkerSet.Tag {
            MarkerSet.Tag(id: tag.id, x: tag.x * scale.x, y: (pageHeight - tag.y) * scale.y)
        }
        var groups = [MarkerSet.Group(name: "sayfa", tags: tags.map(point))]
        for strip in strips {
            groups.append(MarkerSet.Group(name: strip.name, tags: [point(strip.a), point(strip.b)]))
        }
        return MarkerSet(
            family: "tag36h11",
            tagSizeMillimeters: tagSize * (scale.x + scale.y) / 2,
            groups: groups
        )
    }

    /// Bilinen mesafeler (elle RealityScan'e girmek için): sayfadaki tüm etiket çiftleri ve şeritler.
    /// Mesafe hem mm hem metre verilir; RealityScan varsayılan birimi metredir.
    public static func distancesCSV(scale: PrintScale) -> String {
        var out = "etiket_a,etiket_b,mesafe_mm,mesafe_m\n"
        func line(_ a: Tag, _ b: Tag) -> String {
            let mm = distanceMillimeters(a, b, scale: scale)
            return "\(a.id),\(b.id)," + String(format: "%.2f,%.5f", mm, mm / 1000) + "\n"
        }
        for i in tags.indices {
            for j in tags.indices where j > i {
                out += line(tags[i], tags[j])
            }
        }
        for strip in strips {
            out += line(strip.a, strip.b)
        }
        return out
    }
}
