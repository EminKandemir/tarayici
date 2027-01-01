"""The dense workspace made of the object's part of every photo (yogun_alan)."""
import os
import shutil
import tempfile
import unittest

import numpy as np

import ortak
import colmap_model
import yogun_alan
from hatalar import IslemHatasi
from olcek import OlcekSonucu

KUTU = (-60, 60, -60, 60, -60, 60)


class CalismaAlani(unittest.TestCase):
    def setUp(self):
        self.klasor = tempfile.mkdtemp(prefix="yogun_alan_")
        self.addCleanup(shutil.rmtree, self.klasor, True)

    def kur(self, **ek):
        s = ortak.kucuk_model_yaz(self.klasor, bozuk=(1, 7))
        kam, gor = colmap_model.kameralari_oku(s["model"]), colmap_model.goruntuleri_oku(s["model"])
        dik = yogun_alan.kirpma_dikdortgenleri(kam, gor, yogun_alan.kutu_koseleri(KUTU), pay=8, en_az=16)
        hedef = os.path.join(self.klasor, "yogun")
        boyut = yogun_alan.calisma_alani_kur(s["foto"], s["model"], kam, gor, hedef, dikdortgenler=dik, **ek)
        return s, dik, hedef, boyut

    def test_kesim_ve_model_tutarli(self):
        import cv2
        s, dik, hedef, boyut = self.kur(olcek=0.5, ana_nokta_kaymasi=0.0)
        self.assertEqual(len(boyut), 5)
        self.assertTrue(all(d[2] - d[0] < s["w"] for d in dik.values()), "the cut must be smaller than the photo")
        seyrek = os.path.join(hedef, "sparse")
        kam, gor = colmap_model.kameralari_oku(seyrek), colmap_model.goruntuleri_oku(seyrek)
        noktalar = ortak.goruntu_noktalari(seyrek)
        for g in gor:
            k = kam[g.kamera_id]
            resim = cv2.imread(os.path.join(hedef, "images", g.ad))
            self.assertEqual((resim.shape[1], resim.shape[0]), boyut[g.ad])
            self.assertEqual((k.genislik, k.yukseklik), boyut[g.ad])
            # every keypoint is where the new camera sees its 3D point
            for x, y, pid in noktalar[g.ad][1]:
                p = k.K() @ (g.R @ s["noktalar"][pid - 1] + g.t)
                self.assertLess(abs(p[0] / p[2] - x) + abs(p[1] / p[2] - y), 5e-3)
        # the keypoint written as nan is gone, from the photo and from the track
        self.assertNotIn(7, [pid for _, _, pid in noktalar["IMG_0001.png"][1]])
        self.assertEqual(len(noktalar["IMG_0001.png"][1]), 39)
        kimlik = {v[0]: ad for ad, v in noktalar.items()}
        with open(os.path.join(seyrek, "points3D.txt"), encoding="utf-8") as f:
            satirlar = [s_.split() for s_ in f if s_.strip() and not s_.startswith("#")]
        self.assertEqual(len(satirlar), 40)
        for p in satirlar:
            iz = [(int(p[i]), int(p[i + 1])) for i in range(8, len(p), 2)]
            self.assertEqual(len(iz), 4 if p[0] == "7" else 5)
            for goruntu, indeks in iz:          # track indices point at the right keypoints
                self.assertEqual(noktalar[kimlik[goruntu]][1][indeks][2], int(p[0]))
        with open(os.path.join(hedef, "stereo", "patch-match.cfg"), encoding="utf-8") as f:
            self.assertEqual(len(f.read().split("\n")) - 1, 10)
        with open(os.path.join(hedef, "stereo", "fusion.cfg"), encoding="utf-8") as f:
            self.assertEqual(sorted(f.read().split()), sorted(boyut))

    def test_ana_nokta_kaymasi(self):
        s, dik, hedef, _ = self.kur()                 # full size, default shift of -0.5 px
        kam = colmap_model.kameralari_oku(os.path.join(hedef, "sparse"))
        gor = colmap_model.goruntuleri_oku(os.path.join(hedef, "sparse"))
        for g in gor:
            d = dik[g.ad[:-4] + ".jpg"]
            K = kam[g.kamera_id].K()
            self.assertAlmostEqual(K[0, 2], s["w"] / 2 - d[0] - 0.5, places=9)
            self.assertAlmostEqual(K[1, 2], s["h"] / 2 - d[1] - 0.5, places=9)
            self.assertAlmostEqual(K[0, 0], 350.0, places=9)

    def test_uzun_kenar(self):
        _, dik, _, boyut = self.kur(uzun_kenar=64)
        self.assertEqual(max(max(b) for b in boyut.values()), 64)

    def test_goren_fotograf_yoksa_hata(self):
        s = ortak.kucuk_model_yaz(self.klasor)
        kam, gor = colmap_model.kameralari_oku(s["model"]), colmap_model.goruntuleri_oku(s["model"])
        with self.assertRaises(IslemHatasi):
            yogun_alan.calisma_alani_kur(s["foto"], s["model"], kam, gor, os.path.join(self.klasor, "y"),
                                         dikdortgenler={ad: None for ad in s["adlar"]})


