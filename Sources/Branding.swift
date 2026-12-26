import AppKit

enum Branding {
    static let name = "Clipanda"

    /// Menü çubuğunda yüzün açık kısmını menü zemini oluşturur.
    static func menuBarIcon(size: CGFloat = 18) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.saveGState()
            defer { ctx.restoreGState() }
            ctx.translateBy(x: rect.minX, y: rect.maxY)
            ctx.scaleBy(x: rect.width / 18, y: -rect.height / 18)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            ctx.setFillColor(NSColor.black.cgColor)
            for x: CGFloat in [3, 15] {
                ctx.fillEllipse(in: CGRect(x: x - 2.75, y: 1.5, width: 5.5, height: 5.5))
            }
            func rounded(_ rect: CGRect, _ r: CGFloat) -> CGPath {
                CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
            }
            let outline = CGRect(x: 1, y: 3.5, width: 16, height: 13)
            ctx.addPath(rounded(outline, 5.5))
            ctx.fillPath()
            ctx.addPath(rounded(outline.insetBy(dx: 1.5, dy: 1.5), 4))
            ctx.setBlendMode(.clear)
            ctx.fillPath()
            ctx.setBlendMode(.normal)
            ctx.addPath(rounded(CGRect(x: 7, y: 1, width: 4, height: 5), 1.25))
            ctx.fillPath()
            ctx.setBlendMode(.clear)
            ctx.addPath(rounded(CGRect(x: 8, y: 2.5, width: 2, height: 1), 0.5))
            ctx.fillPath()
            ctx.setBlendMode(.normal)
            for side: CGFloat in [-1, 1] {
                ctx.saveGState()
                ctx.translateBy(x: 9 + side * 3.15, y: 9.25)
                ctx.rotate(by: -side * 0.62)
                ctx.fillEllipse(in: CGRect(x: -1.65, y: -2.4, width: 3.3, height: 4.8))
                ctx.restoreGState()
            }
            ctx.addPath(rounded(CGRect(x: 7.6, y: 11, width: 2.8, height: 2), 1))
            ctx.fillPath()
            ctx.endTransparencyLayer()
            return true
        }
        image.isTemplate = true
        return image
    }

    static func headerIcon(size: CGFloat = 18) -> NSImage {
        NSImage(named: "AppIcon") ?? menuBarIcon(size: size)
    }
}
