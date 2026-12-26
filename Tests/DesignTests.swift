import AppKit
import Carbon

@MainActor
func saveShot(_ view: NSView, _ name: String, into target: String? = nil) {
    guard let folder = target ?? ProcessInfo.processInfo.environment["CLIPANDA_TEST_SHOTS"] else { return }
    autoreleasepool {
        view.layoutSubtreeIfNeeded()
        let url = URL(fileURLWithPath: folder, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            let rep = try require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width * 2),
                pixelsHigh: Int(view.bounds.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0), "Bitmap")
            rep.size = view.bounds.size
            view.cacheDisplay(in: view.bounds, to: rep)
            let data = try require(rep.representation(using: .png, properties: [:]), "PNG")
            try data.write(to: url.appendingPathComponent(name + ".png"))
        } catch { expect(false, "\(name) kaydedilemedi. \(error)") }
    }
}

/// Ekran görüntülerindeki uydurma içerik; her dilde o dilde yazılmış gibi.
struct Samples {
    let meeting, address, reply, color, command, catalog, question, shared, long: String
    let notes, preview: String
    let search, noMatch: String
    let support: String
    let museum: String

    static func of(_ language: Language) -> Samples { language == .turkish ? turkish : english }

    static let turkish = Samples(
        meeting: """
        Tasarım toplantısı

        Perşembe, 10.30
        Karaköy · Toplantı odası 2

        Gündem
        1. Yeni simge seçenekleri
        2. Klavye ile gezinme
        3. Koyu tema ve renkler

        Notlar
        Son değişiklikleri sunumdan önce ekip klasörüne ekleyelim.
        """,
        address: "Kargo adresi · Meclis Sokak 14, Kadıköy",
        reply: "Merhaba, geri bildiriminiz için teşekkürler.",
        color: "Renk kodu  #5045CE",
        command: "swiftc -swift-version 5 -target arm64-apple-macos13",
        catalog: "Sergi kataloğu · Sayfa 18",
        question: "Toplantı notlarını paylaşabilir misiniz?",
        shared: "Güncel dosyalar paylaşılan klasörde.",
        long: "Uzun metin ",
        notes: "Notlar", preview: "Önizleme",
        search: "toplantı", noMatch: "boğaziçi",
        support: "support.apple.com/tr-tr/mac", museum: "www.istanbulmodern.org/")

    static let english = Samples(
        meeting: """
        Design review

        Thursday, 10:30
        Studio · Meeting room 2

        Agenda
        1. New icon options
        2. Keyboard navigation
        3. Dark mode and colors

        Notes
        Add the latest changes to the team folder before the presentation.
        """,
        address: "Ship to · 14 Alder Lane, Fairview",
        reply: "Hi, thanks for your feedback!",
        color: "Accent color  #5045CE",
        command: "swiftc -swift-version 5 -target arm64-apple-macos13",
        catalog: "Exhibition catalog · Page 18",
        question: "Could you share the meeting notes?",
        shared: "The latest files are in the shared folder.",
        long: "Long text ",
        notes: "Notes", preview: "Preview",
        search: "meeting", noMatch: "lighthouse",
        support: "support.apple.com/en-us/mac", museum: "www.moma.org/")
}

/// Metin, link ve görsel sekmeleri dolu bir geçmiş; en yeni öğe biçimli toplantı notudur.
@MainActor
@discardableResult
private func populate(_ w: World, _ s: Samples) -> Int64 {
    let notes = (s.notes, "com.apple.Notes")
    w.text(s.address, age: 86000, pinned: true, source: notes)
    w.text(s.reply, age: 180000, pinned: true, source: ("Mail", "com.apple.mail"))
    let id = w.text(s.meeting, age: 5, rtf: bytes("{\\rtf1 Test}"), source: notes)
    let examples = [
        (s.color, "Safari", "com.apple.Safari"),
        (s.command, "Terminal", "com.apple.Terminal"),
        (s.catalog, s.preview, "com.apple.Preview"),
        (s.question, "Mail", "com.apple.mail"),
        (s.shared, "TextEdit", "com.apple.TextEdit"),
        (s.long + String(repeating: s.meeting, count: 15), "TextEdit", "com.apple.TextEdit")
    ]
    for (i, example) in examples.enumerated() {
        w.text(example.0, age: Double(180 + i * 380), source: (example.1, example.2))
    }
    for (i, url) in ["developer.apple.com/documentation/appkit", "swift.org/documentation/",
                     "www.figma.com/community", "github.com/apple/swift", s.museum,
                     "www.openstreetmap.org/", s.support].enumerated() {
        w.link("https://" + url, age: Double(120 * (i + 1)), pinned: i == 2)
    }
    for i in 0..<16 { autoreleasepool { addLandscape(w, index: i, app: s.preview) } }
    return id
}

