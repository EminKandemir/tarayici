import SwiftUI
import ScanCore

@main
struct TarayiciApp: App {
    private let store = ScanStore(
        root: URL.documentsDirectory.appendingPathComponent("Scans", isDirectory: true)
    )

    var body: some Scene {
        WindowGroup {
            ScanListView(store: store)
                .onAppear { AppLog.shared.add("Uygulama açıldı") }
        }
    }
}
