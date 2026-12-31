import Foundation

/// Hassas çekimde hangi bakış yönlerinin fotoğraflandığını tutar.
/// Üç halka (kameranın yataydan aşağı bakış açısına göre): alçak, orta, üst.
/// Her halka yatay açıya göre dilimlere bölünür; dolu dilim = o yönden en az bir fotoğraf.
public struct CaptureCoverage: Equatable, Sendable {
    public struct Cell: Equatable, Hashable, Sendable {
        public let ring: Int
        public let sector: Int

        public init(ring: Int, sector: Int) {
            self.ring = ring
            self.sector = sector
        }
    }

    /// Halka başına dilim sayısı: alçak, orta, üst. Üstten bakışta yatay açı kararsızdır, dilimler geniştir.
    public static let ringSectors = [24, 24, 12]
    /// Halka sınırları (derece, yataydan aşağı): alçak < 25 ≤ orta < 50 ≤ üst.
    public static let ringLimitsDegrees = [25.0, 50.0]
    public static let ringTitles = ["Alçak", "Orta", "Üst"]

    public static var totalCount: Int { ringSectors.reduce(0, +) }

    private var filled: [[Bool]]

    public init() {
        filled = Self.ringSectors.map { Array(repeating: false, count: $0) }
    }

    public static func ring(pitchDownDegrees: Double) -> Int {
        for (index, limit) in ringLimitsDegrees.enumerated() where pitchDownDegrees < limit {
            return index
        }
        return ringLimitsDegrees.count
    }

    public static func cell(pitchDownDegrees: Double, azimuthDegrees: Double) -> Cell {
        let ringIndex = Self.ring(pitchDownDegrees: pitchDownDegrees)
        let sectors = ringSectors[ringIndex]
        var azimuth = azimuthDegrees.truncatingRemainder(dividingBy: 360)
        if azimuth < 0 { azimuth += 360 }
        let sector = min(Int(azimuth / (360 / Double(sectors))), sectors - 1)
        return Cell(ring: ringIndex, sector: sector)
    }

    private func isValid(_ cell: Cell) -> Bool {
        filled.indices.contains(cell.ring) && filled[cell.ring].indices.contains(cell.sector)
    }

    public func isFilled(_ cell: Cell) -> Bool {
        isValid(cell) && filled[cell.ring][cell.sector]
    }

    public mutating func fill(_ cell: Cell) {
        guard isValid(cell) else { return }
        filled[cell.ring][cell.sector] = true
    }

    public func count(ring: Int) -> Int {
        guard filled.indices.contains(ring) else { return 0 }
        return filled[ring].filter { $0 }.count
    }

    public var filledCount: Int {
        filled.reduce(0) { $0 + $1.filter { $0 }.count }
    }
}

/// Arka kameranın bakış yönü, cihaz duruş matrisinin (CoreMotion `rotationMatrix`, referans
/// çerçevesi Z dikey) üçüncü satırından. Kamera cihazın −Z yönüne bakar; referans çerçevesindeki
/// yönü (−m31, −m32, −m33) olur.
/// - pitchDownDegrees: yataydan aşağı açı (0 = ufka bakıyor, 90 = dümdüz aşağı).
/// - azimuthDegrees: dikey eksen etrafındaki yön, 0–360.
public func cameraPitchAndAzimuth(m31: Double, m32: Double, m33: Double) -> (pitchDownDegrees: Double, azimuthDegrees: Double) {
    let pitch = asin(min(max(m33, -1), 1)) * 180 / .pi
    var azimuth = atan2(-m32, -m31) * 180 / .pi
    if azimuth < 0 { azimuth += 360 }
    return (pitch, azimuth)
}
