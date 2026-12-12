import SwiftUI
import UIKit
import ScanCore

/// AppLog satırları ve "Kopyala" düğmesi.
struct LogView: View {
    @State private var lines: [String] = []

    var body: some View {
        List {
            if lines.isEmpty {
                Text("Log boş.")
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(.system(.footnote, design: .monospaced))
                    .textSelection(.enabled)
            }
        }
        .navigationTitle("Log")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Kopyala") {
                    UIPasteboard.general.string = AppLog.shared.text()
                }
            }
            ToolbarItem(placement: .topBarLeading) {
                Button("Yenile") { lines = AppLog.shared.lines }
            }
        }
        .onAppear { lines = AppLog.shared.lines }
        .refreshable { lines = AppLog.shared.lines }
    }
}
