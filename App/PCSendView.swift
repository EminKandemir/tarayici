import SwiftUI
import ScanCore

/// Fotoğrafları yerel ağdaki PC yardımcısına gönderir, hesabı izler, bitince sadeleştirilmiş
/// modeli ve raporu taramaya kaydeder. Tam çözünürlüklü model PC'de kalır.
struct PCSendView: View {
    let store: ScanStore
    let meta: ScanMeta
    /// Model inip kaydedildikten sonra, kullanıcı "Modeli aç"a basınca.
    let onFinished: (ScanMeta) -> Void
    /// Verilirse "Telefonda önizleme modeli oluştur" seçeneği çıkar.
    var onPreview: (() -> Void)? = nil
    /// Verilirse "Yeniden çek" seçeneği çıkar.
    var onRecapture: (() -> Void)? = nil
    /// Verilirse araç çubuğunda "Kapat" çıkar (sayfa olarak açıldığında).
    var onClose: (() -> Void)? = nil

    private enum Phase: Equatable {
        case idle, uploading, processing, downloading, done
    }

    @State private var address = PCSettings.address
    @State private var code = PCSettings.code
    @State private var highQuality = PCSettings.highQuality
    @State private var useMarkers = true
    @State private var cropToSheet = PCSettings.cropToSheet
    @State private var phase: Phase = .idle
    @State private var statusText = ""
    @State private var progress: Double = 0
    @State private var errorMessage: String?
    @State private var connectionText: String?
    @State private var photoCount = 0
    @State private var worker: Task<Void, Never>?
    @State private var jobID: String?
    @State private var finished: ScanMeta?
    @State private var confirmRecapture = false
    @FocusState private var fieldFocused: Bool

    private var isBusy: Bool {
        phase == .uploading || phase == .processing || phase == .downloading
    }

