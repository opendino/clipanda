import AppKit
import Carbon
import SQLite3

// Arayüz dili: seçim, kalıcılık, anında uygulama, İngilizce ekranlar ve kaynak denetimi.

private let root = ProcessInfo.processInfo.environment["CLIPANDA_ROOT"]!
private let fm = FileManager.default

/// Bir ekran ya da durum.
enum Scene {
    case view(NSView)
    case menu(NSMenu)
    case alert(NSAlert)
    case text(String)
}

private final class NoHotKey: HotKeyRegistration {
    func unregister() {}
}

/// Ekrandaki yazılar: görünür alanlar, ipuçları ve erişilebilirlik metinleri.
@MainActor
func strings(in view: NSView) -> [String] {
    if view.isHidden { return [] }
    var out: [String?] = [view.toolTip, view.accessibilityLabel(), view.accessibilityValue() as? String]
    switch view {
    case let popup as NSPopUpButton:
        out += popup.itemTitles
    case let button as NSButton:
        if button.imagePosition != .imageOnly { out.append(button.title) }
    case let field as NSTextField:
        out += [field.stringValue, field.placeholderString, field.placeholderAttributedString?.string]
    case let image as NSImageView:
        out.append(image.image?.accessibilityDescription)
    case let pill as PillButton:
        out.append(pill.title)
    case let bar as KeycapBar:
        out += bar.chips.flatMap { [$0.key, $0.label] }
    case let keycap as KeycapView:
        out.append(keycap.text)
    case let tile as ImageTileView:
        out.append(tile.caption)
    default:
        break
    }
    var texts = out.compactMap { $0 }.filter { !$0.isEmpty }
    // Metin görünümünün içeriği kullanıcınındır.
    if !(view is NSTextView) { for child in view.subviews { texts += strings(in: child) } }
    return texts
}

@MainActor
func strings(in menu: NSMenu) -> [String] {
    menu.items.filter { !$0.isSeparatorItem }.flatMap { [$0.title] + ($0.submenu.map(strings(in:)) ?? []) }
}

@MainActor
func strings(in scene: Scene) -> [String] {
    switch scene {
    case .view(let view): return strings(in: view)
    case .menu(let menu): return strings(in: menu)
    case .alert(let alert): return [alert.messageText, alert.informativeText] + alert.buttons.map(\.title)
    case .text(let text): return [text]
    }
}

/// Uyarılar pencere açmadan yakalanır.
@MainActor
func captureAlerts(answer: NSApplication.ModalResponse = .alertSecondButtonReturn,
                   _ seen: @escaping (NSAlert) -> Void) {
    let original = Alerts.present
    Kit.teardown.append { Alerts.present = original }
    Alerts.present = { alert in
        seen(alert)
        return answer
    }
}

private let longKeys = [kVK_F12, kVK_F11, kVK_F10, kVK_F9, kVK_F8, kVK_F7, kVK_F6]

@MainActor
private func useLongShortcuts(_ shortcuts: Shortcuts) {
    for (index, action) in ShortcutAction.allCases.filter({ !$0.isGlobal }).enumerated() {
        _ = shortcuts.set(KeyCombo(longKeys[index], [.option, .control, .shift, .command]), for: action)
    }
}

@MainActor
@discardableResult
private func previewImage(_ w: World, _ seed: Int, age: Double, width: Int = 60, height: Int = 40) -> Int64 {
    let png = makePNG(width, height, seed: seed)
    return w.store.add(kind: .image, text: nil, preview: "\(width)×\(height)", fold: "gorsel",
                       hash: Store.hash(png), app: "Preview", appID: "com.apple.Preview", png: png,
                       at: Date().addingTimeInterval(-age))!
}

/// Dile bağlı olmayan deneme içeriği.
@MainActor
private func fill(_ w: World) -> (rich: Int64, pinned: Int64, broken: Int64) {
    let pinned = w.text("alpha pinned", age: 500, pinned: true, source: ("Safari", "com.apple.Safari"))
    w.text("   \n  ", age: 400, source: ("Safari", "com.apple.Safari"))
    _ = w.store.add(kind: .files, text: "/tmp/a.txt\n/tmp/b.txt", preview: "a.txt, b.txt", fold: "a b",
                    hash: "files", app: "Safari", at: Date().addingTimeInterval(-300))
    let rich = w.text("beta rich", age: 2, rtf: bytes("{\\rtf1 beta}"), source: ("Safari", "com.apple.Safari"))
    w.link("https://example.com/page", age: 90_000)
    previewImage(w, 1, age: 200_000, width: 60, height: 40)
    let broken = previewImage(w, 2, age: 100, width: 30, height: 20)
    try? Data("broken".utf8).write(to: w.store.blob(broken, "png"))
    return (rich, pinned, broken)
}

