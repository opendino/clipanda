import AppKit
import Carbon
import SQLite3

/// Testlerin dünyası: geçici klasör, özel ayar alanı ve özel adlı pano. Kullanıcının verisine dokunmaz.
@MainActor
final class World {
    private static var counter = 0
    static let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CLIPANDA_TEST_TMP"]!,
                          isDirectory: true)
    static let suiteBase = ProcessInfo.processInfo.environment["CLIPANDA_DEFAULTS_SUITE"]!

    let dir: URL
    let suiteName: String
    let defaults: UserDefaults
    let prefs: Prefs
    let shortcuts: Shortcuts
    let store: Store
    let pasteboard: NSPasteboard
    let watcher: Watcher
    /// İzleyiciye "öndeki uygulama" olarak bildirilen.
    var front: (id: String?, name: String?) = ("com.example.editor", "Düzenleyici")

    static func freshDirectory() -> URL {
        counter += 1
        let url = root.appendingPathComponent("d\(counter)", isDirectory: true)
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func freshDefaults() -> (String, UserDefaults) {
        counter += 1
        let name = "\(suiteBase).\(counter)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        // test.sh çıkışta bu ad alanlarını siler.
        let list = root.appendingPathComponent("suites")
        let known = (try? String(contentsOf: list, encoding: .utf8)) ?? ""
        try! (known + name + "\n").write(to: list, atomically: true, encoding: .utf8)
        Kit.teardown.append { defaults.removePersistentDomain(forName: name) }
        return (name, defaults)
    }

    init() {
        dir = World.freshDirectory()
        (suiteName, defaults) = World.freshDefaults()
        prefs = Prefs(defaults: defaults)
        shortcuts = Shortcuts(defaults: defaults)
        store = Store(directory: dir)
        let board = NSPasteboard.withUniqueName()
        pasteboard = board
        board.clearContents()
        watcher = Watcher(store: store, pasteboard: board)
        watcher.frontApp = { [unowned self] in front }
        Kit.teardown.append { [store, watcher] in
            watcher.stop()
            watcher.drainImages()
            store.close()
            board.releaseGlobally()
        }
    }

    // MARK: Hazır kayıtlar (yaş saniye cinsinden; küçük yaş daha yeni)

    @discardableResult
    func text(_ s: String, age: Double = 10, rtf: Data? = nil, html: Data? = nil,
              pinned: Bool = false, source: (name: String, id: String) = ("Notlar", "com.apple.Notes")) -> Int64 {
        let id = store.add(kind: .text, text: s, preview: Store.preview(s), fold: Store.fold(s),
                           hash: Store.hash("t:" + s), app: source.name, appID: source.id,
                           rtf: rtf, html: html, at: Date().addingTimeInterval(-age))!
        if pinned { store.setPinned(id, true) }
        return id
    }

    @discardableResult
    func link(_ s: String, age: Double = 10, pinned: Bool = false) -> Int64 {
        let id = store.add(kind: .link, text: s, preview: Watcher.host(s), fold: Store.fold(s),
                           hash: Store.hash("l:" + s), app: "Safari", appID: "com.apple.Safari",
                           at: Date().addingTimeInterval(-age))!
        if pinned { store.setPinned(id, true) }
        return id
    }

    @discardableResult
    func image(_ seed: Int, age: Double = 10, width: Int = 60, height: Int = 40, pinned: Bool = false) -> Int64 {
        let png = makePNG(width, height, seed: seed)
        let id = store.add(kind: .image, text: nil, preview: "\(width)×\(height)", fold: "gorsel",
                           hash: Store.hash(png), app: "Önizleme", appID: "com.apple.Preview",
                           png: png, at: Date().addingTimeInterval(-age))!
        if pinned { store.setPinned(id, true) }
        return id
    }

    // MARK: Pano

    /// Başka bir uygulamanın kopyalaması gibi panoya yazar.
    func put(_ items: [(String, Data)]) {
        let types = items.map { NSPasteboard.PasteboardType($0.0) }
        pasteboard.clearContents()
        pasteboard.declareTypes(types, owner: nil)
        for (type, data) in zip(types, items.map(\.1)) { pasteboard.setData(data, forType: type) }
    }

    /// Kopyalar ve izleyicinin kaydetmesini bekler.
    func copy(_ items: [(String, Data)]) {
        put(items)
        watcher.pollNow()
        watcher.drainImages()
    }

    var total: Int {
        let c = store.counts()
        return c.0 + c.1 + c.2
    }

    var newest: ClipRow? { store.recent(1).first }
}

