import AppKit

extension NSImage {
    /// Tek renge boyanmış SF Symbol (çizim içinde kullanmak için).
    static func symbol(_ name: String, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size, weight: weight)
                .applying(NSImage.SymbolConfiguration(paletteColors: [color])))
    }

    /// Görseli oranını bozmadan verilen dikdörtgenin ortasına çizer.
    func drawFitted(in box: NSRect, upscale: Bool = true) {
        guard size.width > 0, size.height > 0 else { return }
        var ratio = min(box.width / size.width, box.height / size.height)
        if !upscale { ratio = min(1, ratio) }
        let fitted = NSSize(width: size.width * ratio, height: size.height * ratio)
        draw(in: NSRect(x: box.midX - fitted.width / 2, y: box.midY - fitted.height / 2,
                        width: fitted.width, height: fitted.height),
             from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
}

/// Borderless panel that can take keyboard focus without activating the app,
/// so the app you were typing in stays frontmost and receives the paste.
@MainActor
final class KeyPanel: NSPanel {
    /// true dönerse olay tüketilmiştir. false dönen yol yan etkisiz olmalı (iki kez çağrılabilir).
    var keyHandler: ((NSEvent) -> Bool)?
    var closeHandler: (() -> Void)?
    /// ⌘W (ana menüdeki "Kapat").
    override func performClose(_ sender: Any?) { closeHandler?() }
    /// Çerçevesiz pencerede "Kapat" kendiliğinden devre dışı kalır.
    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        menuItem.action == #selector(NSWindow.performClose(_:)) || super.validateMenuItem(menuItem)
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, keyHandler?(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }

    /// Ok, ↩, Esc, ⇥ gibi tuşlar arama alanına ulaşmadan önce panelden geçer.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, keyHandler?(event) == true { return }
        super.sendEvent(event)
    }
}

/// Özel "hap" sekme / aç-kapa düğmesi (simge + ad + adet rozeti).
@MainActor
final class PillButton: NSView {
    private let symbolName: String
    private(set) var title: String
    private var tracking: NSTrackingArea?
    private var hovered = false { didSet { needsDisplay = true } }
    var onTap: (() -> Void)?

    var selected = false {
        didSet {
            guard oldValue != selected else { return }
            if !Design.reduceMotion {
                let fade = CATransition()
                fade.duration = 0.15
                layer?.add(fade, forKey: "fade")
            }
            needsDisplay = true
            setAccessibilityValue(selected ? 1 : 0)
        }
    }
    var count: Int = 0 {
        didSet {
            invalidateIntrinsicContentSize()
            needsDisplay = true
            applyLabel()
        }
    }
    private var spoken: String
    private let showsCount: Bool

    private let font = Design.strong
    private let badgeFont = Design.badge

