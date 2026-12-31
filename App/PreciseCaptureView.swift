import SwiftUI
import UIKit
import AVFoundation
import CoreMotion
import ScanCore

enum PreciseCameraError: LocalizedError {
    case noCamera
    case cannotConfigure
    case notReady
    case noData

    var errorDescription: String? {
        switch self {
        case .noCamera: "Arka kamera bulunamadı."
        case .cannotConfigure: "Kamera oturumu kurulamadı."
        case .notReady: "Kamera hazır değil."
        case .noData: "Fotoğraf verisi gelmedi."
        }
    }
}

struct PreciseLockInfo: Sendable {
    let iso: Float
    let shutterSeconds: Double
}

/// Kilitli çekim kamerası: 1x ana kamera, odak / pozlama / beyaz dengesi sabitlenir, JPEG çeker.
/// Sabit ayar, bilgisayardaki fotogrametrinin tek bir kamera modeli kurmasını sağlar.
///
/// `@unchecked Sendable`: `AVCaptureSession` ve aygıt Sendable değildir. Tüm oturum ve aygıt
/// işlemleri ile `waiting` sözlüğü yalnızca `queue` üzerinde kullanılır; `session` dışarıya
/// yalnızca önizleme katmanına bağlanmak için açılır.
final class PreciseCamera: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "dev.local.tarayici.precise-camera")
    private let output = AVCapturePhotoOutput()
    private var device: AVCaptureDevice?
    private var configured = false
    private var waiting: [Int64: CheckedContinuation<Data, any Error>] = [:]

    func configure() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            queue.async {
                do {
                    try self.configureOnQueue()
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func configureOnQueue() throws {
        guard !configured else { return }
        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
            throw PreciseCameraError.noCamera
        }
        let input = try AVCaptureDeviceInput(device: camera)
        session.beginConfiguration()
        session.sessionPreset = .photo
        guard session.canAddInput(input), session.canAddOutput(output) else {
            session.commitConfiguration()
            throw PreciseCameraError.cannotConfigure
        }
        session.addInput(input)
        session.addOutput(output)
        session.commitConfiguration()
        output.maxPhotoQualityPrioritization = .balanced
        // Çözünürlük listesi, oturum ayarı uygulandıktan sonraki etkin biçimden okunur.
        // 12 MP'ye en yakın çözünürlük: 48 MP dosyalar bu iş için gereksiz büyük ve gürültülü.
        let dimensions = camera.activeFormat.supportedMaxPhotoDimensions
        if let best = dimensions.min(by: { abs(Int($0.width) - 4032) < abs(Int($1.width) - 4032) }) {
            output.maxPhotoDimensions = best
        }
        device = camera
        configured = true
    }

    func start() {
        queue.async {
            if self.configured, !self.session.isRunning {
                self.session.startRunning()
            }
        }
    }

    func stop() {
        queue.async {
            if self.session.isRunning {
                self.session.stopRunning()
            }
        }
    }

    /// Odağı, beyaz dengesini ve pozlamayı o anki değerlerde sabitler. Enstantane 1/120 sn'den
    /// uzunsa kısaltılır ve ISO ile dengelenir (yürürken bulanıklık olmasın).
    func lock() async throws -> PreciseLockInfo {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<PreciseLockInfo, any Error>) in
            queue.async {
                do {
                    continuation.resume(returning: try self.lockOnQueue())
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func lockOnQueue() throws -> PreciseLockInfo {
        guard let device else { throw PreciseCameraError.notReady }
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        if device.isFocusModeSupported(.locked) {
            device.focusMode = .locked
        }
        if device.isWhiteBalanceModeSupported(.locked) {
            device.whiteBalanceMode = .locked
        }
        var iso = device.iso
        var seconds = CMTimeGetSeconds(device.exposureDuration)
        let format = device.activeFormat
        if device.isExposureModeSupported(.custom), seconds.isFinite, seconds > 0, iso > 0 {
            let exposure = Double(iso) * seconds
            var target = min(seconds, 1.0 / 120)
            var newISO = exposure / target
            if newISO > Double(format.maxISO) {
                newISO = Double(format.maxISO)
                target = exposure / newISO
            }
            let shortest = CMTimeGetSeconds(format.minExposureDuration)
            let longest = CMTimeGetSeconds(format.maxExposureDuration)
            target = min(max(target, shortest), longest)
            let clampedISO = min(max(Float(newISO), format.minISO), format.maxISO)
            device.setExposureModeCustom(
                duration: CMTime(seconds: target, preferredTimescale: 1_000_000),
                iso: clampedISO,
                completionHandler: nil
            )
            iso = clampedISO
            seconds = target
        } else if device.isExposureModeSupported(.locked) {
            device.exposureMode = .locked
        }
        return PreciseLockInfo(iso: iso, shutterSeconds: seconds)
    }

    func unlock() {
        queue.async {
            guard let device = self.device, (try? device.lockForConfiguration()) != nil else { return }
            if device.isFocusModeSupported(.continuousAutoFocus) {
                device.focusMode = .continuousAutoFocus
            }
            if device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposureMode = .continuousAutoExposure
            }
            if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                device.whiteBalanceMode = .continuousAutoWhiteBalance
            }
            device.unlockForConfiguration()
        }
    }

    /// Bir JPEG çeker; dosya verisini döndürür.
    func capture() async throws -> Data {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, any Error>) in
            queue.async {
                guard self.configured, self.session.isRunning else {
                    continuation.resume(throwing: PreciseCameraError.notReady)
                    return
                }
                let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
                settings.maxPhotoDimensions = self.output.maxPhotoDimensions
                settings.photoQualityPrioritization = .balanced
                settings.flashMode = .off
                self.waiting[settings.uniqueID] = continuation
                self.output.capturePhoto(with: settings, delegate: self)
            }
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: (any Error)?) {
        let id = photo.resolvedSettings.uniqueID
        let data = photo.fileDataRepresentation()
        queue.async {
            guard let continuation = self.waiting.removeValue(forKey: id) else { return }
            if let error {
                continuation.resume(throwing: error)
            } else if let data {
                continuation.resume(returning: data)
            } else {
                continuation.resume(throwing: PreciseCameraError.noData)
            }
        }
    }

    /// Çekim, fotoğraf üretmeden biterse bekleyen çağrı burada sonlandırılır.
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: (any Error)?) {
        let id = resolvedSettings.uniqueID
        queue.async {
            guard let continuation = self.waiting.removeValue(forKey: id) else { return }
            continuation.resume(throwing: error ?? PreciseCameraError.noData)
        }
    }
}

