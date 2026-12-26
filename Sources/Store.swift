import AppKit
import CryptoKit
import ImageIO
import SQLite3

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

enum ItemKind: Int { case text = 0, image = 1, files = 2, link = 3 }

/// Lightweight row kept in memory for the list. Full content stays on disk.
struct ClipRow {
    let id: Int64
    let kind: ItemKind
    let preview: String
    let pinned: Bool
    let app: String?
    let appID: String?
    let used: Double
    let hasRTF: Bool
    let hasHTML: Bool
    /// Linkler için URL'nin ilk 300 karakteri, yalnız boşluktan oluşan metinler için ilk 240 karakter
    /// (satır başına ek sorgu gerekmesin). Diğerlerinde nil.
    let detail: String?

    /// Gösterilecek başlık. Veritabanındaki `Store.blankPreview` yazısı gösterilirken çevrilir;
    /// gerçekten bu sözcüğü kopyalayanın metni olduğu gibi kalır.
    var title: String {
        guard kind == .text, preview == Store.blankPreview, detail?.allSatisfy(\.isWhitespace) == true
        else { return preview }
        return L("(boşluk)", "(blank)")
    }
}

/// SQLite-backed history. Text lives in the DB, images/RTF/HTML as files in `blobs/`.
@MainActor
final class Store {
    private var db: OpaquePointer?
    let directory: URL
    /// Bellek içi veritabanında geçici klasöre döner; gerçek blob'ların üstüne yazılmaz.
    private(set) var blobDir: URL
    var limit = Prefs.defaultHistorySize

    /// Açılışta kullanıcıya bir kez gösterilecek uyarı (bozuk ya da açılamayan veritabanı).
    private(set) var openWarning: String?
    private(set) var isInMemory = false
    /// Bu açılışta yeni bir veritabanına başlandı (eskisi kenara alındı).
    private(set) var wasRecovered = false
    /// Geri alınabilecek silmeler (en son silinen en sonda).
    private var deletedStack: [Int64] = []

    private static let schemaVersion = 1
    static let backupName = "history-yedek-v2.sqlite"
    /// Şema yedeği, sonradan silinen içeriği de taşır; bu süreden eskiyse açılışta silinir.
    static let backupLifetime: TimeInterval = 14 * 24 * 3600

    /// Adı Pano iken kalan veri; yalnız gerçek kurulumda verilir.
    private let legacy: LegacyData?

    init(directory: URL? = nil, legacy: LegacyData? = nil) {
        self.legacy = legacy
        let base = directory ?? Env.dataDirectory
        self.directory = base
        blobDir = base.appendingPathComponent("blobs", isDirectory: true)
        Store.makePrivateDirectory(base)
        openDatabase()
        Store.makePrivateDirectory(blobDir)
        expireBackup()
        expireLegacy()
        purgeDeleted()
        sweepBlobs()
    }

    func close() {
        sqlite3_close(db)
        db = nil
        // Bellek içi oturumun geçici blob'ları diskte kalmasın.
        if isInMemory { try? FileManager.default.removeItem(at: blobDir) }
    }

    // MARK: - Opening, recovery, migration

    private enum OpenFailure: Error {
        /// Dosya bozuk: kenara alınıp yeni veritabanı açılabilir.
        case corrupt(String)
        /// Kilitli, izin yok, disk dolu vb.: dosyalara dokunulmaz.
        case unavailable(String)
    }

