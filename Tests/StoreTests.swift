import AppKit
import SQLite3

/// Eski sürümün (2.0) şeması: `html` ve `deleted` sütunları yok, user_version 0.
private func legacySchema(appID: Bool) -> String {
    """
    PRAGMA journal_mode=WAL;
    CREATE TABLE items(id INTEGER PRIMARY KEY AUTOINCREMENT, kind INTEGER NOT NULL, text TEXT,
      preview TEXT NOT NULL, fold TEXT NOT NULL DEFAULT '', hash TEXT NOT NULL UNIQUE,
      pinned INTEGER NOT NULL DEFAULT 0, created REAL NOT NULL, used REAL NOT NULL, app TEXT,
      \(appID ? "app_id TEXT, " : "")rtf INTEGER NOT NULL DEFAULT 0);
    CREATE INDEX idx_order ON items(pinned DESC, used DESC);
    """
}

private let fm = FileManager.default

private func names(_ dir: URL) -> [String] {
    ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).sorted()
}

private func mode(_ url: URL) -> String {
    let value = (try? fm.attributesOfItem(atPath: url.path))?[.posixPermissions] as? Int ?? -1
    return String(value, radix: 8)
}

private func age(_ url: URL, days: Double) {
    try! fm.setAttributes([.modificationDate: Date().addingTimeInterval(-days * 86_400)], ofItemAtPath: url.path)
}

@MainActor
private func open(_ dir: URL) -> Store {
    let store = Store(directory: dir)
    Kit.teardown.append { store.close() }
    return store
}

