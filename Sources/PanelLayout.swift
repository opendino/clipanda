import AppKit

extension HistoryPanel {
    func buildUI() {
        window.isFloatingPanel = true
        window.level = .popUpMenu
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.hasShadow = true
        window.backgroundColor = .clear
        window.isOpaque = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient]
        window.delegate = self
        window.keyHandler = { [weak self] in self?.handleKey($0) ?? false }
        window.closeHandler = { [weak self] in self?.hide() }

        effect.frame = NSRect(origin: .zero, size: HistoryPanel.size)
        window.contentView = effect

        let headerIcon = NSImageView()
        let headerLabel = NSTextField(labelWithString: Branding.name)
        headerIcon.image = Branding.headerIcon(size: 32)
        headerIcon.imageScaling = .scaleProportionallyUpOrDown
        headerLabel.font = Design.heading
        headerLabel.textColor = Design.ink
        headerLabel.lineBreakMode = .byTruncatingTail
        headerLabel.toolTip = Branding.name
        headerLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let divider = Surface(Design.line)
        let searchIcon = NSImageView()
        searchIcon.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
        searchIcon.contentTintColor = Design.accent
        searchIcon.imageScaling = .scaleProportionallyUpOrDown
        (search.cell as? NSSearchFieldCell)?.searchButtonCell = nil
        search.font = Design.search
        search.textColor = Design.ink
        search.isBezeled = false
        search.drawsBackground = false
        search.focusRingType = .none
        search.delegate = self
        search.target = self
        search.action = #selector(searchFieldAction)
        search.setContentCompressionResistancePriority(.defaultLow - 1, for: .horizontal)
        place([headerIcon, headerLabel, divider, searchIcon, search, clearButton, settingsButton], in: header)
        for v in header.subviews {
            v.centerYAnchor.constraint(equalTo: header.centerYAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            headerIcon.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            headerIcon.widthAnchor.constraint(equalToConstant: 32),
            headerIcon.heightAnchor.constraint(equalToConstant: 32),
            headerLabel.leadingAnchor.constraint(equalTo: headerIcon.trailingAnchor, constant: 6),
            headerLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 180),
            divider.leadingAnchor.constraint(equalTo: headerLabel.trailingAnchor, constant: 18),
            divider.widthAnchor.constraint(equalToConstant: 1),
            divider.heightAnchor.constraint(equalToConstant: 22),
            searchIcon.leadingAnchor.constraint(equalTo: divider.trailingAnchor, constant: 18),
            searchIcon.widthAnchor.constraint(equalToConstant: 19),
            searchIcon.heightAnchor.constraint(equalToConstant: 19),
            search.leadingAnchor.constraint(equalTo: searchIcon.trailingAnchor, constant: Design.gap),
            search.trailingAnchor.constraint(equalTo: clearButton.leadingAnchor, constant: -12),
            clearButton.trailingAnchor.constraint(equalTo: settingsButton.leadingAnchor, constant: -Design.unit),
            clearButton.widthAnchor.constraint(equalToConstant: 32),
            clearButton.heightAnchor.constraint(equalToConstant: 32),
            settingsButton.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            settingsButton.widthAnchor.constraint(equalToConstant: 32),
            settingsButton.heightAnchor.constraint(equalToConstant: 32),
        ])

        for (i, button) in tabButtons.enumerated() {
            button.onTap = { [weak self] in self?.selectTab(i) }
        }
        pinButton.onTap = { [weak self] in self?.togglePinnedFilter() }
        place(tabButtons + [pinButton], in: tabsRow)
        var previous: NSView?
        for button in tabButtons {
            NSLayoutConstraint.activate([
                previous.map { button.leadingAnchor.constraint(equalTo: $0.trailingAnchor, constant: 2) }
                    ?? button.leadingAnchor.constraint(equalTo: tabsRow.leadingAnchor),
                button.topAnchor.constraint(equalTo: tabsRow.topAnchor),
                button.bottomAnchor.constraint(equalTo: tabsRow.bottomAnchor),
            ])
            previous = button
        }
        NSLayoutConstraint.activate([
            pinButton.trailingAnchor.constraint(equalTo: tabsRow.trailingAnchor),
            pinButton.topAnchor.constraint(equalTo: tabsRow.topAnchor),
            pinButton.bottomAnchor.constraint(equalTo: tabsRow.bottomAnchor),
        ])

        banner.button.target = self
        banner.button.action = #selector(requestAccessibilityTapped)
        banner.isHidden = true

        buildList()
        useOverlayScrollers()
        let listContainer = NSView()
        place([listScroll, gridScroll], in: listContainer)
        for v in [listScroll, gridScroll] { pin(v, to: listContainer) }
        empty.isHidden = true
        empty.reset.target = self
        empty.reset.action = #selector(resetFilter)
        gridScroll.isHidden = true

        // Önizleme: bilgi satırı + metin ya da görsel kartı.
        previewScroll.hasVerticalScroller = true
        previewScroll.autohidesScrollers = true
        previewScroll.drawsBackground = false
        previewScroll.borderType = .noBorder
        previewText.isEditable = false
        previewText.isSelectable = true
        previewText.isRichText = false
        previewText.drawsBackground = false
        previewText.font = Design.mono
        previewText.textColor = Design.ink
        previewText.textContainerInset = NSSize(width: Design.unit, height: Design.gap)

        previewImage.imageScaling = .scaleProportionallyDown
        previewImage.wantsLayer = true
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
        shadow.shadowBlurRadius = 6
        shadow.shadowOffset = NSSize(width: 0, height: -2)
        previewImage.shadow = shadow
        // Büyük görsel paneli büyütemez.
        for orientation in [NSLayoutConstraint.Orientation.horizontal, .vertical] {
            previewImage.setContentCompressionResistancePriority(.init(1), for: orientation)
            previewImage.setContentHuggingPriority(.init(1), for: orientation)
        }

        previewTitle.font = Design.strong
        previewTitle.textColor = Design.ink
        previewSymbol.contentTintColor = Design.accent
        previewSymbol.imageScaling = .scaleProportionallyUpOrDown
        let actions = NSStackView(views: [pinItemButton, editButton, copyButton])
        actions.spacing = Design.unit
        for button in [pinItemButton, editButton, copyButton] {
            button.widthAnchor.constraint(equalToConstant: 28).isActive = true
            button.heightAnchor.constraint(equalToConstant: 28).isActive = true
        }
        let rule = Surface(Design.line)
        let body = NSView()
        place([previewSymbol, previewTitle, actions, rule, body], in: previewBox)
        place([previewScroll, previewImage], in: body)
        for v in [previewScroll, previewImage] as [NSView] { pin(v, to: body) }
        previewImage.isHidden = true
        previewScroll.isHidden = true
        infoLabel.maximumNumberOfLines = 2
        infoLabel.lineBreakMode = .byWordWrapping
        infoLabel.preferredMaxLayoutWidth = 312
        infoLabel.isSelectable = false
        infoLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detailIcon.imageScaling = .scaleProportionallyUpOrDown
        undoButton.isHidden = true
        undoButton.bezelStyle = .rounded
        undoButton.refusesFirstResponder = true
        undoButton.controlSize = .small
        undoButton.target = self
        undoButton.action = #selector(undoTapped)
        place([infoLabel, detailIcon, undoButton], in: detailBar)
        let headerLine = Surface(Design.line)
        let footerLine = Surface(Design.line)
        let foot = FooterSurface()
        footer.preferredWidth = HistoryPanel.size.width - 36
        footer.setContentCompressionResistancePriority(.required, for: .vertical)
        place([header, headerLine, banner, tabsRow, listContainer, previewBox, empty, detailBar,
               foot, footerLine, footer], in: effect)
        let listTop = (shown: tabsRow.topAnchor.constraint(equalTo: banner.bottomAnchor, constant: Design.inset),
                       hidden: tabsRow.topAnchor.constraint(equalTo: headerLine.bottomAnchor, constant: Design.inset))
        bannerConstraints = listTop
        for line in [headerLine, footerLine] {
            NSLayoutConstraint.activate([
                line.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
                line.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
                line.heightAnchor.constraint(equalToConstant: 1),
            ])
        }
        NSLayoutConstraint.activate([
            effect.widthAnchor.constraint(equalToConstant: HistoryPanel.size.width),
            effect.heightAnchor.constraint(equalToConstant: HistoryPanel.size.height),
            header.topAnchor.constraint(equalTo: effect.topAnchor),
            header.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: Design.margin),
            header.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -Design.margin),
            header.heightAnchor.constraint(equalToConstant: 60),
            headerLine.topAnchor.constraint(equalTo: header.bottomAnchor),
            banner.topAnchor.constraint(equalTo: headerLine.bottomAnchor, constant: Design.gap),
            banner.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            banner.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            banner.heightAnchor.constraint(equalToConstant: 40),
            listTop.hidden,
            tabsRow.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: Design.inset),
            tabsRow.trailingAnchor.constraint(equalTo: listContainer.trailingAnchor, constant: -Design.inset),
            tabsRow.heightAnchor.constraint(equalToConstant: 32),
            listContainer.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            listContainer.widthAnchor.constraint(equalToConstant: Design.listWidth),
            listContainer.topAnchor.constraint(equalTo: tabsRow.bottomAnchor, constant: Design.gap),
            listContainer.bottomAnchor.constraint(equalTo: footerLine.topAnchor),
            empty.topAnchor.constraint(equalTo: listContainer.topAnchor),
            empty.bottomAnchor.constraint(equalTo: listContainer.bottomAnchor),
            empty.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            empty.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            previewBox.leadingAnchor.constraint(equalTo: listContainer.trailingAnchor, constant: Design.unit),
            previewBox.topAnchor.constraint(equalTo: tabsRow.topAnchor),
            previewBox.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            previewBox.bottomAnchor.constraint(equalTo: footerLine.topAnchor, constant: -Design.inset),
            previewSymbol.leadingAnchor.constraint(equalTo: previewBox.leadingAnchor, constant: Design.margin),
            previewSymbol.centerYAnchor.constraint(equalTo: actions.centerYAnchor),
            previewSymbol.widthAnchor.constraint(equalToConstant: 16),
            previewSymbol.heightAnchor.constraint(equalToConstant: 16),
            previewTitle.leadingAnchor.constraint(equalTo: previewSymbol.trailingAnchor, constant: Design.gap),
            previewTitle.centerYAnchor.constraint(equalTo: actions.centerYAnchor),
            actions.trailingAnchor.constraint(equalTo: previewBox.trailingAnchor, constant: -Design.inset),
            actions.topAnchor.constraint(equalTo: previewBox.topAnchor, constant: 10),
            rule.leadingAnchor.constraint(equalTo: previewSymbol.leadingAnchor),
            rule.trailingAnchor.constraint(equalTo: previewBox.trailingAnchor, constant: -Design.margin),
            rule.topAnchor.constraint(equalTo: previewBox.topAnchor, constant: 48),
            rule.heightAnchor.constraint(equalToConstant: 1),
            body.topAnchor.constraint(equalTo: rule.bottomAnchor, constant: Design.inset),
            body.leadingAnchor.constraint(equalTo: previewBox.leadingAnchor, constant: 10),
            body.trailingAnchor.constraint(equalTo: previewBox.trailingAnchor, constant: -10),
            body.bottomAnchor.constraint(equalTo: detailBar.topAnchor, constant: -Design.margin),
            detailBar.leadingAnchor.constraint(equalTo: previewBox.leadingAnchor, constant: Design.gap),
            detailBar.trailingAnchor.constraint(equalTo: previewBox.trailingAnchor, constant: -Design.gap),
            detailBar.bottomAnchor.constraint(equalTo: previewBox.bottomAnchor, constant: -Design.gap),
            detailBar.heightAnchor.constraint(equalToConstant: 48),
            detailIcon.leadingAnchor.constraint(equalTo: detailBar.leadingAnchor, constant: Design.inset),
            detailIcon.centerYAnchor.constraint(equalTo: detailBar.centerYAnchor),
            detailIcon.widthAnchor.constraint(equalToConstant: 15),
            detailIcon.heightAnchor.constraint(equalToConstant: 15),
            infoLabel.leadingAnchor.constraint(equalTo: detailIcon.trailingAnchor, constant: Design.gap),
            infoLabel.trailingAnchor.constraint(lessThanOrEqualTo: detailBar.trailingAnchor, constant: -Design.inset),
            undoButton.trailingAnchor.constraint(equalTo: detailBar.trailingAnchor, constant: -Design.inset),
            undoButton.centerYAnchor.constraint(equalTo: detailBar.centerYAnchor),
            infoLabel.centerYAnchor.constraint(equalTo: detailBar.centerYAnchor),
            footerLine.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -10),
            foot.topAnchor.constraint(equalTo: footerLine.bottomAnchor),
            foot.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            foot.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            foot.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
            footer.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 18),
            footer.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -18),
            footer.bottomAnchor.constraint(equalTo: effect.bottomAnchor, constant: -10),
        ])
        applyTexts()
    }

    /// Bir kez kurulan görünümlerin yazıları; dil değişince yeniden uygulanır.
    func applyTexts() {
        configureAction(settingsButton, "gearshape", L("Ayarlar", "Settings"), nil)
        settingsButton.action = #selector(settingsTapped)
        configureAction(clearButton, "trash", L("Geçmişi temizle…", "Clear history…"), nil)
        clearButton.action = #selector(clearTapped)
        let placeholder = L("Geçmişte ara…", "Search history…")
        search.placeholderAttributedString = NSAttributedString(string: placeholder,
            attributes: [.font: Design.search, .foregroundColor: Design.muted])
        search.setAccessibilityLabel(L("Geçmişte ara", "Search history"))
        let names = [L("Metin", "Text"), L("Görseller", "Images"), L("Linkler", "Links")]
        for (i, button) in tabButtons.enumerated() {
            button.rename(names[i])
            button.toolTip = "\(button.title) (⌃\(i + 1))"
        }
        pinButton.rename("", spoken: L("Yalnızca sabitlenenler", "Pinned items only"))
        pinButton.toolTip = L("Yalnızca sabitlenenler", "Pinned items only")
        banner.applyTexts()
        undoButton.title = L("Geri al", "Undo")
        previewText.setAccessibilityLabel(L("Önizleme", "Preview"))
        previewImage.setAccessibilityLabel(L("Görsel önizleme", "Image preview"))
        table.setAccessibilityLabel(L("Geçmiş listesi", "History list"))
        grid.setAccessibilityLabel(L("Görseller", "Images"))
    }

    func configureAction(_ button: NSButton, _ symbol: String, _ title: String, _ shortcut: ShortcutAction?) {
        var hint = title
        if let shortcut, !shortcuts.combo(shortcut).isEmpty {
            hint += " (" + shortcuts.combo(shortcut).display + ")"
        }
        guard button.toolTip != hint else { return }
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?
            .withSymbolConfiguration(.init(pointSize: button === settingsButton || button === clearButton ? 16 : 14,
                                           weight: .medium))
        button.imagePosition = .imageOnly
        button.bezelStyle = .accessoryBarAction
        button.isBordered = true
        button.showsBorderOnlyWhileMouseInside = true
        button.refusesFirstResponder = true
        button.contentTintColor = Design.muted
        button.target = self
        button.action = #selector(previewAction(_:))
        button.toolTip = hint
        button.setAccessibilityLabel(title)
    }

    private func buildList() {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("c"))
        column.width = Design.listWidth
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.intercellSpacing = .zero
        table.rowHeight = 50
        table.backgroundColor = .clear
        table.selectionHighlightStyle = .none
        table.refusesFirstResponder = true
        table.allowsMultipleSelection = false
        table.allowsEmptySelection = false
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(tableDoubleClicked)
        table.frame = NSRect(x: 0, y: 0, width: Design.listWidth, height: 400)
        table.autoresizingMask = [.width]
        table.menuProvider = { [weak self] in self?.contextMenu(forItemAt: $0) }

        let layout = NSCollectionViewFlowLayout()
        layout.minimumInteritemSpacing = Design.gap
        layout.minimumLineSpacing = Design.unit
        layout.sectionInset = NSEdgeInsets(top: Design.unit, left: Design.margin, bottom: Design.unit, right: Design.margin)
        grid.collectionViewLayout = layout
        grid.frame = NSRect(x: 0, y: 0, width: Design.listWidth, height: 400)
        grid.autoresizingMask = [.width]
        grid.dataSource = self
        grid.delegate = self
        grid.isSelectable = true
        grid.allowsMultipleSelection = false
        grid.allowsEmptySelection = false
        grid.backgroundColors = [.clear]
        grid.register(ImageCell.self, forItemWithIdentifier: ImageCell.reuseID)
        grid.doubleClickHandler = { [weak self] in self?.doubleClicked(at: $0) }
        grid.menuProvider = { [weak self] in self?.contextMenu(forItemAt: $0) }

        for (scroll, document) in [(listScroll, table as NSView), (gridScroll, grid as NSView)] {
            scroll.scrollerStyle = .overlay
            scroll.documentView = document
            scroll.hasVerticalScroller = true
            scroll.autohidesScrollers = true
            scroll.drawsBackground = false
        }
    }

    /// "Her zaman göster" ayarında da çubuk yer kaplamasın: aksi halde ızgara iki sütuna düşer.
    @objc func useOverlayScrollers() {
        for scroll in [listScroll, gridScroll, previewScroll] { scroll.scrollerStyle = .overlay }
    }

    private func place(_ views: [NSView], in parent: NSView) {
        for v in views {
            v.translatesAutoresizingMaskIntoConstraints = false
            parent.addSubview(v)
        }
    }

    private func pin(_ view: NSView, to parent: NSView, insets: NSEdgeInsets = NSEdgeInsets()) {
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: parent.leadingAnchor, constant: insets.left),
            view.trailingAnchor.constraint(equalTo: parent.trailingAnchor, constant: -insets.right),
            view.topAnchor.constraint(equalTo: parent.topAnchor, constant: insets.top),
            view.bottomAnchor.constraint(equalTo: parent.bottomAnchor, constant: -insets.bottom),
        ])
    }
}

/// Yalnızca pencerenin alt iki köşesi yuvarlatılır.
private final class FooterSurface: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSBezierPath(rect: bounds).addClip()
        let r = Design.panelRadius
        Design.canvas.setFill()
        NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: bounds.width, height: bounds.height + r),
                     xRadius: r, yRadius: r).fill()
    }
}
