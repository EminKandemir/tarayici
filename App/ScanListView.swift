import SwiftUI
import RealityKit
import ScanCore

/// Navigasyon hedefleri. ScanMeta Hashable olmadığı için kimlik (UUID) taşınır.
enum ScanRoute: Hashable {
    case capture(UUID)
    case reconstruct(UUID)
    case detail(UUID)
    /// Fotoğrafları PC'ye gönderip hassas modeli orada hesaplatma.
    case pcSend(UUID)
    case log
}

struct ScanListView: View {
    private let store: ScanStore

    @State private var scans: [ScanMeta] = []
    @State private var path: [ScanRoute] = []
    @State private var showNewScan = false
    @State private var showMarkerSheet = false
    @State private var errorMessage: String?
    @State private var pendingDelete: ScanMeta?

    /// Verilirse araç çubuğunda ana menüye dönüş düğmesi çıkar.
    private let onHome: (() -> Void)?

    init(store: ScanStore, onHome: (() -> Void)? = nil) {
        self.store = store
        self.onHome = onHome
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if !ObjectCaptureSession.isSupported {
                    Text("Bu cihaz 3D taramayı desteklemiyor (LiDAR'lı iPhone Pro gerekir)")
                        .foregroundStyle(.red)
                }
                if let errorMessage {
                    Text(errorMessage)
                        .foregroundStyle(.red)
                }
                if scans.isEmpty {
                    Text("Henüz tarama yok.")
                        .foregroundStyle(.secondary)
                }
                ForEach(scans) { meta in
                    Button {
                        open(meta)
                    } label: {
                        ScanRow(meta: meta)
                    }
                    .foregroundStyle(.primary)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        // `role: .destructive` kullanılmaz: satırı onaydan önce listeden düşürür.
                        Button("Sil") { pendingDelete = meta }
                            .tint(.red)
                    }
                }
            }
            .navigationTitle("Taramalar")
            .toolbar {
                if let onHome {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            onHome()
                        } label: {
                            Image(systemName: "square.grid.2x2")
                        }
                        .accessibilityLabel("Ana menü")
                    }
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button("Yeni tarama") { showNewScan = true }
                        .disabled(!ObjectCaptureSession.isSupported)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("İşaretçi") { showMarkerSheet = true }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Log") { path.append(.log) }
                }
            }
            .sheet(isPresented: $showMarkerSheet) {
                MarkerSheetView()
            }
            .navigationDestination(for: ScanRoute.self) { route in
                destination(for: route)
            }
            .sheet(isPresented: $showNewScan) {
                NewScanSheet { name, mode in
                    showNewScan = false
                    create(name: name, mode: mode)
                }
            }
            .confirmationDialog(
                deleteTitle,
                isPresented: Binding(
                    get: { pendingDelete != nil },
                    set: { if !$0 { pendingDelete = nil } }
                ),
                titleVisibility: .visible,
                presenting: pendingDelete
            ) { meta in
                Button("Sil", role: .destructive) { delete(meta) }
                Button("Vazgeç", role: .cancel) {}
            }
            .onAppear { reload() }
            .onChange(of: path) { reload() }
        }
    }

    @ViewBuilder
    private func destination(for route: ScanRoute) -> some View {
        switch route {
        case .log:
            LogView()
        case .capture(let id):
            if let meta = meta(for: id) {
                if meta.mode == .precise {
                    PreciseCaptureView(store: store, meta: meta) {
                        path = [.pcSend(id)]
                    }
                } else {
                    CaptureView(store: store, meta: meta) {
                        path = [.reconstruct(id)]
                    }
                }
            } else {
                MissingScanView()
            }
        case .reconstruct(let id):
            if let meta = meta(for: id) {
                ReconstructionView(
                    store: store,
                    meta: meta,
                    onDone: { path = [.detail(id)] },
                    onRecapture: { path = [.capture(id)] }
                )
            } else {
                MissingScanView()
            }
        case .detail(let id):
            if let meta = meta(for: id) {
                MeasureView(store: store, meta: meta) {
                    path = [.capture(id)]
                }
            } else {
                MissingScanView()
            }
        case .pcSend(let id):
            if let meta = meta(for: id) {
                PCSendView(
                    store: store,
                    meta: meta,
                    onFinished: { _ in path = [.detail(id)] },
                    onPreview: { path = [.reconstruct(id)] },
                    onRecapture: { path = [.capture(id)] }
                )
            } else {
                MissingScanView()
            }
        }
    }

    private func meta(for id: UUID) -> ScanMeta? {
        scans.first { $0.id == id }
    }

    /// Model varsa detaya; fotoğraf varsa model oluşturmaya (hassas taramada PC'ye gönderme
    /// ekranına); yoksa çekime gider.
    private func open(_ meta: ScanMeta) {
        let fm = FileManager.default
        if fm.fileExists(atPath: store.displayModelURL(for: meta.id).path) {
            path.append(.detail(meta.id))
            return
        }
        let images = (try? fm.contentsOfDirectory(atPath: store.imagesFolder(for: meta.id).path)) ?? []
        if images.isEmpty {
            path.append(.capture(meta.id))
        } else {
            path.append(meta.mode == .precise ? .pcSend(meta.id) : .reconstruct(meta.id))
        }
    }

    private func create(name: String, mode: ScanMode) {
        do {
            let meta = try store.create(name: name, mode: mode)
            AppLog.shared.add("Tarama oluşturuldu: \(meta.name) (\(mode.rawValue))")
            reload()
            path.append(.capture(meta.id))
        } catch {
            errorMessage = "Tarama oluşturulamadı: \(error.localizedDescription)"
            AppLog.shared.add("Tarama oluşturulamadı: \(error)")
        }
    }

    private var deleteTitle: String {
        guard let pendingDelete else { return "" }
        return "\(pendingDelete.name) silinsin mi? Fotoğraflar ve model kalıcı olarak silinir."
    }

    private func delete(_ meta: ScanMeta) {
        pendingDelete = nil
        do {
            try store.delete(id: meta.id)
            AppLog.shared.add("Tarama silindi: \(meta.name)")
            reload()
        } catch {
            errorMessage = "Tarama silinemedi: \(error.localizedDescription)"
            AppLog.shared.add("Tarama silinemedi: \(meta.name): \(error)")
        }
    }

    private func reload() {
        do {
            scans = try store.list()
            errorMessage = nil
        } catch {
            errorMessage = "Taramalar okunamadı: \(error.localizedDescription)"
            AppLog.shared.add("Taramalar okunamadı: \(error)")
        }
    }
}

