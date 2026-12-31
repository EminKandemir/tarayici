import SwiftUI
import UIKit
import ImageIO
import UniformTypeIdentifiers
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
    case noPhotos
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .missingModel:
            "Model dosyası bulunamadı."
        case .noPhotos:
            "Bu taramanın fotoğrafları yok (yeniden çekimde silinmiş olabilir)."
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
    /// Gösterilen (ve dışa aktarılan) model PC'den inen sadeleştirilmiş kopya mı?
    var usingPCModel: Bool = false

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
                        ForEach(formats) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .disabled(isWorking)
                    Text(verbatim: note)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if !meta.isScaled(usingPCModel: usingPCModel) {
                        Text("Uyarı: Bu tarama kalibre edilmemiş. Ölçüler birkaç mm sapabilir.")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    } else if !usingPCModel, meta.checkErrorsMillimeters == nil {
                        Text("Kontrol ölçümü yapılmadı: ölçeğin gerçek hatası bilinmiyor.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if usingPCModel, let report = meta.pc {
                        Text(verbatim: "Bu, PC modelinin telefona inen sadeleştirilmiş kopyası. Tam çözünürlüklü dosyalar PC'de: \(report.outputFolder)")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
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
                Section("Fotoğrafları elle taşı") {
                    Button("Fotoğrafları dışa aktar (ZIP)") { startPhotoExport() }
                        .disabled(isWorking)
                    Text("Çekim fotoğrafları JPEG olarak; işaretçi tanımı, bilinen mesafeler ve yönerge (BENIOKU.txt) pakete eklenir. Otomatik yol için ölçüm ekranında \"PC'de hassas model\"i kullan.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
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

    /// PC modelinde renk dokusu ve USDZ yoktur.
    private var formats: [ExportFormat] {
        usingPCModel ? [.stl, .obj, .threeMF] : ExportFormat.allCases
    }

    private var note: String {
        switch format {
        case .stl, .obj, .threeMF:
            "Milimetre cinsinden; ölçek katsayısı (\(meta.effectiveScaleFactor(usingPCModel: usingPCModel).formatted(.number.precision(.fractionLength(4)).locale(Locale(identifier: "tr_TR"))))) köşelere işlenir. Z yukarı, taban Z = 0, ortası orijinde. Fusion'da birim olarak mm seç."
        case .colored:
            "ZIP içinde OBJ + MTL + PNG doku; mm, kalibre, Z yukarı. Üç dosyayı aynı klasöre çıkar. Blender ve Windows 3D Görüntüleyici'de renkli açılır; Fusion rengi göstermez."
        case .usdz:
            "USDZ renkli (dokulu) ama kalibre edilmemiş, metre biriminde ve Y yukarı."
        }
    }

    private func startExport() {
        let store = store
        let meta = meta
        let format = format
        let usingPCModel = usingPCModel
        run { try Self.writeExport(store: store, meta: meta, format: format, usingPCModel: usingPCModel) }
    }

    private func startPhotoExport() {
        let store = store
        let meta = meta
        let scale = MarkerPrint.scale()
        run { try Self.writePhotoPackage(store: store, meta: meta, scale: scale) }
    }

    /// Ağır yazma işini ana thread dışında çalıştırır, bitince paylaşım sayfasını açar.
    private func run(_ job: @escaping @Sendable () throws -> URL) {
        guard !isWorking else { return }
        isWorking = true
        errorMessage = nil
        Task {
            do {
                let url = try await Task.detached(priority: .userInitiated) {
                    try job()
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
    private nonisolated static func writeExport(
        store: ScanStore, meta: ScanMeta, format: ExportFormat, usingPCModel: Bool
    ) throws -> URL {
        let source = usingPCModel ? store.pcModelURL(for: meta.id) : store.modelURL(for: meta.id)
        let scaleFactor = meta.effectiveScaleFactor(usingPCModel: usingPCModel)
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
                let mesh = try cadOriented(exportMesh(extractMesh(from: source), scaleFactor: scaleFactor))
                let data = STLWriter.binary(mesh, header: "Tarayici mm Z-up scale=\(scaleFactor)")
                try data.write(to: target, options: .atomic)
            case .obj:
                let mesh = try cadOriented(exportMesh(extractMesh(from: source), scaleFactor: scaleFactor))
                try OBJWriter.text(mesh).write(to: target, atomically: true, encoding: .utf8)
            case .threeMF:
                let mesh = try cadOriented(exportMesh(extractMesh(from: source), scaleFactor: scaleFactor))
                try ThreeMFWriter.data(mesh).write(to: target, options: .atomic)
            case .colored:
                let asset = try loadAsset(from: source)
                let mesh = try cadOriented(exportMesh(extractMesh(from: asset), scaleFactor: scaleFactor))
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

extension ExportView {
    /// Çekim fotoğrafları JPEG (EXIF korunur) + işaretçi tanımı + bilinen mesafeler + yönerge, diske akan ZIP.
    nonisolated static func writePhotoPackage(
        store: ScanStore, meta: ScanMeta, scale: MarkerSheet.PrintScale
    ) throws -> URL {
        let fm = FileManager.default
        let images = store.imagesFolder(for: meta.id)
        let names = ((try? fm.contentsOfDirectory(atPath: images.path)) ?? [])
            .filter { ["heic", "jpg", "jpeg", "png"].contains(($0 as NSString).pathExtension.lowercased()) }
            .sorted()
        guard !names.isEmpty else { throw ExportError.noPhotos }

        let folder = fm.temporaryDirectory.appendingPathComponent("export-\(meta.id.uuidString)", isDirectory: true)
        let target = folder.appendingPathComponent(exportFileName(name: meta.name, ext: "zip", suffix: "_fotograflar"))
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            if fm.fileExists(atPath: target.path) {
                try fm.removeItem(at: target)
            }
            let zip = try ZipFileWriter(url: target)
            for (index, name) in names.enumerated() {
                try autoreleasepool {
                    let data = try jpegData(from: images.appendingPathComponent(name))
                    try zip.add(path: String(format: "IMG_%04d.jpg", index + 1), data: data)
                }
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try zip.add(path: "isaretciler.json", data: try encoder.encode(MarkerSheet.markerSet(scale: scale)))
            try zip.add(path: "olcek_mesafeleri.csv", data: Data(MarkerSheet.distancesCSV(scale: scale).utf8))
            try zip.add(path: "BENIOKU.txt", data: Data(photoPackageReadme.utf8))
            try zip.finish()
        } catch let error as ExportError {
            throw error
        } catch {
            throw ExportError.writeFailed(error.localizedDescription)
        }
        AppLog.shared.add("Fotoğraf paketi: \(names.count) fotoğraf")
        return target
    }

    /// HEIC/JPEG -> JPEG (%95); `AddImageFromSource` EXIF'i (odak uzaklığı vb.) korur.
    nonisolated static func jpegData(from url: URL) throws -> Data {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw ExportError.writeFailed("Fotoğraf okunamadı: \(url.lastPathComponent)")
        }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw ExportError.writeFailed("JPEG oluşturulamadı")
        }
        CGImageDestinationAddImageFromSource(
            destination, source, 0,
            [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary
        )
        guard CGImageDestinationFinalize(destination) else {
            throw ExportError.writeFailed("JPEG yazılamadı: \(url.lastPathComponent)")
        }
        return output as Data
    }

    private nonisolated static let photoPackageReadme = """
    Tarayıcı fotoğraf paketi

    Otomatik yol: uygulamadaki "PC'de hassas model" fotoğrafları PC'ye kendisi gönderir.
    Bu paket, fotoğrafları elle taşımak ya da RealityScan gibi başka bir programda denemek içindir.
    (Menü adları RealityScan sürümüne göre biraz farklı olabilir.)

    1. Bu ZIP'i bir klasöre çıkar. RealityScan'de Inputs ile tüm IMG_*.jpg dosyalarını ekle.
    2. İşaretçi kâğıdı ya da şerit kullandıysan: Detect Markers ile AprilTag 36h11 ailesini seç.
       Etiket numaraları kâğıtta yazar (0–7 sayfa, 8–9 ve 10–11 şeritler).
    3. Align Images ile hizala.
    4. olcek_mesafeleri.csv'deki satırlardan birkaçı için ilgili iki etiket arasına mesafe kısıtı
       (distance constraint) ekle. Değeri METRE olarak gir: mesafe_m sütunu.
       Bir çifti kısıt yapma, kontrol için ayır: modelde ölçüp CSV'deki değerle karşılaştır.
    5. Kısıtlardan sonra Align Images'i yeniden çalıştır; ölçek ancak böyle uygulanır.
    6. Model oluştur (Normal Detail), sonra mesh'i OBJ/STL olarak dışa aktar.
       Dışa aktarma birimini kontrol et; Fusion'da milimetre ile içe aktar.

    isaretciler.json: etiket merkezlerinin mm konumu (x sağa, y yukarı), yazıcı düzeltmesi uygulanmış.
    Not: Masaüstü modelin kendi ölçeği yoktur. Kısıt girilmezse boyutlar keyfidir.
    """
}

/// `UIActivityViewController` sarmalayıcısı (geçici dosya için `ShareLink`'ten daha güvenilir).
struct ActivityView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