/// Kamera önizlemesi.
struct PreciseCameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.backgroundColor = .black
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspect
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {}

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

        var previewLayer: AVCaptureVideoPreviewLayer {
            // `layerClass` yukarıda sabit; başka bir sınıf gelemez.
            layer as! AVCaptureVideoPreviewLayer
        }
    }
}

private struct MotionSample: Sendable {
    let m31: Double
    let m32: Double
    let m33: Double
    /// Dönme hızı (rad/sn) ve yerçekimi dışı ivme (g), büyüklük olarak.
    let rotationRate: Double
    let acceleration: Double
}

/// Hassas çekimin durumu: kamera, hareket sensörü, hangi yönlerin çekildiği.
@MainActor
@Observable
final class PreciseCaptureModel {
    enum Phase: Equatable {
        case preparing
        case aiming
        case locked
        case failed(String)
    }

    private(set) var phase: Phase = .preparing
    private(set) var coverage = CaptureCoverage()
    private(set) var photoCount = 0
    private(set) var currentCell: CaptureCoverage.Cell?
    private(set) var isSteady = false
    private(set) var lockText = ""
    private(set) var message: String?
    var autoCapture = true

    let camera = PreciseCamera()
    private let motion = CMMotionManager()
    private let imagesFolder: URL
    @ObservationIgnored private var started = false
    @ObservationIgnored private var isCapturing = false
    @ObservationIgnored private var steadySince: Date?
    @ObservationIgnored private var lastCapture = Date.distantPast

