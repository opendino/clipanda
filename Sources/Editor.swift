import AppKit
import Carbon

final class EditorWindow: NSWindow {
    var onKey: ((NSEvent) -> Bool)?
    override var canBecomeKey: Bool { true }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if onKey?(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }
}

enum UnsavedChoice { case save, discard, cancel }

/// Plain-text editor for a stored text item. Held only while its window is open;
/// the reference is dropped (and the window deallocated) once it closes.
@MainActor
final class Editor: NSObject, NSWindowDelegate, NSTextViewDelegate {
    private let store: Store
    let id: Int64
    let window: EditorWindow
    let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 456, height: 320))
    private var savedText: String
    private var asking = false
    private var finished = false
    var onDone: (() -> Void)?
    /// Kaydedilmemiş değişiklik sorusu; testlerde değiştirilir.
    var askUnsaved: () -> UnsavedChoice = {
        let alert = NSAlert()
        alert.messageText = "Değişiklikler kaydedilsin mi?"
        alert.informativeText = "Kaydetmezseniz yaptığınız değişiklikler kaybolur."
        alert.addButton(withTitle: "Kaydet")
        alert.addButton(withTitle: "Kaydetme")
        alert.addButton(withTitle: "Vazgeç").keyEquivalent = "\u{1b}"
        switch Alerts.run(alert) {
        case .alertFirstButtonReturn: return .save
        case .alertSecondButtonReturn: return .discard
        default: return .cancel
        }
    }

    init(store: Store, id: Int64, text: String) {
        self.store = store
        self.id = id
        savedText = text
        window = EditorWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 414),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        super.init()

        window.title = "Metni düzenle"
        window.backgroundColor = Design.canvas
        window.contentMinSize = NSSize(width: 420, height: 260)
        window.isReleasedWhenClosed = false
        window.delegate = self

        // Düz NSTextView, monospace; yazılanı kendiliğinden değiştiren her şey kapalı.
        textView.font = Design.mono
        textView.textColor = Design.ink
        textView.insertionPointColor = Design.accent
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 6, height: 6)
        textView.setAccessibilityLabel("Öğe metni")
        textView.isRichText = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticTextCompletionEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.string = text
        textView.delegate = self

        let scroll = NSScrollView()
        scroll.documentView = textView
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        scroll.translatesAutoresizingMaskIntoConstraints = false

        // ↩ satır açar; Kaydet ⌘S ya da ⌘↩ ile.
        let save = NSButton(title: "Kaydet", target: self, action: #selector(save))
        save.bezelStyle = .rounded
        save.toolTip = "⌘S ya da ⌘↩"
        save.bezelColor = Design.selection
        save.widthAnchor.constraint(greaterThanOrEqualToConstant: 84).isActive = true
        let cancel = NSButton(title: "Vazgeç", target: self, action: #selector(cancel))
        cancel.bezelStyle = .rounded
        let bar = NSStackView(views: [cancel, save])
        bar.spacing = 8
        bar.translatesAutoresizingMaskIntoConstraints = false

        guard let content = window.contentView else { return }
        let sheet = Surface(Design.paper, radius: Design.cardRadius, stroke: Design.line)
        let row = store.row(id)
        let rich = row?.hasRTF == true || row?.hasHTML == true
        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: rich ? "doc.richtext" : "text.alignleft", accessibilityDescription: nil)
        icon.contentTintColor = Design.accent
        let format = NSTextField(labelWithString: rich ? "Zengin metin" : "Düz metin")
        format.font = Design.strong
        format.textColor = Design.ink
        let note = NSTextField(wrappingLabelWithString: rich ? "Değişiklikler düz metin olarak kaydedilir." : (row?.app ?? ""))
        note.font = Design.caption
        note.textColor = rich ? Design.warning : Design.muted
        note.lineBreakMode = .byTruncatingTail
        note.maximumNumberOfLines = 2
        note.toolTip = note.stringValue
        note.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let title = NSStackView(views: [icon, format, note])
        title.spacing = Design.gap
        title.alignment = .centerY
        let hint = NSTextField(labelWithString: "⌘S veya ⌘↩ ile kaydedin")
        hint.font = Design.caption
        hint.textColor = Design.muted
        for item in [title, sheet, bar, hint] as [NSView] {
            item.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(item)
        }
        sheet.addSubview(scroll)
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: content.topAnchor, constant: Design.margin),
            title.leadingAnchor.constraint(equalTo: sheet.leadingAnchor, constant: Design.unit),
            title.trailingAnchor.constraint(lessThanOrEqualTo: sheet.trailingAnchor),
            sheet.topAnchor.constraint(equalTo: title.bottomAnchor, constant: Design.inset),
            sheet.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: Design.margin),
            sheet.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -Design.margin),
            sheet.bottomAnchor.constraint(equalTo: bar.topAnchor, constant: -Design.margin),
            scroll.leadingAnchor.constraint(equalTo: sheet.leadingAnchor, constant: Design.gap),
            scroll.trailingAnchor.constraint(equalTo: sheet.trailingAnchor, constant: -Design.gap),
            scroll.topAnchor.constraint(equalTo: sheet.topAnchor, constant: Design.gap),
            scroll.bottomAnchor.constraint(equalTo: sheet.bottomAnchor, constant: -Design.gap),
            hint.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            hint.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: sheet.trailingAnchor),
            bar.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -Design.margin),
        ])

        window.onKey = { [weak self] event in self?.handleKey(event) ?? false }
        textView.selectedRange = NSRange(location: (text as NSString).length, length: 0)
    }

    func textDidChange(_ notification: Notification) {
        window.isDocumentEdited = hasUnsavedChanges
    }

    /// Pencereyi gösterir ve öne alır.
    func present() {
        window.center()
        bringToFront()
        window.makeFirstResponder(textView)
    }

    func bringToFront() {
        NSApplication.shared.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    var hasUnsavedChanges: Bool { textView.string != savedText }

    private func handleKey(_ event: NSEvent) -> Bool {
        let flags = KeyCombo.normalized(event.modifierFlags)
        let code = Int(event.keyCode)
        if flags == .command,
           event.charactersIgnoringModifiers?.lowercased() == "s"
            || code == kVK_Return || code == kVK_ANSI_KeypadEnter {
            performSave()
            return true
        }
        // Caps Lock açıkken de Esc çalışır; yazım (IME) sürerken Esc yazıma aittir.
        if code == kVK_Escape, flags.isEmpty, !textView.hasMarkedText() {
            requestClose()
            return true
        }
        return false
    }

    func textView(_ textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        guard sel == #selector(NSResponder.cancelOperation(_:)) else { return false }
        requestClose()
        return true
    }

    /// Gerekirse sorar ve kapatır. Kullanıcı vazgeçtiyse false.
    @discardableResult
    func requestClose() -> Bool {
        guard confirmClose() else { return false }
        window.close()
        return true
    }

    private func confirmClose() -> Bool {
        if finished || !hasUnsavedChanges { return true }
        guard !asking else { return false }
        asking = true
        defer { asking = false }
        switch askUnsaved() {
        case .save: commit()
        case .discard: savedText = textView.string
        case .cancel: return false
        }
        return true
    }

    /// Kırmızı düğme ve ⌘W.
    func windowShouldClose(_ sender: NSWindow) -> Bool { confirmClose() }

    func windowWillClose(_ notification: Notification) { finish() }

    @objc private func save() { performSave() }
    @objc private func cancel() { requestClose() }

    private func performSave() {
        commit()
        window.close()
    }

    /// Değişmemiş metin yazılmaz (zengin biçim korunur).
    private func commit() {
        guard hasUnsavedChanges else { return }
        // Metin, önizleme ve hash güncellenir; RTF/HTML silinir, aynı metinli kayıtla birleşir.
        store.updateText(id, textView.string)
        savedText = textView.string
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        onDone?()
    }
}
