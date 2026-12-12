import UIKit

/// Ekranın otomatik kilitlenmesini, en az bir ekran istediği sürece kapatır.
/// Sayaç kullanılır: çekimden model oluşturmaya geçişte yeni ekranın `onAppear`'ı eski
/// ekranın `onDisappear`'ından önce gelebilir; sayaç kilidin erken açılmasını önler.
@MainActor
enum IdleTimer {
    private static var holders = 0

    static func acquire() {
        holders += 1
        UIApplication.shared.isIdleTimerDisabled = true
    }

    static func release() {
        holders = max(0, holders - 1)
        if holders == 0 {
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }
}
