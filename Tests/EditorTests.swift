import AppKit
import Carbon

@MainActor
private final class EditorRig {
    let world = World()
    let id: Int64
    var asked = 0
    var answer = UnsavedChoice.cancel
    var done = 0

    init() {
        id = world.text("asıl metin", rtf: bytes("{\\rtf1 asil}"))
    }

    /// Pencere ekranda gösterilmez.
    func editor() -> Editor {
        let editor = Editor(store: world.store, id: id, text: world.store.text(id)!)
        editor.askUnsaved = { [unowned self] in
            asked += 1
            return answer
        }
        editor.onDone = { [unowned self] in done += 1 }
        editor.window.makeFirstResponder(editor.textView)
        return editor
    }

    /// AppKit'teki sıra: önce tuş eşdeğerleri (düğmeler), sonra metin görünümü.
    func press(_ editor: Editor, _ code: Int, _ chars: String, _ flags: NSEvent.ModifierFlags = []) {
        let event = keyDown(code, chars, flags, window: editor.window.windowNumber)
        if !editor.window.performKeyEquivalent(with: event) { editor.textView.keyDown(with: event) }
    }
}

@MainActor
func editorTests() {
    suite("Düzenleyici")

    test("↩ kaydetmez, satır açar") {
        let rig = EditorRig()
        let editor = rig.editor()
        rig.press(editor, kVK_Return, "\r")
        expectEqual(editor.textView.string, "asıl metin\n", "satır sonu eklenmeli")
        expectEqual(rig.done, 0, "pencere kapanmamalı")
        expectEqual(rig.world.store.text(rig.id), "asıl metin", "kaydedilmemeli")
    }

    test("⌘S ve ⌘↩ kaydeder, biçimi düşürür ve kapatır") {
        let rig = EditorRig()
        var editor = rig.editor()
        editor.textView.string = "komut-s ile"
        rig.press(editor, kVK_ANSI_S, "S", [.command, .capsLock])
        expectEqual(rig.world.store.text(rig.id), "komut-s ile", "⌘S")
        expectEqual(rig.world.store.row(rig.id)?.hasRTF, false, "RTF silinir")
        expectEqual(rig.done, 1, "kapandı")
        editor = rig.editor()
        editor.textView.string = "komut-enter ile"
        rig.press(editor, kVK_Return, "\r", .command)
        expectEqual(rig.world.store.text(rig.id), "komut-enter ile", "⌘↩")
        expectEqual(rig.done, 2, "kapandı")
        expectEqual(rig.asked, 0, "kaydederken soru yok")
    }

    test("değişiklik yoksa sormadan kapanır (Caps Lock açıkken Esc) ve zengin biçim korunur") {
        let rig = EditorRig()
        let editor = rig.editor()
        rig.press(editor, kVK_Escape, "\u{1b}", .capsLock)
        expectEqual(rig.asked, 0, "soru yok")
        expectEqual(rig.done, 1, "kapandı")
        expectEqual(rig.world.store.row(rig.id)?.hasRTF, true, "biçim korunur")
    }

    test("kaydedilmemiş değişiklikte sorar: Vazgeç tutar, Kaydetme atar, Kaydet yazar") {
        let rig = EditorRig()
        var editor = rig.editor()
        editor.textView.string = "değişti"
        rig.press(editor, kVK_Escape, "\u{1b}")
        expectEqual(rig.asked, 1, "Esc sormalı")
        expect(!editor.requestClose(), "Vazgeç: kapanmaz (yeni öğe açma ve çıkış bu yolu kullanır)")
        expect(!editor.windowShouldClose(editor.window), "kırmızı düğme / ⌘W: kapanmaz")
        editor.window.performClose(nil)
        expectEqual(rig.done, 0, "açık kalmalı")
        expectEqual(rig.asked, 4, "her kapatma yolu sorar")
        rig.answer = .discard
        expect(editor.requestClose(), "Kaydetme: kapanır")
        expectEqual(rig.world.store.text(rig.id), "asıl metin", "değişiklik atılır")
        expectEqual(rig.done, 1, "kapandı")
        editor = rig.editor()
        editor.textView.string = "kaydedilecek"
        rig.answer = .save
        expect(editor.requestClose(), "Kaydet: kapanır")
        expectEqual(rig.world.store.text(rig.id), "kaydedilecek", "yazıldı")
        expectEqual(rig.done, 2, "kapandı")
    }

    test("yazılanı kendiliğinden değiştiren özellikler kapalı") {
        let rig = EditorRig()
        let view = rig.editor().textView
        expect(!view.isAutomaticQuoteSubstitutionEnabled, "akıllı tırnak")
        expect(!view.isAutomaticDashSubstitutionEnabled, "akıllı tire")
        expect(!view.isAutomaticTextReplacementEnabled, "metin değiştirme")
        expect(!view.isAutomaticSpellingCorrectionEnabled, "yazım düzeltme")
        expect(!view.isRichText, "düz metin")
    }
}
