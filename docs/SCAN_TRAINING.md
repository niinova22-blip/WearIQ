# Vücut ölçüm motoru: eğitim ve optimizasyon altyapısı (2026-11-03)

Hedef: kullanıcının boyu, kilosu ve 360° dönüş videosundan göğüs, bel ve kalça çevrelerini en düşük santimetre hatasıyla bulmak. Ağır işler (eğitim) bilgisayarda yapılıyor; ölçüm tamamen iPhone'da ve internetsiz çalışıyor.

Kurallar:
- Çalışan motor bozulmadı ve yerinden çıkarılmadı.
- Yeni model ancak gerçek mezura karşılaştırmasıyla kanıtlanırsa üretime geçebilir.

## 1. Mevcut mimari (analiz)

Uygulamadaki dönüş ölçümü şu adımlardan oluşuyor:

1. **Ön fotoğraf.** Vision iskeleti ve kişi maskesi çıkarılıyor. Seviyeler ANSUR II nüfus oranlarıyla belirleniyor (göğüs 0,728, bel 0,601, kalça 0,507 boy oranı) ve kişinin kendi omuz ve kalça eklemleri arasına geriliyor (`JointHeights`).
2. **10 saniyelik dönüş videosu.** Her karede maskenin o seviyelerdeki satır genişliği alınıyor. cm'ye çevirme: piksel × boy ÷ maskenin baş-taban yüksekliği (`RotationScanAnalyzer`).
3. **Açı.** Kol açıklığının |cos θ| sinyalinden bulunuyor (`TurnRecording.angles`).
4. **Çevre.** Her seviyede genişlik açıya karşı robust çift harmonik eğriye oturtuluyor. Çevre = π × ortalama genişlik (Cauchy formülü) × ANSUR kalibrasyonu (`TurnRecording.girths`).
5. **Birleştirme.** Sonuç 8 durak ölçümü, nüfus istatistikleri, kıyafet adımı ve gerekirse yandan ek çekimle birleştiriliyor.
6. **Kol ve bacak çevreleri.** Silüetten ölçülmüyor. Boy, kilo ve yaştan tahmin ediliyor, ölçülen göğüs/bel/kalçaya göre koşullanıyor (`AnthropometricPrior`, `GirthCorrelations`).

Mevcut doğrulamanın zayıf yanı şuydu: `FilmedTurnValidationTests` ANSUR'un en, derinlik ve çevre ölçülerine uydurulmuş **ideal kesitler** kullanıyor. Bu kesitlerde Cauchy formülü tanım gereği doğru çıkıyor. Bu yüzden testler şu gerçek etkileri hiç ölçmüyordu:
- perspektif,
- seviyenin yanlış satıra düşmesi,
- saç,
- gerçek gövde kesitleri.

## 2. Veri kaynakları ve lisanslar

