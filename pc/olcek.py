"""Scale and frame from the marker measurements.

Input: the `markers` object sent by the phone (millimetres, x right, y up,
every group rigid on its own) and the tag centres triangulated in COLMAP's
arbitrary frame.  Output: X_mm = olcek * R @ X_colmap + t.

Handedness (why the result cannot come out mirrored)
----------------------------------------------------
COLMAP reconstructs the scene in a right-handed frame that is a rotated,
scaled, shifted copy of the real world, never a mirror image of it (points
must lie in front of the cameras that see them, which a mirrored solution
does not satisfy for a real camera model).  The only way to introduce a
mirror here would be to apply a transform whose linear part has a negative
determinant.  `benzerlik_uydur` therefore always returns a proper rotation
(det R = +1): the SVD solution is corrected with Umeyama's sign matrix.
That matters precisely in our case, because the tag centres are coplanar:
for coplanar points a reflection through the sheet plane fits the data
exactly as well as the rotation does, so an uncorrected SVD could return
either.

With det R = +1 the fit maps the measured sheet onto the known layout, and
the layout is given as seen when you look at the printed side (x right, y up
the page), so Z = X x Y points out of the printed face, towards the viewer,
which is up from the table.  As a guard against a layout that was sent with
the wrong handedness (for example y down), the camera positions are checked:
they must be on the +Z side.  If they are not, the frame is turned half a
turn about X (still a rotation, still not a mirror) and a warning is issued.
"""
from __future__ import annotations

import itertools
from dataclasses import dataclass, field

import numpy as np

SAYFA_GRUBU = "sayfa"
EN_AZ_SAYFA_ETIKETI = 3


def benzerlik_uydur(kaynak, hedef):
    """Least-squares similarity  hedef ~ s * R @ kaynak + t  with det R = +1
    (Umeyama 1991).  Returns (s, R, t, rms).  Raises ValueError when the
    points do not fix the transform (fewer than 3, or collinear)."""
    A = np.asarray(kaynak, dtype=np.float64)
    B = np.asarray(hedef, dtype=np.float64)
    if A.shape != B.shape or A.ndim != 2 or A.shape[1] != 3 or len(A) < 3:
        raise ValueError("en az 3 nokta gerekli")
    ma, mb = A.mean(axis=0), B.mean(axis=0)
    Ac, Bc = A - ma, B - mb
    kov = Bc.T @ Ac / len(A)
    U, D, Vt = np.linalg.svd(kov)
    if D[1] <= 1e-9 * D[0]:
        raise ValueError("noktalar tek doğru üzerinde")
    S = np.eye(3)
    if np.linalg.det(U) * np.linalg.det(Vt) < 0:
        S[2, 2] = -1.0  # keep a rotation; never a reflection
    R = U @ S @ Vt
    s = float(np.trace(np.diag(D) @ S) / np.mean(np.sum(Ac * Ac, axis=1)))
    t = mb - s * R @ ma
    kalan = (s * (R @ A.T).T + t) - B
    rms = float(np.sqrt(np.mean(np.sum(kalan * kalan, axis=1))))
    return s, R, t, rms


def seritlerden_olcek(olculen, bilinen) -> float:
    """Scale s minimising sum (bilinen - s * olculen)^2 (line through 0)."""
    m = np.asarray(olculen, dtype=np.float64)
    k = np.asarray(bilinen, dtype=np.float64)
    payda = float(np.sum(m * m))
    if len(m) == 0 or payda <= 0:
        raise ValueError("ölçü yok")
    return float(np.sum(m * k) / payda)


