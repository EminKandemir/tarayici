"""Triangle mesh files: PLY reading, STL / OBJ / PLY writing (numpy only)."""
from __future__ import annotations

import struct
from dataclasses import dataclass

import numpy as np

_PLY_TIPLERI = {
    "char": "i1", "int8": "i1", "uchar": "u1", "uint8": "u1",
    "short": "i2", "int16": "i2", "ushort": "u2", "uint16": "u2",
    "int": "i4", "int32": "i4", "uint": "u4", "uint32": "u4",
    "float": "f4", "float32": "f4", "double": "f8", "float64": "f8",
}
_EN_BUYUK_BASLIK = 1 << 16


@dataclass
class Mesh:
    v: np.ndarray                 # N x 3 float64
    f: np.ndarray                 # M x 3 int64 (indices into v)
    renk: np.ndarray | None = None  # N x 3 uint8 or None


class MeshHatasi(Exception):
    pass


def _baslik_oku(dosya):
    """Parse the PLY header.  Returns (format, [(element, count, properties)])
    where a property is (name, type) or (name, (count_type, item_type))."""
    if dosya.readline().strip() != b"ply":
        raise MeshHatasi("PLY dosyası değil")
    bicim, ogeler, okunan = None, [], 4
    while True:
        satir = dosya.readline()
        okunan += len(satir)
        if not satir or okunan > _EN_BUYUK_BASLIK:
            raise MeshHatasi("PLY başlığı bozuk")
        p = satir.decode("ascii", "replace").split()
        if not p or p[0] in ("comment", "obj_info"):
            continue
        if p[0] == "format":
            bicim = p[1]
        elif p[0] == "element":
            ogeler.append((p[1], int(p[2]), []))
        elif p[0] == "property":
            if not ogeler:
                raise MeshHatasi("PLY başlığı bozuk")
            if p[1] == "list":
                ogeler[-1][2].append((p[4], (_PLY_TIPLERI[p[2]], _PLY_TIPLERI[p[3]])))
            else:
                ogeler[-1][2].append((p[2], _PLY_TIPLERI[p[1]]))
        elif p[0] == "end_header":
            break
    if bicim not in ("ascii", "binary_little_endian", "binary_big_endian"):
        raise MeshHatasi("PLY biçimi desteklenmiyor")
    return bicim, ogeler


def _yelpaze(listeler) -> np.ndarray:
    """Polygons (index lists) -> triangles, fan from the first corner."""
    uc = []
    for l in listeler:
        for k in range(1, len(l) - 1):
            uc.append((l[0], l[k], l[k + 1]))
    return np.asarray(uc, dtype=np.int64).reshape(-1, 3)


def _ikili_oge(dosya, sayi, ozellikler, sira):
    """Read one binary element.  Returns a structured array, or for an
    element with a list property a tuple (None, list_of_index_lists)."""
    liste_var = any(isinstance(t, tuple) for _, t in ozellikler)
    if not liste_var:
        dt = np.dtype([(ad, sira + t) for ad, t in ozellikler])
        veri = dosya.read(dt.itemsize * sayi)
        if len(veri) != dt.itemsize * sayi:
            raise MeshHatasi("PLY verisi eksik")
        return np.frombuffer(veri, dtype=dt, count=sayi)
    # Fast path: every list has three entries (the normal case for meshes).
    alanlar = []
    for ad, t in ozellikler:
        if isinstance(t, tuple):
            alanlar += [(ad + "_n", sira + t[0]), (ad, sira + t[1], (3,))]
        else:
            alanlar.append((ad, sira + t))
    dt = np.dtype(alanlar)
    konum = dosya.tell()
    veri = dosya.read(dt.itemsize * sayi)
    if len(veri) == dt.itemsize * sayi:
        dizi = np.frombuffer(veri, dtype=dt, count=sayi)
        if all(np.all(dizi[ad + "_n"] == 3) for ad, t in ozellikler if isinstance(t, tuple)):
            return dizi
    # Slow path: lists of varying length.
    dosya.seek(konum)
    listeler = []
    for _ in range(sayi):
        ilk = None
        for ad, t in ozellikler:
            if isinstance(t, tuple):
                n = int(np.frombuffer(dosya.read(np.dtype(t[0]).itemsize), dtype=sira + t[0])[0])
                l = np.frombuffer(dosya.read(np.dtype(t[1]).itemsize * n), dtype=sira + t[1], count=n)
                if ilk is None:
                    ilk = [int(x) for x in l]
            else:
                dosya.read(np.dtype(t).itemsize)
        listeler.append(ilk or [])
    return None, listeler


