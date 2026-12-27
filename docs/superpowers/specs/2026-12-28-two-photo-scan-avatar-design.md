# İki fotoğraflı tarama ve kişiye benzeyen avatar

## Amaç ve neden
Bugünkü tarama zor ve uzun, ölçüm doğruluğu yetersiz, avatar kullanıcıya benzemiyor. Hedef: iki boydan fotoğraf ve bir yüz fotoğrafıyla daha kolay tarama, daha doğru ölçü ve tanınır bir avatar.

## Hedefler
- Akış: telefonu yasla, önden poz, yandan poz, sonuç. Video dönüşü yok.
- Kullanıcının yazdığı boy ölçek olarak kullanılır. Kilo ve cinsiyet de modele girer.
- Telefonun eğimi (hareket sensörü) ve lens açısı (kamera) okunur ve perspektif hesabında kullanılır.
- Avatar vücudu, ölçüleri veren aynı 3D modelden (SOMA-X) gelir.
- Avatarda kullanıcının yüzü, saç rengi ve ten rengi görünür. Benzerlik "tanınır" düzeyindedir.
- Fotoğraflar ve hesap telefonda kalır.

## Hedef olmayanlar
- Fotoğraf gerçekliğinde avatar, sunucu, ücretli API.
- LiDAR ya da derinlik sensörüne bağımlılık, boyutu bilinen referans nesne.
- Kumaş fiziği, ürün okuma, birimler, arayüz renkleri (ayrı işler, sonraki turlar).

## Başarısızlık sayılacaklar
- Simülasyonda iyi görünüp mezurayla bugünkünden kötü çıkması.
- Ek pozlar yüzünden taramanın yine uzaması.
- Avatarın gösterdiği vücudun ölçü ekranıyla çelişmesi.

## Kısıtlar
- Windows'ta yalnızca WearIQKit derlenip test edilir; uygulama GitHub Actions'ta derlenir.
- Ticari kullanıma uygun gerçek fotoğraf + mezura verisi bulunamadı (BodyM ticari kullanıma kapalı).
- Eğitim: ANSUR II, NHANES (kamu malı) ve SOMA-X (Apache-2.0) ile üretilen sanal çekimler.

## Yaklaşımlar
| Yol | Artı | Eksi |
|---|---|---|
| **A. İki fotoğraf + kendi modelimiz (seçildi)** | Kısa, telefonda, eldeki verilerle eğitilir | Dönüşten daha az bilgi taşır |
| B. SAM 3D Body | Gerçek fotoğraflarla eğitilmiş | Büyük ihtimalle sunucu, maliyet, gizlilik |
| C. Dönüşü iyileştirmek | Az değişiklik | Tarama yine zor ve uzun |

Avatar için seçilen düzey: şekil + görünüş (yüz, saç, ten).

## Boy ve kilo ne kadarını söyler
ANSUR II üzerinde, kişilerin %30'u sınama için ayrılarak, ortalama hata (cm, göğüs / bel / kalça):

| Girdi | Erkek | Kadın |
|---|---|---|
| Yalnız boy | 6,7 / 9,0 / 5,7 | 6,2 / 7,6 / 5,6 |
| Boy + kilo + yaş | 2,4 / 3,2 / 2,1 | 3,2 / 3,8 / 2,3 |
| Boy + kilo + yaş + kusursuz ön/yan genişlik | 1,6 / 1,1 / 1,1 | 1,5 / 1,4 / 1,0 |

Son satır kamera hatası içermez; alt sınır gibi okunmalı. Sonuç: boy tek başına yetmez, fotoğraf gerekli.

## Tasarım
1. **Yaslama:** ekranda eğim göstergesi; uygun aralığa girince devam.
2. **Ön poz:** kollar gövdeden hafif açık; poz doğru ve sabitken otomatik çekim, sesli yönlendirme.
3. **Yan poz:** "yana dön", otomatik çekim.
4. **Yüz fotoğrafı:** yakın çekim, isteğe bağlı. Atlanırsa avatar yalnız ten rengini alır.
5. **Hesap:** iki silüet, iskelet, eğim, lens, boy, kilo, cinsiyet. Öğrenilmiş model göğüs, bel ve kalçayı verir; SOMA-X bu silüet ve çevrelere oturtulur.
6. **Belirsizlik:** bol kıyafet ya da tutarsız silüet varsa aralık genişler; en fazla bir ek poz istenir.
7. **Kıyafet:** tarama öncesi dar kıyafet ve toplu saç önerilir.

## Sıra ve karar kapıları
1. **Simülasyon (Windows):** iki görünüm + eğim/lens ile model eğitilir, bugünkü dönüş modeliyle aynı sanal kişilerde karşılaştırılır. Göğüs, bel ya da kalçada hata 0,3 cm'den fazla kötüyse devam etmeden konuşulur.
2. Uygulamada yeni akış. Eski dönüş taraması test kullanıcıları için seçenek olarak kalır.
3. **Mezura:** en az kendi ölçülerinle iki yöntem karşılaştırılır; sonra eski akış kaldırılır ya da korunur.
4. Avatarda görünüş (yüz, saç, ten).

## Riskler
- Gerçek telefonda doğruluk bilinmiyor; bir iki kişilik mezura eğilim gösterir, kanıt sayılmaz.
- SOMA-X'e fotoğraftan yüz giydirmenin ne kadar benzeyeceği denenmeden bilinmiyor.

## Uygulayıcıya bırakılanlar (benim kararım)
Model mimarisi, eğim eşikleri, ekran metinleri (sade, mevcut temayla), fotoğrafların silinme zamanı: ham boydan fotoğraflar hesap bitince silinir, yalnız yüz dokusu ve sayılar saklanır.
