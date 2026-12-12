import XCTest
@testable import ScanCore

final class ThreeMFWriterTests: XCTestCase {
    func testCRC32KnownValue() {
        XCTAssertEqual(crc32(Data("123456789".utf8)), 0xCBF4_3926)
    }

    func testModelXMLUsesMillimetersAndSkipsDegenerateTriangles() {
        let mesh = Mesh(positions: [[0, 0, 0], [1.5, 0, 0], [0, 1, 0]], triangles: [[0, 1, 2], [0, 0, 1]])
        let xml = ThreeMFWriter.modelXML(mesh)
        XCTAssertTrue(xml.contains("unit=\"millimeter\""))
        XCTAssertTrue(xml.contains("<vertex x=\"1.5\" y=\"0.0\" z=\"0.0\"/>"))
        XCTAssertTrue(xml.contains("<triangle v1=\"0\" v2=\"1\" v3=\"2\"/>"))
        XCTAssertFalse(xml.contains("v1=\"0\" v2=\"0\""))
    }

    func testPackageIsZipWithRequiredParts() {
        let data = ThreeMFWriter.data(Mesh(positions: [[0, 0, 0], [1, 0, 0], [0, 1, 0]], triangles: [[0, 1, 2]]))
        let bytes = [UInt8](data)
        XCTAssertEqual(Array(bytes.prefix(4)), [0x50, 0x4B, 0x03, 0x04])
        let tail = Array(bytes.suffix(22))
        XCTAssertEqual(Array(tail.prefix(4)), [0x50, 0x4B, 0x05, 0x06])
        XCTAssertEqual(UInt16(tail[10]) | UInt16(tail[11]) << 8, 3)  // dosya sayısı
        let text = String(decoding: bytes, as: UTF8.self)
        for part in ["[Content_Types].xml", "_rels/.rels", "3D/3dmodel.model"] {
            XCTAssertTrue(text.contains(part), part)
        }
    }
}

final class ZipFileWriterTests: XCTestCase {
    func testFileWriterMatchesInMemoryWriter() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("zip-\(UUID().uuidString).zip")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try ZipFileWriter(url: url)
        try writer.add(path: "a.txt", data: Data("merhaba".utf8))
        try writer.add(path: "IMG_0001.jpg", data: Data([0xFF, 0xD8, 0xFF]))
        try writer.finish()

        var memory = ZipStoreWriter()
        memory.add(path: "a.txt", data: Data("merhaba".utf8))
        memory.add(path: "IMG_0001.jpg", data: Data([0xFF, 0xD8, 0xFF]))
        XCTAssertEqual(try Data(contentsOf: url), memory.finish())
    }
}
