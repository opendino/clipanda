import AppKit
import SQLite3

private let fm = FileManager.default
private let day: TimeInterval = 86_400

private func names(_ folder: URL) -> [String] {
    ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
}

private func exists(_ url: URL) -> Bool { fm.fileExists(atPath: url.path) }

private func mode(_ url: URL) -> Int {
    (try? fm.attributesOfItem(atPath: url.path))?[.posixPermissions] as? Int ?? -1
}

private func domainContents(_ name: String) -> [String: Any] {
    UserDefaults.standard.persistentDomain(forName: name) ?? [:]
}

/// Geçici klasörde yan yana "Pano" ve "Clipanda", her birine özel ayar alanı.
@MainActor
private struct Move {
    let root = World.freshDirectory()
    let oldDomain: String, oldSettings: UserDefaults
    let newDomain: String, newSettings: UserDefaults
    var old: URL { root.appendingPathComponent("Pano", isDirectory: true) }
    var new: URL { root.appendingPathComponent("Clipanda", isDirectory: true) }
    var oldDatabase: URL { old.appendingPathComponent("history.sqlite") }
    var legacy: LegacyData { LegacyData(directory: old, domain: oldDomain) }
    var migration: Migration {
        Migration(legacy: legacy, target: new, defaults: newSettings, domain: newDomain)
    }
    var workFolders: [String] { names(root).filter { $0.hasPrefix(Migration.workPrefix) } }

    init() {
        (oldDomain, oldSettings) = World.freshDefaults()
        (newDomain, newSettings) = World.freshDefaults()
    }

    /// Eski uygulamanın bıraktığı gibi: biçimli sabit metin, sabit ve sabit olmayan görsel, link.
    func seed() {
        let store = Store(directory: old)
        defer { store.close() }
        let text = store.add(kind: .text, text: "eski metin", preview: "eski metin", fold: "eski metin",
                             hash: "t", app: "Notlar", rtf: bytes("{\\rtf1 eski}"), html: bytes("<b>eski</b>"))!
        store.setPinned(text, true)
        let image = store.add(kind: .image, text: nil, preview: "40×20", fold: "gorsel", hash: "g1",
                              app: nil, png: makePNG(40, 20, seed: 1))!
        store.setPinned(image, true)
        store.add(kind: .image, text: nil, preview: "30×30", fold: "gorsel", hash: "g2", app: nil,
                  png: makePNG(30, 30, seed: 2))
        store.add(kind: .link, text: "https://ornek.com", preview: "ornek.com", fold: "ornek", hash: "l", app: nil)
    }

    /// Eski klasörün kalıcı içeriği; "-shm" yalnız paylaşılan bellek dizinidir.
    func snapshot() -> [String: Data] {
        var files: [String: Data] = [:]
        for name in names(old) + names(old.appendingPathComponent("blobs")).map({ "blobs/" + $0 })
        where !name.hasSuffix("-shm") {
            if let data = try? Data(contentsOf: old.appendingPathComponent(name)) { files[name] = data }
        }
        return files
    }

    func open(legacy: LegacyData? = nil) -> Store {
        let store = Store(directory: new, legacy: legacy ?? self.legacy)
        Kit.teardown.append { store.close() }
        return store
    }

    /// Açılışı kapatıp yeniden yapar; süre dolumu yalnız açılışta denetlenir.
    func relaunch(legacy: LegacyData? = nil) {
        open(legacy: legacy).close()
    }

    func migrate(daysAgo: Double = 0) throws {
        var migration = self.migration
        migration.now = { Date().addingTimeInterval(-daysAgo * day) }
        try migration.run()
    }

    var oldHistoryIsThere: Bool {
        exists(oldDatabase) && names(old.appendingPathComponent("blobs")).count == 4
    }
}

private final class FakeApp: OldApp {
    let processIdentifier: pid_t
    var isTerminated = false
    var requests = 0
    /// nil ise kapanmayı reddeder; değilse bu kadar sonra kapanır.
    var quitsAfter: TimeInterval?
    var onRequest: () -> Void = {}

