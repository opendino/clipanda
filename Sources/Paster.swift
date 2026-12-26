import AppKit
import ApplicationServices

/// Bir öğe seçildiğinde yapılanlar: panoya yaz, paneli kapat, önceki uygulamaya ⌘V gönder.
/// Dış dünyaya dokunan her şey değiştirilebilir; testler sahte `send` verir.
@MainActor
final class Paster {
    private let store: Store
    private let watcher: Watcher
    private let prefs: Prefs
    let pasteboard: NSPasteboard
    private let send: () -> Void

    var isTrusted: () -> Bool = { AXIsProcessTrusted() }
    var promptForTrust: () -> Void = {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }
    var openAccessibilitySettings: () -> Void = {
        let address = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        if let url = URL(string: address) { NSWorkspace.shared.open(url) }
    }
    var ownPID = ProcessInfo.processInfo.processIdentifier
    var frontmostPID: () -> pid_t? = { NSWorkspace.shared.frontmostApplication?.processIdentifier }
    var isSelfActive: () -> Bool = { NSApplication.shared.isActive }
    var activateApp: (pid_t) -> Void = { pid in
        guard let app = NSRunningApplication(processIdentifier: pid) else { return }
        if #available(macOS 14.0, *) {
            NSApplication.shared.yieldActivation(to: app)
            app.activate()
        } else {
            app.activate(options: .activateIgnoringOtherApps)
        }
    }
    var closePanel: () -> Void = {}
    var isPanelKey: () -> Bool = { false }
    /// Panoya yazılamadığında: bip ve kısa uyarı.
    var onFailure: () -> Void = {
        NSSound.beep()
        Paster.showFailureAlert()
    }

    static func showFailureAlert() {
        Alerts.show(L("Yapıştırılamadı", "Couldn’t paste"),
                    L("Öğenin içeriği okunamadı. Pano değiştirilmedi ya da boş bırakıldı.",
                      "The item’s contents couldn’t be read. The clipboard was left unchanged or empty."))
    }

    private var prompted = false
    private var previousPID: pid_t?
    private var generation = 0
    private var tiffProvider: LazyTIFF?
    private var activationObserver: NSObjectProtocol?

    init(store: Store, watcher: Watcher, prefs: Prefs, send: @escaping () -> Void) {
        self.store = store
        self.watcher = watcher
        self.prefs = prefs
        self.pasteboard = watcher.pasteboard
        self.send = send
    }

    // MARK: - Previous app

    /// En son etkin olan yabancı uygulamayı izler (Clipanda öndeyken panel açılırsa gerekir).
    func startTracking() {
        rememberFrontApp()
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.rememberFrontApp() }
        }
    }

    /// Panel ya da menü açılırken çağrılır.
    func rememberFrontApp() {
        if let pid = frontmostPID(), pid != ownPID { previousPID = pid }
    }

    func reactivatePrevious() {
        if let pid = previousPID { activateApp(pid) }
    }

    // MARK: - Accessibility

    var needsAccessibility: Bool { prefs.autoPaste && !isTrusted() }

    /// Sistem sorusunu gösterir (uygulamayı listeye de ekler).
    func promptForAccess() {
        prompted = true
        promptForTrust()
    }

    /// Kullanıcı "İzin ver…" dediğinde: soru ve ilgili Sistem Ayarları sayfası.
    func requestAccessibility() {
        promptForAccess()
        openAccessibilitySettings()
    }

    // MARK: - Activate

    /// `paste` false ise yalnızca panoya kopyalar; panel her durumda kapanır.
    func activate(_ row: ClipRow, plain: Bool, paste: Bool) {
        generation += 1
        let written = write(row, plain: plain)
        watcher.skipCurrent()
        if written { store.touch(row.id) }
        closePanel()
        guard written else {
            onFailure()
            if isSelfActive() { reactivatePrevious() }
            return
        }
        if isSelfActive() { reactivatePrevious() }
        guard paste, prefs.autoPaste else { return }
        guard isTrusted() else {
            if !prompted { promptForAccess() }
            return
        }
        waitAndSend(generation, deadline: ProcessInfo.processInfo.systemUptime + 0.6)
    }

    /// Panel odağı bırakıp Clipanda öndeki uygulama olmaktan çıkana kadar bekler; olmazsa göndermez.
    private func waitAndSend(_ current: Int, deadline: TimeInterval) {
        guard current == generation else { return }
        if targetIsReady {
            after(0.05) { [weak self] in
                guard let self, current == self.generation, self.targetIsReady else { return }
                self.send()
            }
        } else if ProcessInfo.processInfo.systemUptime < deadline {
            after(0.02) { [weak self] in self?.waitAndSend(current, deadline: deadline) }
        }
    }

    private var targetIsReady: Bool {
        guard !isPanelKey(), let front = frontmostPID() else { return false }
        return front != ownPID
    }

    private func after(_ seconds: Double, _ work: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            MainActor.assumeIsolated { work() }
        }
    }

    // MARK: - Pasteboard

    /// Önce içerik okunur, sonra pano değiştirilir: okunamayan öğe eski içeriği yapıştırtmaz.
    func write(_ row: ClipRow, plain: Bool) -> Bool {
        guard store.row(row.id) != nil else { return false }
        let pb = pasteboard
        switch row.kind {
        case .text:
            guard let t = store.text(row.id) else { return false }
            let rtf = plain ? nil : store.rtf(row.id)
            let html = plain ? nil : store.html(row.id)
            var types: [NSPasteboard.PasteboardType] = []
            if rtf != nil { types.append(.rtf) }
            if html != nil { types.append(.html) }
            types.append(.string)
            pb.declareTypes(types, owner: nil)
            if let rtf { pb.setData(rtf, forType: .rtf) }
            if let html { pb.setData(html, forType: .html) }
            return pb.setString(t, forType: .string)
        case .files:
            let urls = (store.text(row.id) ?? "").split(separator: "\n").map { URL(fileURLWithPath: String($0)) }
            guard !urls.isEmpty else { return false }
            pb.clearContents()
            return pb.writeObjects(urls.map { $0 as NSURL })
        case .image:
            guard let png = try? Data(contentsOf: store.blob(row.id, "png")), !png.isEmpty else { return false }
            // PNG hemen, TIFF yalnızca isteyen olursa üretilir.
            let provider = LazyTIFF(png: png)
            let item = NSPasteboardItem()
            item.setData(png, forType: .png)
            item.setDataProvider(provider, forTypes: [.tiff])
            tiffProvider = provider
            pb.clearContents()
            return pb.writeObjects([item])
        case .link:
            guard let t = store.text(row.id), !t.isEmpty else { return false }
            let full = t.lowercased().hasPrefix("www.") ? "https://" + t : t
            pb.declareTypes([.string, .URL], owner: nil)
            pb.setString(full, forType: .URL)
            return pb.setString(t, forType: .string)
        }
    }
}

private final class LazyTIFF: NSObject, NSPasteboardItemDataProvider {
    private let png: Data

    init(png: Data) { self.png = png }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem,
                    provideDataForType type: NSPasteboard.PasteboardType) {
        guard type == .tiff, let tiff = NSBitmapImageRep(data: png)?.tiffRepresentation else { return }
        item.setData(tiff, forType: .tiff)
    }
}
