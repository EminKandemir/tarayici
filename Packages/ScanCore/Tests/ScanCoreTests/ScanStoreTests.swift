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

    func testOldMetaWithoutNewFieldsStillLoads() throws {
        let id = UUID()
        let dir = tmp.appendingPathComponent(id.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let json = "{\"createdAt\":\"2026-12-01T10:00:00Z\",\"id\":\"\(id.uuidString)\",\"mode\":\"area\",\"name\":\"Eski\",\"scaleFactor\":1.5}"
        try Data(json.utf8).write(to: dir.appendingPathComponent("meta.json"))
        let loaded = try XCTUnwrap(try store.list().first)
        XCTAssertEqual(loaded.name, "Eski")
        XCTAssertEqual(loaded.scaleFactor, 1.5)
        XCTAssertNil(loaded.checkErrorsMillimeters)
        XCTAssertNil(loaded.pc)
    }

    func testDisplayModelPrefersPCModel() throws {
        let meta = try store.create(name: "A", mode: .precise)
        XCTAssertFalse(store.hasPCModel(meta.id))
        XCTAssertEqual(store.displayModelURL(for: meta.id), store.modelURL(for: meta.id))
        try Data("v 0 0 0\n".utf8).write(to: store.pcModelURL(for: meta.id))
        XCTAssertTrue(store.hasPCModel(meta.id))
        XCTAssertEqual(store.displayModelURL(for: meta.id), store.pcModelURL(for: meta.id))
    }

    func testResetForRecaptureClearsPCModelAndCheck() throws {
        var meta = try store.create(name: "A", mode: .precise)
        meta.scaleFactor = 1.1
        meta.checkErrorsMillimeters = [0.4]
        meta.pc = PCReport(scaled: true)
        try store.save(meta)
        try Data("v 0 0 0\n".utf8).write(to: store.pcModelURL(for: meta.id))
        let reset = try store.resetForRecapture(meta)
        XCTAssertEqual(reset.scaleFactor, 1)
        XCTAssertNil(reset.checkErrorsMillimeters)
        XCTAssertNil(reset.pc)
        XCTAssertFalse(store.hasPCModel(meta.id))
    }

    func testEffectiveScaleFactor() {
        var meta = ScanMeta(id: UUID(), name: "A", createdAt: Date(), mode: .precise, scaleFactor: 1.3)
        XCTAssertEqual(meta.effectiveScaleFactor(usingPCModel: false), 1.3)
        XCTAssertTrue(meta.isScaled(usingPCModel: false))
        meta.pc = PCReport(scaled: true)
        XCTAssertEqual(meta.effectiveScaleFactor(usingPCModel: true), 1)
        XCTAssertTrue(meta.isScaled(usingPCModel: true))
        meta.pc = PCReport(scaled: false)
        meta.scaleFactor = 1
        XCTAssertFalse(meta.isScaled(usingPCModel: true))
    }
}
