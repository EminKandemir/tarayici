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
    /// Gösterilen model PC'den inen kopya mı? (Varsa cihazda üretilenin yerine o gösterilir.)
    @State private var usingPC = false

    @State private var showExport = false
    @State private var showPC = false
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

    /// Gösterilen modele uygulanan katsayı: PC modeli işaretçilerden ölçekliyse 1.
    private var scale: Double {
        meta.effectiveScaleFactor(usingPCModel: usingPC)
    }

    /// PC modeli işaretçilerden ölçeklendiyse telefonda kalibrasyon yapılmaz.
    private var pcScaled: Bool {
        usingPC && (meta.pc?.scaled ?? false)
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
            ExportView(store: store, meta: meta, openEdges: openEdges, usingPCModel: usingPC)
        }
        .sheet(isPresented: $showPC) {
            NavigationStack {
                PCSendView(
                    store: store,
                    meta: meta,
                    onFinished: { updated in
                        showPC = false
                        showPCModel(updated)
                    },
                    onClose: { showPC = false }
                )
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Dışa aktar") { showExport = true }
            }
            ToolbarItem(placement: .secondaryAction) {
                Button("PC'de hassas model") { showPC = true }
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
                    Text(verbatim: "\(formatMillimeters(rawMeters * scale * 1000)) mm")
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

            if pcScaled, let report = meta.pc {
                Text("PC modeli: ölçek işaretçilerden geldi, telefonda kalibrasyon gerekmez.")
                    .font(.footnote)
                PCReportSummary(report: report)
            } else {
                calibrationControls
            }
        }
        .padding()
    }

    @ViewBuilder
    private var calibrationControls: some View {
        HStack {
            TextField("Gerçek uzunluk (mm)", text: $realText)
                .keyboardType(.decimalPad)
                .textFieldStyle(.roundedBorder)
                .focused($realFieldFocused)
            Button("Kalibre et") { runCalibration() }
                .buttonStyle(.borderedProminent)
        }

        Toggle("Birden çok ölçümle kalibre et", isOn: $useMulti)
            .onChange(of: useMulti) { pairs = [] }

        if useMulti {
            Text("Farklı yönlerde 2–6 uzunluk ölç; en uzunları seç. Her biri için iki nokta, gerçek mm, \"Ölçümü ekle\". Bir ölçümü \"Kontrol olarak ekle\": ölçeğe girmez, gerçek hatayı gösterir.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            ForEach(Array(pairs.enumerated()), id: \.offset) { index, pair in
                Text(verbatim: "\(index + 1)) gerçek \(formatMillimeters(pair.realMillimeters)) mm · model \(formatMillimeters(pair.measuredMeters * 1000)) mm (ham)\(pair.isCheck ? " · kontrol" : "")")
                    .font(.footnote.monospacedDigit())
            }
            HStack {
                Text(verbatim: "Ölçümler: \(pairs.count)/\(Self.maxPairs)")
                    .foregroundStyle(.secondary)
                Spacer()
                if !pairs.isEmpty {
                    Button("Sıfırla") { pairs = [] }
                }
            }
            HStack {
                Button("Ölçümü ekle") { addPair(isCheck: false) }
                    .disabled(rawMeters == nil || pairs.count >= Self.maxPairs)
                Spacer()
                Button("Kontrol olarak ekle") { addPair(isCheck: true) }
                    .disabled(rawMeters == nil || pairs.count >= Self.maxPairs)
            }
            .buttonStyle(.bordered)
        }

        Text(verbatim: "Ölçek katsayısı: \(meta.scaleFactor.formatted(.number.precision(.fractionLength(4)).locale(Self.turkish)))")
            .font(.footnote)
            .foregroundStyle(.secondary)
        if meta.scaleFactor != 1 {
            if let checks = meta.checkErrorsMillimeters, let worst = worstByMagnitude(checks) {
                Text(verbatim: "Kontrol hatası: \(checks.map(signedMillimeters).joined(separator: " / ")) mm")
                    .font(.footnote)
                    .foregroundStyle(abs(worst) > 1 ? Color.orange : Color.secondary)
            } else {
                Text("Kontrol ölçümü yok: gerçek hata bilinmiyor.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private static let turkish = Locale(identifier: "tr_TR")

    private func formatMillimeters(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)).locale(Self.turkish))
    }

    /// İşaretli gösterim: "+0,4" / "-0,4".
    private func signedMillimeters(_ value: Double) -> String {
        (value >= 0 ? "+" : "") + formatMillimeters(value)
    }

    // MARK: - Yükleme

    /// Sahne ve mesh bir kez, aynı `MDLAsset`'ten, ana thread dışında üretilir
    /// (`MDLAsset` arka plan görevinden çıkmaz; MainActor'a yalnızca `LoadedModel` gelir).
    private func load() async {
        guard model == nil else { return }
        let fromPC = store.hasPCModel(meta.id)
        let url = store.displayModelURL(for: meta.id)
        do {
            let loaded = try await Task.detached(priority: .userInitiated) {
                try loadModel(from: url)
            }.value
            markerRadius = Self.markerRadius(for: loaded.mesh)
            usingPC = fromPC
            model = loaded
            if fromPC {
                AppLog.shared.add("PC modeli gösteriliyor (\(meta.pc?.scaled == true ? "ölçekli" : "ölçeksiz"))")
            }
            if meta.mode == .object, !fromPC {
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

    private func addPair(isCheck: Bool) {
        realFieldFocused = false
        guard pairs.count < Self.maxPairs, var pair = currentPair() else { return }
        pair.isCheck = isCheck
        pairs.append(pair)
        errorMessage = nil
        infoMessage = "\(isCheck ? "Kontrol ölçümü" : "Ölçüm") eklendi (\(pairs.count)/\(Self.maxPairs)). Yenisi için iki nokta seç ve gerçek uzunluğu gir."
        picks = []
        realText = ""
    }

    // MARK: - Kalibrasyon

    private func runCalibration() {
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
            guard used.contains(where: { !$0.isCheck }) else {
                fail("Yalnızca kontrol ölçümü var. Ölçek için en az bir normal ölçüm ekle.")
                return
            }
        } else {
            guard let pair = currentPair() else { return }
            used = [pair]
        }

        let result: CalibrationResult
        do {
            result = try calibrate(used)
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

        let factor = result.scaleFactor
        var updated = meta
        updated.scaleFactor = factor
        updated.checkErrorsMillimeters = result.checkErrorsMillimeters.isEmpty ? nil : result.checkErrorsMillimeters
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
        var parts = ["Kalibre edildi (\(result.fitResidualsMillimeters.count) ölçüm)."]
        if result.fitResidualsMillimeters.count > 1 {
            let text = result.fitResidualsMillimeters.map(signedMillimeters).joined(separator: " / ")
            parts.append("Kalan hata: \(text) mm.")
            AppLog.shared.add("Kalibrasyon kalan hataları (mm): \(text)")
        }
        if !result.checkErrorsMillimeters.isEmpty {
            let text = result.checkErrorsMillimeters.map(signedMillimeters).joined(separator: " / ")
            parts.append("Kontrol hatası: \(text) mm.")
            AppLog.shared.add("Kontrol hatası (mm): \(text)")
        } else if useMulti {
            parts.append("Kontrol ölçümü yok: gerçek hata bilinmiyor.")
        }
        infoMessage = parts.joined(separator: " ")
        AppLog.shared.add("Kalibre edildi: \(meta.name), katsayı \(factor), \(used.count) ölçüm")
    }

    // MARK: - PC modeli

    /// PC hesabı bitip model indiğinde: ekrandaki model PC kopyasıyla değiştirilir.
    private func showPCModel(_ updated: ScanMeta) {
        meta = updated
        model = nil
        picks = []
        pairs = []
        openEdges = nil
        errorMessage = nil
        infoMessage = nil
        Task { await load() }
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
