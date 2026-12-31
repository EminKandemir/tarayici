import unittest

import numpy as np

import ortak
import olcek


def _olculen(noktalar: dict, s, R, t) -> dict:
    """Scene points (mm) -> an arbitrary 'COLMAP' frame: X_c = (R X + t) / s."""
    return {i: (R @ p + t) / s for i, p in noktalar.items()}


class BenzerlikTesti(unittest.TestCase):
    def test_tam_geri_kazanim(self):
        rng = np.random.default_rng(1)
        A = rng.normal(size=(10, 3))
        R = ortak.rastgele_donme(rng)
        B = 3.7 * (A @ R.T) + np.array([1.0, -2.0, 0.5])
        s, R2, t, rms = olcek.benzerlik_uydur(A, B)
        self.assertAlmostEqual(s, 3.7, places=9)
        np.testing.assert_allclose(R2, R, atol=1e-9)
        np.testing.assert_allclose(t, [1.0, -2.0, 0.5], atol=1e-9)
        self.assertLess(rms, 1e-9)

    def test_duzlemsel_noktalarda_hep_donme(self):
        # Coplanar points: a reflection through the plane fits equally well,
        # so without the sign correction about half of these would mirror.
        rng = np.random.default_rng(2)
        duz = np.array(list(ortak.sayfa_cercevesi_noktalari().values()))
        for _ in range(200):
            R = ortak.rastgele_donme(rng)
            olculen = (duz @ R.T) * rng.uniform(0.001, 5) + rng.normal(size=3)
            s, R2, t, rms = olcek.benzerlik_uydur(olculen, duz)
            self.assertAlmostEqual(np.linalg.det(R2), 1.0, places=9)
            self.assertLess(rms, 1e-6)

    def test_tek_dogru_uzerindeki_noktalar_reddedilir(self):
        A = np.array([[0, 0, 0], [1, 0, 0], [2, 0, 0.0]])
        with self.assertRaises(ValueError):
            olcek.benzerlik_uydur(A, A * 2)


class AynaTesti(unittest.TestCase):
    """Fails if the output could be a mirror image of the real scene."""

    def test_model_aynalanmaz(self):
        rng = np.random.default_rng(3)
        etiketler = ortak.sayfa_cercevesi_noktalari()
        # A chiral "object" above the sheet: tetrahedron with positive volume.
        nesne = np.array([[10.0, 5.0, 10.0], [40.0, 5.0, 10.0], [10.0, 25.0, 10.0], [10.0, 5.0, 40.0]])
        kameralar = np.array([[300.0, 0, 250], [-300.0, 50, 300], [0.0, 320, 200], [0, -300.0, 350]])

        def hacim(p):
            return float(np.dot(p[1] - p[0], np.cross(p[2] - p[0], p[3] - p[0])))

        self.assertGreater(hacim(nesne), 0)
        for _ in range(100):
            s, R, t = rng.uniform(20, 200), ortak.rastgele_donme(rng), rng.normal(size=3) * 100
            sonuc = olcek.olcek_coz(ortak.ornek_isaretler(), _olculen(etiketler, s, R, t),
                                    (kameralar @ R.T + t) / s)
            self.assertEqual(sonuc.kaynak, "sayfa")
            self.assertAlmostEqual(np.linalg.det(sonuc.R), 1.0, places=9)
            geri = sonuc.uygula((nesne @ R.T + t) / s)
            # Same place, same handedness: a mirrored result would put the
            # object below the sheet (z < 0) and flip the sign of the volume.
            np.testing.assert_allclose(geri, nesne, atol=1e-6)
            self.assertGreater(hacim(geri), 0)
            self.assertTrue(np.all(geri[:, 2] > 0))
            self.assertEqual(sonuc.uyarilar, [])

    def test_aynali_duzen_modeli_aynalamaz(self):
        # The layout arrives with y pointing down the page (wrong handedness).
        rng = np.random.default_rng(4)
        etiketler = ortak.sayfa_cercevesi_noktalari()
        yanlis = ortak.ornek_isaretler()
        for e in yanlis["groups"][0]["tags"]:
            e["y"] = 297.0 - e["y"]
        nesne = np.array([[10.0, 5.0, 10.0], [40.0, 5.0, 10.0], [10.0, 25.0, 10.0], [10.0, 5.0, 40.0]])
        kameralar = np.array([[300.0, 0, 250], [-300.0, 50, 300], [0.0, 320, 200]])
        s, R, t = 50.0, ortak.rastgele_donme(rng), np.array([3.0, 4.0, 5.0])
        sonuc = olcek.olcek_coz(yanlis, _olculen(etiketler, s, R, t), (kameralar @ R.T + t) / s)
        self.assertAlmostEqual(np.linalg.det(sonuc.R), 1.0, places=9)
        geri = sonuc.uygula((nesne @ R.T + t) / s)
        self.assertTrue(np.all(geri[:, 2] > 0))                       # still above the sheet
        hacim = np.dot(geri[1] - geri[0], np.cross(geri[2] - geri[0], geri[3] - geri[0]))
        self.assertGreater(hacim, 0)                                  # still not mirrored
        self.assertTrue(any("ayna" in u for u in sonuc.uyarilar))


