import AppKit

/// Ortam değişkenleri: yalıtılmış geliştirme/test çalıştırmaları için.
enum Env {
    private static func value(_ name: String) -> String? {
        guard let v = ProcessInfo.processInfo.environment[name], !v.isEmpty else { return nil }
        return v
    }

    /// CLIPANDA_DATA_DIR verildiyse o klasör.
    static var dataDirectoryOverride: URL? {
        value("CLIPANDA_DATA_DIR").map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    static var dataDirectory: URL {
        dataDirectoryOverride
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Clipanda", isDirectory: true)
    }

    /// CLIPANDA_DEFAULTS_SUITE verildiyse ayrı bir ayar alanı.
    static let defaults: UserDefaults = value("CLIPANDA_DEFAULTS_SUITE").flatMap { UserDefaults(suiteName: $0) }
        ?? .standard

    /// `defaults` nesnesinin kalıcı ayar alanının adı.
    static var defaultsDomain: String {
        value("CLIPANDA_DEFAULTS_SUITE") ?? Bundle.main.bundleIdentifier ?? "io.github.opendino.clipanda"
    }

    /// CLIPANDA_PASTEBOARD verildiyse adlandırılmış pano.
    static var pasteboard: NSPasteboard {
        value("CLIPANDA_PASTEBOARD").map { NSPasteboard(name: NSPasteboard.Name($0)) } ?? .general
    }
}

/// "Geçmişi Temizle" sabitlenen öğelere ne yapsın.
enum PinnedOnClear: String, CaseIterable {
    case ask
    case keep
    case delete
}

/// UserDefaults erişiminin tek kapısı. Açıkça kaydedilmiş değer her zaman kazanır.
final class Prefs {
    static let shared = Prefs()
    static let defaultHistorySize = 500

    let defaults: UserDefaults

    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults ?? Env.defaults
        self.defaults.register(defaults: [
            "autoPaste": true,
            "historySize": Prefs.defaultHistorySize,
            "paused": false,
            "panelPosition": 0,
        ])
    }

    var autoPaste: Bool {
        get { defaults.bool(forKey: "autoPaste") }
        set { defaults.set(newValue, forKey: "autoPaste") }
    }

    var historySize: Int {
        get {
            // Bozuk (0/negatif) bir değer tüm geçmişi sildirmesin.
            let v = defaults.integer(forKey: "historySize")
            return v > 0 ? v : Prefs.defaultHistorySize
        }
        set { defaults.set(newValue, forKey: "historySize") }
    }

    /// Arayüz dili. Açık bir seçimde `AppleLanguages` da yazılır; standart AppKit menüleri
    /// sonraki açılışta aynı dile geçer.
    var language: LanguageChoice {
        get { defaults.string(forKey: "language").flatMap(LanguageChoice.init(rawValue:)) ?? .system }
        set {
            defaults.set(newValue.rawValue, forKey: "language")
            if newValue == .system {
                defaults.removeObject(forKey: "AppleLanguages")
            } else {
                defaults.set([newValue.rawValue], forKey: "AppleLanguages")
            }
        }
    }

    var pinnedOnClear: PinnedOnClear {
        get { defaults.string(forKey: "pinnedOnClear").flatMap(PinnedOnClear.init(rawValue:)) ?? .ask }
        set { defaults.set(newValue.rawValue, forKey: "pinnedOnClear") }
    }

    var paused: Bool {
        get { defaults.bool(forKey: "paused") }
        set { defaults.set(newValue, forKey: "paused") }
    }

    /// 0: imleç yanı, 1: ekran ortası.
    var panelPosition: Int {
        get { defaults.integer(forKey: "panelPosition") }
        set { defaults.set(newValue, forKey: "panelPosition") }
    }
}