/// Her ekranı ve durumu geçerli dilde kurar.
@MainActor
private func tour(dark: Bool, long: Bool, visit: @escaping (String, Scene) -> Void) throws {
    let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    captureAlerts { visit("uyarı", .alert($0)) }

    // Panel: boş durumlar.
    do {
        let rig = PanelRig(), p = rig.panel, w = rig.world
        p.window.appearance = appearance
        if long { useLongShortcuts(w.shortcuts) }
        p.needsAccessibility = { true }
        @MainActor func see(_ name: String) {
            rig.settle()
            visit(name, .view(p.effect))
        }
        rig.open()
        see("boş geçmiş, izin şeridi")
        p.togglePinnedFilter()
        see("sabit süzgeci boş")
        _ = w.shortcuts.set(.none, for: .pin)
        p.togglePinnedFilter(); p.togglePinnedFilter()
        see("sabit süzgeci boş, kısayolsuz")
        p.togglePinnedFilter()
        _ = w.shortcuts.set(.none, for: .globalShow)
        rig.world.prefs.paused = false
        p.refreshIfVisible()
        see("boş geçmiş, kısayolsuz")
        w.prefs.paused = true
        p.refreshIfVisible()
        see("duraklatılmış boş geçmiş")
        w.prefs.paused = false
        rig.search("zzz")
        see("sonuçsuz arama")
        p.clearSearch()
        previewImage(w, 9, age: 50)
        p.refreshIfVisible()
        p.selectTab(0)
        see("metin sekmesi boş")
        p.selectTab(2)
        see("link sekmesi boş")
        p.closeImmediately()
        let other = PanelRig()
        other.world.text("only text")
        other.open()
        other.panel.selectTab(1)
        other.settle()
        visit("görsel sekmesi boş", .view(other.panel.effect))
        other.panel.closeImmediately()
    }

    // Panel: dolu sekmeler, menüler, silme.
    do {
        let rig = PanelRig(), p = rig.panel, w = rig.world
        p.window.appearance = appearance
        p.statusDuration = 60
        if long { useLongShortcuts(w.shortcuts) }
        let ids = fill(w)
        rig.open()
        for tab in 0..<3 {
            p.selectTab(tab)
            for index in p.rows.indices {
                p.selectIndex(index)
                rig.settle()
                visit("sekme \(tab) satır \(index)", .view(p.effect))
                visit("menü", .menu(try require(p.contextMenu(forItemAt: index), "menü")))
            }
        }
        p.selectTab(0)
        p.selectIndex(try require(p.rows.firstIndex { $0.id == ids.pinned }, "sabitli"))
        p.delete(p.selectedRow)
        rig.settle()
        visit("silme onayı", .view(p.effect))
        visit("onay menüsü", .menu(try require(p.contextMenu(forItemAt: p.selectedIndex), "menü")))
        p.cancelPendingDelete()
        let combo = w.shortcuts.combo(.delete)
        _ = w.shortcuts.set(.none, for: .delete)
        p.delete(p.selectedRow)
        rig.settle()
        visit("silme onayı, kısayolsuz", .view(p.effect))
        p.cancelPendingDelete()
        _ = w.shortcuts.set(combo, for: .delete)
        p.selectIndex(try require(p.rows.firstIndex { $0.id == ids.rich }, "zengin"))
        p.delete(p.selectedRow)
        rig.settle()
        visit("silindi", .view(p.effect))
        p.undoDelete()
        rig.settle()
        visit("geri alındı", .view(p.effect))
        p.closeImmediately()
    }

    // Ayarlar.
    do {
        let w = World(), desk = Desk()
        defer { withExtendedLifetime(desk) {} }
        if long { useLongShortcuts(w.shortcuts) }
        for trusted in [false, true] {
            desk.trusted = trusted
            let settings = Settings(store: w.store, watcher: w.watcher, prefs: w.prefs,
                                    shortcuts: w.shortcuts, paster: desk.paster(w))
            settings.loginState = { trusted ? .mixed : .off }
            settings.version = trusted ? "3.1.0" : nil
            for tab in Settings.Tab.allCases {
                let window = settings.prepare(tab: tab)
                window.appearance = appearance
                window.toolbar?.validateVisibleItems()
                window.layoutIfNeeded()
                pump(0.05)
                visit("pencere başlığı", .text(window.title))
                for item in window.toolbar?.items ?? [] {
                    visit("araç çubuğu", .text(item.label))
                    if let view = item.view { visit("sekme düğmeleri", .view(view)) }
                }
                let tabs = try require(window.contentView as? NSTabView, "sekmeler")
                visit("sekme adı", .text(try require(tabs.selectedTabViewItem?.label, "ad")))
                visit("ayarlar \(tab.rawValue)", .view(try require(tabs.selectedTabViewItem?.view, "bölme")))
            }
            if trusted {
                let window = settings.prepare(tab: .shortcuts)
                let tabs = try require(window.contentView as? NSTabView, "sekmeler")
                let pane = try require(tabs.selectedTabViewItem?.view, "bölme")
                // Bir satırda çakışma nedeni, altta genel kısayol hatası, bir kutu kayıtta.
                _ = w.shortcuts.set(.none, for: .pin)
                _ = w.shortcuts.set(ShortcutAction.pin.defaultCombo, for: .edit)
                let reset = try require(allViews(pane).compactMap { $0 as? NSButton }
                    .first { $0.identifier?.rawValue == ShortcutAction.pin.rawValue }, "Varsayılan")
                reset.performClick(nil)
                w.shortcuts.setGlobalError(GlobalShortcut.failureMessage)
                let recorder = try require(recorders(in: pane).first, "kayıt kutusu")
                _ = recorder.accessibilityPerformPress()
                window.layoutIfNeeded()
                pump(0.05)
                visit("kısayol hataları", .view(pane))
                _ = recorder.accessibilityPerformPress()
                w.shortcuts.setGlobalError(nil)
            }
            settings.prepare(tab: .about).close()
        }
    }

    // Düzenleyici.
    do {
        let w = World()
        for rtf in [nil, bytes("{\\rtf1 a}")] {
            let id = w.text(rtf == nil ? "plain" : "rich", rtf: rtf, source: ("Safari", "com.apple.Safari"))
            let editor = Editor(store: w.store, id: id, text: "text")
            editor.window.appearance = appearance
            editor.window.layoutIfNeeded()
            visit("düzenleyici başlığı", .text(editor.window.title))
            visit("düzenleyici", .view(try require(editor.window.contentView, "içerik")))
            _ = editor.askUnsaved()
            editor.window.close()
        }
    }

    // Durum menüsü ve ana menü.
    do {
        let board = Env.pasteboard
        board.clearContents()
        let delegate = AppDelegate(register: { _ in nil })
        let original = Shortcuts.shared.combo(.globalShow)
        _ = Shortcuts.shared.set(KeyCombo(kVK_F13, [.control, .option]), for: .globalShow)
        Kit.teardown.append {
            _ = Shortcuts.shared.set(original, for: .globalShow)
            Shortcuts.shared.setGlobalError(nil)
            NSApp.mainMenu = nil
        }
        board.declareTypes([.png], owner: nil)
        board.setData(makePNG(12, 8), forType: .png)
        let children = Mirror(reflecting: delegate).children
        let paster = try require(children.first { $0.label == "paster" }?.value as? Paster, "yapıştırıcı")
        paster.isTrusted = { false }
        let shortcut = try require(children.first { $0.label == "globalShortcut" }?.value as? GlobalShortcut, "kısayol")
        shortcut.apply()
        delegate.menuNeedsUpdate(NSMenu())
        let menu = try require(Mirror(reflecting: delegate).children.first { $0.label == "menu" }?.value as? NSMenu,
                               "menü")
        expectEqual(menu.items.filter { !$0.isSeparatorItem }.count >= 11, true, "bütün öğeler: \(menu.items.count)")
        visit("durum menüsü", .menu(menu))
        delegate.installMainMenu()
        visit("ana menü", .menu(try require(NSApp.mainMenu, "ana menü")))
        delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
        board.clearContents()
    }

    // Uyarılar.
    do {
        let w = World()
        w.text("one", age: 30); w.text("two", age: 20); w.text("three", age: 10)
        for size in [2, 1] { HistoryActions.changeSize(to: size, store: w.store, prefs: w.prefs) }
        // Geçmişi temizlemenin bütün soruları (hepsi "Vazgeç" ile kapanır).
        for pinned in [0, 1, 2] {
            let world = World()
            world.text("kept", age: 30)
            for i in 0..<pinned { world.text("pin \(i)", age: Double(40 + i), pinned: true) }
            for choice in PinnedOnClear.allCases {
                world.prefs.pinnedOnClear = choice
                HistoryActions.clear(store: world.store, prefs: world.prefs) { alert in
                    visit("temizleme sorusu", .alert(alert))
                    return .cancel
                }
            }
        }
        do {
            let world = World()
            world.text("only pinned", pinned: true)
            world.prefs.pinnedOnClear = .keep
            HistoryActions.clear(store: world.store, prefs: world.prefs)
        }
        let status = LoginItem.status, register = LoginItem.register, open = LoginItem.openSystemSettings
        Kit.teardown.append { LoginItem.status = status; LoginItem.register = register; LoginItem.openSystemSettings = open }
        LoginItem.openSystemSettings = {}
        LoginItem.status = { .notRegistered }
        LoginItem.register = { throw CocoaError(.featureUnsupported) }
        captureAlerts { alert in
            // Sistemin hata açıklaması uygulamanın yazısı değildir.
            if alert.buttons.count == 1 { alert.informativeText = "" }
            visit("uyarı", .alert(alert))
        }
        LoginItem.set(true)
        LoginItem.status = { .requiresApproval }
        LoginItem.set(true)
        Paster.showFailureAlert()
        for problem in [Startup.Problem.oldAppOpen, .migrationFailed("x")] {
            visit("taşıma uyarısı", .alert(Startup.alert(for: problem, old: nil).0))
        }
    }
}

