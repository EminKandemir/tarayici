"""The dense workspace, built by hand: every photo cut to the part that shows
the region of interest, at a chosen scale.

Why not COLMAP's own `image_undistorter --max_image_size`: it can only shrink
whole photos.  A part on the marker sheet fills a small part of each photo,
so shrinking to fit the memory threw away exactly the detail we wanted (first
real scan: 4032 px photos worked on at 2400 px, fused at 1840 px).  Cutting
each photo to the object keeps the object at full resolution with a fraction
of the pixels, which is what the depth and fusion steps pay for in time and
memory.

Input is the full-size undistorted workspace (`image_undistorter` at full
size: PINHOLE cameras, one pose per photo) as text.  Output is a COLMAP
dense workspace:

    images/<name>.png        the cut (and possibly shrunk) photos, lossless
    sparse/cameras.txt       one PINHOLE camera per photo
    sparse/images.txt        the same poses, keypoints moved into the cut
    sparse/points3D.txt      the sparse points seen by at least two kept photos
    stereo/patch-match.cfg   every photo with automatic source selection
    stereo/fusion.cfg        every photo
    stereo/depth_maps, normal_maps, consistency_graphs (empty)

Pixel convention: the sparse model puts the centre of the top-left pixel at
(0.5, 0.5), so a cut at integer (x0, y0) moves the principal point by exactly
(-x0, -y0) and a resize multiplies coordinates.  The dense stage behaves as
if that centre were at (0, 0); `ana_nokta_kaymasi` (-0.5) cancels it, see
islem_hatti.YOGUN_ANA_NOKTA_KAYMASI_PX.
"""
from __future__ import annotations

import math
import os
from concurrent.futures import ThreadPoolExecutor

import numpy as np

from hatalar import IslemHatasi

KENAR_PAYI_PX = 32          # kept around the projected region (matching windows need it)
EN_AZ_KENAR_PX = 96         # a cut smaller than this on a side is not worth a depth map
KAYNAK_SAYISI = 20          # source photos per reference photo (COLMAP's default)


def kutu_koseleri(sinir) -> np.ndarray:
    """(x0, x1, y0, y1, z0, z1) -> the 8 corners, 8 x 3."""
    x0, x1, y0, y1, z0, z1 = [float(v) for v in sinir]
    return np.array([[x, y, z] for x in (x0, x1) for y in (y0, y1) for z in (z0, z1)])


def modele_cevir(olcek_sonucu, noktalar_mm) -> np.ndarray:
    """Output frame (mm) -> COLMAP's frame: the inverse of OlcekSonucu.uygula."""
    p = np.asarray(noktalar_mm, dtype=np.float64)
    return ((p - olcek_sonucu.t) / olcek_sonucu.olcek) @ olcek_sonucu.R


def kirpma_dikdortgenleri(kameralar: dict, goruntuler: list, koseler_model, pay: int = KENAR_PAYI_PX,
                          en_az: int = EN_AZ_KENAR_PX) -> dict:
    """For every photo, the pixel rectangle (x0, y0, x1, y1), end exclusive,
    that contains the projection of the box with corners `koseler_model`
    (COLMAP frame) plus a margin, clipped to the photo.  None when the box is
    not in front of the camera or the rectangle is too small to be useful."""
    koseler = np.asarray(koseler_model, dtype=np.float64)
    sonuc = {}
    for g in goruntuler:
        kam = kameralar[g.kamera_id]
        K = kam.K()
        xc = koseler @ g.R.T + g.t
        if np.any(xc[:, 2] <= 1e-9):        # box reaches behind the camera: keep the whole photo
            sonuc[g.ad] = (0, 0, kam.genislik, kam.yukseklik)
            continue
        uv = (xc @ K.T)
        uv = uv[:, :2] / uv[:, 2:3]
        x0 = max(0, int(np.floor(uv[:, 0].min())) - pay)
        y0 = max(0, int(np.floor(uv[:, 1].min())) - pay)
        x1 = min(kam.genislik, int(np.ceil(uv[:, 0].max())) + pay)
        y1 = min(kam.yukseklik, int(np.ceil(uv[:, 1].max())) + pay)
        sonuc[g.ad] = (x0, y0, x1, y1) if (x1 - x0 >= en_az and y1 - y0 >= en_az) else None
    return sonuc


