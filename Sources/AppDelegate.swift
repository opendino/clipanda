import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let store: Store
    private let watcher: Watcher
    private let prefs: Prefs
    private let shortcuts: Shortcuts
    private let panel: HistoryPanel
    private let paster: Paster
    private let globalShortcut: GlobalShortcut
    private let menu = NSMenu()
    private var statusItem: NSStatusItem?
    private var settings: Settings?
    private var editor: Editor?
    private var lastRecents: [ClipRow] = []
    private let oldAppGuard = OldAppGuard()
    private var mainMenu: NSMenu?

    override convenience init() { self.init(register: nil) }

    /// `register` yalnız testlerde verilir; verilmezse Carbon'a kaydedilir.
    init(register: ((KeyCombo) -> HotKeyRegistration?)?) {
        let prefs = Prefs.shared
        let shortcuts = Shortcuts.shared
        let store = Store(legacy: LegacyData.standard)
        store.limit = prefs.historySize
        let watcher = Watcher(store: store)
        let panel = HistoryPanel(store: store, prefs: prefs, shortcuts: shortcuts)
        self.prefs = prefs
        self.shortcuts = shortcuts
        self.store = store
        self.watcher = watcher
        self.panel = panel
        paster = Paster(store: store, watcher: watcher, prefs: prefs) { Keyboard.postPaste() }
        globalShortcut = GlobalShortcut(shortcuts: shortcuts, register: register ?? { [weak panel] combo in
            let key = HotKey(combo) { panel?.toggle() }
            return key.registered ? key : nil
        })
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(languageChanged),
                                               name: Localization.didChange, object: nil)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if LegacyData.standard != nil { oldAppGuard.start() }
        watcher.paused = prefs.paused
        installMainMenu()
        installStatusItem()
        watcher.onChange = { [weak self] in self?.panel.refreshIfVisible() }
        watcher.start()

        paster.closePanel = { [weak self] in self?.panel.closeImmediately() }
        paster.isPanelKey = { [weak self] in self?.panel.isKey ?? false }
        paster.startTracking()

        panel.onWillShow = { [weak self] in
            self?.watcher.pollNow()
            self?.paster.rememberFrontApp()
            self?.globalShortcut.retry()
        }
        panel.onActivate = { [weak self] row, plain, paste in
            self?.paster.activate(row, plain: plain, paste: paste)
        }
        panel.onEdit = { [weak self] row in self?.openEditor(row) }
        panel.onOpenSettings = { [weak self] in self?.openSettings() }
        panel.onClearHistory = { [weak self] in self?.clearHistory() }
        panel.needsAccessibility = { [weak self] in self?.paster.needsAccessibility ?? false }
        panel.onRequestAccessibility = { [weak self] in self?.paster.requestAccessibility() }

        NotificationCenter.default.addObserver(self, selector: #selector(shortcutsChanged),
                                               name: Shortcuts.didChange, object: shortcuts)
        globalShortcut.apply()

        if let warning = store.openWarning {
            DispatchQueue.main.async {
                MainActor.assumeIsolated { Alerts.show(L("Geçmiş veritabanı", "History database"), warning) }
            }
        }
    }

    /// Uygulama yeniden açılınca (Finder, Spotlight) panel gösterilir.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        panel.show()
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if let editor, !editor.requestClose() {
            editor.bringToFront()
            return .terminateCancel
        }
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        watcher.stop()
        watcher.drainImages(timeout: 2)
        store.purgeDeleted()
        store.close()
    }

    // MARK: - Status item & menu

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = Branding.menuBarIcon(size: 18)
            button.setAccessibilityLabel(Branding.name)
        }
        menu.delegate = self
        item.menu = menu
        statusItem = item
    }

    func menuNeedsUpdate(_ m: NSMenu) {
        watcher.pollNow()
        paster.rememberFrontApp()
        globalShortcut.retry()
        rebuildMenu()
    }

    private func rebuildMenu() {
        menu.removeAllItems()

        @discardableResult
        func add(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = self
            menu.addItem(item)
            return item
        }

        let combo = shortcuts.combo(.globalShow)
        let show = L("Geçmişi Göster", "Show History")
        add(combo.isEmpty ? show : "\(show) (\(combo.display))", #selector(togglePanel))
        if globalShortcut.isBroken {
            add(L("Kısayol çalışmıyor…", "Shortcut Not Working…"), #selector(openShortcutSettings))
        }
        if paster.needsAccessibility {
            add(L("Otomatik yapıştırma için izin ver…", "Allow Automatic Pasting…"),
                #selector(requestAccessibility))
        }
        menu.addItem(.separator())

        lastRecents = store.recent(10)
        for (i, row) in lastRecents.enumerated() {
            let title = row.kind == .image ? L("Görsel \(row.preview)", "Image \(row.preview)")
                : String(row.title.prefix(50))
            add(title, #selector(recentActivated)).tag = i
        }
        if !lastRecents.isEmpty { menu.addItem(.separator()) }

        add(L("Kaydetmeyi Duraklat", "Pause Recording"), #selector(togglePause)).state = watcher.paused ? .on : .off
        add(L("Otomatik Yapıştır", "Paste Automatically"), #selector(toggleAutoPaste)).state = prefs.autoPaste ? .on : .off

        let sizeSub = NSMenu()
        for s in Settings.sizes {
            let it = NSMenuItem(title: String(s), action: #selector(setSize), keyEquivalent: "")
            it.target = self
            it.tag = s
            it.state = s == prefs.historySize ? .on : .off
            sizeSub.addItem(it)
        }
        let sizeItem = NSMenuItem(title: L("Geçmiş Boyutu", "History Size"), action: nil, keyEquivalent: "")
        sizeItem.submenu = sizeSub
        menu.addItem(sizeItem)

        add(L("Girişte Başlat", "Open at Login"), #selector(toggleLogin)).state = LoginItem.state

        menu.addItem(.separator())
        add(L("Ayarlar…", "Settings…"), #selector(openSettings), key: ",")
        add(L("Geçmişi Temizle…", "Clear History…"), #selector(clearHistory))
        menu.addItem(NSMenuItem(title: L("Çıkış", "Quit \(Branding.name)"),
                                action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    @objc private func togglePanel() { panel.toggle() }

    @objc private func requestAccessibility() { paster.requestAccessibility() }

    @objc private func recentActivated(_ sender: NSMenuItem) {
        guard lastRecents.indices.contains(sender.tag) else { return }
        paster.activate(lastRecents[sender.tag], plain: false, paste: true)
    }

    @objc private func togglePause() {
        watcher.paused.toggle()
        prefs.paused = watcher.paused
    }

    @objc private func toggleAutoPaste() {
        prefs.autoPaste.toggle()
    }

    @objc private func setSize(_ sender: NSMenuItem) {
        if HistoryActions.changeSize(to: sender.tag, store: store, prefs: prefs) {
            panel.refreshIfVisible()
        }
    }

    @objc private func toggleLogin() {
        LoginItem.set(LoginItem.state != .on)
    }

    @objc private func clearHistory() {
        HistoryActions.clear(store: store, prefs: prefs, watcher: watcher)
    }

    // MARK: - Settings

    @objc private func openSettings() { showSettings(tab: nil) }
    @objc private func openShortcutSettings() { showSettings(tab: .shortcuts) }

    private func showSettings(tab: Settings.Tab?) {
        globalShortcut.retry()
        if settings == nil {
            let window = Settings(store: store, watcher: watcher, prefs: prefs,
                                  shortcuts: shortcuts, paster: paster)
            window.onClose = { [weak self] in self?.settings = nil }
            settings = window
        }
        settings?.show(tab: tab)
    }

    @objc private func shortcutsChanged() { globalShortcut.apply() }

    /// Gizli ana menü: pencerelerde ⌘Z/⌘X/⌘C/⌘V/⌘A, ⌘, ve ⌘W çalışması için gerekli.
    func installMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem(title: Branding.name, action: nil, keyEquivalent: "")
        let appSub = NSMenu()
        let prefsItem = NSMenuItem(title: L("Ayarlar…", "Settings…"), action: #selector(openSettings), keyEquivalent: ",")
        prefsItem.target = self
        appSub.addItem(prefsItem)
        appSub.addItem(NSMenuItem(title: L("Kapat", "Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        appSub.addItem(.separator())
        appSub.addItem(NSMenuItem(title: L("Çıkış", "Quit \(Branding.name)"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appItem.submenu = appSub
        main.addItem(appItem)

        let edit = NSMenuItem(title: L("Düzenle", "Edit"), action: nil, keyEquivalent: "")
        let sub = NSMenu(title: L("Düzenle", "Edit"))
        func add(_ title: String, _ selector: Selector, _ key: String) {
            let it = NSMenuItem(title: title, action: selector, keyEquivalent: key)
            it.keyEquivalentModifierMask = .command
            sub.addItem(it)
        }
        add(L("Geri Al", "Undo"), Selector(("undo:")), "z")
        add(L("Yinele", "Redo"), Selector(("redo:")), "Z")
        sub.addItem(.separator())
        add(L("Kes", "Cut"), #selector(NSText.cut(_:)), "x")
        add(L("Kopyala", "Copy"), #selector(NSText.copy(_:)), "c")
        add(L("Yapıştır", "Paste"), #selector(NSText.paste(_:)), "v")
        add(L("Tümünü Seç", "Select All"), #selector(NSText.selectAll(_:)), "a")
        edit.submenu = sub
        main.addItem(edit)
        NSApp.mainMenu = main
        mainMenu = main
    }

    /// Durum menüsü her açılışta yeniden kurulur; ana menü burada yenilenir.
    @objc private func languageChanged() {
        if mainMenu != nil { installMainMenu() }
    }

    // MARK: - Editor

    private func openEditor(_ row: ClipRow) {
        guard row.kind == .text else { return }
        if let open = editor {
            if open.id == row.id {
                open.bringToFront()
                return
            }
            let handler = open.onDone
            open.onDone = nil // yenisi açılacağı için önceki uygulamaya dönülmez
            guard open.requestClose() else {
                open.onDone = handler
                open.bringToFront()
                return
            }
            editor = nil
        }
        // Önceki düzenleyici kaydedilince bu kayıt birleşmiş olabilir; metin sonra okunur.
        guard let text = store.text(row.id) else { return }
        let ed = Editor(store: store, id: row.id, text: text)
        ed.onDone = { [weak self] in
            guard let self else { return }
            self.editor = nil
            self.panel.refreshIfVisible()
            if self.settings == nil, NSApp.isActive { self.paster.reactivatePrevious() }
        }
        editor = ed
        ed.present()
    }
}
