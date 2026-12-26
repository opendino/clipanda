import AppKit
import CoreGraphics
import Foundation

// Uygulama simgesi: tamamen CoreGraphics ile çizilir, iconutil ile .icns üretilir.
// Kullanım: swift Tools/MakeIcon.swift

// MARK: - Yol ayarları

let scriptArg = CommandLine.arguments.first ?? "Tools/MakeIcon.swift"
var scriptURL = URL(fileURLWithPath: scriptArg)
if !scriptArg.hasPrefix("/") {
    scriptURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        .appendingPathComponent(scriptArg)
}
var root = scriptURL.deletingLastPathComponent().deletingLastPathComponent().standardizedFileURL
if !FileManager.default.fileExists(atPath: root.appendingPathComponent("SPEC-v2.md").path) {
    root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).standardizedFileURL
}
let resources = root.appendingPathComponent("Resources")
let buildDir = root.appendingPathComponent("build")
let iconsetDir = buildDir.appendingPathComponent("AppIcon.iconset")

try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
try FileManager.default.createDirectory(at: buildDir, withIntermediateDirectories: true)

// MARK: - Çizim yardımcıları

let canvas: CGFloat = 1024

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: CGColorSpaceCreateDeviceRGB(),
            components: [r / 255, g / 255, b / 255, a])!
}

/// Düz köşeli değil, Big Sur ikon ızgarasına yaklaşan yumuşak "squircle" köşeleri.
func roundedPath(_ rect: CGRect, radius r: CGFloat, squircle: Bool = false) -> CGPath {
    let p = CGMutablePath()
    let k: CGFloat = squircle ? 0.62 : 0.5523
    let minX = rect.minX, minY = rect.minY, maxX = rect.maxX, maxY = rect.maxY
    p.move(to: CGPoint(x: minX + r, y: minY))
    p.addLine(to: CGPoint(x: maxX - r, y: minY))
    p.addCurve(to: CGPoint(x: maxX, y: minY + r),
               control1: CGPoint(x: maxX - r + k * r, y: minY),
               control2: CGPoint(x: maxX, y: minY + r - k * r))
    p.addLine(to: CGPoint(x: maxX, y: maxY - r))
    p.addCurve(to: CGPoint(x: maxX - r, y: maxY),
               control1: CGPoint(x: maxX, y: maxY - r + k * r),
               control2: CGPoint(x: maxX - r + k * r, y: maxY))
    p.addLine(to: CGPoint(x: minX + r, y: maxY))
    p.addCurve(to: CGPoint(x: minX, y: maxY - r),
               control1: CGPoint(x: minX + r - k * r, y: maxY),
               control2: CGPoint(x: minX, y: maxY - r + k * r))
    p.addLine(to: CGPoint(x: minX, y: minY + r))
    p.addCurve(to: CGPoint(x: minX + r, y: minY),
               control1: CGPoint(x: minX, y: minY + r - k * r),
               control2: CGPoint(x: minX + r - k * r, y: minY))
    p.closeSubpath()
    return p
}

func linearGradient(_ ctx: CGContext, from a: CGPoint, to b: CGPoint,
                    stops: [(CGFloat, CGColor)]) {
    let colors = stops.map { $0.1 } as CFArray
    let locations = stops.map { $0.0 }
    guard let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                             colors: colors, locations: locations) else { return }
    ctx.drawLinearGradient(g, start: a, end: b, options: [])
}

func radialGradient(_ ctx: CGContext, center: CGPoint, radius: CGFloat,
                    stops: [(CGFloat, CGColor)]) {
    let colors = stops.map { $0.1 } as CFArray
    let locations = stops.map { $0.0 }
    guard let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                             colors: colors, locations: locations) else { return }
    ctx.drawRadialGradient(g, startCenter: center, startRadius: 0,
                           endCenter: center, endRadius: radius, options: [])
}

func drawLine(_ ctx: CGContext, _ rect: CGRect, color: CGColor) {
    ctx.setFillColor(color)
    ctx.addPath(roundedPath(rect, radius: rect.height / 2))
    ctx.fillPath()
}

// MARK: - Ana çizim

