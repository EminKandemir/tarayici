"""Measure the tag positions: detect the tags in every undistorted photo and
triangulate each tag corner from all views that saw it."""
from __future__ import annotations

import os
import threading
from concurrent.futures import ThreadPoolExecutor

import numpy as np

import isaretler
from ucgenleme import izdusum_matrisi, saglam_ucgenle

_yerel = threading.local()


def _goruntude_bul(yol: str, gecerli: frozenset) -> dict:
    import cv2
    if not hasattr(_yerel, "dedektor"):
        _yerel.dedektor = isaretler.dedektor_olustur()  # one detector per thread
    veri = np.fromfile(yol, dtype=np.uint8)             # works with any path characters
    # Pixels exactly as stored.  Phone photos are stored sideways with an EXIF
    # "rotate" mark; COLMAP ignores the mark (and copies it to the undistorted
    # images), so its cameras are in the stored pixel grid.  OpenCV would turn
    # the image by default and every corner would land in the wrong place.
    gri = cv2.imdecode(veri, cv2.IMREAD_GRAYSCALE | cv2.IMREAD_IGNORE_ORIENTATION)
    if gri is None:
        return {}
    return isaretler.etiketleri_bul(gri, _yerel.dedektor, gecerli)


def etiketleri_olc(goruntu_klasoru: str, kameralar: dict, goruntuler: list, gecerli_idler,
                   ilerleme=None, iptal=None, is_parcacigi: int | None = None) -> dict:
    """Returns {tag id: {"merkez": (3,), "koseler": (4, 3), "gorus": int,
    "hata_px": float, "kenar": float}} in the frame of the given COLMAP
    model.  A tag is reported only when all four corners were triangulated
    from at least three agreeing views.

    Reprojection threshold: 2 px, or 1/1000 of the image width if larger.
    """
    gecerli = frozenset(int(i) for i in gecerli_idler)
    if not gecerli:
        return {}
    Pler = {}
    for g in goruntuler:
        kam = kameralar[g.kamera_id]
        Pler[g.ad] = (izdusum_matrisi(kam.K(), g.R, g.t), kam.genislik)
    n = is_parcacigi or max(1, min(8, (os.cpu_count() or 4) - 2))
    gozlemler: dict = {}       # id -> list of (P, 4x2 corners, width)
    yapilan = 0

    def is_yap(g):
        if iptal is not None and iptal.is_set():
            return g, {}
        return g, _goruntude_bul(os.path.join(goruntu_klasoru, g.ad), gecerli)

    with ThreadPoolExecutor(max_workers=n) as havuz:
        for g, bulunan in havuz.map(is_yap, goruntuler):
            yapilan += 1
            if ilerleme is not None:
                ilerleme(yapilan / max(1, len(goruntuler)))
            P, genislik = Pler[g.ad]
            for etiket_id, koseler in bulunan.items():
                gozlemler.setdefault(etiket_id, []).append((P, koseler, genislik))

    sonuc = {}
    for etiket_id, liste in sorted(gozlemler.items()):
        if len(liste) < 3:
            continue
        esik = max(2.0, max(g for _, _, g in liste) / 1000.0)
        koseler3, hatalar, gorus = [], [], []
        for k in range(4):
            cozum = saglam_ucgenle([P for P, _, _ in liste], [c[k] for _, c, _ in liste], esik)
            if cozum is None:
                break
            X, tutulan, rms = cozum
            koseler3.append(X)
            hatalar.append(rms)
            gorus.append(len(tutulan))
        if len(koseler3) != 4:
            continue
        koseler3 = np.asarray(koseler3)
        kenar = float(np.mean([np.linalg.norm(koseler3[k] - koseler3[(k + 1) % 4]) for k in range(4)]))
        sonuc[etiket_id] = {
            "merkez": koseler3.mean(axis=0), "koseler": koseler3, "gorus": int(min(gorus)),
            "hata_px": float(np.sqrt(np.mean(np.square(hatalar)))), "kenar": kenar,
        }
    return sonuc