@dataclass
class OlcekSonucu:
    olcekli: bool = False
    kaynak: str = "yok"                    # "sayfa" | "serit" | "yok"
    olcek: float = 1.0                     # mm per COLMAP unit
    R: np.ndarray = field(default_factory=lambda: np.eye(3))
    t: np.ndarray = field(default_factory=lambda: np.zeros(3))
    sayfa_cercevesi: bool = False          # True: output is in the sheet frame
    sayfa_siniri_mm: tuple | None = None   # tag-centre box (xmin, xmax, ymin, ymax)
    uyum_rms_mm: float | None = None
    kontrol_hatalari_mm: list = field(default_factory=list)
    gorulen: list = field(default_factory=list)
    uyarilar: list = field(default_factory=list)

    def uygula(self, noktalar: np.ndarray) -> np.ndarray:
        """Transform N x 3 points from COLMAP's frame into the output frame."""
        return self.olcek * (np.asarray(noktalar, dtype=np.float64) @ self.R.T) + self.t

    @property
    def kontrol_en_buyuk_mm(self):
        return float(np.max(np.abs(self.kontrol_hatalari_mm))) if self.kontrol_hatalari_mm else None

    @property
    def kontrol_rms_mm(self):
        if not self.kontrol_hatalari_mm:
            return None
        return float(np.sqrt(np.mean(np.square(self.kontrol_hatalari_mm))))


def _serit_olculeri(isaretler: dict, merkezler: dict):
    """Known and measured distances inside every rigid group other than the
    sheet (normally a strip with two tags).  Returns (measured, known_mm)."""
    olculen, bilinen = [], []
    for grup in isaretler.get("groups", []):
        if grup.get("name") == SAYFA_GRUBU:
            continue
        gorulen = [e for e in grup.get("tags", []) if e["id"] in merkezler]
        for a, b in itertools.combinations(gorulen, 2):
            bilinen.append(float(np.hypot(a["x"] - b["x"], a["y"] - b["y"])))
            olculen.append(float(np.linalg.norm(merkezler[a["id"]] - merkezler[b["id"]])))
    return olculen, bilinen


