import Foundation

/// 3MF (3D Manufacturing Format): sıkıştırmasız ZIP içinde XML mesh, birim milimetre.
/// Bozuk (iki köşesi aynı) üçgenler 3MF'te geçersiz olduğu için atlanır.
public enum ThreeMFWriter {
    public static let modelPath = "3D/3dmodel.model"

    public static func data(_ mesh: Mesh) -> Data {
        var zip = ZipStoreWriter()
        zip.add(path: "[Content_Types].xml", data: Data(contentTypes.utf8))
        zip.add(path: "_rels/.rels", data: Data(relationships.utf8))
        zip.add(path: modelPath, data: Data(modelXML(mesh).utf8))
        return zip.finish()
    }

    public static func modelXML(_ mesh: Mesh) -> String {
        var out = """
        <?xml version="1.0" encoding="UTF-8"?>
        <model unit="millimeter" xml:lang="en-US" xmlns="http://schemas.microsoft.com/3dmanufacturing/core/2015/02">
        <resources><object id="1" type="model"><mesh><vertices>

        """
        for p in mesh.positions {
            out += "<vertex x=\"\(p.x)\" y=\"\(p.y)\" z=\"\(p.z)\"/>\n"
        }
        out += "</vertices><triangles>\n"
        for t in mesh.triangles where t.x != t.y && t.y != t.z && t.x != t.z {
            out += "<triangle v1=\"\(t.x)\" v2=\"\(t.y)\" v3=\"\(t.z)\"/>\n"
        }
        out += "</triangles></mesh></object></resources>\n<build><item objectid=\"1\"/></build>\n</model>\n"
        return out
    }

    static let contentTypes = """
    <?xml version="1.0" encoding="UTF-8"?>
    <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">\
    <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>\
    <Default Extension="model" ContentType="application/vnd.ms-package.3dmanufacturing-3dmodel+xml"/>\
    </Types>
    """

    static let relationships = """
    <?xml version="1.0" encoding="UTF-8"?>
    <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
    <Relationship Target="/\(modelPath)" Id="rel0" Type="http://schemas.microsoft.com/3dmanufacturing/2013/01/3dmodel"/>\
    </Relationships>
    """
}

/// En basit ZIP: her dosya "stored" (sıkıştırmasız), CRC-32 ile; tarih 1980-01-01.
/// Dosya adları UTF-8 (bayrak bit 11): Windows Türkçe karakterleri doğru gösterir.
struct ZipStoreWriter {
    private var body = Data()
    private var central = Data()
    private var count: UInt16 = 0

    mutating func add(path: String, data: Data) {
        let name = Data(path.utf8)
        let crc = crc32(data)
        let offset = UInt32(body.count)
        body.append(zipLocalHeader(name: name, crc: crc, size: UInt32(data.count)))
        body.append(data)
        central.append(zipCentralEntry(name: name, crc: crc, size: UInt32(data.count), offset: offset))
        count += 1
    }

    func finish() -> Data {
        var out = body
        out.append(central)
        out.append(zipEndRecord(count: count, centralSize: UInt32(central.count), centralOffset: UInt32(body.count)))
        return out
    }
}

public enum ZipError: Error, Equatable {
    case tooLarge
    case tooManyFiles
}

/// Diske akan ZIP (stored). Büyük fotoğraf paketleri belleğe sığmadığı için her dosya
/// doğrudan yazılır; yalnızca merkezi dizin bellekte tutulur. 4 GB üstü desteklenmez.
public final class ZipFileWriter {
    private let handle: FileHandle
    private var offset: UInt64 = 0
    private var central = Data()
    private var count: UInt16 = 0

