"""Triangle mesh operations: cropping, small-piece removal, decimation and
the preview transform (numpy only)."""
from __future__ import annotations

import numpy as np


def kullanilmayanlari_at(v, f, renk=None):
    """Drop vertices no triangle uses; returns (v, f, renk) re-indexed."""
    kullanilan = np.zeros(len(v), dtype=bool)
    kullanilan[f.reshape(-1)] = True
    yeni = np.cumsum(kullanilan) - 1
    return v[kullanilan], yeni[f], (renk[kullanilan] if renk is not None else None)


def duzlemle_kes(v, f, renk, z_min: float):
    """Keep the part of the mesh with z >= z_min.  Triangles crossing the
    plane are cut exactly on it (new vertices are shared between neighbours,
    so the cut edge is clean and stays connected)."""
    d = v[:, 2] - z_min
    icte = d >= 0
    ic = icte[f]
    k = ic.sum(axis=1)
    tam = f[k == 3]
    yeni_ucgenler = [tam]
    kenarlar = []          # (lo, hi) vertex pairs that need a cut point
    bekleyen = []          # (kind, corner arrays ...) resolved after dedup

    def kesim(a, b):
        lo, hi = np.minimum(a, b), np.maximum(a, b)
        kenarlar.append(np.stack([lo, hi], axis=1))
        return len(kenarlar) - 1

    # One corner inside: rotate so that corner comes first -> (A, AB, AC).
    bir = f[k == 1]
    if len(bir):
        kay = np.argmax(ic[k == 1], axis=1)
        s = np.arange(len(bir))
        A, B, C = bir[s, kay], bir[s, (kay + 1) % 3], bir[s, (kay + 2) % 3]
        bekleyen.append(("bir", A, kesim(A, B), kesim(A, C)))
    # One corner outside: rotate so it comes first (C, A, B) ->
    # (CA, A, B) and (CA, B, BC).
    iki = f[k == 2]
    if len(iki):
        kay = np.argmin(ic[k == 2], axis=1)
        s = np.arange(len(iki))
        C, A, B = iki[s, kay], iki[s, (kay + 1) % 3], iki[s, (kay + 2) % 3]
        bekleyen.append(("iki", A, B, kesim(C, A), kesim(B, C)))

    if kenarlar:
        hepsi = np.concatenate(kenarlar)
        anahtar = hepsi[:, 0].astype(np.int64) * len(v) + hepsi[:, 1]
        tek, ters = np.unique(anahtar, return_inverse=True)
        lo, hi = tek // len(v), tek % len(v)
        t = (d[lo] / (d[lo] - d[hi]))[:, None]
        yeni_v = v[lo] + t * (v[hi] - v[lo])
        yeni_v[:, 2] = z_min
        sinirlar = np.cumsum([0] + [len(e) for e in kenarlar])
        idx = [len(v) + ters[sinirlar[i]:sinirlar[i + 1]] for i in range(len(kenarlar))]
        for kayit in bekleyen:
            if kayit[0] == "bir":
                _, A, ab, ac = kayit
                yeni_ucgenler.append(np.stack([A, idx[ab], idx[ac]], axis=1))
            else:
                _, A, B, ca, bc = kayit
                yeni_ucgenler.append(np.stack([idx[ca], A, B], axis=1))
                yeni_ucgenler.append(np.stack([idx[ca], B, idx[bc]], axis=1))
        if renk is not None:
            yeni_renk = (renk[lo] + t * (renk[hi].astype(np.float64) - renk[lo])).round().astype(np.uint8)
            renk = np.concatenate([renk, yeni_renk])
        v = np.concatenate([v, yeni_v])
    return kullanilmayanlari_at(v, np.concatenate(yeni_ucgenler).astype(np.int64), renk)


def kutu_ile_kirp(v, f, renk, x_araligi, y_araligi, z_ust):
    """Keep triangles whose three corners are inside the box (whole
    triangles; this cut is far from the object, so no exact clipping)."""
    icte = ((v[:, 0] >= x_araligi[0]) & (v[:, 0] <= x_araligi[1]) &
            (v[:, 1] >= y_araligi[0]) & (v[:, 1] <= y_araligi[1]) & (v[:, 2] <= z_ust))
    return kullanilmayanlari_at(v, f[icte[f].all(axis=1)], renk)