func makeBaseImage(pixels: Int = 1024) -> CGImage {
    let compact = pixels <= 32
    let tiny = pixels == 16
    guard let ctx = CGContext(data: nil, width: Int(canvas), height: Int(canvas),
                              bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        fatalError("CGContext oluşturulamadı")
    }
    // Koordinatları üstten sola doğru kullanalım (çizim kodu okunaklı kalsın).
    ctx.translateBy(x: 0, y: canvas)
    ctx.scaleBy(x: 1, y: -1)
    ctx.interpolationQuality = .high

    let inset: CGFloat = tiny ? 64 : (compact ? 96 : 100)
    let iconRect = CGRect(x: 0, y: 0, width: canvas, height: canvas).insetBy(dx: inset, dy: inset)
    let squircle = roundedPath(iconRect, radius: 208, squircle: true)

    let white = rgb(255, 255, 255)
    let ink = rgb(29, 20, 110, 0.42)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -17), blur: 32, color: rgb(20, 12, 70, 0.32))
    ctx.addPath(squircle)
    ctx.setFillColor(white)
    ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()
    linearGradient(ctx, from: CGPoint(x: 180, y: 80), to: CGPoint(x: 840, y: 940),
                   stops: [(0, rgb(139, 124, 255)), (0.45, rgb(82, 73, 231)), (1, rgb(38, 28, 154))])
    radialGradient(ctx, center: CGPoint(x: 910, y: 155), radius: 690,
                   stops: [(0, rgb(65, 177, 255, 0.84)), (1, rgb(79, 108, 255, 0))])
    ctx.setStrokeColor(rgb(255, 255, 255, 0.28))
    ctx.setLineWidth(8)
    ctx.addPath(squircle)
    ctx.strokePath()
    ctx.restoreGState()

    // Yüz ve panonun gövdesi tek bir yüzey. Küçük boyda dış pay daralır.
    ctx.saveGState()
    if compact {
        ctx.translateBy(x: 512, y: 512)
        ctx.scaleBy(x: 1.09, y: 1.09)
        ctx.translateBy(x: -512, y: -512)
    }
    let graphite = rgb(17, 18, 41)
    func surface(_ path: CGPath, _ top: CGColor, _ bottom: CGColor,
                 lift: CGFloat = 0, rim: CGFloat = 0) {
        let bounds = path.boundingBoxOfPath
        if lift > 0 {
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -lift), blur: lift * 1.8, color: ink)
            ctx.setFillColor(bottom)
            ctx.addPath(path)
            ctx.fillPath()
            ctx.restoreGState()
        }
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        linearGradient(ctx, from: CGPoint(x: 512, y: bounds.minY), to: CGPoint(x: 512, y: bounds.maxY),
                       stops: [(0, top), (1, bottom)])
        if rim > 0 && !compact {
            ctx.setStrokeColor(rgb(255, 255, 255, rim))
            ctx.setLineWidth(8)
            ctx.addPath(path)
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    for x in [282, 742] {
        let ear = CGPath(ellipseIn: CGRect(x: x - 104, y: 215, width: 208, height: 208), transform: nil)
        surface(ear, rgb(47, 48, 82), graphite, lift: 14, rim: 0.13)
    }
    let face = CGMutablePath()
    face.move(to: CGPoint(x: 418, y: 290))
    face.addLine(to: CGPoint(x: 606, y: 290))
    face.addCurve(to: CGPoint(x: 812, y: 582),
                  control1: CGPoint(x: 755, y: 290), control2: CGPoint(x: 812, y: 443))
    face.addCurve(to: CGPoint(x: 586, y: 802),
                  control1: CGPoint(x: 812, y: 730), control2: CGPoint(x: 743, y: 802))
    face.addLine(to: CGPoint(x: 438, y: 802))
    face.addCurve(to: CGPoint(x: 212, y: 582),
                  control1: CGPoint(x: 281, y: 802), control2: CGPoint(x: 212, y: 730))
    face.addCurve(to: CGPoint(x: 418, y: 290),
                  control1: CGPoint(x: 212, y: 443), control2: CGPoint(x: 269, y: 290))
    face.closeSubpath()
    surface(face, white, rgb(222, 229, 255), lift: 22, rim: 0.65)

    ctx.restoreGState()

    // Küçük boylarda mandalın yuvası tam bir piksel yüksekliğinde.
    let claspRect = compact ? CGRect(x: 384, y: 192, width: 256, height: tiny ? 192 : 160)
                            : CGRect(x: 404, y: 218, width: 216, height: 132)
    let clamp = roundedPath(claspRect, radius: 50, squircle: true)
    surface(clamp, rgb(197, 255, 255), rgb(86, 207, 251), lift: 11, rim: 0.55)
    let slot = compact ? CGRect(x: 448, y: 256, width: 128, height: tiny ? 64 : 32)
                       : CGRect(x: 458, y: 261, width: 108, height: 38)
    drawLine(ctx, slot, color: rgb(42, 43, 120))

    for side: CGFloat in [-1, 1] {
        ctx.saveGState()
        ctx.translateBy(x: 512 + side * (compact ? 160 : 135), y: 536)
        if compact { ctx.scaleBy(x: 1.16, y: 1.06) }
        ctx.rotate(by: -side * 0.62)
        let mask = CGPath(ellipseIn: CGRect(x: -72, y: -103, width: 144, height: 206), transform: nil)
        surface(mask, rgb(46, 46, 76), graphite)
        ctx.restoreGState()
        if !compact {
            ctx.setFillColor(white)
            ctx.fillEllipse(in: CGRect(x: 512 + side * 116 - 19, y: 497, width: 38, height: 38))
        }
    }

    if compact {
        ctx.translateBy(x: 512, y: 672)
        ctx.scaleBy(x: 1.18, y: 1.12)
        ctx.translateBy(x: -512, y: -642)
    }
    let nose = CGMutablePath()
    nose.move(to: CGPoint(x: 512, y: 605))
    nose.addCurve(to: CGPoint(x: 568, y: 630),
                  control1: CGPoint(x: 550, y: 605), control2: CGPoint(x: 568, y: 609))
    nose.addCurve(to: CGPoint(x: 512, y: 680),
                  control1: CGPoint(x: 568, y: 649), control2: CGPoint(x: 534, y: 680))
    nose.addCurve(to: CGPoint(x: 456, y: 630),
                  control1: CGPoint(x: 490, y: 680), control2: CGPoint(x: 456, y: 649))
    nose.addCurve(to: CGPoint(x: 512, y: 605),
                  control1: CGPoint(x: 456, y: 609), control2: CGPoint(x: 474, y: 605))
    surface(nose, rgb(46, 46, 76), graphite)

    guard let image = ctx.makeImage() else { fatalError("Görsel oluşturulamadı") }
    return image
}