def _goruntu_satirlari(yol: str) -> list:
    """images.txt as a list of (first line fields, second line text)."""
    with open(yol, encoding="utf-8") as f:
        satirlar = [s.rstrip("\r\n") for s in f if not s.startswith("#")]
    cikti = []
    for i in range(0, len(satirlar) - 1, 2):
        p = satirlar[i].split(maxsplit=9)
        if len(p) == 10:
            cikti.append((p, satirlar[i + 1]))
    return cikti


def _kes_yaz(kaynak: str, hedef: str, dikdortgen, boyut) -> None:
    import cv2
    veri = np.fromfile(kaynak, dtype=np.uint8)
    # pixels exactly as stored (COLMAP ignores the EXIF orientation mark)
    resim = cv2.imdecode(veri, cv2.IMREAD_COLOR | cv2.IMREAD_IGNORE_ORIENTATION)
    if resim is None:
        raise IslemHatasi("Düzeltilmiş fotoğraf okunamadı: " + os.path.basename(kaynak))
    x0, y0, x1, y1 = dikdortgen
    parca = resim[y0:y1, x0:x1]
    if (parca.shape[1], parca.shape[0]) != tuple(boyut):
        parca = cv2.resize(parca, tuple(boyut), interpolation=cv2.INTER_AREA)
    tamam, kod = cv2.imencode(".png", parca, [cv2.IMWRITE_PNG_COMPRESSION, 1])
    if not tamam:
        raise IslemHatasi("Kesilen fotoğraf yazılamadı.")
    kod.tofile(hedef)                      # works with any path characters


