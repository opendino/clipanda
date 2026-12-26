import Foundation

/// Arayüzün gösterildiği dil.
enum Language: String {
    case turkish = "tr"
    case english = "en"

    /// Tarih, sayı ve göreli zaman biçimi. `en_001` İngilizce kısaltmaları noktasız yazar ("3 hr ago").
    var locale: Locale { Locale(identifier: self == .turkish ? "tr_TR" : "en_001") }
}

/// Ayarlar'daki seçim; `system` macOS'un tercih edilen diline uyar.
enum LanguageChoice: String, CaseIterable {
    case system
    case turkish = "tr"
    case english = "en"
}

/// Geçerli arayüz dili. Metinler çağrıldıkları yerde iki dilde birden verilir: `L("Ayarlar", "Settings")`.
enum Localization {
    static let didChange = Notification.Name("ClipandaLanguageDidChange")

    /// macOS'un kendi dil tercihi. Uygulamanın ayar alanına yazılan `AppleLanguages` burayı etkilemez.
    static var systemLanguages: () -> [String] = {
        let global = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)
        return global?["AppleLanguages"] as? [String] ?? []
    }

    static private(set) var current = resolve(Prefs.shared.language, system: systemLanguages())

    /// `system`: ilk tercih edilen dil Türkçe ise Türkçe, değilse İngilizce.
    static func resolve(_ choice: LanguageChoice, system: [String]) -> Language {
        switch choice {
        case .turkish: return .turkish
        case .english: return .english
        case .system:
            let first = system.first?.split(whereSeparator: { $0 == "-" || $0 == "_" }).first?.lowercased()
            return first == Language.turkish.rawValue ? .turkish : .english
        }
    }

    /// Seçimi kaydeder ve açık arayüze hemen uygular.
    static func choose(_ choice: LanguageChoice, prefs: Prefs) {
        prefs.language = choice
        use(resolve(choice, system: systemLanguages()))
    }

    static func use(_ language: Language) {
        guard language != current else { return }
        current = language
        NotificationCenter.default.post(name: didChange, object: nil)
    }
}

/// Geçerli dildeki metin. İki metin de zorunlu olduğu için eksik çeviri olamaz.
func L(_ turkish: String, _ english: String) -> String {
    Localization.current == .turkish ? turkish : english
}

/// İngilizce sayı ve ad: "1 item", "2 items".
func plural(_ count: Int, _ noun: String) -> String {
    "\(count) \(noun)\(count == 1 ? "" : "s")"
}
