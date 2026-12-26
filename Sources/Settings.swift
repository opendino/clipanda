import AppKit
import Carbon

/// Ayarlar penceresi. Yalnızca açıkken bellekte tutulur; kapanınca `onClose` ile
/// sahibine haber verir.
@MainActor
final class Settings: NSObject, NSWindowDelegate, NSToolbarDelegate {
    var onClose: (() -> Void)?

    private let store: Store
    private let watcher: Watcher
    private let prefs: Prefs
    private let shortcuts: Shortcuts
    private let paster: Paster

    private var window: NSWindow?
    private let navigation = NSToolbarItem.Identifier("settings.tabs")
    private var buttons: [Tab: PillButton] = [:]
    private var tabs: NSTabView?
    private var shortcutsObserver: NSObjectProtocol?
    private var keyMonitor: Any?
    private var memoryTimer: Timer?
    private var recordingAction: ShortcutAction?

    private var recorders: [ShortcutAction: ShortcutRecorder] = [:]
    private var errorLabels: [ShortcutAction: NSTextField] = [:]
    /// Metin değil neden saklanır: dil değişince satırdaki ileti de çevrilir.
    private var shortcutErrors: [ShortcutAction: Reason] = [:]
    private var axStatusLabel: NSTextField?
    private var axButton: NSButton?
    private var memoryLabel: NSTextField?
    private var sizePopup: NSPopUpButton?
    private var autoBox: NSSwitch?
    var version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    var loginState: () -> NSControl.StateValue = { LoginItem.state }
    private var loginBox: NSSwitch?
    private var loginNote: NSTextField?
    private var pauseBox: NSSwitch?
    private var languagePopup: NSPopUpButton?
    private var pinnedPopup: NSPopUpButton?

    static let sizes = [100, 250, 500, 1000, 2000]

    enum Tab: String, CaseIterable {
        case general
        case shortcuts
        case about

        var title: String {
            switch self {
            case .general: return L("Genel", "General")
            case .shortcuts: return L("Kısayollar", "Shortcuts")
            case .about: return L("Hakkında", "About")
            }
        }

        var symbol: String {
            switch self {
            case .general: return "gearshape"
            case .shortcuts: return "keyboard"
            case .about: return "info.circle"
            }
        }

        var identifier: NSToolbarItem.Identifier { NSToolbarItem.Identifier(rawValue) }
    }

