<img src="docs/icon.png" width="96" alt="">

# Clipanda

[English](README.md) · **Türkçe**

Clipanda (eski adıyla Pano), macOS için hafif bir pano geçmişi uygulamasıdır. Menü çubuğunda çalışır, kopyaladığınız metin, görsel, bağlantı ve dosyaları hatırlar, istediğinizi klavyeyle yeniden yapıştırır.

> Arayüz Türkçe ve İngilizcedir. macOS dilinizi izler: ilk diliniz Türkçe ise Türkçe, değilse İngilizce açılır. Değiştirmek için **Ayarlar › Genel** bölümündeki **Dil / Language** satırını kullanın.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/panel-dark-tr.png">
  <img src="docs/panel-light-tr.png" width="828" alt="Clipanda paneli: solda pano geçmişi, sağda önizleme">
</picture>

## Özellikler

- **Üç sekme:** metin ve dosyalar, görseller, bağlantılar. Geçmişte arama yapabilirsiniz.
- **Doğrudan yapıştırma:** seçtiğiniz öğe, kullandığınız uygulamaya yapıştırılır. İsterseniz düz metin olarak da yapıştırabilirsiniz.
- **Biçim korunur:** HTML ve RTF biçimleri saklanır, kopyalandığı gibi yapıştırılır.
- **Görseller:** kopyalanan görseller ve ekran görüntüleri önizlemeli bir ızgarada görünür.
- **Sabitleme:** sabitlenen öğeler en üstte kalır, geçmiş sınırı dolunca silinmez.
- **Temizleme:** paneldeki çöp kutusu düğmesini, menü çubuğundaki **Geçmişi Temizle…** öğesini ya da Ayarlar'ı kullanın. Temizleme geri alınamadığı için Clipanda her zaman önce sorar. Sabitlenmiş öğeniz varsa onları da silip silmeyeceğini sorar; **Ayarlar › Genel** bölümündeki **Temizlerken sabitlenenler** seçeneği **Her seferinde sor** (varsayılan), **Koru** ya da **Sil** yapılabilir.
- **Düzenleme ve geri alma:** kayıtlı metni düzenleyebilir, panel açıkken silmeyi ⌘Z ile geri alabilirsiniz.
- **Özel kısayollar:** genel kısayolu ve panel kısayollarının çoğunu Ayarlar'dan değiştirebilirsiniz.
- **Geçmiş boyutu:** 100, 250, 500 (varsayılan), 1000 ya da 2000 öğe.
- **İki dil:** Türkçe ve İngilizce, yeniden başlatmadan değiştirilir.

## Çok az kaynak kullanır

| | Ölçülen |
| --- | --- |
| Menü çubuğunda beklerken bellek | yaklaşık 20 MB |
| Panel açıkken bellek | yaklaşık 30 MB |
| Boştayken işlemci | %0,1'in altında |
| Uygulama boyutu | 2,7 MB |

Clipanda 3.1.0 ile, yaklaşık 500 kayıt varken, M4 işlemcili ve macOS 26 yüklü bir Mac'te ölçüldü. Sizdeki değerler farklı olabilir, büyük görseller kopyalamak daha fazla bellek kullanır.

## Gereksinimler

