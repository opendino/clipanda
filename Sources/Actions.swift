import AppKit
import ServiceManagement

/// Menü ve Ayarlar penceresinin ortak kullandığı uyarılar ve eylemler.
@MainActor
enum Alerts {
    /// Uyarıyı gösteren kapı; testlerde değiştirilir.
    static var present: (NSAlert) -> NSApplication.ModalResponse = { alert in
        // Her uyarı önce uygulamayı öne alır; yoksa pencere arkada kalabilir.
        NSApplication.shared.activate(ignoringOtherApps: true)
        return alert.runModal()
    }

    @discardableResult
    static func run(_ alert: NSAlert) -> NSApplication.ModalResponse { present(alert) }

    static func show(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: L("Tamam", "OK"))
        run(alert)
    }

    /// İlk düğme `ok`, ikincisi Vazgeç.
    static func confirm(_ title: String, _ text: String, ok: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: ok)
        alert.addButton(withTitle: L("Vazgeç", "Cancel")).keyEquivalent = "\u{1b}"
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
        if doomed > 0, !confirm(L("Geçmiş boyutu \(size) olsun mu?", "Change the history size to \(size)?"),
                                L("\(doomed) öğe silinecek. Sabitlenen öğeler kalır.",
                                  "\(plural(doomed, "item")) will be deleted. Pinned items are kept."),
                                L("Sil ve Uygula", "Delete and Apply")) {
            return false
        }
        prefs.historySize = size
        store.limit = size
        store.trim()
        return true
    }

    @discardableResult
    static func clear(store: Store, confirm: Confirm = Alerts.confirm) -> Bool {
        guard confirm(L("Geçmiş temizlensin mi?", "Clear the history?"),
                      L("Sabitlenen öğeler kalır, diğer tüm kayıtlar silinir.",
                        "Pinned items are kept. All other items are deleted."),
                      L("Temizle", "Clear")) else { return false }
        store.clearUnpinned()
        return true
    }
}

/// "Girişte başlat" — menü ve Ayarlar aynı yolu kullanır.
@MainActor
enum LoginItem {
    // Sistem hizmetine dokunan işler; testler değiştirir.
    static var status: () -> SMAppService.Status = { SMAppService.mainApp.status }
    static var register: () throws -> Void = { try SMAppService.mainApp.register() }
    static var unregister: () throws -> Void = { try SMAppService.mainApp.unregister() }
    static var openSystemSettings: () -> Void = { SMAppService.openSystemSettingsLoginItems() }

    static var state: NSControl.StateValue {
        switch status() {
        case .enabled: return .on
        case .requiresApproval: return .mixed
        default: return .off
        }
    }

    static func set(_ enabled: Bool) {
        do {
            if !enabled {
                try unregister()
                return
            }
            if status() != .requiresApproval { try register() }
        } catch {
            // Onay bekleyen kayıt hata da verebilir; o durumda aşağıda ayarlara yönlendirilir.
            if status() != .requiresApproval {
                Alerts.show(L("Girişte başlat ayarı değiştirilemedi", "Couldn’t change the Open at Login setting"),
                            error.localizedDescription)
                return
            }
        }
        if enabled, status() == .requiresApproval,
           Alerts.confirm(L("Onay gerekiyor", "Approval needed"),
                          L("Girişte başlatmak için Sistem Ayarları › Giriş Öğeleri bölümünde \(Branding.name) uygulamasına izin verin.",
                            "To open at login, allow \(Branding.name) in System Settings › General › Login Items."),
                          ok: L("Ayarları Aç", "Open Settings")) {
            openSystemSettings()
        }
    }
}
