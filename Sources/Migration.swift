import AppKit
import SQLite3

// Uygulamanın adı 3.0 öncesinde Pano idi. Bu dosya o sürümün verisini bir kez taşır,
// yedek olarak duran eski veriyi süresi dolunca siler ve eski uygulamayı kapalı tutar.

/// Pano'dan kalan veri klasörü ve ayar alanı.
@MainActor
struct LegacyData {
    static let bundleID = "com.local.pano"

    let directory: URL
    let domain: String
    /// Pano çalışıyorsa dosyaları silinmez.
    var isInUse: () -> Bool = { false }

    /// Gerçek konum. Veri klasörü ortamdan verildiyse nil: yalıtılmış çalıştırma eski veriye dokunmaz.
    static var standard: LegacyData? {
        guard Env.dataDirectoryOverride == nil else { return nil }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return LegacyData(directory: support.appendingPathComponent("Pano", isDirectory: true), domain: bundleID,
                          isInUse: { !running().isEmpty })
    }

    static func running() -> [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
    }

    /// Yalnızca taşıma tamamlandıysa siler. Çağıran, yeni veritabanının sağlam açıldığını denetler.
    /// Uygulamanın kendi dosyaları tek tek silinir; "history-bozuk-…" gibi başka dosyalar ve
    /// onları taşıyan klasör kalır.
    func remove(migratedTo target: URL) {
        let fm = FileManager.default
        guard Migration.date(in: target) != nil, !isInUse() else { return }
        // Yeni klasörde kenara alınmış dosya varsa eski veri tek sağlam kopya olabilir.
        guard let ours = try? fm.contentsOfDirectory(atPath: target.path),
              !ours.contains(where: LegacyData.isSetAside) else { return }
        // Biri ötekine bağlantıysa silmek yeni veriyi de götürür.
        for name in ["", "history.sqlite", "blobs"]
        where LegacyData.sameFile(directory.appendingPathComponent(name), target.appendingPathComponent(name)) {
            return
        }

        var names: [String] = []
        if fm.fileExists(atPath: directory.path) {
            guard let list = try? fm.contentsOfDirectory(atPath: directory.path) else { return }
            names = list
        }
        var complete = true
        for name in names
        where name == "blobs" || name.hasPrefix("history.sqlite") || name.hasPrefix(Store.backupName) {
            do {
                try fm.removeItem(at: directory.appendingPathComponent(name))
            } catch {
                NSLog("Clipanda: eski \(name) silinemedi: \(error.localizedDescription)")
                complete = false
            }
        }
        if (try? fm.contentsOfDirectory(atPath: directory.path)) == [".DS_Store"] {
            try? fm.removeItem(at: directory.appendingPathComponent(".DS_Store"))
        }
        rmdir(directory.path) // yalnız boşsa kaldırılır
        guard complete else { return } // sonraki açılışta yeniden denenir
        UserDefaults.standard.removePersistentDomain(forName: domain)
        // Bir daha silinmez: sonradan Pano'ya dönülüp yeni veri yazılmış olabilir.
        try? fm.removeItem(at: target.appendingPathComponent(Migration.markerName))
    }

    private static func isSetAside(_ name: String) -> Bool {
        ["history-bozuk-", "history-eski-", "blobs-bozuk-", "blobs-eski-"].contains { name.hasPrefix($0) }
    }

    private static func sameFile(_ a: URL, _ b: URL) -> Bool {
        var first = stat(), second = stat()
        guard stat(a.path, &first) == 0, stat(b.path, &second) == 0 else { return false }
        return first.st_dev == second.st_dev && first.st_ino == second.st_ino
    }
}

struct MigrationError: LocalizedError {
    let errorDescription: String?
    init(_ reason: String) { errorDescription = reason }
}

/// Eski veriyi yeni klasöre kopyalar. Eski dosyalar değiştirilmez.
@MainActor
struct Migration {
    /// Taşımanın tamamlandığını ve zamanını söyleyen dosya; klasör adlandırılmadan önce yazılır.
    static let markerName = "pano-tasima"
    static let workPrefix = ".Clipanda-tasima-"

    let legacy: LegacyData
    let target: URL
    let defaults: UserDefaults
    /// `defaults` nesnesinin kalıcı ayar alanının adı.
    let domain: String
    var now: () -> Date = Date.init
    /// Testler kopyalama sırasında hata üretebilsin diye.
    var didCopyDatabase: (URL) throws -> Void = { _ in }
    var copyFile: (URL, URL) throws -> Void = { try FileManager.default.copyItem(at: $0, to: $1) }

