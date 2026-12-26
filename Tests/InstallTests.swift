import Foundation

private let fm = FileManager.default

@discardableResult
private func run(_ tool: String, _ arguments: [String]) -> (status: Int32, output: String) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: tool)
    process.arguments = arguments
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    do { try process.run() } catch { return (-1, "\(error)") }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (process.terminationStatus, String(decoding: data, as: UTF8.self))
}

private let script = ProcessInfo.processInfo.environment["CLIPANDA_ROOT"]! + "/Tools/install.sh"

/// Sahte, ad-hoc imzalı küçük bir uygulama; `surum.txt` hangi sürüm olduğunu söyler.
@MainActor
private func fakeApp(in folder: URL, version: String, name: String = "Clipanda",
                     identifier: String = "test.clipanda.sahte") throws -> URL {
    let app = folder.appendingPathComponent(name + ".app")
    let macOS = app.appendingPathComponent("Contents/MacOS")
    let resources = app.appendingPathComponent("Contents/Resources")
    try fm.createDirectory(at: macOS, withIntermediateDirectories: true)
    try fm.createDirectory(at: resources, withIntermediateDirectories: true)
    try fm.copyItem(atPath: "/usr/bin/true", toPath: macOS.appendingPathComponent(name).path)
    let plist: [String: Any] = ["CFBundleIdentifier": identifier, "CFBundleExecutable": name,
                                "CFBundlePackageType": "APPL"]
    try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        .write(to: app.appendingPathComponent("Contents/Info.plist"))
    try Data(version.utf8).write(to: resources.appendingPathComponent("surum.txt"))
    let signed = run("/usr/bin/codesign", ["--force", "--sign", "-", app.path])
    expect(signed.status == 0, "sahte uygulama imzalanamadı: \(signed.output)")
    return app
}

private func version(_ app: URL) -> String? {
    try? String(contentsOf: app.appendingPathComponent("Contents/Resources/surum.txt"), encoding: .utf8)
}

@MainActor
private struct Folders {
    let target = World.freshDirectory()
    let backup = World.freshDirectory()
    let source = World.freshDirectory()
    var installed: URL { target.appendingPathComponent("Clipanda.app") }
    var pano: URL { target.appendingPathComponent("Pano.app") }

    init() {
        fm.createFile(atPath: target.appendingPathComponent(".clipanda-kurulum-denemesi").path, contents: nil)
    }

    func install(_ app: URL) -> (status: Int32, output: String) {
        run("/bin/bash", [script, "--test", target.path, backup.path, app.path])
    }

    var leftovers: [String] {
        ((try? fm.contentsOfDirectory(atPath: target.path)) ?? []).filter { $0.hasPrefix(".clipanda-kurulum.") }
    }
    var zips: [String] { ((try? fm.contentsOfDirectory(atPath: backup.path)) ?? []).filter { $0.hasSuffix(".zip") } }
}

