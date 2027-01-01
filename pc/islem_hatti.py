"""The whole job: photos -> COLMAP -> markers -> scale -> files on disk.

COLMAP 4.2.1 commands used, in order (see `calistir`):
  feature_extractor, exhaustive_matcher, mapper, model_converter,
  bundle_adjuster (fine alignment, see ince_hizalama),
  image_undistorter (full size: the tags are measured on these images),
  patch_match_stereo, stereo_fusion, poisson_mesher.

Two dense paths:
  * An object on the marker sheet (the usual case): a quick coarse pass
    finds where the object stands, then depth maps are made only for the
    object's part of every photo, cut out of the full-size photos
    (see yogun_alan).  Fusion then needs a fraction of the memory.
  * Anything else (no sheet, or a scan made in place): whole frames at the
    dense size of the chosen quality.

`quality` picks how carefully each pixel is matched and the size used:
  normal: window radius 4, step 2, 7 samples; whole frames 1600 px
  high  : window radius 5, step 1, 15 samples; whole frames 2400 px
"""
from __future__ import annotations

import ctypes
import math
import os
import re
import shutil
import time

import numpy as np

import cikti
import colmap_model
import ince_hizalama
import isaret_olcum
import model_hazirla
import olcek
import yogun_alan
from colmap_kosucu import ColmapHatasi, IptalEdildi, Kosucu
from hatalar import IslemHatasi

# "nesne_olcegi": size of the object cuts against the full-size photo.
KALITE_AYARLARI = {
    "normal": {"boyut": 1600, "pencere_yaricapi": 4, "pencere_adimi": 2, "ornek": 7, "nesne_olcegi": 0.5},
    "high": {"boyut": 2400, "pencere_yaricapi": 5, "pencere_adimi": 1, "ornek": 15, "nesne_olcegi": 0.5},
}
# Sparse stage: features from the full-size photo and more of them (COLMAP's
# defaults: 3200 px, 8192 features), matches re-checked against the two-view
# geometry.  The fine alignment needs many observations per photo.
OZELLIK_AYARI = ["--FeatureExtraction.max_image_size", "4032", "--SiftExtraction.max_num_features", "20000"]
ESLEME_AYARI = ["--FeatureMatching.guided_matching", "1"]
# Coarse pass that finds the object on the sheet: small whole frames.
KABA_BOYUT = 1000
KABA_AYARI = {"pencere_yaricapi": 4, "pencere_adimi": 2, "ornek": 7}
EN_AZ_NESNE_NOKTASI = 2000        # fewer fused points than this on the object: no surface
BULANIK_UYARI_ORANI = 0.1         # share of blurred photos that earns a warning
ETIKET_GORUNTU_BOYUTU = 4096      # long side of the images the tags are measured on
# COLMAP's sparse stage and its undistorter put the centre of the top-left
# pixel at (0.5, 0.5); its dense stage (patch_match_stereo, stereo_fusion in
# 4.2.1) behaves as if that centre were at (0, 0).  Left alone, the dense
# model comes out shifted against the sparse model and therefore against the
# marker frame (measured on the synthetic scene: every horizontal surface
# 0.33 mm too high at 430 mm camera distance).  The principal point handed
# to the dense stage is moved by this amount to cancel it.
YOGUN_ANA_NOKTA_KAYMASI_PX = -0.5
EN_AZ_BOS_ALAN_GB = 3.0

# (step name shown on the phone, progress at start, progress at end)
ADIMLAR = {
    "ozellik": ("Özellik çıkarma", 0.00, 0.03),
    "esleme": ("Eşleştirme", 0.03, 0.08),
    "hizalama": ("Hizalama", 0.08, 0.20),
    "ince": ("İnce hizalama", 0.20, 0.24),
    "duzeltme": ("Görüntü düzeltme", 0.24, 0.27),
    "olcekleme": ("Ölçekleme", 0.27, 0.29),
    "kaba": ("Nesneyi bulma", 0.29, 0.37),
    "derinlik": ("Yoğun derinlik", 0.37, 0.80),
    "birlestirme": ("Birleştirme", 0.80, 0.88),
    "yuzey": ("Yüzey", 0.88, 0.93),
    "disa": ("Dışa aktarma", 0.93, 1.00),
}


