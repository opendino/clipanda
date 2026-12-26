import AppKit
import Carbon

// Geçmişi temizleme: soru, sabitlenenler seçimi, silinen dosyalar, başlıktaki düğme ve Ayarlar.

private let fm = FileManager.default

/// Dört öğe: ikisi sabitli (biçimli metin ve görsel), ikisi sabitsiz (biçimli metin ve görsel).
@MainActor
private struct History {
    let world = World()
    let pinnedText: Int64, pinnedImage: Int64, text: Int64, image: Int64

    init(pinned: Bool = true) {
        pinnedText = world.text("sabit metin", age: 40, rtf: bytes("{\\rtf1 s}"), html: bytes("<b>s</b>"),
                                pinned: pinned)
        pinnedImage = world.image(1, age: 30, pinned: pinned)
        text = world.text("metin", age: 20, rtf: bytes("{\\rtf1 m}"), html: bytes("<b>m</b>"))
        image = world.image(2, age: 10)
    }

    var files: [String] {
        ((try? fm.contentsOfDirectory(atPath: world.store.blobDir.path)) ?? []).sorted()
    }
    var pinnedFiles: [String] { ["\(pinnedText).html", "\(pinnedText).rtf", "\(pinnedImage).png"].sorted() }
    var otherFiles: [String] { ["\(text).html", "\(text).rtf", "\(image).png"].sorted() }
    var ids: [Int64] { world.store.recent(10).map(\.id).sorted() }
    var all: [Int64] { [pinnedText, pinnedImage, text, image].sorted() }

    /// Soruyu verilen düğmeyle kapatır; gösterilen uyarıyı da döndürür.
    @discardableResult
    func clear(_ answer: NSApplication.ModalResponse) -> (cleared: Bool, alert: NSAlert?) {
        var shown: NSAlert?
        let cleared = HistoryActions.clear(store: world.store, prefs: world.prefs, watcher: world.watcher) {
            shown = $0
            return answer
        }
        return (cleared, shown)
    }
}

/// Esc'in karşılığı olan düğme basıldığında dönen değer.
@MainActor
private func escape(_ alert: NSAlert) -> NSApplication.ModalResponse {
    let index = alert.buttons.firstIndex { $0.keyEquivalent == "\u{1b}" } ?? -1
    return NSApplication.ModalResponse(rawValue: NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + index)
}

private let first = NSApplication.ModalResponse.alertFirstButtonReturn
private let second = NSApplication.ModalResponse.alertSecondButtonReturn
private let third = NSApplication.ModalResponse.alertThirdButtonReturn

