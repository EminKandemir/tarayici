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
}
