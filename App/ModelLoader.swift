import Foundation
import ModelIO
import SceneKit
import SceneKit.ModelIO
import ScanCore

/// Görüntüleme sahnesi ve ölçüm meshi, AYNI `MDLAsset` örneğinden üretilir; böylece SceneKit
/// hitTest dünya koordinatları ile mesh köşeleri yapı gereği aynı çerçevededir (metre).
///
/// `@unchecked Sendable`: `SCNScene` Sendable değildir. Nesne `loadModel` içinde (arka plan
/// görevinde) oluşturulur, orada başka referans tutulmaz ve tek sahibine (MainActor) devredilir;
/// sonrasında sahneye yalnızca MainActor'dan erişilir.
final class LoadedModel: @unchecked Sendable {
    let mesh: Mesh
    let scene: SCNScene

    init(mesh: Mesh, scene: SCNScene) {
        self.mesh = mesh
        self.scene = scene
    }
}

/// Ağır iş: ana thread dışında (ör. `Task.detached`) çağrılmalıdır. `MDLAsset` bu fonksiyonun
/// dışına çıkmaz.
func loadModel(from url: URL) throws -> LoadedModel {
    let asset = try loadAsset(from: url)
    let mesh = try extractMesh(from: asset)
    // Model I/O dokuları varsayılan olarak yüklemez; yüklenmezse model dokusuz (gri) görünür.
    asset.loadTextures()
    let scene = SCNScene(mdlAsset: asset)
    return LoadedModel(mesh: mesh, scene: scene)
}
