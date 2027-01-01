"""Fusion memory: which photos are fused together (islem_hatti.birlestirme_gruplari)."""
import unittest

import ortak  # noqa: F401  (puts the program folder on the path)
import islem_hatti


def gerek_gb(pikseller):
    return sum(pikseller) * islem_hatti.BIRLESTIRME_BAYT_PIKSEL / 2 ** 30


class BirlestirmeGruplari(unittest.TestCase):
    def test_sigiyorsa_tek_grup(self):
        self.assertEqual(islem_hatti.birlestirme_gruplari([1600 * 1200] * 60, 6.0), [list(range(60))])
        # the object's part of 61 photos at half size (measured: 22.7 MP in all)
        self.assertEqual(len(islem_hatti.birlestirme_gruplari([372000] * 61, 2.0)), 1)

    def test_sigmiyorsa_gruplar(self):
        # the job that hung: 61 photos at 2400 x 1798, about 6.3 GB free
        pikseller = [2400 * 1798] * 61
        gruplar = islem_hatti.birlestirme_gruplari(pikseller, 6.3)
        self.assertGreater(len(gruplar), 1)
        butce = 6.3 * islem_hatti.BIRLESTIRME_RAM_PAYI
        boy = len(gruplar[0])
        for g in gruplar:
            self.assertEqual(g, list(range(g[0], g[0] + boy)))               # neighbours, same size
            self.assertLessEqual(gerek_gb([pikseller[i] for i in g]), butce)
        self.assertEqual(sorted(set(i for g in gruplar for i in g)), list(range(61)))
        for a, b in zip(gruplar, gruplar[1:]):                                # half a group in common
            self.assertGreaterEqual(len(set(a) & set(b)), boy // 2)

    def test_cok_az_bellek(self):
        gruplar = islem_hatti.birlestirme_gruplari([2400 * 1800] * 600, 0.2)
        self.assertTrue(all(len(g) == islem_hatti.EN_AZ_GRUP for g in gruplar))
        self.assertEqual(sorted(set(i for g in gruplar for i in g)), list(range(600)))

    def test_az_fotograf(self):
        self.assertEqual(islem_hatti.birlestirme_gruplari([4032 * 3024] * 8, 0.5), [list(range(8))])
        self.assertEqual(islem_hatti.birlestirme_gruplari([], 4.0), [[]])


if __name__ == "__main__":
    unittest.main()
