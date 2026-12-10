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

    /// 0,1 m ölçülen ve 120 mm olan mesafe: dışa aktarılan köşe 120 mm olmalı.
    func testExportMeshAppliesCalibrationAndMillimeters() throws {
        let factor = try scaleFactor(measuredMeters: 0.1, realMillimeters: 120)
        let mesh = Mesh(positions: [[0.1, 0, 0], [0, 0.1, 0], [0, 0, 0.1]], triangles: [[0, 1, 2]])
        let exported = exportMesh(mesh, scaleFactor: factor)
        XCTAssertEqual(exported.positions[0].x, 120, accuracy: 1e-3)
        XCTAssertEqual(exported.triangles, mesh.triangles)

        // STL: 84 bayt başlık + sayı, sonra normal (12 bayt), ardından ilk köşe x.
        let data = STLWriter.binary(exported, header: "test")
        let offset = 84 + 12
        var bits: UInt32 = 0
        for i in 0..<4 { bits |= UInt32(data[data.startIndex + offset + i]) << (8 * UInt32(i)) }
        XCTAssertEqual(Float(bitPattern: bits), 120, accuracy: 1e-3)
    }
}
