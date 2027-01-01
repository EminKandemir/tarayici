"""Fine alignment: tag blur, lens models, the model handed to bundle_adjuster."""
import os
import shutil
import tempfile
import unittest

import numpy as np

import ortak
import colmap_model
import ince_hizalama

KARE = np.array([[200.0, 200.0], [400.0, 200.0], [400.0, 400.0], [200.0, 400.0]])   # a black square, COLMAP pixels
# four "tags" of 20 units in the plane z = 0, corners in order
ETIKETLER = {i: np.array([[cx - 10, cy - 10, 0], [cx + 10, cy - 10, 0], [cx + 10, cy + 10, 0], [cx - 10, cy + 10, 0.0]])
             for i, (cx, cy) in enumerate([(-40, -40), (40, -40), (40, 40), (-40, 40)])}


def resim(sigma: float) -> np.ndarray:
    import cv2
    r = np.full((600, 600), 230, np.float32)
    r[200:400, 200:400] = 20
    return cv2.GaussianBlur(r, (0, 0), sigma)


def gozlemler(s: dict, kaydir=None) -> dict:
    """Tag corners as each photo of the small model sees them (no blur)."""
    sonuc = {}
    for ad, K, R, t in zip(s["adlar"], s["K"], s["R"], s["t"]):
        sonuc[ad] = {}
        for i, koseler in ETIKETLER.items():
            x = (koseler @ R.T + t) @ K.T
            uv = x[:, :2] / x[:, 2:3]
            if kaydir and ad == kaydir[0]:
                uv = uv + kaydir[1]
            sonuc[ad][i] = (uv, 1.0)
    return sonuc


class Bulaniklik(unittest.TestCase):
    def test_net_ve_bulanik_kenar(self):
        net = ince_hizalama.kenar_genisligi(resim(0.5), KARE)
        bulanik = ince_hizalama.kenar_genisligi(resim(3.0), KARE)
        self.assertLess(net, 2.5)
        # 10-90 % width of a step blurred with a Gaussian: 2.56 sigma
        self.assertAlmostEqual(bulanik, 2.56 * 3.0, delta=1.0)

    def test_kucuk_ya_da_soluk_etiket_olculmez(self):
        self.assertIsNone(ince_hizalama.kenar_genisligi(resim(0.5), 300 + (KARE - 300) * 0.15))
        self.assertIsNone(ince_hizalama.kenar_genisligi(np.full((600, 600), 128, np.float32), KARE))

    def test_bulanik_fotograflar(self):
        k = np.zeros((4, 2))
        goz = {"a.jpg": {0: (k, 2.0), 1: (k, 9.0), 2: (k, 3.0)},      # median 3: fine
               "b.jpg": {0: (k, 8.0), 1: (k, 7.0)},                   # median 7.5: blurred
               "c.jpg": {0: (k, None)}}                               # not measurable: not judged
        self.assertEqual(ince_hizalama.bulanik_fotograflar(goz), ["b.jpg"])


class MercekModeli(unittest.TestCase):
    def test_duzelt_bozulmayi_geri_alir(self):
        fx, fy, cx, cy, k1, k2, p1, p2 = 3000.0, 2990.0, 2010.0, 1490.0, 0.08, -0.03, 0.002, -0.0015
        kam = colmap_model.Kamera("OPENCV", 4032, 3024, (fx, fy, cx, cy, k1, k2, p1, p2))
        rng = np.random.default_rng(0)
        ideal = rng.uniform([100, 100], [3900, 2900], size=(200, 2))
        x, y = (ideal[:, 0] - cx) / fx, (ideal[:, 1] - cy) / fy
        r2 = x * x + y * y
        rad = 1 + k1 * r2 + k2 * r2 * r2
        xd = x * rad + 2 * p1 * x * y + p2 * (r2 + 2 * x * x)
        yd = y * rad + p1 * (r2 + 2 * y * y) + 2 * p2 * x * y
        bozuk = np.stack([xd * fx + cx, yd * fy + cy], axis=1)
        geri, K = ince_hizalama.duzelt(kam, bozuk)
        np.testing.assert_allclose(geri, ideal, atol=1e-6)
        np.testing.assert_allclose(K, [[fx, 0, cx], [0, fy, cy], [0, 0, 1]])

    def test_ortak_mercekten_opencv(self):
        kam = colmap_model.Kamera("SIMPLE_RADIAL", 400, 300, (350.0, 200.0, 150.0, 0.01))
        self.assertEqual(ince_hizalama._opencv_parametreleri(kam), (350.0, 350.0, 200.0, 150.0, 0.01, 0.0, 0.0, 0.0))


