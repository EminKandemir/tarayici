import json
import os
import re
import struct
import tempfile
import time
import unittest

import numpy as np

import ortak
import cikti
import mesh_io
import olcek
from test_mesh import KUP_F, KUP_V, kure


def obj_oku(yol):
    with open(yol) as f:
        satirlar = f.read().splitlines()
    v = np.array([[float(x) for x in s.split()[1:]] for s in satirlar if s.startswith("v ")])
    f_ = np.array([[int(x) for x in s.split()[1:]] for s in satirlar if s.startswith("f ")])
    return v, f_, satirlar


class CiktiTesti(unittest.TestCase):
    def setUp(self):
        self.gecici = tempfile.TemporaryDirectory()
        self.addCleanup(self.gecici.cleanup)
        self.kok = os.path.join(self.gecici.name, "Taramalar")
        self.is_klasoru = os.path.join(self.kok, "_isler", "0123456789abcdef")
        os.makedirs(self.is_klasoru)
        self.ham = os.path.join(self.is_klasoru, "ham.ply")

    def calistir(self, v, f, sonuc, ad="deneme", **ek):
        mesh_io.ply_yaz(self.ham, v, f)
        return cikti.sonuclandir(self.ham, sonuc, ad=ad, kalite="normal", cikti_koku=self.kok,
                                 is_klasoru=self.is_klasoru, foto_sayisi=12, hizalanan=11,
                                 uyarilar=["ön uyarı"], t0=time.time(), **ek)

    def test_olceksiz_cikti(self):
        s = self.calistir(KUP_V * 3.0, KUP_F, olcek.olcek_coz(None, {}))
        r = s["rapor"]
        self.assertEqual((r["scaled"], r["scale_source"]), (False, "yok"))
        self.assertEqual(r["files"], ["deneme_olceksiz.stl", "deneme_olceksiz.obj", "deneme_olceksiz.ply",
                                      "rapor.json", "rapor.txt"])                 # _olceksiz, not _mm
        self.assertEqual(sorted(os.listdir(r["output_folder"])), sorted(r["files"]))
        self.assertRegex(os.path.basename(r["output_folder"]), r"^deneme_\d{4}-\d\d-\d\d_\d{4}$")
        self.assertIsNone(r["fit_rms_mm"])
        self.assertEqual((r["check_count"], r["photos_total"], r["photos_registered"]), (0, 12, 11))
        self.assertEqual(r["triangles"], 12)
        self.assertIn("ön uyarı", r["warnings"])
        self.assertTrue(any("ölçeksiz" in u for u in r["warnings"]))
        # preview: COLMAP units unchanged, only v and f lines
        v, f, satirlar = obj_oku(s["onizleme"])
        np.testing.assert_allclose(v, KUP_V * 3.0)
        self.assertEqual(len(satirlar), 8 + 12)
        # rapor.json is strict JSON with exactly the agreed keys
        with open(os.path.join(r["output_folder"], "rapor.json"), encoding="utf-8") as dosya:
            metin = dosya.read()
        self.assertNotIn("NaN", metin)
        self.assertEqual(json.loads(metin), r)
        self.assertEqual(set(r), {"scaled", "scale_source", "tags_seen", "fit_rms_mm", "check_max_mm",
                                  "check_rms_mm", "check_count", "photos_total", "photos_registered",
                                  "triangles", "preview_triangles", "size_mm", "output_folder", "files",
                                  "seconds", "warnings", "cropped", "notes"})
        # notes: what the job measured about itself; shown in rapor.txt when there are any
        import rapor
        self.assertEqual(r["notes"], [])
        self.assertNotIn("İŞLEM NOTLARI", rapor.metin_olustur(r, "deneme", "normal", None, []))
        metin = rapor.metin_olustur({**r, "notes": ["deneme notu"]}, "deneme", "normal", None, [])
        self.assertIn("İŞLEM NOTLARI\n  - deneme notu", metin)
        with open(os.path.join(r["output_folder"], "rapor.txt"), encoding="utf-8-sig") as dosya:
            self.assertIn("ÖLÇEKSİZ", dosya.read())

    def test_sayfa_ile_olcekli_cikti(self):
        # plate at z = 0 plus a 40 x 30 x 20 box on it, in a rotated, scaled "COLMAP" frame
        rng = np.random.default_rng(8)
        plaka_v = np.array([[-400, -400, 0], [400, -400, 0], [400, 400, 0], [-400, 400, 0]], float)
        v = np.concatenate([plaka_v, KUP_V * [40, 30, 20] + [-10, 5, 0]])
        f = np.concatenate([np.array([[0, 1, 2], [0, 2, 3]]), KUP_F[2:] + 4])
        sc, R, t = 60.0, ortak.rastgele_donme(rng), np.array([1.0, 2.0, 3.0])
        etiketler = {i: (R @ p + t) / sc for i, p in ortak.sayfa_cercevesi_noktalari().items()}
        sonuc = olcek.olcek_coz(ortak.ornek_isaretler(), etiketler)
        s = self.calistir((v @ R.T + t) / sc, f, sonuc, ad="Kutu 1")
        r = s["rapor"]
        self.assertEqual((r["scaled"], r["scale_source"], r["tags_seen"]), (True, "sayfa", list(range(8))))
        self.assertEqual(r["files"][:3], ["Kutu_1_mm.stl", "Kutu_1_mm.obj", "Kutu_1_mm.ply"])
        np.testing.assert_allclose(r["size_mm"], [40, 30, 20], atol=1e-3)
        self.assertEqual(r["check_count"], 8)
        with open(os.path.join(r["output_folder"], "Kutu_1_mm.stl"), "rb") as dosya:
            veri = dosya.read()
        self.assertEqual(struct.unpack("<I", veri[80:84])[0], r["triangles"])
        m = mesh_io.ply_oku(os.path.join(r["output_folder"], "Kutu_1_mm.ply"))
        np.testing.assert_allclose(m.v.min(axis=0), [-10, 5, 0], atol=1e-3)       # mm, Z up, on the sheet plane
        np.testing.assert_allclose(m.v.max(axis=0), [30, 35, 20], atol=1e-3)
        # preview: metres, Y up: (x, y, z) mm -> (x, z, -y) / 1000
        pv, pf, _ = obj_oku(s["onizleme"])
        np.testing.assert_allclose(pv.min(axis=0), [-0.010, 0.0, -0.035], atol=2e-6)
        np.testing.assert_allclose(pv.max(axis=0), [0.030, 0.020, -0.005], atol=2e-6)
        self.assertEqual(len(pf), r["preview_triangles"])
        with open(os.path.join(r["output_folder"], "rapor.txt"), encoding="utf-8-sig") as dosya:
            metin = dosya.read()
        self.assertIn("GERÇEK ÖLÇÜDE", metin)
        self.assertIn("kesildi", metin)                                             # the crop is mentioned

    def test_onizleme_150_bin_ucgeni_gecmez(self):
        v, f = kure(280, 560)
        self.assertGreater(len(f), 300_000)
        s = self.calistir(v, f, olcek.olcek_coz(None, {}))
        r = s["rapor"]
        self.assertEqual(r["triangles"], len(f))                                    # full mesh untouched
        self.assertLessEqual(r["preview_triangles"], 150_000)
        self.assertGreater(r["preview_triangles"], 60_000)
        _, pf, _ = obj_oku(s["onizleme"])
        self.assertEqual(len(pf), r["preview_triangles"])

    def test_ad_klasor_disina_cikamaz(self):
        for ad in ("../../kaçış", "C:\\Windows\\x", "con", "a/b\\c:d*e?", ".."):
            s = self.calistir(KUP_V, KUP_F, olcek.olcek_coz(None, {}), ad=ad)
            klasor = os.path.realpath(s["rapor"]["output_folder"])
            self.assertEqual(os.path.dirname(klasor), os.path.realpath(self.kok), ad)
            self.assertRegex(os.path.basename(klasor), r"^[A-Za-z0-9_-]+$")
        self.assertEqual(sorted(os.listdir(self.gecici.name)), ["Taramalar"])       # nothing written outside

    def test_ayni_dakikada_ikinci_klasor(self):
        a = self.calistir(KUP_V, KUP_F, olcek.olcek_coz(None, {}))["rapor"]["output_folder"]
        b = self.calistir(KUP_V, KUP_F, olcek.olcek_coz(None, {}))["rapor"]["output_folder"]
        self.assertNotEqual(a, b)
        self.assertTrue(re.search(r"_\d{4}(_2)?$", b))

    def test_bos_model_hata_verir(self):
        from hatalar import IslemHatasi
        with self.assertRaises(IslemHatasi):
            self.calistir(KUP_V, np.zeros((0, 3), dtype=int), olcek.olcek_coz(None, {}))


