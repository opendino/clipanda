import AppKit
import Carbon

enum Keyboard {
    /// Key code that types `char` in the current layout (so Turkish F etc. work), else `fallback`.
    @MainActor
    static func keyCode(for char: String, fallback: Int) -> Int {
        guard let src = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let ptr = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) else { return fallback }
        let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue() as Data
        let target = char.lowercased()
        return data.withUnsafeBytes { raw -> Int in
            guard let layout = raw.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return fallback }
            for code in 0..<128 {
                var dead: UInt32 = 0
                var chars = [UniChar](repeating: 0, count: 4)
                var len = 0
                let st = UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDisplay), 0,
                                        UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit),
                                        &dead, 4, &len, &chars)
                if st == noErr, len > 0, String(utf16CodeUnits: chars, count: len).lowercased() == target {
                    return code
                }
            }
            return fallback
        }
    }

    /// Sends ⌘V to the frontmost app. Needs Accessibility permission.
    @MainActor
    static func postPaste() {
        let v = CGKeyCode(keyCode(for: "v", fallback: kVK_ANSI_V))
        let src = CGEventSource(stateID: .combinedSessionState)
        src?.setLocalEventsFilterDuringSuppressionState(
            [.permitLocalMouseEvents, .permitSystemDefinedEvents],
            state: .eventSuppressionStateSuppressionInterval)
        let down = CGEvent(keyboardEventSource: src, virtualKey: v, keyDown: true)
        let up = CGEvent(keyboardEventSource: src, virtualKey: v, keyDown: false)
        // Yalnızca ⌘: elle basılı tutulan ⇧/⌘ yapıştırmaya karışmaz.
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cgSessionEventTap)
        up?.post(tap: .cgSessionEventTap)
    }
}

@MainActor
protocol HotKeyRegistration: AnyObject {
    func unregister()
}

/// Global kısayolun kaydı. Kayıt başarısız olursa: çalışan eski bir kombinasyon varsa ona dönülür,
/// yoksa (açılışta) kayıtlı seçim korunur ve sonra yeniden denenir.
@MainActor
final class GlobalShortcut {
    static var failureMessage: String {
        L("Bu kısayol başka bir uygulama tarafından kullanılıyor", "Another app is already using this shortcut")
    }
    private let shortcuts: Shortcuts
    private let register: (KeyCombo) -> HotKeyRegistration?
    private var hotKey: HotKeyRegistration?
    private var activeCombo: KeyCombo?

    /// `register` başarısız olursa nil döner (testlerde sahtesi verilir).
    init(shortcuts: Shortcuts, register: @escaping (KeyCombo) -> HotKeyRegistration?) {
        self.shortcuts = shortcuts
        self.register = register
    }

    /// Kısayol seçili ama kaydedilemiyor.
    var isBroken: Bool { hotKey == nil && !shortcuts.combo(.globalShow).isEmpty }

    func retry() {
        if isBroken { apply() }
    }

    func apply() {
        let desired = shortcuts.combo(.globalShow)
        if hotKey != nil, desired == activeCombo { return }
        let previous = activeCombo
        hotKey?.unregister()
        hotKey = nil
        activeCombo = nil
        if desired.isEmpty || activate(desired) {
            shortcuts.setGlobalError(nil)
            return
        }
        if let previous, activate(previous) {
            shortcuts.restore(previous, for: .globalShow)
        }
        shortcuts.setGlobalError(Self.failureMessage)
    }

    private func activate(_ combo: KeyCombo) -> Bool {
        guard let key = register(combo) else { return false }
        hotKey = key
        activeCombo = combo
        return true
    }
}

/// Global hotkey via Carbon (needs no special permission).
@MainActor
final class HotKey: HotKeyRegistration {
    private static var current: HotKey?
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: () -> Void
    /// Registration can fail when another app owns the combination.
    let registered: Bool

    init(_ combo: KeyCombo, action: @escaping () -> Void) {
        self.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let installed = InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            MainActor.assumeIsolated { HotKey.current?.action() }
            return noErr
        }, 1, &spec, nil, &handler) == noErr

        var keyRef: EventHotKeyRef?
        let id = EventHotKeyID(signature: OSType(0x434C5044), id: 1) // 'CLPD'
        let status = RegisterEventHotKey(UInt32(combo.keyCode), combo.carbonModifiers, id,
                                         GetApplicationEventTarget(), 0, &keyRef)
        registered = installed && status == noErr
        if registered {
            ref = keyRef
            HotKey.current = self
        } else {
            if installed, let handler { RemoveEventHandler(handler) }
            self.handler = nil
        }
    }

    func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        if let handler { RemoveEventHandler(handler) }
        ref = nil
        handler = nil
        if HotKey.current === self { HotKey.current = nil }
    }
}
