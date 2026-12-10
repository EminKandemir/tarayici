import SwiftUI
import RealityKit
import ScanCore

/// Cihaz üstü model oluşturma: Images/ -> model.usdz.
/// Hata olursa fotoğraf klasörü silinmez; "Tekrar dene" aynı fotoğraflarla yeniden dener.
struct ReconstructionView: View {
    private let store: ScanStore
    private let meta: ScanMeta
    private let onDone: () -> Void

    @State private var progress: Double = 0
    @State private var status = "Hazırlanıyor…"
    @State private var errorMessage: String?
    @State private var attempt = 0
    @State private var session: PhotogrammetrySession?

    init(store: ScanStore, meta: ScanMeta, onDone: @escaping () -> Void) {
        self.store = store
        self.meta = meta
        self.onDone = onDone
    }

    var body: some View {
        VStack(spacing: 16) {
            if let errorMessage {
                Text(errorMessage)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                Button("Tekrar dene") { attempt += 1 }
                    .buttonStyle(.borderedProminent)
            } else {
                Text(status)
                ProgressView(value: progress)
                Text(verbatim: "%\(Int(progress * 100))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
        .navigationTitle("Model oluşturuluyor")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: attempt) { await run() }
        .onDisappear { session?.cancel() }
    }

    private func run() async {
        errorMessage = nil
        progress = 0
        guard PhotogrammetrySession.isSupported else {
            fail("Bu cihaz model oluşturmayı desteklemiyor.")
            return
        }
        let input = store.imagesFolder(for: meta.id)
        let output = store.modelURL(for: meta.id)
        // iOS'ta hangi detay seviyesinin desteklendiğini önceden soran bir API kullanılmıyor;
        // önce .medium denenir, başarısız olursa .reduced ile yeniden denenir.
        let details: [PhotogrammetrySession.Request.Detail] = [.medium, .reduced]
        var lastError = "Bilinmeyen hata"
        for detail in details {
            if Task.isCancelled { return }
            status = "Model oluşturuluyor (\(detail))…"
            progress = 0
            AppLog.shared.add("Model oluşturma başladı, detay: \(detail)")
            if let error = await process(input: input, output: output, detail: detail) {
                lastError = error
                AppLog.shared.add("Model oluşturma başarısız (\(detail)): \(error)")
            } else {
                AppLog.shared.add("Model oluşturuldu (\(detail)): \(output.lastPathComponent)")
                onDone()
                return
            }
        }
        if Task.isCancelled { return }
        fail("Model oluşturulamadı: \(lastError)")
    }

    /// Bir deneme. Başarıda nil, aksi halde okunabilir hata metni döner.
    private func process(
        input: URL,
        output: URL,
        detail: PhotogrammetrySession.Request.Detail
    ) async -> String? {
        let fm = FileManager.default
        if fm.fileExists(atPath: output.path) {
            try? fm.removeItem(at: output)
        }
        var configuration = PhotogrammetrySession.Configuration()
        if meta.mode == .area {
            // Alan taramasında nesne maskeleme kapatılır (arka plan da modele girer).
            configuration.isObjectMaskingEnabled = false
        }
        let current: PhotogrammetrySession
        do {
            current = try PhotogrammetrySession(input: input, configuration: configuration)
        } catch {
            return "Oturum açılamadı: \(error.localizedDescription)"
        }
        session = current
        defer { session = nil }
        do {
            try current.process(requests: [.modelFile(url: output, detail: detail)])
            for try await result in current.outputs {
                switch result {
                case .requestProgress(_, let fraction):
                    progress = fraction
                case .requestError(_, let error):
                    return error.localizedDescription
                case .processingCancelled:
                    return "İptal edildi"
                case .processingComplete:
                    return fm.fileExists(atPath: output.path) ? nil : "Model dosyası oluşmadı"
                default:
                    break
                }
            }
        } catch {
            return error.localizedDescription
        }
        return "İşlem beklenmedik şekilde sona erdi"
    }

    private func fail(_ message: String) {
        errorMessage = message
        AppLog.shared.add(message)
    }
}
