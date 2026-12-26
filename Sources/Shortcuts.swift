import AppKit
import Carbon

/// Klavye kombinasyonu. `modifiers` yalnızca NSEvent değiştiricilerinin maskesidir;
/// Carbon tarafına geçiş `carbonModifiers` ile yapılır.
struct KeyCombo: Codable, Equatable, Hashable {
    var keyCode: UInt16
    var modifiers: UInt

    static let allowedMask = NSEvent.ModifierFlags.command.rawValue
        | NSEvent.ModifierFlags.control.rawValue
        | NSEvent.ModifierFlags.option.rawValue
        | NSEvent.ModifierFlags.shift.rawValue
    static let none = KeyCombo(keyCode: 0xFFFF, modifiers: 0)

    init(keyCode: UInt16, modifiers: UInt = 0) {
        self.keyCode = keyCode
        self.modifiers = modifiers & Self.allowedMask
    }

    init(_ keyCode: Int, _ flags: NSEvent.ModifierFlags = []) {
        self.init(keyCode: UInt16(truncatingIfNeeded: keyCode), modifiers: flags.rawValue)
    }

    /// Yalnızca ⌘/⌃/⌥/⇧ bitleri; Caps Lock, fn ve sayısal tuş bitleri yok sayılır.
    static func normalized(_ flags: NSEvent.ModifierFlags) -> NSEvent.ModifierFlags {
        NSEvent.ModifierFlags(rawValue: flags.rawValue & allowedMask)
    }

    func matches(_ event: NSEvent) -> Bool {
        !isEmpty && event.keyCode == keyCode && Self.normalized(event.modifierFlags) == flags
    }

    /// Rakam tuşu (üst sıra ya da sayısal tuş takımı) 1…9; klavye düzeninden bağımsız.
    static func digit(for keyCode: UInt16) -> Int? {
        let top = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
                   kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
        let pad = [kVK_ANSI_Keypad1, kVK_ANSI_Keypad2, kVK_ANSI_Keypad3, kVK_ANSI_Keypad4, kVK_ANSI_Keypad5,
                   kVK_ANSI_Keypad6, kVK_ANSI_Keypad7, kVK_ANSI_Keypad8, kVK_ANSI_Keypad9]
        if let i = top.firstIndex(of: Int(keyCode)) { return i + 1 }
        if let i = pad.firstIndex(of: Int(keyCode)) { return i + 1 }
        return nil
    }

    var flags: NSEvent.ModifierFlags {
        Self.normalized(NSEvent.ModifierFlags(rawValue: modifiers))
    }

    var isEmpty: Bool { keyCode == Self.none.keyCode }

    /// Global kısayollar için en az bir değiştirici zorunluluğu.
    var hasRequiredModifier: Bool {
        !flags.intersection([.command, .control, .option]).isEmpty
    }

    var carbonModifiers: UInt32 {
        var m: UInt32 = 0
        if flags.contains(.command) { m |= UInt32(cmdKey) }
        if flags.contains(.control) { m |= UInt32(controlKey) }
        if flags.contains(.option) { m |= UInt32(optionKey) }
        if flags.contains(.shift) { m |= UInt32(shiftKey) }
        return m
    }

    var display: String {
        guard !isEmpty else { return "—" }
        var parts: [String] = []
        if flags.contains(.control) { parts.append("⌃") }
        if flags.contains(.option) { parts.append("⌥") }
        if flags.contains(.shift) { parts.append("⇧") }
        if flags.contains(.command) { parts.append("⌘") }
        parts.append(Self.name(for: keyCode))
        return parts.joined()
    }

    /// Tuş kodu → mevcut klavye düzenine göre görünen karakter / özel sembol.
    static func name(for keyCode: UInt16) -> String {
        switch Int(keyCode) {
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_Delete: return "⌫"
        case kVK_ForwardDelete: return "⌦"
        case kVK_Escape: return "⎋"
        case kVK_Space: return "␣"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_DownArrow: return "↓"
        case kVK_UpArrow: return "↑"
        case kVK_Home: return "↖"
        case kVK_End: return "↘"
        case kVK_PageUp: return "⇞"
        case kVK_PageDown: return "⇟"
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        case kVK_F9: return "F9"
        case kVK_F10: return "F10"
        case kVK_F11: return "F11"
        case kVK_F12: return "F12"
        default: break
        }
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "?" }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        return data.withUnsafeBytes { raw -> String in
            guard let layout = raw.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return "?" }
            var dead: UInt32 = 0
            var chars = [UniChar](repeating: 0, count: 4)
            var length = 0
            let status = UCKeyTranslate(layout, keyCode, UInt16(kUCKeyActionDisplay), 0,
                                        UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit),
                                        &dead, 4, &length, &chars)
            guard status == noErr, length > 0 else { return "?" }
            return String(utf16CodeUnits: chars, count: length).uppercased()
        }
    }
}

