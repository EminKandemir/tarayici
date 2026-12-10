import XCTest
@testable import ScanCore

final class STLWriterTests: XCTestCase {
    private func float(_ data: Data, at offset: Int) -> Float {
        var bits: UInt32 = 0
        for i in 0..<4 { bits |= UInt32(data[data.startIndex + offset + i]) << (8 * UInt32(i)) }
        return Float(bitPattern: bits)
    }

    func testSingleTriangle() {
        let mesh = Mesh(positions: [[0, 0, 0], [1, 0, 0], [0, 1, 0]], triangles: [[0, 1, 2]])
        let data = STLWriter.binary(mesh, header: "test")
        XCTAssertEqual(data.count, 84 + 50)
        XCTAssertEqual(Array(data[80..<84]), [1, 0, 0, 0])
        XCTAssertEqual(Array(data[0..<4]), Array("test".utf8))
        XCTAssertEqual(data[4], 0)
        XCTAssertEqual(
            [float(data, at: 84), float(data, at: 88), float(data, at: 92)], [0, 0, 1])
        XCTAssertEqual(float(data, at: 84 + 12 + 12), 1)  // second vertex x
        XCTAssertEqual(Array(data[(84 + 48)..<(84 + 50)]), [0, 0])
    }

    func testLongHeaderTruncated() {
        let mesh = Mesh(positions: [], triangles: [])
        let data = STLWriter.binary(mesh, header: String(repeating: "A", count: 200))
        XCTAssertEqual(data.count, 84)
        XCTAssertEqual(data[79], UInt8(ascii: "A"))
    }

    func testDegenerateNormalIsZero() {
        let mesh = Mesh(positions: [[0, 0, 0], [1, 0, 0], [2, 0, 0]], triangles: [[0, 1, 2]])
        let data = STLWriter.binary(mesh, header: "")
        XCTAssertEqual(
            [float(data, at: 84), float(data, at: 88), float(data, at: 92)], [0, 0, 0])
    }
}
