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
    typealias Present = @MainActor (NSAlert) -> NSApplication.ModalResponse
    /// Geçmiş temizlendi; `object` temizlenen depo.
    static let didClear = Notification.Name("ClipandaHistoryDidClear")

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

    /// Panel, menü ve Ayarlar'ın ortak yolu. Geri alınamadığı için her zaman sorar; temizlediyse true.
    @discardableResult
    static func clear(store: Store, prefs: Prefs = .shared, watcher: Watcher? = nil,
                      present: Present = Alerts.run) -> Bool {
        watcher?.pollNow() // sayılar güncel olsun
        let counts = store.counts()
        let total = counts.0 + counts.1 + counts.2
        let pinned = store.pinnedCount()
        let choice = prefs.pinnedOnClear
        if choice == .keep, total > 0, pinned == total {
            _ = present(nothingToClear())
            return false
        }
        let asks = choice == .ask && pinned > 0
        let answer = present(clearQuestion(choice: choice, pinned: pinned))
        let deletingPinned: Bool
        switch answer {
        case .alertFirstButtonReturn: deletingPinned = choice == .delete
        case .alertSecondButtonReturn where asks: deletingPinned = true
        default: return false
        }
        watcher?.forgetPending()
        store.clear(deletingPinned: deletingPinned)
        NotificationCenter.default.post(name: didClear, object: store)
        return true
    }

    /// Sorarken: Koru (↩), Hepsini Sil, Vazgeç (Esc). Diğerlerinde: Temizle, Vazgeç.
    private static func clearQuestion(choice: PinnedOnClear, pinned: Int) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = L("Geçmiş temizlensin mi?", "Clear the history?")
        if choice == .ask, pinned > 0 {
            alert.informativeText = L("\(pinned) sabitlenmiş öğe var. Onlar da silinsin mi? Bu işlem geri alınamaz.",
                                      "You have \(plural(pinned, "pinned item")). Delete "
                                        + "\(pinned == 1 ? "it" : "them") too? You can’t undo this.")
            alert.addButton(withTitle: L("Sabitlenenleri Koru", "Keep Pinned Items"))
            alert.addButton(withTitle: L("Hepsini Sil", "Delete All")).hasDestructiveAction = true
        } else {
            if choice == .keep {
                alert.informativeText = L("Sabitlenen öğeler kalır, diğer tüm kayıtlar silinir. Bu işlem geri alınamaz.",
                                          "Pinned items are kept. All other items will be deleted. You can’t undo this.")
            } else if pinned > 0 {
                alert.informativeText = L("\(pinned) sabitlenmiş öğe dahil tüm kayıtlar silinir. Bu işlem geri alınamaz.",
                                          "All items will be deleted, including \(plural(pinned, "pinned item")). "
                                            + "You can’t undo this.")
            } else {
                alert.informativeText = L("Tüm kayıtlar silinir. Bu işlem geri alınamaz.",
                                          "All items will be deleted. You can’t undo this.")
            }
            alert.addButton(withTitle: L("Temizle", "Clear"))
        }
        alert.addButton(withTitle: L("Vazgeç", "Cancel")).keyEquivalent = "\u{1b}"
        return alert
    }

    private static func nothingToClear() -> NSAlert {
        let alert = NSAlert()
        alert.messageText = L("Temizlenecek bir şey yok", "Nothing to clear")
        alert.informativeText = L("Geçmişteki bütün öğeler sabitli ve sabitlenenler korunuyor.",
                                  "Every item in the history is pinned, and pinned items are kept.")
        alert.addButton(withTitle: L("Tamam", "OK"))
        return alert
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