@MainActor
func storeTests() {
    suite("Depo")

    for appID in [true, false] {
        test("eski şema geçişi veriyi korur ve bir kez yedek alır (\(appID ? "2.0" : "app_id öncesi"))") {
            let dir = World.freshDirectory()
            let db = dir.appendingPathComponent("history.sqlite")
            sql(db, legacySchema(appID: appID))
            let extra = appID ? ",app_id" : ""
            let extraValue = appID ? ",'com.apple.Safari'" : ""
            sql(db, """
            INSERT INTO items(id,kind,text,preview,fold,hash,pinned,created,used,app,rtf\(extra))
              VALUES(1,0,'merhaba dünya','merhaba dünya','merhaba dunya','\(Store.hash("t:merhaba dünya"))',1,1,10,'Safari',1\(extraValue));
            INSERT INTO items(id,kind,text,preview,fold,hash,pinned,created,used,app,rtf\(extra))
              VALUES(2,1,NULL,'40×20','gorsel','g',0,2,20,NULL,0\(extraValue));
            INSERT INTO items(id,kind,text,preview,fold,hash,pinned,created,used,app,rtf\(extra))
              VALUES(3,3,'https://ornek.com/\(String(repeating: "a", count: 400))','ornek.com','ornek','l',0,3,30,NULL,0\(extraValue));
            """)
            try fm.createDirectory(at: dir.appendingPathComponent("blobs"), withIntermediateDirectories: true)
            try bytes("{\\rtf1 merhaba}").write(to: dir.appendingPathComponent("blobs/1.rtf"))
            try makePNG(40, 20).write(to: dir.appendingPathComponent("blobs/2.png"))
            let columns = "SELECT id,kind,text,preview,fold,hash,pinned,created,used,app,rtf\(extra) FROM items ORDER BY id"
            let before = sql(db, columns)

            var store = open(dir)
            expect(store.openWarning == nil && !store.isInMemory && !store.wasRecovered, "sorunsuz açılmalı")
            expectEqual(sql(db, columns), before, "satırlar aynen")
            expectEqual(sql(db, "PRAGMA user_version"), ["1"], "şema sürümü")
            expectEqual(sql(db, "SELECT SUM(html), SUM(deleted) FROM items"), ["0|0"], "yeni sütunlar")
            expectEqual(store.text(1), "merhaba dünya", "metin okunuyor")
            expectEqual(store.rtf(1), bytes("{\\rtf1 merhaba}"), "RTF yerinde")
            expectEqual(store.row(1)?.pinned, true, "iğne yerinde")
            expectEqual(store.row(3)?.detail?.count, 300, "link ayrıntısı 300 karakter")
            expect(fm.fileExists(atPath: store.blob(2, "png").path), "görsel yerinde")

            let backup = dir.appendingPathComponent("history-yedek-v2.sqlite")
            expect(fm.fileExists(atPath: backup.path), "yedek yok")
            expectEqual(sql(backup, columns), before, "yedekte aynı veri")
            expect(!sql(backup, "PRAGMA table_info(items)").joined().contains("deleted"), "yedek eski şemada")
            age(backup, days: 1)
            let stamp = try fm.attributesOfItem(atPath: backup.path)[.modificationDate] as? Date
            store.close()
            store = open(dir)
            expectEqual(try fm.attributesOfItem(atPath: backup.path)[.modificationDate] as? Date, stamp,
                        "ikinci açılışta yedek yenilenmez")
        }
    }

    test("yeni kurulumda yedek dosyası oluşmaz") {
        let dir = World.freshDirectory()
        _ = open(dir)
        expect(!fm.fileExists(atPath: dir.appendingPathComponent("history-yedek-v2.sqlite").path), "yedek olmamalı")
    }

    test("bozuk veritabanı kenara alınır, yeni geçmiş açılır, eski dosyalar durur") {
        let dir = World.freshDirectory()
        let garbage = Data(repeating: 0x41, count: 8192)
        try garbage.write(to: dir.appendingPathComponent("history.sqlite"))
        try fm.createDirectory(at: dir.appendingPathComponent("blobs"), withIntermediateDirectories: true)
        try makePNG(4, 4).write(to: dir.appendingPathComponent("blobs/1.png"))
        var store = open(dir)
        expect(store.wasRecovered && !store.isInMemory && store.openWarning != nil, "kurtarma ve uyarı")
        let aside = names(dir)
        let movedDB = try require(aside.first { $0.hasPrefix("history-bozuk-") && $0.hasSuffix(".sqlite") }, "eski db yok: \(aside)")
        let movedBlobs = try require(aside.first { $0.hasPrefix("blobs-bozuk-") }, "eski blob klasörü yok")
        expectEqual(try Data(contentsOf: dir.appendingPathComponent(movedDB)), garbage, "eski dosya aynen")
        expect(store.add(kind: .text, text: "yeni", preview: "yeni", fold: "yeni", hash: "h", app: nil) != nil, "yeni db çalışmalı")
        store.close()
        store = open(dir)
        expect(store.openWarning == nil && !store.wasRecovered, "ikinci açılışta uyarı yok")
        expect(fm.fileExists(atPath: dir.appendingPathComponent(movedBlobs + "/1.png").path), "eski blob silinmemeli")
        expectEqual(store.recent(5).count, 1, "yeni kayıt duruyor")
    }

    test("sayfası zarar görmüş veritabanı açılışta yakalanır") {
        let dir = World.freshDirectory()
        var store = open(dir)
        for i in 0..<300 {
            let t = "satır \(i) " + String(repeating: "x", count: 200)
            store.add(kind: .text, text: t, preview: t, fold: t, hash: "h\(i)", app: nil)
        }
        store.close()
        let handle = try FileHandle(forWritingTo: dir.appendingPathComponent("history.sqlite"))
        try handle.seek(toOffset: 4096 * 5)
        try handle.write(contentsOf: Data(repeating: 0x5A, count: 4096 * 3))
        try handle.close()
        store = open(dir)
        expect(store.wasRecovered && store.openWarning != nil, "quick_check yakalamalı")
        expect(names(dir).contains { $0.hasPrefix("history-bozuk-") }, "kenara alınmalı")
    }

    test("kilitli veritabanında dosyalara dokunulmaz, oturum bellekte tutulur") {
        let dir = World.freshDirectory()
        let url = dir.appendingPathComponent("history.sqlite")
        var store = open(dir)
        let original = makePNG(8, 8)
        store.add(kind: .image, text: nil, preview: "g", fold: "g", hash: "g", app: nil, png: original)
        store.close()

        var lock: OpaquePointer?
        sqlite3_open(url.path, &lock)
        sqlite3_exec(lock, "PRAGMA locking_mode=EXCLUSIVE; BEGIN EXCLUSIVE; UPDATE items SET used=used;", nil, nil, nil)
        store = open(dir)
        expect(store.isInMemory && !store.wasRecovered && store.openWarning != nil, "bellek içi ve uyarı")
        expect(!names(dir).contains { $0.contains("bozuk") || $0.contains("eski") }, "dosyalar taşınmamalı: \(names(dir))")
        store.add(kind: .image, text: nil, preview: "m", fold: "m", hash: "m", app: nil, png: makePNG(9, 9))
        expectEqual(try Data(contentsOf: dir.appendingPathComponent("blobs/1.png")), original, "diskteki görsel ezilmemeli")
        let temporary = store.blobDir
        store.close()
        sqlite3_exec(lock, "COMMIT", nil, nil, nil)
        sqlite3_close(lock)
        expect(!fm.fileExists(atPath: temporary.path), "geçici görseller silinmeli")
        expectEqual(open(dir).recent(5).count, 1, "asıl geçmiş duruyor")
    }

    test("silme geri alınabilir ve silinen öğe hiçbir sorguda görünmez") {
        let w = World()
        let a = w.text("elma", age: 1, pinned: true)
        w.text("armut", age: 2)
        w.store.softDelete(a)
        expectEqual(w.store.counts().0, 1, "sayım")
        expect(w.store.row(a) == nil && w.store.text(a) == nil && w.store.textHead(a, chars: 10) == nil, "okuma")
        expectEqual(w.store.recent(10).count, 1, "son öğeler")
        expect(w.store.list(kinds: [.text], search: "elma", pinnedOnly: false).isEmpty, "arama")
        expect(w.store.list(kinds: [.text], search: "", pinnedOnly: true).isEmpty, "sabitliler")
        expectEqual(w.store.countBeyond(0), 1, "silinen sayılmaz")
        expect(w.store.canUndoDelete, "geri alınabilir")
        expectEqual(w.store.undoDelete(), a, "geri gelen")
        expectEqual(w.store.row(a)?.pinned, true, "iğnesiyle")
        expectEqual(w.store.text(a), "elma", "metniyle")
        expect(!w.store.canUndoDelete, "yığın boş")
    }

    test("kalıcı silme satırı ve dosyalarını kaldırır; açılışta da uygulanır") {
        let w = World()
        let a = w.text("a", rtf: bytes("r")), b = w.image(1)
        w.store.softDelete(a)
        expect(fm.fileExists(atPath: w.store.blob(a, "rtf").path), "geri alınabilirken dosya durur")
        w.store.purgeDeleted()
        expect(!fm.fileExists(atPath: w.store.blob(a, "rtf").path), "dosya silindi")
        expect(w.store.undoDelete() == nil, "artık geri alınamaz")
        w.store.softDelete(b)
        w.store.close()
        let again = open(w.dir)
        let db = w.dir.appendingPathComponent("history.sqlite")
        expectEqual(sql(db, "SELECT COUNT(*) FROM items"), ["0"], "açılışta kalıcı silme")
        expect(!fm.fileExists(atPath: again.blob(b, "png").path), "görsel dosyası silindi")
    }

    test("silinen içerik yeniden kopyalanınca sabitsiz, taze bir kayıt olur") {
        let w = World()
        let a = w.text("geri dönen", rtf: bytes("r"), pinned: true)
        w.store.softDelete(a)
        w.copy([(textType, bytes("geri dönen"))])
        let row = try require(w.newest, "kayıt")
        expect(row.id != a && !row.pinned && !row.hasRTF, "taze kayıt")
        expectEqual(w.total, 1, "tek kayıt")
        expect(w.store.undoDelete() == nil, "eski silme geri alınamaz")
        expect(!fm.fileExists(atPath: w.store.blob(a, "rtf").path), "eski dosya kalmaz")
    }

    test("geçmiş sınırı sabitlenenleri silmez ve dosyaları da kaldırır") {
        let w = World()
        let pinned = w.text("sabit", age: 1000, pinned: true)
        let old = w.image(1, age: 500)
        w.store.limit = 3
        for i in 0..<5 { w.text("n\(i)", age: Double(100 - i)) }
        expectEqual(w.total, 4, "3 + sabitli")
        expect(w.store.row(pinned) != nil, "sabitli kalır")
        expect(w.store.row(old) == nil && !fm.fileExists(atPath: w.store.blob(old, "png").path), "en eski gider")
        expectEqual(w.store.countBeyond(1), 2, "1 sınırında silinecek sayı")
        w.store.clear(deletingPinned: false)
        expectEqual(w.store.recent(10).map(\.id), [pinned], "temizleme sabitliyi bırakır")
    }

    test("boyut küçültme silecekse sorar; vazgeçilirse hiçbir şey değişmez") {
        let w = World()
        for i in 0..<120 { w.text("öğe \(i)", age: Double(i)) }
        var asked: [String] = []
        let refused = HistoryActions.changeSize(to: 100, store: w.store, prefs: w.prefs) { _, message, _ in
            asked.append(message)
            return false
        }
        expect(!refused && w.total == 120 && w.prefs.historySize == 500, "değişmemeli")
        expectEqual(asked.count, 1, "bir soru")
        expect(asked.first?.contains("20 öğe silinecek") == true, "sayı: \(asked)")
        let accepted = HistoryActions.changeSize(to: 100, store: w.store, prefs: w.prefs) { _, _, _ in true }
        expect(accepted && w.total == 100 && w.prefs.historySize == 100, "uygulanmalı")
        HistoryActions.changeSize(to: 250, store: w.store, prefs: w.prefs) { _, _, _ in
            expect(false, "silinecek bir şey yokken sorulmamalı")
            return false
        }
        expectEqual(w.prefs.historySize, 250, "büyütme sorusuz")
    }

    test("düzenlenen metin aynı metinli kayıtla birleşir; biri sabitliyse sonuç sabit, biçim düşer") {
        let w = World()
        let other = w.text("hedef", pinned: true)
        let edited = w.text("kaynak", rtf: bytes("r"), html: bytes("h"))
        w.store.updateText(edited, "hedef")
        expect(w.store.row(other) == nil, "eş kayıt kalkar")
        let row = try require(w.store.row(edited), "düzenlenen kayıt")
        expect(row.pinned && !row.hasRTF && !row.hasHTML, "sabit ve düz")
        expect(w.store.rtf(edited) == nil && w.store.html(edited) == nil, "biçim dosyaları silinir")
        expectEqual(w.total, 1, "tek kayıt")
    }

    test("bu arada silinen ya da düşen kaydın düzenlemesi kaybolmaz") {
        let w = World()
        let a = w.text("a")
        w.store.softDelete(a)
        w.store.updateText(a, "düzeltilmiş")
        expectEqual(w.store.text(a), "düzeltilmiş", "geri gelir")
        w.store.softDelete(a)
        w.store.purgeDeleted()
        w.store.updateText(a, "yine")
        expectEqual(w.newest.flatMap { w.store.text($0.id) }, "yine", "yeni kayıt açılır")
    }

    test("arama Türkçe harflerde ve büyük/küçük harfte duyarsızdır") {
        let w = World()
        for t in ["Şişe kapağı", "İSTANBUL ofisi", "Iğdır gezisi", "çay ÖĞÜN"] { w.copy([(textType, bytes(t))]) }
        for (query, hit) in [("sise", "Şişe kapağı"), ("ŞİŞE", "Şişe kapağı"), ("istanbul", "İSTANBUL ofisi"),
                             ("ıstanbul", "İSTANBUL ofisi"), ("IGDIR", "Iğdır gezisi"), ("ığdır", "Iğdır gezisi"),
                             ("ogun cay", "çay ÖĞÜN"), ("kapagi sise", "Şişe kapağı")] {
            let found = w.store.list(kinds: [.text], search: query, pinnedOnly: false)
            expectEqual(found.map(\.preview), [hit], "'\(query)'")
        }
        expect(w.store.list(kinds: [.text], search: "elma", pinnedOnly: false).isEmpty, "eşleşmeyen")
    }

    test("klasörler 0700, dosyalar 0600") {
        let dir = World.freshDirectory()
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
        let store = open(dir)
        store.add(kind: .text, text: "a", preview: "a", fold: "a", hash: "a", app: nil,
                  rtf: bytes("r"), html: bytes("h"))
        store.add(kind: .image, text: nil, preview: "g", fold: "g", hash: "g", app: nil, png: makePNG(4, 4))
        expectEqual(mode(dir), "700", "veri klasörü")
        expectEqual(mode(store.blobDir), "700", "blob klasörü")
        for name in names(dir) where name.hasPrefix("history") {
            expectEqual(mode(dir.appendingPathComponent(name)), "600", name)
        }
        for name in names(store.blobDir) {
            expectEqual(mode(store.blobDir.appendingPathComponent(name)), "600", name)
        }
    }

    test("dosyası yazılamayan kayıt listede kalmaz") {
        let w = World()
        try fm.removeItem(at: w.store.blobDir)
        let id = w.store.add(kind: .image, text: nil, preview: "g", fold: "g", hash: "g", app: nil, png: makePNG(4, 4))
        expect(id == nil && w.total == 0, "satır kalmamalı")
    }

    test("öksüz dosyalar açılışta silinir") {
        let w = World()
        let a = w.image(1)
        for name in ["999.png", "998.rtf", "tmp-yarim.png"] { try bytes("x").write(to: w.store.blobDir.appendingPathComponent(name)) }
        w.store.close()
        let store = open(w.dir)
        expectEqual(names(store.blobDir), ["\(a).png"], "yalnız kayıtlı dosya")
    }

    test("14 günden eski şema yedeği açılışta silinir; yenisi ve kenara alınanlar kalır") {
        let dir = World.freshDirectory()
        open(dir).close()
        let backup = dir.appendingPathComponent("history-yedek-v2.sqlite")
        let keep = ["history-bozuk-20200101-000000.sqlite", "history-eski-20200101-000000.sqlite"]
        for name in keep + ["history-yedek-v2.sqlite"] {
            try bytes("x").write(to: dir.appendingPathComponent(name))
            age(dir.appendingPathComponent(name), days: 400)
        }
        age(backup, days: 13)
        open(dir).close()
        expect(fm.fileExists(atPath: backup.path), "13 günlük yedek kalmalı")
        age(backup, days: 15)
        open(dir).close()
        expect(!fm.fileExists(atPath: backup.path), "15 günlük yedek silinmeli")
        for name in keep { expect(fm.fileExists(atPath: dir.appendingPathComponent(name).path), "\(name) silinmemeli") }
    }

    test("kurtarma yapılan açılışta eski yedek silinmez") {
        let dir = World.freshDirectory()
        try Data(repeating: 0x41, count: 8192).write(to: dir.appendingPathComponent("history.sqlite"))
        let backup = dir.appendingPathComponent("history-yedek-v2.sqlite")
        try bytes("tek sağlam kopya").write(to: backup)
        age(backup, days: 30)
        let store = open(dir)
        expect(store.wasRecovered, "kurtarma")
        expect(fm.fileExists(atPath: backup.path), "yedek kalmalı")
    }

    test("'Geçmişi Temizle' onaylanınca şema yedeği de silinir, vazgeçilince kalır") {
        let w = World()
        w.text("sabit", pinned: true)
        w.text("silinecek")
        let backup = w.dir.appendingPathComponent("history-yedek-v2.sqlite")
        let aside = w.dir.appendingPathComponent("history-bozuk-20200101-000000.sqlite")
        try bytes("x").write(to: backup)
        try bytes("x").write(to: aside)
        expect(!HistoryActions.clear(store: w.store) { _ in .cancel }, "vazgeçildi")
        expect(fm.fileExists(atPath: backup.path) && w.total == 2, "hiçbir şey silinmemeli")
        expect(HistoryActions.clear(store: w.store) { _ in .alertFirstButtonReturn }, "onaylandı")
        expect(!fm.fileExists(atPath: backup.path), "yedek silinmeli")
        expect(fm.fileExists(atPath: aside.path), "kenara alınan dosya kalmalı")
        expectEqual(w.total, 1, "sabitli kalır")
    }
}
