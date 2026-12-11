/// Object Capture çıktısı Y-yukarıdır. CAD ve 3MF Z-yukarı kullanır: X ekseni etrafında +90°,
/// (x, y, z) -> (x, −z, y). Ardından sınır kutusunun XY merkezi orijine, tabanı Z = 0'a taşınır.
/// Döndürme ve öteleme mesafeleri değiştirmez.
public func cadOriented(_ mesh: Mesh) -> Mesh {
    guard let first = mesh.positions.first else { return mesh }
    let rotated = mesh.positions.map { SIMD3<Float>($0.x, -$0.z, $0.y) }
    var lower = SIMD3<Float>(first.x, -first.z, first.y)
    var upper = lower
    for p in rotated {
        lower = SIMD3(min(lower.x, p.x), min(lower.y, p.y), min(lower.z, p.z))
        upper = SIMD3(max(upper.x, p.x), max(upper.y, p.y), max(upper.z, p.z))
    }
    let shift = SIMD3<Float>((lower.x + upper.x) / 2, (lower.y + upper.y) / 2, lower.z)
    return Mesh(positions: rotated.map { $0 - shift }, triangles: mesh.triangles, texCoords: mesh.texCoords)
}

/// Yalnızca bir üçgene ait kenar sayısı (açık kenar). 0 = kapalı yüzey.
/// Doku dikişlerinde aynı konumda çoğaltılmış köşeler önce birleştirilir
/// (`weldTolerance`, model biriminde); yoksa her dikiş yanlışlıkla açık sayılır.
public func boundaryEdgeCount(_ mesh: Mesh, weldTolerance: Float = 1e-5) -> Int {
    var canonical: [Int] = []
    canonical.reserveCapacity(mesh.positions.count)
    var cells: [SIMD3<Int32>: Int] = [:]
    for (index, p) in mesh.positions.enumerated() {
        let key = SIMD3<Int32>(
            Int32(clamping: Int64((p.x / weldTolerance).rounded())),
            Int32(clamping: Int64((p.y / weldTolerance).rounded())),
            Int32(clamping: Int64((p.z / weldTolerance).rounded()))
        )
        if let existing = cells[key] {
            canonical.append(existing)
        } else {
            cells[key] = index
            canonical.append(index)
        }
    }

    var edgeUses: [UInt64: Int] = [:]
    for tri in mesh.triangles {
        let v = [canonical[Int(tri.x)], canonical[Int(tri.y)], canonical[Int(tri.z)]]
        for (a, b) in [(v[0], v[1]), (v[1], v[2]), (v[2], v[0])] where a != b {
            let key = UInt64(min(a, b)) << 32 | UInt64(max(a, b))
            edgeUses[key, default: 0] += 1
        }
    }
    return edgeUses.values.filter { $0 == 1 }.count
}
