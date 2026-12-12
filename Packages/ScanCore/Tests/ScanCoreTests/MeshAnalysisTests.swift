import XCTest
@testable import ScanCore

final class MeshAnalysisTests: XCTestCase {
    /// Kapalı dörtyüzlü: 4 köşe, 4 yüz.
    private func tetrahedron() -> Mesh {
        Mesh(
            positions: [[0, 0, 0], [1, 0, 0], [0, 1, 0], [0, 0, 1]],
            triangles: [[0, 2, 1], [0, 1, 3], [1, 2, 3], [0, 3, 2]]
        )
    }

    func testClosedMeshHasNoBoundary() {
        XCTAssertEqual(boundaryEdgeCount(tetrahedron()), 0)
    }

    func testMissingFaceLeavesThreeBoundaryEdges() {
        var mesh = tetrahedron()
        mesh.triangles.removeLast()
        XCTAssertEqual(boundaryEdgeCount(mesh), 3)
    }

    func testDuplicatedSeamVerticesAreWelded() {
        // Son yüz, aynı konumda çoğaltılmış köşeleri (doku dikişi) kullanıyor.
        var mesh = tetrahedron()
        mesh.positions += [[0, 0, 0], [0, 0, 1], [0, 1, 0]]
        mesh.triangles[3] = [4, 5, 6]
        XCTAssertEqual(boundaryEdgeCount(mesh), 0)
    }

    func testCadOrientedRotatesYUpToZUpAndSitsOnFloor() {
        // Y-yukarı: 10 genişlik (x), 20 yükseklik (y), 30 derinlik (z).
        let mesh = Mesh(positions: [[0, 0, 0], [10, 20, 30]], triangles: [])
        let oriented = cadOriented(mesh)
        // Yükseklik artık Z; taban Z = 0, XY merkezde.
        XCTAssertEqual(oriented.positions[0], [-5, 15, 0])
        XCTAssertEqual(oriented.positions[1], [5, -15, 20])
    }

    func testCadOrientedKeepsDistances() {
        let mesh = tetrahedron()
        let oriented = cadOriented(mesh)
        XCTAssertEqual(
            distanceMeters(oriented.positions[1], oriented.positions[3]),
            distanceMeters(mesh.positions[1], mesh.positions[3]),
            accuracy: 1e-6
        )
        XCTAssertEqual(oriented.triangles, mesh.triangles)
    }

    func testCadOrientedEmptyMesh() {
        XCTAssertEqual(cadOriented(Mesh(positions: [], triangles: [])).positions, [])
    }
}
