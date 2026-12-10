import SwiftUI
import UIKit
import ScanCore

/// Model görüntüleme, iki nokta arası ölçüm (mm) ve ölçek kalibrasyonu.
/// Ölçüm = `distanceMeters × meta.scaleFactor × 1000`. Kalibrasyon ham (ölçeksiz) metre
/// mesafesini kullanır; böylece yeniden kalibrasyon önceki katsayının üstüne eklenmez.
struct MeasureView: View {
    private let store: ScanStore

    @State private var meta: ScanMeta
    @State private var mesh: Mesh?
    @State private var markerRadius: Float = 0.002
    @State private var picks: [SIMD3<Float>] = []
    @State private var magnifier: UIImage?

    @State private var realText = ""
    @State private var useAverage = false
    @State private var samples: [Double] = []

    @State private var errorMessage: String?
    @State private var infoMessage: String?
    @FocusState private var realFieldFocused: Bool

    private static let maxSamples = 3

    init(store: ScanStore, meta: ScanMeta) {
        self.store = store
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
                ModelViewer(
                    modelURL: store.modelURL(for: meta.id),
                    markers: picks,
                    markerRadius: markerRadius,
                    onPick: handlePick,
                    onMagnifier: { magnifier = $0 },
                    onError: fail
                )
                if mesh == nil, errorMessage == nil {
                    Text("Model ölçüm için hazırlanıyor…")
                        .padding(8)
                        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 8))
                        .padding()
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
        .task { await loadMesh() }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Bitti") { realFieldFocused = false }
            }
        }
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

    // MARK: - Mesh

    /// Mesh bir kez, ana thread dışında çıkarılır.
    private func loadMesh() async {
        guard mesh == nil else { return }
        let url = store.modelURL(for: meta.id)
        do {
            let extracted = try await Task.detached(priority: .userInitiated) {
                try extractMesh(from: url)
            }.value
            mesh = extracted
            markerRadius = Self.markerRadius(for: extracted)
            AppLog.shared.add("Ölçüm meshi hazır: \(extracted.positions.count) köşe, \(extracted.triangles.count) üçgen")
        } catch {
            fail("Model ölçüm için okunamadı: \(error.localizedDescription)")
        }
    }

    /// İşaretçi küre yarıçapı: model köşegeninin %0,6'sı (en az 0,5 mm).
    private static func markerRadius(for mesh: Mesh) -> Float {
        guard var lower = mesh.positions.first else { return 0.002 }
        var upper = lower
        for p in mesh.positions {
            lower = pointwiseMin(lower, p)
            upper = pointwiseMax(upper, p)
        }
        let diagonal = Float(distanceMeters(lower, upper))
        return max(diagonal * 0.006, 0.0005)
    }

    // MARK: - Ölçüm

    private func handlePick(_ hit: SIMD3<Float>?) {
        guard let mesh else {
            infoMessage = "Model hâlâ hazırlanıyor, biraz bekle."
            return
        }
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