@MainActor
func allViews(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(allViews) }

@MainActor
private func recorders(in view: NSView) -> [NSView] {
    allViews(view).filter { String(describing: type(of: $0)).contains("ShortcutRecorder") }
}

/// Yerleşimde yazısı sığmayan denetimler.
@MainActor
private func clipped(_ view: NSView) -> [String] {
    if view.isHidden { return [] }
    var out: [String] = []
    let width = view.bounds.width
    func narrow(_ needed: CGFloat, _ text: String) {
        if needed > width + 1 { out.append("\(type(of: view)) \"\(text)\": \(needed) > \(width)") }
    }
    switch view {
    case let popup as NSPopUpButton:
        narrow(popup.intrinsicContentSize.width, popup.itemTitles.joined(separator: "|"))
    case let button as NSButton:
        if button.imagePosition != .imageOnly { narrow(button.intrinsicContentSize.width, button.title) }
    case let field as NSTextField:
        let text = field.stringValue
        // Liste satırının başlığı kullanıcının içeriğidir ve bilerek kısaltılır.
        let content = (field.superview as? RowView).map { $0.title === field } ?? false
        if !text.isEmpty, !content, let cell = field.cell {
            let free = NSRect(x: 0, y: 0, width: width, height: 10_000)
            let needed = cell.cellSize(forBounds: free)
            if cell.wraps {
                if needed.height > view.bounds.height + 1 {
                    out.append("satır \"\(text)\": \(needed.height) > \(view.bounds.height)")
                }
                if field.maximumNumberOfLines > 0 {
                    let line = ceil(field.font!.ascender - field.font!.descender + field.font!.leading)
                    if needed.height > line * CGFloat(field.maximumNumberOfLines) + 4 {
                        out.append("fazla satır \"\(text)\": \(needed.height)")
                    }
                }
            } else {
                narrow(field.intrinsicContentSize.width, text)
            }
        }
    case let pill as PillButton:
        narrow(pill.intrinsicContentSize.width, pill.title)
    case let bar as KeycapBar:
        if abs(bar.bounds.height - CGFloat(bar.lines().count) * 26) > 0.5 {
            out.append("tuş şeridi yüksekliği \(bar.bounds.height), satır \(bar.lines().count)")
        }
        for line in bar.lines() {
            let needed = line.reduce(CGFloat(-12)) { total, chip in
                let key = max(18, ceil((chip.key as NSString).size(withAttributes: [.font: Design.key]).width) + 10)
                let label = ceil((chip.label as NSString).size(withAttributes: [.font: Design.small]).width)
                return total + key + 4 + label + 12
            }
            narrow(needed, line.map(\.label).joined(separator: " "))
        }
    default:
        if String(describing: type(of: view)).contains("ShortcutRecorder"),
           let value = view.accessibilityValue() as? String {
            narrow(ceil((value as NSString).size(withAttributes: [.font: Design.strong]).width) + 8, value)
        }
    }
    if view is NSTextView { return out }
    if let tabs = view.superview, String(describing: type(of: view)) == "PillButton",
       view.frame.maxX > tabs.bounds.maxX + 1 || view.frame.minX < -1 {
        out.append("sekme satırdan taşıyor: \(view.frame) / \(tabs.bounds)")
    }
    return out + view.subviews.flatMap(clipped)
}

