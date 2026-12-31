"""Reading a COLMAP model exported as text (cameras.txt, images.txt).

The text format is documented and stable across COLMAP versions, unlike the
binary files, so the pipeline converts with `model_converter --output_type
TXT` and reads the result here.
"""
from __future__ import annotations

import os
from dataclasses import dataclass

import numpy as np

from ucgenleme import kuaterniyondan_donme


@dataclass
class Kamera:
    model: str
    genislik: int
    yukseklik: int
    parametreler: tuple

    def K(self) -> np.ndarray:
        """Intrinsic matrix; only the distortion-free models are accepted
        (that is what `image_undistorter` writes)."""
        p = self.parametreler
        if self.model == "PINHOLE":
            fx, fy, cx, cy = p[:4]
        elif self.model == "SIMPLE_PINHOLE":
            fx = fy = p[0]
            cx, cy = p[1:3]
        else:
            raise ValueError(f"kamera modeli desteklenmiyor: {self.model}")
        return np.array([[fx, 0.0, cx], [0.0, fy, cy], [0.0, 0.0, 1.0]])


@dataclass
class Goruntu:
    ad: str
    kamera_id: int
    R: np.ndarray   # world -> camera
    t: np.ndarray

    def merkez(self) -> np.ndarray:
        return -self.R.T @ self.t


def kameralari_oku(klasor: str) -> dict:
    kameralar = {}
    with open(os.path.join(klasor, "cameras.txt"), encoding="utf-8") as f:
        for satir in f:
            p = satir.split()
            if not p or p[0].startswith("#"):
                continue
            kameralar[int(p[0])] = Kamera(p[1], int(p[2]), int(p[3]), tuple(float(x) for x in p[4:]))
    return kameralar


def goruntuleri_oku(klasor: str) -> list:
    """images.txt has two lines per image; the second (2D points) may be
    empty, so blank lines must not be skipped."""
    with open(os.path.join(klasor, "images.txt"), encoding="utf-8") as f:
        satirlar = [s.rstrip("\r\n") for s in f if not s.startswith("#")]
    goruntuler = []
    for i in range(0, len(satirlar), 2):
        p = satirlar[i].split(maxsplit=9)
        if len(p) < 10:
            continue
        q = [float(x) for x in p[1:5]]
        t = np.array([float(x) for x in p[5:8]])
        goruntuler.append(Goruntu(ad=p[9], kamera_id=int(p[8]), R=kuaterniyondan_donme(*q), t=t))
    return goruntuler
