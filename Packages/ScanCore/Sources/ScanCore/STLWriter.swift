import Foundation

public enum STLWriter {
    /// Binary STL: 80-byte ASCII header, UInt32 LE triangle count, then 50 bytes per triangle.
    public static func binary(_ mesh: Mesh, header: String) -> Data {
        var data = Data()
        data.reserveCapacity(84 + 50 * mesh.triangles.count)

        var headerBytes = Array(header.utf8.filter { $0 < 0x80 }.prefix(80))
        headerBytes.append(contentsOf: [UInt8](repeating: 0, count: 80 - headerBytes.count))
        data.append(contentsOf: headerBytes)
        append(UInt32(mesh.triangles.count), to: &data)

        for tri in mesh.triangles {
            let a = mesh.positions[Int(tri.x)]
            let b = mesh.positions[Int(tri.y)]
            let c = mesh.positions[Int(tri.z)]
            let n = normal(a, b, c)
            for v in [n, a, b, c] {
                append(v.x.bitPattern, to: &data)
                append(v.y.bitPattern, to: &data)
                append(v.z.bitPattern, to: &data)
            }
            data.append(contentsOf: [0, 0])
        }
        return data
    }

    private static func normal(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>) -> SIMD3<Float> {
        let u = b - a
        let v = c - a
        let n = SIMD3<Float>(
            u.y * v.z - u.z * v.y,
            u.z * v.x - u.x * v.z,
            u.x * v.y - u.y * v.x
        )
        let length = (n.x * n.x + n.y * n.y + n.z * n.z).squareRoot()
        guard length.isFinite, length > 0 else { return .zero }
        return n / length
    }

    private static func append(_ value: UInt32, to data: inout Data) {
        let le = value.littleEndian
        data.append(UInt8(truncatingIfNeeded: le))
        data.append(UInt8(truncatingIfNeeded: le >> 8))
        data.append(UInt8(truncatingIfNeeded: le >> 16))
        data.append(UInt8(truncatingIfNeeded: le >> 24))
    }
}
