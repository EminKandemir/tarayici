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

    // MARK: - Dosya

    private func tempLogURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("AppLogTests-\(UUID().uuidString).txt")
    }

    private func fileLines(_ url: URL) throws -> [String] {
        String(decoding: try Data(contentsOf: url), as: UTF8.self)
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map(String.init)
    }

    func testLinesPersistToFileAndReload() throws {
        let url = tempLogURL()
        defer { try? FileManager.default.removeItem(at: url) }

        let log = AppLog()
        log.attachFile(url)
        log.add("bir")
        log.add("iki")
        XCTAssertEqual(try fileLines(url), log.lines)

        let reloaded = AppLog()
        reloaded.attachFile(url)
        XCTAssertEqual(reloaded.lines, log.lines)
        reloaded.add("üç")
        XCTAssertEqual(reloaded.lines.count, 3)
        XCTAssertTrue(try fileLines(url).last?.hasSuffix(" üç") ?? false)
    }

    func testReloadKeepsOnlyLast500() throws {
        let url = tempLogURL()
        defer { try? FileManager.default.removeItem(at: url) }

        let log = AppLog()
        log.attachFile(url)
        for i in 0..<700 {
            log.add("mesaj\(i)")
        }

        let reloaded = AppLog()
        reloaded.attachFile(url)
        XCTAssertEqual(reloaded.lines.count, 500)
        XCTAssertTrue(reloaded.lines.first?.hasSuffix(" mesaj200") ?? false)
        XCTAssertTrue(reloaded.lines.last?.hasSuffix(" mesaj699") ?? false)
    }

    func testFileTrimmedPast1000Lines() throws {
        let url = tempLogURL()
        defer { try? FileManager.default.removeItem(at: url) }

        let log = AppLog()
        log.attachFile(url)
        for i in 0...1000 {
            log.add("mesaj\(i)")
        }
        let lines = try fileLines(url)
        XCTAssertLessThanOrEqual(lines.count, 1000)
        XCTAssertTrue(lines.last?.hasSuffix(" mesaj1000") ?? false)
        XCTAssertEqual(Array(lines.suffix(500)), log.lines)
    }
}