def olcek_coz(isaretler: dict | None, merkezler: dict, kamera_merkezleri=None,
              kenar_boylari: dict | None = None) -> OlcekSonucu:
    """Decide scale and frame.

    isaretler         the phone's `markers` object or None
    merkezler         {tag id: centre (3,)} in COLMAP units
    kamera_merkezleri N x 3 camera positions in COLMAP units (handedness guard)
    kenar_boylari     {tag id: mean side length} in COLMAP units (sanity check)
    """
    sonuc = OlcekSonucu(gorulen=sorted(int(i) for i in merkezler))
    if not isaretler:
        sonuc.uyarilar.append("İşaret bilgisi gönderilmedi; model ölçeksiz.")
        return sonuc
    merkezler = {int(i): np.asarray(m, dtype=np.float64) for i, m in merkezler.items()}
    serit_olculen, serit_bilinen = _serit_olculeri(isaretler, merkezler)

    sayfa = next((g for g in isaretler.get("groups", []) if g.get("name") == SAYFA_GRUBU), None)
    if sayfa is not None:
        tum = np.array([[e["x"], e["y"], 0.0] for e in sayfa["tags"]])
        orta = tum.mean(axis=0)  # the layout is symmetric: this is the sheet centre
        gorulen = [e for e in sayfa["tags"] if e["id"] in merkezler]
        if len(gorulen) >= EN_AZ_SAYFA_ETIKETI:
            bilinen = np.array([[e["x"], e["y"], 0.0] for e in gorulen]) - orta
            olculen = np.array([merkezler[e["id"]] for e in gorulen])
            try:
                s, R, t, rms = benzerlik_uydur(olculen, bilinen)
            except ValueError:
                sonuc.uyarilar.append("Sayfadaki görülen işaretler tek sıra hâlinde; "
                                      "sayfa çerçevesi kurulamadı.")
            else:
                if kamera_merkezleri is not None and len(kamera_merkezleri):
                    z = s * (np.asarray(kamera_merkezleri) @ R.T)[:, 2] + t[2]
                    if np.median(z) < 0:
                        cevir = np.diag([1.0, -1.0, -1.0])  # half turn about X
                        R, t = cevir @ R, cevir @ t
                        bilinen = bilinen @ cevir.T
                        sonuc.uyarilar.append("İşaret düzeni aynalı gönderilmiş görünüyor; model "
                                              "aynalanmadı, yalnızca eksenler yukarı bakacak "
                                              "şekilde çevrildi.")
                sonuc.olcekli, sonuc.kaynak, sonuc.sayfa_cercevesi = True, "sayfa", True
                sonuc.olcek, sonuc.R, sonuc.t, sonuc.uyum_rms_mm = s, R, t, rms
                tum_c = tum - orta
                sonuc.sayfa_siniri_mm = (float(tum_c[:, 0].min()), float(tum_c[:, 0].max()),
                                         float(tum_c[:, 1].min()), float(tum_c[:, 1].max()))
                # Check 1: leave one tag out, predict it from the others.
                if len(gorulen) >= 4:
                    for i in range(len(gorulen)):
                        sec = [k for k in range(len(gorulen)) if k != i]
                        try:
                            s2, R2, t2, _ = benzerlik_uydur(olculen[sec], bilinen[sec])
                        except ValueError:
                            continue
                        tahmin = s2 * R2 @ olculen[i] + t2
                        sonuc.kontrol_hatalari_mm.append(float(np.linalg.norm(tahmin - bilinen[i])))
                else:
                    sonuc.uyarilar.append("Sayfada yalnızca 3 işaret görüldü; işaretlerle "
                                          "çapraz doğrulama yapılamadı.")
                # Check 2: every strip seen, measured minus known.
                for m, k in zip(serit_olculen, serit_bilinen):
                    sonuc.kontrol_hatalari_mm.append(float(s * m - k))
        elif gorulen:
            sonuc.uyarilar.append(f"Sayfada yalnızca {len(gorulen)} işaret görüldü "
                                  f"(en az {EN_AZ_SAYFA_ETIKETI} gerekli).")

    if not sonuc.olcekli and serit_olculen:
        s = seritlerden_olcek(serit_olculen, serit_bilinen)
        sonuc.olcekli, sonuc.kaynak, sonuc.olcek = True, "serit", s
        if len(serit_olculen) >= 2:
            kalan = s * np.asarray(serit_olculen) - np.asarray(serit_bilinen)
            sonuc.uyum_rms_mm = float(np.sqrt(np.mean(kalan * kalan)))
            for i in range(len(serit_olculen)):  # leave one strip out
                m = [v for k, v in enumerate(serit_olculen) if k != i]
                b = [v for k, v in enumerate(serit_bilinen) if k != i]
                sonuc.kontrol_hatalari_mm.append(
                    float(seritlerden_olcek(m, b) * serit_olculen[i] - serit_bilinen[i]))
        else:
            sonuc.uyarilar.append("Ölçek tek şeritten alındı; bağımsız doğrulama yok.")
        sonuc.uyarilar.append("Sayfa görülmediği için model sayfa eksenlerine oturtulmadı "
                              "ve masa kırpılmadı.")

    if not sonuc.olcekli:
        sonuc.uyarilar.append("Yeterli işaret görülmedi; model ölçeksiz (ölçüler mm değildir).")
        return sonuc

    # Sanity check with the printed tag size (short baseline, and white
    # paper bleeds into the black square by about half a pixel per side,
    # which alone makes the square read 1-2 % small, so only a coarse 5 %
    # test): a large disagreement means the layout numbers and the print do
    # not belong together.
    boy = float(isaretler.get("tag_size_mm") or 0)
    if kenar_boylari and boy > 0:
        oranlar = [sonuc.olcek * float(v) / boy for i, v in kenar_boylari.items() if int(i) in merkezler]
        if oranlar and abs(float(np.median(oranlar)) - 1.0) > 0.05:
            sonuc.uyarilar.append(
                "İşaret karelerinin ölçülen boyu beklenenden %{:.1f} farklı; "
                "yazıcı ölçeği veya işaret düzeni yanlış olabilir.".format(
                    abs(float(np.median(oranlar)) - 1.0) * 100))
    return sonuc