class GirdiModeli(unittest.TestCase):
    def setUp(self):
        self.klasor = tempfile.mkdtemp(prefix="ince_")
        self.addCleanup(shutil.rmtree, self.klasor, True)
        self.s = ortak.kucuk_model_yaz(self.klasor, kamera_modeli="SIMPLE_RADIAL")

    def test_kose_hatasi(self):
        kam, gor = colmap_model.kameralari_oku(self.s["model"]), colmap_model.goruntuleri_oku(self.s["model"])
        self.assertLess(ince_hizalama.kose_hatasi_px(kam, gor, gozlemler(self.s)), 1e-6)
        kaymis = ince_hizalama.kose_hatasi_px(kam, gor, gozlemler(self.s, kaydir=("IMG_0002.jpg", np.array([3.0, 0.0]))))
        self.assertGreater(kaymis, 0.3)
        # blurred observations are not used: too few sharp ones left -> no number
        bulanik = {ad: {i: (k, 5.0) for i, (k, _) in e.items()} for ad, e in gozlemler(self.s).items()}
        self.assertIsNone(ince_hizalama.kose_hatasi_px(kam, gor, bulanik))

    def test_girdi_modeli(self):
        hedef = os.path.join(self.klasor, "giris")
        bilgi = ince_hizalama.girdi_modeli_yaz(self.s["model"], hedef, gozlemler(self.s), agirlik=3, en_az_gozlem=10)
        self.assertEqual(bilgi, {"bag_kosesi": 16, "kendi_kamerasi": 5, "fotograf": 5})
        kam, gor = colmap_model.kameralari_oku(hedef), colmap_model.goruntuleri_oku(hedef)
        self.assertEqual(sorted(kam), [1, 2, 3, 4, 5])
        self.assertTrue(all(k.model == "OPENCV" and len(k.parametreler) == 8 for k in kam.values()))
        self.assertEqual(sorted(g.kamera_id for g in gor), [1, 2, 3, 4, 5])
        noktalar = ortak.goruntu_noktalari(hedef)
        self.assertTrue(all(len(v[1]) == 40 + 16 * 3 for v in noktalar.values()))
        with open(os.path.join(hedef, "points3D.txt"), encoding="utf-8") as f:
            satirlar = [s.split() for s in f if s.strip()]
        self.assertEqual(len(satirlar), 40 + 16 * 3)
        bag = np.array([[float(v) for v in p[1:4]] for p in satirlar[40:]])
        gercek = np.concatenate([ETIKETLER[i] for i in range(4)])
        np.testing.assert_allclose(bag[::3], gercek, atol=1e-6)        # triangulated where the corners are
        kimlik = {v[0]: ad for ad, v in noktalar.items()}
        for p in satirlar[40:]:                                        # tracks point at the new keypoints
            iz = [(int(p[i]), int(p[i + 1])) for i in range(8, len(p), 2)]
            self.assertEqual(len(iz), 5)
            for goruntu, indeks in iz:
                self.assertEqual(noktalar[kimlik[goruntu]][1][indeks][2], int(p[0]))
        for ad, satir_sayisi in (("rigs.txt", 5), ("frames.txt", 5)):
            with open(os.path.join(hedef, ad), encoding="utf-8") as f:
                self.assertEqual(len([s for s in f if s.strip()]), satir_sayisi)

    def test_az_gozlemli_fotograflar_ortak_kamera(self):
        hedef = os.path.join(self.klasor, "giris")
        bilgi = ince_hizalama.girdi_modeli_yaz(self.s["model"], hedef, gozlemler(self.s), agirlik=1, en_az_gozlem=1000)
        self.assertEqual(bilgi["kendi_kamerasi"], 0)
        self.assertEqual(len(colmap_model.kameralari_oku(hedef)), 1)

    def test_kayma_siniri(self):
        kam, gor = colmap_model.kameralari_oku(self.s["model"]), colmap_model.goruntuleri_oku(self.s["model"])
        yeni = {1: colmap_model.Kamera("OPENCV", 400, 300, (350.0, 350.0, 210.0, 150.0, 0, 0, 0, 0))}
        self.assertFalse(ince_hizalama._kayma_asildi(kam, yeni, gor, gor))       # 10 px of 400: plausible
        yeni = {1: colmap_model.Kamera("OPENCV", 400, 300, (350.0, 350.0, 260.0, 150.0, 0, 0, 0, 0))}
        self.assertTrue(ince_hizalama._kayma_asildi(kam, yeni, gor, gor))        # 60 px of 400: diverged


if __name__ == "__main__":
    unittest.main()
