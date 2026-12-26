import AppKit
import Carbon

/// Uygulamadaki bağlantılarla aynı: izleyici → panel → yapıştırıcı (gönderim sahte).
@MainActor
private func wired() -> (PanelRig, Desk, Paster) {
    let rig = PanelRig(), desk = Desk()
    let paster = desk.paster(rig.world)
    let panel = rig.panel
    paster.closePanel = {
        desk.closes += 1
        panel.closeImmediately()
    }
    paster.isPanelKey = { panel.isVisible } // gönderimden önce panel gitmiş olmalı
    panel.onWillShow = {
        rig.world.watcher.pollNow()
        paster.rememberFrontApp()
    }
    panel.onActivate = { row, plain, paste in paster.activate(row, plain: plain, paste: paste) }
    rig.world.watcher.onChange = { panel.refreshIfVisible() }
    return (rig, desk, paster)
}

@MainActor
func chainTests() {
    suite("Zincir")

    test("kopyala → panel → ↩ → biçimli metin panoda ve tek ⌘V") {
        let (rig, desk, _) = wired(), w = rig.world
        w.text("sabit imza", age: 900, pinned: true)
        w.put([(textType, bytes("Merhaba Şule")), (htmlType, bytes("<i>Merhaba</i>")), (rtfType, bytes("{\\rtf1 m}"))])
        rig.open() // henüz yoklanmadı: panel açılışı kaydetmeli
        expectEqual(rig.panel.rows.count, 2, "az önce kopyalanan listede")
        w.pasteboard.clearContents() // başka bir şey yokmuş gibi boşalt
        w.watcher.skipCurrent()
        var panelVisibleAtSend = true
        desk.onSend = { panelVisibleAtSend = rig.panel.isVisible }
        rig.enter()
        expect(waitUntil { desk.sends == 1 }, "⌘V gönderilmedi")
        pump(0.3)
        expectEqual(desk.sends, 1, "tek gönderim")
        expect(!panelVisibleAtSend && rig.panel.rows.isEmpty, "panel kapalı ve boşaltılmış")
        expectEqual(w.pasteboard.string(forType: .string), "Merhaba Şule", "metin")
        expectEqual(w.pasteboard.data(forType: .html), bytes("<i>Merhaba</i>"), "HTML")
        expectEqual(w.pasteboard.data(forType: .rtf), bytes("{\\rtf1 m}"), "RTF")
    }

    test("tarayıcıdan görsel kopyala → Görseller sekmesi → ↩ → aynı PNG panoda") {
        let (rig, desk, _) = wired(), w = rig.world
        w.text("önce metin", age: 100)
        let png = makePNG(64, 48, seed: 9)
        w.put([(pngType, png), (textType, bytes("https://ornek.com/resim.png")),
               (urlType, bytes("https://ornek.com/resim.png"))])
        rig.open()
        expectEqual(rig.panel.tab, 1, "görsel sekmesi")
        w.pasteboard.clearContents()
        w.watcher.skipCurrent()
        rig.enter()
        expect(waitUntil { desk.sends == 1 }, "⌘V gönderilmedi")
        expectEqual(w.pasteboard.data(forType: .png), png, "aynı görsel")
    }

    test("yapıştırılan eski öğe, panel yeniden açılınca seçili gelir") {
        let (rig, desk, _) = wired(), w = rig.world
        w.text("sabit", age: 900, pinned: true)
        let old = w.text("eski", age: 100)
        w.text("yeni", age: 10)
        rig.open()
        rig.down()
        expectEqual(rig.selectedID, old, "eski seçili")
        rig.enter()
        expect(waitUntil { desk.sends == 1 }, "⌘V")
        rig.open()
        expectEqual(rig.selectedID, old, "son kullanılan seçili")
    }

    test("panel açıkken kopyalanan öğe zamanlayıcıyla listeye gelir") {
        let (rig, _, _) = wired(), w = rig.world
        w.text("ilk")
        rig.open()
        w.watcher.start()
        w.put([(textType, bytes("sonradan"))])
        expect(waitUntil(3) { rig.panel.rows.count == 2 }, "liste yenilenmeli")
    }

    test("menüde 'Son 10' az önce kopyalanan görseli 'Görsel G×Y' adıyla gösterir") {
        // Uygulama temsilcisi CLIPANDA_* ortamını kullanır; global kısayol testlerde kapalıdır.
        let board = Env.pasteboard
        guard board.name != .general, Shortcuts.shared.combo(.globalShow).isEmpty,
              Env.dataDirectoryOverride != nil else {
            expect(false, "yalıtılmış ortam kurulmamış")
            return
        }
        board.clearContents()
        let delegate = AppDelegate()
        board.declareTypes([.png], owner: nil)
        board.setData(makePNG(123, 45), forType: .png)
        delegate.menuNeedsUpdate(NSMenu())
        let menu = try require(Mirror(reflecting: delegate).children.first { $0.label == "menu" }?.value as? NSMenu,
                               "menü bulunamadı")
        expect(menu.items.contains { $0.title == "Görsel 123×45" }, "\(menu.items.map(\.title))")
        expect(!menu.items.contains { $0.title == "Kısayol çalışmıyor…" }, "kapalı kısayol uyarı üretmez")
        delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
        board.clearContents()
    }
}