    init(imagesFolder: URL) {
        self.imagesFolder = imagesFolder
    }

    func prepare() async {
        guard !started else { return }
        started = true
        photoCount = Self.existingPhotoCount(in: imagesFolder)
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            phase = .failed("Kamera izni yok. Ayarlar'dan bu uygulama için Kamera'yı aç.")
            return
        }
        do {
            try await camera.configure()
        } catch {
            phase = .failed("Kamera açılamadı: \(error.localizedDescription)")
            AppLog.shared.add("Hassas çekim kamerası açılamadı: \(error.localizedDescription)")
            return
        }
        camera.start()
        startMotion()
        phase = .aiming
        AppLog.shared.add("Hassas çekim kamerası açıldı (\(photoCount) fotoğraf var)")
    }

    func stop() {
        motion.stopDeviceMotionUpdates()
        camera.stop()
    }

    func lock() async {
        do {
            let info = try await camera.lock()
            let speed = info.shutterSeconds > 0 ? Int((1 / info.shutterSeconds).rounded()) : 0
            lockText = "ISO \(Int(info.iso.rounded())) · 1/\(speed) sn"
            message = nil
            phase = .locked
            AppLog.shared.add("Kamera kilitlendi: \(lockText)")
        } catch {
            message = "Kilitlenemedi: \(error.localizedDescription)"
            AppLog.shared.add(message ?? "")
        }
    }

    func unlock() {
        camera.unlock()
        lockText = ""
        phase = .aiming
        AppLog.shared.add("Kamera kilidi açıldı")
    }

    /// Elle deklanşör: o anki yön dolu olsa da çeker.
    func shutter() {
        guard phase == .locked, !isCapturing else { return }
        isCapturing = true
        let cell = currentCell
        Task { await takePhoto(cell: cell) }
    }

    private func startMotion() {
        guard motion.isDeviceMotionAvailable else {
            message = "Hareket sensörü yok: halka göstergesi çalışmaz, deklanşörle çek."
            return
        }
        motion.deviceMotionUpdateInterval = 1.0 / 30
        motion.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: .main) { [weak self] data, _ in
            guard let data else { return }
            let m = data.attitude.rotationMatrix
            let r = data.rotationRate
            let a = data.userAcceleration
            let sample = MotionSample(
                m31: m.m31, m32: m.m32, m33: m.m33,
                rotationRate: (r.x * r.x + r.y * r.y + r.z * r.z).squareRoot(),
                acceleration: (a.x * a.x + a.y * a.y + a.z * a.z).squareRoot()
            )
            // Güncellemeler ana kuyruğa istenir; durum MainActor'dadır.
            MainActor.assumeIsolated {
                guard let self else { return }
                self.handle(sample)
            }
        }
    }

    private func handle(_ sample: MotionSample) {
        let direction = cameraPitchAndAzimuth(m31: sample.m31, m32: sample.m32, m33: sample.m33)
        let cell = CaptureCoverage.cell(
            pitchDownDegrees: direction.pitchDownDegrees, azimuthDegrees: direction.azimuthDegrees)
        if cell != currentCell {
            currentCell = cell
        }
        let now = Date()
        if sample.rotationRate < 0.35, sample.acceleration < 0.08 {
            if steadySince == nil { steadySince = now }
        } else {
            steadySince = nil
        }
        let steady = steadySince.map { now.timeIntervalSince($0) >= 0.25 } ?? false
        if steady != isSteady {
            isSteady = steady
        }
        // Otomatik çekim: kilitli, telefon durmuş ve bu yön henüz çekilmemişse.
        guard phase == .locked, autoCapture, steady, !isCapturing,
              !coverage.isFilled(cell), now.timeIntervalSince(lastCapture) >= 0.6
        else { return }
        isCapturing = true
        Task { await takePhoto(cell: cell) }
    }

    private func takePhoto(cell: CaptureCoverage.Cell?) async {
        defer {
            isCapturing = false
            lastCapture = Date()
        }
        do {
            let data = try await camera.capture()
            let url = imagesFolder.appendingPathComponent(pcPhotoName(index: photoCount + 1))
            try await Task.detached(priority: .userInitiated) {
                try data.write(to: url, options: .atomic)
            }.value
            photoCount += 1
            if let cell {
                coverage.fill(cell)
            }
            message = nil
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } catch {
            message = "Fotoğraf alınamadı: \(error.localizedDescription)"
            AppLog.shared.add(message ?? "")
        }
    }

    private static func existingPhotoCount(in folder: URL) -> Int {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { ($0 as NSString).pathExtension.lowercased() == "jpg" }.count
    }
}

