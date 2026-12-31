import XCTest
@testable import ScanCore

final class PCProtocolTests: XCTestCase {
    func testEndpointParsing() {
        XCTAssertEqual(PCEndpoint("192.168.1.23:9000")?.display, "192.168.1.23:9000")
        XCTAssertEqual(PCEndpoint(" http://192.168.1.23/ ")?.display, "192.168.1.23:8765")
        XCTAssertEqual(PCEndpoint("PC-Adi.local")?.host, "pc-adi.local")
        XCTAssertEqual(PCEndpoint("10.0.0.5")?.url("/jobs")?.absoluteString, "http://10.0.0.5:8765/jobs")
        XCTAssertNil(PCEndpoint(""))
        XCTAssertNil(PCEndpoint("192.168.1.23:0"))
        XCTAssertNil(PCEndpoint("192.168.1.23:abc"))
        XCTAssertNil(PCEndpoint("a b"))
        XCTAssertNil(PCEndpoint("1.2.3.4:5:6"))
        XCTAssertNil(PCEndpoint("ornek.com/yol"))
    }

    func testCodeValidationAndPhotoName() {
        XCTAssertTrue(isValidPCCode("482913"))
        XCTAssertFalse(isValidPCCode("48291"))
        XCTAssertFalse(isValidPCCode("48291a"))
        XCTAssertFalse(isValidPCCode("４８２９１３"))
        XCTAssertEqual(pcPhotoName(index: 7), "IMG_0007.jpg")
    }

    func testJobRequestEncodesSnakeCase() throws {
        let request = PCJobRequest(
            name: "Konsol", photoCount: 3, quality: "normal",
            markers: MarkerSheet.markerSet(scale: .nominal))
        let data = try JSONEncoder().encode(request)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["name"] as? String, "Konsol")
        XCTAssertEqual(object["photo_count"] as? Int, 3)
        let markers = try XCTUnwrap(object["markers"] as? [String: Any])
        XCTAssertEqual(markers["tag_size_mm"] as? Double, 24)
        XCTAssertEqual((markers["groups"] as? [[String: Any]])?.count, 3)
        XCTAssertEqual(object["crop"] as? Bool, true)
    }

    func testJobRequestCropOff() throws {
        let request = PCJobRequest(name: "Konsol", photoCount: 3, quality: "high", markers: nil, crop: false)
        let data = try JSONEncoder().encode(request)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["crop"] as? Bool, false)
    }

    func testStatusDecoding() throws {
        let json = #"{"status":"done","step":"Bitti","progress":1.4,"message":"","report":{"scaled":true,"scale_source":"sayfa","tags_seen":[0,1,2],"fit_rms_mm":0.12,"check_max_mm":null,"check_count":0,"triangles":1000,"output_folder":"E:\\Taramalar\\x","warnings":["a"]}}"#
        let status = try JSONDecoder().decode(PCJobStatus.self, from: Data(json.utf8))
        XCTAssertEqual(status.state, .done)
        XCTAssertEqual(status.step, "Bitti")
        XCTAssertEqual(status.progress, 1)
        let report = try XCTUnwrap(status.report)
        XCTAssertTrue(report.scaled)
        XCTAssertEqual(report.scaleSource, "sayfa")
        XCTAssertEqual(report.tagsSeen, [0, 1, 2])
        XCTAssertEqual(report.fitRMSMillimeters ?? 0, 0.12, accuracy: 1e-12)
        XCTAssertNil(report.checkMaxMillimeters)
        XCTAssertFalse(report.cropped)
        XCTAssertEqual(report.triangles, 1000)
        XCTAssertEqual(report.outputFolder, "E:\\Taramalar\\x")
        XCTAssertEqual(report.warnings, ["a"])
        XCTAssertEqual(report.photosTotal, 0)
    }

    func testUnknownStatusAndMissingFields() throws {
        let status = try JSONDecoder().decode(PCJobStatus.self, from: Data(#"{"status":"tuhaf"}"#.utf8))
        XCTAssertEqual(status.state, .unknown)
        XCTAssertEqual(status.step, "")
        XCTAssertEqual(status.progress, 0)
        XCTAssertNil(status.report)
    }

    func testReportRoundTripsInsideMeta() throws {
        let report = PCReport(scaled: true, scaleSource: "sayfa", tagsSeen: [0, 7], fitRMSMillimeters: 0.2,
                              checkMaxMillimeters: -0.4, checkCount: 3, triangles: 5, outputFolder: "E:\\Taramalar\\a")
        let meta = ScanMeta(id: UUID(), name: "A", createdAt: Date(timeIntervalSince1970: 1_000), mode: .precise,
                            scaleFactor: 1, checkErrorsMillimeters: [0.3, -0.1], pc: report)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let back = try decoder.decode(ScanMeta.self, from: try encoder.encode(meta))
        XCTAssertEqual(back, meta)
    }
}
