"""Shared helpers for the tests."""
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

SAYFA_PX = {0: (25, 35), 1: (105, 35), 2: (185, 35), 3: (25, 148.5), 4: (185, 148.5),
            5: (25, 262), 6: (105, 262), 7: (185, 262)}   # page coordinates, y down


def ornek_isaretler() -> dict:
    """The `markers` object exactly as the phone sends it (y up)."""
    return {
        "family": "tag36h11", "tag_size_mm": 24.0,
        "groups": [
            {"name": "sayfa", "tags": [{"id": i, "x": float(x), "y": 297.0 - y} for i, (x, y) in SAYFA_PX.items()]},
            {"name": "serit-1", "tags": [{"id": 8, "x": 60.0, "y": 267.0}, {"id": 9, "x": 60.0, "y": 27.0}]},
            {"name": "serit-2", "tags": [{"id": 10, "x": 150.0, "y": 267.0}, {"id": 11, "x": 150.0, "y": 27.0}]},
        ],
    }


def sayfa_cercevesi_noktalari() -> dict:
    """Tag centres in the output frame: origin at the sheet centre, X right,
    Y up the page, Z up (mm)."""
    return {i: np.array([x - 105.0, 148.5 - y, 0.0]) for i, (x, y) in SAYFA_PX.items()}


def rastgele_donme(rng) -> np.ndarray:
    """A random proper rotation (determinant +1)."""
    q, _ = np.linalg.qr(rng.normal(size=(3, 3)))
    if np.linalg.det(q) < 0:
        q[:, 0] = -q[:, 0]
    return q


def bakan_kamera(konum, hedef, f=1400.0, w=2000, h=1500):
    """K, R, t of a camera at `konum` looking at `hedef` (Z-up world)."""
    konum, hedef = np.asarray(konum, float), np.asarray(hedef, float)
    ileri = hedef - konum
    ileri /= np.linalg.norm(ileri)
    sag = np.cross(ileri, [0.0, 0.0, 1.0])
    sag /= np.linalg.norm(sag)
    asagi = np.cross(ileri, sag)
    R = np.stack([sag, asagi, ileri])       # camera axes: x right, y down, z forward
    t = -R @ konum
    K = np.array([[f, 0, w / 2], [0, f, h / 2], [0, 0, 1.0]])
    return K, R, t


def kuaterniyon(R) -> np.ndarray:
    """Rotation matrix -> (qw, qx, qy, qz), the order COLMAP writes."""
    K = np.array([[R[0, 0] - R[1, 1] - R[2, 2], 0, 0, 0],
                  [R[0, 1] + R[1, 0], R[1, 1] - R[0, 0] - R[2, 2], 0, 0],
                  [R[0, 2] + R[2, 0], R[1, 2] + R[2, 1], R[2, 2] - R[0, 0] - R[1, 1], 0],
                  [R[2, 1] - R[1, 2], R[0, 2] - R[2, 0], R[1, 0] - R[0, 1], R[0, 0] + R[1, 1] + R[2, 2]]]) / 3.0
    w, v = np.linalg.eigh(K)
    q = v[[3, 0, 1, 2], int(np.argmax(w))]
    return q if q[0] >= 0 else -q


