"""Synthetic test, step 3: play the phone against the real HTTP API.

  py -3.13 telefon_taklit.py --ayar <ayar.json> --foto <klasor> --sahne <sahne.json>
        --cikti <klasor> [--ad sentetik_kutu] [--kalite normal|high]
        [--isaret hepsi|serit|yok] [--atla N] [--kirpmasiz] [--host 127.0.0.1] [--port N]

The pairing code is read from the settings file and never printed.
Uploads every *.jpg, starts the job, polls until it ends, downloads the
preview and checks it (only v/f lines, at most 150 000 triangles).
"""
from __future__ import annotations

import argparse
import http.client
import json
import os
import sys
import time


class Telefon:
    def __init__(self, host: str, port: int, kod: str):
        self.host, self.port, self._kod = host, port, kod

    def istek(self, metot: str, yol: str, govde: bytes | None = None, json_govde=None):
        if json_govde is not None:
            govde = json.dumps(json_govde).encode("utf-8")
        b = http.client.HTTPConnection(self.host, self.port, timeout=120)
        try:
            b.request(metot, yol, body=govde, headers={"X-Tarayici-Code": self._kod})
            y = b.getresponse()
            return y.status, y.read()
        finally:
            b.close()

    def js(self, *a, **k):
        durum, govde = self.istek(*a, **k)
        return durum, json.loads(govde)


def main() -> int:
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    p = argparse.ArgumentParser()
    p.add_argument("--ayar", required=True)
    p.add_argument("--foto", required=True)
    p.add_argument("--sahne", required=True)
    p.add_argument("--cikti", required=True)
    p.add_argument("--ad", default="sentetik_kutu")
    p.add_argument("--kalite", default="normal")
    p.add_argument("--isaret", default="hepsi", choices=("hepsi", "serit", "yok"))
    p.add_argument("--atla", type=int, default=1, help="her N. fotografi gonder")
    p.add_argument("--kirpmasiz", action="store_true", help="crop: false gonder (yerinde tarama)")
    p.add_argument("--host", default="127.0.0.1")
    p.add_argument("--port", type=int, default=None)
    a = p.parse_args()
    with open(a.ayar, encoding="utf-8") as f:
        ayar = json.load(f)
    with open(a.sahne, encoding="utf-8") as f:
        isaretler = json.load(f)["markers"]
    if a.isaret == "serit":
        isaretler["groups"] = [g for g in isaretler["groups"] if g["name"] != "sayfa"]
    elif a.isaret == "yok":
        isaretler = None
    os.makedirs(a.cikti, exist_ok=True)
    t = Telefon(a.host, a.port or ayar["port"], ayar["kod"])

    print("ping:", t.js("GET", "/ping"))
    fotolar = sorted(f for f in os.listdir(a.foto) if f.endswith(".jpg"))[::max(1, a.atla)]
    durum, y = t.js("POST", "/jobs", json_govde={"name": a.ad, "photo_count": len(fotolar),
                                                 "quality": a.kalite, "markers": isaretler,
                                                 "crop": not a.kirpmasiz})
    assert durum == 200, (durum, y)
    kimlik = y["id"]
    print("is:", kimlik)
    t0 = time.time()
    for ad in fotolar:
        with open(os.path.join(a.foto, ad), "rb") as f:
            durum, y = t.js("PUT", f"/jobs/{kimlik}/photos/{ad}", f.read())
        assert durum == 200, (ad, durum, y)
    print(f"yuklendi: {y['received']} foto, {time.time() - t0:.1f} sn")
    assert t.js("POST", f"/jobs/{kimlik}/start") == (200, {"ok": True})

    son_adim, son_ilerleme, adim_basi, zaman = None, -1.0, time.time(), []
    while True:
        durum, d = t.js("GET", f"/jobs/{kimlik}")
        assert durum == 200, d
        assert d["progress"] >= son_ilerleme, ("ilerleme geri gitti", son_ilerleme, d["progress"])
        son_ilerleme = d["progress"]
        if d["step"] != son_adim:
            simdi = time.time()
            if son_adim is not None:
                zaman.append((son_adim, simdi - adim_basi))
            print(f"  [{simdi - t0:7.1f} sn] {d['status']:9s} {d['step']:18s} {d['progress']:.3f}", flush=True)
            son_adim, adim_basi = d["step"], simdi
        if d["status"] in ("done", "failed", "cancelled"):
            break
        time.sleep(1.0)
    print("durum:", d["status"], "| mesaj:", d["message"])
    print("adim sureleri (telefonun gordugu, sn):", [(ad, round(s, 1)) for ad, s in zaman])
    if d["status"] != "done":
        return 1
    print("rapor:", json.dumps(d["report"], ensure_ascii=False, indent=1))
    durum, govde = t.istek("GET", f"/jobs/{kimlik}/model")
    assert durum == 200, durum
    yol = os.path.join(a.cikti, "onizleme.obj")
    with open(yol, "wb") as f:
        f.write(govde)
    satirlar = govde.decode("ascii").splitlines()
    v = [[float(x) for x in s.split()[1:]] for s in satirlar if s.startswith("v ")]
    f_say = sum(1 for s in satirlar if s.startswith("f "))
    assert len(v) + f_say == len(satirlar), "onizlemede v/f disinda satir var"
    assert f_say <= 150000 and f_say == d["report"]["preview_triangles"], f_say
    alt = [min(c[i] for c in v) for i in range(3)]
    ust = [max(c[i] for c in v) for i in range(3)]
    print(f"onizleme: {len(v)} kose, {f_say} ucgen, {len(govde)} bayt")
    print("onizleme kutusu (Y yukari, metre): alt", [round(x, 4) for x in alt], "ust", [round(x, 4) for x in ust])
    with open(os.path.join(a.cikti, "sonuc.json"), "w", encoding="utf-8") as f:
        json.dump({"id": kimlik, "rapor": d["report"]}, f, ensure_ascii=False, indent=1)
    return 0


if __name__ == "__main__":
    sys.exit(main())
