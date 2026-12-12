import SwiftUI
import SceneKit
import UIKit
import simd

/// Modeli SceneKit ile gösterir. Sahne `loadModel` ile ölçüm meshiyle aynı `MDLAsset`'ten
/// (`SCNScene(mdlAsset:)`) gelir ve kök düğüm yeniden ölçeklenmez/ortalanmaz; böylece hitTest
/// dünya koordinatları mesh ile aynı çerçevededir (metre).
/// Dokunma: anında seçim. Basılı tutma: köşede 2× büyüteç, bırakınca seçim.
struct ModelViewer: UIViewRepresentable {
    let scene: SCNScene
    /// Seçilmiş (köşeye yapıştırılmış) noktalar, dünya koordinatı.
    let markers: [SIMD3<Float>]
    let markerRadius: Float
    /// Modele isabet eden dünya noktası; modele isabet yoksa nil.
    let onPick: (SIMD3<Float>?) -> Void
    /// Basılı tutarken büyüteç görüntüsü; bırakınca nil.
    let onMagnifier: (UIImage?) -> Void

    /// Büyüteçte gösterilen kaynak alanın kenarı (pt). Görüntü 2× büyütülerek gösterilir.
    static let magnifierSourceSide: CGFloat = 60
    /// Model düğümleri SceneKit varsayılanı 1'de kalır; işaretçiler 2'dedir ve hitTest'e girmez.
    static let modelCategory = 1
    static let markerCategory = 2

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = true
        view.backgroundColor = .secondarySystemBackground

        scene.rootNode.addChildNode(context.coordinator.markerRoot)
        view.scene = scene

        let tap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleTap(_:))
        )
        view.addGestureRecognizer(tap)

        let press = UILongPressGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleLongPress(_:))
        )
        press.minimumPressDuration = 0.3
        press.allowableMovement = .greatestFiniteMagnitude
        view.addGestureRecognizer(press)

        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.updateMarkers(markers, radius: markerRadius)
    }

    @MainActor
    final class Coordinator: NSObject {
        var parent: ModelViewer
        let markerRoot = SCNNode()
        private var shownMarkers: [SIMD3<Float>] = []
        private var shownRadius: Float = 0

        init(parent: ModelViewer) {
            self.parent = parent
            super.init()
            markerRoot.name = "olcumIsaretleri"
            markerRoot.categoryBitMask = ModelViewer.markerCategory
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view as? SCNView else { return }
            pick(at: gesture.location(in: view), in: view)
        }

        @objc func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
            guard let view = gesture.view as? SCNView else { return }
            let point = gesture.location(in: view)
            switch gesture.state {
            case .began, .changed:
                parent.onMagnifier(magnifierImage(at: point, in: view))
            case .ended:
                parent.onMagnifier(nil)
                pick(at: point, in: view)
            default:
                parent.onMagnifier(nil)
            }
        }

        private func pick(at point: CGPoint, in view: SCNView) {
            // Sadece model kategorisi: işaretçi küresine dokunulsa da altındaki model bulunur.
            let hits = view.hitTest(point, options: [.categoryBitMask: ModelViewer.modelCategory])
            guard let hit = hits.first else {
                parent.onPick(nil)
                return
            }
            let w = hit.worldCoordinates
            parent.onPick(SIMD3<Float>(Float(w.x), Float(w.y), Float(w.z)))
        }

        /// SCNView anlık görüntüsünden dokunma çevresini kırpar (gösterimde 2×).
        private func magnifierImage(at point: CGPoint, in view: SCNView) -> UIImage? {
            guard view.bounds.width > 0, let cg = view.snapshot().cgImage else { return nil }
            let ratio = CGFloat(cg.width) / view.bounds.width
            let side = ModelViewer.magnifierSourceSide * ratio
            let rect = CGRect(
                x: point.x * ratio - side / 2,
                y: point.y * ratio - side / 2,
                width: side,
                height: side
            ).integral
            guard let cropped = cg.cropping(to: rect) else { return nil }
            return UIImage(cgImage: cropped)
        }

        func updateMarkers(_ markers: [SIMD3<Float>], radius: Float) {
            guard markers != shownMarkers || radius != shownRadius else { return }
            shownMarkers = markers
            shownRadius = radius
            markerRoot.childNodes.forEach { $0.removeFromParentNode() }

            for position in markers {
                let sphere = SCNSphere(radius: CGFloat(radius))
                sphere.firstMaterial = overlayMaterial(.systemRed)
                let node = SCNNode(geometry: sphere)
                node.simdPosition = position
                node.renderingOrder = 100
                node.categoryBitMask = ModelViewer.markerCategory
                markerRoot.addChildNode(node)
            }

            if markers.count == 2 {
                let a = markers[0]
                let b = markers[1]
                let source = SCNGeometrySource(vertices: [SCNVector3(a.x, a.y, a.z), SCNVector3(b.x, b.y, b.z)])
                let element = SCNGeometryElement(indices: [Int32(0), Int32(1)], primitiveType: .line)
                let line = SCNGeometry(sources: [source], elements: [element])
                line.firstMaterial = overlayMaterial(.systemYellow)
                let node = SCNNode(geometry: line)
                node.renderingOrder = 101
                node.categoryBitMask = ModelViewer.markerCategory
                markerRoot.addChildNode(node)
            }
        }

        /// Modelin arkasında kalsa da görünen, ışıktan etkilenmeyen malzeme.
        private func overlayMaterial(_ color: UIColor) -> SCNMaterial {
            let material = SCNMaterial()
            material.diffuse.contents = color
            material.lightingModel = .constant
            material.readsFromDepthBuffer = false
            return material
        }
    }
}