    private func openDatabase() {
        let fm = FileManager.default
        let dbURL = directory.appendingPathComponent("history.sqlite")

        // Veritabanı yok ama eski blob/WAL kalmış: yeni id'ler eskilerin üstüne yazmasın, süpürülmesin.
        if !fm.fileExists(atPath: dbURL.path), hasLeftovers() {
            guard moveAside(tag: "eski") else {
                return useMemory(L("eski dosyalar taşınamadı", "the old files couldn’t be moved"))
            }
            wasRecovered = true
        }

        do {
            try openFile(dbURL)
        } catch OpenFailure.corrupt(let reason) {
            NSLog("Clipanda: veritabanı bozuk: \(reason)")
            sqlite3_close(db)
            db = nil
            guard moveAside(tag: "bozuk") else { return useMemory(reason) }
            wasRecovered = true
            do {
                try openFile(dbURL)
                openWarning = L("Geçmiş veritabanı bozuk olduğu için yeni bir geçmişe başlandı. "
                                    + "Eski dosyalar \"history-bozuk-…\" adıyla şu klasörde duruyor:\n\(directory.path)",
                                "The history database was damaged, so a new history was started. "
                                    + "The old files are kept as “history-bozuk-…” in this folder:\n\(directory.path)")
            } catch {
                useMemory("\(error)")
            }
        } catch OpenFailure.unavailable(let reason) {
            useMemory(reason)
        } catch {
            useMemory("\(error)")
        }
    }

    private func useMemory(_ reason: String) {
        NSLog("Clipanda: veritabanı açılamadı: \(reason)")
        sqlite3_close(db)
        db = nil
        isInMemory = true
        blobDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("clipanda-bellek-\(UUID().uuidString)", isDirectory: true)
        if sqlite3_open(":memory:", &db) != SQLITE_OK || (try? createSchema()) == nil {
            NSLog("Clipanda: bellek içi veritabanı da açılamadı")
        }
        openWarning = L("Geçmiş veritabanı açılamadı (\(reason)). Diskteki geçmiş silinmedi. "
                            + "Bu oturumda geçmiş yalnızca bellekte tutulacak ve \(Branding.name) kapanınca kaybolacak."
                            + "\n\(directory.path)",
                        "The history database couldn’t be opened (\(reason)). The history on disk wasn’t deleted. "
                            + "In this session the history is kept in memory only and is lost when \(Branding.name) quits."
                            + "\n\(directory.path)")
    }

    private func openFile(_ url: URL) throws {
        let fm = FileManager.default
        let existed = ((try? fm.attributesOfItem(atPath: url.path))?[.size] as? Int ?? 0) > 0
        // Dosyayı baştan 0600 oluştur; -wal/-shm aynı izni alır.
        if !fm.fileExists(atPath: url.path) {
            fm.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        Store.makePrivateFile(url)
        for suffix in ["-wal", "-shm"] { Store.makePrivateFile(URL(fileURLWithPath: url.path + suffix)) }

        let code = sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil)
        guard code == SQLITE_OK else { throw failure(code) }
        sqlite3_busy_timeout(db, 2000)

        if existed { try quickCheck() }
        // Small page cache: we never want the DB to live in RAM.
        try exec("PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL; PRAGMA cache_size=-256;")

        guard let version = scalar("PRAGMA user_version") else { throw failure(sqlite3_errcode(db)) }
        if version < Store.schemaVersion {
            if existed, scalar("SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name='items'") == 1 {
                try backup()
            }
            try createSchema()
        }
    }

    private func failure(_ code: Int32) -> OpenFailure {
        let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? L("kod \(code)", "code \(code)")
        switch code & 0xFF {
        case SQLITE_CORRUPT, SQLITE_NOTADB: return .corrupt(message)
        default: return .unavailable(message)
        }
    }

    private func exec(_ sql: String) throws {
        let code = sqlite3_exec(db, sql, nil, nil, nil)
        guard code == SQLITE_OK else { throw failure(code) }
    }

    /// Tek bir tam sayı döndüren sorgu; hata olursa nil.
    private func scalar(_ sql: String) -> Int? {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK, let st else { return nil }
        defer { sqlite3_finalize(st) }
        guard sqlite3_step(st) == SQLITE_ROW else { return nil }
        return Int(sqlite3_column_int64(st, 0))
    }

