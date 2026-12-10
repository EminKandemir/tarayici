# iPhone 3D Tarama Uygulaması — Tasarım (v1)

Tarih: 2026-12-11

## Amaç ve neden

Kullanıcı, LiDAR'lı bir iPhone Pro ile küçük nesneleri ve araç iç parçalarını
(orta konsol, konsol cebi vb.) tarayıp, modeli bilgisayara **doğru ölçekte**
aktarmak ve CAD'de (ör. Fusion 360) üzerine yeni parça tasarlamak istiyor.
App Store'daki tarama uygulamaları ücretli; kendi aracını istiyor.

## Hedefler

- **İki tarama modu, ikisi de ana özellik** (kullanıcı kararı):
  - **Alan modu:** araçta takılı, sökülemeyen parçalar (konsol cepleri vb.).
    Asıl kullanım bu. Doğruluk birkaç mm beklenir.
  - **Nesne modu:** sökülüp masada etrafında dönülerek taranan parçalar.
    ±1 mm hedefi bu mod için.
  Object Capture, cihaz üstü. Alan modu iOS 18+ gerektirir.
- Modeli cihazda oluşturma (USDZ).
- Modelde iki noktaya dokunup mesafe ölçme.
- **Ölçek kalibrasyonu:** iki nokta seç, kumpasla ölçülen gerçek değeri (mm)
  gir, model tek bir uniform ölçek faktörüyle düzeltilir.
- Dışa aktarma: **STL ve OBJ (milimetre birimiyle)**, USDZ. Paylaşım sayfası
  (Dosyalar, AirDrop vb.).
- Taramaların cihazda listelenmesi (ad, tarih, ölçek faktörü).

## Hedef dışı (v1)

- Basılı referans kartla otomatik ölçek (yaklaşım B, sonraki sürüm).
- Ham LiDAR canlı mesh taraması (yaklaşım C, elendi).
- Model düzenleme (kesme, delik kapatma, sadeleştirme).
- Bulut, hesap, senkronizasyon. App Store yayını.

## Anti-hedefler (çalışsa bile başarısızlık sayılır)

- Dışa aktarılan dosya CAD'de yanlış ölçekte açılıyor (ör. metre/mm karışması,
  1000 kat küçük/büyük).
- Kalibrasyon ekranda doğru görünüp dışa aktarılan dosyaya yansımıyor.

## Kısıtlar

- Kullanıcıda Mac yok, Windows var. Ücretsiz Apple ID.
- Derleme: GitHub Actions macOS runner, **imzasız** `.ipa`. Depo **herkese
  açık** (kullanıcı kararı): macOS dakikaları sınırsız. Depoya kişisel bilgi,
  Apple ID veya imza dosyası konmaz.
- Kullanıcının cihazı iOS 27.2.1. Minimum hedef iOS 18 (alan modu); runner'da
  iOS 27 SDK'lı en güncel Xcode seçilir.
- Kurulum: Windows'ta Sideloadly ile ücretsiz Apple ID imzası, kablo ile.
  7 günde bir yeniden kurulum; en fazla 3 uygulama.
- Hata ayıklayıcı yok, her deneme ~10–15 dk. Bu yüzden: hata durumları ekranda
  okunur mesajla gösterilmeli, uygulama içi basit bir log görüntüleyici olmalı.
- Windows'ta `.xcodeproj` elle yazılmaz: **XcodeGen** (`project.yml`) CI'da
  projeyi üretir.
- Cihaz: LiDAR'lı iPhone Pro. Uygulama desteklenmeyen cihazda açıklayıcı mesaj gösterir
  (`ObjectCaptureSession.isSupported`).

## Yaklaşımlar

- **A. Object Capture + elle kalibrasyon — SEÇİLDİ.** Tek kumpas ölçümüyle
  ±0,5–1 mm hedefi; geliştirmesi en basit. Bedeli: her taramada bir kumpas
  ölçümü; araçta takılı parçalarda detay düşer.
- B. A + basılı referans kart: kumpas gerekmez ama kart basma/yerleştirme ve
  ~1 hafta ek iş. v2'ye bırakıldı.
- C. Ham LiDAR mesh: ±1 cm, kaba yüzey; parça tasarımı için yetersiz. Elendi.

Kullanıcı A'yı seçti.

## Kullanıcının kararları

- Kullanım amacı: modeli bilgisayara aktarıp üzerine parça tasarlamak.
- Yaklaşım A.
- Ücretsiz geliştirme yolu (GitHub Actions + Sideloadly).

## Teknik kararlar (Claude'un seçimi, düzeltilebilir)

- Swift + SwiftUI, RealityKit `ObjectCaptureSession` / `ObjectCaptureView`,
  `PhotogrammetrySession` cihaz üstü.
- Görüntüleme ve ölçüm: SceneKit (`SCNView`, `hitTest` ile yüzeyde nokta).
- Dışa aktarma: Model I/O (`MDLAsset`); ölçek, dışa aktarmadan önce vertex
  koordinatlarına uygulanır (transform'a bırakılmaz — STL transform taşımaz);
  metre → mm çevrimi (×1000) aynı adımda.
- Depolama: uygulamanın Documents klasörü, tarama başına bir klasör
  (görüntüler, USDZ, `meta.json`: ad, tarih, ölçek faktörü).
- Arayüz Türkçe.

## Akış

1. Liste ekranı → "Yeni tarama".
2. Mod seçimi (Alan / Nesne), sonra Object Capture rehberli çekim.
3. Model oluşturma (ilerleme çubuğu).
4. Görüntüleyici: modeli döndür, iki noktaya dokun → mesafe (mm).
5. "Kalibre et": seçili mesafe için gerçek değeri gir → ölçek faktörü kaydedilir.
6. "Dışa aktar": STL / OBJ / USDZ → paylaşım sayfası.

## Builder'a kalanlar

- `PhotogrammetrySession`'ın iOS'ta desteklediği detay seviyesi (muhtemelen
  yalnızca `.reduced`) — kodda kontrol edilip en yükseği seçilecek.
- Alan modunun hangi iOS sürümünde ve nasıl açıldığı.
- `MDLAsset`'in STL dışa aktarımını doğrudan destekleyip desteklemediği;
  desteklemiyorsa basit bir ASCII/binary STL yazıcı.
- CI iş akışı ayrıntıları (Xcode sürümü, runner imajı, artifact adı).

## Doğrulama

- CI: proje derleniyor, `.ipa` artifact üretiliyor.
- Cihazda: bilinen ölçülü bir nesne (ör. 100 mm cetvel parçası veya kutu)
  taranır, kalibre edilir, STL Fusion 360'ta açılıp ölçülür; fark ≤1 mm.
  **Bu bir hedef, geçme/kalma kapısı değil** (Claude'un kararı): cihaz üstü
  model kaba olabilir, parmakla nokta seçmek birkaç mm kaydırabilir.
- Nokta seçme yardımı v1'de var (Claude'un kararı): dokunulan yerde büyüteç
  ve en yakın vertex'e yapışma; kalibrasyon için aynı ölçüm 3 kez alınıp
  ortalaması kullanılabilir.
