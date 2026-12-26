# Clipanda 3.0: yeni ad ve günlük kullanım düzeltmeleri

SPEC.md ve SPEC-v2.md geçerlidir; aşağıdakiler onların üzerine yazar. Uygulamanın adı 3.0 öncesinde Pano idi.

## Clipanda'ya geçiş
- Kimlik `io.github.opendino.clipanda`; uygulama `Clipanda.app`; veri `~/Library/Application Support/Clipanda`; ortam değişkenleri `CLIPANDA_*`.
- **Ne zaman:** yeni klasörde `history.sqlite` yokken ve `Application Support/Pano/history.sqlite` varken, depo açılmadan ve ayarlar okunmadan önce (`Sources/Migration.swift`). Veri klasörü ortamdan verildiyse yapılmaz.
- **Pano:** çalışıyorsa kibarca çıkması istenir, en çok 10 sn beklenir, zorla kapatılmaz. Kapanmadıkça Clipanda açılmaz. Sonradan açılırsa her kopyadan bir kez çıkması istenir.
- **Kopyalama:** veritabanı SQLite backup API ile (WAL dahil), sonra `blobs`, geçici bir kardeş klasöre. `quick_check`, kayıt sayısı ve her dosyanın boyutu denetlenir; ancak sonra klasör asıl adını alır. Klasörler 0700, dosyalar 0600. Şema yedeği ve `history-bozuk-…` / `history-eski-…` dosyaları kopyalanmaz. Veritabanı olmayan dolu bir `Clipanda` klasörü silinmez, `Clipanda-onceki-…` adıyla kenara alınır.
- **Ayarlar:** `com.local.pano` alanından yalnız uygulamanın tanımladığı anahtarlar (eski `hotkeyIndex` dahil) bir kez alınır; yeni alanda kayıtlı değerin üstüne yazılmaz.
- **Hata:** eski veri değişmez, yalnız bu çalıştırmanın geçici klasörü silinir ve sorulur: "Yeniden Dene", "Boş Geçmişle Başla", "Çık". Sessizce boş geçmişle başlanmaz.
- **Eski veri:** taşıma tamamlandıysa (`pano-tasima` işareti) 14 gün sonraki ilk açılışta ya da "Geçmişi Temizle" onaylanınca eski ayar alanıyla birlikte silinir. Yalnız `history.sqlite*`, `history-yedek-v2.sqlite*` ve `blobs` silinir; klasör boş kalırsa kaldırılır. Taşıma tamamlanmadıysa, yeni veritabanı kurtarıldıysa ya da açılamadıysa veya Pano açıksa eski veriye dokunulmaz.
- Erişilebilirlik izni ve "Girişte Başlat" yeni uygulama için yeniden verilmelidir.

## Yapıştırma ve izin
- Sıra: panoya yaz → izleyici bunu atlar → öğe "son kullanılan" olur → panel hemen kapanır (solma yok) → gerekirse önceki uygulama öne alınır → odak dönene kadar beklenir (en çok 600 ms) → ~50 ms sonra ⌘V. Odak dönmezse gönderilmez.
- İçerik okunamazsa pano değiştirilmez, uyarı çıkar, ⌘V gönderilmez.
- Otomatik yapıştır varsayılan olarak açıktır. Erişilebilirlik izni yoksa öğe yine kopyalanır; sistem sorusu açılışta bir kez çıkar; panelde uyarı şeridi ve menüde "Otomatik yapıştırma için izin ver…" görünür.

