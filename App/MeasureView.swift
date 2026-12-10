import SwiftUI
import UIKit
import SceneKit
import ScanCore

/// Model görüntüleme, iki nokta arası ölçüm (mm) ve ölçek kalibrasyonu.
/// Ölçüm = `distanceMeters × meta.scaleFactor × 1000`. Kalibrasyon ham (ölçeksiz) metre
/// mesafesini kullanır; böylece yeniden kalibrasyon önceki katsayının üstüne eklenmez.
struct MeasureView: View {
    private let store: ScanStore
    private let onRecapture: () -> Void

    @State private var meta: ScanMeta
    @State private var model: LoadedModel?
    @State private var markerRadius: Float = 0.002
    @State private var picks: [SIMD3<Float>] = []
    @State private var magnifier: UIImage?

    @State private var realText = ""
    @State private var useAverage = false
    @State private var samples: [Double] = []

    @State private var showExport = false
    @State private var confirmRecapture = false
    @State private var errorMessage: String?
    @State private var infoMessage: String?
    @FocusState private var realFieldFocused: Bool

    private static let maxSamples = 3

    init(store: ScanStore, meta: ScanMeta, onRecapture: @escaping () -> Void) {
        self.store = store
        self.onRecapture = onRecapture
        _meta = State(initialValue: meta)
    }

