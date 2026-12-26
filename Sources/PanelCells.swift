import AppKit

/// Küçük yuvarlatılmış tuş rozeti (⌘1…⌘9).
@MainActor
final class KeycapView: NSView {
    var text: String = "" {
        didSet {
            isHidden = text.isEmpty
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }
    var selected = false { didSet { needsDisplay = true } }
    private let font = Design.key

    override var intrinsicContentSize: NSSize {
        guard !text.isEmpty else { return NSSize(width: 0, height: 19) }
        return NSSize(width: ceil((text as NSString).size(withAttributes: [.font: font]).width) + 10, height: 19)
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: Design.keyRadius, yRadius: Design.keyRadius)
        (selected ? NSColor.black.withAlphaComponent(0.10) : Design.keycap).setFill()
        path.fill()
        (selected ? NSColor.white.withAlphaComponent(0.45) : Design.line).setStroke()
        path.lineWidth = 1
        path.stroke()
        (text as NSString).draw(at: NSPoint(x: 6, y: 2.5), withAttributes: [
            .font: font, .foregroundColor: selected ? NSColor.white : Design.muted])
    }
}

/// Seçim kart üzerinde çizilir; satır görünümü yalnızca seçim durumunu karta aktarır.
@MainActor
final class PanelRowView: NSTableRowView {
    override var isSelected: Bool { didSet { subviews.forEach { ($0 as? RowView)?.selected = isSelected } } }
    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        (subview as? RowView)?.selected = isSelected
    }
    override func drawSelection(in dirtyRect: NSRect) {}
    override func drawBackground(in dirtyRect: NSRect) {}
}

/// Kaynak, içerik, zaman ve hızlı yapıştırma tuşu.
@MainActor
final class RowView: NSTableCellView {
    static let reuseID = NSUserInterfaceItemIdentifier("row")
    let icon = NSImageView()
    let title = NSTextField(labelWithString: "")
    let subtitle = NSTextField(labelWithString: "")
    let meta = KeycapView()
    let pin = NSImageView()
    private var tracking: NSTrackingArea?
    private var hovered = false { didSet { needsDisplay = true } }
    var selected = false {
        didSet {
            applyColors()
            needsDisplay = true
            setAccessibilitySelected(selected)
        }
    }

    init() {
        super.init(frame: .zero)
        identifier = RowView.reuseID
        title.font = Design.title
        subtitle.font = Design.caption
        for label in [title, subtitle] {
            label.lineBreakMode = .byTruncatingTail
            label.cell?.usesSingleLineMode = true
            label.setContentCompressionResistancePriority(.defaultLow - 1, for: .horizontal)
        }
        icon.imageScaling = .scaleProportionallyUpOrDown
        pin.contentTintColor = .systemOrange
        pin.imageScaling = .scaleProportionallyUpOrDown

        for v in [icon, title, subtitle, pin, meta] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 22),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 26),
            icon.heightAnchor.constraint(equalToConstant: 26),
            title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10),
            title.trailingAnchor.constraint(lessThanOrEqualTo: pin.leadingAnchor, constant: -8),
            title.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            subtitle.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            subtitle.trailingAnchor.constraint(lessThanOrEqualTo: pin.leadingAnchor, constant: -8),
            subtitle.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -7),
            meta.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -22),
            meta.centerYAnchor.constraint(equalTo: centerYAnchor),
            meta.widthAnchor.constraint(equalToConstant: 31),
            pin.trailingAnchor.constraint(equalTo: meta.leadingAnchor, constant: -8),
            pin.centerYAnchor.constraint(equalTo: centerYAnchor),
            pin.widthAnchor.constraint(equalToConstant: 12),
            pin.heightAnchor.constraint(equalToConstant: 12),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        prepare()
    }

    required init?(coder: NSCoder) { fatalError() }

    func prepare() {
        icon.image = nil
        icon.contentTintColor = Design.muted
        subtitle.stringValue = ""
        meta.text = ""
        pin.image = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: L("Sabitlendi", "Pinned"))
        pin.isHidden = true
        toolTip = nil
        hovered = false
        applyColors()
    }

    private func applyColors() {
        title.textColor = selected ? .white : Design.ink
        subtitle.textColor = selected ? .white : Design.muted
        if icon.image?.isTemplate == true { icon.contentTintColor = selected ? .white : Design.muted }
        meta.selected = selected
        // Turuncu iğne seçili (mavi) satırda da seçilebilsin.
        pin.contentTintColor = selected ? .white : .systemOrange
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        tracking = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        if let tracking { addTrackingArea(tracking) }
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }

    override func draw(_ dirtyRect: NSRect) {
        guard selected || hovered else { return }
        let r = bounds.insetBy(dx: Design.inset, dy: 1)
        (selected ? Design.selection : Design.hover).setFill()
        NSBezierPath(roundedRect: r, xRadius: Design.rowRadius, yRadius: Design.rowRadius).fill()
    }
}

