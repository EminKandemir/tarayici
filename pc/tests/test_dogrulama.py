import json
import os
import tempfile
import unittest

import ortak
import ayarlar
import dogrulama
import rapor


class DogrulamaTesti(unittest.TestCase):
    def test_foto_adi(self):
        for ad in ("IMG_0001.jpg", "a.jpg", "A-b_9.jpg", "x" * 40 + ".jpg"):
            self.assertTrue(dogrulama.foto_adi_gecerli(ad), ad)
        for ad in ("", ".jpg", "a.jpeg", "a.JPG", "a b.jpg", "../a.jpg", "a/b.jpg", "a\\b.jpg", "ş.jpg",
                   "x" * 41 + ".jpg", "a.jpg\n", "con.jpg", "LPT1.jpg", "aux.jpg", None, 5):
            self.assertFalse(dogrulama.foto_adi_gecerli(ad), repr(ad))

    def test_guvenli_ad(self):
        self.assertEqual(dogrulama.guvenli_ad("Çaydanlık kapağı #2"), "Caydanlik_kapagi_2")
        self.assertEqual(dogrulama.guvenli_ad("../../Windows\\System32"), "Windows_System32")
        self.assertEqual(dogrulama.guvenli_ad("  ...  "), "tarama")
        self.assertEqual(dogrulama.guvenli_ad("CON"), "tarama_CON")
        self.assertEqual(len(dogrulama.guvenli_ad("a" * 300)), 40)
        for ad in ("a:b", "a*b?", "x<y>|z", "tab\tnew\nline", "日本語", "a/b/c"):
            self.assertRegex(dogrulama.guvenli_ad(ad), r"^[A-Za-z0-9_-]{1,40}$")

    def test_is_istegi(self):
        temiz = dogrulama.is_istegini_dogrula({"name": " vazo ", "photo_count": 60, "quality": "high",
                                               "markers": ortak.ornek_isaretler(), "fazladan": 1})
        self.assertEqual((temiz["ad"], temiz["foto_sayisi"], temiz["kalite"]), ("vazo", 60, "high"))
        self.assertEqual(len(temiz["isaretler"]["groups"]), 3)
        self.assertEqual(temiz["isaretler"]["groups"][0]["tags"][0], {"id": 0, "x": 25.0, "y": 262.0})
        with self.assertRaises(dogrulama.Gecersiz):
            dogrulama.is_istegini_dogrula({"name": "a\x00b", "photo_count": 3, "quality": "normal", "markers": None})
        with self.assertRaises(dogrulama.Gecersiz):
            dogrulama.is_istegini_dogrula(["liste"])

    def test_is_istegi_kirpma(self):
        temel = {"name": "a", "photo_count": 3, "quality": "normal", "markers": None}
        self.assertTrue(dogrulama.is_istegini_dogrula(temel)["kirp"])            # absent: crop
        self.assertFalse(dogrulama.is_istegini_dogrula({**temel, "crop": False})["kirp"])
        with self.assertRaises(dogrulama.Gecersiz):
            dogrulama.is_istegini_dogrula({**temel, "crop": 1})

    def test_isaretler(self):
        self.assertIsNone(dogrulama.isaretleri_dogrula(None))
        m = ortak.ornek_isaretler()
        m["groups"][1]["tags"][0]["x"] = float("inf")
        with self.assertRaises(dogrulama.Gecersiz):
            dogrulama.isaretleri_dogrula(m)
        m = ortak.ornek_isaretler()
        m["groups"][2]["tags"][0]["id"] = 8                              # same id in two groups
        with self.assertRaises(dogrulama.Gecersiz):
            dogrulama.isaretleri_dogrula(m)


class AyarTesti(unittest.TestCase):
    def test_kod_bir_kez_uretilir(self):
        with tempfile.TemporaryDirectory() as klasor:
            yol = os.path.join(klasor, "ayar.json")
            ilk = ayarlar.yukle(yol)
            self.assertRegex(ilk["kod"], r"^\d{6}$")
            self.assertEqual(ilk["port"], 8765)
            self.assertEqual(ayarlar.yukle(yol)["kod"], ilk["kod"])       # same code next time
            with open(yol, encoding="utf-8") as f:
                self.assertEqual(set(json.load(f)), {"kod", "port", "colmap", "cikti_koku"})

    def test_bozuk_dosya_sessizce_degistirilmez(self):
        with tempfile.TemporaryDirectory() as klasor:
            yol = os.path.join(klasor, "ayar.json")
            with open(yol, "w") as f:
                f.write("{bozuk")
            with self.assertRaises(RuntimeError):
                ayarlar.yukle(yol)
            with open(yol) as f:
                self.assertEqual(f.read(), "{bozuk")


class RaporTesti(unittest.TestCase):
    def test_json_nan_icermez(self):
        import numpy as np
        temiz = rapor.json_temizle({"a": float("nan"), "b": np.float64("inf"), "c": np.arange(3),
                                    "d": np.int64(4), "e": [np.float32(1.5), None], "f": np.bool_(True)})
        self.assertEqual(temiz, {"a": None, "b": None, "c": [0, 1, 2], "d": 4, "e": [1.5, None], "f": True})
        json.dumps(temiz, allow_nan=False)

    def test_metin(self):
        r = {"scaled": True, "scale_source": "sayfa", "tags_seen": [0, 1, 2], "fit_rms_mm": 0.0312,
             "check_max_mm": 0.08, "check_rms_mm": 0.05, "check_count": 5, "photos_total": 60,
             "photos_registered": 59, "triangles": 1000, "preview_triangles": 1000, "size_mm": [80.0, 50.0, 30.0],
             "output_folder": "E:\\Taramalar\\x", "files": ["x_mm.stl"], "seconds": 12.0, "warnings": ["uyarı"]}
        metin = rapor.metin_olustur(r, "x", "normal", "kesildi", [("Hizalama", 3.0)])
        for parca in ("GERÇEK ÖLÇÜDE", "0,031 mm", "0,080 mm", "80,0 x 50,0 x 30,0 mm", "x_mm.stl", "uyarı", "kesildi"):
            self.assertIn(parca, metin)
        r.update(scaled=False, scale_source="yok", fit_rms_mm=None, check_count=0, check_max_mm=None, check_rms_mm=None)
        self.assertIn("ÖLÇEKSİZ", rapor.metin_olustur(r, "x", "normal", None, []))


if __name__ == "__main__":
    unittest.main()