@MainActor
func designTests() {
    suite("Arayüz")
    test("özel kısayollar alt satıra sığar, seçim ve önizleme eşleşir") {
        let rig = PanelRig(), p = rig.panel
        let id = rig.world.text("ilk")
        rig.world.text("diğer", age: 400)
        rig.open()
        for (index, action) in ShortcutAction.allCases.filter({ !$0.isGlobal }).enumerated() {
            let key = [kVK_F12, kVK_F11, kVK_F10, kVK_F9, kVK_F8, kVK_F7, kVK_F6][index]
            let combo = KeyCombo(key, [.option, .control, .shift, .command])
            expect(rig.world.shortcuts.set(combo, for: action) == nil, action.label)
        }
        rig.settle()
        expectEqual(p.footer.lines().count, 2, "özel tuşlar")
        expectEqual(p.footer.frame.height, 52, "iki satırın tamamı")
        expectEqual(p.footer.lines().flatMap { $0 }, p.footer.chips, "her tuş gösterilmeli")
        p.pinItemButton.performClick(nil)
        expect(rig.world.store.row(id)?.pinned == true, "önizlemeden sabitleme")
        p.copyButton.performClick(nil)
        expect(rig.activations.last?.id == id && rig.activations.last?.paste == false, "önizlemeden kopyalama")
    }

    test("gövde metninin kontrastı açık, koyu ve yüksek kontrastlı temalarda en az 4,5") {
        let systemContrast = Design.increaseContrast
        defer { Design.increaseContrast = systemContrast }
        for name in [NSAppearance.Name.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua] {
            let high = name == .accessibilityHighContrastAqua || name == .accessibilityHighContrastDarkAqua
            Design.increaseContrast = { high }
            let appearance = try require(NSAppearance(named: name), "tema")
            appearance.performAsCurrentDrawingAppearance {
                func luminance(_ color: NSColor) -> CGFloat {
                    let rgb = color.usingColorSpace(.sRGB)!
                    func linear(_ channel: CGFloat) -> CGFloat {
                        channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
                    }
                    return 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent)
                        + 0.0722 * linear(rgb.blueComponent)
                }
                if high {
                    let ink = luminance(Design.ink)
                    expect(ink < 0.001 || ink > 0.999, "yüksek kontrast renkleri etkinleşmeli")
                }
                let pairs: [(NSColor, NSColor)] = [
                    (Design.ink, Design.paper), (Design.ink, Design.canvas), (Design.muted, Design.paper),
                    (Design.muted, Design.keycap), (Design.muted, Design.canvas), (Design.muted, Design.hover),
                    (Design.accent, Design.tint), (Design.accent, Design.canvas), (.white, Design.selection),
                    (Design.warning, Design.caution), (Design.warning, Design.canvas), (Design.danger, Design.paper),
                    (Design.success, Design.paper)
                ]
                for (foreground, background) in pairs {
                    let a = luminance(foreground), b = luminance(background)
                    let ratio = (max(a, b) + 0.05) / (min(a, b) + 0.05)
                    expect(ratio >= 4.5, "\(name) \(ratio) \(foreground) \(background)")
                }
            }
        }
    }

    // README'deki dört panel görüntüsü: `Tools/readme-images.sh`.
    if let folder = environment["CLIPANDA_README_SHOTS"] {
        test("README görselleri") {
            for language in [LanguageChoice.english, .turkish] {
                for dark in [false, true] {
                    let rig = PanelRig(), p = rig.panel
                    Localization.choose(language, prefs: rig.world.prefs)
                    p.window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                    let id = populate(rig.world, Samples.of(Localization.current))
                    rig.open()
                    expect(p.tab == 0 && rig.selectedID == id && p.selectedRow?.hasRTF == true, "biçimli öğe seçili")
                    saveShot(p.effect, "panel-\(dark ? "dark" : "light")-\(language.rawValue)", into: folder)
                    p.closeImmediately()
                }
            }
        }
    }

    guard let folder = environment["CLIPANDA_TEST_SHOTS"] else { return }
    test("uygulama simgesinin dört boyutu ve menü çubuğu şablonu") {
        try saveIconSheet(root: environment["CLIPANDA_ROOT"]!, folder: folder)
    }
    for (language, dark) in [(LanguageChoice.turkish, false), (.turkish, true), (.english, false), (.english, true)] {
        // Türkçe görüntüler eski adlarıyla, İngilizceler "-en" ekiyle yazılır.
        let mode = (dark ? "koyu" : "acik") + (language == .english ? "-en" : "")
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        test("geçmiş ve pencereler (\(mode))") {
            let rig = PanelRig(), p = rig.panel, w = rig.world
            Localization.choose(language, prefs: w.prefs)
            let s = Samples.of(Localization.current)
            p.window.appearance = appearance
            rig.open()
            rig.shot("bos-\(mode)")
            p.togglePinnedFilter()
            rig.shot("sabit-bos-\(mode)")
            p.empty.reset.performClick(nil)
            expect(!p.pinnedOnly, "süzgeci kaldır")
            p.closeImmediately()
            let id = populate(w, s)
            rig.open()
            rig.shot("metin-\(mode)")
            // Genel metin işareti, kaynak uygulamasının yerini sessizce almasın.
            var sources = Set<String>()
            for (index, row) in p.rows.prefix(8).enumerated() {
                let cell = try require(p.table.view(atColumn: 0, row: index, makeIfNecessary: false) as? RowView, "satır")
                let icon = try require(p.appIcon(for: row), row.app ?? "kaynak")
                expect(cell.icon.image === icon, "kaynak simgesi görünmeli")
                if let id = row.appID { sources.insert(id) }
            }
            expectEqual(sources.count, 6, "ilk sekiz satırdaki farklı uygulama sayısı")
            let systemContrast = Design.increaseContrast
            Design.increaseContrast = { true }
            p.window.appearance = NSAppearance(named: dark ? .accessibilityHighContrastDarkAqua : .accessibilityHighContrastAqua)
            rig.shot("kontrast-\(mode)")
            Design.increaseContrast = systemContrast
            p.window.appearance = appearance
            p.selectIndex(8)
            rig.shot("uzun-\(mode)")
            p.selectIndex(0)
            rig.delete()
            rig.shot("silme-onayi-\(mode)")
            rig.delete()
            rig.shot("geri-al-\(mode)")
            p.undoButton.performClick(nil)
            expectEqual(p.rows.count, 9, "düğmeyle geri al")
            rig.shot("geri-alindi-\(mode)")
            p.closeImmediately()
            rig.open()
            p.togglePinnedFilter()
            rig.shot("sabit-\(mode)")
            p.togglePinnedFilter()
            p.selectTab(1)
            rig.shot("gorseller-\(mode)")
            p.selectIndex(13)
            expect(rig.selectionIsVisible, "seçili görsel")
            rig.shot("izgara-kaydirilmis-\(mode)")
            p.selectTab(2)
            rig.shot("link-\(mode)")
            p.selectTab(0)
            rig.search(s.search)
            rig.shot("arama-\(mode)")
            rig.search(s.noMatch)
            rig.shot("sonucsuz-\(mode)")
            p.empty.reset.performClick(nil)
            expect(p.appliedQuery.isEmpty, "aramayı temizle")
            p.needsAccessibility = { true }
            p.closeImmediately()
            rig.open()
            rig.shot("izin-\(mode)")
            p.closeImmediately()

            let desk = Desk()
            desk.trusted = false
            let settings = Settings(store: w.store, watcher: w.watcher, prefs: w.prefs,
                                    shortcuts: w.shortcuts, paster: desk.paster(w))
            settings.loginState = { .off }
            let plist = URL(fileURLWithPath: environment["CLIPANDA_ROOT"]! + "/Resources/Info.plist")
            let properties = try PropertyListSerialization.propertyList(from: Data(contentsOf: plist), format: nil)
            settings.version = (properties as? [String: Any])?["CFBundleShortVersionString"] as? String
            defer { withExtendedLifetime(desk) {} }
            for tab in Settings.Tab.allCases {
                let window = settings.prepare(tab: tab)
                window.appearance = appearance
                window.toolbar?.validateVisibleItems()
                pump(0.3)
                let frame = try require(window.contentView?.superview, "ayar penceresi")
                saveShot(frame, "ayarlar-\(tab.rawValue)-\(mode)")
                if tab == .shortcuts {
                    let size = window.frame.size
                    w.shortcuts.setGlobalError(GlobalShortcut.failureMessage)
                    window.setFrame(NSRect(origin: window.frame.origin, size: window.minSize), display: false)
                    pump()
                    let tabs = try require(window.contentView as? NSTabView, "sekmeler")
                    let scroll = try require(tabs.selectedTabViewItem?.view as? NSScrollView, "kaydırma alanı")
                    let document = try require(scroll.documentView, "ayarlar")
                    expect(document.bounds.height > scroll.contentSize.height, "küçük pencere kaydırılmalı")
                    document.scrollToVisible(NSRect(x: 0, y: document.bounds.maxY - 1, width: 1, height: 1))
                    expect(scroll.documentVisibleRect.maxY >= document.bounds.maxY - 1, "son satıra ulaşılmalı")
                    window.setFrame(NSRect(origin: window.frame.origin, size: size), display: false)
                    w.shortcuts.setGlobalError(nil)
                }
                if tab == .about { window.close() }
            }
            let editor = Editor(store: w.store, id: id, text: s.meeting)
            editor.window.appearance = appearance
            pump()
            saveShot(try require(editor.window.contentView?.superview, "düzenleme penceresi"), "duzenleyici-\(mode)")
            editor.window.close()
        }
    }
}

