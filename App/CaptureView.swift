import SwiftUI
import RealityKit
import ScanCore

/// Object Capture çekimi. Fotoğraflar `store.imagesFolder(for:)` klasörüne yazılır.
struct CaptureView: View {
    private let store: ScanStore
    private let meta: ScanMeta
    private let onFinished: () -> Void

    @State private var session: ObjectCaptureSession?
    @State private var state: ObjectCaptureSession.CaptureState = .initializing
    @State private var errorMessage: String?

    init(store: ScanStore, meta: ScanMeta, onFinished: @escaping () -> Void) {
        self.store = store
        self.meta = meta
        self.onFinished = onFinished
    }

    var body: some View {
        ZStack {
            if let session {
                ObjectCaptureView(session: session)
                    .ignoresSafeArea()
            } else if errorMessage == nil {
                ProgressView("Hazırlanıyor…")
            }
            VStack(spacing: 12) {
                if meta.mode == .area {
                    Text("Alan modu: sınır kutusu olmadan, çevreyi yavaşça tarayın.")
                        .font(.footnote)
                        .padding(8)
                        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 8))
                }
                Spacer()
                if let errorMessage {
                    Text(errorMessage)
                        .foregroundStyle(.red)
                        .padding(8)
                        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 8))
                }
                controls
            }
            .padding()
        }
        .navigationTitle(meta.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { await runSession() }
        .onDisappear { cancelIfUnfinished() }
    }

    @ViewBuilder
    private var controls: some View {
        if let session {
            switch state {
            case .ready where meta.mode == .area, .detecting:
                Button("Başla") {
                    session.startCapturing()
                    AppLog.shared.add("Çekim başlatıldı")
                }
                .buttonStyle(.borderedProminent)
            case .capturing:
                Button("Bitir") {
                    session.finish()
                    AppLog.shared.add("Çekim bitiriliyor")
                }
                .buttonStyle(.borderedProminent)
            case .finishing:
                ProgressView("Kaydediliyor…")
            default:
                EmptyView()
            }
        }
    }

    private func runSession() async {
        guard session == nil else { return }
        guard ObjectCaptureSession.isSupported else {
            fail("Bu cihaz 3D taramayı desteklemiyor (LiDAR'lı iPhone Pro gerekir)")
            return
        }
        let newSession = ObjectCaptureSession()
        session = newSession
        let images = store.imagesFolder(for: meta.id)
        do {
            // `try` savunma amaçlı: SDK'da start atmıyorsa yalnızca derleyici uyarısı verir.
            try newSession.start(imagesDirectory: images, configuration: captureConfiguration(for: meta.mode))
            AppLog.shared.add("Çekim oturumu açıldı (\(meta.mode.rawValue)): \(images.lastPathComponent)")
        } catch {
            fail("Çekim başlatılamadı: \(error.localizedDescription)")
            session = nil
            return
        }
        for await newState in newSession.stateUpdates {
            handle(newState, session: newSession)
        }
    }

    private func handle(_ newState: ObjectCaptureSession.CaptureState, session current: ObjectCaptureSession) {
        state = newState
        AppLog.shared.add("Çekim durumu: \(newState)")
        switch newState {
        case .ready:
            // Nesne modu: önce sınır kutusu algılanır, "Başla" algılamadan sonra çıkar.
            // Alan modu: algılama yok, "Başla" doğrudan çekimi başlatır.
            if meta.mode == .object {
                _ = current.startDetecting()
            }
        case .completed:
            AppLog.shared.add("Çekim tamamlandı")
            // Model oluşturmadan önce çekim oturumu bırakılır (bellek).
            session = nil
            onFinished()
        case .failed(let error):
            fail("Çekim başarısız: \(error.localizedDescription)")
        default:
            break
        }
    }

    private func cancelIfUnfinished() {
        guard let session else { return }
        switch state {
        case .completed, .failed:
            break
        default:
            session.cancel()
            AppLog.shared.add("Çekim iptal edildi (ekrandan çıkıldı)")
        }
    }

    private func fail(_ message: String) {
        errorMessage = message
        AppLog.shared.add(message)
    }
}

/// Mod -> çekim yapılandırması.
// VERIFY: iOS 18 SDK'da alan modu için ayrı bir `ObjectCaptureSession.Configuration`
// özelliği olup olmadığı. Bu kod alan modunu bir yapılandırma bayrağıyla DEĞİL,
// akışla uygular: `.ready` durumunda `startDetecting()` çağrılmadan doğrudan
// `startCapturing()` (WWDC24 "area mode" anlatımı). CI'daki
// "RealityKit area-mode grep" adımının çıktısına bakın; orada
// `ObjectCaptureSession` ile birlikte `area` geçen bir sembol görülürse burada kullanın.
@MainActor
func captureConfiguration(for mode: ScanMode) -> ObjectCaptureSession.Configuration {
    switch mode {
    case .object, .area:
        return ObjectCaptureSession.Configuration()
    }
}
