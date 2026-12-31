import XCTest
@testable import ScanCore

final class CalibrationTests: XCTestCase {
    func testScaleFactor() throws {
        XCTAssertEqual(try scaleFactor(measuredMeters: 0.1, realMillimeters: 120), 1.2, accuracy: 1e-9)
    }

    func testScaleFactorRejectsNonPositiveMeasured() {
        XCTAssertThrowsError(try scaleFactor(measuredMeters: 0, realMillimeters: 120)) {
            XCTAssertEqual($0 as? CalibrationError, .nonPositiveMeasured)
        }
    }

    func testScaleFactorRejectsNonPositiveReal() {
        for real in [0.0, -5.0] {
            XCTAssertThrowsError(try scaleFactor(measuredMeters: 0.1, realMillimeters: real)) {
                XCTAssertEqual($0 as? CalibrationError, .nonPositiveReal)
            }
        }
    }

    func testParseDecimal() {
        XCTAssertEqual(parseDecimal("120,5"), 120.5)
        XCTAssertEqual(parseDecimal(" 120.5 "), 120.5)
        XCTAssertNil(parseDecimal(""))
        XCTAssertNil(parseDecimal("abc"))
    }

    func testAverage() {
        XCTAssertEqual(average([1, 2, 3]), 2)
        XCTAssertNil(average([]))
    }

    func testFitScaleFactorSinglePairMatchesScaleFactor() throws {
        let pair = CalibrationPair(measuredMeters: 0.1, realMillimeters: 120)
        XCTAssertEqual(try fitScaleFactor([pair]), 1.2, accuracy: 1e-9)
    }

    func testFitScaleFactorLeastSquares() throws {
        // s = (0.1·0.1 + 0.2·0.21) / (0.01 + 0.04) = 0.052 / 0.05 = 1.04
        let pairs = [
            CalibrationPair(measuredMeters: 0.1, realMillimeters: 100),
            CalibrationPair(measuredMeters: 0.2, realMillimeters: 210),
        ]
        let s = try fitScaleFactor(pairs)
        XCTAssertEqual(s, 1.04, accuracy: 1e-9)
        XCTAssertEqual(residualMillimeters(pairs[0], scaleFactor: s), 4, accuracy: 1e-9)
        XCTAssertEqual(residualMillimeters(pairs[1], scaleFactor: s), -2, accuracy: 1e-9)
    }

    func testFitScaleFactorRejectsBadInput() {
        XCTAssertThrowsError(try fitScaleFactor([])) {
            XCTAssertEqual($0 as? CalibrationError, .noPairs)
        }
        XCTAssertThrowsError(try fitScaleFactor([CalibrationPair(measuredMeters: 0, realMillimeters: 10)])) {
            XCTAssertEqual($0 as? CalibrationError, .nonPositiveMeasured)
        }
        XCTAssertThrowsError(try fitScaleFactor([CalibrationPair(measuredMeters: 0.1, realMillimeters: 0)])) {
            XCTAssertEqual($0 as? CalibrationError, .nonPositiveReal)
        }
    }

    func testCalibrateKeepsCheckPairsOutOfTheFit() throws {
        // Ölçek yalnızca ilk çiftten: 1.2. Kontrol: 0.05 m · 1.2 · 1000 = 60 mm, bilinen 59.5 -> +0.5.
        let result = try calibrate([
            CalibrationPair(measuredMeters: 0.1, realMillimeters: 120),
            CalibrationPair(measuredMeters: 0.05, realMillimeters: 59.5, isCheck: true),
        ])
        XCTAssertEqual(result.scaleFactor, 1.2, accuracy: 1e-9)
        XCTAssertEqual(result.fitResidualsMillimeters.count, 1)
        XCTAssertEqual(result.fitResidualsMillimeters[0], 0, accuracy: 1e-9)
        XCTAssertEqual(result.checkErrorsMillimeters.count, 1)
        XCTAssertEqual(result.checkErrorsMillimeters[0], 0.5, accuracy: 1e-9)
        XCTAssertEqual(result.worstCheckMillimeters ?? 0, 0.5, accuracy: 1e-9)
    }

    func testCalibrateWithoutChecksHasNoCheckError() throws {
        let result = try calibrate([CalibrationPair(measuredMeters: 0.1, realMillimeters: 120)])
        XCTAssertTrue(result.checkErrorsMillimeters.isEmpty)
        XCTAssertNil(result.worstCheckMillimeters)
    }

    func testCalibrateNeedsAFitPairAndValidChecks() {
        XCTAssertThrowsError(try calibrate([CalibrationPair(measuredMeters: 0.1, realMillimeters: 120, isCheck: true)])) {
            XCTAssertEqual($0 as? CalibrationError, .noPairs)
        }
        XCTAssertThrowsError(try calibrate([
            CalibrationPair(measuredMeters: 0.1, realMillimeters: 120),
            CalibrationPair(measuredMeters: 0, realMillimeters: 10, isCheck: true),
        ])) {
            XCTAssertEqual($0 as? CalibrationError, .nonPositiveMeasured)
        }
    }

    func testWorstByMagnitudeKeepsSign() {
        XCTAssertEqual(worstByMagnitude([0.2, -0.7, 0.5]), -0.7)
        XCTAssertNil(worstByMagnitude([]))
    }
}
