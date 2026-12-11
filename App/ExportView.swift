import SwiftUI
import UIKit
import ScanCore

enum ExportFormat: String, CaseIterable, Identifiable {
    case stl = "STL"
    case obj = "OBJ"
    case threeMF = "3MF"
    case colored = "Renkli"
    case usdz = "USDZ"

    var id: String { rawValue }
    var fileExtension: String {
        switch self {
        case .colored: "zip"
        default: rawValue.lowercased()
        }
    }
    /// Birim dosya adında görünsün: Fusion'da "hangi birimle içe aktarayım" sorusu kalmaz.
    var nameSuffix: String {
        switch self {
        case .usdz: ""
        case .colored: "_mm_renkli"
        default: "_mm"
        }
    }
}

enum ExportError: Error, LocalizedError {
    case missingModel
    case noTexture
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .missingModel:
            "Model dosyası bulunamadı."
        case .noTexture:
            "Modelde renk dokusu bulunamadı. Rengi görmek için USDZ olarak dışa aktar."
        case .writeFailed(let reason):
            "Dosya yazılamadı: \(reason)"
        }
    }
}

/// Paylaşım sayfasına verilecek geçici dosya.
private struct ExportedFile: Identifiable {
    let id = UUID()
    let url: URL
}

/// STL / OBJ / 3MF (milimetre, kalibrasyon köşelere işlenmiş, Z-yukarı, taban Z = 0)
/// veya ham USDZ (metre, renkli) dışa aktarma.
struct ExportView: View {
    let store: ScanStore
    let meta: ScanMeta
    /// Ölçüm ekranında hesaplanan açık kenar sayısı (yalnızca nesne modu; bilinmiyorsa nil).
    var openEdges: Int? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var format: ExportFormat = .stl
    @State private var isWorking = false
    @State private var errorMessage: String?
    @State private var exported: ExportedFile?

    var body: some View {
        NavigationStack {
            Form {
                Section("Biçim") {
                    Picker("Biçim", selection: $format) {
                        ForEach(ExportFormat.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .disabled(isWorking)
                    Text(verbatim: note)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if meta.scaleFactor == 1 {
                        Text("Uyarı: Bu tarama kalibre edilmemiş. Ölçüler birkaç mm sapabilir.")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                    if let openEdges, openEdges > 0 {
                        Text("Uyarı: Model kapalı değil (\(openEdges) açık kenar). Alt ya da bazı yüzler yakalanmamış; o bölgelerin ölçüsü eksik.")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }
                Section {
                    Button("Dışa aktar") { startExport() }
                        .disabled(isWorking)
                    if isWorking {
                        HStack {
                            ProgressView()
                            Text("Dışa aktarılıyor…")
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let errorMessage {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Dışa aktar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Kapat") { dismiss() }
                }
            }
            .sheet(item: $exported) { file in
                ActivityView(url: file.url)
            }
        }
    }

    private var note: String {
        switch format {
        case .stl, .obj, .threeMF:
            "Milimetre cinsinden; kalibrasyon katsayısı (\(meta.scaleFactor.formatted(.number.precision(.fractionLength(4)).locale(Locale(identifier: "tr_TR"))))) köşelere işlenir. Z yukarı, taban Z = 0, ortası orijinde. Fusion'da birim olarak mm seç."
        case .colored:
            "ZIP içinde OBJ + MTL + PNG doku; mm, kalibre, Z yukarı. Üç dosyayı aynı klasöre çıkar. Blender ve Windows 3D Görüntüleyici'de renkli açılır; Fusion rengi göstermez."
        case .usdz:
            "USDZ renkli (dokulu) ama kalibre edilmemiş, metre biriminde ve Y yukarı."
        }
    }

    private func startExport() {
        guard !isWorking else { return }
        isWorking = true
        errorMessage = nil
        let store = store
        let meta = meta
        let format = format
        Task {
            do {
                let url = try await Task.detached(priority: .userInitiated) {
                    try Self.writeExport(store: store, meta: meta, format: format)
                }.value
                AppLog.shared.add("Dışa aktarıldı: \(url.lastPathComponent)")
                exported = ExportedFile(url: url)
            } catch {
                let message = "Dışa aktarma başarısız: \(error.localizedDescription)"
                errorMessage = message
                AppLog.shared.add(message)
            }
            isWorking = false
        }
    }

    /// Ana thread dışında çağrılır: mesh çıkar, ölçekle, geçici klasöre yaz.
    private nonisolated static func writeExport(store: ScanStore, meta: ScanMeta, format: ExportFormat) throws -> URL {
        let source = store.modelURL(for: meta.id)
        guard FileManager.default.fileExists(atPath: source.path) else {
            throw ExportError.missingModel
        }
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("export-\(meta.id.uuidString)", isDirectory: true)
        let target = folder.appendingPathComponent(exportFileName(name: meta.name, ext: format.fileExtension, suffix: format.nameSuffix))
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            if fm.fileExists(atPath: target.path) {
                try fm.removeItem(at: target)
            }
            switch format {
            case .usdz:
                try fm.copyItem(at: source, to: target)
            case .stl:
                let mesh = try cadOriented(exportMesh(extractMesh(from: source), scaleFactor: meta.scaleFactor))
                let data = STLWriter.binary(mesh, header: "Tarayici mm Z-up scale=\(meta.scaleFactor)")
                try data.write(to: target, options: .atomic)
            case .obj:
                let mesh = try cadOriented(exportMesh(extractMesh(from: source), scaleFactor: meta.scaleFactor))
                try OBJWriter.text(mesh).write(to: target, atomically: true, encoding: .utf8)
            case .threeMF:
                let mesh = try cadOriented(exportMesh(extractMesh(from: source), scaleFactor: meta.scaleFactor))
                try ThreeMFWriter.data(mesh).write(to: target, options: .atomic)
            case .colored:
                let asset = try loadAsset(from: source)
                let mesh = try cadOriented(exportMesh(extractMesh(from: asset), scaleFactor: meta.scaleFactor))
                guard mesh.hasTexCoords, let png = baseColorTexturePNG(from: asset) else {
                    throw ExportError.noTexture
                }
                let baseName = String(exportFileName(name: meta.name, ext: "obj", suffix: "_mm").dropLast(4))
                try ColoredOBJ.package(mesh, baseName: baseName, png: png).write(to: target, options: .atomic)
            }
        } catch let error as MeshExtractionError {
            throw error
        } catch ExportError.noTexture {
            throw ExportError.noTexture
        } catch {
            throw ExportError.writeFailed(error.localizedDescription)
        }
        return target
    }
}

/// `UIActivityViewController` sarmalayıcısı (geçici dosya için `ShareLink`'ten daha güvenilir).
private struct ActivityView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