    var body: some View {
        Form {
            Section {
                TextField("Adres (ör. 192.168.1.23:8765)", text: $address)
                    .keyboardType(.numbersAndPunctuation)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($fieldFocused)
                TextField("Kod (6 rakam)", text: $code)
                    .keyboardType(.numberPad)
                    .focused($fieldFocused)
                Button("Bağlantıyı dene") { testConnection() }
                    .disabled(isBusy)
                if let connectionText {
                    Text(connectionText)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Bilgisayar")
            } footer: {
                Text("PC'de depodaki pc klasöründen baslat.bat'ı çalıştır. Adres ve kod açılan pencerede yazar. Telefon ve PC aynı Wi-Fi ağında olmalı.")
            }
            .disabled(isBusy)

            Section("Ayarlar") {
                Toggle("Yüksek kalite (daha yavaş)", isOn: $highQuality)
                Toggle("İşaretçi kâğıdı ya da şerit kullandım", isOn: $useMarkers)
                if useMarkers, !MarkerPrint.isMeasured {
                    Text("Kâğıdın X ve Y çizgileri ölçülmemiş: ölçek çizim değerinden alınır, yazıcı sapması düzeltilmez. Taramalar listesindeki \"İşaretçi\"den gir.")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
                if useMarkers {
                    Toggle("Masayı ve çevreyi kes", isOn: $cropToSheet)
                    Text(cropToSheet
                        ? "Nesne işaretçi kâğıdının üstünde duruyorsa açık kalsın: kâğıt, masa ve arka plan silinir. Kâğıdın dışına taşan yerler de silinir."
                        : "Yerinde tarama (araç içi) için: hiçbir yer silinmez; kâğıt ve çevre de modelde kalır.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if !useMarkers {
                    Text("İşaretçi olmadan PC modeli ölçeksiz olur. Telefona inen kopyayı kumpasla kalibre edebilirsin.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(isBusy)

            Section {
                if isBusy {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(statusText)
                        ProgressView(value: progress)
                        Text("Uygulamayı açık tut. Hesap PC'de sürer; süre fotoğraf sayısına ve kaliteye bağlıdır.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Button("İptal", role: .destructive) { cancel() }
                } else if phase == .idle {
                    Button("PC'ye gönder ve hesapla (\(photoCount) fotoğraf)") { run() }
                        .disabled(photoCount < 3)
                    if !statusText.isEmpty {
                        Text(statusText)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                if let errorMessage {
                    Text(errorMessage)
                        .foregroundStyle(.red)
                }
            }

            if let finished, let report = finished.pc {
                Section("Sonuç") {
                    PCReportSummary(report: report)
                    Button("Modeli aç") { onFinished(finished) }
                        .buttonStyle(.borderedProminent)
                }
            }

            if phase == .idle, onPreview != nil || onRecapture != nil {
                Section("Diğer") {
                    if let onPreview {
                        Button("Telefonda önizleme modeli oluştur") { onPreview() }
                    }
                    if onRecapture != nil {
                        Button("Yeniden çek", role: .destructive) { confirmRecapture = true }
                    }
                }
            }
        }
        .navigationTitle("PC'de hassas model")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let onClose {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Kapat") { onClose() }
                }
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Bitti") { fieldFocused = false }
            }
        }
        .onAppear {
            photoCount = Self.photoNames(in: store.imagesFolder(for: meta.id)).count
        }
        .onDisappear { worker?.cancel() }
        .recaptureConfirmation(isPresented: $confirmRecapture) { recapture() }
    }

    // MARK: - Bağlantı

    /// Girilen adres ve koddan istemci; geçersizse hata mesajı gösterip nil döner.
    private func makeClient() -> PCClient? {
        fieldFocused = false
        guard let endpoint = PCEndpoint(address) else {
            errorMessage = "Adres geçersiz. PC penceresinde yazdığı gibi gir, ör. 192.168.1.23:8765."
            return nil
        }
        let trimmedCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidPCCode(trimmedCode) else {
            errorMessage = "Kod 6 rakam olmalı."
            return nil
        }
        PCSettings.address = endpoint.display
        PCSettings.code = trimmedCode
        PCSettings.highQuality = highQuality
        PCSettings.cropToSheet = cropToSheet
        errorMessage = nil
        return PCClient(endpoint: endpoint, code: trimmedCode)
    }

    private func testConnection() {
        guard let client = makeClient() else { return }
        connectionText = "Deneniyor…"
        Task {
            do {
                let name = try await client.ping()
                connectionText = name.isEmpty ? "Bağlandı." : "Bağlandı: \(name)"
            } catch {
                connectionText = nil
                errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: - Gönderme ve izleme

    private func run() {
        guard !isBusy, let client = makeClient() else { return }
        let store = store
        let meta = meta
        let images = store.imagesFolder(for: meta.id)
        let names = Self.photoNames(in: images)
        guard names.count >= 3 else {
            errorMessage = "En az 3 fotoğraf gerekir."
            return
        }
        let markers = useMarkers ? MarkerSheet.markerSet(scale: MarkerPrint.scale()) : nil
        let job = PCJobRequest(
            name: meta.name, photoCount: names.count, quality: highQuality ? "high" : "normal", markers: markers,
            crop: useMarkers && cropToSheet)
        phase = .uploading
        progress = 0
        statusText = "Bağlanılıyor…"
        finished = nil
        jobID = nil
        IdleTimer.acquire()
        AppLog.shared.add("PC'ye gönderme başladı: \(names.count) fotoğraf, \(client.endpoint.display)")
        worker = Task {
            defer { IdleTimer.release() }
            do {
                _ = try await client.ping()
                let id = try await client.createJob(job)
                jobID = id
                for (index, name) in names.enumerated() {
                    try Task.checkCancellation()
                    statusText = "Fotoğraflar gönderiliyor: \(index + 1)/\(names.count)"
                    progress = Double(index) / Double(names.count)
                    let source = images.appendingPathComponent(name)
                    let remoteName = pcPhotoName(index: index + 1)
                    if ["jpg", "jpeg"].contains(source.pathExtension.lowercased()) {
                        try await client.uploadPhoto(jobID: id, name: remoteName, file: source)
                    } else {
                        let data = try await Task.detached(priority: .userInitiated) {
                            try ExportView.jpegData(from: source)
                        }.value
                        try await client.uploadPhoto(jobID: id, name: remoteName, data: data)
                    }
                }
                try await client.start(jobID: id)
                phase = .processing
                progress = 0
                statusText = "PC'de sırada…"
                let report = try await waitUntilDone(client: client, jobID: id)
                phase = .downloading
                statusText = "Model indiriliyor…"
                try await client.downloadModel(jobID: id, to: store.pcModelURL(for: meta.id))
                // Bundan sonra gösterilen model PC kopyasıdır; telefondaki eski kalibrasyon ona uymaz.
                var updated = meta
                updated.pc = report
                updated.scaleFactor = 1
                updated.checkErrorsMillimeters = nil
                try store.save(updated)
                finished = updated
                phase = .done
                statusText = "Bitti."
                AppLog.shared.add("PC modeli indi: ölçekli=\(report.scaled), üçgen=\(report.triangles), klasör=\(report.outputFolder)")
            } catch is CancellationError {
                phase = .idle
                statusText = "İptal edildi."
                AppLog.shared.add("PC'ye gönderme iptal edildi")
            } catch {
                phase = .idle
                statusText = ""
                errorMessage = error.localizedDescription
                AppLog.shared.add("PC'ye gönderme başarısız: \(error.localizedDescription)")
            }
        }
    }

    /// İş bitene dek 2 saniyede bir durumu sorar. Art arda 10 kez ulaşılamazsa hata verir.
    private func waitUntilDone(client: PCClient, jobID: String) async throws -> PCReport {
        var failures = 0
        while true {
            try await Task.sleep(for: .seconds(2))
            let status: PCJobStatus
            do {
                status = try await client.status(jobID: jobID)
                failures = 0
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                failures += 1
                if failures >= 10 { throw error }
                continue
            }
            if !status.step.isEmpty {
                statusText = status.step
            }
            progress = status.progress
            switch status.state {
            case .done:
                return status.report ?? PCReport()
            case .failed:
                throw PCClientError.server(status.message.isEmpty ? "PC'de hesap başarısız oldu." : status.message)
            case .cancelled:
                throw CancellationError()
            default:
                break
            }
        }
    }

    private func cancel() {
        worker?.cancel()
        // PC'deki hesap da durdurulur.
        if let jobID, let endpoint = PCEndpoint(address) {
            let client = PCClient(endpoint: endpoint, code: code.trimmingCharacters(in: .whitespacesAndNewlines))
            Task { await client.cancel(jobID: jobID) }
        }
    }

    private func recapture() {
        do {
            try store.resetForRecapture(meta)
            AppLog.shared.add("Fotoğraflar silindi, yeniden çekime dönülüyor: \(meta.name)")
            onRecapture?()
        } catch {
            errorMessage = "Fotoğraflar silinemedi: \(error.localizedDescription)"
        }
    }

    /// Gönderilecek fotoğraflar, ada göre sıralı.
    private nonisolated static func photoNames(in folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { ["heic", "jpg", "jpeg", "png"].contains(($0 as NSString).pathExtension.lowercased()) }
            .sorted()
    }
}

/// PC raporunun kısa özeti: ölçek kaynağı, kontrol hatası, PC'deki klasör.
struct PCReportSummary: View {
    let report: PCReport

    private static let turkish = Locale(identifier: "tr_TR")

    private func millimeters(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(2)).locale(Self.turkish))
    }

    private var scaleLine: String {
        guard report.scaled else { return "Ölçeksiz: fotoğraflarda işaretçi bulunamadı." }
        switch report.scaleSource {
        case "sayfa": return "Ölçek: işaretçi kâğıdından."
        case "serit": return "Ölçek: şeritlerden."
        default: return "Ölçek: işaretçilerden."
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(scaleLine)
                .foregroundStyle(report.scaled ? Color.primary : Color.orange)
            if report.cropped {
                Text("Kâğıt, masa ve çevre kesildi; modelin altı açık.")
                    .foregroundStyle(.secondary)
            }
            if let worst = report.checkMaxMillimeters {
                Text(verbatim: "Kontrol hatası: en çok \(millimeters(abs(worst))) mm (\(report.checkCount) mesafe)")
                    .foregroundStyle(abs(worst) > 1 ? Color.orange : Color.primary)
            } else if report.scaled {
                Text("Kontrol mesafesi yok: gerçek hata bilinmiyor.")
                    .foregroundStyle(.secondary)
            }
            if let rms = report.fitRMSMillimeters {
                Text(verbatim: "İşaretçi uyumu (RMS): \(millimeters(rms)) mm")
                    .foregroundStyle(.secondary)
            }
            if report.photosTotal > 0 {
                Text(verbatim: "Hizalanan fotoğraf: \(report.photosRegistered)/\(report.photosTotal)")
                    .foregroundStyle(.secondary)
            }
            if report.sizeMillimeters.count == 3, report.scaled {
                Text(verbatim: "Boyut: \(report.sizeMillimeters.map(millimeters).joined(separator: " × ")) mm")
                    .foregroundStyle(.secondary)
            }
            if !report.outputFolder.isEmpty {
                Text(verbatim: "Tam model PC'de: \(report.outputFolder)")
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            ForEach(report.warnings, id: \.self) { warning in
                Text(verbatim: warning)
                    .foregroundStyle(.orange)
            }
        }
        .font(.footnote)
    }
}
