"""Tag detection in files: phone photos carry an EXIF orientation mark."""
import os
import struct
import tempfile
import unittest

import cv2
import numpy as np

import ortak  # noqa: F401  (puts the program folder on the path)
import isaret_olcum
import isaretler


def exif_yon_ekle(jpeg: bytes, yon: int) -> bytes:
    """Insert a minimal EXIF block with only the Orientation tag."""
    tiff = b"II*\x00" + struct.pack("<IH", 8, 1) + struct.pack("<HHII", 0x0112, 3, 1, yon) + struct.pack("<I", 0)
    govde = b"Exif\x00\x00" + tiff
    return jpeg[:2] + b"\xff\xe1" + struct.pack(">H", len(govde) + 2) + govde + jpeg[2:]


class ExifYonu(unittest.TestCase):
    def test_kose_konumlari_saklanan_izgarada(self):
        # a landscape picture with tag 3 off-centre, as a phone stores it
        resim = np.full((600, 900), 255, np.uint8)
        etiket = isaretler.etiket_ciz(3, 20)
        h, w = etiket.shape[:2]
        resim[100:100 + h, 500:500 + w] = etiket
        tamam, veri = cv2.imencode(".jpg", resim, [cv2.IMWRITE_JPEG_QUALITY, 95])
        self.assertTrue(tamam)
        duz = veri.tobytes()
        isaretli = exif_yon_ekle(duz, 6)                       # "turn 90 degrees to show"
        # the mark really is honoured by OpenCV's default decoding (else this test proves nothing)
        varsayilan = cv2.imdecode(np.frombuffer(isaretli, np.uint8), cv2.IMREAD_GRAYSCALE)
        self.assertEqual(varsayilan.shape, (900, 600))
        with tempfile.TemporaryDirectory() as klasor:
            sonuc = {}
            for ad, icerik in (("duz.jpg", duz), ("isaretli.jpg", isaretli)):
                yol = os.path.join(klasor, ad)
                with open(yol, "wb") as f:
                    f.write(icerik)
                sonuc[ad] = isaret_olcum._goruntude_bul(yol, frozenset({3}))
        self.assertIn(3, sonuc["duz.jpg"])
        self.assertIn(3, sonuc["isaretli.jpg"])
        np.testing.assert_allclose(sonuc["isaretli.jpg"][3], sonuc["duz.jpg"][3], atol=1e-6)
        merkez = np.asarray(sonuc["isaretli.jpg"][3]).mean(axis=0)
        np.testing.assert_allclose(merkez, [500 + w / 2, 100 + h / 2], atol=1.0)   # stored grid: x right, y down


if __name__ == "__main__":
    unittest.main()
