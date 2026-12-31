import os
import tempfile
import unittest

import cv2
import numpy as np

import ortak
import colmap_model
import isaret_olcum
import isaretler
import olcek


class EtiketCizimTesti(unittest.TestCase):
    def test_on_iki_etiket_dogru_id_ile_bulunur(self):
        # The drawing rule (MSB = top-left data cell, row-major, 1 = white)
        # must give patterns that OpenCV's tag36h11 dictionary decodes to
        # the same IDs.
        dedektor = isaretler.dedektor_olustur()
        for etiket_id in range(12):
            for hucre in (6, 20):
                _, idler, _ = dedektor.detectMarkers(isaretler.etiket_ciz(etiket_id, hucre))
                self.assertIsNotNone(idler, f"etiket {etiket_id} bulunamadı")
                self.assertEqual([int(i) for i in idler.reshape(-1)], [etiket_id])

    def test_hucre_duzeni(self):
        izgara = isaretler.etiket_hucreleri(0)
        self.assertEqual(izgara.shape, (10, 10))
        self.assertTrue(np.all(izgara[0] == 1) and np.all(izgara[:, 0] == 1))      # white margin
        self.assertTrue(np.all(izgara[1, 1:9] == 0) and np.all(izgara[1:9, 8] == 0))  # black ring
        # code 0xd5d628584 starts with bits 1101 0101 ...
        self.assertEqual(list(izgara[2, 2:8]), [1, 1, 0, 1, 0, 1])

    def test_sayfa_merkezleri(self):
        ppm = 8
        bulunan = isaretler.etiketleri_bul(isaretler.sayfa_ciz(ppm), isaretler.dedektor_olustur(), set(range(12)))
        self.assertEqual(sorted(bulunan), list(range(8)))
        for etiket_id, (x, y) in isaretler.SAYFA_MERKEZLERI_MM.items():
            merkez = bulunan[etiket_id].mean(axis=0) / ppm     # COLMAP pixel convention -> mm
            self.assertLess(np.hypot(merkez[0] - x, merkez[1] - y), 0.05)

    def test_bilinmeyen_idler_atilir(self):
        bulunan = isaretler.etiketleri_bul(isaretler.sayfa_ciz(8), isaretler.dedektor_olustur(), {0, 5})
        self.assertEqual(sorted(bulunan), [0, 5])


class OlcumZinciriTesti(unittest.TestCase):
    """Detection -> triangulation -> scale on rendered views of the sheet
    (plane warped into each camera), without COLMAP."""

    def test_sayfa_sahne_cercevesinde_geri_bulunur(self):
        ppm = 8
        sayfa = cv2.GaussianBlur(isaretler.sayfa_ciz(ppm), (0, 0), 1.6)
        w, h, f = 1600, 1200, 1500.0
        # page pixel index (j, i) -> scene mm (X right, Y up the page)
        A = np.array([[1 / ppm, 0, 0.5 / ppm - 105.0], [0, -1 / ppm, 148.5 - 0.5 / ppm], [0, 0, 1.0]])
        with tempfile.TemporaryDirectory() as klasor:
            goruntuler = []
            for k in range(7):
                a = 2 * np.pi * k / 7
                K, R, t = ortak.bakan_kamera([430 * np.cos(a), 430 * np.sin(a), 330.0 + 20 * (k % 3)],
                                             [0, 0, 0], f=f, w=w, h=h)
                H = K @ np.column_stack([R[:, 0], R[:, 1], t])        # plane z = 0 -> pixels (COLMAP)
                kaydir = np.array([[1, 0, -0.5], [0, 1, -0.5], [0, 0, 1.0]])   # -> OpenCV pixel index
                resim = cv2.warpPerspective(sayfa, kaydir @ H @ A, (w, h), flags=cv2.INTER_LINEAR,
                                            borderValue=128)
                ad = f"g{k}.jpg"
                cv2.imwrite(os.path.join(klasor, ad), resim, [cv2.IMWRITE_JPEG_QUALITY, 95])
                goruntuler.append(colmap_model.Goruntu(ad=ad, kamera_id=1, R=R, t=t))
            kameralar = {1: colmap_model.Kamera("PINHOLE", w, h, (f, f, w / 2, h / 2))}
            olcum = isaret_olcum.etiketleri_olc(klasor, kameralar, goruntuler, range(12), is_parcacigi=2)
        self.assertEqual(sorted(olcum), list(range(8)))
        beklenen = ortak.sayfa_cercevesi_noktalari()
        for etiket_id, o in olcum.items():
            self.assertLess(np.linalg.norm(o["merkez"] - beklenen[etiket_id]), 0.1,
                            f"etiket {etiket_id} yanlış yerde")
            self.assertGreaterEqual(o["gorus"], 3)
        sonuc = olcek.olcek_coz(ortak.ornek_isaretler(), {i: o["merkez"] for i, o in olcum.items()},
                                np.array([g.merkez() for g in goruntuler]))
        self.assertEqual(sonuc.kaynak, "sayfa")
        self.assertAlmostEqual(sonuc.olcek, 1.0, delta=0.002)          # the scene is already in mm
        np.testing.assert_allclose(sonuc.R, np.eye(3), atol=0.002)     # and already in the sheet frame
        self.assertLess(sonuc.uyum_rms_mm, 0.1)
        self.assertLess(sonuc.kontrol_en_buyuk_mm, 0.2)
        self.assertEqual(sonuc.uyarilar, [])


class ModelOkumaTesti(unittest.TestCase):
    def test_metin_modeli(self):
        with tempfile.TemporaryDirectory() as klasor:
            with open(os.path.join(klasor, "cameras.txt"), "w") as f:
                f.write("# Camera list\n1 PINHOLE 1999 1499 1444.5 1444.6 999.5 749.5\n")
            with open(os.path.join(klasor, "images.txt"), "w") as f:
                f.write("# Image list\n# two lines per image\n"
                        "1 1 0 0 0 1 2 3 1 IMG_0001.jpg\n10.0 20.0 -1\n"
                        "2 0.7071067811865476 0 0 0.7071067811865476 0 0 0 1 IMG_0002.jpg\n\n")
            kameralar = colmap_model.kameralari_oku(klasor)
            goruntuler = colmap_model.goruntuleri_oku(klasor)
        np.testing.assert_allclose(kameralar[1].K(), [[1444.5, 0, 999.5], [0, 1444.6, 749.5], [0, 0, 1]])
        self.assertEqual([g.ad for g in goruntuler], ["IMG_0001.jpg", "IMG_0002.jpg"])   # empty point line kept
        np.testing.assert_allclose(goruntuler[0].merkez(), [-1, -2, -3])
        np.testing.assert_allclose(goruntuler[1].R @ [1, 0, 0], [0, 1, 0], atol=1e-12)


if __name__ == "__main__":
    unittest.main()
