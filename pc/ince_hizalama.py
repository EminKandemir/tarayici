"""Fine alignment: after COLMAP's mapper, make the photos agree with each
other better before anything is measured or matched densely.

Measured on the first real scan (61 phone photos of a part on the marker
sheet; the tag corners, seen in most photos, are the check):

  * One shared camera model left the tag corners 2.8 px apart between
    photos (median, sharp corners only).  Richer features, a shared
    principal point, a focal length per photo: all near 2.1-2.8 px.
  * A camera of its own for every photo WITH its own lens distortion
    including the decentering terms (OPENCV model: k1, k2, p1, p2, cx, cy)
    and the tag corners added as tie points: 1.6 px on tags that were kept
    out of the solution (2.76 -> 1.62 px), 0.9 px on the tags used.

The likely cause: a phone steadies the picture by moving the sensor under
the lens, so the lens sits off-centre by a different amount in every photo.
One shared distortion model cannot describe that; the decentering terms
can.  The focal length stays shared and fixed (the focus is locked).

Why the tag corners help: a feature track covers 3-4 photos, a tag corner
is recognised in every photo that sees it, so it ties far-apart photos
together.  They enter COLMAP's bundle_adjuster as extra 3D points; there
is no per-point weight, so each corner is written TIE_AGIRLIGI times.

Pixel convention everywhere here: COLMAP's (centre of the top-left pixel at
(0.5, 0.5)), in the photos exactly as stored.
"""
from __future__ import annotations

import os
import threading
from concurrent.futures import ThreadPoolExecutor

import numpy as np

import colmap_model
import isaretler
from colmap_kosucu import ColmapHatasi
from ucgenleme import izdusum_matrisi, saglam_ucgenle

NET_ESIK_PX = 3.0             # a tag whose edges are wider than this is out of focus
BULANIK_ESIK_PX = 6.0         # above this a photo's tags are plainly blurred (reported)
TIE_AGIRLIGI = 300            # copies of every tag corner in the bundle adjustment
EN_AZ_GORUS = 4               # sharp views a corner needs to become a tie point
EN_AZ_BAG_KOSESI = 8          # fewer tie corners than this (two tags): no refinement
EN_AZ_GOZLEM = 1500           # feature observations a photo needs to get a camera of its own
EN_COK_KAYMA_ORANI = 0.08     # principal point may move this share of the width; more = diverged

_yerel = threading.local()


# --- the tags in the photos as stored ------------------------------------

