import SwiftUI
import RealityKit
import ScanCore

/// Navigasyon hedefleri. ScanMeta Hashable olmadığı için kimlik (UUID) taşınır.
enum ScanRoute: Hashable {
    case capture(UUID)
    case reconstruct(UUID)
    case detail(UUID)
    case log
}

struct ScanListView: View {
    private let store: ScanStore

    @State private var scans: [ScanMeta] = []
    @State private var path: [ScanRoute] = []
    @State private var showNewScan = false
    @State private var errorMessage: String?

    init(store: ScanStore) {
        self.store = store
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
                }
            }
            .navigationTitle("Taramalar")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Yeni tarama") { showNewScan = true }
                        .disabled(!ObjectCaptureSession.isSupported)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Log") { path.append(.log) }
                }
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
                CaptureView(store: store, meta: meta) {
                    path = [.reconstruct(id)]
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
                // Yer tutucu: Görev 6 bunu model görüntüleyici/ölçüm ekranıyla değiştirir.
                VStack(spacing: 12) {
                    Text("Model hazır")
                        .font(.title2)
                    Text(store.modelURL(for: meta.id).path)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                .padding()
                .navigationTitle(meta.name)
            } else {
                MissingScanView()
            }
        }
    }

    private func meta(for id: UUID) -> ScanMeta? {
        scans.first { $0.id == id }
    }

    /// Model varsa detaya, fotoğraf varsa model oluşturmaya, yoksa çekime gider.
    private func open(_ meta: ScanMeta) {
        let fm = FileManager.default
        if fm.fileExists(atPath: store.modelURL(for: meta.id).path) {
            path.append(.detail(meta.id))
            return
        }
        let images = (try? fm.contentsOfDirectory(atPath: store.imagesFolder(for: meta.id).path)) ?? []
        path.append(images.isEmpty ? .capture(meta.id) : .reconstruct(meta.id))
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

    private func reload() {
        do {
            scans = try store.list()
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
        }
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

    var body: some View {
        NavigationStack {
            Form {
                TextField("Ad", text: $name)
                Picker("Mod", selection: $mode) {
                    Text(ScanMode.area.title).tag(ScanMode.area)
                    Text(ScanMode.object.title).tag(ScanMode.object)
                }
                .pickerStyle(.segmented)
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
        }
    }
}
