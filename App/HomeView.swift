import SwiftUI
import ScanCore
import KadrajUI

/// Uygulamanın bölümleri. Kamera ayrı bir uygulama değildir: ücretsiz Apple ID ile telefonda
/// en fazla üç yan yüklenmiş uygulama olabildiği için tarayıcıyla aynı uygulamada durur.
enum AppSection {
    case menu
    case scanner
    case camera
}

/// Açılış: menü, oradan bir bölüm. Bölümler birbirinden bağımsızdır; biri kapanınca menüye dönülür.
struct RootView: View {
    let store: ScanStore

    @State private var section: AppSection = .menu

    var body: some View {
        switch section {
        case .menu:
            HomeMenu { section = $0 }
        case .scanner:
            ScanListView(store: store) { section = .menu }
        case .camera:
            // Kamera ekranı EminKandemir/kadraj deposundaki KadrajUI paketinden gelir.
            CameraScreen(onClose: { section = .menu })
        }
    }
}

struct HomeMenu: View {
    let open: (AppSection) -> Void

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            Text("Ne yapmak istiyorsun?")
                .font(.title2.weight(.semibold))
                .padding(.bottom, 8)
            HomeTile(symbol: "cube.transparent",
                     title: "3B Tarayıcı",
                     detail: "Parça tara, ölç, dışa aktar") {
                open(.scanner)
            }
            HomeTile(symbol: "camera.viewfinder",
                     title: "Kamera",
                     detail: "Kadraj koçu, sahne tarama, dış çerçeve") {
                open(.camera)
            }
            Spacer()
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemGroupedBackground))
    }
}

private struct HomeTile: View {
    let symbol: String
    let title: String
    let detail: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Image(systemName: symbol)
                    .font(.system(size: 30, weight: .medium))
                    .foregroundStyle(.tint)
                    .frame(width: 52)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.headline)
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .foregroundStyle(.tertiary)
            }
            .padding(18)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(uiColor: .secondarySystemGroupedBackground))
            )
        }
        .buttonStyle(.plain)
    }
}