    init(store: Store, watcher: Watcher, prefs: Prefs, shortcuts: Shortcuts, paster: Paster) {
        self.store = store
        self.watcher = watcher
        self.prefs = prefs
        self.shortcuts = shortcuts
        self.paster = paster
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(languageDidChange),
                                               name: Localization.didChange, object: nil)
    }

    func show(tab: Tab? = nil) {
        prepare(tab: tab).makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func prepare(tab: Tab?) -> NSWindow {
        if window == nil { buildWindow() }
        if let tab { select(tab) }
        refreshGeneral()
        refreshAccessibility()
        refreshShortcuts()
        updateMemory()
        return window!
    }

    // MARK: - Window / toolbar

    private func buildWindow() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 560),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable],
                         backing: .buffered, defer: false)
        w.title = Self.windowTitle
        w.backgroundColor = Design.canvas
        w.titleVisibility = .hidden
        w.toolbarStyle = .unified
        w.minSize = NSSize(width: 480, height: 360)
        w.isReleasedWhenClosed = false
        w.delegate = self

        let tabView = NSTabView(frame: NSRect(x: 0, y: 0, width: 560, height: 560))
        tabView.tabPosition = .none
        tabView.tabViewBorderType = .none
        tabView.drawsBackground = false
        tabView.autoresizingMask = [.width, .height]
        for tab in Tab.allCases {
            let item = NSTabViewItem(identifier: tab.identifier)
            item.label = tab.title
            item.view = scrolled(pane(for: tab))
            tabView.addTabViewItem(item)
        }
        w.contentView = tabView
        tabs = tabView

        let tool = NSToolbar(identifier: "settings.toolbar")
        tool.delegate = self
        tool.displayMode = .iconOnly
        tool.sizeMode = .regular
        tool.allowsUserCustomization = false
        tool.autosavesConfiguration = false
        tool.centeredItemIdentifiers = [navigation]
        w.toolbar = tool
        w.setContentSize(NSSize(width: 560, height: 560)) // Genel sekmesi kaydırmadan sığar
        window = w

        shortcutsObserver = NotificationCenter.default.addObserver(
            forName: Shortcuts.didChange, object: shortcuts, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshShortcuts() }
        }
        startMemoryUpdates()
        w.center()
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard itemIdentifier == navigation else { return nil }
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        item.label = L("Ayarlar", "Settings")
        let group = ToolbarTabs()
        item.isBordered = false
        group.spacing = Design.unit
        for tab in Tab.allCases {
            let button = PillButton(symbol: tab.symbol, title: tab.title, showsCount: false)
            button.selected = tabs?.selectedTabViewItem?.identifier as? NSToolbarItem.Identifier == tab.identifier
            button.onTap = { [weak self] in self?.select(tab) }
            group.addArrangedSubview(button)
            buttons[tab] = button
        }
        group.frame.size = group.fittingSize
        item.view = group
        return item
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [navigation] }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [navigation] }

    private func select(_ tab: Tab) {
        guard let index = Tab.allCases.firstIndex(of: tab) else { return }
        stopRecording()
        tabs?.selectTabViewItem(at: index)
        for (id, button) in buttons { button.selected = id == tab }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        refreshGeneral()
        refreshAccessibility()
    }

    func windowWillClose(_ notification: Notification) {
        stopRecording()
        memoryTimer?.invalidate()
        memoryTimer = nil
        if let observer = shortcutsObserver {
            NotificationCenter.default.removeObserver(observer)
            shortcutsObserver = nil
        }
        recorders.removeAll()
        errorLabels.removeAll()
        shortcutErrors.removeAll()
        axStatusLabel = nil
        axButton = nil
        memoryLabel = nil
        sizePopup = nil
        autoBox = nil
        loginBox = nil
        loginNote = nil
        pauseBox = nil
        languagePopup = nil
        pinnedPopup = nil
        tabs = nil
        buttons.removeAll()
        window = nil

        let callback = onClose
        onClose = nil
        callback?()
    }

    // MARK: - Language

    private static var windowTitle: String { L("\(Branding.name) Ayarları", "\(Branding.name) Settings") }

    /// Açık pencere yerinde yeniden kurulur; seçili sekme ve kaydırma konumu korunur.
    @objc private func languageDidChange() {
        guard let window, let tabs else { return }
        stopRecording()
        window.title = Self.windowTitle
        recorders.removeAll()
        errorLabels.removeAll()
        for (tab, item) in zip(Tab.allCases, tabs.tabViewItems) {
            let offset = (item.view as? NSScrollView)?.contentView.bounds.origin
            let scroll = scrolled(pane(for: tab))
            item.label = tab.title
            item.view = scroll
            if let offset {
                scroll.layoutSubtreeIfNeeded()
                scroll.contentView.scroll(to: offset)
                scroll.reflectScrolledClipView(scroll.contentView)
            }
        }
        // Araç çubuğu öğesi yeni adlarla ve yeni genişlikte baştan kurulur.
        if let toolbar = window.toolbar, !toolbar.items.isEmpty {
            buttons.removeAll()
            toolbar.removeItem(at: 0)
            toolbar.insertItem(withItemIdentifier: navigation, at: 0)
        }
        refreshGeneral()
        refreshAccessibility()
        refreshShortcuts()
        updateMemory()
    }

    // MARK: - Panes

    private func pane(for tab: Tab) -> NSView {
        switch tab {
        case .general: return generalPane()
        case .shortcuts: return shortcutsPane()
        case .about: return aboutPane()
        }
    }

    private func generalPane() -> NSView {
        let size = NSPopUpButton(frame: .zero, pullsDown: false)
        size.addItems(withTitles: Self.sizes.map { L("\($0) öğe", plural($0, "item")) })
        sizePopup = size
        size.target = self
        size.action = #selector(historySizeChanged(_:))
        // İngilizce "2000 items" 110 puntoya sığmaz.
        size.widthAnchor.constraint(equalToConstant: Localization.current == .turkish ? 110 : 120).isActive = true

        let auto = toggle()
        autoBox = auto
        auto.action = #selector(autoPasteChanged(_:))
        auto.toolTip = L("Otomatik yapıştır", "Paste automatically")

        let axStatus = smallLabel("", color: Design.muted)
        let axAllow = button(L("İzin ver…", "Allow…"), action: #selector(askAccessibility))
        axStatusLabel = axStatus
        axButton = axAllow
        let axControls = NSStackView(views: [axStatus, axAllow])
        axControls.orientation = .horizontal
        axControls.alignment = .centerY
        axControls.spacing = Design.gap
        axControls.setHuggingPriority(.required, for: .horizontal)

        let login = toggle()
        loginBox = login
        login.action = #selector(loginChanged(_:))
        login.setAccessibilityLabel(L("Girişte başlat", "Open at login"))
        let pending = smallLabel(L("Onay bekliyor", "Waiting for approval"), color: Design.warning)
        loginNote = pending
        let loginControls = NSStackView(views: [pending, login])
        loginControls.alignment = .centerY
        loginControls.setHuggingPriority(.required, for: .horizontal)

        let pause = toggle()
        pauseBox = pause
        pause.action = #selector(pauseChanged(_:))
        pause.toolTip = L("Kaydetmeyi duraklat", "Pause recording")

        let position = NSPopUpButton(frame: .zero, pullsDown: false)
        position.addItems(withTitles: [L("İmleç yanı", "Near the pointer"), L("Ekran ortası", "Center of screen")])
        position.selectItem(at: prefs.panelPosition == 1 ? 1 : 0)
        position.target = self
        position.action = #selector(panelPositionChanged(_:))
        position.widthAnchor.constraint(equalToConstant: 150).isActive = true

        let language = NSPopUpButton(frame: .zero, pullsDown: false)
        // Dil adları kendi dilinde yazılır: yanlış seçen geri dönebilsin.
        language.addItems(withTitles: [L("Sistem", "System"), "Türkçe", "English"])
        language.selectItem(at: LanguageChoice.allCases.firstIndex(of: prefs.language) ?? 0)
        language.target = self
        language.action = #selector(languageChanged(_:))
        language.widthAnchor.constraint(equalToConstant: 150).isActive = true
        languagePopup = language

        let pinnedChoice = NSPopUpButton(frame: .zero, pullsDown: false)
        pinnedChoice.addItems(withTitles: [L("Her seferinde sor", "Ask every time"), L("Koru", "Keep"), L("Sil", "Delete")])
        pinnedChoice.target = self
        pinnedChoice.action = #selector(pinnedChoiceChanged(_:))
        pinnedChoice.widthAnchor.constraint(equalToConstant: 160).isActive = true
        pinnedPopup = pinnedChoice

        let clear = button(L("Geçmişi temizle…", "Clear History…"), action: #selector(clearHistory))

        clear.hasDestructiveAction = true
        let paste = group([
            settingRow(L("Otomatik yapıştır", "Paste automatically"), auto, "doc.on.clipboard"),
            settingRow(L("Erişilebilirlik", "Accessibility"), axControls, "accessibility")
        ])
        let behavior = group([
            settingRow(L("Panel konumu", "Panel position"), position, "rectangle.on.rectangle"),
            settingRow(L("Girişte başlat", "Open at login"), loginControls, "power"),
            settingRow("Dil / Language", language, "globe")
        ])
        let history = group([
            settingRow(L("Geçmiş boyutu", "History size"), size, "clock.arrow.circlepath"),
            settingRow(L("Kaydetmeyi duraklat", "Pause recording"), pause, "pause.circle"),
            settingRow(L("Temizlerken sabitlenenler", "Pinned items when clearing"), pinnedChoice, "pin"),
            settingRow(L("Temizleme geri alınamaz.", "Clearing can’t be undone."), clear, "trash", note: true)
        ])
        return paddedStack([section(L("Yapıştırma", "Pasting"), paste),
                            section(L("Panel ve başlangıç", "Panel and startup"), behavior),
                            section(L("Geçmiş", "History"), history)], spacing: 18)
    }

    private func shortcutsPane() -> NSView {
        let intro = smallLabel(L("Kutuya tıklayıp tuşlara basın. Esc iptal eder, ⌫ kısayolu siler.",
                                 "Click a box and press the keys. Esc cancels, ⌫ removes the shortcut."),
                               color: Design.muted)
        let global = group([shortcutRow(.globalShow)])
        let local = group(ShortcutAction.allCases.filter { !$0.isGlobal }.map(shortcutRow))
        return paddedStack([section(L("Tüm uygulamalarda", "In all apps"), global),
                            section(L("Panel açıkken", "While the panel is open"), local), intro],
                           spacing: Design.margin)
    }

    private func shortcutRow(_ action: ShortcutAction) -> NSView {
        let name = label(action.label)
        name.setContentHuggingPriority(.defaultLow - 10, for: .horizontal)
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let recorder = ShortcutRecorder(action: action, combo: shortcuts.combo(action))
        recorder.onPress = { [weak self, weak recorder] in
            guard let recorder else { return }
            self?.recorderPressed(recorder)
        }
        recorder.widthAnchor.constraint(equalToConstant: 130).isActive = true
        recorder.heightAnchor.constraint(equalToConstant: 26).isActive = true
        recorders[action] = recorder

        let reset = button(L("Varsayılan", "Default"), action: #selector(resetShortcut(_:)))
        reset.isBordered = false
        reset.contentTintColor = Design.accent
        reset.setAccessibilityLabel(L("\(action.label) için varsayılana dön",
                                      "Restore the default for \(action.label)"))
        reset.identifier = NSUserInterfaceItemIdentifier(action.rawValue)
        reset.setContentCompressionResistancePriority(.required, for: .horizontal)

        let line = NSStackView(views: [name, recorder, reset])
        line.orientation = .horizontal
        line.alignment = .centerY
        line.spacing = 10
        line.distribution = .fill

        let error = smallLabel("", color: Design.danger)
        error.isHidden = true
        error.preferredMaxLayoutWidth = 370
        errorLabels[action] = error

        var parts: [NSView] = [line, error]
        if action.isGlobal {
            parts.append(smallLabel(L("En az ⌘, ⌃ veya ⌥ içermeli. ⌫ ile kapatılır.",
                                      "Must include ⌘, ⌃ or ⌥. Press ⌫ to turn it off."), color: Design.muted))
        }
        return verticalStack(parts, spacing: Design.unit)
    }

    private func aboutPane() -> NSView {
        let logo = NSImageView()
        logo.image = Branding.headerIcon(size: 124)
        logo.imageScaling = .scaleProportionallyUpOrDown
        logo.heightAnchor.constraint(equalToConstant: 124).isActive = true
        let title = label(Branding.name, font: Design.display)
        let subtitle = label(L("Hafif pano yöneticisi", "Lightweight clipboard manager"), color: Design.muted)
        title.alignment = .center
        subtitle.alignment = .center
        let identity = verticalStack([logo, title, subtitle], spacing: Design.unit)
        identity.edgeInsets = NSEdgeInsets(top: 28, left: 0, bottom: 12, right: 0)
        let memory = label("", font: Design.strong)
        memoryLabel = memory
        let facts = group([
            settingRow(L("Sürüm", "Version"),
                       label(version ?? L("Yerel derleme", "Local build"), font: Design.strong), "tag"),
            settingRow(L("Bellek kullanımı", "Memory usage"), memory, "memorychip")
        ])
        return paddedStack([identity, facts], spacing: 24)
    }

    // MARK: - General actions

    @objc private func historySizeChanged(_ sender: NSPopUpButton) {
        guard Self.sizes.indices.contains(sender.indexOfSelectedItem) else { return }
        HistoryActions.changeSize(to: Self.sizes[sender.indexOfSelectedItem], store: store, prefs: prefs)
        refreshGeneral() // vazgeçildiyse eski değer geri gelir
    }

    @objc private func autoPasteChanged(_ sender: NSSwitch) {
        prefs.autoPaste = sender.state == .on
        if paster.needsAccessibility { paster.promptForAccess() }
    }

    @objc private func askAccessibility() {
        paster.requestAccessibility()
        refreshAccessibility()
    }

    @objc private func loginChanged(_ sender: NSSwitch) {
        LoginItem.set(LoginItem.state != .on)
        refreshGeneral()
    }

    @objc private func pauseChanged(_ sender: NSSwitch) {
        watcher.paused = sender.state == .on
        prefs.paused = watcher.paused
    }

    @objc private func panelPositionChanged(_ sender: NSPopUpButton) {
        prefs.panelPosition = sender.indexOfSelectedItem == 1 ? 1 : 0
    }

    @objc private func languageChanged(_ sender: NSPopUpButton) {
        guard LanguageChoice.allCases.indices.contains(sender.indexOfSelectedItem) else { return }
        Localization.choose(LanguageChoice.allCases[sender.indexOfSelectedItem], prefs: prefs)
    }

    @objc private func pinnedChoiceChanged(_ sender: NSPopUpButton) {
        guard PinnedOnClear.allCases.indices.contains(sender.indexOfSelectedItem) else { return }
        prefs.pinnedOnClear = PinnedOnClear.allCases[sender.indexOfSelectedItem]
    }

    @objc private func clearHistory() {
        HistoryActions.clear(store: store, prefs: prefs, watcher: watcher)
    }

    /// Menüden de değişebilen ayarlar pencereye yansıtılır.
    private func refreshGeneral() {
        sizePopup?.selectItem(at: Self.sizes.firstIndex(of: prefs.historySize) ?? 2)
        autoBox?.state = prefs.autoPaste ? .on : .off
        let state = loginState()
        loginNote?.isHidden = state != .mixed
        loginBox?.state = state == .on ? .on : .off
        loginBox?.toolTip = state == .mixed
            ? L("Sistem Ayarları’nda onay bekliyor", "Waiting for approval in System Settings")
            : L("Girişte başlat", "Open at login")
        pauseBox?.state = watcher.paused ? .on : .off
        pinnedPopup?.selectItem(at: PinnedOnClear.allCases.firstIndex(of: prefs.pinnedOnClear) ?? 0)
    }

    private func refreshAccessibility() {
        let trusted = paster.isTrusted()
        axStatusLabel?.stringValue = trusted ? L("İzin verildi", "Allowed") : L("İzin gerekli", "Permission needed")
        axStatusLabel?.textColor = trusted ? Design.success : Design.warning
        axButton?.isHidden = trusted
    }

    // MARK: - Shortcut recording

    @objc private func resetShortcut(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue,
              let action = ShortcutAction(rawValue: raw) else { return }
        stopRecording()
        assign(action.defaultCombo, to: action)
    }

    private func assign(_ combo: KeyCombo, to action: ShortcutAction) {
        shortcutErrors[action] = shortcuts.refusal(combo, for: action)
        shortcuts.set(combo, for: action) // reddedilen kombinasyon kaydedilmez
        refreshShortcuts()
    }

    private func refreshShortcuts() {
        for action in ShortcutAction.allCases {
            recorders[action]?.combo = shortcuts.combo(action)
            var message = shortcutErrors[action]?()
            if message == nil, action.isGlobal { message = shortcuts.globalRegistrationError }
            errorLabels[action]?.stringValue = message ?? ""
            errorLabels[action]?.isHidden = message == nil
        }
    }

    private func stopRecording() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        recordingAction = nil
        for recorder in recorders.values { recorder.isRecording = false }
    }

    private func recordingKey(keyCode: UInt16, rawFlags: UInt) -> Bool {
        guard let action = recordingAction, window?.isKeyWindow == true else { return false }
        let flags = KeyCombo.normalized(NSEvent.ModifierFlags(rawValue: rawFlags))
        if keyCode == UInt16(kVK_Escape) {
            stopRecording()
            return true
        }
        if keyCode == UInt16(kVK_Delete) && flags.isEmpty {
            stopRecording()
            assign(.none, to: action)
            return true
        }
        let combo = KeyCombo(keyCode: keyCode, modifiers: rawFlags)
        stopRecording()
        assign(combo, to: action)
        return true
    }

    private func recorderPressed(_ recorder: ShortcutRecorder) {
        if recordingAction == recorder.action {
            stopRecording()
            return
        }
        stopRecording()
        recordingAction = recorder.action
        for (action, item) in recorders { item.isRecording = action == recorder.action }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            let keyCode = UInt16(event.keyCode)
            let rawFlags = event.modifierFlags.rawValue
            let consumed = MainActor.assumeIsolated { self.recordingKey(keyCode: keyCode, rawFlags: rawFlags) }
            return consumed ? nil : event
        }
    }

    // MARK: - About / memory

    private func startMemoryUpdates() {
        updateMemory()
        memoryTimer?.invalidate()
        memoryTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.updateMemory()
                self?.refreshAccessibility() // izin verildiği an görünsün
            }
        }
    }

    private func updateMemory() {
        let mb = Self.footprintMB()
        memoryLabel?.stringValue = String(format: "%.1f MB", locale: Localization.current.locale, mb)
    }

    private static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { ints in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), ints, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        return Double(info.phys_footprint) / 1_048_576.0
    }

    // MARK: - View builders

    private func label(_ text: String, font: NSFont = Design.body, color: NSColor = Design.ink) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: text)
        field.font = font
        field.textColor = color
        field.isSelectable = false
        field.translatesAutoresizingMaskIntoConstraints = false
        return field
    }

    private func smallLabel(_ text: String, color: NSColor) -> NSTextField {
        label(text, font: Design.caption, color: color)
    }

    private func toggle() -> NSSwitch {
        let toggle = NSSwitch()
        toggle.target = self
        toggle.controlSize = .small
        return toggle
    }

    private func button(_ title: String, action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.bezelStyle = .rounded
        button.font = Design.caption
        return button
    }

    private func settingRow(_ title: String, _ control: NSView, _ symbol: String, note: Bool = false) -> NSView {
        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        icon.contentTintColor = note ? Design.muted : Design.accent
        icon.widthAnchor.constraint(equalToConstant: 18).isActive = true
        if control is NSSwitch || control is NSPopUpButton { control.setAccessibilityLabel(title) }
        let name = label(title, font: note ? Design.caption : Design.body, color: note ? Design.muted : Design.ink)
        name.setContentHuggingPriority(.defaultLow - 10, for: .horizontal)
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        control.setContentHuggingPriority(.required, for: .horizontal)
        let row = NSStackView(views: [icon, name, control])
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: 26).isActive = true
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 12
        row.distribution = .fill
        return row
    }

    private func verticalStack(_ views: [NSView], spacing: CGFloat) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        for view in views where !view.isHidden {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        stack.spacing = spacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }

    private func paddedStack(_ views: [NSView], spacing: CGFloat) -> NSView {
        let stack = verticalStack(views, spacing: spacing)
        let inset = NSView()
        inset.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: inset.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: inset.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: inset.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(equalTo: inset.bottomAnchor, constant: -20)
        ])
        return inset
    }

    private func section(_ title: String, _ content: NSView) -> NSStackView {
        verticalStack([label(title, font: Design.strong), content], spacing: Design.gap)
    }

    private func group(_ rows: [NSView]) -> NSView {
        let box = Surface(Design.paper, radius: Design.cardRadius, stroke: Design.line)
        var children: [NSView] = []
        for row in rows {
            if !children.isEmpty {
                let rule = Surface(Design.line)
                rule.heightAnchor.constraint(equalToConstant: 1).isActive = true
                children.append(rule)
            }
            children.append(row)
        }
        let content = verticalStack(children, spacing: Design.gap)
        box.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: Design.margin),
            content.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -Design.margin),
            content.topAnchor.constraint(equalTo: box.topAnchor, constant: Design.inset),
            content.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -Design.inset),
        ])
        return box
    }

    private func scrolled(_ content: NSView) -> NSScrollView {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 560, height: 560))
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.autoresizingMask = [.width, .height]

        let document = SettingsDocument()
        document.translatesAutoresizingMaskIntoConstraints = false
        content.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            content.topAnchor.constraint(equalTo: document.topAnchor),
            content.bottomAnchor.constraint(equalTo: document.bottomAnchor),
        ])
        scroll.documentView = document
        NSLayoutConstraint.activate([
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
        ])
        return scroll
    }
}

