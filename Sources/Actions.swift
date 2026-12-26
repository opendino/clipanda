import AppKit
import ServiceManagement

/// Menü ve Ayarlar penceresinin ortak kullandığı uyarılar ve eylemler.
@MainActor
enum Alerts {
    /// Her uyarı önce uygulamayı öne alır; yoksa pencere arkada kalabilir.
    @discardableResult
    static func run(_ alert: NSAlert) -> NSApplication.ModalResponse {
        NSApplication.shared.activate(ignoringOtherApps: true)
        return alert.runModal()
    }

    static func show(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: "Tamam")
        run(alert)
    }

    /// İlk düğme `ok`, ikincisi Vazgeç.
    static func confirm(_ title: String, _ text: String, ok: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: ok)
        alert.addButton(withTitle: "Vazgeç")
        return run(alert) == .alertFirstButtonReturn
    }
}

@MainActor
enum HistoryActions {
    typealias Confirm = @MainActor (_ title: String, _ text: String, _ ok: String) -> Bool

    /// Daha küçük sınır kayıt silecekse önce sorar. Uygulandıysa true.
    @discardableResult
    static func changeSize(to size: Int, store: Store, prefs: Prefs,
                           confirm: Confirm = Alerts.confirm) -> Bool {
        let doomed = store.countBeyond(size)
        if doomed > 0, !confirm("Geçmiş boyutu \(size) olsun mu?",
                                "\(doomed) öğe silinecek. Sabitlenen öğeler kalır.", "Sil ve Uygula") {
            return false
        }
        prefs.historySize = size
        store.limit = size
        store.trim()
        return true
    }

    @discardableResult
    static func clear(store: Store, confirm: Confirm = Alerts.confirm) -> Bool {
        guard confirm("Geçmiş temizlensin mi?",
                      "Sabitlenen öğeler kalır, diğer tüm kayıtlar silinir.", "Temizle") else { return false }
        store.clearUnpinned()
        return true
    }
}

/// "Girişte başlat" — menü ve Ayarlar aynı yolu kullanır.
@MainActor
enum LoginItem {
    static var state: NSControl.StateValue {
        switch SMAppService.mainApp.status {
        case .enabled: return .on
        case .requiresApproval: return .mixed
        default: return .off
        }
    }

    static func set(_ enabled: Bool) {
        let service = SMAppService.mainApp
        do {
            if !enabled {
                try service.unregister()
                return
            }
            if service.status != .requiresApproval { try service.register() }
        } catch {
            // Onay bekleyen kayıt hata da verebilir; o durumda aşağıda ayarlara yönlendirilir.
            if service.status != .requiresApproval {
                Alerts.show("Girişte başlat ayarı değiştirilemedi", error.localizedDescription)
                return
            }
        }
        if enabled, service.status == .requiresApproval,
           Alerts.confirm("Onay gerekiyor",
                          "Girişte başlatmak için Sistem Ayarları › Giriş Öğeleri bölümünde \(Branding.name) uygulamasına izin verin.",
                          ok: "Ayarları Aç") {
            SMAppService.openSystemSettingsLoginItems()
        }
    }
}
