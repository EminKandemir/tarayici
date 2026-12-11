import Foundation

public enum CalibrationError: Error, Equatable {
    case nonPositiveMeasured
    case nonPositiveReal
    case noPairs
}

/// Bir kalibrasyon olcumu: modelde olculen ham mesafe (metre) ve kumpasla olculen gercek uzunluk (mm).
public struct CalibrationPair: Equatable, Sendable {
    public var measuredMeters: Double
    public var realMillimeters: Double

    public init(measuredMeters: Double, realMillimeters: Double) {
        self.measuredMeters = measuredMeters
        self.realMillimeters = realMillimeters
    }
}

/// Birden cok olcumden olcek katsayisi: orijinden gecen en kucuk kareler,
/// s = Σ(m · r) / Σ(m²) (r metre). Uzun olcumler daha agir basar; nokta secme hatasi
/// mesafeden bagimsiz oldugu icin bu dogru agirliktir.
public func fitScaleFactor(_ pairs: [CalibrationPair]) throws -> Double {
    guard !pairs.isEmpty else { throw CalibrationError.noPairs }
    for pair in pairs {
        guard pair.measuredMeters > 0 else { throw CalibrationError.nonPositiveMeasured }
        guard pair.realMillimeters > 0 else { throw CalibrationError.nonPositiveReal }
    }
    let numerator = pairs.reduce(0) { $0 + $1.measuredMeters * $1.realMillimeters / 1000 }
    let denominator = pairs.reduce(0) { $0 + $1.measuredMeters * $1.measuredMeters }
    return numerator / denominator
}

/// Katsayi uygulandiktan sonra kalan hata (mm): olculen − gercek.
public func residualMillimeters(_ pair: CalibrationPair, scaleFactor: Double) -> Double {
    pair.measuredMeters * scaleFactor * 1000 - pair.realMillimeters
}

/// Olcek katsayisi: (gercek mm / 1000) / olculen metre.
public func scaleFactor(measuredMeters: Double, realMillimeters: Double) throws -> Double {
    guard measuredMeters > 0 else { throw CalibrationError.nonPositiveMeasured }
    guard realMillimeters > 0 else { throw CalibrationError.nonPositiveReal }
    return (realMillimeters / 1000) / measuredMeters
}

public func average(_ values: [Double]) -> Double? {
    guard !values.isEmpty else { return nil }
    return values.reduce(0, +) / Double(values.count)
}

/// Bosluklari kirpar; `,` ve `.` ondalik ayirici kabul edilir.
public func parseDecimal(_ text: String) -> Double? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    guard let value = Double(trimmed.replacingOccurrences(of: ",", with: ".")),
          value.isFinite else { return nil }
    return value
}
