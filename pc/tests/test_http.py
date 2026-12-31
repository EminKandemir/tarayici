import http.client
import json
import os
import re
import tempfile
import threading
import time
import unittest

import ortak  # noqa: F401
import dogrulama
from isler import IsDeposu
from sunucu import Sunucu

KOD = "482913"
JPEG = b"\xff\xd8\xff\xe0" + b"\x00" * 64


class SahteBoru:
    """Stands in for the COLMAP pipeline: waits for `birak`, then writes a
    tiny preview and returns a report."""

    def __init__(self):
        self.birak = threading.Event()
        self.basladi = threading.Event()
        self.cagrilar = []
        self.kirplar = []

    def __call__(self, is_klasoru, ad, kalite, isaretler, ayar, kosucu, bildir, beyan_edilen=None,
                 kirp=True):
        self.cagrilar.append(ad)
        self.kirplar.append(kirp)
        self.basladi.set()
        bildir("Özellik çıkarma", 0.3)
        bildir("Eşleştirme", 0.1)                 # a step may report less; progress must not go back
        while not self.birak.wait(0.02):
            if kosucu.iptal.is_set():
                from colmap_kosucu import IptalEdildi
                raise IptalEdildi()
        yol = os.path.join(is_klasoru, "onizleme.obj")
        with open(yol, "w", newline="\n") as f:
            f.write("v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n")
        return {"rapor": {"scaled": False, "scale_source": "yok", "triangles": 1}, "onizleme": yol}