## Panel
- **Açılışta seçim:** açılan sekmede en son kullanılan öğe (sabitli olsun olmasın) seçili gelir ve görünür alana kaydırılır; ↩ onu yapıştırır. Sabitlenenler yine üsttedir, ⌘1–9 numaraları değişmez. Aramasız sekme değiştirmede de aynı kural geçerlidir. Arama ya da "yalnız sabitlenenler" süzgeci varken ilk satır seçilir. Panel açıkken gelen yeni kopyalar seçimi değiştirmez.
- Sağ tık menüsü imlecin altındaki öğeye işler. Seçim her zaman tektir; görsel ızgarası kaydırılır.
- ⌘1–9 ve ⇧⌘1–9 (düz metin) tuş konumuna göre çalışır. Görsel sekmesinde ←→ ızgarada, diğerlerinde arama imlecinde gezinir. ⇧⇥ bir sekme geri gider.
- Silme geri alınabilir (⌘Z, panel kapanana kadar). Sabitli öğe ikinci basışla silinir.
- Önizleme ve küçük resimler arka planda çözülür; arama ~80 ms gecikmelidir, ↩ bekleyen aramayı önce uygular.

## Kayıt
- Görselin yanındaki metin yoksa, boşsa ya da tek bir URL ise görsel kaydedilir; gerçek metin varsa (Excel, Word) metin kaydedilir. HTML (≤ 5 MB) ve RTF saklanıp aynen geri yapıştırılır. 60 MB üstü görsel atlanır.
- **Görsel dosyası kopyası (2.1.1):** panoda tek bir dosya bağlantısı görsel uzantılı bir dosyayı gösteriyor, görsel verisi de var ve metin yoksa görsel kaydedilir (Snapzy'de kaydetmeden kopyalama). Finder dosya adını metin olarak da verdiği için oradan kopyalanan dosya kalır; birden çok dosya, görsel olmayan dosya ve verisiz bağlantı da dosyadır. Veri okunamaz, çözülemez ya da 60 MB üstüyse kopya dosya olarak kaydedilir.
- PNG ve TIFF önceliklidir; ikisi de yoksa öğenin kendi JPEG, HEIC, WebP ya da GIF verisi okunur (sistemin ondan türettiği TIFF değil) ve arka planda PNG'ye çevrilir. Çözülemeyen veri kayıt açmaz.
- Uygulama panoyu boşaltıp veriyi geç yazarsa sonraki yoklamalarda yeniden bakılır (en çok 10 yoklama, yaklaşık 5 sn); yok sayılan uygulama denetimi pano ilk boş görüldüğü andaki uygulamaya göre yapılır.
- Eski geçmiş satırları dönüştürülmez.
- Geçmiş boyutunu küçültmek öğe silecekse önce sorar.

## Veri
- Eski veritabanı ilk açılışta bir kez `history-yedek-v2.sqlite` olarak yedeklenir. Yedek 14 günden eskiyse açılışta, ya da "Geçmişi Temizle" onaylanınca silinir.
- Bozuk veritabanı `history-bozuk-…` adıyla kenara alınır (bu dosyalar hiç silinmez); açılamıyorsa (ör. kilitli) dosyalara dokunulmaz, geçmiş o oturumda bellekte tutulur.
- Klasörler 0700, dosyalar 0600.

## Düzenleyici ve kısayollar
- ↩ satır açar; ⌘S ya da ⌘↩ kaydeder. Kaydedilmemiş değişiklik kapatılırken sorulur.
- Panel içi kısayol ⌘/⌃/⌥ içermeli ya da yazı yazmayan bir tuş olmalıdır. Global kısayol kaydedilemezse seçim korunur, Ayarlar'da ve menüde bildirilir.

## Bellek
- `Info.plist` içindeki `LSEnvironment` → `MallocLargeCache=0`: panodan okunan büyük görsellerin boşalan belleği sisteme geri verilir. Yalnız Launch Services ile açılışta (Finder, `open`, kurulum) etkilidir.

## Derleme, test, kurulum
- `./Tools/readme-images.sh`: README'deki `docs/panel-{light,dark}-{en,tr}.png` görüntülerini gerçek panel kodundan, uydurma içerikle üretir.
- `./build.sh`: yalnızca `build/Clipanda.app` üretir. Ad-hoc imzaya düşerse uyarır (kurulursa Erişilebilirlik izni kaybolur).
- `./test.sh`: bütün testler; `./test.sh Depo` gibi bir metinle süzülür. Geçici klasör, özel ayar alanı ve özel pano kullanır. `CLIPANDA_TEST_SHOTS=<klasör>` panel görüntülerini yazar.
- `./build.sh --install`: derler ve `Tools/install.sh` ile kurar: yeni sürümü /Applications içinde geçici adla kopyalayıp imzasını doğrular, eskisini `build/Clipanda-eski-….zip` olarak saklar, Clipanda'yı kibarca kapatır, yer değiştirir, açar. `com.local.pano` kimlikli bir `Pano.app` varsa o da `build/Pano-eski-….zip` olarak saklanır, kapatılır ve yeni uygulama yerine konduktan sonra kaldırılır; başka kimlikli bir `Pano.app`'e dokunulmaz. Bir adım başarısızsa kurulu uygulama kullanılabilir kalır.
- Yalıtılmış çalıştırma için: `CLIPANDA_DATA_DIR`, `CLIPANDA_DEFAULTS_SUITE`, `CLIPANDA_PASTEBOARD`.

## Dil (3.1.0)
- Arayüz Türkçe ve İngilizcedir. Seçim Ayarlar › Genel › "Dil / Language": "Sistem" (varsayılan), "Türkçe", "English". Dil adları her zaman kendi dilinde yazılır. Ayar `language` anahtarındadır (`Prefs`).
- "Sistem": macOS'un ilk tercih edilen dili Türkçe ise Türkçe, değilse İngilizce. Genel tercih okunur, uygulamanın kendi `AppleLanguages` yazımı değil.
- Açık seçimde uygulamanın ayar alanına `AppleLanguages` da yazılır, "Sistem"de kaldırılır; standart AppKit menüleri sonraki açılışta aynı dile geçer. `CFBundleLocalizations`: `en`, `tr`; geliştirme dili `en`.
- Değişiklik yeniden başlatmadan uygulanır: menüler, panel, Ayarlar ve uyarılar. Açık düzenleyicinin yalnız etiketleri değişir; metne ve kaydedilmemiş değişikliğe dokunulmaz.
- Metinler çağrıldıkları yerde iki dilde verilir: `L("Ayarlar", "Settings")` (`Sources/Language.swift`). Bir test, `Sources/` içinde bu işlevin dışında kalan Türkçe yazıyı yakalar.
- Veritabanındaki yazılar yeniden yazılmaz; yalnız boşluktan oluşan metnin `(boşluk)` başlığı gösterilirken çevrilir. `NSLog` satırları ve yorumlar Türkçedir.

## Geçmişi temizleme (3.1.0)
- Panel başlığında, ayarlar düğmesinin solunda aynı biçimde bir çöp kutusu düğmesi ("Geçmişi temizle…"). Geçmiş boşken kapalıdır, varsayılan kısayolu yoktur.
- Panel düğmesi, menü çubuğu öğesi ve Ayarlar düğmesi aynı yoldan geçer. Temizleme geri alınamaz: her zaman sorulur, metin bunu söyler. Panel soru gösterilirken kapanır.
- Ayarlar › Genel › "Temizlerken sabitlenenler" (`pinnedOnClear`): "Her seferinde sor" (varsayılan), "Koru", "Sil".
  - "Sor" ve sabitli öğe var: sayısı söylenir; "Sabitlenenleri Koru" (↩), "Hepsini Sil" (yıkıcı), "Vazgeç" (Esc).
  - "Sor" ve sabitli yok, ya da "Koru": "Temizle" / "Vazgeç". "Koru"da sabitlilerin kalacağı söylenir.
  - "Sil": silinecek sabitli öğe sayısı söylenir; "Temizle" / "Vazgeç".
  - "Koru" ve geçmişteki her şey sabitli: sorulmaz, temizlenecek bir şey olmadığı söylenir.
- Sabitliler silinince satırları, görsel ve biçimli metin dosyaları ve bekleyen geri almaları da gider. Onaylanan her temizlemede şema yedeği ve Pano verisi kuralı aynen işler.
- Sistem panosu değiştirilmez; panodaki içerik ve o sırada işlenmekte olan görsel yeniden kaydedilmez. "Vazgeç" hiçbir öğeyi değiştirmez.
