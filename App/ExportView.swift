import SwiftUI
import UIKit
import ScanCore

enum ExportFormat: String, CaseIterable, Identifiable {
    case stl = "STL"
    case obj = "OBJ"
    case usdz = "USDZ"

    var id: String { rawValue }
    var fileExtension: String { rawValue.lowercased() }
}

enum ExportError: Error, LocalizedError {
    case missingModel
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .missingModel:
            "Model dosyası bulunamadı."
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

/// STL / OBJ (milimetre, kalibrasyon köşelere işlenmiş) veya ham USDZ (metre) dışa aktarma.
struct ExportView: View {
    let store: ScanStore
    let meta: ScanMeta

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
        case .stl, .obj:
            "Milimetre cinsinden; kalibrasyon katsayısı (\(meta.scaleFactor.formatted(.number.precision(.fractionLength(4)).locale(Locale(identifier: "tr_TR"))))) köşelere işlenir."
        case .usdz:
            "USDZ kalibre edilmemiş, metre biriminde."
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
        let target = folder.appendingPathComponent(exportFileName(name: meta.name, ext: format.fileExtension))
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            if fm.fileExists(atPath: target.path) {
                try fm.removeItem(at: target)
            }
            switch format {
            case .usdz:
                try fm.copyItem(at: source, to: target)
            case .stl:
                let mesh = try exportMesh(extractMesh(from: source), scaleFactor: meta.scaleFactor)
                let data = STLWriter.binary(mesh, header: "Tarayici mm scale=\(meta.scaleFactor)")
                try data.write(to: target, options: .atomic)
            case .obj:
                let mesh = try exportMesh(extractMesh(from: source), scaleFactor: meta.scaleFactor)
                try OBJWriter.text(mesh).write(to: target, atomically: true, encoding: .utf8)
            }
        } catch let error as MeshExtractionError {
            throw error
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