/// Hassas çekim ekranı: kilitli kamera, üç halkalı yön göstergesi, otomatik deklanşör.
/// Fotoğraflar `store.imagesFolder(for:)` klasörüne IMG_0001.jpg… olarak yazılır.
struct PreciseCaptureView: View {
    private let meta: ScanMeta
    private let onFinished: () -> Void

    @State private var model: PreciseCaptureModel
    @State private var confirmFinish = false

    /// Bundan az fotoğrafla bitirilirse onay istenir.
    private static let suggestedMinimum = 40

    init(store: ScanStore, meta: ScanMeta, onFinished: @escaping () -> Void) {
        self.meta = meta
        self.onFinished = onFinished
        _model = State(initialValue: PreciseCaptureModel(imagesFolder: store.imagesFolder(for: meta.id)))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            PreciseCameraPreview(session: model.camera.session)
                .ignoresSafeArea()
            VStack(spacing: 10) {
                if let instruction {
                    Text(instruction)
                        .font(.footnote)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10))
                }
                Spacer()
                if let message = model.message {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .padding(8)
                        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 8))
                }
                if model.phase == .locked {
                    HStack(alignment: .bottom, spacing: 12) {
                        CoverageRings(coverage: model.coverage, current: model.currentCell)
                            .frame(width: 130, height: 130)
                        counters
                    }
                    .padding(10)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
                controls
            }
            .padding()
        }
        .navigationTitle(meta.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.prepare() }
        .onAppear { IdleTimer.acquire() }
        .onDisappear {
            IdleTimer.release()
            model.stop()
        }
        .confirmationDialog(
            "Yalnızca \(model.photoCount) fotoğraf var; en az \(Self.suggestedMinimum) önerilir. Yine de bitirilsin mi?",
            isPresented: $confirmFinish,
            titleVisibility: .visible
        ) {
            Button("Bitir") { finish() }
            Button("Çekime devam et", role: .cancel) {}
        }
    }

    private var instruction: String? {
        switch model.phase {
        case .preparing:
            return nil
        case .aiming:
            return "1. Parçaya 30–40 cm'den bak; parça ekranın çoğunu doldursun.\n2. Işık bol olsun ve çekim boyunca değişmesin. İşaretçi kâğıdı ya da şeritler yerinde, kımıldamadan dursun.\n3. Görüntü netleşince \"Odağı ve ışığı kilitle\"ye bas."
        case .locked:
            return "Aynı uzaklıkta kalarak parçanın etrafında dön: önce alçaktan, sonra ortadan, sonra üstten. Telefon durunca fotoğraf kendiliğinden çekilir; çekilen yön yeşil olur.\nBirkaç kareyi telefonu yan çevirerek çek. Uzaklık çok değişirse kilidi açıp yeniden kilitle."
        case .failed(let text):
            return text
        }
    }

    private var counters: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: "Fotoğraf: \(model.photoCount)")
                .font(.headline.monospacedDigit())
            ForEach(0..<CaptureCoverage.ringSectors.count, id: \.self) { ring in
                Text(verbatim: "\(CaptureCoverage.ringTitles[ring]): \(model.coverage.count(ring: ring))/\(CaptureCoverage.ringSectors[ring])")
                    .font(.footnote.monospacedDigit())
            }
            Text(verbatim: model.lockText)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            Text(model.isSteady ? "Sabit" : "Hareketli")
                .font(.caption)
                .foregroundStyle(model.isSteady ? Color.green : Color.orange)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var controls: some View {
        switch model.phase {
        case .preparing:
            ProgressView("Kamera hazırlanıyor…")
                .tint(.white)
                .foregroundStyle(.white)
        case .aiming:
            HStack(spacing: 12) {
                Button("Odağı ve ışığı kilitle") {
                    Task { await model.lock() }
                }
                .buttonStyle(.borderedProminent)
                if model.photoCount > 0 {
                    Button("Bitir") { requestFinish() }
                        .buttonStyle(.bordered)
                }
            }
        case .locked:
            VStack(spacing: 10) {
                Toggle("Otomatik çekim", isOn: Binding(
                    get: { model.autoCapture },
                    set: { model.autoCapture = $0 }
                ))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10))
                HStack(spacing: 16) {
                    Button("Kilidi aç") { model.unlock() }
                        .buttonStyle(.bordered)
                    Button {
                        model.shutter()
                    } label: {
                        Circle()
                            .fill(.white)
                            .frame(width: 62, height: 62)
                            .overlay(Circle().stroke(.black.opacity(0.4), lineWidth: 2).padding(4))
                    }
                    .accessibilityLabel("Fotoğraf çek")
                    Button("Bitir") { requestFinish() }
                        .buttonStyle(.borderedProminent)
                }
            }
        case .failed:
            EmptyView()
        }
    }

    private func requestFinish() {
        if model.photoCount < Self.suggestedMinimum {
            confirmFinish = true
        } else {
            finish()
        }
    }

    private func finish() {
        model.stop()
        AppLog.shared.add("Hassas çekim bitti: \(model.photoCount) fotoğraf, \(model.coverage.filledCount)/\(CaptureCoverage.totalCount) yön")
        onFinished()
    }
}

