import Foundation

// Sources/ içinde kullanıcının göreceği bir Türkçe yazının `L(…)` dışında kalmadığını denetler.

struct SourceLiteral {
    let file: String
    let line: Int
    /// `\(…)` parçaları çıkarılmış içerik.
    let text: String
    /// Yazıyı saran parantezlerin önündeki adlar, dıştan içe.
    let calls: [String]
    /// Yazıdan önceki kod (boşluklar teke indirilmiş).
    let before: String
    /// `L(…)` içindeyse kaçıncı bağımsız değişken.
    let argument: Int?
}

/// Yorumları atlayıp dizgi sabitlerini, iç içe `\(…)` parçalarıyla birlikte toplar.
struct SwiftScanner {
    private let file: String
    private let c: [Character]
    private var i = 0
    private var line = 1
    private var calls: [(name: String, commas: Int)] = []
    private var code = ""
    private var found: [SourceLiteral] = []

    static func literals(in source: String, file: String) -> [SourceLiteral] {
        var scanner = SwiftScanner(file: file, c: Array(source))
        scanner.scan(untilClosing: false)
        return scanner.found
    }

    private init(file: String, c: [Character]) {
        self.file = file
        self.c = c
    }

    private func at(_ offset: Int) -> Character? { i + offset < c.count ? c[i + offset] : nil }

    private mutating func advance(_ n: Int = 1) {
        for _ in 0..<n where i < c.count {
            if c[i] == "\n" || c[i] == "\r\n" { line += 1 }
            i += 1
        }
    }

    private mutating func remember(_ character: Character) {
        if character.isWhitespace {
            if code.last != " " { code.append(" ") }
        } else {
            code.append(character)
        }
        if code.count > 200 { code.removeFirst(code.count - 120) }
    }

    /// `untilClosing`: bir `\(` içindeyken eşleşen `)` görülünce döner.
    private mutating func scan(untilClosing: Bool) {
        var depth = 0
        while let ch = at(0) {
            if ch == "/", at(1) == "/" {
                while let x = at(0), x != "\n" { advance() }
            } else if ch == "/", at(1) == "*" {
                while at(0) != nil, !(at(0) == "*" && at(1) == "/") { advance() }
                advance(2)
            } else if ch == "\"" {
                string()
            } else if ch == "(" {
                var name = ""
                for x in code.reversed() {
                    if x.isLetter || x.isNumber || x == "_" { name.insert(x, at: name.startIndex) } else { break }
                }
                calls.append((name, 0))
                depth += 1
                remember(ch)
                advance()
            } else if ch == ")" {
                if untilClosing, depth == 0 { advance(); return }
                depth -= 1
                if !calls.isEmpty { calls.removeLast() }
                remember(ch)
                advance()
            } else {
                if ch == ",", !calls.isEmpty { calls[calls.count - 1].commas += 1 }
                remember(ch)
                advance()
            }
        }
    }

    private mutating func string() {
        let multiline = at(1) == "\"" && at(2) == "\""
        let start = line
        let outer = calls
        let before = code
        advance(multiline ? 3 : 1)
        var text = ""
        while let ch = at(0) {
            if ch == "\\" {
                if at(1) == "(" {
                    advance(2)
                    calls.append(("", 0))
                    code = "("
                    scan(untilClosing: true)
                    calls = outer
                } else {
                    text.append(at(1) == "n" ? " " : (at(1) ?? " "))
                    advance(2)
                }
            } else if multiline ? (ch == "\"" && at(1) == "\"" && at(2) == "\"") : ch == "\"" {
                advance(multiline ? 3 : 1)
                break
            } else {
                text.append(ch)
                advance()
            }
        }
        let translation = outer.last(where: { $0.name == "L" })
        found.append(SourceLiteral(file: file, line: start, text: text, calls: outer.map(\.name), before: before,
                                   argument: translation?.commas))
        code = before + "\"\""
    }
}

enum SourceText {
    static let turkishLetters = CharacterSet(charactersIn: "çğıöşüÇĞİÖŞÜ")

