import unittest

import numpy as np

import ortak
import ucgenleme as u


def _kameralar(n, yaricap=400.0, yukseklik=250.0):
    liste = []
    for k in range(n):
        a = 2 * np.pi * k / n
        K, R, t = ortak.bakan_kamera([yaricap * np.cos(a), yaricap * np.sin(a), yukseklik], [0, 0, 10])
        liste.append(u.izdusum_matrisi(K, R, t))
    return liste


class UcgenlemeTesti(unittest.TestCase):
    def test_kuaterniyon(self):
        np.testing.assert_allclose(u.kuaterniyondan_donme(1, 0, 0, 0), np.eye(3), atol=1e-12)
        R = u.kuaterniyondan_donme(np.cos(np.pi / 4), 0, 0, np.sin(np.pi / 4))   # 90 deg about z
        np.testing.assert_allclose(R @ [1, 0, 0], [0, 1, 0], atol=1e-12)
        self.assertAlmostEqual(np.linalg.det(R), 1.0)

    def test_kamera_merkezi_ve_izdusum(self):
        K, R, t = ortak.bakan_kamera([100.0, 200.0, 300.0], [0, 0, 0])
        P = u.izdusum_matrisi(K, R, t)
        np.testing.assert_allclose(u.kamera_merkezi(P), [100, 200, 300], atol=1e-9)
        np.testing.assert_allclose(u.izdusur(P, np.zeros(3)), [1000, 750], atol=1e-9)   # principal point
        self.assertTrue(np.all(np.isnan(u.izdusur(P, np.array([200.0, 400.0, 600.0])))))  # behind

    def test_gurultusuz_nokta(self):
        P = _kameralar(8)
        X = np.array([12.5, -30.0, 4.0])
        x = [u.izdusur(p, X) for p in P]
        np.testing.assert_allclose(u.ucgenle(P, x), X, atol=1e-8)

    def test_gurultulu_nokta(self):
        rng = np.random.default_rng(0)
        P = _kameralar(20)
        X = np.array([-40.0, 22.0, 0.0])
        x = [u.izdusur(p, X) + rng.normal(scale=0.3, size=2) for p in P]
        self.assertLess(np.linalg.norm(u.ucgenle(P, x) - X), 0.1)      # 0.3 px is about 0.1 mm here

    def test_aykiri_gozlemler_atilir(self):
        rng = np.random.default_rng(1)
        P = _kameralar(12)
        X = np.array([5.0, 6.0, 7.0])
        x = [u.izdusur(p, X) + rng.normal(scale=0.2, size=2) for p in P]
        x[3] = x[3] + [60.0, -45.0]
        x[9] = x[9] + [-80.0, 20.0]
        X2, tutulan, rms = u.saglam_ucgenle(P, x, esik_px=2.0)
        self.assertNotIn(3, tutulan)
        self.assertNotIn(9, tutulan)
        self.assertEqual(len(tutulan), 10)
        self.assertLess(np.linalg.norm(X2 - X), 0.1)
        self.assertLess(rms, 1.0)

    def test_az_gorus_ya_da_paralel_isinlar(self):
        P = _kameralar(8)
        X = np.array([0.0, 0.0, 0.0])
        x = [u.izdusur(p, X) for p in P]
        self.assertIsNone(u.saglam_ucgenle(P[:2], x[:2], 2.0))                    # fewer than 3 views
        yakin = []
        for k in range(4):                                                        # 0.2 mm apart
            K, R, t = ortak.bakan_kamera([400.0, k * 0.2, 250.0], [0, 0, 0])
            yakin.append(u.izdusum_matrisi(K, R, t))
        self.assertIsNone(u.saglam_ucgenle(yakin, [u.izdusur(p, X) for p in yakin], 2.0))


if __name__ == "__main__":
    unittest.main()
