import XCTest
@testable import ScanCore

final class OBJWriterTests: XCTestCase {
    func testVerticesAndFaces() {
        let mesh = Mesh(positions: [[0.5, 0, 0], [1, 0, 0], [0, 1.25, 0]], triangles: [[0, 1, 2]])
        let lines = OBJWriter.text(mesh).split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.filter { $0.hasPrefix("v ") }.count, 3)
        XCTAssertTrue(lines.contains("f 1 2 3"))
        XCTAssertTrue(lines.contains { $0.hasPrefix("v 0.5 ") })
    }

    func testDecimalSeparatorIsLocaleIndependent() {
        let mesh = Mesh(positions: [[0.5, 0, 0], [1.5, 0, 0], [0, 1.25, 0]], triangles: [[0, 1, 2]])
        let vLines = OBJWriter.text(mesh).split(separator: "\n").filter { $0.hasPrefix("v ") }
        XCTAssertEqual(vLines.count, 3)
        for line in vLines { XCTAssertFalse(line.contains(",")) }
    }
}
