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
    /// Kontrol cifti: olcek hesabina girmez, yalnizca gercek hatayi olcmek icin kullanilir.
    public var isCheck: Bool

    public init(measuredMeters: Double, realMillimeters: Double, isCheck: Bool = false) {
        self.measuredMeters = measuredMeters
        self.realMillimeters = realMillimeters
        self.isCheck = isCheck
    }
}

/// Kalibrasyon sonucu: katsayi, olcege giren ciftlerin kalan hatasi ve kontrol ciftlerinin hatasi (mm).
public struct CalibrationResult: Equatable, Sendable {
    public var scaleFactor: Double
    /// Olcegi belirleyen ciftlerin kalan hatasi (olculen − gercek). Iyimserdir: ayni ciftler olcegi de belirler.
    public var fitResidualsMillimeters: [Double]
    /// Olcege girmeyen kontrol ciftlerinin hatasi (olculen − gercek). Gercek hatayi bunlar gosterir.
    public var checkErrorsMillimeters: [Double]

    public init(scaleFactor: Double, fitResidualsMillimeters: [Double], checkErrorsMillimeters: [Double]) {
        self.scaleFactor = scaleFactor
        self.fitResidualsMillimeters = fitResidualsMillimeters
        self.checkErrorsMillimeters = checkErrorsMillimeters
    }

    /// Mutlak degerce en buyuk kontrol hatasi (isaretiyle); kontrol cifti yoksa nil.
    public var worstCheckMillimeters: Double? {
        worstByMagnitude(checkErrorsMillimeters)
    }
}

/// Mutlak degerce en buyuk eleman (isaretiyle); bos dizide nil.
public func worstByMagnitude(_ values: [Double]) -> Double? {
    values.max { abs($0) < abs($1) }
}

private func validate(_ pair: CalibrationPair) throws {
    guard pair.measuredMeters > 0 else { throw CalibrationError.nonPositiveMeasured }
    guard pair.realMillimeters > 0 else { throw CalibrationError.nonPositiveReal }
}

/// Birden cok olcumden olcek katsayisi: orijinden gecen en kucuk kareler,
/// s = Σ(m · r) / Σ(m²) (r metre). Uzun olcumler daha agir basar; nokta secme hatasi
/// mesafeden bagimsiz oldugu icin bu dogru agirliktir.
/// Verilen butun ciftler hesaba girer (`isCheck` burada dikkate alinmaz; bkz. `calibrate`).
public func fitScaleFactor(_ pairs: [CalibrationPair]) throws -> Double {
    guard !pairs.isEmpty else { throw CalibrationError.noPairs }
    for pair in pairs {
        try validate(pair)
    }
    let numerator = pairs.reduce(0) { $0 + $1.measuredMeters * $1.realMillimeters / 1000 }
    let denominator = pairs.reduce(0) { $0 + $1.measuredMeters * $1.measuredMeters }
    return numerator / denominator
}

/// Katsayi uygulandiktan sonra kalan hata (mm): olculen − gercek.
public func residualMillimeters(_ pair: CalibrationPair, scaleFactor: Double) -> Double {
    pair.measuredMeters * scaleFactor * 1000 - pair.realMillimeters
}

/// Kontrol ciftlerini ayirarak kalibrasyon: olcek yalnizca `isCheck == false` ciftlerden
/// hesaplanir; kontrol ciftleri bu olcekle olculup bilinen degerle karsilastirilir.
/// Olcege giren cift yoksa `.noPairs` atar.
public func calibrate(_ pairs: [CalibrationPair]) throws -> CalibrationResult {
    let fit = pairs.filter { !$0.isCheck }
    let checks = pairs.filter { $0.isCheck }
    for pair in checks {
        try validate(pair)
    }
    let factor = try fitScaleFactor(fit)
    return CalibrationResult(
        scaleFactor: factor,
        fitResidualsMillimeters: fit.map { residualMillimeters($0, scaleFactor: factor) },
        checkErrorsMillimeters: checks.map { residualMillimeters($0, scaleFactor: factor) }
    )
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
