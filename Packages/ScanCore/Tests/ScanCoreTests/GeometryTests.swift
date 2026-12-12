import XCTest
@testable import ScanCore

final class GeometryTests: XCTestCase {
    func testDistance() {
        XCTAssertEqual(distanceMeters([0, 0, 0], [0.3, 0.4, 0]), 0.5, accuracy: 1e-6)
    }

    func testNearestVertex() {
        XCTAssertEqual(nearestVertex(to: [0.9, 0, 0], in: [[0, 0, 0], [1, 0, 0]]), 1)
    }

    func testNearestVertexEmpty() {
        XCTAssertNil(nearestVertex(to: [0, 0, 0], in: []))
    }
}
