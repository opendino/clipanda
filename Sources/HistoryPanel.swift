import AppKit
import QuartzCore

/// Panelin açılacağı ekran bilgisi.
struct PanelScreen {
    var mouse: NSPoint
    var visibleFrame: NSRect

    static func current() -> PanelScreen {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
            ?? NSScreen.screens.first { $0.frame.insetBy(dx: -1, dy: -1).contains(mouse) }
            ?? NSScreen.main
        return PanelScreen(mouse: mouse, visibleFrame: screen?.visibleFrame ?? .zero)
    }
}

/// Bilgi satırında birkaç saniye görünen ileti.
struct PanelStatus: Equatable {
    let text: String
    let warning: Bool
}

/// Geçmiş paneli: yaşam döngüsü, veri, seçim ve eylemler.
/// Arayüz kurulumu PanelLayout.swift, klavye PanelKeyboard.swift, liste/ızgara/menü PanelLists.swift içindedir.
@MainActor
final class HistoryPanel: NSObject, NSWindowDelegate {
    static let size = NSSize(width: 828, height: 560)
    static let gridColumns = 3

    let store: Store
    let prefs: Prefs
    let shortcuts: Shortcuts
    let window: KeyPanel
    let effect = Surface(Design.paper, radius: Design.panelRadius, stroke: Design.line)

    let header = NSView()
    let settingsButton = NSButton()
    let search = NSSearchField()
    let tabsRow = NSView()
    let tabButtons = [
        PillButton(symbol: "text.alignleft", title: "Metin"),
        PillButton(symbol: "photo", title: "Görseller"),
        PillButton(symbol: "link", title: "Linkler"),
    ]
    let pinButton = PillButton(symbol: "pin.fill", title: "", spoken: "Yalnızca sabitlenenler", role: .checkBox)
    let banner = AccessibilityBanner()
    var bannerConstraints: (shown: NSLayoutConstraint, hidden: NSLayoutConstraint)?

    let listScroll = NSScrollView()
    let table = PanelTableView()
    let gridScroll = NSScrollView()
    let grid = ImageGridView()
    let empty = EmptyStateView()

    let infoLabel = NSTextField(wrappingLabelWithString: "")
    let previewScroll = NSTextView.scrollableTextView()
    var previewText: NSTextView { previewScroll.documentView as! NSTextView }
    let previewImage = NSImageView()
    let footer = KeycapBar()
    let previewBox = Surface(Design.canvas, radius: Design.cardRadius, stroke: Design.line)
    let previewTitle = NSTextField(labelWithString: "")
    let previewSymbol = NSImageView()
    let editButton = NSButton()
    let copyButton = NSButton()
    let pinItemButton = NSButton()
    let detailBar = Surface(Design.canvas, radius: Design.rowRadius)
    let detailIcon = NSImageView()
    let undoButton = NSButton(title: "Geri al", target: nil, action: nil)

    // MARK: State

    private(set) var tab = 0
    private(set) var pinnedOnly = false
    private(set) var rows: [ClipRow] = []
    private(set) var appliedQuery = ""
    private(set) var isClosing = false
    private(set) var status: PanelStatus?
    /// Sabitli öğe silme onayı bekliyor.
    private(set) var pendingDeleteID: Int64?

    let loader = ImageLoader()
    let thumbs = NSCache<NSNumber, NSImage>()
    let appIcons = NSCache<NSString, NSImage>()
    private var previewImageID: Int64?
    private var previewLoad: Operation?
    private var metaText = ""
    private var lastPinned: Bool?
    private var isReloading = false
    private var closeGeneration = 0
    private var searchWork: DispatchWorkItem?
    private var statusWork: DispatchWorkItem?

    var searchDebounce: TimeInterval = 0.08
    var statusDuration: TimeInterval = 4

    // MARK: Hooks

    /// (row, plainText, pasteIntoFrontApp)
    var onActivate: ((ClipRow, Bool, Bool) -> Void)?
    var onEdit: ((ClipRow) -> Void)?
    /// Called by the gear button in the header.
    var onOpenSettings: (() -> Void)?
    /// Panel açılmadan hemen önce (pano yoklaması, önceki uygulama).
    var onWillShow: (() -> Void)?
    /// Erişilebilirlik izni eksik mi / "İzin ver…" eylemi.
    var needsAccessibility: (() -> Bool)?
    var onRequestAccessibility: (() -> Void)?

