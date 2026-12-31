import os
import struct
import tempfile
import unittest

import numpy as np

import ortak
import mesh_io
import mesh_islem
import model_hazirla
import olcek

KUP_V = np.array([[0, 0, 0], [1, 0, 0], [1, 1, 0], [0, 1, 0], [0, 0, 1], [1, 0, 1], [1, 1, 1], [0, 1, 1]], float)
KUP_F = np.array([[0, 2, 1], [0, 3, 2], [4, 5, 6], [4, 6, 7], [0, 1, 5], [0, 5, 4],
                  [1, 2, 6], [1, 6, 5], [2, 3, 7], [2, 7, 6], [3, 0, 4], [3, 4, 7]])   # outward normals


def kure(n_enlem=60, n_boylam=120, yaricap=50.0):
    v = [[0, 0, yaricap]]
    for i in range(1, n_enlem):
        t = np.pi * i / n_enlem
        for j in range(n_boylam):
            p = 2 * np.pi * j / n_boylam
            v.append([yaricap * np.sin(t) * np.cos(p), yaricap * np.sin(t) * np.sin(p), yaricap * np.cos(t)])
    v.append([0, 0, -yaricap])
    f = []
    for j in range(n_boylam):
        f.append([0, 1 + j, 1 + (j + 1) % n_boylam])
    for i in range(n_enlem - 2):
        a, b = 1 + i * n_boylam, 1 + (i + 1) * n_boylam
        for j in range(n_boylam):
            k = (j + 1) % n_boylam
            f += [[a + j, b + j, b + k], [a + j, b + k, a + k]]
    son, a = len(v) - 1, 1 + (n_enlem - 2) * n_boylam
    for j in range(n_boylam):
        f.append([son, a + (j + 1) % n_boylam, a + j])
    return np.array(v, float), np.array(f)


def disa_bakiyor(v, f, merkez):
    n = mesh_io.ucgen_normalleri(v, f)
    return bool(np.all(np.sum(n * (v[f].mean(axis=1) - merkez), axis=1) > 0))