enum ShortcutAction: String, CaseIterable {
    case globalShow
    case plainPaste
    case copyOnly
    case pin
    case edit
    case delete
    case openLink
    case switchTab

    var isGlobal: Bool { self == .globalShow }

    var label: String {
        switch self {
        case .globalShow: return L("Geçmişi göster", "Show history")
        case .plainPaste: return L("Düz metin yapıştır", "Paste as plain text")
        case .copyOnly: return L("Sadece kopyala", "Copy only")
        case .pin: return L("Sabitle", "Pin")
        case .edit: return L("Düzenle", "Edit")
        case .delete: return L("Sil", "Delete")
        case .openLink: return L("Tarayıcıda aç", "Open in browser")
        case .switchTab: return L("Sekme değiştir", "Switch tabs")
        }
    }

    /// Varsayılanlar mevcut klavye düzenine göre (Türkçe F vb.) çözülür.
    @MainActor var defaultCombo: KeyCombo {
        switch self {
        case .globalShow: return KeyCombo(Keyboard.keyCode(for: "c", fallback: kVK_ANSI_C), [.command, .shift])
        case .plainPaste: return KeyCombo(kVK_Return, [.shift])
        case .copyOnly: return KeyCombo(Keyboard.keyCode(for: "c", fallback: kVK_ANSI_C), [.command])
        case .pin: return KeyCombo(Keyboard.keyCode(for: "p", fallback: kVK_ANSI_P), [.command])
        case .edit: return KeyCombo(Keyboard.keyCode(for: "e", fallback: kVK_ANSI_E), [.command])
        case .delete: return KeyCombo(kVK_Delete, [.command])
        case .openLink: return KeyCombo(Keyboard.keyCode(for: "o", fallback: kVK_ANSI_O), [.command])
        case .switchTab: return KeyCombo(kVK_Tab)
        }
    }
}

/// Her çağrıda geçerli dilde üretilen ileti: dil değişince ekranda duran neden de değişir.
typealias Reason = () -> String

/// Tüm kısayolların tek kaynağı. Değişiklikler `didChange` ile duyurulur.
@MainActor
final class Shortcuts {
    static let shared = Shortcuts(defaults: Env.defaults)
    static let didChange = Notification.Name("ClipandaShortcutsDidChange")

