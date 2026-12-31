"""AprilTag tag36h11 markers: drawing (tests, synthetic scene) and detection.

Drawing rule used here (IDs 0-11, classic row-major codes):
  * 6 x 6 data cells; the most significant bit of the 36-bit code is the
    top-left data cell, then row-major; 1 = white, 0 = black;
  * a one-cell black ring around the data (8 x 8 cells in total);
  * at least one cell of white around the ring (10 x 10 cells as drawn).

OpenCV's DICT_APRILTAG_36h11 stores the same patterns rotated by 180 degrees,
so the IDs agree but "corner 0" is a different physical corner.  Nothing in
this program depends on which corner is which: the pipeline only needs the
corner order to be the same in every photo (it is, the detector orders the
corners relative to the decoded pattern) and then uses the tag centre.
"""
from __future__ import annotations

import numpy as np

AILE = "tag36h11"

TAG36H11_KODLARI = (
    0xD5D628584, 0xD97F18B49, 0xDD280910E, 0xE479E9C98,
    0xEBCBCA822, 0xF31DAB3AC, 0x056A5D085, 0x10652E1D4,
    0x22B1DFEAD, 0x265AD0472, 0x34FE91B86, 0x3FF962CD5,
)

# The A4 sheet "sayfa": tag centres in page coordinates (mm, origin top-left,
# y down).  The black square is 24 mm = 8 cells of 3 mm.
A4_GENISLIK_MM = 210.0
A4_YUKSEKLIK_MM = 297.0
SAYFA_ETIKET_BOYU_MM = 24.0
SAYFA_MERKEZLERI_MM = {
    0: (25.0, 35.0), 1: (105.0, 35.0), 2: (185.0, 35.0),
    3: (25.0, 148.5), 4: (185.0, 148.5),
    5: (25.0, 262.0), 6: (105.0, 262.0), 7: (185.0, 262.0),
}


def etiket_hucreleri(etiket_id: int) -> np.ndarray:
    """10 x 10 cell grid (1 = white, 0 = black) including the white margin."""
    kod = TAG36H11_KODLARI[etiket_id]
    izgara = np.ones((10, 10), dtype=np.uint8)
    izgara[1:9, 1:9] = 0  # black ring + data area
    for i in range(36):
        bit = (kod >> (35 - i)) & 1  # MSB first
        izgara[2 + i // 6, 2 + i % 6] = bit
    return izgara


def etiket_ciz(etiket_id: int, hucre_px: int) -> np.ndarray:
    """Grey image (0/255) of one tag, 10 cells wide including white margin."""
    izgara = etiket_hucreleri(etiket_id)
    return np.kron(izgara, np.ones((hucre_px, hucre_px), dtype=np.uint8)) * 255


def etiketi_yerlestir(resim: np.ndarray, etiket_id: int, merkez_x_px: float,
                      merkez_y_px: float, kare_px: int) -> None:
    """Draw the tag so that its black square (8 cells) is `kare_px` wide and
    centred on the given pixel position.  `kare_px` must be a multiple of 8."""
    if kare_px % 8:
        raise ValueError("kare_px 8'in katı olmalı")
    hucre = kare_px // 8
    kare = etiket_ciz(etiket_id, hucre)[hucre:-hucre, hucre:-hucre]  # drop margin
    x0 = int(round(merkez_x_px - kare_px / 2))
    y0 = int(round(merkez_y_px - kare_px / 2))
    resim[y0:y0 + kare_px, x0:x0 + kare_px] = kare


def sayfa_ciz(px_per_mm: int = 8, nokta_sayisi: int = 2500, tohum: int = 1) -> np.ndarray:
    """The A4 marker sheet as a grey image, with random dark dots for texture
    (the dots stay at least 6 mm away from every tag square)."""
    w = int(round(A4_GENISLIK_MM * px_per_mm))
    h = int(round(A4_YUKSEKLIK_MM * px_per_mm))
    resim = np.full((h, w), 255, dtype=np.uint8)
    rng = np.random.default_rng(tohum)
    yari = SAYFA_ETIKET_BOYU_MM / 2 + 6.0
    import cv2
    for _ in range(nokta_sayisi):
        x, y = rng.uniform(3, A4_GENISLIK_MM - 3), rng.uniform(3, A4_YUKSEKLIK_MM - 3)
        if any(abs(x - cx) < yari and abs(y - cy) < yari
               for cx, cy in SAYFA_MERKEZLERI_MM.values()):
            continue
        r = rng.uniform(0.3, 1.4)
        cv2.circle(resim, (int(x * px_per_mm), int(y * px_per_mm)),
                   max(1, int(r * px_per_mm)), int(rng.integers(0, 170)), -1, cv2.LINE_AA)
    kare_px = int(round(SAYFA_ETIKET_BOYU_MM * px_per_mm))
    for etiket_id, (cx, cy) in SAYFA_MERKEZLERI_MM.items():
        etiketi_yerlestir(resim, etiket_id, cx * px_per_mm, cy * px_per_mm, kare_px)
    return resim


def dedektor_olustur():
    """cv2.aruco detector for tag36h11 with sub-pixel corner refinement."""
    import cv2
    aruco = cv2.aruco
    sozluk = aruco.getPredefinedDictionary(aruco.DICT_APRILTAG_36h11)
    p = aruco.DetectorParameters()
    p.cornerRefinementMethod = aruco.CORNER_REFINE_SUBPIX
    p.cornerRefinementMaxIterations = 50
    p.cornerRefinementMinAccuracy = 0.01
    # Large photos: let the adaptive threshold look at larger windows too.
    p.adaptiveThreshWinSizeMin = 5
    p.adaptiveThreshWinSizeMax = 45
    p.adaptiveThreshWinSizeStep = 10
    return aruco.ArucoDetector(sozluk, p)


def etiketleri_bul(gri: np.ndarray, dedektor, gecerli_idler) -> dict:
    """Detect tags in a grey image.

    Returns {id: 4x2 float array}.  Pixel coordinates follow the COLMAP
    convention (the centre of the top-left pixel is (0.5, 0.5)); OpenCV puts
    that centre at (0, 0), hence the +0.5.  IDs outside `gecerli_idler` and
    IDs that appear more than once in the same image are dropped.
    """
    koseler, idler, _ = dedektor.detectMarkers(gri)
    sonuc: dict = {}
    cift = set()
    if idler is None:
        return sonuc
    for kose, etiket_id in zip(koseler, np.asarray(idler).reshape(-1)):
        etiket_id = int(etiket_id)
        if etiket_id not in gecerli_idler:
            continue
        if etiket_id in sonuc:
            cift.add(etiket_id)
            continue
        sonuc[etiket_id] = np.asarray(kose, dtype=np.float64).reshape(4, 2) + 0.5
    for etiket_id in cift:
        del sonuc[etiket_id]
    return sonuc