| Kaynak | Lisans | Durum |
|---|---|---|
| **NVIDIA SOMA-X** (HF: nvidia/SOMA-X, GitHub NVlabs/SOMA-X) | Apache-2.0, model kartında "ready for commercial use" | ✅ Kullanıldı. Uygulamada zaten paketli olan PCA gövde modeli (`SomaBody.bin`, 32 bileşen; SizeUSA'nın 9.326 taramasından öğrenilmiş). Paketli modelde iskelet ve rig yok, bu yüzden poz değiştirilemiyor (§3). |
| **ANSUR II** (ABD Ordusu, 2012) | Kamu malı (ABD federal verisi) | ✅ Kullanıldı. 6.068 kişi, 93 mezura ölçüsü; zaten depoda. Gerçek etiketlerin kaynağı. |
| **NHANES 2017–2020** (CDC) | Kamu malı | ✅ Yalnızca test için. BMI 30+ olan 2.699 sivil. Bel ve kalça ölçülmüş; göğüs ve uyluk ANSUR ilişkilerinden tahmin. Kural gereği **eğitim etiketi olarak kullanılmadı.** |
| **Size Korea** (sizekorea.kats.go.kr) | Doğrulanamadı | ❌ Kullanılmadı. Site bu ortamdan yanıt vermedi (zaman aşımı). Herkese açık indirilebilir veri ve ticari kullanım koşulu bulunamadı; literatür verinin başvuruyla ve çoğunlukla araştırma kurumlarına verildiğini gösteriyor. Erişim ve lisans sağlanırsa aynı altyapıya eklenebilir. |
| **HSRD-100** (HF: digitalrealitylab/HSRD-100) | CC BY 4.0, ticari kullanım serbest (atıf zorunlu); dosya içi metadata "Commercial" + fiyat alanları içeriyor | ⚠️ İncelendi, eğitimde kullanılmadı. 10 kişi × 10 poz, toplam 246 GB. **Taramaların hepsi kıyafetli** (ceket, mont, kot vb.). Kural gereği çıplak vücut ölçüsü sayılamaz. Pozlar günlük hareketler (telefona bakma, yürüme, valiz çekme vb.), dönüş pozu yok. Ölçü olarak yalnızca boy ve kilo var. Kullanılabilecek yer: gerçek fotoğraflarla maske ve silüet hattının testi. Bu ise Apple Vision gerektiriyor ve Windows geliştirme makinesinde çalışmıyor (bkz. §7). |

## 3. Sentetik eğitim verisi (`ScanSimulator`, `ScanDataExport`)

Her ANSUR II kişisinin SOMA-X gövdesi o kişinin 8 ölçüsüne göre kuruluyor; çevreler 0,5 cm içinde tutuyor. Gövde, telefonun önünde dönerken simüle ediliyor:

- **Kamera:** 2,0–3,2 m uzakta, 0,6–1,3 m yükseklikte, vücudun ortasına eğik bakıyor; 70–78° dikey görüş açısı; 640–1280 px maske.
- **Seviyeler:** uygulamanın yaptığı gibi nüfus oranlarıyla yerleştiriliyor; Vision eklem hatası ±%0,6 boy.
- **Gürültü:** saç (0,5–3 cm), maske genişlemesi ve piksel gürültüsü, %5 bozuk kare, düzensiz dönüş hızı, 1 cm sallanma.
- **Kollar:** dönüşte omuz hizasında açık tutuluyor. SOMA'nın kolları iskeletsiz kaldırılamadığı için kollar çıkarıldı ve omuz dikişi kapatıldı.
- **Etiket:** aynı mesh'in mezura yöntemiyle (dışbükey zarf) ölçülen çevresi. ANSUR mezurasından farkı: göğüs 0,03, bel 0,12, kalça 0,03 cm.

Simülatörün doğrulanması: ideal koşulda (uzak kamera, gürültü yok, gerçek seviye) Cauchy formülü gerçek gövdede bel 0,06, kalça 0,09, göğüs 0,67 cm ortalama hatayla tutuyor. Geometri doğru.

Gerçek ile sentetik arasındaki farkı kapatmak için alan rastgeleleştirmesi (domain randomization) kullanıldı. Model "geniş" koşullarla eğitildi: her kayıt ya normal koşullarda ya da şu kaydırılmış koşullarda üretildi:
- 1,6–2,0 / 3,2–3,8 m mesafe,
- 0,35–0,6 / 1,3–1,55 m yükseklik,
- 64–70 / 78–84° lens,
- 480–640 px kaba maske, 2× kenar gürültüsü, 3 px genişleme,
- 6–8 / 12–16 s dönüş.

Son sınav **hiç görülmemiş** etkilerle yapıldı:
- telefon 2–5° eğik,
- kullanıcı 1–4° öne ya da arkaya eğik,
- maske bir yana daha fazla genişlemiş.

**Veri sızıntısı yok.** Bölme kişi bazında: ANSUR subject id'den hash, %70 eğitim, %15 doğrulama, %15 test. Eğitim betiği aynı kişinin iki kümede olmadığını kontrol ediyor. Test kişileri tek kayıtla temsil ediliyor; Swift testi bunlar için farklı tohumla yeni kayıtlar üretiyor.

## 4. Model (engine C, `LearnedGirthModel`)

Her seviye için 27 özellik kullanılıyor:
- Cauchy çevresi (log),
- seviyenin ±1–3% boy yukarısı ve aşağısındaki satırların göreli genişlikleri,
- 2θ ve 4θ harmonikleri (önden/yandan oran),
- maskenin üst ve taban satırı (mesafe ve kamera yüksekliği bilgisi),
- boy, log kilo, BMI, cinsiyet,
- diğer iki seviyenin göreli genişliği.

Özellikleri **tek bir Swift kodu** hesaplıyor; eğitim de telefon da aynı kodu kullanıyor. Python ile Swift'in aynı sonucu verdiği doğrulandı.

Modeller:
- ridge regresyon,
- tek gizli katmanlı ağ: 24 tanh nöron, numpy + Adam.

Doğrulama kümesinde her seviyede ağ kazandı; telefona ağ aktarıldı. Hesaplama 1 ms'nin altında, internet yok. Ağırlıklar `LearnedGirthModel+Weights.swift` dosyasında, betik tarafından üretiliyor.

## 5. Sonuçlar (test kümesi, cm)

Satırlarda MAE / RMSE / sistematik hata (bias, + büyük okuyor) var. "Mevcut" = uygulamanın bugünkü motoru, aynı karelerde. "Boy/kilo" = yalnızca boy, kilo, yaş ve cinsiyetle eğitilmiş referans.

**ANSUR test kişileri, normal koşullar (n=961)**

| | Mevcut | Yeni (C) | Boy/kilo |
|---|---|---|---|
| Göğüs | 4,76 / 5,77 / −3,35 | **1,24 / 1,56 / −0,01** | 2,85 / 3,64 / −0,16 |
| Bel | 3,48 / 4,44 / −0,68 | **1,34 / 1,76 / −0,06** | 3,56 / 4,48 / −0,29 |
| Kalça | 2,99 / 3,60 / −2,27 | **1,16 / 1,49 / −0,07** | 2,18 / 2,81 / −0,22 |

**Kaydırılmış kamera ve maske (n=961)**

| | Mevcut | Yeni (C) |
|---|---|---|
| Göğüs | 10,01 / 11,83 / +3,89 | **1,64 / 2,11 / +0,01** |
| Bel | 7,04 / 8,86 / +4,97 | **1,79 / 2,37 / −0,03** |
| Kalça | 6,26 / 8,14 / +1,12 | **1,37 / 1,74 / +0,13** |

**Görülmemiş etkiler: eğik telefon, eğik gövde, asimetrik maske (n=961)**

| | Mevcut | Yeni (C) |
|---|---|---|
| Göğüs | 7,84 / 10,04 / +0,33 | **1,73 / 2,23 / +0,34** |
| Bel | 6,26 / 8,45 / +3,52 | **1,82 / 2,38 / +0,16** |
| Kalça | 5,32 / 7,42 / −0,05 | **1,46 / 1,85 / −0,09** |

**NHANES BMI 30+ siviller (eğitimde olmayan vücut tipi, n=2.699)**

| | Mevcut (normal / görülmemiş) | Yeni C (normal / görülmemiş) |
|---|---|---|
| Göğüs | 4,80 / 7,35 | **2,34 / 2,45** (bias −1,9 / −1,3) |
| Bel | 4,67 / 6,21 | **2,24 / 3,09** (bias −0,9 / −1,1) |
| Kalça | 4,35 / 5,22 | **2,07 / 2,73** (bias −1,5 / −1,7) |

**Telefonun kendi kod yolu, uçtan uca** (`LearnedGirthModelTests`, 241 test kişisi, görülmemiş koşullar, yeni kayıtlar):

| | Yeni (C) | Mevcut |
|---|---|---|
| Göğüs | 1,70 (bias +0,45) | 8,27 |
| Bel | 1,86 (bias +0,16) | 6,22 |
| Kalça | 1,51 (bias −0,10) | 5,37 |

Bu sonuçlardan çıkanlar:
- **Mevcut motorun en büyük hatası perspektiften geliyor.** Telefon 2–3 m uzaktan görüntüdeki satırları ölçüyor; bunlar vücudun yatay kesitleri değil. Kamera kapatılınca (uzak, dar lens) hata 0,1–0,6 cm'ye iniyor.
- **İkinci hata kaynağı seviye yerleşimi:** nüfus oranları ile kişinin kendi meme ucu ve göbek yüksekliği arasındaki fark.
- **Saç ölçeği %1 küçültüyor.**
- **Bu bulgu simülasyondan geliyor.** Gerçek telefonda aynı büyüklükte olup olmadığını ancak mezura verisi gösterir.
- **Çok kilolu vücutlarda yeni model 1,5–2 cm küçük okuyor.** Eğitim ANSUR'un BMI aralığında (çoğu < 35) yapıldı. Ağır vücutlar eklenince bu hata düşer; bunun için ya gerçek ağır vücut taramaları ya da gerçek ölçülü veri gerekiyor.
- **Kol ve bacak çevreleri** (`detail_girths.py`, ANSUR gerçek etiketleri, kişi bazında bölme): mevcut doğrusal yöntem ile ağ arasındaki fark en fazla 0,06 cm. Bu yüzden değiştirilmedi. Sınır modelde değil bilgide: kollar ve bacaklar videoda doğrudan ölçülmüyor.

## 6. Üretime geçiş kuralı

C şu an yalnızca **doğrulama modunda** A ve B'nin yanında çalışıyor. Uygulamanın kaydettiği ölçü her zaman A'nın.

Doğrulama kaydı şunları saklıyor:
- C'nin sonucu,
- C'nin özellik vektörü (`turnFeatures`).

Böylece mezurayla ölçülmüş her tarama gelecekte gerçek bir eğitim örneği olabiliyor.

Bir ölçü için C'nin üretime geçmesi `EngineSelection` kuralına bağlı:
- en az 20 katılımcı,
- kişi bazında eşleştirilmiş |C−mezura| − |A−mezura| ortalaması en az 0,3 cm daha iyi,
- %95 aralık sıfırın altında.

Bu sağlanana kadar A kalıyor.

## 7. Yapılamayanlar ve eksik veriler

- **Gerçek videolarda mezuralı test yok.** Sentetik sonuçlar gerçek telefonda kanıt değil. Doğrulama modunda en az 20 kişinin mezuralı taraması gerekiyor (uygulama içi akış hazır).
- **Size Korea'ya erişilemedi.** Lisans doğrulanamadı.
- **HSRD-100 kıyafetli ve dönüş pozunda değil.** Çıplak etiket olarak kullanılamaz. Gerçek fotoğraflarla maske testi Apple Vision gerektirdiği için Windows'ta yapılamadı. macOS CI'da yapılabilir ama 246 GB'lık verinin indirilmesi ve seçilmesi gerekir.
- **SOMA-X'in iskeleti ve rig'i paketli modelde yok.** Kollar T-pozuna kaldırılamadı, çıkarıldı. Gerçek dönüşte kolların gövdeye değmesi simüle edilmiyor (uygulama bunu ani genişleme filtresiyle ayıklıyor).
- **Gerçek-sentetik farkını kapatmak için gerçek görüntü verisi kullanılmadı.** Kullanılan yöntem alan rastgeleleştirmesi ve görülmemiş koşul testleri. Gerçek mezuralı kayıtlar geldiğinde, `train.py --real validation.json` ile hem değerlendirme hem ince ayar yapılabilir.
- **NHANES'te göğüs ve uyluk ölçülmemiş.** Bu yüzden yalnızca test olarak kullanıldı. Tablodaki "boy/kilo" referansı ANSUR'a göre eğitildi; uygulamanın kendi önsel modeli ANSUR+NHANES ile eğitildiği için NHANES'te daha iyidir.

## 8. Çalıştırma

```sh
cd WearIQKit
# eğitim verisi (geniş koşullar, kişi başına 3 kayıt): ~3 dk
SCAN_DOMAIN=wide SCAN_REPEATS=3 SCAN_DATA=scan_wide.csv swift test --scratch-path .build-opt -Xswiftc -O --filter ScanDataExport
# test setleri
for D in normal shifted unseen; do SCAN_DOMAIN=$D SCAN_DATA=scan_$D.csv swift test --scratch-path .build-opt -Xswiftc -O --filter ScanDataExport; done
for D in normal unseen; do SCAN_SOURCE=nhanes SCAN_DOMAIN=$D SCAN_DATA=scan_nhanes_$D.csv swift test --scratch-path .build-opt -Xswiftc -O --filter ScanDataExport; done
cd ..
# eğitim, karşılaştırma, ağırlıkların Swift'e aktarımı (~10 s)
python scripts/scan_training/train.py scan_wide.csv scan_normal.csv scan_shifted.csv scan_unseen.csv scan_nhanes_normal.csv scan_nhanes_unseen.csv --export
# gerçek mezuralı kayıtlarla değerlendirme
python scripts/scan_training/train.py scan_wide.csv --real weariq-validation.json
# kol ve bacak çevreleri karşılaştırması
python scripts/scan_training/detail_girths.py
```

Teşhis için `SCAN_OFF=levels,hair,camera,mask,sway` etkileri tek tek kapatır.

## 9. Kilolu sivillerle yeniden eğitim (2026-12-27)

§5'teki "çok kilolu vücutlarda 1,5–2 cm küçük okuma" için NHANES BMI 30+ kişilerinin kişi bazında %70'i eğitime alındı (`SCAN_NHANES_SPLIT=person`), %15'i doğrulamaya, %15'i yalnızca sınava ayrıldı. §2'de NHANES'in eğitim etiketi olarak kullanılmadığı yazıyor; etiketler hâlâ simüle edilen mesh'in mezura çevresi, NHANES yalnızca gövde şeklini (boy, kilo, bel, kalça ölçülmüş, göğüs tahmin) belirliyor.

Eski ve yeni ağırlıklar aynı test kişilerinde, cm MAE (eski → yeni):

| Küme | n | Göğüs | Bel | Kalça |
|---|---:|---|---|---|
| NHANES BMI 30+, normal | 414 | 2,19 → 0,73 | 2,17 → 1,40 | 1,97 → 1,02 |
| NHANES BMI 30+, görülmemiş koşullar | 414 | 2,34 → 1,07 | 2,92 → 2,58 | 2,69 → 1,85 |
| ANSUR, normal | 961 | 1,24 → 1,26 | 1,34 → 1,36 | 1,16 → 1,18 |
| ANSUR, kaydırılmış | 961 | 1,64 → 1,63 | 1,79 → 1,82 | 1,37 → 1,36 |
| ANSUR, görülmemiş | 961 | 1,73 → 1,69 | 1,82 → 1,84 | 1,46 → 1,48 |
| ANSUR içinde BMI 30+, görülmemiş | 191 | 1,55 → 1,63 | 1,83 → 1,80 | 1,59 → 1,73 |

Kazanç sivil kilolu vücutlarda; ANSUR'da fark küçük, yalnız ANSUR'un kilolu (çoğu kaslı) alt grubunda kalça 0,14 cm kötüleşti. **Tümü simülasyondur**, gerçek telefonda mezurayla sınanmadı.

## 10. İki fotoğraf (ön + yan) ile dönüş videosunun karşılaştırması (2026-12-28)

Soru: 10 saniyelik dönüş videosu yerine bir ön ve bir yan fotoğraf, göğüs, bel ve kalçayı aynı doğrulukta ölçebilir mi?

**Geçiş kuralı (sonuçlar görülmeden belirlendi):** `normal` ve `unseen` ANSUR test kümelerinde, göğüs, bel ve kalçanın her birinde `iki fotoğraf MAE − engine C MAE ≤ 0,3 cm` olmalı. Biri bile aşarsa sonuç FAIL.

**Yöntem:**
- İki fotoğraf modeli `TwoViewGirthModel`, seviye başına 28 özellik. Karşısında engine C (27 özellik).
- İkisi de aynı kişi karışımıyla eğitildi: ANSUR geniş + NHANES BMI 30+ (kişi bazında bölme) geniş, kişi başına 3 kayıt. Seçim yöntemi aynı (ridge ya da ağ, doğrulama MAE'sine göre); her seviyede ikisinde de ağ seçildi.
- Sınav aynı test kişileri üzerinde. Hiçbir test kişisi eğitim ya da doğrulama satırlarında yok (betik kontrol ediyor).
- Uygulamadaki ağırlıklar değiştirilmedi.

**Sonuç (test kümesi, MAE, cm; fark = iki fotoğraf − C, + iki fotoğraf daha kötü)**

| Küme | n | Seviye | İki fotoğraf | Dönüş (C) | Fark | Kural |
|---|---:|---|---:|---:|---:|---|
| ANSUR, normal | 961 | Göğüs | 1,51 | 1,26 | +0,25 | geçti |
| | | Bel | 1,78 | 1,36 | +0,43 | **kaldı** |
| | | Kalça | 1,24 | 1,18 | +0,06 | geçti |
| ANSUR, görülmemiş | 961 | Göğüs | 2,02 | 1,69 | +0,33 | **kaldı** |
| | | Bel | 2,72 | 1,84 | +0,87 | **kaldı** |
| | | Kalça | 1,64 | 1,48 | +0,16 | geçti |
| NHANES BMI 30+, normal | 414 | Göğüs | 0,86 | 0,73 | +0,13 | (kural dışı) |
| | | Bel | 2,14 | 1,40 | +0,74 | (kural dışı) |
| | | Kalça | 1,43 | 1,02 | +0,41 | (kural dışı) |
| NHANES BMI 30+, görülmemiş | 414 | Göğüs | 1,36 | 1,07 | +0,29 | (kural dışı) |
| | | Bel | 3,39 | 2,58 | +0,81 | (kural dışı) |
| | | Kalça | 1,94 | 1,85 | +0,09 | (kural dışı) |

**GATE: FAIL.** İki fotoğraf, bu haliyle dönüş videosunun yerini tutmuyor. Kalça sınırın içinde; göğüs görülmemiş koşullarda sınırı az farkla (0,03 cm) aşıyor; asıl sorun bel (normalde +0,43, görülmemiş koşullarda +0,87 cm; %95'lik hata 4,85 yerine 7,08 cm).

**Sınırlamalar:**
- Bütün sayılar simülasyondur; gerçek telefonda mezurayla sınanmadı.
- Kollar simüle edilmiyor. Yan fotoğrafta kolun gövdeyi örtmesi bu yüzden hiç görülmüyor; gerçekte iki fotoğraf sonuçları daha kötü olabilir.
- Telefon her zaman vücudun ortasına nişan alıyor (eğim açısı buna göre belli). Gerçek kullanıcı böyle tutmayabilir.
- İki fotoğraf arasında duruş ya da nefes farkı modellenmiyor (yalnız yön ve sallanma değişiyor; öne eğilme ve telefon yana yatıklığı iki karede aynı).

**Çalıştırma** (`WearIQKit` içinden; dönüş verisi için `SCAN_DATA` + `ScanDataExport.export`, iki fotoğraf için `TWOVIEW_DATA` + `TwoViewDataExport.export`, aynı ortam değişkenleriyle):

```sh
# eğitim: SCAN_DOMAIN=wide SCAN_REPEATS=3, bir de SCAN_SOURCE=nhanes SCAN_NHANES_SPLIT=person ile
# test: SCAN_DOMAIN=normal ve unseen; NHANES için SCAN_SOURCE=nhanes SCAN_NHANES_SPLIT=person
TWOVIEW_DATA=two_normal.csv SCAN_DOMAIN=normal swift test --scratch-path .build-opt -Xswiftc -O --filter TwoViewDataExport.export
cd ..
python scripts/scan_training/train_two_view.py --train two_wide.csv two_nhanes_wide.csv --turn-train turn_wide.csv turn_nhanes_wide.csv \
  --test normal=two_normal.csv:turn_normal.csv unseen=two_unseen.csv:turn_unseen.csv \
         nhanes_normal=two_nhanes_normal.csv:turn_nhanes_normal.csv nhanes_unseen=two_nhanes_unseen.csv:turn_nhanes_unseen.csv
```

## 11. İki pozlu taramada hatayı düşürme (2026-12-28)

§10'daki sonuçtan sonra yeni fikirler denendi. **Simülasyonda ön + yan poz artık dönüş videosundan (engine C) daha az hata yapıyor.** Gerçek telefonda mezurayla henüz sınanmadı.

**Önce simülatörde iki sorun bulundu:**
- **Omuzlarda açık boşluk vardı** (düzeltildi, test eklendi). Yandan bakışta göğüs satırları olduğundan çok dar okunuyordu. §10 ve öncesindeki göğüs sayıları bu hatayı taşıyor. Uygulamadaki engine C ağırlıkları da bu hatalı veriyle eğitildi: düzeltilmiş gövdelerde, görülmemiş koşullarda göğsü ortalama 1,2 cm büyük okuyor. Ağırlıklar §12'de yeniden eğitildi.
- **Gövdeler birbirine fazla benziyordu.** Sekiz ölçüsü aynı olan iki kişinin göbek yüksekliği simülasyonda 0,2 cm, gerçekte (ANSUR II) 1,5 cm oynuyor. Maske hataları da her karede bağımsızdı. Bu yüzden sonuçlar iki varsayımla veriliyor. "Sıkı" olanda kişiye özgü gövde şekli ve kareler boyunca süren maske hatası var; güvenilecek olan odur.

**En iyi düzen:** önden 10 kare, yana dönerken 20 kare, yandan 10 kare; toplam yaklaşık 4 saniye. Kullanıcı ek bir şey yapmıyor.

**Sonuç** (test kişileri, daha önce kullanılmamış çekimler, MAE, cm; iki poz / engine C). İki motor da aynı yöntemle yeniden eğitildi:

| Küme | n | Göğüs | Bel | Kalça |
|---|---:|---|---|---|
| Sıkı, normal | 961 | 1,23 / 1,41 | 1,25 / 1,66 | 1,07 / 1,20 |
| Sıkı, görülmemiş | 961 | 1,47 / 1,86 | 1,71 / 2,20 | 1,22 / 1,56 |
| Sıkı, NHANES BMI 30+, normal | 414 | 0,66 / 0,88 | 1,33 / 2,03 | 0,83 / 1,28 |
| Sıkı, NHANES BMI 30+, görülmemiş | 414 | 0,91 / 1,16 | 2,07 / 2,76 | 1,18 / 1,85 |
| Eski varsayım, normal | 961 | 0,88 / 1,23 | 0,81 / 1,28 | 0,82 / 1,16 |
| Eski varsayım, görülmemiş | 961 | 1,29 / 1,59 | 1,24 / 1,80 | 1,09 / 1,48 |

§10'daki geçiş kuralı (en fazla 0,3 cm daha kötü) iki varsayımda da her ölçüde sağlanıyor.

**Belde neyin ne kazandırdığı** (doğrulama kişileri, sıkı varsayım, cm):

| Adım | Bel hatası |
|---|---:|
| §10'daki yöntem, tek kare | 2,37 |
| Poz başına 10 karenin ortancası | 2,24 |
| Bütün gövdenin genişlik profili, perspektif düzeltilmiş | 1,95 |
| Yan görünüşün orta çizgisi (karın, göğüs, kalça çıkıntısı) | 1,83 |
| Daha büyük ağ, dört ağın ortalaması | 1,79 |
| Yana dönerken çekilen kareler | 1,55 |

45 derecelik üçüncü poz beli yalnızca 0,13 cm iyileştirdi; dönüş kareleri bunun iki katını verdiği için gerek kalmadı.

**Uygulamaya aktarırken iki şart:**
- **Kareler hareket sensörüyle dik çevrilmeli.** Çevrilmeyince, telefon 2–5° yana yatıkken bel hatası 1,83 yerine 2,29 cm oldu; eski varsayımda da geçiş kuralı sağlanmadı (2,32'ye karşı 1,78). Bu düzeltme o sonuç görüldükten sonra eklendi, bu yüzden tablo yeni çekimlerle hesaplandı. Aynı düzeltme engine C'yi neredeyse hiç değiştirmiyor (bel 2,20 → 2,19).
- **Eğitimde telefon biraz yanlış nişanlanmalı, kişi biraz eğik durmalı** (`TWOVIEW_AIM=2 SCAN_CROOKED=2`). Yoksa 2° nişan hatası göğse yaklaşık 0,3 cm ekliyor. Böyle eğitilince kayıp kalmıyor, görülmemiş koşullarda bel de 1,71'den 1,60'a iniyor.

**Sınırlamalar:**
- Kollar simüle edilmiyor. Yan pozda sarkan kol bel ya da göğüs kenarını örtebilir; en büyük belirsizlik bu.
- Simülasyondaki erkek gövdelerinde göbek gerçektekinden yaklaşık 5 cm yukarıda. İki motor da bunu öğreniyor; gerçek kişilerde bel sistematik olarak kayabilir.
- Engine C'ye bu fikirler (tam profil, eğim, lens) uygulanmadı; uygulanırsa o da iyileşebilir.
- Nefes, kıyafet ve yanlış girilen boy ya da kilo simüle edilmiyor.
- Test kişileri önceki turlarda da kullanıldı; yalnızca çekimleri yeni.
- Bu bölümdeki ağırlıklar uygulamaya aktarılmadı; uygulamaya girenler §12'de.

**Çalıştırma:** §10'daki komutlar; sıkı varsayım için `SCAN_BODIES=varied SCAN_MASK=correlated SCAN_SHAPES=4 SCAN_REPEATS=3`, eski varsayım için `SCAN_REPEATS=12`, test çekimleri için `SCAN_SPLIT=test SCAN_SEED=4052`.

## 12. Uygulamaya giren motorlar (2026-12-28)

Tüm sayılar simülasyondur. Gerçek telefonda mezurayla sınanmadı.

### İki pozlu tarama: `TwoPoseScan`

Uygulama her kareyi `ScanPicture`'a, kareleri de `TwoPoseScan`'e verir. Sonuç göğüs, bel ve kalça ile belirsizlikleridir. Bir şey eksikse ya da model böyle bir girdi görmediyse sonuç boş döner, tahmin yapılmaz.

**Eğitim ve telefon aynı kodu kullanıyor.** Simülatör artık her kareyi gerçek bir maske olarak çiziyor (telefonun yana yatıklığıyla birlikte), eklemleri ve sensör okumasını ekliyor ve hepsini uygulamanın koduna ölçtürüyor. §11'de kenarlar maske çizilmeden hesaplanıyordu. İki fark daha var:
- Omuz ve kalça yüksekliği artık resimdeki satırdan, perspektif geri alınarak bulunuyor.
- Resme sığmayan kişi geri çekiliyor, çok küçük görünen yaklaşıyor (uygulama da bunu istiyor).

**Eğitim:** sıkı varsayım, `TWOVIEW_AIM=2 SCAN_CROOKED=2`, kişi başına 12 çekim. **Sınav:** §11'deki kişiler ve gövdeler, 2° nişan hatası. MAE, cm; iki poz / aynı yöntemle eğitilmiş engine C:

| Küme | n | Göğüs | Bel | Kalça |
|---|---:|---|---|---|
| ANSUR, normal | 961 | 1,22 / 1,46 | 1,23 / 1,66 | 1,05 / 1,20 |
| ANSUR, görülmemiş | 961 | 1,44 / 1,76 | 1,65 / 2,18 | 1,24 / 1,50 |
| NHANES BMI 30+, normal | 414 | 0,68 / 0,86 | 1,34 / 2,08 | 0,86 / 1,39 |
| NHANES BMI 30+, görülmemiş | 414 | 0,83 / 1,03 | 1,82 / 2,67 | 1,12 / 1,79 |

Swift'te aynı 961 kişi, maskeden sonuca kadar, her ölçüde Python ile 0,01 cm içinde aynı çıktı (`TwoPoseAccuracyTests`, hepsi için `TWOVIEW_EVERY=1`).

**Belirsizlik** doğrulama kişilerindeki RMSE'nin iki katı: göğüs 3,2, bel 4,1, kalça 3,0 cm; ağlar birbirinden ayrıldıkça büyüyor. İki kat bir ölçüm değil, varsayım: literatürde gerçek kişilerdeki hata sentetiktekinin 2–3 katı.

**Girdiler yanlışsa** (81 kişi, görülmemiş koşullar, göğüs / bel / kalça MAE; doğrusu 1,48 / 1,37 / 1,21):
- Eğim işareti ters: 2,13 / 1,53 / 1,39; taramaların yalnız beşte biri reddediliyor. İşaret telefonda ayrıca kontrol edilmeli.
- Yana yatıklık işareti ters: 1,54 / 1,90 / 1,45.
- Kilo 5 kg fazla girilmiş: 2,96 / 2,56 / 2,47.
- Boy 3 cm fazla girilmiş: 1,45 / 1,38 / 1,21.

### Dönüş videosu: engine C'nin yeni ağırlıkları

Omuzları kapalı gövdelerle, sıkı varsayım ve `SCAN_CROOKED=2` ile yeniden eğitildi (yöntem `train.py`, tek ağ). Aynı test çekimlerinde MAE (bias), cm, eski → yeni:

| Küme | Göğüs | Bel | Kalça |
|---|---|---|---|
| Sıkı, ANSUR normal | 1,73 (+0,02) → 1,48 (−0,04) | 2,10 (+0,14) → 1,70 (−0,19) | 1,27 (+0,06) → 1,21 (−0,10) |
| Sıkı, ANSUR görülmemiş | 2,34 (+0,76) → 1,78 (+0,34) | 2,60 (+0,54) → 2,22 (+0,20) | 1,75 (+0,12) → 1,52 (−0,04) |
| Sıkı, NHANES normal | 1,10 (+0,23) → 0,87 (−0,18) | 2,53 (−0,37) → 2,27 (−0,61) | 1,41 (+0,09) → 1,41 (−0,23) |
| Sıkı, NHANES görülmemiş | 1,52 (+0,69) → 1,10 (+0,25) | 3,56 (0,00) → 2,77 (−0,32) | 2,23 (+0,15) → 1,81 (−0,15) |
| Eski varsayım, ANSUR normal | 1,41 (+0,27) → 1,38 (+0,23) | 1,34 (+0,16) → 1,52 (−0,12) | 1,15 (−0,02) → 1,17 (−0,16) |
| Eski varsayım, ANSUR görülmemiş | 2,05 (+0,97) → 1,68 (+0,51) | 1,95 (+0,55) → 1,95 (+0,30) | 1,55 (+0,03) → 1,40 (−0,05) |
| Eski varsayım, NHANES normal | 0,88 (+0,38) → 0,74 (+0,03) | 1,34 (+0,19) → **2,13** (−0,32) | 1,04 (−0,05) → **1,26** (−0,24) |
| Eski varsayım, NHANES görülmemiş | 1,27 (+0,86) → 0,96 (+0,43) | 2,66 (+0,34) → 2,62 (+0,06) | 1,82 (+0,11) → 1,59 (−0,10) |

Sıkı varsayımda hiçbir ölçü kötüleşmedi. Birbirine çok benzeyen eski gövdelerde bel kötüleşti (en çok kilolularda, 1,34 → 2,13): eski ağırlıklar o benzerliği ezberlemişti. Belirtilen belirsizlik de büyüdü: göğüs 3,35 → 3,77, bel 4,42 → 5,76, kalça 3,21 → 3,85 cm.

**Çalıştırma** (`WearIQKit` içinden, ortak: `SCAN_NHANES_SPLIT=person SCAN_BODIES=varied SCAN_MASK=correlated`; her biri `SCAN_SOURCE=ansur` ve `nhanes` ile):

```sh
# eğitim (~17 dk); engine C için TWOVIEW_DATA yerine SCAN_DATA ve ScanDataExport.export, TWOVIEW_AIM olmadan
SCAN_SEED=1 SCAN_SPLIT=train,val SCAN_DOMAIN=wide SCAN_SHAPES=4 SCAN_REPEATS=3 SCAN_CROOKED=2 TWOVIEW_AIM=2 TWOVIEW_DATA=wide_ansur.csv \
  swift test --scratch-path .build-opt -Xswiftc -O --filter TwoViewDataExport.export
# test: SCAN_DOMAIN=normal ve unseen
SCAN_SEED=4052 SCAN_SPLIT=test SCAN_DOMAIN=normal TWOVIEW_AIM=2 TWOVIEW_DATA=test_ansur_normal.csv swift test --scratch-path .build-opt -Xswiftc -O --filter TwoViewDataExport.export
cd ..
# §10'daki komut, sonuna --export: ağırlıklar Resources/TwoViewGirths.bin'e yazılır
python scripts/scan_training/train_two_view.py --train ... --turn-train ... --test ... --export
# engine C: ilk dosyada ansur ve nhanes eğitim satırları ile test satırları bir arada
python scripts/scan_training/train.py c_train.csv turn_unseen.csv --export
```