    private let defaults: UserDefaults
    private(set) var combos: [ShortcutAction: KeyCombo] = [:]
    private var globalError: () -> String? = { nil }
    var globalRegistrationError: String? { globalError() }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        for action in ShortcutAction.allCases {
            combos[action] = loaded(action) ?? action.defaultCombo
        }
        migrateLegacyPreset()
        dropInvalid()
    }

    func combo(_ action: ShortcutAction) -> KeyCombo { combos[action] ?? action.defaultCombo }

    func matches(_ event: NSEvent, _ action: ShortcutAction) -> Bool { combo(action).matches(event) }

    /// Kombinasyon bu eyleme verilemiyorsa nedeni, veriliyorsa nil. Boş kombinasyon (kapalı) serbest.
    func validate(_ combo: KeyCombo, for action: ShortcutAction) -> String? {
        refusal(combo, for: action)?()
    }

    func refusal(_ combo: KeyCombo, for action: ShortcutAction) -> Reason? {
        guard !combo.isEmpty else { return nil }
        if action.isGlobal {
            if !combo.hasRequiredModifier {
                return { L("Global kısayol en az ⌘, ⌃ veya ⌥ içermeli.", "A global shortcut must include ⌘, ⌃ or ⌥.") }
            }
            // ⌘C, ⌘V gibi temel komutları sistem genelinde yutmasın.
            if combo.flags == .command, isEditingCommand(combo.keyCode, also: "c") {
                return { L("\(combo.display) sistem için ayrılmış; başka bir kombinasyon seçin.",
                           "\(combo.display) is reserved by the system. Choose another combination.") }
            }
        } else if let reserved = reservedReason(combo) {
            return reserved
        } else if !combo.hasRequiredModifier, !isNonTyping(combo) {
            return { L("Kısayol ⌘, ⌃ veya ⌥ içermeli (ya da ⇥, F tuşları, ⇧↩, ⌦ olmalı).",
                       "A shortcut must include ⌘, ⌃ or ⌥, or be ⇥, an F key, ⇧↩ or ⌦.") }
        }
        if let other = ShortcutAction.allCases.first(where: { $0 != action && combos[$0] == combo }) {
            return { L("Bu kısayol \"\(other.label)\" için zaten kullanılıyor.",
                       "This shortcut is already used by “\(other.label)”.") }
        }
        return nil
    }

    /// Geçersiz/çakışan kombinasyonlarda hata döner, hiçbir şey kaydedilmez.
    @discardableResult
    func set(_ combo: KeyCombo, for action: ShortcutAction) -> String? {
        if let message = validate(combo, for: action) { return message }
        store(combo, for: action)
        notify()
        return nil
    }

    @discardableResult
    func reset(_ action: ShortcutAction) -> String? {
        set(action.defaultCombo, for: action)
    }

    /// Başarısız global kayıttan sonra eski değeri sessizce geri yazar.
    func restore(_ combo: KeyCombo, for action: ShortcutAction) {
        store(combo, for: action)
    }

    func setGlobalError(_ message: @autoclosure @escaping () -> String?) {
        guard globalError() != message() else { return }
        globalError = message
        notify()
    }

    // MARK: - Rules

    private func reservedReason(_ combo: KeyCombo) -> Reason? {
        let code = Int(combo.keyCode)
        let flags = combo.flags
        let navigation = [kVK_Escape, kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow,
                          kVK_PageUp, kVK_PageDown, kVK_Home, kVK_End]
        let plainReturn = (code == kVK_Return || code == kVK_ANSI_KeypadEnter) && flags.isEmpty
        let digit = KeyCombo.digit(for: combo.keyCode)
        let quickPaste = digit != nil && (flags == .command || flags == [.command, .shift])
        let tabSelect = (digit ?? 9) <= 3 && flags == .control
        let system = flags == .command && isEditingCommand(combo.keyCode, also: nil)
        guard navigation.contains(code) || plainReturn || quickPaste || tabSelect || system else { return nil }
        return { L("\(combo.display) \(Branding.name) için ayrılmış; başka bir kombinasyon seçin.",
                   "\(combo.display) is reserved by \(Branding.name). Choose another combination.") }
    }

    /// ⌘ ile birlikte: V, X, A, Z, virgül, Q, W (mevcut klavye düzenine göre).
    private func isEditingCommand(_ keyCode: UInt16, also extra: String?) -> Bool {
        var keys = [("v", kVK_ANSI_V), ("x", kVK_ANSI_X), ("a", kVK_ANSI_A), ("z", kVK_ANSI_Z),
                    (",", kVK_ANSI_Comma), ("q", kVK_ANSI_Q), ("w", kVK_ANSI_W)]
        if extra == "c" { keys.append(("c", kVK_ANSI_C)) }
        return keys.contains { Keyboard.keyCode(for: $0.0, fallback: $0.1) == Int(keyCode) }
    }

    /// Arama alanına yazı yazmayan tuşlar.
    private func isNonTyping(_ combo: KeyCombo) -> Bool {
        let code = Int(combo.keyCode)
        let functionKeys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                            kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18,
                            kVK_F19, kVK_F20]
        return code == kVK_Tab || code == kVK_ForwardDelete || functionKeys.contains(code)
            || (code == kVK_Return && combo.flags == .shift)
    }

    // MARK: - Persistence

    static func key(_ action: ShortcutAction) -> String { "shortcut.\(action.rawValue)" }

    private func loaded(_ action: ShortcutAction) -> KeyCombo? {
        guard let data = defaults.data(forKey: Self.key(action)),
              let combo = try? JSONDecoder().decode(KeyCombo.self, from: data) else { return nil }
        return KeyCombo(keyCode: combo.keyCode, modifiers: combo.modifiers)
    }

    /// Eski sürümden kalan, artık kabul edilmeyen panel içi kısayol (ör. yalın harf) varsayılana döner.
    /// Kayıtlı veri silinmez.
    private func dropInvalid() {
        for action in ShortcutAction.allCases where !action.isGlobal {
            let saved = combo(action)
            guard !saved.isEmpty, reservedReason(saved) != nil
                    || (!saved.hasRequiredModifier && !isNonTyping(saved)) else { continue }
            let fallback = action.defaultCombo
            combos[action] = combos.values.contains(fallback) ? KeyCombo.none : fallback
        }
    }

    private func store(_ combo: KeyCombo, for action: ShortcutAction) {
        combos[action] = combo
        if let data = try? JSONEncoder().encode(combo) {
            defaults.set(data, forKey: Self.key(action))
        }
    }

    private func notify() {
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    /// Eski `hotkeyIndex` preset'ini yeni modele bir kez taşır.
    private func migrateLegacyPreset() {
        guard let index = defaults.object(forKey: "hotkeyIndex") as? Int else { return }
        let legacy: [(String, Int, NSEvent.ModifierFlags)] = [
            ("c", kVK_ANSI_C, [.command, .shift]),
            ("v", kVK_ANSI_V, [.command, .shift]),
            ("v", kVK_ANSI_V, [.command, .option]),
            ("v", kVK_ANSI_V, [.control, .option]),
            ("v", kVK_ANSI_V, [.command, .control]),
        ]
        let entry = legacy[min(max(index, 0), legacy.count - 1)]
        store(KeyCombo(Keyboard.keyCode(for: entry.0, fallback: entry.1), entry.2), for: .globalShow)
        defaults.removeObject(forKey: "hotkeyIndex")
        notify()
    }
}
