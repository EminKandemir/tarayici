"""Synthetic test scene, step 1 (system Python): textures + scene description.

Writes into the given folder:
  sayfa.png, serit1.png, serit2.png, kutu.png, kup.png, masa.png, sahne.json

Scene frame = the frame the pipeline must reproduce: origin at the centre of
the A4 sheet, X to the right of the page, Y up the page, Z up, millimetres.

Usage:  py -3.13 doku_uret.py <cikti_klasoru>
"""
from __future__ import annotations

import json
import math
import os
import sys

import cv2
import numpy as np

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
import isaretler  # noqa: E402

KUTU_BOYUT_MM = (80.0, 50.0, 30.0)
KUTU_MERKEZ_MM = (5.0, -10.0)          # footprint centre on the sheet
KUP_BOYUT_MM = (20.0, 20.0, 15.0)      # small cube on top, towards +X +Y
KUP_MERKEZ_MM = (KUTU_MERKEZ_MM[0] + 25.0, KUTU_MERKEZ_MM[1] + 10.0)
SERIT_BOYUT_MM = (30.0, 280.0)
SERIT_ARALIK_MM = 240.0
SERITLER = (  # name, ids (top, bottom), centre x, y (mm), rotation about Z (deg)
    ("serit-1", (8, 9), -150.0, 0.0, 3.0),
    ("serit-2", (10, 11), 150.0, 10.0, -5.0),
)