    private func quickCheck() throws {
        var st: OpaquePointer?
        var code = sqlite3_prepare_v2(db, "PRAGMA quick_check", -1, &st, nil)
        defer { sqlite3_finalize(st) }
        guard code == SQLITE_OK, let st else { throw failure(code) }
        code = sqlite3_step(st)
        guard code == SQLITE_ROW else { throw failure(code) }
        let result = Store.str(st, 0) ?? ""
        if result != "ok" { throw OpenFailure.corrupt(result) }
    }

    /// İlk şema geçişinden önce tek seferlik tam kopya (SQLite backup API).
    private func backup() throws {
        let fm = FileManager.default
        let target = directory.appendingPathComponent(Store.backupName)
        guard !fm.fileExists(atPath: target.path) else { return }
        let partial = directory.appendingPathComponent(Store.backupName + ".yarim")
        try? fm.removeItem(at: partial)
        fm.createFile(atPath: partial.path, contents: nil, attributes: [.posixPermissions: 0o600])

        var copy: OpaquePointer?
        var done = false
        if sqlite3_open(partial.path, &copy) == SQLITE_OK,
           let job = sqlite3_backup_init(copy, "main", db, "main") {
            done = sqlite3_backup_step(job, -1) == SQLITE_DONE
            done = sqlite3_backup_finish(job) == SQLITE_OK && done
        }
        done = sqlite3_close(copy) == SQLITE_OK && done
        // Yedek alınamadıysa geçiş yapılmaz; asıl dosya olduğu gibi kalır.
        guard done, (try? fm.moveItem(at: partial, to: target)) != nil else {
            try? fm.removeItem(at: partial)
            throw OpenFailure.unavailable(L("geçiş öncesi yedek alınamadı",
                                            "couldn’t back up before upgrading"))
        }
    }

    /// Süresi dolan yedeği siler. Kurtarma yapılan ya da veritabanının açılamadığı oturumda
    /// yedek tek sağlam kopya olabilir; o zaman dokunulmaz.
    private func expireBackup() {
        guard !isInMemory, !wasRecovered else { return }
        let url = directory.appendingPathComponent(Store.backupName)
        guard let made = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date,
              Date().timeIntervalSince(made) > Store.backupLifetime else { return }
        removeBackup()
    }

    /// Taşımadan kalan Pano verisi de şifresizdir; şema yedeğiyle aynı kurala uyar.
    private func expireLegacy() {
        guard let migrated = Migration.date(in: directory),
              Date().timeIntervalSince(migrated) > Store.backupLifetime else { return }
        removeLegacy()
    }

    /// Kurtarma yapılan ya da veritabanının açılamadığı oturumda eski veriye dokunulmaz.
    private func removeLegacy() {
        guard !isInMemory, !wasRecovered else { return }
        legacy?.remove(migratedTo: directory)
    }

