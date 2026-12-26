import AppKit
import ImageIO

private typealias Item = [(String, Data)]

private let fileType = NSPasteboard.PasteboardType.fileURL.rawValue
private let jpegType = "public.jpeg"
private let heicType = "public.heic"
private let webpType = "org.webmproject.webp"
private let gifType = "com.compuserve.gif"
private let icnsType = "com.apple.icns"
private let concealedType = "org.nspasteboard.ConcealedType"

/// 5×3 kayıpsız WebP (ImageIO WebP yazamadığı için gömülü).
private let tinyWebP = Data(base64Encoded: "UklGRhoAAABXRUJQVlA4TA0AAAAvBIAAAChyUarV/wIAAA==")!

/// Diske yazılmayan bir yol: izleyici dosyanın kendisini okumaz.
@MainActor
private func path(_ name: String) -> URL { World.root.appendingPathComponent("yok/\(name)") }

@MainActor
private func fileItem(_ name: String, _ more: Item = []) -> Item {
    [(fileType, bytes(path(name).absoluteString))] + more
}

private func encoded(_ type: NSBitmapImageRep.FileType, _ width: Int, _ height: Int) -> Data {
    makeBitmap(width, height, seed: 2).representation(using: type, properties: [:])!
}

private func heic(_ width: Int, _ height: Int) -> Data {
    let data = NSMutableData()
    let target = CGImageDestinationCreateWithData(data, heicType as CFString, 1, nil)!
    CGImageDestinationAddImage(target, makeBitmap(width, height, seed: 4).cgImage!, nil)
    CGImageDestinationFinalize(target)
    return data as Data
}

/// Panoya öğe(ler) ekler. `clearContents` çağırmaz, yani changeCount değişmez.
@MainActor
private func write(_ w: World, _ items: [Item]) {
    let objects = items.map { entries -> NSPasteboardItem in
        let item = NSPasteboardItem()
        for (type, data) in entries { item.setData(data, forType: NSPasteboard.PasteboardType(type)) }
        return item
    }
    expect(w.pasteboard.writeObjects(objects), "panoya yazılamadı")
}

@MainActor
private func copyItems(_ w: World, _ items: [Item]) {
    w.pasteboard.clearContents()
    write(w, items)
    w.watcher.pollNow()
    w.watcher.drainImages()
}

/// Ölçülen Snapzy düzeni: tek öğe; dosya bağlantısı, PNG, TIFF; metin yok.
@MainActor
private func snapzy(_ png: Data) -> Item {
    fileItem("Snapzy_clipboard_\(UUID().uuidString).png",
             [(pngType, png), (tiffType, NSBitmapImageRep(data: png)!.tiffRepresentation!)])
}

@MainActor
private func blobNames(_ w: World) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: w.store.blobDir.path)) ?? []).sorted()
}

