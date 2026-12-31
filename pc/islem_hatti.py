"""The whole job: photos -> COLMAP -> markers -> scale -> files on disk.

COLMAP 4.2.1 commands used, in order (see `calistir`):
  feature_extractor, exhaustive_matcher, mapper, model_converter,
  image_undistorter (dense size; once more at full size for the tags),
  model_converter (TXT and back, for the principal point shift),
  patch_match_stereo, stereo_fusion, poisson_mesher.

`quality` picks the dense settings (the long side of the images used for
depth estimation, and how carefully each pixel is matched):
  normal: 1600 px, window radius 4, window step 2, 7 samples
  high  : 2400 px, window radius 5, window step 1, 15 samples
The dense images are produced at that size by `image_undistorter` itself;
the tags are measured on a second, full-size undistorted copy.
"""
from __future__ import annotations

import ctypes
import os
import re
import shutil
import time

import numpy as np

import cikti
import colmap_model
import isaret_olcum
import olcek
from colmap_kosucu import ColmapHatasi, IptalEdildi, Kosucu
from hatalar import IslemHatasi

KALITE_AYARLARI = {
    "normal": {"boyut": 1600, "pencere_yaricapi": 4, "pencere_adimi": 2, "ornek": 7},
    "high": {"boyut": 2400, "pencere_yaricapi": 5, "pencere_adimi": 1, "ornek": 15},
}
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
    "ozellik": ("Özellik çıkarma", 0.00, 0.04),
    "esleme": ("Eşleştirme", 0.04, 0.10),
    "hizalama": ("Hizalama", 0.10, 0.22),
    "duzeltme": ("Görüntü düzeltme", 0.22, 0.25),
    "derinlik": ("Yoğun derinlik", 0.25, 0.75),
    "birlestirme": ("Birleştirme", 0.75, 0.86),
    "yuzey": ("Yüzey", 0.86, 0.92),
    "olcekleme": ("Ölçekleme", 0.92, 0.95),
    "disa": ("Dışa aktarma", 0.95, 1.00),
}


