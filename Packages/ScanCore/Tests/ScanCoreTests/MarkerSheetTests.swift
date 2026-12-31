import XCTest
@testable import ScanCore

final class MarkerSheetTests: XCTestCase {
    private var allTags: [MarkerSheet.Tag] {
        MarkerSheet.tags + MarkerSheet.strips.flatMap { [$0.a, $0.b] }
    }

    func testTagsStayInsidePrintableArea() {
        let margin = 8.0
        let half = MarkerSheet.tagFootprint / 2
        for t in allTags {
            XCTAssertGreaterThanOrEqual(t.x - half, margin, "etiket \(t.id)")
            XCTAssertLessThanOrEqual(t.x + half, MarkerSheet.pageWidth - margin, "etiket \(t.id)")
            XCTAssertGreaterThanOrEqual(t.y - half, margin, "etiket \(t.id)")
            XCTAssertLessThanOrEqual(t.y + half, MarkerSheet.pageHeight - margin, "etiket \(t.id)")
        }
    }

    func testSheetTagsDoNotOverlapAndIdsAreDrawable() {
        let tags = MarkerSheet.tags
        for i in tags.indices {
            for j in tags.indices where j > i {
                let apart = abs(tags[i].x - tags[j].x) >= MarkerSheet.tagFootprint
                    || abs(tags[i].y - tags[j].y) >= MarkerSheet.tagFootprint
                XCTAssertTrue(apart, "etiket \(tags[i].id) ve \(tags[j].id) üst üste")
            }
        }
        XCTAssertEqual(Set(allTags.map(\.id)).count, allTags.count)
        for t in allTags {
            XCTAssertNotNil(AprilTag36h11.cells(id: t.id), "etiket \(t.id)")
        }
        XCTAssertEqual(MarkerSheet.tagSize, MarkerSheet.cellSize * Double(AprilTag36h11.cellsPerSide))
        XCTAssertEqual(MarkerSheet.tagFootprint, MarkerSheet.tagSize + 2 * MarkerSheet.cellSize)
    }

    func testBarsAre140AndFitACaliper() {
        let x = MarkerSheet.barX
        let y = MarkerSheet.barY
        XCTAssertEqual(x.y0, x.y1)
        XCTAssertEqual(x.x1 - x.x0, MarkerSheet.barLength, accuracy: 1e-9)
        XCTAssertEqual(y.x0, y.x1)
        XCTAssertEqual(y.y1 - y.y0, MarkerSheet.barLength, accuracy: 1e-9)
        XCTAssertLessThanOrEqual(MarkerSheet.barLength, 150)
    }

    func testPrintScale() {
        let scale = MarkerSheet.printScale(barX: 140.7, barY: nil)
        XCTAssertEqual(scale.x, 1.005, accuracy: 1e-9)
        XCTAssertEqual(scale.y, 1)
        XCTAssertEqual(MarkerSheet.printScale(barX: 0, barY: -1), .nominal)
    }

    func testDistanceUsesPrintScalePerAxis() {
        let tags = MarkerSheet.tags
        XCTAssertEqual(MarkerSheet.distanceMillimeters(tags[0], tags[2], scale: .nominal), 160, accuracy: 1e-9)
        XCTAssertEqual(
            MarkerSheet.distanceMillimeters(tags[0], tags[2], scale: .init(x: 1.01, y: 1)), 161.6, accuracy: 1e-9)
        XCTAssertEqual(
            MarkerSheet.distanceMillimeters(tags[0], tags[5], scale: .init(x: 1.01, y: 0.99)), 224.73, accuracy: 1e-9)
        for strip in MarkerSheet.strips {
            XCTAssertEqual(MarkerSheet.distanceMillimeters(strip.a, strip.b, scale: .nominal), 240, accuracy: 1e-9)
        }
    }

    func testMarkerSetIsYUpAndScaled() {
        let set = MarkerSheet.markerSet(scale: .init(x: 1.01, y: 0.99))
        XCTAssertEqual(set.family, "tag36h11")
        XCTAssertEqual(set.tagSizeMillimeters, 24, accuracy: 1e-9)
        XCTAssertEqual(set.groups.map(\.name), ["sayfa", "serit-1", "serit-2"])
        XCTAssertEqual(set.groups.map(\.tags.count), [8, 2, 2])
        let first = set.groups[0].tags[0]
        XCTAssertEqual(first.id, 0)
        XCTAssertEqual(first.x, 25.25, accuracy: 1e-9)
        XCTAssertEqual(first.y, (297 - 35) * 0.99, accuracy: 1e-9)
        // Sayfada altta olan etiket (5) y-yukarı çerçevede üstteki etiketten (0) aşağıda kalır.
        XCTAssertLessThan(set.groups[0].tags[5].y, first.y)
    }

    func testDistancesCSV() {
        let lines = MarkerSheet.distancesCSV(scale: .nominal).split(separator: "\n")
        XCTAssertEqual(lines.count, 1 + 28 + 2)
        XCTAssertEqual(lines.first, "etiket_a,etiket_b,mesafe_mm,mesafe_m")
        XCTAssertEqual(lines[1], "0,1,80.00,0.08000")
        XCTAssertEqual(lines.last, "10,11,240.00,0.24000")
    }
}