let textType = NSPasteboard.PasteboardType.string.rawValue
let rtfType = NSPasteboard.PasteboardType.rtf.rawValue
let htmlType = NSPasteboard.PasteboardType.html.rawValue
let pngType = NSPasteboard.PasteboardType.png.rawValue
let tiffType = NSPasteboard.PasteboardType.tiff.rawValue
let urlType = NSPasteboard.PasteboardType.URL.rawValue

func bytes(_ s: String) -> Data { Data(s.utf8) }

func makeBitmap(_ width: Int, _ height: Int, seed: Int) -> NSBitmapImageRep {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let hue = CGFloat((seed * 37) % 100) / 100
    context.setFillColor(NSColor(calibratedHue: hue, saturation: 0.6, brightness: 0.85, alpha: 1).cgColor)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    // Aynı renge denk gelen iki tohum yine farklı içerik üretsin.
    context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    context.fill(CGRect(x: seed % max(1, width), y: (seed / max(1, width)) % max(1, height), width: 3, height: 3))
    return NSBitmapImageRep(cgImage: context.makeImage()!)
}

func makePNG(_ width: Int, _ height: Int, seed: Int = 0) -> Data {
    makeBitmap(width, height, seed: seed).representation(using: .png, properties: [:])!
}

/// Uygulamanın dışından SQL çalıştırır; satırları "a|b|c" olarak döndürür.
@discardableResult
func sql(_ database: URL, _ statements: String) -> [String] {
    var db: OpaquePointer?
    defer { sqlite3_close(db) }
    guard sqlite3_open(database.path, &db) == SQLITE_OK else { return ["HATA açılamadı"] }
    var out: [String] = []
    statements.withCString { start in
        var rest: UnsafePointer<CChar>? = start
        while let current = rest, current.pointee != 0 {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, current, -1, &statement, &rest) == SQLITE_OK else {
                out.append("HATA \(String(cString: sqlite3_errmsg(db)))")
                return
            }
            guard let statement else { continue }
            while sqlite3_step(statement) == SQLITE_ROW {
                out.append((0..<sqlite3_column_count(statement)).map { column in
                    sqlite3_column_text(statement, column).map { String(cString: $0) } ?? "NULL"
                }.joined(separator: "|"))
            }
            sqlite3_finalize(statement)
        }
    }
    return out
}

/// Yapıştırmanın dış dünyası: hiçbir olay gönderilmez, izin sorulmaz, uygulama etkinleştirilmez.
@MainActor
final class Desk {
    static let own: pid_t = 1
    var trusted = true
    var front: pid_t = 100
    var selfActive = false
    var panelKey = false
    var sends = 0
    var prompts = 0
    var settingsOpened = 0
    var closes = 0
    var failures = 0
    var activated: [pid_t] = []
    var onSend: () -> Void = {}
    var onClose: () -> Void = {}

    func paster(_ world: World) -> Paster {
        let paster = Paster(store: world.store, watcher: world.watcher, prefs: world.prefs) { [unowned self] in
            sends += 1
            onSend()
        }
        paster.ownPID = Desk.own
        paster.isTrusted = { [unowned self] in trusted }
        paster.promptForTrust = { [unowned self] in prompts += 1 }
        paster.openAccessibilitySettings = { [unowned self] in settingsOpened += 1 }
        paster.frontmostPID = { [unowned self] in front }
        paster.isSelfActive = { [unowned self] in selfActive }
        paster.activateApp = { [unowned self] pid in
            activated.append(pid)
            front = pid
            selfActive = false
        }
        paster.isPanelKey = { [unowned self] in panelKey }
        paster.closePanel = { [unowned self] in
            closes += 1
            panelKey = false
            onClose()
        }
        paster.onFailure = { [unowned self] in failures += 1 }
        return paster
    }
}

