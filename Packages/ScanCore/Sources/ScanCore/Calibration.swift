import Foundation

public enum CalibrationError: Error, Equatable {
    case nonPositiveMeasured
    case nonPositiveReal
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
