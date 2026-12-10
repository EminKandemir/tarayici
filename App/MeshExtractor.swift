import Foundation
import ModelIO
import simd
import ScanCore

enum MeshExtractionError: Error, LocalizedError {
    case unsupportedFile(String)
    case loadFailed(String)
    case noTriangles

    var errorDescription: String? {
        switch self {
        case .unsupportedFile(let ext):
            "Model dosyası açılamıyor (.\(ext) desteklenmiyor)."
        case .loadFailed(let reason):
            "Model dosyası okunamadı: \(reason)"
        case .noTriangles:
            "Modelde okunabilir üçgen bulunamadı."
        }
    }
}

/// Dosyadaki tüm `MDLMesh`'leri (hiyerarşide özyinelemeli) dünya koordinatına taşıyıp tek
/// `Mesh` olarak birleştirir. Birim metredir (model.usdz metre cinsindendir).
/// Sadece `.triangles` geometrili submesh'ler okunur; UInt8/UInt16/UInt32 indeks desteklenir.
/// Ağır iş: ana thread dışında çağrılmalıdır.
func extractMesh(from url: URL) throws -> Mesh {
    try extractMesh(from: loadAsset(from: url))
}

/// Ortak yükleme yolu: görüntüleyici sahnesi ve ölçüm/dışa aktarma meshi aynı varlıktan gelir.
func loadAsset(from url: URL) throws -> MDLAsset {
    let ext = url.pathExtension.lowercased()
    guard MDLAsset.canImportFileExtension(ext) else {
        throw MeshExtractionError.unsupportedFile(ext)
    }
    // Bu init Swift'e `throws` olarak değil, `error: NSErrorPointer` ile gelir.
    var loadError: NSError?
    let asset = MDLAsset(
        url: url,
        vertexDescriptor: nil,
        bufferAllocator: nil,
        preserveTopology: false,
        error: &loadError
    )
    if let loadError {
        throw MeshExtractionError.loadFailed(loadError.localizedDescription)
    }
    return asset
}

/// Verilen varlıktaki tüm meshleri dünya koordinatında birleştirir (bkz. `extractMesh(from: URL)`).
func extractMesh(from asset: MDLAsset) throws -> Mesh {
    var meshes: [Mesh] = []
    for i in 0..<asset.count {
        collectMeshes(from: asset.object(at: i), into: &meshes)
    }
    let merged = Mesh.merged(meshes)
    guard !merged.triangles.isEmpty else { throw MeshExtractionError.noTriangles }
    return merged
}

private func collectMeshes(from object: MDLObject, into meshes: inout [Mesh]) {
    if let mdlMesh = object as? MDLMesh, let mesh = worldMesh(mdlMesh) {
        meshes.append(mesh)
    }
    for child in object.children.objects {
        collectMeshes(from: child, into: &meshes)
    }
}

/// Tek bir `MDLMesh`'i global dönüşümüyle dünya koordinatına çevirir.
private func worldMesh(_ mdlMesh: MDLMesh) -> Mesh? {
    let vertexCount = mdlMesh.vertexCount
    guard vertexCount > 0,
          let attribute = mdlMesh.vertexAttributeData(forAttributeNamed: MDLVertexAttributePosition, as: .float3)
    else {
        AppLog.shared.add("Mesh atlandı (konum verisi yok): \(mdlMesh.name)")
        return nil
    }

    let transform = MDLTransform.globalTransform(with: mdlMesh, atTime: 0)
    var positions: [SIMD3<Float>] = []
    positions.reserveCapacity(vertexCount)
    withExtendedLifetime(attribute) { () -> Void in
        let base = UnsafeRawPointer(attribute.dataStart)
        let stride = attribute.stride
        for i in 0..<vertexCount {
            let offset = i * stride
            let local = SIMD4<Float>(
                base.loadUnaligned(fromByteOffset: offset, as: Float.self),
                base.loadUnaligned(fromByteOffset: offset + 4, as: Float.self),
                base.loadUnaligned(fromByteOffset: offset + 8, as: Float.self),
                1
            )
            let world = transform * local
            positions.append(SIMD3<Float>(world.x, world.y, world.z))
        }
    }

    var triangles: [SIMD3<UInt32>] = []
    var dropped = 0
    let submeshes: [MDLSubmesh] = (mdlMesh.submeshes ?? NSMutableArray()).compactMap { $0 as? MDLSubmesh }
    for submesh in submeshes {
        guard submesh.geometryType == .triangles else {
            AppLog.shared.add("Üçgen olmayan submesh atlandı: \(submesh.name)")
            continue
        }
        guard let indices = readIndices(submesh) else { continue }
        var t = 0
        while t + 2 < indices.count {
            let tri = SIMD3<UInt32>(indices[t], indices[t + 1], indices[t + 2])
            if Int(tri.x) < vertexCount, Int(tri.y) < vertexCount, Int(tri.z) < vertexCount {
                triangles.append(tri)
            } else {
                dropped += 1
            }
            t += 3
        }
    }
    if dropped > 0 {
        AppLog.shared.add("Geçersiz indeksli \(dropped) üçgen atlandı: \(mdlMesh.name)")
    }
    guard !triangles.isEmpty else {
        AppLog.shared.add("Üçgensiz mesh atlandı: \(mdlMesh.name)")
        return nil
    }
    return Mesh(positions: positions, triangles: triangles)
}

/// Submesh indekslerini UInt32 olarak okur; desteklenmeyen biçimde nil döner.
private func readIndices(_ submesh: MDLSubmesh) -> [UInt32]? {
    let count = submesh.indexCount
    let width: Int
    switch submesh.indexType {
    case .uInt8: width = 1
    case .uInt16: width = 2
    case .uInt32: width = 4
    default:
        AppLog.shared.add("Desteklenmeyen indeks biçimi atlandı: \(submesh.indexType.rawValue)")
        return nil
    }
    let buffer = submesh.indexBuffer
    guard count > 0, buffer.length >= count * width else {
        AppLog.shared.add("İndeks tamponu eksik, submesh atlandı: \(submesh.name)")
        return nil
    }

    let map = buffer.map()
    return withExtendedLifetime(map) { () -> [UInt32] in
        let bytes = UnsafeRawPointer(map.bytes)
        var result: [UInt32] = []
        result.reserveCapacity(count)
        for i in 0..<count {
            switch width {
            case 1: result.append(UInt32(bytes.load(fromByteOffset: i, as: UInt8.self)))
            case 2: result.append(UInt32(bytes.loadUnaligned(fromByteOffset: i * 2, as: UInt16.self)))
            default: result.append(bytes.loadUnaligned(fromByteOffset: i * 4, as: UInt32.self))
            }
        }
        return result
    }
}
