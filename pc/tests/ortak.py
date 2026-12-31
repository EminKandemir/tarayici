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