@MainActor
func captureTests() {
    suite("Yakalama")

    test("Snapzy'de kaydetmeden kopyalanan ekran görüntüsü görsel olarak kaydedilir") {
        let w = World()
        w.front = ("com.example.snapzy", "Snapzy")
        copyItems(w, [snapzy(makePNG(120, 80))])
        let row = try require(w.newest, "kayıt yok")
        expectEqual(row.kind, .image, "tür")
        expectEqual(row.preview, "120×80", "boyut")
        expectEqual(row.app, "Snapzy", "kaynak uygulama")
        expectEqual(row.appID, "com.example.snapzy", "kaynak kimliği")
        expectEqual(w.total, 1, "tek kayıt")
        expectEqual(w.store.counts().1, 1, "görsel sayısı")
    }

    test("Snapzy görüntüsü Görseller sekmesinde görünür ve PNG olarak geri yapıştırılır") {
        let rig = PanelRig(), w = rig.world, desk = Desk()
        w.text("eski metin", age: 100)
        let png = makePNG(90, 50, seed: 11)
        copyItems(w, [snapzy(png)])
        rig.open()
        expectEqual(rig.panel.tab, 1, "görsel sekmesi")
        let row = try require(rig.panel.selectedRow, "seçili görsel yok")
        expectEqual(row.kind, .image, "tür")
        w.pasteboard.clearContents()
        expect(desk.paster(w).write(row, plain: false), "yazılamadı")
        expectEqual(w.pasteboard.data(forType: .png), png, "aynı PNG")
        expect(w.pasteboard.pasteboardItems?.first?.types.contains(.fileURL) == false, "dosya bağlantısı yazılmaz")
    }

    test("Finder'dan kopyalanan görsel dosyası dosya kalır") {
        let w = World()
        let tiff = makeBitmap(32, 32, seed: 1).tiffRepresentation!
        for name in ["resim.png", "www.ornek.png"] {
            copyItems(w, [fileItem(name, [(textType, bytes(name)), (icnsType, bytes("icns")), (tiffType, tiff)])])
            expectEqual(w.newest?.kind, .files, "\(name): adı metin olarak da gelen dosya")
            expectEqual(w.newest?.preview, name, "ad")
        }
        // Metin gelmese de yalnız simge verisi görsel sayılmaz (TIFF sistemce simgeden türetilebilir).
        let icon = NSWorkspace.shared.icon(for: .png).tiffRepresentation!
        let icns = NSMutableData()
        let target = CGImageDestinationCreateWithData(icns, icnsType as CFString, 1, nil)!
        CGImageDestinationAddImage(target, NSBitmapImageRep(data: icon)!.cgImage!.cropping(
            to: CGRect(x: 0, y: 0, width: 32, height: 32))!, nil)
        expect(CGImageDestinationFinalize(target), "icns üretilemedi")
        copyItems(w, [fileItem("simge.png", [(icnsType, icns as Data)])])
        expectEqual(w.newest?.kind, .files, "yalnız simge")
        expectEqual(w.store.counts().1, 0, "görsel açılmamalı")
    }

    test("birden çok görsel dosyası dosya kalır") {
        let w = World()
        copyItems(w, [fileItem("a.png", [(pngType, makePNG(10, 10))]),
                      fileItem("b.png", [(pngType, makePNG(11, 10))])])
        expectEqual(w.newest?.kind, .files, "tür")
        expectEqual(w.newest?.preview, "a.png, b.png", "iki ad")
        expectEqual(w.total, 1, "tek kayıt")
    }

    test("önizleme görselli PDF ve verisiz görsel dosyası dosya kalır") {
        let w = World()
        let png = makePNG(20, 30)
        for name in ["rapor.pdf", "not.txt", "uzantisiz"] {
            copyItems(w, [fileItem(name, [(pngType, png), (tiffType, makeBitmap(20, 30, seed: 0).tiffRepresentation!)])])
            expectEqual(w.newest?.kind, .files, name)
        }
        copyItems(w, [fileItem("verisiz.png")])
        expectEqual(w.newest?.kind, .files, "görsel verisi yok")
        expectEqual(w.total, 4, "dört dosya kaydı")
    }

    test("yalnız JPEG, HEIC, WebP ya da GIF verisi PNG görsel olarak kaydedilir") {
        let w = World()
        let cases: [(String, Data, String)] = [
            (jpegType, encoded(.jpeg, 31, 17), "31×17"),
            (heicType, heic(40, 24), "40×24"),
            (webpType, tinyWebP, "5×3"),
            (gifType, encoded(.gif, 23, 19), "23×19"),
        ]
        for (type, data, size) in cases {
            copyItems(w, [[(type, data)]])
            let row = try require(w.newest, "\(type): kayıt yok")
            expectEqual(row.kind, .image, type)
            expectEqual(row.preview, size, type)
            let blob = try Data(contentsOf: w.store.blob(row.id, "png"))
            expect(blob.starts(with: [0x89, 0x50, 0x4E, 0x47]), "\(type) PNG'ye çevrilmeli")
        }
        expectEqual(w.store.counts().1, 4, "dört görsel")
        expectEqual(blobNames(w).filter { $0.hasPrefix("tmp-") }, [], "geçici dosya kalmaz")
    }

    test("tek görsel dosyası JPEG ya da WebP verisiyle kopyalanınca görsel olur") {
        let w = World()
        copyItems(w, [fileItem("Snapzy_clipboard_1.jpg", [(jpegType, encoded(.jpeg, 25, 15))])])
        expectEqual(w.newest?.kind, .image, "JPEG")
        expectEqual(w.newest?.preview, "25×15", "JPEG boyutu")
        copyItems(w, [fileItem("Snapzy_clipboard_2.webp", [(webpType, tinyWebP)])])
        expectEqual(w.newest?.kind, .image, "WebP")
        expectEqual(w.newest?.preview, "5×3", "WebP boyutu")
        expectEqual(w.total, 2, "iki kayıt")
    }

    test("türetilen TIFF'i sınırı aşacak büyük JPEG, kendi verisinden kaydedilir") {
        let w = World()
        let jpeg = encoded(.jpeg, 5200, 5200)
        copyItems(w, [[(jpegType, jpeg)]])
        expectEqual(w.newest?.preview, "5200×5200", "boyut")
    }

    test("sınırı aşan ya da bozuk görsel verisinde kopya dosya olarak korunur") {
        let w = World()
        var huge = makePNG(10, 10)
        huge.append(Data(count: 60_000_001))
        let cases: [(String, String, Data)] = [
            ("buyuk.png", pngType, huge),
            ("bozuk.png", pngType, bytes("PNG değil")),
            ("bozuk.jpg", jpegType, bytes("JPEG değil")),
            ("bos.png", pngType, Data()),
        ]
        for (name, type, data) in cases {
            copyItems(w, [fileItem(name, [(type, data)])])
            expectEqual(w.newest?.kind, .files, name)
            expectEqual(w.newest?.preview, name, "ad")
        }
        expectEqual(w.total, 4, "her kopya bir kayıt")
        expectEqual(blobNames(w), [], "yarım dosya kalmaz")
    }

    test("dosyasız bozuk görsel verisi kırık satır bırakmaz") {
        let w = World()
        for type in [pngType, tiffType, jpegType, webpType] {
            copyItems(w, [[(type, bytes("bozuk \(type)"))]])
        }
        expectEqual(w.total, 0, "kayıt açılmamalı")
        expectEqual(blobNames(w), [], "dosya kalmaz")
    }

    test("clearContents'tan sonra geç yazılan içerik tam bir kez kaydedilir") {
        let w = World()
        var changes = 0
        w.watcher.onChange = { changes += 1 }
        w.pasteboard.clearContents()
        let count = w.pasteboard.changeCount
        for _ in 0..<3 { w.watcher.pollNow() }
        expectEqual(w.total, 0, "henüz içerik yok")
        expectEqual(changes, 0, "boşken bildirim yok")
        write(w, [[(textType, bytes("geç gelen"))]])
        expectEqual(w.pasteboard.changeCount, count, "senaryo: changeCount değişmemeli")
        for _ in 0..<3 { w.watcher.pollNow() }
        expectEqual(w.total, 1, "metin kaydedilir")
        expectEqual(changes, 1, "tek yakalama")

        changes = 0
        w.pasteboard.clearContents()
        w.watcher.pollNow()
        write(w, [snapzy(makePNG(33, 22))])
        for _ in 0..<3 { w.watcher.pollNow() }
        w.watcher.drainImages()
        expectEqual(w.newest?.preview, "33×22", "geç gelen görsel")
        expectEqual(w.total, 2, "iki kayıt")
        // Görselde biri yoklamadan, biri işlenen görsel listeye girince.
        expectEqual(changes, 2, "tek yakalama")
    }

    test("boş pano sonsuza dek yoklanmaz") {
        let w = World()
        w.pasteboard.clearContents()
        for _ in 0..<30 { w.watcher.pollNow() }
        write(w, [[(textType, bytes("vazgeçildikten sonra"))]])
        w.watcher.pollNow()
        expectEqual(w.total, 0, "deneme sayısı sınırlı")
        w.copy([(textType, bytes("yeni kopya"))])
        expectEqual(w.total, 1, "sonraki kopya kaydedilir")
    }

    test("geç yazmada kendi yazdığımız, duraklatma, gizli tür ve yok sayılan uygulama korunur") {
        let w = World()
        let secret = [[(textType, bytes("gizli"))]]

        w.pasteboard.clearContents()
        w.watcher.pollNow()
        w.watcher.skipCurrent()
        write(w, secret)
        w.watcher.pollNow()
        expectEqual(w.total, 0, "kendi yazdığımız")

        w.watcher.paused = true
        w.pasteboard.clearContents()
        w.watcher.pollNow()
        write(w, secret)
        w.watcher.pollNow()
        w.watcher.paused = false
        w.watcher.pollNow()
        expectEqual(w.total, 0, "duraklatılmışken")

        for type in [concealedType, "org.nspasteboard.TransientType"] {
            w.pasteboard.clearContents()
            w.watcher.pollNow()
            write(w, [[(textType, bytes("gizli")), (type, Data())]])
            w.watcher.pollNow()
            expectEqual(w.total, 0, type)
        }

        // Parola uygulaması boşaltır, veri gelene kadar öne başka uygulama geçer.
        w.front = ("com.apple.Passwords", "Parolalar")
        w.pasteboard.clearContents()
        w.watcher.pollNow()
        w.front = ("com.example.editor", "Düzenleyici")
        write(w, secret)
        w.watcher.pollNow()
        expectEqual(w.total, 0, "yok sayılan uygulama")
    }
}