    /// Yalnızca şema yedeği; "history-bozuk-…" ve "history-eski-…" dosyaları hiç silinmez.
    private func removeBackup() {
        for suffix in ["", "-wal", "-shm", "-journal", ".yarim"] {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(Store.backupName + suffix))
        }
    }

    /// Yalnızca ekleyen, tek işlemde yapılan şema kurulumu/geçişi.
    private func createSchema() throws {
        try exec("BEGIN IMMEDIATE")
        do {
            try exec("""
                CREATE TABLE IF NOT EXISTS items(
                  id INTEGER PRIMARY KEY AUTOINCREMENT,
                  kind INTEGER NOT NULL,
                  text TEXT,
                  preview TEXT NOT NULL,
                  fold TEXT NOT NULL DEFAULT '',
                  hash TEXT NOT NULL UNIQUE,
                  pinned INTEGER NOT NULL DEFAULT 0,
                  created REAL NOT NULL,
                  used REAL NOT NULL,
                  app TEXT,
                  app_id TEXT,
                  rtf INTEGER NOT NULL DEFAULT 0);
                CREATE INDEX IF NOT EXISTS idx_order ON items(pinned DESC, used DESC);
                """)
            let columns = query("PRAGMA table_info(items)", []) { Store.str($0, 1) ?? "" }
            for (name, type) in [("app_id", "TEXT"), ("html", "INTEGER DEFAULT 0"), ("deleted", "INTEGER DEFAULT 0")]
            where !columns.contains(name) {
                try exec("ALTER TABLE items ADD COLUMN \(name) \(type)")
            }
            try exec("PRAGMA user_version=\(Store.schemaVersion)")
            try exec("COMMIT")
        } catch {
            sqlite3_exec(db, "ROLLBACK", nil, nil, nil)
            throw error
        }
    }

    private func hasLeftovers() -> Bool {
        let fm = FileManager.default
        let path = directory.appendingPathComponent("history.sqlite").path
        if fm.fileExists(atPath: path + "-wal") { return true }
        return !((try? fm.contentsOfDirectory(atPath: blobDir.path)) ?? []).isEmpty
    }

    /// db/-wal/-shm ve blobs klasörünü silmeden kenara taşır: history-<tag>-<zaman>.*, blobs-<tag>-<zaman>.
    private func moveAside(tag: String) -> Bool {
        let fm = FileManager.default
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyyMMdd-HHmmss"
        let now = format.string(from: Date())
        var stamp = now
        var n = 1
        while fm.fileExists(atPath: directory.appendingPathComponent("history-\(tag)-\(stamp).sqlite").path)
            || fm.fileExists(atPath: directory.appendingPathComponent("blobs-\(tag)-\(stamp)").path) {
            n += 1
            stamp = "\(now)-\(n)"
        }
        var moves = ["", "-wal", "-shm"].map {
            ("history.sqlite" + $0, "history-\(tag)-\(stamp).sqlite" + $0)
        }
        moves.append(("blobs", "blobs-\(tag)-\(stamp)"))
        for (from, to) in moves {
            let source = directory.appendingPathComponent(from)
            guard fm.fileExists(atPath: source.path) else { continue }
            do {
                try fm.moveItem(at: source, to: directory.appendingPathComponent(to))
            } catch {
                NSLog("Clipanda: \(from) taşınamadı: \(error.localizedDescription)")
                return false
            }
        }
        return true
    }

    private static func makePrivateDirectory(_ url: URL) {
        let fm = FileManager.default
        try? fm.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    }

    private static func makePrivateFile(_ url: URL) {
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// Satırı kalmamış blob'ları siler, kalanların iznini 0600 yapar.
    private func sweepBlobs() {
        guard !isInMemory, !wasRecovered else { return }
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT id FROM items", -1, &st, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(st) }
        var ids = Set<Int64>()
        var code = sqlite3_step(st)
        while code == SQLITE_ROW {
            ids.insert(sqlite3_column_int64(st, 0))
            code = sqlite3_step(st)
        }
        // Liste eksik okunduysa hiçbir şey silinmez.
        guard code == SQLITE_DONE else { return }

        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: blobDir.path)) ?? [] {
            let url = blobDir.appendingPathComponent(name)
            let ext = url.pathExtension
            let stem = url.deletingPathExtension().lastPathComponent
            guard ["png", "rtf", "html"].contains(ext) else { continue }
            if stem.hasPrefix("tmp-") {
                try? fm.removeItem(at: url) // yarım kalmış görsel
            } else if let id = Int64(stem), !ids.contains(id) {
                try? fm.removeItem(at: url)
            } else {
                Store.makePrivateFile(url)
            }
        }
    }

    // MARK: - SQLite helpers

    private func prepare(_ sql: String, _ binds: [Any?]) -> OpaquePointer? {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else {
            NSLog("Clipanda SQL hatası: \(String(cString: sqlite3_errmsg(db)))")
            return nil
        }
        for (i, value) in binds.enumerated() {
            let idx = Int32(i + 1)
            guard let v = value else { sqlite3_bind_null(st, idx); continue }
            switch v {
            case let x as Bool: sqlite3_bind_int(st, idx, x ? 1 : 0)
            case let x as Int64: sqlite3_bind_int64(st, idx, x)
            case let x as Int: sqlite3_bind_int64(st, idx, Int64(x))
            case let x as Double: sqlite3_bind_double(st, idx, x)
            case let x as String: sqlite3_bind_text(st, idx, x, -1, SQLITE_TRANSIENT)
            default: sqlite3_bind_null(st, idx)
            }
        }
        return st
    }

    @discardableResult
    private func run(_ sql: String, _ binds: [Any?] = []) -> Bool {
        guard let st = prepare(sql, binds) else { return false }
        defer { sqlite3_finalize(st) }
        let r = sqlite3_step(st)
        return r == SQLITE_DONE || r == SQLITE_ROW
    }

    private func query<T>(_ sql: String, _ binds: [Any?] = [], _ map: (OpaquePointer) -> T) -> [T] {
        guard let st = prepare(sql, binds) else { return [] }
        defer { sqlite3_finalize(st) }
        var out: [T] = []
        while sqlite3_step(st) == SQLITE_ROW { out.append(map(st)) }
        return out
    }

    private func ids(_ sql: String, _ binds: [Any?] = []) -> [Int64] {
        query(sql, binds) { sqlite3_column_int64($0, 0) }
    }

    private func transaction(_ body: () -> Bool) -> Bool {
        guard run("BEGIN IMMEDIATE") else { return false }
        if body(), run("COMMIT") { return true }
        run("ROLLBACK")
        return false
    }

    private nonisolated static func str(_ st: OpaquePointer, _ i: Int32) -> String? {
        guard let c = sqlite3_column_text(st, i) else { return nil }
        return String(cString: c)
    }

    // MARK: - Public API

    func blob(_ id: Int64, _ ext: String) -> URL {
        blobDir.appendingPathComponent("\(id).\(ext)")
    }

    private func removeBlobs(_ id: Int64) {
        for ext in ["png", "rtf", "html"] { try? FileManager.default.removeItem(at: blob(id, ext)) }
    }

    private func writeBlob(_ data: Data, _ id: Int64, _ ext: String) -> Bool {
        let url = blob(id, ext)
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            NSLog("Clipanda: blob yazılamadı: \(error.localizedDescription)")
            return false
        }
        Store.makePrivateFile(url)
        return true
    }

    private func moveBlob(_ file: URL, _ id: Int64) -> Bool {
        let url = blob(id, "png")
        try? FileManager.default.removeItem(at: url)
        do {
            try FileManager.default.moveItem(at: file, to: url)
        } catch {
            NSLog("Clipanda: görsel taşınamadı: \(error.localizedDescription)")
            return false
        }
        Store.makePrivateFile(url)
        return true
    }

    /// Yeni kayıt ekler ya da aynı içerik varsa üste taşır. Görsel `png` verisiyle ya da
    /// `blobDir` içinde hazır bekleyen `stagedPNG` dosyasıyla verilir (dosya tüketilir).
    @discardableResult
    func add(kind: ItemKind, text: String?, preview: String, fold: String, hash: String,
             app: String?, appID: String? = nil, rtf: Data? = nil, html: Data? = nil,
             png: Data? = nil, stagedPNG: URL? = nil, at date: Date = Date()) -> Int64? {
        let now = date.timeIntervalSince1970
        defer { if let stagedPNG { try? FileManager.default.removeItem(at: stagedPNG) } }

        let existing = query("SELECT id,deleted,rtf,html FROM items WHERE hash=?", [hash]) {
            (id: sqlite3_column_int64($0, 0), deleted: sqlite3_column_int($0, 1) != 0,
             rtf: sqlite3_column_int($0, 2) != 0, html: sqlite3_column_int($0, 3) != 0)
        }.first
        if let existing {
            if existing.deleted {
                // Silinmiş içerik yeniden kopyalandı: sabitlenmemiş, taze bir kayıt olarak döner.
                hardDelete(existing.id)
            } else {
                run("UPDATE items SET used=MAX(used,?) WHERE id=?", [now, existing.id])
                if !existing.rtf, let rtf, writeBlob(rtf, existing.id, "rtf") {
                    run("UPDATE items SET rtf=1 WHERE id=?", [existing.id])
                }
                if !existing.html, let html, writeBlob(html, existing.id, "html") {
                    run("UPDATE items SET html=1 WHERE id=?", [existing.id])
                }
                // Kaybolmuş görsel dosyası yeni kopyadan geri yazılır.
                if kind == .image, !FileManager.default.fileExists(atPath: blob(existing.id, "png").path) {
                    if let png { _ = writeBlob(png, existing.id, "png") }
                    if let stagedPNG { _ = moveBlob(stagedPNG, existing.id) }
                }
                return existing.id
            }
        }

        guard run("INSERT INTO items(kind,text,preview,fold,hash,created,used,app,app_id,rtf,html) VALUES(?,?,?,?,?,?,?,?,?,?,?)",
                  [kind.rawValue, text, preview, fold, hash, now, now, app, appID, rtf != nil, html != nil])
        else { return nil }
        let id = sqlite3_last_insert_rowid(db)
        var written = true
        if let rtf { written = writeBlob(rtf, id, "rtf") && written }
        if let html { written = writeBlob(html, id, "html") && written }
        if let png { written = writeBlob(png, id, "png") && written }
        if let stagedPNG { written = moveBlob(stagedPNG, id) && written }
        // İçeriği diske yazılamayan satır listede kalmasın.
        guard written else {
            hardDelete(id)
            return nil
        }
        trim()
        return id
    }

    /// Yalnız boşluktan oluşan metnin veritabanında saklanan başlığı.
    nonisolated static let blankPreview = "(boşluk)"

    private static let rowColumns = "id,kind,preview,pinned,app,app_id,used,rtf,html,"
        + "CASE WHEN kind=\(ItemKind.link.rawValue) THEN substr(text,1,300) "
        + "WHEN preview='\(blankPreview)' THEN substr(text,1,240) END"

    private func rows(_ tail: String, _ binds: [Any?]) -> [ClipRow] {
        query("SELECT \(Store.rowColumns) FROM items WHERE deleted=0\(tail)", binds) { st in
            ClipRow(id: sqlite3_column_int64(st, 0),
                    kind: ItemKind(rawValue: Int(sqlite3_column_int(st, 1))) ?? .text,
                    preview: Store.str(st, 2) ?? "",
                    pinned: sqlite3_column_int(st, 3) != 0,
                    app: Store.str(st, 4),
                    appID: Store.str(st, 5),
                    used: sqlite3_column_double(st, 6),
                    hasRTF: sqlite3_column_int(st, 7) != 0,
                    hasHTML: sqlite3_column_int(st, 8) != 0,
                    detail: Store.str(st, 9))
        }
    }

    /// Rows for one tab: `kinds` selects the item kinds shown there.
    func list(kinds: [ItemKind], search: String, pinnedOnly: Bool, max: Int = 5000) -> [ClipRow] {
        var sql = " AND kind IN (\(kinds.map { String($0.rawValue) }.joined(separator: ",")))"
        var binds: [Any?] = []
        if pinnedOnly { sql += " AND pinned=1" }
        for term in Store.fold(search).split(whereSeparator: \.isWhitespace) {
            sql += " AND instr(fold, ?) > 0"
            binds.append(String(term))
        }
        sql += " ORDER BY pinned DESC, used DESC LIMIT ?"
        binds.append(max)
        return rows(sql, binds)
    }

    func recent(_ n: Int) -> [ClipRow] {
        rows(" ORDER BY used DESC LIMIT ?", [n])
    }

    /// Silinmemiş tek kayıt; yoksa nil.
    func row(_ id: Int64) -> ClipRow? {
        rows(" AND id=?", [id]).first
    }

    /// Per-tab item counts: (Metin [metin+dosya], Görseller, Linkler).
    func counts() -> (Int, Int, Int) {
        var c = (0, 0, 0)
        let grouped = query("SELECT kind, COUNT(*) FROM items WHERE deleted=0 GROUP BY kind", []) { st in
            (Int(sqlite3_column_int(st, 0)), Int(sqlite3_column_int(st, 1)))
        }
        for (k, n) in grouped {
            switch k {
            case ItemKind.image.rawValue: c.1 += n
            case ItemKind.link.rawValue: c.2 += n
            default: c.0 += n
            }
        }
        return c
    }

    /// Kind of the most recently copied item; the panel opens on that tab.
    func lastKind() -> ItemKind {
        query("SELECT kind FROM items WHERE deleted=0 ORDER BY used DESC LIMIT 1", []) {
            ItemKind(rawValue: Int(sqlite3_column_int($0, 0))) ?? .text
        }.first ?? .text
    }

    func text(_ id: Int64) -> String? {
        query("SELECT text FROM items WHERE id=? AND deleted=0", [id]) { Store.str($0, 0) }.first ?? nil
    }

    /// Head of the text plus its full length, for the preview pane.
    func textHead(_ id: Int64, chars: Int) -> (String, Int)? {
        query("SELECT substr(text,1,?), length(text) FROM items WHERE id=? AND deleted=0", [chars, id]) {
            (Store.str($0, 0) ?? "", Int(sqlite3_column_int64($0, 1)))
        }.first
    }

    func rtf(_ id: Int64) -> Data? { try? Data(contentsOf: blob(id, "rtf")) }
    func html(_ id: Int64) -> Data? { try? Data(contentsOf: blob(id, "html")) }

    func touch(_ id: Int64) {
        run("UPDATE items SET used=? WHERE id=?", [Date().timeIntervalSince1970, id])
    }

    func setPinned(_ id: Int64, _ pinned: Bool) {
        run("UPDATE items SET pinned=? WHERE id=?", [pinned, id])
    }

    // MARK: - Delete / undo

    var canUndoDelete: Bool { !deletedStack.isEmpty }

    /// Kaydı gizler; `purgeDeleted` çağrılana kadar geri alınabilir.
    func softDelete(_ id: Int64) {
        guard run("UPDATE items SET deleted=1 WHERE id=? AND deleted=0", [id]), sqlite3_changes(db) > 0 else { return }
        deletedStack.append(id)
    }

    /// Son silineni geri getirir; geri gelen id'yi döndürür.
    @discardableResult
    func undoDelete() -> Int64? {
        guard let id = deletedStack.popLast() else { return nil }
        guard run("UPDATE items SET deleted=0 WHERE id=?", [id]), sqlite3_changes(db) > 0 else { return nil }
        return id
    }

    /// Silinmiş kayıtları kalıcı olarak siler (panel kapanınca, açılışta, çıkışta).
    func purgeDeleted() {
        deletedStack.removeAll()
        remove(ids("SELECT id FROM items WHERE deleted=1"))
    }

    /// Satırları tek işlemde siler, dosyaları işlem onaylandıktan sonra kaldırır.
    private func remove(_ list: [Int64]) {
        guard !list.isEmpty else { return }
        let done = transaction { list.allSatisfy { run("DELETE FROM items WHERE id=?", [$0]) } }
        if done { list.forEach(removeBlobs) }
    }

    private func hardDelete(_ id: Int64) {
        deletedStack.removeAll { $0 == id }
        if run("DELETE FROM items WHERE id=?", [id]) { removeBlobs(id) }
    }

    /// Düzenlenen metni kaydeder. Aynı metinli başka kayıt varsa birleştirilir (biri sabitliyse sonuç sabit).
    /// Kayıt bu arada silinmiş ya da geçmişten düşmüşse metin kaybolmaz: geri getirilir ya da yeni kayıt açılır.
    func updateText(_ id: Int64, _ text: String) {
        let hash = Store.hash("t:" + text)
        let fold = Store.fold(String(text.prefix(50_000)))
        guard !ids("SELECT id FROM items WHERE id=?", [id]).isEmpty else {
            add(kind: .text, text: text, preview: Store.preview(text), fold: fold, hash: hash, app: nil)
            return
        }
        var pinned = false
        for other in query("SELECT id,pinned,deleted FROM items WHERE hash=? AND id<>?", [hash, id], {
            (id: sqlite3_column_int64($0, 0), pinned: sqlite3_column_int($0, 1) != 0,
             deleted: sqlite3_column_int($0, 2) != 0)
        }) {
            if other.pinned && !other.deleted { pinned = true }
            hardDelete(other.id)
        }
        deletedStack.removeAll { $0 == id }
        guard run("UPDATE items SET text=?, preview=?, fold=?, hash=?, rtf=0, html=0, deleted=0, pinned=MAX(pinned,?) WHERE id=?",
                  [text, Store.preview(text), fold, hash, pinned, id]) else { return }
        try? FileManager.default.removeItem(at: blob(id, "rtf"))
        try? FileManager.default.removeItem(at: blob(id, "html"))
    }

    /// Pinned items survive the history limit.
    func trim() {
        remove(ids("SELECT id FROM items WHERE pinned=0 AND deleted=0 ORDER BY used DESC LIMIT -1 OFFSET ?", [limit]))
    }

    /// Daha küçük bir sınırın kaç kaydı sileceği.
    func countBeyond(_ limit: Int) -> Int {
        let unpinned = ids("SELECT COUNT(*) FROM items WHERE pinned=0 AND deleted=0").first ?? 0
        return max(0, Int(unpinned) - limit)
    }

    func pinnedCount() -> Int {
        Int(ids("SELECT COUNT(*) FROM items WHERE pinned=1 AND deleted=0").first ?? 0)
    }

    /// "Geçmişi Temizle": şema yedeği ve taşımadan kalan Pano verisi de silinir, temizlenen içerik
    /// oralarda kalmaz. Geri alınamaz: bekleyen silmeler de kalıcı olur.
    func clear(deletingPinned: Bool) {
        removeBackup()
        if !isInMemory, !wasRecovered, Migration.date(in: directory) != nil {
            // Şimdi silinemezse (ör. Pano açık) sonraki açılışta süresi dolmuş sayılır.
            try? Migration.mark(Date(timeIntervalSince1970: 0), in: directory)
            removeLegacy()
        }
        purgeDeleted()
        remove(ids(deletingPinned ? "SELECT id FROM items" : "SELECT id FROM items WHERE pinned=0"))
        sqlite3_exec(db, "VACUUM;", nil, nil, nil)
    }

    // MARK: - Static helpers

    nonisolated static func preview(_ s: String) -> String {
        let head = s.prefix(240)
        let collapsed = head.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
        return collapsed.isEmpty ? blankPreview : collapsed
    }

    /// Case/diacritic-insensitive form used for search ("şişe" matches "sise", "İ"/"ı"/"I" all match "i").
    nonisolated static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .replacingOccurrences(of: "ı", with: "i")
    }

    nonisolated static func hash(_ s: String) -> String { hash(Data(s.utf8)) }

    nonisolated static func hash(_ d: Data) -> String {
        SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static func imageSize(_ data: Data) -> (Int, Int) {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return (0, 0) }
        return ((props[kCGImagePropertyPixelWidth] as? Int) ?? 0, (props[kCGImagePropertyPixelHeight] as? Int) ?? 0)
    }
}
