# Clipanda | Solda bul, sağda doğrula

Panoya kopyalanan birkaç öğe aynı sözcüklerle başlayabilir. 828 × 560 punto panelin solunda geçmiş taranır. Ok tuşlarıyla seçim değiştikçe sağdaki fiş aynı yerde kalır ve içeriği gösterir. Böylece uzun bir bağlantının sonunu ya da bir ekran görüntüsünün ayrıntısını yapıştırmadan önce kontrol etmek kolaylaşır.

## Görsel dil

Pandanın beyaz yüzü panonun gövdesi, iki kulağın arasındaki turkuaz mandal da klipsi oluşturur. Çivit mavisi zemin paneldeki seçimin rengini taşır. 16 ve 32 pikselde göz lekeleri büyür, beyaz yansımalar kalkar ve mandalın yuvası bir piksele oturur. Menü çubuğundaki 18 puntoluk tek renkli çizimde yüzün içi saydamdır.

Metin satırlarında kaynak uygulamanın 26 puntoluk simgesi ve adı, benzer kayıtları ayırmaya yardım eder. Çivit mavisi satır ↩ ile hangi öğenin yapıştırılacağını gösterir. Turuncu iğne sabitlenen öğeyi, sağdaki tuş etiketi hızlı yapıştırma sırasını belirtir.

Ortak değerler `Sources/Design.swift` içindedir. Renk çiftlerinde önce açık, sonra koyu tema verilir.

| Kullanım | Değer |
| --- | --- |
| Liste ve kart zemini | #FFFFFF / #232429 |
| Önizleme ve pencere zemini | #F4F5FA / #1A1B20 |
| Ana ve ikincil yazı | #191B28 / #F6F6FD ve #55596A / #B9BDCE |
| Seçim ve vurgu yazısı | #5045CE / #554AD3 ve #4437BD / #BCBAFF |
| Sistem yazısı | Arama 17, başlık 16, satır 14, gövde 13, açıklama 12, tuş 11, sayaç 10 pt |
| Sabit genişlikli yazı | Önizleme ve düzenleyici 13 pt |
| Aralıklar | 4 pt temel birim, 8 pt öğe arası, 12 ve 16 pt iç kenar |
| Köşe yarıçapı | Tuş 5, seçim 10, kart 14, panel 20 pt |

## Etkileşim

- Arama, ad ve ayarlar aynı satırda. Varsayılan düzende sekiz metin satırı veya dokuz görsel sığar. Uzun özel kısayollar alt satıra geçer.
- Önizlemeden sabitleme, kopyalama, düzenleme ve bağlantı açma yapılabilir. Geri alma ve ikinci silme onayı, listenin yerini değiştirmeden bilgi satırında görünür.
- Ayarlar aynı sekme biçimini kullanır. Düzenleyici, biçimli içeriği değiştirmenin sonucunu kaydetmeden önce açıklar.
- Okuma yüzeyleri opaktır. Yüksek kontrastta sınırlar ve yazılar belirginleşir. Hareket azaltıldığında ölçek ve solma geçişleri kapanır.