def calisma_alani_kur(kaynak_goruntuler: str, model_metin: str, kameralar: dict, goruntuler: list,
                      hedef: str, dikdortgenler: dict | None = None, uzun_kenar: int | None = None,
                      olcek: float | None = None, ana_nokta_kaymasi: float = -0.5,
                      atla=(), iptal=None, ilerleme=None) -> dict:
    """Write the dense workspace into `hedef`.

    kaynak_goruntuler  folder of the full-size undistorted photos
    model_metin        their model as text (cameras.txt, images.txt, points3D.txt)
    dikdortgenler      {photo name: rectangle or None} (None here: whole photos)
    uzun_kenar         shrink so that no cut is longer than this, or
    olcek              shrink by this factor (<= 1); both None: full size
    atla               photo names to leave out (blurred ones)

    Returns {photo name: (width, height)} of what was written.  Photos whose
    rectangle is None, or that are in `atla`, are left out.
    """
    import cv2  # noqa: F401  (fail early, before any folder is made)
    atla = set(atla)
    secim = {}
    for g in goruntuler:
        kam = kameralar[g.kamera_id]
        d = (0, 0, kam.genislik, kam.yukseklik) if dikdortgenler is None else dikdortgenler.get(g.ad)
        if d is not None and g.ad not in atla:
            secim[g.ad] = (g, kam, d)
    if len(secim) < 3:
        raise IslemHatasi("Nesneyi gören yeterli fotoğraf yok (en az 3 gerekli).")
    en_uzun = max(max(d[2] - d[0], d[3] - d[1]) for _, _, d in secim.values())
    s = 1.0
    if olcek is not None:
        s = min(1.0, float(olcek))
    elif uzun_kenar is not None and en_uzun > uzun_kenar:
        s = uzun_kenar / float(en_uzun)
    for alt in ("images", "sparse", os.path.join("stereo", "depth_maps"),
                os.path.join("stereo", "normal_maps"), os.path.join("stereo", "consistency_graphs")):
        os.makedirs(os.path.join(hedef, alt), exist_ok=True)

    plan = {}        # old name -> (new name, rectangle, (w, h), camera line)
    for ad, (g, kam, d) in secim.items():
        x0, y0, x1, y1 = d
        w, h = max(1, int(round((x1 - x0) * s))), max(1, int(round((y1 - y0) * s)))
        sx, sy = w / float(x1 - x0), h / float(y1 - y0)
        K = kam.K()
        fx, fy = float(K[0, 0] * sx), float(K[1, 1] * sy)      # plain floats: they are written with repr
        cx = float((K[0, 2] - x0) * sx + ana_nokta_kaymasi)
        cy = float((K[1, 2] - y0) * sy + ana_nokta_kaymasi)
        yeni = os.path.splitext(ad)[0] + ".png"
        plan[ad] = (yeni, d, (w, h), (fx, fy, cx, cy), (sx, sy))

    # Sparse model: cameras, images (keypoints moved), points seen by two kept photos.
    # A keypoint the undistorter could not place (written as nan) is dropped
    # together with its entry in the point's track; the keypoint lists are
    # rebuilt, so the indices in the tracks are new ones.
    satirlar = _goruntu_satirlari(os.path.join(model_metin, "images.txt"))
    yeni_indeks = {}                 # (image id, old keypoint index) -> new index
    tutulan = {}                     # image id -> list of [x, y, point id] (strings)
    for p, noktalar in satirlar:
        if p[9] not in plan:
            continue
        _, d, _, _, (sx, sy) = plan[p[9]]
        q = noktalar.split()
        liste = []
        for i in range(0, len(q) - 2, 3):
            if q[i + 2] == "-1":
                continue             # the dense stage has no use for unmatched keypoints
            try:
                x, y = (float(q[i]) - d[0]) * sx, (float(q[i + 1]) - d[1]) * sy
            except ValueError:
                continue
            if not (np.isfinite(x) and np.isfinite(y)):
                continue
            yeni_indeks[(p[0], str(i // 3))] = len(liste)
            liste.append([f"{x:.3f}", f"{y:.3f}", q[i + 2]])
        tutulan[p[0]] = liste
    nokta_satirlari = []
    gecerli_noktalar = set()
    with open(os.path.join(model_metin, "points3D.txt"), encoding="utf-8") as f:
        for satir in f:
            if satir.startswith("#") or not satir.strip():
                continue
            p = satir.split()
            iz = []
            for i in range(8, len(p) - 1, 2):
                yeni_i = yeni_indeks.get((p[i], p[i + 1]))
                if yeni_i is not None:
                    iz += [p[i], str(yeni_i)]
            if len(iz) >= 4 and all(np.isfinite(float(v)) for v in p[1:4]):
                gecerli_noktalar.add(p[0])
                nokta_satirlari.append(" ".join(p[:8] + iz))
    if not nokta_satirlari:
        raise IslemHatasi("Seyrek modelde ortak nokta kalmadı.")
    seyrek = os.path.join(hedef, "sparse")
    with open(os.path.join(seyrek, "points3D.txt"), "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(nokta_satirlari) + "\n")
    kamera_satirlari, goruntu_satirlari, adlar = [], [], []
    for p, _ in satirlar:
        if p[9] not in plan:
            continue
        yeni, d, (w, h), (fx, fy, cx, cy), _ = plan[p[9]]
        kimlik = p[0]                                   # camera id = image id
        kamera_satirlari.append(f"{kimlik} PINHOLE {w} {h} {fx!r} {fy!r} {cx!r} {cy!r}")
        goruntu_satirlari.append(" ".join(p[:8] + [kimlik, yeni]))
        goruntu_satirlari.append(" ".join(f"{x} {y} {pid if pid in gecerli_noktalar else '-1'}"
                                          for x, y, pid in tutulan[p[0]]))
        adlar.append(yeni)
    with open(os.path.join(seyrek, "cameras.txt"), "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(kamera_satirlari) + "\n")
    with open(os.path.join(seyrek, "images.txt"), "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(goruntu_satirlari) + "\n")
    stereo = os.path.join(hedef, "stereo")
    with open(os.path.join(stereo, "patch-match.cfg"), "w", encoding="utf-8", newline="\n") as f:
        for ad in adlar:
            f.write(f"{ad}\n__auto__, {KAYNAK_SAYISI}\n")
    with open(os.path.join(stereo, "fusion.cfg"), "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(adlar) + "\n")

    # The photos themselves.
    yapilan = [0]

    def is_yap(ad):
        if iptal is not None and iptal.is_set():
            return
        yeni, d, boyut, _, _ = plan[ad]
        _kes_yaz(os.path.join(kaynak_goruntuler, ad), os.path.join(hedef, "images", yeni), d, boyut)

    with ThreadPoolExecutor(max_workers=max(1, min(8, (os.cpu_count() or 4) - 2))) as havuz:
        for _ in havuz.map(is_yap, list(plan)):
            yapilan[0] += 1
            if ilerleme is not None:
                ilerleme(yapilan[0] / float(len(plan)))
    return {plan[ad][0]: plan[ad][2] for ad in plan}


# --- point cloud helpers (COLMAP's fused.ply: x y z nx ny nz r g b) -------

_TIPLER = {"float": "f4", "float32": "f4", "double": "f8", "uchar": "u1", "uint8": "u1",
           "int": "i4", "int32": "i4", "uint": "u4", "short": "i2", "ushort": "u2", "char": "i1"}


def bulut_oku(yol: str):
    """Read a binary little-endian PLY point cloud.  Returns (structured
    array with all vertex properties, header lines)."""
    with open(yol, "rb") as f:
        baslik = []
        while True:
            satir = f.readline()
            if not satir:
                raise IslemHatasi("Nokta bulutu dosyası bozuk.")
            baslik.append(satir.decode("ascii", "replace").strip())
            if baslik[-1] == "end_header":
                break
        if "format binary_little_endian 1.0" not in baslik:
            raise IslemHatasi("Nokta bulutu beklenen biçimde değil.")
        sayi, alanlar, icinde = 0, [], False
        for s in baslik:
            p = s.split()
            if p[:2] == ["element", "vertex"]:
                sayi, icinde = int(p[2]), True
            elif p[:1] == ["element"]:
                icinde = False
            elif p[:1] == ["property"] and icinde:
                alanlar.append((p[2], "<" + _TIPLER[p[1]]))
        veri = np.fromfile(f, dtype=np.dtype(alanlar), count=sayi)
    return veri, baslik


def bulut_yaz(yol: str, veri) -> None:
    ters = {"f4": "float", "f8": "double", "u1": "uchar", "i4": "int", "u4": "uint", "i2": "short",
            "u2": "ushort", "i1": "char"}
    baslik = ["ply", "format binary_little_endian 1.0", f"element vertex {len(veri)}"]
    for ad in veri.dtype.names:
        baslik.append(f"property {ters[veri.dtype[ad].str.lstrip('<|')]} {ad}")
    baslik.append("end_header")
    with open(yol, "wb") as f:
        f.write(("\n".join(baslik) + "\n").encode("ascii"))
        veri.tofile(f)


def bulut_noktalari(veri) -> np.ndarray:
    return np.stack([veri["x"], veri["y"], veri["z"]], axis=1).astype(np.float64)


NESNE_TABAN_MM = 3.0        # points lower than this above the sheet are the sheet
NESNE_PAYI_MM = 12.0        # kept around the object found in the coarse pass
NESNE_HUCRE_MM = 2.0
NESNE_EN_AZ_HUCRE = 12      # about half a square centimetre


def nesne_kutusu(noktalar_mm, cerceve, tavan_mm: float, pay: float = NESNE_PAYI_MM):
    """The box around what stands on the sheet, from the coarse point cloud.

    noktalar_mm  N x 3 in the sheet frame (z up from the sheet)
    cerceve      (x0, x1, y0, y1): the outline the final model is cut to
    Returns (x0, x1, y0, y1, z0, z1) or None when nothing stands on the sheet
    (then the caller keeps the whole outline).

    The coarse cloud has stray points above the bare sheet, so single high
    points prove nothing.  The sheet is divided into 2 mm cells; a cell
    belongs to the object when most of its points are above the sheet (under
    a stray point the sheet itself is still seen, under an object it is
    not).  Isolated cells are dropped, the rest give the box."""
    import cv2
    p = np.asarray(noktalar_mm, dtype=np.float64)
    x0, x1, y0, y1 = [float(v) for v in cerceve]
    ic = (p[:, 0] >= x0) & (p[:, 0] < x1) & (p[:, 1] >= y0) & (p[:, 1] < y1) & \
         (p[:, 2] > -10.0) & (p[:, 2] < tavan_mm)
    p = p[ic]
    if len(p) == 0:
        return None
    h = NESNE_HUCRE_MM
    nx, ny = int(np.ceil((x1 - x0) / h)), int(np.ceil((y1 - y0) / h))
    ix = np.minimum(nx - 1, ((p[:, 0] - x0) / h).astype(np.int64))
    iy = np.minimum(ny - 1, ((p[:, 1] - y0) / h).astype(np.int64))
    ust = p[:, 2] > NESNE_TABAN_MM
    hepsi = np.bincount(iy * nx + ix, minlength=nx * ny).reshape(ny, nx)
    yuksek = np.bincount((iy * nx + ix)[ust], minlength=nx * ny).reshape(ny, nx)
    nesne = ((yuksek >= 2) & (yuksek * 2 > hepsi)).astype(np.uint8)
    nesne = cv2.morphologyEx(nesne, cv2.MORPH_OPEN, np.ones((3, 3), np.uint8))
    if int(nesne.sum()) < NESNE_EN_AZ_HUCRE:
        return None
    satir, sutun = np.nonzero(nesne)
    secili = ust & (nesne[iy, ix] > 0)
    tepe = float(np.percentile(p[secili, 2], 99.5)) if secili.any() else NESNE_TABAN_MM
    return (max(x0, x0 + sutun.min() * h - pay), min(x1, x0 + (sutun.max() + 1) * h + pay),
            max(y0, y0 + satir.min() * h - pay), min(y1, y0 + (satir.max() + 1) * h + pay),
            -pay, min(tavan_mm, tepe + pay))



def kutu_icinde(noktalar_mm, kutu) -> np.ndarray:
    """Mask of the points inside the box (x0, x1, y0, y1, z0, z1)."""
    p = np.asarray(noktalar_mm)
    return ((p[:, 0] >= kutu[0]) & (p[:, 0] <= kutu[1]) & (p[:, 1] >= kutu[2]) & (p[:, 1] <= kutu[3]) &
            (p[:, 2] >= kutu[4]) & (p[:, 2] <= kutu[5]))


YUZEY_HUCRE_MM = 1.0
YUZEY_NOKTA_AGIRLIGI = 4        # poisson_mesher point weight (COLMAP's default: 1)


def yuzey_ayari(noktalar_mm) -> tuple:
    """(octree depth, trim) for poisson_mesher on a cloud given in mm.

    COLMAP's default depth (13) makes cells far smaller than the distance
    between the points of a small object, and the surface then follows the
    noise of single points.  Here a cell is two point spacings wide, so
    about four points share a cell and their noise averages out.  The
    spacing comes from the surface area (the number of occupied 1 mm cells)
    divided by the number of points, so a denser cloud gets finer cells.

    Measured on a real scan (70 000 points on a 12 cm part, point noise
    0.17 mm), surface against its own points: cells of one spacing (depth
    8, weight 1) - spread 0.32 mm, 10.0 % of the surface further than
    0.5 mm from the points, many bubbles; two spacings with point weight 4
    (depth 7) - 0.30 mm, 9.1 %, and the bubbles mostly gone; the same with
    weight 1 pulled the ends of the part in by 1.6 mm.

    `trim` is a density threshold in octree levels; a few levels under the
    depth removes the bubbles the solver closes the open surface with (at
    `depth` <= 10 COLMAP's default of 10 removes everything)."""
    p = np.asarray(noktalar_mm, dtype=np.float64)
    if len(p) < 100:
        return 7, 3
    kenar = float((p.max(axis=0) - p.min(axis=0)).max())
    dolu = len(np.unique(np.floor(p / YUZEY_HUCRE_MM).astype(np.int64), axis=0))
    aralik = YUZEY_HUCRE_MM * math.sqrt(dolu / float(len(p)))
    derinlik = int(min(11, max(6, round(math.log2(max(2.0, kenar / (2.0 * aralik)))))))
    return derinlik, max(3, derinlik - 4)