def ply_oku(yol: str) -> Mesh:
    """Read a PLY triangle mesh (ASCII or binary).  Polygons are split into
    triangles; a file without faces gives a mesh with zero triangles."""
    with open(yol, "rb") as dosya:
        bicim, ogeler = _baslik_oku(dosya)
        v = renk = None
        f = np.zeros((0, 3), dtype=np.int64)
        for ad, sayi, ozellikler in ogeler:
            adlar = [a for a, _ in ozellikler]
            if bicim == "ascii":
                satirlar = [dosya.readline().split() for _ in range(sayi)]
                if ad == "vertex":
                    dizi = np.array(satirlar, dtype=np.float64).reshape(sayi, len(adlar))
                    v = np.stack([dizi[:, adlar.index(k)] for k in "xyz"], axis=1)
                    if all(k in adlar for k in ("red", "green", "blue")):
                        renk = np.stack([dizi[:, adlar.index(k)] for k in ("red", "green", "blue")],
                                        axis=1).astype(np.uint8)
                elif ad == "face":
                    f = _yelpaze([[int(x) for x in s[1:1 + int(s[0])]] for s in satirlar])
                continue
            sira = "<" if bicim == "binary_little_endian" else ">"
            dizi = _ikili_oge(dosya, sayi, ozellikler, sira)
            if ad == "vertex":
                v = np.stack([dizi[k] for k in "xyz"], axis=1).astype(np.float64)
                if all(k in adlar for k in ("red", "green", "blue")):
                    renk = np.stack([dizi[k] for k in ("red", "green", "blue")], axis=1).astype(np.uint8)
            elif ad == "face":
                if isinstance(dizi, tuple):
                    f = _yelpaze(dizi[1])
                else:
                    liste_adi = next(a for a, t in ozellikler if isinstance(t, tuple))
                    f = dizi[liste_adi].astype(np.int64)
    if v is None:
        raise MeshHatasi("PLY içinde köşe yok")
    if len(f) and (f.min() < 0 or f.max() >= len(v)):
        raise MeshHatasi("PLY yüz indeksleri geçersiz")
    return Mesh(v=v, f=f, renk=renk)


def ucgen_normalleri(v: np.ndarray, f: np.ndarray) -> np.ndarray:
    """Unit normal per triangle (zero for degenerate triangles)."""
    n = np.cross(v[f[:, 1]] - v[f[:, 0]], v[f[:, 2]] - v[f[:, 0]])
    boy = np.linalg.norm(n, axis=1, keepdims=True)
    return np.divide(n, boy, out=np.zeros_like(n), where=boy > 0)


def stl_yaz(yol: str, v: np.ndarray, f: np.ndarray, baslik: str = "Tarayici PC") -> None:
    """Binary STL (little endian, float32)."""
    kayit = np.zeros(len(f), dtype=[("n", "<f4", (3,)), ("v", "<f4", (3, 3)), ("a", "<u2")])
    kayit["n"] = ucgen_normalleri(v, f)
    kayit["v"] = v[f]
    with open(yol, "wb") as dosya:
        dosya.write(baslik.encode("ascii", "replace")[:80].ljust(80, b" "))
        dosya.write(struct.pack("<I", len(f)))
        dosya.write(kayit.tobytes())


def obj_yaz(yol: str, v: np.ndarray, f: np.ndarray, aciklama: str | None = None,
            ondalik: int = 4) -> None:
    """OBJ with only `v` and `f` lines (plus `#` comment lines when
    `aciklama` is given)."""
    with open(yol, "w", encoding="ascii", newline="\n") as dosya:
        if aciklama:
            for satir in aciklama.splitlines():
                dosya.write("# " + satir.encode("ascii", "replace").decode("ascii") + "\n")
        bicim = "v " + " ".join(["%." + str(ondalik) + "f"] * 3)
        parca = 200_000
        for i in range(0, len(v), parca):
            np.savetxt(dosya, v[i:i + parca], fmt=bicim)
        for i in range(0, len(f), parca):
            np.savetxt(dosya, f[i:i + parca] + 1, fmt="f %d %d %d")


def ply_yaz(yol: str, v: np.ndarray, f: np.ndarray, renk: np.ndarray | None = None,
            aciklama: str | None = None) -> None:
    """Binary little-endian PLY with float32 vertices (and colours if given)."""
    alanlar = [("x", "<f4"), ("y", "<f4"), ("z", "<f4")]
    if renk is not None:
        alanlar += [("red", "u1"), ("green", "u1"), ("blue", "u1")]
    kose = np.zeros(len(v), dtype=alanlar)
    kose["x"], kose["y"], kose["z"] = v[:, 0], v[:, 1], v[:, 2]
    if renk is not None:
        kose["red"], kose["green"], kose["blue"] = renk[:, 0], renk[:, 1], renk[:, 2]
    yuz = np.zeros(len(f), dtype=[("n", "u1"), ("i", "<i4", (3,))])
    yuz["n"], yuz["i"] = 3, f
    baslik = ["ply", "format binary_little_endian 1.0"]
    if aciklama:
        baslik += ["comment " + s.encode("ascii", "replace").decode("ascii") for s in aciklama.splitlines()]
    baslik += [f"element vertex {len(v)}", "property float x", "property float y", "property float z"]
    if renk is not None:
        baslik += ["property uchar red", "property uchar green", "property uchar blue"]
    baslik += [f"element face {len(f)}", "property list uchar int vertex_indices", "end_header"]
    with open(yol, "wb") as dosya:
        dosya.write(("\n".join(baslik) + "\n").encode("ascii"))
        dosya.write(kose.tobytes())
        dosya.write(yuz.tobytes())
