import XCTest
@testable import ScanCore

final class CaptureCoverageTests: XCTestCase {
    func testRings() {
        XCTAssertEqual(CaptureCoverage.ring(pitchDownDegrees: -10), 0)
        XCTAssertEqual(CaptureCoverage.ring(pitchDownDegrees: 24.9), 0)
        XCTAssertEqual(CaptureCoverage.ring(pitchDownDegrees: 25), 1)
        XCTAssertEqual(CaptureCoverage.ring(pitchDownDegrees: 49.9), 1)
        XCTAssertEqual(CaptureCoverage.ring(pitchDownDegrees: 50), 2)
        XCTAssertEqual(CaptureCoverage.ring(pitchDownDegrees: 90), 2)
        XCTAssertEqual(CaptureCoverage.totalCount, 60)
    }

    func testCells() {
        XCTAssertEqual(CaptureCoverage.cell(pitchDownDegrees: 10, azimuthDegrees: 0), .init(ring: 0, sector: 0))
        XCTAssertEqual(CaptureCoverage.cell(pitchDownDegrees: 10, azimuthDegrees: 14.9), .init(ring: 0, sector: 0))
        XCTAssertEqual(CaptureCoverage.cell(pitchDownDegrees: 10, azimuthDegrees: 15), .init(ring: 0, sector: 1))
        XCTAssertEqual(CaptureCoverage.cell(pitchDownDegrees: 10, azimuthDegrees: 359.9), .init(ring: 0, sector: 23))
        XCTAssertEqual(CaptureCoverage.cell(pitchDownDegrees: 10, azimuthDegrees: 360), .init(ring: 0, sector: 0))
        XCTAssertEqual(CaptureCoverage.cell(pitchDownDegrees: 10, azimuthDegrees: -15), .init(ring: 0, sector: 23))
        XCTAssertEqual(CaptureCoverage.cell(pitchDownDegrees: 70, azimuthDegrees: 45), .init(ring: 2, sector: 1))
    }

    func testFillAndCounts() {
        var coverage = CaptureCoverage()
        XCTAssertEqual(coverage.filledCount, 0)
        let a = CaptureCoverage.Cell(ring: 0, sector: 3)
        let b = CaptureCoverage.Cell(ring: 2, sector: 11)
        coverage.fill(a)
        coverage.fill(a)
        coverage.fill(b)
        coverage.fill(.init(ring: 5, sector: 0))
        coverage.fill(.init(ring: 2, sector: 12))
        XCTAssertTrue(coverage.isFilled(a))
        XCTAssertTrue(coverage.isFilled(b))
        XCTAssertFalse(coverage.isFilled(.init(ring: 1, sector: 3)))
        XCTAssertFalse(coverage.isFilled(.init(ring: 5, sector: 0)))
        XCTAssertEqual(coverage.filledCount, 2)
        XCTAssertEqual(coverage.count(ring: 0), 1)
        XCTAssertEqual(coverage.count(ring: 1), 0)
        XCTAssertEqual(coverage.count(ring: 2), 1)
        XCTAssertEqual(coverage.count(ring: 9), 0)
    }

    func testCameraDirection() {
        // Telefon düz, ekran yukarı (birim duruş): arka kamera dümdüz aşağı bakar.
        XCTAssertEqual(cameraPitchAndAzimuth(m31: 0, m32: 0, m33: 1).pitchDownDegrees, 90, accuracy: 1e-9)
        // Kamera ufka, +X yönüne bakıyor.
        let ahead = cameraPitchAndAzimuth(m31: -1, m32: 0, m33: 0)
        XCTAssertEqual(ahead.pitchDownDegrees, 0, accuracy: 1e-9)
        XCTAssertEqual(ahead.azimuthDegrees, 0, accuracy: 1e-9)
        // +Y yönü 90°, −Y yönü 270°.
        XCTAssertEqual(cameraPitchAndAzimuth(m31: 0, m32: -1, m33: 0).azimuthDegrees, 90, accuracy: 1e-9)
        XCTAssertEqual(cameraPitchAndAzimuth(m31: 0, m32: 1, m33: 0).azimuthDegrees, 270, accuracy: 1e-9)
        // 45° aşağı.
        let s = 0.5.squareRoot()
        XCTAssertEqual(cameraPitchAndAzimuth(m31: -s, m32: 0, m33: s).pitchDownDegrees, 45, accuracy: 1e-9)
        // Yuvarlama taşması asin'i bozmasın.
        XCTAssertEqual(cameraPitchAndAzimuth(m31: 0, m32: 0, m33: 1.0000001).pitchDownDegrees, 90, accuracy: 1e-9)
    }
}