def kenar_genisligi(gri: np.ndarray, koseler: np.ndarray):
    """Blur of one tag in one photo: the 10-90 % width, in pixels, of its
    outer edges (white margin to black border), median of the four edges.
    None when the tag is too small or has no contrast.  `koseler` is 4 x 2
    in COLMAP's convention; `gri` is the photo as float32."""
    import cv2
    genislikler = []
    for j in range(4):
        a, b = koseler[j], koseler[(j + 1) % 4]
        karsi = (koseler[(j + 2) % 4] + koseler[(j + 3) % 4]) / 2.0
        t = b - a
        uzunluk = float(np.linalg.norm(t))
        orta = (a + b) / 2.0
        ic = karsi - orta
        if uzunluk < 1e-6 or np.linalg.norm(ic) < 1e-6:
            continue
        hucre = float(np.linalg.norm(ic)) / 8.0        # one cell of the 8 x 8 tag
        if hucre < 5.0:
            continue
        n = ic / np.linalg.norm(ic)
        t = t / uzunluk
        # Across the edge only: 0.85 cell of white margin, 0.85 cell of border.
        s = np.arange(-0.85 * hucre, 0.85 * hucre + 0.01, 0.2)
        profiller = []
        for u in np.linspace(0.3, 0.7, 13):
            xy = (a + t * uzunluk * u)[None, :] + s[:, None] * n[None, :]
            profiller.append(cv2.remap(gri, (xy[:, 0] - 0.5).astype(np.float32).reshape(1, -1),
                                       (xy[:, 1] - 0.5).astype(np.float32).reshape(1, -1),
                                       cv2.INTER_LINEAR).ravel())
        p = np.mean(profiller, axis=0)
        m = max(2, len(p) // 8)
        siyah, beyaz = float(np.median(p[-m:])), float(np.median(p[:m]))
        if beyaz - siyah < 30.0:
            continue
        q = (p - siyah) / (beyaz - siyah)
        i90, i10 = int(np.argmax(q < 0.9)), int(np.argmax(q < 0.1))
        if i10 > i90:
            genislikler.append((i10 - i90) * 0.2)
    return float(np.median(genislikler)) if genislikler else None


def _fotografta_bul(yol: str, gecerli: frozenset) -> dict:
    import cv2
    if not hasattr(_yerel, "dedektor"):
        _yerel.dedektor = isaretler.dedektor_olustur()
    veri = np.fromfile(yol, dtype=np.uint8)
    # pixels exactly as stored (COLMAP ignores the EXIF orientation mark)
    gri = cv2.imdecode(veri, cv2.IMREAD_GRAYSCALE | cv2.IMREAD_IGNORE_ORIENTATION)
    if gri is None:
        return {}
    bulunan = isaretler.etiketleri_bul(gri, _yerel.dedektor, gecerli)
    if not bulunan:
        return {}
    kayan = gri.astype(np.float32)
    return {i: (k, kenar_genisligi(kayan, k)) for i, k in bulunan.items()}


def etiketleri_bul(foto_klasoru: str, adlar, gecerli_idler, iptal=None, ilerleme=None) -> dict:
    """Detect the tags in the original photos.
    Returns {photo name: {tag id: (4 x 2 corners, blur px or None)}}."""
    gecerli = frozenset(int(i) for i in gecerli_idler)
    adlar = list(adlar)
    if not gecerli or not adlar:
        return {}

    def is_yap(ad):
        if iptal is not None and iptal.is_set():
            return ad, {}
        return ad, _fotografta_bul(os.path.join(foto_klasoru, ad), gecerli)

    sonuc, yapilan = {}, 0
    with ThreadPoolExecutor(max_workers=max(1, min(8, (os.cpu_count() or 4) - 2))) as havuz:
        for ad, bulunan in havuz.map(is_yap, adlar):
            yapilan += 1
            if ilerleme is not None:
                ilerleme(yapilan / float(len(adlar)))
            if bulunan:
                sonuc[ad] = bulunan
    return sonuc


def bulanik_fotograflar(gozlemler: dict, esik: float = BULANIK_ESIK_PX) -> list:
    """Names of the photos whose tags are, in the median, blurred beyond
    `esik` pixels (photos without a measurable tag are not judged)."""
    kotu = []
    for ad, etiketler in sorted(gozlemler.items()):
        b = [v[1] for v in etiketler.values() if v[1] is not None]
        if b and float(np.median(b)) > esik:
            kotu.append(ad)
    return kotu


# --- camera models --------------------------------------------------------

def _opencv_parametreleri(kam) -> tuple:
    """(fx, fy, cx, cy, k1, k2, p1, p2) of a COLMAP camera."""
    p = kam.parametreler
    if kam.model == "SIMPLE_PINHOLE":
        return (p[0], p[0], p[1], p[2], 0.0, 0.0, 0.0, 0.0)
    if kam.model == "PINHOLE":
        return (p[0], p[1], p[2], p[3], 0.0, 0.0, 0.0, 0.0)
    if kam.model == "SIMPLE_RADIAL":
        return (p[0], p[0], p[1], p[2], p[3], 0.0, 0.0, 0.0)
    if kam.model == "RADIAL":
        return (p[0], p[0], p[1], p[2], p[3], p[4], 0.0, 0.0)
    if kam.model == "OPENCV":
        return tuple(p[:8])
    raise ValueError(f"kamera modeli desteklenmiyor: {kam.model}")


def duzelt(kam, uv) -> tuple:
    """Pixels of a photo -> pixels of the ideal pinhole camera with the same
    K.  Returns (N x 2, K)."""
    fx, fy, cx, cy, k1, k2, p1, p2 = _opencv_parametreleri(kam)
    uv = np.asarray(uv, dtype=np.float64).reshape(-1, 2)
    xd, yd = (uv[:, 0] - cx) / fx, (uv[:, 1] - cy) / fy
    x, y = xd.copy(), yd.copy()
    for _ in range(30):
        r2 = x * x + y * y
        rad = 1.0 + k1 * r2 + k2 * r2 * r2
        dx = 2.0 * p1 * x * y + p2 * (r2 + 2.0 * x * x)
        dy = p1 * (r2 + 2.0 * y * y) + 2.0 * p2 * x * y
        x, y = (xd - dx) / rad, (yd - dy) / rad
    K = np.array([[fx, 0.0, cx], [0.0, fy, cy], [0.0, 0.0, 1.0]])
    return np.stack([x * fx + cx, y * fy + cy], axis=1), K


def _net_gorusler(kameralar: dict, goruntuler: list, gozlemler: dict, net_esik: float) -> dict:
    """{(tag id, corner): list of (P, ideal pixel, photo name)} from the
    observations sharper than `net_esik`."""
    gorusler: dict = {}
    for g in goruntuler:
        for etiket_id, (koseler, bulaniklik) in gozlemler.get(g.ad, {}).items():
            if bulaniklik is None or bulaniklik >= net_esik:
                continue
            ideal, K = duzelt(kameralar[g.kamera_id], koseler)
            P = izdusum_matrisi(K, g.R, g.t)
            for k in range(4):
                gorusler.setdefault((etiket_id, k), []).append((P, ideal[k], g.ad))
    return gorusler


def kose_hatasi_px(kameralar: dict, goruntuler: list, gozlemler: dict,
                   net_esik: float = NET_ESIK_PX):
    """How well the photos agree: every tag corner is triangulated from its
    sharp views; returns the median distance (px) between where the views
    saw it and where the model puts it, or None without enough tags."""
    hatalar = []
    for _, liste in _net_gorusler(kameralar, goruntuler, gozlemler, net_esik).items():
        if len(liste) < EN_AZ_GORUS:
            continue
        cozum = saglam_ucgenle([o[0] for o in liste], [o[1] for o in liste], 3.0)
        if cozum is None:
            continue
        X = np.append(cozum[0], 1.0)
        for P, u, _ in liste:
            x = P @ X
            hatalar.append(float(np.linalg.norm(x[:2] / x[2] - u)))
    return float(np.median(hatalar)) if len(hatalar) >= 16 else None


# --- the model as text ----------------------------------------------------

def _satirlar(yol: str) -> list:
    with open(yol, encoding="utf-8") as f:
        return [s.rstrip("\r\n") for s in f if not s.startswith("#")]


def girdi_modeli_yaz(model_metin: str, hedef: str, gozlemler: dict, net_esik: float = NET_ESIK_PX,
                     agirlik: int = TIE_AGIRLIGI, en_az_gozlem: int = EN_AZ_GOZLEM) -> dict:
    """Write the model the bundle adjustment starts from: the mapper's model
    (text, in `model_metin`) with OPENCV cameras, a camera of its own for
    every photo that has enough feature observations (the others share one),
    and the tag corners as tie points.  Returns counts."""
    kameralar = colmap_model.kameralari_oku(model_metin)
    goruntuler = colmap_model.goruntuleri_oku(model_metin)
    ham = _satirlar(os.path.join(model_metin, "images.txt"))
    kayitlar = []                               # [fields of line 1, keypoint fields]
    for i in range(0, len(ham) - 1, 2):
        p = ham[i].split(maxsplit=9)
        if len(p) == 10:
            kayitlar.append([p, ham[i + 1].split()])
    noktalar = [s for s in _satirlar(os.path.join(model_metin, "points3D.txt")) if s.strip()]
    sonraki = max((int(s.split(maxsplit=1)[0]) for s in noktalar), default=0) + 1
    ada_gore = {k[0][9]: k for k in kayitlar}

    # Tie points: every tag corner with enough sharp views.
    bag = 0
    for (etiket_id, k), liste in sorted(_net_gorusler(kameralar, goruntuler, gozlemler, net_esik).items()):
        if len(liste) < EN_AZ_GORUS:
            continue
        cozum = saglam_ucgenle([o[0] for o in liste], [o[1] for o in liste], 6.0)
        if cozum is None:
            continue
        X = [repr(float(v)) for v in cozum[0]]
        for _ in range(max(1, int(agirlik))):
            iz = []
            for _, _, ad in liste:              # every sharp view, also the ones the start value disagrees with
                kayit = ada_gore[ad]
                kose = gozlemler[ad][etiket_id][0][k]
                iz += [kayit[0][0], str(len(kayit[1]) // 3)]
                kayit[1] += [f"{kose[0]:.4f}", f"{kose[1]:.4f}", str(sonraki)]
            noktalar.append(" ".join([str(sonraki)] + X + ["255", "0", "0", "1.0"] + iz))
            sonraki += 1
        bag += 1

    # Cameras: the photo's own id when it has enough observations, else a shared one.
    ortak_id = max(int(k[0][0]) for k in kayitlar) + 1
    kendi, kamera_satirlari, kurulum_satirlari = 0, [], []
    ortak_yazildi = False
    for kayit in kayitlar:
        p = kayit[0]
        kam = kameralar[int(p[8])]
        gozlem = sum(1 for i in range(2, len(kayit[1]), 3) if kayit[1][i] != "-1")
        satir = f"OPENCV {kam.genislik} {kam.yukseklik} " + " ".join(repr(float(v)) for v in _opencv_parametreleri(kam))
        if gozlem >= en_az_gozlem:
            p[8] = p[0]
            kamera_satirlari.append(f"{p[0]} {satir}")
            kurulum_satirlari.append(f"{p[0]} 1 CAMERA {p[0]}")
            kendi += 1
        else:
            p[8] = str(ortak_id)
            if not ortak_yazildi:
                kamera_satirlari.append(f"{ortak_id} {satir}")
                kurulum_satirlari.append(f"{ortak_id} 1 CAMERA {ortak_id}")
                ortak_yazildi = True
    os.makedirs(hedef, exist_ok=True)

    def yaz(ad, satirlar):
        with open(os.path.join(hedef, ad), "w", encoding="utf-8", newline="\n") as f:
            f.write("\n".join(satirlar) + "\n")

    yaz("cameras.txt", kamera_satirlari)
    yaz("rigs.txt", kurulum_satirlari)          # COLMAP 4: one rig per camera
    yaz("frames.txt", [f"{k[0][0]} {k[0][8]} " + " ".join(k[0][1:8]) + f" 1 CAMERA {k[0][8]} {k[0][0]}"
                       for k in kayitlar])
    yaz("images.txt", [s for k in kayitlar for s in (" ".join(k[0]), " ".join(k[1]))])
    yaz("points3D.txt", noktalar)
    return {"bag_kosesi": bag, "kendi_kamerasi": kendi, "fotograf": len(kayitlar)}


def _kayma_asildi(once: dict, sonra: dict, goruntuler_once: list, goruntuler_sonra: list) -> bool:
    """True when some photo's principal point moved further than a phone's
    stabiliser could account for: the adjustment diverged."""
    eski = {g.ad: once[g.kamera_id] for g in goruntuler_once}
    for g in goruntuler_sonra:
        a, b = _opencv_parametreleri(eski[g.ad]), _opencv_parametreleri(sonra[g.kamera_id])
        if max(abs(b[2] - a[2]), abs(b[3] - a[3])) > EN_COK_KAYMA_ORANI * eski[g.ad].genislik:
            return True
        if not all(np.isfinite(v) for v in b):
            return True
    return False


def uygula(kosucu, model_metin: str, klasor: str, gozlemler: dict) -> dict:
    """Refine the mapper's model (text in `model_metin`).

    Returns {"model": folder of the refined model (binary) or None when the
    mapper's model should be kept, "once_px", "sonra_px": the tag-corner
    check before and after (None without tags), "bag_kosesi": tie corners,
    "neden": why the refinement was not used (None when it was)}.
    Never raises for a failed refinement: the mapper's model still works."""
    kameralar = colmap_model.kameralari_oku(model_metin)
    goruntuler = colmap_model.goruntuleri_oku(model_metin)
    once = kose_hatasi_px(kameralar, goruntuler, gozlemler)
    sonuc = {"model": None, "once_px": once, "sonra_px": None, "bag_kosesi": 0, "neden": None}
    giris_metin = os.path.join(klasor, "giris_metin")
    giris = os.path.join(klasor, "giris")
    cikis = os.path.join(klasor, "cikis")
    cikis_metin = os.path.join(klasor, "cikis_metin")
    for yol in (giris, cikis, cikis_metin):
        os.makedirs(yol, exist_ok=True)
    try:
        bilgi = girdi_modeli_yaz(model_metin, giris_metin, gozlemler)
        sonuc["bag_kosesi"] = bilgi["bag_kosesi"]
        if bilgi["bag_kosesi"] < EN_AZ_BAG_KOSESI:
            # A camera of its own per photo is many unknowns; without the
            # tags nothing ties them down and nothing can check the result.
            sonuc["neden"] = "net görülen işaret az"
            return sonuc
        kosucu.calistir("model_converter", ["--input_path", giris_metin, "--output_path", giris,
                                            "--output_type", "BIN"])
        kosucu.calistir("bundle_adjuster",
                        ["--input_path", giris, "--output_path", cikis,
                         "--BundleAdjustment.refine_focal_length", "0",
                         "--BundleAdjustment.refine_principal_point", "1",
                         "--BundleAdjustment.refine_extra_params", "1"])
        kosucu.calistir("model_converter", ["--input_path", cikis, "--output_path", cikis_metin,
                                            "--output_type", "TXT"])
    except (ColmapHatasi, OSError, ValueError) as hata:
        sonuc["neden"] = f"ince hizalama çalışmadı ({type(hata).__name__})"
        return sonuc
    yeni_kameralar = colmap_model.kameralari_oku(cikis_metin)
    yeni_goruntuler = colmap_model.goruntuleri_oku(cikis_metin)
    if len(yeni_goruntuler) != len(goruntuler):
        sonuc["neden"] = "ince hizalama fotoğraf kaybetti"
        return sonuc
    if _kayma_asildi(kameralar, yeni_kameralar, goruntuler, yeni_goruntuler):
        sonuc["neden"] = "ince hizalama tutarsız sonuç verdi"
        return sonuc
    sonra = kose_hatasi_px(yeni_kameralar, yeni_goruntuler, gozlemler)
    sonuc["sonra_px"] = sonra
    if once is not None and sonra is not None and sonra > once:
        sonuc["neden"] = "ince hizalama etiket uyumunu kötüleştirdi"
        return sonuc
    sonuc["model"] = cikis
    return sonuc
