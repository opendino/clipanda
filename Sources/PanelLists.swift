import AppKit
import Carbon

// MARK: - Liste

extension HistoryPanel: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int { isGrid ? 0 : rows.count }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { PanelRowView() }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = (tableView.makeView(withIdentifier: RowView.reuseID, owner: nil) as? RowView) ?? RowView()
        guard rows.indices.contains(row) else { return cell }
        configure(cell, row: rows[row], index: row)
        cell.selected = tableView.selectedRowIndexes.contains(row)
        return cell
    }

    /// Satır yalnızca bellekteki `ClipRow`'dan doldurulur; satır başına sorgu yok.
    private func configure(_ cell: RowView, row item: ClipRow, index: Int) {
        cell.prepare()
        cell.meta.text = index < 9 ? "⌘\(index + 1)" : ""
        cell.pin.isHidden = !item.pinned
        let origin = [item.app, relativeTime(item)].compactMap { $0 }.joined(separator: " · ")
        switch item.kind {
        case .link:
            let url = item.detail ?? item.preview
            let host = Watcher.host(url)
            let domain = host.lowercased().hasPrefix("www.") ? String(host.dropFirst(4)) : host
            cell.icon.image = Self.letterBadge(String(domain.first ?? "?"), color: Self.badgeColor(for: domain))
            cell.icon.contentTintColor = nil
            cell.title.stringValue = host
            cell.subtitle.stringValue = url
            cell.toolTip = url
        case .image, .text, .files:
            if let icon = appIcon(for: item) {
                cell.icon.image = icon
                cell.icon.contentTintColor = nil
            } else {
                cell.icon.image = NSImage(systemSymbolName: item.kind == .files ? "doc" : "text.alignleft",
                                          accessibilityDescription: nil)
            }
            cell.title.stringValue = item.title
            cell.subtitle.stringValue = origin
            cell.toolTip = item.title
        }
        cell.setAccessibilityLabel([cell.title.stringValue, cell.subtitle.stringValue,
                                    item.pinned ? L("sabitlenmiş", "pinned") : nil,
                                    index < 9 ? L("Komut \(index + 1)", "Command \(index + 1)") : nil]
            .compactMap { $0 }.joined(separator: ", "))
    }

    func tableViewSelectionDidChange(_ notification: Notification) { selectionChanged() }

    @objc func tableDoubleClicked() { doubleClicked(at: table.clickedRow) }

    /// Çift tık yalnızca bir öğenin üstündeyse yapıştırır (boş alanda bir şey olmaz).
    func doubleClicked(at index: Int) {
        guard rows.indices.contains(index) else { return }
        selectIndex(index)
        activate(rows[index])
    }
}

// MARK: - Görsel ızgarası

extension HistoryPanel: NSCollectionViewDataSource, NSCollectionViewDelegate, NSCollectionViewDelegateFlowLayout {
    func numberOfSections(in collectionView: NSCollectionView) -> Int { 1 }

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        isGrid ? rows.count : 0
    }

    /// Yalnızca görünen hücreler istenir; küçük resim arka planda, küçültülerek çözülür.
    func collectionView(_ collectionView: NSCollectionView,
                        itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let cell = (collectionView.makeItem(withIdentifier: ImageCell.reuseID, for: indexPath) as? ImageCell)
            ?? ImageCell()
        guard rows.indices.contains(indexPath.item) else { return cell }
        let row = rows[indexPath.item]
        let id = row.id
        cell.configure(id: id, caption: row.preview, pinned: row.pinned,
                       keyHint: indexPath.item < 9 ? "⌘\(indexPath.item + 1)" : "")
        cell.tile.setAccessibilityLabel([L("Görsel \(row.preview)", "Image \(row.preview)"), row.app,
                                         relativeTime(row), row.pinned ? L("sabitlenmiş", "pinned") : nil]
            .compactMap { $0 }.joined(separator: ", "))
        if let cached = thumbs.object(forKey: NSNumber(value: id)) {
            cell.tile.image = cached
        } else {
            cell.load = loader.load(store.blob(id, "png"), maxPixel: 192) { [weak self, weak cell] image in
                guard let self, let cell, cell.rowID == id, let image else { return }
                let thumbnail = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
                thumbnail.cacheMode = .never
                self.thumbs.setObject(thumbnail, forKey: NSNumber(value: id),
                                      cost: image.bytesPerRow * image.height)
                cell.tile.image = thumbnail
            }
        }
        return cell
    }

    func collectionView(_ collectionView: NSCollectionView, layout collectionViewLayout: NSCollectionViewLayout,
                        sizeForItemAt indexPath: IndexPath) -> NSSize {
        let width = collectionView.enclosingScrollView?.contentSize.width ?? Design.listWidth
        let columns = CGFloat(HistoryPanel.gridColumns)
        let side = max(72, floor((width - 2 * Design.margin - (columns - 1) * Design.gap) / columns))
        return NSSize(width: side, height: side)
    }

    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        selectionChanged()
    }

    func collectionView(_ collectionView: NSCollectionView, didDeselectItemsAt indexPaths: Set<IndexPath>) {
        selectionChanged()
    }
}