/// Gerçek `HistoryPanel`, ekranın çok dışında; tuşlar süreç içinden gönderilir.
@MainActor
final class PanelRig {
    let world: World
    let panel: HistoryPanel
    var activations: [(id: Int64, plain: Bool, paste: Bool)] = []
    var edits: [String] = []
    var opened: [URL] = []

    init(_ existing: World? = nil) {
        let world = existing ?? World()
        self.world = world
        panel = HistoryPanel(store: world.store, prefs: world.prefs, shortcuts: world.shortcuts)
        panel.screenProvider = {
            PanelScreen(mouse: NSPoint(x: -19500, y: -19300),
                        visibleFrame: NSRect(x: -20000, y: -20000, width: 1200, height: 900))
        }
        panel.present = { $0.orderFrontRegardless() }
        panel.openURL = { [unowned self] in opened.append($0) }
        panel.editCommand = { [unowned self] _, selector in edits.append(NSStringFromSelector(selector)) }
        panel.onActivate = { [unowned self] row, plain, paste in activations.append((row.id, plain, paste)) }
        Kit.teardown.append { [self] in panel.closeImmediately() }
    }

    func open() {
        panel.show()
        settle()
    }

    func settle() {
        panel.effect.layoutSubtreeIfNeeded()
        waitUntil(5) { panel.loader.pending == 0 }
        pump(0.05)
    }

    func key(_ code: Int, _ chars: String, _ flags: NSEvent.ModifierFlags = [], repeated: Bool = false) {
        panel.window.sendEvent(keyDown(code, chars, flags, window: panel.window.windowNumber, repeated: repeated))
    }

    func type(_ character: String, _ code: Int) { key(code, character) }
    func down(_ f: NSEvent.ModifierFlags = []) { key(kVK_DownArrow, "\u{F701}", f) }
    func up(_ f: NSEvent.ModifierFlags = []) { key(kVK_UpArrow, "\u{F700}", f) }
    func left(_ f: NSEvent.ModifierFlags = []) { key(kVK_LeftArrow, "\u{F702}", f) }
    func right(_ f: NSEvent.ModifierFlags = []) { key(kVK_RightArrow, "\u{F703}", f) }
    func tab(_ f: NSEvent.ModifierFlags = []) { key(kVK_Tab, f.contains(.shift) ? "\u{19}" : "\t", f) }
    func esc() { key(kVK_Escape, "\u{1b}") }
    func enter(_ f: NSEvent.ModifierFlags = []) { key(kVK_Return, "\r", f) }
    func delete(repeated: Bool = false) { key(kVK_Delete, "\u{7f}", .command, repeated: repeated) }
    func command(_ character: String, _ code: Int, _ extra: NSEvent.ModifierFlags = []) {
        key(code, character, extra.union(.command))
    }

    /// Arama alanına yazılmış gibi: metni koyar ve aramayı hemen uygular.
    func search(_ query: String) {
        panel.search.stringValue = query
        panel.focusSearch()
        panel.flushSearch()
    }

    var selectedID: Int64? { panel.selectedRow?.id }

    /// Seçili satır ya da hücre kaydırma görünümünde tümüyle görünüyor mu?
    var selectionIsVisible: Bool {
        let index = panel.selectedIndex
        guard index >= 0 else { return false }
        if panel.isGrid {
            guard let frame = panel.grid.layoutAttributesForItem(at: IndexPath(item: index, section: 0))?.frame
            else { return false }
            return panel.gridScroll.documentVisibleRect.insetBy(dx: -1, dy: -1).contains(frame)
        }
        let row = panel.table.rect(ofRow: index)
        return panel.listScroll.documentVisibleRect.insetBy(dx: -1, dy: -1).contains(row)
    }

    var gridSelectionIsSingle: Bool {
        panel.grid.selectionIndexPaths.count == 1
            && panel.grid.visibleItems().compactMap { $0 as? ImageCell }.filter { $0.tile.selected }.count <= 1
    }

    /// CLIPANDA_TEST_SHOTS verildiyse panelin görüntüsünü PNG olarak yazar (gözle denetim için).
    func shot(_ name: String) {
        guard ProcessInfo.processInfo.environment["CLIPANDA_TEST_SHOTS"] != nil else { return }
        settle()
        saveShot(panel.effect, name)
    }
}
