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
    @State private var useMulti = false
    @State private var pairs: [CalibrationPair] = []
    @State private var openEdges: Int?

    @State private var showExport = false
    @State private var confirmRecapture = false
    @State private var errorMessage: String?
    @State private var infoMessage: String?
    @FocusState private var realFieldFocused: Bool

    private static let maxPairs = 6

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
            ExportView(store: store, meta: meta, openEdges: openEdges)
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

            Toggle("Birden çok ölçümle kalibre et", isOn: $useMulti)
                .onChange(of: useMulti) { pairs = [] }

            if useMulti {
                Text("Farklı yönlerde 2–6 uzunluk ölç; en uzunları seç. Her biri için iki nokta, gerçek mm, \"Ölçümü ekle\".")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                ForEach(Array(pairs.enumerated()), id: \.offset) { index, pair in
                    Text(verbatim: "\(index + 1)) gerçek \(formatMillimeters(pair.realMillimeters)) mm · model \(formatMillimeters(pair.measuredMeters * 1000)) mm (ham)")
                        .font(.footnote.monospacedDigit())
                }
                HStack {
                    Text(verbatim: "Ölçümler: \(pairs.count)/\(Self.maxPairs)")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Ölçümü ekle") { addPair() }
                        .disabled(rawMeters == nil || pairs.count >= Self.maxPairs)
                    if !pairs.isEmpty {
                        Button("Sıfırla") { pairs = [] }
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
            if meta.mode == .object {
                let mesh = loaded.mesh
                let edges = await Task.detached(priority: .utility) { boundaryEdgeCount(mesh) }.value
                openEdges = edges
                AppLog.shared.add("Açık kenar sayısı: \(edges)")
                if edges > 0 {
                    infoMessage = "Model kapalı değil (\(edges) açık kenar): alt ya da bazı yüzler yakalanmamış. Gerekirse nesneyi çevirip yeniden çek."
                }
            }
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

    /// Seçili iki nokta + girilen gerçek uzunluk -> kalibrasyon çifti. Hata varsa mesaj gösterip nil döner.
    private func currentPair() -> CalibrationPair? {
        guard let rawMeters else {
            fail("Önce iki nokta seç.")
            return nil
        }
        guard let real = parseDecimal(realText), real > 0 else {
            fail("Geçerli bir sayı gir (ör. 100 veya 100,5).")
            return nil
        }
        guard rawMeters > 0 else {
            fail("İki nokta aynı, farklı noktalar seç")
            return nil
        }
        return CalibrationPair(measuredMeters: rawMeters, realMillimeters: real)
    }

    private func addPair() {
        realFieldFocused = false
        guard pairs.count < Self.maxPairs, let pair = currentPair() else { return }
        pairs.append(pair)
        errorMessage = nil
        infoMessage = "Ölçüm eklendi (\(pairs.count)/\(Self.maxPairs)). Yenisi için iki nokta seç ve gerçek uzunluğu gir."
        picks = []
        realText = ""
    }

    // MARK: - Kalibrasyon

    private func calibrate() {
        realFieldFocused = false
        var used: [CalibrationPair]
        if useMulti {
            used = pairs
            // Seçili ama eklenmemiş bir ölçüm varsa onu da kat.
            if rawMeters != nil, !realText.isEmpty, used.count < Self.maxPairs {
                guard let pair = currentPair() else { return }
                used.append(pair)
            }
            guard !used.isEmpty else {
                fail("Önce en az bir ölçüm ekle.")
                return
            }
        } else {
            guard let pair = currentPair() else { return }
            used = [pair]
        }

        let factor: Double
        do {
            factor = try fitScaleFactor(used)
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
        pairs = []
        picks = []
        realText = ""
        errorMessage = nil
        if used.count > 1 {
            let residuals = used.map { residualMillimeters($0, scaleFactor: factor) }
            let text = residuals.map { (($0 >= 0) ? "+" : "") + formatMillimeters($0) }.joined(separator: " / ")
            infoMessage = "Kalibre edildi (\(used.count) ölçüm). Kalan hata: \(text) mm"
            AppLog.shared.add("Kalibrasyon kalan hataları (mm): \(text)")
        } else {
            infoMessage = "Kalibre edildi."
        }
        AppLog.shared.add("Kalibre edildi: \(meta.name), katsayı \(factor), \(used.count) ölçüm")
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