@MainActor
func clearTests() {
    suite("Temizleme")

    test("seçim varsayılan olarak 'sor'dur ve kalıcıdır") {
        let (_, defaults) = World.freshDefaults()
        expectEqual(Prefs(defaults: defaults).pinnedOnClear, .ask, "varsayılan")
        for choice in PinnedOnClear.allCases {
            Prefs(defaults: defaults).pinnedOnClear = choice
            expectEqual(Prefs(defaults: defaults).pinnedOnClear, choice, "kalıcı")
        }
    }

    test("sor, sabitli öğe varken: üç düğme; Koru ↩, Hepsini Sil yıkıcı, Vazgeç Esc") {
        let h = History()
        let shown = h.clear(third)
        let alert = try require(shown.alert, "uyarı")
        expectEqual(alert.messageText, "Geçmiş temizlensin mi?", "başlık")
        expectEqual(alert.informativeText, "2 sabitlenmiş öğe var. Onlar da silinsin mi? Bu işlem geri alınamaz.", "metin")
        expectEqual(alert.buttons.map(\.title), ["Sabitlenenleri Koru", "Hepsini Sil", "Vazgeç"], "düğmeler")
        expectEqual(alert.buttons.map(\.keyEquivalent), ["\r", "", "\u{1b}"], "tuşlar")
        expectEqual(alert.buttons.map(\.hasDestructiveAction), [false, true, false], "yıkıcı")
        expect(!shown.cleared && h.ids == h.all, "Vazgeç hiçbir şeyi değiştirmez")
        expectEqual(h.files, (h.pinnedFiles + h.otherFiles).sorted(), "dosyalar durur")
    }

    test("sor → Sabitlenenleri Koru: sabitliler dosyalarıyla kalır, diğerleri dosyalarıyla gider") {
        let h = History()
        expect(h.clear(first).cleared, "temizlendi")
        expectEqual(h.ids, [h.pinnedText, h.pinnedImage].sorted(), "sabitliler")
        expectEqual(h.files, h.pinnedFiles, "yalnız sabitlilerin dosyaları")
        expectEqual(h.world.store.text(h.pinnedText), "sabit metin", "metin yerinde")
        expect(h.world.store.row(h.pinnedText)?.pinned == true, "iğne yerinde")
    }

    test("sor → Hepsini Sil: satırlar ve bütün dosyalar gider") {
        let h = History()
        expect(h.clear(second).cleared, "temizlendi")
        expectEqual(h.ids, [], "satır kalmaz")
        expectEqual(h.files, [], "dosya kalmaz")
        expectEqual(sql(h.world.dir.appendingPathComponent("history.sqlite"), "SELECT COUNT(*) FROM items"), ["0"],
                    "veritabanında da")
    }

    test("sor, sabitli öğe yokken: yalın onay") {
        let h = History(pinned: false)
        let shown = h.clear(second)
        let alert = try require(shown.alert, "uyarı")
        expectEqual(alert.informativeText, "Tüm kayıtlar silinir. Bu işlem geri alınamaz.", "metin")
        expectEqual(alert.buttons.map(\.title), ["Temizle", "Vazgeç"], "düğmeler")
        expectEqual(alert.buttons.map(\.keyEquivalent), ["\r", "\u{1b}"], "tuşlar")
        expect(!shown.cleared && h.ids == h.all, "Vazgeç değiştirmez")
        expect(h.clear(first).cleared && h.ids.isEmpty && h.files.isEmpty, "Temizle siler")
    }

    test("koru: sabitlilerin kalacağı söylenir ve kalırlar") {
        for pinned in [true, false] {
            let h = History(pinned: pinned)
            h.world.prefs.pinnedOnClear = .keep
            let shown = h.clear(second)
            let alert = try require(shown.alert, "uyarı")
            expectEqual(alert.informativeText,
                        "Sabitlenen öğeler kalır, diğer tüm kayıtlar silinir. Bu işlem geri alınamaz.", "metin")
            expectEqual(alert.buttons.map(\.title), ["Temizle", "Vazgeç"], "düğmeler")
            expect(!shown.cleared && h.ids == h.all, "Vazgeç değiştirmez")
            expect(h.clear(first).cleared, "temizlendi")
            expectEqual(h.ids, pinned ? [h.pinnedText, h.pinnedImage].sorted() : [], "kalanlar")
            expectEqual(h.files, pinned ? h.pinnedFiles : [], "dosyalar")
        }
    }

    test("sil: silinecek sabitli sayısı söylenir ve onlar da gider") {
        for pinned in [true, false] {
            let h = History(pinned: pinned)
            h.world.prefs.pinnedOnClear = .delete
            let shown = h.clear(second)
            let alert = try require(shown.alert, "uyarı")
            expectEqual(alert.informativeText,
                        pinned ? "2 sabitlenmiş öğe dahil tüm kayıtlar silinir. Bu işlem geri alınamaz."
                               : "Tüm kayıtlar silinir. Bu işlem geri alınamaz.", "metin")
            expectEqual(alert.buttons.map(\.title), ["Temizle", "Vazgeç"], "düğmeler")
            expect(!shown.cleared && h.ids == h.all, "Vazgeç değiştirmez")
            expect(h.clear(first).cleared && h.ids.isEmpty && h.files.isEmpty, "hepsi gider")
        }
    }

    test("koru ve her şey sabitliyken sorulmaz, temizlenecek bir şey olmadığı söylenir") {
        let w = World()
        let id = w.text("sabit", pinned: true)
        w.prefs.pinnedOnClear = .keep
        var alerts: [NSAlert] = []
        let cleared = HistoryActions.clear(store: w.store, prefs: w.prefs, watcher: w.watcher) {
            alerts.append($0)
            return first
        }
        expect(!cleared && w.store.row(id) != nil, "dokunulmaz")
        expectEqual(alerts.map(\.messageText), ["Temizlenecek bir şey yok"], "ileti")
        expectEqual(alerts.first?.buttons.map(\.title), ["Tamam"], "tek düğme")
        w.prefs.pinnedOnClear = .ask
        _ = HistoryActions.clear(store: w.store, prefs: w.prefs, watcher: w.watcher) {
            alerts.append($0)
            return second
        }
        expectEqual(alerts.last?.buttons.count, 3, "'sor' yine sorar")
        expect(w.store.row(id) == nil, "Hepsini Sil siler")
    }

    test("İngilizce sorular, tekil ve çoğul") {
        let h = History()
        Localization.choose(.english, prefs: h.world.prefs)
        var alert = try require(h.clear(third).alert, "uyarı")
        expectEqual(alert.messageText, "Clear the history?", "başlık")
        expectEqual(alert.informativeText, "You have 2 pinned items. Delete them too? You can’t undo this.", "çoğul")
        expectEqual(alert.buttons.map(\.title), ["Keep Pinned Items", "Delete All", "Cancel"], "düğmeler")
        h.world.store.setPinned(h.pinnedImage, false)
        alert = try require(h.clear(third).alert, "uyarı")
        expectEqual(alert.informativeText, "You have 1 pinned item. Delete it too? You can’t undo this.", "tekil")
        h.world.prefs.pinnedOnClear = .delete
        alert = try require(h.clear(second).alert, "uyarı")
        expectEqual(alert.informativeText, "All items will be deleted, including 1 pinned item. You can’t undo this.", "sil")
        expectEqual(alert.buttons.map(\.title), ["Clear", "Cancel"], "düğmeler")
        h.world.prefs.pinnedOnClear = .keep
        alert = try require(h.clear(second).alert, "uyarı")
        expectEqual(alert.informativeText, "Pinned items are kept. All other items will be deleted. You can’t undo this.", "koru")
    }

    test("Esc her soruda Vazgeç düğmesidir") {
        for choice in PinnedOnClear.allCases {
            let h = History()
            h.world.prefs.pinnedOnClear = choice
            var alert: NSAlert?
            let cleared = HistoryActions.clear(store: h.world.store, prefs: h.world.prefs, watcher: h.world.watcher) {
                alert = $0
                return escape($0)
            }
            expect(!cleared && h.ids == h.all, "\(choice): \(alert?.buttons.map(\.title) ?? [])")
        }
    }

    test("temizlenen öğeler geri alınamaz; bekleyen silmeler de kalıcı olur") {
        for answer in [first, second] {
            let h = History()
            h.world.store.softDelete(h.text)
            h.world.store.softDelete(h.pinnedText)
            expect(h.world.store.canUndoDelete, "geri alınabilir")
            expect(!h.clear(third).cleared, "vazgeçildi")
            expect(h.world.store.canUndoDelete, "Vazgeç geri almayı korur")
            h.clear(answer)
            expect(!h.world.store.canUndoDelete && h.world.store.undoDelete() == nil, "geri alınamaz")
            expect(h.world.store.row(h.text) == nil && h.world.store.row(h.pinnedText) == nil, "gelmez")
            expect(!h.files.contains("\(h.text).rtf") && !h.files.contains("\(h.pinnedText).rtf"), "dosyaları yok")
        }
    }

    test("panodaki içerik değişmez ve temizledikten sonra yeniden kaydedilmez") {
        let w = World()
        w.copy([(textType, bytes("eski kopya"))])
        // Soru ekrandayken yapılan kopya da temizlenir.
        let count = w.pasteboard.changeCount
        let cleared = HistoryActions.clear(store: w.store, prefs: w.prefs, watcher: w.watcher) { _ in
            w.put([(textType, bytes("sorarken kopyalanan"))])
            return first
        }
        expect(cleared, "temizlendi")
        w.watcher.pollNow()
        w.watcher.drainImages()
        expectEqual(w.total, 0, "yeniden kaydedilmez")
        expectEqual(w.pasteboard.string(forType: .string), "sorarken kopyalanan", "pano aynen")
        expectEqual(w.pasteboard.changeCount, count + 2, "panoya yazılmadı")
        w.copy([(textType, bytes("sonraki"))])
        expectEqual(w.total, 1, "sonraki kopyalar kaydedilir")
    }

    test("temizlerken işlenmekte olan görsel sonradan listeye düşmez") {
        let w = World()
        w.watcher.openingWait = 0
        w.put([(pngType, makePNG(1200, 1200, seed: 3))])
        w.watcher.pollNow()
        expectEqual(w.total, 0, "henüz işleniyor")
        expect(HistoryActions.clear(store: w.store, prefs: w.prefs, watcher: w.watcher) { _ in first }, "temizlendi")
        w.watcher.drainImages()
        pump(0.1)
        expectEqual(w.total, 0, "görsel gelmez")
        expectEqual((try? fm.contentsOfDirectory(atPath: w.store.blobDir.path)) ?? [], [], "geçici dosyası da kalmaz")
        w.copy([(pngType, makePNG(20, 20, seed: 4))])
        expectEqual(w.total, 1, "sonraki görsel kaydedilir")
    }

    test("vazgeçince işlenmekte olan görsel kaybolmaz") {
        let w = World()
        w.watcher.openingWait = 0
        w.put([(pngType, makePNG(1200, 1200, seed: 5))])
        w.watcher.pollNow()
        expect(!HistoryActions.clear(store: w.store, prefs: w.prefs, watcher: w.watcher) { _ in .cancel }, "vazgeçildi")
        w.watcher.drainImages()
        expectEqual(w.total, 1, "görsel kaydedilir")
    }

    test("başlıktaki düğme: ayarlar düğmesinin solunda, aynı boyda; geçmiş boşken kapalı") {
        for language in [LanguageChoice.turkish, .english] {
            let rig = PanelRig(), p = rig.panel, w = rig.world
            Localization.choose(language, prefs: w.prefs)
            var asked = 0
            p.onClearHistory = { asked += 1 }
            rig.open()
            let name = language == .turkish ? "Geçmişi temizle…" : "Clear history…"
            expectEqual(p.clearButton.toolTip, name, "ipucu")
            expectEqual(p.clearButton.accessibilityLabel(), name, "erişilebilirlik")
            expectEqual(p.clearButton.keyEquivalent, "", "kısayolu yok")
            expect(!p.clearButton.isEnabled, "boşken kapalı")
            p.clearButton.performClick(nil)
            expectEqual(asked, 0, "kapalı düğme işlemez")
            let trash = p.clearButton.frame, gear = p.settingsButton.frame
            expectEqual(trash.size, gear.size, "aynı boy")
            expect(trash.maxX <= gear.minX && gear.minX - trash.maxX <= 8, "solunda: \(trash) \(gear)")
            expect(p.search.frame.maxX <= trash.minX && p.search.frame.width > 300, "arama: \(p.search.frame)")
            expectEqual(trash.midY, gear.midY, "aynı hizada")
            w.text("a")
            p.refreshIfVisible()
            expect(p.clearButton.isEnabled, "öğe gelince açılır")
            p.clearButton.performClick(nil)
            expect(asked == 1 && !p.isVisible, "panel kapanır ve sorulur")
        }
    }

    test("başka yerden temizlenince açık panel hemen güncellenir; silme iletisi ve geri alma kalkar") {
        let rig = PanelRig(), p = rig.panel, w = rig.world
        p.statusDuration = 60
        w.text("sabit", age: 30, pinned: true)
        w.text("bir", age: 20)
        w.text("iki", age: 10)
        w.link("https://x.example.com", age: 40)
        rig.open()
        rig.delete()
        expect(!p.undoButton.isHidden && p.infoText.hasPrefix("Silindi"), "silme iletisi")
        HistoryActions.clear(store: w.store, prefs: w.prefs, watcher: w.watcher) { _ in first }
        expectEqual(p.rows.map(\.preview), ["sabit"], "liste")
        expectEqual(p.tabButtons.map(\.count), [1, 0, 0], "sayılar")
        expect(p.undoButton.isHidden && !p.infoText.hasPrefix("Silindi"), p.infoText)
        rig.command("z", kVK_ANSI_Z)
        expectEqual(p.rows.count, 1, "⌘Z temizleneni getirmez")
        HistoryActions.clear(store: w.store, prefs: w.prefs, watcher: w.watcher) { _ in second }
        expect(p.rows.isEmpty && !p.clearButton.isEnabled, "boş ve düğme kapalı")
    }

    test("Ayarlar › Genel varsayılan pencerede kaydırmadan sığar (iki dil)") {
        for language in [LanguageChoice.turkish, .english] {
            let w = World(), desk = Desk()
            desk.trusted = false
            defer { withExtendedLifetime(desk) {} }
            Localization.choose(language, prefs: w.prefs)
            let settings = Settings(store: w.store, watcher: w.watcher, prefs: w.prefs, shortcuts: w.shortcuts,
                                    paster: desk.paster(w))
            settings.loginState = { .mixed }
            let window = settings.prepare(tab: .general)
            window.toolbar?.validateVisibleItems()
            window.layoutIfNeeded()
            pump(0.1)
            let scroll = try require((window.contentView as? NSTabView)?.selectedTabViewItem?.view as? NSScrollView,
                                     "kaydırma alanı")
            let document = try require(scroll.documentView, "bölme")
            expect(document.frame.height <= scroll.contentSize.height + 0.5,
                   "\(language): \(document.frame.height) > \(scroll.contentSize.height)")
            window.close()
        }
    }

    test("menüdeki öğe ve Ayarlar aynı soruyu sorar; Ayarlar'daki seçim kaydedilir") {
        var alerts: [NSAlert] = []
        var answer = third
        let original = Alerts.present
        Kit.teardown.append { Alerts.present = original }
        Alerts.present = {
            alerts.append($0)
            return answer
        }
        let delegate = AppDelegate()
        Kit.teardown.append { delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        let store = try require(Mirror(reflecting: delegate).children.first { $0.label == "store" }?.value as? Store,
                                "depo")
        let id = store.add(kind: .text, text: "menü", preview: "menü", fold: "menu", hash: "menu-temizle", app: nil)!
        store.setPinned(id, true)
        delegate.menuNeedsUpdate(NSMenu())
        let menu = try require(Mirror(reflecting: delegate).children.first { $0.label == "menu" }?.value as? NSMenu,
                               "menü")
        let index = try require(menu.items.firstIndex { $0.title == "Geçmişi Temizle…" }, "öğe")
        menu.performActionForItem(at: index)
        expectEqual(alerts.last?.buttons.map(\.title), ["Sabitlenenleri Koru", "Hepsini Sil", "Vazgeç"], "menü")
        expect(store.row(id) != nil, "vazgeçildi")
        answer = second
        menu.performActionForItem(at: index)
        expect(store.row(id) == nil, "Hepsini Sil")

        let w = World(), desk = Desk()
        defer { withExtendedLifetime(desk) {} }
        let kept = w.text("sabit", age: 20, pinned: true)
        let loose = w.text("diğer")
        let settings = Settings(store: w.store, watcher: w.watcher, prefs: w.prefs, shortcuts: w.shortcuts,
                                paster: desk.paster(w))
        settings.loginState = { .off }
        let window = settings.prepare(tab: .general)
        Kit.teardown.append { window.close() }
        let pane = try require((window.contentView as? NSTabView)?.selectedTabViewItem?.view, "bölme")
        let popup = try require(allViews(pane).compactMap { $0 as? NSPopUpButton }
            .first { $0.itemTitles == ["Her seferinde sor", "Koru", "Sil"] }, "açılır menü")
        expectEqual(popup.indexOfSelectedItem, 0, "varsayılan")
        expectEqual(popup.accessibilityLabel(), "Temizlerken sabitlenenler", "adı")
        popup.selectItem(at: 1)
        popup.sendAction(popup.action, to: popup.target)
        expectEqual(w.prefs.pinnedOnClear, .keep, "kaydedildi")
        let button = try require(allViews(pane).compactMap { $0 as? NSButton }
            .first { $0.title == "Geçmişi temizle…" }, "düğme")
        answer = first
        button.performClick(nil)
        expectEqual(alerts.last?.buttons.map(\.title), ["Temizle", "Vazgeç"], "Ayarlar")
        expect(w.store.row(kept) != nil && w.store.row(loose) == nil, "seçime göre")
        expect(!strings(in: pane).contains("Sabitlenen öğeler korunur."), "eski not kalkar")
    }
}
