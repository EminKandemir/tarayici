import XCTest
@testable import ScanCore

final class MarkerSheetTests: XCTestCase {
    func testNominalDistancesFitACaliper() {
        XCTAssertEqual(MarkerSheet.nominalMillimeters(.init(a: 1, b: 2)), 120, accuracy: 1e-9)
        XCTAssertEqual(MarkerSheet.nominalMillimeters(.init(a: 1, b: 3)), 115, accuracy: 1e-9)
        for pair in MarkerSheet.pairs {
            XCTAssertLessThanOrEqual(MarkerSheet.nominalMillimeters(pair), 150, pair.key)
        }
    }

    func testTargetsStayInsidePrintableArea() {
        let margin = 10.0
        for t in MarkerSheet.targets {
            XCTAssertGreaterThanOrEqual(t.x - MarkerSheet.targetRadius, margin)
            XCTAssertLessThanOrEqual(t.x + MarkerSheet.targetRadius, MarkerSheet.pageWidth - margin)
            XCTAssertGreaterThanOrEqual(t.y - MarkerSheet.targetRadius, margin)
            XCTAssertLessThanOrEqual(t.y + MarkerSheet.targetRadius, MarkerSheet.pageHeight - margin)
        }
    }

    func testDistancesCSVSkipsMissingAndGivesMeters() {
        let csv = MarkerSheet.distancesCSV([.init(a: 1, b: 2): 119.8, .init(a: 3, b: 4): 0])
        XCTAssertEqual(csv, "hedef_a,hedef_b,mesafe_mm,mesafe_m\n1,2,119.80,0.11980\n")
    }
}