/// Farklı oranlarda, dış kaynak gerektirmeyen deneme görselleri.
@MainActor
private func addLandscape(_ world: World, index: Int, app: String) {
    let (width, height) = [(720, 480), (480, 660), (512, 512), (800, 340)][index % 4]
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.scaleBy(x: CGFloat(width), y: CGFloat(height))
    let hue = CGFloat((index * 37 + 59) % 100) / 100
    func paint(_ saturation: CGFloat, _ brightness: CGFloat) {
        ctx.setFillColor(NSColor(calibratedHue: hue, saturation: saturation, brightness: brightness, alpha: 1).cgColor)
    }
    paint(0.32, 0.98)
    ctx.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
    ctx.setFillColor(Design.rgb(0xffedbb).cgColor)
    let r = CGFloat(height) / CGFloat(width) * 0.23
    ctx.fillEllipse(in: CGRect(x: index % 2 == 0 ? 0.65 - r / 2 : 0.26, y: 0.55, width: r, height: 0.23))
    for i in 0...2 {
        paint(0.45 + CGFloat(i) * 0.12, 0.78 - CGFloat(i) * 0.22)
        let x = CGFloat((index * 21 + i * 47) % 100) / 100
        ctx.fillEllipse(in: CGRect(x: x - 0.94, y: -0.78 - CGFloat(i) * 0.14,
                                   width: 1.88, height: 1.4))
    }
    let png = NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
    let id = world.store.add(kind: .image, text: nil, preview: "\(width)×\(height)", fold: "gorsel",
        hash: Store.hash(png), app: app, appID: "com.apple.Preview", png: png,
        at: Date().addingTimeInterval(-Double(100 + 60 * index)))
    if index == 4, let id { world.store.setPinned(id, true) }
}
