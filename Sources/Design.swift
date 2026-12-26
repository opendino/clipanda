import AppKit

/// Tüm pencerelerde aynı yüzey, seçim ve okunabilirlik kuralları.
enum Design {
    static let listWidth: CGFloat = 432
    static let unit: CGFloat = 4
    static let gap = 2 * unit
    static let inset = 3 * unit
    static let margin = 4 * unit
    static let keyRadius: CGFloat = 5
    static let rowRadius: CGFloat = 10
    static let cardRadius: CGFloat = 14
    static let panelRadius: CGFloat = 20

    static let search = NSFont.systemFont(ofSize: 17)
    static let heading = NSFont.systemFont(ofSize: 16, weight: .semibold)
    static let title = NSFont.systemFont(ofSize: 14, weight: .medium)
    static let body = NSFont.systemFont(ofSize: 13)
    static let strong = NSFont.systemFont(ofSize: 13, weight: .semibold)
    static let caption = NSFont.systemFont(ofSize: 12)
    static let small = NSFont.systemFont(ofSize: 11, weight: .medium)
    static let key = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
    static let mono = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
    static let display = NSFont.systemFont(ofSize: 26, weight: .bold)
    static let badge = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold)

    static func rgb(_ hex: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: 1)
    }

    // AppKit bazı sistemlerde yüksek kontrast görünümünü de Aqua adıyla döndürür.
    static var increaseContrast: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }

    private static func pair(_ light: Int, _ dark: Int, contrast: (Int, Int)? = nil) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            if let contrast, increaseContrast() {
                return rgb(isDark ? contrast.1 : contrast.0)
            }
            return rgb(isDark ? dark : light)
        }
    }

    static let paper = pair(0xffffff, 0x232429, contrast: (0xffffff, 0x111216))
    static let canvas = pair(0xf4f5fa, 0x1a1b20)
    static let ink = pair(0x191b28, 0xf6f6fd, contrast: (0, 0xffffff))
    static let muted = pair(0x55596a, 0xb9bdce, contrast: (0x262737, 0xf5f5ff))
    static let line = pair(0xdcdfe9, 0x42434e, contrast: (0x575866, 0xc2c4d1))
    static let keycap = pair(0xf0f1f6, 0x353640)
    static let hover = pair(0xeff0fa, 0x333544)
    static let tint = pair(0xe9e8ff, 0x383665)
    static let accent = pair(0x4437bd, 0xbcbaff, contrast: (0x291391, 0xeceaff))
    static let selection = pair(0x5045ce, 0x554ad3, contrast: (0x271593, 0x4130b7))
    static let warning = pair(0x914308, 0xffc78a)
    static let caution = pair(0xfff1db, 0x412d20)
    static let danger = pair(0xb11c32, 0xff9cab)
    static let success = pair(0x116647, 0x83dfc0)

    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
}

/// NSColor çizim sırasında çözülür. Tema değişince katmanda eski bir CGColor kalmaz.
@MainActor
final class Surface: NSView {
    var fill: NSColor { didSet { needsDisplay = true } }
    var stroke: NSColor? { didSet { needsDisplay = true } }
    let radius: CGFloat

    init(_ fill: NSColor, radius: CGFloat = 0, stroke: NSColor? = nil) {
        self.fill = fill
        self.radius = radius
        self.stroke = stroke
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }
    required init?(coder: NSCoder) { fatalError() }

    // Tek renkli yüzeyler Retina çözünürlükte ayrı bitmap ayırmasın.
    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = fill.cgColor
        layer?.cornerRadius = radius
        layer?.borderWidth = stroke == nil ? 0 : 1
        layer?.borderColor = stroke?.cgColor
    }

    // cacheDisplay ve yazdırma gibi katmansız çizim yolları.
    override func draw(_ dirtyRect: NSRect) {
        let inset: CGFloat = stroke == nil ? 0 : 0.5
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: inset, dy: inset), xRadius: radius, yRadius: radius)
        fill.setFill()
        path.fill()
        if let stroke {
            stroke.setStroke()
            path.stroke()
        }
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}
