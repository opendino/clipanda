import AppKit
import Carbon

private final class FakeHotKey: HotKeyRegistration {
    func unregister() {}
}

@MainActor
func shortcutTests() {
    suite("Kısayol")

    test("Clipanda'ya ayrılmış tuşlar Türkçe bir nedenle reddedilir") {
        let w = World()
        var reserved: [KeyCombo] = [
            KeyCombo(kVK_Return), KeyCombo(kVK_Escape), KeyCombo(kVK_LeftArrow, [.command]),
            KeyCombo(kVK_UpArrow), KeyCombo(kVK_PageUp), KeyCombo(kVK_PageDown, [.shift]),
            KeyCombo(kVK_Home), KeyCombo(kVK_End, [.command]),
            KeyCombo(kVK_ANSI_1, [.command]), KeyCombo(kVK_ANSI_9, [.command]), KeyCombo(kVK_ANSI_3, [.control]),
        ]
        for (letter, code) in [("v", kVK_ANSI_V), ("x", kVK_ANSI_X), ("a", kVK_ANSI_A), ("z", kVK_ANSI_Z),
                               (",", kVK_ANSI_Comma), ("q", kVK_ANSI_Q), ("w", kVK_ANSI_W)] {
            reserved.append(KeyCombo(Keyboard.keyCode(for: letter, fallback: code), [.command]))
        }
        for combo in reserved {
            let message = w.shortcuts.set(combo, for: .pin)
            expect(message?.contains("ayrılmış") == true, "\(combo.display) reddedilmeli: \(message ?? "kabul edildi")")
        }
        expectEqual(w.shortcuts.combo(.pin), ShortcutAction.pin.defaultCombo, "kayıt değişmemeli")
    }

    test("yazı tuşu tek başına reddedilir; ⌘/⌃/⌥ ya da yazmayan tuş kabul edilir") {
        let w = World()
        for combo in [KeyCombo(kVK_ANSI_J), KeyCombo(kVK_ANSI_J, [.shift]), KeyCombo(kVK_Space), KeyCombo(kVK_Delete)] {
            expect(w.shortcuts.set(combo, for: .pin) != nil, "\(combo.display) aramayı bozar, reddedilmeli")
        }
        for combo in [KeyCombo(kVK_F5), KeyCombo(kVK_ForwardDelete), KeyCombo(kVK_Return, [.command]),
                      KeyCombo(kVK_ANSI_J, [.control]), KeyCombo(kVK_ANSI_J, [.option])] {
            expect(w.shortcuts.set(combo, for: .pin) == nil, "\(combo.display) kabul edilmeli")
        }
        for action in ShortcutAction.allCases {
            expect(World().shortcuts.validate(action.defaultCombo, for: action) == nil, "varsayılan geçerli: \(action)")
        }
    }

    test("aynı kombinasyon iki eyleme verilemez; 'Varsayılan' da çakışmayı denetler") {
        let w = World()
        let edit = w.shortcuts.combo(.edit)
        expect(w.shortcuts.set(edit, for: .pin)?.contains("zaten kullanılıyor") == true, "çakışma")
        expect(w.shortcuts.set(KeyCombo(kVK_F6), for: .pin) == nil, "pin başka tuşa")
        expect(w.shortcuts.set(ShortcutAction.pin.defaultCombo, for: .edit) == nil, "⌘P artık boşta")
        expect(w.shortcuts.reset(.pin) != nil, "varsayılana dönüş çakışmalı")
        expectEqual(w.shortcuts.combo(.pin), KeyCombo(kVK_F6), "değişmemeli")
    }

    test("Caps Lock, fn ve sayısal tuş bitleri eşleşmeyi bozmaz") {
        let w = World()
        let code = Int(w.shortcuts.combo(.pin).keyCode)
        let event = keyDown(code, "P", [.command, .capsLock, .function, .numericPad])
        expect(w.shortcuts.matches(event, .pin), "eşleşmeli")
        expect(!w.shortcuts.matches(keyDown(code, "p", [.command, .option]), .pin), "⌥ eklenince eşleşmemeli")
        expectEqual(KeyCombo(kVK_ANSI_J, [.command, .capsLock]), KeyCombo(kVK_ANSI_J, [.command]), "kayıtta da atılır")
    }

    test("açılışta kaydedilemeyen global kısayol korunur, hata gösterilir, sonra yeniden denenir") {
        let w = World()
        let saved = KeyCombo(kVK_ANSI_J, [.control, .option])
        _ = w.shortcuts.set(saved, for: .globalShow)
        var works = false
        let global = GlobalShortcut(shortcuts: w.shortcuts) { _ in works ? FakeHotKey() : nil }
        global.apply()
        expect(global.isBroken, "bozuk")
        expectEqual(w.shortcuts.combo(.globalShow), saved, "seçim korunur")
        expectEqual(w.shortcuts.globalRegistrationError, GlobalShortcut.failureMessage, "hata metni")
        expectEqual(Shortcuts(defaults: w.defaults).combo(.globalShow), saved, "kalıcı kayıtta da korunur")
        works = true
        global.retry()
        expect(!global.isBroken && w.shortcuts.globalRegistrationError == nil, "yeniden deneme düzeltir")
    }

    test("çalışan kısayol varken başarısız değişiklik eskisine döner") {
        let w = World()
        let good = w.shortcuts.combo(.globalShow)
        let global = GlobalShortcut(shortcuts: w.shortcuts) { $0 == good ? FakeHotKey() : nil }
        global.apply()
        _ = w.shortcuts.set(KeyCombo(kVK_ANSI_J, [.control]), for: .globalShow)
        global.apply()
        expectEqual(w.shortcuts.combo(.globalShow), good, "eskiye dönmeli")
        expect(!global.isBroken && w.shortcuts.globalRegistrationError != nil, "çalışıyor ve hata görünür")
    }

    test("global kısayol ⌫ ile kapatılabilir; kapalı olan bozuk sayılmaz") {
        let w = World()
        var registrations = 0
        let global = GlobalShortcut(shortcuts: w.shortcuts) { _ in
            registrations += 1
            return FakeHotKey()
        }
        global.apply()
        expect(w.shortcuts.set(.none, for: .globalShow) == nil, "kapatma serbest")
        global.apply()
        global.retry()
        expect(!global.isBroken && w.shortcuts.globalRegistrationError == nil, "bozuk değil")
        expectEqual(registrations, 1, "kapalıyken kayıt denenmez")
        expect(Shortcuts(defaults: w.defaults).combo(.globalShow).isEmpty, "kalıcı")
    }

    test("global kısayol değiştiricisiz ya da ⌘C/⌘V olamaz") {
        let w = World()
        for combo in [KeyCombo(kVK_ANSI_J), KeyCombo(kVK_ANSI_J, [.shift]),
                      KeyCombo(Keyboard.keyCode(for: "c", fallback: kVK_ANSI_C), [.command]),
                      KeyCombo(Keyboard.keyCode(for: "v", fallback: kVK_ANSI_V), [.command])] {
            expect(w.shortcuts.set(combo, for: .globalShow) != nil, "\(combo.display) reddedilmeli")
        }
    }

    test("eski sürümden kalan yalın harf kısayolu varsayılana döner") {
        let w = World()
        w.defaults.set(try JSONEncoder().encode(KeyCombo(kVK_ANSI_J)), forKey: "shortcut.pin")
        expectEqual(Shortcuts(defaults: w.defaults).combo(.pin), ShortcutAction.pin.defaultCombo, "varsayılan")
    }
}