    /// Seçili iki nokta arası ölçeksiz mesafe (metre, model birimi).
    private var rawMeters: Double? {
        guard picks.count == 2 else { return nil }
        return distanceMeters(picks[0], picks[1])
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                if let model {
                    ModelViewer(
                        scene: model.scene,
                        markers: picks,
                        markerRadius: markerRadius,
                        onPick: handlePick,
                        onMagnifier: { magnifier = $0 }
                    )
                } else {
                    Color(uiColor: .secondarySystemBackground)
                    if errorMessage == nil {
                        Text("Model hazırlanıyor…")
                            .padding(8)
                            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 8))
                            .padding()
                    }
                }
                if let magnifier {
                    MagnifierView(image: magnifier)
                        .padding()
                        .allowsHitTesting(false)
                }
            }
            panel
        }
        .navigationTitle(meta.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .sheet(isPresented: $showExport) {
            ExportView(store: store, meta: meta)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Dışa aktar") { showExport = true }
            }
            ToolbarItem(placement: .secondaryAction) {
                Button("Yeniden çek", role: .destructive) { confirmRecapture = true }
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Bitti") { realFieldFocused = false }
            }
        }
        .recaptureConfirmation(isPresented: $confirmRecapture) { recapture() }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let errorMessage {
                Text(errorMessage)
                    .foregroundStyle(.red)
            } else if let infoMessage {
                Text(infoMessage)
                    .foregroundStyle(.secondary)
            }

            HStack {
                if let rawMeters {
                    Text(verbatim: "\(formatMillimeters(rawMeters * meta.scaleFactor * 1000)) mm")
                        .font(.title2.monospacedDigit())
                } else {
                    Text(picks.isEmpty ? "Ölçmek için iki noktaya dokun" : "İkinci noktaya dokun")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if !picks.isEmpty {
                    Button("Temizle") { picks = [] }
                }
            }

            Divider()

            HStack {
                TextField("Gerçek uzunluk (mm)", text: $realText)
                    .keyboardType(.decimalPad)
                    .textFieldStyle(.roundedBorder)
                    .focused($realFieldFocused)
                Button("Kalibre et") { calibrate() }
                    .buttonStyle(.borderedProminent)
            }

            Toggle("3 ölçüm ortalaması", isOn: $useAverage)
                .onChange(of: useAverage) { samples = [] }

            if useAverage {
                HStack {
                    Text(verbatim: "Ölçümler: \(samples.count)/\(Self.maxSamples)")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Ölçümü ekle") { addSample() }
                        .disabled(rawMeters == nil || samples.count >= Self.maxSamples)
                    if !samples.isEmpty {
                        Button("Sıfırla") { samples = [] }
                    }
                }
            }

            Text(verbatim: "Ölçek katsayısı: \(meta.scaleFactor.formatted(.number.precision(.fractionLength(4)).locale(Self.turkish)))")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding()
    }

    private static let turkish = Locale(identifier: "tr_TR")

    private func formatMillimeters(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)).locale(Self.turkish))
    }

    // MARK: - Yükleme

    /// Sahne ve mesh bir kez, aynı `MDLAsset`'ten, ana thread dışında üretilir
    /// (`MDLAsset` arka plan görevinden çıkmaz; MainActor'a yalnızca `LoadedModel` gelir).
    private func load() async {
        guard model == nil else { return }
        let url = store.modelURL(for: meta.id)
        do {
            let loaded = try await Task.detached(priority: .userInitiated) {
                try loadModel(from: url)
            }.value
            markerRadius = Self.markerRadius(for: loaded.mesh)
            model = loaded
            AppLog.shared.add("Ölçüm meshi hazır: \(loaded.mesh.positions.count) köşe, \(loaded.mesh.triangles.count) üçgen")
            if let box = Self.bounds(of: loaded.mesh) {
                let size = (box.upper - box.lower) * Mesh.metersToMillimeters
                AppLog.shared.add(
                    "Model boyutu (ham): \(formatMillimeters(Double(size.x))) × \(formatMillimeters(Double(size.y))) × \(formatMillimeters(Double(size.z))) mm"
                )
            }
        } catch {
            fail("Model açılamadı: \(error.localizedDescription)")
        }
    }

    /// İşaretçi küre yarıçapı: model köşegeninin %0,6'sı (en az 0,5 mm).
    private static func markerRadius(for mesh: Mesh) -> Float {
        guard let box = bounds(of: mesh) else { return 0.002 }
        let diagonal = Float(distanceMeters(box.lower, box.upper))
        return max(diagonal * 0.006, 0.0005)
    }

    /// Eksen hizalı sınır kutusu (alt, üst köşe), model biriminde (metre). Boş meshte nil.
    private static func bounds(of mesh: Mesh) -> (lower: SIMD3<Float>, upper: SIMD3<Float>)? {
        guard var lower = mesh.positions.first else { return nil }
        var upper = lower
        for p in mesh.positions {
            lower = pointwiseMin(lower, p)
            upper = pointwiseMax(upper, p)
        }
        return (lower, upper)
    }

    // MARK: - Ölçüm

    private func handlePick(_ hit: SIMD3<Float>?) {
        guard let mesh = model?.mesh else { return }
        guard let hit else {
            infoMessage = "Modelin üstüne dokun."
            return
        }
        guard let index = nearestVertex(to: hit, in: mesh.positions) else {
            fail("Modelde köşe bulunamadı.")
            return
        }
        let vertex = mesh.positions[index]
        let offsetMillimeters = distanceMeters(hit, vertex) * 1000
        AppLog.shared.add("Nokta köşeye yapıştırıldı (sapma \(formatMillimeters(offsetMillimeters)) mm)")
        errorMessage = nil
        infoMessage = nil
        picks = picks.count >= 2 ? [vertex] : picks + [vertex]
    }

    private func addSample() {
        guard let rawMeters else {
            fail("Önce iki nokta seç.")
            return
        }
        guard samples.count < Self.maxSamples else { return }
        samples.append(rawMeters)
        errorMessage = nil
        infoMessage = "Ölçüm eklendi (\(samples.count)/\(Self.maxSamples)). Yeni ölçüm için iki nokta seç."
        picks = []
    }

    // MARK: - Kalibrasyon

    private func calibrate() {
        realFieldFocused = false
        let measured: Double
        if useAverage {
            guard let value = average(samples) else {
                fail("Önce en az bir ölçüm ekle.")
                return
            }
            measured = value
        } else {
            guard let rawMeters else {
                fail("Önce iki nokta seç.")
                return
            }
            measured = rawMeters
        }
        guard let real = parseDecimal(realText) else {
            fail("Geçerli bir sayı gir (ör. 100 veya 100,5).")
            return
        }

        let factor: Double
        do {
            factor = try scaleFactor(measuredMeters: measured, realMillimeters: real)
        } catch CalibrationError.nonPositiveMeasured {
            fail("İki nokta aynı, farklı noktalar seç")
            return
        } catch CalibrationError.nonPositiveReal {
            fail("Sıfırdan büyük bir değer gir")
            return
        } catch {
            fail("Kalibrasyon başarısız: \(error.localizedDescription)")
            return
        }

        var updated = meta
        updated.scaleFactor = factor
        do {
            try store.save(updated)
        } catch {
            fail("Kalibrasyon kaydedilemedi: \(error.localizedDescription)")
            return
        }
        meta = updated
        samples = []
        errorMessage = nil
        infoMessage = "Kalibre edildi."
        AppLog.shared.add("Kalibre edildi: \(meta.name), katsayı \(factor)")
    }

    // MARK: - Yeniden çekim

    /// Fotoğraflar ve model silinir, kalibrasyon sıfırlanır, çekime dönülür.
    private func recapture() {
        do {
            meta = try store.resetForRecapture(meta)
            AppLog.shared.add("Fotoğraflar ve model silindi, yeniden çekime dönülüyor: \(meta.name)")
            onRecapture()
        } catch {
            fail("Yeniden çekim hazırlanamadı: \(error.localizedDescription)")
        }
    }

    private func fail(_ message: String) {
        errorMessage = message
        AppLog.shared.add(message)
    }
}

/// Köşede gösterilen 2× büyüteç; ortada artı işareti.
private struct MagnifierView: View {
    let image: UIImage
    private var side: CGFloat { ModelViewer.magnifierSourceSide * 2 }

    var body: some View {
        Image(uiImage: image)
            .resizable()
            .interpolation(.none)
            .frame(width: side, height: side)
            .overlay {
                Image(systemName: "plus")
                    .foregroundStyle(.red)
            }
            .clipShape(Circle())
            .overlay(Circle().stroke(.white, lineWidth: 2))
            .shadow(radius: 4)
    }
}
