import AppKit
import ImageIO

/// Her boyutu paketlenmiş kaynaktan kendi piksel ölçüsünde göster.
@MainActor
func saveIconSheet(root: String, folder: String) throws {
    let url = URL(fileURLWithPath: root).appendingPathComponent("Resources/AppIcon.icns")
    let source = try require(CGImageSourceCreateWithURL(url as CFURL, nil), "ICNS")
    var icons: [Int: CGImage] = [:]
    for index in 0..<CGImageSourceGetCount(source) {
        let image = try require(CGImageSourceCreateImageAtIndex(source, index, nil), "ICNS katmanı")
        if [16, 32, 128, 512].contains(image.width) && image.width == image.height {
            icons[image.width] = image
        }
    }
    let menu = Branding.menuBarIcon()
    expect(menu.isTemplate && menu.size == NSSize(width: 18, height: 18), "18 pt menü şablonu")
    let rep = try require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1152, pixelsHigh: 760,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0), "simge sayfası")
    let graphics = try require(NSGraphicsContext(bitmapImageRep: rep), "çizim alanı")
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = graphics
    let ctx = graphics.cgContext
    for dark in [false, true] {
        let left: CGFloat = dark ? 576 : 0
        let ink: NSColor = dark ? .white : .black
        NSColor(white: dark ? 0.12 : 0.97, alpha: 1).setFill()
        NSRect(x: left, y: 0, width: 576, height: 760).fill()
        func label(_ text: String, x: CGFloat, y: CGFloat) {
            let line = NSAttributedString(string: text, attributes: [
                .font: NSFont.systemFont(ofSize: 14, weight: .medium),
                .foregroundColor: ink.withAlphaComponent(0.7)])
            line.draw(at: CGPoint(x: left + x - round(line.size().width / 2), y: y))
        }
        for (pixels, x) in [(512, 288), (128, 100), (32, 235), (16, 337)] {
            let icon = try require(icons[pixels], "\(pixels) px")
            let y = pixels == 512 ? 500 : 120
            ctx.draw(icon, in: CGRect(x: Int(left) + x - pixels / 2, y: y - pixels / 2, width: pixels, height: pixels))
            label("\(pixels) px", x: CGFloat(x), y: pixels == 512 ? 231 : 24)
        }
        ink.withAlphaComponent(0.12).setFill()
        NSRect(x: left + 40, y: 201, width: 496, height: 1).fill()
        let frame = NSRect(x: left + 456, y: 102, width: 36, height: 36)
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        menu.draw(in: frame)
        ink.setFill()
        frame.fill(using: .sourceIn)
        ctx.endTransparencyLayer()
        label("Menü · 18 pt @2x", x: 474, y: 24)
    }
    let directory = URL(fileURLWithPath: folder, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try require(rep.representation(using: .png, properties: [:]), "PNG")
        .write(to: directory.appendingPathComponent("ikon.png"))
}
