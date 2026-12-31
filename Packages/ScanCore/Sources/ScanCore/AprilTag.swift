import Foundation

/// AprilTag tag36h11 ailesinin ilk 12 etiketi (ID 0–11).
/// Kodlar klasik (satır öncelikli) biçimdedir: en anlamlı bit sol üst veri hücresi, 1 = beyaz.
/// Kaynak: AprilTags C++ kütüphanesinin Tag36h11 tablosu; AprilRobotics/apriltag
/// tag36h11.c + `apriltag_to_image` kuralıyla aynı deseni verir.
public enum AprilTag36h11 {
    public static let codes: [UInt64] = [
        0xd5d628584, 0xd97f18b49, 0xdd280910e, 0xe479e9c98, 0xebcbca822, 0xf31dab3ac,
        0x056a5d085, 0x10652e1d4, 0x22b1dfead, 0x265ad0472, 0x34fe91b86, 0x3ff962cd5,
    ]

    /// Siyah kenar dahil bir kenardaki hücre sayısı (6 veri + 2 kenar).
    public static let cellsPerSide = 8
    private static let dataCells = 6

    /// 8×8 hücre, üst satır önce; `true` = beyaz. Dış halka siyah kenardır.
    /// Baskıda bunun çevresine en az bir hücre genişliğinde beyaz boşluk gerekir.
    public static func cells(id: Int) -> [[Bool]]? {
        guard codes.indices.contains(id) else { return nil }
        let code = codes[id]
        var rows = Array(repeating: Array(repeating: false, count: cellsPerSide), count: cellsPerSide)
        for y in 0..<dataCells {
            for x in 0..<dataCells {
                let bit = UInt64(dataCells * dataCells - 1 - (y * dataCells + x))
                rows[y + 1][x + 1] = (code >> bit) & 1 == 1
            }
        }
        return rows
    }
}
