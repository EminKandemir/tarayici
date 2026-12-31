"""Triangulation of one 3D point from several calibrated views (numpy only).

Conventions are COLMAP's: a camera is K (3x3), R (3x3) and t (3,) with
x_cam = R @ X_world + t, and pixel coordinates in which the centre of the
top-left pixel is (0.5, 0.5).
"""
from __future__ import annotations

import itertools

import numpy as np


def kuaterniyondan_donme(qw: float, qx: float, qy: float, qz: float) -> np.ndarray:
    """Rotation matrix of a unit quaternion (w, x, y, z)."""
    n = np.sqrt(qw * qw + qx * qx + qy * qy + qz * qz)
    w, x, y, z = qw / n, qx / n, qy / n, qz / n
    return np.array([
        [1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
        [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
        [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)],
    ])


def izdusum_matrisi(K: np.ndarray, R: np.ndarray, t: np.ndarray) -> np.ndarray:
    return K @ np.hstack([R, np.asarray(t, dtype=np.float64).reshape(3, 1)])


def kamera_merkezi(P: np.ndarray) -> np.ndarray:
    return -np.linalg.solve(P[:, :3], P[:, 3])


def izdusur(P: np.ndarray, X: np.ndarray) -> np.ndarray:
    """Pixel position of X in the camera P; NaN when X is behind the camera."""
    p = P[:, :3] @ X + P[:, 3]
    if p[2] <= 0:
        return np.array([np.nan, np.nan])
    return p[:2] / p[2]


def _dogrusal(Pler, noktalar) -> np.ndarray:
    satirlar = []
    for P, (u, v) in zip(Pler, noktalar):
        for satir in (u * P[2] - P[0], v * P[2] - P[1]):
            satirlar.append(satir / np.linalg.norm(satir[:3]))
    _, _, vt = np.linalg.svd(np.asarray(satirlar))
    X = vt[-1]
    return X[:3] / X[3]


def ucgenle(Pler, noktalar, yineleme: int = 10) -> np.ndarray:
    """Least-squares point for the given views: linear start, then
    Gauss-Newton on the reprojection error (pixels)."""
    X = _dogrusal(Pler, noktalar)
    for _ in range(yineleme):
        JtJ = np.zeros((3, 3))
        Jtr = np.zeros(3)
        for P, x in zip(Pler, noktalar):
            p = P[:, :3] @ X + P[:, 3]
            if abs(p[2]) < 1e-12:
                continue
            r = p[:2] / p[2] - x
            J = (P[:2, :3] * p[2] - np.outer(p[:2], P[2, :3])) / (p[2] * p[2])
            JtJ += J.T @ J
            Jtr += J.T @ r
        try:
            adim = np.linalg.solve(JtJ + 1e-12 * np.eye(3) * np.trace(JtJ), Jtr)
        except np.linalg.LinAlgError:
            break
        X = X - adim
        if np.linalg.norm(adim) < 1e-12 * max(1.0, np.linalg.norm(X)):
            break
    return X


def hatalar_px(Pler, noktalar, X) -> np.ndarray:
    """Reprojection error per view (pixels); inf when behind the camera."""
    out = np.empty(len(Pler))
    for i, (P, x) in enumerate(zip(Pler, noktalar)):
        d = izdusur(P, X) - x
        out[i] = np.hypot(d[0], d[1]) if np.all(np.isfinite(d)) else np.inf
    return out


def en_buyuk_aci_derece(Pler, X) -> float:
    """Largest angle between any two viewing rays that meet at X."""
    yonler = []
    for P in Pler:
        d = X - kamera_merkezi(P)
        yonler.append(d / np.linalg.norm(d))
    yonler = np.asarray(yonler)
    kos = np.clip(yonler @ yonler.T, -1.0, 1.0)
    return float(np.degrees(np.arccos(kos.min())))


def saglam_ucgenle(Pler, noktalar, esik_px: float, en_az_gorus: int = 3,
                   en_az_aci_derece: float = 3.0, deneme: int = 60, tohum: int = 0):
    """Outlier-tolerant triangulation.

    Two-view hypotheses (a fixed-seed sample of view pairs) are scored by how
    many views reproject within `esik_px`; the best consensus set is refined
    with all its views and re-scored once.  Returns (X, kept_indices,
    rms_px) or None when fewer than `en_az_gorus` views agree or the rays
    are too parallel.
    """
    n = len(Pler)
    if n < max(2, en_az_gorus):
        return None
    ciftler = list(itertools.combinations(range(n), 2))
    if len(ciftler) > deneme:
        rng = np.random.default_rng(tohum)
        ciftler = [ciftler[i] for i in rng.choice(len(ciftler), deneme, replace=False)]
    en_iyi = None
    for i, j in ciftler:
        X = ucgenle([Pler[i], Pler[j]], [noktalar[i], noktalar[j]], yineleme=3)
        if not np.all(np.isfinite(X)):
            continue
        h = hatalar_px(Pler, noktalar, X)
        ic = np.flatnonzero(h <= esik_px)
        if en_iyi is None or len(ic) > len(en_iyi):
            en_iyi = ic
    if en_iyi is None or len(en_iyi) < en_az_gorus:
        return None
    for _ in range(2):
        X = ucgenle([Pler[i] for i in en_iyi], [noktalar[i] for i in en_iyi])
        h = hatalar_px(Pler, noktalar, X)
        en_iyi = np.flatnonzero(h <= esik_px)
        if len(en_iyi) < en_az_gorus:
            return None
    secili = [Pler[i] for i in en_iyi]
    X = ucgenle(secili, [noktalar[i] for i in en_iyi])
    if en_buyuk_aci_derece(secili, X) < en_az_aci_derece:
        return None
    h = hatalar_px(secili, [noktalar[i] for i in en_iyi], X)
    return X, [int(i) for i in en_iyi], float(np.sqrt(np.mean(h * h)))
