"""From COLMAP's raw mesh to the final model: scale, sheet frame, crop.

Cropping is for an object standing on the sheet.  The job can switch it off
(`crop: false`) for scans made in place, where the sheet lies beside the
part: then nothing is cut away.

Crop numbers (used only when the A4 sheet "sayfa" fixed the frame):
  * outline: the box of the sheet's tag centres widened by 45 mm on every
    side.  For the A4 sheet that is 20 mm beyond the paper's long edges and
    10 mm beyond its short edges (|x| <= 125 mm, |y| <= 158.5 mm);
  * bottom: everything below 1.5 mm above the sheet plane is cut away (the
    sheet, the table and the rounded seam where the surface reconstruction
    blends the object into the table).  The cut edge is then moved straight
    down to z = 0, so the model stands on the sheet plane and its height is
    the height above the sheet; the bottom itself stays open;
  * top: nothing above 600 mm is kept;
  * pieces with fewer than 2 % of the triangles of the largest piece are
    dropped.
"""
from __future__ import annotations

import numpy as np

import mesh_islem
from mesh_io import Mesh
from olcek import OlcekSonucu

KIRP_KENAR_PAYI_MM = 45.0
KIRP_TABAN_MM = 1.5
KIRP_TAVAN_MM = 600.0
KUCUK_PARCA_ORANI = 0.02


def hazirla(mesh: Mesh, olcek: OlcekSonucu, kirp: bool = True):
    """Returns (v, f, renk, bilgi).  `v` is in millimetres (sheet frame when
    the sheet was seen, COLMAP's frame scaled when only strips were seen) or
    in COLMAP units when unscaled.  Triangle winding is preserved: only a
    rotation, a positive scale and a shift are applied."""
    v = olcek.uygula(mesh.v) if olcek.olcekli else np.asarray(mesh.v, dtype=np.float64)
    f, renk = mesh.f, mesh.renk
    bilgi = {"ham_ucgen": int(len(f)), "kirpildi": False, "atilan_parca": 0, "uyarilar": []}
    if kirp and olcek.sayfa_cercevesi and olcek.sayfa_siniri_mm is not None:
        x0, x1, y0, y1 = olcek.sayfa_siniri_mm
        p = KIRP_KENAR_PAYI_MM
        v2, f2, renk2 = mesh_islem.kutu_ile_kirp(v, f, renk, (x0 - p, x1 + p), (y0 - p, y1 + p), KIRP_TAVAN_MM)
        v2, f2, renk2 = mesh_islem.duzlemle_kes(v2, f2, renk2, KIRP_TABAN_MM)
        if len(f2):
            v, f, renk = v2, f2, renk2
            bilgi["kirpildi"] = True
        else:
            bilgi["uyarilar"].append("Sayfanın üstünde nesne bulunamadı; model kırpılmadan bırakıldı.")
    if len(f):
        v, f, renk, _, atilan = mesh_islem.kucuk_parcalari_at(v, f, renk, KUCUK_PARCA_ORANI)
        bilgi["atilan_parca"] = atilan
    if bilgi["kirpildi"]:
        v = v.copy()
        v[v[:, 2] == KIRP_TABAN_MM, 2] = 0.0   # cut edge straight down to the sheet
    return v, f, renk, bilgi