private struct ScanRow: View {
    let meta: ScanMeta

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(meta.name)
                .font(.headline)
            HStack {
                Text(meta.createdAt.formatted(date: .abbreviated, time: .shortened))
                Text("·")
                Text(meta.mode.title)
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            Text(verbatim: calibrationText)
                .font(.footnote)
                .foregroundStyle(isScaled ? Color.secondary : Color.orange)
        }
    }

    /// PC raporu varsa gösterilen model PC kopyasıdır (ikisi birlikte yazılır, birlikte silinir).
    private var isScaled: Bool {
        meta.isScaled(usingPCModel: meta.pc != nil)
    }

    private static let turkish = Locale(identifier: "tr_TR")

    private var calibrationText: String {
        if let pc = meta.pc {
            guard pc.scaled else { return "PC modeli · ölçeksiz (işaretçi görülmedi)" }
            guard let worst = pc.checkMaxMillimeters else { return "PC modeli · ölçekli" }
            let text = abs(worst).formatted(.number.precision(.fractionLength(2)).locale(Self.turkish))
            return "PC modeli · kontrol hatası en çok \(text) mm"
        }
        guard meta.scaleFactor != 1 else { return "Kalibre edilmemiş" }
        let factor = meta.scaleFactor.formatted(.number.precision(.fractionLength(4)).locale(Self.turkish))
        guard let checks = meta.checkErrorsMillimeters, let worst = worstByMagnitude(checks) else {
            return "Ölçek ×\(factor)"
        }
        let text = abs(worst).formatted(.number.precision(.fractionLength(1)).locale(Self.turkish))
        return "Ölçek ×\(factor) · kontrol hatası \(text) mm"
    }
}

private struct MissingScanView: View {
    var body: some View {
        Text("Tarama bulunamadı.")
            .foregroundStyle(.red)
    }
}

private struct NewScanSheet: View {
    let onCreate: (String, ScanMode) -> Void

    @State private var name = "Tarama"
    @State private var mode: ScanMode = .area

    private var modeNote: String {
        switch mode {
        case .area:
            "Alan: yerinde duran bölge (konsol, cep). Model telefonda oluşur, ölçek kumpasla."
        case .object:
            "Nesne: masada, etrafında dönülebilen parça. Model telefonda oluşur, ölçek kumpasla."
        case .precise:
            "Hassas: kilitli kamerayla fotoğraf çekilir, model bilgisayarda hesaplanır, ölçek işaretçi kâğıdından gelir. En doğru yol; PC'de yardımcı programın açık olması gerekir."
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Ad", text: $name)
                Picker("Mod", selection: $mode) {
                    Text(ScanMode.area.title).tag(ScanMode.area)
                    Text(ScanMode.object.title).tag(ScanMode.object)
                    Text(ScanMode.precise.title).tag(ScanMode.precise)
                }
                .pickerStyle(.segmented)
                Text(modeNote)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .navigationTitle("Yeni tarama")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Oluştur") {
                        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        onCreate(trimmed.isEmpty ? "Tarama" : trimmed, mode)
                    }
                }
            }
        }
    }
}

extension ScanMode {
    /// Arayüzde gösterilen Türkçe ad.
    var title: String {
        switch self {
        case .area: "Alan"
        case .object: "Nesne"
        case .precise: "Hassas"
        }
    }
}