class HttpTesti(unittest.TestCase):
    def setUp(self):
        self.gecici = tempfile.TemporaryDirectory()
        self.addCleanup(self.gecici.cleanup)
        self.boru = SahteBoru()
        ayar = {"kod": KOD, "port": 0, "colmap": "yok.exe", "cikti_koku": self.gecici.name}
        self.depo = IsDeposu(ayar, boru=self.boru)
        self.sunucu = Sunucu(("127.0.0.1", 0), self.depo, KOD)
        self.port = self.sunucu.server_address[1]
        threading.Thread(target=self.sunucu.serve_forever, daemon=True).start()
        self.addCleanup(self.sunucu.server_close)
        self.addCleanup(self.sunucu.shutdown)
        self.addCleanup(self.boru.birak.set)

    def istek(self, metot, yol, govde=None, kod=KOD, basliklar=None):
        b = dict(basliklar or {})
        if kod is not None:
            b["X-Tarayici-Code"] = kod
        if isinstance(govde, (dict, list)):
            govde = json.dumps(govde).encode()
        baglanti = http.client.HTTPConnection("127.0.0.1", self.port, timeout=10)
        try:
            baglanti.request(metot, yol, body=govde, headers=b)
            y = baglanti.getresponse()
            return y.status, y.read()
        finally:
            baglanti.close()

    def js(self, *a, **k):
        durum, govde = self.istek(*a, **k)
        return durum, json.loads(govde)

    def is_ac(self, **degisiklik):
        istek = {"name": "deneme", "photo_count": 3, "quality": "normal", "markers": None}
        istek.update(degisiklik)
        return self.js("POST", "/jobs", istek)

    def bekle(self, kimlik, durum, sure=5.0):
        son = time.time() + sure
        while time.time() < son:
            _, d = self.js("GET", f"/jobs/{kimlik}")
            if d["status"] == durum:
                return d
            time.sleep(0.02)
        self.fail(f"durum {durum} olmadı: {d}")

    # ----- pairing code --------------------------------------------------
    def test_kod_yoksa_ya_da_yanlissa_401(self):
        for kod in (None, "000000", KOD + "0", ""):
            t = time.time()
            durum, govde = self.js("GET", "/ping", kod=kod)
            self.assertEqual((durum, govde), (401, {"error": "kod"}))
            self.assertGreaterEqual(time.time() - t, 0.95)              # the one-second wait
        # also on paths that do not exist and on uploads: nothing leaks without the code
        self.assertEqual(self.istek("GET", "/yok", kod="111111")[0], 401)
        self.assertEqual(self.istek("PUT", "/jobs/0123456789abcdef/photos/a.jpg", JPEG, kod=None)[0], 401)

    def test_ping(self):
        durum, govde = self.js("GET", "/ping")
        self.assertEqual(durum, 200)
        self.assertEqual((govde["ok"], govde["version"]), (True, 1))
        self.assertIsInstance(govde["name"], str)

    # ----- POST /jobs ----------------------------------------------------
    def test_is_istegi_dogrulama(self):
        durum, govde = self.is_ac()
        self.assertEqual(durum, 200)
        self.assertRegex(govde["id"], r"^[0-9a-f]{16}$")
        kotu = [
            {"name": ""}, {"name": 5}, {"name": "x" * 101}, {"quality": "ultra"}, {"quality": None},
            {"photo_count": "3"}, {"photo_count": 0}, {"photo_count": 601}, {"photo_count": 2.5},
            {"photo_count": True}, {"markers": "sayfa"}, {"markers": {"family": "aruco"}},
            {"markers": {"family": "tag36h11", "tag_size_mm": 24.0, "groups": []}},
            {"markers": {"family": "tag36h11", "tag_size_mm": -1, "groups": [{"name": "sayfa", "tags": [{"id": 0, "x": 0, "y": 0}]}]}},
            {"markers": {"family": "tag36h11", "tag_size_mm": 24.0,
                         "groups": [{"name": "sayfa", "tags": [{"id": 0, "x": 0, "y": 0}, {"id": 0, "x": 1, "y": 1}]}]}},
            {"markers": {"family": "tag36h11", "tag_size_mm": 24.0,
                         "groups": [{"name": "sayfa", "tags": [{"id": 9999, "x": 0, "y": 0}]}]}},
        ]
        for degisiklik in kotu:
            durum, govde = self.is_ac(**degisiklik)
            self.assertEqual(durum, 400, degisiklik)
            self.assertIn("error", govde)
        for ham in (b"{", b"[1,2]", b'"metin"', b'{"name":"a","photo_count":NaN,"quality":"normal","markers":null}'):
            durum, govde = self.js("POST", "/jobs", ham)
            self.assertEqual(durum, 400, ham)
            self.assertIn("error", govde)
        durum, govde = self.is_ac(markers=ortak.ornek_isaretler())
        self.assertEqual(durum, 200)

    def test_json_govdesi_cok_buyukse_413(self):
        durum, govde = self.js("POST", "/jobs", b" " * (dogrulama.EN_BUYUK_JSON_BAYT + 1))
        self.assertEqual(durum, 413)
        self.assertIn("error", govde)

    # ----- PUT photos ----------------------------------------------------
    def test_dosya_adi_dogrulama(self):
        kimlik = self.is_ac()[1]["id"]
        for ad in ("a.png", "a.JPG", "a.jpg.exe", "x" * 41 + ".jpg", ".jpg", "nul.jpg", "COM1.jpg",
                   "a%2Fb.jpg", "a%20b.jpg", "..%5Cx.jpg", "a.b.jpg"):
            durum, govde = self.js("PUT", f"/jobs/{kimlik}/photos/{ad}", JPEG)
            self.assertIn(durum, (400, 404), ad)
            self.assertIn("error", govde)
        for yol in (f"/jobs/{kimlik}/photos/../is.json", f"/jobs/{kimlik}/photos/a/b.jpg",
                    f"/jobs/{kimlik}/../../x.jpg", "/jobs/../photos/a.jpg"):
            self.assertEqual(self.istek("PUT", yol, JPEG)[0], 404, yol)
        self.assertEqual(self.js("PUT", f"/jobs/{kimlik}/photos/IMG_0001.jpg", JPEG),
                         (200, {"ok": True, "received": 1}))
        self.assertEqual(self.js("PUT", f"/jobs/{kimlik}/photos/IMG_0001.jpg", JPEG)[1]["received"], 1)  # same file again
        self.assertEqual(self.js("PUT", f"/jobs/{kimlik}/photos/b-2.jpg", JPEG)[1]["received"], 2)
        # nothing was written outside the job's photo folder
        klasor = os.path.join(self.gecici.name, "_isler", kimlik)
        self.assertEqual(sorted(os.listdir(os.path.join(klasor, "foto"))), ["IMG_0001.jpg", "b-2.jpg"])
        self.assertEqual(os.listdir(os.path.join(klasor, "_yukleme")), [])
        self.assertEqual(sorted(os.listdir(self.gecici.name)), ["_isler"])

    def test_foto_icerik_ve_boyut(self):
        kimlik = self.is_ac()[1]["id"]
        self.assertEqual(self.istek("PUT", f"/jobs/{kimlik}/photos/a.jpg", b"GIF89a" + b"\x00" * 50)[0], 400)
        self.assertEqual(self.istek("PUT", f"/jobs/{kimlik}/photos/a.jpg", b"")[0], 400)
        # 40 MB limit: refused from the declared length, before any body is read
        baglanti = http.client.HTTPConnection("127.0.0.1", self.port, timeout=10)
        baglanti.putrequest("PUT", f"/jobs/{kimlik}/photos/a.jpg")
        baglanti.putheader("X-Tarayici-Code", KOD)
        baglanti.putheader("Content-Length", str(dogrulama.EN_BUYUK_FOTO_BAYT + 1))
        baglanti.endheaders()
        y = baglanti.getresponse()
        self.assertEqual(y.status, 413)
        self.assertIn("error", json.loads(y.read()))
        baglanti.close()
        self.assertEqual(self.js("GET", f"/jobs/{kimlik}")[1]["status"], "uploading")
        self.assertEqual(os.listdir(os.path.join(self.gecici.name, "_isler", kimlik, "foto")), [])

    def test_foto_sayisi_siniri(self):
        kimlik = self.is_ac()[1]["id"]
        is_ = self.depo.al(kimlik)
        is_.fotolar = {f"f{i}.jpg" for i in range(dogrulama.EN_COK_FOTO)}     # pretend 600 arrived
        durum, govde = self.js("PUT", f"/jobs/{kimlik}/photos/fazla.jpg", JPEG)
        self.assertEqual(durum, 409)
        self.assertIn("600", govde["error"])

    # ----- job life cycle ------------------------------------------------
    def test_bilinmeyen_is_404(self):
        for metot, yol in (("GET", "/jobs/0123456789abcdef"), ("GET", "/jobs/0123456789abcdef/model"),
                           ("POST", "/jobs/0123456789abcdef/start"), ("POST", "/jobs/0123456789abcdef/cancel"),
                           ("PUT", "/jobs/0123456789abcdef/photos/a.jpg"), ("GET", "/jobs/XYZ"),
                           ("GET", "/baska"), ("POST", "/ping")):
            durum, govde = self.js(metot, yol, JPEG if metot == "PUT" else None)
            self.assertEqual(durum, 404, yol)
            self.assertIn("error", govde)

    def test_baslatma_kosullari(self):
        kimlik = self.is_ac()[1]["id"]
        for i in range(2):
            self.istek("PUT", f"/jobs/{kimlik}/photos/f{i}.jpg", JPEG)
        durum, govde = self.js("POST", f"/jobs/{kimlik}/start")
        self.assertEqual(durum, 409)                                    # fewer than 3 photos
        self.assertIn("error", govde)
        self.assertEqual(self.istek("GET", f"/jobs/{kimlik}/model")[0], 404)
        self.istek("PUT", f"/jobs/{kimlik}/photos/f2.jpg", JPEG)
        self.assertEqual(self.js("POST", f"/jobs/{kimlik}/start"), (200, {"ok": True}))
        self.assertEqual(self.js("POST", f"/jobs/{kimlik}/start")[0], 409)   # already started
        self.assertEqual(self.istek("PUT", f"/jobs/{kimlik}/photos/f3.jpg", JPEG)[0], 409)  # upload closed

    def test_tam_akis_ve_sira(self):
        a = self.is_ac(name="birinci")[1]["id"]
        b = self.is_ac(name="ikinci")[1]["id"]
        for kimlik in (a, b):
            for i in range(3):
                self.assertEqual(self.istek("PUT", f"/jobs/{kimlik}/photos/f{i}.jpg", JPEG)[0], 200)
        d = self.js("GET", f"/jobs/{a}")[1]
        self.assertEqual(set(d), {"status", "step", "progress", "message", "report"})
        self.assertEqual((d["status"], d["report"]), ("uploading", None))
        self.js("POST", f"/jobs/{a}/start")
        self.js("POST", f"/jobs/{b}/start")
        self.assertTrue(self.boru.basladi.wait(5))
        d = self.bekle(a, "running")
        self.assertEqual(d["progress"], 0.3)                            # 0.3 then 0.1 reported: stays 0.3
        self.assertEqual(self.js("GET", f"/jobs/{b}")[1]["status"], "queued")   # one job at a time
        self.assertEqual(self.istek("GET", f"/jobs/{a}/model")[0], 404)
        self.boru.birak.set()
        d = self.bekle(a, "done")
        self.assertEqual(d["progress"], 1.0)
        self.assertEqual(d["report"]["scale_source"], "yok")
        durum, govde = self.istek("GET", f"/jobs/{a}/model")
        self.assertEqual((durum, govde), (200, b"v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n"))
        self.bekle(b, "done")
        self.assertEqual(self.boru.cagrilar, ["birinci", "ikinci"])

    def test_kirpma_istegi_iletilir(self):
        self.assertEqual(self.is_ac(crop="evet")[0], 400)                # must be a boolean
        self.boru.birak.set()
        for gonderilen, beklenen in ((None, True), (True, True), (False, False)):
            ek = {} if gonderilen is None else {"crop": gonderilen}
            kimlik = self.is_ac(**ek)[1]["id"]
            for i in range(3):
                self.assertEqual(self.istek("PUT", f"/jobs/{kimlik}/photos/f{i}.jpg", JPEG)[0], 200)
            self.js("POST", f"/jobs/{kimlik}/start")
            self.bekle(kimlik, "done")
            self.assertEqual(self.boru.kirplar[-1], beklenen)

    def test_iptal(self):
        a = self.is_ac()[1]["id"]
        b = self.is_ac()[1]["id"]
        c = self.is_ac()[1]["id"]
        for kimlik in (a, b):
            for i in range(3):
                self.istek("PUT", f"/jobs/{kimlik}/photos/f{i}.jpg", JPEG)
            self.js("POST", f"/jobs/{kimlik}/start")
        self.bekle(a, "running")
        self.assertEqual(self.js("POST", f"/jobs/{b}/cancel"), (200, {"ok": True}))     # queued
        self.assertEqual(self.js("GET", f"/jobs/{b}")[1]["status"], "cancelled")
        self.assertEqual(self.js("POST", f"/jobs/{c}/cancel"), (200, {"ok": True}))     # still uploading
        self.assertEqual(self.js("GET", f"/jobs/{c}")[1]["status"], "cancelled")
        self.assertEqual(self.js("POST", f"/jobs/{a}/cancel"), (200, {"ok": True}))     # running
        self.bekle(a, "cancelled")
        self.assertEqual(self.boru.cagrilar, ["deneme"])                 # the cancelled queued job never ran

    def test_yeniden_baslatmada_isler_okunur(self):
        a = self.is_ac()[1]["id"]
        for i in range(3):
            self.istek("PUT", f"/jobs/{a}/photos/f{i}.jpg", JPEG)
        self.js("POST", f"/jobs/{a}/start")
        self.boru.birak.set()
        self.bekle(a, "done")
        b = self.is_ac()[1]["id"]
        self.depo.al(b).durum = "running"
        self.depo.al(b).kaydet()
        yeni = IsDeposu(self.depo.ayar, boru=self.boru)
        self.assertEqual(yeni.al(a).durum, "done")
        self.assertTrue(os.path.isfile(yeni.al(a).onizleme))
        self.assertEqual(yeni.al(b).durum, "failed")                    # was running when the program stopped
        self.assertIsNone(yeni.al("0" * 16))


class KodGizliligiTesti(unittest.TestCase):
    def test_kod_yalniz_afiste(self):
        # The pairing code may be printed in one place only: the start banner.
        kok = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
        bulunan = []
        for ad in sorted(os.listdir(kok)):
            if ad.endswith(".py"):
                with open(os.path.join(kok, ad), encoding="utf-8") as f:
                    for no, satir in enumerate(f, 1):
                        if re.search(r"(print|gunluk\.|logging\.|\.write\().*(\bkod\b|\[.kod.\]|kod_bayt)", satir) \
                                and "hata" not in satir:
                            bulunan.append((ad, no))
        self.assertEqual(bulunan, [])
        import tarayici_pc
        self.assertIn("Kod   : 123456", tarayici_pc.afis({"kod": "123456", "cikti_koku": "E:/x"}, "127.0.0.1", 8765))


if __name__ == "__main__":
    unittest.main()
