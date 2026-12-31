"""Synthetic test, step 4: measure the box in the output mesh and compare
with the scene's true numbers.

  py -3.13 olc.py <model.ply|model.stl> <sahne.json>

The mesh must be in the sheet frame (mm).  Each box face is located as the
area-weighted mean position of the triangles that lie inside that face's
inner region (5 mm away from its edges, within 3 mm of the true plane) and
face the expected way (within about 25 degrees).
"""
from __future__ import annotations

import json
import os
import struct
import sys

import numpy as np

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
import mesh_io  # noqa: E402


def stl_oku(yol):
    with open(yol, "rb") as f:
        f.read(80)
        n = struct.unpack("<I", f.read(4))[0]
        k = np.frombuffer(f.read(), dtype=[("n", "<f4", (3,)), ("v", "<f4", (3, 3)), ("a", "<u2")], count=n)
    v = k["v"].reshape(-1, 3).astype(np.float64)
    return v, np.arange(len(v)).reshape(-1, 3)


def yuz_konumu(merkez, normal, alan, eksen, yon, deger, sinirlar, pay=3.0):
    sec = (yon * normal[:, eksen] > 0.9) & (np.abs(merkez[:, eksen] - deger) < pay)
    for e, (a, b) in sinirlar.items():
        sec &= (merkez[:, e] > a) & (merkez[:, e] < b)
    if not sec.any():
        return None, 0, None
    w = alan[sec]
    ort = float(np.sum(merkez[sec, eksen] * w) / w.sum())
    sapma = float(np.sqrt(np.sum(w * (merkez[sec, eksen] - ort) ** 2) / w.sum()))
    return ort, int(sec.sum()), sapma


def olc(model_yolu: str, sahne_yolu: str) -> dict:
    with open(sahne_yolu, encoding="utf-8") as f:
        sahne = json.load(f)
    if model_yolu.lower().endswith(".stl"):
        v, f = stl_oku(model_yolu)
    else:
        m = mesh_io.ply_oku(model_yolu)
        v, f = m.v, m.f
    a, b, c = v[f[:, 0]], v[f[:, 1]], v[f[:, 2]]
    n = np.cross(b - a, c - a)
    alan = 0.5 * np.linalg.norm(n, axis=1)
    normal = n / np.maximum(2 * alan[:, None], 1e-30)
    merkez = (a + b + c) / 3

    (bx, by, bz), (cx, cy) = sahne["kutu"]["boyut_mm"], sahne["kutu"]["merkez_mm"]
    (kx, ky, kz), (kcx, kcy) = sahne["kup"]["boyut_mm"], sahne["kup"]["merkez_mm"]
    x0, x1, y0, y1 = cx - bx / 2, cx + bx / 2, cy - by / 2, cy + by / 2
    ic = 5.0
    yan_z = (ic, bz - ic)
    yuzler = {
        "x-": yuz_konumu(merkez, normal, alan, 0, -1, x0, {1: (y0 + ic, y1 - ic), 2: yan_z}),
        "x+": yuz_konumu(merkez, normal, alan, 0, +1, x1, {1: (y0 + ic, y1 - ic), 2: yan_z}),
        "y-": yuz_konumu(merkez, normal, alan, 1, -1, y0, {0: (x0 + ic, x1 - ic), 2: yan_z}),
        "y+": yuz_konumu(merkez, normal, alan, 1, +1, y1, {0: (x0 + ic, x1 - ic), 2: yan_z}),
        # box top, away from the small cube
        "z+": yuz_konumu(merkez, normal, alan, 2, +1, bz, {0: (x0 + ic, kcx - kx / 2 - ic), 1: (y0 + ic, y1 - ic)}),
        # top of the small cube: it sits towards +X +Y of the box centre
        "kup": yuz_konumu(merkez, normal, alan, 2, +1, bz + kz,
                          {0: (kcx - kx / 2 + 3, kcx + kx / 2 - 3), 1: (kcy - ky / 2 + 3, kcy + ky / 2 - 3)}),
    }
    # Where the cube would be if the model were mirrored left-right or
    # front-back about the box centre: nothing may be up there.
    def yukarida(mx, my):
        return int(((np.abs(merkez[:, 0] - mx) < kx / 2 - 3) & (np.abs(merkez[:, 1] - my) < ky / 2 - 3) &
                    (merkez[:, 2] > bz + kz / 2)).sum())
    ayna = {"x_aynali": yukarida(2 * cx - kcx, kcy), "y_aynali": yukarida(kcx, 2 * cy - kcy),
            "dogru_yer": yukarida(kcx, kcy)}
    sonuc = {"ucgen": int(len(f)), "yuzler": {k: {"konum_mm": p, "ucgen": s, "duzlemsellik_rms_mm": d}
                                               for k, (p, s, d) in yuzler.items()}, "ayna_sayimi": ayna}
    try:
        gen = yuzler["x+"][0] - yuzler["x-"][0]
        der = yuzler["y+"][0] - yuzler["y-"][0]
        yuk = yuzler["z+"][0]
        sonuc["kutu_olculen_mm"] = [gen, der, yuk]
        sonuc["kutu_gercek_mm"] = [bx, by, bz]
        sonuc["kutu_hata_mm"] = [gen - bx, der - by, yuk - bz]
        sonuc["kutu_merkez_hata_mm"] = [(yuzler["x+"][0] + yuzler["x-"][0]) / 2 - cx,
                                        (yuzler["y+"][0] + yuzler["y-"][0]) / 2 - cy]
        sonuc["kup_ust_hata_mm"] = yuzler["kup"][0] - (bz + kz)
    except TypeError:
        sonuc["kutu_olculen_mm"] = None
    # Not mirrored = outward-facing box faces were found at their true places
    # (the selections above require the outward normal), the cube is on its
    # true side and the mirrored places are empty.
    sonuc["aynali_degil"] = bool(all(p is not None for p, _, _ in yuzler.values())
                                 and ayna["dogru_yer"] > 0 and ayna["x_aynali"] == 0 and ayna["y_aynali"] == 0)
    return sonuc


if __name__ == "__main__":
    print(json.dumps(olc(sys.argv[1], sys.argv[2]), indent=1))
