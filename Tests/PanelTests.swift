import AppKit
import Carbon

@MainActor
private func rightClick(_ view: NSView, at local: NSPoint, window: NSWindow) -> NSMenu? {
    let event = NSEvent.mouseEvent(with: .rightMouseDown, location: view.convert(local, to: nil), modifierFlags: [],
                                   timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                   eventNumber: 0, clickCount: 1, pressure: 1)!
    return view.menu(for: event)
}

@MainActor
private func invoke(_ menu: NSMenu?, _ title: String) -> Bool {
    guard let menu, let index = menu.items.firstIndex(where: { $0.title == title }) else { return false }
    menu.performActionForItem(at: index)
    return true
}

/// Test süreci etkin uygulama olmadığından pencere anahtar olamaz; NSTableView ise tıklamayı yalnızca
/// anahtar pencerede işler. Bu anahtar, fare testi süresince paneli anahtar saydırır.
private enum FakeKeyWindow {
    nonisolated(unsafe) static var enabled = false
    static let install: Void = {
        let selector = NSSelectorFromString("isKeyWindow")
        typealias Original = @convention(c) (AnyObject, Selector) -> Bool
        let original = unsafeBitCast(class_getMethodImplementation(KeyPanel.self, selector)!, to: Original.self)
        let block: @convention(block) (AnyObject) -> Bool = { enabled || original($0, selector) }
        class_addMethod(KeyPanel.self, selector, imp_implementationWithBlock(block), "B@:")
    }()
}

@MainActor
private func click(_ view: NSView, _ local: NSPoint, in rig: PanelRig, count: Int = 1, releaseOnView: Bool) {
    func event(_ type: NSEvent.EventType) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: view.convert(local, to: nil), modifierFlags: [],
                           timestamp: ProcessInfo.processInfo.systemUptime,
                           windowNumber: rig.panel.window.windowNumber, context: nil, eventNumber: 0,
                           clickCount: count, pressure: 1)!
    }
    // Tablonun izleme döngüsü bırakma olayını kuyruktan alır.
    NSApp.postEvent(event(.leftMouseUp), atStart: false)
    view.mouseDown(with: event(.leftMouseDown))
    if releaseOnView { view.mouseUp(with: event(.leftMouseUp)) }
    pump(0.05)
}

