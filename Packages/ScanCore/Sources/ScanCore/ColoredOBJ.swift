import Foundation

/// Renkli dışa aktarma: OBJ (köşe + UV) + MTL + PNG doku, tek ZIP içinde.
/// Blender, Windows 3D Görüntüleyici gibi programlar rengi gösterir.
public enum ColoredOBJ {
    public static let materialName = "material0"

    /// UV'li OBJ metni. UV yoksa yüzler yalnız köşe indeksiyle yazılır.
    public static func objText(_ mesh: Mesh, mtlFileName: String) -> String {
        var out = "mtllib \(mtlFileName)\nusemtl \(materialName)\n"
        for p in mesh.positions {
            out += "v \(p.x) \(p.y) \(p.z)\n"
        }
        let uv = mesh.hasTexCoords
        if uv {
            for t in mesh.texCoords {
                out += "vt \(t.x) \(t.y)\n"
            }
        }
        for t in mesh.triangles {
            let a = t.x + 1, b = t.y + 1, c = t.z + 1
            out += uv ? "f \(a)/\(a) \(b)/\(b) \(c)/\(c)\n" : "f \(a) \(b) \(c)\n"
        }
        return out
    }

    public static func mtlText(textureFileName: String) -> String {
        """
        newmtl \(materialName)
        Ka 1 1 1
        Kd 1 1 1
        Ks 0 0 0
        d 1
        illum 1
        map_Kd \(textureFileName)

        """
    }

    /// `baseName`.obj, `baseName`.mtl, `baseName`.png içeren ZIP.
    public static func package(_ mesh: Mesh, baseName: String, png: Data) -> Data {
        var zip = ZipStoreWriter()
        zip.add(path: "\(baseName).obj", data: Data(objText(mesh, mtlFileName: "\(baseName).mtl").utf8))
        zip.add(path: "\(baseName).mtl", data: Data(mtlText(textureFileName: "\(baseName).png").utf8))
        zip.add(path: "\(baseName).png", data: png)
        return zip.finish()
    }
}