// MARK: - Ölçekleme

func render(_ image: CGImage, at size: Int) -> CGImage {
    guard let ctx = CGContext(data: nil, width: size, height: size,
                              bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        fatalError("Ölçekleme bağlamı oluşturulamadı")
    }
    ctx.interpolationQuality = .high
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
    guard let out = ctx.makeImage() else { fatalError("Ölçeklenen görsel oluşturulamadı") }
    return out
}

/// Büyük boyutları ardışık yarılama ile üret.
func downsample(_ image: CGImage, to size: Int) -> CGImage {
    var current = image
    var currentSize = image.width
    while currentSize >= size * 2 {
        let next = max(size, currentSize / 2)
        current = render(current, at: next)
        currentSize = next
    }
    return currentSize == size ? current : render(current, at: size)
}

func pngData(_ image: CGImage) -> Data {
    guard let data = NSBitmapImageRep(cgImage: image)
        .representation(using: .png, properties: [:]) else {
        fatalError("PNG kodlanamadı")
    }
    return data
}

// MARK: - Üretim

let base = makeBaseImage()
let compact = makeBaseImage(pixels: 32)
try pngData(base).write(to: resources.appendingPathComponent("AppIcon-1024.png"))
print("AppIcon-1024.png yazıldı")

if FileManager.default.fileExists(atPath: iconsetDir.path) {
    try FileManager.default.removeItem(at: iconsetDir)
}
try FileManager.default.createDirectory(at: iconsetDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: iconsetDir) }

let sizes: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]
for (name, size) in sizes {
    let master = size == 16 ? makeBaseImage(pixels: 16) : (size == 32 ? compact : base)
    let image = size <= 32 ? render(master, at: size) : downsample(master, to: size)
    try pngData(image).write(to: iconsetDir.appendingPathComponent(name))
}

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", "-o",
                      resources.appendingPathComponent("AppIcon.icns").path,
                      iconsetDir.path]
try iconutil.run()
iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0 else {
    fatalError("iconutil başarısız (durum \(iconutil.terminationStatus))")
}
print("AppIcon.icns yazıldı")