    init(symbol: String, title: String, spoken: String? = nil, showsCount: Bool = true, role: NSAccessibility.Role = .radioButton) {
        self.showsCount = showsCount
        symbolName = symbol
        self.title = title
        self.spoken = spoken ?? title
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(role)
        setAccessibilityLabel(self.spoken)
        setAccessibilityValue(0)
        setContentCompressionResistancePriority(.defaultHigh - 300, for: .horizontal)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Dil değişince.
    func rename(_ title: String, spoken: String? = nil) {
        self.title = title
        self.spoken = spoken ?? title
        invalidateIntrinsicContentSize()
        needsDisplay = true
        applyLabel()
    }

    private func applyLabel() {
        setAccessibilityLabel(count > 0 ? "\(spoken), \(L("\(count) öğe", plural(count, "item")))" : spoken)
    }

    private var titleWidth: CGFloat {
        title.isEmpty ? 0 : ceil((title as NSString).size(withAttributes: [.font: font]).width)
    }
    private var badgeWidth: CGFloat {
        max(18, ceil(("\(count)" as NSString).size(withAttributes: [.font: badgeFont]).width) + 8)
    }

    override var intrinsicContentSize: NSSize {
        if title.isEmpty { return NSSize(width: 34, height: 28) }
        return NSSize(width: 9 + 15 + 5 + titleWidth + (showsCount ? 5 + badgeWidth : 0) + 9, height: 32)
    }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        let pill = NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2)
        if selected || hovered {
            (selected ? Design.tint : Design.hover).setFill()
            pill.fill()
        }
        if selected && Design.increaseContrast() {
            Design.accent.setStroke()
            pill.stroke()
        }
        let color = selected ? Design.accent : Design.muted
        let symbol = NSImage.symbol(symbolName, size: 12, weight: .medium, color: color)
        if title.isEmpty {
            symbol?.drawFitted(in: NSRect(x: bounds.midX - 8, y: bounds.midY - 7, width: 16, height: 14),
                               upscale: false)
            return
        }
        symbol?.drawFitted(in: NSRect(x: 9, y: bounds.midY - 7, width: 15, height: 14), upscale: false)
        let textHeight = ceil(font.ascender - font.descender)
        (title as NSString).draw(at: NSPoint(x: 29, y: bounds.midY - textHeight / 2),
                                 withAttributes: [.font: font, .foregroundColor: color])
        guard showsCount else { return }
        let badge = NSRect(x: 29 + titleWidth + 5, y: bounds.midY - 8, width: badgeWidth, height: 16)
        (selected ? Design.selection : Design.keycap).setFill()
        NSBezierPath(roundedRect: badge, xRadius: 8, yRadius: 8).fill()
        let attributes: [NSAttributedString.Key: Any] = [
            .font: badgeFont, .foregroundColor: selected ? NSColor.white : Design.muted]
        let text = "\(count)" as NSString
        let size = text.size(withAttributes: attributes)
        text.draw(at: NSPoint(x: badge.midX - size.width / 2, y: badge.midY - size.height / 2),
                  withAttributes: attributes)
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
    override func mouseDown(with event: NSEvent) { onTap?() }
    override var acceptsFirstResponder: Bool { !showsCount }
    override func keyDown(with event: NSEvent) {
        if event.characters == " " || event.characters == "\r" { onTap?() }
        else { super.keyDown(with: event) }
    }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
    }
    override func accessibilityPerformPress() -> Bool {
        onTap?()
        return true
    }
}

/// Boş geçmiş / sonuçsuz arama görünümü.
@MainActor
final class EmptyStateView: NSView {
    private let symbol = NSImageView()
    let reset = NSButton(title: "", target: nil, action: nil)
    let message = NSTextField(labelWithString: "")
    let detail = NSTextField(wrappingLabelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        symbol.imageScaling = .scaleProportionallyUpOrDown
        symbol.contentTintColor = Design.accent
        message.font = Design.heading
        message.textColor = Design.ink
        detail.font = Design.body
        detail.textColor = Design.muted
        detail.isSelectable = false
        for v in [message, detail] {
            v.alignment = .center
            v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        reset.bezelStyle = .rounded
        reset.refusesFirstResponder = true
        reset.isHidden = true
        for v in [symbol, message, detail, reset] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            symbol.centerXAnchor.constraint(equalTo: centerXAnchor),
            symbol.bottomAnchor.constraint(equalTo: centerYAnchor, constant: -36),
            symbol.widthAnchor.constraint(equalToConstant: 40),
            symbol.heightAnchor.constraint(equalToConstant: 40),
            message.topAnchor.constraint(equalTo: centerYAnchor, constant: 4),
            message.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            message.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            detail.topAnchor.constraint(equalTo: message.bottomAnchor, constant: 6),
            detail.centerXAnchor.constraint(equalTo: centerXAnchor),
            detail.widthAnchor.constraint(equalToConstant: 370),
            reset.centerXAnchor.constraint(equalTo: centerXAnchor),
            reset.topAnchor.constraint(equalTo: detail.bottomAnchor, constant: Design.margin),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        // Simgenin arkasında uygulama ikonundaki iki fiş.
        for direction: CGFloat in [-1, 1, 0] {
            NSGraphicsContext.saveGraphicsState()
            let transform = NSAffineTransform()
            transform.translateX(by: bounds.midX + 12 * direction, yBy: symbol.frame.midY - abs(direction) * 3)
            transform.rotate(byDegrees: -direction * 13)
            transform.concat()
            let card = NSBezierPath(roundedRect: NSRect(x: -33, y: -33, width: 66, height: 66),
                                    xRadius: Design.cardRadius, yRadius: Design.cardRadius)
            (direction == 0 ? Design.canvas : Design.tint).setFill()
            card.fill()
            Design.line.setStroke()
            card.stroke()
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    func configure(symbolName: String, text: String, detailText: String) {
        symbol.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)
        message.stringValue = text
        detail.stringValue = detailText
    }
}

/// Başlığın altındaki Erişilebilirlik izni uyarısı.
@MainActor
final class AccessibilityBanner: NSView {
    static var text: String {
        L("Otomatik yapıştırma için Erişilebilirlik izni gerekli", "Automatic pasting needs Accessibility permission")
    }
    let label = NSTextField(labelWithString: "")
    let button = NSButton(title: "", target: nil, action: nil)
    private let icon = NSImageView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        icon.contentTintColor = Design.warning
        label.font = Design.body
        label.textColor = Design.warning
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        button.refusesFirstResponder = true
        applyTexts()
        for v in [icon, label, button] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 15),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.trailingAnchor.constraint(lessThanOrEqualTo: button.leadingAnchor, constant: -8),
            button.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            button.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    func applyTexts() {
        label.stringValue = Self.text
        button.title = L("İzin ver…", "Allow…")
        button.toolTip = L("Erişilebilirlik izni ver", "Allow Accessibility access")
        icon.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill",
                             accessibilityDescription: L("Uyarı", "Warning"))
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        Design.caution.setFill()
        path.fill()
        Design.warning.withAlphaComponent(0.35).setStroke()
        path.stroke()
    }
}