@MainActor
func panelTests() {
    suite("Panel")

    test("testlerde panel hiçbir ekranda görünmez") {
        let rig = PanelRig()
        rig.world.text("a")
        rig.open()
        expect(rig.panel.window.screen == nil, "pencere ekran dışında olmalı")
    }

    test("kapanış animasyonunda kısayol paneli yeniden açar; içerik ancak pencere gidince boşalır") {
        let rig = PanelRig(), p = rig.panel
        rig.world.text("bir"); rig.world.text("iki")
        rig.open()
        p.toggle()
        expect(p.isClosing && p.isVisible && p.rows.count == 2, "solarken içerik durmalı")
        rig.enter()
        expect(rig.activations.isEmpty, "kapanırken ↩ yapıştırmaz")
        p.toggle()
        pump(0.4)
        expect(p.isVisible && !p.isClosing && p.window.alphaValue == 1 && p.rows.count == 2, "yeniden açık ve dolu")
        p.toggle()
        expect(waitUntil { !p.isVisible }, "kapanmalı")
        expect(p.rows.isEmpty && !p.isClosing, "kapanınca içerik boşalır")
        rig.open()
        p.hide()
        p.closeImmediately()
        expect(!p.isVisible && p.rows.isEmpty, "closeImmediately animasyonsuz kapatır")
        p.show()
        pump(0.4)
        expect(p.isVisible && p.window.alphaValue == 1, "eski kapanış bloğu yeni paneli kapatmaz")
    }

    test("görsel ızgarası kaydırılır, seçim tektir ve son öğeye ulaşılır") {
        let rig = PanelRig(), p = rig.panel
        for i in 0..<20 { rig.world.image(i, age: Double(10 + i)) }
        rig.open()
        expectEqual(p.tab, 1, "görsel sekmesi")
        expect(p.grid.enclosingScrollView === p.gridScroll, "ızgara kaydırma görünümünde olmalı")
        var single = true
        for _ in 0..<4 { rig.right(); single = single && rig.gridSelectionIsSingle }
        for _ in 0..<3 { rig.down(); single = single && rig.gridSelectionIsSingle }
        for _ in 0..<2 { rig.left(); single = single && rig.gridSelectionIsSingle }
        expect(single, "gezinirken seçim hep tek")
        expectEqual(p.selectedIndex, 4 + 9 - 2, "4 sağ, 3 aşağı (üçer), 2 sol")
        for _ in 0..<10 { rig.down() }
        for _ in 0..<5 { rig.right() }
        rig.settle()
        expectEqual(p.selectedIndex, 19, "son öğe")
        expect(rig.selectionIsVisible, "son öğe görünür alana kaydırılmalı")
        let columns = Set((0..<20).compactMap { p.grid.layoutAttributesForItem(at: IndexPath(item: $0, section: 0))?.frame.minX })
        expectEqual(columns.count, 3, "3 sütun")
        for _ in 0..<10 { rig.up() }
        rig.settle()
        expect(rig.selectionIsVisible && p.selectedIndex < 3, "yukarı dönünce yine görünür")
    }

    test("sağ tık menüsü imlecin altındaki öğeye işler; boş alanda menü yoktur") {
        let rig = PanelRig(), p = rig.panel, w = rig.world
        w.text("alfa", age: 30)
        let b = w.text("beta", age: 20), c = w.text("gama", age: 10, rtf: bytes("r"))
        rig.open()
        expectEqual(rig.selectedID, c, "en yeni seçili")
        let rect = p.table.rect(ofRow: 1)
        let menu = rightClick(p.table, at: NSPoint(x: rect.midX, y: rect.midY), window: p.window)
        expectEqual(rig.selectedID, b, "sağ tık o satırı seçer")
        p.selectIndex(0) // menü açıkken seçim değişse bile
        expect(invoke(menu, "Yapıştır"), "Yapıştır yok")
        expectEqual(rig.activations.last?.id, b, "tıklanan satır yapıştırılır")
        expect(invoke(menu, "Sil"), "Sil yok")
        expect(w.store.row(b) == nil && w.store.row(c) != nil, "tıklanan satır silinir")
        expectEqual(rig.selectedID, c, "seçili olmayan silinince seçim yerinde")
        expect(rightClick(p.table, at: NSPoint(x: 100, y: 250), window: p.window) == nil, "boş alanda menü olmamalı")
        expect(p.table.menu == nil && p.grid.menu == nil, "sabit menü yok")
        p.doubleClicked(at: -1)
        expectEqual(rig.activations.count, 1, "boş alanda çift tık yapıştırmaz")
    }

    test("ızgarada sağ tık da imlecin altındaki görsele işler") {
        let rig = PanelRig(), p = rig.panel
        for i in 0..<6 { rig.world.image(i, age: Double(10 + i)) }
        rig.open()
        let cell = try require(p.grid.layoutAttributesForItem(at: IndexPath(item: 2, section: 0))?.frame, "hücre")
        let menu = rightClick(p.grid, at: NSPoint(x: cell.midX, y: cell.midY), window: p.window)
        expect(menu != nil && p.selectedIndex == 2 && rig.gridSelectionIsSingle, "tek seçimle o hücre")
        let target = p.rows[2].id
        p.selectIndex(0)
        expect(invoke(menu, "Panoya Kopyala"), "öğe yok")
        expectEqual(rig.activations.last?.id, target, "tıklanan görsel")
        expectEqual(rig.activations.last?.paste, false, "yalnız kopyalar")
        expect(rightClick(p.grid, at: NSPoint(x: cell.maxX + 4, y: cell.midY), window: p.window) == nil,
               "hücre arasında menü yok")
    }

    test("tek tık seçer, çift tık yapıştırır; tıklayınca odak aramada kalır") {
        _ = FakeKeyWindow.install
        FakeKeyWindow.enabled = true
        Kit.teardown.append { FakeKeyWindow.enabled = false }
        let rig = PanelRig(), p = rig.panel
        for i in 0..<5 { rig.world.text("t\(i)", age: Double(10 + i)) }
        for i in 0..<9 { rig.world.image(i, age: Double(500 + i)) }
        rig.open()
        let row = p.table.rect(ofRow: 2)
        click(p.table, NSPoint(x: row.midX, y: row.midY), in: rig, releaseOnView: false)
        expectEqual(p.selectedIndex, 2, "tıklanan satır seçili")
        expect(rig.activations.isEmpty, "tek tık yapıştırmaz")
        expect(p.window.firstResponder === p.search.currentEditor(), "odak aramada")
        click(p.table, NSPoint(x: row.midX, y: row.midY), in: rig, count: 2, releaseOnView: false)
        expectEqual(rig.activations.map(\.id), [p.rows[2].id], "çift tık yapıştırır")
        p.selectTab(1)
        rig.settle()
        let item = try require(p.grid.item(at: 4)?.view, "hücre")
        click(item, NSPoint(x: item.bounds.midX, y: item.bounds.midY), in: rig, releaseOnView: true)
        expect(p.selectedIndex == 4 && rig.gridSelectionIsSingle, "ızgarada tek seçim: \(p.selectedIndex)")
        expectEqual(p.previewedImageID, p.rows[4].id, "önizleme tıklanan görselde")
        expect(p.window.firstResponder === p.search.currentEditor(), "ızgarada da odak aramada")
        click(item, NSPoint(x: item.bounds.midX, y: item.bounds.midY), in: rig, count: 2, releaseOnView: true)
        expectEqual(rig.activations.last?.id, p.rows[4].id, "ızgarada çift tık")
    }

    test("yazılan harf aramaya gider; Esc önce aramayı temizler, sonra kapatır") {
        let rig = PanelRig(), p = rig.panel
        rig.world.text("abc"); rig.world.text("xyz")
        rig.open()
        rig.type("a", kVK_ANSI_A)
        expectEqual(p.search.stringValue, "a", "arama")
        expect(waitUntil { p.rows.count == 1 }, "süzülmeli")
        rig.esc()
        expect(p.search.stringValue.isEmpty && p.isVisible && p.rows.count == 2, "temizlendi, açık")
        rig.esc()
        expect(waitUntil { !p.isVisible }, "kapandı")
    }

    test("⌘1–9 ve ⇧⌘1–9 tuş koduna göre çalışır (Türkçe Q/F ve ABD düzeni, Caps Lock, sayısal takım)") {
        let rig = PanelRig(), p = rig.panel
        for i in 0..<12 { rig.world.text("m\(i)", age: Double(10 + i)) }
        rig.open()
        rig.command("3", kVK_ANSI_3)
        expectEqual(rig.activations.last?.id, p.rows[2].id, "⌘3")
        expect(rig.activations.last?.plain == false && rig.activations.last?.paste == true, "biçimli yapıştır")
        for character in ["'", "@", "\""] { // farklı düzenlerde ⇧2
            rig.command(character, kVK_ANSI_2, .shift)
            expect(rig.activations.last?.id == p.rows[1].id && rig.activations.last?.plain == true, "⇧⌘2 \(character)")
        }
        rig.command("4", kVK_ANSI_4, .capsLock)
        expectEqual(rig.activations.last?.id, p.rows[3].id, "Caps Lock ile ⌘4")
        rig.command("1", kVK_ANSI_Keypad1, .numericPad)
        expectEqual(rig.activations.last?.id, p.rows[0].id, "sayısal takım")
        rig.command("9", kVK_ANSI_9)
        expectEqual(rig.activations.last?.id, p.rows[8].id, "⌘9")
        let count = rig.activations.count
        let event = keyDown(kVK_ANSI_5, "5", .command, window: p.window.windowNumber)
        expect(p.window.performKeyEquivalent(with: event) && rig.activations.count == count + 1, "tuş eşdeğeri yolu bir kez")
    }

    test("metin sekmesinde ←→ imleci, görsel sekmesinde seçimi oynatır; ⌥/⇧/⌘ oklar aramada doğal kalır") {
        let rig = PanelRig(), p = rig.panel
        for i in 0..<4 { rig.world.text("metin \(i)", age: Double(10 + i)) }
        for i in 0..<6 { rig.world.image(i, age: Double(100 + i)) }
        rig.open()
        rig.search("metin")
        p.selectIndex(2)
        let editor = try require(p.search.currentEditor(), "arama odakta")
        editor.selectedRange = NSRange(location: 5, length: 0)
        rig.left()
        expect(editor.selectedRange.location == 4 && p.selectedIndex == 2, "← imleci oynatır")
        rig.right()
        expect(editor.selectedRange.location == 5 && p.selectedIndex == 2, "→ imleci oynatır")
        rig.left([.shift])
        expectEqual(editor.selectedRange.length, 1, "⇧← metin seçer")
        rig.down([.command])
        expectEqual(p.selectedIndex, 2, "⌘↓ listeyi oynatmaz")
        rig.esc()

        rig.tab()
        rig.settle()
        expectEqual(p.tab, 1, "⇥ sonraki sekme")
        rig.search("gorsel")
        let start = p.selectedIndex
        rig.right([.capsLock])
        expectEqual(p.selectedIndex, start + 1, "arama doluyken de → ızgarada")
        rig.left([.capsLock])
        expectEqual(p.selectedIndex, start, "← ızgarada")
        expect(p.window.firstResponder === p.search.currentEditor(), "odak aramada")
        let field = try require(p.search.currentEditor(), "arama")
        field.selectedRange = NSRange(location: 6, length: 0)
        rig.left([.option])
        expect(field.selectedRange.location == 0 && p.selectedIndex == start, "⌥← imleç")
    }

    test("⇧⇥ bir sekme geri, ⌃1–3 sekme seçer") {
        let rig = PanelRig(), p = rig.panel
        rig.world.text("a")
        rig.open()
        rig.tab([.shift])
        expectEqual(p.tab, 2, "baştan sona dolanır")
        rig.tab([.shift])
        expectEqual(p.tab, 1, "bir geri")
        rig.tab()
        expectEqual(p.tab, 2, "⇥ ileri")
        for (digit, code) in [(1, kVK_ANSI_1), (2, kVK_ANSI_2), (3, kVK_ANSI_3)] {
            rig.key(code, "\(digit)", [.control, .capsLock])
            expectEqual(p.tab, digit - 1, "⌃\(digit)")
        }
    }

    test("önizlemede seçili yazı ⌘C ile kopyalanır; odak başka yerdeyken yazılan aramaya gider") {
        let rig = PanelRig(), p = rig.panel
        rig.world.text("önizleme metni")
        rig.open()
        p.window.makeFirstResponder(p.previewText)
        p.previewText.setSelectedRange(NSRange(location: 0, length: 4))
        rig.command("c", kVK_ANSI_C)
        expectEqual(rig.edits, ["copy:"], "seçim kopyalanır")
        expect(rig.activations.isEmpty, "öğe kopyalanmaz, panel açık")
        rig.type("m", kVK_ANSI_M)
        rig.type("e", kVK_ANSI_E)
        expectEqual(p.search.stringValue, "me", "harfler aramaya eklenir")
        expect(p.window.firstResponder === p.search.currentEditor(), "odak aramada")
    }

    test("⌘C seçim yokken öğeyi kopyalar, ↩ yapıştırır, ⇧↩ düz yapıştırır, ⌘V aramaya gider") {
        let rig = PanelRig(), p = rig.panel
        rig.world.text("a")
        rig.open()
        rig.command("c", kVK_ANSI_C)
        expect(rig.activations.last?.paste == false, "⌘C yalnız kopyalar")
        rig.enter()
        expect(rig.activations.last?.paste == true && rig.activations.last?.plain == false, "↩")
        rig.enter(.shift)
        expect(rig.activations.last?.plain == true, "⇧↩")
        rig.command("v", kVK_ANSI_V)
        rig.command("a", kVK_ANSI_A)
        expectEqual(rig.edits, ["paste:", "selectAll:"], "düzenleme komutları alana iletilir")
        expectEqual(p.isVisible, true, "açık")
    }

    test("silinince sıradaki seçilir, ⌘Z geri getirir; kapanınca silme kalıcı olur") {
        let rig = PanelRig(), p = rig.panel, w = rig.world
        let a = w.text("a", age: 40), b = w.text("b", age: 30), c = w.text("c", age: 20)
        rig.open()
        p.selectIndex(1) // [c, b, a]
        expectEqual(rig.selectedID, b, "b seçili")
        rig.delete()
        expect(w.store.row(b) == nil, "silindi")
        expectEqual(rig.selectedID, a, "sıradaki seçili")
        expectEqual(p.infoText, "Silindi · ⌘Z ile geri alın", "bilgi satırı")
        expectEqual(p.tabButtons[0].count, 2, "rozet")
        rig.command("z", kVK_ANSI_Z)
        expectEqual(rig.selectedID, b, "geri geldi ve seçildi")
        expectEqual(p.tabButtons[0].count, 3, "rozet")
        rig.delete(); rig.delete()
        rig.command("Z", kVK_ANSI_Z, .capsLock)
        rig.command("z", kVK_ANSI_Z)
        expectEqual(p.rows.count, 3, "iki silme, iki ⌘Z")
        p.selectIndex(2)
        rig.delete()
        expect(rig.selectedID == b, "sondaki silinince bir önceki")
        p.closeImmediately()
        expect(w.store.row(a) == nil && !w.store.canUndoDelete, "kapanınca kalıcı")
        expect(w.store.row(c) != nil, "diğeri durur")
    }

    test("silme yokken ⌘Z aramadaki yazıyı geri alır") {
        let rig = PanelRig(), p = rig.panel
        rig.world.text("qw metni")
        rig.open()
        rig.type("q", kVK_ANSI_Q)
        rig.type("w", kVK_ANSI_W)
        pump(0.15)
        expectEqual(p.search.stringValue, "qw", "yazıldı")
        rig.command("z", kVK_ANSI_Z)
        pump(0.15)
        expect(p.search.stringValue != "qw", "yazı geri alınmalı: '\(p.search.stringValue)'")
        expectEqual(rig.world.total, 1, "kayıtlar aynı")
    }

    test("sabitli öğe tek basışta silinmez: ikinci basış onaylar, panel kapanmaz") {
        let rig = PanelRig(), p = rig.panel, w = rig.world
        let pinned = w.text("sabit", age: 50, pinned: true)
        w.text("diğer", age: 10)
        p.statusDuration = 0.5
        rig.open()
        p.selectIndex(0)
        rig.delete()
        expect(w.store.row(pinned) != nil && p.pendingDeleteID == pinned, "ilk basış onay ister")
        expect(p.infoText.contains("yeniden basın") && p.isVisible, "açıklama ve panel açık: \(p.infoText)")
        rig.delete(repeated: true)
        expect(w.store.row(pinned) != nil, "basılı tutma onay sayılmaz")
        rig.esc()
        expect(p.pendingDeleteID == nil && p.isVisible, "Esc vazgeçer, panel açık")
        rig.delete(); rig.down(); rig.up()
        expect(p.pendingDeleteID == nil, "seçim değişince onay düşer")
        rig.delete()
        pump(0.7)
        expect(p.pendingDeleteID == nil && !p.infoText.contains("yeniden basın"), "süre dolar")
        rig.delete()
        expect(w.store.row(pinned) != nil, "süre sonrası tek basış silmez")
        rig.delete()
        expect(w.store.row(pinned) == nil && p.isVisible, "ikinci basış siler")
        rig.command("z", kVK_ANSI_Z)
        expectEqual(w.store.row(pinned)?.pinned, true, "geri gelen yine sabit")
        _ = invoke(p.contextMenu(forItemAt: 0), "Sil")
        expect(w.store.row(pinned) != nil, "menüde de ilk Sil onay ister")
        expect(invoke(p.contextMenu(forItemAt: 0), "Silmeyi Onayla"), "menüde onay öğesi")
        expect(w.store.row(pinned) == nil, "onaylayınca silinir")
    }

    test("sabitle/sil/yeni kayıt sonrası sayılar, boş durum ve seçim doğru") {
        let rig = PanelRig(), p = rig.panel, w = rig.world
        let a = w.text("a", age: 40), b = w.text("b", age: 30)
        w.link("https://x.example.com", age: 100)
        rig.open()
        p.selectIndex(1)
        rig.command("p", kVK_ANSI_P, .capsLock)
        expect(p.selectedIndex == 0 && rig.selectedID == a, "sabitlenen üste çıkar, seçim izler")
        let c = w.text("c yeni", age: 0)
        p.refreshIfVisible()
        expectEqual(p.rows.map(\.id), [a, c, b], "sıra")
        expectEqual(rig.selectedID, a, "yenilemede seçim aynı öğede")
        expect(p.tabButtons.map(\.count) == [3, 0, 1], "rozetler: \(p.tabButtons.map(\.count))")
        p.togglePinnedFilter()
        expectEqual(p.rows.map(\.id), [a], "yalnız sabitlenenler")
        rig.command("p", kVK_ANSI_P)
        expect(p.rows.isEmpty && !p.empty.isHidden && p.previewBox.isHidden, "boş durum")
        expectEqual(p.empty.message.stringValue, "Sabitlenmiş öğe yok", "metin")
        p.togglePinnedFilter()
        expect(p.rows.count == 3 && p.empty.isHidden && !p.previewBox.isHidden, "süzgeç kalkınca geri")
        rig.delete(); rig.delete(); rig.delete()
        expectEqual(p.empty.message.stringValue, "Henüz metin kopyalamadınız", "hepsi silinince")
        expectEqual(p.tabButtons[0].count, 0, "rozet sıfır")
        rig.search("yok böyle")
        expectEqual(p.empty.message.stringValue, "Aramayla eşleşen yok", "arama sonuçsuz")
    }

    test("sabitli satırda ve hücrede iğne görünür") {
        let rig = PanelRig(), p = rig.panel, w = rig.world
        let text = w.text("sabit", age: 20, pinned: true)
        w.text("normal", age: 10)
        let picture = w.image(1, age: 100, pinned: true)
        w.image(2, age: 90)
        rig.open()
        let rows = try (0..<2).map { try require(p.table.view(atColumn: 0, row: $0, makeIfNecessary: true) as? RowView, "satır") }
        expectEqual(p.rows[0].id, text, "sabitli üstte")
        expect(!rows[0].pin.isHidden && rows[1].pin.isHidden, "iğne yalnız sabitli satırda")
        p.selectTab(1)
        rig.settle()
        let cells = p.grid.visibleItems().compactMap { $0 as? ImageCell }
        expectEqual(cells.filter { $0.tile.pinned }.map(\.rowID), [picture], "iğne yalnız sabitli hücrede")
    }

    test("görseller ana iş parçacığı dışında çözülür ve eski görsel hiç gösterilmez") {
        let rig = PanelRig(), p = rig.panel, w = rig.world
        var ids: [Int64] = []
        for (i, size) in [(80, 40), (40, 60), (50, 50)].enumerated() {
            ids.append(w.image(i, age: Double(10 + i), width: size.0, height: size.1))
        }
        let slow = "\(ids[0]).png"
        let log = DecodeLog()
        p.loader.decode = { url, maximum in
            log.record(main: Thread.isMainThread)
            if url.lastPathComponent == slow && maximum > 400 { Thread.sleep(forTimeInterval: 0.4) }
            return ImageLoader.downscaled(url, maximum)
        }
        p.show() // ilk (yavaş) görsel isteniyor
        pump(0.05)
        rig.right()
        expect(p.previewImage.image == nil, "seçim değişince eski görsel hemen kalkar")
        rig.settle()
        pump(0.5)
        expectEqual(p.previewedImageID, ids[1], "son seçilen")
        expectEqual(p.previewImage.image?.size, NSSize(width: 20, height: 30), "yavaş gelen eski görsel basılmaz")
        expect(log.total > 0 && log.onMain == 0, "çözme ana iş parçacığında olmamalı: \(log.onMain)/\(log.total)")
        p.selectIndex(0)
        p.closeImmediately()
        pump(0.6)
        expect(p.previewImage.image == nil && p.loader.pending == 0, "kapanınca istekler iptal")
    }

    test("arama ~80 ms gecikmeli uygulanır; ↩ ve ⌘1 bekleyen aramayı önce uygular") {
        let rig = PanelRig(), p = rig.panel, w = rig.world
        w.text("elma", age: 5); w.text("armut", age: 4); w.text("elmas", age: 6)
        rig.open()
        let changed = Notification(name: NSControl.textDidChangeNotification)
        p.search.stringValue = "elma"
        p.controlTextDidChange(changed)
        expect(p.rows.count == 3 && p.hasPendingSearch, "hemen uygulanmaz")
        expect(waitUntil(1) { p.rows.count == 2 }, "sonra uygulanır")
        p.search.stringValue = "armut"
        p.controlTextDidChange(changed)
        rig.enter()
        expectEqual(rig.activations.last.flatMap { w.store.text($0.id) }, "armut", "↩")
        p.clearSearch()
        p.search.stringValue = "elmas"
        rig.command("1", kVK_ANSI_1)
        expectEqual(rig.activations.last.flatMap { w.store.text($0.id) }, "elmas", "⌘1")
    }

    test("izin eksikken uyarı ve 'İzin ver…' görünür; boş geçmiş güncel kısayolu anar") {
        let rig = PanelRig(), p = rig.panel
        var needed = true
        var requested = 0
        p.needsAccessibility = { needed }
        p.onRequestAccessibility = { requested += 1 }
        rig.open()
        expect(!p.banner.isHidden && p.banner.button.title == "İzin ver…", "uyarı")
        expectEqual(p.banner.label.stringValue, "Otomatik yapıştırma için Erişilebilirlik izni gerekli", "metin")
        expect(p.empty.detail.stringValue.contains(rig.world.shortcuts.combo(.globalShow).display),
               "kısayol anılmalı: \(p.empty.detail.stringValue)")
        _ = rig.world.shortcuts.set(KeyCombo(kVK_ANSI_J, [.command, .option]), for: .globalShow)
        expect(p.empty.detail.stringValue.contains(rig.world.shortcuts.combo(.globalShow).display), "güncellenmeli")
        p.banner.button.performClick(nil)
        expect(requested == 1 && !p.isVisible, "panel kapanıp izin istenir")
        needed = false
        rig.open()
        expect(p.banner.isHidden, "izin varken uyarı yok")
    }

    test("panel boyutu içerikle değişmez; uzun metin, uzun link ve büyük rozetler taşmaz") {
        let rig = PanelRig(), p = rig.panel, w = rig.world
        w.store.limit = 5000
        w.text(String(repeating: "x", count: 5000), age: 1)
        for i in 0..<1500 { w.text("öğe \(i)", age: Double(100 + i)) }
        w.link("https://" + String(repeating: "a", count: 200) + ".example.com/" + String(repeating: "b", count: 500))
        w.image(3, age: 500, width: 2400, height: 300)
        for dark in [false, true] {
            p.window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            rig.open()
            for tab in [0, 1, 2] {
                p.selectTab(tab)
                rig.settle()
                expectEqual(p.window.frame.size, HistoryPanel.size, "pencere, sekme \(tab)")
                expectEqual(p.effect.frame.size, HistoryPanel.size, "içerik, sekme \(tab)")
                expect(p.footer.lines().count == 1 && p.footer.frame.height == 26 && p.footer.frame.minY >= 0,
                       "alt bilgi kırpılmamalı: \(p.footer.frame)")
                rig.shot("boyut-\(tab)-\(dark ? "koyu" : "acik")")
            }
            expect(p.tabButtons.allSatisfy { $0.frame.maxX < p.pinButton.frame.minX }, "rozetler iğneye binmemeli")
            p.closeImmediately()
        }
    }

    test("satır, hücre ve simge düğmelerin erişilebilirlik metni var") {
        let rig = PanelRig(), p = rig.panel
        rig.world.text("etiketli", pinned: true)
        rig.world.image(1, age: 100)
        rig.open()
        let row = try require(p.table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? RowView, "satır")
        let label = row.accessibilityLabel() ?? ""
        expect(row.isAccessibilityElement() && label.contains("etiketli") && label.contains("sabitlenmiş"), label)
        p.selectTab(1)
        rig.settle()
        let tile = try require((p.grid.visibleItems().first as? ImageCell)?.tile, "hücre")
        expect(tile.isAccessibilityElement() && tile.accessibilityLabel()?.hasPrefix("Görsel 60×40") == true, "hücre")
        expectEqual(p.settingsButton.toolTip, "Ayarlar", "dişli")
        expectEqual(p.pinButton.toolTip, "Yalnızca sabitlenenler", "iğne ipucu")
        expectEqual(p.pinButton.accessibilityLabel(), "Yalnızca sabitlenenler", "iğne etiketi")
    }

    test("panel farenin ekranında, tam ekran uygulamaların üstünde ve görünür alan içinde açılır") {
        let size = HistoryPanel.size
        for frame in [NSRect(x: 0, y: 0, width: 1440, height: 875), NSRect(x: -1920, y: 200, width: 1920, height: 1055),
                      NSRect(x: 1440, y: -300, width: 1280, height: 695)] {
            for mouse in [NSPoint(x: frame.minX, y: frame.minY), NSPoint(x: frame.maxX - 1, y: frame.maxY - 1),
                          NSPoint(x: frame.midX, y: frame.midY), NSPoint(x: frame.maxX, y: frame.minY)] {
                for centered in [false, true] {
                    let origin = HistoryPanel.origin(size: size, screen: PanelScreen(mouse: mouse, visibleFrame: frame),
                                                     centered: centered)
                    expect(frame.contains(NSRect(origin: origin, size: size)), "taşma: \(origin) \(frame)")
                }
            }
        }
        let rig = PanelRig(), p = rig.panel
        rig.open()
        expect(p.window.collectionBehavior.contains(.fullScreenAuxiliary) && p.window.level == .popUpMenu, "tam ekran")
        expectEqual(p.window.frame.origin, HistoryPanel.origin(size: size, screen: p.screenProvider(), centered: false),
                    "verilen ekrana yerleşir")
    }

    test("⌘W (Kapat) paneli kapatır") {
        let rig = PanelRig(), p = rig.panel
        rig.open()
        let close = NSMenuItem(title: "Kapat", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        expect(p.window.validateMenuItem(close), "menü öğesi etkin olmalı")
        p.window.performClose(nil)
        expect(waitUntil { !p.isVisible }, "kapanmalı")
    }
}

private final class DecodeLog: @unchecked Sendable {
    private let lock = NSLock()
    private var counts = (total: 0, main: 0)
    func record(main: Bool) {
        lock.lock(); defer { lock.unlock() }
        counts.total += 1
        if main { counts.main += 1 }
    }
    var total: Int { lock.lock(); defer { lock.unlock() }; return counts.total }
    var onMain: Int { lock.lock(); defer { lock.unlock() }; return counts.main }
}
