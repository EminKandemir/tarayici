import XCTest
@testable import ScanCore

final class AppLogTests: XCTestCase {
    func testKeepsLast500() {
        let log = AppLog()
        for i in 0...500 {
            log.add("mesaj\(i)")
        }
        XCTAssertEqual(log.lines.count, 500)
        XCTAssertTrue(log.lines.first?.hasSuffix("mesaj1") ?? false)
        XCTAssertTrue(log.lines.last?.hasSuffix("mesaj500") ?? false)
    }

    func testTextJoinsWithNewline() {
        let log = AppLog()
        log.add("a")
        log.add("b")
        XCTAssertEqual(log.text(), log.lines.joined(separator: "\n"))
        XCTAssertEqual(log.lines.count, 2)
        XCTAssertTrue(log.text().contains("\n"))
    }

    func testLineFormatIsTimeThenMessage() {
        let log = AppLog()
        log.add("merhaba")
        let line = log.lines[0]
        // "HH:mm:ss merhaba"
        XCTAssertEqual(line.count, "00:00:00 merhaba".count)
        XCTAssertTrue(line.hasSuffix(" merhaba"))
        let chars = Array(line)
        XCTAssertEqual(chars[2], ":")
        XCTAssertEqual(chars[5], ":")
    }
}
