public enum OBJWriter {
    /// Wavefront OBJ text. Uses Swift's `Float.description`, never a locale-aware formatter,
    /// so the decimal separator is always ".".
    public static func text(_ mesh: Mesh) -> String {
        var out = ""
        for p in mesh.positions {
            out += "v \(p.x) \(p.y) \(p.z)\n"
        }
        for t in mesh.triangles {
            out += "f \(t.x + 1) \(t.y + 1) \(t.z + 1)\n"
        }
        return out
    }
}
