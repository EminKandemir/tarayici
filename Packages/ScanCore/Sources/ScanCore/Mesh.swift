public struct Mesh: Equatable, Sendable {
    public static let metersToMillimeters: Float = 1000

    public var positions: [SIMD3<Float>]
    public var triangles: [SIMD3<UInt32>]

    public init(positions: [SIMD3<Float>], triangles: [SIMD3<UInt32>]) {
        self.positions = positions
        self.triangles = triangles
    }

    public func scaled(by factor: Float) -> Mesh {
        Mesh(positions: positions.map { $0 * factor }, triangles: triangles)
    }

    /// Concatenates meshes, shifting triangle indices by the vertices that precede each mesh.
    public static func merged(_ meshes: [Mesh]) -> Mesh {
        var positions: [SIMD3<Float>] = []
        var triangles: [SIMD3<UInt32>] = []
        for mesh in meshes {
            let offset = UInt32(positions.count)
            positions.append(contentsOf: mesh.positions)
            triangles.append(contentsOf: mesh.triangles.map { $0 &+ SIMD3<UInt32>(repeating: offset) })
        }
        return Mesh(positions: positions, triangles: triangles)
    }
}

/// Dışa aktarma meshi: model metre biriminde; kalibrasyon katsayısı ve metre -> mm
/// dönüşümü köşe koordinatlarına işlenir.
public func exportMesh(_ mesh: Mesh, scaleFactor: Double) -> Mesh {
    mesh.scaled(by: Float(scaleFactor) * Mesh.metersToMillimeters)
}