    public init(url: URL) throws {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: 0)
    }

    public func add(path: String, data: Data) throws {
        guard count < UInt16.max else { throw ZipError.tooManyFiles }
        let name = Data(path.utf8)
        let crc = crc32(data)
        let header = zipLocalHeader(name: name, crc: crc, size: UInt32(clamping: data.count))
        guard data.count < Int(UInt32.max),
              offset + UInt64(header.count) + UInt64(data.count) < UInt64(UInt32.max)
        else { throw ZipError.tooLarge }
        central.append(zipCentralEntry(name: name, crc: crc, size: UInt32(data.count), offset: UInt32(offset)))
        try handle.write(contentsOf: header)
        try handle.write(contentsOf: data)
        offset += UInt64(header.count) + UInt64(data.count)
        count += 1
    }

    public func finish() throws {
        guard offset + UInt64(central.count) < UInt64(UInt32.max) else { throw ZipError.tooLarge }
        try handle.write(contentsOf: central)
        try handle.write(contentsOf: zipEndRecord(count: count, centralSize: UInt32(central.count), centralOffset: UInt32(offset)))
        try handle.close()
    }
}

private func zipLocalHeader(name: Data, crc: UInt32, size: UInt32) -> Data {
    var d = Data()
    append32(0x0403_4b50, to: &d)
    append16(20, to: &d)          // gereken sürüm
    append16(0x0800, to: &d)      // bayraklar: UTF-8 ad
    append16(0, to: &d)           // yöntem: stored
    append16(0, to: &d)           // saat
    append16(0x21, to: &d)        // tarih: 1980-01-01
    append32(crc, to: &d)
    append32(size, to: &d)        // sıkıştırılmış boyut
    append32(size, to: &d)        // gerçek boyut
    append16(UInt16(name.count), to: &d)
    append16(0, to: &d)           // ek alan
    d.append(name)
    return d
}

private func zipCentralEntry(name: Data, crc: UInt32, size: UInt32, offset: UInt32) -> Data {
    var d = Data()
    append32(0x0201_4b50, to: &d)
    append16(20, to: &d)          // oluşturan sürüm
    append16(20, to: &d)          // gereken sürüm
    append16(0x0800, to: &d)      // bayraklar: UTF-8 ad
    append16(0, to: &d)           // yöntem: stored
    append16(0, to: &d)           // saat
    append16(0x21, to: &d)        // tarih
    append32(crc, to: &d)
    append32(size, to: &d)
    append32(size, to: &d)
    append16(UInt16(name.count), to: &d)
    append16(0, to: &d)           // ek alan
    append16(0, to: &d)           // yorum
    append16(0, to: &d)           // disk
    append16(0, to: &d)           // iç öznitelik
    append32(0, to: &d)           // dış öznitelik
    append32(offset, to: &d)
    d.append(name)
    return d
}

private func zipEndRecord(count: UInt16, centralSize: UInt32, centralOffset: UInt32) -> Data {
    var d = Data()
    append32(0x0605_4b50, to: &d)
    append16(0, to: &d)
    append16(0, to: &d)
    append16(count, to: &d)
    append16(count, to: &d)
    append32(centralSize, to: &d)
    append32(centralOffset, to: &d)
    append16(0, to: &d)
    return d
}

private let crcTable: [UInt32] = (0..<256).map { n -> UInt32 in
    var c = UInt32(n)
    for _ in 0..<8 {
        c = (c & 1) != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1
    }
    return c
}

func crc32(_ data: Data) -> UInt32 {
    var c: UInt32 = 0xFFFF_FFFF
    for byte in data {
        c = crcTable[Int((c ^ UInt32(byte)) & 0xFF)] ^ (c >> 8)
    }
    return c ^ 0xFFFF_FFFF
}

private func append16(_ value: UInt16, to data: inout Data) {
    data.append(UInt8(truncatingIfNeeded: value))
    data.append(UInt8(truncatingIfNeeded: value >> 8))
}

private func append32(_ value: UInt32, to data: inout Data) {
    for shift in stride(from: 0, to: 32, by: 8) {
        data.append(UInt8(truncatingIfNeeded: value >> UInt32(shift)))
    }
}
