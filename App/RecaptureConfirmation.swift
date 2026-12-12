import SwiftUI

extension View {
    /// "Yeniden çek" onayı (model oluşturma ve ölçüm ekranlarında ortak).
    /// Onaylanınca `onConfirm` çağrılır; silme işi `ScanStore.resetForRecapture(_:)` ile yapılır.
    func recaptureConfirmation(isPresented: Binding<Bool>, onConfirm: @escaping () -> Void) -> some View {
        confirmationDialog(
            "Çekilen fotoğraflar silinecek. Devam edilsin mi?",
            isPresented: isPresented,
            titleVisibility: .visible
        ) {
            Button("Sil ve yeniden çek", role: .destructive) { onConfirm() }
            Button("Vazgeç", role: .cancel) {}
        }
    }
}
