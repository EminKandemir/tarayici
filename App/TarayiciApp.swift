import SwiftUI
import ScanCore

@main
struct TarayiciApp: App {
    var body: some Scene {
        WindowGroup {
            Text("Tarayıcı")
                .font(.largeTitle)
                .onAppear { AppLog.shared.add("Uygulama açıldı") }
        }
    }
}
