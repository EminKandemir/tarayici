"""Fusion memory settings (see islem_hatti.birlestirme_ayari)."""
import unittest

import ortak  # noqa: F401  (puts the program folder on the path)
import islem_hatti


def gerek_gb(n, uzun, oran):
    return n * uzun * (uzun * oran) * islem_hatti.BIRLESTIRME_BAYT_PIKSEL / 2 ** 30


class BirlestirmeAyari(unittest.TestCase):
    def test_sigiyorsa_kucultme_yok(self):
        onbellek, sinir = islem_hatti.birlestirme_ayari(60, 1600, 1200, 6.0)
        self.assertIsNone(sinir)
        self.assertGreaterEqual(onbellek, 2 * gerek_gb(60, 1600, 0.75))   # the cache never fills

    def test_sigmiyorsa_kucultulur(self):
        # the job that hung: 61 photos at 2400 x 1798, about 6.3 GB free
        onbellek, sinir = islem_hatti.birlestirme_ayari(61, 2400, 1798, 6.3)
        self.assertTrue(2000 < sinir < 2400, sinir)
        butce = 6.3 * islem_hatti.BIRLESTIRME_RAM_PAYI
        self.assertLessEqual(gerek_gb(61, sinir, 1798 / 2400), butce + 1e-6)
        self.assertGreaterEqual(onbellek, 2 * gerek_gb(61, sinir, 1798 / 2400))

    def test_cok_az_bellek(self):
        onbellek, sinir = islem_hatti.birlestirme_ayari(600, 2400, 1800, 0.2)
        self.assertGreaterEqual(sinir, 400)
        self.assertGreaterEqual(onbellek, 8)

    def test_dikey_goruntu(self):
        yatay = islem_hatti.birlestirme_ayari(61, 2400, 1798, 6.3)
        dikey = islem_hatti.birlestirme_ayari(61, 1798, 2400, 6.3)
        self.assertEqual(yatay, dikey)


if __name__ == "__main__":
    unittest.main()