class Kutu(unittest.TestCase):
    def test_cerceve_donusumu_ters(self):
        rng = np.random.default_rng(5)
        sonuc = OlcekSonucu(olcekli=True, kaynak="sayfa", olcek=86.6, R=ortak.rastgele_donme(rng),
                            t=np.array([12.0, -40.0, 7.0]), sayfa_cercevesi=True)
        p = rng.uniform(-100, 100, size=(20, 3))
        np.testing.assert_allclose(sonuc.uygula(yogun_alan.modele_cevir(sonuc, p)), p, atol=1e-9)

    def sayfa(self, rng, nesne=True):
        x, y = np.meshgrid(np.arange(-120, 120, 1.0), np.arange(-150, 150, 1.0))
        p = np.stack([x.ravel(), y.ravel(), rng.normal(0, 0.3, x.size)], axis=1)
        if nesne:                                   # a 40 x 60 x 30 mm block at (10, -20)
            altinda = (np.abs(p[:, 0] - 10) < 20) & (np.abs(p[:, 1] + 20) < 30)
            ust = p[altinda].copy()
            ust[:, 2] = 30 + rng.normal(0, 0.2, len(ust))
            p = np.vstack([p[~altinda], ust])
        # stray points above the bare sheet: the sheet under them is still seen
        serseri = np.stack([rng.uniform(-120, 120, 400), rng.uniform(-150, 150, 400), rng.uniform(5, 80, 400)], axis=1)
        return np.vstack([p, serseri])

    def test_nesne_kutusu(self):
        kutu = yogun_alan.nesne_kutusu(self.sayfa(np.random.default_rng(1)), (-125, 125, -158.5, 158.5), 600.0)
        pay = yogun_alan.NESNE_PAYI_MM
        beklenen = (-10 - pay, 30 + pay, -50 - pay, 10 + pay, -pay, 30 + pay)
        np.testing.assert_allclose(kutu, beklenen, atol=3.0)

    def test_bos_sayfa(self):
        self.assertIsNone(yogun_alan.nesne_kutusu(self.sayfa(np.random.default_rng(2), nesne=False),
                                                   (-125, 125, -158.5, 158.5), 600.0))

    def test_kutu_icinde(self):
        p = np.array([[0, 0, 0], [5, 0, 0], [0, 0, 9], [0, -3, 1]], dtype=float)
        self.assertEqual(yogun_alan.kutu_icinde(p, (-1, 1, -4, 1, 0, 2)).tolist(), [True, False, False, True])


class Yuzey(unittest.TestCase):
    def duzlem(self, aralik):
        x, y = np.meshgrid(np.arange(0, 100.001, aralik), np.arange(0, 100.001, aralik))
        return np.stack([x.ravel(), y.ravel(), np.full(x.size, 0.3)], axis=1)

    def test_hucre_nokta_araligi_kadar(self):
        # 100 mm across, cells two spacings wide: spacing 0.5 mm -> 2^7 cells of 0.8 mm, 0.25 mm -> 2^8
        self.assertEqual(yogun_alan.yuzey_ayari(self.duzlem(0.5)), (7, 3))
        self.assertEqual(yogun_alan.yuzey_ayari(self.duzlem(0.25)), (8, 4))

    def test_sinirlar(self):
        self.assertEqual(yogun_alan.yuzey_ayari(self.duzlem(25.0)), (7, 3))        # too few points
        self.assertEqual(yogun_alan.yuzey_ayari(self.duzlem(4.0))[0], 6)           # sparse: never below depth 6


class Bulut(unittest.TestCase):
    def test_yaz_oku(self):
        klasor = tempfile.mkdtemp(prefix="bulut_")
        self.addCleanup(shutil.rmtree, klasor, True)
        tip = [(a, "<f4") for a in ("x", "y", "z", "nx", "ny", "nz")] + [(a, "u1") for a in ("red", "green", "blue")]
        veri = np.zeros(7, dtype=tip)
        veri["x"], veri["z"], veri["red"] = np.arange(7), -np.arange(7) / 3.0, np.arange(7) * 30
        yol = os.path.join(klasor, "b.ply")
        yogun_alan.bulut_yaz(yol, veri)
        okunan, _ = yogun_alan.bulut_oku(yol)
        self.assertEqual(len(okunan), 7)
        np.testing.assert_allclose(yogun_alan.bulut_noktalari(okunan), np.stack([veri["x"], veri["y"], veri["z"]], 1))
        self.assertEqual(okunan["red"].tolist(), veri["red"].tolist())


if __name__ == "__main__":
    unittest.main()
