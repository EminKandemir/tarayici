public struct Mesh: Equatable, Sendable {
    public static let metersToMillimeters: Float = 1000

    public var positions: [SIMD3<Float>]
    public var triangles: [SIMD3<UInt32>]
    /// Köşe başına doku koordinatı (UV). Boş = doku yok; doluysa `positions` ile aynı sayıda.
    public var texCoords: [SIMD2<Float>]

    public init(positions: [SIMD3<Float>], triangles: [SIMD3<UInt32>], texCoords: [SIMD2<Float>] = []) {
        self.positions = positions
        self.triangles = triangles
        self.texCoords = texCoords
    }

    /// Her köşenin doku koordinatı var mı?
    public var hasTexCoords: Bool {
        !texCoords.isEmpty && texCoords.count == positions.count
    }

    public func scaled(by factor: Float) -> Mesh {
        Mesh(positions: positions.map { $0 * factor }, triangles: triangles, texCoords: texCoords)
    }

    /// Concatenates meshes, shifting triangle indices by the vertices that precede each mesh.
    /// UVs are kept only when every mesh has them; otherwise the result has none.
    public static func merged(_ meshes: [Mesh]) -> Mesh {
        var positions: [SIMD3<Float>] = []
        var triangles: [SIMD3<UInt32>] = []
        let keepUV = !meshes.isEmpty && meshes.allSatisfy(\.hasTexCoords)
        var texCoords: [SIMD2<Float>] = []
        for mesh in meshes {
            let offset = UInt32(positions.count)
            positions.append(contentsOf: mesh.positions)
            triangles.append(contentsOf: mesh.triangles.map { $0 &+ SIMD3<UInt32>(repeating: offset) })
            if keepUV { texCoords.append(contentsOf: mesh.texCoords) }
        }
        return Mesh(positions: positions, triangles: triangles, texCoords: texCoords)
    }
}

/// Dışa aktarma meshi: model metre biriminde; kalibrasyon katsayısı ve metre -> mm
/// dönüşümü köşe koordinatlarına işlenir.
public func exportMesh(_ mesh: Mesh, scaleFactor: Double) -> Mesh {
    mesh.scaled(by: Float(scaleFactor) * Mesh.metersToMillimeters)
}