class TemizlikTesti(unittest.TestCase):
    def kur(self, kok):
        is_klasoru = os.path.join(kok, "_isler", "0123456789abcdef")
        for klasor in ("foto", "seyrek/0", "seyrek_metin/0", "yogun/stereo/depth_maps", "yogun/images",
                       "yogun_metin", "etiket/images", "etiket_metin", "_yukleme",
                       "ince/giris", "kaba/stereo/depth_maps"):
            os.makedirs(os.path.join(is_klasoru, klasor))
        for dosya in ("foto/a.jpg", "seyrek/0/images.bin", "veritabani.db", "colmap.log", "is.json",
                      "onizleme.obj", "yogun/fused.ply", "yogun/stereo/depth_maps/a.bin", "etiket/images/a.jpg"):
            with open(os.path.join(is_klasoru, dosya), "w") as f:
                f.write("x")
        with open(os.path.join(kok, "komsu.txt"), "w") as f:
            f.write("dokunma")
        return is_klasoru

    def test_basarili_isten_sonra_fotolar_ve_seyrek_model_kalir(self):
        import islem_hatti
        with tempfile.TemporaryDirectory() as kok:
            is_klasoru = self.kur(kok)
            islem_hatti.temizle(is_klasoru, True)
            self.assertEqual(sorted(os.listdir(is_klasoru)),
                             ["_yukleme", "colmap.log", "foto", "is.json", "onizleme.obj", "seyrek"])
            self.assertTrue(os.path.isfile(os.path.join(is_klasoru, "foto", "a.jpg")))
            self.assertTrue(os.path.isfile(os.path.join(is_klasoru, "seyrek", "0", "images.bin")))
            self.assertTrue(os.path.isfile(os.path.join(kok, "komsu.txt")))

    def test_basarisiz_iste_yalniz_en_buyukler_silinir(self):
        import islem_hatti
        with tempfile.TemporaryDirectory() as kok:
            is_klasoru = self.kur(kok)
            islem_hatti.temizle(is_klasoru, False)
            kalan = sorted(os.listdir(is_klasoru))
            self.assertNotIn("etiket", kalan)
            self.assertNotIn("kaba", kalan)                     # depth maps of the coarse pass
            self.assertIn("ince", kalan)                        # kept for diagnosis
            self.assertFalse(os.path.exists(os.path.join(is_klasoru, "yogun", "stereo")))
            self.assertTrue(os.path.isfile(os.path.join(is_klasoru, "yogun", "fused.ply")))   # kept for diagnosis
            self.assertIn("veritabani.db", kalan)

    def test_silme_is_klasorunun_disina_cikmaz(self):
        import islem_hatti
        with tempfile.TemporaryDirectory() as kok:
            is_klasoru = self.kur(kok)
            islem_hatti._sil(os.path.join(is_klasoru, "..", "..", "komsu.txt"), is_klasoru)
            islem_hatti._sil(is_klasoru, is_klasoru)
            islem_hatti._sil(kok, is_klasoru)
            self.assertTrue(os.path.isfile(os.path.join(kok, "komsu.txt")))
            self.assertTrue(os.path.isdir(os.path.join(is_klasoru, "foto")))


if __name__ == "__main__":
    unittest.main()
