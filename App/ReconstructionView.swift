import SwiftUI
import RealityKit
import ScanCore

/// Cihaz üstü model oluşturma: Images/ -> model.usdz.
/// Hata olursa fotoğraf klasörü silinmez; "Tekrar dene" aynı fotoğraflarla yeniden dener,
/// "Yeniden çek" onaydan sonra fotoğrafları silip çekime döner.
struct ReconstructionView: View {
    private let store: ScanStore
    private let meta: ScanMeta
    private let onDone: () -> Void
    private let onRecapture: () -> Void

    @State private var progress: Double = 0
    @State private var errorMessage: String?
    @State private var attempt = 0
    @State private var confirmRecapture = false
    @State private var session: PhotogrammetrySession?

    init(
        store: ScanStore,
        meta: ScanMeta,
        onDone: @escaping () -> Void,
        onRecapture: @escaping () -> Void
    ) {
        self.store = store
        self.meta = meta
        self.onDone = onDone
        self.onRecapture = onRecapture
    }

    var body: some View {
        VStack(spacing: 16) {
            if let errorMessage {
                Text(errorMessage)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                HStack {
                    Button("Tekrar dene") { attempt += 1 }
                        .buttonStyle(.borderedProminent)
                    Button("Yeniden çek", role: .destructive) { confirmRecapture = true }
                        .buttonStyle(.bordered)
                }
            } else {
                Text("Model oluşturuluyor…")
                ProgressView(value: progress)
                Text(verbatim: "%\(Int(progress * 100))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text("Uygulamayı açık tut, ekranı kilitleme.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding()
        .navigationTitle("Model oluşturuluyor")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: attempt) { await run() }
        .onAppear { IdleTimer.acquire() }
        .onDisappear {
            IdleTimer.release()
            session?.cancel()
        }
        .recaptureConfirmation(isPresented: $confirmRecapture) { recapture() }
    }

    private func run() async {
        errorMessage = nil
        progress = 0
        guard PhotogrammetrySession.isSupported else {
            fail("Bu cihaz model oluşturmayı desteklemiyor.")
            return
        }
        let output = store.modelURL(for: meta.id)
        AppLog.shared.add("Model oluşturma başladı (detay: reduced)")
        if let error = await process(input: store.imagesFolder(for: meta.id), output: output) {
            if Task.isCancelled { return }
            fail("Model oluşturulamadı: \(error)")
        } else {
            AppLog.shared.add("Model oluşturuldu: \(output.lastPathComponent)")
            onDone()
        }
    }

    /// Başarıda nil, aksi halde okunabilir hata metni döner.
    /// iOS SDK'da `Request.Detail.medium` yok; iOS'ta `.reduced` kullanılır.
    private func process(input: URL, output: URL) async -> String? {
        let fm = FileManager.default
        if fm.fileExists(atPath: output.path) {
            try? fm.removeItem(at: output)
        }
        var configuration = PhotogrammetrySession.Configuration()
        if meta.mode != .object {
            // Alan ve hassas taramada nesne maskeleme kapatılır (arka plan da modele girer).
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
            try current.process(requests: [.modelFile(url: output, detail: .reduced)])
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

    /// Images/ boşaltılır, varsa model ve kalibrasyon sıfırlanır, çekime dönülür.
    private func recapture() {
        do {
            try store.resetForRecapture(meta)
            AppLog.shared.add("Fotoğraflar silindi, yeniden çekime dönülüyor: \(meta.name)")
            onRecapture()
        } catch {
            fail("Fotoğraflar silinemedi: \(error.localizedDescription)")
        }
    }

    private func fail(_ message: String) {
        errorMessage = message
        AppLog.shared.add(message)
    }
}