class DosyaTesti(unittest.TestCase):
    def setUp(self):
        self.gecici = tempfile.TemporaryDirectory()
        self.addCleanup(self.gecici.cleanup)
        self.klasor = self.gecici.name

    def test_ply_yaz_oku(self):
        yol = os.path.join(self.klasor, "a.ply")
        renk = (np.arange(24).reshape(8, 3) * 10).astype(np.uint8)
        mesh_io.ply_yaz(yol, KUP_V, KUP_F, renk, "birim: mm")
        m = mesh_io.ply_oku(yol)
        np.testing.assert_allclose(m.v, KUP_V)
        np.testing.assert_array_equal(m.f, KUP_F)
        np.testing.assert_array_equal(m.renk, renk)

    def test_ply_ascii_ve_dortgen(self):
        yol = os.path.join(self.klasor, "b.ply")
        with open(yol, "w") as f:
            f.write("ply\nformat ascii 1.0\ncomment deneme\nelement vertex 4\nproperty float x\n"
                    "property float y\nproperty float z\nproperty uchar red\nproperty uchar green\n"
                    "property uchar blue\nelement face 1\nproperty list uchar int vertex_indices\nend_header\n"
                    "0 0 0 255 0 0\n1 0 0 0 255 0\n1 1 0 0 0 255\n0 1 0 9 9 9\n4 0 1 2 3\n")
        m = mesh_io.ply_oku(yol)
        self.assertEqual(m.v.shape, (4, 3))
        np.testing.assert_array_equal(m.f, [[0, 1, 2], [0, 2, 3]])       # quad -> two triangles
        np.testing.assert_array_equal(m.renk[1], [0, 255, 0])

    def test_ply_poisson_bicimi(self):
        # What COLMAP's poisson_mesher writes: an extra float per vertex and
        # `list int int` faces.
        yol = os.path.join(self.klasor, "c.ply")
        baslik = ("ply\nformat binary_little_endian 1.0\nelement vertex 3\nproperty float x\nproperty float y\n"
                  "property float z\nproperty float value\nproperty uchar red\nproperty uchar green\n"
                  "property uchar blue\nelement face 1\nproperty list int int vertex_indices\nend_header\n")
        with open(yol, "wb") as f:
            f.write(baslik.encode())
            for i, p in enumerate([(0, 0, 0), (2, 0, 0), (0, 3, 0)]):
                f.write(struct.pack("<ffffBBB", *p, 7.5, i, i, i))
            f.write(struct.pack("<iiii", 3, 0, 1, 2))
        m = mesh_io.ply_oku(yol)
        np.testing.assert_allclose(m.v, [(0, 0, 0), (2, 0, 0), (0, 3, 0)])
        np.testing.assert_array_equal(m.f, [[0, 1, 2]])

    def test_ply_bozuk(self):
        yol = os.path.join(self.klasor, "d.ply")
        with open(yol, "wb") as f:
            f.write(b"bu bir ply degil\n")
        with self.assertRaises(mesh_io.MeshHatasi):
            mesh_io.ply_oku(yol)

    def test_stl(self):
        yol = os.path.join(self.klasor, "a.stl")
        mesh_io.stl_yaz(yol, KUP_V * 10, KUP_F)
        with open(yol, "rb") as f:
            veri = f.read()
        self.assertEqual(len(veri), 84 + 50 * 12)                        # binary STL size rule
        self.assertFalse(veri[:5] == b"solid")
        self.assertEqual(struct.unpack("<I", veri[80:84])[0], 12)
        ilk = struct.unpack("<12fH", veri[84:134])
        np.testing.assert_allclose(ilk[:3], [0, 0, -1], atol=1e-6)       # bottom face looks down
        np.testing.assert_allclose(ilk[3:12], (KUP_V * 10)[KUP_F[0]].reshape(-1))

    def test_obj_yalniz_v_ve_f(self):
        yol = os.path.join(self.klasor, "a.obj")
        mesh_io.obj_yaz(yol, KUP_V, KUP_F, None, 6)
        with open(yol) as f:
            satirlar = f.read().splitlines()
        self.assertEqual(len(satirlar), 8 + 12)
        self.assertTrue(all(s.startswith(("v ", "f ")) for s in satirlar))
        self.assertEqual(satirlar[0], "v 0.000000 0.000000 0.000000")
        self.assertEqual(satirlar[8], "f 1 3 2")                         # 1-based indices
        mesh_io.obj_yaz(yol, KUP_V, KUP_F, "birim: mm")
        with open(yol) as f:
            self.assertEqual(f.readline().strip(), "# birim: mm")


