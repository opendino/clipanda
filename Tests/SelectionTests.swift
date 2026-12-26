import AppKit
import Carbon

/// Panel açılınca seçili gelen öğe: sabitlenenler üstte durur ama ↩ son kopyayı yapıştırır.
@MainActor
func selectionTests() {
    suite("Açılıştaki seçim")

    test("sabitli öğeler varken en son kopyalanan seçilir ve ↩ onu yapıştırır") {
        let rig = PanelRig(), p = rig.panel, w = rig.world
        let older = w.text("sabit eski", age: 500, pinned: true)
        let other = w.text("sabit daha eski", age: 900, pinned: true)
        w.text("eski kopya", age: 100)
        let newest = w.text("son kopya", age: 1)
        rig.open()
        expectEqual(p.rows.prefix(2).map(\.id), [older, other], "sabitlenenler yine üstte")
        expectEqual(rig.selectedID, newest, "seçili: son kopya")
        rig.enter()
        expectEqual(rig.activations.last?.id, newest, "↩ son kopyayı yapıştırır")
        rig.command("1", kVK_ANSI_1)
        expectEqual(rig.activations.last?.id, older, "⌘1 numaralaması değişmez")
        rig.shot("acilis-secimi-sabitliler")
    }

    test("en son kullanılan sabitliyse o seçilir") {
        let rig = PanelRig(), w = rig.world
        w.text("sabit eski", age: 500, pinned: true)
        let recent = w.text("sabit yeni", age: 5, pinned: true)
        w.text("sabitsiz", age: 50)
        rig.open()
        expectEqual(rig.selectedID, recent, "en yüksek 'used'")
    }

    test("çok sayıda sabitli öğede seçili satır görünür alana kaydırılır") {
        let rig = PanelRig(), p = rig.panel, w = rig.world
        for i in 0..<25 { w.text("sabit \(i)", age: Double(100 + i), pinned: true) }
        let newest = w.text("son kopya", age: 1)
        rig.open()
        expectEqual(p.selectedIndex, 25, "sabitlenenlerin ardında")
        expectEqual(rig.selectedID, newest, "son kopya")
        expect(rig.selectionIsVisible, "görünmeli: \(p.table.rect(ofRow: 25)) \(p.listScroll.documentVisibleRect)")
        rig.shot("acilis-secimi-cok-sabitli")
    }

    test("görsel sekmesinde de en yeni görsel seçilir ve görünür") {
        let rig = PanelRig(), p = rig.panel, w = rig.world
        for i in 0..<18 { w.image(i, age: Double(100 + i), pinned: true) }
        let newest = w.image(50, age: 1)
        rig.open()
        expectEqual(p.tab, 1, "görsel sekmesi")
        expectEqual(rig.selectedID, newest, "son görsel")
        expectEqual(p.selectedIndex, 18, "sabitlenenlerin ardında")
        expect(rig.selectionIsVisible, "hücre görünmeli: \(p.gridScroll.documentVisibleRect)")
        expect(rig.gridSelectionIsSingle, "tek seçim")
        rig.enter()
        expectEqual(rig.activations.last?.id, newest, "↩")
    }

    test("aramasız sekme değiştirince o sekmenin en yenisi seçilir") {
        let rig = PanelRig(), p = rig.panel, w = rig.world
        w.text("sabit metin", age: 300, pinned: true)
        let text = w.text("yeni metin", age: 20)
        w.link("https://sabit.example.com", age: 400, pinned: true)
        let link = w.link("https://yeni.example.com", age: 30)
        rig.open()
        expectEqual(rig.selectedID, text, "metin")
        rig.tab(); rig.tab()
        expectEqual(p.tab, 2, "link sekmesi")
        expectEqual(rig.selectedID, link, "link sekmesinin en yenisi")
        rig.tab()
        expectEqual(rig.selectedID, text, "metne dönünce yine en yenisi")
    }

    test("arama ya da sabit süzgeci varken ilk satır seçilir") {
        let rig = PanelRig(), p = rig.panel, w = rig.world
        let pinned = w.text("ortak sabit", age: 300, pinned: true)
        let newest = w.text("ortak yeni", age: 1)
        let pinnedLink = w.link("https://ortak-sabit.example.com", age: 400, pinned: true)
        w.link("https://ortak-yeni.example.com", age: 2)
        rig.open()
        rig.search("ortak")
        expectEqual(rig.selectedID, pinned, "aramada ilk satır")
        rig.tab(); rig.tab()
        expectEqual(rig.selectedID, pinnedLink, "aramayla sekme değişince ilk satır")
        rig.tab()
        p.clearSearch()
        expectEqual(rig.selectedID, newest, "arama kalkınca yine en yeni")
        p.togglePinnedFilter()
        expectEqual(rig.selectedID, pinned, "süzgeçte ilk satır")
        p.togglePinnedFilter()
        expectEqual(rig.selectedID, newest, "süzgeç kalkınca en yeni")
    }

    test("panel açıkken yapılan yenilemeler seçimi korur") {
        let rig = PanelRig(), p = rig.panel, w = rig.world
        w.text("sabit", age: 300, pinned: true)
        let old = w.text("eski", age: 100)
        w.text("yeni", age: 10)
        rig.open()
        rig.down()
        expectEqual(rig.selectedID, old, "elle seçilen")
        w.text("panel açıkken gelen", age: 0)
        p.refreshIfVisible()
        expectEqual(rig.selectedID, old, "seçim değişmemeli")
    }

    test("boş sekmeye ilk öğeler gelince en yenisi seçilir") {
        let rig = PanelRig(), p = rig.panel, w = rig.world
        rig.open()
        expect(rig.selectedID == nil, "boş")
        w.text("sabit", age: 300, pinned: true)
        let newest = w.text("yeni", age: 1)
        p.refreshIfVisible()
        expectEqual(rig.selectedID, newest, "en yeni")
    }
}
