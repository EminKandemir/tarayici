# Tarayıcı PC

Telefondaki tarayıcı uygulamasının gönderdiği fotoğraflardan bu bilgisayarda
hassas 3B model hesaplar (COLMAP ile), modeli basılı işaretlerle gerçek
milimetre ölçüsüne getirir ve CAD için diske yazar. Telefona küçültülmüş bir
önizleme geri gönderilir.

## Kurulum (bir kez)

- Python 3.13 ile `numpy` ve `opencv-python` (aruco modülü ile).
- COLMAP 4.2.1, CUDA'lı Windows paketi (`colmap-x64-windows-cuda.zip`,
  github.com/colmap/colmap sürümler sayfası). `tools\colmap\` altına açın;
  `tools\colmap\bin\colmap.exe` olmalı. Bu klasör depoya girmez.

## Başlatma

1. `baslat.bat` dosyasına çift tıklayın (ya da `py -3.13 tarayici_pc.py`).
2. Açılan pencerede **Adres**, **Port** ve **Kod** yazar. Bu üçünü telefondaki
   uygulamada "PC'ye gönder" ayarına yazın. Kod bir kez üretilir, hep aynı
   kalır; yalnızca bu pencerede gösterilir (`ayar.json` içinde durur).
3. Telefon ve bilgisayar aynı Wi-Fi ağında olmalı. Pencere açık kaldıkça
   program çalışır; kapatmak için `Ctrl+C`.

Seçenekler: `--port 9000` (başka port), `--host 127.0.0.1` (yalnızca bu
bilgisayardan erişim, deneme için).

## Güvenlik duvarı sorusu

İlk çalıştırmada Windows "Python'un ağlara erişmesine izin verilsin mi?" diye
sorar. Bu, telefonun bu bilgisayara bağlanabilmesi içindir.
**Yalnızca "Özel ağlar" (ev ağı) kutusunu işaretleyip izin verin; "Ortak
ağlar" kutusunu işaretlemeyin.** Program internete bir şey göndermez; yalnızca
ev ağınızdan gelen ve doğru kodu bilen bağlantıları kabul eder.

## Sonuçlar nerede?

`E:\Taramalar\<ad>_<tarih_saat>\` klasöründe:

| Dosya | Ne işe yarar |
|---|---|
| `<ad>_mm.stl` | Model, milimetre. Fusion / 3B yazıcı için |
| `<ad>_mm.obj`, `<ad>_mm.ply` | Aynı model, başka programlar için (PLY renkli) |
| `rapor.txt` | Okunabilir özet: ölçeklendi mi, hata kaç mm, dosyalar nerede |
| `rapor.json` | Aynı bilgiler, telefon uygulaması için |

İşaretler görülmediyse dosya adı `_mm` yerine `_olceksiz` olur: o model gerçek
ölçüde **değildir**.

Ara dosyalar (gelen fotoğraflar, COLMAP günlüğü) `E:\Taramalar\_isler\<iş no>\`
altında kalır; yer açmak için eski iş klasörlerini silebilirsiniz.

## Kesme ayarı

Telefondaki "Masayı ve çevreyi kes" ayarı açıksa ve A4 işaret sayfası
görüldüyse model sayfanın çevresine göre kesilir: sayfanın kenarlarından
10-20 mm dışarısı ve sayfanın 1,5 mm üstünden aşağısı atılır. Nesne sayfanın
üstünde duruyorsa açık bırakın.

Araç içinde, yerinde taramada (sayfa parçanın yanında duruyorsa) ayarı
**kapatın**: açık kalırsa sayfa sınırının dışındaki her şey, taradığınız
parça da dahil, silinir. Kapalıyken hiçbir yer kesilmez; kâğıt ve çevre de
modelde kalır, dosyalar büyür.

## Rapordaki sayılar

- **Ölçek kaynağı** – `sayfa`: A4 işaret sayfası görüldü (en iyisi; model
  sayfanın eksenlerine oturtulur: X sağa, Y sayfanın yukarısına, Z yukarı,
  başlangıç sayfanın ortası; kesme açıksa sayfa ve masa kesilip atılır). `serit`: yalnızca
  ölçü şeritleri görüldü (boyut doğru, eksenler rastgele, kırpma yok). `yok`:
  ölçek yok.
- **Uyum hatası (fit_rms_mm)** – işaretlerin bilinen yerleri ile modelde
  ölçülen yerleri arasındaki ortalama fark. 0,2 mm altı iyidir.
- **Kontrol hatası (check_max_mm, check_rms_mm)** – her işaret sırayla hesap
  dışı bırakılıp yeri diğerlerinden tahmin edilir; şerit varsa bilinen boyu
  modelde ölçülenle karşılaştırılır. En büyük hata, işaretler arasında bir
  cetvel ölçüsünün en çok ne kadar şaşabileceğini gösterir.
- Bu sayılar **ölçeğin** doğruluğudur. Nesne yüzeyindeki ince ayrıntının
  doğruluğu fotoğrafların keskinliğine, ışığa ve nesnenin dokusuna bağlıdır.
- **Hizalanan fotoğraf** – kaç fotoğrafın modele katılabildiği. Çoğu
  hizalanmadıysa daha çok ve birbirini daha çok örten fotoğraf çekin.

Kalite: `normal` 60 fotoğrafta yaklaşık 11-13 dakika sürer (RTX 5070 Ti).
`high` daha ayrıntılıdır ama çok daha yavaştır: 61 gerçek fotoğrafta derinlik
adımı 35 dakika, birleştirme 3,5 dakika sürdü (toplam yaklaşık 45 dakika).
Aynı anda tek iş hesaplanır; sonraki işler sırada bekler.

Bellek: birleştirme adımı bütün fotoğrafları bellekte tutar. Boş bellek
yetmezse fotoğraflar bu adım için küçültülür ve raporda uyarı çıkar; ince
ayrıntı biraz azalır. Hesap sırasında tarayıcı gibi büyük programları kapatmak
yardımcı olur.

## Bilinen sınırlar

- Nesnenin masaya değen alt yüzü taranamaz; modelin altı açıktır. Kesme açıkken sayfanın
  1,5 mm üstünden kesilir ve kesim kenarı düz olarak sayfa düzlemine indirilir.
- Keskin dış kenarlarda (özellikle arkasında düz beyaz kâğıt görünen üst
  kenarlarda) 1-2 mm'ye varan ince bir "dudak" oluşabilir. Düz yüzeyler
  bundan etkilenmez; ölçüyü kenardan değil yüzeyden alın.
- Parlak, saydam ya da desensiz (tek renk) yüzeyler iyi çıkmaz.
- A4 işaret sayfası görülmezse (yalnızca şerit ya da hiç işaret) ya da kesme kapalıysa kırpma
  yapılmaz: masa ve arka plan da modele girer, dosyalar yüzlerce MB olabilir.

## Ayarlar (`ayar.json`)

`kod` (eşleştirme kodu), `port`, `colmap` (colmap.exe yolu), `cikti_koku`
(sonuç klasörü). Dosyayı silerseniz yeni bir kod üretilir.

## Denemeler

`py -3.13 -m unittest discover -s tests` (bu klasörde çalıştırın).
`tests\sentetik\` altında Blender ile üretilen sahte fotoğraflarla uçtan uca
deneme betikleri vardır.

## Protokol (telefon ile konuşma)

Düz HTTP, varsayılan port 8765. Her istekte `X-Tarayici-Code: <6 rakam>`
başlığı gerekir; yanlış kodda 1 saniye beklenir ve `401 {"error":"kod"}` döner.
Hatalar `{"error":"<açıklama>"}` biçimindedir.

| İstek | Yanıt |
|---|---|
| `GET /ping` | `{"ok":true,"name":"<bilgisayar adı>","version":1}` |
| `POST /jobs` `{"name","photo_count","quality":"normal"\|"high","markers":{...}\|null,"crop":true\|false}` | `{"id":"<16 hex>"}` (`crop` yoksa `true` sayılır) |
| `PUT /jobs/<id>/photos/<ad>.jpg` (JPEG, en çok 40 MB, en çok 600 dosya, `Content-Length` zorunlu) | `{"ok":true,"received":n}` |
| `POST /jobs/<id>/start` | `{"ok":true}` (başlamışsa ya da 3'ten az fotoğraf varsa 409) |
| `GET /jobs/<id>` | `{"status","step","progress","message","report"}` |
| `GET /jobs/<id>/model` | Önizleme OBJ (en çok 150 000 üçgen, metre, Y yukarı) |
| `POST /jobs/<id>/cancel` | `{"ok":true}` |

`status`: `uploading`, `queued`, `running`, `done`, `failed`, `cancelled`.
