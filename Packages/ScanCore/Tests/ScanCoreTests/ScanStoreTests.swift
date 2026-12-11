import XCTest
@testable import ScanCore

final class ScanStoreTests: XCTestCase {
    private var tmp: URL!
    private var store: ScanStore!

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("ScanStoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        store = ScanStore(root: tmp)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tmp)
    }

    func testCreateMakesFolderAndImages() throws {
        let meta = try store.create(name: "A", mode: .object)
        var isDir: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.imagesFolder(for: meta.id).path, isDirectory: &isDir))
        XCTAssertTrue(isDir.boolValue)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.folder(for: meta.id).appendingPathComponent("meta.json").path))
        XCTAssertEqual(meta.scaleFactor, 1)
    }

    func testListNewestFirst() throws {
        var a = try store.create(name: "eski", mode: .object)
        var b = try store.create(name: "yeni", mode: .area)
        a.createdAt = Date(timeIntervalSince1970: 1_000)
        b.createdAt = Date(timeIntervalSince1970: 2_000)
        try store.save(a)
        try store.save(b)
        XCTAssertEqual(try store.list().map(\.name), ["yeni", "eski"])
    }

    func testSaveRoundTripsScaleFactor() throws {
        var m = try store.create(name: "A", mode: .object)
        m.scaleFactor = 1.25
        try store.save(m)
        XCTAssertEqual(try store.list().first?.scaleFactor, 1.25)
    }

    func testDeleteRemovesFolder() throws {
        let m = try store.create(name: "A", mode: .object)
        try store.delete(id: m.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.folder(for: m.id).path))
        XCTAssertTrue(try store.list().isEmpty)
    }

    func testResetForRecaptureClearsImagesModelAndScale() throws {
        var m = try store.create(name: "A", mode: .object)
        m.scaleFactor = 1.25
        try store.save(m)
        let fm = FileManager.default
        try Data("jpg".utf8).write(to: store.imagesFolder(for: m.id).appendingPathComponent("1.heic"))
        try Data("usdz".utf8).write(to: store.modelURL(for: m.id))

        let reset = try store.resetForRecapture(m)

        XCTAssertEqual(reset.scaleFactor, 1)
        XCTAssertEqual(try store.list().first?.scaleFactor, 1)
        XCTAssertFalse(fm.fileExists(atPath: store.modelURL(for: m.id).path))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: store.imagesFolder(for: m.id).path), [])
    }

    func testCorruptMetaIsSkipped() throws {
        let good = try store.create(name: "iyi", mode: .object)
        let bad = try store.create(name: "kötü", mode: .object)
        try Data("{ bozuk".utf8).write(to: store.folder(for: bad.id).appendingPathComponent("meta.json"))
        let listed = try store.list()
        XCTAssertEqual(listed.map(\.id), [good.id])
    }

    func testExportFileName() {
        XCTAssertEqual(exportFileName(name: "Konsol cebi / sol", ext: "stl"), "Konsol_cebi___sol.stl")
        XCTAssertEqual(exportFileName(name: "  ", ext: "stl"), "tarama.stl")
        XCTAssertEqual(exportFileName(name: "Ön göğüs", ext: "stl"), "Ön_göğüs.stl")
        XCTAssertEqual(exportFileName(name: "Fare", ext: "3mf", suffix: "_mm"), "Fare_mm.3mf")
    }
}