struct KeycapChip: Equatable { let key: String; let label: String }

/// Gezinme tuşları sağ kenara yaslanır. Uzun özel kısayollar alt satıra geçer.
@MainActor
final class KeycapBar: NSView {
    private(set) var groups: [[KeycapChip]] = []
    var chips: [KeycapChip] { groups.flatMap { $0 } }
    /// Yerleşim henüz yapılmamışken satır hesabı için kullanılan genişlik.
    var preferredWidth: CGFloat = 492
    private let keyFont = Design.key
    private let labelFont = Design.small
    private let gap: CGFloat = 12

    override var isFlipped: Bool { true }

    func setGroups(_ newGroups: [[KeycapChip]]) {
        guard groups != newGroups else { return }
        groups = newGroups
        invalidateIntrinsicContentSize()
        needsDisplay = true
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(chips.map { "\($0.key) \($0.label)" }.joined(separator: ", "))
    }

    private func keyWidth(_ key: String) -> CGFloat {
        max(18, ceil((key as NSString).size(withAttributes: [.font: keyFont]).width) + 10)
    }

    private func chipWidth(_ chip: KeycapChip) -> CGFloat {
        keyWidth(chip.key) + 4 + ceil((chip.label as NSString).size(withAttributes: [.font: labelFont]).width)
    }

    func lines() -> [[KeycapChip]] {
        let limit = bounds.width > 0 ? bounds.width : preferredWidth
        var result: [[KeycapChip]] = [[]]
        var used: CGFloat = 0
        for chip in chips {
            let width = chipWidth(chip)
            if used + width > limit, used > 0 {
                result.append([])
                used = 0
            }
            result[result.count - 1].append(chip)
            used += width + gap
        }
        return result
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: CGFloat(lines().count) * 26)
    }

    override func draw(_ dirtyRect: NSRect) {
        for (row, line) in lines().enumerated() {
            var x: CGFloat = 0
            let y = CGFloat(row) * 26
            for (index, chip) in line.enumerated() {
                if groups.count > 1, chip == groups.last?.first {
                    let remaining = line[index...].reduce(CGFloat(0)) { $0 + chipWidth($1) + gap }
                    x = max(x, bounds.width - remaining + gap)
                }
                let kw = keyWidth(chip.key)
                let primary = chip.key == "↩"
                let keyRect = NSRect(x: x + 0.5, y: y + 3.5, width: kw - 1, height: 19)
                let capsule = NSBezierPath(roundedRect: keyRect, xRadius: Design.keyRadius, yRadius: Design.keyRadius)
                (primary ? Design.selection : Design.paper).setFill()
                capsule.fill()
                (primary ? Design.selection : Design.line).setStroke()
                capsule.stroke()
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: keyFont, .foregroundColor: primary ? NSColor.white : Design.ink]
                let size = (chip.key as NSString).size(withAttributes: attributes)
                (chip.key as NSString).draw(at: NSPoint(x: keyRect.midX - size.width / 2, y: keyRect.midY - size.height / 2),
                                            withAttributes: attributes)
                (chip.label as NSString).draw(at: NSPoint(x: x + kw + 4, y: y + 6),
                    withAttributes: [.font: labelFont, .foregroundColor: primary ? Design.accent : Design.muted])
                x += chipWidth(chip) + gap
            }
        }
    }
}