    init(quitsAfter: TimeInterval? = 0, pid: pid_t = 4242) {
        self.quitsAfter = quitsAfter
        processIdentifier = pid
    }

    func terminate() -> Bool {
        requests += 1
        onRequest()
        guard let quitsAfter else { return false }
        if quitsAfter == 0 {
            isTerminated = true
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + quitsAfter) { self.isTerminated = true }
        }
        return true
    }
}

@MainActor
private func startup(_ migration: Migration?, apps: [FakeApp] = [], answers: [Startup.Choice] = [],
                     asked: @escaping (Startup.Problem) -> Void = { _ in }) -> Startup {
    var left = answers
    return Startup(migration: migration, oldApps: { apps.filter { !$0.isTerminated } }, ask: { problem in
        asked(problem)
        guard !left.isEmpty else {
            expect(false, "beklenmeyen soru: \(problem)")
            return .quit
        }
        return left.removeFirst()
    }, timeout: 0.3)
}

@MainActor
func migrationTests() {
    suite("Taşıma")

    test("metin, görsel, sabitlemeler ve ayarlar eksiksiz taşınır, eski veri aynen durur") {
        let m = Move()
        m.seed()
        m.oldSettings.set(false, forKey: "autoPaste")
        m.oldSettings.set(1000, forKey: "historySize")
        m.oldSettings.set(true, forKey: "paused")
        m.oldSettings.set(1, forKey: "panelPosition")
        let pin = KeyCombo(35, [.control])
        Shortcuts(defaults: m.oldSettings).restore(pin, for: .pin)
        // Taşınmaması gerekenler.
        for name in ["history-yedek-v2.sqlite", "history-bozuk-20200101-000000.sqlite",
                     "history-eski-20200101-000000.sqlite"] {
            try bytes("x").write(to: m.old.appendingPathComponent(name))
        }
        let before = m.snapshot()
        let columns = "SELECT * FROM items ORDER BY id"
        let rows = sql(m.oldDatabase, columns)
        expect(m.migration.isNeeded, "taşıma gerekli")

        try m.migrate()

        expectEqual(m.snapshot(), before, "eski veri değişmemeli")
        expectEqual(m.workFolders, [], "geçici klasör kalmamalı")
        expectEqual(names(m.new).filter { !$0.hasSuffix("-wal") && !$0.hasSuffix("-shm") },
                    ["blobs", "history.sqlite", Migration.markerName], "yalnız geçmiş ve görseller")
        expectEqual(mode(m.new), 0o700, "klasör izni")
        expectEqual(mode(m.new.appendingPathComponent("blobs")), 0o700, "blob klasörü izni")
        for name in names(m.new) where name != "blobs" { expectEqual(mode(m.new.appendingPathComponent(name)), 0o600, name) }
        for name in names(m.new.appendingPathComponent("blobs")) {
            expectEqual(mode(m.new.appendingPathComponent("blobs/" + name)), 0o600, name)
            expectEqual(try? Data(contentsOf: m.new.appendingPathComponent("blobs/" + name)), before["blobs/" + name], name)
        }
        expectEqual(sql(m.new.appendingPathComponent("history.sqlite"), columns), rows, "satırlar aynen")

        let store = m.open()
        expect(store.openWarning == nil && !store.wasRecovered && !store.isInMemory, "sorunsuz açılmalı")
        expectEqual(store.recent(10).count, 4, "kayıt sayısı")
        expectEqual(store.list(kinds: [.text, .image], search: "", pinnedOnly: true).count, 2, "sabitlemeler")
        expectEqual(store.rtf(1), bytes("{\\rtf1 eski}"), "RTF")
        expectEqual(store.html(1), bytes("<b>eski</b>"), "HTML")
        expect(exists(store.blob(2, "png")) && exists(store.blob(3, "png")), "görseller")

        let prefs = Prefs(defaults: m.newSettings)
        expect(!prefs.autoPaste && prefs.paused, "açık/kapalı ayarlar")
        expectEqual(prefs.historySize, 1000, "geçmiş boyutu")
        expectEqual(prefs.panelPosition, 1, "panel konumu")
        expectEqual(Shortcuts(defaults: m.newSettings).combo(.pin), pin, "kısayol")
        expect(m.oldHistoryIsThere, "eski klasör yedek olarak durur")
        expectEqual(domainContents(m.oldDomain)["historySize"] as? Int, 1000, "eski ayarlar durur")
    }

    test("ana dosyaya henüz işlenmemiş WAL içeriği de taşınır") {
        let m = Move()
        m.seed()
        var writer: OpaquePointer?
        sqlite3_open(m.oldDatabase.path, &writer)
        Kit.teardown.append { sqlite3_close(writer) }
        sqlite3_exec(writer, """
            PRAGMA wal_autocheckpoint=0;
            INSERT INTO items(kind,text,preview,fold,hash,created,used)
              VALUES(0,'yalnız WAL içinde','w','w','wal',1,1);
            """, nil, nil, nil)
        // Ön koşul: yalnız ana dosya kopyalansaydı kayıt olmazdı.
        let alone = World.freshDirectory().appendingPathComponent("history.sqlite")
        try fm.copyItem(at: m.oldDatabase, to: alone)
        expectEqual(sql(alone, "SELECT COUNT(*) FROM items WHERE hash='wal'"), ["0"], "kayıt yalnız WAL'da")

        // Çökmüş bir uygulamanın bıraktığı gibi: WAL var, "-shm" yok.
        let crashed = Move()
        try fm.createDirectory(at: crashed.old, withIntermediateDirectories: true)
        for name in ["history.sqlite", "history.sqlite-wal"] {
            try fm.copyItem(at: m.old.appendingPathComponent(name), to: crashed.old.appendingPathComponent(name))
        }

        for move in [m, crashed] {
            let before = move.snapshot()
            try move.migrate()
            expectEqual(move.open().text(5), "yalnız WAL içinde", "WAL kaydı")
            expectEqual(move.snapshot()["history.sqlite"], before["history.sqlite"], "eski ana dosya")
            expectEqual(move.snapshot()["history.sqlite-wal"], before["history.sqlite-wal"], "eski WAL")
        }
    }

    test("ikinci açılışta hiçbir şey yapılmaz") {
        let m = Move()
        m.seed()
        expect(startup(m.migration).prepare(), "ilk açılış")
        let store = m.open()
        store.add(kind: .text, text: "yeni", preview: "yeni", fold: "yeni", hash: "yeni", app: nil)
        store.close()
        m.oldSettings.set(100, forKey: "historySize")
        sql(m.oldDatabase, "DELETE FROM items")
        expect(!m.migration.isNeeded, "taşıma gerekmemeli")
        expect(startup(m.migration).prepare(), "ikinci açılış")
        expectEqual(m.open().recent(10).count, 5, "yeni geçmiş aynen")
        expect(m.newSettings.persistentDomain(forName: m.newDomain)?["historySize"] == nil, "ayar yeniden alınmaz")
    }

    test("eski veritabanı yoksa taşıma yapılmaz ve soru sorulmaz") {
        let m = Move()
        expect(!m.migration.isNeeded, "Pano klasörü yok")
        try fm.createDirectory(at: m.old.appendingPathComponent("blobs"), withIntermediateDirectories: true)
        expect(!m.migration.isNeeded, "Pano klasöründe veritabanı yok")
        expect(startup(m.migration).prepare(), "açılır")
        expect(!exists(m.new), "klasör oluşturulmaz")
    }

    test("bozuk ya da okunamayan eski veritabanında hata verilir, iz kalmaz, eski veri durur") {
        for damage in ["çöp", "sayfa", "tablosuz", "izinsiz dosya", "izinsiz klasör"] {
            let m = Move()
            m.seed()
            switch damage {
            case "çöp":
                for name in ["history.sqlite-wal", "history.sqlite-shm"] {
                    try? fm.removeItem(at: m.old.appendingPathComponent(name))
                }
                try Data(repeating: 0x41, count: 8192).write(to: m.oldDatabase)
            case "sayfa":
                let store = Store(directory: m.old)
                for i in 0..<300 {
                    let t = "satır \(i) " + String(repeating: "x", count: 200)
                    store.add(kind: .text, text: t, preview: t, fold: t, hash: "h\(i)", app: nil)
                }
                store.close()
                let handle = try FileHandle(forWritingTo: m.oldDatabase)
                try handle.seek(toOffset: 4096 * 5)
                try handle.write(contentsOf: Data(repeating: 0x5A, count: 4096 * 3))
                try handle.close()
            case "tablosuz":
                sql(m.oldDatabase, "DROP TABLE items")
            default:
                let locked = damage == "izinsiz dosya" ? m.oldDatabase : m.old
                let original = mode(locked)
                try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
                Kit.teardown.append { try? fm.setAttributes([.posixPermissions: original], ofItemAtPath: locked.path) }
            }
            let before = m.snapshot()
            expect(m.migration.isNeeded, "\(damage): sessizce boş başlanmamalı")
            var problems: [Startup.Problem] = []
            expect(!startup(m.migration, answers: [.quit]) { problems.append($0) }.prepare(), "\(damage): çıkılmalı")
            expectEqual(problems.count, 1, "\(damage): bir soru")
            expect(!exists(m.new), "\(damage): yeni klasör oluşmamalı")
            expectEqual(m.workFolders, [], "\(damage): geçici klasör")
            expectEqual(m.snapshot(), before, "\(damage): eski veri")
        }
    }

    test("yarıda kalan ya da eksik kopya başarılı sayılmaz; yeniden denenebilir") {
        for fault in ["hata", "eksik", "atlanan", "satır"] {
            let m = Move()
            m.seed()
            m.oldSettings.set(1000, forKey: "historySize")
            let before = m.snapshot()
            var migration = m.migration
            var copied = 0
            var partial = 0
            migration.copyFile = { from, to in
                copied += 1
                if copied == 2 {
                    partial = names(to.deletingLastPathComponent()).count
                    switch fault {
                    case "hata": throw MigrationError("disk dolu")
                    case "eksik": return try Data(contentsOf: from).dropLast().write(to: to)
                    case "atlanan": return
                    default: break
                    }
                }
                try fm.copyItem(at: from, to: to)
            }
            if fault == "satır" {
                migration.didCopyDatabase = { sql($0, "DELETE FROM items WHERE id=1") }
            }
            var failed = false
            do { try migration.run() } catch { failed = true }
            expect(failed, "\(fault): hata vermeli")
            if fault == "hata" { expectEqual(partial, 1, "kopya gerçekten yarıda kalmalı") }
            expect(!exists(m.new), "\(fault): yeni klasör oluşmamalı")
            expectEqual(m.workFolders, [], "\(fault): geçici klasör silinmeli")
            expectEqual(m.snapshot(), before, "\(fault): eski veri")
            expect(domainContents(m.newDomain)["historySize"] == nil, "\(fault): ayar yazılmaz")
            expect(m.migration.isNeeded, "\(fault): sonraki açılışta yeniden denenir")
        }
    }

    test("yeni alanda kayıtlı ayar eskisiyle ezilmez; eski kısayol ön ayarı da ezmez") {
        let m = Move()
        m.oldSettings.set(2000, forKey: "historySize")
        m.oldSettings.set(false, forKey: "autoPaste")
        m.oldSettings.set(1, forKey: "hotkeyIndex")
        m.oldSettings.set("x", forKey: "NSWindow Frame Ayarlar")
        let chosen = KeyCombo(11, [.command, .option])
        m.newSettings.set(100, forKey: "historySize")
        Shortcuts(defaults: m.newSettings).restore(chosen, for: .globalShow)
        m.migration.copySettings()
        expectEqual(m.newSettings.integer(forKey: "historySize"), 100, "yeni değer kazanır")
        expectEqual(m.newSettings.object(forKey: "autoPaste") as? Bool, false, "eksik olan alınır")
        expect(domainContents(m.newDomain)["hotkeyIndex"] == nil, "ön ayar alınmaz")
        expect(domainContents(m.newDomain)["NSWindow Frame Ayarlar"] == nil, "tanımsız anahtar alınmaz")
        expectEqual(Shortcuts(defaults: m.newSettings).combo(.globalShow), chosen, "genel kısayol")
    }

    test("eski kısayol ön ayarı taşınır ve yeni modele çevrilir") {
        let m = Move()
        m.oldSettings.set(2, forKey: "hotkeyIndex")
        m.migration.copySettings()
        expectEqual(Shortcuts(defaults: m.newSettings).combo(.globalShow).flags, [.command, .option], "⌥⌘V")
    }

    test("veritabanı olmayan bir Clipanda klasörü silinmeden kenara alınır, boş olan kaldırılır") {
        let m = Move()
        m.seed()
        try fm.createDirectory(at: m.new, withIntermediateDirectories: true)
        try bytes("duran dosya").write(to: m.new.appendingPathComponent("not.txt"))
        try m.migrate()
        expectEqual(m.open().recent(10).count, 4, "taşındı")
        let aside = try require(names(m.root).first { $0.hasPrefix("Clipanda-onceki-") }, "kenara alınmalı")
        expectEqual(try? Data(contentsOf: m.root.appendingPathComponent(aside + "/not.txt")), bytes("duran dosya"), "aynen")

        let empty = Move()
        empty.seed()
        try fm.createDirectory(at: empty.new, withIntermediateDirectories: true)
        try empty.migrate()
        expectEqual(names(empty.root), ["Clipanda", "Pano"], "boş klasör için kopya kalmaz")
    }

    test("çöken taşımadan kalan geçici klasör silinir; benzer adlılar, bağlantılar ve diğerleri kalır") {
        let m = Move()
        m.seed()
        func folder(_ name: String) throws -> URL {
            let url = m.root.appendingPathComponent(name, isDirectory: true)
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            try bytes("geçmiş").write(to: url.appendingPathComponent("history.sqlite"))
            return url
        }
        let stale = try folder(Migration.workPrefix + "COKEN")
        // İçindeki bağlantının gösterdiği yer silinmemeli.
        try fm.createSymbolicLink(at: stale.appendingPathComponent("blobs"), withDestinationURL: m.old)
        let kept = try ["Clipanda-onceki-1234", "Clipanda-tasima-noktasiz", ".Clipanda-tasima",
                        ".clipanda-tasima-kucuk", "x.Clipanda-tasima-ortada", "Baska"].map(folder)
        let file = m.root.appendingPathComponent(Migration.workPrefix + "dosya")
        try bytes("dosya").write(to: file)
        let elsewhere = World.freshDirectory()
        try bytes("uzakta").write(to: elsewhere.appendingPathComponent("dosya"))
        let link = m.root.appendingPathComponent(Migration.workPrefix + "baglanti")
        try fm.createSymbolicLink(at: link, withDestinationURL: elsewhere)
        let before = m.snapshot()

        try m.migrate()

        expect(!exists(stale), "eski geçici klasör silinmeli")
        for url in kept { expect(exists(url.appendingPathComponent("history.sqlite")), "kalmalı: \(url.lastPathComponent)") }
        expectEqual(try? Data(contentsOf: file), bytes("dosya"), "aynı önekli dosya")
        expectEqual((try? fm.attributesOfItem(atPath: link.path))?[.type] as? FileAttributeType,
                    .typeSymbolicLink, "bağlantı")
        expectEqual(names(elsewhere), ["dosya"], "bağlantının gösterdiği klasör")
        expectEqual(m.snapshot(), before, "eski veri")
        expectEqual(m.open().recent(10).count, 4, "taşındı")
    }

    test("silinemeyen geçici klasör taşımayı durdurmaz") {
        let m = Move()
        m.seed()
        let stale = m.root.appendingPathComponent(Migration.workPrefix + "KILITLI", isDirectory: true)
        try fm.createDirectory(at: stale, withIntermediateDirectories: true)
        try fm.setAttributes([.immutable: true], ofItemAtPath: stale.path)
        Kit.teardown.append { try? fm.setAttributes([.immutable: false], ofItemAtPath: stale.path) }
        try m.migrate()
        expect(exists(stale), "ön koşul: silinemedi")
        expectEqual(m.open().recent(10).count, 4, "taşındı")
    }

    suite("Eski veri")

    test("taşımadan 14 gün sonra eski klasör ve ayarlar silinir, öncesinde kalır") {
        let m = Move()
        m.seed()
        m.oldSettings.set(1000, forKey: "historySize")
        try m.migrate(daysAgo: 13.9)
        m.relaunch()
        expect(m.oldHistoryIsThere, "14 gün dolmadı")
        expectEqual(domainContents(m.oldDomain)["historySize"] as? Int, 1000, "ayarlar durur")

        try Migration.mark(Date().addingTimeInterval(-14.1 * day), in: m.new)
        m.relaunch()
        expect(!exists(m.old), "eski klasör silinmeli: \(names(m.old))")
        expect(domainContents(m.oldDomain).isEmpty, "eski ayar alanı silinmeli")
        expectEqual(m.open().recent(10).count, 4, "yeni geçmiş durur")

        // Sonradan Pano'ya dönülüp yazılan veriye bir daha dokunulmaz.
        m.seed()
        m.relaunch()
        expect(m.oldHistoryIsThere, "ikinci kez silinmemeli")
    }

    test("'Geçmişi Temizle' onaylanınca eski veri de silinir, vazgeçilince kalır") {
        let m = Move()
        m.seed()
        try m.migrate()
        let store = m.open()
        expect(!HistoryActions.clear(store: store) { _ in .cancel }, "vazgeçildi")
        expect(m.oldHistoryIsThere, "vazgeçince kalır")
        expect(HistoryActions.clear(store: store) { _ in .alertFirstButtonReturn }, "onaylandı")
        expect(!exists(m.old), "eski klasör silinmeli")
        expectEqual(store.recent(10).count, 2, "sabitliler yeni geçmişte")
    }

    test("Pano açıkken silinmez; temizleme sonraki açılışta tamamlanır") {
        let m = Move()
        m.seed()
        try m.migrate()
        var busy = m.legacy
        busy.isInUse = { true }
        let store = m.open(legacy: busy)
        HistoryActions.clear(store: store) { _ in .alertFirstButtonReturn }
        expect(m.oldHistoryIsThere, "açıkken silinmemeli")
        store.close()
        m.relaunch()
        expect(!exists(m.old), "sonraki açılışta silinmeli")
    }

    test("taşıma tamamlanmadıysa eski veri süre dolsa da, temizlense de kalır") {
        let m = Move()
        m.seed()
        m.oldSettings.set(1000, forKey: "historySize")
        // "Boş Geçmişle Başla": yeni geçmiş var, taşıma işareti yok.
        let store = m.open()
        store.add(kind: .text, text: "a", preview: "a", fold: "a", hash: "a", app: nil)
        HistoryActions.clear(store: store) { _ in .alertFirstButtonReturn }
        store.close()
        m.relaunch()
        m.legacy.remove(migratedTo: m.new)
        expect(m.oldHistoryIsThere, "eski veri durur")
        expectEqual(domainContents(m.oldDomain)["historySize"] as? Int, 1000, "eski ayarlar durur")
    }

    test("yeni veritabanı kurtarıldıysa eski veri o açılışta ve sonrasında kalır") {
        let m = Move()
        m.seed()
        try m.migrate(daysAgo: 30)
        for name in ["history.sqlite-wal", "history.sqlite-shm"] {
            try? fm.removeItem(at: m.new.appendingPathComponent(name))
        }
        try Data(repeating: 0x41, count: 8192).write(to: m.new.appendingPathComponent("history.sqlite"))
        var store = m.open()
        expect(store.wasRecovered, "kurtarma")
        HistoryActions.clear(store: store) { _ in .alertFirstButtonReturn }
        expect(m.oldHistoryIsThere, "kurtarma açılışında kalır")
        store.close()
        store = m.open()
        expect(!store.wasRecovered, "ikinci açılış sorunsuz")
        HistoryActions.clear(store: store) { _ in .alertFirstButtonReturn }
        expect(m.oldHistoryIsThere, "sonrasında da kalır")
    }

    test("yeni veritabanı açılamıyorsa eski veri kalır ve süre ileri alınmaz") {
        let m = Move()
        m.seed()
        try m.migrate(daysAgo: 1)
        var lock: OpaquePointer?
        sqlite3_open(m.new.appendingPathComponent("history.sqlite").path, &lock)
        sqlite3_exec(lock, "PRAGMA locking_mode=EXCLUSIVE; BEGIN EXCLUSIVE; UPDATE items SET used=used;", nil, nil, nil)
        Kit.teardown.append { sqlite3_close(lock) }
        let store = m.open()
        expect(store.isInMemory, "bellek içi oturum")
        HistoryActions.clear(store: store) { _ in .alertFirstButtonReturn }
        expect(m.oldHistoryIsThere, "açılamayan veritabanında kalır")
        expect(Migration.date(in: m.new).map { $0.timeIntervalSince1970 > 0 } == true, "işaret değişmemeli")
        store.close()

        try Migration.mark(Date().addingTimeInterval(-30 * day), in: m.new)
        let again = m.open()
        expect(again.isInMemory && m.oldHistoryIsThere, "süre dolsa da kalır")
    }

    test("kenara alınmış dosya varsa yalnız geçmiş, yedek ve görseller silinir") {
        for aside in ["history-bozuk-20200101-000000.sqlite", "history-eski-20200101-000000.sqlite"] {
            let m = Move()
            m.seed()
            try bytes("x").write(to: m.old.appendingPathComponent("history-yedek-v2.sqlite"))
            try bytes("tek kopya").write(to: m.old.appendingPathComponent(aside))
            try fm.createDirectory(at: m.old.appendingPathComponent("blobs-bozuk-20200101-000000"),
                                   withIntermediateDirectories: true)
            try m.migrate(daysAgo: 15)
            m.relaunch()
            expectEqual(names(m.old), ["blobs-bozuk-20200101-000000", aside], "kalanlar")
            expectEqual(try? Data(contentsOf: m.old.appendingPathComponent(aside)), bytes("tek kopya"), aside)
        }
    }

    test("eski klasör yenisine bağlantıysa hiçbir şey silinmez") {
        let m = Move()
        m.seed()
        try fm.createSymbolicLink(at: m.new, withDestinationURL: m.old)
        try Migration.mark(Date(timeIntervalSince1970: 0), in: m.new)
        m.relaunch()
        expect(m.oldHistoryIsThere, "veri durmalı")
    }

    test("yalıtılmış çalıştırma gerçek eski veriye ve çalışan Pano'ya dokunmaz") {
        expect(Env.dataDirectoryOverride != nil, "ön koşul")
        expect(LegacyData.standard == nil, "eski veri")
        expect(Startup.standard.migration == nil, "taşıma")
        expect(Startup.standard.oldApps().isEmpty, "çalışan uygulama")
    }

    suite("Açılış")

    test("Pano'dan kibarca çıkması istenir ve çıkması beklenir, sonra taşınır") {
        let m = Move()
        m.seed()
        let app = FakeApp(quitsAfter: 0.1)
        var copiedEarly = false
        var migration = m.migration
        migration.didCopyDatabase = { _ in copiedEarly = !app.isTerminated }
        expect(startup(migration, apps: [app]).prepare(), "açılır")
        expectEqual(app.requests, 1, "bir kez istenir")
        expect(app.isTerminated && !copiedEarly, "kopya Pano kapandıktan sonra")
        expectEqual(m.open().recent(10).count, 4, "taşındı")
    }

    test("Pano kapanmazsa taşınmaz; boş geçmiş de yan yana başlatılmaz") {
        let m = Move()
        m.seed()
        let app = FakeApp(quitsAfter: nil)
        var problems: [Startup.Problem] = []
        let result = startup(m.migration, apps: [app], answers: [.startEmpty, .retry, .quit]) { problems.append($0) }
            .prepare()
        expect(!result, "açılmamalı")
        expectEqual(problems.count, 3, "her seferinde yeniden sorulur")
        expect(!exists(m.new) && !app.isTerminated, "kopya yok, zorla kapatma yok")
    }

    test("'Yeniden Dene' taşımayı yeniden yapar") {
        let m = Move()
        m.seed()
        var migration = m.migration
        var attempts = 0
        migration.didCopyDatabase = { _ in
            attempts += 1
            if attempts == 1 { throw MigrationError("geçici hata") }
        }
        var problems: [Startup.Problem] = []
        expect(startup(migration, answers: [.retry]) { problems.append($0) }.prepare(), "açılır")
        expectEqual(problems, [.migrationFailed("geçici hata")], "nedeni söylenir")
        expectEqual(m.open().recent(10).count, 4, "taşındı")
    }

    test("'Boş Geçmişle Başla' eski veriye dokunmaz, ayarları alır") {
        let m = Move()
        m.seed()
        m.oldSettings.set(1000, forKey: "historySize")
        var migration = m.migration
        migration.copyFile = { _, _ in throw MigrationError("kopyalanamadı") }
        let before = m.snapshot()
        expect(startup(migration, answers: [.startEmpty]).prepare(), "açılır")
        expectEqual(m.newSettings.integer(forKey: "historySize"), 1000, "ayarlar")
        expectEqual(m.open().recent(10).count, 0, "boş geçmiş")
        expectEqual(m.snapshot(), before, "eski veri")
    }

    test("taşınacak bir şey yokken de Pano ile yan yana açılmaz") {
        let stubborn = FakeApp(quitsAfter: nil)
        var problems: [Startup.Problem] = []
        expect(!startup(nil, apps: [stubborn], answers: [.quit]) { problems.append($0) }.prepare(), "açılmaz")
        expectEqual(problems, [.oldAppOpen], "soru")
        let late = FakeApp(quitsAfter: nil)
        expect(startup(nil, apps: [late], answers: [.retry]) { _ in late.quitsAfter = 0 }.prepare(), "kapanınca açılır")
        expectEqual(late.requests, 2, "yeniden istenir")
    }

    test("sonradan açılan Pano'dan her kopya için bir kez çıkması istenir") {
        let watch = OldAppGuard()
        let first = FakeApp(quitsAfter: nil, pid: 1), second = FakeApp(pid: 2)
        watch.check([first])
        watch.check([first, second])
        expectEqual(first.requests, 1, "reddeden sıkıştırılmaz")
        expect(second.requests == 1 && second.isTerminated, "yeni kopya")
    }

    test("uyarıların düğmeleri sırasıyla karşılıklarına gider") {
        let old = URL(fileURLWithPath: "/Users/ornek/Library/Application Support/Pano")
        let (failure, choices) = Startup.alert(for: .migrationFailed("Kopyalanan kayıt sayısı eskisiyle aynı değil."),
                                               old: old)
        expectEqual(failure.buttons.map(\.title), ["Yeniden Dene", "Boş Geçmişle Başla", "Çık"], "düğmeler")
        expectEqual(choices, [.retry, .startEmpty, .quit], "karşılıklar")
        let (open, openChoices) = Startup.alert(for: .oldAppOpen, old: old)
        expectEqual(open.buttons.map(\.title), ["Yeniden Dene", "Çık"], "Pano açık")
        expectEqual(openChoices, [.retry, .quit], "karşılıklar")
    }
}