private func sourceLiterals() throws -> [SourceLiteral] {
    let folder = URL(fileURLWithPath: root).appendingPathComponent("Sources")
    return try fm.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".swift") }.sorted().flatMap { name in
        SwiftScanner.literals(in: try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8),
                              file: name)
    }
}

/// Testin ortasında: bir önceki gezintinin pencerelerini ve değiştirdiklerini geri alır.
@MainActor
private func cleanUp() {
    Kit.teardown.reversed().forEach { $0() }
    Kit.teardown = []
}

@MainActor
private func english(_ prefs: Prefs) {
    Localization.choose(.english, prefs: prefs)
}

@MainActor
func languageTests() {
    suite("Dil")

    test("Sistem seçimi ilk tercih edilen dile bakar: Türkçe ise Türkçe, değilse İngilizce") {
        for (languages, expected) in [(["tr-TR", "en-TR"], Language.turkish), (["tr"], .turkish),
                                      (["tr_TR"], .turkish), (["en-US", "tr-TR"], .english),
                                      (["de-DE", "tr-TR"], .english), ([], .english)] {
            expectEqual(Localization.resolve(.system, system: languages), expected, "\(languages)")
        }
        expectEqual(Localization.resolve(.turkish, system: ["en-US"]), .turkish, "açık seçim")
        expectEqual(Localization.resolve(.english, system: ["tr-TR"]), .english, "açık seçim")
    }

    test("seçim kalıcıdır; AppleLanguages yalnız açık seçimde yazılır, Sistem'de kaldırılır") {
        let (name, defaults) = World.freshDefaults()
        let prefs = Prefs(defaults: defaults)
        func stored() -> [String: Any] { UserDefaults.standard.persistentDomain(forName: name) ?? [:] }
        let original = Localization.systemLanguages
        Kit.teardown.append { Localization.systemLanguages = original }
        Localization.systemLanguages = { ["de-DE"] }
        expectEqual(prefs.language, .system, "varsayılan")
        Localization.choose(.english, prefs: prefs)
        expectEqual(Prefs(defaults: defaults).language, .english, "kalıcı")
        expectEqual(stored()["AppleLanguages"] as? [String], ["en"], "İngilizce yazıldı")
        expectEqual(Localization.current, .english, "uygulandı")
        Localization.choose(.turkish, prefs: prefs)
        expectEqual(stored()["AppleLanguages"] as? [String], ["tr"], "Türkçe yazıldı")
        expectEqual(L("evet", "yes"), "evet", "Türkçe")
        Localization.choose(.system, prefs: prefs)
        expectEqual(Prefs(defaults: defaults).language, .system, "Sistem kalıcı")
        expect(stored()["AppleLanguages"] == nil, "kaldırıldı: \(stored())")
        expectEqual(Localization.current, .english, "Almanca sistemde İngilizce")
        Localization.systemLanguages = { ["tr-TR"] }
        Localization.choose(.system, prefs: prefs)
        expectEqual(Localization.current, .turkish, "Türkçe sistemde Türkçe")
    }

    test("gerçek sistem dili uygulamanın AppleLanguages yazımından etkilenmez") {
        let global = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleLanguages"]
        let previous = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        Kit.teardown.append { UserDefaults.standard.setVolatileDomain(previous, forName: UserDefaults.argumentDomain) }
        UserDefaults.standard.setVolatileDomain(["AppleLanguages": ["xx"]], forName: UserDefaults.argumentDomain)
        expectEqual(UserDefaults.standard.stringArray(forKey: "AppleLanguages"), ["xx"], "denetim: ezildi")
        expectEqual(Localization.systemLanguages(), global as? [String] ?? [], "genel tercih okunur")
    }

    test("panel açıkken dil iki yönde hemen değişir; sekme, seçim ve arama yerinde kalır") {
        let rig = PanelRig(), p = rig.panel, w = rig.world
        var needed = true
        p.needsAccessibility = { needed }
        p.statusDuration = 60
        w.text("alfa bir", age: 300, pinned: true)
        let second = w.text("alfa iki", age: 200, rtf: bytes("{\\rtf1 x}"))
        w.text("alfa üç", age: 10)
        rig.open()
        rig.search("alfa")
        p.selectIndex(2)
        let selected = rig.selectedID
        expectEqual(p.tabButtons.map(\.title), ["Metin", "Görseller", "Linkler"], "Türkçe başlangıç")
        english(w.prefs)
        rig.settle()
        expectEqual(p.tabButtons.map(\.title), ["Text", "Images", "Links"], "sekmeler")
        expectEqual(p.tabButtons[0].toolTip, "Text (⌃1)", "ipucu")
        expectEqual(p.tabButtons[0].accessibilityLabel(), "Text, 3 items", "erişilebilirlik")
        expectEqual(p.search.placeholderAttributedString?.string, "Search history…", "arama ipucu")
        expectEqual(p.settingsButton.toolTip, "Settings", "dişli")
        expectEqual(p.banner.button.title, "Allow…", "şerit")
        expectEqual(p.previewTitle.stringValue, "Rich text", "önizleme")
        expect(p.footer.chips.contains { $0.label == "Paste" }, "alt şerit: \(p.footer.chips)")
        expect(p.infoText.hasSuffix("8 characters") && p.infoText.contains("3 min ago"), p.infoText)
        expect(p.search.stringValue == "alfa" && rig.selectedID == selected && p.tab == 0, "arama ve seçim")
        expectEqual(selected, second, "seçili öğe")
        let cell = try require(p.table.view(atColumn: 0, row: 2, makeIfNecessary: true) as? RowView, "satır")
        expect(cell.accessibilityLabel()?.contains("Command 3") == true, cell.accessibilityLabel() ?? "")
        Localization.choose(.turkish, prefs: w.prefs)
        rig.settle()
        expectEqual(p.tabButtons.map(\.title), ["Metin", "Görseller", "Linkler"], "geri")
        expectEqual(p.previewTitle.stringValue, "Zengin metin", "önizleme geri")
        expectEqual(p.settingsButton.toolTip, "Ayarlar", "dişli geri")
        expect(p.search.stringValue == "alfa" && rig.selectedID == selected, "arama ve seçim korunur")
        // Ekrandaki ileti de çevrilir.
        needed = false
        p.clearSearch()
        p.selectIndex(0)
        p.delete(p.selectedRow)
        english(w.prefs)
        expect(p.infoText.hasPrefix("Press ⌘⌫ again to delete.") && p.pendingDeleteID != nil, p.infoText)
        Localization.choose(.turkish, prefs: w.prefs)
        expect(p.infoText.hasPrefix("Silmek için"), p.infoText)
    }

    test("panel kapalıyken dil değişince bir sonraki açılış yeni dildedir") {
        let rig = PanelRig(), p = rig.panel, w = rig.world
        w.text("alfa")
        rig.open()
        p.closeImmediately()
        english(w.prefs)
        expectEqual(p.tabButtons[1].title, "Images", "kapalıyken de yenilenir")
        rig.open()
        expectEqual(p.previewTitle.stringValue, "Plain text", "önizleme")
        expect(p.infoText.contains("just now"), p.infoText)
        p.closeImmediately()
        Localization.choose(.turkish, prefs: w.prefs)
        rig.open()
        expectEqual(p.previewTitle.stringValue, "Düz metin", "geri")
    }

    test("Ayarlar'daki açılır menü açık pencereyi hemen çevirir; sekme korunur, geri dönülebilir") {
        let w = World(), desk = Desk()
        defer { withExtendedLifetime(desk) {} }
        let settings = Settings(store: w.store, watcher: w.watcher, prefs: w.prefs, shortcuts: w.shortcuts,
                                paster: desk.paster(w))
        settings.loginState = { .off }
        let window = settings.prepare(tab: .general)
        Kit.teardown.append { window.close() }
        window.toolbar?.validateVisibleItems()
        pump(0.1)
        let tabs = try require(window.contentView as? NSTabView, "sekmeler")
        @MainActor func popup(_ first: String) throws -> NSPopUpButton {
            let pane = try require(tabs.selectedTabViewItem?.view, "bölme")
            return try require(allViews(pane).compactMap { $0 as? NSPopUpButton }
                .first { $0.itemTitles.first == first }, "açılır menü \(first)")
        }
        @MainActor func choose(_ popup: NSPopUpButton, _ index: Int) {
            popup.selectItem(at: index)
            popup.sendAction(popup.action, to: popup.target)
            pump(0.1)
        }
        let language = try popup("Sistem")
        expectEqual(language.itemTitles, ["Sistem", "Türkçe", "English"], "seçenekler")
        choose(language, 2)
        expectEqual(w.prefs.language, .english, "kaydedildi")
        expectEqual(window.title, "Clipanda Settings", "pencere")
        expectEqual(tabs.tabViewItems.map(\.label), ["General", "Shortcuts", "About"], "sekme adları")
        expectEqual(try popup("System").itemTitles, ["System", "Türkçe", "English"], "adlar kendi dilinde")
        expectEqual(try popup("System").indexOfSelectedItem, 2, "seçili")
        expect(tabs.selectedTabViewItem?.view?.superview != nil, "yeni bölme ekranda")
        let toolbar = window.toolbar?.items.first?.view.map(strings(in:)) ?? []
        expect(toolbar.contains("General") && !toolbar.contains("Genel"), "araç çubuğu: \(toolbar)")
        expect(try popup("100 items").indexOfSelectedItem == 2, "geçmiş boyutu")
        choose(try popup("System"), 1)
        expectEqual(window.title, "Clipanda Ayarları", "geri döndü")
        expectEqual(tabs.tabViewItems.map(\.label), ["Genel", "Kısayollar", "Hakkında"], "sekme adları")
    }

    test("ana menü hemen, durum menüsü açılışında yeni dildedir") {
        let delegate = AppDelegate()
        Kit.teardown.append { NSApp.mainMenu = nil }
        delegate.installMainMenu()
        let (_, defaults) = World.freshDefaults()
        let prefs = Prefs(defaults: defaults)
        english(prefs)
        let titles = strings(in: try require(NSApp.mainMenu, "ana menü"))
        expect(titles.contains("Select All") && titles.contains("Edit") && !titles.contains("Düzenle"), "\(titles)")
        delegate.menuNeedsUpdate(NSMenu())
        let menu = try require(Mirror(reflecting: delegate).children.first { $0.label == "menu" }?.value as? NSMenu,
                               "menü")
        expect(strings(in: menu).contains("Clear History…"), "\(strings(in: menu))")
        Localization.choose(.turkish, prefs: prefs)
        expect(strings(in: try require(NSApp.mainMenu, "ana menü")).contains("Tümünü Seç"), "geri")
        delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
    }

    test("açık düzenleyicinin metni ve kaydedilmemiş değişikliği dil değişince korunur") {
        let w = World()
        let id = w.text("asıl", rtf: bytes("{\\rtf1 a}"))
        let editor = Editor(store: w.store, id: id, text: "asıl")
        Kit.teardown.append { editor.askUnsaved = { .discard }; editor.requestClose() }
        editor.textView.string = "yarım kalan"
        english(w.prefs)
        expectEqual(editor.textView.string, "yarım kalan", "metin")
        expect(editor.hasUnsavedChanges, "kaydedilmemiş")
        expectEqual(w.store.text(id), "asıl", "yazılmadı")
        expectEqual(editor.window.title, "Edit Text", "etiketler")
        expect(strings(in: try require(editor.window.contentView, "içerik")).contains("Rich text"), "biçim adı")
    }

    test("İngilizce tekil ve çoğul") {
        let w = World()
        english(w.prefs)
        expectEqual(plural(1, "item"), "1 item", "tekil")
        expectEqual(plural(2, "item"), "2 items", "çoğul")
        expectEqual(plural(0, "item"), "0 items", "sıfır")
        w.text("a", age: 30)
        let rig = PanelRig(w)
        rig.open()
        expectEqual(rig.panel.tabButtons[0].accessibilityLabel(), "Text, 1 item", "tek öğe")
        expect(rig.panel.infoText.hasSuffix("1 character"), rig.panel.infoText)
        w.text("bb", age: 0)
        rig.panel.refreshIfVisible()
        expectEqual(rig.panel.tabButtons[0].accessibilityLabel(), "Text, 2 items", "iki öğe")
        rig.panel.selectIndex(0)
        expect(rig.panel.infoText.hasSuffix("2 characters"), rig.panel.infoText)
        var messages: [String] = []
        for size in [1, 0] {
            HistoryActions.changeSize(to: size, store: w.store, prefs: w.prefs) { _, text, _ in
                messages.append(text)
                return false
            }
        }
        expectEqual(messages, ["1 item will be deleted. Pinned items are kept.",
                               "2 items will be deleted. Pinned items are kept."], "onay")
    }

    test("göreli zamanlar iki dilde") {
        let rig = PanelRig()
        @MainActor func ago(_ seconds: Double) -> String {
            rig.panel.relativeTime(ClipRow(id: 1, kind: .text, preview: "", pinned: false, app: nil, appID: nil,
                                           used: Date().timeIntervalSince1970 - seconds, hasRTF: false,
                                           hasHTML: false, detail: nil))
        }
        let ages: [Double] = [5, 70, 3 * 3600 + 30, 2 * 86_400 + 30]
        expectEqual(ages.map(ago), ["az önce", "1 dk. önce", "3 sa. önce", "2 gün önce"], "Türkçe")
        english(rig.world.prefs)
        expectEqual(ages.map(ago), ["just now", "1 min ago", "3 hr ago", "2 days ago"], "İngilizce")
    }

    test("saklanan boşluk başlığı gösterilirken çevrilir; aynı sözcüğü kopyalayanınki değişmez") {
        let w = World()
        let blank = w.text("  \n\t ", age: 20)
        let word = w.text(Store.blankPreview, age: 10)
        english(w.prefs)
        expectEqual(w.store.row(blank)?.title, "(blank)", "çeviri")
        expectEqual(w.store.row(word)?.title, Store.blankPreview, "kullanıcının metni")
        expectEqual(w.store.row(blank)?.preview, Store.blankPreview, "veritabanı değişmez")
        Localization.use(.turkish)
        expectEqual(w.store.row(blank)?.title, "(boşluk)", "Türkçe")
    }

    test("her kısayol hatası İngilizcedir") {
        let w = World()
        english(w.prefs)
        let c = Keyboard.keyCode(for: "c", fallback: kVK_ANSI_C)
        let cases: [(KeyCombo, ShortcutAction, String)] = [
            (KeyCombo(kVK_ANSI_J), .globalShow, "A global shortcut must include ⌘, ⌃ or ⌥."),
            (KeyCombo(c, [.command]), .globalShow, "is reserved by the system. Choose another combination."),
            (KeyCombo(kVK_Escape), .pin, "is reserved by Clipanda. Choose another combination."),
            (KeyCombo(kVK_ANSI_J), .pin, "A shortcut must include ⌘, ⌃ or ⌥, or be ⇥, an F key, ⇧↩ or ⌦."),
            (w.shortcuts.combo(.edit), .pin, "This shortcut is already used by “Edit”."),
        ]
        for (combo, action, expected) in cases {
            let message = w.shortcuts.set(combo, for: action) ?? "kabul edildi"
            expect(message.hasSuffix(expected), "\(message) ≠ \(expected)")
        }
        let global = GlobalShortcut(shortcuts: w.shortcuts) { _ in nil }
        global.apply()
        expectEqual(w.shortcuts.globalRegistrationError, "Another app is already using this shortcut", "kayıt hatası")
        Localization.use(.turkish)
        expectEqual(w.shortcuts.globalRegistrationError, GlobalShortcut.failureMessage, "dil değişince çevrilir")
        expectEqual(ShortcutAction.allCases.map(\.label).first, "Geçmişi göster", "adlar")
    }

    test("veritabanı uyarılarının hepsi İngilizcedir") {
        let w = World()
        english(w.prefs)
        @MainActor func warning(_ prepare: (URL) throws -> Void) rethrows -> String {
            let dir = World.freshDirectory()
            try prepare(dir)
            let store = Store(directory: dir)
            Kit.teardown.append { store.close() }
            return store.openWarning ?? "uyarı yok"
        }
        @MainActor func lock(_ url: URL) {
            chflags(url.path, UInt32(UF_IMMUTABLE))
            Kit.teardown.append { chflags(url.path, 0) }
        }
        let damaged = try warning { try Data(repeating: 0x41, count: 8192).write(to: $0.appendingPathComponent("history.sqlite")) }
        expect(damaged.hasPrefix("The history database was damaged") && damaged.contains("history-bozuk-…"), damaged)
        let locked = warning { dir in
            var db: OpaquePointer?
            sqlite3_open(dir.appendingPathComponent("history.sqlite").path, &db)
            sqlite3_exec(db, "PRAGMA locking_mode=EXCLUSIVE; BEGIN EXCLUSIVE; CREATE TABLE a(b);", nil, nil, nil)
            Kit.teardown.append { sqlite3_close(db) }
        }
        expect(locked.hasPrefix("The history database couldn’t be opened (") && locked.contains("kept in memory"), locked)
        let stuck = try warning { dir in
            let blobs = dir.appendingPathComponent("blobs")
            try fm.createDirectory(at: blobs, withIntermediateDirectories: true)
            try bytes("x").write(to: blobs.appendingPathComponent("1.png"))
            lock(blobs)
        }
        expect(stuck.contains("(the old files couldn’t be moved)"), stuck)
        let noBackup = try warning { dir in
            sql(dir.appendingPathComponent("history.sqlite"), "CREATE TABLE items(id INTEGER)")
            let partial = dir.appendingPathComponent(Store.backupName + ".yarim")
            try fm.createDirectory(at: partial, withIntermediateDirectories: true)
            try bytes("x").write(to: partial.appendingPathComponent("x"))
            lock(partial)
        }
        expect(noBackup.contains("(couldn’t back up before upgrading)"), noBackup)
        for text in [damaged, locked, stuck, noBackup] {
            expect(!text.unicodeScalars.contains { SourceText.turkishLetters.contains($0) }, text)
        }
    }

    test("taşıma hatalarının hepsi İngilizcedir") {
        let w = World()
        english(w.prefs)
        @MainActor func move(_ change: (inout Migration, URL) throws -> Void = { _, _ in }) rethrows -> String {
            let folder = World.freshDirectory()
            let old = folder.appendingPathComponent("Pano")
            let store = Store(directory: old)
            store.add(kind: .image, text: nil, preview: "g", fold: "g", hash: "g", app: nil, png: makePNG(4, 4))
            store.close()
            let (domain, defaults) = World.freshDefaults()
            var migration = Migration(legacy: LegacyData(directory: old, domain: domain + ".eski"),
                                      target: folder.appendingPathComponent("Clipanda"), defaults: defaults, domain: domain)
            try change(&migration, old)
            do {
                try migration.run()
                return "hata yok"
            } catch {
                return error.localizedDescription
            }
        }
        let unopened = try move { _, old in
            let database = old.appendingPathComponent("history.sqlite")
            try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: database.path)
            Kit.teardown.append { try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: database.path) }
        }
        let uncopied = try move { _, old in
            for name in ["history.sqlite-wal", "history.sqlite-shm"] { try? fm.removeItem(at: old.appendingPathComponent(name)) }
            try Data(repeating: 0x41, count: 8192).write(to: old.appendingPathComponent("history.sqlite"))
        }
        // Kuralına aykırı bir satır taşıyan tablo: sağlamlık denetimi bunu bildirir.
        let unsound = move { _, old in
            sql(old.appendingPathComponent("history.sqlite"),
                "CREATE TABLE x(v CHECK(v>0)); PRAGMA ignore_check_constraints=ON; INSERT INTO x VALUES(-1)")
        }
        let fewer = move { migration, _ in migration.didCopyDatabase = { sql($0, "DELETE FROM items") } }
        let partial = move { migration, _ in
            migration.copyFile = { from, to in try Data(contentsOf: from).dropLast().write(to: to) }
        }
        for (message, expected) in [(unopened, "Couldn’t open the old database: "),
                                    (uncopied, "Couldn’t copy the database: "),
                                    (unsound, "The copied database failed its integrity check."),
                                    (fewer, "The number of copied items doesn’t match the old history."),
                                    (partial, "The file 1.png was only partly copied.")] {
            expect(message.hasPrefix(expected), "\(message) ≠ \(expected)")
        }
        // Kapanmayan eski uygulama.
        var problems: [Startup.Problem] = []
        final class Stubborn: OldApp {
            let processIdentifier: pid_t = 4242
            let isTerminated = false
            func terminate() -> Bool { false }
        }
        let folder = World.freshDirectory()
        let old = folder.appendingPathComponent("Pano")
        try fm.createDirectory(at: old, withIntermediateDirectories: true)
        try bytes("x").write(to: old.appendingPathComponent("history.sqlite"))
        let (domain, defaults) = World.freshDefaults()
        let migration = Migration(legacy: LegacyData(directory: old, domain: domain + ".eski"),
                                  target: folder.appendingPathComponent("Clipanda"), defaults: defaults, domain: domain)
        for candidate in [migration, nil] {
            let startup = Startup(migration: candidate, oldApps: { [Stubborn()] }, ask: { problems.append($0); return .quit },
                                  timeout: 0.05)
            _ = startup.prepare()
        }
        expectEqual(problems, [.migrationFailed("Pano didn’t quit. Quit Pano."), .oldAppOpen], "sorular")
        let failed = Startup.alert(for: problems[0], old: old).0
        expectEqual(failed.messageText, "Couldn’t move your Pano history", "başlık")
        expectEqual(failed.buttons.map(\.title), ["Try Again", "Start with Empty History", "Quit"], "düğmeler")
        expectEqual(Startup.alert(for: .oldAppOpen, old: nil).0.messageText, "Pano is still open", "başlık")
    }

    test("İngilizce hiçbir ekranda Türkçe yazı kalmaz") {
        let (_, defaults) = World.freshDefaults()
        let prefs = Prefs(defaults: defaults)
        let sources = try sourceLiterals()
        var turkish: Set<String> = []
        try tour(dark: false, long: false) { _, scene in turkish.formUnion(strings(in: scene)) }
        cleanUp()
        english(prefs)
        var seen: [(String, String)] = []
        try tour(dark: false, long: false) { place, scene in
            seen += strings(in: scene).map { (place, $0) }
        }
        // Sistemin SF Symbol açıklamaları uygulamanın yazısı değildir.
        let symbols = Set(sources.compactMap {
            NSImage(systemSymbolName: $0.text, accessibilityDescription: nil)?.accessibilityDescription
        })
        // İki dilde de aynı olanlar: adlar, tuşlar ve deneme içeriği.
        let same: Set<String> = ["Türkçe", "English", "Dil / Language", "Clipanda", "Esc", "Safari",
                                 "alpha pinned", "beta rich", "a.txt, b.txt", "example.com",
                                 "https://example.com/page", "only text", "text", "plain", "rich", "zzz",
                                 "/tmp/a.txt\n/tmp/b.txt", "Preview", "kept", "only pinned"]
        var shared = Set(same.flatMap(SourceText.words))
        // "close": arama alanının sistem düğmesi iki gezintide de İngilizce adla görünür.
        shared.formUnion(["clipanda", "pano", "esc", "mb", "link", "panel", "com", "tab", "txt", "sqlite",
                          "history", "bozuk", "close"])
        // Yalnız çevirilerin Türkçe tarafında geçen sözcükler.
        let vocabulary = Set(sources.filter { $0.argument == 0 }.flatMap { SourceText.words($0.text) })
            .subtracting(sources.filter { $0.argument == 1 }.flatMap { SourceText.words($0.text) })
            .subtracting(shared)
        var bad: Set<String> = []
        for (place, text) in seen where !same.contains(text) {
            var plain = text
            for allowed in ["Türkçe", "Dil / Language"] { plain = plain.replacingOccurrences(of: allowed, with: "") }
            let accented = plain.unicodeScalars.contains { SourceText.turkishLetters.contains($0) }
            let words = SourceText.words(plain)
            let untranslated = turkish.contains(text) && !symbols.contains(text)
                && words.contains { !shared.contains($0) }
            if accented || untranslated || words.contains(where: vocabulary.contains) {
                bad.insert("\(place): \(text)")
            }
        }
        expect(bad.isEmpty, "\n" + bad.sorted().joined(separator: "\n"))
        expect(vocabulary.count > 100 && turkish.count > 150 && seen.count > 600,
               "gezinti eksik: \(vocabulary.count) \(turkish.count) \(seen.count)")
    }

    test("yazılar iki dilde, açık ve koyu temada, varsayılan ve uzun kısayollarla sığar") {
        let (_, defaults) = World.freshDefaults()
        for language in [LanguageChoice.english, .turkish] {
            for dark in [false, true] {
                for long in [false, true] {
                    Localization.choose(language, prefs: Prefs(defaults: defaults))
                    var problems: Set<String> = []
                    var checked = 0
                    try tour(dark: dark, long: long) { place, scene in
                        guard case .view(let view) = scene else { return }
                        checked += 1
                        for problem in clipped(view) { problems.insert("\(place): \(problem)") }
                    }
                    expect(checked > 30, "gezinti eksik: \(checked)")
                    expect(problems.isEmpty,
                           "\(language) \(dark ? "koyu" : "açık") \(long ? "uzun" : "varsayılan")\n"
                           + problems.sorted().joined(separator: "\n"))
                    cleanUp()
                }
            }
        }
    }

    test("Sources/ içinde kullanıcıya görünen her Türkçe yazı L(…) içindedir") {
        let literals = try sourceLiterals()
        expect(Set(literals.map(\.file)).count >= 18, "dosyalar")
        expect(literals.filter { $0.argument == 0 }.count > 150, "çeviriler bulunamadı")
        let found = SourceText.violations(literals)
        expect(found.isEmpty, "\n" + found.joined(separator: "\n"))
    }

    test("kaynak denetimi kaçan yazıyı yakalar, yorumu ve çeviriyi yakalamaz") {
        let sample = #"""
        // "Yorumdaki Türkçe" sayılmaz
        /* "Sil" */
        let a = L("Ayarlar \(plural(2, "item"))", "Settings")
        NSLog("kayıt açılamadı")
        let b = "Geçmiş boşaltıldı"
        let c = NSMenuItem(title: "Sil", action: nil, keyEquivalent: "")
        let d = "\(x) öğe"
        let e = "\(flag ? "Tamam" : "")"
        label.stringValue = "Ready"
        let f = "settings.tabs"
        """#
        let found = SourceText.violations(SwiftScanner.literals(in: sample, file: "ornek"))
        expectEqual(found.map { $0.components(separatedBy: "  ")[0] },
                    ["ornek:5", "ornek:6", "ornek:7", "ornek:8", "ornek:9"], "\(found)")
    }
}
