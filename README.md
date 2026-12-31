# Tarayıcı

iPhone'un LiDAR sensörüyle araç parçalarını 3B tarayan, ölçüm alan, kalibre eden ve STL/OBJ olarak dışa aktaran iOS uygulaması.

Uygulama açılışta bir menü gösterir ve iki bölüm barındırır: **3B Tarayıcı** (bu depo) ve **Kamera** (kadraj koçu, sahne tarama, dış çerçeveler). Kamera bölümünün kaynağı ayrı depodadır: https://github.com/EminKandemir/kadraj. İkisi tek uygulamadır, çünkü ücretsiz Apple ID ile telefonda aynı anda en fazla 3 yan yüklenmiş uygulama olabilir. Derleme sırasında CI kamera deposunu `vendor/kadraj` altına alır; `project.yml` oradaki `KadrajUI` paketini kullanır.

## Gereksinimler

- LiDAR'lı iPhone (Pro modeller)
- iOS 27 veya üstü (kamera bölümündeki sahne tarama yüzünden)
- Windows PC, USB kablosu
- Apple ID (ücretsiz hesap yeterli)

## Kurulum

Uygulama App Store'da değildir. GitHub Actions'ın derlediği `.ipa` dosyasını Sideloadly ile iPhone'una kendin yüklersin.

### 1. IPA dosyasını indir