class SayfaTesti(unittest.TestCase):
    def setUp(self):
        self.rng = np.random.default_rng(5)
        self.s, self.R, self.t = 80.0, ortak.rastgele_donme(self.rng), np.array([1.0, 2.0, 3.0])
        self.etiketler = ortak.sayfa_cercevesi_noktalari()
        # two strips somewhere on the table, each 240 mm long
        self.etiketler.update({8: np.array([-150.0, 120, 0]), 9: np.array([-150.0, -120, 0]),
                               10: np.array([150.0, 130, 0]), 11: np.array([170.0, -109.165, 0])})

    def test_olcek_ve_kontroller(self):
        sonuc = olcek.olcek_coz(ortak.ornek_isaretler(), _olculen(self.etiketler, self.s, self.R, self.t))
        self.assertTrue(sonuc.olcekli)
        self.assertAlmostEqual(sonuc.olcek, self.s, places=6)
        self.assertLess(sonuc.uyum_rms_mm, 1e-6)
        self.assertEqual(len(sonuc.kontrol_hatalari_mm), 8 + 2)       # 8 leave-one-out + 2 strips
        self.assertLess(sonuc.kontrol_en_buyuk_mm, 1e-3)
        self.assertEqual(sonuc.gorulen, list(range(12)))
        x0, x1, y0, y1 = sonuc.sayfa_siniri_mm
        self.assertEqual((x0, x1, y0, y1), (-80.0, 80.0, -113.5, 113.5))

    def test_serit_hatasi_olculen_eksi_bilinen(self):
        self.etiketler[9] = np.array([-150.0, -121.0, 0])              # strip 1 is really 241 mm
        sonuc = olcek.olcek_coz(ortak.ornek_isaretler(), _olculen(self.etiketler, self.s, self.R, self.t))
        self.assertAlmostEqual(sonuc.kontrol_hatalari_mm[8], 1.0, places=5)
        self.assertAlmostEqual(sonuc.kontrol_en_buyuk_mm, 1.0, places=5)

    def test_kaymis_isaret_kontrolde_gorunur(self):
        self.etiketler[2] = self.etiketler[2] + np.array([1.5, 0, 0])
        sonuc = olcek.olcek_coz(ortak.ornek_isaretler(), _olculen(self.etiketler, self.s, self.R, self.t))
        self.assertGreater(sonuc.kontrol_en_buyuk_mm, 1.0)
        self.assertGreater(sonuc.uyum_rms_mm, 0.2)

    def test_uc_isaret_yeter_ama_capraz_kontrol_yok(self):
        uc = {i: self.etiketler[i] for i in (0, 2, 5)}
        sonuc = olcek.olcek_coz(ortak.ornek_isaretler(), _olculen(uc, self.s, self.R, self.t))
        self.assertEqual(sonuc.kaynak, "sayfa")
        self.assertAlmostEqual(sonuc.olcek, self.s, places=6)
        self.assertEqual(sonuc.kontrol_hatalari_mm, [])
        self.assertIsNone(sonuc.kontrol_en_buyuk_mm)

    def test_tek_siradaki_isaretler_cerceve_kurmaz(self):
        sira = {i: self.etiketler[i] for i in (0, 1, 2)}
        sonuc = olcek.olcek_coz(ortak.ornek_isaretler(), _olculen(sira, self.s, self.R, self.t))
        self.assertFalse(sonuc.olcekli)
        self.assertEqual(sonuc.kaynak, "yok")


class SeritTesti(unittest.TestCase):
    def test_en_kucuk_kareler(self):
        self.assertAlmostEqual(olcek.seritlerden_olcek([2.0], [240.0]), 120.0)
        # two strips: s = sum(m*k) / sum(m*m)
        self.assertAlmostEqual(olcek.seritlerden_olcek([2.0, 2.02], [240.0, 240.0]),
                               (2 * 240 + 2.02 * 240) / (4 + 2.02 ** 2))
        with self.assertRaises(ValueError):
            olcek.seritlerden_olcek([], [])

    def test_iki_serit_ve_birini_disarida_birak(self):
        m = {8: np.array([0.0, 0, 0]), 9: np.array([2.0, 0, 0]),
             10: np.array([5.0, 0, 0]), 11: np.array([5.0, 2.02, 0])}
        sonuc = olcek.olcek_coz(ortak.ornek_isaretler(), m)
        self.assertEqual(sonuc.kaynak, "serit")
        self.assertFalse(sonuc.sayfa_cercevesi)
        np.testing.assert_allclose(sonuc.R, np.eye(3))               # frame stays as COLMAP gave it
        self.assertAlmostEqual(sonuc.olcek, olcek.seritlerden_olcek([2.0, 2.02], [240.0, 240.0]))
        # leave strip 1 out: scale 240/2.02, strip 1 measures 2 * 240/2.02
        np.testing.assert_allclose(sonuc.kontrol_hatalari_mm,
                                   [2.0 * 240 / 2.02 - 240, 2.02 * 240 / 2.0 - 240], atol=1e-9)
        self.assertIsNotNone(sonuc.uyum_rms_mm)

    def test_tek_serit(self):
        sonuc = olcek.olcek_coz(ortak.ornek_isaretler(), {8: np.zeros(3), 9: np.array([0.0, 3.0, 0])})
        self.assertEqual(sonuc.kaynak, "serit")
        self.assertAlmostEqual(sonuc.olcek, 80.0)
        self.assertEqual(sonuc.kontrol_hatalari_mm, [])
        self.assertIsNone(sonuc.uyum_rms_mm)

    def test_yarim_serit_olcek_vermez(self):
        sonuc = olcek.olcek_coz(ortak.ornek_isaretler(), {8: np.zeros(3), 10: np.ones(3)})
        self.assertFalse(sonuc.olcekli)
        self.assertEqual(sonuc.kaynak, "yok")
        self.assertTrue(sonuc.uyarilar)

    def test_isaret_bilgisi_yok(self):
        sonuc = olcek.olcek_coz(None, {})
        self.assertFalse(sonuc.olcekli)
        self.assertEqual(sonuc.olcek, 1.0)


if __name__ == "__main__":
    unittest.main()
