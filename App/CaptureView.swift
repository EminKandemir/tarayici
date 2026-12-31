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
    @State private var hint: String?
    @State private var passCount = 1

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
                if let instruction {
                    VStack(alignment: .leading, spacing: 4) {
                        if meta.mode == .object {
                            Text(verbatim: "Tur \(passCount)")
                                .font(.caption.bold())
                        }
                        Text(instruction)
                            .font(.footnote)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10))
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
        .onAppear { IdleTimer.acquire() }
        .onDisappear {
            IdleTimer.release()
            cancelIfUnfinished()
        }
    }

    /// Ekranın üstündeki adım yönergesi: durum, mod ve tura göre değişir.
    private var instruction: String? {
        switch (meta.mode, state) {
        case (.object, .ready) where passCount == 1:
            return "1. Nesneyi 3–5 cm yüksek, nesneden küçük bir altlığa koy (kapak, bardak); kımıldamasın.\n2. Işık bol ve yumuşak olsun; parlak ya da simsiyah yüzeye birkaç parça maskeleme bandı yapıştır.\n3. Ortadaki noktayı nesnenin üstüne getir, \"Nesneyi algıla\"ya bas."
        case (.object, .ready):
            return "Nesneyi başka bir duruşta koy: ters ya da yan yatırılmış. Kımıldamasın.\nNoktayı nesnenin üstüne getir, \"Nesneyi algıla\"ya bas."
        case (.object, .detecting):
            return "Kutu nesneyi tam sarsın, altlığı dışarıda bıraksın; gerekirse kenarlarından sürükle. Sonra \"Başla\"ya bas."
        case (.object, .capturing):
            return "Nesnenin etrafında yavaşça, 30–50 cm uzaktan dolaş: önce alçaktan, sonra ortadan, sonra üstten.\nHalka dolunca: alt ya da yanlar görünmediyse \"Çevir ve devam et\", yoksa \"Bitir\".\nÇekim sırasında uygulamadan çıkma."
        case (.area, .ready):
            return "Telefonu taranacak bölgeye doğrult ve \"Başla\"ya bas. Sınır kutusu yok.\nCep ya da konsol içi koyu ve düzse içine birkaç parça maskeleme bandı yapıştır."
        case (.area, .capturing):
            return "Yavaşça tara; her duvarı ve köşeyi birkaç açıdan, mümkünse dik bakarak gör. Bitince \"Bitir\".\nÇekim sırasında uygulamadan çıkma."
        default:
            return nil
        }
    }

    @ViewBuilder
    private var controls: some View {
        if let session {
            switch state {
            case .ready where meta.mode == .object:
                // Nesne modu: kullanıcı nesneyi ortadaki noktaya getirince algılamayı başlatır.
                // `startDetecting()` nokta bir nesnenin üstünde değilken false döner.
                if let hint {
                    Text(hint)
                        .font(.footnote)
                        .padding(8)
                        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 8))
                }
                Button("Nesneyi algıla") {
                    if session.startDetecting() {
                        hint = nil
                        AppLog.shared.add("Nesne algılama başladı")
                    } else {
                        hint = "Nesne bulunamadı. Ortadaki noktayı nesnenin üstüne getirip tekrar dene."
                        AppLog.shared.add("Nesne algılama başlatılamadı")
                    }
                }
                .buttonStyle(.borderedProminent)
            case .ready, .detecting:
                Button("Başla") {
                    session.startCapturing()
                    AppLog.shared.add("Çekim başlatıldı")
                }
                .buttonStyle(.borderedProminent)
            case .capturing:
                HStack(spacing: 12) {
                    if meta.mode == .object {
                        // Alt yüzey için: nesne ters çevrilir, yeni turda kutu yeniden algılanır.
                        // Oturum `.ready` durumuna döner; "Nesneyi algıla" tekrar görünür.
                        Button("Çevir ve devam et") {
                            session.beginNewScanPassAfterFlip()
                            passCount += 1
                            hint = nil
                            AppLog.shared.add("Çevirme sonrası yeni tur: \(passCount)")
                        }
                        .buttonStyle(.bordered)
                    }
                    Button("Bitir") {
                        session.finish()
                        AppLog.shared.add("Çekim bitiriliyor (\(passCount) tur)")
                    }
                    .buttonStyle(.borderedProminent)
                }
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
        let completed = await captureUntilEnd()
        // Apple: cihaz üstü model oluşturmadan önce ObjectCaptureSession serbest bırakılmalı.
        // `captureUntilEnd` döndüğünde yerel referans gitmiştir; @State referansı da
        // bırakılır ve ObjectCaptureView'un ekrandan kalkması için bir tur beklenir.
        session = nil
        guard completed, !Task.isCancelled else { return }
        await Task.yield()
        onFinished()
    }

    /// Oturumu açar ve `.completed` / `.failed` olana dek durumları izler.
    /// Oturuma tek yerel referans bu fonksiyondadır; dönüşte bırakılır.
    /// Dönüş: çekim tamamlandıysa true.
    private func captureUntilEnd() async -> Bool {
        let newSession = ObjectCaptureSession()
        session = newSession
        let images = store.imagesFolder(for: meta.id)
        do {
            // `try` savunma amaçlı: SDK'da start atmıyorsa yalnızca derleyici uyarısı verir.
            try newSession.start(imagesDirectory: images, configuration: captureConfiguration(for: meta.mode))
            AppLog.shared.add("Çekim oturumu açıldı (\(meta.mode.rawValue)): \(images.lastPathComponent)")
        } catch {
            fail("Çekim başlatılamadı: \(error.localizedDescription)")
            return false
        }
        for await newState in newSession.stateUpdates {
            state = newState
            AppLog.shared.add("Çekim durumu: \(newState)")
            switch newState {
            // `.ready`: nesne modunda "Nesneyi algıla" algılamayı başlatır, sınır kutusu
            // çıkınca "Başla" görünür. Alan modunda algılama yok, "Başla" doğrudan çeker.
            case .completed:
                AppLog.shared.add("Çekim tamamlandı")
                return true
            case .failed(let error):
                fail("Çekim başarısız: \(error.localizedDescription)")
                return false
            default:
                break
            }
        }
        return false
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
    case .object, .area, .precise:
        // `.precise` bu ekrana gelmez (kendi kilitli kamera ekranı var); switch tam olsun diye burada.
        return ObjectCaptureSession.Configuration()
    }
}