def parca_etiketleri(kose_sayisi: int, f: np.ndarray) -> np.ndarray:
    """Connected-component label per vertex (the smallest vertex index of the
    piece).  Label propagation with pointer jumping; no scipy needed."""
    etiket = np.arange(kose_sayisi, dtype=np.int64)
    if len(f) == 0:
        return etiket
    while True:
        m = etiket[f].min(axis=1)
        yeni = etiket.copy()
        for k in range(3):
            np.minimum.at(yeni, f[:, k], m)
        while True:
            atla = yeni[yeni]
            if np.array_equal(atla, yeni):
                break
            yeni = atla
        if np.array_equal(yeni, etiket):
            return etiket
        etiket = yeni


def kucuk_parcalari_at(v, f, renk, oran: float = 0.02):
    """Drop every connected piece with fewer triangles than `oran` times the
    largest piece.  Returns (v, f, renk, kept_pieces, dropped_pieces)."""
    if len(f) == 0:
        return v, f, renk, 0, 0
    yuz_etiketi = parca_etiketleri(len(v), f)[f[:, 0]]
    adlar, ters, sayilar = np.unique(yuz_etiketi, return_inverse=True, return_counts=True)
    tut = sayilar >= oran * sayilar.max()
    v2, f2, renk2 = kullanilmayanlari_at(v, f[tut[ters]], renk)
    return v2, f2, renk2, int(tut.sum()), int((~tut).sum())


def _kumele(v, f, hucre: float):
    """Vertex clustering on a cubic grid: every cell becomes one vertex (the
    mean of its members); collapsed and duplicate triangles are removed."""
    alt = v.min(axis=0)
    q = np.floor((v - alt) / hucre).astype(np.int64)
    carpan = int(q.max()) + 2
    anahtar = (q[:, 0] * carpan + q[:, 1]) * carpan + q[:, 2]
    _, ters, sayi = np.unique(anahtar, return_inverse=True, return_counts=True)
    f2 = ters[f]
    f2 = f2[(f2[:, 0] != f2[:, 1]) & (f2[:, 1] != f2[:, 2]) & (f2[:, 0] != f2[:, 2])]
    if len(f2):
        sirali = np.sort(f2, axis=1)
        duz = np.lexsort((sirali[:, 2], sirali[:, 1], sirali[:, 0]))
        s = sirali[duz]
        ilk = np.ones(len(s), dtype=bool)
        ilk[1:] = np.any(s[1:] != s[:-1], axis=1)
        f2 = f2[np.sort(duz[ilk])]
    v2 = np.stack([np.bincount(ters, weights=v[:, k], minlength=len(sayi)) / sayi for k in range(3)], axis=1)
    return v2, f2


def kucult(v, f, en_cok_ucgen: int):
    """Decimate to at most `en_cok_ucgen` triangles by vertex clustering.
    The bound is guaranteed: the cell grows until the count fits."""
    if len(f) <= en_cok_ucgen:
        return v, f
    alan = 0.5 * np.linalg.norm(np.cross(v[f[:, 1]] - v[f[:, 0]], v[f[:, 2]] - v[f[:, 0]]), axis=1).sum()
    en_buyuk = float((v.max(axis=0) - v.min(axis=0)).max())
    hucre = max(np.sqrt(2.0 * alan / max(en_cok_ucgen, 1)), en_buyuk * 1e-6)
    v2, f2 = _kumele(v, f, hucre)
    while len(f2) > en_cok_ucgen:           # grow until it fits
        hucre *= 1.15
        v2, f2 = _kumele(v, f, hucre)
    for _ in range(6):                       # then shrink back as far as allowed
        v3, f3 = _kumele(v, f, hucre / 1.07)
        if len(f3) > en_cok_ucgen:
            break
        hucre, v2, f2 = hucre / 1.07, v3, f3
    v2, f2, _ = kullanilmayanlari_at(v2, f2)
    return v2, f2


def onizleme_noktalari(v_mm: np.ndarray) -> np.ndarray:
    """Z-up millimetres -> Y-up metres for the phone: (x, y, z) becomes
    (x, z, -y) / 1000.  This is a rotation (determinant +1), not a mirror."""
    return np.stack([v_mm[:, 0], v_mm[:, 2], -v_mm[:, 1]], axis=1) / 1000.0


def sinir_kenari_sayisi(f: np.ndarray) -> int:
    """Number of open (boundary) edges: edges used by exactly one triangle."""
    if len(f) == 0:
        return 0
    k = np.concatenate([f[:, [0, 1]], f[:, [1, 2]], f[:, [2, 0]]])
    k.sort(axis=1)
    anahtar = k[:, 0].astype(np.int64) * (int(f.max()) + 1) + k[:, 1]
    _, sayi = np.unique(anahtar, return_counts=True)
    return int((sayi == 1).sum())