def _ram_gb() -> float:
    class Durum(ctypes.Structure):
        _fields_ = [("uzunluk", ctypes.c_ulong), ("yuk", ctypes.c_ulong)] + \
                   [(ad, ctypes.c_ulonglong) for ad in "abcdefg"]
    try:
        d = Durum()
        d.uzunluk = ctypes.sizeof(Durum)
        ctypes.windll.kernel32.GlobalMemoryStatusEx(ctypes.byref(d))
        return d.a / 2 ** 30
    except Exception:
        return 8.0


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
    if basarili:
        for ad in ("yogun", "veritabani.db", "veritabani.db-wal", "veritabani.db-shm",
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


def _yogun_kameralari_hazirla(kosucu: Kosucu, yogun: str, metin: str):
    """Read the undistorted model of the dense workspace, then rewrite its
    cameras with the principal point shifted for the dense stage (see
    YOGUN_ANA_NOKTA_KAYMASI_PX).  Returns (cameras, images) as they were
    before the shift: those are the right ones for measuring the tags."""
    os.makedirs(metin, exist_ok=True)
    seyrek = os.path.join(yogun, "sparse")
    kosucu.calistir("model_converter", ["--input_path", seyrek, "--output_path", metin, "--output_type", "TXT"])
    kameralar = colmap_model.kameralari_oku(metin)
    goruntuler = colmap_model.goruntuleri_oku(metin)
    yol = os.path.join(metin, "cameras.txt")
    with open(yol, encoding="utf-8") as f:
        satirlar = f.read().splitlines()
    for i, satir in enumerate(satirlar):
        p = satir.split()
        if not p or p[0].startswith("#"):
            continue
        ilk = {"PINHOLE": 6, "SIMPLE_PINHOLE": 5}.get(p[1])
        if ilk is None:
            raise IslemHatasi("Düzeltilmiş kamera modeli beklenmedik: " + p[1])
        for k in (ilk, ilk + 1):
            p[k] = repr(float(p[k]) + YOGUN_ANA_NOKTA_KAYMASI_PX)
        satirlar[i] = " ".join(p)
    with open(yol, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(satirlar) + "\n")
    kosucu.calistir("model_converter", ["--input_path", metin, "--output_path", seyrek, "--output_type", "BIN"])
    return kameralar, goruntuler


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
    yogun = os.path.join(is_klasoru, "yogun")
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
    onbellek = str(int(min(16, max(2, _ram_gb() * 0.3))))
    iz = _Izleyici(bildir, kosucu)
    basarili = False
    try:
        # 1. Features (one shared camera: one phone lens, locked focus).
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
                 "--ImageReader.camera_model", "SIMPLE_RADIAL"],
                "--FeatureExtraction.use_gpu", _sayac(r"Processed file \[(\d+)/(\d+)\]", iz))
        # 2. Matching (every pair).
        iz.adim("esleme")
        gpu_ile("exhaustive_matcher", ["--database_path", vt], "--FeatureMatching.use_gpu",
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
        # 4. Undistorted images: dense size, and full size for the tags.
        iz.adim("duzeltme")
        kam = next(iter(colmap_model.kameralari_oku(model_metin).values()))
        kosucu.calistir("image_undistorter",
                        ["--image_path", foto, "--input_path", model, "--output_path", yogun,
                         "--output_type", "COLMAP", "--max_image_size", str(k["boyut"])],
                        _sayac(r"Undistorting image \[(\d+)/(\d+)\]", iz, bolen=2.0 * hizalanan))
        kameralar, goruntuler = _yogun_kameralari_hazirla(kosucu, yogun, os.path.join(is_klasoru, "yogun_metin"))
        etiket_goruntuleri = os.path.join(yogun, "images")
        if max(kam.genislik, kam.yukseklik) > k["boyut"]:
            # The photos are larger than the dense size: measure the tags on
            # a second, full-size undistorted copy (same poses).
            kosucu.calistir("image_undistorter",
                            ["--image_path", foto, "--input_path", model, "--output_path", etiket,
                             "--output_type", "COLMAP", "--max_image_size", str(ETIKET_GORUNTU_BOYUTU)])
            etiket_metin = os.path.join(is_klasoru, "etiket_metin")
            os.makedirs(etiket_metin, exist_ok=True)
            kosucu.calistir("model_converter", ["--input_path", os.path.join(etiket, "sparse"),
                                                "--output_path", etiket_metin, "--output_type", "TXT"])
            kameralar = colmap_model.kameralari_oku(etiket_metin)
            goruntuler = colmap_model.goruntuleri_oku(etiket_metin)
            etiket_goruntuleri = os.path.join(etiket, "images")
        # 5. Depth maps (CUDA).  Two passes: photometric, then geometric.
        iz.adim("derinlik")
        gorulen = [0]

        def derinlik_satiri(metin: str) -> None:
            if "Processing view" in metin:
                gorulen[0] += 1
                iz.oran(gorulen[0] / (2.0 * hizalanan))

        kosucu.calistir("patch_match_stereo",
                        ["--workspace_path", yogun, "--workspace_format", "COLMAP",
                         "--PatchMatchStereo.geom_consistency", "1",
                         "--PatchMatchStereo.window_radius", str(k["pencere_yaricapi"]),
                         "--PatchMatchStereo.window_step", str(k["pencere_adimi"]),
                         "--PatchMatchStereo.num_samples", str(k["ornek"]),
                         "--PatchMatchStereo.cache_size", onbellek], derinlik_satiri)
        # 6. Fusion into one point cloud.
        iz.adim("birlestirme")
        bulut = os.path.join(yogun, "fused.ply")
        kosucu.calistir("stereo_fusion",
                        ["--workspace_path", yogun, "--workspace_format", "COLMAP",
                         "--input_type", "geometric", "--output_path", bulut,
                         "--StereoFusion.min_num_pixels", str(_en_az_destek(hizalanan)),
                         "--StereoFusion.use_cache", "1", "--StereoFusion.cache_size", onbellek],
                        _sayac(r"Fusing image \[(\d+)/(\d+)\]", iz))
        # 7. Surface.
        iz.adim("yuzey")
        ham_mesh = os.path.join(yogun, "meshed-poisson.ply")
        kosucu.calistir("poisson_mesher", ["--input_path", bulut, "--output_path", ham_mesh])
        if not os.path.isfile(ham_mesh):
            raise IslemHatasi("Yüzey oluşturulamadı (yoğun nokta bulutu boş olabilir).")
        # 8. Markers, scale, frame.
        iz.adim("olcekleme")
        olcumler = {}
        if isaretler:
            idler = [e["id"] for g in isaretler["groups"] for e in g["tags"]]
            olcumler = isaret_olcum.etiketleri_olc(etiket_goruntuleri, kameralar, goruntuler, idler,
                                                   ilerleme=iz.oran, iptal=kosucu.iptal)
        if kosucu.iptal.is_set():
            raise IptalEdildi()
        sonuc = olcek.olcek_coz(isaretler, {i: o["merkez"] for i, o in olcumler.items()},
                                np.array([g.merkez() for g in goruntuler]),
                                {i: o["kenar"] for i, o in olcumler.items()})
        # 9. Final mesh and files.
        iz.adim("disa")
        sonuc_bilgisi = cikti.sonuclandir(ham_mesh, sonuc, ad=ad, kalite=kalite,
                                          cikti_koku=ayar["cikti_koku"],
                                          is_klasoru=is_klasoru, foto_sayisi=len(fotolar),
                                          hizalanan=hizalanan, uyarilar=uyarilar, t0=t0, iz=iz,
                                          iptal=kosucu.iptal, kirp=kirp)
        basarili = True
        return sonuc_bilgisi
    finally:
        temizle(is_klasoru, basarili)
