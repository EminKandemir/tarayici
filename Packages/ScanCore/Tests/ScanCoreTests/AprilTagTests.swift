import XCTest
@testable import ScanCore

final class AprilTagTests: XCTestCase {
    private func rows(_ id: Int) -> [String]? {
        AprilTag36h11.cells(id: id)?.map { row in row.map { $0 ? "1" : "0" }.joined() }
    }

    /// Beklenen desenler AprilRobotics/apriltag tag36h11.c + apriltag_to_image kuralından
    /// (1 = beyaz, üst satır önce, siyah kenar dahil).
    func testKnownPatterns() {
        XCTAssertEqual(rows(0), ["00000000", "01101010", "00111010", "00110000", "01010000", "00101100", "00001000", "00000000"])
        XCTAssertEqual(rows(1), ["00000000", "01101100", "00101110", "01111000", "00110000", "01011010", "00010010", "00000000"])
        XCTAssertEqual(rows(2), ["00000000", "01101110", "00100100", "01000000", "00010010", "00001000", "00011100", "00000000"])
        XCTAssertEqual(rows(6), ["00000000", "00000010", "00101100", "01010010", "00111010", "00000100", "00001010", "00000000"])
        XCTAssertEqual(rows(11), ["00000000", "00011110", "01111110", "01001010", "01000100", "01100110", "00101010", "00000000"])
    }

    func testBorderIsBlackAndPatternsDiffer() {
        var seen = Set<[String]>()
        for id in 0..<AprilTag36h11.codes.count {
            guard let pattern = rows(id) else {
                XCTFail("ID \(id) deseni yok")
                continue
            }
            XCTAssertEqual(pattern.count, 8)
            XCTAssertEqual(pattern.first, "00000000")
            XCTAssertEqual(pattern.last, "00000000")
            for row in pattern {
                XCTAssertEqual(row.count, 8)
                XCTAssertEqual(row.first, "0")
                XCTAssertEqual(row.last, "0")
            }
            XCTAssertTrue(seen.insert(pattern).inserted, "ID \(id) deseni tekrar ediyor")
        }
    }

    func testUnknownIdIsNil() {
        XCTAssertNil(AprilTag36h11.cells(id: -1))
        XCTAssertNil(AprilTag36h11.cells(id: AprilTag36h11.codes.count))
    }
}