def gurultu_dokusu(w: int, h: int, tohum: int, ton=(1.0, 1.0, 1.0)) -> np.ndarray:
    """Multi-scale colour noise plus random dots: plenty of features at every
    viewing distance."""
    rng = np.random.default_rng(tohum)
    img = np.zeros((h, w, 3), np.float32)
    for sigma, agirlik in ((1.2, 0.30), (4.0, 0.30), (12.0, 0.22), (40.0, 0.18)):
        n = rng.random((h, w, 3)).astype(np.float32)
        n = cv2.GaussianBlur(n, (0, 0), sigma)
        n = (n - n.min()) / (n.max() - n.min())
        img += agirlik * n
    img = (img - img.min()) / (img.max() - img.min())
    img = (img * np.asarray(ton, np.float32) * 255).clip(0, 255).astype(np.uint8)
    for _ in range(w * h // 9000):
        x, y = int(rng.integers(0, w)), int(rng.integers(0, h))
        renk = tuple(int(c) for c in rng.integers(0, 256, 3))
        cv2.circle(img, (x, y), int(rng.integers(3, 14)), renk, -1, cv2.LINE_AA)
    return img


def serit_ciz(ust_id: int, alt_id: int, px_per_mm: int, tohum: int) -> np.ndarray:
    w = int(SERIT_BOYUT_MM[0] * px_per_mm)
    h = int(SERIT_BOYUT_MM[1] * px_per_mm)
    img = np.full((h, w), 255, np.uint8)
    rng = np.random.default_rng(tohum)
    for _ in range(120):
        x, y = rng.uniform(2, SERIT_BOYUT_MM[0] - 2), rng.uniform(40, SERIT_BOYUT_MM[1] - 40)
        cv2.circle(img, (int(x * px_per_mm), int(y * px_per_mm)),
                   max(1, int(rng.uniform(0.3, 1.2) * px_per_mm)),
                   int(rng.integers(0, 170)), -1, cv2.LINE_AA)
    kare = int(isaretler.SAYFA_ETIKET_BOYU_MM * px_per_mm)
    orta = SERIT_BOYUT_MM[1] / 2
    isaretler.etiketi_yerlestir(img, ust_id, w / 2, (orta - SERIT_ARALIK_MM / 2) * px_per_mm, kare)
    isaretler.etiketi_yerlestir(img, alt_id, w / 2, (orta + SERIT_ARALIK_MM / 2) * px_per_mm, kare)
    return img


def kameralar(tohum: int = 7) -> list:
    """Three rings of 20 cameras looking at the object (positions in mm)."""
    rng = np.random.default_rng(tohum)
    hedef = np.array([KUTU_MERKEZ_MM[0], KUTU_MERKEZ_MM[1], 12.0])
    liste = []
    for halka, (yukselis, mesafe) in enumerate(((24.0, 440.0), (44.0, 430.0), (64.0, 420.0))):
        for k in range(20):
            az = math.radians(k * 18.0 + halka * 6.0 + rng.uniform(-2, 2))
            el = math.radians(yukselis + rng.uniform(-2, 2))
            d = mesafe * rng.uniform(0.96, 1.04)
            konum = hedef + d * np.array([math.cos(el) * math.cos(az),
                                          math.cos(el) * math.sin(az), math.sin(el)])
            bak = hedef + rng.uniform(-8, 8, 3)
            liste.append({"ad": f"IMG_{len(liste) + 1:04d}.jpg",
                          "konum_mm": konum.tolist(), "hedef_mm": bak.tolist()})
    return liste


def main() -> None:
    cikti = os.path.abspath(sys.argv[1])
    os.makedirs(cikti, exist_ok=True)
    cv2.imwrite(os.path.join(cikti, "sayfa.png"), isaretler.sayfa_ciz(px_per_mm=8))
    for i, (_, (a, b), *_rest) in enumerate(SERITLER):
        cv2.imwrite(os.path.join(cikti, f"serit{i + 1}.png"), serit_ciz(a, b, 8, 20 + i))
    cv2.imwrite(os.path.join(cikti, "kutu.png"), gurultu_dokusu(3000, 2000, 3))
    cv2.imwrite(os.path.join(cikti, "kup.png"), gurultu_dokusu(1500, 1000, 4, (1.0, 0.8, 0.7)))
    cv2.imwrite(os.path.join(cikti, "masa.png"), gurultu_dokusu(4096, 4096, 5, (0.75, 0.6, 0.45)))

    # What the phone would send: y up, origin at the page's bottom-left corner.
    sayfa = [{"id": i, "x": x, "y": isaretler.A4_YUKSEKLIK_MM - y}
             for i, (x, y) in sorted(isaretler.SAYFA_MERKEZLERI_MM.items())]
    isaretler_json = {
        "family": "tag36h11", "tag_size_mm": isaretler.SAYFA_ETIKET_BOYU_MM,
        "groups": [
            {"name": "sayfa", "tags": sayfa},
            {"name": "serit-1", "tags": [{"id": 8, "x": 60.0, "y": 267.0}, {"id": 9, "x": 60.0, "y": 27.0}]},
            {"name": "serit-2", "tags": [{"id": 10, "x": 150.0, "y": 267.0}, {"id": 11, "x": 150.0, "y": 27.0}]},
        ],
    }
    sahne = {
        "genislik_px": 2000, "yukseklik_px": 1500, "odak_mm": 26.0, "sensor_mm": 36.0,
        "kutu": {"boyut_mm": KUTU_BOYUT_MM, "merkez_mm": KUTU_MERKEZ_MM},
        "kup": {"boyut_mm": KUP_BOYUT_MM, "merkez_mm": KUP_MERKEZ_MM, "taban_z_mm": KUTU_BOYUT_MM[2]},
        "seritler": [{"ad": ad, "merkez_mm": [x, y], "aci_derece": aci, "boyut_mm": SERIT_BOYUT_MM,
                      "doku": f"serit{i + 1}.png"} for i, (ad, _, x, y, aci) in enumerate(SERITLER)],
        "kameralar": kameralar(),
        "markers": isaretler_json,
    }
    with open(os.path.join(cikti, "sahne.json"), "w", encoding="utf-8") as f:
        json.dump(sahne, f, indent=1)
    print("yazildi:", cikti, "kamera:", len(sahne["kameralar"]))


if __name__ == "__main__":
    main()