1. Depoyu aç: https://github.com/EminKandemir/tarayici
2. **Actions** sekmesine git.
3. `feat/v1` dalındaki (ileride `main`) en son başarılı **build** çalışmasını seç.
4. (Artifact indirmek için GitHub'da oturum açmış olman gerekir.) Sayfanın altındaki **Artifacts** bölümünden `Tarayici-ipa` dosyasını indir.
5. İnen zip dosyasını aç; içinden `Tarayici.ipa` çıkar.

### 2. Sideloadly'yi kur

1. https://sideloadly.io adresinden Sideloadly'yi indir ve kur.
2. Sideloadly sitesindeki yönergelere göre iTunes / Apple aygıt sürücülerini de kur (Windows'ta iPhone'un tanınması için gerekir).

### 3. Yükle

1. iPhone'u kabloyla bilgisayara bağla; telefonda **Bu Bilgisayara Güven** sorusuna onay ver.
2. Sideloadly'yi aç; `Tarayici.ipa` dosyasını pencereye sürükle.
3. Apple ID'ni gir (ücretsiz hesap çalışır) ve **Start**'a bas.
4. Apple ID yalnızca kendi bilgisayarındaki Sideloadly'ye girilir. Bu depoya hiçbir yerde yazılmaz, depoda saklanmaz.

### 4. Geliştirici Modu

iOS 16 ve üstünde **Geliştirici Modu** anahtarı genellikle ancak geliştirici imzalı bir uygulama yüklendikten sonra görünür; bu yüzden yüklemeden sonra açılır.

1. **Ayarlar > Gizlilik ve Güvenlik > Geliştirici Modu** yolunu aç ve etkinleştir.
2. iPhone yeniden başlar; açılışta onayla.

### 5. Geliştiriciye güven ve aç

**Ayarlar > Genel > VPN ve Cihaz Yönetimi** > geliştirici profilin (Apple ID'n) > **Güven**. Sonra uygulamayı aç.

### Ücretsiz Apple ID sınırları

- Uygulama **7 günde bir yeniden yüklenmelidir** (aynı adımları tekrarla; önce önemli taramaları dışa aktar).
- Aynı uygulamanın üzerine yeniden yüklemek taramaları korur; uygulamayı silmek taramaları da siler. Önemli taramaları önce dışa aktar.
- Aynı anda en fazla **3** yan yüklenmiş uygulama olabilir.

## Kullanım

1. **Yeni tarama**: bir ad ver ve modu seç.
   - **Alan**: araçta takılı duran parçalar (ör. motor bölmesi).
   - **Nesne**: sökülmüş, masada duran ve etrafında dönülerek taranan parçalar.
2. **Tarama**: telefonu yavaşça gezdirerek yüzeyi doldur.
3. **Model oluşturma**: taramayı bitirince model oluşturulur.
4. **Ölçüm**: modelde iki noktaya dokun, mesafe gösterilir.
5. **Kalibre et**: kumpasla ölçtüğün gerçek değeri milimetre olarak gir (ör. `120,5`). Model ölçeği buna göre düzeltilir.
6. **Dışa aktar**: STL veya OBJ, birim milimetre. Fusion 360'ta içe aktarırken birimi **mm** seç. **Biçim** seçicisinde USDZ de vardır; USDZ metre cinsindedir ve kalibre edilmez (yalnızca görüntüleme içindir).

### İpuçları

- Siyah ve parlak yüzeyler LiDAR'ı bozar. Mat sprey veya talk pudrası ile matlaştır.
- **Log** ekranı hata ayıklama içindir; sorun olursa buradaki kayıtlara bak.

## Hassas tarama (PC ile)

Telefon keskin fotoğraf çeker; Windows bilgisayar modeli hesaplar (COLMAP, ekran kartı ile) ve basılı işaretçilerden gerçek milimetre ölçüsüne getirir. Tam model bilgisayarda kalır, telefona küçültülmüş bir kopya iner.

### Bir kez yapılacaklar

1. Taramalar listesindeki **İşaretçi**'yi aç, PDF'yi paylaş ve A4'e **%100 ölçekte** yazdır ("sayfaya sığdır" kapalı).
2. Kâğıttaki X ve Y çizgilerini kumpasla ölç ve aynı ekrana gir. Yazıcının ölçek sapması böyle düzeltilir.
3. İkinci sayfadaki iki şeridi kes. Kâğıdın sığmadığı yerlerde (araç içi) şeritleri kullan.
4. Bilgisayarda COLMAP 4.2.1'in CUDA'lı Windows paketini `pc\tools\colmap\` altına aç (`pc\tools\colmap\bin\colmap.exe` olmalı). Python 3.13, `numpy` ve `opencv-python` gerekir.
5. `pc\baslat.bat` dosyasını çalıştır. Windows güvenlik duvarı sorarsa **yalnızca "Özel ağlar"** kutusunu işaretle. Pencerede yazan adresi ve kodu uygulamadaki "PC'de hassas model" ekranına gir.

### Her taramada

1. **Yeni tarama** → **Hassas**.
2. İşaretçi kâğıdını nesnenin altına, ya da şeritleri nesnenin yanına koy. Çekim boyunca yerleri değişmemeli.
3. **Odağı ve ışığı kilitle**'ye bas.
4. Nesnenin etrafında üç halkayı (alçak, orta, üst) doldur. Telefon sabit durunca fotoğraf kendiliğinden çekilir.
5. **Bitir**, sonra **PC'ye gönder ve hesapla**. Telefon ve bilgisayar aynı Wi-Fi ağında olmalı.
6. Sonuç bilgisayarda `E:\Taramalar\<ad>_<tarih>\` klasörüne yazılır: `_mm.stl`, `_mm.obj`, `_mm.ply` ve `rapor.txt`. Telefonda rapor (ölçek kaynağı, kontrol hatası) ve küçültülmüş model görünür.

**Masayı ve çevreyi kes** ayarı: nesne kâğıdın üstünde duruyorsa açık bırak; kâğıt, masa ve arka plan silinir. Araç içinde, yerinde taramada **kapat**: açık kalırsa kâğıt sınırının dışındaki her yer, taradığın parça da dahil, silinir.

Ayrıntılar: [pc/BENIOKU.md](pc/BENIOKU.md).

## Bilinen sınırlar

- **Alan** modu nesne algılamayı atlayarak çalışır. Gerçek cihazda doğrulanması gerekir.
- Cihaz üzerindeki model ayrıntı düzeyi "reduced"dır (azaltılmış).
- Doğruluk: **Nesne** modunda hedef ±1 mm'dir (hedef, garanti değil). **Alan** modunda birkaç mm beklenmelidir.
- **Hassas** mod ve PC hesabı yalnızca bilgisayarda üretilmiş sahte fotoğraflarla denendi; gerçek cihazda doğrulanması gerekir. Rapordaki kontrol hatası ölçeğin doğruluğudur, yüzey ayrıntısının değil.
