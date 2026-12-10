import SwiftUI
import ScanCore

@main
struct TarayiciApp: App {
    private let store = ScanStore(
        root: URL.documentsDirectory.appendingPathComponent("Scans", isDirectory: true)
    )

    init() {
        // Log dosyası: uygulama yeniden açıldığında önceki oturumun son satırları görünür.
        AppLog.shared.attachFile(URL.documentsDirectory.appendingPathComponent("log.txt"))
    }

    var body: some Scene {
        WindowGroup {
            ScanListView(store: store)
                .onAppear { AppLog.shared.add("Uygulama açıldı") }
        }
    }
}