class IslemTesti(unittest.TestCase):
    def test_kucultme_siniri(self):
        v, f = kure()
        self.assertGreater(len(f), 14000)
        for sinir in (5000, 1000, 200):
            v2, f2 = mesh_islem.kucult(v, f, sinir)
            self.assertLessEqual(len(f2), sinir)
            self.assertGreater(len(f2), sinir * 0.4)                     # not needlessly coarse
            self.assertLess(f2.max(), len(v2))
            np.testing.assert_allclose(v2.max(axis=0) - v2.min(axis=0), [100, 100, 100], rtol=0.15)
        v3, f3 = mesh_islem.kucult(v, f, len(f))
        self.assertIs(f3, f)                                             # already small enough

    def test_duzlem_kesimi(self):
        v, f, _ = mesh_islem.duzlemle_kes(KUP_V, KUP_F, None, 0.25)
        self.assertAlmostEqual(v[:, 2].min(), 0.25)
        self.assertEqual(len(f), 14)                                     # top 2 + 4 sides x 3
        self.assertTrue(disa_bakiyor(v, f, np.array([0.5, 0.5, 0.625])))  # winding kept
        self.assertEqual(mesh_islem.sinir_kenari_sayisi(f), 8)           # one clean open loop
        alan = 0.5 * np.linalg.norm(np.cross(v[f[:, 1]] - v[f[:, 0]], v[f[:, 2]] - v[f[:, 0]]), axis=1).sum()
        self.assertAlmostEqual(alan, 1.0 + 4 * 0.75)

    def test_kucuk_parcalar(self):
        v, f = kure(20, 40)
        v2 = np.concatenate([v, KUP_V + 500.0])
        f2 = np.concatenate([f, KUP_F + len(v)])
        v3, f3, _, kalan, atilan = mesh_islem.kucuk_parcalari_at(v2, f2, None, 0.02)
        self.assertEqual((kalan, atilan), (1, 1))
        self.assertEqual(len(f3), len(f))
        self.assertLess(v3.max(), 60)
        etiket = mesh_islem.parca_etiketleri(len(v2), f2)
        self.assertEqual(len(np.unique(etiket)), 2)

    def test_onizleme_donusumu(self):
        p = mesh_islem.onizleme_noktalari(np.array([[1000.0, 2000.0, 3000.0]]))
        np.testing.assert_allclose(p, [[1.0, 3.0, -2.0]])                # (x, z, -y) / 1000
        eksenler = mesh_islem.onizleme_noktalari(np.eye(3) * 1000.0)
        self.assertAlmostEqual(np.linalg.det(eksenler), 1.0)             # a rotation, not a mirror

    def test_sayfadaki_nesne_kirpilir(self):
        # Scene in mm: a big ground plate at z = 0 (two triangles) and a box
        # 40 x 30 x 20 standing on it, expressed in a rotated, scaled frame.
        rng = np.random.default_rng(6)
        plaka_v = np.array([[-400, -400, 0], [400, -400, 0], [400, 400, 0], [-400, 400, 0]], float)
        plaka_f = np.array([[0, 1, 2], [0, 2, 3]])
        kutu_v = KUP_V * [40, 30, 20] + [-10, 5, 0]
        v = np.concatenate([plaka_v, kutu_v])
        f = np.concatenate([plaka_f, KUP_F[2:] + 4])                    # box without its bottom
        s, R, t = 75.0, ortak.rastgele_donme(rng), np.array([4.0, 5.0, 6.0])
        etiketler = {i: (R @ p + t) / s for i, p in ortak.sayfa_cercevesi_noktalari().items()}
        sonuc = olcek.olcek_coz(ortak.ornek_isaretler(), etiketler)
        mv, mf, _, bilgi = model_hazirla.hazirla(mesh_io.Mesh(v=(v @ R.T + t) / s, f=f), sonuc)
        self.assertTrue(bilgi["kirpildi"])
        np.testing.assert_allclose(mv.min(axis=0), [-10, 5, 0], atol=1e-6)     # stands on the sheet plane
        np.testing.assert_allclose(mv.max(axis=0), [30, 35, 20], atol=1e-6)    # true size, no plate left
        self.assertTrue(disa_bakiyor(mv, mf, np.array([10.0, 20.0, 10.0])))    # not turned inside out

    def test_kirpma_kapaliyken_cevre_kalir(self):
        # The same kind of scene with cropping switched off (a scan made in
        # place): the plate stays, the frame is still the sheet's.
        rng = np.random.default_rng(7)
        plaka_v = np.array([[-400, -400, 0], [400, -400, 0], [400, 400, 0], [-400, 400, 0]], float)
        v = np.concatenate([plaka_v, KUP_V * [40, 30, 20] + [-10, 5, 0]])
        f = np.concatenate([np.array([[0, 1, 2], [0, 2, 3]]), KUP_F[2:] + 4])
        s, R, t = 75.0, ortak.rastgele_donme(rng), np.array([4.0, 5.0, 6.0])
        etiketler = {i: (R @ p + t) / s for i, p in ortak.sayfa_cercevesi_noktalari().items()}
        sonuc = olcek.olcek_coz(ortak.ornek_isaretler(), etiketler)
        mv, mf, _, bilgi = model_hazirla.hazirla(mesh_io.Mesh(v=(v @ R.T + t) / s, f=f), sonuc, kirp=False)
        self.assertFalse(bilgi["kirpildi"])
        self.assertEqual(len(mf), len(f))
        np.testing.assert_allclose(mv.min(axis=0), [-400, -400, 0], atol=1e-6)
        np.testing.assert_allclose(mv.max(axis=0), [400, 400, 20], atol=1e-6)

    def test_olceksiz_model_degismez(self):
        mv, mf, _, bilgi = model_hazirla.hazirla(mesh_io.Mesh(v=KUP_V.copy(), f=KUP_F), olcek.OlcekSonucu())
        self.assertFalse(bilgi["kirpildi"])
        np.testing.assert_allclose(mv, KUP_V)


if __name__ == "__main__":
    unittest.main()