- macOS 13 Ventura ya da üstü
- Apple Silicon işlemcili Mac (Intel Mac'ler desteklenmez)
- Kaynaktan derlemek için Xcode Komut Satırı Araçları

## Kaynaktan kurulum

Henüz hazır bir indirme yok. Komut Satırı Araçları yüklü değilse önce onları kurun:

```bash
xcode-select --install
```

Bu depoyu indirin ya da klonlayın, klasöründe Terminal'i açın, ardından derleyip kurun:

```bash
./build.sh --install
```

Bu komut uygulamayı derler, `/Applications` klasörüne kopyalar ve açar. Kurulu bir sürüm varsa önce `build/` klasörüne zip olarak yedeklenir. Kurmadan derlemek için `./build.sh` komutunu çalıştırın. Sonuç `build/Clipanda.app` olur.

Betik, uygulamayı anahtar zincirinizdeki ilk kod imzalama sertifikasıyla imzalar. Sertifika yoksa geçici (ad hoc) imza kullanır. Bu durumda macOS her güncellemeden sonra Erişilebilirlik iznini yeniden isteyebilir.

## Pano'dan geçiş

Pano'nun yeni adı Clipanda. Aynı şekilde, `./build.sh --install` ile kurun. **Geçmişiniz korunur:** ilk açılışta metinleriniz, görselleriniz, sabitledikleriniz ve ayarlarınız kopyalanır. Kopyalama başarısız olursa Clipanda bunu bildirir; yeniden deneyebilir, boş geçmişle başlayabilir ya da çıkabilirsiniz.

macOS, Clipanda'yı yeni bir uygulama sayar. Bu yüzden **Erişilebilirlik iznini yeniden vermeniz gerekir**. "Girişte Başlat" seçeneğini kullanıyorsanız onu da yeniden açın.

Kurulum eski `Pano.app` uygulamasını `build/` klasörüne zip olarak yedekler, sonra kaldırır. Clipanda ile Pano yan yana kayıt yapmaz: Clipanda, Pano'dan çıkmasını ister. Eski veri klasörü `~/Library/Application Support/Pano` yedek olarak durur. Kopyalamadan 14 günden uzun süre sonraki ilk açılışta ya da geçmişi temizlediğinizde ("Geçmişi Temizle…"), Pano'nun ayarlarıyla birlikte silinir. Boş geçmişle başlamayı seçtiyseniz bu klasör kendiliğinden silinmez.

## Erişilebilirlik izni

Clipanda bu izni yalnızca kullandığınız uygulamada sizin yerinize ⌘V tuşlarına basmak için ister. İzin vermezseniz seçtiğiniz öğe yine kopyalanır, kendiniz yapıştırabilirsiniz.

İzin vermek için **Sistem Ayarları › Gizlilik ve Güvenlik › Erişilebilirlik** bölümünde Clipanda'yı açın.

## Varsayılan kısayollar

| Kısayol | İşlem |
| --- | --- |
| ⇧⌘C | Geçmişi gösterir (her uygulamada çalışır) |
| ↩ | Seçili öğeyi yapıştırır |
| ⇧↩ | Düz metin olarak yapıştırır |
| ⌘1 – ⌘9 | İlk dokuz öğeden birini yapıştırır |
| ⌘C | Yapıştırmadan kopyalar |
| ⌘P | Sabitler ya da sabitlemeyi kaldırır |
| ⌘E | Düzenler |
| ⌘⌫ | Siler |
| ⌘Z | Silmeyi geri alır |
| ⌘O | Bağlantıyı tarayıcıda açar |
| ⇥ ya da ⌃1 – ⌃3 | Sekme değiştirir |
| ⎋ | Paneli kapatır |

## Gizlilik

- Clipanda'da hesap, kullanım takibi ya da eşitleme yoktur, kodu ağ isteği yapmaz. Bir bağlantıyı açtığınızda adres tarayıcınıza iletilir.
- Geçmiş `~/Library/Application Support/Clipanda` klasöründe saklanır. Bu dosyaları okuma izni yalnızca sizin macOS hesabınızdadır, ancak **Clipanda dosyaları şifrelemez**. Parola dahil kopyaladığınız her şey burada kalabilir.
- Clipanda, uygulamaların gizli ya da geçici olarak işaretlediği içeriği kaydetmez. Birçok parola yöneticisi bu işareti kullanır. Anahtar Zinciri Erişimi ve Parolalar uygulamasından kopyalananlar da kaydedilmez. İşaret koymayan bir uygulamadan kopyalanan parola kaydedilir.
- Kaydetmeyi menü çubuğundan istediğiniz zaman duraklatabilirsiniz.

## Kaldırma

Clipanda'dan çıkın ve uygulamayı `/Applications` klasöründen Çöp Sepeti'ne taşıyın. Geçmişinizi de kaldırmak için `~/Library/Application Support/Clipanda` klasörünü, yanındaki eski `Pano` klasörü hâlâ duruyorsa onu da silin. Çöp Sepeti boşaltıldıktan sonra bu işlem geri alınamaz.

## Geliştirme

Clipanda, Swift ve AppKit ile yazıldı. Üçüncü taraf bağımlılığı ya da Xcode projesi yoktur.

```bash
./test.sh
```

Testler geçici bir klasör, ayrı ayarlar ve özel bir pano kullanır, kendi geçmişinize dokunmaz. Bir bölümünü çalıştırmak için test adının bir parçasını ekleyin, örneğin `./test.sh Depo`. Testler çalışırken ekran kilitli olmasın: macOS kilitli ekranda pencere animasyonlarını tamamlamaz ve üç panel testi başarısız olur.

Yukarıdaki görseller, uydurma örnek içerikle gerçek panel kodundan iki dilde ve iki görünümde çizilir. Yeniden üretmek için:

```bash
./Tools/readme-images.sh
```

Tasarım notları: [SPEC.md](SPEC.md), [SPEC-v2.md](SPEC-v2.md) ve [SPEC-v3.md](SPEC-v3.md). Sonraki dosya öncekinin üzerine yazar.

## Lisans

[MIT](LICENSE)