@MainActor
func installTests() {
    suite("Kurulum")

    test("paket ayarı malloc'un büyük blok önbelleğini kapatır (bellek hedefi)") {
        // 4K bir görsel kopyalandıktan sonra ~60 MB boşuna tutuluyordu.
        let url = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CLIPANDA_ROOT"]! + "/Resources/Info.plist")
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
        let environment = (plist as? [String: Any])?["LSEnvironment"] as? [String: String]
        expectEqual(environment?["MallocLargeCache"], "0", "LSEnvironment")
    }

    test("paket kimliği, adı ve sürümü Clipanda 3.1.0") {
        let url = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CLIPANDA_ROOT"]! + "/Resources/Info.plist")
        let plist = try require(try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
            as? [String: Any], "plist")
        for (key, value) in [("CFBundleIdentifier", "io.github.opendino.clipanda"), ("CFBundleName", "Clipanda"),
                             ("CFBundleExecutable", "Clipanda"), ("CFBundleShortVersionString", "3.1.0"),
                             ("CFBundleVersion", "3.1.0")] {
            expectEqual(plist[key] as? String, value, key)
        }
        expectEqual(Branding.name, "Clipanda", "ürün adı")
    }

    test("ilk kurulum uygulamayı hedefe koyar, geçici dosya bırakmaz") {
        let f = Folders()
        let result = f.install(try fakeApp(in: f.source, version: "yeni"))
        expectEqual(result.status, 0, result.output)
        expectEqual(version(f.installed), "yeni", "kurulan sürüm")
        expect(f.leftovers.isEmpty && f.zips.isEmpty, "artık: \(f.leftovers) \(f.zips)")
    }

    test("güncellemede eski sürüm .app olarak değil zip olarak saklanır") {
        let f = Folders()
        _ = try fakeApp(in: f.target, version: "eski")
        let result = f.install(try fakeApp(in: f.source, version: "yeni"))
        expectEqual(result.status, 0, result.output)
        expectEqual(version(f.installed), "yeni", "yeni sürüm")
        expectEqual(run("/usr/bin/codesign", ["--verify", "--deep", "--strict", f.installed.path]).status, 0, "imza")
        expectEqual(f.zips.count, 1, "bir zip")
        expect(!((try? fm.contentsOfDirectory(atPath: f.backup.path)) ?? []).contains { $0.hasSuffix(".app") },
               "ikinci bir .app olmamalı")
        let out = World.freshDirectory()
        expectEqual(run("/usr/bin/ditto", ["-x", "-k", f.backup.appendingPathComponent(f.zips[0]).path, out.path]).status,
                    0, "zip açılmalı")
        expectEqual(version(out.appendingPathComponent("Clipanda.app")), "eski", "zip'te eski sürüm")
        expect(f.leftovers.isEmpty, "artık: \(f.leftovers)")
    }

    test("kopyanın imzası doğrulanamazsa kurulu uygulama aynen kalır") {
        let f = Folders()
        _ = try fakeApp(in: f.target, version: "eski")
        let broken = try fakeApp(in: f.source, version: "yeni")
        try Data("imzadan sonra değişti".utf8).write(to: broken.appendingPathComponent("Contents/Resources/surum.txt"))
        let result = f.install(broken)
        expect(result.status != 0 && result.output.contains("doğrulanamadı"), "doğrulamada durmalı: \(result.output)")
        expectEqual(version(f.installed), "eski", "kurulu uygulama")
        expect(f.leftovers.isEmpty, "artık: \(f.leftovers)")
    }

    test("zip alınamazsa kurulu uygulama silinmez") {
        let f = Folders()
        _ = try fakeApp(in: f.target, version: "eski")
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: f.backup.path)
        Kit.teardown.append { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: f.backup.path) }
        let result = f.install(try fakeApp(in: f.source, version: "yeni"))
        expect(result.status != 0 && result.output.contains("zip yedeği alınamadı"), "zip'te durmalı: \(result.output)")
        expectEqual(version(f.installed), "eski", "kurulu uygulama")
        expect(f.leftovers.isEmpty, "artık: \(f.leftovers)")
    }

    test("yer değiştirme başarısız olursa eski uygulama yerinde kalır") {
        let f = Folders()
        let old = try fakeApp(in: f.target, version: "eski")
        expectEqual(run("/usr/bin/chflags", ["uchg", old.path]).status, 0, "kilit")
        Kit.teardown.append { run("/usr/bin/chflags", ["nouchg", old.path]) }
        let result = f.install(try fakeApp(in: f.source, version: "yeni"))
        expect(result.status != 0 && result.output.contains("yerine konamadı"), "yer değiştirmede durmalı: \(result.output)")
        expectEqual(version(f.installed), "eski", "kurulu uygulama")
        expect(f.leftovers.isEmpty, "artık: \(f.leftovers)")
    }

    /// Eski adla kurulu uygulama.
    @MainActor
    func oldPano(_ f: Folders, identifier: String = "com.local.pano") throws -> URL {
        try fakeApp(in: f.target, version: "pano", name: "Pano", identifier: identifier)
    }
    func unzipped(_ f: Folders, _ prefix: String, _ app: String) -> String? {
        guard let zip = f.zips.first(where: { $0.hasPrefix(prefix) }) else { return nil }
        let out = World.freshDirectory()
        run("/usr/bin/ditto", ["-x", "-k", f.backup.appendingPathComponent(zip).path, out.path])
        return version(out.appendingPathComponent(app))
    }

    test("eski Pano.app zip'lenir, yenisi yerine konduktan sonra kaldırılır") {
        for hasClipanda in [false, true] {
            let f = Folders()
            _ = try oldPano(f)
            if hasClipanda { _ = try fakeApp(in: f.target, version: "eski") }
            let result = f.install(try fakeApp(in: f.source, version: "yeni"))
            expectEqual(result.status, 0, result.output)
            expectEqual(version(f.installed), "yeni", "kurulan sürüm")
            expect(!fm.fileExists(atPath: f.pano.path), "Pano.app kaldırılmalı")
            expectEqual(unzipped(f, "Pano-eski-", "Pano.app"), "pano", "Pano zip'i")
            expectEqual(unzipped(f, "Clipanda-eski-", "Clipanda.app"), hasClipanda ? "eski" : nil, "Clipanda zip'i")
            expect(f.leftovers.isEmpty, "artık: \(f.leftovers)")
        }
    }

    test("başka kimlikli Pano.app'e hiç dokunulmaz") {
        let f = Folders()
        let other = try oldPano(f, identifier: "com.baska.pano")
        let result = f.install(try fakeApp(in: f.source, version: "yeni"))
        expectEqual(result.status, 0, result.output)
        expectEqual(version(f.installed), "yeni", "kurulan sürüm")
        expectEqual(version(other), "pano", "yabancı uygulama")
        expectEqual(run("/usr/bin/codesign", ["--verify", "--deep", "--strict", other.path]).status, 0, "imzası")
        expect(f.zips.isEmpty, "zip'lenmemeli: \(f.zips)")
    }

    test("Pano'dan geçiş yarıda kalırsa Pano.app kullanılabilir kalır") {
        // Yeni uygulamanın yerinde bir dosya var: yer değiştirme başarısız olur.
        let swap = Folders()
        _ = try oldPano(swap)
        try Data("engel".utf8).write(to: swap.installed)
        var result = swap.install(try fakeApp(in: swap.source, version: "yeni"))
        expect(result.status != 0 && result.output.contains("yerine konamadı"), "yer değiştirme: \(result.output)")
        expectEqual(version(swap.pano), "pano", "Pano durur")
        expect(swap.leftovers.isEmpty, "artık: \(swap.leftovers)")

        let zip = Folders()
        _ = try oldPano(zip)
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: zip.backup.path)
        Kit.teardown.append { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: zip.backup.path) }
        result = zip.install(try fakeApp(in: zip.source, version: "yeni"))
        expect(result.status != 0 && result.output.contains("zip yedeği alınamadı"), "zip: \(result.output)")
        expectEqual(version(zip.pano), "pano", "Pano durur")
        expect(!fm.fileExists(atPath: zip.installed.path), "yeni uygulama kurulmaz")

        let signature = Folders()
        _ = try oldPano(signature)
        let broken = try fakeApp(in: signature.source, version: "yeni")
        try Data("değişti".utf8).write(to: broken.appendingPathComponent("Contents/Resources/surum.txt"))
        result = signature.install(broken)
        expect(result.status != 0, "imza: \(result.output)")
        expectEqual(version(signature.pano), "pano", "Pano durur")
    }

    test("Pano.app kaldırılamazsa kurulum tamamlanır ve uyarılır") {
        let f = Folders()
        let old = try oldPano(f)
        expectEqual(run("/usr/bin/chflags", ["uchg", old.path]).status, 0, "kilit")
        Kit.teardown.append { run("/usr/bin/chflags", ["nouchg", old.path]) }
        let result = f.install(try fakeApp(in: f.source, version: "yeni"))
        expect(result.status == 0 && result.output.contains("kaldırılamadı"), "uyarı: \(result.output)")
        expectEqual(version(f.installed), "yeni", "kurulan sürüm")
        expectEqual(version(old), "pano", "eski uygulama bozulmaz")
    }

    test("deneme kipi /Applications'ı ve işaretsiz klasörü reddeder; testte gerçek kurulum yapılamaz") {
        let f = Folders()
        // Kaynak yok: korumalar bozuk olsa bile hiçbir şey yazılamaz.
        let missing = f.source.appendingPathComponent("yok.app").path
        let applications = run("/bin/bash", [script, "--test", "/Applications", f.backup.path, missing])
        expect(applications.status != 0 && applications.output.contains("/Applications'a yazamaz"), applications.output)
        let unmarked = run("/bin/bash", [script, "--test", f.source.path, f.backup.path, missing])
        expect(unmarked.status != 0 && unmarked.output.contains(".clipanda-kurulum-denemesi"), unmarked.output)
        let real = run("/bin/bash", [script, missing])
        expect(real.status != 0 && real.output.contains("Test ortamında"), real.output)
    }
}