def _bellek_gb() -> tuple:
    """(total, free) physical memory in GB."""
    class Durum(ctypes.Structure):
        _fields_ = [("uzunluk", ctypes.c_ulong), ("yuk", ctypes.c_ulong)] + \
                   [(ad, ctypes.c_ulonglong) for ad in "abcdefg"]
    try:
        d = Durum()
        d.uzunluk = ctypes.sizeof(Durum)
        ctypes.windll.kernel32.GlobalMemoryStatusEx(ctypes.byref(d))
        return d.a / 2 ** 30, d.b / 2 ** 30
    except Exception:
        return 8.0, 4.0


# stereo_fusion keeps, for every pixel of every photo: colour (3 bytes),
# depth (4), normal (12) and a visited mark (1).
BIRLESTIRME_BAYT_PIKSEL = 20
BIRLESTIRME_RAM_PAYI = 0.6        # share of the free memory fusion may use
EN_AZ_GRUP = 12                   # photos in the smallest fusion group


def birlestirme_gruplari(pikseller: list, bos_ram_gb: float) -> list:
    """Which photos stereo_fusion takes together: a list of index lists.

    Fusion follows each surface point from one photo into all the others.
    When its cache holds less than the photos it works on, it reloads them
    from disk for almost every point (measured: 61 photos at 2400 px with a
    4 GB cache - 1 of 61 photos fused after 36 minutes).  So what is fused
    together must fit in memory together.  When everything fits: one group.
    Otherwise overlapping groups of neighbours in the list (name order is
    capture order, so neighbours in the list are neighbours around the
    object), each starting half a group after the one before; the clouds
    are joined afterwards.  Nothing is made smaller.  Measured on a real
    scan (61 photos): groups of 24 gave the same coverage and the same
    surface noise as one run (5482 against 5489 cells, 0.279 against
    0.289 mm)."""
    n = len(pikseller)
    butce = max(1.0, min(32.0, bos_ram_gb * BIRLESTIRME_RAM_PAYI)) * 2 ** 30 / BIRLESTIRME_BAYT_PIKSEL
    if n == 0 or sum(pikseller) <= butce:
        return [list(range(n))]
    boy = int(max(EN_AZ_GRUP, butce // max(pikseller)))
    if boy >= n:
        return [list(range(n))]
    adim = max(1, boy // 2)
    gruplar, i = [], 0
    while i + boy < n:
        gruplar.append(list(range(i, i + boy)))
        i += adim
    gruplar.append(list(range(n - boy, n)))
    return gruplar


def _sil(yol: str, kok: str) -> None:
    """Delete a file or folder, but only if it really is inside `kok`."""
    if not os.path.lexists(yol) or not cikti.icinde(yol, kok):
        return
    if os.path.isdir(yol) and not os.path.islink(yol):
        shutil.rmtree(yol, ignore_errors=True)
    else:
        try:
            os.remove(yol)
        except OSError:
            pass


def temizle(is_klasoru: str, basarili: bool) -> None:
    """Remove the bulky intermediates of a job.  Always: the depth maps and
    the full-size undistorted copy.  After success also the rest of the
    dense workspace, the feature database and the text copies of the model;
    what stays is the photos, the sparse model (seyrek/), the COLMAP log,
    the job state and the preview."""
    _sil(os.path.join(is_klasoru, "yogun", "stereo"), is_klasoru)
    _sil(os.path.join(is_klasoru, "etiket"), is_klasoru)
    _sil(os.path.join(is_klasoru, "kaba"), is_klasoru)
    if basarili:
        for ad in ("yogun", "ince", "veritabani.db", "veritabani.db-wal", "veritabani.db-shm",
                   "seyrek_metin", "yogun_metin", "etiket_metin"):
            _sil(os.path.join(is_klasoru, ad), is_klasoru)


class _Izleyici:
    """Step names, monotonic progress and time per step."""

    def __init__(self, bildir, kosucu: Kosucu):
        self._bildir, self._kosucu = bildir, kosucu
        self.sureler: list = []
        self._ad = self._bas = self._bit = None
        self._t0 = None

    def adim(self, anahtar: str) -> None:
        self.bitir()
        if self._kosucu.iptal.is_set():
            raise IptalEdildi()
        self._ad, self._bas, self._bit = ADIMLAR[anahtar]
        self._t0 = time.time()
        self._bildir(self._ad, self._bas)

    def oran(self, x: float) -> None:
        if self._ad is not None:
            self._bildir(self._ad, self._bas + (self._bit - self._bas) * min(1.0, max(0.0, x)))

    def bitir(self) -> None:
        if self._ad is not None:
            self.sureler.append((self._ad, time.time() - self._t0))
            self._ad = None


def _en_az_destek(hizalanan: int) -> int:
    """StereoFusion.min_num_pixels: how many photos must agree on a point.
    COLMAP's default is 5.  With many photos a higher value removes most of
    the thin lip that depth estimation leaves around silhouette edges (on
    the synthetic scene, 60 photos: lip vertices beyond 1 mm fell from 421
    to 47 at a value of 10) without thinning the real surface much.  One
    eighth of the photos, kept between 5 and 8."""
    return int(min(8, max(5, round(hizalanan / 8.0))))


def _sayac(desen: str, izleyici: _Izleyici, bolen=None):
    """Progress callback for COLMAP lines such as 'Processed file [3/60]'."""
    ifade = re.compile(desen)

    def satir(metin: str) -> None:
        m = ifade.search(metin)
        if m:
            payda = bolen if bolen else float(m.group(2))
            izleyici.oran(float(m.group(1)) / max(1.0, payda))
    return satir


def _en_iyi_model(kosucu: Kosucu, seyrek: str, metin_koku: str):
    """The mapper may write several models; pick the one with most photos.
    Returns (model folder, text folder, registered count)."""
    en_iyi = None
    for ad in sorted(os.listdir(seyrek)):
        klasor = os.path.join(seyrek, ad)
        if not ad.isdigit() or not os.path.exists(os.path.join(klasor, "images.bin")):
            continue
        metin = os.path.join(metin_koku, ad)
        os.makedirs(metin, exist_ok=True)
        kosucu.calistir("model_converter", ["--input_path", klasor, "--output_path", metin,
                                            "--output_type", "TXT"])
        sayi = len(colmap_model.goruntuleri_oku(metin))
        if en_iyi is None or sayi > en_iyi[2]:
            en_iyi = (klasor, metin, sayi)
    return en_iyi


class _Dilim:
    """A part of a step's progress: 0..1 here is bas..bas+pay of the owner."""

    def __init__(self, sahip, bas: float, pay: float):
        self._sahip, self._bas, self._pay = sahip, bas, pay

    def oran(self, x: float) -> None:
        self._sahip.oran(self._bas + self._pay * min(1.0, max(0.0, x)))


def _goruntu_sayaci(ilerleme, toplam: int):
    """Progress callback for patch_match_stereo ('Processing view' once per
    depth map; `toplam` is the number of depth maps it will make)."""
    gorulen = [0]

    def satir(metin: str) -> None:
        if "Processing view" in metin:
            gorulen[0] += 1
            ilerleme.oran(gorulen[0] / max(1.0, float(toplam)))
    return satir


def _derinlik(kosucu: Kosucu, klasor: str, ayar: dict, geometrik: bool, onbellek: str, satir) -> None:
    """Depth maps (CUDA).  `geometrik`: a second pass that keeps only what
    agrees between photos."""
    kosucu.calistir("patch_match_stereo",
                    ["--workspace_path", klasor, "--workspace_format", "COLMAP",
                     "--PatchMatchStereo.geom_consistency", "1" if geometrik else "0",
                     "--PatchMatchStereo.window_radius", str(ayar["pencere_yaricapi"]),
                     "--PatchMatchStereo.window_step", str(ayar["pencere_adimi"]),
                     "--PatchMatchStereo.num_samples", str(ayar["ornek"]),
                     "--PatchMatchStereo.cache_size", onbellek], satir)


def _birlestir(kosucu: Kosucu, ilerleme, yogun: str, pikseller: dict, destek: int, giris: str,
               uyarilar: list) -> str:
    """stereo_fusion into <yogun>/fused.ply; returns that path.  `pikseller`
    is {image name: pixel count}; see `birlestirme_gruplari` for the groups."""
    cfg = os.path.join(yogun, "stereo", "fusion.cfg")
    with open(cfg, encoding="utf-8") as f:
        adlar = [s.strip() for s in f if s.strip()]
    bos_ram = _bellek_gb()[1]
    gruplar = birlestirme_gruplari([pikseller[a] for a in adlar], bos_ram)
    bulut = os.path.join(yogun, "fused.ply")
    parcalar = []
    try:
        for i, grup in enumerate(gruplar):
            hedef = bulut if len(gruplar) == 1 else os.path.join(yogun, f"fused_{i}.ply")
            if len(gruplar) > 1:
                with open(cfg, "w", encoding="utf-8", newline="\n") as f:
                    f.write("\n".join(adlar[j] for j in grup) + "\n")
            gerek_gb = sum(pikseller[adlar[j]] for j in grup) * BIRLESTIRME_BAYT_PIKSEL / 2 ** 30
            kosucu.calistir("stereo_fusion",
                            ["--workspace_path", yogun, "--workspace_format", "COLMAP",
                             "--input_type", giris, "--output_path", hedef,
                             "--StereoFusion.min_num_pixels", str(destek),
                             "--StereoFusion.use_cache", "1",
                             # always larger than the data: the cache must never fill
                             "--StereoFusion.cache_size", str(max(8, int(math.ceil(gerek_gb * 2))))],
                            _sayac(r"Fusing image \[(\d+)/(\d+)\]",
                                   _Dilim(ilerleme, i / float(len(gruplar)), 1.0 / len(gruplar))))
            parcalar.append(hedef)
    finally:
        if len(gruplar) > 1:
            with open(cfg, "w", encoding="utf-8", newline="\n") as f:
                f.write("\n".join(adlar) + "\n")
    if len(gruplar) > 1:
        yogun_alan.bulut_yaz(bulut, np.concatenate([yogun_alan.bulut_oku(yol)[0] for yol in parcalar]))
        for yol in parcalar:
            _sil(yol, yogun)
        uyarilar.append(f"Boş bellek az olduğu için ({bos_ram:.1f} GB) birleştirme {len(gruplar)} grupta "
                        "yapıldı. Ayrıntı azalmaz; süre biraz uzar.")
    return bulut


def _hizalama_bildir(ince: dict, gozlemler: dict, hizalanan: int, notlar: list, uyarilar: list) -> None:
    """What the fine alignment measured, for the report."""
    def sayi(x):
        return f"{x:.1f}".replace(".", ",")

    if ince["model"] is not None and ince["once_px"] is not None and ince["sonra_px"] is not None:
        notlar.append("İnce hizalama: fotoğrafların birbirine uyumu (işaret köşelerinde, ortanca) "
                      f"{sayi(ince['once_px'])} pikselden {sayi(ince['sonra_px'])} piksele indi.")
    elif ince["neden"]:
        ek = f" Fotoğrafların uyumu {sayi(ince['once_px'])} piksel." if ince["once_px"] is not None else ""
        notlar.append(f"İnce hizalama kullanılmadı ({ince['neden']}).{ek}")
    bulanik = ince_hizalama.bulanik_fotograflar(gozlemler)
    if bulanik:
        notlar.append(f"Net olmayan fotoğraf: {len(bulanik)} / {hizalanan} "
                      f"(işaret kenarı {ince_hizalama.BULANIK_ESIK_PX:g} pikselden geniş).")
    if len(bulanik) >= max(3, BULANIK_UYARI_ORANI * hizalanan):
        uyarilar.append(f"{len(bulanik)} fotoğraf net değil (odak dışı ya da hareketli). Telefonu nesneden "
                        "yaklaşık 35-45 cm uzakta ve sabit tutun; bulanık fotoğraf ayrıntıyı azaltır.")


def _nesne_yogun(kosucu: Kosucu, iz, k: dict, is_klasoru: str, goruntu_klasoru: str, model_metin: str,
                 kameralar: dict, goruntuler: list, sonuc, onbellek: str, notlar: list, uyarilar: list):
    """Dense stage for an object standing on the marker sheet.  Returns the
    raw mesh path, or None when nothing was found standing on the sheet (the
    caller then processes whole frames).

    Depth maps are made only for the object's part of every photo, cut out
    of the full-size undistorted photos.  Measured on a real scan (61 photos
    of a 12 cm part): fusion needed 0.4 GB at half size and 1.7 GB at full
    size, against more than 5 GB for whole frames at 2400 px, which did not
    fit in the free memory and had to be made smaller."""
    x0, x1, y0, y1 = sonuc.sayfa_siniri_mm
    pay = model_hazirla.KIRP_KENAR_PAYI_MM
    # a. Where is the object?  A quick pass over small whole frames.
    iz.adim("kaba")
    kaba = os.path.join(is_klasoru, "kaba")
    boyutlar = yogun_alan.calisma_alani_kur(goruntu_klasoru, model_metin, kameralar, goruntuler, kaba,
                                            uzun_kenar=KABA_BOYUT, ana_nokta_kaymasi=YOGUN_ANA_NOKTA_KAYMASI_PX,
                                            iptal=kosucu.iptal, ilerleme=_Dilim(iz, 0.0, 0.1).oran)
    _derinlik(kosucu, kaba, KABA_AYARI, False, onbellek, _goruntu_sayaci(_Dilim(iz, 0.1, 0.5), len(boyutlar)))
    bulut = _birlestir(kosucu, _Dilim(iz, 0.6, 0.4), kaba, {a: w * h for a, (w, h) in boyutlar.items()},
                       5, "photometric", uyarilar)
    veri, _ = yogun_alan.bulut_oku(bulut)
    kutu = None
    if len(veri):
        kutu = yogun_alan.nesne_kutusu(sonuc.uygula(yogun_alan.bulut_noktalari(veri)),
                                       (x0 - pay, x1 + pay, y0 - pay, y1 + pay), model_hazirla.KIRP_TAVAN_MM)
    del veri
    _sil(kaba, is_klasoru)
    if kutu is None:
        notlar.append("Sayfanın üstünde duran bir nesne bulunamadı; fotoğrafların tamamı işlendi.")
        return None
    # b. Depth maps of the object's part of every photo.
    iz.adim("derinlik")
    yogun = os.path.join(is_klasoru, "yogun")
    koseler = yogun_alan.modele_cevir(sonuc, yogun_alan.kutu_koseleri(kutu))
    dikdortgenler = yogun_alan.kirpma_dikdortgenleri(kameralar, goruntuler, koseler)
    boyutlar = yogun_alan.calisma_alani_kur(goruntu_klasoru, model_metin, kameralar, goruntuler, yogun,
                                            dikdortgenler=dikdortgenler, olcek=k["nesne_olcegi"],
                                            ana_nokta_kaymasi=YOGUN_ANA_NOKTA_KAYMASI_PX,
                                            iptal=kosucu.iptal, ilerleme=_Dilim(iz, 0.0, 0.03).oran)
    _derinlik(kosucu, yogun, k, True, onbellek, _goruntu_sayaci(_Dilim(iz, 0.03, 0.97), 2 * len(boyutlar)))
    # c. Fusion; only the points inside the object's box go on.
    iz.adim("birlestirme")
    pikseller = {a: w * h for a, (w, h) in boyutlar.items()}
    bulut = _birlestir(kosucu, iz, yogun, pikseller, _en_az_destek(len(boyutlar)), "geometric", uyarilar)
    veri, _ = yogun_alan.bulut_oku(bulut)
    noktalar = sonuc.uygula(yogun_alan.bulut_noktalari(veri)) if len(veri) else np.zeros((0, 3))
    ic = yogun_alan.kutu_icinde(noktalar, kutu)
    if int(ic.sum()) < EN_AZ_NESNE_NOKTASI:
        raise IslemHatasi("Nesnenin yüzeyinde yeterli nokta bulunamadı. Daha çok ve daha net fotoğraf çekin; "
                          "düz, tek renk ya da parlak yüzeyler fotoğraftan ölçülemez.")
    nesne = os.path.join(yogun, "nesne.ply")
    yogun_alan.bulut_yaz(nesne, veri[ic])
    derinlik, kirpma = yogun_alan.yuzey_ayari(noktalar[ic])
    notlar.append(f"Nesne bölgesi {kutu[1] - kutu[0]:.0f} x {kutu[3] - kutu[2]:.0f} x {kutu[5]:.0f} mm; "
                  f"{len(boyutlar)} fotoğrafın yalnızca bu kısmı işlendi "
                  f"(toplam {sum(pikseller.values()) / 1e6:.0f} MP). Bölgedeki nokta: {int(ic.sum())}.")
    del veri, noktalar
    # d. Surface, with cells about two point spacings wide.
    iz.adim("yuzey")
    ham = os.path.join(yogun, "meshed-poisson.ply")
    kosucu.calistir("poisson_mesher", ["--input_path", nesne, "--output_path", ham,
                                       "--PoissonMeshing.depth", str(derinlik),
                                       "--PoissonMeshing.point_weight", str(yogun_alan.YUZEY_NOKTA_AGIRLIGI),
                                       "--PoissonMeshing.trim", str(kirpma)])
    return ham


def _tum_kare_yogun(kosucu: Kosucu, iz, k: dict, is_klasoru: str, goruntu_klasoru: str, model_metin: str,
                    kameralar: dict, goruntuler: list, onbellek: str, uyarilar: list) -> str:
    """Dense stage on whole frames (no sheet frame, or a scan made in
    place), at the dense size of the quality, made from the same full-size
    undistorted photos as the object path.  Returns the raw mesh path."""
    iz.adim("derinlik")
    yogun = os.path.join(is_klasoru, "yogun")
    boyutlar = yogun_alan.calisma_alani_kur(goruntu_klasoru, model_metin, kameralar, goruntuler, yogun,
                                            uzun_kenar=k["boyut"], ana_nokta_kaymasi=YOGUN_ANA_NOKTA_KAYMASI_PX,
                                            iptal=kosucu.iptal, ilerleme=_Dilim(iz, 0.0, 0.03).oran)
    _derinlik(kosucu, yogun, k, True, onbellek, _goruntu_sayaci(_Dilim(iz, 0.03, 0.97), 2 * len(boyutlar)))
    iz.adim("birlestirme")
    bulut = _birlestir(kosucu, iz, yogun, {a: w * h for a, (w, h) in boyutlar.items()},
                       _en_az_destek(len(boyutlar)), "geometric", uyarilar)
    iz.adim("yuzey")
    ham = os.path.join(yogun, "meshed-poisson.ply")
    kosucu.calistir("poisson_mesher", ["--input_path", bulut, "--output_path", ham])
    return ham


def calistir(is_klasoru: str, ad: str, kalite: str, isaretler, ayar: dict, kosucu: Kosucu,
             bildir, beyan_edilen: int | None = None, kirp: bool = True) -> dict:
    """Run one job.  `bildir(step, progress)` reports progress.  Returns
    {"rapor": report dict, "onizleme": path of the preview OBJ}.
    `kirp` False keeps the table and the surroundings even when the sheet
    is seen (a scan made in place).
    Raises IslemHatasi / ColmapHatasi / IptalEdildi."""
    t0 = time.time()
    k = KALITE_AYARLARI[kalite]
    foto = os.path.join(is_klasoru, "foto")
    vt = os.path.join(is_klasoru, "veritabani.db")
    seyrek = os.path.join(is_klasoru, "seyrek")
    seyrek_metin = os.path.join(is_klasoru, "seyrek_metin")
    etiket = os.path.join(is_klasoru, "etiket")
    fotolar = [f for f in os.listdir(foto) if f.lower().endswith(".jpg")]
    uyarilar: list = []
    if beyan_edilen is not None and beyan_edilen != len(fotolar):
        uyarilar.append(f"Telefon {beyan_edilen} fotoğraf bildirdi, {len(fotolar)} tanesi geldi.")
    bos_gb = shutil.disk_usage(is_klasoru).free / 2 ** 30
    if bos_gb < EN_AZ_BOS_ALAN_GB:
        raise IslemHatasi(f"Diskte yer az ({bos_gb:.1f} GB boş); en az {EN_AZ_BOS_ALAN_GB:.0f} GB gerekli.")
    if not os.path.isfile(kosucu.colmap_exe):
        raise IslemHatasi("COLMAP bulunamadı: " + kosucu.colmap_exe)
    onbellek = str(int(min(16, max(2, _bellek_gb()[0] * 0.3))))
    iz = _Izleyici(bildir, kosucu)
    basarili = False
    try:
        # 1. Features (one shared camera for the mapper: one phone lens,
        #    locked focus; the fine alignment refines each photo afterwards).
        iz.adim("ozellik")

        def gpu_ile(komut, argumanlar, bayrak, satir):
            """GPU first; if that fails, once more on the CPU."""
            try:
                kosucu.calistir(komut, argumanlar + [bayrak, "1"], satir)
            except ColmapHatasi:
                uyarilar.append(f"{ADIMLAR['ozellik' if komut == 'feature_extractor' else 'esleme'][0]} "
                                "ekran kartında çalışmadı; işlemci ile yapıldı (daha yavaş).")
                kosucu.calistir(komut, argumanlar + [bayrak, "0"], satir)

        gpu_ile("feature_extractor",
                ["--database_path", vt, "--image_path", foto, "--ImageReader.single_camera", "1",
                 "--ImageReader.camera_model", "SIMPLE_RADIAL"] + OZELLIK_AYARI,
                "--FeatureExtraction.use_gpu", _sayac(r"Processed file \[(\d+)/(\d+)\]", iz))
        # 2. Matching (every pair).
        iz.adim("esleme")
        gpu_ile("exhaustive_matcher", ["--database_path", vt] + ESLEME_AYARI, "--FeatureMatching.use_gpu",
                _sayac(r"Processing block \[(\d+)/(\d+),", iz))
        # 3. Sparse reconstruction.
        iz.adim("hizalama")
        os.makedirs(seyrek, exist_ok=True)
        kosucu.calistir("mapper", ["--database_path", vt, "--image_path", foto, "--output_path", seyrek],
                        _sayac(r"num_reg_frames=(\d+)()", iz, bolen=len(fotolar)))
        secim = _en_iyi_model(kosucu, seyrek, seyrek_metin)
        if secim is None or secim[2] < 3:
            raise IslemHatasi("Fotoğraflar hizalanamadı. Nesnenin etrafında, birbirini bol bol "
                              "örten (üst üste binen) daha çok fotoğraf çekin.")
        model, model_metin, hizalanan = secim
        if hizalanan < len(fotolar):
            uyarilar.append(f"{len(fotolar) - hizalanan} fotoğraf hizalanamadı ve kullanılmadı.")
        # 4. Fine alignment: a lens model of its own for every photo, tied
        #    together by the tag corners (see ince_hizalama).  Needs the tags.
        iz.adim("ince")
        idler = [e["id"] for g in isaretler["groups"] for e in g["tags"]] if isaretler else []
        notlar: list = []
        if idler:
            gozlemler = ince_hizalama.etiketleri_bul(
                foto, [g.ad for g in colmap_model.goruntuleri_oku(model_metin)], idler,
                iptal=kosucu.iptal, ilerleme=_Dilim(iz, 0.0, 0.2).oran)
            if kosucu.iptal.is_set():
                raise IptalEdildi()
            ince = ince_hizalama.uygula(kosucu, model_metin, os.path.join(is_klasoru, "ince"), gozlemler)
            if ince["model"] is not None:
                model = ince["model"]
            _hizalama_bildir(ince, gozlemler, hizalanan, notlar, uyarilar)
        # 5. Undistorted photos at full size: the tags are measured on them
        #    and the object's dense images are cut out of them.
        iz.adim("duzeltme")
        kosucu.calistir("image_undistorter",
                        ["--image_path", foto, "--input_path", model, "--output_path", etiket,
                         "--output_type", "COLMAP", "--max_image_size", str(ETIKET_GORUNTU_BOYUTU)],
                        _sayac(r"Undistorting image \[(\d+)/(\d+)\]", iz))
        etiket_metin = os.path.join(is_klasoru, "etiket_metin")
        os.makedirs(etiket_metin, exist_ok=True)
        kosucu.calistir("model_converter", ["--input_path", os.path.join(etiket, "sparse"),
                                            "--output_path", etiket_metin, "--output_type", "TXT"])
        kameralar = colmap_model.kameralari_oku(etiket_metin)
        goruntuler = colmap_model.goruntuleri_oku(etiket_metin)
        etiket_goruntuleri = os.path.join(etiket, "images")
        # 6. Markers, scale, frame.  Before the dense stage: the frame says
        #    where on the sheet the object stands.
        iz.adim("olcekleme")
        olcumler = {}
        if idler:
            olcumler = isaret_olcum.etiketleri_olc(etiket_goruntuleri, kameralar, goruntuler, idler,
                                                   ilerleme=iz.oran, iptal=kosucu.iptal)
        if kosucu.iptal.is_set():
            raise IptalEdildi()
        sonuc = olcek.olcek_coz(isaretler, {i: o["merkez"] for i, o in olcumler.items()},
                                np.array([g.merkez() for g in goruntuler]),
                                {i: o["kenar"] for i, o in olcumler.items()})
        # 7. Dense stage and surface.
        ham_mesh = None
        if kirp and sonuc.sayfa_cercevesi and sonuc.sayfa_siniri_mm is not None:
            ham_mesh = _nesne_yogun(kosucu, iz, k, is_klasoru, etiket_goruntuleri, etiket_metin,
                                    kameralar, goruntuler, sonuc, onbellek, notlar, uyarilar)
        if ham_mesh is None:
            ham_mesh = _tum_kare_yogun(kosucu, iz, k, is_klasoru, etiket_goruntuleri, etiket_metin,
                                       kameralar, goruntuler, onbellek, uyarilar)
        if not os.path.isfile(ham_mesh):
            raise IslemHatasi("Yüzey oluşturulamadı (yoğun nokta bulutu boş olabilir).")
        # 8. Final mesh and files.
        iz.adim("disa")
        sonuc_bilgisi = cikti.sonuclandir(ham_mesh, sonuc, ad=ad, kalite=kalite,
                                          cikti_koku=ayar["cikti_koku"],
                                          is_klasoru=is_klasoru, foto_sayisi=len(fotolar),
                                          hizalanan=hizalanan, uyarilar=uyarilar, t0=t0, iz=iz,
                                          iptal=kosucu.iptal, kirp=kirp, notlar=notlar)
        basarili = True
        return sonuc_bilgisi
    finally:
        temizle(is_klasoru, basarili)