    /// Yeni klasörde veritabanı yok, eskisinde var. Eski dosya denetlenemiyorsa da true:
    /// sessizce boş geçmişle başlanmaz.
    var isNeeded: Bool {
        var info = stat()
        if lstat(target.appendingPathComponent("history.sqlite").path, &info) == 0 || errno != ENOENT { return false }
        if stat(legacy.directory.appendingPathComponent("history.sqlite").path, &info) == 0 { return true }
        return errno != ENOENT && errno != ENOTDIR
    }

    static func date(in folder: URL) -> Date? {
        guard let text = try? String(contentsOf: folder.appendingPathComponent(markerName), encoding: .utf8),
              let seconds = Double(text) else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }

    static func mark(_ date: Date, in folder: URL) throws {
        let url = folder.appendingPathComponent(markerName)
        try Data(String(date.timeIntervalSince1970).utf8).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// Her şey geçici bir kardeş klasöre kopyalanıp denetlenir; ancak ondan sonra asıl adını alır.
    /// Hata olursa yalnızca bu çalıştırmanın geçici klasörü silinir.
    func run() throws {
        let fm = FileManager.default
        let parent = target.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        removeStaleWork(in: parent)
        let work = parent.appendingPathComponent(Migration.workPrefix + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        var finished = false
        defer { if !finished { try? fm.removeItem(at: work) } }

        try copyDatabase(to: work.appendingPathComponent("history.sqlite"))
        try copyBlobs(to: work.appendingPathComponent("blobs", isDirectory: true))
        try Migration.mark(now(), in: work)
        // Ayarlar adlandırmadan önce: araya bir çökme girerse sonraki açılış ikisini de yeniden dener.
        copySettings()
        try publish(work)
        finished = true
    }

    /// Çöken bir taşımanın geçici klasörü geçmişin şifresiz bir kopyasını taşır. Aynı anda tek kopya
    /// çalıştığı için bu önekli her klasör eskidir. Yalnız gerçek klasörler silinir; dosyaya ve
    /// bağlantıya dokunulmaz. Silinemeyen klasör taşımayı durdurmaz.
    private func removeStaleWork(in parent: URL) {
        let fm = FileManager.default
        do {
            for name in try fm.contentsOfDirectory(atPath: parent.path) where name.hasPrefix(Migration.workPrefix) {
                // Sonunda "/" olan bir yol bağlantıyı izlerdi; yol bu yüzden elle kurulur.
                let path = parent.path + "/" + name
                var info = stat()
                guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { continue }
                do {
                    try fm.removeItem(atPath: path)
                } catch {
                    NSLog("Clipanda: yarım kalan \(name) silinemedi: \(error.localizedDescription)")
                }
            }
        } catch {
            NSLog("Clipanda: yarım kalan klasörler aranamadı: \(error.localizedDescription)")
        }
    }

    private func publish(_ work: URL) throws {
        let fm = FileManager.default
        var aside: URL?
        // Veritabanı olmayan bir Clipanda klasörü boşsa kaldırılır, değilse silinmeden kenara alınır.
        if fm.fileExists(atPath: target.path), rmdir(target.path) != 0 {
            let moved = target.deletingLastPathComponent().appendingPathComponent(
                "\(target.lastPathComponent)-onceki-\(UUID().uuidString.prefix(8))", isDirectory: true)
            try fm.moveItem(at: target, to: moved)
            aside = moved
        }
        do {
            try fm.moveItem(at: work, to: target)
        } catch {
            if let aside { try? fm.moveItem(at: aside, to: target) }
            throw error
        }
    }

    /// SQLite backup API: henüz ana dosyaya işlenmemiş WAL içeriği de kopyalanır.
    private func copyDatabase(to url: URL) throws {
        var old: OpaquePointer?
        var copy: OpaquePointer?
        defer {
            sqlite3_close(old)
            sqlite3_close(copy)
        }
        let source = legacy.directory.appendingPathComponent("history.sqlite")
        guard sqlite3_open_v2(source.path, &old, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            throw MigrationError(L("Eski veritabanı açılamadı: \(Migration.message(old))",
                                   "Couldn’t open the old database: \(Migration.message(old))"))
        }
        sqlite3_busy_timeout(old, 2000)
        guard FileManager.default.createFile(atPath: url.path, contents: nil,
                                             attributes: [.posixPermissions: 0o600]),
              sqlite3_open_v2(url.path, &copy, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK,
              let job = sqlite3_backup_init(copy, "main", old, "main") else {
            throw Migration.copyFailure(copy)
        }
        let step = sqlite3_backup_step(job, -1)
        guard sqlite3_backup_finish(job) == SQLITE_OK, step == SQLITE_DONE else {
            throw Migration.copyFailure(copy)
        }
        try didCopyDatabase(url)

        guard Migration.value(copy, "PRAGMA quick_check") == "ok" else {
            throw MigrationError(L("Kopyalanan veritabanı sağlamlık denetiminden geçemedi.",
                                   "The copied database failed its integrity check."))
        }
        let count = "SELECT COUNT(*) FROM items"
        guard let expected = Migration.value(old, count), Migration.value(copy, count) == expected else {
            throw MigrationError(L("Kopyalanan kayıt sayısı eskisiyle aynı değil.",
                                   "The number of copied items doesn’t match the old history."))
        }
    }

    private func copyBlobs(to folder: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let blobs = legacy.directory.appendingPathComponent("blobs")
        var info = stat()
        // Hiç yoksa görsel de yoktur; kopuk bağlantı ise aşağıda hata verir.
        if lstat(blobs.path, &info) != 0, errno == ENOENT { return }
        let source = blobs.resolvingSymlinksInPath()
        for name in try fm.contentsOfDirectory(atPath: source.path) {
            let from = source.appendingPathComponent(name).resolvingSymlinksInPath()
            let original = try fm.attributesOfItem(atPath: from.path)
            guard original[.type] as? FileAttributeType == .typeRegular else { continue }
            let to = folder.appendingPathComponent(name)
            try copyFile(from, to)
            let copied = try? fm.attributesOfItem(atPath: to.path)
            guard let size = copied?[.size] as? Int, size == original[.size] as? Int else {
                throw MigrationError(L("\(name) dosyası eksik kopyalandı.",
                                       "The file \(name) was only partly copied."))
            }
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: to.path)
        }
    }

    /// Bu uygulamanın tanımladığı ayarlar. `hotkeyIndex` eski kısayol ön ayarıdır.
    static var settingKeys: [String] {
        ["autoPaste", "historySize", "paused", "panelPosition", "hotkeyIndex"]
            + ShortcutAction.allCases.map(Shortcuts.key)
    }

    /// Yeni alanda zaten kayıtlı bir değerin üstüne yazılmaz.
    func copySettings() {
        guard let old = UserDefaults.standard.persistentDomain(forName: legacy.domain) else { return }
        let existing = defaults.persistentDomain(forName: domain) ?? [:]
        for key in Migration.settingKeys where existing[key] == nil {
            // Eski ön ayar, yeni alanda seçilmiş genel kısayolun üstüne yazardı.
            if key == "hotkeyIndex", existing[Shortcuts.key(.globalShow)] != nil { continue }
            if let value = old[key] { defaults.set(value, forKey: key) }
        }
    }

    private static func copyFailure(_ db: OpaquePointer?) -> MigrationError {
        MigrationError(L("Veritabanı kopyalanamadı: \(message(db))", "Couldn’t copy the database: \(message(db))"))
    }

    private static func message(_ db: OpaquePointer?) -> String {
        db.map { String(cString: sqlite3_errmsg($0)) } ?? L("bilinmeyen hata", "unknown error")
    }

    /// Tek satır, tek sütun döndüren sorgu; hata olursa nil.
    private static func value(_ db: OpaquePointer?, _ sql: String) -> String? {
        var st: OpaquePointer?
        defer { sqlite3_finalize(st) }
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK, sqlite3_step(st) == SQLITE_ROW,
              let text = sqlite3_column_text(st, 0) else { return nil }
        return String(cString: text)
    }
}

/// Çalışan eski uygulama (testlerde sahtesi).
protocol OldApp {
    var processIdentifier: pid_t { get }
    var isTerminated: Bool { get }
    func terminate() -> Bool
}

extension NSRunningApplication: OldApp {}

/// Depo açılmadan ve ayarlar okunmadan önce: Pano'yu kapat, gerekiyorsa veriyi taşı.
@MainActor
struct Startup {
    enum Problem: Equatable {
        /// Taşınacak bir şey yok ama Pano kapanmadı.
        case oldAppOpen
        case migrationFailed(String)
    }
    enum Choice { case retry, startEmpty, quit }

    var migration: Migration?
    var oldApps: () -> [OldApp]
    var ask: (Problem) -> Choice
    var timeout: TimeInterval = 10

    /// Yalıtılmış çalıştırmada eski veriye de çalışan Pano'ya da dokunulmaz.
    static var standard: Startup {
        let legacy = LegacyData.standard
        return Startup(
            migration: legacy.map {
                Migration(legacy: $0, target: Env.dataDirectory, defaults: Env.defaults, domain: Env.defaultsDomain)
            },
            oldApps: { legacy == nil ? [] : LegacyData.running() },
            ask: { problem in
                let (alert, choices) = Startup.alert(for: problem, old: legacy?.directory)
                let index = Alerts.run(alert).rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
                return choices.indices.contains(index) ? choices[index] : .quit
            })
    }

    /// false ise uygulama açılmadan çıkılır.
    func prepare() -> Bool {
        while true {
            let closed = closeOldApps()
            guard let migration, migration.isNeeded else {
                // Pano ile yan yana kayıt yapılmaz.
                if closed { return true }
                if ask(.oldAppOpen) != .retry { return false }
                continue
            }
            let problem: Problem
            if closed {
                do {
                    try migration.run()
                    return true
                } catch {
                    NSLog("Clipanda: taşıma başarısız: \(error.localizedDescription)")
                    problem = .migrationFailed(error.localizedDescription)
                }
            } else {
                problem = .migrationFailed(L("Pano kapanmadı. Pano'dan çıkın.", "Pano didn’t quit. Quit Pano."))
            }
            switch ask(problem) {
            case .retry: continue
            case .quit: return false
            case .startEmpty:
                // Pano açıkken başlanmaz; kapanmadıysa yeniden sorulur.
                guard oldApps().allSatisfy(\.isTerminated) else { continue }
                migration.copySettings()
                return true
            }
        }
    }

    /// Kibarca kapatmayı ister ve bekler; zorla kapatma yok.
    private func closeOldApps() -> Bool {
        let apps = oldApps()
        apps.forEach { _ = $0.terminate() }
        let deadline = Date().addingTimeInterval(timeout)
        while !apps.allSatisfy(\.isTerminated) {
            if Date() >= deadline { return false }
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        return true
    }

    /// Uyarı ve düğmelerinin sırayla karşılıkları.
    static func alert(for problem: Problem, old: URL?) -> (NSAlert, [Choice]) {
        let alert = NSAlert()
        var choices: [Choice] = []
        func button(_ title: String, _ choice: Choice) {
            let added = alert.addButton(withTitle: title)
            if choice == .quit { added.keyEquivalent = "\u{1b}" }
            choices.append(choice)
        }
        switch problem {
        case .oldAppOpen:
            alert.messageText = L("Pano hâlâ açık", "Pano is still open")
            alert.informativeText = L("\(Branding.name) ile Pano aynı anda kayıt yapmamalı. "
                                        + "Pano'dan çıkın, sonra yeniden deneyin.",
                                      "\(Branding.name) and Pano shouldn’t record at the same time. "
                                        + "Quit Pano, then try again.")
            button(L("Yeniden Dene", "Try Again"), .retry)
            button(L("Çık", "Quit"), .quit)
        case .migrationFailed(let reason):
            alert.messageText = L("Pano geçmişiniz taşınamadı", "Couldn’t move your Pano history")
            alert.informativeText = L("\(reason)\n\nEski verileriniz olduğu gibi duruyor:\n\(old?.path ?? "")\n\n"
                                        + "Boş geçmişle başlarsanız eski geçmiş taşınmaz ve siz silene kadar bu klasörde kalır.",
                                      "\(reason)\n\nYour old data is untouched:\n\(old?.path ?? "")\n\n"
                                        + "If you start with an empty history, the old history isn’t moved and stays "
                                        + "in this folder until you delete it.")
            button(L("Yeniden Dene", "Try Again"), .retry)
            button(L("Boş Geçmişle Başla", "Start with Empty History"), .startEmpty)
            button(L("Çık", "Quit"), .quit)
        }
        return (alert, choices)
    }
}

/// Clipanda açıkken Pano sonradan açılırsa (ör. girişte) kibarca kapatılır.
/// Pano menü çubuğu uygulaması olduğu için açılış bildirimi gelmez; çalışan uygulama listesi izlenir.
@MainActor
final class OldAppGuard {
    private var asked: Set<pid_t> = []
    private var observation: NSKeyValueObservation?

    /// Her kopyadan bir kez istenir; kullanıcı kapatmayı reddederse ısrar edilmez.
    func check(_ apps: [OldApp]) {
        for app in apps where !app.isTerminated && asked.insert(app.processIdentifier).inserted {
            _ = app.terminate()
        }
    }

    func start() {
        observation = NSWorkspace.shared.observe(\.runningApplications, options: [.initial]) { [weak self] _, _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.check(LegacyData.running()) }
            }
        }
    }
}