def kucuk_model_yaz(klasor: str, kamera_modeli: str = "PINHOLE", kamera_sayisi: int = 5,
                    nokta_sayisi: int = 40, bozuk=None, tohum: int = 3) -> dict:
    """A small COLMAP text model with its photos: cameras on a ring looking
    at the origin, random points in a 120-unit cube around it.

    kamera_modeli  "PINHOLE": one camera per photo; "SIMPLE_RADIAL": one
                   shared camera (no distortion), as the mapper writes it
    bozuk          (image number, point id): that keypoint is written as nan
    Returns {"model", "foto": folders, "adlar", "K", "R", "t": per photo,
    "noktalar": N x 3, "w", "h"}.  Point ids are 1..N, image ids 1..M."""
    import cv2
    rng = np.random.default_rng(tohum)
    w, h, f = 400, 300, 350.0
    model, foto = os.path.join(klasor, "model"), os.path.join(klasor, "foto")
    os.makedirs(model)
    os.makedirs(foto)
    noktalar = rng.uniform(-60, 60, size=(nokta_sayisi, 3))
    adlar, Kler, Rler, tler, goruntu_satirlari = [], [], [], [], []
    izler = {j: [] for j in range(nokta_sayisi)}
    for i in range(kamera_sayisi):
        aci = 2 * np.pi * i / kamera_sayisi
        K, R, t = bakan_kamera([520 * np.cos(aci), 520 * np.sin(aci), 300 + 20 * i], [0, 0, 0], f=f, w=w, h=h)
        ad = f"IMG_{i + 1:04d}.jpg"
        cv2.imwrite(os.path.join(foto, ad), rng.integers(0, 255, size=(h, w, 3), dtype=np.uint8))
        x = (noktalar @ R.T + t) @ K.T
        uv = x[:, :2] / x[:, 2:3]
        parcalar = []
        for j in range(nokta_sayisi):
            izler[j].append((i + 1, j))
            if bozuk == (i + 1, j + 1):
                parcalar.append(f"nan nan {j + 1}")
            else:
                parcalar.append(f"{uv[j, 0]!r} {uv[j, 1]!r} {j + 1}")
        kamera_id = i + 1 if kamera_modeli == "PINHOLE" else 1
        q = kuaterniyon(R)
        goruntu_satirlari.append(f"{i + 1} {q[0]!r} {q[1]!r} {q[2]!r} {q[3]!r} {t[0]!r} {t[1]!r} {t[2]!r} {kamera_id} {ad}"
                                 .replace("np.float64(", "").replace(")", ""))
        goruntu_satirlari.append(" ".join(parcalar).replace("np.float64(", "").replace(")", ""))
        adlar.append(ad)
        Kler.append(K)
        Rler.append(R)
        tler.append(t)
    with open(os.path.join(model, "cameras.txt"), "w", encoding="utf-8") as dosya:
        dosya.write("# Camera list\n")
        if kamera_modeli == "PINHOLE":
            for i in range(kamera_sayisi):
                dosya.write(f"{i + 1} PINHOLE {w} {h} {f} {f} {w / 2} {h / 2}\n")
        else:
            dosya.write(f"1 SIMPLE_RADIAL {w} {h} {f} {w / 2} {h / 2} 0.0\n")
    with open(os.path.join(model, "images.txt"), "w", encoding="utf-8") as dosya:
        dosya.write("# Image list\n" + "\n".join(goruntu_satirlari) + "\n")
    with open(os.path.join(model, "points3D.txt"), "w", encoding="utf-8") as dosya:
        dosya.write("# 3D point list\n")
        for j in range(nokta_sayisi):
            iz = " ".join(f"{a} {b}" for a, b in izler[j])
            dosya.write(f"{j + 1} {float(noktalar[j, 0])!r} {float(noktalar[j, 1])!r} {float(noktalar[j, 2])!r} 200 200 200 0.5 {iz}\n")
    return {"model": model, "foto": foto, "adlar": adlar, "K": Kler, "R": Rler, "t": tler,
            "noktalar": noktalar, "w": w, "h": h}


def goruntu_noktalari(model_klasoru: str) -> dict:
    """{image name: (image id, [(x, y, point id)])} from images.txt."""
    with open(os.path.join(model_klasoru, "images.txt"), encoding="utf-8") as dosya:
        satirlar = [s.rstrip("\n") for s in dosya if not s.startswith("#")]
    sonuc = {}
    for i in range(0, len(satirlar) - 1, 2):
        p, q = satirlar[i].split(), satirlar[i + 1].split()
        sonuc[p[9]] = (int(p[0]), [(float(q[k]), float(q[k + 1]), int(q[k + 2])) for k in range(0, len(q), 3)])
    return sonuc