/// Sağ tık / ⌃-tık: menü, imlecin altındaki satır için üretilir; boş alanda menü yoktur.
@MainActor
final class PanelTableView: NSTableView {
    var menuProvider: ((Int) -> NSMenu?)?

    override func menu(for event: NSEvent) -> NSMenu? {
        let index = row(at: convert(event.locationInWindow, from: nil))
        return index >= 0 ? menuProvider?(index) : nil
    }
}

/// Görsel ızgarası. Odak almaz (arama alanı odakta kalır).
@MainActor
final class ImageGridView: NSCollectionView {
    var doubleClickHandler: ((Int) -> Void)?
    var menuProvider: ((Int) -> NSMenu?)?

    override var acceptsFirstResponder: Bool { false }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        guard event.clickCount == 2,
              let path = indexPathForItem(at: convert(event.locationInWindow, from: nil)) else { return }
        doubleClickHandler?(path.item)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let path = indexPathForItem(at: convert(event.locationInWindow, from: nil)) else { return nil }
        return menuProvider?(path.item)
    }
}

/// Izgaradaki 10 pt köşeli kare hücre.
@MainActor
final class ImageTileView: NSView {
    var image: NSImage? { didSet { needsDisplay = true } }
    var caption = "" { didSet { needsDisplay = true } }
    var keyHint = "" { didSet { needsDisplay = true } }
    var pinned = false { didSet { needsDisplay = true } }
    var selected = false {
        didSet {
            needsDisplay = true
            setAccessibilitySelected(selected)
        }
    }
    private let font = Design.small

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 1.5, dy: 1.5)
        let path = NSBezierPath(roundedRect: r, xRadius: Design.rowRadius, yRadius: Design.rowRadius)
        Design.canvas.setFill()
        path.fill()
        if selected {
            Design.tint.setFill()
            path.fill()
            Design.accent.setStroke()
            path.lineWidth = 3
        } else {
            Design.line.setStroke()
            path.lineWidth = 1
        }
        path.stroke()

        let captionHeight: CGFloat = 16
        let imageBox = NSRect(x: r.minX + 7, y: r.minY + captionHeight + 5,
                              width: r.width - 14, height: r.height - captionHeight - 12)
        if let image {
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.22)
            shadow.shadowBlurRadius = 4
            shadow.shadowOffset = NSSize(width: 0, height: -1)
            shadow.set()
            image.drawFitted(in: imageBox)
            NSGraphicsContext.restoreGraphicsState()
        } else {
            NSImage.symbol("photo", size: 28, color: .tertiaryLabelColor)?
                .drawFitted(in: imageBox.insetBy(dx: 30, dy: 30), upscale: false)
        }

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingTail
        (caption as NSString).draw(in: NSRect(x: r.minX + 6, y: r.minY + 4, width: r.width - 12, height: 14),
                                   withAttributes: [.font: font, .paragraphStyle: paragraph,
                                                    .foregroundColor: selected ? Design.accent
                                                                               : Design.muted])
        if !keyHint.isEmpty { drawKeyHint(in: r) }
        if pinned { drawPin(in: r) }
    }

    private func drawKeyHint(in r: NSRect) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: Design.key,
            .foregroundColor: NSColor.white]
        let width = ceil((keyHint as NSString).size(withAttributes: attributes).width) + 8
        let box = NSRect(x: r.minX + 6, y: r.maxY - 23, width: width, height: 17)
        NSColor.black.withAlphaComponent(0.76).setFill()
        NSBezierPath(roundedRect: box, xRadius: Design.keyRadius, yRadius: Design.keyRadius).fill()
        (keyHint as NSString).draw(at: NSPoint(x: box.minX + 4, y: box.minY + 1.5), withAttributes: attributes)
    }

    private func drawPin(in r: NSRect) {
        let circle = NSRect(x: r.maxX - 25, y: r.maxY - 25, width: 19, height: 19)
        NSColor.systemOrange.setFill()
        NSBezierPath(ovalIn: circle).fill()
        NSImage.symbol("pin.fill", size: 10, weight: .semibold, color: .white)?
            .drawFitted(in: circle.insetBy(dx: 4, dy: 4), upscale: false)
    }
}

@MainActor
final class ImageCell: NSCollectionViewItem {
    static let reuseID = NSUserInterfaceItemIdentifier("imageCell")
    private(set) var rowID: Int64 = 0
    /// Bu hücre için süren küçük resim isteği.
    var load: Operation?
    var tile: ImageTileView { view as! ImageTileView }

    override func loadView() { view = ImageTileView() }
    override var isSelected: Bool { didSet { tile.selected = isSelected } }

    func configure(id: Int64, caption: String, pinned: Bool, keyHint: String) {
        load?.cancel()
        load = nil
        rowID = id
        tile.image = nil
        tile.caption = caption
        tile.pinned = pinned
        tile.keyHint = keyHint
        tile.selected = isSelected
    }
}
