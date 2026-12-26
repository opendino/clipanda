import AppKit

// Üst düzey kod bu araç zincirinde MainActor-izole değil; AppKit kurulumunu elle izole ediyoruz.
MainActor.assumeIsolated {
    let app = NSApplication.shared
    // Tek kopya: çalışan bir Clipanda varsa ona dokunmadan sessizce çık (yalıtılmış çalıştırma hariç).
    // Veritabanı açılmadan önce denetlenir.
    if Env.dataDirectoryOverride == nil, let id = Bundle.main.bundleIdentifier,
       NSRunningApplication.runningApplications(withBundleIdentifier: id)
        .contains(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && !$0.isTerminated }) {
        exit(0)
    }
    app.setActivationPolicy(.accessory)
    // Adı Pano iken kalan veri, depo açılmadan ve ayarlar okunmadan önce taşınır.
    guard Startup.standard.prepare() else { exit(0) }
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
