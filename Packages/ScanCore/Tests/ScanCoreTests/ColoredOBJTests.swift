import XCTest
@testable import ScanCore

final class ColoredOBJTests: XCTestCase {
    private func texturedTriangle() -> Mesh {
        Mesh(
            positions: [[0, 0, 0], [1, 0, 0], [0, 1, 0]],
            triangles: [[0, 1, 2]],
            texCoords: [[0, 0], [1, 0], [0.25, 0.75]]
        )
    }

    func testObjTextHasMaterialUVAndFaceIndices() {
        let text = ColoredOBJ.objText(texturedTriangle(), mtlFileName: "Fare_mm.mtl")
        XCTAssertTrue(text.hasPrefix("mtllib Fare_mm.mtl\nusemtl material0\n"))
        XCTAssertTrue(text.contains("vt 0.25 0.75\n"))
        XCTAssertTrue(text.contains("f 1/1 2/2 3/3\n"))
    }

    func testObjTextWithoutUVWritesPlainFaces() {
        let mesh = Mesh(positions: [[0, 0, 0], [1, 0, 0], [0, 1, 0]], triangles: [[0, 1, 2]])
        let text = ColoredOBJ.objText(mesh, mtlFileName: "a.mtl")
        XCTAssertFalse(text.contains("vt "))
        XCTAssertTrue(text.contains("f 1 2 3\n"))
    }

    func testMtlReferencesTexture() {
        XCTAssertTrue(ColoredOBJ.mtlText(textureFileName: "Fare_mm.png").contains("map_Kd Fare_mm.png\n"))
    }

    func testPackageHoldsThreeFilesWithUTF8Names() {
        let data = ColoredOBJ.package(texturedTriangle(), baseName: "Ön_mm", png: Data([1, 2, 3]))
        let bytes = [UInt8](data)
        XCTAssertEqual(bytes[6], 0x00)
        XCTAssertEqual(bytes[7], 0x08)  // UTF-8 ad bayrağı
        let tail = Array(bytes.suffix(22))
        XCTAssertEqual(UInt16(tail[10]) | UInt16(tail[11]) << 8, 3)
        let text = String(decoding: bytes, as: UTF8.self)
        for name in ["Ön_mm.obj", "Ön_mm.mtl", "Ön_mm.png"] {
            XCTAssertTrue(text.contains(name), name)
        }
    }

    func testTransformsKeepTexCoords() {
        let mesh = texturedTriangle()
        XCTAssertEqual(exportMesh(mesh, scaleFactor: 1).texCoords, mesh.texCoords)
        XCTAssertEqual(cadOriented(mesh).texCoords, mesh.texCoords)
    }

    func testMergedKeepsUVOnlyWhenAllHaveThem() {
        let plain = Mesh(positions: [[0, 0, 0]], triangles: [])
        XCTAssertEqual(Mesh.merged([texturedTriangle(), texturedTriangle()]).texCoords.count, 6)
        XCTAssertEqual(Mesh.merged([texturedTriangle(), plain]).texCoords, [])
    }
}