// MARK: - Sağ tık menüsü

extension HistoryPanel {
    /// Menü, açıldığı anda imlecin altındaki öğenin kimliğini taşır; o öğe de seçilir.
    func contextMenu(forItemAt index: Int) -> NSMenu? {
        guard rows.indices.contains(index), !isClosing else { return nil }
        let row = rows[index]
        selectIndex(index)

        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ selector: Selector, _ action: ShortcutAction? = nil) {
            let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
            item.target = self
            item.representedObject = row.id
            if let action, let key = Self.keyEquivalent(shortcuts.combo(action)) {
                item.keyEquivalent = key
                item.keyEquivalentModifierMask = shortcuts.combo(action).flags
            }
            menu.addItem(item)
        }
        add(L("Yapıştır", "Paste"), #selector(menuPaste))
        if row.hasRTF || row.hasHTML {
            add(L("Düz Metin Yapıştır", "Paste as Plain Text"), #selector(menuPastePlain), .plainPaste)
        }
        add(L("Panoya Kopyala", "Copy to Clipboard"), #selector(menuCopy), .copyOnly)
        if row.kind == .link { add(L("Tarayıcıda Aç", "Open in Browser"), #selector(menuOpenLink), .openLink) }
        menu.addItem(.separator())
        add(row.pinned ? L("Sabitlemeyi Kaldır", "Unpin") : L("Sabitle", "Pin"), #selector(menuPin), .pin)
        if row.kind == .text { add(L("Düzenle…", "Edit…"), #selector(menuEdit), .edit) }
        add(pendingDeleteID == row.id ? L("Silmeyi Onayla", "Confirm Delete") : L("Sil", "Delete"),
            #selector(menuDelete), .delete)
        return menu
    }

    private func menuRow(_ sender: NSMenuItem) -> ClipRow? {
        flushSearch()
        return (sender.representedObject as? Int64).flatMap { store.row($0) }
    }

    @objc private func menuPaste(_ sender: NSMenuItem) { activate(menuRow(sender)) }
    @objc private func menuPastePlain(_ sender: NSMenuItem) { activate(menuRow(sender), plain: true) }
    @objc private func menuCopy(_ sender: NSMenuItem) { activate(menuRow(sender), paste: false) }
    @objc private func menuOpenLink(_ sender: NSMenuItem) { openLink(menuRow(sender)) }
    @objc private func menuPin(_ sender: NSMenuItem) { togglePin(menuRow(sender)) }
    @objc private func menuEdit(_ sender: NSMenuItem) { edit(menuRow(sender)) }
    @objc private func menuDelete(_ sender: NSMenuItem) { delete(menuRow(sender)) }

    private static func keyEquivalent(_ combo: KeyCombo) -> String? {
        guard !combo.isEmpty else { return nil }
        switch Int(combo.keyCode) {
        case kVK_Return: return "\r"
        case kVK_Delete: return "\u{8}"
        case kVK_Tab: return "\t"
        default:
            let name = KeyCombo.name(for: combo.keyCode)
            return name.count == 1 && name != "?" ? name.lowercased() : nil
        }
    }
}

// MARK: - Simgeler

extension HistoryPanel {
    func appIcon(for row: ClipRow) -> NSImage? {
        let raw = row.appID ?? row.app ?? ""
        guard !raw.isEmpty else { return nil }
        let key = raw as NSString
        if let cached = appIcons.object(forKey: key) { return cached }
        var url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: raw)
        if url == nil {
            let name = raw.hasSuffix(".app") ? String(raw.dropLast(4)) : raw
            let dirs = ["/Applications", "/System/Applications", "/System/Applications/Utilities",
                        "/Applications/Utilities", "/System/Library/CoreServices"]
            for dir in dirs {
                let path = (dir as NSString).appendingPathComponent(name + ".app")
                if FileManager.default.fileExists(atPath: path) {
                    url = URL(fileURLWithPath: path)
                    break
                }
            }
        }
        guard let url else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        appIcons.setObject(icon, forKey: key)
        return icon
    }

    static func badgeColor(for host: String) -> NSColor {
        var hash: UInt64 = 5381
        for byte in host.utf8 { hash = ((hash << 5) &+ hash) &+ UInt64(byte) }
        let hue = CGFloat(hash % 360) / 360
        // Beyaz harf okunacak kadar koyu.
        return NSColor(calibratedHue: hue, saturation: 0.6, brightness: 0.46, alpha: 1)
    }

    static func letterBadge(_ character: String, color: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 26, height: 26), flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: rect).fill()
            let attributes: [NSAttributedString.Key: Any] = [
                .font: Design.strong, .foregroundColor: NSColor.white]
            let text = character.uppercased() as NSString
            let size = text.size(withAttributes: attributes)
            text.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2),
                      withAttributes: attributes)
            return true
        }
    }
}
