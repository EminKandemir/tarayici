import XCTest
@testable import ScanCore

final class MeshTests: XCTestCase {
    private func triangle() -> Mesh {
        Mesh(positions: [[0, 0, 0], [1, 0, 0], [0, 1, 0]], triangles: [[0, 1, 2]])
    }

    func testScaledToMillimeters() {
        let scaled = triangle().scaled(by: Mesh.metersToMillimeters)
        XCTAssertEqual(scaled.positions[1], [1000, 0, 0])
        XCTAssertEqual(scaled.triangles, [[0, 1, 2]])
    }

    func testMergedShiftsIndices() {
        let merged = Mesh.merged([triangle(), triangle()])
        XCTAssertEqual(merged.positions.count, 6)
        XCTAssertEqual(merged.triangles, [[0, 1, 2], [3, 4, 5]])
    }

    func testMergedEmpty() {
        XCTAssertEqual(Mesh.merged([]), Mesh(positions: [], triangles: []))
    }
}