/// Yukarıdan bakış gibi üç halka: dışta alçak, ortada orta, içte üst. Yeşil = çekildi,
/// sarı çerçeve = telefonun şu an baktığı yön.
struct CoverageRings: View {
    let coverage: CaptureCoverage
    let current: CaptureCoverage.Cell?

    var body: some View {
        // Çizim kapanışı yalnızca bu yerel kopyaları yakalar.
        let coverage = coverage
        let current = current
        return Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let outer = Double(min(size.width, size.height)) / 2
            let ringCount = CaptureCoverage.ringSectors.count
            let band = outer / Double(ringCount + 1)
            for ring in 0..<ringCount {
                let outerRadius = outer - Double(ring) * band
                let innerRadius = outerRadius - band * 0.82
                let sectors = CaptureCoverage.ringSectors[ring]
                let step = 2 * Double.pi / Double(sectors)
                for sector in 0..<sectors {
                    let start = Double(sector) * step + 0.03
                    let end = Double(sector + 1) * step - 0.03
                    var path = Path()
                    path.addArc(
                        center: center, radius: CGFloat(outerRadius),
                        startAngle: .radians(start), endAngle: .radians(end), clockwise: false)
                    path.addArc(
                        center: center, radius: CGFloat(innerRadius),
                        startAngle: .radians(end), endAngle: .radians(start), clockwise: true)
                    path.closeSubpath()
                    let cell = CaptureCoverage.Cell(ring: ring, sector: sector)
                    let filled = coverage.isFilled(cell)
                    context.fill(path, with: .color(filled ? Color.green : Color.white.opacity(0.28)))
                    if cell == current {
                        context.stroke(path, with: .color(Color.yellow), lineWidth: 2)
                    }
                }
            }
        }
        .accessibilityLabel("Çekilen yönler: \(coverage.filledCount) / \(CaptureCoverage.totalCount)")
    }
}
