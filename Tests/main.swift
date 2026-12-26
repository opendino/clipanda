import AppKit

// Kullanım: ./test.sh [süzgeç]. Testler yalnızca test.sh'in kurduğu yalıtılmış ortamda çalışır.
let environment = ProcessInfo.processInfo.environment
for name in ["CLIPANDA_ROOT", "CLIPANDA_TEST_TMP", "CLIPANDA_DATA_DIR", "CLIPANDA_DEFAULTS_SUITE", "CLIPANDA_PASTEBOARD",
             "CLIPANDA_INSTALL_TEST_ONLY"] where (environment[name] ?? "").isEmpty {
    FileHandle.standardError.write(Data("\(name) ayarlı değil; testleri ./test.sh ile çalıştır.\n".utf8))
    exit(2)
}

// Takılan bir test (ör. beklenmeyen bir uyarı penceresi) sonsuza dek beklemesin.
DispatchQueue.global().asyncAfter(deadline: .now() + 240) {
    FileHandle.standardError.write(Data("Zaman aşımı: testler 240 sn'de bitmedi.\n".utf8))
    exit(3)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    // Uygulama temsilcisi testinde gerçek bir global kısayol kaydedilmesin.
    UserDefaults(suiteName: environment["CLIPANDA_DEFAULTS_SUITE"]!)!
        .set(try! JSONEncoder().encode(KeyCombo.none), forKey: "shortcut.globalShow")
    // Beklenen metinler Türkçedir; sonuç Mac'in diline bağlı olmasın.
    Localization.choose(.turkish, prefs: Prefs.shared)
    Kit.filter = CommandLine.arguments.dropFirst().first ?? ""

    let icon = NSImage(contentsOfFile: environment["CLIPANDA_ROOT"]! + "/Resources/AppIcon.icns")
    _ = icon?.setName("AppIcon")
    defer { withExtendedLifetime(icon) {} }
    designTests()
    pasteTests()
    watcherTests()
    captureTests()
    storeTests()
    migrationTests()
    shortcutTests()
    editorTests()
    panelTests()
    selectionTests()
    chainTests()
    installTests()
    languageTests()
    clearTests()

    Env.pasteboard.releaseGlobally()
    print("\n\(Kit.passed) test geçti, \(Kit.failed.count) test kaldı")
    for title in Kit.failed { print("  KALDI  \(title)") }
    exit(Kit.failed.isEmpty && Kit.passed > 0 ? 0 : 1)
}