    /// Bilerek çevrilmeyen sabitler: dil adları, veritabanı ve dosya adları, saklanan yazılar.
    static let allowed: Set<String> = [
        "Türkçe", "English", "Dil / Language",
        "(boşluk)",               // veritabanındaki başlık; gösterilirken çevrilir
        "görsel resim image ",    // görsel kayıtlarının arama sözcükleri
        "history-yedek-v2.sqlite", "pano-tasima", ".Clipanda-tasima-",
        "history-bozuk-", "history-eski-", "blobs-bozuk-", "blobs-eski-",
        "bozuk", "eski", "eski.app", "-onceki-", "clipanda-bellek-", ".yarim",
        "Pano", "com.local.pano",                    // eski uygulamanın klasörü ve kimliği
        "tr", "en", "en_001", "en_US_POSIX", "ı",    // yerel kodları ve arama harfi
        "clipanda.image",
    ]

    /// Türkçe harf taşımayan sık arayüz sözcükleri.
    private static let asciiTurkish: Set<String> = [
        "tamam", "sil", "genel", "metin", "linkler", "sekme", "kapat", "temizle", "kopyala", "sabitle",
        "kaydet", "geri", "al", "yinele", "kes", "izin", "ver", "dosya", "yolu", "hata", "yeni", "eski", "pano",
        "kod", "sistem", "kaydetme", "duraklat", "ayarlar", "komut", "ve", "bir", "ile", "panel", "yok",
    ]

    /// Ekrana yazı veren çağrılar ve atamalar.
    private static let screenSites = [
        "title:", "Title:", "withTitles:", "toolTip =", "stringValue =", "messageText =", "informativeText =",
        "labelWithString:", "wrappingLabelWithString:", "setAccessibilityLabel(", "accessibilityDescription:",
        "label:", "text:", "detailText:", "string:", ".title =", " label(", "smallLabel(", " button(",
        "settingRow(", "section(", " show(", " confirm(", "setAccessibilityValue(",
    ]

    /// Ekrana yazılsa da dile bağlı olmayan sabitler.
    private static let neutral: Set<String> = [
        "Esc", "MB", "c", "row", "imageCell", "settings.tabs", "settings.toolbar", "clipanda.thumbnails",
    ]

    static func words(_ text: String) -> [String] {
        text.split(whereSeparator: { !$0.isLetter }).map { $0.lowercased() }.filter { $0.count > 1 }
    }

    /// `L(…)` dışında kalmış, Türkçe görünen ya da doğrudan ekrana giden yazılar.
    static func violations(_ literals: [SourceLiteral]) -> [String] {
        // Çevirilerde yalnız Türkçe tarafta geçen her sözcük de Türkçe sayılır.
        let turkish = Set(literals.filter { $0.argument == 0 }.flatMap { words($0.text) })
        let english = Set(literals.filter { $0.argument == 1 }.flatMap { words($0.text) })
        let known = asciiTurkish.union(turkish.subtracting(english))
        return literals.compactMap { literal in
            let text = literal.text
            guard !literal.calls.contains("L"), !literal.calls.contains("NSLog"),
                  !literal.calls.contains("fatalError"), !allowed.contains(text),
                  text.contains(where: \.isLetter) else { return nil }
            let accented = text.unicodeScalars.contains { turkishLetters.contains($0) }
            let word = words(text).first { known.contains($0) && !["com", "clipanda", "history"].contains($0) }
            let shown = screenSites.contains { literal.before.trimmingCharacters(in: .whitespaces).hasSuffix($0) }
                && !neutral.contains(text)
            // SQL ve dosya adları sözcük listesine takılmasın.
            let code = text.hasPrefix("SELECT") || text.hasPrefix("UPDATE") || text.hasPrefix("DELETE")
                || text.hasPrefix("INSERT") || text.hasPrefix(" AND") || text.hasPrefix(" ORDER")
            guard accented || shown || (word != nil && !code) else { return nil }
            return "\(literal.file):\(literal.line)  \"\(text)\""
        }
    }
}