    // Dış dünyaya dokunan işler; testler değiştirir.
    var screenProvider: () -> PanelScreen = { PanelScreen.current() }
    var present: (NSPanel) -> Void = { $0.makeKeyAndOrderFront(nil) }
    var openURL: (URL) -> Void = { NSWorkspace.shared.open($0) }
    /// Arama alanındaki kes/yapıştır/tümünü seç ve seçili yazıyı kopyalama.
    var editCommand: (NSTextView, Selector) -> Void = { view, selector in
        _ = view.tryToPerform(selector, with: nil)
    }

    var isVisible: Bool { window.isVisible }
    var isKey: Bool { window.isKeyWindow }

    init(store: Store, prefs: Prefs = .shared, shortcuts: Shortcuts? = nil) {
        self.store = store
        self.prefs = prefs
        self.shortcuts = shortcuts ?? .shared
        window = KeyPanel(contentRect: NSRect(origin: .zero, size: HistoryPanel.size),
                          styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        super.init()
        thumbs.totalCostLimit = 1_500_000
        appIcons.countLimit = 40
        buildUI()
        NotificationCenter.default.addObserver(self, selector: #selector(shortcutsChanged),
                                               name: Shortcuts.didChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(useOverlayScrollers),
                                               name: NSScroller.preferredScrollerStyleDidChangeNotification,
                                               object: nil)
        refreshFooter()
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    // MARK: - Show / hide

    /// Kapanış animasyonu sürerken basılan kısayol paneli yeniden açar.
    func toggle() { window.isVisible && !isClosing ? hide() : show() }

    func show() {
        onWillShow?()
        closeGeneration += 1 // süren kapanışın bitiş bloğu artık geçersiz
        if isClosing {
            isClosing = false
            clearMemory()
        }
        search.stringValue = ""
        pinnedOnly = false
        pinButton.selected = false
        clearStatus()
        switch store.lastKind() {
        case .image: tab = 1
        case .link: tab = 2
        default: tab = 0
        }
        applyTab()
        refreshBanner()
        useOverlayScrollers()
        positionPanel()
        effect.layoutSubtreeIfNeeded()
        reload()

        setAlpha(0, duration: 0)
        present(window)
        window.makeFirstResponder(search)
        setAlpha(1, duration: 0.12)
        animateScale(from: 0.97, to: 1)
    }

    func hide() {
        guard window.isVisible, !isClosing else { return }
        isClosing = true
        closeGeneration += 1
        let generation = closeGeneration
        animateScale(from: 1, to: 0.98)
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = Design.reduceMotion ? 0 : 0.12
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            window.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.closeGeneration == generation else { return }
                self.finishClose()
            }
        })
    }

    /// Animasyonsuz kapanış: yapıştırmadan önce odak hemen geri dönmeli.
    func closeImmediately() {
        guard window.isVisible || isClosing else { return }
        closeGeneration += 1
        isClosing = true // orderOut sırasındaki resignKey ikinci bir kapanış başlatmasın
        setAlpha(0, duration: 0)
        finishClose()
    }

    /// İçerik ancak pencere ekrandan kalktıktan sonra boşaltılır.
    private func finishClose() {
        window.orderOut(nil)
        clearMemory()
        isClosing = false
    }

    /// Süren bir animasyonun yerine geçmesi için alfa her zaman animatör üzerinden değiştirilir.
    private func setAlpha(_ value: CGFloat, duration: TimeInterval) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Design.reduceMotion ? 0 : duration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            window.animator().alphaValue = value
        }
    }

    /// Merkezden hafif ölçek; model değeri değişmez, kalıntı kalmaz.
    private func animateScale(from: CGFloat, to: CGFloat) {
        guard !Design.reduceMotion else { return }
        func transform(_ s: CGFloat) -> CATransform3D {
            let size = HistoryPanel.size
            let move = CATransform3DMakeTranslation(size.width * (1 - s) / 2, size.height * (1 - s) / 2, 0)
            return CATransform3DScale(move, s, s, 1)
        }
        let animation = CABasicAnimation(keyPath: "transform")
        animation.fromValue = transform(from)
        animation.toValue = transform(to)
        animation.duration = 0.12
        effect.layer?.add(animation, forKey: "scale")
    }

    private func clearMemory() {
        searchWork?.cancel()
        searchWork = nil
        loader.cancelAll()
        clearStatus()
        store.purgeDeleted() // panel kapanınca silmeler kalıcı olur
        isReloading = true
        rows = []
        table.reloadData()
        grid.reloadData()
        isReloading = false
        thumbs.removeAllObjects()
        clearPreview()
        infoLabel.stringValue = ""
        search.stringValue = ""
        appliedQuery = ""
    }

    /// Panel, görünür alanın içinde kalacak şekilde yerleştirilir (0: imleç yanı, 1: ekran ortası).
    static func origin(size: NSSize, screen: PanelScreen, centered: Bool) -> NSPoint {
        let frame = screen.visibleFrame
        let wanted = centered
            ? NSPoint(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2)
            : NSPoint(x: screen.mouse.x - 20, y: screen.mouse.y - size.height + 10)
        // Ekran panelden küçükse sol ve üst kenar görünür kalır.
        let x = max(frame.minX, min(wanted.x, frame.maxX - size.width - 8))
        let y = min(max(wanted.y, frame.minY + 8), frame.maxY - size.height - 8)
        return NSPoint(x: x.rounded(), y: y.rounded())
    }

    private func positionPanel() {
        window.setContentSize(HistoryPanel.size)
        window.setFrameOrigin(HistoryPanel.origin(size: window.frame.size, screen: screenProvider(),
                                                  centered: prefs.panelPosition == 1))
    }

    func windowDidResignKey(_ notification: Notification) { hide() }

    // MARK: - Tabs and data

    var isGrid: Bool { tab == 1 }

    private var activeKinds: [ItemKind] {
        switch tab {
        case 1: return [.image]
        case 2: return [.link]
        default: return [.text, .files]
        }
    }

    private func applyTab() {
        for (i, button) in tabButtons.enumerated() { button.selected = i == tab }
        listScroll.isHidden = isGrid
        gridScroll.isHidden = !isGrid
    }

    func selectTab(_ index: Int) {
        let next = ((index % 3) + 3) % 3
        guard next != tab else { return }
        tab = next
        cancelPendingDelete()
        applyTab()
        reload()
    }

    func togglePinnedFilter() {
        pinnedOnly.toggle()
        pinButton.selected = pinnedOnly
        cancelPendingDelete()
        reload()
    }

    /// Listeyi yeniden okur. `id` listedeyse o seçilir; değilse `fallback` sırasındaki öğe;
    /// ikisi de yoksa varsayılan seçim (`defaultIndex`).
    func reload(select id: Int64? = nil, fallback: Int? = nil) {
        searchWork?.cancel()
        searchWork = nil
        appliedQuery = search.stringValue
        isReloading = true
        rows = store.list(kinds: activeKinds, search: appliedQuery, pinnedOnly: pinnedOnly)
        updateCounts()
        lastPinned = nil
        refreshFooter()
        effect.layoutSubtreeIfNeeded()
        table.reloadData()
        grid.reloadData()
        table.sizeLastColumnToFit()
        isReloading = false
        updateEmptyState()
        if rows.isEmpty {
            table.deselectAll(nil)
            grid.selectionIndexPaths = []
            selectionChanged()
        } else {
            let found = id.flatMap { wanted in rows.firstIndex { $0.id == wanted } }
            selectIndex(found ?? fallback.map { max(0, min($0, rows.count - 1)) } ?? defaultIndex)
        }
    }

    /// Arama ve süzgeç yokken en son kullanılan öğe (sabitlenenler üstte durur ama ↩ son kopyayı
    /// yapıştırır); arama ya da süzgeç varken ilk satır.
    private var defaultIndex: Int {
        guard !pinnedOnly, appliedQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return 0 }
        return rows.indices.max { rows[$0].used < rows[$1].used } ?? 0
    }

    /// Yeni öğe geldiğinde ya da geçmiş değiştiğinde; seçim aynı öğede kalır.
    func refreshIfVisible() {
        guard window.isVisible, !isClosing else { return }
        refreshBanner()
        // Liste boşken (seçim yok) gelen ilk öğelerde varsayılan seçim uygulanır.
        reload(select: selectedRow?.id, fallback: selectedIndex >= 0 ? selectedIndex : nil)
    }

    private(set) var tabCounts = (0, 0, 0)

    private func updateCounts() {
        tabCounts = store.counts()
        tabButtons[0].count = tabCounts.0
        tabButtons[1].count = tabCounts.1
        tabButtons[2].count = tabCounts.2
    }

    private func updateEmptyState() {
        empty.isHidden = !rows.isEmpty
        guard rows.isEmpty else { return }
        empty.reset.isHidden = appliedQuery.isEmpty && !pinnedOnly
        empty.reset.title = appliedQuery.isEmpty ? "Tümünü göster" : "Aramayı temizle"
        let pin = shortcuts.combo(.pin)
        if !appliedQuery.isEmpty {
            empty.configure(symbolName: "magnifyingglass", text: "Aramayla eşleşen yok",
                            detailText: "Başka bir kelime deneyin ya da Esc ile aramayı temizleyin.")
        } else if pinnedOnly {
            empty.configure(symbolName: "pin", text: "Sabitlenmiş öğe yok",
                            detailText: pin.isEmpty ? "Bir öğeye sağ tıklayıp sabitleyebilirsiniz."
                                                    : "Bir öğeyi \(pin.display) ile sabitleyebilirsiniz.")
        } else if tabCounts.0 + tabCounts.1 + tabCounts.2 == 0 {
            let global = shortcuts.combo(.globalShow)
            let how = global.isEmpty ? "Paneli menü çubuğundaki \(Branding.name) simgesinden açabilirsiniz."
                                     : "Paneli istediğiniz an \(global.display) ile açabilirsiniz."
            empty.configure(symbolName: "doc.on.clipboard", text: "Henüz bir şey kopyalamadınız",
                            detailText: prefs.paused
                                ? "Kaydetme duraklatıldı. Menü çubuğundan devam ettirebilirsiniz."
                                : "Kopyaladıklarınız burada birikir.\n" + how)
        } else {
            let (symbol, text): (String, String)
            switch tab {
            case 1: (symbol, text) = ("photo", "Henüz görsel kopyalamadınız")
            case 2: (symbol, text) = ("link", "Henüz link kopyalamadınız")
            default: (symbol, text) = ("text.alignleft", "Henüz metin kopyalamadınız")
            }
            empty.configure(symbolName: symbol, text: text, detailText: "⇥ ile diğer sekmelere geçebilirsiniz.")
        }
    }

    @objc func resetFilter() {
        if !appliedQuery.isEmpty { clearSearch() }
        else if pinnedOnly { togglePinnedFilter() }
        window.makeFirstResponder(search)
    }

    @objc func undoTapped() {
        flushSearch()
        undoDelete()
    }

    func refreshBanner() {
        let show = needsAccessibility?() ?? false
        banner.isHidden = !show
        // Önce kapatılan, sonra açılan: ikisi aynı anda etkin olmasın.
        if show {
            bannerConstraints?.hidden.isActive = false
            bannerConstraints?.shown.isActive = true
        } else {
            bannerConstraints?.shown.isActive = false
            bannerConstraints?.hidden.isActive = true
        }
    }

    @objc func requestAccessibilityTapped() {
        closeImmediately() // sistem sorusu panelin arkasında kalmasın
        onRequestAccessibility?()
    }

    @objc func settingsTapped() {
        closeImmediately()
        onOpenSettings?()
    }

    @objc private func shortcutsChanged() {
        refreshFooter()
        if window.isVisible { updateEmptyState(); updatePreview() }
    }

    /// Solda eylemler, sağda gezinme.
    func refreshFooter() {
        func chips(_ actions: [(ShortcutAction, String)]) -> [KeycapChip] {
            actions.compactMap { action, label in
                let combo = shortcuts.combo(action)
                return combo.isEmpty ? nil : KeycapChip(key: combo.display, label: label)
            }
        }
        let navigation = chips([(.switchTab, "Sekme")]) +
            [KeycapChip(key: "Esc", label: appliedQuery.isEmpty ? "Kapat" : "Temizle")]
        if rows.isEmpty {
            footer.setGroups([navigation])
            return
        }
        var actions: [(ShortcutAction, String)] = []
        if tab == 0 { actions.append((.plainPaste, "Düz metin")) }
        actions.append((.copyOnly, "Kopyala"))
        if tab == 2 { actions.append((.openLink, "Aç")) }
        actions.append((.pin, selectedRow?.pinned == true ? "Çöz" : "Sabitle"))
        if tab == 0 { actions.append((.edit, "Düzenle")) }
        actions.append((.delete, "Sil"))
        footer.setGroups([
            [KeycapChip(key: "↩", label: "Yapıştır")] + chips(actions),
            [KeycapChip(key: "⌘1–9", label: "Hızlı yapıştır")] + navigation,
        ])
    }

    // MARK: - Search

    var hasPendingSearch: Bool { search.stringValue != appliedQuery }

    func scheduleSearch() {
        searchWork?.cancel()
        searchWork = nil
        guard hasPendingSearch else { return }
        cancelPendingDelete()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.flushSearch() }
        }
        searchWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + searchDebounce, execute: work)
    }

    /// Bekleyen aramayı hemen uygular; eylemler her zaman güncel listeye göre çalışır.
    func flushSearch() {
        if hasPendingSearch { reload() }
    }

    func clearSearch() {
        search.stringValue = ""
        reload()
    }

    // MARK: - Selection

    var selectedIndex: Int {
        if isGrid { return grid.selectionIndexPaths.first?.item ?? -1 }
        return table.selectedRow
    }

    var selectedRow: ClipRow? {
        let i = selectedIndex
        return rows.indices.contains(i) ? rows[i] : nil
    }

    /// Seçim her zaman tektir: eskisinin yerine geçer ve görünür alana kaydırılır.
    func selectIndex(_ index: Int) {
        guard rows.indices.contains(index) else { return }
        if isGrid {
            let path = IndexPath(item: index, section: 0)
            grid.selectionIndexPaths = [path]
            grid.layoutSubtreeIfNeeded()
            if let frame = grid.layoutAttributesForItem(at: path)?.frame {
                grid.scrollToVisible(frame.insetBy(dx: 0, dy: -10))
            }
        } else {
            table.selectRowIndexes([index], byExtendingSelection: false)
            table.scrollRowToVisible(index)
        }
        selectionChanged()
    }

    func move(_ delta: Int) {
        guard !rows.isEmpty else { return }
        selectIndex(max(0, min(rows.count - 1, max(0, selectedIndex) + delta)))
    }

    func moveVertical(_ delta: Int) { move(isGrid ? delta * HistoryPanel.gridColumns : delta) }
    func page(_ delta: Int) { move(delta * (isGrid ? 3 * HistoryPanel.gridColumns : 8)) }

    func selectionChanged() {
        guard !isReloading else { return }
        if let pending = pendingDeleteID, pending != selectedRow?.id { cancelPendingDelete() }
        if lastPinned != selectedRow?.pinned {
            lastPinned = selectedRow?.pinned
            refreshFooter()
        }
        updatePreview()
    }

    // MARK: - Preview

    func relativeTime(_ row: ClipRow) -> String {
        let used = Date(timeIntervalSince1970: row.used)
        // "0 sn. sonra" gibi ifadeler yerine.
        if Date().timeIntervalSince(used) < 60 { return "az önce" }
        return Self.relative.localizedString(for: used, relativeTo: Date())
    }

    private static let relative: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "tr_TR")
        f.unitsStyle = .short
        return f
    }()

    private func clearPreview() {
        previewLoad?.cancel()
        previewLoad = nil
        previewImageID = nil
        previewImage.image = nil
        previewImage.isHidden = true
        previewText.string = ""
        previewScroll.isHidden = true
        metaText = ""
    }

    private func updatePreview() {
        // Gösterilecek öğe yokken boş kart çizilmez.
        previewBox.isHidden = rows.isEmpty
        guard let row = selectedRow else {
            clearPreview()
            renderInfo()
            return
        }
        let rich = row.hasRTF || row.hasHTML
        let kind: (String, String)
        switch row.kind {
        case .image: kind = ("photo", "Görsel")
        case .files: kind = ("folder", "Dosya yolu")
        case .link: kind = ("link", "Bağlantı")
        case .text: kind = rich ? ("doc.richtext", "Zengin metin") : ("text.alignleft", "Düz metin")
        }
        previewTitle.stringValue = kind.1
        previewSymbol.image = NSImage(systemSymbolName: kind.0, accessibilityDescription: nil)
        editButton.isHidden = row.kind != .text && row.kind != .link
        configureAction(editButton, row.kind == .link ? "arrow.up.right.square" : "pencil",
                        row.kind == .link ? "Tarayıcıda aç" : "Düzenle", row.kind == .link ? .openLink : .edit)
        configureAction(pinItemButton, row.pinned ? "pin.fill" : "pin", row.pinned ? "Sabitlemeyi kaldır" : "Sabitle", .pin)
        pinItemButton.contentTintColor = row.pinned ? Design.warning : Design.muted
        configureAction(copyButton, "doc.on.doc", "Kopyala", .copyOnly)
        var info: [String] = []
        if let app = row.app { info.append(app) }
        info.append(relativeTime(row))
        if row.kind == .image {
            previewText.string = ""
            previewScroll.isHidden = true
            previewImage.isHidden = false
            info.append(row.preview)
            loadPreviewImage(row.id)
        } else {
            previewLoad?.cancel()
            previewLoad = nil
            previewImageID = nil
            previewImage.image = nil
            previewImage.isHidden = true
            previewScroll.isHidden = false
            var shown = ""
            if let (head, length) = store.textHead(row.id, chars: 4000) {
                shown = length > 4000 ? head + "\n…" : head
                info.append("\(length) karakter")
            }
            // Aynı metin yeniden atanmaz: önizlemedeki seçim liste yenilenince kaybolmasın.
            if previewText.string != shown {
                previewText.string = shown
                previewText.scrollToBeginningOfDocument(nil)
            }
        }
        metaText = info.joined(separator: " · ")
        renderInfo()
    }

    /// Seçim değişince eski görsel hemen kaldırılır ve eski istek iptal edilir.
    private func loadPreviewImage(_ id: Int64) {
        guard previewImageID != id else { return }
        previewLoad?.cancel()
        previewImage.image = nil
        previewImageID = id
        previewLoad = loader.load(store.blob(id, "png"), maxPixel: 480, priority: .veryHigh) { [weak self] image in
            guard let self, self.previewImageID == id else { return }
            self.previewLoad = nil
            guard let image else {
                self.previewImage.image = NSImage(systemSymbolName: "photo",
                                                  accessibilityDescription: "Görsel okunamadı")
                return
            }
            // Retina için piksel boyutunun yarısı nokta boyutudur; küçük görseller büyütülmez.
            self.previewImage.image = NSImage(cgImage: image, size: NSSize(width: CGFloat(image.width) / 2,
                                                                           height: CGFloat(image.height) / 2))
        }
    }

    /// Şu an önizlemesi istenen/gösterilen görsel.
    var previewedImageID: Int64? { previewImageID }

    // MARK: - Status line

    var infoText: String { infoLabel.stringValue }

    private func renderInfo() {
        detailBar.isHidden = status == nil && metaText.isEmpty
        undoButton.isHidden = status?.warning != false || !store.canUndoDelete
        if let status {
            infoLabel.stringValue = status.text
            infoLabel.textColor = status.warning ? Design.warning : Design.accent
            infoLabel.font = Design.strong
            detailBar.fill = status.warning ? Design.caution : Design.tint
            detailIcon.image = NSImage(systemSymbolName: status.warning ? "exclamationmark.triangle.fill" : "arrow.uturn.backward.circle.fill",
                                       accessibilityDescription: nil)
        } else {
            infoLabel.stringValue = metaText
            infoLabel.textColor = Design.muted
            infoLabel.font = Design.caption
            detailBar.fill = Design.canvas
            detailIcon.image = NSImage(systemSymbolName: "clock", accessibilityDescription: nil)
        }
        detailIcon.contentTintColor = infoLabel.textColor
        infoLabel.toolTip = infoLabel.stringValue
    }

    private func showStatus(_ text: String, warning: Bool = false) {
        statusWork?.cancel()
        status = PanelStatus(text: text, warning: warning)
        renderInfo()
        NSAccessibility.post(element: window, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.clearStatus() }
        }
        statusWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + statusDuration, execute: work)
    }

    /// İletiyi ve onu bekleyen silme onayını kaldırır.
    private func clearStatus() {
        statusWork?.cancel()
        statusWork = nil
        status = nil
        pendingDeleteID = nil
        renderInfo()
    }

    func cancelPendingDelete() {
        if pendingDeleteID != nil { clearStatus() }
    }

    // MARK: - Actions

    @objc func previewAction(_ sender: NSButton) {
        flushSearch()
        guard let row = selectedRow else { return }
        if sender == copyButton { activate(row, paste: false) }
        else if sender == pinItemButton { togglePin(row) }
        else if row.kind == .link { openLink(row) }
        else { edit(row) }
    }

    func activate(_ row: ClipRow?, plain: Bool = false, paste: Bool = true) {
        guard let row else { return }
        cancelPendingDelete()
        onActivate?(row, plain, paste)
    }

    func openLink(_ row: ClipRow?) {
        guard let row, row.kind == .link, let s = store.text(row.id),
              let url = URL(string: s.lowercased().hasPrefix("www.") ? "https://" + s : s) else { return }
        closeImmediately()
        openURL(url)
    }

    func togglePin(_ row: ClipRow?) {
        guard let row else { return }
        clearStatus()
        let selected = selectedRow?.id
        let index = selectedIndex
        store.setPinned(row.id, !row.pinned)
        reload(select: selected, fallback: index)
    }

    func edit(_ row: ClipRow?) {
        guard let row, row.kind == .text else { return }
        closeImmediately()
        onEdit?(row)
    }

    /// Geri alınabilir silme. Sabitli öğede ilk istek yalnızca onay ister, ikincisi siler.
    /// `isRepeat` (basılı tutulan tuş) onay yerine geçmez.
    func delete(_ row: ClipRow?, isRepeat: Bool = false) {
        guard let row else { return }
        if row.pinned {
            guard pendingDeleteID == row.id, !isRepeat else {
                if pendingDeleteID != row.id {
                    let combo = shortcuts.combo(.delete)
                    let again = combo.isEmpty ? "yeniden Sil'i seçin" : "\(combo.display) tuşuna yeniden basın"
                    showStatus("Silmek için \(again).\nSabitli öğe · Esc ile vazgeçebilirsiniz.", warning: true)
                    pendingDeleteID = row.id
                }
                return
            }
        }
        let selected = selectedRow?.id
        let index = selectedIndex
        clearStatus()
        store.softDelete(row.id)
        thumbs.removeObject(forKey: NSNumber(value: row.id))
        // Silinen seçili değilse seçim yerinde kalır; seçiliyse sıradaki öğe seçilir.
        reload(select: selected == row.id ? nil : selected, fallback: index)
        showStatus("Silindi · ⌘Z ile geri alın")
    }

    /// Son silineni geri getirir ve gösterir. Geri alınacak bir şey yoksa false.
    @discardableResult
    func undoDelete() -> Bool {
        guard store.canUndoDelete, let id = store.undoDelete(), let row = store.row(id) else { return false }
        clearStatus()
        switch row.kind {
        case .image: tab = 1
        case .link: tab = 2
        default: tab = 0
        }
        applyTab()
        // Geri gelen öğe süzgeç yüzünden görünmeyecekse süzgeç kaldırılır.
        if pinnedOnly && !row.pinned {
            pinnedOnly = false
            pinButton.selected = false
        }
        reload(select: id)
        if !rows.contains(where: { $0.id == id }) {
            search.stringValue = ""
            reload(select: id)
        }
        showStatus("Geri alındı")
        return true
    }
}