// MARK: - Shortcut recorder


@MainActor
private final class ShortcutRecorder: NSView {
    let action: ShortcutAction
    var combo: KeyCombo { didSet { refresh() } }
    var isRecording = false { didSet { refresh() } }
    var onPress: (() -> Void)?

    init(action: ShortcutAction, combo: KeyCombo) {
        self.action = action
        self.combo = combo
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(action.label)
        refresh()
    }

    private func refresh() {
        needsDisplay = true
        setAccessibilityValue(isRecording ? Self.prompt : combo.display)
    }

    private static var prompt: String { L("Tuşlara basın…", "Press keys…") }

    override var acceptsFirstResponder: Bool { true }
    override func accessibilityPerformPress() -> Bool { onPress?(); return true }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == kVK_Space || event.keyCode == kVK_Return { onPress?() }
        else { super.keyDown(with: event) }
    }

    override func becomeFirstResponder() -> Bool {
        needsDisplay = true
        return true
    }

    override func resignFirstResponder() -> Bool {
        needsDisplay = true
        return true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) kullanılmıyor") }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: Design.keyRadius, yRadius: Design.keyRadius)
        if isRecording {
            Design.tint.setFill()
        } else {
            Design.canvas.setFill()
        }
        path.fill()
        (isRecording || window?.firstResponder === self ? Design.accent : Design.line).setStroke()
        path.lineWidth = isRecording ? 2 : 1
        path.stroke()

        let text = isRecording ? Self.prompt : combo.display
        let attributes: [NSAttributedString.Key: Any] = [
            .font: Design.strong,
            .foregroundColor: isRecording ? Design.accent : Design.ink,
        ]
        let string = NSAttributedString(string: text, attributes: attributes)
        let origin = NSPoint(x: (bounds.width - string.size().width) / 2,
                             y: (bounds.height - string.size().height) / 2)
        string.draw(at: origin)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        onPress?()
    }
}


private final class ToolbarTabs: NSStackView {
    override func draw(_ dirtyRect: NSRect) {
        Design.paper.setFill()
        let radius = bounds.height / 2
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
    }
}

private final class SettingsDocument: NSView {
    override var isFlipped: Bool { true }
}
