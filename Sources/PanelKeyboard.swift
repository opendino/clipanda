import AppKit
import Carbon

extension HistoryPanel: NSSearchFieldDelegate {
    /// Panele gelen her tuş buradan geçer. false dönerse tuş odaktaki alana gider.
    func handleKey(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown else { return false }
        // Kapanmakta olan panelde tuşlar öğelere dokunmaz.
        if isClosing { return true }

        let flags = KeyCombo.normalized(event.modifierFlags)
        let code = Int(event.keyCode)
        let focused = window.firstResponder as? NSTextView
        // Giriş yöntemi metin oluştururken ↩/Esc/oklar ona aittir.
        if focused?.hasMarkedText() == true, !flags.contains(.command) { return false }

        // ⌃1–3: sekme; ⌘1–9 ve ⇧⌘1–9 (düz metin): n. öğeyi yapıştır. Tuş kodu klavye düzeninden bağımsızdır.
        if let digit = KeyCombo.digit(for: event.keyCode) {
            if flags == .control, digit <= 3 {
                selectTab(digit - 1)
                return true
            }
            if flags == .command || flags == [.command, .shift] {
                flushSearch()
                if digit <= rows.count { activate(rows[digit - 1], plain: flags.contains(.shift)) }
                return true
            }
        }

        // Önizlemede seçili yazı: ⌘C onu kopyalar (kopyalama kısayolu değiştirilmiş olsa da).
        if flags == .command, isLetter("c", kVK_ANSI_C, event), focused === previewText,
           previewText.selectedRange().length > 0 {
            editCommand(previewText, #selector(NSText.copy(_:)))
            return true
        }

        // ⌘Z: son silmeyi geri al; yoksa yazıyı geri al.
        if flags == .command, isLetter("z", kVK_ANSI_Z, event) {
            flushSearch()
            if !undoDelete() { _ = focused?.tryToPerform(Selector(("undo:")), with: nil) }
            return true
        }

        // Özelleştirilebilir panel içi kısayollar.
        for action in ShortcutAction.allCases where !action.isGlobal && shortcuts.matches(event, action) {
            return perform(action, event: event, focused: focused)
        }

        // ⇧⇥ (ya da sekme kısayolunun ⇧'li hali): bir önceki sekme.
        if isBackTab(event, flags: flags) {
            selectTab(tab - 1)
            return true
        }

        if flags.isEmpty {
            switch code {
            case kVK_DownArrow: flushSearch(); moveVertical(1); return true
            case kVK_UpArrow: flushSearch(); moveVertical(-1); return true
            // Görsel sekmesinde ızgarada gezinir; diğerlerinde imleci oynatır.
            case kVK_LeftArrow where isGrid: flushSearch(); move(-1); return true
            case kVK_RightArrow where isGrid: flushSearch(); move(1); return true
            case kVK_PageDown: flushSearch(); page(1); return true
            case kVK_PageUp: flushSearch(); page(-1); return true
            case kVK_Home where search.stringValue.isEmpty: selectIndex(0); return true
            case kVK_End where search.stringValue.isEmpty: selectIndex(rows.count - 1); return true
            case kVK_Return, kVK_ANSI_KeypadEnter:
                flushSearch()
                activate(selectedRow)
                return true
            case kVK_Escape:
                escape()
                return true
            case kVK_Tab: return true // odak gezdirme yok
            default: break
            }
        }

        // Ana menü her durumda devrede olmayabilir: düzenleme komutları elle iletilir.
        if flags == .command {
            let commands: [(String, Int, Selector)] = [
                ("v", kVK_ANSI_V, #selector(NSText.paste(_:))),
                ("x", kVK_ANSI_X, #selector(NSText.cut(_:))),
                ("a", kVK_ANSI_A, #selector(NSText.selectAll(_:))),
            ]
            for (letter, fallback, selector) in commands where isLetter(letter, fallback, event) {
                if let focused { editCommand(focused, selector) }
                return true
            }
        }

        // Odak başka yerdeyken yazılan her şey arama alanına gider.
        if isTyping(event, flags: flags), focused == nil || focused !== search.currentEditor() {
            focusSearch()
        }
        return false
    }

    private func isLetter(_ letter: String, _ fallback: Int, _ event: NSEvent) -> Bool {
        if let typed = event.charactersIgnoringModifiers?.lowercased(), typed.first?.isASCII == true {
            return typed == letter
        }
        // Latin olmayan düzenler.
        return Int(event.keyCode) == fallback
    }

    private func isBackTab(_ event: NSEvent, flags: NSEvent.ModifierFlags) -> Bool {
        guard flags.contains(.shift) else { return false }
        if Int(event.keyCode) == kVK_Tab, flags == .shift { return true }
        let combo = shortcuts.combo(.switchTab)
        return !combo.isEmpty && !combo.flags.contains(.shift)
            && event.keyCode == combo.keyCode && flags == combo.flags.union(.shift)
    }

    private func isTyping(_ event: NSEvent, flags: NSEvent.ModifierFlags) -> Bool {
        guard !flags.contains(.command), !flags.contains(.control) else { return false }
        if Int(event.keyCode) == kVK_Delete { return true }
        guard let scalar = event.characters?.unicodeScalars.first else { return false }
        return scalar.value >= 0x20 && scalar.value != 0x7F && !(0xF700...0xF8FF).contains(scalar.value)
    }

    /// Arama alanına döner; imleç sona konur, var olan metin seçilmez.
    func focusSearch() {
        window.makeFirstResponder(search)
        search.currentEditor()?.selectedRange = NSRange(location: (search.stringValue as NSString).length, length: 0)
    }

    private func escape() {
        if pendingDeleteID != nil {
            cancelPendingDelete()
        } else if !search.stringValue.isEmpty {
            clearSearch()
            focusSearch()
        } else {
            hide()
        }
    }

    private func perform(_ action: ShortcutAction, event: NSEvent, focused: NSTextView?) -> Bool {
        flushSearch()
        switch action {
        case .plainPaste: activate(selectedRow, plain: true)
        case .copyOnly:
            if let focused, focused.selectedRange().length > 0 {
                editCommand(focused, #selector(NSText.copy(_:)))
            } else {
                activate(selectedRow, paste: false)
            }
        case .pin: togglePin(selectedRow)
        case .edit: edit(selectedRow)
        case .delete:
            // Silinecek öğe yoksa tuş arama alanında kendi işini yapsın (⌘⌫: satırı temizle).
            guard let row = selectedRow else { return false }
            delete(row, isRepeat: event.isARepeat)
        case .openLink: openLink(selectedRow)
        case .switchTab: selectTab(tab + 1)
        case .globalShow: return false
        }
        return true
    }

    // MARK: - Search field

    func controlTextDidChange(_ obj: Notification) { scheduleSearch() }

    /// Alanın temizle (×) düğmesi.
    @objc func searchFieldAction() { scheduleSearch() }

    /// Tuş dışı yollar (⌃N/⌃P, VoiceOver komutları).
    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        switch sel {
        case #selector(NSResponder.moveDown(_:)): flushSearch(); moveVertical(1)
        case #selector(NSResponder.moveUp(_:)): flushSearch(); moveVertical(-1)
        case #selector(NSResponder.insertNewline(_:)): flushSearch(); activate(selectedRow)
        case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)): break
        case #selector(NSResponder.cancelOperation(_:)): escape()
        default: return false
        }
        return true
    }
}
