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
        // Yerel dosya başlığı
        append32(0x0403_4b50, to: &body)
        append16(20, to: &body)          // gereken sürüm
        append16(0x0800, to: &body)      // bayraklar: UTF-8 ad
        append16(0, to: &body)           // yöntem: stored
        append16(0, to: &body)           // saat
        append16(0x21, to: &body)        // tarih: 1980-01-01
        append32(crc, to: &body)
        append32(UInt32(data.count), to: &body)
        append32(UInt32(data.count), to: &body)
        append16(UInt16(name.count), to: &body)
        append16(0, to: &body)           // ek alan
        body.append(name)
        body.append(data)
        // Merkezi dizin kaydı
        append32(0x0201_4b50, to: &central)
        append16(20, to: &central)       // oluşturan sürüm
        append16(20, to: &central)
        append16(0x0800, to: &central)   // bayraklar: UTF-8 ad
        append16(0, to: &central)        // yöntem: stored
        append16(0, to: &central)        // saat
        append16(0x21, to: &central)
        append32(crc, to: &central)
        append32(UInt32(data.count), to: &central)
        append32(UInt32(data.count), to: &central)
        append16(UInt16(name.count), to: &central)
        append16(0, to: &central)        // ek alan
        append16(0, to: &central)        // yorum
        append16(0, to: &central)        // disk
        append16(0, to: &central)        // iç öznitelik
        append32(0, to: &central)        // dış öznitelik
        append32(offset, to: &central)
        central.append(name)
        count += 1
    }

    func finish() -> Data {
        var out = body
        out.append(central)
        append32(0x0605_4b50, to: &out)
        append16(0, to: &out)
        append16(0, to: &out)
        append16(count, to: &out)
        append16(count, to: &out)
        append32(UInt32(central.count), to: &out)
        append32(UInt32(body.count), to: &out)
        append16(0, to: &out)
        return out
    }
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
