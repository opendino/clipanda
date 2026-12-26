> Bu belge yazıldığında uygulamanın adı Pano idi.
# Pano v2 — premium arayüz, özelleştirilebilir kısayollar, logo

SPEC.md hâlâ geçerli (özellikle **bellek kuralları**). Bu belge onun üzerine eklenir. Mevcut kod çalışıyor; bozmadan geliştir.

**Kesin sınırlar:** AppKit (SwiftUI/WebView yok), yeni bağımlılık yok, hedef footprint **< 35 MB** (şu an 20 MB). Derleme 0 hata / 0 uyarı. UI dili Türkçe. Açık ve koyu modda kusursuz görünmeli (yalnızca sistem renkleri + kendi tanımladığın dinamik `NSColor`'lar).

## 1. Premium arayüz (arama paneli)
Hedef his: Raycast / Spotlight kalitesi — sakin, net, ferah.
- **Başlık şeridi:** solda küçük logo (uygulama ikonu, 18 pt), "Pano" yazısı, sağda dişli düğmesi (Ayarlar).
- **Arama alanı:** büyük (17 pt), çerçevesiz, solda büyüteç, placeholder "Panoda ara…". Altında ince ayraç.
- **Sekmeler:** standart segmented yerine özel "hap" (pill) sekmeler: ikon + ad + adet rozeti — `text.alignleft` Metin, `photo` Görseller, `link` Linkler. Seçili sekme dolu arka plan (accent %15) + accent yazı; geçişte 0,15 sn animasyon. Sağda iğne toggle'ı (yalnızca sabitlenenler).
- **Liste satırları:** 8 pt köşe yarıçaplı kartlar, satır arası 2 pt boşluk, fareyle üzerine gelince hafif vurgu, seçili satır accent renginde. Solda **kaynak uygulamanın ikonu** (16 pt; bundle id'yi de kaydet, `NSWorkspace.shared.icon(forFile:)` ile al, `NSCache` limiti 40). Başlık 13 pt medium, alt satırda ikincil renkte "Safari · 5 dk önce". Sağda ⌘1…⌘9 tuş rozeti (keycap görünümlü, yuvarlak köşeli küçük kutu).
- **Görseller sekmesi:** liste yerine **ızgara** (`NSCollectionView`, 3 sütun, kare hücreler, 10 pt köşe, seçili hücrede accent çerçeve, altta boyut etiketi). Klavye okları ızgarada da çalışmalı (←→↑↓), ↩ yapıştırır. Küçük resimler yalnızca görünür hücreler için, küçültülerek decode edilir.
- **Linkler:** solda favicon yerine baş harf rozeti (alan adının ilk harfi, alan adından türetilen sabit renkte yuvarlak), başlık alan adı, alt satır tam URL.
- **Önizleme alanı:** yuvarlak köşeli hafif arka planlı kutu; metinde satır numarasız monospace; görselde ortalanmış, gölgeli.
- **Boş durumlar:** büyük soluk SF Symbol + "Henüz metin kopyalamadın" / "Aramayla eşleşen yok" gibi kısa mesaj.
- **Alt bilgi çubuğu:** kısayolları **keycap chip**'leri olarak göster (↩ Yapıştır, ⌘P Sabitle, ⌘⌫ Sil…). Kısayollar özelleştirildiyse burada güncel olanlar görünür.
- **Açılış/kapanış:** 0,12 sn alfa + hafif ölçek animasyonu. Panel konumu ayara göre: imleç yanında (varsayılan) veya ekran ortası.

## 2. Ayarlar penceresi (yeni)
Menü çubuğunda "Ayarlar…" (⌘,) ve paneldeki dişli açar. Native `NSWindow`, araç çubuğu sekmeli (Genel / Kısayollar / Hakkında), SF Symbol ikonlu — macOS Sistem Ayarları tarzı. İlk açılışta oluşturulur, kapanınca bellekten bırakılır.
- **Genel:** Geçmiş boyutu (100–2000, popup), Otomatik yapıştır (+ Erişilebilirlik durumu ve "İzin ver…" düğmesi), Girişte başlat, Kaydetmeyi duraklat, Panel konumu (İmleç yanı / Ekran ortası), Geçmişi temizle… düğmesi.
- **Kısayollar:** her satırda bir **kısayol kaydedici** (tıkla → "Tuşlara bas…" → basılan kombinasyonu kaydeder; Esc iptal, ⌫ temizler; yanında "Varsayılan" düğmesi):
  - **Global:** Geçmişi göster (varsayılan ⇧⌘C). En az bir değiştirici (⌘/⌃/⌥) zorunlu. `RegisterEventHotKey` başarısız olursa satırda kırmızı "Bu kısayol başka bir uygulama tarafından kullanılıyor" uyarısı göster, eskiye dön.
  - **Panel içi:** Düz metin yapıştır (⇧↩), Sadece kopyala (⌘C), Sabitle (⌘P), Düzenle (⌘E), Sil (⌘⌫), Tarayıcıda aç (⌘O), Sekme değiştir (⇥). Aynı kombinasyon iki eyleme atanırsa uyar ve kaydetme.
  - Kısayollar `UserDefaults`'ta keyCode + modifier olarak saklanır; eski `hotkey` preset ayarından otomatik geçiş yap. Menü çubuğundaki eski "Kısayol ▸" alt menüsünü kaldır (yerine Ayarlar).
  - Gösterim için keyCode'u mevcut klavye düzenine göre karaktere çevir (UCKeyTranslate; özel tuşlar ↩ ⇥ ⌫ ⌦ ⎋ ← → ↑ ↓ F1… için sabit semboller).
- **Hakkında:** büyük logo, "Pano 2.0", "Hafif pano yöneticisi", anlık bellek kullanımı (task_info phys_footprint, MB).

## 3. Logo / uygulama ikonu
- `Tools/MakeIcon.swift`: CoreGraphics ile ikonu **kodla çiz** ve tüm boyutları üret (16…1024, @1x/@2x) → `iconutil -c icns` → `Resources/AppIcon.icns`. Ayrıca `Resources/AppIcon-1024.png` önizleme kopyası.
- Tasarım: macOS Big Sur+ ikon ızgarası (824 pt yuvarlatılmış kare "squircle", 1024 tuval, hafif alt gölge). Derin indigo → mor/mavi diyagonal gradyan arka plan; ortada beyaz, hafif cam efektli **pano (clipboard) silüeti**, üstünde üst üste binmiş 2–3 kart (geçmiş katmanları fikri), ince parlaklık vurgusu. Sade, 16 px'te de tanınır olmalı.
- **Oluşturduğun PNG'ye mutlaka bak** (görsel okuyabiliyorsun) ve beğenene kadar iyileştir.
- Menü çubuğu ikonu: aynı silüetin tek renkli **template** versiyonu (18 pt, kodla çizilmiş `NSImage`, `isTemplate = true`).
- `Info.plist`: `CFBundleIconFile = AppIcon`, sürüm 2.0. `build.sh` ikonu `Contents/Resources/` içine kopyalasın (icns yoksa önce MakeIcon'u çalıştırsın).

## 4. Teslim
- `./build.sh` temiz derlesin. İmza: build.sh'teki sertifika imzası korunmalı (anahtar zinciri erişimi senin ortamında başarısız olursa ad-hoc'a düşmesi normal).
- Uygulamayı **çalıştırma**, /Applications'a **kopyalama**.
- Sonunda kısa özet: değişen/yeni dosyalar, derleme sonucu, şartnameden sapmalar.
