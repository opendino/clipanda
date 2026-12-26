import AppKit
import Carbon

// XCTest, Command Line Tools ile gelmediği için küçük bir koşucu.

@MainActor
enum Kit {
    static var passed = 0
    static var failed: [String] = []
    static var filter = ""
    static var group = ""
    static var messages: [String] = []
    /// Testin sonunda ters sırayla çalışır (pencere, pano, ayar alanı temizliği).
    static var teardown: [() -> Void] = []
}

struct Stop: Error {}

@MainActor
func suite(_ name: String) { Kit.group = name }

@MainActor
func test(_ name: String, _ body: () throws -> Void) {
    let title = "\(Kit.group): \(name)"
    guard Kit.filter.isEmpty || title.localizedCaseInsensitiveContains(Kit.filter) else { return }
    Kit.messages = []
    Localization.use(.turkish)
    autoreleasepool {
        do {
            try body()
        } catch is Stop {
        } catch {
            Kit.messages.append("beklenmeyen hata: \(error)")
        }
        Kit.teardown.reversed().forEach { $0() }
        Kit.teardown = []
    }
    if Kit.messages.isEmpty {
        Kit.passed += 1
        print("  GEÇTİ  \(title)")
    } else {
        Kit.failed.append(title)
        print("  KALDI  \(title)")
        for message in Kit.messages { print("           \(message)") }
    }
    fflush(stdout)
}

@MainActor
func expect(_ condition: Bool, _ message: @autoclosure () -> String, file: String = #fileID, line: Int = #line) {
    if !condition { Kit.messages.append("\(file):\(line)  \(message())") }
}

@MainActor
func expectEqual<V: Equatable>(_ actual: V, _ expected: V, _ message: String,
                               file: String = #fileID, line: Int = #line) {
    expect(actual == expected, "\(message) — beklenen: \(expected), gelen: \(actual)", file: file, line: line)
}

/// Değer yoksa testi bu satırda bitirir.
@MainActor
func require<V>(_ value: V?, _ message: String, file: String = #fileID, line: Int = #line) throws -> V {
    guard let value else {
        Kit.messages.append("\(file):\(line)  \(message)")
        throw Stop()
    }
    return value
}

@MainActor
func pump(_ seconds: Double = 0.05) {
    RunLoop.main.run(until: Date().addingTimeInterval(seconds))
}

/// Koşul sağlanana kadar çalışma döngüsünü döndürür; süre dolarsa false.
@MainActor
@discardableResult
func waitUntil(_ timeout: Double = 4, _ condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() {
        if Date() > deadline { return false }
        pump(0.01)
    }
    return true
}

func keyDown(_ code: Int, _ chars: String, _ flags: NSEvent.ModifierFlags = [],
             window: Int = 0, repeated: Bool = false) -> NSEvent {
    var all = flags
    // Gerçek ok tuşları bu bitleri de taşır.
    if [kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow].contains(code) {
        all.formUnion([.numericPad, .function])
    }
    return NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: all,
                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window,
                            context: nil, characters: chars, charactersIgnoringModifiers: chars,
                            isARepeat: repeated, keyCode: UInt16(code))!
}
