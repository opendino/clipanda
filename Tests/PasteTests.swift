import AppKit

@MainActor
func pasteTests() {
    suite("Yapıştırma")

    test("önce panoya yazılır, panel kapanır, odak dönünce ⌘V gönderilir") {
        let w = World(), desk = Desk()
        let paster = desk.paster(w)
        let id = w.text("seçilen metin", age: 100)
        w.text("daha yeni", age: 1)
        desk.panelKey = true
        var contentAtClose: String?
        var focusBack: TimeInterval = 0
        var sentAt: TimeInterval = 0
        paster.closePanel = {
            contentAtClose = w.pasteboard.string(forType: .string)
            desk.closes += 1
            // Odak bir süre sonra döner.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                MainActor.assumeIsolated {
                    focusBack = ProcessInfo.processInfo.systemUptime
                    desk.panelKey = false
                }
            }
        }
        desk.onSend = { sentAt = ProcessInfo.processInfo.systemUptime }

        paster.activate(try require(w.store.row(id), "kayıt yok"), plain: false, paste: true)
        expectEqual(contentAtClose, "seçilen metin", "panel kapanmadan önce pano yazılmış olmalı")
        expectEqual(desk.closes, 1, "panel hemen kapanmalı")
        expectEqual(desk.sends, 0, "odak dönmeden ⌘V gönderilmemeli")
        expect(waitUntil { desk.sends == 1 }, "⌘V gönderilmedi")
        expect(focusBack > 0 && sentAt - focusBack >= 0.04, "⌘V odak döndükten ~50 ms sonra gitmeli: \(sentAt - focusBack)")
        pump(0.3)
        expectEqual(desk.sends, 1, "tek ⌘V")
        w.watcher.pollNow()
        expectEqual(w.total, 2, "kendi yazdığımız yeni kayıt açmamalı")
        expectEqual(w.newest?.id, id, "kullanılan öğe en yeni olmalı")
    }

    test("Clipanda öndeki uygulama kaldığı sürece beklenir, sonra gönderilir") {
        let w = World(), desk = Desk()
        let paster = desk.paster(w)
        let id = w.text("a")
        desk.front = Desk.own
        paster.activate(try require(w.store.row(id), "kayıt"), plain: false, paste: true)
        pump(0.25)
        expectEqual(desk.sends, 0, "Clipanda öndeyken gönderilmemeli")
        desk.front = 100
        expect(waitUntil { desk.sends == 1 }, "odak dönünce gönderilmeli")
    }

    test("odak hiç dönmezse ⌘V gönderilmez, sonradan dönse bile") {
        let w = World(), desk = Desk()
        let paster = desk.paster(w)
        let id = w.text("a")
        desk.front = Desk.own
        paster.activate(try require(w.store.row(id), "kayıt"), plain: false, paste: true)
        pump(1.0)
        desk.front = 100
        pump(0.4)
        expectEqual(desk.sends, 0, "600 ms sonrasında vazgeçilmeli")
        expectEqual(w.pasteboard.string(forType: .string), "a", "öğe yine de panoda")
    }

    test("Erişilebilirlik izni yoksa kopyalanır, izin bir kez istenir, ⌘V gönderilmez") {
        let w = World(), desk = Desk()
        let paster = desk.paster(w)
        let a = w.text("a"), b = w.text("b")
        desk.trusted = false
        expect(paster.needsAccessibility, "izin eksikliği bildirilmeli")
        paster.activate(try require(w.store.row(a), "a"), plain: false, paste: true)
        paster.activate(try require(w.store.row(b), "b"), plain: false, paste: true)
        pump(0.3)
        expectEqual(w.pasteboard.string(forType: .string), "b", "öğe panoda")
        expectEqual(desk.prompts, 1, "sistem sorusu açılışta bir kez")
        expectEqual(desk.settingsOpened, 0, "kendiliğinden Sistem Ayarları açılmaz")
        expectEqual(desk.sends, 0, "izinsiz olay gönderilmez")
        paster.requestAccessibility()
        expectEqual(desk.settingsOpened, 1, "'İzin ver…' ayar sayfasını açar")
    }

    test("içeriği okunamayan öğede pano değişmez, uyarı verilir, ⌘V gönderilmez") {
        let w = World(), desk = Desk()
        let paster = desk.paster(w)
        let id = w.image(1)
        try FileManager.default.removeItem(at: w.store.blob(id, "png"))
        w.put([(textType, bytes("önceki içerik"))])
        w.watcher.skipCurrent()
        paster.activate(try require(w.store.row(id), "kayıt"), plain: false, paste: true)
        pump(0.3)
        expectEqual(desk.failures, 1, "kullanıcı uyarılmalı")
        expectEqual(desk.sends, 0, "eski içerik yapıştırılmamalı")
        expectEqual(w.pasteboard.string(forType: .string), "önceki içerik", "pano aynen kalmalı")
    }

    test("otomatik yapıştır kapalıysa yalnızca kopyalanır") {
        let w = World(), desk = Desk()
        let paster = desk.paster(w)
        let id = w.text("a")
        w.prefs.autoPaste = false
        desk.trusted = false
        paster.activate(try require(w.store.row(id), "kayıt"), plain: false, paste: true)
        pump(0.3)
        expectEqual(w.pasteboard.string(forType: .string), "a", "panoda")
        expectEqual(desk.sends, 0, "gönderilmez")
        expectEqual(desk.prompts, 0, "izin de istenmez")
        expect(!paster.needsAccessibility, "kapalıyken izin uyarısı yok")
    }

    test("'Panoya kopyala' paneli kapatır ama ⌘V göndermez") {
        let w = World(), desk = Desk()
        let paster = desk.paster(w)
        let id = w.text("a")
        paster.activate(try require(w.store.row(id), "kayıt"), plain: false, paste: false)
        pump(0.3)
        expectEqual(desk.closes, 1, "kapanmalı")
        expectEqual(desk.sends, 0, "gönderilmez")
        expectEqual(w.pasteboard.string(forType: .string), "a", "panoda")
    }

    test("bekleme sırasında ikinci seçim: tek ⌘V ve son seçilen panoda") {
        let w = World(), desk = Desk()
        let paster = desk.paster(w)
        let a = w.text("birinci"), b = w.text("ikinci")
        desk.front = Desk.own
        paster.activate(try require(w.store.row(a), "a"), plain: false, paste: true)
        pump(0.1)
        paster.activate(try require(w.store.row(b), "b"), plain: false, paste: true)
        desk.front = 100
        expect(waitUntil { desk.sends > 0 }, "gönderilmedi")
        pump(0.4)
        expectEqual(desk.sends, 1, "tek gönderim")
        expectEqual(w.pasteboard.string(forType: .string), "ikinci", "son seçim panoda")
    }

    test("Clipanda öndeyse (Ayarlar açık) önce önceki uygulama etkinleştirilir") {
        let w = World(), desk = Desk()
        let paster = desk.paster(w)
        let id = w.text("a")
        desk.front = 4242
        paster.rememberFrontApp()
        desk.front = Desk.own
        desk.selfActive = true
        paster.rememberFrontApp() // kendimiz hatırlanmaz
        paster.activate(try require(w.store.row(id), "kayıt"), plain: false, paste: true)
        expect(waitUntil { desk.sends == 1 }, "gönderilmedi")
        expectEqual(desk.activated, [4242], "önceki uygulama")
    }

    test("otomatik yapıştır varsayılan olarak açık; kullanıcının kapattığı değer korunur") {
        let (_, defaults) = World.freshDefaults()
        let prefs = Prefs(defaults: defaults)
        expect(prefs.autoPaste, "yeni kurulumda açık")
        expectEqual(prefs.historySize, 500, "geçmiş boyutu")
        expect(!prefs.paused, "duraklatma kapalı")
        expectEqual(prefs.panelPosition, 0, "imleç yanı")
        prefs.autoPaste = false
        prefs.historySize = 100
        let again = Prefs(defaults: defaults)
        expect(!again.autoPaste, "kaydedilen değer kazanır")
        expectEqual(again.historySize, 100, "kaydedilen boyut")
        defaults.set(0, forKey: "historySize")
        expectEqual(again.historySize, 500, "bozuk boyut geçmişi sildirmez")
    }

    test("düz metin RTF/HTML koymaz; normal yapıştırma ikisini de koyar") {
        let w = World(), desk = Desk()
        let paster = desk.paster(w)
        let id = w.text("zengin", rtf: bytes("{\\rtf1 zengin}"), html: bytes("<b>zengin</b>"))
        let row = try require(w.store.row(id), "kayıt")
        expect(paster.write(row, plain: false), "yazılamadı")
        expectEqual(w.pasteboard.data(forType: .rtf), bytes("{\\rtf1 zengin}"), "RTF")
        expectEqual(w.pasteboard.data(forType: .html), bytes("<b>zengin</b>"), "HTML")
        expectEqual(w.pasteboard.string(forType: .string), "zengin", "düz metin de var")
        expect(paster.write(row, plain: true), "yazılamadı")
        expect(w.pasteboard.data(forType: .rtf) == nil && w.pasteboard.data(forType: .html) == nil, "düzde zengin tür yok")
        expectEqual(w.pasteboard.string(forType: .string), "zengin", "metin")
    }

    test("görsel PNG olarak yazılır, TIFF istenince üretilir") {
        let w = World(), desk = Desk()
        let paster = desk.paster(w)
        let id = w.image(2)
        expect(paster.write(try require(w.store.row(id), "kayıt"), plain: false), "yazılamadı")
        expectEqual(w.pasteboard.data(forType: .png), try Data(contentsOf: w.store.blob(id, "png")), "PNG aynı")
        let tiff = try require(w.pasteboard.data(forType: .tiff), "TIFF istenince verilmeli")
        expectEqual(NSBitmapImageRep(data: tiff)?.pixelsWide, 60, "TIFF çözülebiliyor")
    }

    test("dosyalar ve linkler doğru türlerle yazılır") {
        let w = World(), desk = Desk()
        let paster = desk.paster(w)
        let files = try require(w.store.add(kind: .files, text: "/etc/hosts\n/etc/paths", preview: "hosts, paths",
                                            fold: "hosts", hash: "f1", app: nil), "dosya kaydı")
        expect(paster.write(try require(w.store.row(files), "satır"), plain: false), "dosya yazılamadı")
        let urls = w.pasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL]
        expectEqual(urls?.map(\.path), ["/etc/hosts", "/etc/paths"], "dosya URL'leri")
        let link = w.link("www.example.com/x")
        expect(paster.write(try require(w.store.row(link), "satır"), plain: false), "link yazılamadı")
        expectEqual(w.pasteboard.string(forType: .string), "www.example.com/x", "metin olduğu gibi")
        expectEqual(w.pasteboard.string(forType: .URL), "https://www.example.com/x", "URL türü tam adres")
    }
}
